---
id: caching-and-rate-limits
title: "Caching and rate limits"
summary: "Put a cache and two limits in front of the API. The cache stores what the back ends say may be stored, shows its decision in an X-Cache header, and serves a stale copy when every back end fails. Each client gets 10 API requests a second with a burst of 20, and 10 requests at once; over either limit, 429. Then test each part: a MISS and a HIT, a STALE with all three back ends stopped, and floods that hit each limit, told apart in the error log."
minutes: 40
objectives:
  - "Define a disk cache with proxy_cache_path, keyed on the scheme, host and URI, and say which answers it stores without proxy_cache_valid"
  - "Show the cache's decision in a header on every answer without losing the server's security headers"
  - "Serve stale copies when every back end fails, and tell STALE from a 502"
  - "Limit each client's request rate and concurrent requests with limit_req and limit_conn, answer 429, and tell the two apart in the error log"
  - "Say why the door uses neither proxy_cache_lock nor proxy_cache_background_update"
sources:
  - title: "nginx: ngx_http_proxy_module (proxy_cache_path and the cache directives)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
  - title: "nginx: ngx_http_limit_req_module"
    url: https://nginx.org/en/docs/http/ngx_http_limit_req_module.html
  - title: "nginx: ngx_http_limit_conn_module"
    url: https://nginx.org/en/docs/http/ngx_http_limit_conn_module.html
  - title: "nginx: ngx_http_upstream_module ($upstream_cache_status)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
---

## Where this lesson starts

Rebuild the door as the routes lesson left it: HTTPS from Pebble, the site, `/api/` on the group with app3 as a backup, `/account/` through PHP-FPM, and `~/lab/health.sh`:

```sh runnable
@include shared/stage1.sh
@include shared/stage2.sh
@include shared/stage3.sh
@include shared/apply.sh
```

The requirements this lesson meets:

- **R6**: the API's cacheable answers cached, with the cache status in a header, and stale copies served when the back ends fail.
- **R7**: each client limited to 10 API requests a second with a burst of 20, and 10 at once; over the limit, `429`.

## The cache and the limit zones

Both are defined at the `http` level, in their own files:

```sh runnable
sudo tee /etc/nginx/conf.d/30-cache.conf > /dev/null <<'EOF'
# The API's response cache: keys in 10 MB of shared memory, at most 100 MB on disk
proxy_cache_path /var/cache/nginx/api levels=1:2 keys_zone=api_cache:10m
                 max_size=100m inactive=1h use_temp_path=off;
EOF
sudo tee /etc/nginx/conf.d/40-limits.conf > /dev/null <<'EOF'
# Per-client limits: 10 requests a second, and 10 requests at once
limit_req_zone  $binary_remote_addr zone=api_rate:10m rate=10r/s;
limit_conn_zone $binary_remote_addr zone=per_client:10m;
limit_req_status  429;
limit_conn_status 429;
EOF
```

The cache ([[proxy-caching]]):

- **`/var/cache/nginx/api`**: the directory for the cached answers, one file each. nginx creates it when it starts or reloads, owned by the worker user.
- **`levels=1:2`**: two levels of subdirectories named after the end of each key's MD5, so no directory holds millions of files.
- **`keys_zone=api_cache:10m`**: the zone named `api_cache`, holding every key and its metadata in shared memory; "One megabyte zone can store about 8 thousand keys", so about 80,000.
- **`max_size=100m`**: the cache manager process removes the least recently used answers when the files pass 100 MB.
- **`inactive=1h`**: an answer nobody asked for in an hour is removed "regardless of their freshness". The default is 10 minutes.
- **`use_temp_path=off`** (since 1.7.10): "temporary files will be put directly in the cache directory", so a finished answer is renamed into place, never copied from another file system.

The limits ([[rate-and-connection-limits]]):

