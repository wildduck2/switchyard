---
id: runtime-api-stats-and-logs
title: "The runtime API, statistics and logs"
summary: "Drive HAProxy from its stats socket: read show info, show stat and show servers state, change a weight, drain a server, put it in maintenance and bring it back without touching the configuration, then keep those changes across a reload with a server-state file, where nginx edits the file and reloads, or needs NGINX Plus's API. Look at requests in flight with show sess and at malformed requests with show errors, serve the stats page and the built-in Prometheus exporter beside nginx's stub_status, read every field of an HTTP log line with its five timers and its termination state, and summarise a log with halog."
minutes: 40
objectives:
  - "Explain the stats socket's levels and send it commands with nc"
  - "Read show info, show stat and show servers state"
  - "Change a weight, drain a server, put it in maintenance and enable it at run time, and compare with nginx's reload and NGINX Plus's API"
  - "Keep run-time changes across a reload with server-state-file and load-server-state-from-file"
  - "List requests in flight with show sess and captured protocol errors with show errors"
  - "Serve the stats page and the Prometheus exporter, and compare with stub_status"
  - "Read every field of an httplog line, its timers and its termination state, and summarise a log with halog"
sources:
  - title: "HAProxy 3.2 management guide"
    url: https://docs.haproxy.org/3.2/management.html
  - title: "HAProxy 3.2 configuration manual"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "HAProxy 3.2 source: the Prometheus exporter's README"
    url: https://git.haproxy.org/?p=haproxy-3.2.git;a=blob_plain;f=addons/promex/README;hb=HEAD
  - title: "HAProxy 3.2 source: halog"
    url: https://git.haproxy.org/?p=haproxy-3.2.git;a=blob_plain;f=admin/halog/halog.c;hb=HEAD
  - title: "nginx: ngx_http_stub_status_module"
    url: https://nginx.org/en/docs/http/ngx_http_stub_status_module.html
  - title: "nginx: ngx_http_api_module (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_api_module.html
---

## The stats socket

Every lesson so far has used the line `stats socket /home/learner/lab/hap/admin.sock mode 600 level admin`. It opens HAProxy's **runtime API**, a command line on a Unix socket (or a TCP port, which you would bind to localhost only). Its **level** sets what a connection may do: **`user`** reads statistics and information, **`operator`** may also clear counters and see errors and sessions, and **`admin`**, the default, may change servers, weights, tables and maps. The socket file's **`mode`** and owner decide who may connect at all.

open-source nginx has no counterpart. Its control API, since 1.31.5, reloads and lists processes ([[reloads-and-upgrades]]); changing a server in an upstream means editing the file and reloading. NGINX Plus's API module does at run time much of what this lesson does.

Start two back ends and HAProxy with health checks:

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
```

```sh runnable
mkdir -p ~/lab/hap
cat > ~/lab/hap/haproxy.cfg <<'EOF'
global
    nbthread 2
    stats socket /home/learner/lab/hap/admin.sock mode 600 level admin
    stats timeout 2m
    log stdout format raw local0

defaults
    mode http
    log global
    option httplog
    option dontlognull
    timeout connect 5s
    timeout client 30s
    timeout server 30s

frontend web
    bind :8280
    default_backend be_app

backend be_app
    balance roundrobin
    option httpchk GET /health
    http-check expect status 200
    default-server check inter 1s fall 2 rise 2
    server app1 127.0.0.1:8081
    server app2 127.0.0.1:8082
EOF
cat > ~/lab/hap/reload <<'EOF'
#!/bin/sh
# Check ~/lab/hap/haproxy.cfg, reload nlab's HAProxy, and wait until the master reports the result
log=/var/lib/nlab/log/haproxy.log
n=$(grep -cE 'Loading success|Failed to load worker' "$log")
haproxy -c -f /home/learner/lab/hap/haproxy.cfg || exit 1
kill -USR2 "$(cat /var/lib/nlab/run/haproxy.pid)"
i=0
until [ "$(grep -cE 'Loading success|Failed to load worker' "$log")" -gt "$n" ] || [ $i -ge 40 ]; do
    i=$((i+1)); sleep 0.25
