---
id: routes-and-failover
title: "Routes, load balancing and failover"
summary: "Give the front door its two dynamic routes. /api/ goes to an upstream group of app1 and app2 in turn, with the forwarding headers, short timeouts, kept-alive connections, retries on the next server, and app3 as a backup when both are out. /account/ runs one PHP front controller through PHP-FPM. Then break it: stop one back end and both, and watch every request still answer; make one sick, and see that nginx alone does not notice, so a small script asks each server's health page and marks the sick one down."
minutes: 45
objectives:
  - "Define an upstream group with a shared zone, max_fails and fail_timeout, and a backup server, and say what nginx keeps alive by default since 1.29.7"
  - "Keep the forwarding headers, the timeouts and the retry rules in one snippet, with tries enough to reach the backup"
  - "Route a prefix to PHP-FPM with one front controller, and read what PHP received"
  - "Prove failover by stopping back ends, and read each failure in the error log"
  - "Add active health checks to open-source nginx with a script that rewrites the group and reloads, and name the Plus-only module that does it inside nginx"
sources:
  - title: "nginx: ngx_http_upstream_module"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
  - title: "nginx: ngx_http_proxy_module"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
  - title: "nginx: ngx_http_fastcgi_module"
    url: https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html
  - title: "nginx: ngx_http_upstream_hc_module (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_hc_module.html
---

## Where this lesson starts

Rebuild the door as the TLS lesson left it: the skeleton, then HTTPS from Pebble with HTTP/3. The block waits until the certificate is served.

```sh runnable
@include shared/stage1.sh
@include shared/stage2.sh
@include shared/apply.sh
```

The requirements this lesson meets:

- **R4**: `/api/` passed to app1 and app2 in turn, with the right headers, short timeouts and retries, app3 as a backup, and sick servers left out.
- **R5**: `/account/` answered by a PHP application through PHP-FPM.

## The upstream group

The three back ends from the first lesson are still running. The group that names them gets a file of its own, for a reason the end of this lesson shows:

```sh runnable
sudo tee /etc/nginx/conf.d/20-upstreams.conf > /dev/null <<'EOF'
# written by /home/learner/lab/health.sh: change the script, not this file
upstream api {
    zone api 64k;
    server 127.0.0.1:8081 max_fails=1 fail_timeout=10s;
    server 127.0.0.1:8082 max_fails=1 fail_timeout=10s;
    server 127.0.0.1:8083 backup;
}
EOF
```

- **`upstream api { ... }`**: a group named `api`, balanced round robin, the default method: app1, app2, app1, ... ([[upstreams-and-load-balancing]]).
- **`zone api 64k;`**: keeps the group's state, each server's failures and the time it was marked down, in shared memory, so every worker sees the same state. Without it each worker counts failures on its own, and a dead server is tried once per worker before all of them stop sending to it.
- **`max_fails=1 fail_timeout=10s`**: the defaults, written out because the failure drill depends on them. One unsuccessful attempt within 10 seconds marks the server unavailable "for a duration also set by the fail_timeout parameter", 10 seconds, after which nginx tries it with one request. What counts as unsuccessful is what `proxy_next_upstream` lists, below.
- **`backup`**: app3 "will be passed requests when the primary servers are unavailable". A backup cannot be used with `hash`, `ip_hash` or `random`, only with round robin and least connections.

Two things this group gets without a line ([[reverse-proxy-basics]]):

- **Kept-alive connections.** "Since 1.29.7, keepalive connections are enabled by default, with a default limit of 32 connections per each worker process": the default is `keepalive 32 local;`. nginx keeps up to 32 idle connections to the group's servers in each worker and reuses them, instead of a TCP handshake per request. Only an `upstream {}` group has this cache; a bare `proxy_pass http://127.0.0.1:8081` does not.
- **HTTP/1.1 to the back ends**, the default `proxy_http_version` since 1.29.7, which keep-alive needs.

## The proxy settings, once

Every proxied location needs the same headers, timeouts and retry rules. They go in a snippet:

```sh runnable
sudo tee /etc/nginx/snippets/proxy.conf > /dev/null <<'EOF'
# What every proxied location sends, how long it waits, and when it tries the next server
proxy_set_header Host              $host;
proxy_set_header X-Real-IP         $remote_addr;
proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
proxy_set_header X-Forwarded-Proto $scheme;

proxy_connect_timeout 2s;
proxy_send_timeout    5s;
proxy_read_timeout    5s;

proxy_next_upstream         error timeout http_502 http_503 http_504;
proxy_next_upstream_tries   3;
proxy_next_upstream_timeout 10s;
EOF
```

