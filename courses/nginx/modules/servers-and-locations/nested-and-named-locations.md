---
id: nested-and-named-locations
title: Nested, named and internal locations
summary: "A location can hold locations of its own, and the search goes down into the longest prefix before it tries the regular expressions around it, so an expression nested in a folder wins over one at the server level. See the order on a live server, read the four errors nesting refuses, then the two kinds of location a client cannot reach: named locations, targets of try_files and error_page that keep the request's URI, and locations marked internal, which answer only requests nginx redirected or made itself."
minutes: 35
objectives:
  - Nest locations, and predict which one serves a URI when prefixes and regular expressions are nested
  - Read `is outside location`, `cannot be inside the exact location`, `cannot be inside the named location` and `can be on the server level only`
  - Use a named location as the last parameter of `try_files` and the target of `error_page`, and say what it keeps of the request
  - Keep a location for internal requests with `internal`, and list the redirects and subrequests that count as internal
  - Choose between a named and an internal location for a fallback
sources:
  - title: "nginx: Module ngx_http_core_module (location)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#location
  - title: "nginx: Module ngx_http_core_module (internal)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#internal
  - title: "nginx: Module ngx_http_core_module (try_files)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#try_files
  - title: "nginx: CHANGES (nested location lookup fixed in 1.31.6)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: ngx_http_core_location() and ngx_http_core_find_location(), src/http/ngx_http_core_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c
resources:
  - title: "nginx: Module ngx_http_internal_redirect_module"
    url: https://nginx.org/en/docs/http/ngx_http_internal_redirect_module.html
    kind: reference
    note: "The NGINX Plus internal_redirect directive, one of the redirects internal locations accept."
---

## Locations inside locations

A `location` may stand in another `location`, "with some exceptions", as the docs put it. A nested location inherits the outer one's settings, by the rules [[the-configuration-language]] covered, and the search treats each level the same way:

1. At the server level, nginx finds the longest matching prefix, as in the last lesson.
2. Unless it is an exact `=` match, nginx searches the locations nested in it the same way: their longest prefix, going down again if that has nested locations too, then their regular expressions in order.
3. **A regular expression that matches inside ends the whole search.** The server level's regular expressions are not tried.
4. Otherwise nginx comes back up and tries the server level's regular expressions, unless the outer prefix was `^~`. If none matches, the deepest prefix found is used.

So an expression nested in a folder only ever sees URIs of that folder, and it comes before every expression outside it. One server to watch it with:

```console runnable
$ sudo tee /etc/nginx/conf.d/nested.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name shop.example.test;
>     default_type text/plain;
>
>     location / {
>         return 200 "A  location /\n";
>     }
>     location /shop/ {
>         return 200 "B  location /shop/\n";
>
>         location /shop/admin/ {
>             return 200 "C  /shop/admin/, inside /shop/\n";
>         }
>         location ~ \.json$ {
>             return 200 "D  ~ json, inside /shop/\n";
>         }
>     }
>     location ~ \.json$ {
>         return 200 "E  ~ json, at the server level\n";
>     }
>     location ~ \.html$ {
>         return 200 "F  ~ html, at the server level\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://shop.example.test/shop/ 2>/dev/null | grep -q '^B' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /shop/ /shop/admin/users /shop/data.json /shop/admin/users.json /shop/cart.html /data.json /about; do printf '%-24s ' $p; curl -sS -m 10 http://shop.example.test$p; done
/shop/                   B  location /shop/
/shop/admin/users        C  /shop/admin/, inside /shop/
/shop/data.json          D  ~ json, inside /shop/
/shop/admin/users.json   D  ~ json, inside /shop/
/shop/cart.html          F  ~ html, at the server level
/data.json               E  ~ json, at the server level
/about                   A  location /
```
<!-- capture: every line; D wins for both .json paths under /shop/, F wins for the .html one -->

- **`/shop/`**: the longest prefix is `/shop/`, nothing inside matched, no server-level expression matched, so `/shop/` itself answered with its `return`.
- **`/shop/admin/users`**: down into `/shop/`, then the nested prefix `/shop/admin/`.
- **`/shop/data.json`**: the nested `~ \.json$` matched inside `/shop/`, which ended the search; the server-level `~ \.json$` (E) was never tried.
- **`/shop/admin/users.json`**: inside `/shop/`, the prefix `/shop/admin/` matched, and then the regular expressions at that same level were tried, and D matched. As at the top, a regular expression beats a prefix of its own level.
- **`/shop/cart.html`**: nothing inside `/shop/` matched, so nginx came back up, and the server-level `~ \.html$` beat the prefix `/shop/`.
- **`/data.json`** and **`/about`**: outside `/shop/`, the nested locations play no part.
- **The `return` in `/shop/`** answers only when `/shop/` itself is chosen. Directives of the rewrite module, `return` among them, are not inherited by nested locations, unlike most settings.

