---
id: what-gets-cached
title: "What is cached, and for how long"
summary: "nginx stores a response only when something says how long to keep it, and only when nothing forbids it. The back end decides first, with X-Accel-Expires, then Cache-Control, then Expires; proxy_cache_valid decides when the back end says nothing; a Set-Cookie or a Vary of * keeps any response out. Test each rule with labapp's /headers and /cookie and count what reached the back end, override the back end with proxy_ignore_headers, see a cached Set-Cookie log one visitor in as another, watch a copy turn EXPIRED, and find out why nginx's copies can outlive their max-age in a browser."
minutes: 45
objectives:
  - "Say in which order X-Accel-Expires, Cache-Control, Expires and `proxy_cache_valid` set a response's lifetime, and which values keep it out of the cache"
  - "Cache chosen status codes for chosen times with `proxy_cache_valid`, including 404 answers"
  - "Override the back end's headers with `proxy_ignore_headers`, and say what that does to the client"
  - "Explain why a response with Set-Cookie is not cached, and cache one safely with `proxy_ignore_headers` and `proxy_hide_header`"
  - "Show a copy turn EXPIRED, and explain why a client can keep nginx's copy for longer than its max-age"
sources:
  - title: "nginx: proxy_cache_valid (and the headers that take priority over it)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_valid
  - title: "nginx: proxy_ignore_headers"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ignore_headers
  - title: "nginx: proxy_hide_header"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_hide_header
  - title: "nginx source: src/http/ngx_http_upstream.c (Cache-Control, Expires, X-Accel-Expires and Set-Cookie handlers)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c
  - title: "nginx source: src/http/modules/ngx_http_headers_filter_module.c (expires replaces Cache-Control)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_headers_filter_module.c
  - title: "nginx: CHANGES (1.23.0, Expires followed by Cache-Control)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx trac #146: Age header"
    url: https://trac.nginx.org/nginx/ticket/146
  - title: "RFC 9111: HTTP Caching"
    url: https://www.rfc-editor.org/rfc/rfc9111.html
---

## Who decides

nginx keeps a response only if two things are true: something says **how long** to keep it, and nothing says **not to**. Three parties can speak:

- **the back end**, in its response headers: `X-Accel-Expires`, `Cache-Control`, `Expires`, `Set-Cookie` and `Vary`;
- **the configuration**, with `proxy_cache_valid`, which applies when the back end gives no lifetime;
- **the configuration again**, with `proxy_ignore_headers`, which makes nginx deaf to chosen back-end headers.

The client has no say: nginx ignores the `Cache-Control` and `Pragma` a request carries, as the next lesson shows.

[`proxy_cache_valid`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_valid):

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_cache_valid [code ...] time;` | none | `http`, `server`, `location` |

It "sets caching time for different response codes". Its rules:

- **`proxy_cache_valid 200 302 10m;`** keeps 200 and 302 answers ten minutes; one line per time, as many lines as needed.
- **No code**, as in `proxy_cache_valid 5m;`: "only 200, 301, and 302 responses are cached".
- **`any`**, as in `proxy_cache_valid any 1m;`, caches every status.
- **No `proxy_cache_valid` at all**: a response without a lifetime from the back end is not cached. That is why labapp's `/health` was a MISS every time in the first lesson.

The docs list what comes before it: "Parameters of caching can also be set directly in the response header. This has higher priority than setting of caching time using the directive."

## A server to test the rules

One server for `example.test`, four locations, and a small script that asks for a path twice and counts what reached app1:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/rules.conf > /dev/null <<'EOF'
proxy_cache_path /var/cache/nginx/rules levels=1:2 keys_zone=rules:10m;

server {
    listen 80;
    server_name example.test;

    proxy_cache rules;
    proxy_cache_key $scheme://$host$request_uri;
    add_header X-Cache $upstream_cache_status always;

    location / {
        proxy_pass http://127.0.0.1:8081;
    }

    location /valid/ {
        proxy_cache_valid 200 302 10m;
        proxy_cache_valid 404      1m;
        proxy_pass http://127.0.0.1:8081/;
    }

    location /ignore/ {
        proxy_ignore_headers Cache-Control Expires;
        proxy_cache_valid 200 10m;
        proxy_pass http://127.0.0.1:8081/;
    }

    location /shared/ {
        proxy_ignore_headers Set-Cookie;
        proxy_cache_valid 200 10m;
        proxy_pass http://127.0.0.1:8081/;
    }
}
EOF
```

