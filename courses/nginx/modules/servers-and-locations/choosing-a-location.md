---
id: choosing-a-location
title: Choosing a location
summary: "Inside its server, a request is served by one location, and nginx picks it by rules that do not follow the order of the file: the longest prefix is remembered, = stops the search, ^~ skips the regular expressions, and the regular expressions are tried in order, the first match winning over any prefix. Predict and check the location for a dozen URIs, see that nginx matches the decoded, normalized path without its query, watch merge_slashes and its default-server catch, see the search run again after an index redirect, and read the trailing-slash 301 and the duplicate-location error."
minutes: 45
objectives:
  - Write prefix, `=`, `^~`, `~` and `~*` locations, and say what each matches
  - Predict the location for a URI from the search order, longest prefix first, then regular expressions in file order, and check it with curl
  - Say what URI nginx matches against, decoded, with `.` and `..` resolved and slashes merged, without the query string, and read `$uri` against `$request_uri`
  - Turn `merge_slashes` off where it takes effect, and say why it is better left on
  - Show that an internal redirect, from `index` here, runs the location search again
  - Explain the 301 nginx sends for a prefix location with a trailing slash and a proxy, and read `duplicate location`
sources:
  - title: "nginx: Module ngx_http_core_module (location)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#location
  - title: "nginx: Module ngx_http_core_module (merge_slashes)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#merge_slashes
  - title: "nginx: How nginx processes a request (a simple PHP site configuration)"
    url: https://nginx.org/en/docs/http/request_processing.html#simple_php_site_configuration
  - title: "nginx: Server names (Virtual server selection)"
    url: https://nginx.org/en/docs/http/server_names.html#virtual_server_selection
  - title: "nginx: CHANGES (startup speedup with many locations in 1.25.3)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: ngx_http_core_find_location(), src/http/ngx_http_core_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c
resources:
  - title: "nginx: Regular expression captures"
    url: https://nginx.org/en/docs/regex_captures.html
    kind: reference
    note: "What a regular-expression location's groups give the directives inside it."
  - title: "RFC 3986: removing dot segments"
    url: https://www.rfc-editor.org/rfc/rfc3986#section-5.2.4
    kind: spec
    note: "The algorithm behind resolving . and .. in a path."
---

## The kinds of location

