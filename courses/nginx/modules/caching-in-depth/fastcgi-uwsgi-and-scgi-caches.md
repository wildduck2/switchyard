---
id: fastcgi-uwsgi-and-scgi-caches
title: "The FastCGI, uwsgi and SCGI caches, and stores"
summary: "Every proxy_cache directive has a fastcgi_, a uwsgi_ and an scgi_ twin, and one table maps them all. The twins behave the same with two differences that bite: they have no default key and no convert_head. Cache PHP-FPM with fastcgi_cache, watch a missing fastcgi_cache_key make every URL, and every script, share one entry named by the MD5 of an empty string, fix it with a key that holds the method, and keep PHP sessions out. Then proxy_store and its twins, which keep plain files instead of cache entries."
minutes: 40
objectives:
  - "Map every `proxy_cache` directive to its `fastcgi_`, `uwsgi_` and `scgi_` twin, with the versions"
  - "Cache PHP-FPM's answers with `fastcgi_cache_path`, `fastcgi_cache` and `fastcgi_cache_valid`"
  - "Show every URL sharing one entry when `fastcgi_cache_key` is missing, and fix it with a key that holds the method, host and URI"
  - "Keep requests with a PHP session out of the cache with `fastcgi_cache_bypass` and `fastcgi_no_cache`"
  - "Keep fetched files on disk with `proxy_store` and `proxy_store_access`, the twins of `fastcgi_store`, `uwsgi_store` and `scgi_store`"
sources:
  - title: "nginx: ngx_http_fastcgi_module (fastcgi_cache and its family)"
    url: https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_cache
  - title: "nginx: fastcgi_cache_key"
    url: https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_cache_key
  - title: "nginx: ngx_http_uwsgi_module (uwsgi_cache and its family)"
    url: https://nginx.org/en/docs/http/ngx_http_uwsgi_module.html#uwsgi_cache
  - title: "nginx: ngx_http_scgi_module (scgi_cache and its family)"
    url: https://nginx.org/en/docs/http/ngx_http_scgi_module.html#scgi_cache
  - title: "nginx: proxy_store"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_store
  - title: "nginx: proxy_store_access"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_store_access
  - title: "nginx source: src/http/modules/ngx_http_fastcgi_module.c (the warning for a missing key)"
    url: https://raw.githubusercontent.com/nginx/nginx/master/src/http/modules/ngx_http_fastcgi_module.c
  - title: "nginx: CHANGES (variables in fastcgi_cache 1.7.9, a proxy_store bugfix in 1.27.3)"
    url: https://nginx.org/en/CHANGES
---

## One cache, four protocols

[[proxy-caching]] and the lessons before this one cached HTTP back ends. [[fastcgi-uwsgi-and-scgi]] passed requests to PHP-FPM over FastCGI, to uWSGI over uwsgi and to a small app over SCGI, with directive families that copy the proxy one. The cache is the same: the same file cache code, the same cache manager and loader, the same rules for `Cache-Control`, `Expires`, `X-Accel-Expires`, `Set-Cookie` and `Vary` in the answer. Only the prefix changes.

