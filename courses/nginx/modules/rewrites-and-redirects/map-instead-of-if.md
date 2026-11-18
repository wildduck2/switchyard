---
id: map-instead-of-if
title: "map instead of if"
summary: "Most ifs compute a value and then act on it. A map computes the value once, in the http block, from any variables, and leaves a directive that takes a variable to act, with no branch in the location. Build a redirect table with a server-level return, see why a predicate location is not a safe home for it, send headers only when they apply, test two conditions at once, and pick a back end by cookie, all without an if in a location."
minutes: 30
objectives:
  - "Replace a location-level `if` with a `map` and a directive that takes its variable"
  - "Build a redirect table from exact and regex sources, with named captures in its values, and keep the query"
  - "Say why a predicate location (1.31.5) misses requests that a regex location takes"
  - "Send a header only when a `map` gives it a value, since an empty `add_header` value sends nothing"
  - "Test two conditions at once with a `map` on a combined string"
  - "Choose an upstream group by cookie with `proxy_pass http://$variable`"
sources:
  - title: "nginx: Module ngx_http_map_module"
    url: https://nginx.org/en/docs/http/ngx_http_map_module.html
  - title: "nginx: location (predicate locations)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#location
  - title: "nginx: add_header"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_header
  - title: "nginx: proxy_pass"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass
  - title: "nginx source: src/http/modules/ngx_http_headers_filter_module.c (an empty value adds nothing)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_headers_filter_module.c
  - title: "nginx: Regular expression captures"
    url: https://nginx.org/en/docs/regex_captures.html
---

## Compute, then act

Look at what the last lesson's `if` blocks did: test a header and add a header, test a cookie and pick a value, test a path and redirect. Each is a value worked out from the request, then used. [`map`](https://nginx.org/en/docs/http/ngx_http_map_module.html) does the first half on its own:

| Syntax | Default | Context |
| --- | --- | --- |
| `map string $variable { ... }` | none | `http` |

"Creates a new variable whose value depends on values of one or more of the source variables specified in the first parameter." Each line inside is a source value and the result for it; "Source values are specified as strings or regular expressions", "Strings are matched ignoring the case", a regular expression starts with `~` (or `~*` without case), and `default` gives the value when nothing matches, an empty string if it is left out. "The resulting value can contain text, variable (0.9.0), and their combination (1.11.0)." And it costs nothing until used: "Since variables are evaluated only when they are used, the mere declaration even of a large number of "map" variables does not add any extra costs to request processing."

The second half is a directive that takes a variable: `return`, `add_header`, `proxy_pass`, `root`, `expires`, `access_log ... if=`, a `limit_req` key. With both, nothing in the location branches, and nothing switches the request's settings. This lesson uses `map` only as the way out of `if`; [[variables-and-maps]] teaches the rest of it: `hostnames`, `include`, `volatile`, the order of matching and the hash sizes.

## A redirect table

```sh runnable
sudo tee /etc/nginx/conf.d/moves.conf > /dev/null <<'EOF'
map $uri $moved_to {
    /about.html                          /about/;
    /blog/2019/hello                     /posts/hello/;
    ~^/products/(?<id>[0-9]+)\.html$     /shop/item/$id;
}

server {
    listen 80;
    server_name example.test;
    default_type text/plain;

    if ($moved_to) {
        return 301 $moved_to$is_args$args;
    }

    location / {
        return 200 "page $uri\n";
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/about/ 2>/dev/null | grep -q '^page' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /about.html /ABOUT.HTML '/blog/2019/hello?ref=feed' /products/42.html /about/; do printf '%-26s ' $p; curl -sS -m 10 -o /dev/null -w '%{http_code} %header{location}\n' "http://example.test$p"; done
/about.html                301 http://example.test/about/
/ABOUT.HTML                301 http://example.test/about/
/blog/2019/hello?ref=feed  301 http://example.test/posts/hello/?ref=feed
/products/42.html          301 http://example.test/shop/item/42
/about/                    200
```
<!-- capture: four redirects, the upper-case one included, and a 200 -->

