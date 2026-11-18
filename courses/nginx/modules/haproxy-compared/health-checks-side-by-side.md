---
id: health-checks-side-by-side
title: "Health checks side by side"
summary: "Put nginx and HAProxy in front of the same two back ends and break one. A stopped server costs HAProxy a 503 after three retries where nginx quietly tries the next server, until option redispatch moves the retry; a sick server that still answers keeps getting nginx's traffic while HAProxy's active checks, option httpchk with http-check expect and check, inter, fall and rise, take it out. Read the state changes in HAProxy's log and in show stat, and map observe, error-limit, on-error and backup to nginx's max_fails, fail_timeout and backup."
minutes: 40
objectives:
  - "Explain why a stopped server costs HAProxy a 503 without checks while nginx retries the next server, and fix it with option redispatch"
  - "Turn on HTTP health checks with option httpchk, http-check expect, check, inter, fall and rise"
  - "Watch a sick back end leave HAProxy's rotation while open-source nginx keeps sending to it, and say what NGINX Plus adds"
  - "Read a server's state in HAProxy's log and in show stat"
  - "Map observe, error-limit, on-error and backup to nginx's max_fails, fail_timeout and backup"
sources:
  - title: "HAProxy 3.2 configuration manual"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "HAProxy 3.2 management guide"
    url: https://docs.haproxy.org/3.2/management.html
  - title: "HAProxy documentation: health checks"
    url: https://www.haproxy.com/documentation/haproxy-configuration-tutorials/reliability/health-checks/
  - title: "nginx: ngx_http_upstream_module"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
  - title: "nginx: ngx_http_proxy_module, proxy_next_upstream"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_next_upstream
  - title: "nginx: ngx_http_upstream_hc_module (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_hc_module.html
---

## Two balancers on the same back ends

[[health-failover-and-affinity]] taught the two ways a balancer learns that a server is down: *passively*, by failing real requests to it, and *actively*, by asking it on a timer. Open-source nginx does only the first; NGINX Plus adds the second. HAProxy has had active checks in its open-source program from the start, and that is the clearest difference between the two. Build both balancers over the same two back ends and break one.

Start the back ends, and write the HAProxy configuration of the last lesson with one backend of two servers, plus the reload helper:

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

**`balance roundrobin`** takes the servers in turn, as nginx does by default; the next lesson compares the algorithms. Now nginx, for the name `api.example.test` on port 80, with an `upstream` group whose state lives in a shared `zone` so that every worker sees the same failures:

```sh runnable
sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
upstream apps {
    zone apps 64k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}

server {
    listen 80;
    server_name api.example.test;

    location / {
        proxy_pass http://apps;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    }
}
EOF
```

Start HAProxy, apply nginx's file, and wait until nginx answers from a back end:

```console runnable
$ nlab start haproxy ~/lab/hap/haproxy.cfg
haproxy runs /home/learner/lab/hap/haproxy.cfg, listening on 8280
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
$ i=0; until [ -n "$(curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://api.example.test/ 2>/dev/null)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for u in http://api.example.test/ http://api.example.test:8280/; do echo "$u"; for k in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w '  %{http_code} %header{x-app}\n' "$u"; done; done
http://api.example.test/
  200 app1
  200 app2
  200 app1
  200 app2
http://api.example.test:8280/
  200 app1
  200 app2
  200 app1
  200 app2
```
<!-- capture: both alternate between app1 and app2; which one comes first may differ -->

Before the reload, `api.example.test` on port 80 reached the stock `localhost` server, which has no `X-App` header, so the poll waits until the header appears. Both balancers alternate.

## A stopped server, without checks

Stop app2, the way a crashed process or a host that went away looks to a balancer: its port refuses connections.

```console runnable
$ nlab kill app2
app2 stopped
$ for k in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-app}\n' http://api.example.test/; done
200 app1
200 app1
200 app1
200 app1
```

nginx answered every request from app1. Its error log says how:

```console runnable
$ grep -E 'Connection refused|temporarily disabled' /var/log/nginx/error.log | tail -n 2
2026/11/18 10:20:14 [error] 53#53: *21 connect() failed (111: Connection refused) while connecting to upstream, client: 127.0.0.1, server: api.example.test, request: "GET / HTTP/1.1", upstream: "http://127.0.0.1:8082/", host: "api.example.test"
2026/11/18 10:20:14 [warn] 53#53: *21 upstream server temporarily disabled while connecting to upstream, client: 127.0.0.1, server: api.example.test, request: "GET / HTTP/1.1", upstream: "http://127.0.0.1:8082/", host: "api.example.test"
```
<!-- capture: an error line for the refused connection to 8082 and a warn line that disabled it; times, PIDs and the connection number vary -->

The first request that picked 127.0.0.1:8082 failed to connect. Because `proxy_next_upstream` defaults to `error timeout`, nginx passed the same request to the next server, and the client saw a 200. The failure also counted against the server: with the defaults `max_fails=1` and `fail_timeout=10s`, one failure within 10 seconds makes nginx skip the server for the next 10 seconds, the **`temporarily disabled`** warning. After that it tries one request on it again. This is nginx's passive check, and for a server that refuses connections it works without any configuration.

Now HAProxy:

```console runnable
$ for k in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-app}\n' http://api.example.test:8280/; done
200 app1
503 
200 app1
503 
```
<!-- capture: every second request is a 503 with no X-App header, each taking about three seconds -->

Every second request failed, slowly, with HAProxy's own 503. Without checks HAProxy has no idea app2 is gone, so round robin keeps choosing it, and HAProxy does what its manual says for a failed connection: **`retries`**, 3 by default, more attempts **on the same server**, each after a pause of `min(timeout connect, 1s)`, one second here, so as not to hammer a server that is restarting. After three seconds of refused connections, it gives up with a 503. The log line says all of that:

```console runnable
$ grep ' 503 ' /var/lib/nlab/log/haproxy.log | tail -n 1
127.0.0.1:52314 [18/Nov/2026:10:21:07.418] web be_app/app2 0/0/-1/-1/3002 503 217 - - SC-- 1/1/0/0/3 0/0 "GET / HTTP/1.1"
```
<!-- capture: be_app/app2, a -1 connect time, status 503, termination state SC-- and 3 retries; the times, client port and byte count vary -->

This is the `option httplog` format; the fifth lesson reads every field. For now:

- **`web be_app/app2`**: frontend, then backend and server.
- **`0/0/-1/-1/3002`**: the timers in milliseconds. The third, the time to connect to the server, is **`-1`**: it never connected. The last is the whole request, about three seconds.
- **`503 217`**: the status sent to the client and the bytes sent.
- **`SC--`**: the *termination state*. **`S`**: the server side ended it (here, refused); **`C`**: during the connect phase. The last two characters are about persistence cookies, `-` for none.
- **`1/1/0/0/3`**: connection counts at the time, and last, **`3`**, the retries.

HAProxy's 503 has no `X-App` header because no back end sent it; its body comes from HAProxy's built-in error page, which `errorfile 503 FILE` replaces.

## Retry elsewhere: option redispatch

nginx's behaviour, moving a failed request to the next server, is **`option redispatch`** in HAProxy. Add it to the backend:

```console runnable
$ sed -i 's/^    balance roundrobin$/    balance roundrobin\n    option redispatch 1/' ~/lab/hap/haproxy.cfg
$ ~/lab/hap/reload
[NOTICE]   (4120) : Loading success.
$ for k in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-app}\n' http://api.example.test:8280/; done
200 app1
200 app1
200 app1
200 app1
$ grep 'be_app/app1' /var/lib/nlab/log/haproxy.log | tail -n 1
127.0.0.1:52340 [18/Nov/2026:10:22:31.207] web be_app/app1 0/0/0/1/1 200 341 - - ---- 1/1/0/0/+1 0/0 "GET / HTTP/1.1"
```
<!-- capture: the redispatched requests answer at once from app1, and their log lines end the counts with +1 -->

GNU `sed` turns `\n` in the replacement into a new line, so the backend now reads `balance roundrobin`, then `option redispatch 1`. The argument says *when* to redispatch: a positive number P moves the request to another server on every P-th retry, so **`1`** moves it on the first retry; a negative number counts back from the last retry, and the default when the option is given without a number, **`-1`**, redispatches only on the last one; `0` turns it off. The retry to another server has no one-second pause, which applies only to retries on the same server, so the answers are fast again. **`+1`** in the log means one retry, and `+` means the request was redispatched.

