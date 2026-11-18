---
id: bypass-and-no-cache
title: "Skipping the cache: bypass and no_cache"
summary: "Some requests must not get the shared copy, and some answers must not become it. proxy_cache_bypass sends a request past the cache to the back end, and proxy_no_cache keeps an answer from being stored; each takes a list of values and acts when one of them is neither empty nor 0. Refresh an entry on demand with a header, keep previews out of the cache, keep logged-in visitors and their cookies and tokens apart from everyone else, and see that nginx ignores a browser's reload and caches requests that carry Authorization."
minutes: 30
objectives:
  - "Tell what `proxy_cache_bypass` and `proxy_no_cache` each skip, and how their values are tested"
  - "Refresh a cached entry on demand with a request header, and show the new answer replacing the old"
  - "Keep logged-in visitors, by cookie or `Authorization`, from reading or writing the shared copies"
  - "Explain why nginx serves a cached copy to a request with `Authorization` or `Cache-Control: no-cache`, and limit who may force a refresh with `geo` and `map`"
sources:
  - title: "nginx: proxy_cache_bypass"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_bypass
  - title: "nginx: proxy_no_cache"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_no_cache
  - title: "nginx source: src/http/ngx_http_upstream.c (BYPASS, and storing a bypassed answer)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c
  - title: "nginx trac #1423: responses to requests with Authorization are cached"
    url: https://trac.nginx.org/nginx/ticket/1423
  - title: "RFC 9111: HTTP Caching, section 3.5 (storing responses to authenticated requests)"
    url: https://www.rfc-editor.org/rfc/rfc9111.html#section-3.5
---

## Two questions for every request

For each request in a cached location, nginx asks two separate questions:

1. **May this request be answered from the cache?** [`proxy_cache_bypass`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_bypass) says no for some requests.
2. **May this answer be stored?** [`proxy_no_cache`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_no_cache) says no for some answers.

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_cache_bypass string ...;` | none | `http`, `server`, `location` |
| `proxy_no_cache string ...;` | none | `http`, `server`, `location` |

Both take the same kind of list: "If at least one value of the string parameters is not empty and is not equal to '0' then the response will not be taken from the cache" (bypass), "will not be saved to a cache" (no_cache). The docs' examples:

```nginx
proxy_cache_bypass $cookie_nocache $arg_nocache$arg_comment;
proxy_cache_bypass $http_pragma    $http_authorization;

proxy_no_cache $cookie_nocache $arg_nocache$arg_comment;
proxy_no_cache $http_pragma    $http_authorization;
```

- **Each parameter** is a string with variables, tested on its own: any one that is set skips the cache.
- **`$arg_nocache$arg_comment`** is one parameter made of two variables: it is set when either argument is.
- **Several lines** of one directive add to the list. A location with its own line replaces the whole list it would inherit, as `proxy_cache_valid` does.

What each one does:

| | Reads the cache | Stores the answer | `$upstream_cache_status` |
| --- | --- | --- | --- |
| Neither | yes | yes | `HIT`, or `MISS` and stored |
| `proxy_cache_bypass` | no | **yes** | `BYPASS` |
| `proxy_no_cache` | yes | no | `HIT`, or `MISS` and not stored |
| Both | no | no | `BYPASS` |

The surprise is in the second row: an answer fetched past the cache is still stored, and replaces the copy that was there.

## The lab

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/skip.conf > /dev/null <<'EOF'
proxy_cache_path /var/cache/nginx/skip levels=1:2 keys_zone=skip:10m;

log_format skip '$upstream_cache_status $status "$request" refresh=$http_x_refresh preview=$http_x_preview session=$cookie_session';

server {
    listen 80;
    server_name example.test;
    access_log /var/log/nginx/skip.log skip;

    proxy_cache skip;
    proxy_cache_key $scheme://$host$request_uri;
    proxy_cache_valid 200 10m;
    add_header X-Cache $upstream_cache_status always;

    location / {
        proxy_cache_bypass $http_x_refresh;
        proxy_pass http://127.0.0.1:8081;
    }

    location /draft/ {
        proxy_no_cache $http_x_preview;
        proxy_pass http://127.0.0.1:8081/;
    }

    location /account/ {
        proxy_cache_bypass $cookie_session $http_authorization;
        proxy_no_cache     $cookie_session $http_authorization;
        proxy_pass http://127.0.0.1:8081/;
    }
}
EOF
```