| proxy | FastCGI | uwsgi | SCGI | Since |
| --- | --- | --- | --- | --- |
| `proxy_cache_path` | `fastcgi_cache_path` | `uwsgi_cache_path` | `scgi_cache_path` | `use_temp_path` 1.7.10, `manager_` 1.11.5, `min_free` 1.19.1 |
| `proxy_cache` | `fastcgi_cache` | `uwsgi_cache` | `scgi_cache` | variables in the zone name 1.7.9 |
| `proxy_cache_key` | `fastcgi_cache_key` | `uwsgi_cache_key` | `scgi_cache_key` | |
| `proxy_cache_valid` | `fastcgi_cache_valid` | `uwsgi_cache_valid` | `scgi_cache_valid` | |
| `proxy_cache_methods` | `fastcgi_cache_methods` | `uwsgi_cache_methods` | `scgi_cache_methods` | 0.7.59 |
| `proxy_cache_min_uses` | `fastcgi_cache_min_uses` | `uwsgi_cache_min_uses` | `scgi_cache_min_uses` | |
| `proxy_cache_bypass` | `fastcgi_cache_bypass` | `uwsgi_cache_bypass` | `scgi_cache_bypass` | |
| `proxy_no_cache` | `fastcgi_no_cache` | `uwsgi_no_cache` | `scgi_no_cache` | |
| `proxy_ignore_headers` | `fastcgi_ignore_headers` | `uwsgi_ignore_headers` | `scgi_ignore_headers` | `Set-Cookie` 0.8.44, `Vary` 1.7.7 |
| `proxy_cache_use_stale` | `fastcgi_cache_use_stale` | `uwsgi_cache_use_stale` | `scgi_cache_use_stale` | header-based stale 1.11.10 |
| `proxy_cache_background_update` | `fastcgi_cache_background_update` | `uwsgi_cache_background_update` | `scgi_cache_background_update` | 1.11.10 |
| `proxy_cache_lock` | `fastcgi_cache_lock` | `uwsgi_cache_lock` | `scgi_cache_lock` | 1.1.12 |
| `proxy_cache_lock_age` | `fastcgi_cache_lock_age` | `uwsgi_cache_lock_age` | `scgi_cache_lock_age` | 1.7.8 |
| `proxy_cache_lock_timeout` | `fastcgi_cache_lock_timeout` | `uwsgi_cache_lock_timeout` | `scgi_cache_lock_timeout` | 1.1.12 |
| `proxy_cache_revalidate` | `fastcgi_cache_revalidate` | `uwsgi_cache_revalidate` | `scgi_cache_revalidate` | 1.5.7 |
| `proxy_cache_max_range_offset` | `fastcgi_cache_max_range_offset` | `uwsgi_cache_max_range_offset` | `scgi_cache_max_range_offset` | 1.11.6 |
| `proxy_cache_purge` | `fastcgi_cache_purge` | `uwsgi_cache_purge` | `scgi_cache_purge` | 1.5.7, NGINX Plus only |
| `proxy_store` | `fastcgi_store` | `uwsgi_store` | `scgi_store` | |
| `proxy_store_access` | `fastcgi_store_access` | `uwsgi_store_access` | `scgi_store_access` | default `user:rw` |
| `proxy_cache_convert_head` | none | none | none | 1.9.7, proxy only |

An empty "Since" means the directive is as old as its module. The syntax, defaults and contexts match the proxy ones: `*_cache_path` stands only in `http`, the others in `http`, `server` and `location`; `*_cache_lock_age` and `*_cache_lock_timeout` default to 5 seconds; `*_cache_methods` defaults to `GET HEAD`, and the docs add that GET and HEAD "are always added to the list". [[proxy-caching]] taught each one, and this module's third lesson the range offset; the twins need no second lesson.

Three differences matter:

- **No default key.** `proxy_cache_key` defaults to `$scheme$proxy_host$request_uri`. `fastcgi_cache_key`, `uwsgi_cache_key` and `scgi_cache_key` have no default, and nginx only warns when one is missing. The next section shows what that costs.
- **No `convert_head`.** The proxy module turns a HEAD into a GET for the back end, so the stored answer has a body (`proxy_cache_convert_head`, on by default). The twins have no such directive: a HEAD reaches PHP as a HEAD, PHP knows it, and may leave the body out. Whatever comes back is stored. Put `$request_method` in the key.
- **Each family declares its own caches.** A zone made by `proxy_cache_path` is the proxy module's; `fastcgi_cache` needs a zone from `fastcgi_cache_path`. Several families may share a disk, never a zone.

## PHP-FPM behind a cache

Start PHP-FPM, as [[fastcgi-uwsgi-and-scgi]] did, and write a script whose every answer is different:

```console runnable
$ nlab php
php-fpm on unix:/run/php/php-fpm.sock, as the learner, scripts in /srv/php
```

```sh runnable
tee /srv/php/now.php > /dev/null <<'EOF'
<?php
header('Content-Type: text/plain');
echo 'made ', uniqid(), ' for ', $_SERVER['REQUEST_METHOD'], ' ', $_SERVER['REQUEST_URI'], "\n";
EOF
```

`/srv/php` is the learner's, so no `sudo`. **`uniqid()`** returns a value made from the current time in microseconds, different at every run, so a repeated value means a cached answer. The script sends no `Cache-Control`.

Now a cache, with a mistake in it:

```sh runnable
sudo tee /etc/nginx/conf.d/php.conf > /dev/null <<'EOF'
fastcgi_cache_path /var/cache/nginx/php levels=1:2 keys_zone=php:10m inactive=10m;

server {
    listen 80;
    server_name shop.example.test;
    root /srv/php;

    location ~ \.php$ {
        try_files $uri =404;
        include fastcgi_params;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
        fastcgi_pass unix:/run/php/php-fpm.sock;

        fastcgi_cache php;
        fastcgi_cache_valid 200 1m;
        add_header X-Cache $upstream_cache_status;
    }
}
EOF
```

- The first four lines of the location are [[fastcgi-uwsgi-and-scgi]]'s: `try_files $uri =404` sends only existing scripts to PHP, `fastcgi_params` and `SCRIPT_FILENAME` tell PHP what to run.
- **`fastcgi_cache_path`**: the same parameters as `proxy_cache_path`, a zone named `php`.
- **`fastcgi_cache php;`** and **`fastcgi_cache_valid 200 1m;`**: cache 200 answers for a minute, since PHP sends no lifetime.
- **No `fastcgi_cache_key`.** That is the mistake.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: [warn] no "fastcgi_cache_key" for "fastcgi_cache" in /etc/nginx/nginx.conf:32
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: the warning and the file and line it names; the test still succeeds -->

A warning, not an error: the test succeeds and the reload goes ahead. It names the end of the `http` block in `nginx.conf`, where nginx merges the settings, not the file with the mistake. Three requests:

```console runnable
$ i=0; until [ -n "$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' 'http://shop.example.test/now.php?item=1' 2>/dev/null)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for u in 'now.php?item=1' 'now.php?item=2' 'index.php'; do curl -sS -m 10 -w '%header{x-cache}\n' "http://shop.example.test/$u"; done
made 6738a1f2c4b5e for GET /now.php?item=1
HIT
made 6738a1f2c4b5e for GET /now.php?item=1
HIT
made 6738a1f2c4b5e for GET /now.php?item=1
HIT
```
<!-- capture: three times the same body, made for item=1 (the uniqid varies), each followed by HIT -->

- The loop waits until a request to `now.php` comes back with an `X-Cache` header; that first request stored the answer for `item=1`.
- **`-w '%header{x-cache}\n'`** prints the status after the body.
- **`item=2` got `item=1`'s answer**, and **`index.php`, another script, got it too.** Every request through the location shares one entry.

The file shows why:

```console runnable
$ sudo find /var/cache/nginx/php -type f; sudo grep -a -x 'KEY: ' /var/cache/nginx/php/e/27/d41d8cd98f00b204e9800998ecf8427e | cat -A; printf '' | md5sum
/var/cache/nginx/php/e/27/d41d8cd98f00b204e9800998ecf8427e
KEY: $
d41d8cd98f00b204e9800998ecf8427e  -
```
<!-- capture: one file at e/27/d41d8cd98f00b204e9800998ecf8427e; its KEY line is empty; the MD5 of nothing matches -->

- **One file**, and its **`KEY:` line is empty**: `cat -A` marks the line's end with `$`, so nothing follows `KEY: `.
- **`printf '' | md5sum`**: the MD5 of an empty string, `d41d8cd98f00b204e9800998ecf8427e`, the file's name. `levels=1:2` put it under its last character, `e`, and the two before, `27`.

