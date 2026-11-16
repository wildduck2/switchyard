---
id: vary-and-cookies
title: "Vary and cookies"
summary: "A key names one URL, but a back end can answer one URL differently for different clients. Vary tells a cache which request headers make the difference, and nginx keeps one file per variant: see a Vary: Accept-Language answer stored three times under one key, see why Vary on User-Agent or Cookie fills a cache with copies, and normalise the header with a map instead. Then the request's cookies: send the back end only the cookie that changes the page, key on it, let logged-in visitors past the cache with all their cookies, and log why an answer is never stored."
minutes: 40
objectives:
  - "Show one URL stored as one cache file per `Accept-Language`, and find every variant by its KEY line"
  - "Explain why `Vary: User-Agent`, `Vary: Cookie` or a raw `Accept-Encoding` multiplies entries, and why a `Vary` over 128 bytes is never stored"
  - "Normalise a request header with a `map`, put it in the key, send it to the back end and ignore the back end's `Vary` with `proxy_ignore_headers`"
  - "Send the back end only the cookie that changes the page, key on it, and pass every cookie to visitors with a session"
  - "Log the upstream headers that keep an answer out of the cache"
sources:
  - title: "nginx: proxy_cache_valid (the response header fields that change caching, Vary since 1.7.7)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_valid
  - title: "nginx: proxy_ignore_headers"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ignore_headers
  - title: "nginx: proxy_set_header (an empty value is not passed)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_set_header
  - title: "nginx source: src/http/ngx_http_file_cache.c (the variant hash and the secondary file)"
    url: https://raw.githubusercontent.com/nginx/nginx/master/src/http/ngx_http_file_cache.c
  - title: "nginx source: src/http/ngx_http_upstream.c (Vary processing)"
    url: https://raw.githubusercontent.com/nginx/nginx/master/src/http/ngx_http_upstream.c
  - title: "nginx source: src/http/ngx_http_cache.h (NGX_HTTP_CACHE_VARY_LEN)"
    url: https://raw.githubusercontent.com/nginx/nginx/master/src/http/ngx_http_cache.h
  - title: "RFC 9111, HTTP Caching, section 4.1 (calculating cache keys with Vary)"
    url: https://www.rfc-editor.org/rfc/rfc9111.html
  - title: "Cloudflare: Cache-Control (Vary at the CDN)"
    url: https://developers.cloudflare.com/cache/concepts/cache-control/
---

## One URL, several answers

A cache key names one response. But a back end may answer the same URL in French for one client and in English for another, compressed for one and plain for another. The back end says so with a **`Vary`** response header: `Vary: Accept-Language` means "this answer was chosen by the request's `Accept-Language`; give it only to requests with the same one". RFC 9111 (section 4.1) lets a cache reuse a stored response only when every header that `Vary` names matches the request that stored it.

[[proxy-caching]] said that nginx honours `Vary` since 1.7.7, and that `Vary: *` is never stored. This lesson looks at what `Vary` does to the cache on disk. Start app1 and a plain cache:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/vary.conf > /dev/null <<'EOF'
proxy_cache_path /var/cache/nginx/lab levels=1:2 keys_zone=lab:10m inactive=10m;