- **`map $uri $moved_to`** in `http` (every file in `conf.d` is in `http`): the source is the path, the result the new one.
- **Strings ignore case**, so `/ABOUT.HTML` moved too. A table of exact old URLs is checked as a hash, fast for thousands of lines; regular expressions are tried after the strings, in order ([[variables-and-maps]]).
- **`~^/products/(?<id>[0-9]+)\.html$`** captures `id`, and the value `/shop/item/$id` uses it: a map's captures are there for its own values, and named ones for later directives too ([[the-configuration-language]]).
- **`if ($moved_to) { return 301 ...; }` at server level** is the last lesson's safe kind: a branch around one `return`. The table can grow without touching it.
- **`$is_args$args`**: `return` does not add the client's query by itself. `$is_args` is `?` when there is a query and empty when there is none.

### Why not a predicate location

nginx 1.31.5 added predicate locations, which [[servers-and-locations]] taught: `location $variable { ... }` matches when the variable "is not empty and is not equal to "0"". It looks made for this, `location $moved_to { return 301 $moved_to; }`, until you read where predicates come in the search: "If no match with a regular expression is found, predicate locations are checked in the order of their appearance in the configuration file." A regex location that matches the old URL wins first:

```console runnable
$ sudo tee /etc/nginx/conf.d/moves-predicate.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name www.example.test;
>     default_type text/plain;
>
>     location $moved_to {
>         return 301 $moved_to;
>     }
>     location / {
>         return 200 "page $uri\n";
>     }
>     location ~ \.html$ {
>         return 200 "html page $uri\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://www.example.test/x 2>/dev/null | grep -q '^page' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /blog/2019/hello /about.html /products/42.html; do printf '%-18s ' $p; curl -sS -m 10 -w ' %{http_code} %header{location}\n' -o /dev/null "http://www.example.test$p"; done; curl -sS -m 10 http://www.example.test/about.html
/blog/2019/hello    301 http://www.example.test/posts/hello/
/about.html         200
/products/42.html   200
html page /about.html
```
<!-- capture: the predicate redirects /blog/2019/hello, but the two .html URLs land in the regex location -->

`/blog/2019/hello` matched only `location /`, so the predicate was checked and redirected. `/about.html` and `/products/42.html` matched `~ \.html$`, and the predicate never ran. The same map, read by a server-level `return`, sees every request; read by a predicate location, it sees only those no regex location took. Predicate locations are for choosing a configuration, not for rules that must hold for every URL.

```console runnable
$ sudo rm /etc/nginx/conf.d/moves-predicate.conf; sudo nginx -s reload
```

## Headers that are there or not

`add_header` takes a variable, and [`add_header`](https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_header)'s page does not say what an empty one does. The headers filter's source does: `ngx_http_add_header()` adds the field only `if (value->len)`. So a map that gives an empty value turns a header off for that request:

```sh runnable
sudo tee /etc/nginx/conf.d/headers.conf > /dev/null <<'EOF'
map $http_x_debug $debug_header {
    ""        "";
    default   on;
}

map $request_uri $robots {
    ~^/drafts/    "noindex, nofollow";
    ~^/staging/   "noindex";
}

server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/spa;

    location / {
        add_header X-Content-Type-Options nosniff;
        add_header X-Debug $debug_header;
        add_header X-Robots-Tag $robots;
        try_files $uri /index.html;
    }
}
EOF
```

```console runnable
$ mkdir -p ~/lab/spa; printf 'spa shell\n' > ~/lab/spa/index.html; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://static.example.test/ 2>/dev/null | grep -q spa || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for r in '/blog/a' '/drafts/b' '/staging/c'; do for h in '' 'X-Debug: 1'; do printf '%-10s %-11s ' $r "${h:-no header}"; curl -sS -m 10 -D - -o /dev/null ${h:+-H "$h"} "http://static.example.test$r" | tr -d '\r' | grep '^X-' | tr '\n' ' '; echo; done; done
/blog/a    no header   X-Content-Type-Options: nosniff
/blog/a    X-Debug: 1  X-Content-Type-Options: nosniff X-Debug: on
/drafts/b  no header   X-Content-Type-Options: nosniff X-Robots-Tag: noindex, nofollow
/drafts/b  X-Debug: 1  X-Content-Type-Options: nosniff X-Debug: on X-Robots-Tag: noindex, nofollow
/staging/c no header   X-Content-Type-Options: nosniff X-Robots-Tag: noindex
/staging/c X-Debug: 1  X-Content-Type-Options: nosniff X-Debug: on X-Robots-Tag: noindex
```
<!-- capture: nosniff on every line, X-Debug only with the request header, X-Robots-Tag only under /drafts/ and /staging/; every request answered by index.html -->