The headers ([[reverse-proxy-basics]]):

- **`Host $host`**: the name the client asked for, `www.example.test`, instead of the default, the group's name `api`.
- **`X-Real-IP $remote_addr`** and **`X-Forwarded-For $proxy_add_x_forwarded_for`**: the client's address, alone and appended to any list the client sent. The back end sees nginx's address as the peer; these are how it learns the client's.
- **`X-Forwarded-Proto $scheme`**: `https`. The application builds its links and redirects from it; without it, an application behind a TLS proxy sends clients to `http://` URLs.

The timeouts ([[buffering-timeouts-and-errors]]):

- **`proxy_connect_timeout 2s`**: the TCP handshake with a back end. On one machine or one network it takes well under a millisecond; 2 seconds is how long a dead host may cost. The default is 60.
- **`proxy_send_timeout 5s`** and **`proxy_read_timeout 5s`**: the longest wait between two successive writes to, or reads from, the back end, not for the whole response. The defaults are 60. 5 seconds says this API never thinks longer than that; an API with slow reports would get a location of its own with a longer read timeout.

The retries ([[health-failover-and-affinity]]):

- **`proxy_next_upstream error timeout http_502 http_503 http_504;`**: pass the request to the next server when connecting or talking to one fails (`error`), when a timeout above runs out (`timeout`), or when the server answers 502, 503 or 504. The default is `error timeout`. `error`, `timeout`, `invalid_header` and `denied` always count toward `max_fails`; a listed `http_` code counts too; "the http_403 and http_404 cases are not considered unsuccessful attempts".
- **`proxy_next_upstream_tries 3;`**: at most three servers per request. Three because the group has two primaries and a backup: nginx tries the primaries first and then switches to the backup, so with two tries and both primaries down the request would end at the second primary with a `502`, never reaching app3. `0`, the default, means no limit.
- **`proxy_next_upstream_timeout 10s;`**: and at most 10 seconds for all the tries together. A request that is slow on every server is not tried for ever.
- Requests with a non-idempotent method, `POST`, `LOCK` and `PATCH`, are not passed to the next server once they were sent to one (since 1.9.13): the first server may have acted on them. A refused connection sent nothing, so even a `POST` moves on after it. `non_idempotent` in the list lifts the rule; an API whose POSTs carry an idempotency key could use it.

## The two routes

```sh runnable
sudo tee /etc/nginx/front.d/api.conf > /dev/null <<'EOF'
# The API: app1 and app2 in turn, app3 when both are out
location /api/ {
    proxy_pass http://api/;
    include    snippets/proxy.conf;
}
EOF
sudo tee /etc/nginx/front.d/account.conf > /dev/null <<'EOF'
# The account pages: every URL under /account/ runs one PHP front controller
location /account/ {
    include       fastcgi_params;
    fastcgi_param SCRIPT_FILENAME /srv/php/index.php;
    fastcgi_pass  unix:/run/php/php-fpm.sock;
}
EOF
```

- **`proxy_pass http://api/;`**: to the group `api`, and the trailing `/` is a URI: the part of the request URI that matched `location /api/` is replaced with it, so `/api/orders?id=7` reaches the back end as `/orders?id=7`.
- **`include snippets/proxy.conf;`** inside the location: the snippet's `proxy_set_header` lines would be inherited from the server too, but only as long as the location sets none of its own. Including the snippet where the `proxy_pass` is keeps them together.
- **`include fastcgi_params;`**: the stock list of FastCGI parameters, `REQUEST_URI`, `QUERY_STRING`, `HTTPS` and the rest, which PHP reads into `$_SERVER` ([[fastcgi-uwsgi-and-scgi]]).
- **`fastcgi_param SCRIPT_FILENAME /srv/php/index.php;`**: every URL under `/account/` runs this one script, a front controller, which routes on `REQUEST_URI` itself. The URL never names a file, so no request can make PHP run a file it should not; the security rule of [[fastcgi-uwsgi-and-scgi]] is met by construction.
- **`fastcgi_pass unix:/run/php/php-fpm.sock;`**: PHP-FPM's socket, which the first lesson started.

