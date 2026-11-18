---
id: the-plan-and-the-skeleton
title: "The plan and the skeleton"
summary: "The capstone builds one production front door for www.example.test, on one node, from the pieces of this course. This lesson writes its requirements down and turns them into a smoke test that fails until each one is built, lays the configuration out as numbered conf.d files per concern, snippets and per-route files, starts the site, three back ends and PHP-FPM, and serves a first plain-HTTP skeleton with caching headers, compression and a health page."
minutes: 30
objectives:
  - "Write a front door's requirements as a numbered list, each tied to the module that taught it, and turn it into a smoke test"
  - "Lay a configuration out as conf.d files per concern in a known order, snippets for repeated settings, and one file per route"
  - "Start the site, the back ends and PHP-FPM, and check each one directly before nginx stands in front of it"
  - "Serve the plain-HTTP skeleton: pages revalidated on every visit, assets kept for a year, compression, and a health page"
sources:
  - title: "nginx: include (core module)"
    url: https://nginx.org/en/docs/ngx_core_module.html
  - title: "nginx: ngx_http_headers_module (expires, add_header)"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html
  - title: "nginx: ngx_http_gzip_module"
    url: https://nginx.org/en/docs/http/ngx_http_gzip_module.html
  - title: "nginx: ngx_http_core_module (try_files, server_tokens)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html
---

## The door you are building

Every module of this course taught one part of what nginx does at the edge of a site. This one puts them together into a single front door, the server that stands between the internet and everything behind it, for one name, `www.example.test`, on this node. Each lesson adds a stage to the same configuration in `/etc/nginx`:

| Lesson | Stage |
| --- | --- |
| This one | the requirements, the layout, the pieces behind nginx, and a plain-HTTP skeleton |
| TLS from ACME, and HTTP/3 | a certificate from an ACME CA, the redirect, HSTS, modern TLS and HTTP/3 |
| Routes, load balancing and failover | the API on a balanced group with retries and a backup, a PHP route, a health script |
| Caching and rate limits | a cache for the API's cacheable answers, per-client limits |
| Logs, metrics and a zero-downtime upgrade | a JSON log, metrics, and a change and a binary upgrade under load |
| The failure drill | five faults, found in the logs and metrics, fixed, and proven fixed |

Every lesson starts from the stock configuration and an empty `~/lab`, as all lessons of this course do. So each later lesson begins with one block that rebuilds the door as the lesson before left it, from the same scripts this module's tasks use. You can start at any lesson.

## The requirements

A front door built without a written list ends up with whatever the last person remembered. Here is the list, with the module that taught each part:

| | Requirement | Taught in |
| --- | --- | --- |
| R1 | HTTPS only: a certificate from an ACME CA, renewed without a person; HTTP redirected to HTTPS; HSTS; TLS 1.2 and 1.3 only | [[tls-in-nginx]], [[certificates-and-acme]], [[rewrites-and-redirects]], [[hardening-nginx]] |
| R2 | HTTP/2, and HTTP/3 on UDP 443, advertised with `Alt-Svc` | [[http2-and-http3]] |
| R3 | the site's files from disk: pages revalidated on every visit, assets kept for a year, text compressed | [[serving-static-content]], [[compression-and-response-filters]], [[headers-and-cors]] |
| R4 | `/api/` passed to app1 and app2 in turn, with the right headers, short timeouts and retries, app3 as a backup, and sick servers left out | [[reverse-proxy-basics]], [[buffering-timeouts-and-errors]], [[upstreams-and-load-balancing]], [[health-failover-and-affinity]] |
| R5 | `/account/` answered by a PHP application through PHP-FPM | [[fastcgi-uwsgi-and-scgi]] |
| R6 | the API's cacheable answers cached, with the cache status in a header, and stale copies served when the back ends fail | [[proxy-caching]], [[caching-in-depth]] |
| R7 | each client limited to 10 API requests a second with a burst of 20, and 10 at once; over the limit, `429` | [[rate-and-connection-limits]] |
| R8 | a JSON access log with upstream timings and cache status; nginx's counters as Prometheus metrics | [[logging]], [[observability]] |
| R9 | configuration changes and program upgrades that fail no request | [[reloads-and-upgrades]] |
| R10 | a runbook for the failures that will happen, practised | [[troubleshooting]] |

The names, the ports and the files are the lab's. On a real server only the addresses, the CA and the paths would change.

## The requirements as a test

