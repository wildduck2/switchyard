---
id: cache-keys
title: "Cache keys and what is looked up"
summary: "Every cached response is filed under a key, and two requests with the same key get the same answer. The default key is the URL nginx asks the back end for, which leaves out the host name the client used: two sites behind one back end then serve each other's pages. Read keys in the cache files, build your own with proxy_cache_key from the host, the query string and a cookie, choose which methods are cached with proxy_cache_methods, see a HEAD request fill the cache for GETs with proxy_cache_convert_head, and keep one-off URLs off the disk with proxy_cache_min_uses."
minutes: 35
objectives:
  - "Read the default key in a cache file, and explain why it has no `Host` in it"
  - "Show two host names sharing one cache entry, and fix it with `proxy_cache_key`"
  - "Choose between `$request_uri`, `$uri` and `$arg_` variables, and add a cookie to a key"
  - "Say which methods `proxy_cache_methods` caches, and what `proxy_cache_convert_head` does to a HEAD request"
  - "Store a response only once it is asked for N times with `proxy_cache_min_uses`, and prove it with the back end's counter"
sources:
  - title: "nginx: proxy_cache_key"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_key
  - title: "nginx: proxy_cache_methods"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_methods
  - title: "nginx: proxy_cache_convert_head"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_convert_head
  - title: "nginx: proxy_cache_min_uses"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_min_uses
  - title: "nginx: $proxy_host"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#var_proxy_host
  - title: "nginx: core module variables ($request_uri, $uri, $host, $arg_name, $cookie_name)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#variables
  - title: "nginx source: src/http/modules/ngx_http_proxy_module.c (the built-in key, HEAD sent as GET)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_proxy_module.c
  - title: "nginx source: src/http/ngx_http_file_cache.c (the uses counter in the keys zone)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_file_cache.c
---

## What a key is

The key is the name a cached response is filed under. Two requests with the same key get the same answer, whatever else differs between them; two requests with different keys never share one. [`proxy_cache_key`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_key) sets it:

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_cache_key string;` | `proxy_cache_key $scheme$proxy_host$request_uri;` | `http`, `server`, `location` |

"By default, the directive's value is close to the string `proxy_cache_key $scheme$proxy_host$uri$is_args$args;`". The parts:

- **`$scheme`**: "request scheme, http or https", the client's.
- **`$proxy_host`**: "name and port of a proxied server as specified in the proxy_pass directive": `127.0.0.1:8081` for `proxy_pass http://127.0.0.1:8081`, or the group's name for `proxy_pass http://app`.
- **`$request_uri`**: "full original request URI (with arguments)", exactly as the client sent it.
- **`$uri`**: "current URI in request, normalized", without the arguments; **`$is_args`** is `?` when there are arguments, and **`$args`** the arguments.

The previous lesson's file showed the key as it is really built: `KEY: http://127.0.0.1:8081/cache?max_age=60`. That is the URL nginx asked the back end for, put together from the `proxy_pass` URL's own text and the URI ([ngx_http_proxy_module.c](https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_proxy_module.c)). Hence "close to": the same directive written out as `$scheme$proxy_host$request_uri` would give `http127.0.0.1:8081/cache?max_age=60`, since `$scheme` is `http` without `://`. Any key you write yourself names every item differently from the built-in one, so changing the key of a live cache starts it from empty.

Two things follow from the default:

- **The host name the client used is not in it.** `$proxy_host` is the back end's address, the same for every site that proxies to it.
- **It is the back end's URI, not the client's.** With `location /api/ { proxy_pass http://127.0.0.1:8081/; }`, a request for `/api/users` is sent, and filed, as `/users`, the same entry as a request for `/users` in a location that proxies there without a prefix. When both reach the same resource, that is right.

## The host is not in the key

Two servers, each for two host names, in front of app1. The first keeps the default key, the second puts the client's host name in it:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/keys.conf > /dev/null <<'EOF'
proxy_cache_path /var/cache/nginx/keys levels=1:2 keys_zone=keys:10m;

