---
id: the-failure-drill
title: "The failure drill"
summary: "Break the finished front door five ways and repair it each time: a back end that dies, one that freezes, a cache directory someone deleted, a configuration the master refuses, and a certificate the CA wants replaced. For each, see what a user sees, find the cause in the JSON log, the error log, the metrics and the system, fix it, and prove the fix. Collect the five into a runbook, prove the whole door healthy with the smoke test, then run the drill again with every fault at once. Last, see how Apache httpd, HAProxy, Caddy, Traefik, Envoy, Angie and the CDNs would build the same door."
minutes: 45
objectives:
  - "Find a dead back end and a frozen one from the JSON log and the error log when users see nothing or only slowness, take the frozen one out, and replace both"
  - "Recognise a deleted cache directory and a configuration the master refused, and fix each so the files on disk and the running nginx agree again"
  - "Make the ACME module replace a certificate its CA wants replaced, and prove the new one is served"
  - "Keep a runbook of symptom, evidence, cause, fix and proof, and prove the whole door healthy with the smoke test"
  - "Compare the whole front door with Apache httpd, HAProxy, Caddy, Traefik, Envoy, Angie and the CDNs"
sources:
  - title: "nginx: Controlling nginx (what a refused reload leaves running)"
    url: https://nginx.org/en/docs/control.html
  - title: "nginx: ngx_http_proxy_module (proxy_next_upstream, the timeouts, proxy_cache_path)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
  - title: "nginx: ngx_http_upstream_module (max_fails and fail_timeout)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
  - title: "nginx: ngx_http_acme_module"
    url: https://nginx.org/en/docs/http/ngx_http_acme_module.html
resources:
  - title: "RFC 9773: ACME Renewal Information (ARI)"
    url: https://www.rfc-editor.org/rfc/rfc9773.html
    kind: spec
  - title: "OpenSSL: openssl-x509 (-checkend, -serial, -enddate)"
    url: https://docs.openssl.org/3.5/man1/openssl-x509/
    kind: reference
---

## Where this lesson starts

Rebuild the whole door, all five stages:

```sh runnable
@include shared/stage1.sh
@include shared/stage2.sh
@include shared/stage3.sh
@include shared/stage4.sh
@include shared/stage5.sh
@include shared/apply.sh
```

```console runnable
$ sh ~/lab/smoke.sh
PASS R1 http redirects to https
PASS R1 https, trusted
PASS R1 hsts
PASS R2 http/3
PASS R3 assets kept a year
PASS R3 pages compressed
PASS R4 api through the group
PASS R5 account through php-fpm
PASS R6 api cache hits
PASS R8 json access log
PASS R8 metrics
```

Every line passes. The requirement this lesson meets is the last one:

- **R10**: a runbook for the failures that will happen, practised.

## How to work a fault

[[troubleshooting]] works every fault in the same order: make it happen on demand with curl, read its access log line, read the error log, read the configuration nginx actually loaded, and only then look at the system. This door adds a step before them, the smoke test, which says which requirement broke, and a step after them, the proof: the same request that showed the fault, now showing it gone.

Each fault below goes the same way: break it, look at it as a user, find it, fix it, prove it. Fix one thing at a time. When two changes go in together and the door recovers, you do not know which one fixed it, and the runbook gets the wrong line.

## Fault 1: a back end dies

A process crashes, or someone stops the wrong service. Stop app1:

```console runnable
$ nlab kill app1
app1 stopped

$ for i in 1 2 3 4; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem -o /dev/null -w '%{http_code} ' 'https://www.example.test/api/?fault=1'; done; echo
200 200 200 200 
```

**What a user sees**: nothing. Every request got a `200`, as the routes lesson showed: a refused connection is an `error` in `proxy_next_upstream`, so nginx tried the next server. That is the design working, and it is also why this fault can go unnoticed for weeks, until the second back end fails too.

**Find it.** The JSON log records every attempt, so the request that met the dead server says so:

```console runnable
$ grep -F 'fault=1' /var/log/nginx/front.log | jq -c '{status, upstream_addr, upstream_status}'
{"status":200,"upstream_addr":"127.0.0.1:8081, 127.0.0.1:8082","upstream_status":"502, 200"}
{"status":200,"upstream_addr":"127.0.0.1:8082","upstream_status":"200"}
{"status":200,"upstream_addr":"127.0.0.1:8082","upstream_status":"200"}
{"status":200,"upstream_addr":"127.0.0.1:8082","upstream_status":"200"}
```
<!-- capture: exactly one line with two attempts; it may be the first or the second request, depending on where the round robin stood -->

- **Two entries in `upstream_addr` and `upstream_status`**: two attempts for one request. The first, to 8081, ended as `502`, the status nginx records for an attempt that failed with an error; the second, to 8082, answered.
- **The other three went straight to 8082**: one failure is `max_fails=1`, so app1 is out for `fail_timeout`, 10 seconds.

A query that finds every request needing a second try is the alarm this fault needs. A comma in `upstream_status` means more than one attempt:

```console runnable
$ jq -c 'select(.upstream_status | test(",")) | {uri, upstream_addr, upstream_status}' /var/log/nginx/front.log | tail -n 1
{"uri":"/api/?fault=1","upstream_addr":"127.0.0.1:8081, 127.0.0.1:8082","upstream_status":"502, 200"}

$ grep 'connect() failed' /var/log/nginx/error.log | tail -n 1
2026/11/18 11:02:05 [error] 2731#2731: *311 connect() failed (111: Connection refused) while connecting to upstream, client: 127.0.0.1, server: www.example.test, request: "GET /api/?fault=1 HTTP/2.0", upstream: "http://127.0.0.1:8081/?fault=1", host: "www.example.test"

$ curl -sS -m 3 http://127.0.0.1:8081/health
curl: (7) Failed to connect to 127.0.0.1 port 8081 after 0 ms: Could not connect to server
```
<!-- capture: the refused line names 8081; curl's wording for error 7 differs between versions -->

- **`connect() failed (111: Connection refused)`**: nothing listens on the port. The kernel answered the connection attempt with a reset at once, so the failure cost the user no time.
- **`curl ... /health` directly**: the system view confirms it, error 7, cannot connect. A process that is gone leaves no port.

**Fix and prove.** Start it again, and wait until both primaries share the traffic, which can take up to `fail_timeout`:

```console runnable
$ nlab revive app1
app1 on http://127.0.0.1:8081

$ i=0; until [ "$(for k in 1 2 3 4; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://www.example.test/api/ | jq -r .app; done | sort -u | paste -sd ' ' -)" = "app1 app2" ] || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done; echo "app1 and app2 answer again"
app1 and app2 answer again
```

On a real server the fix is the service manager's restart and the cause is in the application's own log; nginx's part ends at telling you which server, when and how often.

## Fault 2: a back end freezes

A dead process is the easy case. A process that is alive and answers nothing is worse: a deadlock, a long garbage-collection pause, a thread pool all waiting on a database. `kill -STOP` makes app2 like that: the process stays, its port stays open, and nothing in it runs. `ss -p` names the process that listens on the port:

```console runnable
$ pid=$(ss -Hltnp '( sport = :8082 )' | grep -o 'pid=[0-9]*' | cut -d= -f2); kill -STOP "$pid"; ps -o pid,stat,comm -p "$pid"
    PID STAT COMMAND
   2210 T    labapp
```
<!-- capture: the PID; STAT may show Tl when the process has threads -->

**`T`** in `STAT` is a stopped process. The kernel still completes TCP handshakes for its listening socket, up to the socket's backlog, so connections succeed and requests go in; nothing reads them.

**What a user sees**: six requests, with how long each took:

```console runnable
$ for i in 1 2 3 4 5 6; do curl -sS -m 20 --cacert ~/lab/pebble-root.pem -o /dev/null -w '%{http_code} %{time_total}\n' 'https://www.example.test/api/?fault=2'; done | awk '{ printf "%s in %.0f s\n", $1, $2 }'
200 in 0 s
200 in 5 s
200 in 0 s
200 in 0 s
200 in 0 s
200 in 0 s
```
<!-- capture: one request takes about 5 s (about 2 s if its connect timed out instead), the others under a second; which one depends on the round robin -->

Still all `200`, but one request waited 5 seconds: `proxy_read_timeout 5s` ran out, and since `timeout` is in `proxy_next_upstream`, nginx passed the request on to app1. Then app2 was out for 10 seconds, and the requests after it were fast. Wait 10 seconds and send more, and another one waits 5 seconds: nginx tries the server again with one request each time `fail_timeout` ends. The report from users is "the API is sometimes slow", which is the hardest kind to believe.

**Find it.** Slow requests are a query on `request_time`, a JSON number:

```console runnable
$ grep -F 'fault=2' /var/log/nginx/front.log | jq -c 'select(.request_time > 1) | {request_time, upstream_addr, upstream_status, upstream_response_time}'
{"request_time":5.005,"upstream_addr":"127.0.0.1:8082, 127.0.0.1:8081","upstream_status":"504, 200","upstream_response_time":"5.004, 0.002"}

$ grep 'upstream timed out' /var/log/nginx/error.log | tail -n 1
2026/11/18 11:04:20 [error] 2731#2731: *388 upstream timed out (110: Connection timed out) while reading response header from upstream, client: 127.0.0.1, server: www.example.test, request: "GET /api/?fault=2 HTTP/2.0", upstream: "http://127.0.0.1:8082/?fault=2", host: "www.example.test"

$ curl -sS -m 3 http://127.0.0.1:8082/health
curl: (28) Operation timed out after 3002 milliseconds with 0 bytes received
```
<!-- capture: the times; "while reading response header" can be "while connecting to upstream" once the backlog is full -->

- **`"504, 200"`** and **`"5.004, 0.002"`**: the first attempt timed out after 5 seconds, which nginx records as `504`, and the second, to app1, took 2 milliseconds. Where the time went is in the log line, per attempt.
- **`upstream timed out (110: Connection timed out) while reading response header from upstream`**: connected, sent, and no answer within `proxy_read_timeout`. Once the frozen server's backlog is full, new connections are not even accepted, and the line says `while connecting to upstream` after the 2 seconds of `proxy_connect_timeout`. [[buffering-timeouts-and-errors]] tells the two apart.
- **curl error 28 against the health page**: the port accepts and nothing answers. Compare error 7 in the first fault: a dead process refuses at once, a frozen one wastes the caller's time. That difference is why the timeouts in `snippets/proxy.conf` are short.