- **`limit_req_zone $binary_remote_addr zone=api_rate:10m rate=10r/s;`**: one state per client address, in a zone named `api_rate`, refilled at 10 requests a second. `$binary_remote_addr` "is always 4 bytes for IPv4 addresses or 16 bytes for IPv6 addresses", smaller than the text form; "One megabyte zone can keep about 16 thousand 64-byte states or about 8 thousand 128-byte states", so 10 MB keeps at least 80,000 clients.
- **`limit_conn_zone $binary_remote_addr zone=per_client:10m;`**: a count of each client's requests in progress.
- **`limit_req_status 429;`** and **`limit_conn_status 429;`**: `429 Too Many Requests` instead of the default `503`. A `503` says the service is down; a well-behaved client backs off on a `429`, and a monitor that alerts on `5xx` does not page anyone because one client was greedy.

Behind another proxy or a CDN, every request would come from its address, and one limit would cover all clients; set the real address first with the realip module, trusting only that proxy, as [[access-control-and-auth]] and [[cdns-and-cloud-load-balancers]] did.

## The API location, cached and limited

The location replaces the one from the routes lesson:

```sh runnable
sudo tee /etc/nginx/front.d/api.conf > /dev/null <<'EOF'
# The API: limited per client, cached when the back end allows it,
# app1 and app2 in turn, app3 when both are out
location /api/ {
    limit_req  zone=api_rate burst=20 nodelay;
    limit_conn per_client 10;

    proxy_cache           api_cache;
    proxy_cache_key       $scheme://$host$request_uri;
    proxy_cache_use_stale error timeout updating http_500 http_502 http_503 http_504;
    add_header X-Cache $upstream_cache_status always;

    proxy_pass http://api/;
    include    snippets/proxy.conf;
}
EOF
```

- **`limit_req zone=api_rate burst=20 nodelay;`**: requests over 10 a second wait in a queue of up to 20; with `nodelay` they do not wait but are served at once while the queue has room, and the queue's places come back at the rate. So a client can send 21 requests at once, then 10 a second; the rest get `429`.
- **`limit_conn per_client 10;`**: at most 10 requests of one client in progress at a time. Over HTTP/2 and HTTP/3 "each concurrent request is considered a separate connection", so the limit means the same on every protocol.
- **`proxy_cache api_cache;`**: use the cache. There is no `proxy_cache_valid`, so nginx stores only what the back end allows: an answer with `X-Accel-Expires`, `Expires` or `Cache-Control: max-age`, and never one with `Set-Cookie`. labapp's `/cache?max_age=N` sends `Cache-Control: max-age=N`; its other URLs send no caching header and are never stored. The back end decides, which is right for an API whose authors know which answers may be shared. Only `GET` and `HEAD` are cached, the default `proxy_cache_methods`.
- **`proxy_cache_key $scheme://$host$request_uri;`**: the key, here `https://www.example.test/api/cache?max_age=60`. The default key uses the group's name instead of the host, `$scheme$proxy_host$request_uri`, so two sites in front of the same group would share entries. Write the `://`: `$scheme$host` with nothing between them runs the words together.
- **`proxy_cache_use_stale error timeout updating http_500 http_502 http_503 http_504;`**: when the back ends fail (`error` also covers "a proxied server cannot be selected", every server down) or answer 500 to 504, serve the expired copy if there is one; `updating` serves it to others while one request fetches a new copy ([[caching-in-depth]]).
- **`add_header X-Cache $upstream_cache_status always;`**: the cache's decision on every answer: `MISS`, `HIT`, `EXPIRED`, `STALE`, `UPDATING`, `REVALIDATED` or `BYPASS`. This location now has an `add_header` of its own, and the server's `add_header_inherit merge;` from the TLS lesson keeps HSTS and the other security headers next to it.

Three things this location does not do:

- **The order of the lines does not matter.** `limit_req` and `limit_conn` run in the preaccess phase, before the content phase where the cache and the proxy work. So a cache `HIT` counts against the limits like any request, and a rejected request never reaches the cache.
- **No `return` in a limited location.** `return` runs in the rewrite phase, before the limits are looked at; a location that answers with `return` answers everyone, limits or not.
- **No `proxy_cache_lock` and no `proxy_cache_background_update`.** The lock lets "only one request at a time ... populate a new cache element", and the others wait up to `proxy_cache_lock_timeout`, 5 seconds; for this API's many URLs that are never stored, identical concurrent requests would queue behind each other for nothing. Background update returns "a stale cached response" while it fetches a new one, so `X-Cache: STALE` would appear on healthy days too, and the failure drill reads `STALE` as "the back ends are failing". Both are good tools for a page that every client asks for at once, as [[caching-in-depth]] showed.

