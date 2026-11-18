---
id: zero-downtime-deploys
title: "Zero-downtime deploys"
summary: "Put the module together into habits: a deploy script that tests, reloads, checks the answer and puts the old file back when any step fails; the control API of 1.31.5, whose reload answers with its result; taking a back end out of an upstream group and waiting until nginx has no connection left to it; taking nginx itself out of a load balancer with a health page; and what a reload means for health checks on both sides. Then how Apache httpd, HAProxy, Caddy, Traefik, Envoy, Kubernetes and cloud load balancers change configuration and programs without dropping connections."
minutes: 40
objectives:
  - "Write a deploy script that tests, reloads, checks the answer, and puts the previous file back on any failure"
  - "Use the control API (1.31.5) to reload with a synchronous result and to list the processes, and keep it private"
  - "Take a back end out of an upstream group with a reload, and know when nginx has stopped using it"
  - "Take nginx out of a load balancer with a health page before stopping it"
  - "Say what a reload does to health checks, in front of nginx and behind it"
  - "Compare how Apache httpd, HAProxy, Caddy, Traefik, Envoy, Kubernetes and cloud load balancers reload and replace programs"
sources:
  - title: "nginx: Controlling nginx"
    url: https://nginx.org/en/docs/control.html
  - title: "nginx: Command-line parameters (-l, the control API)"
    url: https://nginx.org/en/docs/switches.html
  - title: "nginx source: src/os/unix/ngx_control.c (the control API)"
    url: https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_control.c
  - title: "nginx: the server directive's down and drain parameters"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#server
  - title: "Apache httpd: Stopping and Restarting"
    url: https://httpd.apache.org/docs/2.4/stopping.html
  - title: "HAProxy 3.2 Management Guide"
    url: https://docs.haproxy.org/3.2/management.html
  - title: "HAProxy 3.2 Configuration Manual (hard-stop-after)"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "Caddy: Architecture (config reloads)"
    url: https://caddyserver.com/docs/architecture
  - title: "Caddy: Command Line (caddy reload)"
    url: https://caddyserver.com/docs/command-line
  - title: "Traefik: Configuration overview"
    url: https://doc.traefik.io/traefik/getting-started/configuration-overview/
  - title: "Envoy: Hot restart"
    url: https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/operations/hot_restart
  - title: "Envoy: Dynamic configuration (xDS)"
    url: https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/operations/dynamic_configuration
  - title: "Kubernetes: Pod termination"
    url: https://kubernetes.io/docs/concepts/workloads/pods/pod-termination/
  - title: "AWS: Edit target group attributes (deregistration delay)"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/application/edit-target-group-attributes.html
resources:
  - title: "Caddy: Admin API"
    url: https://caddyserver.com/docs/api
    kind: docs
    note: "POST /load, the endpoint caddy reload uses."
  - title: "nginx: ngx_http_upstream_module"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
    kind: docs
    note: "down, drain, max_fails and zone."
---

## The rules so far

| Rule | Lesson |
| --- | --- |
| Test with `nginx -t` before every reload, and with the new program before every upgrade | first, fourth |
| `nginx -s reload` returns before anything changes: poll for the change, with a bound | first |
| A refused reload says so only in the error log; `nginx -t` passes a port in use, a missing certificate after the test, a changed zone key | first, second |
| Old workers live as long as their clients; bound them with `worker_shutdown_timeout` | third |
| A reload keeps the program; an upgrade keeps the sockets; neither drops a connection, a restart does | third, fourth |

This lesson turns them into a procedure. First the reload script from the first lesson, since `~/lab` starts empty:

```sh runnable
mkdir -p ~/lab
tee ~/lab/reload.sh > /dev/null <<'EOF'
# reload.sh: test, reload, and wait until only new workers accept
log=/var/log/nginx/error.log
m=$(cat /run/nginx.pid) || exit 1
old=$(ps --ppid "$m" -o pid=)
sudo nginx -t -q || exit 1
n=$(wc -c < "$log")
sudo nginx -s reload || exit 1
i=0
until tail -c +$((n + 1)) "$log" | grep -q 'start worker process'; do
    i=$((i + 1))
    if [ $i -ge 40 ]; then
        tail -c +$((n + 1)) "$log" | grep -E '\[(emerg|alert|crit)\]'
        echo "not reloaded"
        exit 1
    fi
    sleep 0.25
done
accepting() {
    for p in $old; do
        case "$(ps -o args= -p "$p")" in
            *"worker process") return 0 ;;
        esac
    done
    return 1
}
i=0
while accepting && [ $i -lt 40 ]; do
    i=$((i + 1))
    sleep 0.25
done
echo "reloaded"
EOF
```