With no key, nginx hashed an empty string for every request. On a real site, the first visitor's page becomes every page.

### A key that holds the method

```sh runnable
sudo sed -i 's|^        fastcgi_cache php;|&\n        fastcgi_cache_key "$scheme$request_method$host$request_uri";|' /etc/nginx/conf.d/php.conf
grep -n 'fastcgi_cache' /etc/nginx/conf.d/php.conf
```

`sed -i` adds the key after the `fastcgi_cache` line (`&` is the matched line). **`$scheme$request_method$host$request_uri`**: one entry per scheme, method, host and URI, query string included. The host matters as soon as one cache serves several names; the method keeps HEAD and GET apart.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 'http://shop.example.test/now.php?item=2' 2>/dev/null | grep -q 'item=2' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for u in 'now.php?item=1' 'now.php?item=2' 'now.php?item=1'; do curl -sS -m 10 -w '%header{x-cache}\n' "http://shop.example.test/$u"; done
made 6738a1f9e01d2 for GET /now.php?item=1
MISS
made 6738a1f8d3c47 for GET /now.php?item=2
HIT
made 6738a1f9e01d2 for GET /now.php?item=1
HIT
```
<!-- capture: item=1 MISS, item=2 HIT (stored by the readiness loop), item=1 HIT with the first line's value -->

The readiness loop waits until `item=2` gets its own answer, which stored it; from then on, each URL has its own entry.

HEAD and GET:

```console runnable
$ curl -sS -m 10 -I 'http://shop.example.test/now.php?item=3' | tr -d '\r' | grep -i '^x-cache'; curl -sS -m 10 -w '%header{x-cache}\n' 'http://shop.example.test/now.php?item=3'
X-Cache: MISS
made 6738a1fb21a90 for GET /now.php?item=3
MISS
```
<!-- capture: the HEAD is a MISS; the GET is a MISS too, with a full body made for GET -->

**`curl -I`** sends a HEAD. Its answer was stored under the HEAD key; the GET has its own key, so it got a full body made for GET. With a key without `$request_method`, the GET would have found the HEAD's entry, whose body may be empty.

### PHP sessions

A script that starts a session:

```sh runnable
tee /srv/php/account.php > /dev/null <<'EOF'
<?php
session_start();
header('Content-Type: text/plain');
echo 'account page for session ', session_id(), "\n";
EOF
```

```console runnable
$ for i in 1 2; do curl -sS -m 10 -o /dev/null -D - http://shop.example.test/account.php | tr -d '\r' | grep -i -e '^set-cookie' -e '^cache-control' -e '^expires' -e '^x-cache'; done
Set-Cookie: PHPSESSID=q2v7m1c0b8h4k6t9r3n5d1f0a2; path=/
Expires: Thu, 19 Nov 1981 08:52:00 GMT
Cache-Control: no-store, no-cache, must-revalidate
X-Cache: MISS
Set-Cookie: PHPSESSID=8s4j2l6p0w9e1u3y7i5o2a4d6g; path=/
Expires: Thu, 19 Nov 1981 08:52:00 GMT
Cache-Control: no-store, no-cache, must-revalidate
X-Cache: MISS
```
<!-- capture: the header order; Expires in 1981, Cache-Control no-store no-cache must-revalidate, a new PHPSESSID each time (values vary), MISS twice -->

`session_start()` makes PHP send the `Set-Cookie` with a new session ID and, by its default `session.cache_limiter` of `nocache`, an `Expires` in the past and `Cache-Control: no-store, no-cache, must-revalidate`. Any one of them keeps the answer out of nginx's cache, as [[proxy-caching]] listed, so session pages protect themselves.

Other pages do not. A logged-in visitor who asks for `now.php` would get, and fill, the shared copy, and a real application shows a logged-in visitor a different page. Skip the cache for anyone with a session cookie, as [[proxy-caching]] did for HTTP:

```sh runnable
sudo sed -i 's|^        fastcgi_cache_valid 200 1m;|&\n        fastcgi_cache_bypass $cookie_PHPSESSID;\n        fastcgi_no_cache $cookie_PHPSESSID;|' /etc/nginx/conf.d/php.conf
grep -n 'PHPSESSID' /etc/nginx/conf.d/php.conf
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -b 'PHPSESSID=x' -w '%header{x-cache}' 'http://shop.example.test/now.php?item=1' 2>/dev/null)" = BYPASS ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -b 'PHPSESSID=q2v7m1c0b8h4k6t9r3n5d1f0a2' -w '%header{x-cache}\n' 'http://shop.example.test/now.php?item=1'
made 6738a1fd77b03 for GET /now.php?item=1
BYPASS
```
<!-- capture: a fresh value (not the cached one) and BYPASS -->

**`$cookie_PHPSESSID`** is the session cookie's value. The request went past the cache to PHP, and the answer it got was not stored.

### The uwsgi and SCGI twins

The same cache in front of uWSGI and an SCGI app takes the same lines with another prefix. Not run here; the back ends are the ones [[fastcgi-uwsgi-and-scgi]] used, `nlab uwsgi` on port 3031 and the small SCGI app on port 4000:

```nginx
uwsgi_cache_path /var/cache/nginx/py levels=1:2 keys_zone=py:10m inactive=10m;
scgi_cache_path  /var/cache/nginx/sc levels=1:2 keys_zone=sc:10m inactive=10m;