- **`$http_x_refresh`** and **`$http_x_preview`**: the request headers `X-Refresh` and `X-Preview`, made up for this lesson. An `$http_name` variable holds the header named, with dashes as underscores and in lower case.
- **`$cookie_session`**: the request's cookie `session`; **`$http_authorization`**: its `Authorization` header.
- **`log_format skip`**: the cache status, then each of the values the conditions test. An empty variable is logged as `-`.
- **`proxy_cache_valid 200 10m;`** at server level, so labapp's echo pages are kept too.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ -n "$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' http://example.test/health 2>/dev/null)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo ready
ready
```

A small script prints the cache status of a request and the `count` in labapp's `/cache` answer, the number app1 had served when it made that answer:

```sh runnable
cat > ~/lab/get <<'EOF'
# sh ~/lab/get URL [CURL OPTIONS]: the X-Cache status, and the count in the answer
u=$1; shift
s=$(curl -sS -m 10 -o ~/lab/body.json -w '%header{x-cache}' "$@" "$u")
echo "$s count=$(jq -r '.count // "-"' ~/lab/body.json)"
EOF
```

- **`u=$1; shift`**: the URL is the first argument; `shift` drops it, and **`"$@"`** passes the rest to curl, such as `-H 'X-Refresh: 1'`.
- **`jq -r '.count // "-"'`**: the answer's `count`, or `-` when there is none.

A copy's `count` tells which request made it. Two answers with the same count are the same copy.

## Refreshing an entry on demand

The `/` location bypasses the cache for any request with an `X-Refresh` header that is not empty and not `0`:

```console runnable
$ sh ~/lab/get 'http://example.test/cache?max_age=600'
MISS count=1

$ sh ~/lab/get 'http://example.test/cache?max_age=600'
HIT count=1

$ sh ~/lab/get 'http://example.test/cache?max_age=600' -H 'X-Refresh: 1'
BYPASS count=2

$ sh ~/lab/get 'http://example.test/cache?max_age=600'
HIT count=2

$ sh ~/lab/get 'http://example.test/cache?max_age=600' -H 'X-Refresh: 0'
HIT count=2
```
<!-- capture: MISS 1, HIT 1, BYPASS 2, HIT 2, HIT 2 -->

- **`BYPASS count=2`**: the request went past the cache to app1, which made a new answer.
- **`HIT count=2`** after it: the bypassed answer was stored and replaced the copy from count 1. In nginx's source, a bypassed request still writes its answer to the cache, unless something else forbids it.
- **`X-Refresh: 0`** is a `HIT`: `0` counts as "not set", like an empty value.

That makes `proxy_cache_bypass` with a header the open-source way to replace one entry with a fresh answer, without waiting for it to expire: a publishing tool sends one request with the header after it changes a page. Deleting entries is [[caching-in-depth]]'s; NGINX Plus's `proxy_cache_purge` is Plus only.

## Answers that must not be stored

The `/draft/` location stores nothing fetched with `X-Preview`, as an editor's preview of an unpublished page would be:

```console runnable
$ sh ~/lab/get 'http://example.test/draft/cache?max_age=600' -H 'X-Preview: 1'
MISS count=3

$ sh ~/lab/get 'http://example.test/draft/cache?max_age=600'
MISS count=4

$ sh ~/lab/get 'http://example.test/draft/cache?max_age=600' -H 'X-Preview: 1'
HIT count=4
```
<!-- capture: MISS 3, MISS 4, HIT 4 -->

- **The preview's `MISS count=3`** was not stored: the next plain request is a **`MISS`** too, and app1 answers it.
- **That plain answer, count 4, was stored**, and the second preview request gets it as a **`HIT`**: `proxy_no_cache` does not stop a request from reading the cache. A preview that must always show the latest version needs `proxy_cache_bypass` as well.

## Keeping visitors apart

`/account/` uses both directives on the session cookie and on `Authorization`. An anonymous visitor first, then two who are logged in, one by cookie and one by token, then an anonymous one again:

```console runnable
$ sh ~/lab/get 'http://example.test/account/cache?max_age=600'
MISS count=5

