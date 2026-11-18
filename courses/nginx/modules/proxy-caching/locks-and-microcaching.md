---
id: locks-and-microcaching
title: "Cache locks and microcaching"
summary: "When many clients ask at once for something not yet cached, every one of them reaches the back end. proxy_cache_lock lets one request fill the entry while the others wait for it, with proxy_cache_lock_timeout and proxy_cache_lock_age as its limits. Put the lock together with a one-second lifetime, stale copies while updating and a background update, and a dynamic page that cannot be cached for long is still served from the cache: microcaching. Measure it with hey and the back end's counter, then see how Apache httpd, HAProxy, Caddy, Traefik, Envoy, Varnish and the CDNs cache."
minutes: 40
objectives:
  - "Show a cache stampede on a new entry, and stop it with `proxy_cache_lock`"
  - "Say what `proxy_cache_lock_timeout` and `proxy_cache_lock_age` change, and what happens to a request that waits too long"
  - "Build a microcache from `proxy_cache_valid`, the lock, `proxy_cache_use_stale updating` and `proxy_cache_background_update`, and measure it"
  - "Compare nginx's cache with Apache httpd's mod_cache, HAProxy's cache, Caddy's cache-handler, Traefik, Envoy's cache filter, Varnish and the CDNs"
sources:
  - title: "nginx: proxy_cache_lock"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_lock
  - title: "nginx: proxy_cache_lock_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_lock_timeout
  - title: "nginx: proxy_cache_lock_age"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_lock_age
  - title: "nginx source: src/http/ngx_http_file_cache.c (the lock and its 500 ms wait)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_file_cache.c
  - title: "NGINX blog: The Benefits of Microcaching with NGINX (vendor benchmark)"
    url: https://blog.nginx.org/blog/benefits-of-microcaching-nginx
  - title: "NGINX documentation: content caching"
    url: https://docs.nginx.com/nginx/admin-guide/content-cache/content-caching/
  - title: "Apache httpd: mod_cache"
    url: https://httpd.apache.org/docs/2.4/mod/mod_cache.html
  - title: "Apache httpd: mod_cache_disk"
    url: https://httpd.apache.org/docs/2.4/mod/mod_cache_disk.html
  - title: "HAProxy 3.2 configuration manual (section 6, Cache)"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "HAProxy: caching tutorial"
    url: https://www.haproxy.com/documentation/haproxy-configuration-tutorials/performance/caching/
  - title: "Caddy: cache-handler"
    url: https://github.com/caddyserver/cache-handler
  - title: "Traefik: HTTP middlewares overview"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/overview/
  - title: "Traefik Hub: HTTP Cache middleware"
    url: https://doc.traefik.io/traefik-hub/api-gateway/reference/routing/http/middlewares/ref-httpcache
  - title: "Envoy: HTTP cache filter"
    url: https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/cache_filter
  - title: "Envoy: extensions metadata (the cache filter's status)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/source/extensions/extensions_metadata.yaml
  - title: "Envoy: extension policy (what wip means)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/EXTENSION_POLICY.md
  - title: "Vinyl Cache: grace mode"
    url: https://vinyl-cache.org/docs/trunk/users-guide/vcl-grace.html
  - title: "Vinyl Cache: on Vinyl Cache and Varnish Cache"
    url: https://vinyl-cache.org/organization/on_vinyl_cache_and_varnish_cache.html
  - title: "Cloudflare: default cache behavior"
    url: https://developers.cloudflare.com/cache/concepts/default-cache-behavior/
  - title: "Cloudflare: cache responses (cf-cache-status)"
    url: https://developers.cloudflare.com/cache/concepts/cache-responses/
  - title: "Amazon CloudFront: managing how long content stays in the cache"
    url: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/Expiration.html
---

## A stampede on an empty entry