server {
    listen 80;
    server_name api.example.test;

    location /py/ {
        include uwsgi_params;
        uwsgi_pass 127.0.0.1:3031;
        uwsgi_cache py;
        uwsgi_cache_key "$scheme$request_method$host$request_uri";
        uwsgi_cache_valid 200 1m;
        uwsgi_cache_lock on;
    }

    location /sc/ {
        include scgi_params;
        scgi_pass 127.0.0.1:4000;
        scgi_cache sc;
        scgi_cache_key "$scheme$request_method$host$request_uri";
        scgi_cache_valid 200 1m;
        scgi_cache_use_stale error timeout updating;
    }
}
```

`uwsgi_cache_lock` and `scgi_cache_use_stale` work exactly as `proxy_cache_lock` and `proxy_cache_use_stale` did in [[proxy-caching]].

## Stores: files, not cache entries

`proxy_store` is older and simpler than the cache. It saves proxied files to disk: a complete 200 answer is written as a plain file at the path that `root` or `alias` gives the request's URI, or at a path the directive names with variables. There is no key, no zone, no lifetime, no `max_size` and no cache manager: the file stays until someone deletes it, and nginx serves it like any static file. That makes a mirror: fetch a file once from the back end, serve it from disk forever.

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`proxy_store`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_store) | `proxy_store on \| off \| string;` | `proxy_store off;` | `http`, `server`, `location` |
| [`proxy_store_access`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_store_access) | `proxy_store_access users:permissions ...;` | `proxy_store_access user:rw;` | `http`, `server`, `location` |

`fastcgi_store`, `uwsgi_store` and `scgi_store`, with `fastcgi_store_access`, `uwsgi_store_access` and `scgi_store_access`, do the same for answers from the other back ends.

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo install -d -o nginx -g nginx /var/cache/nginx/mirror
sudo tee /etc/nginx/conf.d/mirror.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /var/cache/nginx/mirror;

    location /bytes/ {
        try_files $uri @fetch;
    }

    location @fetch {
        proxy_pass http://127.0.0.1:8081;
        proxy_store on;
        proxy_store_access user:rw group:rw all:r;
    }
}
EOF
```