$ sh ~/lab/get 'http://example.test/account/cache?max_age=600' -b 'session=alice'
BYPASS count=6

$ sh ~/lab/get 'http://example.test/account/cache?max_age=600' -H 'Authorization: Bearer lab-token'
BYPASS count=7

$ sh ~/lab/get 'http://example.test/account/cache?max_age=600'
HIT count=5

$ tail -n 4 /var/log/nginx/skip.log
MISS 200 "GET /account/cache?max_age=600 HTTP/1.1" refresh=- preview=- session=-
BYPASS 200 "GET /account/cache?max_age=600 HTTP/1.1" refresh=- preview=- session=alice
BYPASS 200 "GET /account/cache?max_age=600 HTTP/1.1" refresh=- preview=- session=-
HIT 200 "GET /account/cache?max_age=600 HTTP/1.1" refresh=- preview=- session=-
```
<!-- capture: MISS 5, BYPASS 6, BYPASS 7, HIT 5; the four log lines -->

- **`-b 'session=alice'`**: curl sends the cookie `session=alice`.
- **`BYPASS count=6`** and **`count=7`**: each logged-in visitor got a page made for them by app1.
- **`HIT count=5`**: the anonymous visitor still gets the anonymous copy. `proxy_no_cache` kept alice's and the token holder's pages out of it.
- **The log**: the third line shows no session, and the token is not logged at all; it was the `Authorization` header that skipped the cache.

With `proxy_cache_bypass` alone, alice's `BYPASS` answer would have been stored, as `X-Refresh` showed, and every anonymous visitor after her would have got alice's account page. With `proxy_no_cache` alone, alice would have got the anonymous copy. Personal pages need both, with the same conditions.

## What nginx does not look at

A browser's reload sends `Cache-Control: no-cache` (and the older `Pragma: no-cache`) to ask every cache on the way for a fresh copy. A request with a token sends `Authorization`. Through the `/` location, which tests neither:

```console runnable
$ sh ~/lab/get 'http://example.test/cache?max_age=600' -H 'Cache-Control: no-cache' -H 'Pragma: no-cache'
HIT count=2

$ curl -sS -m 10 -o /dev/null -w '%header{x-cache}\n' -H 'Authorization: Bearer lab-token' http://example.test/me
MISS

$ curl -sS -m 10 -D ~/lab/h.txt http://example.test/me | jq -c '{Authorization: .headers.Authorization}'; tr -d '\r' < ~/lab/h.txt | grep -i '^x-cache'
{"Authorization":"Bearer lab-token"}
X-Cache: HIT
```
<!-- capture: HIT count=2; MISS; then the anonymous request's HIT whose echo shows the token -->

- **The reload is a `HIT`**: nginx ignores a request's `Cache-Control` and `Pragma`. A visitor cannot make nginx ask the back end again, which is what protects the back end from a crowd pressing reload.
- **`/me` with a token is a `MISS`** and is stored, since the location caches every 200 answer for ten minutes.
- **The anonymous request is a `HIT`** and gets the page made for the token holder: labapp's echo even shows their `Authorization` header.

RFC 9111, section 3.5, says a shared cache "MUST NOT use a cached response to a request with an Authorization header field" unless the response allows it, with `public`, `s-maxage` or `must-revalidate`. nginx does not apply that rule ([trac #1423](https://trac.nginx.org/nginx/ticket/1423)). Either the back end marks such answers `private` or `no-store`, or the configuration skips the cache for them, as `/account/` does. Add `$http_authorization` to both directives wherever a cached location can see tokens.

## Who may refresh

Anyone can send `X-Refresh`, and each one costs the back end a request. In production, let only trusted addresses refresh, with a [`geo`](https://nginx.org/en/docs/http/ngx_http_geo_module.html#geo) on the client address and a [`map`](https://nginx.org/en/docs/http/ngx_http_map_module.html#map) ([[variables-and-maps]]):

```nginx
geo $refresh_allowed {
    default         0;
    127.0.0.1       1;
    192.0.2.0/24    1;
}

map $refresh_allowed $refresh {
    1        $http_x_refresh;
    default  "";
}