Apply:

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 5 --cacert ~/lab/pebble-root.pem -D - -o /dev/null https://www.example.test/api/ 2>/dev/null | grep -qi '^x-cache:' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ls -ld /var/cache/nginx/api
drwx------ 2 nginx root 4096 Nov 18 10:30 /var/cache/nginx/api
```
<!-- capture: the directory's mode, owner and group as nginx creates it -->

## MISS, HIT, and what is never stored

A cacheable answer, twice:

```console runnable
$ for i in 1 2; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem -D ~/lab/h.txt 'https://www.example.test/api/cache?max_age=30'; grep -i '^x-cache' ~/lab/h.txt | tr -d '\r'; done
{"app": "app1", "max_age": 30, "count": 4}
X-Cache: MISS
{"app": "app1", "max_age": 30, "count": 4}
X-Cache: HIT
```
<!-- capture: the app and the count vary; the second body is the same as the first -->

- **`MISS`**: no copy, so nginx asked a back end and stored the answer, since it said `max-age=30`.
- **`HIT`**: the stored copy, the same `count`; no back end saw the request. For the next 30 seconds every client gets this copy.
- **`-D ~/lab/h.txt`** writes the headers to a file, so the body and one header can be shown together.

An answer without a caching header is passed through and never stored:

```console runnable
$ for i in 1 2 3; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem -D ~/lab/h.txt https://www.example.test/api/count | jq -c .; grep -i '^x-cache' ~/lab/h.txt | tr -d '\r'; done
{"app":"app2","count":4}
X-Cache: MISS
{"app":"app1","count":5}
X-Cache: MISS
{"app":"app2","count":5}
X-Cache: MISS
```
<!-- capture: the counts and the order of the apps vary; every answer is a MISS -->

Every one a `MISS`, every one from a back end. `$upstream_cache_status` says `MISS` when nginx looked, found nothing, and asked a back end, whether or not it then stored the answer.

The key of the stored answer is in its file, on a line of its own:

```console runnable
$ sudo grep -ahr '^KEY: ' /var/cache/nginx/api
KEY: https://www.example.test/api/cache?max_age=30
```

`grep -a` reads the binary file as text, `-h` leaves out the file names, `-r` goes through the subdirectories.

## STALE: every back end down

Store an answer that is fresh for 2 seconds, stop all three back ends, and ask for it until the copy has expired:

```console runnable
$ curl -sS -m 10 --cacert ~/lab/pebble-root.pem -o /dev/null 'https://www.example.test/api/cache?max_age=2'; nlab kill app1; nlab kill app2; nlab kill app3
app1 stopped
app2 stopped
app3 stopped

