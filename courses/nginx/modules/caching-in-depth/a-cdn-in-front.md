---
id: a-cdn-in-front
title: "A CDN in front"
summary: "A CDN puts shared caches between nginx and the world, so a response now passes several caches that each keep a copy. Give each its own lifetime with s-maxage, CDN-Cache-Control, Cloudflare-CDN-Cache-Control and Surrogate-Control, and know which of them nginx reads (none of the targeted ones). Build an edge, a shield and an origin in one nginx, watch a HIT at the edge replay the shield's header, see why lifetimes stack without an Age header, purge from the inside out, and purge by surrogate key, which open-source nginx can do with grep. Then the purge APIs of Cloudflare, AWS CloudFront, Azure Front Door and Fastly, and how Apache httpd, HAProxy, Varnish, Caddy, Traefik and Envoy invalidate."
minutes: 45
objectives:
  - "Tell a private cache from a shared one, and give each its own lifetime with `max-age`, `s-maxage`, `CDN-Cache-Control` and `Surrogate-Control`"
  - "Know which of those headers nginx reads, and which a CDN reads first"
  - "Read the cache status of every layer in an edge, shield and origin chain, and explain why lifetimes stack"
  - "Purge a chain of caches from the inside out, and purge by surrogate key"
  - "Purge Cloudflare, AWS CloudFront and Azure Front Door by URL, prefix or tag, and compare how other servers invalidate"
sources:
  - title: "RFC 9111: HTTP Caching (private and shared caches, s-maxage, Age)"
    url: https://www.rfc-editor.org/rfc/rfc9111.html
  - title: "RFC 9213: Targeted HTTP Cache Control (CDN-Cache-Control)"
    url: https://www.rfc-editor.org/rfc/rfc9213.html
  - title: "RFC 5861: stale-while-revalidate and stale-if-error"
    url: https://www.rfc-editor.org/rfc/rfc5861.html
  - title: "W3C Edge Architecture Specification (Surrogate-Control)"
    url: https://www.w3.org/TR/edge-arch/
  - title: "nginx: proxy_hide_header"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_hide_header
  - title: "Cloudflare: CDN-Cache-Control"
    url: https://developers.cloudflare.com/cache/concepts/cdn-cache-control/
  - title: "Cloudflare: origin Cache-Control"
    url: https://developers.cloudflare.com/cache/concepts/cache-control/
  - title: "Cloudflare: purge cache"
    url: https://developers.cloudflare.com/cache/how-to/purge-cache/
  - title: "Cloudflare: purge cache by cache-tags"
    url: https://developers.cloudflare.com/cache/how-to/purge-cache/purge-by-tags/
  - title: "Amazon CloudFront: invalidating content by cache tags"
    url: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/invalidation-by-tags.html
  - title: "Amazon CloudFront: paying for invalidation"
    url: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/PayingForInvalidation.html
  - title: "Azure Front Door: caching"
    url: https://learn.microsoft.com/en-us/azure/frontdoor/front-door-caching
  - title: "Azure Front Door: purge cache"
    url: https://learn.microsoft.com/en-us/azure/frontdoor/standard-premium/how-to-cache-purge
  - title: "Fastly: cache freshness"
    url: https://www.fastly.com/documentation/guides/concepts/edge-state/cache/cache-freshness/
  - title: "Fastly: working with surrogate keys"
    url: https://www.fastly.com/documentation/guides/full-site-delivery/purging/working-with-surrogate-keys/
  - title: "Apache httpd: mod_cache"
    url: https://httpd.apache.org/docs/2.4/mod/mod_cache.html
  - title: "HAProxy: caching"
    url: https://www.haproxy.com/documentation/haproxy-configuration-tutorials/performance/caching/
  - title: "Varnish: purging and banning"
    url: https://www.varnish.org/docs/users-guide/purging/
  - title: "Caddy: cache-handler"
    url: https://github.com/caddyserver/cache-handler
  - title: "Souin, the cache behind Caddy's cache-handler"
    url: https://github.com/darkweak/souin
  - title: "Traefik: HTTP middlewares"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/overview/
  - title: "Envoy: HTTP cache filter"
    url: https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/cache_filter
  - title: "Envoy: CacheConfig (allowed_vary_headers)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/api/envoy/extensions/filters/http/cache/v3/cache.proto
---

## Private and shared caches

RFC 9111 sorts caches in two kinds. A **private** cache serves one user: the browser's. A **shared** cache serves many: nginx's cache, a company's proxy, every node of a CDN. A response reaching a browser through a CDN may now sit in four places, and each one decides on its own how long to keep it:

```text
browser  <-  CDN edge  <-  nginx (cache)  <-  application
private      shared        shared
```

The origin, here nginx and the application behind it, talks to all of them with response headers. Some are read by every cache, some by one kind, some by one product:

| Header | Who reads it | Passed on |
| --- | --- | --- |
| `Cache-Control: max-age=N` | Every cache, browsers too | Yes |
| `Cache-Control: s-maxage=N` | Shared caches only, before `max-age`: nginx and the CDNs; browsers ignore it | Yes |
| `Cache-Control: private` | Keeps every shared cache out; the browser may keep it | Yes |
| `CDN-Cache-Control` (RFC 9213, June 2022) | CDNs that list it, before `Cache-Control`; Cloudflare does | Cloudflare forwards it |
| `Cloudflare-CDN-Cache-Control` | Cloudflare only, before `CDN-Cache-Control` | No, Cloudflare drops it |
| `Surrogate-Control` (W3C Edge Architecture note, 2001) | Surrogates such as Fastly, first in its order | Fastly strips it before users |
| `X-Accel-Expires` | nginx only, before everything | No, nginx hides it by default |

- **RFC 9213** defines `CDN-Cache-Control` as a "targeted" field: the same directives as `Cache-Control`, read only by the caches whose list includes it. A cache that uses a valid targeted field ignores `Cache-Control` and `Expires`. Its example: `Cache-Control: max-age=60, s-maxage=120` with `CDN-Cache-Control: max-age=600` is fresh for 600 seconds in the CDN, 120 in other shared caches and 60 in the browser.
- **`Surrogate-Control`** comes from a 2001 W3C note by authors from Akamai and Oracle, and Fastly reads it first: `Surrogate-Control: max-age`, then `s-maxage`, then `max-age`, then `Expires`.
- **nginx reads none of the targeted fields.** [[proxy-caching]] gave its order: `X-Accel-Expires`, then `Cache-Control` with `s-maxage` first, then `Expires`, then `proxy_cache_valid`. `X-Accel-Expires` is nginx's own targeted field in all but name.

`stale-while-revalidate` and `stale-if-error` (RFC 5861) ride along in any of them. One catch from Cloudflare's docs: `stale-while-revalidate` in `Cache-Control` "is disabled by `s-maxage`". Put the CDN's stale rules in `CDN-Cache-Control`, where Cloudflare reads them instead.

## An edge, a shield and an origin in one nginx

A real CDN cannot run in the lab, but nginx can play every part. Three servers in one file:

- **The origin**, on `127.0.0.1:8094`: static files from `~/lab/site`, with the headers an origin sends a CDN.
- **The shield**, on `127.0.0.1:8095`: an nginx cache in front of the origin, the job nginx does behind a real CDN: one copy for all the CDN's nodes, so the origin sees one request where it would see hundreds.
- **The edge**, `static.example.test` on port 80: another nginx cache, playing a CDN node.

```sh runnable
mkdir -p ~/lab/site/news ~/lab/site/assets
printf 'home\n' > ~/lab/site/index.html
printf 'ready\n' > ~/lab/site/ready.txt
printf 'news, version 1\n' > ~/lab/site/news/today.html
printf 'the archive\n' > ~/lab/site/news/archive.html
printf 'body { color: #222 }\n' > ~/lab/site/assets/app.3f9a1c.css
sudo tee /etc/nginx/conf.d/cdn.conf > /dev/null <<'EOF'
proxy_cache_path /var/cache/nginx/shield levels=1:2 keys_zone=shield:10m inactive=1h;
proxy_cache_path /var/cache/nginx/edge   levels=1:2 keys_zone=edge:10m   inactive=1h;

# the origin
server {
    listen 127.0.0.1:8094;
    root /home/learner/lab/site;

    location / {
        add_header Cache-Control "public, max-age=60, s-maxage=600";
        add_header CDN-Cache-Control "max-age=3600, stale-while-revalidate=30";
        add_header Surrogate-Key "page";
    }

    location /news/ {
        add_header Cache-Control "public, max-age=60, s-maxage=600";
        add_header CDN-Cache-Control "max-age=3600, stale-while-revalidate=30";
        add_header Surrogate-Key "page news";
    }

    location /assets/ {
        add_header Cache-Control "public, max-age=31536000, immutable";
        add_header Surrogate-Key "assets";
    }
}

# the shield
server {
    listen 127.0.0.1:8095;

    location / {
        proxy_pass http://127.0.0.1:8094;
        proxy_cache shield;
        proxy_cache_key $request_uri;
        add_header X-Cache-Shield $upstream_cache_status;
    }
}

# the edge
server {
    listen 80;
    server_name static.example.test;

    location / {
        proxy_pass http://127.0.0.1:8095;
        proxy_cache edge;
        proxy_cache_key $request_uri;
        proxy_hide_header Surrogate-Key;
        add_header X-Cache-Edge $upstream_cache_status;
    }
}
EOF
```