- **`install -d -o nginx -g nginx`** creates the directory, owned by the user the workers run as, since they write the files.
- **`try_files $uri @fetch;`**: serve the file if it is on disk, else go to the named location `@fetch`, as [[serving-static-content]] showed.
- **`proxy_store on;`**: save the answer at `root` plus the URI, `/var/cache/nginx/mirror/bytes/1000` for `/bytes/1000`, creating directories as needed. nginx writes a temporary file in `proxy_temp_path` first and renames it, so keep both on one file system.
- **`proxy_store_access user:rw group:rw all:r;`**: the new files' permissions, 664. When `group` or `all` is given, `user` may be left out.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/bytes/1 2>/dev/null)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for i in 1 2; do curl -sS -m 10 -o /dev/null -w '%{http_code} %{size_download} app=%header{x-app} type=%header{content-type}\n' http://static.example.test/bytes/1000; done; sudo ls -l /var/cache/nginx/mirror/bytes
200 1000 app=app1 type=text/plain
200 1000 app= type=application/octet-stream
total 8
-rw-rw-r-- 1 nginx nginx    1 Nov 16 12:30 1
-rw-rw-r-- 1 nginx nginx 1000 Nov 16 12:30 1000
```
<!-- capture: the first answer from app1 as text/plain, the second with no X-App as application/octet-stream; two files of mode 664 owned by nginx -->

- **The first answer came from app1**: `X-App: app1`, `text/plain`.
- **The second came from the disk**: no `X-App`, and the type nginx gives a file with no extension, `application/octet-stream` (the `default_type` of [[serving-static-content]]). Only the body was stored, not the back end's headers.
- **The files**: `-rw-rw-r--` (664), owned by `nginx`. The `1` is the readiness loop's.

To invalidate a store, delete the file: `sudo rm /var/cache/nginx/mirror/bytes/1000`, and the next request fetches it again. A store suits files that never change under one name, such as release archives or versioned assets. For anything else, the cache, with its lifetimes, its revalidation and its size limit, is the better tool. 1.27.3 fixed a bug in `proxy_store`; the lab's 1.31.8 has the fix.

```console runnable
$ sudo rm -r /etc/nginx/conf.d/php.conf /etc/nginx/conf.d/mirror.conf /var/cache/nginx/mirror; rm /srv/php/now.php /srv/php/account.php; sudo nginx -s reload
```

```mistakes
- **`fastcgi_cache` without `fastcgi_cache_key`.** Only a warning, and every request shares one entry under the MD5 of an empty string.
- **A FastCGI key without `$request_method`.** HEAD reaches PHP as HEAD, and its bodiless answer can be served to a GET.
- **A FastCGI key without `$host`** when the cache serves several names: their pages share entries.
- **Naming a `proxy_cache_path` zone in `fastcgi_cache`.** Each family declares its own zones.
- **Caching PHP pages for visitors with a session.** Skip them with `fastcgi_cache_bypass` and `fastcgi_no_cache` on `$cookie_PHPSESSID`.
- **Using `proxy_store` as a cache.** Nothing ever expires or cleans up; the files stay until deleted.
```

## Practice

```quiz
id: fc-no-key
question: "A PHP location has `fastcgi_cache` and `fastcgi_cache_valid` but no `fastcgi_cache_key`. What happens?"
options:
  - "nginx refuses the configuration"
  - "nginx uses `$scheme$proxy_host$request_uri`"
  - text: "nginx warns, and every request shares one entry keyed on an empty string"
    correct: true
  - "Nothing is cached"
explain: "The twins have no default key; the warning is easy to miss, and the MD5 of an empty string names the one entry."
```

```quiz
id: fc-head
question: "Why put `$request_method` in a `fastcgi_cache_key`?"
options:
  - "FastCGI requires it"
  - text: "There is no fastcgi_cache_convert_head: a HEAD's answer, possibly without a body, would otherwise be served to GETs"
    correct: true
  - "To cache POST requests"
  - "To split entries by session"