The fifth lesson's `updating` stops a crowd from refilling an **expired** copy: one request fetches, the others get the old copy. A **new** entry has no old copy to give. A page that has just been published, a cache that has just been emptied, a URL that has just become popular: every request that arrives before the first answer is stored is a MISS and goes to the back end. A slow page asked for a hundred times in its first second becomes a hundred slow requests at once, which is called a **cache stampede** or **thundering herd**.

[`proxy_cache_lock`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_lock) (1.1.12):

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_cache_lock on \| off;` | `proxy_cache_lock off;` | `http`, `server`, `location` |

"When enabled, only one request at a time will be allowed to populate a new cache element identified according to the proxy_cache_key directive by passing a request to a proxied server. Other requests of the same cache element will either wait for a response to appear in the cache or the cache lock for this element to be released, up to the time set by the proxy_cache_lock_timeout directive."

## The lab

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/micro.conf > /dev/null <<'EOF'
proxy_cache_path /var/cache/nginx/micro levels=1:2 keys_zone=micro:10m;

server {
    listen 80;
    server_name example.test;

    proxy_cache micro;
    proxy_cache_key $scheme://$host$request_uri;
    proxy_cache_valid 200 10m;
    add_header X-Cache $upstream_cache_status always;

    location /herd/ {
        proxy_pass http://127.0.0.1:8081/;
    }

    location /locked/ {
        proxy_cache_lock on;
        proxy_pass http://127.0.0.1:8081/;
    }

    location /impatient/ {
        proxy_cache_lock on;
        proxy_cache_lock_timeout 1s;
        proxy_pass http://127.0.0.1:8081/;
    }

    location /direct/ {
        proxy_cache off;
        proxy_pass http://127.0.0.1:8081/;
    }

    location /micro/ {
        proxy_cache_valid 200 1s;
        proxy_cache_lock on;
        proxy_cache_use_stale updating;
        proxy_cache_background_update on;
        proxy_cache_bypass $cookie_session;
        proxy_no_cache $cookie_session;
        proxy_pass http://127.0.0.1:8081/;
    }
}
EOF
```