server {
    # ...
    proxy_cache_bypass $refresh;
}
```

- **`geo $refresh_allowed`**: 1 for the listed addresses and networks, 0 for everyone else.
- **`map ... $refresh`**: the `X-Refresh` header for a trusted client, an empty string for anyone else. A `map` value may be a variable.
- **`proxy_cache_bypass $refresh;`**: only a trusted client's header can bypass.

The same `map` builds conditions from cookies whose names vary. WordPress, for example, marks a logged-in visitor with a cookie named `wordpress_logged_in_` and a hash:

```nginx
map $http_cookie $logged_in {
    default                   "";
    "~wordpress_logged_in_"   1;
}

proxy_cache_bypass $logged_in;
proxy_no_cache     $logged_in;
```

**`$http_cookie`** is the whole `Cookie` header, and the regular expression finds the name anywhere in it.

```console runnable
$ sudo rm /etc/nginx/conf.d/skip.conf; sudo nginx -s reload; rm -f ~/lab/get ~/lab/body.json ~/lab/h.txt
```

```mistakes
- **`proxy_cache_bypass` alone for logged-in visitors.** Their answers are still stored, and the next anonymous visitor gets one.
- **`proxy_no_cache` alone for logged-in visitors.** They still read the anonymous copy.
- **Trusting nginx to keep `Authorization` requests apart.** It caches and serves them like any other; test `$http_authorization`, or have the back end send `private`.
- **A refresh header anyone can send.** Each one reaches the back end; limit it with `geo` and `map`.
- **A condition that is `0` or empty when it should fire.** Only values that are neither skip the cache; a `map` that returns `0` for "no" is fine, one that returns `no` is not.
- **Expecting a browser's reload to refresh nginx's copy.** nginx ignores the request's `Cache-Control` and `Pragma`.
```

## Practice

```quiz
id: bn-bypass
question: "A request matches `proxy_cache_bypass` and nothing else forbids caching. What happens to the answer the back end sends?"
options:
  - "It is sent to the client and thrown away"
  - text: "It is sent to the client and stored, replacing the old copy"
    correct: true
  - "It is stored only if the old copy has expired"
  - "It is not sent; the cached copy is"
explain: "Bypass skips reading only; that makes it a way to refresh an entry."
```

```quiz
id: bn-store
question: "A location has `proxy_no_cache $cookie_session;` and a fresh copy of /home is cached. alice, with a session cookie, asks for /home. What does she get?"
options:
  - text: "The cached copy, as a HIT"
    correct: true
  - "A page from the back end, as BYPASS"
  - "A page from the back end, stored for everyone"
  - "An error"
explain: "proxy_no_cache only stops storing; add proxy_cache_bypass to stop reading."
```

```quiz
id: bn-zero
question: "With `proxy_cache_bypass $http_x_refresh;`, which requests skip the cache? Choose every one."
options:
  - text: "`X-Refresh: 1`"
    correct: true
  - "`X-Refresh: 0`"
  - text: "`X-Refresh: yes`"
    correct: true
  - "No X-Refresh header"
explain: "A value skips the cache when it is neither empty nor 0."
```

```quiz
id: bn-auth
question: "A location caches 200 answers for ten minutes and tests nothing. A request with `Authorization: Bearer ...` gets a page that is then cached. Who gets that page next?"
options:
  - "Nobody: nginx never caches answers to requests with Authorization"
  - text: "Anyone who asks for the same URL, until the copy expires"
    correct: true
  - "Only requests with the same token"
  - "Only requests with any Authorization header"
explain: "nginx does not apply RFC 9111's rule for authenticated requests; test $http_authorization or have the back end send private."
```

```quiz
id: bn-reload
question: "A visitor presses reload, and the browser sends `Cache-Control: no-cache`. The page is fresh in nginx's cache. What does nginx do?"
options:
  - "Asks the back end for a new copy"
  - text: "Answers from its cache: it ignores the request's Cache-Control"
    correct: true
  - "Deletes its copy"
  - "Answers 304"