$ i=0; until [ "$(curl -sS -m 10 --cacert ~/lab/pebble-root.pem -D - -o /dev/null 'https://www.example.test/api/cache?max_age=2' | tr -d '\r' | grep -i '^x-cache:' | cut -d' ' -f2)" = STALE ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.5; done; curl -sS -m 10 --cacert ~/lab/pebble-root.pem -o /dev/null -D - 'https://www.example.test/api/cache?max_age=2' | tr -d '\r' | grep -iE '^(HTTP|x-cache)'
HTTP/2 200
x-cache: STALE

$ curl -sS -m 10 --cacert ~/lab/pebble-root.pem -o /dev/null -w '%{http_code}\n' 'https://www.example.test/api/cache?max_age=2&never=cached'; grep 'no live upstreams' /var/log/nginx/error.log | tail -n 1
502
2026/11/18 10:33:12 [error] 2519#2519: *212 no live upstreams while connecting to upstream, client: 127.0.0.1, server: www.example.test, request: "GET /api/cache?max_age=2&never=cached HTTP/2.0", upstream: "http://api/cache?max_age=2&never=cached", host: "www.example.test"
```
<!-- capture: STALE with 200; the 502 for the URL that was never cached; the "no live upstreams" line (its upstream shows the group's name) -->

- **`x-cache: STALE`** with **`200`**: every server refused, so nginx served the expired copy. The client got an answer two seconds old instead of an error.
- **`502`** for a URL that was never cached: there is nothing stale to serve.
- **`no live upstreams while connecting to upstream`**: every server of the group was marked unavailable, so nginx did not even try one, and `upstream:` names the group, `http://api/...`. [[troubleshooting]] lists it with its causes.

Bring them back, and wait until the group answers again (up to `fail_timeout` later):

```console runnable
$ nlab revive app1; nlab revive app2; nlab revive app3
app1 on http://127.0.0.1:8081
app2 on http://127.0.0.1:8082
app3 on http://127.0.0.1:8083

$ i=0; until [ "$(curl -sS -m 10 --cacert ~/lab/pebble-root.pem -o /dev/null -w '%{http_code}' https://www.example.test/api/)" = 200 ] || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done; curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://www.example.test/api/ | jq -r .app
app1
```
<!-- capture: app1 or app2 -->

## The limits

A burst of 60 requests, 30 at a time, from one client:

```console runnable
$ hey -n 60 -c 30 https://www.example.test/api/ | grep -E '^  \[[0-9]+\]'
  [200]	24 responses
  [429]	36 responses

$ grep -c 'limiting requests, excess:.*by zone "api_rate"' /var/log/nginx/error.log; grep 'limiting' /var/log/nginx/error.log | tail -n 1
36
2026/11/18 10:34:02 [error] 2519#2519: *301 limiting requests, excess: 20.640 by zone "api_rate", client: 127.0.0.1, server: www.example.test, request: "GET /api/ HTTP/1.1", host: "www.example.test"
```
<!-- capture: the split between 200 and 429 (about 21 plus what the rate refills while hey runs); some 429s may come from limit_conn, since 30 requests are in flight at once; the counts in the log match -->

- **`hey -n 60 -c 30`**: 60 requests from 30 concurrent workers over HTTP/1.1, and a count per status at the end ([[rate-and-connection-limits]]). hey does not check certificates, so it needs no `--cacert`.
- **`[200]`**: the first request, the 20 of the burst, and the few the rate refilled while hey ran. **`[429]`**: the rest, without reaching a back end.
- **`limiting requests, excess: 20.640 by zone "api_rate"`**: at `error`, the default `limit_req_log_level`. The excess is how far over the rate the client is, in requests; over 20, the burst, it is refused. A delayed request (no `nodelay`) is logged one level lower, at `warn`.

The connection limit needs requests that stay in progress. Wait until the rate's queue has emptied (20 places at 10 a second is 2 seconds), then send 15 slow ones at once:

```console runnable
$ sleep 3; hey -n 15 -c 15 'https://www.example.test/api/slow?s=2' | grep -E '^  \[[0-9]+\]'; grep -c 'limiting connections by zone "per_client"' /var/log/nginx/error.log
  [200]	10 responses
  [429]	5 responses
5
```
<!-- capture: 10 and 5, and the count of limit_conn lines (it may be higher if the first flood hit limit_conn too) -->

Fifteen requests are within the rate's burst, so `limit_req` lets them all pass. Ten are in progress for 2 seconds, and the other five are refused by `limit_conn`: `limiting connections by zone "per_client"`. Both limits answer `429`; the error log says which one did.

A refused answer still carries the security headers, since they use `always`:

```console runnable
$ hey -n 40 -c 20 https://www.example.test/api/ > /dev/null; curl -sS -m 10 --cacert ~/lab/pebble-root.pem -D - -o /dev/null https://www.example.test/api/ | tr -d '\r' | grep -iE '^(HTTP|strict-transport-security|x-cache)'
HTTP/2 429
strict-transport-security: max-age=63072000
```
<!-- capture: a 429 with HSTS and no x-cache line ($upstream_cache_status is empty, and add_header skips an empty value); if the bucket refilled first, a 200 with both headers -->

No `x-cache` here: the request never reached the cache, `$upstream_cache_status` is empty, and nginx adds no header with an empty value. On a `200`, both:

```console runnable
$ sleep 3; curl -sS -m 10 --cacert ~/lab/pebble-root.pem -D - -o /dev/null https://www.example.test/api/ | tr -d '\r' | grep -iE '^(HTTP|strict-transport-security|x-cache)'
HTTP/2 200
strict-transport-security: max-age=63072000
x-cache: MISS
```

## The smoke test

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
FAIL R8 json access log: got "", want "true"
FAIL R8 metrics: got "0", want "1"
```

R4 and R5 passed after the routes lesson, R6 now. R8 is the next lesson.

```mistakes
- **`proxy_cache_valid 200 10m;` on an API with private answers.** Every `200` is stored, and one user's data goes to the next; without it, only what the back end marks cacheable is stored.
- **A key without the host.** Two sites behind one group share entries; the default key uses `$proxy_host`, the group's name.
- **`$scheme$host$request_uri`** without `://`. It works, but every key reads `httpswww.example.test/...`, and greps for a URL find nothing.
- **Limits that answer `503`.** Monitors page for an outage that is one busy client.
- **A rate limit keyed on the address behind a CDN or another proxy.** Every client shares one limit, until realip sets the real address.
- **`return` in a location with `limit_req`.** The answer is sent before the limit is checked.
```

## Practice

```quiz
id: cl-stored
question: "The location has `proxy_cache api_cache;` and no `proxy_cache_valid`. Which back-end answer does nginx store?"
options:
  - "Every 200 answer, for 10 minutes"
  - text: "Only an answer whose headers allow it, such as Cache-Control max-age or Expires, and never one with Set-Cookie"
    correct: true
  - "Nothing, since proxy_cache_valid is required"
  - "Every GET answer until inactive removes it"
explain: "Without proxy_cache_valid, the back end's caching headers decide. With it, answers without such headers are stored too, for the time it names."
```

```quiz
id: cl-stale
question: "All three back ends are stopped. `/api/cache?max_age=2` was cached 10 seconds ago, `/api/other` never. What do the two requests get?"
options:
  - "502 for both"
  - text: "The expired copy with X-Cache STALE for the first, and 502 for the second"
    correct: true
  - "A HIT for the first, since max_age is ignored when servers are down"
  - "504 for both after the read timeout"
explain: "proxy_cache_use_stale error serves an expired copy when no server can be reached. With nothing stored, there is nothing to serve."
```

```quiz
id: cl-which-limit
question: "A client gets 429 from `/api/`. How do you know whether `limit_req` or `limit_conn` refused it?"
options:
  - "The status code differs"
  - text: "The error log: limit_req logs `limiting requests, excess: ... by zone`, limit_conn logs `limiting connections by zone`"
    correct: true
  - "The X-Cache header"
  - "You cannot"
explain: "Both were set to answer 429. The $limit_req_status and $limit_conn_status variables (1.17.6) say it per request in the access log too, which the next lesson logs."
```

```quiz
id: cl-hit-counts
question: "A cached answer is a HIT. Does that request count against `limit_req zone=api_rate`?"
options:
  - text: "Yes: the limits run in the preaccess phase, before the content phase where the cache is read"
    correct: true
  - "No: a HIT never reaches the back end, so it is not counted"
  - "Only if proxy_cache_lock is on"
  - "Only over HTTP/2"
explain: "The order of directives in the location does not change the phases."
```

```quiz
id: cl-nolock
question: "Why does this API location leave `proxy_cache_background_update` off?"
options:
  - "It is NGINX Plus only"
  - text: "With it, the first request after an entry expires gets the old copy marked STALE even when the back ends are healthy, and the drill reads STALE as a failure"
    correct: true
  - "It disables proxy_cache_use_stale"
  - "It needs proxy_cache_lock"
explain: "It is a good tool for a hot page. Here X-Cache STALE is kept as a signal that the back ends are failing."
```

```task
id: cl-cache-limits
title: Cache the API and limit each client
goal: |
  The setup rebuilt the door of the routes lesson: `https://www.example.test`, with `/api/` on the group of app1 and app2 and app3 as a backup. Add, for `/api/`:

  - a disk cache that stores what the back ends allow (labapp's `/cache?max_age=N` sends `Cache-Control: max-age=N`), with its decision in an `X-Cache` header;
  - stale copies served when every back end is down;
  - per client: 10 requests a second with a burst of 20 served without delay, and at most 10 requests in progress; over either limit, `429`;
  - `Strict-Transport-Security` still on every `/api/` answer.
hints:
  - "`proxy_cache_path` and the two `limit_*_zone` lines at the http level, in `conf.d`; the rest in `front.d/api.conf`."
  - "`add_header X-Cache $upstream_cache_status always;`; the server's `add_header_inherit merge;` keeps HSTS."
  - "`proxy_cache_use_stale error timeout updating http_500 http_502 http_503 http_504;`."
setup: |
  @include shared/stage1.sh
  @include shared/stage2.sh
  @include shared/stage3.sh
  @include shared/apply.sh
checks:
  - name: A cacheable answer is a MISS, then a HIT
    run: |
      u='https://www.example.test/api/cache?max_age=60&check=hit'
      curl -sS -m 10 --cacert /home/learner/lab/pebble-root.pem -o /dev/null "$u" 2>&1
      curl -sS -m 10 --cacert /home/learner/lab/pebble-root.pem -D - -o /dev/null "$u" 2>&1 | tr -d '\r' | grep -i '^x-cache:' | tr 'A-Z' 'a-z'
    expect: "x-cache: hit"
    within: 30
  - name: An /api/ answer carries both X-Cache and HSTS
    run: |
      curl -sS -m 10 --cacert /home/learner/lab/pebble-root.pem -D - -o /dev/null https://www.example.test/api/ 2>&1 | tr -d '\r' | grep -iE '^(x-cache|strict-transport-security):' | cut -d: -f1 | tr 'A-Z' 'a-z' | sort | paste -sd ' ' -
    expect: strict-transport-security x-cache
    within: 30
  - name: Fifteen slow requests at once, and limit_conn refuses some with 429
    run: |
      n=$(wc -c < /var/log/nginx/error.log)
      r=$(hey -n 15 -c 15 'https://www.example.test/api/slow?s=2' 2>&1 | grep -oE '^  \[[0-9]+\]' | tr -d ' []' | sort -u | paste -sd ' ' -)
      c=$(tail -c +$((n + 1)) /var/log/nginx/error.log | grep -c 'limiting connections by zone')
      if [ "$c" -gt 0 ]; then echo "statuses $r, connections limited"; else echo "statuses ${r:-none}, no connection limited"; fi
    expect: statuses 200 429, connections limited
  - name: A burst of 60 requests, and limit_req refuses some with 429
    run: |
      n=$(wc -c < /var/log/nginx/error.log)
      r=$(hey -n 60 -c 30 https://www.example.test/api/ 2>&1 | grep -oE '^  \[[0-9]+\]' | tr -d ' []' | sort -u | paste -sd ' ' -)
      c=$(tail -c +$((n + 1)) /var/log/nginx/error.log | grep -c 'limiting requests, excess')
      if [ "$c" -gt 0 ]; then echo "statuses $r, requests limited"; else echo "statuses ${r:-none}, no request limited"; fi
    expect: statuses 200 429, requests limited
  - name: With every back end stopped, a cached answer is served STALE
    run: |
      u='https://www.example.test/api/cache?max_age=1&check=stale'
      curl -sS -m 10 --cacert /home/learner/lab/pebble-root.pem -o /dev/null "$u" 2>&1
      nlab kill app1 > /dev/null 2>&1; nlab kill app2 > /dev/null 2>&1; nlab kill app3 > /dev/null 2>&1
      i=0; s=""; until [ "$s" = stale ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.5; s=$(curl -sS -m 10 --cacert /home/learner/lab/pebble-root.pem -D - -o /dev/null "$u" 2>/dev/null | tr -d '\r' | grep -i '^x-cache:' | cut -d' ' -f2 | tr 'A-Z' 'a-z'); done
      nlab revive app1 > /dev/null 2>&1; nlab revive app2 > /dev/null 2>&1; nlab revive app3 > /dev/null 2>&1
      echo "x-cache: ${s:-none}"
    expect: "x-cache: stale"
solution: |
  @include shared/stage4.sh
  @include shared/apply.sh
```