done
grep -E 'Loading success|Failed to load worker' "$log" | tail -n 1
EOF
chmod +x ~/lab/hap/reload
```

```console runnable
$ nlab start haproxy ~/lab/hap/haproxy.cfg
haproxy runs /home/learner/lab/hap/haproxy.cfg, listening on 8280
$ echo 'help' | nc -w 5 -U ~/lab/hap/admin.sock | head -n 5
The following commands are valid at this level:
  abort ssl ca-file <cafile>              : abort a transaction for a CA file
  abort ssl cert <certfile>               : abort a transaction for a certificate file
  abort ssl crl-file <crlfile>            : abort a transaction for a CRL file
  add acl [@<ver>] <acl> <pattern>        : add an acl entry
```
<!-- capture: the first lines of the help; the list depends on the level and the version -->

**`help`** lists every command allowed at this level. Each `echo 'COMMAND' | nc -U SOCKET` opens a connection, sends one line and prints the answer; several commands go on one line separated by `;`. Interactively, `nc -U ~/lab/hap/admin.sock`, then `prompt` and Enter, keeps the connection open with a `>` prompt until `quit`. Most servers use `socat` for the same; both talk plain text.

## Reading: show info, show stat, show servers state

```console runnable
$ echo 'show info' | nc -w 5 -U ~/lab/hap/admin.sock | grep -E '^(Version|Nbthread|Uptime|CurrConns|CumReq|Stopping):'
Version: 3.2.25-0ubuntu0.26.04.2
Nbthread: 2
Uptime: 0d 0h00m14s
CurrConns: 0
CumReq: 1
Stopping: 0
```
<!-- capture: the version and two threads; the uptime and CumReq vary -->

**`show info`** describes the process: **`Version`**, **`Nbthread`**, **`Uptime`**, **`CurrConns`** (connections open now), **`CumReq`** (requests since start; this one counts), and **`Stopping`**, 1 in an old worker that is finishing after a reload. It has about sixty more lines: limits, memory, rates, TLS counters. nginx's nearest view is `stub_status`, later in this lesson.

**`show stat`**, from the second lesson, gives the per-proxy and per-server counters as CSV. The one this lesson adds is **`show servers state`**, the server table in the form HAProxy can load back:

```console runnable
$ echo 'show servers state be_app' | nc -w 5 -U ~/lab/hap/admin.sock | cut -d' ' -f1-9
1
# be_id be_name srv_id srv_name srv_addr srv_op_state srv_admin_state srv_uweight
3 be_app 1 app1 127.0.0.1 2 0 1 1
3 be_app 2 app2 127.0.0.1 2 0 1 1
```
<!-- capture: the format version 1, then both servers with op state 2, admin state 0 and weights 1 1; be_id may differ -->

The first line, **`1`**, is the format version; the header follows with `#`. The `cut` keeps the first nine fields; the rest are about checks, the server's port and its name in DNS:

- **`be_id be_name srv_id srv_name srv_addr`**: the backend's and server's numeric ids and names, and the server's address.
- **`srv_op_state`**: what the checks say: **`0`** stopped (down), **`1`** starting (in slow start), **`2`** running, **`3`** stopping.
- **`srv_admin_state`**: what an administrator said, as a bit mask: **`0x01`** forced into maintenance, **`0x04`** in maintenance by the configuration (the `disabled` keyword), **`0x08`** forced into drain, and others for states inherited from a tracked server or from DNS.
- **`srv_uweight srv_iweight`**: the weight now and the weight in the configuration.

## Changing servers at run time

Give app1 three times the weight:

```console runnable
$ echo 'set weight be_app/app1 3' | nc -w 5 -U ~/lab/hap/admin.sock
$ echo 'get weight be_app/app1' | nc -w 5 -U ~/lab/hap/admin.sock
3 (initial 1)
$ for k in 1 2 3 4 5 6 7 8; do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' http://example.test:8280/; done | sort | uniq -c
      6 app1
      2 app2
```
<!-- capture: six to two -->

**`set weight BACKEND/SERVER WEIGHT`** answers nothing when it works; a percentage, `50%`, is relative to the configured weight. **`get weight`** shows the current and the configured weight. Now take app2 out the gentle way, by **draining** it:

```console runnable
$ echo 'set server be_app/app2 state drain' | nc -w 5 -U ~/lab/hap/admin.sock
$ for k in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w '%header{x-app} ' http://example.test:8280/; done; echo
app1 app1 app1 app1
$ echo 'show stat be_app 4 -1' | nc -w 5 -U ~/lab/hap/admin.sock | cut -d, -f2,18,37
svname,status,check_status
app1,UP,L7OK
app2,DRAIN,L7OK
$ echo 'show servers state be_app' | nc -w 5 -U ~/lab/hap/admin.sock | awk '$4=="app2"{print "op", $6, "admin", $7}'
op 2 admin 8
```
<!-- capture: no request reaches app2; its status is DRAIN, its checks still pass, admin state 8 -->

**`set server ... state drain`** removes the server from load balancing while its health checks go on and requests already bound to it, by a cookie or a stick table, still reach it; connections in progress finish. That is how you take a server out for a deploy: drain, wait until `show stat` shows its `scur` (current sessions, field 5) at 0, then work on it. The admin state is **`8`**, `0x08`, forced drain. The other states:

- **`set server be_app/app2 state maint`**, or **`disable server be_app/app2`**: maintenance. No traffic at all, persistent or not, and the checks stop. Connections in progress still finish, unless **`shutdown sessions server be_app/app2`** cuts them.
- **`set server be_app/app2 state ready`**, or **`enable server be_app/app2`**: back to normal; the checks decide if it is up.

The log records each change:

```console runnable
$ echo 'set server be_app/app2 state maint' | nc -w 5 -U ~/lab/hap/admin.sock
$ echo 'set server be_app/app2 state ready' | nc -w 5 -U ~/lab/hap/admin.sock
$ grep -v WARNING /var/lib/nlab/log/haproxy.log | grep 'be_app/app2'
Server be_app/app2 enters drain state. 1 active and 0 backup servers online. 0 sessions requeued, 0 total in queue.
Server be_app/app2 is going DOWN for maintenance. 1 active and 0 backup servers left. 0 sessions active, 0 requeued, 0 remaining in queue.
Server be_app/app2 is UP/READY (leaving forced maintenance).
```
<!-- capture: the drain, maintenance and ready messages; the server counts in the drain line may differ -->

Each message comes twice in nlab's log, once as a `[WARNING]` on standard error and once as a log line; `grep -v WARNING` keeps the log lines. `state maint` clears the drain flag as it sets maintenance, so `state ready` has only maintenance to undo, and the last line says `UP/READY`: up by its checks, ready by its administrator.

More commands change servers without a reload: **`set server be_app/app2 addr 127.0.0.1 port 8083`** points a server at another address, **`add server be_app/app3 127.0.0.1:8083`** adds one (it starts in maintenance until `enable server`), and **`del server`** removes one that is in maintenance with no connections. With them, service discovery tools manage HAProxy's servers without ever touching its file; the Data Plane API, a separate HAProxy program, wraps them in REST.

On nginx, each of these is an edit and a reload. `weight=3`, `down` and, open source since 1.29.6, **`drain`** are `server` parameters ([[health-failover-and-affinity]]); `resolve` with a `resolver` follows DNS changes without a reload. Changing servers through an API is NGINX Plus's `ngx_http_api_module`, where `PATCH /api/10/http/upstreams/apps/servers/1` with `{"drain": true}` does what `state drain` does here.

## Keeping changes across a reload

Reload HAProxy now, and the weight and the states are gone:

```console runnable
$ echo 'set server be_app/app2 state drain' | nc -w 5 -U ~/lab/hap/admin.sock
$ ~/lab/hap/reload
[NOTICE]   (4120) : Loading success.
$ echo 'show servers state be_app' | nc -w 5 -U ~/lab/hap/admin.sock | awk '$1 !~ /^#/ && NF > 2 {print $4, "admin", $7, "weight", $8}'
app1 admin 0 weight 1
app2 admin 0 weight 1
```
<!-- capture: both servers back to admin state 0 and weight 1 -->

The new worker built its servers from the file. To keep run-time changes, save the state before the reload and have the new worker load it:

```console runnable
$ sed -i 's/^    stats timeout 2m$/&\n    server-state-file \/home\/learner\/lab\/hap\/state/' ~/lab/hap/haproxy.cfg
$ sed -i 's/^    option dontlognull$/&\n    load-server-state-from-file global/' ~/lab/hap/haproxy.cfg
$ echo 'show servers state' | nc -w 5 -U ~/lab/hap/admin.sock > ~/lab/hap/state && ~/lab/hap/reload
[NOTICE]   (4120) : Loading success.
$ echo 'set server be_app/app2 state drain' | nc -w 5 -U ~/lab/hap/admin.sock
$ echo 'show servers state' | nc -w 5 -U ~/lab/hap/admin.sock > ~/lab/hap/state && ~/lab/hap/reload
[NOTICE]   (4120) : Loading success.
$ echo 'show servers state be_app' | nc -w 5 -U ~/lab/hap/admin.sock | awk '$1 !~ /^#/ && NF > 2 {print $4, "admin", $7, "weight", $8}'
app1 admin 0 weight 1
app2 admin 8 weight 1
```
<!-- capture: app2 keeps admin state 8 after the reload -->

- **`server-state-file /home/learner/lab/hap/state`** in `global` names the file.
- **`load-server-state-from-file global`** in `defaults` makes every backend read its servers' state from that file at start-up; `local` would read a file per backend.
- **`show servers state`** with no backend dumps every backend, in the format the file needs.

The first reload only turned the feature on; the second carried the drain over. HAProxy does not write the file itself: something must dump it before every reload. Ubuntu's systemd unit does not, so a server that relies on it adds the dump to its deploy script, or an `ExecReload=` line. nginx needs none of this: its state is in its files, and a reload keeps its shared zones.

## Requests in flight and broken requests

**`show sess`** lists every stream, a request with its connections, in the worker. Start a slow request in the background and look at it:

```console runnable
$ ( curl -sS -m 10 -o /dev/null 'http://example.test:8280/slow?s=4' & )
$ i=0; until echo 'show sess' | nc -w 5 -U ~/lab/hap/admin.sock | grep -q 'fe=web' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.1; done
$ echo 'show sess' | nc -w 5 -U ~/lab/hap/admin.sock | grep -o 'src=[^ ]* fe=[^ ]* be=[^ ]* srv=[^ ]*'
src=127.0.0.1:52610 fe=web be=be_app srv=app1
src=unix:1 fe=GLOBAL be=<NONE> srv=<none>
```
<!-- capture: the slow request with its frontend, backend and server, and the CLI's own stream; the port and the order of the two lines vary -->

The parentheses with `&` run curl in the background of a subshell, so the shell prints no job number. Each line of `show sess` starts with the stream's address and carries much more, timers, buffer flags, file descriptors; `grep -o` keeps the client, frontend, backend and server. The second stream is the CLI command itself, on the internal `GLOBAL` frontend. **`show sess ADDRESS`** dumps one stream in full, and **`shutdown session ADDRESS`** kills it.

**`show errors`** keeps, per proxy, the last request and the last response that broke the HTTP/1 rules, byte for byte. Send a header whose name has a space in it:

```console runnable
$ printf 'GET / HTTP/1.1\r\nHost: example.test\r\nBad Header: 1\r\nConnection: close\r\n\r\n' | nc -w 5 127.0.0.1 8280 | head -n 1
HTTP/1.1 400 Bad request
$ echo 'show errors' | nc -w 5 -U ~/lab/hap/admin.sock | grep -E 'invalid request|error at position|Bad Header'
[18/Nov/2026:11:02:41.207] frontend web (#2): invalid request
  len 72, wraps at 16336, error at position 39
  00036  Bad Header: 1\r\n
```
<!-- capture: the 400, the invalid request event for frontend web, the position of the space and the offending line; positions and numbers may differ -->

`printf` writes the request with real `\r\n` line ends and `nc` sends it to port 8280. HAProxy refused it with **400** and kept a copy: when, which frontend, and **`error at position 39`**, the byte that broke the rule: the space after `Bad`, counting from 0 at the start of the request. Every line of the copy starts with the offset of its first byte, `00036` for the bad header line. This is how you find out why a client's requests fail when the client cannot tell you. nginx logs a refused request as one line in the error log, at level `info`, without the bytes ([[troubleshooting]]).

## The stats page and the Prometheus exporter

HAProxy serves its statistics over HTTP too, from any proxy with `stats enable`, and its Prometheus exporter is a *service* that an `http-request` rule hands requests to. Add a frontend for both, on the loopback address only:

```sh runnable
cat >> ~/lab/hap/haproxy.cfg <<'EOF'

frontend stats
    bind 127.0.0.1:8281
    http-request use-service prometheus-exporter if { path /metrics }
    stats enable
    stats uri /stats
    stats refresh 10s
    stats admin if LOCALHOST
EOF
```