A list you can run is better than a list you read. `smoke.sh` checks every requirement that a few requests can show, one line each; R7, R9 and R10 need a load or a fault, and get their own checks in their lessons. It is written now, before anything is built, so it fails everywhere, and each lesson turns some of its lines to `PASS`.

```sh runnable
mkdir -p ~/lab
cat > ~/lab/smoke.sh <<'EOF'
# smoke.sh: the front door's requirements as checks, one line each, PASS or FAIL
root=/home/learner/lab/pebble-root.pem
site=https://www.example.test
check() {
    if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: got \"$2\", want \"$3\""; fi
}
get() { curl -sS -m 10 --cacert "$root" "$@" 2>/dev/null; }
check "R1 http redirects to https" "$(curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}' http://www.example.test/x 2>/dev/null)" "308 https://www.example.test/x"
check "R1 https, trusted" "$(get -o /dev/null -w '%{http_code}' "$site/healthz")" "200"
check "R1 hsts" "$(get -D - -o /dev/null "$site/" | tr -d '\r' | grep -ci '^strict-transport-security: max-age=')" "1"
check "R2 http/3" "$(timeout 10 openssl s_client -quic -alpn h3 -connect www.example.test:443 < /dev/null 2>/dev/null | grep -c '^ALPN protocol: h3')" "1"
check "R3 assets kept a year" "$(get -D - -o /dev/null "$site/assets/app.css" | tr -d '\r' | grep -i '^cache-control:' | tr 'A-Z' 'a-z')" "cache-control: max-age=31536000"
check "R3 pages compressed" "$(get -H 'Accept-Encoding: gzip' -D - -o /dev/null "$site/" | tr -d '\r' | grep -i '^content-encoding:' | tr 'A-Z' 'a-z')" "content-encoding: gzip"
check "R4 api through the group" "$(get "$site/api/" | jq -r .app 2>/dev/null | cut -c1-3)" "app"
check "R5 account through php-fpm" "$(get "$site/account/" | jq -r .app 2>/dev/null)" "php"
check "R6 api cache hits" "$(get -o /dev/null "$site/api/cache?max_age=60"; get -D - -o /dev/null "$site/api/cache?max_age=60" | tr -d '\r' | grep -i '^x-cache:' | tr 'A-Z' 'a-z')" "x-cache: hit"
check "R8 json access log" "$(tail -n 1 /var/log/nginx/front.log 2>/dev/null | jq -r 'has("status") and has("upstream_addr") and has("cache")' 2>/dev/null)" "true"
check "R8 metrics" "$(curl -sS -m 10 http://127.0.0.1:9113/metrics 2>/dev/null | grep -c '^nginx_up 1$')" "1"
EOF
```

- **`check NAME GOT WANT`** prints `PASS` when the two strings are equal, else `FAIL` with both, so a failure says what it saw.
- **`get`** is curl with a bound of 10 seconds and Pebble's root as the only trusted CA, which is the CA the next lesson's certificate comes from. `"$@"` passes the rest of the arguments on.
- **`-w '%{http_code} %{redirect_url}'`** prints the status and the `Location` a redirect points to; **`-D - -o /dev/null`** prints the response headers and throws the body away; **`tr -d '\r'`** drops the carriage returns HTTP puts at each line's end, so `grep` patterns that end in `$` match.
- **`openssl s_client -quic -alpn h3`** opens a QUIC connection and asks for HTTP/3, the only HTTP/3 client on this node, as [[http2-and-http3]] showed; `timeout 10` bounds it, `< /dev/null` sends nothing.
- **`jq -r .app`** reads the `app` field of a JSON answer; **`jq -r 'has("status") and ...'`** prints `true` when the last log line is a JSON object with those fields.

```console runnable
$ sh ~/lab/smoke.sh
FAIL R1 http redirects to https: got "404 ", want "308 https://www.example.test/x"
FAIL R1 https, trusted: got "000", want "200"
FAIL R1 hsts: got "0", want "1"
FAIL R2 http/3: got "0", want "1"
FAIL R3 assets kept a year: got "", want "cache-control: max-age=31536000"
FAIL R3 pages compressed: got "", want "content-encoding: gzip"
FAIL R4 api through the group: got "", want "app"
FAIL R5 account through php-fpm: got "", want "php"
FAIL R6 api cache hits: got "", want "x-cache: hit"
FAIL R8 json access log: got "", want "true"
FAIL R8 metrics: got "0", want "1"
```
<!-- capture: every line FAIL on the stock configuration; the stock server answers /x with 404, and nothing listens on 443 or 9113 -->