Nesting earns its place when a folder needs settings and expressions of its own: the expressions stay inside the folder, the top level stays a list of prefixes, and a change for one folder cannot catch another's URIs. 1.31.6 fixed a bug where an error in a nested lookup could be ignored when regular expressions or predicates sat at the same level.

```console runnable
$ sudo rm /etc/nginx/conf.d/nested.conf; sudo nginx -s reload
```

### What nesting refuses

```console runnable
$ t() { printf 'server {\n    listen 8094;\n    %s\n}\n' "$1" | sudo tee /etc/nginx/conf.d/nest-test.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1; }; t 'location /shop/ { location /admin/ { } }'; t 'location = /shop { location /shop/a { } }'; t 'location @app { location /x { } }'; t 'location /shop/ { location @app { } }'; sudo rm /etc/nginx/conf.d/nest-test.conf
nginx: [emerg] location "/admin/" is outside location "/shop/" in /etc/nginx/conf.d/nest-test.conf:3
nginx: [emerg] location "/shop/a" cannot be inside the exact location "/shop" in /etc/nginx/conf.d/nest-test.conf:3
nginx: [emerg] location "/x" cannot be inside the named location "@app" in /etc/nginx/conf.d/nest-test.conf:3
nginx: [emerg] named location "@app" can be on the server level only in /etc/nginx/conf.d/nest-test.conf:3
```
<!-- capture: the four messages, each on line 3 of the test file -->

- **`t() { ...; }`** defines a small shell function for this block: it writes a server holding its argument on line 3 and prints the first line of the test. Port 8094 is only tested, never reloaded.
- **`is outside location`**: a nested prefix must start with the outer one. `/admin/` inside `/shop/` could never match a URI that reached `/shop/`. The check is skipped when either is a regular expression or a predicate, which may match anywhere.
- **`cannot be inside the exact location`**: an exact location matches one URI, so there is nothing left to choose among.
- **`cannot be inside the named location`** and **`can be on the server level only`**: named locations do not nest, either way.

## Named locations

`location @name { ... }` defines a **named location**. It has no URI: the docs say it is not used for regular request processing, only for redirection. So it lives at the server level only, holds no nested locations, and is reached only by name:

- as the last parameter of `try_files`, `try_files $uri @app;`;
- as the target of `error_page`, `error_page 404 = @app;`;
- from a back end's `X-Accel-Redirect` header, as [[fastcgi-uwsgi-and-scgi]] shows;
- from njs, which [[njs-scripting]] covers.

[[serving-static-content]] used the first two to hand requests to an application. What matters here is what a named location gets: the request as it was, with its URI and arguments unchanged, and no location search, since the name is the location. No request URI can reach it from outside: `/@app` is just a path that `location /` matches.

## internal