server {
    listen 80;
    server_name example.test;

    location / {
        proxy_cache lab;
        add_header X-Cache $upstream_cache_status;
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

This is [[proxy-caching]]'s first cache: one zone, the default key, an `X-Cache` header with the status.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ -n "$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' http://example.test/health 2>/dev/null)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -D - -H 'Accept-Language: en' 'http://example.test/headers?Vary=Accept-Language&Cache-Control=max-age%3D300' | tr -d '\r'
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 11:00:02 GMT
Content-Type: application/json
Content-Length: 84
Connection: keep-alive
X-App: app1
Vary: Accept-Language
Cache-Control: max-age=300
X-Cache: MISS

{"app": "app1", "set": {"Vary": "Accept-Language", "Cache-Control": "max-age=300"}}
```
<!-- capture: the header lines and their order; Vary and Cache-Control as set; MISS -->

- The loop waits, ten seconds at most, until `example.test` answers with an `X-Cache` header, that is until the new workers serve it.
- **`/headers?NAME=VALUE`**: app1 answers with every pair of the query string as a response header, and lists them in the body. **`%3D`** is a percent-encoded `=`, so `Cache-Control=max-age%3D300` sets `Cache-Control: max-age=300`.
- **`-H 'Accept-Language: en'`** sends that request header.
- **`Vary: Accept-Language`**: the answer depends on the request's language, says app1. It does not really (its body is the same), but nginx cannot know that, and must believe it.
- **`Cache-Control: max-age=300`**: may be kept 5 minutes, so nginx stored it: `MISS`.

Now the same URL in more languages:

```console runnable
$ for l in en fr en fr de; do printf '%s %s\n' "$l" "$(curl -sS -m 10 -o /dev/null -H "Accept-Language: $l" -w '%header{x-cache}' 'http://example.test/headers?Vary=Accept-Language&Cache-Control=max-age%3D300')"; done
en HIT
fr MISS
en HIT
fr HIT
de MISS
```
<!-- capture: en HIT, fr MISS, en HIT, fr HIT, de MISS -->

- **`printf '%s %s\n' "$l" "$(...)"`** prints the language and the status curl wrote with `-w`.
- **`fr MISS`**: the same URL, but a different `Accept-Language`, so the stored English answer did not match. nginx asked app1 and stored the French one beside it.
- **`fr HIT`**, **`en HIT`**: each language now has its own copy; **`de MISS`** makes a third.

On disk, one URL is now three files:

```console runnable
$ k='http://127.0.0.1:8081/headers?Vary=Accept-Language&Cache-Control=max-age%3D300'; sudo grep -a -r -l -x -F "KEY: $k" /var/cache/nginx/lab; printf '%s' "$k" | md5sum
/var/cache/nginx/lab/c/8e/0f5e0c8f8b3b2a7d1c6e4a9b2d7f18ec
/var/cache/nginx/lab/3/a1/7d29c4b1e6f0a5d8c3b2e9f4a1d6c5a3
/var/cache/nginx/lab/9/50/e4b8a2c6d0f1e3a5b7c9d2f4a6e8b950
0f5e0c8f8b3b2a7d1c6e4a9b2d7f18ec  -
```
<!-- capture: three files with that KEY line; the MD5 of the key equals the name of exactly one of them (the hex here are placeholders) -->

- **`k=...`**: the default key, `$scheme$proxy_host$request_uri`, as [[proxy-caching]] built it.
- **`grep -a -r -l -x -F "KEY: $k"`**: `-a` reads the binary cache files as text, `-r` reads every file under the directory, `-l` prints the names of the files that match, `-x` matches whole lines only, and `-F` takes the pattern as a fixed string, so `?` and `.` are not read as regular expression characters.
- **Three files, one `KEY` line**: every variant carries the full key.
- **One name is the key's MD5**: `printf '%s' "$k" | md5sum` prints it. The first variant stored, English here, lives under the key's own name. In nginx's source, when a request's headers do not match the variant in that file, the worker computes a **variant hash**, an MD5 of the key's MD5 followed by each header that `Vary` names, with its value in this request, and looks for a second file named by that hash. French and German live there.

That last point matters in the fifth lesson: deleting the file named by the key's MD5 removes one variant, not all of them. The `KEY` line finds them all.

## What multiplies a cache

Every distinct value of every header in `Vary` makes another copy. That is right for a handful of languages, and a disaster for headers with many values:

- **`Vary: User-Agent`**: browsers send thousands of different User-Agent strings, one per make, version and platform. Each one gets its own copy, the hit ratio falls to almost nothing, and the cache fills with identical bodies.
- **`Vary: Accept-Encoding`** with the raw header: browsers of different makes and versions send different lists, such as `gzip, deflate, br, zstd` and `gzip, deflate, br`, and each list is a variant, though the back end sends one of two bodies, compressed or not. A back end that compresses sends exactly this header, as `gzip_vary` did in [[compression-and-response-filters]].
- **`Vary: Cookie`**: one copy per visitor, since every visitor's cookies differ. That is no cache at all.

One more limit comes from nginx's source: the `Vary` value is kept in the cache file's fixed header, which has room for 128 bytes (`NGX_HTTP_CACHE_VARY_LEN`). A response whose `Vary` is longer, a long list of header names, is not stored, like one with `Vary: *`.

CDNs face the same problem and cut it short: Cloudflare ignores `Vary` by default, except `Vary: accept-encoding` and the cases its rules turn on. A `Vary` that works through nginx may not split anything one layer further out.

## Normalise, then ignore Vary

The cure for a header with many values is to reduce it to the few values that change the answer, and use that in the key instead of `Vary`. For languages: French, German, and English for everything else.

```sh runnable
sudo tee /etc/nginx/conf.d/vary.conf > /dev/null <<'EOF'
proxy_cache_path /var/cache/nginx/lab levels=1:2 keys_zone=lab:10m inactive=10m;

map $http_accept_language $lang {
    default  en;
    ~*^fr    fr;
    ~*^de    de;
}

server {
    listen 80;
    server_name example.test;

    location / {
        proxy_cache lab;
        proxy_cache_key "$scheme://$host$request_uri lang=$lang";
        proxy_set_header Accept-Language $lang;
        proxy_ignore_headers Vary;
        add_header X-Cache $upstream_cache_status;
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

- **`map $http_accept_language $lang`**: `$lang` is `fr` when the request's `Accept-Language` starts with `fr` (`~*` is a case-insensitive regular expression, `^` its start), `de` for `de`, and `en` for anything else, an empty header included. [[variables-and-maps]] built maps like this one.
- **`proxy_cache_key "... lang=$lang"`**: the language is now part of the key, so each language is its own entry, found directly by its own MD5.
- **`proxy_set_header Accept-Language $lang;`**: app1 is told the normalised value, so the answer it makes always matches the key it is stored under. Without it, a request with `fr-CH` and one with `fr` would share a key but could get different answers from a back end that reads the full header.
- **`proxy_ignore_headers Vary;`** (1.7.7): nginx no longer looks at app1's `Vary` when it caches. The header itself still goes to the client unchanged, which is right: a browser, or a CDN that honours `Vary`, does not know about the map.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -H 'Accept-Language: de-AT' http://example.test/ 2>/dev/null | jq -e '.headers["Accept-Language"] == "de"' > /dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for l in 'fr-CH, fr;q=0.9, en;q=0.8' fr de-DE ja en-GB; do printf '%-26s %s\n' "$l" "$(curl -sS -m 10 -o /dev/null -H "Accept-Language: $l" -w '%header{x-cache}' 'http://example.test/headers?Vary=Accept-Language&Cache-Control=max-age%3D300')"; done
fr-CH, fr;q=0.9, en;q=0.8  MISS
fr                         HIT
de-DE                      MISS
ja                         MISS
en-GB                      HIT
```
<!-- capture: MISS, HIT, MISS, MISS, HIT -->

- The readiness loop asks for `/`, which app1 answers with the request headers it received, until `jq -e` finds `Accept-Language` equal to `de`: proof that the new configuration serves, and that app1 sees the normalised value. `-e` makes `jq` exit with an error when the result is false.
- **`printf '%-26s'`** pads the language to 26 characters, left-aligned, so the statuses line up.
- **`fr` after `fr-CH, ...`: HIT**, one entry for both. **`en-GB` after `ja`: HIT**, both are `en`. Five requests, three entries, and the number of entries can never grow past three per URL.

The same three lines tame `Accept-Encoding`: a `map` to `gzip` or nothing, the result in the key and in the request, and `proxy_ignore_headers Vary`.

## Cookies that change the page

[[proxy-caching]] covered the response side: a response with `Set-Cookie` is not stored, `proxy_ignore_headers Set-Cookie` needs `proxy_hide_header Set-Cookie` beside it, and requests with a session cookie or `Authorization` skip the cache with `proxy_cache_bypass` and `proxy_no_cache`. This section is about the request's `Cookie` header.

A browser sends every cookie of the site with every request: a session when someone is logged in, a choice such as a theme or a currency, and the cookies that analytics scripts set, such as `_ga`. The default key holds none of them. That is right for `_ga`, wrong for a theme the page depends on, and dangerous if the back end personalises a page by a cookie the key does not hold: the cache then stores one visitor's page under everyone's key.

The cure is the one of the last section, applied to one cookie: reduce it to known values, put it in the key, and send the back end **only** that cookie, so the answer cannot depend on anything else. A visitor with a session is the exception: they skip the cache, and their request goes on with every cookie.

```sh runnable
sudo tee /etc/nginx/conf.d/theme.conf > /dev/null <<'EOF'
map $cookie_theme $theme {
    default  light;
    dark     dark;
}

map $cookie_session $backend_cookie {
    ""       "theme=$theme";
    default  $http_cookie;
}

map $upstream_http_set_cookie $sets_cookie {
    ""       no;
    default  yes;
}

log_format cachewhy '$upstream_cache_status "$request" cookie=$sets_cookie '
                    'cc="$upstream_http_cache_control" vary="$upstream_http_vary"';

server {
    listen 80;
    server_name www.example.test;
    access_log /var/log/nginx/cachewhy.log cachewhy;

    location / {
        proxy_cache lab;
        proxy_cache_key "$scheme://$host$request_uri theme=$theme";
        proxy_cache_bypass $cookie_session;
        proxy_no_cache $cookie_session;
        proxy_set_header Cookie $backend_cookie;
        add_header X-Cache $upstream_cache_status;
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

- **`map $cookie_theme $theme`**: `$cookie_theme` is the value of the request's `theme` cookie. `dark` stays `dark`; anything else, no cookie included, becomes `light`. Two values, so two entries per URL at most, whatever clients send.
- **`map $cookie_session $backend_cookie`**: without a `session` cookie (the empty string `""` matches an empty value), the back end gets `theme=` and the theme, nothing else; with one, it gets **`$http_cookie`**, the request's whole `Cookie` header. A map's value may hold a variable since 0.9.0, and text with variables since 1.11.0.
- **`map $upstream_http_set_cookie $sets_cookie`** and **`log_format cachewhy`**: a log line with the cache status and three headers of app1's answer. `$upstream_http_NAME` is a response header from the back end; `Set-Cookie` is logged only as `yes` or `no`, since its value is a secret.
- **`proxy_cache lab;`**: the zone declared in `vary.conf`, which stays loaded. A zone is shared by everything that names it.
- **`proxy_cache_key "... theme=$theme"`**: one entry per URL and theme.
- **`proxy_cache_bypass` and `proxy_no_cache` on `$cookie_session`**: logged-in visitors neither read nor fill the shared copies, as in [[proxy-caching]].
- **`proxy_set_header Cookie $backend_cookie;`**: replaces the browser's `Cookie` header. Had the value been empty, nginx would not have sent the header at all.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ -n "$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' http://www.example.test/health 2>/dev/null)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -b 'theme=dark; _ga=GA1.1.1001' http://www.example.test/ | jq -c '{Cookie: .headers.Cookie}'; curl -sS -m 10 -b 'session=s-41; theme=dark; _ga=GA1.1.1001' http://www.example.test/ | jq -c '{Cookie: .headers.Cookie}'
{"Cookie":"theme=dark"}
{"Cookie":"session=s-41; theme=dark; _ga=GA1.1.1001"}
```
<!-- capture: theme=dark only; then the whole header -->

- **`-b 'theme=dark; _ga=GA1.1.1001'`**: curl sends that `Cookie` header (`-b` takes a string with `=` as cookies, not as a file name).
- **`jq -c '{Cookie: .headers.Cookie}'`**: from labapp's echo of the request it received, keep only the `Cookie` header, on one line.
- **An anonymous visitor**: app1 received `theme=dark`, and not the analytics cookie.
- **A visitor with a session**: app1 received everything, as a logged-in page needs.

Now five visitors ask for one cacheable URL:

```console runnable
$ for c in 'theme=dark; _ga=GA1.1.1001' '_ga=GA1.1.2002; theme=dark' 'theme=light; _ga=GA1.1.3003' '' 'session=s-41; theme=dark'; do printf '%-28s %s\n' "${c:-(no cookie)}" "$(curl -sS -m 10 -o /dev/null -b "$c" -w '%header{x-cache}' 'http://www.example.test/cache?max_age=300')"; done
theme=dark; _ga=GA1.1.1001   MISS
_ga=GA1.1.2002; theme=dark   HIT
theme=light; _ga=GA1.1.3003  MISS
(no cookie)                  HIT
session=s-41; theme=dark     BYPASS
```
<!-- capture: MISS, HIT, MISS, HIT, BYPASS -->

- **`${c:-(no cookie)}`**: the cookie string, or `(no cookie)` when it is empty. `-b ''` sends no cookie.
- **Two dark visitors with different `_ga`**: one entry. Had the key held the whole `Cookie` header, or had app1 answered `Vary: Cookie` to a cache that passes every cookie on, every visitor would have had their own.
- **No cookie** shares the `light` entry: the map turns no cookie into `light`.
- **`BYPASS`**: the logged-in visitor went past the cache.

### Why is it never a HIT?

A page that should be cached but is a `MISS` every time usually has one of three reasons in its response headers: a `Set-Cookie`, a `Cache-Control` that forbids it, or a `Vary` that splits it per visitor. The `cachewhy` log shows all three. A framework that starts a session for every visitor is the classic case:

```console runnable
$ for i in 1 2; do curl -sS -m 10 -o /dev/null 'http://www.example.test/headers?Set-Cookie=visitor%3D7f3a&Cache-Control=max-age%3D300'; done; curl -sS -m 10 -o /dev/null 'http://www.example.test/headers?Vary=Cookie&Cache-Control=max-age%3D300'; tail -n 3 /var/log/nginx/cachewhy.log
MISS "GET /headers?Set-Cookie=visitor%3D7f3a&Cache-Control=max-age%3D300 HTTP/1.1" cookie=yes cc="max-age=300" vary="-"
MISS "GET /headers?Set-Cookie=visitor%3D7f3a&Cache-Control=max-age%3D300 HTTP/1.1" cookie=yes cc="max-age=300" vary="-"
MISS "GET /headers?Vary=Cookie&Cache-Control=max-age%3D300 HTTP/1.1" cookie=no cc="max-age=300" vary="Cookie"
```
<!-- capture: MISS, MISS with cookie=yes; then MISS with vary="Cookie"; an empty variable logs as - -->

- **`cookie=yes`** and two `MISS`es: `max-age=300` allowed five minutes, `Set-Cookie` won. The fix is in the application (no session for anonymous visitors), or in nginx with the `proxy_ignore_headers` and `proxy_hide_header` pair, where the cookie does not matter.
- **`vary="Cookie"`**: stored, but per `Cookie` header. Behind this server it is harmless, since app1 only ever sees `theme=light` or `theme=dark`; a cache that passed every cookie on would keep one copy per visitor.
- **`"-"`**: the log's way to write an empty variable.

```console runnable
$ sudo rm /etc/nginx/conf.d/vary.conf /etc/nginx/conf.d/theme.conf; sudo nginx -s reload
```

```mistakes
- **Letting a back end send `Vary: User-Agent` or `Vary: Cookie` to a cache.** One copy per browser or per visitor; normalise the header with a `map`, put the result in the key, and ignore `Vary`.
- **Putting the normalised value in the key but not in the request.** The back end then answers by the full header, and a key can hold answers made for different values; send it with `proxy_set_header`.
- **Deleting a Vary response by the key's MD5 alone.** That file holds one variant; the others are named by their variant hash. Find them by the `KEY` line.
- **Passing every cookie to a cached back end.** It may personalise by a cookie the key does not hold; send only the cookies the key holds, and every cookie only to visitors who skip the cache.
- **A raw `$cookie_name` in the key.** Clients can send any value and make any number of entries; map it to the values you serve.
- **Hunting a MISS without logging the upstream headers.** `Set-Cookie`, `Cache-Control` and `Vary` in the access log tell you why.
```

## Practice

```quiz
id: vc-files
question: "A response says `Vary: Accept-Language`, and clients have asked for it in English, French and German. How many cache files hold it?"
options:
  - "One, with the three languages inside"
  - text: "Three, one per language, each with the same KEY line"
    correct: true
  - "One, the last language asked for"
  - "None: nginx does not cache Vary responses"
explain: "nginx keeps one file per variant; the first is named by the key's MD5 and the others by their variant hash."
```

```quiz
id: vc-multiply
question: "Which `Vary` values make about one cache entry per visitor or per browser?"
options:
  - text: "`Vary: Cookie`"
    correct: true
  - text: "`Vary: User-Agent`"
    correct: true
  - "`Vary: Accept-Language` behind a map that keeps three values"
  - "`Vary: Origin` on a site called from one origin"
explain: "Every visitor's cookies differ and there are thousands of User-Agent strings; a header with few values makes few copies."
```

```quiz
id: vc-normalise
question: "You key on a normalised `$lang` and set `proxy_ignore_headers Vary;`. Why also send `proxy_set_header Accept-Language $lang;`?"
options:
  - "proxy_ignore_headers needs it"
  - text: "So the back end makes its answer from the same value the key holds"
    correct: true
  - "To remove Vary from the response"
  - "Browsers require it"
explain: "Otherwise fr-CH and fr share a key while the back end may answer them differently."
```

```quiz
id: vc-ignore-vary
question: "With `proxy_ignore_headers Vary;`, what does the client receive?"
options:
  - text: "The back end's Vary header, unchanged"
    correct: true
  - "No Vary header"
  - "A Vary header that nginx computes from the key"
  - "Vary: *"
explain: "proxy_ignore_headers stops nginx from acting on the header; it does not remove it. proxy_hide_header would."
```

```quiz
id: vc-cookie-key
question: "Why map `$cookie_theme` to `light` or `dark` instead of putting `$cookie_theme` in the key as it is?"
options:
  - "A key may not contain cookies"
  - text: "Clients can send any value, and each value would make another entry"
    correct: true
  - "$cookie_theme is always empty in a key"
  - "The map is faster than the variable"
explain: "A map to the values you serve bounds the number of entries per URL."
```

```task
id: vc-currency
title: "A cache keyed on one cookie"
goal: |
  The shop's pages depend on a `currency` cookie. Write `/etc/nginx/conf.d/currency.conf` with a cache in `/var/cache/nginx/currency` (keys zone `currency`, 10 MB) and a server for `shop.example.test` on port 80 in front of app1 (`127.0.0.1:8081`), with an `X-Cache` header, so that:

  - a `currency` cookie of `usd` or `gbp` counts as that currency, and anything else (no cookie included) as `eur`;
  - the cache keeps one copy per URL and currency, whatever other cookies a visitor has;
  - a visitor without a `session` cookie reaches app1 with a `Cookie` header that holds only `currency=` and the currency they count as;
  - a visitor with a `session` cookie never reads or fills the cache, and app1 gets their whole `Cookie` header.

  Reload nginx.
hints:
  - "One `map $cookie_currency $currency { default eur; usd usd; gbp gbp; }`, and one `map $cookie_session $backend_cookie { \"\" \"currency=$currency\"; default $http_cookie; }`."
  - "In the location: the currency in `proxy_cache_key`, `proxy_cache_bypass` and `proxy_no_cache` on `$cookie_session`, and `proxy_set_header Cookie $backend_cookie;`."
setup: |
  nlab backends 1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/vary.conf /etc/nginx/conf.d/theme.conf
  sudo nginx -s reload
checks:
  - name: "Two visitors with the same currency share a copy"
    run: |
      u="http://shop.example.test/cache?max_age=300&t=$(date +%s%N)"
      curl -sS -m 10 -o /dev/null -b 'currency=usd; _ga=GA1.1.1' "$u"; curl -sS -m 10 -o /dev/null -b '_ga=GA1.1.2; currency=usd' -w '%header{x-cache}\n' "$u"
    expect: HIT
    within: 30
  - name: "No cookie and an unknown currency share the eur copy, apart from usd"
    run: |
      u="http://shop.example.test/cache?max_age=300&t=$(date +%s%N)"
      curl -sS -m 10 -o /dev/null -b 'currency=usd' "$u"
      a=$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' "$u"); b=$(curl -sS -m 10 -o /dev/null -b 'currency=chf' -w '%header{x-cache}' "$u")
      echo "no cookie: $a; chf: $b"
    expect: "no cookie: MISS; chf: HIT"
  - name: "app1 gets only the currency from an anonymous visitor"
    run: |
      curl -sS -m 10 -b 'currency=gbp; _ga=GA1.1.1' "http://shop.example.test/?t=$(date +%s%N)" | jq -r '[.headers | to_entries[] | select(.key | ascii_downcase == "cookie") | .value][0] // "no Cookie header"' 2>&1
    expect: currency=gbp
  - name: "A visitor with a session skips the cache and keeps every cookie"
    run: |
      u="http://shop.example.test/cache?max_age=300&t=$(date +%s%N)"
      a=$(curl -sS -m 10 -o /dev/null -b 'session=abc; currency=usd' -w '%header{x-cache}' "$u")
      b=$(curl -sS -m 10 -b 'session=abc; currency=usd' "http://shop.example.test/?t=$(date +%s%N)" | jq -r '[.headers | to_entries[] | select(.key | ascii_downcase == "cookie") | .value][0] // "no Cookie header"' 2>&1)
      echo "$a, app1 got: $b"
    expect: "BYPASS, app1 got: session=abc; currency=usd"
solution: |
  sudo tee /etc/nginx/conf.d/currency.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/currency levels=1:2 keys_zone=currency:10m;

  map $cookie_currency $currency {
      default  eur;
      usd      usd;
      gbp      gbp;
  }

  map $cookie_session $backend_cookie {
      ""       "currency=$currency";
      default  $http_cookie;
  }

  server {
      listen 80;
      server_name shop.example.test;

      location / {
          proxy_cache currency;
          proxy_cache_key "$scheme://$host$request_uri currency=$currency";
          proxy_cache_bypass $cookie_session;
          proxy_no_cache $cookie_session;
          proxy_set_header Cookie $backend_cookie;
          add_header X-Cache $upstream_cache_status;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: vc-lang
title: "Three languages, three copies"
goal: |
  app1 answers `/headers?Vary=Accept-Language&Cache-Control=max-age%3D300` with `Vary: Accept-Language`. Write `/etc/nginx/conf.d/lang.conf` with a cache in `/var/cache/nginx/lang` (keys zone `lang`, 10 MB) and a server for `www.example.test` on port 80, in front of app1 (`127.0.0.1:8081`), with an `X-Cache` header, so that:

  - a request whose `Accept-Language` starts with `fr` counts as `fr`, one that starts with `de` as `de`, and every other one (no header included) as `en`;
  - app1 receives only `fr`, `de` or `en` in `Accept-Language`;
  - the cache keeps one copy per URL and language, whatever app1's `Vary` says.

  Reload nginx.
hints:
  - "A `map $http_accept_language $lang { default en; ~*^fr fr; ~*^de de; }` at the top of the file."
  - "In the location: `proxy_cache_key \"$scheme://$host$request_uri lang=$lang\";`, `proxy_set_header Accept-Language $lang;` and `proxy_ignore_headers Vary;`."
setup: |
  nlab backends 1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/vary.conf /etc/nginx/conf.d/theme.conf
  sudo nginx -s reload
checks:
  - name: "fr-CH and fr share one copy"
    run: |
      u="http://www.example.test/headers?Vary=Accept-Language&Cache-Control=max-age%3D300&t=$(date +%s%N)"
      curl -sS -m 10 -o /dev/null -H 'Accept-Language: fr-CH, fr;q=0.9' "$u"; curl -sS -m 10 -o /dev/null -H 'Accept-Language: fr' -w '%header{x-cache}\n' "$u"
    expect: HIT
    within: 30
  - name: "en-US and ja share the en copy, and de-AT has its own"
    run: |
      u="http://www.example.test/headers?Vary=Accept-Language&Cache-Control=max-age%3D300&t=$(date +%s%N)"
      curl -sS -m 10 -o /dev/null -H 'Accept-Language: en-US' "$u"
      a=$(curl -sS -m 10 -o /dev/null -H 'Accept-Language: ja' -w '%header{x-cache}' "$u"); b=$(curl -sS -m 10 -o /dev/null -H 'Accept-Language: de-AT' -w '%header{x-cache}' "$u")
      echo "ja: $a; de-AT: $b"
    expect: "ja: HIT; de-AT: MISS"
  - name: "app1 receives the normalised language"
    run: |
      curl -sS -m 10 -H 'Accept-Language: de-AT, de;q=0.9' "http://www.example.test/?t=$(date +%s%N)" | jq -r '[.headers | to_entries[] | select(.key | ascii_downcase == "accept-language") | .value][0] // "no Accept-Language header"' 2>&1
    expect: de
solution: |
  sudo tee /etc/nginx/conf.d/lang.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/lang levels=1:2 keys_zone=lang:10m;

  map $http_accept_language $lang {
      default  en;
      ~*^fr    fr;
      ~*^de    de;
  }

  server {
      listen 80;
      server_name www.example.test;

      location / {
          proxy_cache lang;
          proxy_cache_key "$scheme://$host$request_uri lang=$lang";
          proxy_set_header Accept-Language $lang;
          proxy_ignore_headers Vary;
          add_header X-Cache $upstream_cache_status;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
