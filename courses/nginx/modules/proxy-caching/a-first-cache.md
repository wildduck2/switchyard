---
id: a-first-cache
title: "A first cache"
summary: "Two directives make nginx a cache: proxy_cache_path declares where responses are kept on disk and names a shared memory zone for their keys, and proxy_cache turns it on where requests are proxied. Watch a response go from MISS to HIT while the back end's own counter stands still, open the file nginx wrote under /var/cache/nginx and find it again from the MD5 of its key, and size levels, keys_zone, inactive, max_size, min_free and use_temp_path for a real cache."
minutes: 40
objectives:
  - "Declare a cache with `proxy_cache_path` and use it with `proxy_cache`"
  - "Prove a HIT by counting the back end's requests, and show `$upstream_cache_status` in a response header and in the access log"
  - "Find the file of a cached response from the MD5 of its key and the `levels`, and read its parts"
  - "Size `keys_zone`, and tell `inactive` from a response's own lifetime and from `max_size` and `min_free`"
  - "Say what `use_temp_path` changes, and which `proxy_cache_path` parameters are NGINX Plus only"
sources:
  - title: "nginx: proxy_cache_path"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_path
  - title: "nginx: proxy_cache"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache
  - title: "nginx: proxy_temp_path"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_temp_path
  - title: "nginx: proxy_hide_header (the Date and Server a client gets)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_hide_header
  - title: "nginx: $upstream_cache_status"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#var_upstream_cache_status
  - title: "nginx source: src/http/ngx_http_file_cache.c (the file header, the KEY line, the keys zone)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_file_cache.c
  - title: "nginx: CHANGES (variables in proxy_cache 1.7.9, use_temp_path 1.7.10, min_free 1.19.1)"
    url: https://nginx.org/en/CHANGES
  - title: "NGINX documentation: content caching"
    url: https://docs.nginx.com/nginx/admin-guide/content-cache/content-caching/
  - title: "curl man page: -i, -D, -I and --write-out with %header{name}"
    url: https://curl.se/docs/manpage.html
---

## What a cache saves

A back end does work for every request it answers: it runs code, asks a database, renders a page. Many requests ask for the same thing: the home page, a product page, a JSON list that changes once a minute. A cache keeps the first answer and gives it to the next clients itself, and the back end never hears of them. The back end does less, the client waits less, and a back end that falls over for a moment can be covered for, as a later lesson shows.

nginx's cache keeps each response as a **file on disk**, and an index of them, the **keys**, in a **shared memory zone** that every worker reads. A worker that gets a request works out its key, looks it up in the zone, and either sends the file or passes the request to the back end and writes the answer into a new file. Two directives set it up:

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_cache_path path [levels=levels] [use_temp_path=on\|off] keys_zone=name:size [inactive=time] [max_size=size] [min_free=size] [manager_files=number] [manager_sleep=time] [manager_threshold=time] [loader_files=number] [loader_sleep=time] [loader_threshold=time];` | none | `http` |
| `proxy_cache zone \| off;` | `proxy_cache off;` | `http`, `server`, `location` |

[`proxy_cache_path`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_path) declares a cache: where its files go and the zone that holds its keys. It can only stand in `http`, and the files in `conf.d` are read inside `http`, so it goes at the top of a `conf.d` file, outside any `server`. [`proxy_cache`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache) "defines a shared memory zone used for caching": it names the zone to use where requests are proxied. Declaring a cache does nothing on its own; [[what-nginx-is]] declared one to meet the cache manager and loader processes it starts, and nothing was ever stored in it.

The cache sits on the buffered path of [[buffering-timeouts-and-errors]]: a response passed on with `proxy_buffering off` is never stored.

## The back end's counter

This module proves every HIT the same way: by asking the back end how many requests it has served. A response from the cache never reaches the back end, so its count does not move.

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081

$ curl -sS -m 10 -i 'http://127.0.0.1:8081/cache?max_age=60'
HTTP/1.1 200 OK
Server: labapp
Date: Mon, 16 Nov 2026 10:30:00 GMT
X-App: app1
Content-Type: application/json
Content-Length: 43
Cache-Control: max-age=60

{"app": "app1", "max_age": 60, "count": 1}

$ curl -sS -m 10 http://127.0.0.1:8081/count
{"app": "app1", "count": 1}
```
<!-- capture: the headers in this order, Content-Length 43, count 1 in both answers -->