explain: "The proxy module turns HEAD into GET for the back end; the FastCGI module passes HEAD on."
```

```quiz
id: fc-zone
question: "A configuration declares `proxy_cache_path ... keys_zone=shared:10m;` and a PHP location says `fastcgi_cache shared;`. Is that right?"
options:
  - "Yes: zones are shared by all modules"
  - text: "No: fastcgi_cache needs a zone declared with fastcgi_cache_path"
    correct: true
  - "Yes, if the keys are the same"
  - "Only with NGINX Plus"
explain: "Each family declares its own caches; they may share a disk, not a zone."
```

```quiz
id: fc-session
question: "PHP's `session_start()` with the default `session.cache_limiter` sends which headers that keep the answer out of nginx's cache?"
options:
  - text: "`Set-Cookie` with the session ID"
    correct: true
  - text: "`Cache-Control: no-store, no-cache, must-revalidate`"
    correct: true
  - text: "An `Expires` date in 1981"
    correct: true
  - "`Vary: *`"
explain: "Any one of the three is enough."
```

```quiz
id: fc-store
question: "What does `proxy_store on;` keep, and how is it removed?"
options:
  - "A cache entry with a key and a lifetime; the cache manager removes it"
  - text: "The body of a complete 200 answer as a plain file at the root or alias path; it stays until someone deletes it"
    correct: true
  - "The whole answer with its headers, until inactive passes"
  - "Nothing unless proxy_cache is on"
explain: "A store has no key, zone, lifetime or manager; served from disk, the file gets the type its name gives it."
```

```task
id: fc-php
title: "Cache PHP, safely"
goal: |
  The setup starts PHP-FPM and writes `/srv/php/now.php`, which answers `made <unique value> for <method> <URI>`.

  Write `/etc/nginx/conf.d/phpcache.conf` with a FastCGI cache in `/var/cache/nginx/phpcache` (levels `1:2`, keys zone `phpcache` of 10 MB) and a server for `shop.example.test` on port 80 with `root /srv/php`, whose `.php` location passes existing scripts to `unix:/run/php/php-fpm.sock` (with `fastcgi_params` and `SCRIPT_FILENAME`) and:

  - caches 200 answers for 5 minutes, under a key made of the scheme, the request method, the host and the request URI;
  - adds an `X-Cache` header with the cache status;
  - neither reads nor fills the cache for requests with a `PHPSESSID` cookie.

  Reload nginx.
hints:
  - "`fastcgi_cache_key \"$scheme$request_method$host$request_uri\";` and `fastcgi_cache_valid 200 5m;`."
  - "`fastcgi_cache_bypass $cookie_PHPSESSID;` and `fastcgi_no_cache $cookie_PHPSESSID;`."
setup: |
  sudo rm -f /etc/nginx/conf.d/php.conf
  sudo nginx -s reload
  nlab php > /dev/null
  tee /srv/php/now.php > /dev/null <<'EOF'
  <?php
  header('Content-Type: text/plain');
  echo 'made ', uniqid(), ' for ', $_SERVER['REQUEST_METHOD'], ' ', $_SERVER['REQUEST_URI'], "\n";
  EOF