- **`map $http_x_debug $debug_header`**: an absent header is an empty `$http_x_debug`, which the `""` line maps to an empty value; any other value maps to `on`.
- **`map $request_uri $robots`** has no `default`, so it is empty outside the two folders. Its source is `$request_uri`, not `$uri`, for a reason that is easy to miss: a map is worked out when it is first used, and `add_header` uses it when the response headers go out, after `try_files` has sent `/drafts/b` to `/index.html`. By then `$uri` is `/index.html`, and a map on `$uri` would match nothing; `$request_uri` is still what the client asked for.
- **Three `add_header` lines in one location**, no `if`: all three are this location's own, and `try_files` is untouched, which `/blog/a`, `/drafts/b` and `/staging/c` show by all getting `index.html`. This is the last lesson's broken location, mended without a branch.
- `${h:+-H "$h"}` is the shell's way of adding `-H "$h"` only when `$h` is not empty.

## Two conditions at once

The first parameter of `map` is a string, and "Before version 0.9.0 only a single variable could be specified in the first parameter": since then it can join several, and one regular expression can test them together. Writes without an API key, refused at server level:

```console runnable
$ sudo tee /etc/nginx/conf.d/writes.conf > /dev/null <<'EOF'
> map "$request_method:$http_x_api_key" $write_without_key {
>     default                              0;
>     ~^(POST|PUT|PATCH|DELETE):$          1;
> }
>
> server {
>     listen 80;
>     server_name api.example.test;
>     default_type text/plain;
>
>     if ($write_without_key) {
>         return 401 "an API key is needed to write\n";
>     }
>
>     location / {
>         return 200 "$request_method done\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q done || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://api.example.test/; curl -sS -m 10 -X POST -w '%{http_code}\n' http://api.example.test/; curl -sS -m 10 -X POST -H 'X-Api-Key: k1' http://api.example.test/
GET done
an API key is needed to write
401
POST done
```
<!-- capture: GET passes, POST without a key gets 401, POST with one passes -->

The source string is, for example, `POST:` for a POST with no key and `POST:k1` with one; `:$` in the expression means "nothing after the colon". The same with `if` would take the step-by-step `set` of the last lesson, three `if` blocks for one rule.

## A back end by cookie

The `if` people write here, `if ($cookie_beta) { proxy_pass http://beta; }`, puts a content handler in an `if`, the family of the wiki's crash. A `map` and a variable in `proxy_pass` do it with no branch:

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082