[`location`](https://nginx.org/en/docs/http/ngx_http_core_module.html#location) sets configuration for the requests whose URI it matches. Its context is `server` or another `location`, and it has three forms:

- `location [ = | ~ | ~* | ^~ ] uri { ... }`, by the URI, this lesson;
- `location @name { ... }`, a named location, next lesson;
- `location $variable { ... }`, a predicate location (1.31.5), the last lesson.

The first form has five kinds:

| Written | Kind | Matches |
| --- | --- | --- |
| `location /docs/` | prefix | URIs that start with `/docs/` |
| `location = /` | exact | the URI `/` and nothing else |
| `location ^~ /static/` | prefix, no regex | URIs that start with `/static/`; when it is the longest prefix, regular expressions are not tried |
| `location ~ \.json$` | regular expression | URIs the expression matches, case counting |
| `location ~* \.png$` | regular expression | the same, ignoring case |

A prefix is plain text and matches only at the start of the URI; it is case-sensitive on Linux. A regular expression matches anywhere unless it is anchored with `^` or `$`. A location whose expression has a `{` or `;` needs quotes, as [[the-configuration-language]] showed.

## The search

nginx finds the location in this order ([`location`](https://nginx.org/en/docs/http/ngx_http_core_module.html#location) describes it, and `ngx_http_core_find_location()` does it):

1. **It checks every prefix location and remembers the longest that matches**, whatever their order in the file. An exact `=` location that matches ends the search at once.
2. **If the longest prefix has `^~`**, the search ends there, and it is used.
3. **It tries the regular expressions in the order they appear.** The first that matches ends the search and is used, even over a longer prefix.
4. Since 1.31.5, if no regular expression matched, it tries the predicate locations, in order.
5. **If nothing in 3 or 4 matched, the prefix remembered in 1 is used.**

So the file's order matters for regular expressions only, and a regular expression beats a prefix unless the prefix is `=` or `^~`. Nine locations to see it with:

```console runnable
$ sudo tee /etc/nginx/conf.d/locations.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name example.test;
>     default_type text/plain;
>
>     location = / {
>         return 200 "1 exact = /  uri=$uri\n";
>     }
>     location / {
>         return 200 "2 prefix /  uri=$uri\n";
>     }
>     location /docs/ {
>         return 200 "3 prefix /docs/  uri=$uri\n";
>     }
>     location /docs/api/ {
>         return 200 "4 prefix /docs/api/  uri=$uri\n";
>     }
>     location ^~ /static/ {
>         return 200 "5 ^~ /static/  uri=$uri\n";
>     }
>     location ~ \.json$ {
>         return 200 "6 regex ~ json  uri=$uri\n";
>     }
>     location ~* \.(png|jpe?g)$ {
>         return 200 "7 regex ~* images  uri=$uri\n";
>     }
>     location ~ ^/docs/.+\.json$ {
>         return 200 "8 regex ~ docs json  uri=$uri\n";
>     }
>     location /api {
>         return 200 "9 prefix /api  uri=$uri\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -q '^1 exact' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in / /index.html /docs/intro.html /docs/api/v1.html /docs/api/v1.json /docs/x.json /static/logo.png /img/logo.PNG '/img/logo.png?v=2.json' /DOCS/intro.html /data.JSON /api/users /api-docs/; do printf '%-24s ' "$p"; curl -sS -m 10 "http://example.test$p"; done
/                        1 exact = /  uri=/
/index.html              2 prefix /  uri=/index.html
/docs/intro.html         3 prefix /docs/  uri=/docs/intro.html
/docs/api/v1.html        4 prefix /docs/api/  uri=/docs/api/v1.html
/docs/api/v1.json        6 regex ~ json  uri=/docs/api/v1.json
/docs/x.json             6 regex ~ json  uri=/docs/x.json
/static/logo.png         5 ^~ /static/  uri=/static/logo.png
/img/logo.PNG            7 regex ~* images  uri=/img/logo.PNG
/img/logo.png?v=2.json   7 regex ~* images  uri=/img/logo.png
/DOCS/intro.html         2 prefix /  uri=/DOCS/intro.html
/data.JSON               2 prefix /  uri=/data.JSON
/api/users               9 prefix /api  uri=/api/users
/api-docs/               9 prefix /api  uri=/api-docs/
```
<!-- capture: every line; the list below explains each winner -->

- **`/`**: the exact location ended the search before anything else was looked at. `location = /` is worth having on a busy front page for that reason; it also leaves `location /` for everything else.
- **`/index.html`**: only `/` is a prefix of it, and no regular expression matched.
- **`/docs/api/v1.html`**: `/`, `/docs/` and `/docs/api/` all match; the longest wins, though it is written after the others.
- **`/docs/api/v1.json`**: the longest prefix is `/docs/api/`, but `~ \.json$` matched in step 3, and a regular expression beats a prefix.
- **`/docs/x.json`**: both `~ \.json$` (6) and `~ ^/docs/.+\.json$` (8) match. The first in the file wins, so 8 is never used for any URI: a more specific expression must come before a general one.
- **`/static/logo.png`**: `^~ /static/` is the longest prefix, so step 3 was skipped and `~* \.(png|jpe?g)$` never ran.
- **`/img/logo.PNG`**: `~*` ignores case. **`/data.JSON`**: `~` does not, so `\.json$` failed and the prefix `/` was used.
- **`/img/logo.png?v=2.json`**: the query string is not part of what is matched, so `\.json$` never saw `.json`, and `$uri` has no query.
- **`/DOCS/intro.html`**: prefixes count case, and `/DOCS/` is not `/docs/`.
- **`/api/users`** and **`/api-docs/`**: the prefix `/api` has no trailing slash, so it matches every URI that starts with those four characters. Write `location /api/` when a folder is meant.

## The URI nginx matches

nginx matches the location against `$uri`, the normalized path: `%XX` sequences decoded, `.` and `..` resolved, runs of slashes merged into one, and no query. `$request_uri` keeps the request's original text:

```console runnable
$ for p in /%64ocs/intro.html /static/../docs/intro.html /docs/../static/a.png //docs//intro.html; do printf '%-28s ' "$p"; curl -sS -m 10 --path-as-is "http://example.test$p"; done
/%64ocs/intro.html           3 prefix /docs/  uri=/docs/intro.html
/static/../docs/intro.html   3 prefix /docs/  uri=/docs/intro.html
/docs/../static/a.png        5 ^~ /static/  uri=/static/a.png
//docs//intro.html           3 prefix /docs/  uri=/docs/intro.html

$ curl -sS -m 10 --path-as-is -o /dev/null -w '%{http_code}\n' http://example.test/../etc/passwd
400
```
<!-- capture: the four normalized URIs, and 400 for a path that climbs above the root -->

- **`--path-as-is`** stops curl from resolving `..` itself, so nginx gets the path as typed.
- **`%64`** is `d`: decoded, `/%64ocs/` is `/docs/`. A rule written against the raw path, as a firewall in front of nginx might be, would miss it; the location does not.
- **`..`** removes the segment before it, so `/static/../docs/intro.html` is a `/docs/` request, and a `^~ /static/` location cannot be left or entered by dots.
- **`//docs//intro.html`** has its slashes merged, by `merge_slashes`.
- **`/../etc/passwd`** would climb above the root, and nginx answers 400 rather than guess.

### merge_slashes

[`merge_slashes`](https://nginx.org/en/docs/http/ngx_http_core_module.html#merge_slashes) `on | off`, default `on`, context `http` and `server`, turns the merging of slashes on or off. The docs explain why it is on: without it, `//docs//intro.html` does not start with `/docs/`, so prefix and regular-expression locations stop matching as meant. It can be turned off for URIs that carry base64 data, whose alphabet includes `/`, though the docs advise against it for security. A location that guards `/admin/` would not see `//admin/`.

It also has the catch the last lesson named: nginx applies it while it reads the request line, before it knows the name, so the value comes from the default server of the address and port. `example.test` is not the default here; `default.conf`, read first, is:

```console runnable
$ sudo sed -i 's/server_name example.test;/server_name example.test;\n    merge_slashes off;\n    add_header X-Merge-Slashes off;/' /etc/nginx/conf.d/locations.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -D - http://example.test/ 2>/dev/null | grep -qi '^x-merge-slashes' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -i http://example.test//docs//intro.html | grep -i -e '^x-merge-slashes' -e 'prefix'
X-Merge-Slashes: off
3 prefix /docs/  uri=/docs/intro.html

$ sudo sed -i -e '/merge_slashes off;/d' -e '/X-Merge-Slashes/d' /etc/nginx/conf.d/locations.conf; printf 'merge_slashes off;\n' | sudo tee /etc/nginx/conf.d/slashes.conf > /dev/null; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test//docs//intro.html 2>/dev/null | grep -q '^2 ' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://example.test//docs//intro.html
2 prefix /  uri=//docs//intro.html

$ sudo rm /etc/nginx/conf.d/slashes.conf; sudo nginx -s reload
```
<!-- capture: off in the example.test server changes nothing (the header shows the new configuration is live); off in http, which reaches the default server, keeps the slashes and sends the request to location / -->

- **`sed 's/A/A\n    merge_slashes off;\n    add_header .../'`** adds two lines after `server_name`: GNU sed writes `\n` in the replacement as a newline.
- **`add_header X-Merge-Slashes off;`** puts a header on this server's answers, as [[headers-and-cors]] covers. It is there only so the loop can tell the new configuration from the old, since the answer itself does not change. `-D -` prints the headers and `-i` puts them before the body.
- **In the `example.test` server, nothing changed**: the request was read in the default server's configuration, which merges, and only then moved to `example.test`.
- **`slashes.conf`** holds one line, read in the `http` context, so every server inherits it, the default too. Now the slashes stayed, `//docs//intro.html` matched no prefix but `/`, and `$uri` shows them.

Leave it on unless an application needs the slashes, and then only for that address and port.

## The search runs again after an internal redirect

When something inside nginx changes the URI, an **internal redirect**, the location search starts again for the new URI, in the same server. `index` is one: [How nginx processes a request](https://nginx.org/en/docs/http/request_processing.html#simple_php_site_configuration) walks through a PHP site where a request for `/` becomes `/index.php` and lands in the `.php` location. The same, with a `return` standing in for the PHP back end that [[fastcgi-uwsgi-and-scgi]] sets up:

```console runnable
$ mkdir -p ~/lab/site; printf '<?php echo "hello"; ?>\n' > ~/lab/site/index.php; sudo tee /etc/nginx/conf.d/php.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name shop.example.test;
>     default_type text/plain;
>     root /home/learner/lab/site;
>
>     location / {
>         index index.html index.php;
>     }
>     location ~ \.php$ {
>         return 200 "the .php location: uri=$uri request_uri=$request_uri\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://shop.example.test/ 2>/dev/null | grep -q 'php location' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://shop.example.test/
the .php location: uri=/index.php request_uri=/
```
<!-- capture: / ended in the .php location with $uri /index.php -->

1. **`/`** matched only `location /`, and no regular expression.
2. **`index index.html index.php;`** looked for `index.html` in the folder, found none, found `index.php`, and redirected internally to `/index.php`.
3. **The search ran again** for `/index.php`, `~ \.php$` matched, and it answered. `$uri` is the new URI; `$request_uri` is still what the client asked for.

`try_files`, `error_page`, `rewrite` and others redirect in the same way; [[serving-static-content]] used the first two. A request may be redirected internally ten times, as that module showed.

## The trailing-slash redirect

One special case in the search. When a prefix location ends with `/` and its requests go to a back end, with `proxy_pass`, `fastcgi_pass`, `uwsgi_pass`, `scgi_pass`, `memcached_pass` or `grpc_pass`, a request for the same URI without the slash gets a permanent redirect to the URI with it:

```console runnable
$ sudo sed -i 's|^    location /api {|    location /app/ {\n        proxy_pass http://127.0.0.1:8081;\n    }\n    location /api {|' /etc/nginx/conf.d/locations.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://example.test/app 2>/dev/null | grep -q 301 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' http://example.test/app
301 http://example.test/app/
```
<!-- capture: the 301 to /app/ -->

- **`sed 's|A|B|'`** uses `|` as its separator, as the text has slashes, and puts the new location before `location /api`.
- **`proxy_pass`** sends the requests to a back end, here one that is not running; [[reverse-proxy-basics]] takes it up. No back end was needed for the 301: nginx answers it while it looks for the location.
- **`%{redirect_url}`** prints the `Location` curl was sent.

When `/app` should go somewhere of its own, an exact location for it takes the request first, `location = /app { ... }`, and no redirect happens.

## Duplicates and cost

Two locations of the same kind for the same URI are refused; an exact and a prefix location for the same text are not duplicates:

```console runnable
$ printf 'server {\n    listen 8094;\n    location /a/ { }\n    location = /a/ { }\n    location /a/ { }\n}\n' | sudo tee /etc/nginx/conf.d/dup.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1; sudo rm /etc/nginx/conf.d/dup.conf
nginx: [emerg] duplicate location "/a/" in /etc/nginx/conf.d/dup.conf:5
```
<!-- capture: the error names the second prefix /a/, on line 5 -->

The cost of the search follows its order. Prefix locations are kept sorted in a tree when the configuration loads, so finding the longest costs a few string comparisons however many there are; 1.25.3 made loading thousands of them faster. Regular expressions are run one after another until one matches, so every expression before the match costs a run on every request that reaches them. A configuration that is mostly prefixes, with `=` for hot exact paths and `^~` for folders that never need an expression, stays fast as it grows.

```console runnable
$ sudo rm /etc/nginx/conf.d/locations.conf /etc/nginx/conf.d/php.conf; sudo nginx -s reload
```

```mistakes
- **Ordering prefixes by hand.** The longest prefix wins wherever it is written; only regular expressions go by order.
- **Putting a general expression before a specific one.** The first match wins, and the specific one is never used.
- **Expecting a longer prefix to beat a regular expression.** It does not, unless it is `^~` or `=`.
- **Writing `location /api` for a folder.** It also matches `/api-docs/` and `/apis.html`; write `/api/`.
- **Matching the query string in a location.** Locations see the path only; arguments are in `$args` and `$arg_name`.
- **Turning `merge_slashes` off in one site.** It takes effect only in the default server, and it lets `//admin/` past a `/admin/` location.
```

## Practice

```quiz
id: cl-regex-beats
question: "A server has location /docs/ and location ~ \\.pdf$. Which serves /docs/guide.pdf?"
options:
  - "/docs/, the longer match"
  - text: "~ \\.pdf$, as a matching regular expression beats a plain prefix"
    correct: true
  - "Whichever is first in the file"
  - "Neither; the request is ambiguous"
explain: "Only = and ^~ stop the regular expressions from being tried."
```

```quiz
id: cl-caret
question: "location ^~ /static/ and location ~* \\.png$ are both there. Which serves /static/a.png?"
options:
  - text: "^~ /static/, the longest prefix, which skips the regular expressions"
    correct: true
  - "~* \\.png$, a regular expression"
  - "The first in the file"
  - "location / if there is one"
explain: "^~ only skips them when it is the longest matching prefix."
```

```quiz
id: cl-order
question: "Two regular expressions, ~ \\.json$ first and ~ ^/api/.+\\.json$ second. Which serves /api/users.json?"
options:
  - text: "~ \\.json$, the first in the file that matches"
    correct: true
  - "~ ^/api/.+\\.json$, the more specific"
  - "The longest expression"
  - "nginx reports a conflict"
explain: "Put the specific expression first."
```

```quiz
id: cl-query
question: "Which location serves /img/a.png?x=1.json, given location ~ \\.json$ and location ~ \\.png$?"
options:
  - "~ \\.json$"
  - text: "~ \\.png$: the query string is not part of the URI nginx matches"
    correct: true
  - "Neither"
  - "Both, one after the other"
explain: "$uri is the path only."
```

```quiz
id: cl-again
question: "location / has index index.php, and location ~ \\.php$ exists. A request for / finds only index.php in the folder. Which location produces the answer?"
options:
  - "location /, which found the file"
  - text: "~ \\.php$: index redirects internally to /index.php and the search runs again"
    correct: true
  - "Neither; index serves the file as it is"
  - "The default server"
explain: "Every internal redirect starts a new location search."
```

```task
id: cl-routes
title: Route a site
goal: |
  Write `/etc/nginx/conf.d/routes.conf` with a server for `static.example.test` on port 80 whose locations answer:

  - `home` for `/` and nothing else;
  - `assets` for everything under `/assets/`, even a path that ends in `.php`;
  - `php` for any other path that ends in `.php`;
  - `api` for everything else under `/api/`;
  - `other` for everything else.

  Reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/routes.conf /etc/nginx/conf.d/locations.conf /etc/nginx/conf.d/php.conf /etc/nginx/conf.d/slashes.conf /etc/nginx/conf.d/dup.conf
  sudo nginx -t && sudo nginx -s reload
hints:
  - "`location = /` for the front page; `location /` for the rest."
  - "`^~ /assets/` keeps the `.php` expression away from the assets folder."
checks:
  - name: / answers home and /index.html other
    run: for p in / /index.html; do curl -sS -m 10 "http://static.example.test$p" 2>&1 | head -n 1; done
    expect: |
      home
      other
    within: 30
  - name: The assets folder answers assets, .php included
    run: for p in /assets/site.css /assets/old.php; do curl -sS -m 10 "http://static.example.test$p" 2>&1 | head -n 1; done
    expect: |
      assets
      assets
  - name: Other .php paths answer php
    run: for p in /index.php /api/run.php; do curl -sS -m 10 "http://static.example.test$p" 2>&1 | head -n 1; done
    expect: |
      php
      php
  - name: /api/ answers api, and /apix other
    run: for p in /api/users /apix; do curl -sS -m 10 "http://static.example.test$p" 2>&1 | head -n 1; done
    expect: |
      api
      other
solution: |
  sudo tee /etc/nginx/conf.d/routes.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      default_type text/plain;

      location = / {
          return 200 "home\n";
      }
      location / {
          return 200 "other\n";
      }
      location ^~ /assets/ {
          return 200 "assets\n";
      }
      location /api/ {
          return 200 "api\n";
      }
      location ~ \.php$ {
          return 200 "php\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: cl-thumbs
title: The thumbnails that are never served
goal: |
  The setup writes `/etc/nginx/conf.d/images.conf` for `admin.example.test`. Its thumbnail location is meant to answer `thumbnail` for PNG files under `/thumbs/`, but every one of them answers `image`. Fix the file so that `/thumbs/a.png` answers `thumbnail`, while `/img/a.png` and `/thumbs/a.jpg` still answer `image` and `/thumbs/` answers `page`. Keep the three locations; reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/locations.conf /etc/nginx/conf.d/php.conf /etc/nginx/conf.d/slashes.conf /etc/nginx/conf.d/dup.conf
  sudo tee /etc/nginx/conf.d/images.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      default_type text/plain;

      location / {
          return 200 "page\n";
      }
      location ~ \.(png|jpg)$ {
          return 200 "image\n";
      }
      location ~ ^/thumbs/.+\.png$ {
          return 200 "thumbnail\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
hints:
  - "Regular expressions are tried in the order of the file, and the first match wins."
  - "Put the thumbnail expression before the general one."
checks:
  - name: /thumbs/a.png answers thumbnail
    run: curl -sS -m 10 http://admin.example.test/thumbs/a.png 2>&1 | head -n 1
    expect: thumbnail
    within: 30
  - name: /img/a.png and /thumbs/a.jpg answer image
    run: for p in /img/a.png /thumbs/a.jpg; do curl -sS -m 10 "http://admin.example.test$p" 2>&1 | head -n 1; done
    expect: |
      image
      image
  - name: /thumbs/ answers page
    run: curl -sS -m 10 http://admin.example.test/thumbs/ 2>&1 | head -n 1
    expect: page
  - name: The file still has three locations
    run: grep -c 'location' /etc/nginx/conf.d/images.conf
    expect: "3"
solution: |
  sudo tee /etc/nginx/conf.d/images.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      default_type text/plain;

      location / {
          return 200 "page\n";
      }
      location ~ ^/thumbs/.+\.png$ {
          return 200 "thumbnail\n";
      }
      location ~ \.(png|jpg)$ {
          return 200 "image\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