checks:
  - name: "A second request gets the same answer, as a HIT"
    run: |
      u="http://shop.example.test/now.php?t=$(date +%s%N)"
      a=$(curl -sS -m 10 "$u"); b=$(curl -sS -m 10 "$u"); s=$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' "$u")
      if [ -n "$a" ] && [ "$a" = "$b" ]; then echo "same answer, $s"; else echo "first: [$a] second: [$b]"; fi
    expect: "same answer, HIT"
    within: 30
  - name: "Another query string gets its own answer"
    run: |
      t=$(date +%s%N)
      curl -sS -m 10 -o /dev/null "http://shop.example.test/now.php?t=$t&item=1"
      b=$(curl -sS -m 10 "http://shop.example.test/now.php?t=$t&item=2")
      case "$b" in *"item=2"*) echo "item=2 got its own answer" ;; *) echo "item=2 got: [$b]" ;; esac
    expect: "item=2 got its own answer"
  - name: "A GET after a HEAD gets a full answer made for GET"
    run: |
      u="http://shop.example.test/now.php?t=$(date +%s%N)"
      curl -sS -m 10 -I -o /dev/null "$u"; b=$(curl -sS -m 10 "$u")
      case "$b" in "made "*" for GET "*) echo "GET got a full answer" ;; *) echo "GET got: [$b]" ;; esac
    expect: "GET got a full answer"
  - name: "A PHP session skips the cache and stores nothing"
    run: |
      u="http://shop.example.test/now.php?t=$(date +%s%N)"
      a=$(curl -sS -m 10 -o /dev/null -b 'PHPSESSID=lab' -w '%header{x-cache}' "$u"); b=$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' "$u")
      echo "$a then $b"
    expect: "BYPASS then MISS"
solution: |
  sudo tee /etc/nginx/conf.d/phpcache.conf > /dev/null <<'EOF'
  fastcgi_cache_path /var/cache/nginx/phpcache levels=1:2 keys_zone=phpcache:10m;

  server {
      listen 80;
      server_name shop.example.test;
      root /srv/php;

      location ~ \.php$ {
          try_files $uri =404;
          include fastcgi_params;
          fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
          fastcgi_pass unix:/run/php/php-fpm.sock;

          fastcgi_cache phpcache;
          fastcgi_cache_key "$scheme$request_method$host$request_uri";
          fastcgi_cache_valid 200 5m;
          fastcgi_cache_bypass $cookie_PHPSESSID;
          fastcgi_no_cache $cookie_PHPSESSID;
          add_header X-Cache $upstream_cache_status;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: fc-mirror
title: "A mirror with proxy_store"
goal: |
  Write `/etc/nginx/conf.d/files.conf`: a server for `www.example.test` on port 80 with `root /var/cache/nginx/files` (the setup creates it, owned by `nginx`), where a request under `/bytes/` is served from that directory when the file exists, and is otherwise passed to app1 (`127.0.0.1:8081`) and saved there with `proxy_store`, the new files readable by everyone and writable only by their owner. Reload nginx.
hints:
  - "`location /bytes/ { try_files $uri @app; }` and a named `location @app`."
  - "In `@app`: `proxy_pass http://127.0.0.1:8081;`, `proxy_store on;` and `proxy_store_access user:rw group:r all:r;`."
setup: |
  nlab backends 1 > /dev/null
  sudo install -d -o nginx -g nginx /var/cache/nginx/files
checks:
  - name: "The first request reaches app1, the second is served from disk"
    run: |
      n=$(( $(date +%s%N) % 90000 + 10000 ))
      a=$(curl -sS -m 10 -o /dev/null -w '%header{x-app}' "http://www.example.test/bytes/$n"); b=$(curl -sS -m 10 -o /dev/null -w '%header{x-app}|%{size_download}' "http://www.example.test/bytes/$n")
      if [ "$a" = app1 ] && [ "$b" = "|$n" ]; then echo "first from app1, second from disk"; else echo "first X-App: [$a]; second X-App and size: [$b]"; fi
    expect: "first from app1, second from disk"
    within: 30
  - name: "Stored files are mode 644, owned by nginx"
    run: |
      sudo rm -f /var/cache/nginx/files/bytes/4321
      curl -sS -m 10 -o /dev/null http://www.example.test/bytes/4321
      sudo stat -c '%a %U %s' /var/cache/nginx/files/bytes/4321 2>&1
    expect: "644 nginx 4321"
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/files.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      root /var/cache/nginx/files;

      location /bytes/ {
          try_files $uri @app;
      }

      location @app {
          proxy_pass http://127.0.0.1:8081;
          proxy_store on;
          proxy_store_access user:rw group:r all:r;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