- **`proxy_cache_valid 200 10m;`** at server level keeps labapp's `/slow` answers, which carry no caching headers. `/micro/` replaces it with its own line.
- **`/herd/`**: a plain cache. **`/locked/`**: the same, with the lock. **`/impatient/`**: the lock, with a short wait.
- **`/direct/`**: **`proxy_cache off;`** turns off the cache inherited from the server, for a comparison without one.
- **`/micro/`**: the microcache of the last section.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ -n "$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' http://example.test/herd/health 2>/dev/null)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo ready
ready
```

The readiness probe uses `/herd/health`, since this server has no `location /`.

## Twenty at once

Twenty requests at the same moment for a page that takes two seconds, first without the lock:

```console runnable
$ a=$(curl -sS -m 10 http://127.0.0.1:8081/count | jq .count); seq 20 | xargs -P 20 -I{} curl -sS -m 10 -o /dev/null -w '%header{x-cache}\n' 'http://example.test/herd/slow?s=2' | sort | uniq -c; b=$(curl -sS -m 10 http://127.0.0.1:8081/count | jq .count); echo "app1 served $((b - a)) of 20"
     20 MISS
app1 served 20 of 20
```
<!-- capture: 20 MISS, 20 of 20 -->

- **`seq 20 | xargs -P 20 -I{} curl ...`**: `seq 20` prints 20 lines, and `xargs` runs one curl per line, up to 20 at a time (`-P 20`). The command has no `{}`, so each line only starts one more request.
- **`sort | uniq -c`**: how many requests got each status.
- **`20 MISS`**, **20 of 20**: every request found the entry missing, and every one went to app1.

The same with the lock:

```console runnable
$ a=$(curl -sS -m 10 http://127.0.0.1:8081/count | jq .count); seq 20 | xargs -P 20 -I{} curl -sS -m 10 -o /dev/null -w '%header{x-cache}\n' 'http://example.test/locked/slow?s=2' | sort | uniq -c; b=$(curl -sS -m 10 http://127.0.0.1:8081/count | jq .count); echo "app1 served $((b - a)) of 20"
     19 HIT
      1 MISS
app1 served 1 of 20
```
<!-- capture: 19 HIT, 1 MISS, 1 of 20 -->

- **`1 MISS`**: the first request took the lock and went to app1.
- **`19 HIT`**: the others waited. In nginx's source, a waiting request looks again every 500 milliseconds; once the answer was stored, it found it and was served from the cache.
- **1 of 20**: app1 did the slow work once.

The waits are short and cheap: a waiting request holds no back-end connection and no worker, only a timer.

## How long to wait

[`proxy_cache_lock_timeout`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_lock_timeout) (1.1.12) and [`proxy_cache_lock_age`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_lock_age) (1.7.8):

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_cache_lock_timeout time;` | `proxy_cache_lock_timeout 5s;` | `http`, `server`, `location` |
| `proxy_cache_lock_age time;` | `proxy_cache_lock_age 5s;` | `http`, `server`, `location` |

- **`proxy_cache_lock_timeout`** is how long a **waiting** request waits. "When the time expires, the request will be passed to the proxied server, however, the response will not be cached. Before 1.7.8, the response could be cached."
- **`proxy_cache_lock_age`** is how long the **filling** request may take. "If the last request passed to the proxied server for populating a new cache element has not completed for the specified time, one more request may be passed to the proxied server." A back end that hangs on the first request does not block the entry forever: after 5 seconds one more request is let through to try.

`/impatient/` waits one second, for a page that takes three:

```console runnable
$ a=$(curl -sS -m 10 http://127.0.0.1:8081/count | jq .count); seq 20 | xargs -P 20 -I{} curl -sS -m 10 -o /dev/null -w '%header{x-cache}\n' 'http://example.test/impatient/slow?s=3' | sort | uniq -c; b=$(curl -sS -m 10 http://127.0.0.1:8081/count | jq .count); echo "app1 served $((b - a)) of 20"; curl -sS -m 10 -o /dev/null -w '%header{x-cache}\n' 'http://example.test/impatient/slow?s=3'
     20 MISS
app1 served 20 of 20
HIT
```
<!-- capture: 20 MISS, 20 of 20, then HIT -->

- **`20 MISS`**, **20 of 20**: the nineteen waiters gave up after a second and went to app1 themselves, and their answers were not stored. nginx logs `cache lock timeout` for each, at `info`, below the `notice` level of the lab's error log.
- **`HIT`** afterwards: the first request's answer, stored after three seconds.

The lock only helps while its timeout is longer than the back end takes. For a page that takes 8 seconds, the defaults let the waiters go after 5 and the stampede happens anyway, late. Set `proxy_cache_lock_timeout` above the slowest normal answer, and keep `proxy_cache_lock_age` near it, so that one stuck request does not hold the others for long.

## Microcaching

Many pages cannot be cached for minutes: a front page with the latest news, a product page with stock levels, an API list that changes every few seconds. Cached for **one second**, they are at most a second old, and a back end that gets ten thousand requests a second for one page answers one of them each second. This is called **microcaching**. NGINX's blog post ["The Benefits of Microcaching with NGINX"](https://blog.nginx.org/blog/benefits-of-microcaching-nginx) builds it in steps on a WordPress site; the `/micro/` location has every step:

| Line | What it adds |
| --- | --- |
| `proxy_cache_valid 200 1s;` | Keep each answer one second |
| `proxy_cache_lock on;` | One request fills a new entry; the others wait for it |
| `proxy_cache_use_stale updating;` | While one request refreshes an expired entry, the others get the old copy |
| `proxy_cache_background_update on;` | Even that one request gets the old copy; the refresh runs in a subrequest |
| `proxy_cache_bypass $cookie_session;` and `proxy_no_cache $cookie_session;` | Logged-in visitors get their own pages and leave no trace in the cache |

With all of them, after the first answer no client waits for the back end again, and the back end sees about one request per URL per second.

Measured with **hey**, a load generator: **`-z 5s`** sends requests for five seconds, **`-c 20`** from 20 workers at once. The summary it prints has the rate, `Requests/sec`, and how many answers of each status came back. Through `/direct/`, uncached, then through `/micro/`, each with app1's count:

```console runnable
$ a=$(curl -sS -m 10 http://127.0.0.1:8081/count | jq .count); hey -z 5s -c 20 'http://example.test/direct/slow?s=0.1' | grep -E 'Requests/sec|\[[0-9]+\]'; b=$(curl -sS -m 10 http://127.0.0.1:8081/count | jq .count); echo "app1 served $((b - a))"
  Requests/sec:	190.3375
  [200]	960 responses
app1 served 960

$ a=$(curl -sS -m 10 http://127.0.0.1:8081/count | jq .count); hey -z 5s -c 20 'http://example.test/micro/slow?s=0.1' | grep -E 'Requests/sec|\[[0-9]+\]'; b=$(curl -sS -m 10 http://127.0.0.1:8081/count | jq .count); echo "app1 served $((b - a))"
  Requests/sec:	4210.5523
  [200]	21060 responses
app1 served 5
```
<!-- capture: the rates and response counts vary with the machine; direct: app1 served as many as hey's 200 responses; micro: many more responses and app1 served about one per second (4 to 7) -->

- **`grep -E 'Requests/sec|\[[0-9]+\]'`** keeps the rate and the status lines, such as `[200] 960 responses`.
- **`/direct/`**: every request reached app1, which takes 0.1 s each; 20 at a time is at most 200 a second, and app1 served exactly as many as hey received.
- **`/micro/`**: many times the rate, and app1 served about one request per second of the test. The numbers depend on the machine; the ratio is the point.

The blog's own figures are a vendor benchmark, measured with `ab` against WordPress on its authors' hardware: 5.53 requests a second for the application alone, 5.63 through nginx without a cache, 600.73 with a basic one-second cache, and 2185.03 with the lock and `updating` added.

A logged-in visitor skips it all:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%header{x-cache}\n' -b 'session=alice' 'http://example.test/micro/slow?s=0.1'
BYPASS
```

The caveat is the one of the fourth lesson, sharper at this scale: a one-second cache serves one visitor's answer to everyone who asks in that second. Anything personal must skip it, by cookie, by `Authorization`, or by the back end's `Cache-Control: private`.

```console runnable
$ sudo rm /etc/nginx/conf.d/micro.conf; sudo nginx -s reload
```

```mistakes
- **A cache without `proxy_cache_lock` in front of slow pages.** Each new or purged entry sends a burst of identical requests to the back end.
- **`proxy_cache_lock_timeout` shorter than the back end's answer.** The waiters give up and go to the back end anyway, and their answers are not stored.
- **Expecting the lock to protect expired entries.** It covers new ones; expired ones need `proxy_cache_use_stale updating`.
- **A microcache without bypass rules.** One second is enough to hand one visitor's page to hundreds of others.
- **Measuring a cache with `X-Cache` alone.** The back end's own count shows what it really did.
```

## How others do it

| | Cache | Where it keeps copies | Stampedes and stale copies |
| --- | --- | --- | --- |
| **nginx** | `proxy_cache`, built in | Files on disk, keys in shared memory | `proxy_cache_lock`; `proxy_cache_use_stale`, background update, revalidation |
| **Apache httpd** | `mod_cache` with `mod_cache_disk` (or `mod_cache_socache`), built in | Files on disk; `htcacheclean` keeps the size | `CacheLock` (off by default); `CacheStaleOnError` (on by default) |
| **HAProxy** | `cache` section, built in | RAM only, small objects | Neither in its manual's cache section |
| **Caddy** | Not built in; the `cache-handler` plugin | Its storage modules: Badger, etcd, NutsDB, Olric, Otter, Redis | A `stale` setting |
| **Traefik** | None in open source; an HTTP Cache middleware in the commercial Traefik Hub | Hub: memory | Hub: `maxStale` |
| **Envoy** | The cache filter, marked work in progress | Memory (`SimpleHttpCache`) or files (`FileSystemHttpCache`) | Incomplete, by Envoy's own label |
| **Varnish / Vinyl Cache** | A dedicated cache, configured in VCL | Its own storage | Grace mode and `keep` |
| **CDNs** | Caches at the edge, in many places | The provider's | Each provider's; CloudFront honours `stale-while-revalidate` and `stale-if-error` |

**Apache httpd.** [mod_cache](https://httpd.apache.org/docs/2.4/mod/mod_cache.html) is "an RFC 2616 compliant HTTP content caching filter", with storage in [mod_cache_disk](https://httpd.apache.org/docs/2.4/mod/mod_cache_disk.html) or in memory through mod_cache_socache:

```apache
CacheEnable disk "/"
CacheRoot "/var/cache/apache2/mod_cache_disk"
CacheLock on
CacheHeader on
```

- **`CacheEnable disk "/"`**: cache everything under `/` on disk.
- **`CacheRoot`**: required for `mod_cache_disk`. Like `levels=`, the files go in a tree made from a hash of the key, `CacheDirLevels` 2 deep with `CacheDirLength` 2 characters per name by default, headers and bodies in separate files. There is no `max_size`: the separate `htcacheclean` program keeps the size in bounds.
- **`CacheLock on`**: Apache's `proxy_cache_lock` (2.2.15), off by default, with `CacheLockMaxAge` (5 seconds) as its lock age.
- **`CacheHeader on`**: an `X-Cache` header of `HIT`, `REVALIDATE` or `MISS`, nginx's `add_header X-Cache $upstream_cache_status` built in. `CacheDetailHeader` says why.

Other defaults differ from nginx's: `CacheQuickHandler` (on, 2.3.3) answers from the cache before most of the request's processing, authorisation included; `CacheStaleOnError` (on, 2.3.9) serves stale copies on back-end errors without being asked; `CacheDefaultExpire` caches a response that has neither an expiry nor a `Last-Modified` date for an hour, where nginx stores nothing; `CacheMaxFileSize` stops at 1,000,000 bytes per file.

**HAProxy.** Its manual says it "provides a cache, which was designed to perform cache on small objects (favicon, css...). This is a minimalist low-maintenance cache which runs in RAM":

```haproxy
cache small
    total-max-size 64
    max-age 60

backend app
    http-request cache-use small
    http-response cache-store small
    server app1 127.0.0.1:8081
```

- **`total-max-size`**: the cache's RAM in megabytes, at most 4095. **`max-object-size`** (not set here) defaults to a 256th of it and may not exceed half.
- **`max-age`**: the longest a copy is kept, 60 seconds by default, whatever the back end allows.
- **`http-request cache-use`** looks up the cache, **`http-response cache-store`** stores into it.

It caches only 200 answers to GET, never a request with `Authorization`, and splits entries by `Vary` only with `process-vary` (2.4). It is a cache for the small, hot files of a site, not a store of pages.

**Caddy** has no cache in its standard build. The [cache-handler](https://github.com/caddyserver/cache-handler) module, "a distributed HTTP cache module for Caddy based on Souin", is compiled in with `xcaddy build --with github.com/caddyserver/cache-handler` plus a storage module such as Otter. It follows RFC 7234, keeps copies 120 seconds by default, has a `stale` setting, and reports in a standard `Cache-Status` header.

**Traefik**'s open-source middlewares have no cache: the [list](https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/overview/) has none. The commercial Traefik Hub API Gateway has an [HTTP Cache middleware](https://doc.traefik.io/traefik-hub/api-gateway/reference/routing/http/middlewares/ref-httpcache), in memory, with a `maxTtl` of 300 seconds and a 1Gi memory limit by default, and an `X-Cache-Status` header of `HIT`, `MISS` or `BYPASS`. With open-source Traefik, caching is a plugin's job or another server's.

**Envoy** has an [HTTP cache filter](https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/cache_filter) with an in-memory and a file-system store. It cannot be configured per virtual host, does not store HEAD answers, and honours a request's `Cache-Control: no-store`. Envoy's extension list marks it `wip`, which its policy defines as "The extension is work-in-progress. Functionality is incomplete and it is not intended for production use."

**Varnish** is the dedicated alternative: a server that does nothing but cache HTTP, programmed in its own language, VCL, where nginx's cache is one feature among many. Its **grace mode** serves an object past its lifetime while a fresh one is fetched, nginx's `use_stale updating` with a background update, and `keep` holds expired objects for conditional requests, nginx's revalidation. The open-source project took the name **Vinyl Cache** with release 9.0 (16 March 2026); 8.0 was the last release called Varnish Cache, and Varnish Software's "Varnish Cache" is now a downstream distribution of it ([Vinyl Cache](https://vinyl-cache.org/organization/on_vinyl_cache_and_varnish_cache.html)).

**CDNs** run caches near the users, in front of everything. [Cloudflare](https://developers.cloudflare.com/cache/concepts/default-cache-behavior/) caches by file extension and does not cache HTML or JSON by default; like nginx, it does not cache answers with `private`, `no-store`, `no-cache`, `max-age=0` or a `Set-Cookie`. Its `cf-cache-status` header has the same words as `$upstream_cache_status` (`HIT`, `MISS`, `EXPIRED`, `STALE`, `BYPASS`, `REVALIDATED`, `UPDATING`) plus `DYNAMIC` for content it does not consider for caching. [CloudFront](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/Expiration.html) keeps an object 24 hours by default when nothing sets its lifetime, honours `max-age`, `s-maxage` and `Expires` within the minimum and maximum lifetimes it is given, supports `stale-while-revalidate` and `stale-if-error`, and, like nginx, ignores the viewer's own `Cache-Control` and `Pragma`. Behind a CDN, nginx's cache still shields the back end from the CDN's many edge locations, each of which misses on its own; [[caching-in-depth]] sets that up.

When you would pick each:

- **nginx's cache** when nginx is already the front door: a disk cache with locks, stale copies and microcaching in a few lines.
- **Apache httpd's mod_cache** when Apache is the server already; mind its quick handler, which answers before authorisation.
- **HAProxy's cache** for small static files in front of an HAProxy load balancer, not for pages.
- **Caddy with cache-handler** when the site runs on Caddy and a custom build is acceptable.
- **Traefik** with a plugin or Traefik Hub, or another cache behind it; open-source Traefik has none.
- **Envoy's cache filter** for experiments, not production, by Envoy's own label.
- **Varnish or Vinyl Cache** when caching itself is the job: complex rules in VCL, bans, large memory caches.
- **A CDN** when the users are far away or many: it caches near them, and an nginx cache behind it protects the origin.

## Practice

```quiz
id: lm-herd
question: "A page that takes 3 seconds is not in the cache, and 50 requests for it arrive at once in a location with `proxy_cache_lock on;` and the defaults. How many reach the back end?"
options:
  - "50"
  - text: "1: the others wait for its answer and get a HIT"
    correct: true
  - "2: one per worker"
  - "0: nginx answers 503 until the page is cached"
explain: "The lock lets one request fill a new entry; the waiters look again every 500 ms, well within the 5 s timeout."
```

```quiz
id: lm-timeout
question: "With `proxy_cache_lock on;` and `proxy_cache_lock_timeout 1s;`, a waiting request has waited a second and the entry is still not filled. What happens to it?"
options:
  - "nginx answers 504"
  - "It keeps waiting until proxy_cache_lock_age"
  - text: "It goes to the back end itself, and its answer is not stored"
    correct: true
  - "It goes to the back end, and its answer replaces the first one's"
explain: "Since 1.7.8, an answer fetched after a lock timeout is not cached."
```

```quiz
id: lm-lockage
question: "What does `proxy_cache_lock_age` limit?"
options:
  - "How long a waiting request waits"
  - text: "How long the request filling the entry may take before one more request is let through to the back end"
    correct: true
  - "How old a cached copy may be"
  - "How long the keys zone remembers a lock after a reload"
explain: "It keeps a hung first request from blocking the entry; proxy_cache_lock_timeout is the waiters' limit."
```

```quiz
id: lm-microcache
question: "A microcache keeps answers 1 second with the lock, `proxy_cache_use_stale updating` and `proxy_cache_background_update on`. About how many requests per second does the back end get for one busy URL?"
options:
  - "As many as the clients send"
  - text: "About one"
    correct: true
  - "One per worker process"
  - "None after the first"
explain: "Each second the copy expires, and one background subrequest refreshes it while the others get the old copy."
```

```quiz
id: lm-traefik
question: "Which of these has no HTTP cache in its open-source edition?"
options:
  - "Apache httpd"
  - "HAProxy"
  - text: "Traefik"
    correct: true
  - "nginx"
explain: "Traefik's HTTP Cache middleware is part of the commercial Traefik Hub; Apache has mod_cache and HAProxy a small RAM cache."
```

```task
id: lm-micro
title: "A microcache"
goal: |
  Write `/etc/nginx/conf.d/www.conf`: a cache in `/var/cache/nginx/www` (levels `1:2`, keys zone `www` of 10 MB) and a server for `www.example.test` on port 80 that passes every request to app1 (`127.0.0.1:8081`) through it as a microcache:
  - 200 answers are kept for 1 second;
  - only one request at a time fills a missing entry, and the others wait for it;
  - once an entry has expired, every client gets the old copy at once while a background request refreshes it;
  - requests with a `session` cookie neither read the cache nor fill it;
  - every answer carries a header `X-Cache` with the cache status.

  Reload nginx.
hints:
  - "`proxy_cache_valid 200 1s;` and `proxy_cache_lock on;`."
  - "`proxy_cache_use_stale updating;` with `proxy_cache_background_update on;`."
  - "`proxy_cache_bypass $cookie_session;` and `proxy_no_cache $cookie_session;`."
setup: |
  nlab backends 1
checks:
  - name: "Twenty requests at once for a new page reach app1 once"
    run: |
      c() { curl -sS -m 10 http://127.0.0.1:8081/count | jq -r .count; }
      u="http://www.example.test/slow?s=1&t=$(date +%s%N)"
      a=$(c); seq 20 | xargs -P 20 -I{} curl -sS -m 10 -o /dev/null "$u"; b=$(c)
      echo "app1 served $((b - a)) of 20"
    expect: "app1 served 1 of 20"
    within: 30
  - name: "Once a copy expires, the next request gets it as STALE"
    run: |
      u="http://www.example.test/slow?s=0.2&t=$(date +%s%N)"
      s1=$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' "$u")
      i=0; until s=$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' "$u"); [ "$s" != HIT ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
      echo "$s1 then $s"
    expect: "MISS then STALE"
  - name: "A request with a session cookie skips the cache"
    run: |
      curl -sS -m 10 -o /dev/null -w '%header{x-cache}' -b 'session=alice' "http://www.example.test/slow?s=0.1&t=$(date +%s%N)"
    expect: BYPASS
solution: |
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/www levels=1:2 keys_zone=www:10m;

  server {
      listen 80;
      server_name www.example.test;

      location / {
          proxy_cache www;
          proxy_cache_valid 200 1s;
          proxy_cache_lock on;
          proxy_cache_use_stale updating;
          proxy_cache_background_update on;
          proxy_cache_bypass $cookie_session;
          proxy_no_cache $cookie_session;
          add_header X-Cache $upstream_cache_status always;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