Eleven failures, as planned. The stock server answers `http://www.example.test/x` with a `404`; nothing listens on 443, so curl reports `000`; `grep -c` counts `0` lines.

## The layout

One file holding everything works until two people edit it at once, or until one change has to be undone without the others. The front door is split by concern, in three places under `/etc/nginx`:

```text
/etc/nginx/
├── nginx.conf                 the stock file, plus a load_module line in the next lesson
├── conf.d/                    http-level files, read in name order
│   ├── 10-acme.conf           the ACME issuer                       (TLS lesson)
│   ├── 20-upstreams.conf      the upstream group                    (routes lesson)
│   ├── 30-cache.conf          the cache's path and zone             (caching lesson)
│   ├── 40-limits.conf         the limit zones                       (caching lesson)
│   ├── 50-logs.conf           the JSON log format                   (logs lesson)
│   ├── 60-front.conf          the front door's servers              (this lesson)
│   └── 70-status.conf         stub_status on a private port         (logs lesson)
├── snippets/                  settings several places include
│   ├── tls.conf, security-headers.conf, proxy.conf
└── front.d/                   the HTTPS server's parts, one file per route or concern
    ├── static.conf, healthz.conf              (this lesson)
    ├── api.conf, account.conf                 (routes lesson)
    └── log.conf, request-id.conf              (logs lesson)
```