$ sudo tee /etc/nginx/conf.d/beta.conf > /dev/null <<'EOF'
> upstream stable { server 127.0.0.1:8081; }
> upstream beta   { server 127.0.0.1:8082; }
>
> map $cookie_beta $pool {
>     default   stable;
>     1         beta;
> }
>
> server {
>     listen 80;
>     server_name shop.example.test;
>
>     location / {
>         proxy_pass http://$pool;
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://shop.example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://shop.example.test/cart | jq -r .app; curl -sS -m 10 -b 'beta=1' http://shop.example.test/cart | jq -r .app; curl -sS -m 10 -b 'beta=0' http://shop.example.test/cart | jq -r .app
app1
app2
app1
```
<!-- capture: app1 without the cookie, app2 with beta=1, app1 with beta=0 -->

- **`$cookie_beta`** is the value of the cookie named `beta`, empty without one.
- **`proxy_pass http://$pool;`** with a variable: "if an address is specified as a domain name, the name is searched among the described server groups, and, if not found, is determined using a resolver" ([`proxy_pass`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass)). `stable` and `beta` are upstream groups in this configuration, so no resolver is needed; a name that is not a group would need one ([[upstreams-and-load-balancing]]).
- **No `if`, no URI in `proxy_pass`**: with a variable, the request's URI goes as it is, `/cart`.

```console runnable
$ sudo rm /etc/nginx/conf.d/moves.conf /etc/nginx/conf.d/headers.conf /etc/nginx/conf.d/writes.conf /etc/nginx/conf.d/beta.conf; sudo nginx -s reload; nlab stop
stopped: app1 app2
```

## When if is still the answer

Not every `if` goes. The server-level ones around a `return`, the maintenance file test, the method check of the last lesson, are clear and safe. The rule is about where and what: an `if` in a location holds at most a `return` or a `rewrite ... last`; anything that computes a value is a `map`; anything about files is `try_files`.

```mistakes
- **A `map` inside a `server`.** It belongs in `http`; `nginx -t` says it is not allowed here.
- **Forgetting that map strings ignore case.** `/ABOUT.HTML` matches `/about.html`; use a `~` expression when case matters.
- **A `return 301 $moved_to;` that loses the query.** Add `$is_args$args`.
- **A redirect table behind a predicate location.** Regex locations come first and take the requests; read the map at server level.
- **A map on `$uri` read after `try_files`, `index` or `error_page`.** It sees the URI they redirected to; map `$request_uri` for what the client asked.
- **`proxy_pass http://$name` with a name that is not an upstream group, and no resolver.** nginx cannot resolve it at run time.
```

## Practice

```quiz
id: mp-lazy
question: "A configuration declares 200 map variables, and a request uses one. How many maps does nginx evaluate for it?"
options:
  - "200"
  - text: "1"
    correct: true
  - "None: maps are worked out at start-up"
  - "All those in the same file"
explain: "A map variable is computed the first time a request uses it."
```

```quiz
id: mp-empty
question: "`add_header X-Robots-Tag $robots;` and `$robots` is empty for this request. What is sent?"
options:
  - "`X-Robots-Tag:` with an empty value"
  - text: "No X-Robots-Tag header"
    correct: true
  - "`X-Robots-Tag: 0`"
  - "An error in the log"
explain: "The headers filter adds a field only when its value is not empty."
```

```quiz
id: mp-predicate
question: "A server has `location $moved_to { return 301 $moved_to; }`, `location / { ... }` and `location ~ \\.php$ { ... }`. A client asks for `/old.php`, which the map moves. What happens?"
options:
  - "A 301 from the predicate location"
  - text: "The regex location answers; the predicate is never checked"
    correct: true
  - "location / answers"
  - "nginx -t refuses two kinds of location in one server"
explain: "Predicate locations are checked only when no regex location matched."
```

```quiz
id: mp-and
question: "Which map source lets one regular expression test the method and a header together?"
options:
  - "`map $request_method,$http_x_key $v`"
  - text: "`map \"$request_method:$http_x_key\" $v`"
    correct: true
  - "`map $request_method $v` with `$http_x_key` inside each line"
  - "Only nested ifs can"
explain: "The first parameter is a string, and it can join several variables."
```

```task
id: mp-moves
title: A redirect table
goal: |
  Write `/etc/nginx/conf.d/shop-moves.conf` with a `map` and a server for `shop.example.test`:

  - `/old-shoes` moves to `/shoes/`, and `/old-hats` to `/hats/`;
  - any `/sale/YEAR/NAME`, with a four-digit YEAR and a lowercase NAME, moves to `/offers/NAME`;
  - each move is a 301 that keeps the client's query;
  - every other path answers 200 with `shop: ` and the path, `return 200 "shop: $uri\n";`.

  Map strings ignore case, so `/OLD-HATS` moves too. No `if` inside a location. Reload. (The setup removes the lesson's files, whose maps and server names would clash with yours.)
setup: |
  cd /etc/nginx/conf.d && sudo rm -f moves.conf moves-predicate.conf headers.conf writes.conf beta.conf && sudo nginx -s reload
hints:
  - "An expression with `{4}` must be quoted: `\"~^/sale/[0-9]{4}/(?<item>[a-z]+)$\"  /offers/$item;`."
  - "At server level: `if ($moved_to) { return 301 $moved_to$is_args$args; }`."
checks:
  - name: /old-shoes moves to /shoes/
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %header{location}' http://shop.example.test/old-shoes 2>&1
    expect: 301 http://shop.example.test/shoes/
    within: 30
  - name: /OLD-HATS moves to /hats/
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %header{location}' http://shop.example.test/OLD-HATS 2>&1
    expect: 301 http://shop.example.test/hats/
  - name: /sale/2024/boots?c=red moves to /offers/boots, query kept
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %header{location}' 'http://shop.example.test/sale/2024/boots?c=red' 2>&1
    expect: 301 http://shop.example.test/offers/boots?c=red
  - name: /sale/24/boots is not moved
    run: curl -sS -m 10 -w ' %{http_code}' http://shop.example.test/sale/24/boots 2>&1 | tr '\n' ' '
    match: 'shop: /sale/24/boots\s+200'
  - name: /shoes/ answers 200
    run: curl -sS -m 10 http://shop.example.test/shoes/ 2>&1 | head -c 200
    expect: "shop: /shoes/"
solution: |
  sudo tee /etc/nginx/conf.d/shop-moves.conf > /dev/null <<'EOF'
  map $uri $moved_to {
      /old-shoes                             /shoes/;
      /old-hats                              /hats/;
      "~^/sale/[0-9]{4}/(?<item>[a-z]+)$"    /offers/$item;
  }

  server {
      listen 80;
      server_name shop.example.test;
      default_type text/plain;

      if ($moved_to) {
          return 301 $moved_to$is_args$args;
      }

      location / {
          return 200 "shop: $uri\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: mp-robots
title: A header by path, with no if
goal: |
  Write `/etc/nginx/conf.d/robots.conf` with a server for `admin.example.test` that answers every path with 200 and the text `page`. Answers for paths under `/drafts/` and `/preview/` carry `X-Robots-Tag: noindex`; all others carry no `X-Robots-Tag`. Use a `map`, and no `if` anywhere in the file. Reload. (The setup removes the lesson's files, whose maps would clash with yours.)
setup: |
  cd /etc/nginx/conf.d && sudo rm -f moves.conf moves-predicate.conf headers.conf writes.conf beta.conf && sudo nginx -s reload
hints:
  - "A map with two `~^/drafts/` and `~^/preview/` lines and no `default` is empty elsewhere."
  - "`add_header X-Robots-Tag $robots;` sends nothing when `$robots` is empty."
checks:
  - name: /drafts/a carries the header
    run: |
      curl -sS -m 10 -D - -o /dev/null http://admin.example.test/drafts/a 2>&1 | tr -d '\r' | grep -i '^x-robots-tag:' | tr 'A-Z' 'a-z'
    expect: "x-robots-tag: noindex"
    within: 30
  - name: /preview/b carries the header
    run: |
      curl -sS -m 10 -D - -o /dev/null http://admin.example.test/preview/b 2>&1 | tr -d '\r' | grep -i '^x-robots-tag:' | tr 'A-Z' 'a-z'
    expect: "x-robots-tag: noindex"
  - name: /blog/c has no such header and answers page
    run: |
      curl -sS -m 10 -D - -o /dev/null http://admin.example.test/blog/c 2>&1 | tr -d '\r' | grep -ci '^x-robots-tag:'; curl -sS -m 10 http://admin.example.test/blog/c 2>&1 | head -n 1
    expect: |
      0
      page
  - name: no if in the file
    run: sudo grep -c -E '(^|[^a-z_])if *\(' /etc/nginx/conf.d/robots.conf 2>&1
    expect: "0"
solution: |
  sudo tee /etc/nginx/conf.d/robots.conf > /dev/null <<'EOF'
  map $uri $robots {
      ~^/drafts/     noindex;
      ~^/preview/    noindex;
  }

  server {
      listen 80;
      server_name admin.example.test;
      default_type text/plain;

      location / {
          add_header X-Robots-Tag $robots;
          return 200 "page\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