## A deploy script

A deploy changes a file, and the file is only half of it: the other half is whether the server then does what the change was for. So a deploy needs a check of the answer, and a way back when the check fails:

```sh runnable
tee ~/lab/deploy.sh > /dev/null <<'EOF'
# deploy.sh NEW NAME URL EXPECT: install NEW as /etc/nginx/conf.d/NAME.conf,
# reload, and keep it only if URL then answers EXPECT; otherwise put the
# previous file back
new=$1; name=$2; url=$3; expect=$4
conf=/etc/nginx/conf.d/$name.conf
prev=$HOME/lab/prev/$name.conf
mkdir -p "$HOME/lab/prev"
rm -f "$prev"
if [ -e "$conf" ]; then cp "$conf" "$prev"; fi
back() {
    echo "rolling back: $1"
    if [ -e "$prev" ]; then sudo cp "$prev" "$conf"; else sudo rm -f "$conf"; fi
    if [ "$2" = reload ]; then sh "$HOME/lab/reload.sh" > /dev/null; fi
    exit 1
}
sudo cp "$new" "$conf"
err=$(sudo nginx -t -q 2>&1) || back "$(printf '%s\n' "$err" | head -n 1)"
out=$(sh "$HOME/lab/reload.sh") || back "$(printf '%s\n' "$out" | head -n 1)"
i=0
until [ "$(curl -sS -m 5 "$url" 2>/dev/null)" = "$expect" ]; do
    i=$((i + 1))
    if [ $i -ge 20 ]; then back "$url does not answer $expect" reload; fi
    sleep 0.25
done
echo "deployed: $url answers $expect"
EOF
```

Step by step:

- **`prev`** keeps a copy of the file being replaced, if there is one; **`back()`** puts it back (or removes the new file, for a first deploy), reloads only when the new file had been applied, and exits 1.
- **`err=$(sudo nginx -t -q 2>&1) || back ...`**: the test; `-q` prints only errors, and `2>&1` catches them, so the first line becomes the reason. Nothing was reloaded, so nothing needs reloading back.
- **`out=$(sh reload.sh) || back ...`**: the reload, which fails when the master refuses it; its output starts with the first `emerg` line. The running configuration is still the old one, so again only the file goes back.
- **The `until` loop** asks the URL for up to five seconds. If it never answers `EXPECT`, the new configuration is running and wrong: the old file goes back **with** a reload.

Three deploys of a shop: a good one, one the master refuses, and one that loads and answers wrong. app1 holds port 8081 for the second:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
tee ~/lab/shop-v1.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;
    return 200 "shop v1\n";
}
EOF
tee ~/lab/shop-v2.conf > /dev/null <<'EOF'
server {
    listen 80;
    listen 127.0.0.1:8081;
    server_name shop.example.test;
    return 200 "shop v2\n";
}
EOF
tee ~/lab/shop-v3.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.tst;
    return 200 "shop v3\n";
}
EOF
```

```console runnable
$ sh ~/lab/deploy.sh ~/lab/shop-v1.conf shop http://shop.example.test/ 'shop v1'
deployed: http://shop.example.test/ answers shop v1

$ sh ~/lab/deploy.sh ~/lab/shop-v2.conf shop http://shop.example.test/ 'shop v2'; curl -sS -m 10 http://shop.example.test/
rolling back: 2026/11/17 11:20:01 [emerg] 1200#1200: bind() to 127.0.0.1:8081 failed (98: Address already in use)
shop v1