The origin's headers, one location each:

- **Pages**: `max-age=60` for browsers, `s-maxage=600` for shared caches, nginx included, and `CDN-Cache-Control: max-age=3600, stale-while-revalidate=30` for a CDN that reads it: an hour, and 30 seconds of stale copies while it refreshes.
- **`/assets/`**: a fingerprinted name (`app.3f9a1c.css`), so a year everywhere and **`immutable`**: the file under this name never changes, so a browser need not even revalidate it.
- **`Surrogate-Key`**: labels for purging, space-separated as Fastly writes them: every page is `page`, the news pages are also `news`.

The caches:

- **`proxy_cache_key $request_uri;`**: each cache serves one site, so the URI is key enough.
- **No `proxy_cache_valid`**: the lifetimes come from the origin's headers.
- **`add_header X-Cache-Shield`** and **`X-Cache-Edge`**: each layer reports its own status.
- **`proxy_hide_header Surrogate-Key;`** at the edge: the labels are for the caches, not the visitors, so the edge drops them, as Fastly and Cloudflare (for its `Cache-Tag`) do.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ -n "$(curl -sS -m 10 -o /dev/null -w '%header{x-cache-edge}' http://static.example.test/ready.txt 2>/dev/null)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for i in 1 2 3; do curl -sS -m 10 -o /dev/null -w '%{http_code} edge=%header{x-cache-edge} shield=%header{x-cache-shield}\n' http://static.example.test/news/today.html; done
200 edge=MISS shield=MISS
200 edge=HIT shield=MISS
200 edge=HIT shield=MISS
```
<!-- capture: MISS/MISS, then HIT/MISS twice -->

- **The first request** missed at the edge, which asked the shield, which missed and asked the origin.
- **The later ones** were edge HITs, and the shield still says `MISS`. The edge stored the shield's answer with its headers and replays them, so `X-Cache-Shield` is the shield's status at the time of the first request, not now. A CDN's own status header behaves the same: read each layer's header as "what happened when this copy was made".

### What each layer sees

```console runnable
$ curl -sS -m 10 -D - -o /dev/null http://127.0.0.1:8095/news/today.html | tr -d '\r' | grep -i -e '^cache-control' -e '^cdn-cache-control' -e '^surrogate-key' -e '^age' -e '^x-cache'
Cache-Control: public, max-age=60, s-maxage=600
CDN-Cache-Control: max-age=3600, stale-while-revalidate=30
Surrogate-Key: page news
X-Cache-Shield: HIT

