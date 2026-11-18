---
id: cache-control-from-the-origin
title: "Cache-Control from the origin"
summary: "A CDN keeps your responses as long as your origin's headers say, within its own rules. See what Cloudflare and CloudFront do when the origin says nothing, why an add_header next to the application's own Cache-Control sends two headers that caches read differently, how expires and proxy_hide_header give exactly one, and build a per-location policy: pages for the CDN only, private API answers, long-lived assets, no-store on errors through a map on $status, no Set-Cookie on a shared page, and the ETag and Vary headers a CDN revalidates and keys on."
minutes: 35
objectives:
  - "Say what Cloudflare and CloudFront cache when the origin sends no Cache-Control, and how CloudFront's TTL settings bound what the origin asks for"
  - "Tell no-store, no-cache, private, max-age=0, public, s-maxage and immutable apart as a CDN reads them"
  - "Explain why add_header Cache-Control beside the application's header sends two, and replace it with exactly one using expires or proxy_hide_header"
  - "Write a per-location Cache-Control policy, with no-store on error responses through a map on $status and add_header always"
  - "Remove Set-Cookie from a page every visitor shares, and know the ETag, 304 and Vary headers a CDN uses to revalidate and to key its cache"
sources:
  - title: "Cloudflare: Default cache behavior"
    url: https://developers.cloudflare.com/cache/concepts/default-cache-behavior/
  - title: "AWS: Manage how long content stays in the cache (expiration)"
    url: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/Expiration.html
  - title: "RFC 9111: HTTP Caching"
    url: https://www.rfc-editor.org/rfc/rfc9111.html
  - title: "RFC 5861: HTTP Cache-Control Extensions for Stale Content"
    url: https://www.rfc-editor.org/rfc/rfc5861.html
  - title: "nginx: Module ngx_http_headers_module (add_header, expires)"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html
  - title: "nginx: proxy_hide_header"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_hide_header
  - title: "nginx: Module ngx_http_map_module"
    url: https://nginx.org/en/docs/http/ngx_http_map_module.html
  - title: "nginx: Module ngx_http_gzip_module (gzip_vary, gzip_proxied)"
    url: https://nginx.org/en/docs/http/ngx_http_gzip_module.html
  - title: "Microsoft: Azure Front Door HTTP headers (Via)"
    url: https://learn.microsoft.com/en-us/azure/frontdoor/front-door-http-headers-protocol
---

## Who decides how long

A CDN stores your responses by rules you write in response headers. The previous module's lesson on a CDN in front ([[caching-in-depth]]) taught the headers aimed at shared caches, `s-maxage`, `CDN-Cache-Control` and `Surrogate-Control`, and how to purge; [[proxy-caching]] taught nginx's own cache. This lesson is the origin's side: making nginx send the one `Cache-Control` you mean on every response, including the ones you forgot, such as errors.

First, what happens when the origin says nothing, because that is where most surprises come from:

| | Cloudflare | AWS CloudFront |
| --- | --- | --- |
| What is eligible | Only files whose extension is on its default list: "The Cloudflare CDN does not cache HTML or JSON by default." A Cache Rule makes other paths eligible. | Everything its cache behaviour matches. |
| Origin sends no `Cache-Control` or `Expires` | Caches by status: 200, 206 and 301 for 120 minutes, 302 and 303 for 20 minutes, 404 and 410 for 3 minutes, other codes not at all. | Caches for the default TTL: 24 hours "If you opt out of using a cache policy", else the policy's default. |
| Origin sends `max-age` | Uses it ("If both max-age and an Expires header are set, max-age will be used"). | Uses it, clamped between the policy's minimum and maximum TTL. |
| Origin sends `no-cache`, `no-store` or `private` | Does not cache, and neither for `max-age=0`, for a response with `Set-Cookie`, or for a method other than GET. | Respects them when the minimum TTL is 0; with a minimum above 0, "CloudFront caches the object for the value of the CloudFront minimum TTL." |

Two lessons from that table. A silent origin is not "no caching": Cloudflare keeps a 404 for three minutes and CloudFront keeps a page for a day. And every CDN lets its own settings override the origin (Cloudflare's Cache Rules and Edge Cache TTL, CloudFront's minimum and maximum TTL), so a header that looks ignored may be overruled by a setting in the CDN's console, the first place to look.