**Take it out.** Open-source nginx keeps trying the frozen server, one slow request every 10 seconds, until something tells it otherwise. That something is the health script of the routes lesson, whose 2-second probe of `/health` fails:

```console runnable
$ sh ~/lab/health.sh
reloaded: 1 of 3 down

$ i=0; until [ "$(for k in 1 2 3 4; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://www.example.test/api/ | jq -r .app; done | sort -u)" = app1 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for k in 1 2 3 4; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem -o /dev/null -w '%{http_code} %{time_total}\n' https://www.example.test/api/; done | awk '{ printf "%s in %.0f s\n", $1, $2 }'
200 in 0 s
200 in 0 s
200 in 0 s
200 in 0 s
```

The users are fine again, with app1 alone. This is mitigation, not a fix: the door now runs on one primary.

**Fix and prove.** A frozen process has to be replaced. `nlab kill` sends `TERM` first, which a stopped process cannot act on, so after 10 seconds it sends `KILL`, as a service manager does after its stop timeout:

```console runnable
$ nlab kill app2; nlab revive app2; sh ~/lab/health.sh
app2 stopped
app2 on http://127.0.0.1:8082
reloaded: 0 of 3 down

$ i=0; until [ "$(for k in 1 2 3 4; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://www.example.test/api/ | jq -r .app; done | sort -u | paste -sd ' ' -)" = "app1 app2" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo "app1 and app2 answer again"
app1 and app2 answer again
```

`kill -CONT` would have woken app2 instead, and the stuck requests in its backlog would have been answered at last, long after their clients gave up. In production you would take a stack dump of the frozen process for its developers before replacing it.

## Fault 3: the cache directory is gone

Someone "clears the cache" by removing its directory, by hand or in a clean-up script. First see the cache working, then remove it:

```console runnable
$ for i in 1 2; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem -D - -o /dev/null 'https://www.example.test/api/cache?max_age=60&fault=3a' | tr -d '\r' | grep -i '^x-cache'; done
x-cache: MISS
x-cache: HIT

$ sudo rm -rf /var/cache/nginx/api
```

**What a user sees**: ask a new URL twice, with curl's errors shown:

```console runnable
$ for i in 1 2; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem -D - -o /dev/null 'https://www.example.test/api/cache?max_age=60&fault=3b' 2>&1 | tr -d '\r' | grep -iE '^x-cache|^curl'; done
x-cache: MISS
curl: (92) HTTP/2 stream 1 was not closed cleanly: INTERNAL_ERROR (err 2)
x-cache: MISS
curl: (92) HTTP/2 stream 1 was not closed cleanly: INTERNAL_ERROR (err 2)
```
<!-- capture: MISS twice; whether the body is cut off and curl reports an error, and the error's exact wording, to be confirmed on the node; if the body arrives whole, drop the sentences about the cut -->

Never a `HIT`, and worse: nginx writes an answer it will cache into the cache's file before it sends the body on, so when the file cannot be created the answer ends after its headers. Answers the cache would not store, such as `/api/` itself, are not touched.

**Find it.**