Apply and wait for the new workers:

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -fsS -m 5 -o /dev/null --cacert ~/lab/pebble-root.pem https://www.example.test/api/ 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://www.example.test/api/ | jq -r .app
app1
```
<!-- capture: app1 or app2, whichever the round robin picks first -->

## What the back ends see

labapp answers with what it received:

```console runnable
$ curl -sS -m 10 --cacert ~/lab/pebble-root.pem 'https://www.example.test/api/orders?id=7' | jq -c '{app, path, query}, (.headers | with_entries(select(.key | test("^(Host|X-)"))))'
{"app":"app2","path":"/orders","query":"id=7"}
{"Host":"www.example.test","X-Real-IP":"127.0.0.1","X-Forwarded-For":"127.0.0.1","X-Forwarded-Proto":"https"}
```
<!-- capture: the app (app1 or app2) and the four headers -->

- **`"path":"/orders"`**: the `/api/` prefix was replaced by `/`. **`"query":"id=7"`**: the query string goes along unchanged.
- **The headers**: the name the client asked for, its address twice, and `https`. `with_entries(select(...))` keeps the headers whose name starts with `Host` or `X-`; the others are the ones curl sent.

Four requests in a row alternate between the primaries, and app3 gets none:

```console runnable
$ for i in 1 2 3 4; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://www.example.test/api/ | jq -r .app; done | paste -sd ' ' -
app1 app2 app1 app2

$ ss -Htn state established '( dport = :8081 or dport = :8082 or dport = :8083 )' | awk '{print $4}' | sort | uniq -c
      1 127.0.0.1:8081
      1 127.0.0.1:8082
```
<!-- capture: the order may start with app2; the number of kept connections per back end depends on how many workers served the requests (one or more each), and 8083 has none -->

- **`ss -Htn state established '( dport = ... )'`**: TCP connections, no header line, from nginx to the three ports, still open after the answers were sent. These are the kept-alive connections; the next request to app1 from the same worker reuses one. **`awk '{print $4}'`** prints the remote address, and **`uniq -c`** counts them.

**PHP**, through the second route:

```console runnable
$ curl -sS -m 10 --cacert ~/lab/pebble-root.pem -D - -o /dev/null 'https://www.example.test/account/orders?page=2' | tr -d '\r' | grep -i '^x-app:'
x-app: php

$ curl -sS -m 10 --cacert ~/lab/pebble-root.pem 'https://www.example.test/account/orders?page=2' | jq -c '{app, script_filename, request_uri, query_string, https, server_protocol}'
{"app":"php","script_filename":"/srv/php/index.php","request_uri":"/account/orders?page=2","query_string":"page=2","https":"on","server_protocol":"HTTP/2.0"}
```
<!-- capture: the header line and the JSON fields -->

- **`x-app: php`**: the header PHP set, passed to the client.
- **`script_filename`**: the one front controller, whatever the URL. **`request_uri`** and **`query_string`**: what the application routes on.
- **`"https":"on"`**: from `fastcgi_params`, `fastcgi_param HTTPS $https if_not_empty;`, so PHP knows the request came over TLS. **`server_protocol`**: the client's protocol, here HTTP/2.

## Failover: one back end down

Stop app1, and send four requests:

```console runnable
$ nlab kill app1
app1 stopped

$ for i in 1 2 3 4; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem -o /dev/null -w '%{http_code} ' https://www.example.test/api/; done; echo; grep 'connect() failed' /var/log/nginx/error.log | tail -n 1
200 200 200 200 
2026/11/18 10:20:01 [error] 2412#2412: *57 connect() failed (111: Connection refused) while connecting to upstream, client: 127.0.0.1, server: www.example.test, request: "GET /api/ HTTP/2.0", upstream: "http://127.0.0.1:8081/", host: "www.example.test"
```
<!-- capture: four 200s; one refused line per worker that tried app1 (the zone makes it usually one) -->

Every request got a `200`. The one sent to app1 found its port closed, **`connect() failed (111: Connection refused) while connecting to upstream`**, and nginx passed it to app2 (`error` in `proxy_next_upstream`). That one failure marked app1 unavailable for 10 seconds, so the next requests went straight to app2. The client never saw the failure; only the log did, at `error`, with the server it was meant for in `upstream:`. [[troubleshooting]] has the other causes this line can show.

**Both primaries down.** Stop app2 as well:

```console runnable
$ nlab kill app2
app2 stopped