explain: "To honour it, a location would need proxy_cache_bypass $http_pragma or similar, which also lets anyone load the back end."
```

```task
id: bn-refresh
title: "A refresh header"
goal: |
  Write `/etc/nginx/conf.d/www.conf`: a cache in `/var/cache/nginx/www` (levels `1:2`, keys zone `www` of 10 MB) and a server for `www.example.test` on port 80 that passes every request to app1 (`127.0.0.1:8081`) through it, keeps 200 answers for 10 minutes and adds a header `X-Cache` with the cache status. A request with an `X-Refresh` header (neither empty nor `0`) goes to app1, and its answer replaces the cached copy. Reload nginx.
hints:
  - "`$http_x_refresh` holds the `X-Refresh` header."
  - "`proxy_cache_bypass $http_x_refresh;` reads past the cache, and still stores what it gets."
setup: |
  nlab backends 1
checks:
  - name: "MISS, then BYPASS with X-Refresh, then a HIT that is the refreshed copy"
    run: |
      c() { curl -sS -m 10 http://127.0.0.1:8081/count | jq -r .count; }
      u="http://www.example.test/cache?max_age=600&t=$(date +%s%N)"; f=$(mktemp)
      a=$(c)
      s1=$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' "$u")
      s2=$(curl -sS -m 10 -o "$f" -w '%header{x-cache}' -H 'X-Refresh: 1' "$u"); n2=$(jq -r .count "$f")
      s3=$(curl -sS -m 10 -o "$f" -w '%header{x-cache}' "$u"); n3=$(jq -r .count "$f")
      b=$(c); rm -f "$f"
      if [ "$n2" = "$n3" ]; then k="the refreshed copy"; else k="count $n3, not $n2"; fi
      echo "$s1 $s2 $s3 | app1 served $((b - a)) of 3 | the third got $k"
    expect: "MISS BYPASS HIT | app1 served 2 of 3 | the third got the refreshed copy"
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/www levels=1:2 keys_zone=www:10m;

  server {
      listen 80;
      server_name www.example.test;

      location / {
          proxy_cache www;
          proxy_cache_valid 200 10m;
          proxy_cache_bypass $http_x_refresh;
          add_header X-Cache $upstream_cache_status;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: bn-members
title: "Members skip the shared copy"
goal: |
  The setup writes `/etc/nginx/conf.d/shop.conf`, a cached server for `shop.example.test` in front of app1. Change it so that a request with a `session` cookie or an `Authorization` header neither reads the cache nor writes to it, while anonymous visitors keep sharing cached copies. Reload nginx.
hints:
  - "`$cookie_session` and `$http_authorization`."
  - "The same two values in `proxy_cache_bypass` and in `proxy_no_cache`."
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
          add_header X-Cache $upstream_cache_status;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t -q && sudo nginx -s reload
checks:
  - name: "Anonymous, anonymous, cookie, token, anonymous: the members skip the cache and the anonymous copy stays"
    run: |
      c() { curl -sS -m 10 http://127.0.0.1:8081/count | jq -r .count; }
      u="http://shop.example.test/cache?max_age=600&t=$(date +%s%N)"; f=$(mktemp)
      a=$(c)
      s1=$(curl -sS -m 10 -o "$f" -w '%header{x-cache}' "$u"); n1=$(jq -r .count "$f")
      s2=$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' "$u")
      s3=$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' -b 'session=alice' "$u")
      s4=$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' -H 'Authorization: Bearer lab-token' "$u")
      s5=$(curl -sS -m 10 -o "$f" -w '%header{x-cache}' "$u"); n5=$(jq -r .count "$f")
      b=$(c); rm -f "$f"
      if [ "$n1" = "$n5" ]; then k=kept; else k=replaced; fi
      echo "$s1 $s2 $s3 $s4 $s5 | app1 served $((b - a)) of 5 | anonymous copy $k"
    expect: "MISS HIT BYPASS BYPASS HIT | app1 served 3 of 5 | anonymous copy kept"
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/shop levels=1:2 keys_zone=shop:10m;

  server {
      listen 80;
      server_name shop.example.test;

      location / {
          proxy_cache shop;
          proxy_cache_valid 200 10m;
          proxy_cache_bypass $cookie_session $http_authorization;
          proxy_no_cache     $cookie_session $http_authorization;
          add_header X-Cache $upstream_cache_status;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