$ curl -sS -m 10 -D - -o /dev/null http://static.example.test/news/today.html | tr -d '\r' | grep -i -e '^cache-control' -e '^cdn-cache-control' -e '^surrogate-key' -e '^age' -e '^x-cache'
Cache-Control: public, max-age=60, s-maxage=600
CDN-Cache-Control: max-age=3600, stale-while-revalidate=30
X-Cache-Shield: MISS
X-Cache-Edge: HIT
```
<!-- capture: the shield shows Surrogate-Key and HIT; the edge shows no Surrogate-Key, the replayed shield MISS and its own HIT; no Age line in either -->

- **The shield**, asked directly, passes every header on, `Surrogate-Key` too: whatever sits in front of it gets the labels.
- **The edge** dropped `Surrogate-Key` and added its own status.
- **Neither sends an `Age` header.** nginx does not generate one ([[proxy-caching]] showed this).

That last point matters most with a CDN in front. RFC 9111 says a cache that serves a stored response "MUST generate an Age header field", and a cache downstream subtracts the `Age` from the lifetime: Fastly's docs describe exactly that. nginx sends none, so every cache after it starts the clock again. Suppose the shield fetched this page 9 minutes ago. Its `s-maxage=600` leaves 1 minute, but the edge receives `s-maxage=600` with no `Age` and keeps the page 10 more minutes, and a CDN that reads `CDN-Cache-Control` would keep it an hour from its own fetch; the browser then adds its 60 seconds. The lifetimes add up. Keep that in mind when you choose them: a shield behind a CDN needs only a short life, and the CDN's own setting should be what you would accept as the total.

## Purge from the inside out

The page changes on the origin:

```console runnable
$ printf 'news, version 2\n' > ~/lab/site/news/today.html; curl -sS -m 10 -w 'edge=%header{x-cache-edge} shield=%header{x-cache-shield}\n' http://static.example.test/news/today.html
news, version 1
edge=HIT shield=MISS
```
<!-- capture: version 1, edge HIT -->

Both caches hold version 1. Purge only the edge, as you would purge only the CDN, with the `KEY:` line search of the lesson before:

```console runnable
$ sudo grep -a -r -l -x -F 'KEY: /news/today.html' /var/cache/nginx/edge | sudo xargs -r rm -v; curl -sS -m 10 -w 'edge=%header{x-cache-edge} shield=%header{x-cache-shield}\n' http://static.example.test/news/today.html
removed '/var/cache/nginx/edge/0/9d/5e0b7a4c3d2f1e8a9b6c7d0e1f2a39d0'
news, version 1
edge=MISS shield=HIT
```
<!-- capture: one removed file (placeholder path); still version 1, edge MISS, shield HIT -->

The edge did fetch again, from the shield, which still had version 1, and the edge stored version 1 again. A purge of the outer cache alone changes nothing. Purge from the inside out, the cache closest to the origin first:

```console runnable
$ for c in shield edge; do sudo grep -a -r -l -x -F 'KEY: /news/today.html' /var/cache/nginx/$c | sudo xargs -r rm -v; done; curl -sS -m 10 -w 'edge=%header{x-cache-edge} shield=%header{x-cache-shield}\n' http://static.example.test/news/today.html
removed '/var/cache/nginx/shield/0/9d/5e0b7a4c3d2f1e8a9b6c7d0e1f2a39d0'
removed '/var/cache/nginx/edge/0/9d/5e0b7a4c3d2f1e8a9b6c7d0e1f2a39d0'
news, version 2
edge=MISS shield=MISS
```
<!-- capture: two removed files (placeholder paths, the same name in both caches since the key is the same); version 2, MISS/MISS -->

The two files have the same name: same key, same MD5. With a real CDN the order is the same: purge nginx's cache, then call the CDN's purge API. In the other order, a visitor's request between the two can refill the CDN from nginx's old copy.

## Purge by surrogate key

A site change rarely maps to one URL or one prefix. A news story appears on its own page, the home page, a section page and a feed. **Surrogate keys** (Fastly's name; Cloudflare and AWS CloudFront call them cache tags) solve that: the origin labels each response, and one purge call removes every object with a label, whatever its URL.

Neither nginx nor NGINX Plus has them, but the cache files keep the origin's headers after the `KEY:` line, `Surrogate-Key` included, even at the edge that hides it from visitors. So `grep` can purge by label:

```console runnable
$ for p in /news/today.html /news/archive.html /index.html; do curl -sS -m 10 -o /dev/null http://static.example.test$p; done; for c in shield edge; do sudo grep -a -r -l -E '^Surrogate-Key: (.*[[:space:]])?news([[:space:]]|$)' /var/cache/nginx/$c | sudo xargs -r rm -v; done
removed '/var/cache/nginx/shield/0/9d/5e0b7a4c3d2f1e8a9b6c7d0e1f2a39d0'
removed '/var/cache/nginx/shield/7/1c/2b9d8e7f6a5b4c3d2e1f0a9b8c7d61c7'
removed '/var/cache/nginx/edge/0/9d/5e0b7a4c3d2f1e8a9b6c7d0e1f2a39d0'
removed '/var/cache/nginx/edge/7/1c/2b9d8e7f6a5b4c3d2e1f0a9b8c7d61c7'