$ for i in 1 2 3; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://www.example.test/api/ | jq -r .app; done | paste -sd ' ' -
app3 app3 app3
```

With both primaries unavailable, nginx switched to the backup. The first of those requests may have tried app2 first, found it refused, and gone on to app3: that is the third try `proxy_next_upstream_tries 3` allows.

Bring both back. nginx tries a server marked unavailable again once its `fail_timeout` has passed, so for up to 10 seconds app3 still answers:

```console runnable
$ nlab revive app1; nlab revive app2
app1 on http://127.0.0.1:8081
app2 on http://127.0.0.1:8082

$ i=0; until [ "$(for k in 1 2 3 4; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://www.example.test/api/ | jq -r .app; done | sort -u | paste -sd ' ' -)" = "app1 app2" ] || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done; echo "back to app1 and app2 after about $i s"
back to app1 and app2 after about 9 s
```
<!-- capture: the number of seconds varies from 0 to about 10 -->

## A sick server nginx does not see

The checks above are passive: nginx learns a server is bad only when a real request to it fails. A server can fail in ways no request shows: its database is gone and its own health page says so, while it still answers `200` to everything else. `nlab sick` makes app2 like that:

```console runnable
$ nlab sick app2
app2: /health answers 503

$ for i in 1 2 3 4; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://www.example.test/api/ | jq -r .app; done | paste -sd ' ' -
app1 app2 app1 app2
```

nginx goes on sending app2 half the requests. Asking each server's health page on a schedule, an active health check, is the NGINX Plus module `ngx_http_upstream_hc_module`, whose `health_check` directive needs the group's `zone`. It is Plus-only. In open source, the same result comes from outside nginx: a script asks each `/health`, rewrites the group with `down` on the servers that fail, and reloads. That is why the group has a file of its own:

```sh runnable
cat > ~/lab/health.sh <<'EOF'
# health.sh: one pass of an active health check for the upstream group "api".
# Asks each server's /health, rewrites 20-upstreams.conf with "down" on the
# servers that failed, and reloads nginx only when the file changed. When
# every server fails it marks none down: better to keep trying than to answer 502.
out=/etc/nginx/conf.d/20-upstreams.conf
new=$(mktemp); old=$(mktemp)
up=0; states=""
for port in 8081 8082 8083; do
    if curl -fsS -m 2 -o /dev/null "http://127.0.0.1:$port/health" 2>/dev/null; then
        states="$states $port:up"; up=$((up + 1))
    else
        states="$states $port:down"
    fi