- **`-i`** puts the response's status line and headers before its body. **`-sS`** keeps curl quiet except for errors, and **`-m 10`** gives up after ten seconds, as every curl in this course does.
- **`/cache?max_age=60`** answers with **`Cache-Control: max-age=60`**: the back end says this response may be kept for 60 seconds. The body says so too, and **`count`** is how many requests app1 has served since it started, this one included.
- **`/count`** answers with the same number, and does not count itself (nor `/health`). It is the counter the checks of this module read.
- **`Server: labapp`** and the **`Date`** are the back end's; the next sections show which of them a client of nginx gets.

## A cache in a few lines

```sh runnable
sudo tee /etc/nginx/conf.d/cache.conf > /dev/null <<'EOF'
proxy_cache_path /var/cache/nginx/lab levels=1:2 keys_zone=lab:10m
                 inactive=10m max_size=100m;

log_format cache '$upstream_cache_status $status "$request" urt=$upstream_response_time';

server {
    listen 80;
    server_name example.test;
    access_log /var/log/nginx/cache.log cache;

    location / {
        proxy_cache lab;
        add_header X-Cache $upstream_cache_status;
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

- **`proxy_cache_path /var/cache/nginx/lab`**: the directory for the cached files. The master process creates it at start or reload and gives it to the `nginx` user, as [[what-nginx-is]] showed; `/var/cache/nginx` is nginx's own directory in nginx.org's packages. A directive may run over several lines: it ends at its `;`.
- **`levels=1:2`**: put the files two directory levels down, named from the end of each file's name. The section on the file below takes it apart.
- **`keys_zone=lab:10m`**: a shared memory zone named `lab`, 10 MB, for the keys and what nginx knows about each cached item. This name is what `proxy_cache` refers to.
- **`inactive=10m`** and **`max_size=100m`**: when items are removed, and how much disk the cache may take. The section on sizing explains both.
- **`log_format cache`**: a log line with **`$upstream_cache_status`** first, "the status of accessing a response cache", then the status sent to the client, the request line, and **`$upstream_response_time`**, the time spent receiving the answer from the back end ([variables](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#var_upstream_cache_status)). It is defined at `http` level, so any server can use it.
- **`access_log /var/log/nginx/cache.log cache`**: this server logs there, in that format. The learner is in group `adm`, so the log is readable without `sudo`.
- **`proxy_cache lab;`**: requests in this location use the zone `lab`, and so the cache in `/var/cache/nginx/lab`.
- **`add_header X-Cache $upstream_cache_status;`**: the same status in a response header, for us to read. `X-Cache` is not a standard header, only a common name for this job.
- **`proxy_pass http://127.0.0.1:8081;`**: app1, as in [[reverse-proxy-basics]].

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ -n "$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' http://example.test/health 2>/dev/null)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '/health %{http_code} %header{x-cache}\n' http://example.test/health
/health 200 MISS
```
<!-- capture: /health 200 MISS -->

A reload returns at once and the new workers take over a moment later, so the loop asks for `/health` every quarter second, ten seconds at most, until an answer carries an `X-Cache` header: until then, `example.test` falls through to the stock server in `default.conf`, which adds none.

- **`-o /dev/null`** throws the body away, and **`-w`** prints what follows it once the transfer is done: **`%{http_code}`** is the status, and **`%header{x-cache}`** the value of the response's `X-Cache` header, or nothing when there is none (curl 7.84.0 and later; the node's curl is newer). The rest of the module reads cache statuses this way.
- **`MISS`**: `/health` was not in the cache, so nginx asked app1. It will say `MISS` every time: app1 sends no `Cache-Control` with it, and nothing else in this configuration says how long to keep it, so nginx never stores it. The rules are this module's third lesson. app1 does not count `/health`, which makes it a good probe.

## MISS, then HIT

Three requests for the same URL, then the back end's counter, then the log:

```console runnable
$ for i in 1 2 3; do curl -sS -m 10 -i 'http://example.test/cache?max_age=60' | tr -d '\r' | grep -i -e '^x-cache' -e '^{'; done
X-Cache: MISS
{"app": "app1", "max_age": 60, "count": 2}
X-Cache: HIT
{"app": "app1", "max_age": 60, "count": 2}
X-Cache: HIT
{"app": "app1", "max_age": 60, "count": 2}