$ for p in /news/today.html /news/archive.html /index.html; do curl -sS -m 10 -o /dev/null -w "$p edge=%header{x-cache-edge} shield=%header{x-cache-shield}\n" http://static.example.test$p; done
/news/today.html edge=MISS shield=MISS
/news/archive.html edge=MISS shield=MISS
/index.html edge=HIT shield=MISS
```
<!-- capture: four removed files, the news pages in both caches (placeholder paths); then MISS/MISS twice and HIT for /index.html -->

- **The first loop** makes sure all three pages are stored in both caches.
- **`grep -E '^Surrogate-Key: (.*[[:space:]])?news([[:space:]]|$)'`**: a `Surrogate-Key` line holding the word `news`, alone or between other labels. **`[[:space:]]`** also matches the `\r` that ends each header line in the file, so a label at the end of the line counts. `news` must be a whole label: `newsletter` would not match.
- **Shield first, then edge**, as before.

`/index.html` (label `page` only) stayed. Every page is `page`, so purging `page` would empty both caches of pages and leave the asset. The cost is the one of the lesson before: `grep` reads every file. At a CDN, the same labels drive an API call that takes seconds.

## Purge APIs at the CDNs

- **Cloudflare** purges by single URL (its recommended method), everything, cache tag, hostname or prefix, on every plan, within rate limits per plan. Tags come from a `Cache-Tag` response header, comma-separated, at most 16 KB, which Cloudflare removes before the response reaches a visitor. A `200` from the purge API means the request was received, not that anything was evicted; request the URL and check that `cf-cache-status` is no longer `HIT`.
- **AWS CloudFront** invalidates paths, with `*` as a wildcard, and tags, named with a `#` prefix: `aws cloudfront create-invalidation --distribution-id ID --paths "/index.html" "/images/*" "#product:electronics"`. Tags come from a response header the distribution's `CacheTagConfig` names. The first 1,000 paths a month are free; a wildcard or a tag counts as one path however many objects it removes.
- **Azure Front Door** purges single paths, wildcards and the root: `az afd endpoint purge --resource-group RG --profile-name PROFILE --endpoint-name ENDPOINT --domains www.example.test --content-paths '/scripts/*'`. Purges are case-insensitive and ignore query strings, so one path purges all its query-string variations, and they "can take up to 10 minutes to propagate" to every point of presence.
- **Fastly** purges by URL or by surrogate key from the `Surrogate-Key` header: space-separated, case-sensitive, each key up to 1 KB and the header up to 16 KB, removed before delivery to users.

Two more differences from nginx matter behind a CDN:

- **`Vary`.** Cloudflare ignores `Vary` by default, except `Accept-Encoding`, unless a cache rule turns it on, as this module's second lesson noted. A page that varies by `Accept-Language` behind it gets one copy, in whatever language was asked for first. Put the variant in the URL (`/fr/`) instead.
- **Large files.** Azure Front Door fetches large files in 8 MB chunks with range requests, the slice module's idea, so the origin must answer ranges with `206`; it revalidates only with `Last-Modified`, not `ETag`.

Behind any CDN, nginx sees the CDN's address as `$remote_addr`. [[reverse-proxy-basics]] showed how `set_real_ip_from` and `real_ip_header` take the visitor's address from the header the CDN adds, trusting only the CDN's published ranges.

```console runnable
$ sudo rm /etc/nginx/conf.d/cdn.conf; sudo nginx -s reload; rm -rf ~/lab/site
```

```mistakes
- **Purging the CDN before nginx.** The CDN refills from nginx's old copy.
- **Long lifetimes at every layer.** Without an `Age` header from nginx, each layer starts its own clock, and the lifetimes add up.
- **Expecting nginx to read `CDN-Cache-Control` or `Surrogate-Control`.** It reads `X-Accel-Expires`, `Cache-Control` (`s-maxage` first) and `Expires`.
- **`stale-while-revalidate` next to `s-maxage` for Cloudflare.** Cloudflare disables it there; use `CDN-Cache-Control`.
- **Reading an edge HIT's replayed `X-Cache-Shield` as the shield's status now.** It is the status when the copy was made.
- **Letting surrogate keys reach visitors.** Hide them at the last cache, as CDNs do.
- **A `Vary` page behind a CDN that ignores `Vary`.** Put the variant in the URL.
```

## How others do it

[[proxy-caching]] compared the caches themselves. Here, the same servers on this module's questions: how to invalidate, and how they cope with `Vary` and large files.

| | Invalidate one URL | By tag, prefix or pattern | `Vary` | Large files |
| --- | --- | --- | --- | --- |
| **nginx** | Delete the file by the key's MD5; `proxy_cache_purge` in NGINX Plus | `grep` the cache files; Plus: a key ending in `*` | Honoured | The slice module |
| **Apache httpd** | `htcacheclean` can remove cached URLs | None in `mod_cache` | Honoured | No partial content cached |
| **HAProxy** | None documented | None documented | Only `accept-encoding`, `referer`, `origin`, with `process-vary` (2.4) | Objects up to half the cache's RAM |
| **Varnish / Vinyl Cache** | `PURGE` in VCL | Bans on any expression | Honoured; a purge takes every variant | Not covered here |
| **Caddy** (cache-handler) | Souin's REST API | Regular expressions, surrogate keys | Honoured, by Souin's README | Not covered here |
| **Traefik** | No cache in open source | | | |
| **Envoy** (cache filter) | None documented | None documented | Only headers in `allowed_vary_headers` | Not covered here |
| **CDNs** | Purge APIs | Prefixes, wildcards, tags | Cloudflare: off by default | Chunks (Azure Front Door: 8 MB) |