done
{
    echo "# written by /home/learner/lab/health.sh: change the script, not this file"
    echo "upstream api {"
    echo "    zone api 64k;"
    for s in $states; do
        port=${s%:*}; state=${s#*:}
        if [ "$port" = 8083 ]; then opts="backup"; else opts="max_fails=1 fail_timeout=10s"; fi
        if [ "$state" = down ] && [ "$up" -gt 0 ]; then opts="$opts down"; fi
        echo "    server 127.0.0.1:$port $opts;"
    done
    echo "}"
} > "$new"
if cmp -s "$new" "$out"; then
    :
else
    sudo cp "$out" "$old"
    sudo install -m 644 "$new" "$out"
    if sudo nginx -t -q; then
        sudo nginx -s reload
        echo "reloaded: $(grep -c ' down;' "$out") of 3 down"
    else
        sudo install -m 644 "$old" "$out"
        echo "nginx -t failed; the previous group stays" >&2
    fi
fi
rm -f "$new" "$old"
EOF
```

- **`curl -fsS -m 2 -o /dev/null .../health`**: `-f` makes curl fail on a `4xx` or `5xx`, so a `503` counts as down, as does no answer within 2 seconds.
- **`${s%:*}`** and **`${s#*:}`**: the parts of `8082:down` before and after the colon, shell parameter expansion.
- **`down`** on each failed primary, but never on all of them: if every server fails, marking them all down would turn a partial outage into `502` for everyone.
- **`cmp -s "$new" "$out"`**: no change, no reload. A reload starts new workers and lets the old ones finish, which is cheap but not free; a script that reloaded every five seconds would keep old workers alive for ever on a server with long downloads ([[reloads-and-upgrades]]).
- **`sudo install -m 644`**, then **`nginx -t -q`** before the reload, and the old file put back when the test fails: the script never leaves nginx with a configuration it refused.

Run it:

```console runnable
$ sh ~/lab/health.sh
reloaded: 1 of 3 down

$ grep 8082 /etc/nginx/conf.d/20-upstreams.conf
    server 127.0.0.1:8082 max_fails=1 fail_timeout=10s down;

$ i=0; until [ "$(for k in 1 2 3 4; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://www.example.test/api/ | jq -r .app; done | sort -u)" = app1 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for k in 1 2 3 4; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://www.example.test/api/ | jq -r .app; done | paste -sd ' ' -
app1 app1 app1 app1
```

The loop waits for the reload's new workers, then app1 answers alone. Make app2 well, and run the script twice:

```console runnable
$ nlab well app2; sh ~/lab/health.sh; sh ~/lab/health.sh; echo "second pass: nothing to do"
app2: /health answers 200
reloaded: 0 of 3 down
second pass: nothing to do
```

On a real server the script runs every few seconds, from a systemd timer, a cron job with a loop, or a sidecar; the lab has no systemd, so you run it by hand here and in the failure drill. Its weak spot is the reload per change. NGINX Plus changes server states through its API and `health_check` without one; open source since 1.27.3 can at least re-resolve a server's name with `resolve`, which is how a group follows a DNS-based service list without a script ([[health-failover-and-affinity]]).

```mistakes
- **`proxy_next_upstream_tries 2` with two primaries and a backup.** When both primaries are down, the second try fails and the backup is never asked.
- **No `zone` in the group.** Each worker learns of a dead server on its own, and clients pay one failed try per worker.
- **Adding `http_500` to `proxy_next_upstream` for an API with bugs.** A request that crashes the application crashes it on every server in turn.
- **Retrying `timeout` without a bound.** A slow request runs on every server; `proxy_next_upstream_timeout` bounds the total.
- **Trusting passive checks alone.** A server that answers `200` with wrong data, or whose own health page says it is broken, keeps its share of the traffic.
- **A health script that marks every server down.** The whole API answers `502` instead of trying a server that might work.
```

## Practice

```quiz
id: rf-tries
question: "The group has app1 and app2 as primaries and app3 as `backup`. Both primaries are down and `proxy_next_upstream_tries 2` is set. What does a request get?"
options:
  - "app3's answer, since the backup is always tried last"
  - text: "502: the two tries go to the primaries, and the backup would have been the third"
    correct: true
  - "504 after the read timeout"
  - "A redirect to the backup"
explain: "nginx tries the primary servers first and switches to the backup only after them, within the same limit of tries. Three tries reach the backup."
```

```quiz
id: rf-post
question: "app1 accepts a `POST /api/orders`, then dies before it answers. With `proxy_next_upstream error timeout`, what does nginx do?"
options:
  - "Sends the POST to app2"
  - text: "Answers 502: a non-idempotent request that was already sent is not passed to the next server"
    correct: true
  - "Waits for app1 to come back"
  - "Sends it to the backup only"
explain: "Since 1.9.13, POST, LOCK and PATCH are passed to the next server only before they were sent, unless non_idempotent is listed."
```

```quiz
id: rf-sick
question: "`nlab sick app2` makes app2's `/health` answer 503, while every other URL still answers 200. Without health.sh, what does nginx do?"
options:
  - "Marks app2 down after max_fails health failures"
  - text: "Nothing: open-source nginx only counts failed real requests, and app2's real requests succeed"
    correct: true
  - "Sends app2's share to app3"
  - "Answers 503 for app2's share"
explain: "Asking a health URL on a schedule is the NGINX Plus health_check directive. Open source gets the same with a script that rewrites the group and reloads."
```

```quiz
id: rf-zone
question: "What does `zone api 64k;` change in the group?"
options:
  - "It caches the API's responses"
  - text: "The servers' failure state is kept in shared memory, so all workers agree when a server is marked down"
    correct: true
  - "It limits the number of connections to 64,000"
  - "It turns on keep-alive connections"
explain: "Without a zone each worker counts failures for itself. NGINX Plus's health checks and API need the zone too."
```

```quiz
id: rf-front-controller
question: "Why does `/account/` set `fastcgi_param SCRIPT_FILENAME /srv/php/index.php;` instead of `$document_root$fastcgi_script_name`?"
options:
  - "PHP-FPM cannot read paths from variables"
  - text: "Every URL runs the one front controller, so no URL can make PHP run another file"
    correct: true
  - "It is faster"
  - "$document_root is empty in a location"
explain: "The application routes on REQUEST_URI. With a path built from the URL, the security rule (try_files or a strict location) would be needed."
```

```task
id: rf-routes
title: Add the API and account routes, with failover and a health script
goal: |
  The setup rebuilt the door of the TLS lesson: `https://www.example.test` with a certificate from Pebble, its routes in `/etc/nginx/front.d`. Three back ends run on ports 8081 to 8083, and PHP-FPM on `/run/php/php-fpm.sock`. Add:

  - an upstream group with app1 and app2 in turn and app3 (8083) as a backup, with a shared zone;
  - `/api/` passed to the group with the prefix removed (`/api/orders` reaches the back end as `/orders`), with `Host`, `X-Forwarded-For` and `X-Forwarded-Proto` set, and retries enough that a request still succeeds when app1 is down, and when app1 and app2 are both down;
  - `/account/` answered by `/srv/php/index.php` through PHP-FPM, for every URL under it;
  - `/home/learner/lab/health.sh`, which marks a server `down` when its `/health` does not answer 200, and reloads nginx.
hints:
  - "`proxy_pass http://api/;` removes the prefix; `proxy_next_upstream_tries 3;` reaches the backup."
  - "`include fastcgi_params;`, `fastcgi_param SCRIPT_FILENAME /srv/php/index.php;`, `fastcgi_pass unix:/run/php/php-fpm.sock;`."
  - "The health script is the lesson's `cat > ~/lab/health.sh` block."
setup: |
  @include shared/stage1.sh
  @include shared/stage2.sh
  @include shared/apply.sh
checks:
  - name: The back end sees the path without the prefix, the name, and https
    run: |
      curl -sS -m 10 --cacert /home/learner/lab/pebble-root.pem 'https://www.example.test/api/orders?id=7' 2>&1 | jq -r '[.path, .query, .headers.Host, .headers["X-Forwarded-Proto"]] | join(" ")' 2>&1
    expect: /orders id=7 www.example.test https
    within: 30
  - name: app1 and app2 both answer
    run: |
      for k in 1 2 3 4; do curl -sS -m 10 --cacert /home/learner/lab/pebble-root.pem https://www.example.test/api/ 2>/dev/null | jq -r .app 2>/dev/null; done | sort -u | paste -sd ' ' -
    expect: app1 app2
    within: 30
  - name: PHP answers every URL under /account/ with the front controller
    run: |
      curl -sS -m 10 --cacert /home/learner/lab/pebble-root.pem 'https://www.example.test/account/orders?page=2' 2>&1 | jq -r '[.app, .script_filename, .https] | join(" ")' 2>&1
    expect: php /srv/php/index.php on
    within: 30
  - name: With app1 stopped, every request still answers 200
    run: |
      nlab kill app1 > /dev/null 2>&1
      r=$(for k in 1 2 3 4; do curl -sS -m 10 --cacert /home/learner/lab/pebble-root.pem -o /dev/null -w '%{http_code} ' https://www.example.test/api/ 2>/dev/null; done)
      nlab revive app1 > /dev/null 2>&1
      echo $r
    expect: 200 200 200 200
  - name: With app1 and app2 stopped, the backup answers
    run: |
      nlab kill app1 > /dev/null 2>&1; nlab kill app2 > /dev/null 2>&1
      r=$(curl -sS -m 10 --cacert /home/learner/lab/pebble-root.pem https://www.example.test/api/ 2>&1 | jq -r .app 2>&1)
      nlab revive app1 > /dev/null 2>&1; nlab revive app2 > /dev/null 2>&1
      echo "$r"
    expect: app3
  - name: health.sh leaves a sick app2 out, and lets it back in when it is well
    run: |
      nlab sick app2 > /dev/null 2>&1; sh /home/learner/lab/health.sh > /dev/null 2>&1
      i=0; until [ "$(for k in 1 2 3 4; do curl -sS -m 10 --cacert /home/learner/lab/pebble-root.pem https://www.example.test/api/ 2>/dev/null | jq -r .app 2>/dev/null; done | sort -u | paste -sd ' ' -)" = app1 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.5; done
      r=$(for k in 1 2 3 4; do curl -sS -m 10 --cacert /home/learner/lab/pebble-root.pem https://www.example.test/api/ 2>/dev/null | jq -r .app 2>/dev/null; done | sort -u | paste -sd ' ' -)
      nlab well app2 > /dev/null 2>&1; sh /home/learner/lab/health.sh > /dev/null 2>&1
      echo "while app2 was sick: ${r:-nothing}"
    expect: "while app2 was sick: app1"
solution: |
  @include shared/stage3.sh
  @include shared/apply.sh
```
