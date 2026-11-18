---
id: active-health-checks
title: "Active health checks: NGINX Plus and the open-source ways"
summary: "An active check asks each server how it is, so a sick server comes out before a client pays and comes back without one. NGINX Plus has it as health_check and match, in http and in stream, with slow_start, queue, ntlm and sticky learn sync over the zone_sync module beside it. Read what each does, then build the open-source substitute: a script that asks every /health, marks failing servers down and reloads only on a change. Know where drain, Angie and third-party modules fit, and compare health checks, retries and affinity in Apache httpd, HAProxy, Caddy, Traefik, Envoy and the cloud load balancers."
minutes: 45
objectives:
  - "Say what an active check adds to passive checks"
  - "Read NGINX Plus's `health_check` and `match` for http, and `health_check`, `health_check_timeout` and `match` for stream, with their defaults"
  - "Say what NGINX Plus's `slow_start`, `queue`, `ntlm` and `sticky learn ... sync` with the zone_sync module do, and the open-source way to each"
  - "Write and run a health script that asks each server's /health, marks failing ones down, fails open, and reloads only on a change, and know its limits"
  - "Place drain, Angie and third-party health check modules among the alternatives"
  - "Compare active and passive checks, retries, affinity and draining in Apache httpd, HAProxy, Caddy, Traefik, Envoy and the cloud load balancers"
sources:
  - title: "nginx: ngx_http_upstream_hc_module (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_hc_module.html
  - title: "nginx: ngx_stream_upstream_hc_module (NGINX Plus)"
    url: https://nginx.org/en/docs/stream/ngx_stream_upstream_hc_module.html
  - title: "nginx: ngx_stream_zone_sync_module (NGINX Plus)"
    url: https://nginx.org/en/docs/stream/ngx_stream_zone_sync_module.html
  - title: "nginx: slow_start (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#slow_start
  - title: "nginx: queue (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#queue
  - title: "nginx: ntlm (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#ntlm
  - title: "Angie: the upstream module (slow_start, drain, sticky)"
    url: https://en.angie.software/angie/docs/configuration/modules/http/http_upstream/
  - title: "Angie: upstream_probe (Angie PRO)"
    url: https://en.angie.software/angie/docs/configuration/modules/http/http_upstream_probe/
  - title: "Tengine: ngx_http_upstream_check_module"
    url: https://tengine.taobao.org/document/http_upstream_check.html
  - title: "OpenResty: lua-resty-upstream-healthcheck"
    url: https://github.com/openresty/lua-resty-upstream-healthcheck
  - title: "Apache httpd: mod_proxy_hcheck"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy_hcheck.html
  - title: "Apache httpd: mod_proxy_balancer (stickysession, the balancer manager)"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy_balancer.html
  - title: "Apache httpd: mod_proxy (ProxyPass worker and balancer parameters)"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy.html
  - title: "HAProxy 3.2 configuration manual (check, inter, fall, rise, observe, cookie, option redispatch)"
    url: https://www.haproxy.org/download/3.2/doc/configuration.txt
  - title: "HAProxy: health checks"
    url: https://www.haproxy.com/documentation/haproxy-configuration-tutorials/reliability/health-checks/
  - title: "HAProxy: session persistence"
    url: https://www.haproxy.com/documentation/haproxy-configuration-tutorials/proxying-essentials/session-persistence/
  - title: "Caddy: reverse_proxy (health checks, lb_policy cookie, retries)"
    url: https://caddyserver.com/docs/caddyfile/directives/reverse_proxy
  - title: "Traefik: HTTP services (healthCheck, passiveHealthCheck, sticky)"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/
  - title: "Traefik: the Retry middleware"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/retry/
  - title: "Envoy: health checking"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/intro/arch_overview/upstream/health_checking.rst
  - title: "Envoy: outlier detection"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/intro/arch_overview/upstream/outlier.rst
  - title: "Envoy API: OutlierDetection defaults"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/api/envoy/config/cluster/v3/outlier_detection.proto
  - title: "Envoy: load balancers (ring hash, Maglev)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/intro/arch_overview/upstream/load_balancing/load_balancers.rst
  - title: "Envoy API: route components (hash_policy, retry_policy)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/api/envoy/config/route/v3/route_components.proto
  - title: "AWS: health checks for Application Load Balancer target groups"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/application/target-group-health-checks.html
  - title: "AWS: Application Load Balancer supports application cookie stickiness"
    url: https://aws.amazon.com/about-aws/whats-new/2021/02/application-load-balancer-supports-application-cookie-stickiness/
  - title: "Google Cloud: health checks overview"
    url: https://docs.cloud.google.com/load-balancing/docs/health-check-concepts
---

## What asking adds

Passive checks have three gaps, all from the first two lessons. They see only failures that clients hit, so a **sick** server whose requests succeed stays in. A client's request pays for each **discovery**: the first failure, and every probe while the server stays down. And a server that comes back waits for a client to **find out**. An active check closes all three: nginx asks every server on a timer, whether or not clients are using it, and takes a server out, or puts it back, on the answer.

## NGINX Plus: health_check and match