- **`bind 127.0.0.1:8281`**: only this machine can reach it. A public stats page would need **`stats auth USER:PASSWORD`** and TLS.
- **`http-request use-service prometheus-exporter if { path /metrics }`** answers `/metrics` with the exporter instead of a backend.
- **`stats enable`** and **`stats uri /stats`** serve the HTML page at `/stats`; **`stats refresh 10s`** makes the browser reload it every ten seconds.
- **`stats admin if LOCALHOST`** adds buttons to the page that drain, disable and enable servers, for requests from `127.0.0.0/8`; `LOCALHOST` is one of HAProxy's predefined ACLs.

```console runnable
$ ~/lab/hap/reload
[NOTICE]   (4120) : Loading success.
$ curl -sS -m 10 http://127.0.0.1:8281/stats | grep -o '<title>[^<]*'
<title>Statistics Report for HAProxy
$ curl -sS -m 10 'http://127.0.0.1:8281/stats;csv' | cut -d, -f1,2,18 | head -n 6
# pxname,svname,status
web,FRONTEND,OPEN
be_app,app1,UP
be_app,app2,DRAIN
be_app,BACKEND,UP
stats,FRONTEND,OPEN
```
<!-- capture: the page title, and the CSV with web, both servers (app2 still draining from the state file), the backend and stats -->

The page is one table per proxy: sessions, bytes, errors, each server's state, check result and weight, in colour. **`;csv`** after the URI returns the same CSV as `show stat`, which is how monitoring scripts read it without the socket. Then the exporter:

```console runnable
$ curl -sS -m 10 'http://127.0.0.1:8281/metrics?metrics=haproxy_server_status' | grep 'state="UP"\|state="DRAIN"'
haproxy_server_status{proxy="be_app",server="app1",state="UP"} 1
haproxy_server_status{proxy="be_app",server="app2",state="UP"} 0
haproxy_server_status{proxy="be_app",server="app1",state="DRAIN"} 0
haproxy_server_status{proxy="be_app",server="app2",state="DRAIN"} 1
$ curl -sS -m 10 'http://127.0.0.1:8281/metrics?scope=backend' | grep '^haproxy_backend_active_servers'
haproxy_backend_active_servers{proxy="be_app"} 1
```
<!-- capture: one status line per server and state with 1 on the current one; one active server while app2 drains; the label order may differ -->

**`haproxy_server_status`** has one line per server and possible state, set to 1 for the current one, the shape Prometheus queries like. **`?metrics=NAME`** limits the output to named metrics and **`?scope=backend`** to one scope (`global`, `frontend`, `backend`, `server`, `listener`, `sticktable`); without them the exporter prints every metric of every proxy and server. **`haproxy_backend_active_servers`** counts servers taking traffic: the draining app2 is not one. The exporter is a build option upstream; Ubuntu's package has it, as `haproxy -vv` showed in the first lesson.

Compare nginx. Open source has [[observability]]'s **`stub_status`**, seven numbers for the whole server:

```sh runnable
sudo tee /etc/nginx/conf.d/status.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name admin.example.test;

    location = /nginx_status {
        stub_status;
        allow 127.0.0.1;
        deny all;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
$ i=0; until curl -sS -m 10 http://admin.example.test/nginx_status 2>/dev/null | grep -q '^Active'; do i=$((i+1)); [ $i -ge 40 ] && break; sleep 0.25; done
$ curl -sS -m 10 http://admin.example.test/nginx_status
Active connections: 1
server accepts handled requests
 12 12 15
Reading: 0 Writing: 1 Waiting: 0
```
<!-- capture: the four lines of stub_status; the numbers vary -->

Connections and requests for the whole nginx, nothing per upstream or per server; `prometheus-nginx-exporter` turns these into metrics. Per-server state, response codes and timings are NGINX Plus's API, or are computed from the access log, as [[observability]] does. HAProxy gives them all, per frontend, backend and server, in its open-source program.

## Reading a log line

Make a quick request and a slow one, then read their lines:

```console runnable
$ curl -sS -m 10 -o /dev/null http://example.test:8280/; curl -sS -m 10 -o /dev/null 'http://example.test:8280/slow?s=1'
$ grep '"GET /' /var/lib/nlab/log/haproxy.log | tail -n 2
127.0.0.1:52700 [18/Nov/2026:11:05:12.031] web be_app/app1 0/0/0/1/1 200 341 - - ---- 1/1/1/1/0 0/0 "GET / HTTP/1.1"
127.0.0.1:52702 [18/Nov/2026:11:05:12.049] web be_app/app1 0/0/0/1002/1002 200 349 - - ---- 1/1/1/1/0 0/0 "GET /slow?s=1 HTTP/1.1"
```
<!-- capture: two lines in the httplog format; the ports, times, byte counts, connection counts and server vary -->

`option httplog` uses the format `%ci:%cp [%tr] %ft %b/%s %TR/%Tw/%Tc/%Tr/%Ta %ST %B %CC %CS %tsc %ac/%fc/%bc/%sc/%rc %sq/%bq %hr %hs %{+Q}r`, field by field:

| Field | Here | Meaning |
| --- | --- | --- |
| `%ci:%cp` | `127.0.0.1:52702` | client address and port |
| `[%tr]` | `[18/Nov/2026:11:05:12.049]` | when the request started, to the millisecond |
| `%ft` | `web` | frontend (followed by `~` on a TLS listener) |
| `%b/%s` | `be_app/app1` | backend and server; `<NOSRV>` if none was assigned |
| `%TR` | `0` | ms to receive the full request headers |
| `%Tw` | `0` | ms waiting in queues |
| `%Tc` | `0` | ms to connect to the server; `-1` if it never connected |
| `%Tr` | `1002` | ms from the connection to the server being up to the server's full response headers: mostly its think time |
| `%Ta` | `1002` | ms the whole request was active, to the last byte of the response |
| `%ST` | `200` | status sent to the client |
| `%B` | `349` | bytes sent to the client, headers included |
| `%CC %CS` | `- -` | captured request and response cookies (`capture cookie`), `-` if none |
| `%tsc` | `----` | termination state, below |
| `%ac/%fc/%bc/%sc/%rc` | `1/1/1/1/0` | connections at that moment in the process, the frontend, the backend and on the server, then retries (`+N` if redispatched) |
| `%sq/%bq` | `0/0` | requests ahead of this one in the server's and the backend's queue |
| `%hr %hs` | (absent) | captured request and response headers (`http-request capture`), printed in braces when configured |
| `%{+Q}r` | `"GET /slow?s=1 HTTP/1.1"` | the request line, quoted |

A timer of `-1` means that phase never happened. The **termination state** says how the request ended, in four characters. The first is who ended it: **`-`** normal, **`C`** the client aborted, **`S`** the server aborted or refused, **`P`** HAProxy refused it (a `deny` rule, a limit, a security check), **`L`** HAProxy answered it itself (the stats page, a `return`), **`c`** and **`s`** a client-side or server-side timeout, **`D`** and **`U`** a server going down or up, **`K`** killed by an administrator, **`R`** a resource ran out. The second is in which phase: **`R`** waiting for the request, **`Q`** in the queue, **`C`** connecting, **`H`** waiting for the response headers, **`D`** sending data, **`L`** the last data, **`-`** normal. The last two are about the persistence cookie: what the client sent (`N` none, `V` valid, `I` invalid, `D` for a server that is down) and what HAProxy did (`I` inserted, `U` updated, `-` nothing). The lessons have shown `SC--` (refused connection), `sQ--` (queue timeout), and a deny gives `PR--`.

nginx records the same facts in two places. The access log carries what [[observability]] added to it: `$upstream_addr`, `$upstream_status`, `$upstream_connect_time`, `$upstream_header_time`, `$upstream_response_time` and `$request_time`, which are HAProxy's `%s`, `%Tc`, `%Tr` and `%Ta`; how a request ended is a status of its own, 499 when the client closed, 502 or 504 for the upstream, and the reason is in the error log. HAProxy puts it all in one line, with the reason coded in four characters.

**`halog`**, installed with HAProxy, summarises such logs quickly. It expects syslog lines, which start with five fields (month, day, time, host, program) before the client address; nlab's raw lines have none, so **`-s -4`** shifts the fields by four. `grep '] web '` keeps the request lines of the frontend `web`, and drops the start-up and server messages and the stats frontend's lines:

```console runnable
$ grep '] web ' /var/lib/nlab/log/haproxy.log | halog -q -s -4 -st
200 23
400 1
$ grep '] web ' /var/lib/nlab/log/haproxy.log | halog -q -s -4 -srv
#srv_name 1xx 2xx 3xx 4xx 5xx other tot_req req_ok pct_ok avg_ct avg_rt
be_app/app1 0 17 0 0 0 0 17 17 100.0 0 120
be_app/app2 0 6 0 0 0 0 6 6 100.0 0 1
web/<NOSRV> 0 0 0 1 0 0 1 0 0.0 0 0
```
<!-- capture: requests per status with the one 400, and per server with the 400 under web/<NOSRV>; the counts and averages depend on what was run -->

**`-st`** counts requests per status: the 400 is the broken request from `show errors`. **`-srv`** counts per server, with the requests whose timers were all set (`req_ok`) and the average connect and response times; the 400 never had a server, so it shows as `web/<NOSRV>`, the frontend standing in for the backend. **`-tc`** counts per termination state, and **`-q`** drops the summary on standard error. [[troubleshooting]] uses `halog` to find the slow requests in a big log.

```mistakes
- **Opening the stats socket at level admin to everyone.** Anyone who can write to it can drain servers and clear tables; keep the file's mode and owner tight, and use `level user` for monitoring.
- **Expecting run-time changes to survive a reload.** They are gone unless a `server-state-file` is dumped before the reload and loaded with `load-server-state-from-file`.
- **Draining and stopping at once.** `drain` keeps connections in progress; wait until the server's current sessions are 0 before you stop it.
- **Publishing the stats page on a public address.** Without `stats auth` it shows every back end; with `stats admin` it lets visitors change them.
- **Reading `-1` in a log timer as a fast request.** It means that phase never happened; look at the termination state for why.
```

## Practice

```quiz
id: rt-levels
question: "A monitoring agent only needs to read statistics from the stats socket. Which level should its socket have?"
options:
  - text: "`level user`"
    correct: true
  - "`level operator`"
  - "`level admin`"
  - "`mode 666`"
explain: "operator adds clearing counters and viewing sessions and errors; admin adds changing servers, weights and tables."
```

```quiz
id: rt-drain
question: "What does `set server be_app/app2 state drain` do?"
options:
  - "It stops app2's health checks and cuts its connections"
  - text: "It takes app2 out of load balancing; checks continue, connections in progress finish, and requests bound to app2 by a cookie or stick table still reach it"
    correct: true
  - "It sets app2's weight to 0 in the configuration file"
  - "It restarts app2"
explain: "state maint stops all traffic and the checks; shutdown sessions server cuts the connections."
```

```quiz
id: rt-state-file
question: "You set a weight at run time, then reload. What keeps the weight?"
options:
  - "Nothing is needed; a reload keeps run-time changes"
  - text: "`server-state-file` in global, `load-server-state-from-file global` in defaults, and `show servers state` written to that file before the reload"
    correct: true
  - "A peers section"
  - "`stats timeout 0`"
explain: "HAProxy does not write the state file itself; the reload procedure must dump it first."
```

```quiz
id: rt-timers
question: "A log line shows `0/0/-1/-1/3002 503` and termination state `SC--`. Which statement fits?"
options:
  - "The server answered slowly with a 503"
  - text: "HAProxy never connected to the server (Tc is -1) and gave up after about three seconds of refused connections"
    correct: true
  - "The client closed the connection while connecting"
  - "The request waited three seconds in the queue"
explain: "S is the server side, C the connect phase; Tw, the second timer, would show queue time."
```

```quiz
id: rt-stub-status
question: "What does nginx's stub_status report that compares with HAProxy's show stat?"
options:
  - "Per-server states and response codes"
  - text: "Only totals for the whole nginx: active connections, accepts, handled, requests, and reading, writing, waiting"
    correct: true
  - "Per-upstream queue lengths"
  - "Health check results"
explain: "Per-upstream and per-server metrics are NGINX Plus's API, or come from the access log."
```

```command
id: rt-halog-cmd
question: "After `grep '] web ' /var/lib/nlab/log/haproxy.log |`, type the halog command that counts requests per termination state in nlab's raw log lines, without the summary on standard error."
accept:
  - "halog -q -s -4 -tc"
  - "halog -s -4 -q -tc"
  - "halog -q -tc -s -4"
  - "halog -tc -q -s -4"
  - "halog -s -4 -tc -q"
  - "halog -tc -s -4 -q"
placeholder: halog …
```