- **`proxy_cache_key $scheme://$host$request_uri;`**: the key from the previous lesson, with the client's URI. The prefix locations strip their prefix on the way to app1 (`/valid/status/404` reaches it as `/status/404`), and with the default key `/valid/status/404` and a plain `/status/404` would share an entry.
- **`add_header ... always`**: without `always`, `add_header` only adds to 200, 201, 204, 206, 301, 302, 303, 304, 307 and 308 answers ([[headers-and-cors]]); here the 404 and 500 answers need their `X-Cache` too.
- **`location /`**: no `proxy_cache_valid`, so only the back end's headers can get a response cached.
- **`/valid/`**, **`/ignore/`** and **`/shared/`** are for the sections below; each passes to app1 with its prefix removed.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ -n "$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' http://example.test/health 2>/dev/null)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo ready
ready
```

The script, in a file so each test is one line:

```sh runnable
cat > ~/lab/twice <<'EOF'
# sh ~/lab/twice PATH: ask example.test for PATH twice, and count what app1 answered
count() { curl -sS -m 10 http://127.0.0.1:8081/count | jq -r .count; }
a=$(count)
one=$(curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-cache}' "http://example.test$1")
two=$(curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-cache}' "http://example.test$1")
b=$(count)
echo "$1: $one, then $two; app1 served $((b - a)) of 2"
EOF
```

- **`count`** asks app1 directly, past nginx, how many requests it has served; `/count` itself is not counted.
- **`one`** and **`two`**: the status code and the `X-Cache` value of each request.
- **`app1 served N of 2`**: 1 means the second request came from the cache, 2 that both reached app1. It is the proof that does not trust a header.
- It is run with **`sh ~/lab/twice PATH`**, so it needs no execute bit and no `#!` line.

## The back end's headers

labapp's `/headers?NAME=VALUE` answers with whatever headers its query string names, in that order (`%20` is a space). First, no header at all, then `Cache-Control: max-age` with 60 and with 0:

```console runnable
$ for p in / '/cache?max_age=60' '/cache?max_age=0'; do sh ~/lab/twice "$p"; done
/: 200 MISS, then 200 MISS; app1 served 2 of 2
/cache?max_age=60: 200 MISS, then 200 HIT; app1 served 1 of 2
/cache?max_age=0: 200 MISS, then 200 MISS; app1 served 2 of 2
```
<!-- capture: MISS MISS 2; MISS HIT 1; MISS MISS 2 -->

- **`/`**: labapp's echo says nothing about caching and this location has no `proxy_cache_valid`: never stored.
- **`max_age=60`**: stored for 60 seconds; the second request is a HIT.
- **`max_age=0`**: not kept. In nginx's source, a `max-age` (or `s-maxage`) of 0 marks the response as not to be cached, the same as `no-cache`.

The other `Cache-Control` directives:

```console runnable
$ for p in '/headers?Cache-Control=public,%20max-age=60' '/headers?Cache-Control=private,%20max-age=60' '/headers?Cache-Control=no-store,%20max-age=60' '/headers?Cache-Control=no-cache,%20max-age=60' '/headers?Cache-Control=max-age=0,%20s-maxage=60'; do sh ~/lab/twice "$p"; done
/headers?Cache-Control=public,%20max-age=60: 200 MISS, then 200 HIT; app1 served 1 of 2
/headers?Cache-Control=private,%20max-age=60: 200 MISS, then 200 MISS; app1 served 2 of 2
/headers?Cache-Control=no-store,%20max-age=60: 200 MISS, then 200 MISS; app1 served 2 of 2
/headers?Cache-Control=no-cache,%20max-age=60: 200 MISS, then 200 MISS; app1 served 2 of 2
/headers?Cache-Control=max-age=0,%20s-maxage=60: 200 MISS, then 200 HIT; app1 served 1 of 2
```
<!-- capture: HIT for public and for s-maxage, MISS MISS for private, no-store and no-cache -->

- **`public, max-age=60`**: cached. `public` changes nothing for nginx; `max-age` gives the lifetime.
- **`private`**, **`no-store`** and **`no-cache`**: each one, anywhere in the header, keeps the response out, whatever `max-age` says.
- **`max-age=0, s-maxage=60`**: cached for 60 seconds. `s-maxage` is the lifetime for **shared** caches, the ones that serve many users, and nginx is one: it reads `s-maxage` first and `max-age` only when there is none. The back end can tell browsers "ask every time" and nginx "keep it a minute" in one header.

RFC 9111 defines these for every HTTP cache, and nginx follows its intent with one shortcut. `no-store` means a cache "MUST NOT store any part of either the immediate request or the response"; `private` that "a shared cache MUST NOT store the response"; both are what nginx does. `no-cache` means a cache may store the response but must check it with the origin server before every reuse. nginx does not store it at all, so a back end that wants nginx to keep a copy and check it each time has to say so another way, with a short `max-age` and the revalidation of the fifth lesson.

Then `Expires`, a date, from HTTP/1.0. 1 January 1970 is in the past; 1 January 2100 in the future:

```console runnable
$ for p in '/headers?Expires=Thu,%2001%20Jan%201970%2000:00:00%20GMT' '/headers?Expires=Fri,%2001%20Jan%202100%2000:00:00%20GMT' '/headers?Expires=Thu,%2001%20Jan%201970%2000:00:00%20GMT&Cache-Control=max-age=60' '/headers?Expires=Fri,%2001%20Jan%202100%2000:00:00%20GMT&Cache-Control=max-age=0'; do sh ~/lab/twice "$p"; done
/headers?Expires=Thu,%2001%20Jan%201970%2000:00:00%20GMT: 200 MISS, then 200 MISS; app1 served 2 of 2
/headers?Expires=Fri,%2001%20Jan%202100%2000:00:00%20GMT: 200 MISS, then 200 HIT; app1 served 1 of 2
/headers?Expires=Thu,%2001%20Jan%201970%2000:00:00%20GMT&Cache-Control=max-age=60: 200 MISS, then 200 HIT; app1 served 1 of 2
/headers?Expires=Fri,%2001%20Jan%202100%2000:00:00%20GMT&Cache-Control=max-age=0: 200 MISS, then 200 MISS; app1 served 2 of 2
```
<!-- capture: MISS MISS; MISS HIT; MISS HIT; MISS MISS -->

- **A past `Expires`**: not cached. An `Expires` nginx cannot parse counts as past.
- **A future `Expires`**: kept until that moment (or until `inactive` removes it for lack of requests, as the first lesson showed).
- **Both headers**: `Cache-Control` wins, in either direction, whichever comes first. The third line is the case nginx 1.23.0 fixed: before it, an `Expires` that disabled caching followed by a `Cache-Control` that enabled it left the response uncached.

Last, nginx's own header, `X-Accel-Expires`, made for a back end that sits behind nginx: "sets caching time of a response in seconds. The zero value disables caching for a response. If the value starts with the @ prefix, it sets an absolute time in seconds since Epoch, up to which the response may be cached."

```console runnable
$ for p in '/headers?X-Accel-Expires=60&Cache-Control=no-cache' '/headers?X-Accel-Expires=0&Cache-Control=max-age=60'; do sh ~/lab/twice "$p"; done
/headers?X-Accel-Expires=60&Cache-Control=no-cache: 200 MISS, then 200 HIT; app1 served 1 of 2
/headers?X-Accel-Expires=0&Cache-Control=max-age=60: 200 MISS, then 200 MISS; app1 served 2 of 2

$ curl -sS -m 10 -o /dev/null -D - 'http://example.test/headers?X-Accel-Expires=60&Cache-Control=no-cache' | tr -d '\r' | grep -i -e '^cache-control' -e '^x-accel' -e '^x-cache'
Cache-Control: no-cache
X-Cache: HIT
```
<!-- capture: MISS HIT 1, MISS MISS 2; the client sees Cache-Control: no-cache and no X-Accel-Expires -->

- **`X-Accel-Expires: 60`** beats `Cache-Control: no-cache`: nginx keeps it 60 seconds.
- **`X-Accel-Expires: 0`** beats `max-age=60`: never kept.
- **What the client sees**: `Cache-Control: no-cache` and no `X-Accel-Expires`. nginx does not pass `X-Accel-...` headers on ([[headers-and-cors]]), so a back end can give nginx and browsers different instructions: a minute in nginx, none in the browser. `@1893456000` would mean "until 1 January 2030, 00:00 UTC".

Two headers keep a response out whatever the others say. "If the header includes the Set-Cookie field, such a response will not be cached", and "If the header includes the Vary field with the special value `*`, such a response will not be cached (1.7.7)":

```console runnable
$ for p in '/headers?Cache-Control=max-age=60&Set-Cookie=theme=dark' '/headers?Cache-Control=max-age=60&Vary=*'; do sh ~/lab/twice "$p"; done
/headers?Cache-Control=max-age=60&Set-Cookie=theme=dark: 200 MISS, then 200 MISS; app1 served 2 of 2
/headers?Cache-Control=max-age=60&Vary=*: 200 MISS, then 200 MISS; app1 served 2 of 2
```
<!-- capture: MISS MISS 2 for both -->

A `Set-Cookie` is usually for one person: a session, a cart, a login. If nginx stored it, the next visitor would get the first one's cookie, which the last section of this lesson does on purpose. `Vary: *` says the answer depends on things outside the request; a `Vary` naming request headers is cached per value of those headers, which [[caching-in-depth]] takes apart.

The rules, in the order nginx applies them:

| Rule | Lifetime | Not cached when |
| --- | --- | --- |
| 1. `X-Accel-Expires` | `N` seconds, or until `@T` | `0` |
| 2. `Cache-Control`, unless rule 1 gave a lifetime | `s-maxage`, else `max-age` | `private`, `no-store`, `no-cache`, or an age of `0` |
| 3. `Expires`, unless rule 1 or 2 gave a lifetime | until that date | the date is past or unreadable |
| 4. `proxy_cache_valid` for the status, when 1 to 3 gave nothing | its time | no line covers the status |
| Always | | `Set-Cookie`, or `Vary: *` |

nginx's source has a handler per header ([ngx_http_upstream.c](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c)); the table is what they add up to. Two more things keep a response out: a request method not in `proxy_cache_methods` (the previous lesson), and a response passed on unbuffered, with `proxy_buffering off` or the back end's `X-Accel-Buffering: no`: nginx frees the cache entry of an unbuffered response before it starts ([[buffering-timeouts-and-errors]]).

## Status codes with proxy_cache_valid

The `/valid/` location has `proxy_cache_valid 200 302 10m;` and `proxy_cache_valid 404 1m;`. labapp's `/status/N` answers with status N and no caching headers:

```console runnable
$ for p in /valid/ /valid/status/302 /valid/status/404 /valid/status/500 /valid/status/503 '/valid/cache?max_age=0' '/valid/cookie?theme=dark'; do sh ~/lab/twice "$p"; done
/valid/: 200 MISS, then 200 HIT; app1 served 1 of 2
/valid/status/302: 302 MISS, then 302 HIT; app1 served 1 of 2
/valid/status/404: 404 MISS, then 404 HIT; app1 served 1 of 2
/valid/status/500: 500 MISS, then 500 MISS; app1 served 2 of 2
/valid/status/503: 503 MISS, then 503 MISS; app1 served 2 of 2
/valid/cache?max_age=0: 200 MISS, then 200 MISS; app1 served 2 of 2
/valid/cookie?theme=dark: 200 MISS, then 200 MISS; app1 served 2 of 2
```
<!-- capture: HIT for /valid/, 302 and 404; MISS MISS for 500, 503, max_age=0 and the cookie -->

- **`/valid/`**: the echo with no caching headers is now kept, by the directive.
- **302** and **404** are kept, the 404 for a minute. Caching "not found" for a short time is called **negative caching**: a crawler or a broken link asking for a missing page a thousand times a second costs the back end one request a minute.
- **500** and **503** are not: no line covers them. An error is not something to repeat for ten minutes; the fifth lesson serves an older good copy instead.
- **`max_age=0`**: the back end's header beats the directive. `proxy_cache_valid` only fills in when the back end says nothing.
- **The cookie**: `Set-Cookie` beats it too.

A `proxy_cache_valid` line in a location replaces every one it would inherit, as with `add_header`: a server with `proxy_cache_valid 200 10m;` and a location with only `proxy_cache_valid 404 1m;` caches no 200 answers in that location. In nginx's source, the location's own list is kept whole when it has one, and the server's is used only when it has none.

## Overriding the back end

[`proxy_ignore_headers`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ignore_headers):

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_ignore_headers field ...;` | none | `http`, `server`, `location` |

It "disables processing of certain response header fields from the proxied server". The fields it accepts are "X-Accel-Redirect, X-Accel-Expires, X-Accel-Limit-Rate (1.1.6), X-Accel-Buffering (1.1.6), X-Accel-Charset (1.1.6), Expires, Cache-Control, Set-Cookie (0.8.44), and Vary (1.7.7)". The cache cares about five of them:

| Field | Ignored, it no longer... |
| --- | --- |
| `X-Accel-Expires` | sets the lifetime or forbids caching |
| `Cache-Control` | sets the lifetime or forbids caching (nor allows stale copies, the fifth lesson) |
| `Expires` | sets the lifetime or forbids caching |
| `Set-Cookie` | keeps the response out of the cache |
| `Vary` | splits the entry per request header, or keeps a `Vary: *` response out |

The `/ignore/` location ignores `Cache-Control` and `Expires` and keeps 200 answers ten minutes:

```console runnable
$ for p in '/ignore/cache?max_age=0' '/ignore/headers?Cache-Control=no-store' '/ignore/headers?Expires=Thu,%2001%20Jan%201970%2000:00:00%20GMT'; do sh ~/lab/twice "$p"; done
/ignore/cache?max_age=0: 200 MISS, then 200 HIT; app1 served 1 of 2
/ignore/headers?Cache-Control=no-store: 200 MISS, then 200 HIT; app1 served 1 of 2
/ignore/headers?Expires=Thu,%2001%20Jan%201970%2000:00:00%20GMT: 200 MISS, then 200 HIT; app1 served 1 of 2

$ curl -sS -m 10 -o /dev/null -D - 'http://example.test/ignore/cache?max_age=0' | tr -d '\r' | grep -i -e '^cache-control' -e '^x-cache'
Cache-Control: max-age=0
X-Cache: HIT
```
<!-- capture: MISS HIT 1 for all three; the client still gets Cache-Control: max-age=0 -->

All three are cached ten minutes, even the `no-store`. "Ignored" means ignored for nginx's own decision only: the header still goes to the client, which still sees `max-age=0` and keeps nothing. This is how a site caches pages from an application that sends `no-cache` on everything because its framework does: a short `proxy_cache_valid`, and the headers ignored. The price is that the application can no longer protect a page that must not be shared; the next lesson's `proxy_no_cache` is how the configuration does it instead.

## Watching a copy expire

A copy with `max-age=3`, asked for until it is no longer a HIT:

```console runnable
$ u='http://example.test/cache?max_age=3'; curl -sS -m 10 -o /dev/null -w '%header{x-cache}\n' "$u"; i=0; until s=$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' "$u"); [ "$s" != HIT ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo "$s"; curl -sS -m 10 -o /dev/null -w '%header{x-cache}\n' "$u"
MISS
EXPIRED
HIT
```
<!-- capture: MISS, EXPIRED after about three seconds of HITs, then HIT -->

- **`MISS`**: stored, fresh for 3 seconds.
- The loop asks every quarter second, ten seconds at most, while the answer is `HIT`.
- **`EXPIRED`**: the copy was still on disk but too old. nginx asked app1 and replaced the copy with the new answer.
- **`HIT`**: the new copy, fresh for another 3 seconds.

An expired copy is not deleted when it expires; it stays until `inactive` passes or `max_size` needs the room. That is what lets nginx send it anyway when the back end is down, or ask the back end whether it is still good: the fifth lesson.

## What the client is told

A HIT sends the stored headers again, `Cache-Control: max-age=60` included, and no `Age` header to say how old the copy is: the first lesson saw it. A browser then counts its 60 seconds from the moment it got the copy. A copy nginx stored at second 0 and served at second 59 can be shown by the browser until second 119, nearly twice the lifetime the back end asked for, and a CDN in front of nginx adds its own 60 seconds the same way. RFC 9111 has caches send `Age` for exactly this; nginx's [trac #146](https://trac.nginx.org/nginx/ticket/146), reported against 1.1.18, is still open and asks for it.

Three ways to keep the total in bounds:

- **Different lifetimes in one response**: `s-maxage` or `X-Accel-Expires` for nginx, a short `max-age` for the browser, as above.
- **Rewrite what the client is told** with [`expires`](https://nginx.org/en/docs/http/ngx_http_headers_module.html#expires) ([[serving-static-content]]): `expires 10s;` replaces the value of the back end's `Cache-Control` with `max-age=10` and sets `Expires`. nginx's source reuses the header and overwrites its value, so the client gets one `Cache-Control`, not two. It applies to the same status codes as `add_header` without `always`.
- **Drop it and set your own**: `proxy_hide_header Cache-Control;` and `add_header Cache-Control "max-age=10";`.

None of the three changes how long nginx keeps its copy. `expires`, `add_header` and `proxy_hide_header` change the response on its way out; the cache stored the back end's headers before them, and decided from those.

## The cookie that leaks

The `/shared/` location ignores `Set-Cookie`. labapp's `/cookie?NAME=VALUE` sets the cookie its URL names; picture an application that starts a session for whoever asks for a page. alice asks first:

```console runnable
$ curl -sS -m 10 -o /dev/null -D - 'http://example.test/shared/cookie?session=alice' | tr -d '\r' | grep -i -e '^set-cookie' -e '^x-cache'
Set-Cookie: session=alice; Path=/
X-Cache: MISS

$ curl -sS -m 10 -o /dev/null -D - -b 'session=bob' 'http://example.test/shared/cookie?session=alice' | tr -d '\r' | grep -i -e '^set-cookie' -e '^x-cache'
Set-Cookie: session=alice; Path=/
X-Cache: HIT
```
<!-- capture: MISS with alice's Set-Cookie, then HIT with the same Set-Cookie -->

- **`-b 'session=bob'`**: the second client sends a cookie of its own, as bob's browser would.
- **`HIT` with `Set-Cookie: session=alice`**: the stored response is stored whole, headers included. bob's browser replaces his session with alice's, and bob is now alice to the application.

`proxy_ignore_headers Set-Cookie` alone is never safe. When a page's cookie does not matter to its readers, such as a tracking or a "visited" cookie that an application sets on every page, cache the page and drop the cookie from every answer with `proxy_hide_header Set-Cookie;`, which removes it on the MISS and on every HIT. When the cookie does matter, do not cache the page for that visitor: the next lesson.

```console runnable
$ sudo rm /etc/nginx/conf.d/rules.conf; sudo nginx -s reload; rm -f ~/lab/twice
```

```mistakes
- **Expecting `proxy_cache_valid` to beat the back end.** `Cache-Control`, `Expires` and `X-Accel-Expires` come first; ignore them with `proxy_ignore_headers` if the configuration must decide.
- **No `proxy_cache_valid` for a back end that sends no caching headers.** Nothing is ever stored, and every request is a MISS.
- **`proxy_cache_valid any 10m;`.** Errors are cached too, and a five-second outage is served for ten minutes.
- **A `proxy_cache_valid` in a location, expecting the server's lines to still apply.** The location's lines replace them all.
- **`proxy_ignore_headers Set-Cookie` without `proxy_hide_header Set-Cookie`.** The first visitor's cookie is handed to every later one.
- **Reading `no-cache` as "store, but check each time".** nginx does not store it at all.
- **Setting `expires` to shorten nginx's own copy.** It changes only what the client is told.
- **`proxy_buffering off` in a cached location.** Unbuffered responses are never stored.
```

## Practice

```quiz
id: wc-order
question: "A location has `proxy_cache_valid 200 10m;`, and the back end answers 200 with `Cache-Control: max-age=60`. How long does nginx keep the copy?"
options:
  - "10 minutes"
  - text: "60 seconds"
    correct: true
  - "It is not cached"
  - "10 minutes plus 60 seconds"
explain: "Caching parameters in the response header have higher priority than proxy_cache_valid."
```

```quiz
id: wc-xae
question: "The back end sends `X-Accel-Expires: 300` and `Cache-Control: no-cache`. What happens?"
options:
  - "Not cached: no-cache wins"
  - text: "nginx keeps it 300 seconds, and the client gets Cache-Control: no-cache without the X-Accel-Expires header"
    correct: true
  - "nginx keeps it 300 seconds and the client sees both headers"
  - "nginx refuses the response"
explain: "X-Accel-Expires comes first, and nginx does not pass X-Accel- headers to the client."
```

```quiz
id: wc-valid
question: "Which responses does `proxy_cache_valid 5m;` cache, when the back end sends no caching headers?"
options:
  - "Every response"
  - text: "200, 301 and 302"
    correct: true
  - "200 only"
  - "Every response below 400"
explain: "With only a time, only 200, 301 and 302 are cached; `any` caches every status."
```

```quiz
id: wc-setcookie
question: "A product page is answered with `Cache-Control: max-age=600` and `Set-Cookie: visitor=7f3a`. Is it cached?"
options:
  - "Yes, for 600 seconds"
  - text: "No: a response with Set-Cookie is not cached unless proxy_ignore_headers Set-Cookie is set"
    correct: true
  - "Yes, but without the cookie"
  - "Only if proxy_cache_valid 200 is set"
explain: "And if Set-Cookie is ignored, proxy_hide_header Set-Cookie must keep the stored cookie from reaching other visitors."
```

```quiz
id: wc-private
question: "Which back-end headers keep a response out of nginx's cache? Choose every one."
options:
  - text: "`Cache-Control: private, max-age=600`"
    correct: true
  - text: "`Cache-Control: no-store`"
    correct: true
  - "`Cache-Control: max-age=0, s-maxage=600`"
  - text: "`Expires: Thu, 01 Jan 1970 00:00:00 GMT` alone"
    correct: true
  - "`Cache-Control: public, max-age=600`"
explain: "s-maxage is the shared-cache lifetime and nginx reads it first; public changes nothing."
```

```quiz
id: wc-age
question: "nginx serves a copy stored 50 seconds ago, whose back end sent `Cache-Control: max-age=60`. What does the browser learn about its age?"
options:
  - "nginx sends Age: 50"
  - "nginx rewrites it to max-age=10"
  - text: "Nothing: nginx sends the stored max-age=60 and no Age header, so the browser may keep it 60 more seconds"
    correct: true
  - "nginx sends Expires with the copy's real end"
explain: "nginx sends no Age (trac #146); shorten the browser's lifetime with s-maxage, X-Accel-Expires or expires."
```

```task
id: wc-negative
title: "Keep good answers and not-found answers"
goal: |
  Write `/etc/nginx/conf.d/www.conf`: a cache in `/var/cache/nginx/www` (levels `1:2`, keys zone `www` of 10 MB) and a server for `www.example.test` on port 80 that passes every request to app1 (`127.0.0.1:8081`) through it. app1 sends no caching headers on these pages. Keep 200 answers for 5 minutes and 404 answers for 30 seconds; never cache any other status. Add a header `X-Cache` with the cache status to every answer, errors included. Reload nginx.
hints:
  - "Two `proxy_cache_valid` lines: one for 200, one for 404."
  - "`add_header X-Cache $upstream_cache_status always;`: without `always`, a 404 gets no header."
setup: |
  nlab backends 1
checks:
  - name: "A 404 asked for twice reaches app1 once"
    run: |
      c() { curl -sS -m 10 http://127.0.0.1:8081/count | jq -r .count; }
      u="http://www.example.test/status/404?t=$(date +%s%N)"
      a=$(c); s=$(for i in 1 2; do curl -sS -m 10 -o /dev/null -w '%{http_code} ' "$u"; done); b=$(c)
      echo "${s}| app1 served $((b - a)) of 2"
    expect: "404 404 | app1 served 1 of 2"
    within: 30
  - name: "The cached 404 carries X-Cache: HIT"
    run: |
      u="http://www.example.test/status/404?t=$(date +%s%N)"
      curl -sS -m 10 -o /dev/null "$u"; curl -sS -m 10 -o /dev/null -w '%header{x-cache}' "$u"
    expect: HIT
  - name: "A 500 asked for twice reaches app1 twice"
    run: |
      c() { curl -sS -m 10 http://127.0.0.1:8081/count | jq -r .count; }
      u="http://www.example.test/status/500?t=$(date +%s%N)"
      a=$(c); s=$(for i in 1 2; do curl -sS -m 10 -o /dev/null -w '%{http_code} ' "$u"; done); b=$(c)
      echo "${s}| app1 served $((b - a)) of 2"
    expect: "500 500 | app1 served 2 of 2"
  - name: "A 200 page asked for twice reaches app1 once"
    run: |
      c() { curl -sS -m 10 http://127.0.0.1:8081/count | jq -r .count; }
      u="http://www.example.test/page?t=$(date +%s%N)"
      a=$(c); s=$(for i in 1 2; do curl -sS -m 10 -o /dev/null -w '%{http_code} ' "$u"; done); b=$(c)
      echo "${s}| app1 served $((b - a)) of 2"
    expect: "200 200 | app1 served 1 of 2"
solution: |
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/www levels=1:2 keys_zone=www:10m;

  server {
      listen 80;
      server_name www.example.test;

      location / {
          proxy_cache www;
          proxy_cache_valid 200 5m;
          proxy_cache_valid 404 30s;
          add_header X-Cache $upstream_cache_status always;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: wc-nocookie
title: "Cache the pages, not the cookie"
goal: |
  The setup writes `/etc/nginx/conf.d/shop.conf`: a cached server for `shop.example.test` in front of app1. The shop's application sets a harmless cookie on every page (labapp's `/cookie?NAME=VALUE` stands in for it), and so nothing is ever cached. Change the file so that these pages are cached for the 10 minutes it already sets, and so that no answer, cached or not, ever carries a `Set-Cookie` header. Reload nginx.
hints:
  - "`proxy_ignore_headers Set-Cookie;` lets nginx store the page."
  - "`proxy_hide_header Set-Cookie;` keeps the stored cookie from reaching anyone."
setup: |
  nlab backends 1 > /dev/null
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/shop levels=1:2 keys_zone=shop:10m;

  server {
      listen 80;
      server_name shop.example.test;

      location / {
          proxy_cache shop;
          proxy_cache_valid 200 10m;
          add_header X-Cache $upstream_cache_status always;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t -q && sudo nginx -s reload
checks:
  - name: "A page with a cookie asked for twice reaches app1 once"
    run: |
      c() { curl -sS -m 10 http://127.0.0.1:8081/count | jq -r .count; }
      u="http://shop.example.test/cookie?visited=yes&t=$(date +%s%N)"
      a=$(c); s=$(for i in 1 2; do curl -sS -m 10 -o /dev/null -w '%header{x-cache} ' "$u"; done); b=$(c)
      echo "${s}| app1 served $((b - a)) of 2"
    expect: "MISS HIT | app1 served 1 of 2"
    within: 30
  - name: "Neither the MISS nor the HIT carries Set-Cookie"
    run: |
      u="http://shop.example.test/cookie?visited=yes&t=$(date +%s%N)"
      for i in 1 2; do curl -sS -m 10 -o /dev/null -D - "$u"; done | grep -ci '^set-cookie:'
    expect: "0"
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/shop levels=1:2 keys_zone=shop:10m;

  server {
      listen 80;
      server_name shop.example.test;

      location / {
          proxy_cache shop;
          proxy_cache_valid 200 10m;
          proxy_ignore_headers Set-Cookie;
          proxy_hide_header Set-Cookie;
          add_header X-Cache $upstream_cache_status always;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