$ curl -sS -m 10 http://127.0.0.1:8081/count
{"app": "app1", "count": 2}

$ tail -n 3 /var/log/nginx/cache.log
MISS 200 "GET /cache?max_age=60 HTTP/1.1" urt=0.002
HIT 200 "GET /cache?max_age=60 HTTP/1.1" urt=-
HIT 200 "GET /cache?max_age=60 HTTP/1.1" urt=-
```
<!-- capture: MISS then HIT HIT; count 2 in all three bodies and in /count; urt a few ms for the MISS and - for the HITs -->

- **`tr -d '\r'`** removes the carriage returns HTTP ends its header lines with, and **`grep -i -e '^x-cache' -e '^{'`** keeps the `X-Cache` header and the JSON body.
- **`MISS`**, and **`count` 2**: the first request was not in the cache. nginx passed it to app1, which counted it, and stored the answer, since app1 said it could be kept 60 seconds.
- **`HIT`** twice, and the **same body**, `count` still 2: both came from the file. The body is the one app1 wrote for the first request, word for word.
- **`/count` says 2**: the direct request of the last section, and the MISS. app1 never heard of the two HITs. This is the proof: a header can be wrong or forged, the back end's own count cannot.
- **`urt=-`**: on a HIT no back end was asked, so `$upstream_response_time` is empty, and an empty variable is logged as `-`.

## What a client gets from the cache

```console runnable
$ curl -sS -m 10 -o /dev/null -D - 'http://example.test/cache?max_age=60'
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 10:30:07 GMT
Content-Type: application/json
Content-Length: 43
Connection: keep-alive
X-App: app1
Cache-Control: max-age=60
X-Cache: HIT
```
<!-- capture: the header lines and their order; the Date is the time of this request, not of the MISS -->

**`-D -`** writes the response headers to standard output, `-`, while `-o /dev/null` drops the body.

- **`X-App: app1`** and **`Cache-Control: max-age=60`** are the back end's own headers, stored with the body. A HIT sends them again exactly as app1 wrote them.
- **`Server: nginx/1.31.8`** and the **`Date`** are nginx's: "By default, nginx does not pass the header fields Date, Server, X-Pad, and X-Accel-... from the response of a proxied server to a client" ([`proxy_hide_header`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_hide_header)), so the `Date` is the time of this request, not of the moment app1 made the answer.
- **`X-Cache: HIT`** is the `add_header` line, added after the back end's headers.

The client cannot tell how old the copy is: nginx sends no `Age` header, and the `max-age=60` it passes on is the full 60 seconds again. This module's third lesson comes back to what that does to a browser's or a CDN's own cache.

## The file on disk

The cache is a directory of files. One response has been stored so far, `/health` never:

```console runnable
$ sudo find /var/cache/nginx/lab -type f
/var/cache/nginx/lab/5/3b/9b2f0c64d1a8e3b57c90f2d6a4e1c3b5
```
<!-- capture: one file; the real name is the MD5 below, its first directory the hash's last character and its second the two before; the hex here is a placeholder -->

**`sudo`**: the directory is `drwx------` and the `nginx` user's, so the learner cannot list it. **`find DIR -type f`** prints every regular file under it.

The file's name is not random: "The file name in a cache is a result of applying the MD5 function to the cache key." The **key** names a response; the next lesson is about it. By default it is the URL nginx asked the back end for, `http://127.0.0.1:8081/cache?max_age=60` here:

```console runnable
$ h=$(printf '%s' 'http://127.0.0.1:8081/cache?max_age=60' | md5sum | cut -c1-32); echo "$h"; echo "/var/cache/nginx/lab/$(echo "$h" | cut -c32)/$(echo "$h" | cut -c30-31)/$h"
9b2f0c64d1a8e3b57c90f2d6a4e1c3b5
/var/cache/nginx/lab/5/3b/9b2f0c64d1a8e3b57c90f2d6a4e1c3b5
```
<!-- capture: the same hash as the file name above, and the computed path equals the path find printed -->