```task
id: rt-drain-weight
title: Drain and weigh servers without a reload
goal: |
  The setup started `app1` and `app2` and HAProxy from `/home/learner/lab/hap/haproxy.cfg` (backend `be_app`, both servers with weight 1), with its stats socket at `/home/learner/lab/hap/admin.sock`.

  **Without editing the configuration and without reloading**, using only the runtime API:

  - set `app1`'s weight to **2**;
  - put `app2` in **drain**, so new requests go only to app1 while app2 stays reachable for clients bound to it.
hints:
  - "`echo 'set weight be_app/app1 2' | nc -U ~/lab/hap/admin.sock`"
  - "`echo 'set server be_app/app2 state drain' | nc -U ~/lab/hap/admin.sock`"
  - "`get weight` and `show servers state be_app` show the result."
setup: |
  nlab backends 2 > /dev/null
  @include shared/hap-base.sh
checks:
  - name: app1's weight is 2 at run time, 1 in the configuration
    run: |
      echo 'get weight be_app/app1' | nc -w 5 -U /home/learner/lab/hap/admin.sock 2>&1
    expect: 2 (initial 1)
    within: 30
  - name: app2 is forced into drain
    run: |
      echo 'show servers state be_app' | nc -w 5 -U /home/learner/lab/hap/admin.sock 2>&1 | awk '$4=="app2"{print "app2 admin state", $7}'
    expect: app2 admin state 8
    within: 30
  - name: New requests reach only app1
    run: |
      for k in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null -w '%header{x-app} ' http://example.test:8280/ 2>&1; done; echo
    expect: app1 app1 app1 app1 app1 app1
    within: 30
solution: |
  echo 'set weight be_app/app1 2' | nc -w 5 -U ~/lab/hap/admin.sock
  echo 'set server be_app/app2 state drain' | nc -w 5 -U ~/lab/hap/admin.sock
```

```task
id: rt-stats-frontend
title: Serve the stats page and Prometheus metrics
goal: |
  The setup started `app1` and `app2` and HAProxy from `/home/learner/lab/hap/haproxy.cfg`. `~/lab/hap/reload` checks and reloads it.

  Add a frontend that listens on **127.0.0.1:8281 only** and serves:

  - the statistics page at **`/stats`**, with its CSV at `/stats;csv`;
  - HAProxy's Prometheus exporter at **`/metrics`**.

  Reload HAProxy so it serves both.
hints:
  - "`frontend stats`, `bind 127.0.0.1:8281`, `stats enable`, `stats uri /stats`."
  - "`http-request use-service prometheus-exporter if { path /metrics }`."
  - "Append the frontend with `cat >> ~/lab/hap/haproxy.cfg <<'EOF'`, then `~/lab/hap/reload`."
setup: |
  nlab backends 2 > /dev/null
  @include shared/hap-base.sh
checks:
  - name: Port 8281 listens on the loopback address only
    run: |
      out=$(ss -Hltn '( sport = :8281 )' | awk '{print $4}' | sort -u | xargs)
      echo "${out:-nothing listens on port 8281}"
    expect: 127.0.0.1:8281
    within: 30
  - name: /stats serves the statistics page and its CSV
    run: |
      curl -sS -m 10 http://127.0.0.1:8281/stats 2>&1 | grep -o '<title>Statistics Report for HAProxy' || echo "no stats page at /stats"
      curl -sS -m 10 'http://127.0.0.1:8281/stats;csv' 2>&1 | head -n 1 | cut -d, -f1-2
    expect: |
      <title>Statistics Report for HAProxy
      # pxname,svname
    within: 30
  - name: /metrics serves Prometheus metrics for be_app
    run: |
      curl -sS -m 10 'http://127.0.0.1:8281/metrics?scope=backend' 2>&1 | grep '^haproxy_backend_active_servers{proxy="be_app"}' || echo "no haproxy_backend_active_servers for be_app at /metrics"
    expect: 'haproxy_backend_active_servers{proxy="be_app"} 2'
    within: 30
solution: |
  cat >> ~/lab/hap/haproxy.cfg <<'EOF'

  frontend stats
      bind 127.0.0.1:8281
      http-request use-service prometheus-exporter if { path /metrics }
      stats enable
      stats uri /stats
      stats refresh 10s
  EOF
  ~/lab/hap/reload
```