- **`conf.d/`** is what the stock `nginx.conf` already includes, inside `http`, with `include /etc/nginx/conf.d/*.conf;`. [`include`](https://nginx.org/en/docs/ngx_core_module.html#include) "Includes another file, or files matching the specified mask"; nginx reads the matching files in name order. The order matters for one thing here: a `log_format` must be defined before an `access_log` line names it, so the format lives in `50-` and the log line that uses it is read later, from `60-front.conf`. Zones and upstream groups may be named before they are defined; nginx resolves those after reading everything.
- **The numbers** say what kind of file it is at a glance and leave gaps for later files.
- **`snippets/`** holds lists that would otherwise be copied: the proxy headers every proxied location needs, the security headers. A snippet is the second of the three fixes for the inheritance trap of [[the-configuration-language]], since a location that sets one `proxy_set_header` loses all those of the server.
- **`front.d/`** holds the parts of the HTTPS server, included inside its `server` block with `include front.d/*.conf;`. A relative path in `include` is relative to `/etc/nginx`. A file there may hold a `location` or a server-level directive, such as the access log of the logs lesson. Adding a route is adding a file, and removing it is removing the file, which is what a deploy tool or a review wants.

`20-upstreams.conf` will also be rewritten by a script, the health checker of the routes lesson, which is one more reason for it to be a file of its own.

## The pieces behind nginx

Before nginx stands in front of anything, check that each piece answers on its own. Then a failure later is nginx's, not theirs.

**The site.** A page of 592 bytes and a stylesheet, in `~/lab/site`, which nginx's workers can read since the home directory is `751`:

```sh runnable
mkdir -p ~/lab/site/assets
cat > ~/lab/site/index.html <<'EOF'
<html lang="en">
<head>
<meta charset="utf-8">
<title>www.example.test</title>
<link rel="stylesheet" href="/assets/app.css">
</head>
<body>
<h1>The front door</h1>
<p>This page is a static file in /home/learner/lab/site, served by nginx itself.</p>
<p>The API lives under /api/ and is answered by app1 and app2 in turn, with app3 as a backup.</p>
<p>The account pages under /account/ are answered by PHP-FPM through one front controller.</p>
<p>The page is longer than the smallest size worth compressing, so nginx sends it gzip-compressed to a client that accepts gzip.</p>
</body>
</html>
EOF
printf 'body { font-family: sans-serif; margin: 2em; }\nh1 { color: #234; }\n' > ~/lab/site/assets/app.css
```

**The API's back ends**, three copies of `labapp`, and **PHP-FPM** for the account pages:

```console runnable
$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083

$ nlab php
php-fpm on unix:/run/php/php-fpm.sock, as the learner, scripts in /srv/php

$ for p in 8081 8082 8083; do curl -sS -m 10 -o /dev/null -w "$p %{http_code} " http://127.0.0.1:$p/health; done; echo; ls -l /run/php/php-fpm.sock /srv/php
8081 200 8082 200 8083 200 
srw-rw-rw- 1 learner learner 0 Nov 18 10:00 /run/php/php-fpm.sock
/srv/php:
total 4
-rw-r--r-- 1 learner learner 661 Nov 18 09:00 index.php
```
<!-- capture: the socket's mode and owner, and index.php's size and date -->

- **`/health`** is the page each back end offers for health checks; `200` now, `503` after `nlab sick`.
- **`srw-rw-rw-`**: the PHP-FPM socket, mode `0666`, so nginx's workers, which run as the user `nginx`, may connect. **`index.php`** answers JSON with what PHP received from nginx, the application of the routes lesson.

## The skeleton

The first configuration serves the site over plain HTTP, with the health page; the next lesson moves it to HTTPS and keeps every file of this one. Two route files first:

```sh runnable
sudo rm /etc/nginx/conf.d/default.conf
sudo mkdir -p /etc/nginx/snippets /etc/nginx/front.d
sudo tee /etc/nginx/front.d/static.conf > /dev/null <<'EOF'
# The site: pages are revalidated on every visit, assets are kept for a year
location / {
    try_files $uri $uri/ =404;
    expires epoch;
}

location /assets/ {
    expires 1y;
}
EOF
sudo tee /etc/nginx/front.d/healthz.conf > /dev/null <<'EOF'
# The front door's own health page, for whatever balances in front of it
location = /healthz {
    access_log   off;
    default_type text/plain;
    return 200 "ok\n";
}
EOF
```

- **`sudo rm /etc/nginx/conf.d/default.conf`**: the stock server for `localhost` goes, so the front door's port-80 server becomes the only one, and the default.
- **`try_files $uri $uri/ =404;`**: the file, else the directory (whose `index.html` the index module then serves), else `404` ([[serving-static-content]]).
- **[`expires epoch;`](https://nginx.org/en/docs/http/ngx_http_headers_module.html#expires)**: "The epoch parameter sets "Expires" to the value "Thu, 01 Jan 1970 00:00:01 GMT", and "Cache-Control" to "no-cache"." A browser may keep the page but must ask again before using it; nginx's `ETag` and `Last-Modified` make that question cheap, a `304` with no body. HTML must always be fresh, since it names the assets.
- **`expires 1y;`** sets `Cache-Control: max-age=31536000` and an `Expires` a year ahead. That is safe only for files that never change under the same name; a real site puts a hash in the name, `app.3f9c2e.css`, and the HTML points to the new name. `expires` only touches answers with status 200, 201, 204, 206, 301, 302, 303, 304, 307 or 308.
- **`location = /healthz`**: an exact match, checked before any prefix. **`access_log off`** keeps a balancer that asks every two seconds out of the log; **`default_type text/plain`** sets the type of the `return` body, which has no file name to take one from. The page says nginx itself is up and serving; it does not ask the back ends, since a front door that fails its health check whenever one API server is down would be taken out of rotation for no reason.

Then the server, in `conf.d`:

```sh runnable
sudo tee /etc/nginx/conf.d/60-front.conf > /dev/null <<'EOF'
# The front door for www.example.test. Stage 1: plain HTTP, the site and the health page.
server {
    listen 80;
    server_name www.example.test;
    server_tokens off;

    gzip       on;
    gzip_vary  on;
    gzip_types text/css application/javascript application/json image/svg+xml;

    root /home/learner/lab/site;

    include front.d/*.conf;
}
EOF
```

- **`server_tokens off`** sends `Server: nginx` without the version, and leaves the version off error pages too ([[hardening-nginx]]).
- **`gzip on`** with **`gzip_types`**: "Responses with the "text/html" type are always compressed", and these four types are added; JSON is there for the API of the next lessons. `gzip_min_length` stays at its default, 20 bytes. **`gzip_vary on`** adds `Vary: Accept-Encoding`, so a cache between nginx and the browser keeps the compressed and the plain copy apart ([[compression-and-response-filters]]).
- **`root`** is set once, in the server, for every location in `front.d` that serves files.
- **`include front.d/*.conf;`** pulls in the two route files, inside this server.

Test, apply, and wait until the new workers answer, since a reload returns before they do:

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 5 http://www.example.test/healthz 2>/dev/null)" = ok ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://www.example.test/healthz
ok
```

`nginx -T` shows the configuration nginx loaded, each file under a `# configuration file` line, in the order nginx read them:

```console runnable
$ sudo nginx -T 2>/dev/null | grep '^# configuration file'
# configuration file /etc/nginx/nginx.conf:
# configuration file /etc/nginx/mime.types:
# configuration file /etc/nginx/conf.d/60-front.conf:
# configuration file /etc/nginx/front.d/healthz.conf:
# configuration file /etc/nginx/front.d/static.conf:
```
<!-- capture: the five files in this order; front.d's files are listed in name order -->

## What the skeleton does

**A page**, revalidated on every visit:

```console runnable
$ curl -sS -m 10 -D - -o /dev/null http://www.example.test/ | tr -d '\r' | grep -iE '^(HTTP|server|content-length|etag|expires|cache-control|vary):?'
HTTP/1.1 200 OK
Server: nginx
Content-Length: 592
ETag: "673b0f28-250"
Expires: Thu, 01 Jan 1970 00:00:01 GMT
Cache-Control: no-cache
```
<!-- capture: the header order and the ETag's value; whether Vary appears on an answer to a client that sent no Accept-Encoding -->

- **`Server: nginx`**, no version: `server_tokens off`.
- **`Content-Length: 592`**: the whole file, uncompressed, since curl did not say it accepts gzip.
- **`ETag`**: the file's modification time and size in hexadecimal (`0x250` is 592), which a browser sends back in `If-None-Match` to get a `304`.
- **`Expires`** in 1970 and **`Cache-Control: no-cache`**: `expires epoch`.

**An asset**, kept a year, and **the page compressed** for a client that accepts gzip:

```console runnable
$ curl -sS -m 10 -D - -o /dev/null http://www.example.test/assets/app.css | tr -d '\r' | grep -iE '^(expires|cache-control):'
Expires: Thu, 18 Nov 2027 10:05:00 GMT
Cache-Control: max-age=31536000

$ curl -sS -m 10 -H 'Accept-Encoding: gzip' -D - -o /dev/null http://www.example.test/ | tr -d '\r' | grep -iE '^(content-encoding|content-length|vary):'
Vary: Accept-Encoding
Content-Encoding: gzip
```
<!-- capture: the Expires date a year from now; the compressed answer has no Content-Length, since gzip streams it -->

The asset's `Expires` is a year from now and **`max-age=31536000`** is a year in seconds. The compressed page carries **`Content-Encoding: gzip`** and **`Vary: Accept-Encoding`**, and no `Content-Length`: nginx compresses while it sends, so the length is unknown when the headers go out, and HTTP/1.1 sends the body in chunks.

**A missing file**, and the smoke test:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://www.example.test/nothing
404

$ sh ~/lab/smoke.sh | grep -c FAIL
11
```

Still eleven failures: every check in `smoke.sh` asks for HTTPS, and this skeleton speaks only HTTP. That is the next lesson's job.

```mistakes
- **Building before writing the requirements.** Without the list there is nothing to test against, and "done" means "nobody complained yet".
- **One file for everything.** A change to the cache and a change to the TLS settings end up in one diff, and undoing one undoes both.
- **Numbering conf.d files without a reason.** The order matters for `log_format` before `access_log`; say so in the layout, or someone renames a file and the log line stops loading.
- **A long `max-age` on files that change under the same name.** Browsers keep the old one for a year; put a version or a hash in the name first.
- **A health page that asks the back ends.** A balancer then takes the whole front door out when one API server fails.
```

## Practice

```quiz
id: ps-order
question: "Why does the layout keep the `log_format` in `conf.d/50-logs.conf` and the `access_log` line that names it in a file read after it?"
options:
  - "nginx reads conf.d in random order, so the numbers are only for people"
  - text: "nginx reads the files of a mask in name order, and an access_log line must name a format that is already defined"
    correct: true
  - "Formats must be in a file whose name starts with a lower number than every server"
  - "It does not matter: nginx resolves log formats after reading everything, like upstream groups"
explain: "Upstream groups and shared zones may be named before they are defined; a log format may not."
```

```quiz
id: ps-epoch
question: "What does `expires epoch;` tell a browser about the page?"
options:
  - "Never store it"
  - "Keep it until 1970, so forever"
  - text: "It may keep a copy, but must ask the server before using it, since Cache-Control is no-cache"
    correct: true
  - "Keep it for the time in its Last-Modified header"
explain: "no-cache means revalidate first. With ETag and Last-Modified the answer is often a 304 without a body. no-store is the header that forbids keeping it."
```

```quiz
id: ps-health
question: "The front door's `/healthz` answers `ok` from nginx itself, without asking the back ends. Why?"
options:
  - text: "Whatever balances in front of nginx should take it out only when nginx cannot serve, not when one API server behind it is down"
    correct: true
  - "nginx cannot proxy a health page"
  - "A return is faster than a proxy_pass"
  - "So that it shows up in the access log"
explain: "nginx already routes around a failed back end. A health page that fails with one back end would take the whole door out of rotation."
```

```quiz
id: ps-smoke
question: "Why write `smoke.sh` before anything is built, when every line fails?"
options:
  - "To check that curl and jq are installed"
  - text: "The requirements become a test that each stage turns from FAIL to PASS, and that the failure drill can run after every fix"
    correct: true
  - "Because nginx refuses to start without it"
  - "It is only for the exam"
explain: "A list you can run is checked every time, in the same way. Each line prints what it saw, so a FAIL is also a first clue."
```

```task
id: ps-skeleton
title: Build the skeleton
goal: |
  Build the first stage of the front door, as this lesson did:

  - the site in `/home/learner/lab/site`: an `index.html` with the heading `<h1>The front door</h1>` and more than 512 bytes, and `assets/app.css`;
  - three back ends (`nlab backends 3`) and PHP-FPM (`nlab php`);
  - `/home/learner/lab/smoke.sh`, the smoke test;
  - the stock `default.conf` removed, and a port-80 server for `www.example.test` in `/etc/nginx/conf.d/60-front.conf` that includes `/etc/nginx/front.d/*.conf`;
  - in `front.d`: pages sent with `Cache-Control: no-cache`, files under `/assets/` with `Cache-Control: max-age=31536000`, gzip for clients that accept it, and `/healthz` answering `ok`.
hints:
  - "The site and smoke test are the lesson's first blocks; `mkdir -p ~/lab/site/assets` first."
  - "`expires epoch;` in `location /`, `expires 1y;` in `location /assets/`, `gzip on;` in the server."
  - "`location = /healthz { default_type text/plain; return 200 \"ok\\n\"; }`, on separate lines."
checks:
  - name: The stock server is gone and the front door's server is in 60-front.conf
    run: |
      if [ -e /etc/nginx/conf.d/default.conf ]; then echo "default.conf is still there"
      elif sudo nginx -T 2>/dev/null | grep -q '^# configuration file /etc/nginx/front.d/'; then echo "front.d included"
      else echo "nginx -T shows no file from /etc/nginx/front.d"; fi
    expect: front.d included
  - name: The page, revalidated on every visit
    run: |
      f=$(mktemp); h=$(curl -sS -m 10 -D - -o "$f" http://www.example.test/ 2>&1 | tr -d '\r' | grep -i '^cache-control:' | tr 'A-Z' 'a-z')
      echo "$(grep -c '<h1>The front door</h1>' "$f") $h"; rm -f "$f"
    expect: "1 cache-control: no-cache"
    within: 30
  - name: The stylesheet, kept a year
    run: curl -sS -m 10 -D - -o /dev/null http://www.example.test/assets/app.css 2>&1 | tr -d '\r' | grep -i '^cache-control:' | tr 'A-Z' 'a-z'
    expect: "cache-control: max-age=31536000"
    within: 30
  - name: The page is compressed for a client that accepts gzip
    run: |
      curl -sS -m 10 -H 'Accept-Encoding: gzip' -D - -o /dev/null http://www.example.test/ 2>&1 | tr -d '\r' | grep -i '^content-encoding:' | tr 'A-Z' 'a-z'
    expect: "content-encoding: gzip"
    within: 30
  - name: The health page answers ok
    run: curl -sS -m 10 http://www.example.test/healthz 2>&1
    expect: ok
    within: 30
  - name: Three back ends, PHP-FPM, and the smoke test
    run: |
      a=$(for p in 8081 8082 8083; do curl -sS -m 5 -o /dev/null -w '%{http_code} ' http://127.0.0.1:$p/health 2>/dev/null; done)
      if [ -S /run/php/php-fpm.sock ]; then f=php-fpm; else f=no-php-fpm; fi
      if [ -s /home/learner/lab/smoke.sh ]; then s=smoke; else s=no-smoke; fi
      echo "$a$f $s"
    expect: 200 200 200 php-fpm smoke
solution: |
  @include shared/stage1.sh
  @include shared/apply.sh
```