server {
    listen 80;
    server_name www.example.test shop.example.test;

    proxy_cache keys;
    proxy_cache_valid 200 10m;
    proxy_set_header Host $host;
    add_header X-Cache $upstream_cache_status;

    location / {
        proxy_pass http://127.0.0.1:8081;
    }

    location /popular/ {
        proxy_cache_min_uses 3;
        proxy_pass http://127.0.0.1:8081;
    }
}

server {
    listen 80;
    server_name api.example.test admin.example.test;

    proxy_cache keys;
    proxy_cache_key $scheme://$host$request_uri;
    proxy_cache_valid 200 10m;
    proxy_set_header Host $host;
    add_header X-Cache $upstream_cache_status;

    location / {
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

- **`proxy_cache keys;`** at `server` level: both locations of the first server inherit it, and both servers share the zone `keys` and its files.
- **`proxy_cache_valid 200 10m;`**: keep every 200 answer for ten minutes. labapp's echo sends no `Cache-Control`, and without this line nothing would say how long to keep it; the next lesson is about it.
- **`proxy_set_header Host $host;`**: pass the host name the client asked for, as an application serving several sites needs ([[reverse-proxy-basics]]). **`$host`** is the "host name from the request line, or host name from the Host request header field, or the server name matching a request". labapp's echo shows the `Host` it received.
- **`proxy_cache_key $scheme://$host$request_uri;`** in the second server: the scheme, a `://` for readability, the client's host name and URI.
- **`location /popular/`** and **`proxy_cache_min_uses 3`** are for the last section.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ for h in www api; do i=0; until [ -n "$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' http://$h.example.test/health 2>/dev/null)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; done; echo ready
ready
```

The loop waits until both servers answer through the cache, as in the previous lesson.

Now the same path, `/page`, under two names of the first server:

```console runnable
$ for h in www shop; do curl -sS -m 10 -D ~/lab/h.txt -o ~/lab/b.json "http://$h.example.test/page"; echo "$h: $(tr -d '\r' < ~/lab/h.txt | grep -i '^x-cache:'), Host $(jq -r .headers.Host ~/lab/b.json)"; done
www: X-Cache: MISS, Host www.example.test
shop: X-Cache: HIT, Host www.example.test
```
<!-- capture: www MISS with its own host; shop HIT with www.example.test -->

- **`-D ~/lab/h.txt -o ~/lab/b.json`**: the headers to one file, the body to another, so one request gives both.
- **`jq -r .headers.Host`**: the `Host` app1 received, from its JSON echo; `-r` prints it without quotes.
- **`shop: X-Cache: HIT, Host www.example.test`**: the shop's visitor got the page app1 made for `www`. Both keys were `http://127.0.0.1:8081/page`. If the application builds different pages per host name, as a shop and a blog on one application server do, the cache now mixes them up, and the first visitor of a path decides what every site shows there.

The second server, whose key has the host in it:

```console runnable
$ for h in api admin; do curl -sS -m 10 -D ~/lab/h.txt -o ~/lab/b.json "http://$h.example.test/page"; echo "$h: $(tr -d '\r' < ~/lab/h.txt | grep -i '^x-cache:'), Host $(jq -r .headers.Host ~/lab/b.json)"; done
api: X-Cache: MISS, Host api.example.test
admin: X-Cache: MISS, Host admin.example.test

$ sudo grep -a -h -r '^KEY: ' /var/cache/nginx/keys | sort
KEY: http://127.0.0.1:8081/health
KEY: http://127.0.0.1:8081/page
KEY: http://admin.example.test/page
KEY: http://api.example.test/health
KEY: http://api.example.test/page
```
<!-- capture: two MISSes, each with its own host; five KEY lines in this order -->

- Each name got its own entry, and its own page.
- **`grep -a -h -r '^KEY: ' DIR`**: search every file under the cache (`-r`), as text (`-a`), without printing the file names (`-h`). Five entries: `/page` once from the first server and twice from the second, and `/health`, which the readiness loop asked for and `proxy_cache_valid 200 10m` now keeps.

A server with one name and one site needs no `$host` in its key. As soon as one cache sits in front of a back end that answers for several names, or the same back end is reached from several servers, put the host in: `proxy_cache_key $scheme://$host$request_uri;` (or `$scheme$host$request_uri`, as long as you keep to one).

## Query strings, cookies and headers

Whatever the key leaves out, the cache treats as the same request.

- **`$request_uri`** keeps the query string as the client wrote it. `?a=1&b=2` and `?b=2&a=1` are two entries, and so is every `?utm_source=...` a campaign link adds: the answers are right, but the hit ratio drops.
- **`$uri`** alone drops the query string: `/search?q=cats` and `/search?q=dogs` become one entry, and the second visitor gets the first one's results. Use it only with the arguments that matter added back from **`$arg_name`** variables, for example `proxy_cache_key $scheme://$host$uri?page=$arg_page;`, and only if the application really ignores the others.
- **A cookie** that changes the page belongs in the key: a site that picks its language from a `lang` cookie needs `proxy_cache_key $scheme://$host$request_uri:$cookie_lang;`, one entry per path and language. **`$cookie_name`** is "the name cookie". The docs' own example does the same with a user cookie: `proxy_cache_key "$host$request_uri $cookie_user";`.
- **Never a session cookie or an `Authorization` header** in the key of a shared cache. It makes one entry per user, which is no cache at all, only a full disk. Requests that carry them should skip the cache instead, with `proxy_cache_bypass` and `proxy_no_cache` in the fourth lesson.
- **A request header** that changes the answer, such as `Accept-Encoding` or `Accept-Language`, can be added with an `$http_name` variable, or announced by the back end with `Vary`, which nginx honours since 1.7.7. [[caching-in-depth]] takes `Vary` apart.

## Which methods are cached

[`proxy_cache_methods`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_methods) (0.7.59):

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_cache_methods GET \| HEAD \| POST ...;` | `proxy_cache_methods GET HEAD;` | `http`, `server`, `location` |

"If the client request method is listed in this directive then the response will be cached. GET and HEAD methods are always added to the list, though it is recommended to specify them explicitly." Any other method passes straight through to the back end, and `$upstream_cache_status` stays empty for it. Adding POST is rarely right: the default key has no request body in it, so two different searches posted to `/search` would share one answer.

[`proxy_cache_convert_head`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_convert_head) (1.9.7):

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_cache_convert_head on \| off;` | `proxy_cache_convert_head on;` | `http`, `server`, `location` |

It "enables or disables the conversion of the HEAD method to GET for caching". A HEAD request that misses is sent to the back end as a GET, so the whole response, body included, is stored, and the client gets only the headers. Later GETs are HITs:

```console runnable
$ curl -sS -m 10 -I 'http://www.example.test/cache?max_age=600&probe=head' | tr -d '\r' | grep -i -e '^HTTP' -e '^content-length' -e '^x-cache'
HTTP/1.1 200 OK
Content-Length: 44
X-Cache: MISS

$ curl -sS -m 10 -i 'http://www.example.test/cache?max_age=600&probe=head' | tr -d '\r' | grep -i -e '^x-cache' -e '^{'
X-Cache: HIT
{"app": "app1", "max_age": 600, "count": 4}

$ curl -sS -m 10 http://127.0.0.1:8081/count
{"app": "app1", "count": 4}
```
<!-- capture: the HEAD is a MISS with a Content-Length and no body; the GET is a HIT whose count equals /count -->

- **`-I`**, `--head`: "Fetch the headers only", with a HEAD request.
- **`Content-Length: 44`** for a body the client did not get: the length of the answer nginx stored.
- **`HIT`** for the GET, and app1's count is the one in the stored body: app1's last request was the HEAD, which reached it as a GET. The GET never reached it.

With `proxy_cache_convert_head off`, HEAD reaches the back end as HEAD, and its empty answer could be stored under the same key a GET looks up; hence the docs: "When the conversion is disabled, the cache key should be configured to include the `$request_method`."

## Waiting for demand

[`proxy_cache_min_uses`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_min_uses):

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_cache_min_uses number;` | `proxy_cache_min_uses 1;` | `http`, `server`, `location` |

It "sets the number of requests after which the response will be cached". The first server's `/popular/` location has 3:

```console runnable
$ a=$(curl -sS -m 10 http://127.0.0.1:8081/count | jq .count); for i in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w "$i %header{x-cache}\n" 'http://www.example.test/popular/item?id=7'; done; b=$(curl -sS -m 10 http://127.0.0.1:8081/count | jq .count); echo "app1 served $((b - a)) of 4"
1 MISS
2 MISS
3 MISS
4 HIT
app1 served 3 of 4
```
<!-- capture: MISS MISS MISS HIT, then 3 of 4 -->

- **`a=...` and `b=...`**: app1's count before and after, and **`$((b - a))`** the requests it served in between.
- **`1 MISS`, `2 MISS`**: the key was counted but the answer not stored; app1 answered both.
- **`3 MISS`**: the third request reached the count, so this answer was stored.
- **`4 HIT`**, and **3 of 4**: from then on, the cache answers.

The count of uses lives in the keys zone, next to the key ([ngx_http_file_cache.c](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_file_cache.c)), and is forgotten with it when `inactive` passes without a request: an item needs its N requests within that window. A site with a long tail of URLs asked for once, such as search results or old article pages with tracking arguments, keeps them off the disk this way, and the cache holds what is asked for again.

```console runnable
$ sudo rm /etc/nginx/conf.d/keys.conf; sudo nginx -s reload; rm -f ~/lab/h.txt ~/lab/b.json
```

```mistakes
- **One cache in front of several sites with the default key.** `$proxy_host` is the back end's address; add `$host` so each site has its own entries.
- **A key built from `$uri` alone.** Every query string of a path then gets the first one's answer.
- **A session cookie or `Authorization` in the key.** One entry per user fills the disk and serves nobody twice; skip the cache for such requests instead.
- **Adding POST to `proxy_cache_methods` with the default key.** Different bodies then share one answer.
- **`proxy_cache_convert_head off` without `$request_method` in the key.** A stored HEAD answer has no body for the GETs that find it.
- **Changing the key on a busy cache.** Every item gets a new name, so the cache starts from empty and the back end takes the whole load at once.
```

## Practice

```quiz
id: kc-default
question: "`www.example.test` and `shop.example.test` are served by one server block with `proxy_cache` and `proxy_pass http://127.0.0.1:8081;`, and the default key. A visitor of www asks for /about, then a visitor of shop does. What does the shop visitor get?"
options:
  - "A MISS and the shop's own page"
  - text: "A HIT: the page made for www, since both keys are http://127.0.0.1:8081/about"
    correct: true
  - "An error: two hosts cannot share a cache"
  - "The shop's page, since the Host header is in every key"
explain: "$proxy_host is the back end's address. Add $host to the key."
```

```quiz
id: kc-uri
question: "A location uses `proxy_cache_key $scheme$host$uri;`. What happens to `/search?q=cats` and then `/search?q=dogs`?"
options:
  - "Two entries, one per query"
  - text: "One entry: the dogs search gets the cats results"
    correct: true
  - "Neither is cached"
  - "nginx refuses the configuration"
explain: "$uri has no arguments; $request_uri or $arg_ variables keep them."
```

```quiz
id: kc-head
question: "With the defaults, a HEAD request for a URL not yet cached arrives. What does nginx do?"
options:
  - "Passes a HEAD to the back end and stores nothing"
  - text: "Passes a GET to the back end, stores the whole response, and sends the client only the headers"
    correct: true
  - "Answers 405"
  - "Passes a HEAD and stores the empty answer"
explain: "proxy_cache_convert_head is on by default, so later GETs find a full copy."
```

```quiz
id: kc-min
question: "With `proxy_cache_min_uses 2;`, a URL is asked for three times in a minute. How many of the three reach the back end?"
options:
  - "One"
  - text: "Two"
    correct: true
  - "Three"
  - "None"
explain: "The first is not stored; the second reaches the count and is stored; the third is a HIT."
```

```quiz
id: kc-post
question: "Which methods does nginx cache with the default `proxy_cache_methods`?"
options:
  - text: "GET"
    correct: true
  - text: "HEAD"
    correct: true
  - "POST"
  - "Any method whose answer has Cache-Control: max-age"
explain: "GET and HEAD are always added; anything else must be listed, and rarely should be."
```

```task
id: kc-tenants
title: "One cache, two shops"
goal: |
  The setup writes `/etc/nginx/conf.d/tenants.conf`: one server for `www.example.test` and `shop.example.test`, in front of app1, with a cache that hands one site's pages to the other. Rewrite the file so that each host name has its own cache entries, and the query string still counts. Keep everything else. Reload nginx.
hints:
  - "The default key has `$proxy_host`, the back end's address, not the client's host."
  - "`proxy_cache_key $scheme://$host$request_uri;` in the location (or the server)."
setup: |
  nlab backends 1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/keys.conf
  sudo tee /etc/nginx/conf.d/tenants.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/tenants levels=1:2 keys_zone=tenants:10m;

  server {
      listen 80;
      server_name www.example.test shop.example.test;

      location / {
          proxy_cache tenants;
          proxy_cache_valid 200 10m;
          proxy_set_header Host $host;
          add_header X-Cache $upstream_cache_status;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t -q && sudo nginx -s reload
checks:
  - name: "After www asks for a page, shop gets its own"
    run: |
      t=$(date +%s%N); curl -sS -m 10 -o /dev/null "http://www.example.test/page?t=$t"; curl -sS -m 10 "http://shop.example.test/page?t=$t" | jq -r .headers.Host
    expect: shop.example.test
    within: 30
  - name: "A different query string is a different entry"
    run: |
      t=$(date +%s%N); curl -sS -m 10 -o /dev/null "http://www.example.test/page?t=$t&q=1"; curl -sS -m 10 -o /dev/null -w '%header{x-cache}' "http://www.example.test/page?t=$t&q=2"
    expect: MISS
  - name: "The same URL on the same host is still a HIT"
    run: |
      t=$(date +%s%N); curl -sS -m 10 -o /dev/null "http://shop.example.test/page?t=$t"; curl -sS -m 10 -o /dev/null -w '%header{x-cache}' "http://shop.example.test/page?t=$t"
    expect: HIT
solution: |
  sudo tee /etc/nginx/conf.d/tenants.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/tenants levels=1:2 keys_zone=tenants:10m;

  server {
      listen 80;
      server_name www.example.test shop.example.test;

      location / {
          proxy_cache tenants;
          proxy_cache_key $scheme://$host$request_uri;
          proxy_cache_valid 200 10m;
          proxy_set_header Host $host;
          add_header X-Cache $upstream_cache_status;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: kc-popular
title: "Only what is asked for twice"
goal: |
  Write `/etc/nginx/conf.d/api.conf`: a cache in `/var/cache/nginx/api` (levels `1:2`, keys zone `api` of 10 MB) and a server for `api.example.test` on port 80 that passes every request to app1 (`127.0.0.1:8081`) through it, keeps 200 answers for 10 minutes, adds a header `X-Cache` with the cache status, and stores an answer only once its URL has been asked for twice. Reload nginx.
hints:
  - "`proxy_cache_valid 200 10m;` keeps labapp's echo answers, which carry no Cache-Control."
  - "`proxy_cache_min_uses 2;`"
setup: |
  nlab backends 1
checks:
  - name: "Three requests for a new URL: MISS, MISS, HIT, and app1 served two"
    run: |
      c() { curl -sS -m 10 http://127.0.0.1:8081/count | jq -r .count; }
      u="http://api.example.test/item?t=$(date +%s%N)"
      a=$(c); s=$(for i in 1 2 3; do curl -sS -m 10 -o /dev/null -w '%header{x-cache} ' "$u"; done); b=$(c)
      echo "${s}| app1 served $((b - a)) of 3"
    expect: "MISS MISS HIT | app1 served 2 of 3"
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/api levels=1:2 keys_zone=api:10m;

  server {
      listen 80;
      server_name api.example.test;

      location / {
          proxy_cache api;
          proxy_cache_valid 200 10m;
          proxy_cache_min_uses 2;
          add_header X-Cache $upstream_cache_status;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