Still, every second request first knocks on app2's door. nginx stops doing that for `fail_timeout` seconds after a failure; HAProxy stops when a check says the server is down. Start app2 again before adding the checks:

```console runnable
$ nlab revive app2
app2 on http://127.0.0.1:8082
```

## Asking the server: active checks

Change the backend so HAProxy asks each server's `/health` every second:

```sh runnable
cat > ~/lab/hap/backend.cfg <<'EOF'
backend be_app
    balance roundrobin
    option redispatch 1
    option httpchk GET /health
    http-check expect status 200
    default-server check inter 1s fall 2 rise 2
    server app1 127.0.0.1:8081
    server app2 127.0.0.1:8082
EOF
sed -i '/^backend be_app$/,$d' ~/lab/hap/haproxy.cfg
cat ~/lab/hap/backend.cfg >> ~/lab/hap/haproxy.cfg
```

The `sed` deletes from the line `backend be_app` to the end of the file (`$`), and `cat >>` appends the new backend. Line by line:

- **`option httpchk GET /health`** makes the check an HTTP request: connect, send `GET /health HTTP/1.0`, read the answer. Without it, a check is only a TCP connection, which a sick server that still listens passes. The method defaults to `OPTIONS` and the URI to `/`; a fourth and fifth argument would set the HTTP version (default `HTTP/1.0`) and a Host header, which `http-check send hdr Host NAME` also does.
- **`http-check expect status 200`** passes only a 200. Without an `expect` rule, any 2xx or 3xx passes. `expect` can also match a status range or regular expression (`rstatus`), a string in the body (`string`, `rstring`) or a header (`hdr`); several `http-check send` and `expect` lines make a sequence.
- **`default-server`** sets parameters for every `server` line after it in this section, so both servers get them.
- **`check`** turns checks on for the server. Without `check` on a server, nothing else here has any effect.
- **`inter 1s`**: one check every second. The default is 2 s. **`fastinter`** sets the interval while a server is changing state, and **`downinter`** while it is down; both default to `inter`.
- **`fall 2`**: two consecutive failed checks mark a server DOWN (default 3). **`rise 2`**: two consecutive passes mark it UP again (default 2).

So a server that turns sick is out within about `fall` × `inter`, two seconds here, and back about two seconds after it recovers. At start-up and after a reload a server with checks starts as UP and needs `fall` failures to go down; the `init-state` server parameter changes that, for example to `down`, so that a server takes no traffic until it has passed a check.

Reload, then check both balancers again. They are both healthy, so both alternate:

```console runnable
$ ~/lab/hap/reload
[NOTICE]   (4120) : Loading success.
$ for k in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-app}\n' http://api.example.test:8280/; done
200 app1
200 app2
200 app1
200 app2
```
<!-- capture: both servers answer in turn -->

## A sick server

Make app2 sick: its `/health` answers 503, while every other path still answers 200, like an application that has lost its database but still runs.

```console runnable
$ nlab sick app2
app2: /health answers 503
$ i=0; until [ "$(echo 'show stat be_app 4 -1' | nc -w 5 -U ~/lab/hap/admin.sock | awk -F, '$2=="app2"{print $18}')" = DOWN ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for u in http://api.example.test/ http://api.example.test:8280/; do echo "$u"; for k in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w '  %{http_code} %header{x-app}\n' "$u"; done; done
http://api.example.test/
  200 app1
  200 app2
  200 app1
  200 app2
http://api.example.test:8280/
  200 app1
  200 app1
  200 app1
  200 app1
```
<!-- capture: nginx still alternates, HAProxy answers only from app1 -->

The poll waits until HAProxy's runtime API reports app2 `DOWN`; the next section reads that command. Then the difference is plain: **HAProxy took app2 out; nginx keeps sending it half the traffic.** nginx's passive check counts only failed requests, and app2 answers every real request with a 200. It would count failures if app2 started answering real requests with errors and `proxy_next_upstream` listed them, `http_500` or `http_503`, but a server that is sick only by its own health page looks fine to it.

HAProxy logged the change:

```console runnable
$ grep 'app2 is' /var/lib/nlab/log/haproxy.log | tail -n 2
[WARNING]  (4141) : Server be_app/app2 is DOWN, reason: Layer7 wrong status, code: 503, info: "Service Unavailable", check duration: 1ms. 1 active and 0 backup servers left. 0 sessions active, 0 requeued, 0 remaining in queue.
Server be_app/app2 is DOWN, reason: Layer7 wrong status, code: 503, info: "Service Unavailable", check duration: 1ms. 1 active and 0 backup servers left. 0 sessions active, 0 requeued, 0 remaining in queue.
```
<!-- capture: the same message twice, once with the [WARNING] prefix; check duration and the PID vary -->

The worker writes the message twice into this log: once as a warning on standard error, with the level and its PID, and once as a log line through `log stdout`. A server with syslog would have only the log line. Its parts:

- **`Server be_app/app2 is DOWN`**: the new state.
- **`reason: Layer7 wrong status, code: 503, info: "Service Unavailable"`**: why. *Layer 7* is HTTP: the connection worked, but the status did not match `expect`. The reason phrase came from app2. A stopped server would show `Layer4 connection problem, info: "Connection refused"`, and one that answered too late, `Layer4 timeout` or `Layer7 timeout`.
- **`check duration: 1ms`**: how long the last check took.
- **`1 active and 0 backup servers left`**: what the backend has left. When none are left, HAProxy logs an alert, `backend 'be_app' has no server available!`, and answers 503 at once.
- **`0 sessions active, 0 requeued, 0 remaining in queue`**: requests the server held when it went down, requests moved back to the backend's queue, and requests still queued for it.

## Reading the state: show stat

The poll asked the runtime API, the stats socket from the `global` section, for **`show stat`**. It prints a CSV table, one line per frontend, backend and server. `be_app 4 -1` limits it to proxy `be_app`, type 4 (servers; 1 is frontends, 2 backends, and they add up), and `-1` for every server:

```console runnable
$ echo 'show stat be_app 4 -1' | nc -w 5 -U ~/lab/hap/admin.sock | cut -d, -f2,18,23,37,38,66,68,69
svname,status,chkdown,check_status,check_code,check_desc,check_rise,check_fall
app1,UP,0,L7OK,200,Layer7 check passed,2,2
app2,DOWN,1,L7STS,503,Layer7 wrong status,2,2
```
<!-- capture: app1 UP with L7OK, app2 DOWN with L7STS 503 and one UP to DOWN change -->

`nc -w 5` gives up after five seconds of silence, a bound for scripts; `cut -d, -f` picks fields by their position, counting from 1 (the first is the proxy name). The header line names every field, about eighty in all, and the management guide documents them:

- **`status`**: `UP`, `DOWN`, `MAINT` (in maintenance, the fifth lesson), `DRAIN`, `NOLB`, or while changing state `UP 1/2` (up, one check of `fall` 2 failed) and `DOWN 1/2` (down, one of `rise` 2 passed).
- **`chkdown`**: how many times the server went from UP to DOWN.
- **`check_status`**: the result of the last check: **`L7OK`** passed at layer 7, **`L7STS`** wrong HTTP status, **`L4CON`** connection refused, **`L4TOUT`** or **`L7TOUT`** timed out. The code and its description follow.
- **`check_rise`**, **`check_fall`**: the configured `rise` and `fall`.

Make app2 well again and watch it come back:

```console runnable
$ nlab well app2
app2: /health answers 200
$ i=0; until [ "$(echo 'show stat be_app 4 -1' | nc -w 5 -U ~/lab/hap/admin.sock | awk -F, '$2=="app2"{print $18}')" = UP ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ grep -v WARNING /var/lib/nlab/log/haproxy.log | grep 'app2 is UP'
Server be_app/app2 is UP, reason: Layer7 check passed, code: 200, check duration: 1ms. 2 active and 0 backup servers online. 0 sessions requeued, 0 total in queue.
```
<!-- capture: app2 is back after rise passed checks -->

`grep -v WARNING` drops the copies on standard error.

## Errors in real traffic: observe, error-limit, on-error

HAProxy can also do what nginx's passive check does, on top of its active checks. Three server parameters, which need `check`:

- **`observe layer4`** watches real connections to the server, **`observe layer7`** real HTTP responses: a status from 100 to 499, 501 or 505 is fine, other 5xx statuses, unparsable answers and timeouts are errors.
- **`error-limit 10`** (the default) is how many **consecutive** errors trigger the action.
- **`on-error`** is the action: **`fail-check`** (the default) counts it as one failed check, **`sudden-death`** as the failed check just before DOWN, **`mark-down`** marks the server down at once, **`fastinter`** only checks faster. Each of them switches to `fastinter` checks, and the active checks bring the server back.

So `default-server check inter 1s fall 2 rise 2 observe layer7 error-limit 3 on-error mark-down` takes a server out after three 5xx answers in a row, and lets its health page bring it back. nginx's `max_fails=3 fail_timeout=30s` takes it out after three failures within 30 seconds, consecutive or not, and brings it back on a timer, by trying a real request. Both balancers also hold a *backup*: `server app3 127.0.0.1:8083 backup` in HAProxy or `server 127.0.0.1:8083 backup;` in nginx gets traffic only when no other server is up. HAProxy then uses only the first backup unless `option allbackups` is set; nginx uses all of them, and does not allow backups with `hash`, `ip_hash` or `random`.

Two more checks nginx has no counterpart for. **`agent-check`** with `agent-port` connects to a small agent on the server that answers a line such as `75%`, `drain`, `maint` or `up`, so the server sets its own weight and state. And **`track be_other/app2`** makes a server copy another server's state instead of checking itself, so one check serves several backends.

## And on nginx?

What open-source nginx has is the passive check you saw: connection errors and timeouts, plus the statuses `proxy_next_upstream` names, counted by `max_fails` within `fail_timeout`. Active checks are the NGINX Plus module `ngx_http_upstream_hc_module`:

```nginx
location / {
    proxy_pass http://apps;
    health_check uri=/health interval=1s fails=2 passes=2;   # NGINX Plus only
}
```

`interval`, `fails` and `passes` are HAProxy's `inter`, `fall` and `rise`, and a `match` block sets what a pass looks like, as `http-check expect` does. [[health-failover-and-affinity]] covers it, and the open-source ways around it: a script that asks each `/health` and rewrites the server list with `down` before a reload, or a balancer that has checks, which is one reason HAProxy is often put in front of nginx or beside it.

```mistakes
- **Running HAProxy without `check`.** A stopped server costs every request sent to it three seconds of retries and a 503; nothing takes it out.
- **Adding `option httpchk` and forgetting `check`.** Without `check` on the servers, or on `default-server`, no check runs at all.
- **Trusting the default check.** Without `option httpchk` a check is a TCP connect, and without `http-check expect` any 2xx or 3xx passes; a sick application that still listens stays in.
- **Expecting open-source nginx to notice a sick server.** It only counts failed requests; a server whose `/` still answers 200 keeps its share.
- **Using `option redispatch` without a number and expecting a fast answer.** The default, `-1`, redispatches only on the last retry, after the one-second pauses on the same server.
```

## Practice

```quiz
id: hc-no-check
question: "HAProxy has no checks and app2 refuses connections. What does a request that round robin sends to app2 get?"
options:
  - "A 502 at once"
  - text: "A 503 after three more attempts on app2, about a second apart"
    correct: true
  - "A 200 from app1 at once, as with nginx"
  - "Nothing; HAProxy skips app2 automatically"
explain: "retries defaults to 3, with a pause of min(timeout connect, 1s) before each retry on the same server; option redispatch moves the retry to another server."
```

```quiz
id: hc-redispatch
question: "What does `option redispatch 1` change?"
options:
  - "It retries once and then answers 503"
  - text: "The first retry after a failed connection goes to another server"
    correct: true
  - "It turns on health checks with one failure allowed"
  - "It sends each request to two servers"
explain: "A positive number P redispatches on every P-th retry; without a number the default is -1, the last retry only."
```

```quiz
id: hc-fall
question: "A backend has `option httpchk GET /health`, `http-check expect status 200` and `default-server check inter 1s fall 2 rise 2`. A server's /health starts answering 503. About how long until HAProxy stops sending it requests?"
options:
  - text: "About two seconds: two failed checks one second apart"
    correct: true
  - "Ten seconds, nginx's fail_timeout"
  - "At once, on the first failed check"
  - "Never, because / still answers 200"
explain: "fall consecutive failures mark it DOWN; rise consecutive passes bring it back."
```