$ sh ~/lab/deploy.sh ~/lab/shop-v3.conf shop http://shop.example.test/ 'shop v3'; curl -sS -m 10 http://shop.example.test/
rolling back: http://shop.example.test/ does not answer shop v3
shop v1
```
<!-- capture: the second deploy takes about ten seconds to give up; the third about five, then reloads back -->

- **v1** went through every step.
- **v2** passed `nginx -t` (which ignores a port in use) and the master refused it. The script showed the first of the five `bind()` errors and put v1's file back; the running configuration never changed.
- **v3** passed the test and the reload, and answered wrong: `shop.example.tst` is a typo, so requests for `shop.example.test` went to the default server. Only the check of the answer could see that, and the script reloaded v1 back.

Configuration management tools and CI pipelines do the same three steps, write, `nginx -t`, reload; the check of the answer afterwards is the one they most often leave out. Two cautions for real use: run one deploy at a time (two scripts reloading together read each other's log lines), and check something that proves the new version, not just a 200.

## The control API

Since 1.31.5, open-source nginx built `--with-control-api` (nginx.org's packages are) has a small REST API in the master, turned on with `-l` at start: "`-l unix:socket | port`: enable nginx control REST API on a specified UNIX-domain socket or port (1.31.5). Since version 1.29.8 and prior to version 1.31.5, this parameter was available as part of our commercial subscription." Its use for deploys: a reload whose answer carries the result, without a signal or a log to read.

It is set at start, so try it on a private nginx, on port 8094, with the server in a file of its own:

```sh runnable
mkdir -p ~/lab/api/logs ~/lab/api/temp
tee ~/lab/api/nginx.conf > /dev/null <<'EOF'
worker_processes  1;
pid        logs/nginx.pid;
error_log  logs/error.log notice;
events {
    worker_connections  64;
}
http {
    access_log    logs/access.log;
    client_body_temp_path  temp/client_body;
    proxy_temp_path        temp/proxy;
    fastcgi_temp_path      temp/fastcgi;
    uwsgi_temp_path        temp/uwsgi;
    scgi_temp_path         temp/scgi;
    include site.conf;
}
EOF
tee ~/lab/api/site.conf > /dev/null <<'EOF'
server {
    listen 127.0.0.1:8094;
    return 200 "api v1\n";
}
EOF
```

```console runnable
$ rm -f ~/lab/api/ctl.sock; /usr/sbin/nginx -p ~/lab/api -c nginx.conf -e logs/error.log -l unix:$HOME/lab/api/ctl.sock; i=0; until [ -S ~/lab/api/ctl.sock ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; ls -l ~/lab/api/ctl.sock; curl -sS -m 10 --unix-socket ~/lab/api/ctl.sock http://localhost/1/control/processes; echo
srw------- 1 learner learner 0 Nov 17 11:30 /home/learner/lab/api/ctl.sock
[{"name":"worker process","pid":2601,"exiting":false}]
```
<!-- capture: the socket's mode, and the JSON as this build prints it (spacing may differ) -->

- **`-l unix:PATH`** makes the master listen on a Unix socket; `rm -f` first, since a socket file left by a killed master makes the bind fail. The master sets the socket's mode to **`srw-------`**: only its owner can connect.
- **`curl --unix-socket PATH http://localhost/...`** sends an HTTP request over that socket; the host name is not used.
- **`GET /1/control/processes`** lists the master's children: name, PID, and `exiting`, which is `true` for an old worker that is shutting down. That is the third lesson's `ps` check without parsing process titles.

Now a reload through the API, first a good one:

```console runnable
$ sed -i 's/api v1/api v2/' ~/lab/api/site.conf; curl -sS -m 30 --unix-socket ~/lab/api/ctl.sock -X PATCH -w ' %{http_code}\n' http://localhost/1/control/config; i=0; until [ "$(curl -sS -m 5 http://127.0.0.1:8094/ 2>/dev/null)" = "api v2" ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8094/
{"logs":[]} 200
api v2
```
<!-- capture: the body and status of a successful PATCH; whether this build needs a request body for PATCH -->

**`PATCH /1/control/config`** makes the master load the configuration while the request waits, the same `ngx_init_cycle()` a `SIGHUP` runs. **`200`** means it was applied; `logs` holds every line at `warn` or above that the load wrote, none here. `-w ' %{http_code}\n'` prints the status after the body. The new workers still take a moment, hence the poll. Now one the master refuses, the port app1 holds:

```console runnable
$ sed -i 's/127.0.0.1:8094;/127.0.0.1:8094;\n    listen 127.0.0.1:8081;/' ~/lab/api/site.conf; curl -sS -m 30 --unix-socket ~/lab/api/ctl.sock -X PATCH -o ~/lab/api/answer.json -w '%{http_code}\n' http://localhost/1/control/config; python3 -c 'import json; print("".join(json.load(open("/home/learner/lab/api/answer.json"))["logs"]), end="")'
422
2026/11/17 11:31:00 [emerg] 2600#2600: bind() to 127.0.0.1:8081 failed (98: Address already in use)
2026/11/17 11:31:00 [emerg] 2600#2600: bind() to 127.0.0.1:8081 failed (98: Address already in use)
2026/11/17 11:31:01 [emerg] 2600#2600: bind() to 127.0.0.1:8081 failed (98: Address already in use)
2026/11/17 11:31:01 [emerg] 2600#2600: bind() to 127.0.0.1:8081 failed (98: Address already in use)
2026/11/17 11:31:02 [emerg] 2600#2600: bind() to 127.0.0.1:8081 failed (98: Address already in use)
2026/11/17 11:31:02 [emerg] 2600#2600: still could not bind()
```
<!-- capture: the 422 and the log lines in its body; the notice lines "try again to bind()" are below warn and not included -->

- **`sed 's/A/A\n    listen .../'`** adds a second `listen` line after the first (GNU sed turns `\n` into a new line).
- **`422`** (Unprocessable Entity): the master refused; it waited the usual two and a half seconds of bind tries before answering. The old configuration runs on, as after a refused `SIGHUP`.
- **`python3 -c ...`** reads the saved answer and prints the `logs` list, one line each: the reason, without a look at the error log (where the lines also went).

Put it back and stop this nginx:

```console runnable
$ sed -i '/127.0.0.1:8081/d' ~/lab/api/site.conf; kill -QUIT "$(cat ~/lab/api/logs/nginx.pid)"; i=0; while [ -e ~/lab/api/ctl.sock ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; ls ~/lab/api
answer.json  logs  nginx.conf  site.conf  temp
```
<!-- capture: the master removes its socket when it exits, so ctl.sock is not listed -->

The API has no authentication: whoever can connect can reload or read the configuration (`GET /1/control/config`). Keep it on a Unix socket, which the master makes private to its user, and never on a TCP port another machine can reach. On a server, the master runs as root, so the socket belongs to root, and the deploy tool runs with `sudo`. It goes along through a binary upgrade (the previous lesson). NGINX Plus has had a different, larger API for years ([`ngx_http_api_module`](https://nginx.org/en/docs/http/ngx_http_api_module.html)), served by the workers, which changes upstream servers without any reload.

## Taking a back end out

To work on one server of an upstream group, take it out of the group with a reload, then wait until nginx no longer talks to it. Two back ends behind one name:

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
```

```sh runnable
sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
upstream api {
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}

server {
    listen 80;
    server_name api.example.test;
    location / {
        proxy_pass http://api;
    }
}
EOF
sh ~/lab/reload.sh
```

```console runnable
$ for i in 1 2 3 4 5 6; do curl -sS -m 10 -D - -o /dev/null http://api.example.test/ | tr -d '\r' | grep -i '^x-app'; done | sort | uniq -c
      3 X-App: app1
      3 X-App: app2

$ sudo sed -i 's/server 127.0.0.1:8082;/server 127.0.0.1:8082 down;/' /etc/nginx/conf.d/api.conf; sh ~/lab/reload.sh; i=0; while ss -Htn state established '( dport = :8082 )' | grep -q . && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; echo "connections to app2: $(ss -Htn state established '( dport = :8082 )' | wc -l)"; for i in 1 2 3 4 5 6; do curl -sS -m 10 -D - -o /dev/null http://api.example.test/ | tr -d '\r' | grep -i '^x-app'; done | sort | uniq -c
reloaded
connections to app2: 0
      6 X-App: app1
```
<!-- capture: the split before (round robin is per worker, so it may not be 3 and 3); after the reload only app1 -->

- **`curl -D - -o /dev/null`** prints the response headers only; **`tr -d '\r'`** drops the carriage returns HTTP puts at line ends; **`sort | uniq -c`** counts each back end.
- **`down`** marks the server unavailable. The new workers send it nothing; requests the old workers had already sent to it finish there.
- **`ss ... '( dport = :8082 )'`** lists nginx's own connections to app2, including keep-alive connections the old workers held (nginx speaks HTTP/1.1 with keep-alive to back ends by default since 1.29.7). They go when the old workers exit. **When there are none, app2 can be stopped or upgraded.** On a server with long requests, that wait is as long as the third lesson's old workers live.

To bring app2 back, remove `down` and reload. `down` cuts no request in flight, but it moves every client of app2 at once. For sessions bound to a server with `sticky`, use `drain` instead (open source since 1.29.6), which keeps sending the bound clients until they finish; [[health-failover-and-affinity]] drains a server step by step. NGINX Plus changes `down`, `drain` and weights through its API without a reload; open source changes them in the files, with a reload as here ([[upstreams-and-load-balancing]]).

## Taking nginx out of a load balancer

In front of several nginx servers there is usually a load balancer that checks each one. To stop one nginx without failing a request, tell the load balancer first, through the page it checks:

```sh runnable
sudo tee /etc/nginx/conf.d/health.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test;
    location = /healthz {
        if (-f /etc/nginx/drain) {
            return 503 "draining\n";
        }
        return 200 "ok\n";
    }
}
EOF
sh ~/lab/reload.sh
```

```console runnable
$ curl -sS -m 10 -w ' %{http_code}\n' http://example.test/healthz; sudo touch /etc/nginx/drain; curl -sS -m 10 -w ' %{http_code}\n' http://example.test/healthz; sudo rm /etc/nginx/drain
ok
 200
draining
 503
```

**`if (-f FILE)`** tests whether the file exists, on every request, so creating it needs no reload ([[rewrites-and-redirects]] covers `if`). The procedure on a real server:

1. `touch /etc/nginx/drain`: the health page answers 503, while every other request is still served.
2. Wait until the load balancer has marked the server unhealthy and stopped sending new connections: its check interval times its failure threshold, plus its own draining time.
3. `nginx -s quit`: what is still open finishes, bounded by `worker_shutdown_timeout`.
4. Work on the server, start nginx, remove the file; the load balancer brings it back after its healthy threshold.

## Health checks and reloads

In front of nginx, a load balancer's health checks pass straight through a reload or a binary upgrade: the listening sockets never close, so no check meets a refused connection, and requests in flight finish. A restart is different: between the stop and the start the checks fail, and if the start fails, so does the server. That alone is the reason to reload.

Behind nginx, the reload resets what nginx knows about its back ends. Failure marks from `max_fails` are per worker, or per group with a `zone`, and either way start at zero with the new workers. A back end that is down gets a request from each new worker before it is marked again, so a server that reloads every minute keeps sending some requests to a dead back end. Retries to the next server ([[buffering-timeouts-and-errors]]) hide most of them. Active health checks, which test back ends on their own schedule, are NGINX Plus only (`health_check`); the open-source substitute is a script that tests each back end and rewrites the group with `down`, deployed with a reload like any other change, as [[health-failover-and-affinity]] builds.

## How others do it

Every server has to change its configuration, and sometimes its program, without dropping connections:

| Product | Change the configuration | Replace the program | Connections in flight |
| --- | --- | --- | --- |
| nginx | `nginx -s reload` (`HUP`), or `PATCH` on the control API (1.31.5) | `USR2`, `WINCH`, `QUIT` on the old master | Finish on old workers, bounded by `worker_shutdown_timeout` |
| Apache httpd | [`apachectl -k graceful`](https://httpd.apache.org/docs/2.4/stopping.html) (`USR1`): the parent re-reads the files, children finish their current request and are replaced. `-k restart` (`HUP`) kills the children at once | `apachectl -k graceful-stop` (`WINCH`), then start the new one beside it | graceful: finish, up to `GracefulShutdownTimeout` for a graceful-stop; restart: cut |
| HAProxy | In master-worker mode (`-W`), `SIGUSR2` to the master: it runs the program again with the new configuration, and the new workers get the listening sockets from the old ([management guide](https://docs.haproxy.org/3.2/management.html)) | The same re-execution | The old workers soft-stop; `hard-stop-after` bounds them, like `worker_shutdown_timeout` |
| Caddy | [`caddy reload`](https://caddyserver.com/docs/command-line) posts the configuration to the admin API (`POST /load` on `localhost:2019`) | Restart the process | "For a brief period, two configs are operational at the same time" ([architecture](https://caddyserver.com/docs/architecture)), then the old one is cleaned up |
| Traefik | Routing configuration from providers (files, Docker, Kubernetes) is applied as it changes, "without any request interruption or connection loss" ([configuration overview](https://doc.traefik.io/traefik/getting-started/configuration-overview/)); no reload command | Restart; entry points and providers (the install configuration) also need one | Kept for routing changes |
| Envoy | xDS APIs push listeners, routes, clusters, endpoints and secrets at run time ([dynamic configuration](https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/operations/dynamic_configuration)) | [Hot restart](https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/operations/hot_restart): the new process gets the listening sockets from the old over a Unix domain socket | The old process drains for `--drain-time-s` and exits after `--parent-shutdown-time-s`; "existing connections are not transferred" |
| Kubernetes and cloud load balancers | Replace instances, not configuration | Replace instances | A terminating pod leaves the Service's endpoints, gets its `preStop` hook, then `SIGTERM`, and `SIGKILL` after `terminationGracePeriodSeconds` (30 s by default) ([pod termination](https://kubernetes.io/docs/concepts/workloads/pods/pod-termination/)); an AWS target in `draining` keeps its in-flight requests for the deregistration delay, 300 s by default ([target group attributes](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/edit-target-group-attributes.html)) |

A few notes on the rows:

- **Apache httpd** has the same graceful and fast pair as nginx, with other signal names: its `USR1` is nginx's `HUP`, and its `WINCH` stops the whole server gracefully, where nginx's `WINCH` stops only the workers during an upgrade. Its docs say `graceful-stop` "allows you to run multiple identically configured instances" at once, which is how it does a program upgrade.
- **HAProxy** uses one program for both jobs: a reload re-executes the master, so the program file is read again each time. Outside master-worker mode, the old process hands its sockets over through its stats socket, with `expose-fd listeners` there and `-x` on the new process; `-sf` asks the old process to finish, `-st` to stop at once.
- **Caddy** applies a configuration atomically through its API: if any part fails to load, the old configuration keeps running, the same rule as nginx's refused reload, but the caller gets the error in the answer, as nginx's control API now gives it.
- **Traefik and Envoy** avoid reloads for routing altogether: the configuration is data the running process takes in. Traefik reads it from providers; Envoy from a control plane over xDS. A changed listener drains its old connections.
- **Kubernetes and cloud load balancers** do it at the platform level: they stop sending to an instance first, then stop it. The gap between the two is what a `preStop` hook or a deregistration delay covers. A container's stop signal meets nginx's fast `TERM`, which [[nginx-in-containers]] handles.

When you would pick each: nginx's reload and upgrade when you run long-lived servers and want both without a restart and with no extra moving parts; Apache httpd's graceful restart when you are on Apache already, it works the same way; HAProxy when the proxy's own reloads must be seamless at high rates and you want one mechanism for configuration and program; Caddy when an API that applies or refuses a configuration atomically fits your tooling; Traefik when routes come from Docker or Kubernetes and change all the time; Envoy when a control plane drives many proxies; and the platform's draining whenever instances are replaced instead of reloaded, which also needs nginx to stop gracefully.

```mistakes
- **A deploy that ends at the reload.** It cannot see a refused reload or a wrong answer; check the answer and keep the old file to go back to.
- **Two deploys at once.** Each reads the other's reload in the error log; serialise them.
- **The control API on a TCP port.** It has no authentication; keep it on a Unix socket.
- **Stopping a back end right after the reload that marked it `down`.** Old workers may still be sending to it; wait until nginx has no connection to it.
- **Stopping nginx before the load balancer has taken it out.** Health page first, then wait, then `quit`.
- **Restarting to apply a change.** Health checks fail during the gap, and a broken file leaves the server down.
```

## Practice

```quiz
id: zd-third
question: "A deploy passes `nginx -t`, the master applies the reload, and the site answers wrong. Which step of the deploy script catches it?"
options:
  - "The test"
  - "The reload, with the `start worker process` line"
  - text: "The check of the answer after the reload"
    correct: true
  - "None; it needs a person to look"
explain: "Only the answer shows that the right configuration does the right thing; then the script puts the old file back and reloads."
```

```quiz
id: zd-api
question: "What does `PATCH /1/control/config` on nginx's control API answer when the master refuses the new configuration?"
options:
  - "200, and the old workers are stopped"
  - text: "422, with the refusal's log lines in the body; the old configuration keeps running"
    correct: true
  - "500, and nginx exits"
  - "Nothing until the error log is read"
explain: "The load runs while the request waits, and lines at warn or above go into the answer as well as the error log."
```

```quiz
id: zd-api-safe
question: "Why should the control API listen on a Unix socket and not on a TCP port?"
options:
  - "Because TCP is slower"
  - text: "Because it has no authentication: whoever can connect can reload or read the configuration, and a Unix socket is limited to its owner"
    correct: true
  - "Because the API only supports Unix sockets"
  - "Because a TCP port would be closed at every reload"
explain: "The master sets the socket's mode so that only its own user can connect."
```

```quiz
id: zd-down
question: "You mark a back end `down` and reload. When can you stop it without failing a request?"
options:
  - "As soon as `nginx -s reload` returns"
  - "After 100 ms"
  - text: "When nginx has no connection to it left, which is when the old workers that were sending to it are done"
    correct: true
  - "Never; requests to it always fail"
explain: "New workers send it nothing, but old ones finish the requests they had sent there."
```

```quiz
id: zd-others
question: "Which of these change routing without any reload, by taking configuration in at run time? Choose all that apply."
options:
  - text: "Traefik, from its providers"
    correct: true
  - text: "Envoy, over xDS"
    correct: true
  - "Apache httpd, with `apachectl -k graceful`"
  - "nginx open source, with `nginx -s reload`"
explain: "Apache's graceful restart and nginx's reload both replace processes; Traefik and Envoy apply changes inside the running process."
```

```task
id: zd-deploy
title: Release a fixed candidate
goal: |
  `/etc/nginx/conf.d/shop.conf` serves `shop v1` for `shop.example.test`. A candidate for v2 is in `~/lab/shop-v2.conf`, and it has a mistake that `nginx -t` does not catch. Find it, fix the candidate, and release it with a reload, not a restart, so that `http://shop.example.test/` answers `shop v2`. app1 keeps port 8081.
setup: |
  mkdir -p /home/learner/lab
  ss -Hltn '( sport = :8081 )' | grep -q . || nlab backends 1 > /dev/null
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      return 200 "shop v1\n";
  }
  EOF
  tee /home/learner/lab/shop-v2.conf > /dev/null <<'EOF'
  server {
      listen 80;
      listen 127.0.0.1:8081;
      server_name shop.example.test;
      return 200 "shop v2\n";
  }
  EOF
  n=$(wc -c < /var/log/nginx/error.log)
  sudo nginx -t -q && sudo nginx -s reload
  i=0; until tail -c +$((n + 1)) /var/log/nginx/error.log | grep -q 'start worker process' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  wc -c < /var/log/nginx/error.log > /home/learner/lab/.mark
  cat /run/nginx.pid > /home/learner/lab/.master
hints:
  - "Try it: copy the candidate into place and reload, or use the lesson's deploy script, then read the error log. `nginx -t` passes a port that another program holds."
  - "Remove the `listen 127.0.0.1:8081;` line from the candidate, copy it to `/etc/nginx/conf.d/shop.conf`, test and reload."
checks:
  - name: shop.example.test answers shop v2
    run: curl -sS -m 5 http://shop.example.test/ 2>&1
    expect: shop v2
    within: 30
  - name: No server asks for 127.0.0.1:8081
    run: sudo nginx -T 2>/dev/null | grep -cE '^\s*listen\s+127\.0\.0\.1:8081'
    expect: "0"
  - name: The last reload since the task started was applied
    run: |
      n=$(cat /home/learner/lab/.mark)
      tail -c +$((n + 1)) /var/log/nginx/error.log | awk '/ reconfiguring$/ {r = 1; ok = 0; err = ""} r && /start worker process/ {ok = 1} r && /\[emerg\]/ {err = $0} END {if (r == 0) print "no reload since the task started"; else if (ok) print "applied"; else print "refused: " err}'
    expect: applied
    within: 30
  - name: The master is the one that was running before
    run: |
      [ "$(cat /run/nginx.pid)" = "$(cat /home/learner/lab/.master)" ] && echo same || echo "the master is now $(cat /run/nginx.pid), it was $(cat /home/learner/lab/.master): reload instead of restarting"
    expect: same
  - name: app1 still answers on 8081
    run: curl -sS -m 5 -o /dev/null -D - http://127.0.0.1:8081/ 2>&1 | tr -d '\r' | grep -i '^x-app:' || echo "no X-App header from 8081"
    expect: "X-App: app1"
solution: |
  sed -i '/listen 127.0.0.1:8081;/d' ~/lab/shop-v2.conf
  sudo cp ~/lab/shop-v2.conf /etc/nginx/conf.d/shop.conf
  sudo nginx -t && sudo nginx -s reload
```