[`ngx_http_upstream_hc_module`](https://nginx.org/en/docs/http/ngx_http_upstream_hc_module.html) "allows enabling periodic health checks of the servers in a group referenced in the surrounding location. The server group must reside in the shared memory." Its page says "This module is available as part of our commercial subscription": NGINX Plus only. For the lab's group it would read like this; it cannot run here:

```nginx
# NGINX Plus only: not in open-source nginx
upstream app {
    zone app 64k;
    server 127.0.0.1:8081 slow_start=30s;
    server 127.0.0.1:8082 slow_start=30s;
    server 127.0.0.1:8083 slow_start=30s;
}

match app_ok {
    status 200;
    header Content-Type ~ json;
    body ~ '"health": "ok"';
}

server {
    listen 80;
    location / {
        proxy_pass http://app;
        health_check uri=/health interval=2s fails=2 passes=3 match=app_ok mandatory persistent;
    }
}
```

| Syntax | Default | Context |
| --- | --- | --- |
| `health_check [parameters];` | none | `location` |
| `match name { ... }` | none | `http` |

[`health_check`](https://nginx.org/en/docs/http/ngx_http_upstream_hc_module.html#health_check) "Enables periodic health checks of the servers in a group referenced in the surrounding location." With no parameters, "nginx will send "/" requests to each server in the backend group every five seconds. If any communication error or timeout occurs, or a proxied server responds with the status code other than 2xx or 3xx, the health check will fail, and the server will be considered unhealthy." Its parameters:

- **`interval=time`**, 5 seconds by default; **`jitter=time`** "sets the time within which each health check will be randomly delayed", none by default, so that checks to many servers do not all start at the same moment.
- **`fails=number`** and **`passes=number`**, 1 each: consecutive failed checks to call a server unhealthy, and consecutive passed checks to call it healthy again. `passes=3` keeps a flapping server out until it has answered three times in a row.
- **`uri=uri`**, `/` by default: here `/health`.
- **`mandatory [persistent]`** (1.11.7): a server starts in the "checking" state, with no client requests, until its first check passes, so a new or restarted server gets traffic only once it has proved itself. **`persistent`** (1.19.7) lets servers that were healthy before a reload skip that.
- **`match=name`**: the tests a response must pass, below; "By default, the response should have status code 2xx or 3xx."
- **`port=number`** (1.9.7): check on another port than the server's, such as a separate management port.
- **`type=grpc [grpc_service=name] [grpc_status=code]`** (1.19.5): the gRPC Health Checking Protocol, for gRPC back ends ([[grpc-and-http2-backends]]).
- **`keepalive_time=time`** (1.21.7): reuse connections for checks; "By default keepalive connections are disabled."

"If several health checks are defined for the same group of servers, a single failure of any check will make the corresponding server be considered unhealthy. Client requests are not passed to unhealthy servers and servers in the "checking" state." And "most of the variables will have empty values when used with health checks", since there is no client request behind a check.

[`match`](https://nginx.org/en/docs/http/ngx_http_upstream_hc_module.html#match) "Defines the named test set used to verify responses to health check requests." The tests:

- **`status`**: `status 200;`, `status ! 500;`, `status 200 204;`, `status 200-399;`, `status ! 400-599;`.
- **`header`**: `header Content-Type = text/html;`, `!=`, `~` and `!~` with a regular expression, `header Host;` (present), `header ! X-Accel-Redirect;` (absent).
- **`body`**: `body ~ "Welcome to nginx!";` and `body !~ ...`; "Only the first 256k of the response body are examined."
- **`require $variable ...;`** (1.15.9): "all specified variables are not empty and not equal to "0"", which lets a `map` decide.

"If several tests are specified, the response matches only if it matches all tests." The `app_ok` block above passes labapp's healthy answer, `{"app": "app1", "health": "ok"}`, and fails its sick one.

### The same for TCP and UDP

[`ngx_stream_upstream_hc_module`](https://nginx.org/en/docs/stream/ngx_stream_upstream_hc_module.html), also "available as part of our commercial subscription", does it for the stream module ([[stream-tcp-and-udp]]):

| Syntax | Default | Context |
| --- | --- | --- |
| `health_check [parameters];` | none | `server` |
| `health_check_timeout timeout;` | `health_check_timeout 5s;` | `stream`, `server` |
| `match name { ... }` | none | `stream` |

- **[`health_check`](https://nginx.org/en/docs/stream/ngx_stream_upstream_hc_module.html#health_check)** in a stream `server` checks "that a TCP connection can be established to each server every five seconds", with the same `interval`, `jitter`, `fails`, `passes`, `mandatory [persistent]`, `match` and `port`, and **`udp`** (1.9.13), which sends the string "nginx health check" and passes if no ICMP "Destination Unreachable" comes back.
- **[`health_check_timeout`](https://nginx.org/en/docs/stream/ngx_stream_upstream_hc_module.html#health_check_timeout)** "overrides the proxy_timeout value for health checks."
- **[`match`](https://nginx.org/en/docs/stream/ngx_stream_upstream_hc_module.html#match)** holds **`send string`**, bytes to write, and **`expect string | ~ regex`**, what the answer must contain; the docs' example sends `GET / HTTP/1.0\r\nHost: localhost\r\n\r\n` and expects `~ "200 OK"`. Only the first `proxy_buffer_size` bytes of the answer are read.

## The rest of what NGINX Plus adds here

| NGINX Plus only | What it does | The open-source way |
| --- | --- | --- |
| [`slow_start=time`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#slow_start) on `server` | "sets the time during which the server will recover its weight from zero to a nominal value, when unhealthy server becomes healthy, or when the server becomes available after a period of time it was considered unavailable". Not with `hash`, `ip_hash` or `random` | Bring a server back with a low `weight` and raise it over a few reloads; or Angie, whose open-source `server` has `slow_start` |
| [`queue number [timeout=time];`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#queue) (1.5.12) | "If an upstream server cannot be selected immediately while processing a request, the request will be placed into the queue"; when it is full, or after `timeout` (60 seconds), the client gets 502. Useful with `max_conns` | None in nginx: a request with no server gets 502 at once. Limit at the door with `limit_conn` and `limit_req` ([[rate-and-connection-limits]]), keep a `backup`, or queue in HAProxy, whose servers' `maxconn` queues by design |
| [`ntlm;`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#ntlm) (1.9.2) | "Allows proxying requests with NTLM Authentication. The upstream connection is bound to the client connection once the client sends a request with the "Authorization" header field value starting with "Negotiate" or "NTLM"" | NTLM authenticates a connection, not a request, so HTTP proxying with a shared pool breaks it; proxy the port at the TCP level with the stream module, one back end connection per client connection |
| `sticky learn ... sync` and the zone_sync module | shares learned sessions between nginx instances, below | `sticky cookie` or `sticky route`, which keep no state in nginx |
| `state file;` and the API module | change servers at run time and keep the changes ([[upstreams-and-load-balancing]]) | edit the configuration and reload, as the script below does |

### Sessions across a cluster: zone_sync

The [zone_sync module](https://nginx.org/en/docs/stream/ngx_stream_zone_sync_module.html) (1.13.8) "provides the necessary support for synchronizing contents of shared memory zones between nodes of a cluster ... Currently, it is possible to synchronize HTTP sticky sessions, information about excessive HTTP requests, and key-value pairs both in http and stream." So with `sticky learn ... zone=client_sessions:1m sync;` two NGINX Plus instances behind one address know each other's sessions, and `limit_req` counts across both. It runs in a stream `server`:

```nginx
# NGINX Plus only, from the module's documentation
stream {
    server {
        zone_sync;
        listen 127.0.0.1:12345;

        # cluster of 2 nodes
        zone_sync_server a.example.com:12345;
        zone_sync_server b.example.com:12345;
    }
}
```

| Directive | Default | What it sets |
| --- | --- | --- |
| `zone_sync;` | none | "Enables the synchronization of shared memory zones between cluster nodes", in a stream `server` |
| `zone_sync_server address [resolve];` | none | a cluster node; one name with `resolve` and a `resolver` finds them all in DNS, or several lines name them; "All cluster nodes should use the same configuration" |
| `zone_sync_buffers number size;` | `zone_sync_buffers 8 4k\|8k;` | the per-zone buffers for pushing a zone's contents |
| `zone_sync_recv_buffer_size size;` | `4k\|8k` | the per-connection receive buffer |
| `zone_sync_interval time;` | `zone_sync_interval 1s;` | how often a zone is polled for updates |
| `zone_sync_timeout timeout;` | `zone_sync_timeout 5s;` | the longest silence on a connection to a node |
| `zone_sync_connect_timeout time;` | `zone_sync_connect_timeout 5s;` | connecting to a node |
| `zone_sync_connect_retry_interval time;` | `zone_sync_connect_retry_interval 1s;` | between connection attempts |
| `zone_sync_ssl on \| off;` | `zone_sync_ssl off;` | TLS between nodes |
| `zone_sync_ssl_certificate file;`, `zone_sync_ssl_certificate_key file;`, `zone_sync_ssl_password_file file;` | none | this node's client certificate, its key, and the key's passphrases |
| `zone_sync_ssl_trusted_certificate file;`, `zone_sync_ssl_verify on \| off;`, `zone_sync_ssl_verify_depth number;`, `zone_sync_ssl_crl file;` | none, `off`, `1`, none | verifying the other node's certificate |
| `zone_sync_ssl_name name;`, `zone_sync_ssl_server_name on \| off;` | the `zone_sync_server` host, `off` | the name verified and sent by SNI (1.15.7) |
| `zone_sync_ssl_protocols ...;`, `zone_sync_ssl_ciphers ciphers;`, `zone_sync_ssl_conf_command name value;` | `TLSv1.2 TLSv1.3`, `DEFAULT`, none | protocols, ciphers, and raw OpenSSL commands (1.19.4) |

These are the TLS directives of [[mutual-tls-and-upstream-tls]] under another prefix. A node stopped with QUIT "will finish zone synchronization and gracefully close open connections". Open source has no equivalent; keep affinity in the cookie instead, so that any instance reads it the same way.

## The open-source way: a health script

Open-source nginx cannot ask, but something next to it can, and tell nginx by changing its configuration. The **sidecar health script** below is one pass of an active check: it asks each server's `/health` itself, writes the group with `down` on the servers that failed, and reloads only when the group changed. Run it every few seconds from a timer, cron or a supervisor, and nginx has an active check. It is run with `sh`, so it needs no `#!` line:

```sh runnable
mkdir -p ~/lab/hc
tee ~/lab/hc/check-app.sh > /dev/null <<'EOF'
# check-app.sh: one pass of an active health check for the group "app".
# Asks each server's /health, writes the group with "down" on the servers
# that failed, and reloads nginx only when the group changed. If every
# server fails it marks none down: better to keep trying than to answer 502.
out=/etc/nginx/conf.d/app-upstream.conf
list=$(mktemp); new=$(mktemp); old=$(mktemp)
up=0
for port in 8081 8082 8083; do
    if curl -fsS -m 2 -o /dev/null "http://127.0.0.1:$port/health" 2>/dev/null; then
        echo "$port up" >> "$list"; up=$((up + 1))
    else
        echo "$port down" >> "$list"
    fi
done
{
    echo "upstream app {"
    echo "    zone app 64k;"
    while read -r port state; do
        if [ "$state" = down ] && [ "$up" -gt 0 ]; then
            echo "    server 127.0.0.1:$port down;"
        else
            echo "    server 127.0.0.1:$port;"
        fi
    done < "$list"
    echo "}"
} > "$new"
if cmp -s "$new" "$out"; then
    : # unchanged: nothing to do
else
    [ -f "$out" ] && cp "$out" "$old"
    sudo install -m 644 "$new" "$out"
    if sudo nginx -t -q; then
        sudo nginx -s reload
        echo "reloaded: $(grep -c ' down;' "$out") of 3 down"
    else
        [ -s "$old" ] && sudo install -m 644 "$old" "$out"
        echo "nginx -t failed; the previous group stays" >&2
    fi
fi
rm -f "$list" "$new" "$old"
EOF
```

- **`curl -fsS -m 2`**: `-f` makes curl fail on a status of 400 or more, so a 503 and a refused connection both fail; `-m 2` caps each check at two seconds, so a hung server cannot stall the pass.
- **`mktemp`** makes private temporary files: the list of results, the new group, and a copy of the old one.
- **The `while read` loop** writes `down` on a failed server, **unless every server failed** (`up` is 0). Then it marks none, the same choice AWS's load balancer makes: "if all targets fail health checks at the same time in all enabled Availability Zones, the load balancer fails open". A group with every server `down` would answer 502 to everyone, perhaps because of a fault in the check itself.
- **`cmp -s`** compares the new group with the file in place, quietly, and is true when they are the same; then the pass does nothing (`:` is the shell's command that does nothing) and there is no reload. A reload every few seconds would start new workers each time and reset the passive checks' failure marks (the first lesson), so the script reloads only on a change.
- **`sudo install -m 644`** copies the new group into place, readable by all, so the next `cmp` can read it.
- **`sudo nginx -t -q`** tests the whole configuration quietly (`-q` shows errors only). If it passes, `nginx -s reload`; if not, the old group goes back, so a later reload by someone else does not fail on the script's file.

The server block refers to the group the script writes:

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test;

    location / {
        proxy_pass http://app;
    }
}
EOF
```

```console runnable
$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083

$ sh ~/lab/hc/check-app.sh; cat /etc/nginx/conf.d/app-upstream.conf; sh ~/lab/hc/check-app.sh; echo "second pass: exit $?, nothing printed, no reload"
reloaded: 0 of 3 down
upstream app {
    zone app 64k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
}
second pass: exit 0, nothing printed, no reload
```
<!-- capture: the first pass writes the group and reloads; the second changes nothing -->

Now make app2 sick, the case passive checks could not see:

```console runnable
$ nlab sick app2; sh ~/lab/hc/check-app.sh; grep 8082 /etc/nginx/conf.d/app-upstream.conf
app2: /health answers 503
reloaded: 1 of 3 down
    server 127.0.0.1:8082 down;

$ i=0; until [ "$(for j in 1 2 3; do curl -sS -m 10 http://example.test/ | jq -r .app; done | grep -c app2)" = 0 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for j in 1 2 3 4 5 6; do curl -sS -m 10 http://example.test/ | jq -r .app; done | paste -sd ' ' -
app1 app3 app1 app3 app1 app3
```
<!-- capture: app2 marked down, then only app1 and app3 answer -->

The wait loop sends three requests at a time until none of them reaches app2, the sign that the new workers took over. app2 still runs and still answers `/`, but nginx no longer sends it anything. Make it well, and a stopped server too:

```console runnable
$ nlab well app2; nlab kill app3; sh ~/lab/hc/check-app.sh; grep -E '808[23]' /etc/nginx/conf.d/app-upstream.conf
app2: /health answers 200
app3 stopped
reloaded: 1 of 3 down
    server 127.0.0.1:8082;
    server 127.0.0.1:8083 down;

$ nlab revive app3; nlab sick app1; nlab sick app2; nlab sick app3; sh ~/lab/hc/check-app.sh; grep -c ' down;' /etc/nginx/conf.d/app-upstream.conf
app3 on http://127.0.0.1:8083
app1: /health answers 503
app2: /health answers 503
app3: /health answers 503
reloaded: 0 of 3 down
0
```
<!-- capture: app2 back and app3 down; then all three sick, and the script marks none down -->

A refused connection fails the check like a 503. And with all three sick, the script failed open: every server stays in the group, and clients keep being served by servers that may still answer them.

```console runnable
$ nlab well app1; nlab well app2; nlab well app3; sh ~/lab/hc/check-app.sh; echo "exit $?"
app1: /health answers 200
app2: /health answers 200
app3: /health answers 200
exit 0
```
<!-- capture: all well, and nothing to change since the group already marks none down -->

**What this script does not do**, and a production one would:

- **Run by itself.** Here you run it; in production a systemd timer, cron (once a minute at best, too slow on its own) or a loop under a supervisor runs it every few seconds. It is then a process to monitor too.
- **Count.** One failed check marks a server down and one pass brings it back. Keep a count per server in files to get `fails` and `passes`, so a single slow answer does not cause a reload.
- **Check from where nginx is.** It asks from the same machine, which is right here; a script elsewhere sees another network.
- **Cover the gaps.** A server that dies between two passes is still nginx's to find, by passive checks: keep `max_fails` on.
- **Avoid reloads.** Each change is a reload, which is cheap but starts new workers; on a host with long-lived WebSocket connections, old workers linger until those end ([[reloads-and-upgrades]]).

With `drain` instead of `down` in the script, a sick server keeps its bound sessions; that is rarely what you want for a sick one, but it is the previous lesson's tool for planned work.

```console runnable
$ sudo rm /etc/nginx/conf.d/app.conf /etc/nginx/conf.d/app-upstream.conf; sudo nginx -s reload; rm -rf ~/lab/hc
```

## The other open-source ways

- **`drain` and `down` by hand**, the previous lesson, for planned work: open source since 1.29.6, applied by a reload.
- **Angie**, the fork by former nginx developers ([[forks-and-relatives]]), has in its open-source edition a `server` with both `slow_start` and `drain`, and `sticky`. Its active check, [`upstream_probe`](https://en.angie.software/angie/docs/configuration/modules/http/http_upstream_probe/), with `interval`, `fails`, `passes`, `uri`, `essential` and `persistent`, is marked "(PRO)", as is its `queue`: like NGINX Plus, the active part is in the commercial edition.
- **Third-party modules**, which mean building nginx with them ([[modules-and-building-from-source]]): Tengine's [`ngx_http_upstream_check_module`](https://tengine.taobao.org/document/http_upstream_check.html), "Add proactive health check for the upstream servers", configured as `check interval=3000 rise=2 fall=5 timeout=1000 type=http;` with `check_http_send` and `check_http_expect_alive`; and OpenResty's [lua-resty-upstream-healthcheck](https://github.com/openresty/lua-resty-upstream-healthcheck), "Health Checker for Nginx Upstream Servers in Pure Lua", which needs ngx_lua and ngx_lua_upstream compiled in.
- **Something in front, or around**: a load balancer with active checks ahead of several nginx instances, or an orchestrator that removes an instance that fails its checks before nginx sees it, such as Kubernetes readiness probes ([[nginx-and-kubernetes]]).

```mistakes
- **Copying a `health_check` line from NGINX Plus docs into open-source nginx.** `nginx -t` fails with an unknown directive.
- **A health script that reloads on every pass.** Workers restart every few seconds and passive failure marks never last.
- **Marking every server down when every check fails.** A fault in the check, or in the network to it, then takes the whole site down; fail open.
- **Turning passive checks off because a script checks.** Between two passes only `max_fails` notices a dead server.
- **Expecting `ntlm`-style authentication to work through a pooled HTTP proxy.** NTLM binds to a connection; use TCP proxying.
```

## Practice

```quiz
id: ac-gaps
question: "What can an active check do that open-source nginx's passive checks cannot? Choose all that apply."
options:
  - text: "Take out a server whose /health says sick while its other requests succeed"
    correct: true
  - text: "Find a dead server before any client request goes to it"
    correct: true
  - text: "Put a recovered server back without a client's request having to try it"
    correct: true
  - "Retry a failed request on another server"
explain: "Retries are proxy_next_upstream, in open source; asking is health_check, in NGINX Plus."
```

```quiz
id: ac-defaults
question: "NGINX Plus, `health_check;` with no parameters. What is checked, and when does a server fail?"
options:
  - text: "`/` on every server every 5 seconds; an error, a timeout, or a status other than 2xx or 3xx fails it"
    correct: true
  - "`/health` every 10 seconds; only a 503 fails it"
  - "A TCP connection every second"
  - "Nothing until a match block is defined"
explain: "fails=1 and passes=1 by default: one failed check marks it unhealthy, one passed check healthy again."
```

```quiz
id: ac-mandatory
question: "What does `mandatory` on NGINX Plus's health_check do?"
options:
  - "Makes every location in the server check"
  - text: "Keeps a server in the checking state, with no client requests, until its first check passes"
    correct: true
  - "Makes a failed check stop nginx"
  - "Requires a match block"
explain: "persistent then lets servers healthy before a reload skip the wait."
```

```quiz
id: ac-zonesync
question: "Two NGINX Plus instances behind one address use `sticky learn`. What makes a session learned by one known to the other?"
options:
  - "Nothing: learn cannot do that"
  - text: "The `sync` parameter of `sticky learn`, with `zone_sync` and `zone_sync_server` in a stream server"
    correct: true
  - "A shared `state` file"
  - "`zone` with the same name in both"
explain: "Open source has no such module; the cookie and route methods need no shared state."
```

```quiz
id: ac-script
question: "A health script marks failing servers down and reloads nginx. Why should it reload only when the group changed?"
options:
  - "nginx refuses two reloads a minute"
  - text: "Each reload starts new workers and clears the passive checks' failure marks"
    correct: true
  - "A reload drops requests in flight"
  - "Reloads need a restart afterwards"
explain: "Old workers finish their requests; nothing is dropped, but the run-time state starts afresh."
```

```quiz
id: ac-failopen
question: "Every server's /health fails at once. What should a health script do, and why?"
options:
  - "Mark all of them down, so nginx answers 502 quickly"
  - text: "Mark none of them down, failing open: the check itself may be what is broken"
    correct: true
  - "Stop nginx"
  - "Mark one at random down"
explain: "AWS's Application Load Balancer fails open the same way when all targets are unhealthy."
```

```task
id: ac-hc
title: An active check for the api group
goal: |
  `app1`, `app2` and `app3` run on 127.0.0.1:8081 to 8083. Write a script `~/lab/hc/check-api.sh`, run with `sh`, that makes one pass of an active check:

  - it asks each server's `/health` on 127.0.0.1 directly;
  - it writes `/etc/nginx/conf.d/api-upstream.conf`, holding an upstream group named `api` with a zone and the three servers, with `down` on each one whose `/health` did not answer 200 (a stopped server included), unless all three failed;
  - it reloads nginx with `sudo nginx -s reload`, after `sudo nginx -t`, only when that file changed.

  Also write `/etc/nginx/conf.d/api.conf`, a server for `api.example.test` on port 80 that proxies to `api`, and run the script once so nginx has the group.
setup: |
  nlab backends 3 > /dev/null
  nlab well app1 > /dev/null; nlab well app2 > /dev/null; nlab well app3 > /dev/null
  mkdir -p /home/learner/lab/hc
hints:
  - "Start from this lesson's `check-app.sh`: change the group's name, its zone and the file it writes."
  - "Write the script with `tee ~/lab/hc/check-api.sh > /dev/null <<'EOF'`, and leave out a `#!` line."
  - "`cmp -s new old` is true when the two files are the same: then stop without reloading."
checks:
  - name: after a pass, api.example.test answers from the group
    run: |
      sh /home/learner/lab/hc/check-api.sh > /dev/null 2>&1; curl -sS -m 10 http://api.example.test/ 2>&1 | jq -r .app 2>&1
    match: 'app[123]'
    within: 30
  - name: with app2 sick, a pass takes it out of rotation
    run: |
      nlab sick app2 > /dev/null; sh /home/learner/lab/hc/check-api.sh > /dev/null 2>&1
      i=0; ok=no
      while [ $i -lt 40 ]; do
        b=$(curl -sS -m 5 http://127.0.0.1:8082/count | jq .count)
        for j in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null http://api.example.test/ 2>/dev/null; done
        a=$(curl -sS -m 5 http://127.0.0.1:8082/count | jq .count)
        if [ "$a" = "$b" ]; then ok=yes; break; fi
        i=$((i + 1)); sleep 0.25
      done
      echo "app2 out of rotation: $ok"
    expect: "app2 out of rotation: yes"
  - name: once app2 is well, a pass brings it back within a few requests
    run: |
      nlab well app2 > /dev/null; sh /home/learner/lab/hc/check-api.sh > /dev/null 2>&1
      i=0; got=no
      while [ $i -lt 40 ]; do
        if curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q '"app2"'; then got=yes; break; fi
        i=$((i + 1)); sleep 0.25
      done
      echo "app2 answers again: $got"
    expect: "app2 answers again: yes"
  - name: a stopped app3 is marked down
    run: |
      nlab kill app3 > /dev/null; sh /home/learner/lab/hc/check-api.sh > /dev/null 2>&1
      l=$(grep '127\.0\.0\.1:8083' /etc/nginx/conf.d/api-upstream.conf 2>&1)
      nlab revive app3 > /dev/null; sh /home/learner/lab/hc/check-api.sh > /dev/null 2>&1
      if echo "$l" | grep -Eq '127\.0\.0\.1:8083[^;]*[[:space:]]down([[:space:]]|;)'; then echo "app3 was marked down"; else echo "app3's line was: $l"; fi
    expect: app3 was marked down
  - name: with all three sick, a pass marks none down
    run: |
      for k in 1 2 3; do nlab sick app$k > /dev/null; done; sh /home/learner/lab/hc/check-api.sh > /dev/null 2>&1
      n=$(grep -cE '[[:space:]]down([[:space:]]|;)' /etc/nginx/conf.d/api-upstream.conf)
      for k in 1 2 3; do nlab well app$k > /dev/null; done; sh /home/learner/lab/hc/check-api.sh > /dev/null 2>&1
      echo "$n marked down"
    expect: 0 marked down
  - name: with nothing changed, a pass does not reload
    run: |
      sh /home/learner/lab/hc/check-api.sh > /dev/null 2>&1
      b=$(grep -c 'signal process started' /var/log/nginx/error.log)
      sh /home/learner/lab/hc/check-api.sh > /dev/null 2>&1; sh /home/learner/lab/hc/check-api.sh > /dev/null 2>&1
      a=$(grep -c 'signal process started' /var/log/nginx/error.log)
      echo "$((a - b)) reload(s) with nothing changed"
    expect: "0 reload(s) with nothing changed"
solution: |
  mkdir -p ~/lab/hc
  tee ~/lab/hc/check-api.sh > /dev/null <<'EOF'
  out=/etc/nginx/conf.d/api-upstream.conf
  list=$(mktemp); new=$(mktemp); old=$(mktemp)
  up=0
  for port in 8081 8082 8083; do
      if curl -fsS -m 2 -o /dev/null "http://127.0.0.1:$port/health" 2>/dev/null; then
          echo "$port up" >> "$list"; up=$((up + 1))
      else
          echo "$port down" >> "$list"
      fi
  done
  {
      echo "upstream api {"
      echo "    zone api 64k;"
      while read -r port state; do
          if [ "$state" = down ] && [ "$up" -gt 0 ]; then
              echo "    server 127.0.0.1:$port down;"
          else
              echo "    server 127.0.0.1:$port;"
          fi
      done < "$list"
      echo "}"
  } > "$new"
  if cmp -s "$new" "$out"; then
      : # unchanged: nothing to do
  else
      [ -f "$out" ] && cp "$out" "$old"
      sudo install -m 644 "$new" "$out"
      if sudo nginx -t -q; then
          sudo nginx -s reload
      else
          [ -s "$old" ] && sudo install -m 644 "$old" "$out"
      fi
  fi
  rm -f "$list" "$new" "$old"
  EOF
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;

      location / {
          proxy_pass http://api;
      }
  }
  EOF
  sh ~/lab/hc/check-api.sh
```

## How others do it

Every load balancer in this course faces the same three questions: how it learns a server is unwell, what it does with the request in hand, and how it keeps a client on one server. They answer them differently, and open-source nginx is the one that does not ask.

| | Active checks | Passive checks | Retries | Affinity | Draining |
| --- | --- | --- | --- | --- | --- |
| **nginx** | NGINX Plus only: `health_check`, `match` | `max_fails`, `fail_timeout`; failures defined by `proxy_next_upstream` | `proxy_next_upstream`, `_tries`, `_timeout`; POST, LOCK, PATCH not retried once sent | `sticky cookie`, `route`, `learn` (1.29.6); `ip_hash`, `hash` | `drain`, `down`, by reload; at run time with NGINX Plus's API |
| **Apache httpd** | mod_proxy_hcheck: `hcmethod` TCP, OPTIONS, HEAD, GET; `hcinterval` 30 s, `hcfails`, `hcpasses`, `hcexpr` | a worker in error is skipped for `retry` (60 s); `failonstatus`, `failontimeout` | `maxattempts`: one less than the number of workers | `stickysession` with `route=` on each member | status `N` (drain), `H` (hot standby); the balancer manager at run time |
| **HAProxy** | `check` with `inter` 2 s, `fall` 3, `rise` 2; `option httpchk`, `http-check expect`; agent checks | `observe layer4` or `layer7`, `error-limit` 10, `on-error` | `retries`; `option redispatch` | `cookie NAME insert indirect nocache` and `cookie` per server; stick tables | agent checks can answer `drain` |
| **Caddy** | `health_uri`, `health_interval` 30 s, `health_fails`, `health_passes` | `fail_duration` (off by default), `max_fails`, `unhealthy_status`, `unhealthy_latency` | `lb_retries`, `lb_try_duration`; only GET retried after a failed round trip | `lb_policy cookie`, cookie `lb`, HMAC-SHA256 | remove the upstream from the configuration |
| **Traefik** | `healthCheck`: `path`, `interval` 30 s, `timeout` 5 s | `passiveHealthCheck`: `failureWindow` 10 s, `maxFailedAttempts` 1 | the Retry middleware; non-idempotent methods off by default | `sticky.cookie` | the provider: remove the container or endpoint |
| **Envoy** | `health_checks` per cluster: HTTP, gRPC, L3/L4, Redis, Thrift | outlier detection: `consecutive_5xx` 5, `interval` 10 s, `base_ejection_time` 30 s, `max_ejection_percent` 10% | `retry_policy`, `num_retries` 1 | `RING_HASH` or `MAGLEV` with a route `hash_policy`, a cookie Envoy can generate | endpoints removed or changed by the control plane |
| **AWS ALB** | target group health checks: every 30 s, 5 s timeout, 5 to pass, 2 to fail, matcher 200; fails open | | | duration-based (an ALB cookie) or application-cookie stickiness | deregistration: the target is `draining` |

**Apache httpd.** [mod_proxy_hcheck](https://httpd.apache.org/docs/2.4/mod/mod_proxy_hcheck.html) (2.4.21) "provides for dynamic health checking of balancer members (workers)", "done independently of the actual reverse proxy requests": per `BalancerMember`, `hcmethod` picks TCP, OPTIONS, HEAD or GET (the `...11` forms, 2.4.55, use HTTP/1.1), `hcinterval` defaults to 30 seconds, `hcfails` and `hcpasses` to 1, and `hcexpr` names a `ProxyHCExpr` test such as `{%{REQUEST_STATUS} =~ /^[234]/}` or a body check. It is open source, unlike nginx's. Passively, a worker that errs goes into an error state and, per [mod_proxy](https://httpd.apache.org/docs/2.4/mod/mod_proxy.html)'s `retry`, "Apache httpd will not forward any requests to that server until the timeout expires", 60 seconds by default; `failonstatus` and `failontimeout` add statuses and read timeouts, like nginx's `http_5xx` and `timeout`. Unlike nginx since 1.11.5, its `forcerecovery`, on by default, forces "the immediate recovery of all workers ... if all workers of a balancer are in error state". [mod_proxy_balancer](https://httpd.apache.org/docs/2.4/mod/mod_proxy_balancer.html)'s `stickysession=ROUTEID` "extracts the value of the cookie and looks for a member worker with route equal to that value", nginx's `sticky route`, and with Tomcat's `JSESSIONID` "it only uses the part behind the dot". Status `N` is drain: "will only accept existing sticky sessions destined for itself", and the balancer manager changes members at run time.

**HAProxy.** Health checking is its home ground ([3.2 manual](https://www.haproxy.org/download/3.2/doc/configuration.txt), [health checks](https://www.haproxy.com/documentation/haproxy-configuration-tutorials/reliability/health-checks/)). `check` on a `server` line "enables health checks"; `inter` "defaults to 2000 ms", `fall` (3) failed checks take a server down and `rise` (2) bring it back; `option httpchk` with `http-check send` and `http-check expect status 200` make them HTTP. Passive checks exist too: `observe layer7` "enables health adjusting based on observing communication with the server", and after `error-limit` (10) consecutive errors, `on-error` acts, by default `fail-check`, "simulate a failed check". Affinity is `cookie SERVER_USED insert indirect nocache` in the backend and `cookie s1` on each server ([session persistence](https://www.haproxy.com/documentation/haproxy-configuration-tutorials/proxying-essentials/session-persistence/)): `insert` adds the cookie, `indirect` sends none "to a client which already has a valid one", `nocache` marks such answers uncacheable. And a bound client of a dead server is kept there unless `option redispatch`, which "will allow the proxy to break cookie or consistent hash based persistence and redistribute them to a working server"; nginx moves such a client by default. Agent checks let a program on the server report `drain` or a weight. `slowstart` and per-server queues are open source.

**Caddy.** [`reverse_proxy`](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy) has both kinds, open source. Active: `health_uri` "is the URI path (and optional query) for active health checks", with `health_interval` 30 s, `health_timeout` 5 s, `health_status`, `health_body`, `health_fails` and `health_passes`. Passive: `fail_duration` "defines how long to remember a failed request. A duration > 0 enables passive health checking; the default is 0 (off)", with `max_fails`, `unhealthy_status` and `unhealthy_latency`, so an answer that is merely slow can count as a failure; nginx counts slowness only when it passes a timeout. Retries are off by default (`lb_retries`, `lb_try_duration`), and "By default, only GET requests are retried" once a request reached the upstream, while a failed connection "is always allowed". `lb_policy cookie` sets a cookie, `lb` by default, whose value "is the upstream dial address of the chosen upstream, hashed with HMAC-SHA256".

**Traefik.** A service's [`healthCheck`](https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/) takes a `path`, an `interval` of 30 s and a `timeout` of 5 s, "to remove unhealthy servers from the load balancing rotation", and considers a server healthy for 2XX and 3XX answers; `passiveHealthCheck` checks "rely on real traffic to assess server health", with a `failureWindow` of 10 s and `maxFailedAttempts` of 1, nginx's defaults in other words. `sticky.cookie` binds clients, and "If the server specified in the cookie becomes unhealthy, the request will be forwarded to a new server". The [Retry middleware](https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/retry/) "retries requests a given number of times to a backend server if that server does not reply", and like nginx leaves POST, LOCK and PATCH alone unless `retryNonIdempotentMethod`. Draining is mostly the provider's job: a container that stops being ready leaves the service.

**Envoy.** "Active health checking can be configured on a per upstream cluster basis" ([health checking](https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/intro/arch_overview/upstream/health_checking.rst)), over HTTP, gRPC, L3/L4, Redis or Thrift. Passive checking is **outlier detection** ([outlier](https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/intro/arch_overview/upstream/outlier.rst)): a host with `consecutive_5xx` errors (5 by default) or consecutive gateway failures is ejected for `base_ejection_time` (30 s) times the number of times it has been ejected in a row, checked every `interval` (10 s), and never more than `max_ejection_percent` (10%) of the cluster at once ([defaults](https://raw.githubusercontent.com/envoyproxy/envoy/main/api/envoy/config/cluster/v3/outlier_detection.proto)). That cap is the protection nginx lacks: one slow request could empty nginx's pool, but never more than a tenth of Envoy's. Retries are a route's `retry_policy`, `num_retries` "defaults to 1". Affinity is consistent hashing: the `RING_HASH` or `MAGLEV` load balancer "implements consistent hashing to upstream hosts" ([load balancers](https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/intro/arch_overview/upstream/load_balancing/load_balancers.rst)), with a route's `hash_policy`; its cookie form can generate the cookie: "If specified, a cookie with the TTL will be generated if the cookie is not present" ([route components](https://raw.githubusercontent.com/envoyproxy/envoy/main/api/envoy/config/route/v3/route_components.proto)).

**The cloud load balancers.** An AWS Application Load Balancer (ALB) "periodically sends requests to its registered targets to test their status" ([target group health checks](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/target-group-health-checks.html)): by default every 30 seconds with a 5-second timeout, 5 consecutive passes to call a target healthy and 2 failures to call it unhealthy, success meaning status 200. "If a target group contains only unhealthy registered targets, the load balancer routes requests to all those targets": it fails open, as the script above does. A deregistered target is `draining` while its connections finish. Stickiness is duration-based, "with a cookie generated automatically by the ALB", or, since 2021, application-based, on the application's own cookie ([announcement](https://aws.amazon.com/about-aws/whats-new/2021/02/application-load-balancer-supports-application-cookie-stickiness/)): nginx's `sticky cookie` and `sticky learn`. Google Cloud's load balancers check every 5 seconds with a 5-second timeout and 2 probes either way ([health checks](https://docs.cloud.google.com/load-balancing/docs/health-check-concepts)). A cloud load balancer in front of nginx usually does the active checking of the nginx instances themselves, while nginx's passive checks watch the applications behind it.

When you would pick each for this job:

- **nginx (open source)**, when passive checks, bounded retries and cookie affinity are enough, or a small health script closes the gap, and nginx does the rest of the front door's work anyway.
- **NGINX Plus**, when you want nginx with active checks, slow start, queues, shared sessions and run-time changes, and a support contract.
- **Apache httpd**, when it already serves the site: open-source active checks and drain, at the cost of a less load-balancer-shaped configuration.
- **HAProxy**, when balancing is the main job: the richest open-source checks, agents, slow start, queues, and a runtime API.
- **Caddy**, when a small deployment wants active and passive checks and cookie affinity in a few lines.
- **Traefik**, when back ends come and go with containers, and their readiness decides membership.
- **Envoy**, when a control plane manages many proxies, and outlier detection with an ejection cap fits the fleet.
- **A cloud load balancer**, when the provider can check and replace whole instances, including your nginx ones.

```quiz
id: ac-others-oss
question: "Which of these offer active health checks in their open-source edition? Choose all that apply."
options:
  - text: "HAProxy"
    correct: true
  - text: "Caddy"
    correct: true
  - text: "Apache httpd, with mod_proxy_hcheck"
    correct: true
  - "nginx"
  - "Angie"
explain: "nginx's health_check is NGINX Plus only, and Angie's upstream_probe is Angie PRO."
```

```quiz
id: ac-others-redispatch
question: "A client is bound by a cookie to a server that has died. Which one keeps sending it there unless told otherwise?"
options:
  - "nginx with sticky cookie"
  - text: "HAProxy, without `option redispatch`"
    correct: true
  - "Traefik with sticky.cookie"
  - "Apache httpd with stickysession, at its defaults"
explain: "nginx and Traefik move the client to a working server; HAProxy needs option redispatch to break the persistence."
```

```quiz
id: ac-others-eject
question: "Which setting stops a passive check from taking out more than a share of the servers at once?"
options:
  - text: "Envoy's `max_ejection_percent` in outlier detection"
    correct: true
  - "nginx's `fail_timeout`"
  - "HAProxy's `rise`"
  - "Caddy's `fail_duration`"
explain: "10% by default. nginx has no such cap: one slow request can mark every server failed."
```