```console runnable
$ grep -F 'fault=3b' /var/log/nginx/front.log | jq -c '{status, bytes, cache}'
{"status":200,"bytes":0,"cache":"MISS"}
{"status":200,"bytes":0,"cache":"MISS"}

$ grep 'mkdir()' /var/log/nginx/error.log | tail -n 1
2026/11/18 11:06:40 [crit] 2731#2731: *450 mkdir() "/var/cache/nginx/api/7" failed (2: No such file or directory) while reading upstream, client: 127.0.0.1, server: www.example.test, request: "GET /api/cache?max_age=60&fault=3b HTTP/2.0", upstream: "http://127.0.0.1:8081/cache?max_age=60&fault=3b", host: "www.example.test"

$ sudo ls -ld /var/cache/nginx/api
ls: cannot access '/var/cache/nginx/api': No such file or directory
```
<!-- capture: bytes 0 if the body was cut; the one-character directory name after api/ (the last character of the key's MD5) varies -->

- **`"status":200`** with **`"bytes":0`**: the status went out with the headers; no body followed.
- **`[crit] mkdir() "/var/cache/nginx/api/7" failed (2: No such file or directory)`**: with `levels=1:2`, a cached file lives two directories down, named from the end of its key's MD5. The worker creates those as it needs them, but under a cache directory that must exist. `crit` is above the stock `notice`, so the line is always there.
- **`ls`**: the system view, the directory itself is gone.

Why the workers do not simply create it: nginx creates every path its configuration names, cache directories and temporary directories, when it reads the configuration, at a start, at a reload and in `nginx -t` too, owned by the worker user. Between those moments nobody does.

**Fix and prove.** Read the configuration again:

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until sudo test -d /var/cache/nginx/api || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; sudo ls -ld /var/cache/nginx/api
drwx------ 2 nginx root 4096 Nov 18 11:07 /var/cache/nginx/api

$ for i in 1 2; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem -D - -o /dev/null 'https://www.example.test/api/cache?max_age=60&fault=3c' 2>&1 | tr -d '\r' | grep -iE '^x-cache|^curl'; done
x-cache: MISS
x-cache: HIT
```
<!-- capture: the directory back, owned by nginx, mode 700; MISS then HIT with no curl error -->

The directory is back, `nginx`'s, mode 700, and the second request is a `HIT`. The test alone would have brought it back; the reload is there because a test is always followed by one.

To empty a cache, remove what is inside it and keep the directory: `sudo find /var/cache/nginx/api -mindepth 1 -delete`. nginx's keys zone still lists the removed entries, finds no file, and fetches them again. Better still, remove nothing: `max_size` and `inactive` keep the cache in bounds by themselves ([[caching-in-depth]]).

## Fault 4: a configuration the master refuses

Someone renames the rate limit's zone in one file and reloads, without a test:

```console runnable
$ sudo sed -i 's/zone=api_rate/zone=api_burst/' /etc/nginx/front.d/api.conf; n=$(wc -c < /var/log/nginx/error.log); sudo nginx -s reload; echo "reload exit status $?"; i=0; until tail -c +$((n + 1)) /var/log/nginx/error.log | grep -q emerg || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; tail -c +$((n + 1)) /var/log/nginx/error.log
reload exit status 0
2026/11/18 11:10:02 [notice] 2700#2700: signal 1 (SIGHUP) received from 2901, reconfiguring
2026/11/18 11:10:02 [notice] 2700#2700: reconfiguring
2026/11/18 11:10:02 [emerg] 2700#2700: zero size shared memory zone "api_burst"
```
<!-- capture: exit status 0; the three lines, with no "start worker process" after them -->

**What a user sees**: nothing at all. `nginx -s reload` only sends the signal, so it exits `0`; the master then failed to build the new configuration and, in the words of Controlling nginx, "rolls back changes and continues to work with old configuration". The door answers with the configuration it had:

```console runnable
$ curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://www.example.test/api/ | jq -r .app
app1
```
<!-- capture: app1 or app2 -->

That is the danger. The files on disk and the running nginx now disagree, and nobody knows. The next person to reload anything gets the same refusal for a change that is not theirs, and the next start, after a reboot, a package upgrade or the certificate fault below, fails, and the door is down.

**Find it.** The error log has it, and the test says it again:

```console runnable
$ sudo nginx -t
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: [emerg] zero size shared memory zone "api_burst"
nginx: configuration file /etc/nginx/nginx.conf test failed

$ sudo grep -rn 'api_burst' /etc/nginx/
/etc/nginx/front.d/api.conf:4:    limit_req  zone=api_burst burst=20 nodelay;
```

- **`syntax is ok`**, then **`zero size shared memory zone "api_burst"`**: every file parsed; `limit_req` names a zone that no `limit_req_zone` declares, so the zone has no size. The message has no file and line, as [[rate-and-connection-limits]] showed, so search for the name.
- **The reload's lines**: `reconfiguring`, then an `emerg`, and no `start worker process`. That pattern is a refused reload, whatever the reason ([[reloads-and-upgrades]]).

**Fix and prove.** Put the name back, test, reload, and read this reload's lines:

```console runnable
$ sudo sed -i 's/zone=api_burst/zone=api_rate/' /etc/nginx/front.d/api.conf; n=$(wc -c < /var/log/nginx/error.log); sudo nginx -t -q && sudo nginx -s reload; i=0; until tail -c +$((n + 1)) /var/log/nginx/error.log | grep -q 'start worker process' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; tail -c +$((n + 1)) /var/log/nginx/error.log | grep -cE 'emerg'; tail -c +$((n + 1)) /var/log/nginx/error.log | grep -m 1 'start worker process'
0
2026/11/18 11:12:40 [notice] 2700#2700: start worker processes
```

No `emerg`, and new workers: the reload took. The rule that prevents this fault is `nginx -t && nginx -s reload`, every time, ideally from a pipeline that tests the files before they reach the server ([[config-management-and-testing]]).

## Fault 5: a certificate the CA wants replaced

Certificates fail on a date, and the date is in the certificate. Note the serial nginx serves now, and ask whether the certificate expires within 30 days:

```console runnable
$ timeout 10 openssl s_client -connect www.example.test:443 -servername www.example.test < /dev/null 2>/dev/null | openssl x509 -noout -serial | tee ~/lab/serial-before.txt
serial=5A3C0E91D27B4F68

$ timeout 10 openssl s_client -connect www.example.test:443 -servername www.example.test < /dev/null 2>/dev/null | openssl x509 -noout -enddate -checkend 2592000; echo "exit status $?"
notAfter=Feb 16 10:12:30 2027 GMT
Certificate will not expire
exit status 0
```
<!-- capture: the serial and the date vary -->

- **`-checkend 2592000`**: does the certificate expire within that many seconds, 30 days? It prints the answer and exits `1` when it does, which is what a monitoring check needs. Run against the live server, it tests what clients get, not a file that may not be the one loaded.
- **ACME failures** are logged at `warn` or `error` with `acme issuer:` in them, so the stock `notice` level shows them: `grep -E '\[(warn|error)\].*acme issuer' /var/log/nginx/error.log` is the second check to run. A renewal that keeps failing gives you until the date above to notice.

The lab cannot age a certificate by 60 days. It can do what a CA does when it must replace certificates early, after a mistake in issuance or a leaked key: move the certificate's renewal window, which the module reads through ARI, into the past. Pebble's management port takes a made-up answer for one certificate, as in [[certificates-and-acme]]:

```sh runnable
sudo sh -c 'cat /var/cache/nginx/acme_pebble/www.example.test-*.crt' | python3 -c '
import datetime, json, sys
now = datetime.datetime.now(datetime.timezone.utc)
iso = lambda t: t.strftime("%Y-%m-%dT%H:%M:%SZ")
window = {"suggestedWindow": {"start": iso(now - datetime.timedelta(hours=2)), "end": iso(now - datetime.timedelta(hours=1))}}
print(json.dumps({"Certificate": sys.stdin.read(), "ARIResponse": json.dumps(window)}))
' > ~/lab/ari.json
curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o /dev/null -w '%{http_code}\n' --data @/home/learner/lab/ari.json https://localhost:15000/set-renewal-info/
```

`200`: from now on Pebble tells anyone who asks about this certificate to renew it in a window that ended an hour ago.

**What a user sees**: nothing yet. The module asked Pebble about the certificate when it was issued, and Pebble's answer said to ask again in six hours; a reload keeps that schedule. In production you would let it run: within six hours the module asks, sees the window, and renews. To make it ask now, restart nginx: the new master loads the certificate from its state directory and asks at once.

A restart reads the files on disk, which is why fault 4 had to be fixed first. Test, stop, wait for the pid file to go, and start nginx by its full path, as the lab starts it, so that a later binary upgrade can run the program again (the upgrade lesson). The exporter sees the gap:

```console runnable
$ sudo nginx -t -q && sudo nginx -s quit; i=0; while [ -e /run/nginx.pid ] && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done; curl -sS -m 10 http://127.0.0.1:9113/metrics | grep '^nginx_up'; sudo /usr/sbin/nginx; i=0; until curl -sS -m 10 http://127.0.0.1:9113/metrics | grep -q '^nginx_up 1' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:9113/metrics | grep '^nginx_up'
nginx_up 0
nginx_up 1
```

**`nginx_up 0`**: the one fault of the five that the metrics show, since stub_status could not be read. The other four left `nginx_up` at 1 and the counters rising: stub_status counts connections and requests, not what happened to them.

**Prove it.** Wait for a different serial:

```console runnable
$ i=0; until s=$(timeout 10 openssl s_client -connect www.example.test:443 -servername www.example.test < /dev/null 2>/dev/null | openssl x509 -noout -serial 2>/dev/null); [ -n "$s" ] && [ "$s" != "$(cat ~/lab/serial-before.txt)" ] || [ $i -ge 90 ]; do i=$((i+1)); sleep 1; done; echo "$s"; cat ~/lab/serial-before.txt
serial=1F7B2C64A9E05D33
serial=5A3C0E91D27B4F68

$ timeout 10 openssl s_client -connect www.example.test:443 -servername www.example.test < /dev/null 2>/dev/null | openssl x509 -noout -issuer; curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://www.example.test/healthz
issuer=CN=Pebble Intermediate CA 5c41d9
ok
```
<!-- capture: two different serials (the renewal follows the restart by about 30 seconds); the intermediate's name varies -->

A new serial, the same CA, and clients trust it as before. Nobody touched the configuration or ran a client: the CA asked, and the module did the rest. The restart cost this single node a second of refused connections; a door with two nodes behind a load balancer would take one out of rotation first ([[cdns-and-cloud-load-balancers]]).

## Back to green

```console runnable
$ sh ~/lab/smoke.sh
PASS R1 http redirects to https
PASS R1 https, trusted
PASS R1 hsts
PASS R2 http/3
PASS R3 assets kept a year
PASS R3 pages compressed
PASS R4 api through the group
PASS R5 account through php-fpm
PASS R6 api cache hits
PASS R8 json access log
PASS R8 metrics
```

All eleven lines pass, as at the start. And the log already holds the numbers that would have raised the alarm for each fault:

```console runnable
$ echo "retried $(jq -r 'select(.upstream_status | test(",")) | .uri' /var/log/nginx/front.log | wc -l), slow $(jq -r 'select(.request_time > 1) | .uri' /var/log/nginx/front.log | wc -l), failed cache stores $(grep -c 'mkdir()' /var/log/nginx/error.log)"
retried 3, slow 2, failed cache stores 2
```
<!-- capture: the counts depend on how many requests each fault got -->

Each is zero on a good day. Counted per minute by whatever ships the logs, each becomes an alert, which is how [[observability]] turns a log into metrics. NGINX Plus's API and Angie's report the state of each upstream server directly ([[forks-and-relatives]]); with open-source nginx, the JSON log is where back-end trouble shows.

## The runbook

| Symptom | Where it shows | Cause | Fix | Proof |
| --- | --- | --- | --- | --- |
| Nothing; retries in the log | JSON log: `"upstream_status":"502, 200"`; error log: `connect() failed (111: Connection refused)`; the port is closed | a back end is down | start it; find why it stopped in its own log | `/health` answers 200; both primaries answer `/api/` |
| `/api/` sometimes slow, all 200 | JSON log: `request_time` over the timeout, `"504, 200"`; error log: `upstream timed out (110: ...)`; `/health` times out; `ps` shows the state | a back end is alive but stuck | `health.sh` to take it out, then replace the process and run `health.sh` again | `health.sh`: 0 down; no slow requests |
| `X-Cache: MISS` every time, cacheable answers cut | error log: `[crit] mkdir() ... failed (2: ...)`; the cache directory is missing | the directory was removed | `nginx -t && nginx -s reload`, which creates it | MISS then HIT |
| Nothing, until the next reload or start | error log: `reconfiguring`, then `[emerg]`, no `start worker process`; `nginx -t` fails | a change was reloaded without a test | fix the file, `nginx -t && nginx -s reload` | the test passes; the reload starts workers |
| Nothing, until the date | `openssl x509 -checkend`; `[warn]` or `[error]` lines with `acme issuer:` | renewal failing, or the CA asks for a new certificate | let the module renew; a restart makes it ask now | a new serial from the same CA |

Keep it next to the configuration, in the same repository, and run the drill again after every large change.

When you are done with this module, after the task below, stop the exporter: the lab's reset leaves a process you started running. Its process name is cut to 15 characters, so the command is `pkill -x prometheus-ngin`.

```mistakes
- **Restarting before testing.** A restart reads the files on disk; with a refused configuration in them, the door stays down. Run `nginx -t` first, always.
- **Reading `nginx -s reload`'s exit status as success.** It reports that the signal was sent. The master's answer is in the error log.
- **Judging a back end by one request.** Round robin sends half the requests elsewhere, and a frozen server costs one slow request per `fail_timeout`. Send several, and read the log.
- **Leaving the mitigation in place.** A server `health.sh` marked `down` stays down until it runs again, and the door runs on one primary without anyone noticing.
- **Clearing a cache by removing its directory.** Remove what is inside it, or leave it to `max_size` and `inactive`.
- **Fixing two faults at once.** When the door recovers you do not know which change fixed it, and the runbook learns the wrong lesson.
```

## Practice

```quiz
id: fd-frozen
question: "app2 is frozen: its process exists and its port accepts connections, but it answers nothing. With this door's `proxy_read_timeout 5s`, `max_fails=1 fail_timeout=10s` and `timeout` in `proxy_next_upstream`, what do `/api/` users see?"
options:
  - "Every request fails with 504"
  - text: "All requests succeed, but one waits about 5 seconds each time nginx tries app2 again, about every 10 seconds"
    correct: true
  - "Every other request takes 5 seconds"
  - "Nothing, since nginx knows app2 is frozen"
explain: "The timed-out attempt goes to the next server, and the failure marks app2 out for 10 seconds; after that one request tries it again."
```

```quiz
id: fd-reload-status
question: "After an edit, `sudo nginx -s reload` printed nothing and exited 0. What do you know about the change?"
options:
  - "It is live"
  - "It is live once the old workers finish"
  - text: "Only that the signal was sent; the error log says whether the master applied it or kept the old configuration"
    correct: true
  - "That `nginx -t` would pass"
explain: "A refused reload is `reconfiguring`, then an emerg line and no `start worker process`, while the old configuration keeps serving."
```

```quiz
id: fd-order
question: "In the drill, the configuration on disk has a zone nginx refuses, and the certificate needs a restart to renew now. Which order is right?"
options:
  - "Restart first, so the certificate renews, then fix the file"
  - text: "Fix the file and test it, then restart"
    correct: true
  - "Either order works, since the running configuration is good"
  - "Reload instead of restarting, so the file does not matter"
explain: "A start reads the files on disk. With a configuration nginx refuses, the restart would end with no nginx at all."
```

```quiz
id: fd-cache-dir
question: "Someone ran `sudo rm -rf /var/cache/nginx/api` on the running door. What brings the cache back?"
options:
  - "Nothing; the workers create it again with the next request"
  - text: "Anything that reads the configuration again, such as `nginx -t` and a reload, since nginx creates the paths its configuration names"
    correct: true
  - "Only a restart, since the keys zone must be emptied"
  - "Creating the directory as root with mkdir"
explain: "The workers create only the level directories inside the cache path. A plain `mkdir` as root would leave it root's and the workers could not write in it."
```

```quiz
id: fd-ari
question: "Pebble now gives the served certificate a renewal window that ended an hour ago. Without a restart, when does the ACME module renew it?"
options:
  - "Never; ARI only applies to new orders"
  - "At the next reload"
  - text: "When it next asks the CA, as the last answer's Retry-After said (six hours with Pebble), and then at once, since the window is past"
    correct: true
  - "Within 30 seconds, since the module checks every certificate twice a minute"
explain: "A reload keeps a ready certificate's schedule; a restart makes the module load the certificate and ask the CA at once."
```

```task
id: fd-drill
title: Run the failure drill
goal: |
  The setup rebuilt the whole door and then broke it the five ways this lesson did, all at once, without saying where. Find each fault, fix it, and leave the door like this:

  - app1, app2 and app3 all answer `/health` with `200`;
  - `/api/` is answered by app1 and app2 in turn again, with no server left marked `down`;
  - the API cache stores and serves: the second request for a cacheable URL is a `HIT`;
  - `sudo nginx -t` passes;
  - nginx serves a new certificate from Pebble: the CA has asked for the one served when the setup ended to be replaced. Do not change `10-acme.conf`.
hints:
  - "Start with `sh ~/lab/smoke.sh`, then `tail -n 20 /var/log/nginx/error.log`, then `curl -sS -m 3 http://127.0.0.1:808K/health` for each back end."
  - "A frozen process shows `T` in `ps -o stat`; `nlab kill` then `nlab revive` replaces it. Run `sh ~/lab/health.sh` once every back end is healthy, so none stays marked `down`."
  - "Fix the configuration before you restart nginx: a start with a configuration nginx refuses leaves the door down."
  - "The certificate: a restart (`sudo nginx -s quit`, wait for `/run/nginx.pid` to go, then `sudo /usr/sbin/nginx`) makes the ACME module ask Pebble at once."
setup: |
  @include shared/stage1.sh
  @include shared/stage2.sh
  @include shared/stage3.sh
  @include shared/stage4.sh
  @include shared/stage5.sh
  @include shared/apply.sh
  timeout 10 openssl s_client -connect www.example.test:443 -servername www.example.test < /dev/null 2>/dev/null | openssl x509 -noout -serial > /home/learner/lab/drill-serial.txt 2>/dev/null
  sudo sh -c 'cat /var/cache/nginx/acme_pebble/www.example.test-*.crt' | python3 -c 'import datetime, json, sys; now = datetime.datetime.now(datetime.timezone.utc); iso = lambda t: t.strftime("%Y-%m-%dT%H:%M:%SZ"); w = {"suggestedWindow": {"start": iso(now - datetime.timedelta(hours=2)), "end": iso(now - datetime.timedelta(hours=1))}}; print(json.dumps({"Certificate": sys.stdin.read(), "ARIResponse": json.dumps(w)}))' > /home/learner/lab/drill-ari.json
  curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o /dev/null --data @/home/learner/lab/drill-ari.json https://localhost:15000/set-renewal-info/ 2>/dev/null
  nlab kill app1 > /dev/null 2>&1
  p=$(ss -Hltnp '( sport = :8082 )' 2>/dev/null | grep -o 'pid=[0-9]*' | head -n 1 | cut -d= -f2)
  [ -z "$p" ] || sudo kill -STOP "$p"
  sudo sed -i 's/zone=api_rate/zone=api_burst/' /etc/nginx/front.d/api.conf
  n=$(wc -c < /var/log/nginx/error.log)
  sudo nginx -s reload > /dev/null 2>&1
  i=0; until tail -c +$((n + 1)) /var/log/nginx/error.log | grep -q 'zero size shared memory zone "api_burst"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  sudo rm -rf /var/cache/nginx/api
  true
checks:
  - name: The API cache stores and serves again
    run: |
      u='https://www.example.test/api/cache?max_age=60&check=drill'
      curl -sS -m 6 --cacert /home/learner/lab/pebble-root.pem -o /dev/null "$u" 2>/dev/null
      curl -sS -m 6 --cacert /home/learner/lab/pebble-root.pem -D - -o /dev/null "$u" 2>&1 | tr -d '\r' | grep -iE '^x-cache:|^curl' | tr 'A-Z' 'a-z' | paste -sd ' ' -
    expect: "x-cache: hit"
    within: 60
  - name: nginx accepts the configuration on disk
    run: |
      if sudo nginx -t -q > /dev/null 2>&1; then echo "test passes"; else sudo nginx -t 2>&1 | grep -v 'syntax is ok' | head -n 2; fi
    expect: test passes
  - name: All three back ends answer their health page
    run: for k in 1 2 3; do curl -sS -m 3 -o /dev/null -w '%{http_code}\n' "http://127.0.0.1:808$k/health" 2>/dev/null; done | paste -sd ' ' -
    expect: "200 200 200"
    within: 30
  - name: app1 and app2 answer the API again
    run: for i in 1 2 3 4; do curl -sS -m 6 --cacert /home/learner/lab/pebble-root.pem 'https://www.example.test/api/?check=drill' 2>/dev/null | jq -r .app 2>/dev/null; done | sort -u | paste -sd ' ' -
    expect: "app1 app2"
    within: 60
  - name: nginx serves a new certificate from Pebble
    run: |
      a=$(cat /home/learner/lab/drill-serial.txt 2>/dev/null)
      c=$(timeout 10 openssl s_client -connect www.example.test:443 -servername www.example.test < /dev/null 2>/dev/null)
      b=$(printf '%s\n' "$c" | openssl x509 -noout -serial 2>/dev/null)
      s=$(printf '%s\n' "$c" | openssl x509 -noout -issuer 2>/dev/null | grep -c Pebble)
      if [ -n "$a" ] && [ -n "$b" ] && [ "$a" != "$b" ] && [ "$s" = 1 ]; then echo "renewed by Pebble"; else echo "serving ${b:-nothing}, Pebble issuer: $s (the drill started with ${a:-unknown})"; fi
    expect: renewed by Pebble
    within: 120
solution: |
  nlab revive app1
  nlab kill app2
  nlab revive app2
  sudo sed -i 's/zone=api_burst/zone=api_rate/' /etc/nginx/front.d/api.conf
  sudo nginx -t
  sudo nginx -s quit
  i=0; while [ -e /run/nginx.pid ] && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done
  sudo /usr/sbin/nginx
  i=0; until curl -fsS -m 5 -o /dev/null --cacert /home/learner/lab/pebble-root.pem https://www.example.test/healthz 2>/dev/null || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
  sh /home/learner/lab/health.sh
  sh /home/learner/lab/smoke.sh
```

## How others do it

The same door, the site, an API balanced with failover, a cache, per-client limits, HTTPS from an ACME CA with HTTP/3, JSON logs and metrics, built on the other servers of the part on nginx and the alternatives, one row each:

| Server | Certificates and HTTP/3 | The API: failover, cache, limits | Logs, metrics, changes | Pick it when |
| --- | --- | --- | --- | --- |
| **nginx** (this module) | the ACME module; `listen 443 quic` | `upstream` with passive checks, a backup and a script for active ones; `proxy_cache` on disk; `limit_req` and `limit_conn` | a JSON `log_format`; stub_status and an exporter; reloads, and USR2 for a new program | one server for files, proxying, caching and TLS, from files you can test |
| **Apache httpd** | [`mod_md`](https://httpd.apache.org/docs/2.4/mod/mod_md.html) for ACME; no HTTP/3 in 2.4 | `mod_proxy_balancer`, with active checks from `mod_proxy_hcheck`; [`mod_cache_disk`](https://httpd.apache.org/docs/2.4/mod/mod_cache_disk.html) under `mod_cache`; no per-client request limit in the standard modules (`mod_ratelimit` limits bandwidth) | `mod_log_config`; `mod_status`; `apachectl -k graceful` | `.htaccess` or a module only Apache has matters ([[apache-httpd-compared]]) |
| **HAProxy** | an outside ACME client, or the experimental `acme` section of 3.2; `bind quic4@:443 ... alpn h3` | `check` on each `server`, and `backup`; a [cache in memory](https://www.haproxy.com/documentation/haproxy-configuration-tutorials/performance/caching/), for small objects, emptied by a reload; stick tables for per-client rates | `log-format`; a built-in Prometheus exporter; a reload runs the program again, which is also how it upgrades | the balancing tier itself, at high rates; it serves no files, so the site stays on a web server behind it ([[haproxy-compared]]) |
| **Caddy** | [automatic HTTPS](https://caddyserver.com/docs/automatic-https) by default; HTTP/3 by default | `reverse_proxy` with `health_uri` for active checks and `fail_duration` for passive ones; cache and rate limits only through plugins (cache-handler, caddy-ratelimit) | structured logs; [Prometheus metrics](https://caddyserver.com/docs/metrics) on the admin API once `metrics` is on; graceful reloads through that API | automatic HTTPS and a short configuration matter most ([[caddy-compared]]) |
| **Traefik** | ACME certificate resolvers; [`http3` on an entry point](https://doc.traefik.io/traefik/reference/install-configuration/entrypoints/) | `healthCheck` on a service; the RateLimit and InFlightReq middlewares; no cache in open-source Traefik | access logs in JSON; Prometheus metrics; routing changes apply without a reload | routes come and go with containers ([[traefik-compared]]) |
| **Envoy** | no ACME client: certificates as files or over SDS; HTTP/3 on a UDP listener | health checks and outlier detection on a cluster, retries on a route; the [local rate limit filter](https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/configuration/http/http_filters/local_rate_limit_filter.rst) answers 429; the cache filter is still work in progress | access logs in any format; `/stats/prometheus` on the admin port; configuration over xDS, and a hot restart for a new program | a mesh or a gateway driven by a control plane ([[envoy-compared]]) |
| **Angie** | an ACME client built in; HTTP/3 as in nginx | nginx's directives, plus a status API with each peer's state; active checks in Angie PRO | nginx's logs; Prometheus export built in; nginx's signals | you want nginx's language with the status API open source ([[forks-and-relatives]]) |
| **A CDN or cloud load balancer** | managed certificates; HTTP/3 at the edge | health-checked origin pools; caching at the edge; rate-limit rules | the provider's logs and metrics; no program of yours to upgrade | visitors are far away, or the door must survive losing a node: in front of nginx, not instead of it ([[cdns-and-cloud-load-balancers]]) |

The drill travels too, but it reads differently. Caddy, Traefik, HAProxy and Envoy all have active health checks, so the frozen back end of fault 2 leaves the pool before a user waits on it; open-source nginx learns from the users' timed-out requests, which is why this door needed `health.sh`. HAProxy, Traefik and Envoy have no files to serve and no disk cache to lose, and Caddy, Traefik and Envoy can take configuration through an API, where a change is checked before it is applied, so fault 4 is harder to make. A certificate the CA wants replaced is the same job everywhere for those with an ACME client: let it ask.

Speed is not in the table. For a door like this one, any of them is fast enough, and most published comparisons come from a vendor measuring its own product; [[choosing-a-web-server-or-proxy]] reads those with that in mind and weighs everything above in one place.