**Apache httpd.** [mod_cache](https://httpd.apache.org/docs/2.4/mod/mod_cache.html) has no purge request; its `htcacheclean` program can "list cached URLs, remove cached URLs" from `mod_cache_disk`, and keeps the disk cache within size limits as nginx's cache manager does. Neither of its storage modules caches partial content. Two directives behave like a CDN in front of the server. **`CacheLock on`** (2.2.15, off by default) is the herd lock, with lock files in `CacheLockPath` (`/tmp/mod_cache-lock` by default) that are ignored after `CacheLockMaxAge` seconds (5); while a stale entry is refreshed, "the second and subsequent incoming request will cause stale data to be returned". **`CacheQuickHandler`** (on by default) answers from the cache before almost all processing, so `Allow` and `Deny` rules are skipped: the docs warn not to use it "for any content to which you wish to limit access by client host name, address or environment variable". A CDN in front of nginx has the same property: it answers without asking nginx's access rules.

**HAProxy.** Its [cache](https://www.haproxy.com/documentation/haproxy-configuration-tutorials/performance/caching/) lives in memory, "doesn't store state on disk", and the tutorial documents no purge: entries leave when they expire, and the tutorial recommends short lifetimes, under a minute. With `process-vary on` (2.4) it stores variants for a `Vary` of `accept-encoding`, `referer` and `origin` only, at most `max-secondary-entries` (10) per URL; any other `Vary` is not cached.

**Varnish** (Vinyl Cache since 9.0) does invalidation in [VCL](https://www.varnish.org/docs/users-guide/purging/), its configuration language. A purge is a request the VCL accepts:

```vcl
acl purge {
    "localhost";
}

sub vcl_recv {
    if (req.method == "PURGE") {
        if (!client.ip ~ purge) {
            return (synth(405, "Not allowed."));
        }
        return (purge);
    }
}
```

- **`acl purge`** lists who may purge; **`return (purge)`** removes the object and its variants.
- **Bans** remove everything matching an expression, from the command line, `varnishadm ban req.http.host == example.com '&&' req.url '~' '\\.png$'`, or from VCL with `std.ban()`. A ban is checked when a matching object is next hit, and a background "ban lurker" removes objects ahead of that, but only for bans written on `obj.*` fields.
- **`req.hash_always_miss`** fetches a fresh copy for one request and stores it, nginx's guarded `proxy_cache_bypass` refresh.

**Caddy**'s [cache-handler](https://github.com/caddyserver/cache-handler) module is built on [Souin](https://github.com/darkweak/souin), which has a REST API, under `/souin-api` by default, that lists stored keys and purges by key, by regular expression, by surrogate key or everything (`PURGE /flush`). Souin understands the surrogate-key conventions of Akamai and Fastly, so the origin's labels drive it.

**Traefik**'s open-source [middlewares](https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/overview/) include no cache, so there is nothing to invalidate; the cache of the commercial Traefik Hub documents none either.

**Envoy**'s [cache filter](https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/cache_filter) (work in progress, by its own label, as [[proxy-caching]] said) documents no purge. Its `allowed_vary_headers` is an allow list: a response whose `Vary` names any other header is not cached, a safe default nginx leaves to you.

**CDNs**, as above: purge APIs by URL, prefix and tag at Cloudflare, AWS CloudFront, Azure Front Door and Fastly, driven by labels the origin sends.

When you would pick each:

- **nginx's cache** behind a CDN as its shield, or as the only cache: purge with a script on the server, by key, prefix or label, or buy NGINX Plus for purge over HTTP.
- **Apache httpd's mod_cache** when Apache is already the server; mind `CacheQuickHandler` in front of anything with access rules.
- **HAProxy's cache** for small, short-lived objects that are fine to wait out.
- **Varnish or Vinyl Cache** when invalidation is the hard part: purges, bans and VCL to decide.
- **Caddy with cache-handler** for a Caddy site that wants surrogate keys from a custom build.
- **Traefik** with another cache behind it, **Envoy's cache filter** for experiments.
- **A CDN** for reach, with tag purges as the way to invalidate, and nginx's cache behind it to protect the origin.

## Practice

```quiz
id: cdn-smaxage
question: "An origin sends `Cache-Control: public, max-age=60, s-maxage=600`. How long may a browser, and nginx's cache, keep the response?"
options:
  - "Both 600 seconds"
  - text: "The browser 60 seconds, nginx 600: s-maxage is for shared caches only"
    correct: true
  - "Both 60 seconds"
  - "The browser 600, nginx 60"
explain: "Browsers are private caches and ignore s-maxage; nginx reads it before max-age."
```

```quiz
id: cdn-targeted
question: "Which of these headers does nginx's proxy cache read to set a lifetime?"
options:
  - text: "`X-Accel-Expires`"
    correct: true
  - text: "`Cache-Control`"
    correct: true
  - "`CDN-Cache-Control`"
  - "`Surrogate-Control`"
explain: "nginx is on no targeted field's list; X-Accel-Expires is its own, Cache-Control and Expires the standard ones."
```

```quiz
id: cdn-age
question: "Why do lifetimes stack when a CDN sits in front of nginx's cache?"
options:
  - "Because the CDN ignores max-age"
  - text: "nginx sends no Age header, so the CDN counts the full lifetime from its own fetch, however long nginx had already kept the copy"
    correct: true
  - "Because proxy_cache_valid adds to max-age"
  - "Because of stale-while-revalidate"
explain: "RFC 9111 requires a cache to send Age; nginx does not."
```

```quiz
id: cdn-order
question: "A page changed. In which order do you purge nginx's cache and the CDN?"
options:
  - text: "nginx first, then the CDN"
    correct: true
  - "The CDN first, then nginx"
  - "Either: they are independent"
  - "Only the CDN: nginx revalidates by itself"
explain: "Purged first, the CDN can refill from nginx's old copy before nginx is purged."
```

```quiz
id: cdn-replay
question: "Through the lesson's chain, a request shows `X-Cache-Edge: HIT` and `X-Cache-Shield: MISS`. What does the shield's MISS mean?"
options:
  - "The shield's copy was just purged"
  - "The shield has no copy now"
  - text: "The edge replays the headers it stored: the shield missed when the edge's copy was made"
    correct: true
  - "The shield is down"
explain: "The edge did not ask the shield this time; the header came from its own stored copy."
```

```quiz
id: cdn-tags
question: "What does a surrogate key, or cache tag, let you do?"
options:
  - "Encrypt cached objects"
  - text: "Purge every object that carries a label, whatever its URL, in one call"
    correct: true
  - "Give one object several lifetimes"
  - "Bypass the cache for logged-in users"
explain: "The origin labels responses (Surrogate-Key at Fastly, Cache-Tag at Cloudflare); the CDN removes the labels before visitors see them."
```

```quiz
id: cdn-cloudflare-swr
question: "For Cloudflare, an origin sends `Cache-Control: s-maxage=600, stale-while-revalidate=30`. What happens to stale-while-revalidate?"
options:
  - "Cloudflare honours it"
  - text: "Cloudflare disables it because of s-maxage; CDN-Cache-Control is the place for it"
    correct: true
  - "Cloudflare doubles it"
  - "nginx strips it"
explain: "Cloudflare's docs: stale-while-revalidate is disabled by s-maxage."
```

```task
id: cdn-origin
title: "An origin's headers for a CDN"
goal: |
  The setup writes a small site in `~/lab/www`: `index.html`, `assets/app.3f9a1c.css` and `account/index.html`.

  Write `/etc/nginx/conf.d/origin.conf`: a server for `www.example.test` on port 80 with `root /home/learner/lab/www` that sends:

  - for `/assets/`: `Cache-Control: public, max-age=31536000, immutable`;
  - for `/account/`: `Cache-Control: private, no-store`;
  - for everything else: `Cache-Control: public, max-age=60, s-maxage=600` and `CDN-Cache-Control: max-age=3600, stale-while-revalidate=30`.

  Reload nginx.
hints:
  - "One `location` per rule: `/`, `/assets/` and `/account/`, each with its own `add_header` lines."
  - "Quote each header value: `add_header Cache-Control \"public, max-age=60, s-maxage=600\";`."
setup: |
  mkdir -p /home/learner/lab/www/assets /home/learner/lab/www/account
  printf 'home\n' > /home/learner/lab/www/index.html
  printf 'body { color: #222 }\n' > /home/learner/lab/www/assets/app.3f9a1c.css
  printf 'your account\n' > /home/learner/lab/www/account/index.html
checks:
  - name: "Pages get a browser, a shared and a CDN lifetime"
    run: |
      curl -sS -m 10 -o /dev/null -w 'cc=[%header{cache-control}] cdn=[%header{cdn-cache-control}]\n' http://www.example.test/ 2>&1
    expect: "cc=[public, max-age=60, s-maxage=600] cdn=[max-age=3600, stale-while-revalidate=30]"
    within: 30
  - name: "Fingerprinted assets are kept a year and immutable"
    run: |
      curl -sS -m 10 -o /dev/null -w 'cc=[%header{cache-control}]\n' http://www.example.test/assets/app.3f9a1c.css 2>&1
    expect: "cc=[public, max-age=31536000, immutable]"
  - name: "The account page stays out of shared caches"
    run: |
      curl -sS -m 10 -o /dev/null -w 'cc=[%header{cache-control}] cdn=[%header{cdn-cache-control}]\n' http://www.example.test/account/ 2>&1
    expect: "cc=[private, no-store] cdn=[]"
solution: |
  sudo tee /etc/nginx/conf.d/origin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/www;

      location / {
          add_header Cache-Control "public, max-age=60, s-maxage=600";
          add_header CDN-Cache-Control "max-age=3600, stale-while-revalidate=30";
      }

      location /assets/ {
          add_header Cache-Control "public, max-age=31536000, immutable";
      }

      location /account/ {
          add_header Cache-Control "private, no-store";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: cdn-purge-tag
title: "Purge a tag through two caches"
goal: |
  The setup builds the lesson's chain on `api.example.test`: an origin on `127.0.0.1:8097` serving `~/lab/tagsite`, whose `/news` pages carry `Surrogate-Key: news page` and `/shop` pages `Surrogate-Key: shop page`; a shield cache in `/var/cache/nginx/tshield` on `127.0.0.1:8098`; and an edge cache in `/var/cache/nginx/tedge` that reports `X-Cache-Edge` and passes on the shield's `X-Cache-Shield`.

  Write `~/lab/purge-tag`, run as `sh ~/lab/purge-tag TAG`, that removes every entry whose `Surrogate-Key` lists `TAG` from both caches, the shield first, and nothing else.
hints:
  - "The cache files keep the origin's headers: `grep -a -r -l -E` for a `^Surrogate-Key:` line holding the tag as a whole word."
  - "`(.*[[:space:]])?TAG([[:space:]]|$)` matches the tag alone or among others; `[[:space:]]` also matches the `\\r` at the end of the line."
  - "Loop over `tshield tedge`, in that order, and pipe the names to `sudo xargs -r rm`."
setup: |
  mkdir -p /home/learner/lab/tagsite
  printf 'news one\n' > /home/learner/lab/tagsite/news1.html
  printf 'shop one\n' > /home/learner/lab/tagsite/shop1.html
  sudo tee /etc/nginx/conf.d/tags.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/tshield levels=1:2 keys_zone=tshield:10m inactive=1h;
  proxy_cache_path /var/cache/nginx/tedge levels=1:2 keys_zone=tedge:10m inactive=1h;

  server {
      listen 127.0.0.1:8097;
      root /home/learner/lab/tagsite;

      location /news {
          add_header Surrogate-Key "news page";
      }

      location /shop {
          add_header Surrogate-Key "shop page";
      }
  }

  server {
      listen 127.0.0.1:8098;

      location / {
          proxy_pass http://127.0.0.1:8097;
          proxy_cache tshield;
          proxy_cache_key $request_uri;
          proxy_cache_valid 200 1h;
          add_header X-Cache-Shield $upstream_cache_status;
      }
  }

  server {
      listen 80;
      server_name api.example.test;

      location / {
          proxy_pass http://127.0.0.1:8098;
          proxy_cache tedge;
          proxy_cache_key $request_uri;
          proxy_cache_valid 200 1h;
          proxy_hide_header Surrogate-Key;
          add_header X-Cache-Edge $upstream_cache_status;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
checks:
  - name: "The script exists"
    run: |
      test -s /home/learner/lab/purge-tag && echo "purge-tag is there" || echo "no ~/lab/purge-tag yet"
    expect: "purge-tag is there"
  - name: "news is purged from both caches, shop stays"
    run: |
      s() { curl -sS -m 10 -o /dev/null -w '%header{x-cache-edge}/%header{x-cache-shield}' "$1"; }
      t=$(date +%s%N); u=http://api.example.test
      for p in "news1.html?t=$t" "shop1.html?t=$t"; do s "$u/$p" > /dev/null; s "$u/$p" > /dev/null; done
      sh /home/learner/lab/purge-tag news > /dev/null 2>&1
      echo "news $(s "$u/news1.html?t=$t"), shop $(s "$u/shop1.html?t=$t")"
    expect: "news MISS/MISS, shop HIT/MISS"
    within: 30
solution: |
  mkdir -p ~/lab
  tee ~/lab/purge-tag > /dev/null <<'EOF'
  for c in tshield tedge; do
      sudo grep -a -r -l -E "^Surrogate-Key: (.*[[:space:]])?$1([[:space:]]|$)" /var/cache/nginx/$c | sudo xargs -r rm -v
  done
  EOF
```