[`internal`](https://nginx.org/en/docs/http/ngx_http_core_module.html#internal), no parameters, context `location`, marks a location that may serve internal requests only. An external request that the search lands there gets 404. Internal requests are, per the docs:

- requests redirected by `error_page`, `index`, `random_index`, `try_files`, and NGINX Plus's `internal_redirect` (the Plus-only [ngx_http_internal_redirect_module](https://nginx.org/en/docs/http/ngx_http_internal_redirect_module.html); `try_files` and `error_page` do the same on open source);
- requests redirected by a back end's `X-Accel-Redirect` response header;
- subrequests made by SSI's `include virtual`, by the addition module, and by `auth_request` and `mirror`;
- requests changed by `rewrite`, which [[rewrites-and-redirects]] covers.

Once nginx has redirected a request internally, it stays internal for the rest of its life.

A named and an internal location side by side:

```console runnable
$ mkdir -p ~/lab/www; echo 'hello from disk' > ~/lab/www/hello.txt; sudo tee /etc/nginx/conf.d/internal.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name static.example.test;
>     default_type text/plain;
>     root /home/learner/lab/www;
>
>     location / {
>         try_files $uri @missing;
>     }
>     location @missing {
>         return 404 "named @missing: uri=$uri args=$args\n";
>     }
>     location /old/ {
>         try_files $uri /private/old-page;
>     }
>     location /private/ {
>         internal;
>         return 200 "internal /private/: uri=$uri request_uri=$request_uri\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://static.example.test/hello.txt 2>/dev/null | grep -q 'from disk' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /hello.txt '/nope?x=1' /old/report /private/old-page; do printf '%-18s ' "$p"; curl -sS -m 10 -o ~/lab/body -w '[%{http_code}] ' "http://static.example.test$p"; grep -o -m 1 -e '<title>[^<]*' -e '^[^<].*' ~/lab/body; done
/hello.txt         [200] hello from disk
/nope?x=1          [404] named @missing: uri=/nope args=x=1
/old/report        [200] internal /private/: uri=/private/old-page request_uri=/old/report
/private/old-page  [404] <title>404 Not Found
```
<!-- capture: the four answers; /private/ refuses the external request with nginx's own 404 page -->

- **`-o ~/lab/body -w '[%{http_code}] '`** saves the body and prints the status, and **`grep -o -m 1 -e '<title>[^<]*' -e '^[^<].*'`** prints the first line of a text answer, or the `<title>` of an HTML page, so each answer fits on one line.
- **`/hello.txt`**: the file exists, and `try_files` served it.
- **`/nope?x=1`**: no file, so `try_files` passed the request to `@missing`. The named location saw the URI and arguments as they came, `uri=/nope args=x=1`, and `return 404 "text"` answered with its own status and body.
- **`/old/report`**: no file, so `try_files` redirected to the URI `/private/old-page`, the search ran again for it, and the internal location answered: `$uri` is the new URI, `$request_uri` the client's.
- **`/private/old-page`** asked for directly: the same location refused it with 404, nginx's own page.

Which to use for a fallback? A named location when the request should be handled as it came, with its URI and method, typically by an application. An internal location when the fallback has a URI of its own: an error page, a file a back end names in `X-Accel-Redirect`, or the target of `auth_request`, which [[access-control-and-auth]] marks `internal` so no client can call the authentication service through nginx directly. Every internal redirect counts against the ten a request may make, which [[serving-static-content]] showed ending in a 500.

```console runnable
$ sudo rm /etc/nginx/conf.d/internal.conf; sudo nginx -s reload
```

```mistakes
- **Expecting the server-level expressions to see a nested folder's URIs first.** The search goes down into the longest prefix and tries its nested expressions before any outside it.
- **Expecting `return` in an outer location to answer for its nested ones.** Rewrite-module directives are not inherited.
- **Nesting a prefix that does not start with the outer one.** `is outside location`; it could never match.
- **Nesting a named location, or anything in one.** Named locations live at the server level, alone.
- **Linking to a named location.** No URI reaches it; `/@app` is an ordinary path.
- **Leaving an error page or an auth endpoint reachable.** Mark its location `internal`.
```

## Practice

```quiz
id: nn-nested-first
question: "location /shop/ holds a nested ~ \\.json$, and the server level has its own ~ \\.json$. Which serves /shop/a.json?"
options:
  - text: "The nested one: nginx searches inside the longest prefix first, and a match there ends the search"
    correct: true
  - "The server-level one, as it is at the top"
  - "Whichever is first in the file"
  - "location /shop/ itself"
explain: "The server level's expressions are tried only when nothing inside matched."
```

```quiz
id: nn-come-back
question: "location /shop/ holds only a nested ~ \\.json$. The server level has ~ \\.html$. Which serves /shop/a.html?"
options:
  - "location /shop/, the longest prefix"
  - text: "~ \\.html$ at the server level: nothing inside matched, so nginx came back up and tried it"
    correct: true
  - "The nested ~ \\.json$"
  - "Nothing; the request gets 404"
explain: "A regular expression still beats a plain prefix, here from the level above."
```

```quiz
id: nn-outside
question: "nginx -t says: location \"/admin/\" is outside location \"/shop/\". What is wrong?"
options:
  - "/admin/ must be a regular expression"
  - text: "A prefix nested in /shop/ must start with /shop/, or it could never match"
    correct: true
  - "Locations cannot be nested"
  - "/admin/ is defined twice"
explain: "Write location /shop/admin/ inside location /shop/."
```

```quiz
id: nn-named-keeps
question: "try_files $uri @app; sends a request for /cart?id=7 to location @app. What URI does @app see?"
options:
  - "@app"
  - "/"
  - text: "/cart, with the arguments id=7"
    correct: true
  - "Nothing; named locations have no URI"
explain: "A named location takes the request as it came, with no new location search."
```

```quiz
id: nn-internal
question: "Which of these requests may a location marked internal serve?"
options:
  - text: "A request try_files redirected to its URI"
    correct: true
  - text: "A subrequest made by auth_request"
    correct: true
  - "A client's request for its URI"
  - text: "A request a back end redirected with X-Accel-Redirect"
    correct: true
explain: "Only the client's own request is refused, with 404."
```

```task
id: nn-shop
title: A folder with rules of its own
goal: |
  Write `/etc/nginx/conf.d/shop.conf` with a server for `shop.example.test` on port 80. Use one top-level location for `/shop/` with nested locations inside it, so that:

  - `/shop/` and any other path under it answer `shop`;
  - paths under `/shop/cart/` answer `cart`;
  - any path under `/shop/` that ends in `.json`, `/shop/cart/` included, answers `shop json`;
  - any other path that ends in `.json` answers `json`;
  - everything else answers `site`.

  Reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/shop.conf /etc/nginx/conf.d/nested.conf /etc/nginx/conf.d/internal.conf /etc/nginx/conf.d/nest-test.conf
  sudo nginx -t && sudo nginx -s reload
hints:
  - "Nested in `location /shop/`: `location /shop/cart/` and a `~ \\.json$`."
  - "A second `~ \\.json$` at the server level catches the rest."
checks:
  - name: /shop/ and /shop/x answer shop
    run: for p in /shop/ /shop/x; do curl -sS -m 10 "http://shop.example.test$p" 2>&1 | head -n 1; done
    expect: |
      shop
      shop
    within: 30
  - name: /shop/cart/1 answers cart
    run: curl -sS -m 10 http://shop.example.test/shop/cart/1 2>&1 | head -n 1
    expect: cart
  - name: .json under /shop/ answers shop json
    run: for p in /shop/a.json /shop/cart/a.json; do curl -sS -m 10 "http://shop.example.test$p" 2>&1 | head -n 1; done
    expect: |
      shop json
      shop json
  - name: Other .json answers json, the rest site
    run: for p in /a.json /about; do curl -sS -m 10 "http://shop.example.test$p" 2>&1 | head -n 1; done
    expect: |
      json
      site
  - name: /shop/cart/ and a regular expression are nested in /shop/
    run: |
      crossplane parse /etc/nginx/nginx.conf 2>&1 | jq -r '[.. | objects | select(.directive? == "location" and .args == ["/shop/"]) | .block[]? | select(.directive == "location") | .args[0]] | sort | join(" ")' 2>&1
    match: '/shop/cart/ ~\*?'
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      default_type text/plain;

      location / {
          return 200 "site\n";
      }
      location /shop/ {
          return 200 "shop\n";

          location /shop/cart/ {
              return 200 "cart\n";
          }
          location ~ \.json$ {
              return 200 "shop json\n";
          }
      }
      location ~ \.json$ {
          return 200 "json\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: nn-reports
title: Reports for nginx only
goal: |
  The setup writes `/etc/nginx/conf.d/admin.conf`, a server for `admin.example.test` serving files from `/home/learner/lab/admin`, where it puts `hello.txt`. Add a location for `/reports/` that answers `report` and serves internal requests only, and make every request for a file that does not exist fall back to the URI `/reports/missing`. `/hello.txt` must still be served, and a client asking for `/reports/` or anything under it must get 404. Reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/nested.conf /etc/nginx/conf.d/internal.conf /etc/nginx/conf.d/nest-test.conf
  mkdir -p /home/learner/lab/admin
  echo 'hello admin' > /home/learner/lab/admin/hello.txt
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      default_type text/plain;
      root /home/learner/lab/admin;

      location / {
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
hints:
  - "`try_files $uri /reports/missing;` in `location /`."
  - "`internal;` in `location /reports/`, with `return 200 \"report\\n\";`."
checks:
  - name: A missing file falls back to the report
    run: curl -sS -m 10 http://admin.example.test/nope 2>&1 | head -n 1
    expect: report
    within: 30
  - name: hello.txt is still served
    run: curl -sS -m 10 http://admin.example.test/hello.txt 2>&1 | head -n 1
    expect: hello admin
  - name: A client asking for /reports/ gets 404
    run: for p in /reports/ /reports/missing; do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' "http://admin.example.test$p" 2>&1; done
    expect: |
      404
      404
solution: |
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      default_type text/plain;
      root /home/learner/lab/admin;

      location / {
          try_files $uri /reports/missing;
      }
      location /reports/ {
          internal;
          return 200 "report\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