```quiz
id: hc-nginx-sick
question: "Why does open-source nginx keep sending traffic to a server whose /health answers 503?"
options:
  - "Because max_fails is 0 by default"
  - text: "It only counts failed real requests, and that server still answers them with 200; active checks need NGINX Plus"
    correct: true
  - "Because the upstream has no zone"
  - "Because nginx caches the health result for fail_timeout"
explain: "nginx's checks are passive. health_check, the active check, is in NGINX Plus's ngx_http_upstream_hc_module."
```

```quiz
id: hc-l7sts
question: "In `show stat`, a server's check_status is L7STS with check_code 503. What happened?"
options:
  - "The connection to the server was refused"
  - text: "The check connected and got an HTTP answer, but its status 503 did not match the expect rule"
    correct: true
  - "The check timed out"
  - "The server is in maintenance"
explain: "L4CON is a refused connection, L4TOUT and L7TOUT are timeouts, L7OK is a pass."
```

```task
id: hc-take-out-sick
title: Take a sick server out with health checks
goal: |
  The setup started `app1` and `app2`, made app2 **sick** (its `/health` answers 503, every other path 200), and started HAProxy from `/home/learner/lab/hap/haproxy.cfg` with backend `be_app` and no checks. `~/lab/hap/reload` checks and reloads it.

  Change `be_app` so that HAProxy asks each server `GET /health` **every second**, counts only a **200** as healthy, takes a server out after **2** failed checks and puts it back after **2** passed ones. Then reload, so that app2 gets no requests while it is sick.
hints:
  - "`option httpchk GET /health` and `http-check expect status 200` in the backend."
  - "`default-server check inter 1s fall 2 rise 2` before the `server` lines, or the same parameters on each `server` line."
  - "`~/lab/hap/reload`, then `echo 'show stat be_app 4 -1' | nc -U ~/lab/hap/admin.sock` shows each server's status."
setup: |
  nlab backends 2 > /dev/null
  nlab sick app2 > /dev/null
  @include shared/hap-base.sh
checks:
  - name: The configuration is valid
    run: |
      haproxy -c -f /home/learner/lab/hap/haproxy.cfg > /dev/null 2>&1 && echo valid || haproxy -c -f /home/learner/lab/hap/haproxy.cfg 2>&1 | tail -n 3
    expect: valid
  - name: Checks run every second with rise 2 and fall 2
    run: |
      grep -Eq '(^|[[:space:]])inter[[:space:]]+(1s|1000)([[:space:]]|$)' /home/learner/lab/hap/haproxy.cfg && echo every-second || echo "no inter 1s in haproxy.cfg"
      echo 'show stat be_app 4 -1' | nc -w 5 -U /home/learner/lab/hap/admin.sock 2>&1 | awk -F, '$2=="app1"||$2=="app2"{print $2, "rise", $68, "fall", $69}'
    expect: |
      every-second
      app1 rise 2 fall 2
      app2 rise 2 fall 2
    within: 30
  - name: HAProxy marks app2 DOWN by its health page and app1 UP
    run: |
      echo 'show stat be_app 4 -1' | nc -w 5 -U /home/learner/lab/hap/admin.sock 2>&1 | awk -F, '$2=="app1"||$2=="app2"{print $2, $18, $38}'
    expect: |
      app1 UP 200
      app2 DOWN 503
    within: 30
  - name: Every request goes to app1
    run: |
      for k in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null -w '%header{x-app} ' http://example.test:8280/ 2>&1; done
    expect: app1 app1 app1 app1 app1 app1
    within: 30
solution: |
  sed -i '/^backend be_app$/,$d' ~/lab/hap/haproxy.cfg
  cat >> ~/lab/hap/haproxy.cfg <<'EOF'
  backend be_app
      balance roundrobin
      option redispatch 1
      option httpchk GET /health
      http-check expect status 200
      default-server check inter 1s fall 2 rise 2
      server app1 127.0.0.1:8081
      server app2 127.0.0.1:8082
  EOF
  ~/lab/hap/reload
```