The `Cache-Control` directives a CDN acts on, in its terms ([RFC 9111](https://www.rfc-editor.org/rfc/rfc9111.html)):

| Directive | Meaning for the CDN | Meaning for the browser |
| --- | --- | --- |
| `no-store` | Do not keep it at all. | Do not keep it at all. |
| `no-cache` | Keep it, but ask the origin before every use. Cloudflare treats it as not cacheable. | The same: revalidate before each use. |
| `private` | Not for shared caches: do not keep it. | May keep it. |
| `max-age=0` | Stale at once; Cloudflare does not cache it. | Revalidate before each use. |
| `public` | May keep it, even where it would not by default (a response to a request with `Authorization`). | May keep it. |
| `max-age=N` | Fresh for N seconds, unless `s-maxage` says otherwise. | Fresh for N seconds. |
| `s-maxage=N` | Fresh for N seconds; overrides `max-age` for shared caches only. | Ignored. |
| `immutable` | Nothing beyond its `max-age`. | Do not revalidate while fresh, even on reload. |
| `stale-while-revalidate=N`, `stale-if-error=N` | Serve a stale copy for N more seconds while refetching in the background, or while the origin fails ([RFC 5861](https://www.rfc-editor.org/rfc/rfc5861.html)). CloudFront honours both; Cloudflare's handling of the first is in [[caching-in-depth]]. | The same, where the browser supports them. |

`public, max-age=0, s-maxage=60` is therefore a common answer for a page: browsers ask again every time, the CDN serves it for a minute, and a deploy is visible everywhere a minute later at most.

## Two headers instead of one

The lab origin for this lesson is a server for `shop.example.test` on port 80 in front of one labapp, whose `/cache?max_age=N` answers with `Cache-Control: max-age=N`, standing for an application that sets its own header.

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

A first try at a policy: the application says 5 seconds, and the origin wants 60, so it adds its header.

```sh runnable
sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;

    location / {
        proxy_pass http://127.0.0.1:8081;
        proxy_set_header Host $host;
        add_header Cache-Control "public, max-age=60";
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 10 -D - -o /dev/null 'http://shop.example.test/cache?max_age=5' 2>/dev/null | grep -q 'public' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -D - -o /dev/null 'http://shop.example.test/cache?max_age=5' | grep -i '^cache-control'
Cache-Control: max-age=5
Cache-Control: public, max-age=60
```
<!-- capture: two Cache-Control lines, the application's first -->

- **`-D -`** writes the response headers to standard output, and **`-o /dev/null`** throws the body away; `grep -i` keeps the `Cache-Control` lines whatever their case.
- The first line is the application's, passed through by `proxy_pass`. The second is nginx's: [`add_header`](https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_header) adds a header, it does not replace one. For `Cache-Control` nginx always adds another line.

Two `Cache-Control` lines are one list to a cache, `max-age=5, public, max-age=60`, with `max-age` twice. RFC 9111 says what to do with a directive given twice: "either the first occurrence should be used or the response should be considered stale". So one CDN keeps the page 5 seconds, another not at all, and none keeps it 60. The fix is to send exactly one header, and nginx has two ways.

**`expires`** rewrites the header that is there:

| Syntax | Default | Context |
| --- | --- | --- |
| `expires [modified] time \| epoch \| max \| off;` | `expires off;` | `http`, `server`, `location`, `if` in location |

`expires 60s;` sets `Expires` to now plus 60 seconds and `Cache-Control: max-age=60`. If the response already has `Cache-Control`, nginx keeps one such header and overwrites its value, dropping the others. A negative time sends `Cache-Control: no-cache`, `epoch` sends an `Expires` in 1970 with `no-cache`, and `max` sends a date in 2037 and `max-age=315360000`, ten years. It only ever writes `max-age` or `no-cache`, so it cannot say `public`, `s-maxage` or `immutable`. Like `add_header` without `always`, it applies to 200, 201, 204, 206, 301, 302, 303, 304, 307 and 308 only.

**`proxy_hide_header Cache-Control;` with `add_header`** drops the application's header and sends yours, any value you like:

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_hide_header field;` | none (`Date`, `Server`, `X-Pad` and `X-Accel-...` are hidden anyway) | `http`, `server`, `location` |

```sh runnable
sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;

    location / {
        proxy_pass http://127.0.0.1:8081;
        proxy_set_header Host $host;
        expires 60s;
    }

    location /hidden/ {
        proxy_pass http://127.0.0.1:8081/;
        proxy_set_header Host $host;
        proxy_hide_header Cache-Control;
        add_header Cache-Control "public, max-age=0, s-maxage=60";
    }
}
EOF
```

`proxy_pass http://127.0.0.1:8081/;` with a URI part replaces the matched `/hidden/` with `/`, so `/hidden/cache?max_age=5` reaches the application as `/cache?max_age=5` ([[reverse-proxy-basics]]).

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 10 -D - -o /dev/null 'http://shop.example.test/cache?max_age=5' 2>/dev/null | grep -qi '^expires' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for u in /cache?max_age=5 /hidden/cache?max_age=5; do echo "== $u"; curl -sS -m 10 -D - -o /dev/null "http://shop.example.test$u" | grep -i -e '^cache-control' -e '^expires'; done
== /cache?max_age=5
Cache-Control: max-age=60
Expires: Wed, 18 Nov 2026 10:21:41 GMT
== /hidden/cache?max_age=5
Cache-Control: public, max-age=0, s-maxage=60
```
<!-- capture: one Cache-Control line each, max-age=60 with an Expires a minute ahead, then the hidden one with the full value -->

One header each time. `expires` is the short form when a `max-age` is all you need; the hide-and-add pair is the general one, and the rest of this lesson uses it.

Two inheritance rules from [[headers-and-cors]] apply to both directives: a location with any `add_header` of its own drops the ones from the server level (unless `add_header_inherit merge;`, since 1.29.3), and a location with any `proxy_hide_header` of its own drops the server level's `proxy_hide_header` list too, keeping only nginx's built-in hidden headers. Each location that has its own policy repeats what it needs.

## A policy per location

An origin behind a CDN usually has three kinds of answers:

- **Pages** that every visitor gets the same: `public, max-age=0, s-maxage=60`, cached by the CDN for a minute and revalidated by browsers.
- **Personal answers**, an API with a session: `private, no-store`, never in the CDN.
- **Assets** whose file name changes with their content (`app.3f9c2a.css`, produced by a build step): `public, max-age=31536000, immutable`, a year, never revalidated, because a new version gets a new name.

And one more kind every origin has, often forgotten: **errors**. A 404 or a 500 with no `Cache-Control` is cached by Cloudflare for 3 minutes (404) or not at all (500), and by CloudFront for its default TTL. An error with the assets' one-year header would be worse. The rule that is safe everywhere: errors get `no-store`. `add_header` without `always` does not touch a 404, so the policy needs `always`, and a value that depends on the status. A [`map`](https://nginx.org/en/docs/http/ngx_http_map_module.html) on `$status` gives one:

```sh runnable
mkdir -p ~/lab/site/assets
printf 'body { color: #333; margin: 0 auto; }\n' > ~/lab/site/assets/app.css

sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
map $status $page_cc {
    200      "public, max-age=0, s-maxage=60";
    304      "public, max-age=0, s-maxage=60";
    default  "no-store";
}

map $status $asset_cc {
    200      "public, max-age=31536000, immutable";
    304      "public, max-age=31536000, immutable";
    default  "no-store";
}

server {
    listen 80;
    server_name shop.example.test;
    root /home/learner/lab/site;

    location / {
        proxy_pass http://127.0.0.1:8081;
        proxy_set_header Host $host;
        proxy_hide_header Cache-Control;
        add_header Cache-Control $page_cc always;
    }

    location /api/ {
        proxy_pass http://127.0.0.1:8081;
        proxy_set_header Host $host;
        proxy_hide_header Cache-Control;
        add_header Cache-Control "private, no-store" always;
    }

    location /assets/ {
        add_header Cache-Control $asset_cc always;
    }
}
EOF
```

- **`map $status $page_cc { ... }`**: `$status` is the response's status code as three digits. A `map` is evaluated when its variable is first read, and `add_header` reads it while the response headers are being sent, when the status is known. 200 and 304 get the page policy, everything else `no-store`.
- **304 in the map** matters: when the CDN revalidates with `If-None-Match` and gets 304 Not Modified, it updates the stored copy's headers from the 304. A 304 saying `no-store` would throw away a good copy.
- **`add_header Cache-Control $page_cc always;`**: `always` (1.7.5) adds the header to every status, 404 and 500 included, so the map's `default` reaches errors.
- **`root /home/learner/lab/site;`** at server level and an empty-bodied `location /assets/ { ... }` serve `~/lab/site/assets/` as static files ([[serving-static-content]]); `~/lab` is readable by the workers.
- **`/api/`** is fixed: whatever the status, `private, no-store`.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 10 -D - -o /dev/null http://shop.example.test/assets/app.css 2>/dev/null | grep -q immutable || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for u in '/cache?max_age=5' /status/404 /status/500 /api/me /assets/app.css /assets/missing.css; do printf '%-18s %s  ' "$u" "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' "http://shop.example.test$u")"; curl -sS -m 10 -D - -o /dev/null "http://shop.example.test$u" | tr -d '\r' | grep -i '^cache-control' | paste -sd ' ' -; done
/cache?max_age=5   200  Cache-Control: public, max-age=0, s-maxage=60
/status/404        404  Cache-Control: no-store
/status/500        500  Cache-Control: no-store
/api/me            200  Cache-Control: private, no-store
/assets/app.css    200  Cache-Control: public, max-age=31536000, immutable
/assets/missing.css 404  Cache-Control: no-store
```
<!-- capture: exactly one Cache-Control per line with these values -->

The loop asks each URL twice, once for the status and once for the headers; `paste -sd ' ' -` joins the header lines into one, so two headers would show on one line. labapp's `/status/N` answers with status N, and `/api/me` is any other path, which labapp echoes with 200. Every answer has exactly one `Cache-Control`, the errors included.

## Set-Cookie on a shared page

Cloudflare does not cache a response that carries `Set-Cookie`, and every CDN that does cache one risks handing one visitor's cookie to the next. Frameworks often set a session cookie on every response, pages that are the same for everyone included, which quietly makes the CDN pass every request to the origin. labapp's `/cookie?NAME=VALUE` answers with such a header, standing for that page.

```console runnable
$ curl -sS -m 10 -D - -o /dev/null 'http://shop.example.test/cookie?session=s-41' | tr -d '\r' | grep -i -e '^set-cookie' -e '^cache-control'
Set-Cookie: session=s-41; Path=/
Cache-Control: public, max-age=0, s-maxage=60
```
<!-- capture: the Set-Cookie line and the page policy -->

The response says "cache me for a minute" and "here is your session" at once. If a page is truly the same for everyone, the origin can remove the cookie for it:

```nginx
location = /cookie {
    proxy_pass http://127.0.0.1:8081;
    proxy_set_header Host $host;
    proxy_hide_header Cache-Control;
    proxy_hide_header Set-Cookie;
    add_header Cache-Control $page_cc always;
}
```

`proxy_hide_header Set-Cookie;` keeps the application's cookie from reaching the CDN for this one location; the location repeats `proxy_hide_header Cache-Control` because its own list replaces the server's. If the page needs the session, it is not the same for everyone and belongs with `private`. The opposite fix lives on the CDN: a cache rule that ignores `Set-Cookie` caches the cookie with the page, which is how sessions leak between visitors ([[proxy-caching]] shows the same leak in nginx's own cache).

## Validators and Vary

When a cached copy goes stale, a CDN does not have to fetch it whole again: it revalidates, sending `If-None-Match` with the copy's `ETag`, or `If-Modified-Since` with its `Last-Modified`, and a 304 renews the copy. nginx sends both for static files:

```console runnable
$ etag=$(curl -sS -m 10 -D - -o /dev/null http://shop.example.test/assets/app.css | tr -d '\r' | sed -n 's/^ETag: //p'); echo "$etag"; curl -sS -m 10 -D - -o /dev/null -H "If-None-Match: $etag" http://shop.example.test/assets/app.css | tr -d '\r' | grep -i -e '^HTTP' -e '^cache-control'
"6738a1b2-26"
HTTP/1.1 304 Not Modified
Cache-Control: public, max-age=31536000, immutable
```
<!-- capture: an ETag of hex-hex form (it varies), then a 304 that carries the asset policy -->

nginx's static `ETag` is the file's modification time and size in hex. The 304 carries the asset policy, thanks to `304` in the map. A proxied page has an `ETag` only if the application sends one; without validators, every revalidation is a full fetch.

`Vary` names request headers that change the response, and a CDN adds their values to its cache key, or for some headers refuses to cache. The one an origin should send is `Vary: Accept-Encoding` on compressed types, so that a client without gzip is not given a gzipped copy; `gzip_vary on;` adds it whenever gzip is on and the response type and length qualify, compressed or not ([[compression-and-response-filters]]; [[caching-in-depth]] covers `Vary` and cookies). Two CDN-specific details:

- **`gzip_proxied`** is `off` by default, which means nginx does not compress a response to a request carrying `Via`. Some CDNs send `Via` to the origin, Azure Front Door for one (`Via: 1.1 Azure`), so nginx sends them uncompressed bytes. Most CDNs compress at the edge anyway; if you want nginx to do it, `gzip_proxied any;`.
- **A compressed response's `ETag` is weak**: nginx turns `"6738a1b2-26"` into `W/"6738a1b2-26"` when it gzips, because the bytes are no longer the file's. Revalidation still works, since `If-None-Match` compares weakly.

```mistakes
- **`add_header Cache-Control` beside an application that sends its own.** Two headers, read as the first or as stale. Hide the application's with `proxy_hide_header Cache-Control`, or use `expires`.
- **A policy without `always`.** Errors go out with no `Cache-Control`, and the CDN applies its defaults: Cloudflare keeps a 404 for 3 minutes.
- **`no-store` on 304 responses.** A revalidation then throws the stored copy away. Map 304 to the same value as 200.
- **A location-level `proxy_hide_header` that forgets the server's.** It replaces the list; repeat what the location needs.
- **`Set-Cookie` on a page meant for the CDN.** Cloudflare will not cache it; a CDN told to ignore the cookie hands one visitor's session to the next.
- **Looking only at the origin's headers.** CDN settings (minimum TTLs, Cache Rules) can overrule them; check the CDN's configuration too.
```

## Practice

```quiz
id: cc-silent
question: "The origin sends a 404 with no Cache-Control and no Expires, for a file type Cloudflare caches by default. What does Cloudflare do?"
options:
  - "Never caches it, because it is an error"
  - text: "Caches it for 3 minutes, its default edge TTL for 404 and 410"
    correct: true
  - "Caches it for 120 minutes"
  - "Caches it for 24 hours"
explain: "Without headers, Cloudflare caches by status: 200, 206 and 301 for 120 minutes, 302 and 303 for 20, 404 and 410 for 3."
```

```quiz
id: cc-two
question: "The application sends `Cache-Control: max-age=5` and nginx has `add_header Cache-Control \"public, max-age=60\";`. What does a cache receive?"
options:
  - "`Cache-Control: public, max-age=60` only"
  - text: "Two Cache-Control lines, which caches read as one list with max-age twice: the first value or stale"
    correct: true
  - "`Cache-Control: max-age=5` only"
  - "nginx refuses the configuration"
explain: "`add_header` adds; for Cache-Control it always adds another line."
```

```quiz
id: cc-expires
question: "What can `expires 60s;` not express?"
options:
  - "A lifetime of 60 seconds"
  - "An Expires date"
  - text: "`public`, `s-maxage` or `immutable`: it only writes max-age or no-cache"
    correct: true
  - "Replacing the application's Cache-Control"
explain: "For anything beyond max-age, hide the application's header and add your own."
```

```quiz
id: cc-map
question: "Why does the policy map 304 to the same value as 200?"
options:
  - "Because nginx cannot send 304 with add_header"
  - text: "Because a cache updates its stored copy's headers from a 304, and a 304 saying no-store would discard a good copy"
    correct: true
  - "Because 304 responses carry the full body"
  - "Because the CDN never sends conditional requests"
explain: "Revalidation renews the copy with the 304's headers."
```

```quiz
id: cc-private
question: "Which Cache-Control value keeps a personal API answer out of every CDN but lets nothing be stored at all?"
options:
  - "`public, max-age=0`"
  - "`no-cache`"
  - text: "`private, no-store`"
    correct: true
  - "`s-maxage=0`"
explain: "`private` excludes shared caches and `no-store` excludes every cache; Cloudflare also skips `no-cache` and `max-age=0`, but they allow storing."
```

```quiz
id: cc-cookie
question: "A page that is the same for everyone carries `Set-Cookie` from the framework. What does Cloudflare do with it by default?"
options:
  - "Caches it and strips the cookie"
  - "Caches it with the cookie"
  - text: "Does not cache it"
    correct: true
  - "Rejects the response"
explain: "Remove the cookie at the origin with `proxy_hide_header Set-Cookie` if the page truly needs none."
```

```task
id: cc-policy
title: One Cache-Control per answer
goal: |
  The setup starts app1 and writes `/etc/nginx/conf.d/shop.conf`: `shop.example.test` on port 80 proxies to it with a server-level `add_header Cache-Control "public, max-age=60";`, and serves `/assets/` from `/home/learner/lab/site`. Rewrite the file so that every answer has exactly one `Cache-Control`:
  - proxied pages answering 200 or 304 (labapp's `/cache?max_age=5` stands for one; it sends its own header): `public, max-age=0, s-maxage=60`;
  - any proxied answer with another status (`/status/404`): `no-store`;
  - `/assets/` files answering 200 or 304: `public, max-age=31536000, immutable`; a missing asset: `no-store`;
  - `/cookie?session=s-41` keeps the page policy but carries no `Set-Cookie`.
  Reload.
setup: |
  ss -Hltn '( sport = :8081 )' | grep -q . || nlab backends 1 > /dev/null
  mkdir -p /home/learner/lab/site/assets
  printf 'body { color: #333; margin: 0 auto; }\n' > /home/learner/lab/site/assets/app.css
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      root /home/learner/lab/site;
      add_header Cache-Control "public, max-age=60";

      location / {
          proxy_pass http://127.0.0.1:8081;
          proxy_set_header Host $host;
      }

      location /assets/ {
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "`proxy_hide_header Cache-Control;` removes the application's header; your `add_header` is then the only one."
  - "Two `map $status` blocks give a value for 200 and 304 and `no-store` by default; `add_header ... always` reaches the errors."
  - "A `location = /cookie` with its own `proxy_hide_header` lines must repeat `Cache-Control` there, because a location's list replaces the server's."
checks:
  - name: a page has one Cache-Control with the page policy
    run: |
      curl -sS -m 10 -D - -o /dev/null 'http://shop.example.test/cache?max_age=5' 2>&1 | tr -d '\r' | tr 'A-Z' 'a-z' | grep '^cache-control' || echo "no cache-control header"
    expect: "cache-control: public, max-age=0, s-maxage=60"
    within: 30
  - name: a proxied error says no-store
    run: |
      curl -sS -m 10 -D - -o /dev/null http://shop.example.test/status/404 2>&1 | tr -d '\r' | tr 'A-Z' 'a-z' | grep '^cache-control' || echo "no cache-control header"
    expect: "cache-control: no-store"
  - name: an asset is immutable for a year
    run: |
      curl -sS -m 10 -D - -o /dev/null http://shop.example.test/assets/app.css 2>&1 | tr -d '\r' | tr 'A-Z' 'a-z' | grep '^cache-control' || echo "no cache-control header"
    expect: "cache-control: public, max-age=31536000, immutable"
  - name: a missing asset says no-store
    run: |
      curl -sS -m 10 -D - -o /dev/null http://shop.example.test/assets/missing.css 2>&1 | tr -d '\r' | tr 'A-Z' 'a-z' | grep '^cache-control' || echo "no cache-control header"
    expect: "cache-control: no-store"
  - name: the shared page carries no Set-Cookie
    run: |
      curl -sS -m 10 -D - -o /dev/null 'http://shop.example.test/cookie?session=s-41' 2>&1 | tr -d '\r' | tr 'A-Z' 'a-z' | grep -e '^cache-control' -e '^set-cookie' || echo "no headers"
    expect: "cache-control: public, max-age=0, s-maxage=60"
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  map $status $page_cc {
      200      "public, max-age=0, s-maxage=60";
      304      "public, max-age=0, s-maxage=60";
      default  "no-store";
  }

  map $status $asset_cc {
      200      "public, max-age=31536000, immutable";
      304      "public, max-age=31536000, immutable";
      default  "no-store";
  }

  server {
      listen 80;
      server_name shop.example.test;
      root /home/learner/lab/site;

      location / {
          proxy_pass http://127.0.0.1:8081;
          proxy_set_header Host $host;
          proxy_hide_header Cache-Control;
          add_header Cache-Control $page_cc always;
      }

      location = /cookie {
          proxy_pass http://127.0.0.1:8081;
          proxy_set_header Host $host;
          proxy_hide_header Cache-Control;
          proxy_hide_header Set-Cookie;
          add_header Cache-Control $page_cc always;
      }

      location /assets/ {
          add_header Cache-Control $asset_cc always;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