- **`printf '%s' KEY | md5sum`**: the MD5 of the key, with no newline after it (`echo` would add one and change the hash). **`cut -c1-32`** keeps the 32 hex digits and drops the `  -` that `md5sum` prints after them.
- **`cut -c32`** and **`cut -c30-31`**: the hash's last character, then the two before it. That is what `levels=1:2` means: "hierarchy levels of a cache: from 1 to 3, each level accepts values 1 or 2", taken from the end of the name. The docs' own example: with `levels=1:2`, the key whose MD5 is `b7f54b2df7773722d382f4809d65029c` is stored as `/data/nginx/cache/c/29/b7f54b2df7773722d382f4809d65029c`.

The levels keep directories small. Without them every item would be a file in one directory, and a cache of a million items would be one directory of a million names. With `1:2` there are 16 first-level directories with 256 below each, 4,096 in all, and a million items make about 250 files in each.

Now the file itself:

```console runnable
$ f=$(sudo find /var/cache/nginx/lab -type f); sudo ls -l "$f"; sudo cat "$f" | tr -d '\r' | grep -a -A 9 '^KEY: '
-rw------- 1 nginx nginx 626 Nov 16 10:30 /var/cache/nginx/lab/5/3b/9b2f0c64d1a8e3b57c90f2d6a4e1c3b5
KEY: http://127.0.0.1:8081/cache?max_age=60
HTTP/1.1 200 OK
Server: labapp
Date: Mon, 16 Nov 2026 10:30:01 GMT
X-App: app1
Content-Type: application/json
Content-Length: 43
Cache-Control: max-age=60

{"app": "app1", "max_age": 60, "count": 2}
```
<!-- capture: mode 600, owner nginx; the size (placeholder here); the KEY line and the back end's raw response after it -->

- **`-rw------- nginx nginx`**: only nginx's processes can read the file. Each worker writes files as `nginx`.
- **`grep -a -A 9 '^KEY: '`**: `-a` reads the binary file as text, and `-A 9` prints the nine lines after the match.

A cache file has three parts:

| Part | What it holds |
| --- | --- |
| A binary header | A version number, the time the response stops being fresh, how long it may be served stale while updating or on error, its `Last-Modified` time and `ETag`, the `Date`, a CRC32 of the key, where the HTTP header and the body start, and the `Vary` data (all from `ngx_http_file_cache_header_t` in [ngx_http_file_cache.c](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_file_cache.c)) |
| **`KEY: ...`** | A newline, `KEY: `, the key in full, and a newline. nginx checks it against the request's key, so a hash collision cannot serve the wrong file |
| The response | Exactly what app1 sent: status line, headers (here app1's own `Server` and `Date`, which a client never sees) and body |

The version number is why the docs warn that "in versions 1.7.3, 1.7.7, and 1.11.10 cache header format has been changed. Previously cached responses will be considered invalid after upgrading to a newer nginx version": a cache written by an older nginx is simply refilled.

## Seven statuses

`$upstream_cache_status` "can be either MISS, BYPASS, EXPIRED, STALE, UPDATING, REVALIDATED, or HIT":

| Status | What happened | Where this module shows it |
| --- | --- | --- |
| `MISS` | Not in the cache (or not yet asked for often enough); the back end answered | Here |
| `HIT` | A fresh copy came from the cache | Here |
| `EXPIRED` | A copy was there but too old; the back end answered and the copy was replaced | The third lesson |
| `BYPASS` | A condition said not to read the cache; the back end answered | The fourth lesson |
| `STALE` | An expired copy was sent, because the back end failed or a background update started | The fifth lesson |
| `UPDATING` | An expired copy was sent while another request was fetching a new one | The fifth lesson |
| `REVALIDATED` | An expired copy was confirmed unchanged by the back end and sent | The fifth lesson |

When the cache is not consulted at all (`proxy_cache off`, or a method nginx does not cache, such as POST), the variable is empty: the log shows `-` and `add_header` adds no header.

The log is also a counter. Open-source nginx has no statistics page for its cache, so the hit ratio comes from lines like these:

```console runnable
$ awk '{ print $1 }' /var/log/nginx/cache.log | sort | uniq -c
      3 HIT
      3 MISS
```
<!-- capture: 3 HIT; 3 MISS (two for /health, one for /cache), more if the readiness loop reached the new server more than once -->

`awk '{ print $1 }'` prints each line's first field, the status; `sort | uniq -c` counts each one.

## Sizing a cache

**`keys_zone=name:size`**: "all active keys and information about data are stored in a shared memory zone", and "one megabyte zone can store about 8 thousand keys". The `lab` zone's 10 MB holds about 80,000 items, whatever their size on disk. A zone holds keys, not bodies, so size it by the number of items you expect: a site with 500,000 cacheable URLs needs about 64 MB. When the zone is full, nginx removes the least recently used items to make room, and logs `could not allocate node` at `alert` only if even that fails.

**`inactive=time`**: "Cached data that are not accessed during the time specified by the inactive parameter get removed from the cache regardless of their freshness. By default, inactive is set to 10 minutes." Two clocks run for every item:

- its **lifetime**, from the response (`max-age=60` here) or the configuration: how long it is fresh and served as a HIT;
- its **inactivity**: how long since anyone asked for it.

A response that may be kept for a day but is asked for once an hour is removed after 10 minutes each time, so it is a MISS every hour: raise `inactive` to keep such items. The other way round, a copy that expired stays on disk until `inactive` passes, and that is what lets nginx serve it stale or revalidate it, in the fifth lesson.

**`max_size=size`** and **`min_free=size`** (1.19.1): "The special cache manager process monitors the maximum cache size set by the max_size parameter, and the minimum amount of free space set by the min_free parameter on the file system with cache. When the size is exceeded or there is not enough free space, it removes the least recently used data." Without `max_size` the cache grows until `inactive` removes items, or the disk is full. The manager works in short rounds set by `manager_files`, `manager_threshold` and `manager_sleep` (1.11.5), and the cache loader that reads an existing cache back after a start has its `loader_` parameters: [[what-nginx-is]] met both processes, and [[caching-in-depth]] tunes them.

**`use_temp_path=on|off`** (1.7.10): "A cached response is first written to a temporary file, and then the file is renamed." With `on`, the default, the temporary file goes in the directory of [`proxy_temp_path`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_temp_path), `/var/cache/nginx/proxy_temp` in nginx.org's packages, the same place [[buffering-timeouts-and-errors]] saw large responses spill to. On the same file system as the cache, the rename is cheap. If the cache has a disk of its own, the rename becomes a copy: "a file is copied across two file systems instead of the cheap renaming operation". With `off`, "temporary files will be put directly in the cache directory", which is the safe choice whenever the cache may live on another disk.

The cache also outlives nginx's processes. A reload keeps the zone and the files; after a restart, the files are still on disk and the cache loader reads them back into the zone a minute after the start.

### NGINX Plus only

- **`purger=on|off`**, **`purger_files`**, **`purger_threshold`** and **`purger_sleep`** (1.7.12): a "cache purger" process that deletes the entries matching a wildcard key given to `proxy_cache_purge`, which is Plus only too. In open source, a request can replace one entry with a fresh answer (`proxy_cache_bypass`, the fourth lesson), and [[caching-in-depth]] deletes entries by key.
- **Extended cache information** in the zone, which Plus's API reports: "one megabyte zone can store about 4 thousand keys" there. Open source counts statuses from the access log, as above.

## proxy_cache in more places

- **One zone, many places**: "The same zone can be used in several places", in several locations or servers; they share one set of keys and files.
- **`proxy_cache off;`** "disables caching inherited from the previous configuration level": `proxy_cache lab;` in `server` and `proxy_cache off;` in a location that must never be cached.
- **Variables** (1.7.9): "Parameter value can contain variables", so `proxy_cache $zone;` with a `map` can pick a different cache per request, for example one on a fast disk for small files and one on a big disk for downloads.

```console runnable
$ sudo rm /etc/nginx/conf.d/cache.conf; sudo nginx -s reload
```

The files in `/var/cache/nginx/lab` stay on disk; nothing uses them now, and the lab's reset empties the cache.

```mistakes
- **Putting `proxy_cache_path` inside a `server`.** It is valid only in `http`; in `conf.d`, write it at the top of the file, outside any block.
- **Trusting `X-Cache` alone.** It is a header nginx adds; the back end's own counter or log is the proof a request never reached it.
- **Sizing `keys_zone` by disk size.** The zone holds keys, about 8,000 per megabyte; size it by the number of items.
- **Leaving `inactive` at 10 minutes for items that live a day.** Items nobody asks for in 10 minutes are removed, fresh or not.
- **No `max_size`.** The cache then grows until items go inactive or the disk is full.
- **A cache on another disk with `use_temp_path` on.** Every stored response is copied from the temporary directory; set `use_temp_path=off`.
- **Reading cache files without `sudo`.** They belong to `nginx`, mode 600.
```

## Practice

```quiz
id: fc-proof
question: "How does this lesson prove that a response came from nginx's cache?"
options:
  - "The response has an X-Cache: HIT header"
  - text: "The back end's own request counter did not move"
    correct: true
  - "The response came faster"
  - "The Date header is older"
explain: "A header can be added or forged; a request that never reached the back end cannot be counted by it."
```

```quiz
id: fc-zone
question: "About how many items can `keys_zone=pages:25m` keep track of in open-source nginx?"
options:
  - "25,000"
  - text: "200,000"
    correct: true
  - "25 MB of responses"
  - "2 million"
explain: "One megabyte holds about 8,000 keys; the bodies are on disk and do not count."
```

```quiz
id: fc-path
question: "With `proxy_cache_path /data/nginx/cache levels=1:2 keys_zone=one:10m;`, a key's MD5 is `b7f54b2df7773722d382f4809d65029c`. Where is the file?"
options:
  - text: "/data/nginx/cache/c/29/b7f54b2df7773722d382f4809d65029c"
    correct: true
  - "/data/nginx/cache/b/7f/b7f54b2df7773722d382f4809d65029c"
  - "/data/nginx/cache/29/c/b7f54b2df7773722d382f4809d65029c"
  - "/data/nginx/cache/one/b7f54b2df7773722d382f4809d65029c"
explain: "The levels are taken from the end of the hash: one character, then the two before it."
```

```quiz
id: fc-inactive
question: "With `inactive=10m`, a response arrives with `Cache-Control: max-age=3600` at 09:00 and nobody asks for it again. When is it removed?"
options:
  - "At 10:00, when it expires"
  - text: "At about 09:10, after ten minutes without a request"
    correct: true
  - "Never, until max_size is reached"
  - "At the next reload"
explain: "inactive removes items nobody asked for, regardless of their freshness."
```

```quiz
id: fc-temp
question: "What does `use_temp_path=off` change?"
options:
  - "Responses are no longer written to disk"
  - text: "A response being stored is written straight into the cache directory instead of proxy_temp_path, so no copy between file systems is needed"
    correct: true
  - "Temporary files are kept in memory"
  - "Large responses are not cached"
explain: "With on, the default, a cached response is written to proxy_temp_path first and then renamed into the cache."
```

```task
id: fc-shop
title: "A cache for the shop"
goal: |
  Write `/etc/nginx/conf.d/shop.conf` with:

  - a cache in `/var/cache/nginx/shop` with two directory levels, `1:2`; a keys zone named `shop` of 5 MB; items removed after 30 minutes without a request; at most 50 MB on disk; and temporary files written straight into the cache directory;
  - a server for `shop.example.test` on port 80 that passes every request to app1 (`127.0.0.1:8081`) through that cache and adds a response header `X-Cache` with the cache status.

  Reload nginx.
hints:
  - "At the top of the file, outside the server: `proxy_cache_path /var/cache/nginx/shop levels=1:2 keys_zone=shop:5m inactive=30m max_size=50m use_temp_path=off;`"
  - "In the server's `location /`: `proxy_cache shop;`, `add_header X-Cache $upstream_cache_status;` and `proxy_pass http://127.0.0.1:8081;`."
setup: |
  nlab backends 1
checks:
  - name: "Five requests for a new URL reach app1 once"
    run: |
      c() { curl -sS -m 10 http://127.0.0.1:8081/count | jq -r .count; }
      u="http://shop.example.test/cache?max_age=300&t=$(date +%s%N)"
      a=$(c); for i in 1 2 3 4 5; do curl -sS -m 10 -o /dev/null "$u"; done; b=$(c)
      echo "app1 served $((b - a)) of 5"
    expect: "app1 served 1 of 5"
    within: 30
  - name: "The second request for a URL says HIT"
    run: |
      u="http://shop.example.test/cache?max_age=300&t=$(date +%s%N)"
      curl -sS -m 10 -o /dev/null "$u"; curl -sS -m 10 -o /dev/null -w '%header{x-cache}' "$u"
    expect: HIT
  - name: "The cache has the parameters asked for"
    run: |
      sudo nginx -T 2>/dev/null | tr '\n\t' '  ' | grep -o 'proxy_cache_path  */var/cache/nginx/shop[^;]*' | tr ' ' '\n' | grep -x -e 'levels=1:2' -e 'keys_zone=shop:5m' -e 'inactive=30m' -e 'max_size=50m' -e 'use_temp_path=off' | sort
    expect: |
      inactive=30m
      keys_zone=shop:5m
      levels=1:2
      max_size=50m
      use_temp_path=off
  - name: "Its files sit two directory levels down"
    run: |
      n=$(sudo find /var/cache/nginx/shop -mindepth 3 -maxdepth 3 -type f | wc -l); [ "$n" -gt 0 ] && echo "files at depth 3" || { echo "no files two levels down; found:"; sudo find /var/cache/nginx/shop -type f; }
    expect: files at depth 3
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/shop levels=1:2 keys_zone=shop:5m
                   inactive=30m max_size=50m use_temp_path=off;

  server {
      listen 80;
      server_name shop.example.test;

      location / {
          proxy_cache shop;
          add_header X-Cache $upstream_cache_status;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: fc-find
title: "Find a response on disk"
goal: |
  The setup writes `/etc/nginx/conf.d/find.conf`, a cache in `/var/cache/nginx/find` with `levels=2:2` and the default key, in front of app1 for `www.example.test`, and asks it for `http://www.example.test/cache?max_age=3600&item=42`. Work out the full path of the file that holds this response from the MD5 of its key and the levels, and write it, on one line, to `/home/learner/lab/cachefile.txt`. Then look at the file with `sudo` to check it.
hints:
  - "The default key is the URL nginx asked the back end for: `http://127.0.0.1:8081/cache?max_age=3600&item=42`."
  - "`printf '%s' 'KEY' | md5sum` gives the hash. With `levels=2:2` the first directory is the hash's last two characters and the second the two before them."
setup: |
  mkdir -p /home/learner/lab
  nlab backends 1 > /dev/null
  sudo tee /etc/nginx/conf.d/find.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/find levels=2:2 keys_zone=find:1m;

  server {
      listen 80;
      server_name www.example.test;

      location / {
          proxy_cache find;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t -q && sudo nginx -s reload
  i=0; until { curl -sS -m 10 -o /dev/null 'http://www.example.test/cache?max_age=3600&item=42' 2>/dev/null; sudo find /var/cache/nginx/find -type f 2>/dev/null | grep -q .; } || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
checks:
  - name: "cachefile.txt names the file whose KEY line is that URL's key"
    run: |
      p=$(head -n 1 /home/learner/lab/cachefile.txt 2>&1); sudo grep -a -x -F 'KEY: http://127.0.0.1:8081/cache?max_age=3600&item=42' "$p" 2>&1 || echo "no such KEY line in: $p"
    expect: "KEY: http://127.0.0.1:8081/cache?max_age=3600&item=42"
  - name: "The path follows levels=2:2"
    run: |
      head -n 1 /home/learner/lab/cachefile.txt | grep -E -x '/var/cache/nginx/find/[0-9a-f]{2}/[0-9a-f]{2}/[0-9a-f]{32}' || echo "not a /var/cache/nginx/find/XX/XX/HASH path"
    match: '/var/cache/nginx/find/[0-9a-f]{2}/[0-9a-f]{2}/[0-9a-f]{32}'
solution: |
  h=$(printf '%s' 'http://127.0.0.1:8081/cache?max_age=3600&item=42' | md5sum | cut -c1-32)
  echo "/var/cache/nginx/find/$(echo "$h" | cut -c31-32)/$(echo "$h" | cut -c29-30)/$h" > ~/lab/cachefile.txt
  sudo ls -l "$(cat ~/lab/cachefile.txt)"
```
