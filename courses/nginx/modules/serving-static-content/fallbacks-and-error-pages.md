---
id: fallbacks-and-error-pages
title: Fallbacks and error pages
summary: "What nginx does when the file is not there. try_files tries paths in order and falls back to a URI, a named location or a status code, which serves single-page applications and puts a site's files in front of its application. error_page replaces nginx's own error pages, changes the status, hands the error to a named location or redirects, and inherits like every array directive. Then recursive_error_pages, the ten-redirect limit, and the padding nginx adds to its error pages for Chrome and Internet Explorer."
minutes: 45
objectives:
  - Write `try_files` with files, a `$uri/` folder test, and a last parameter that is a URI, a named location or `=code`
  - Serve a single-page application, with real 404s for missing assets
  - Put a site's own files in front of an application with `try_files $uri @app`
  - Replace error pages with `error_page`, change their status with `=code` and `=`, and redirect with them
  - Predict which `error_page` lines apply in a location, and what `recursive_error_pages` changes
  - Say what `msie_padding` adds to an error page, and for which clients
sources:
  - title: "nginx: try_files"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#try_files
  - title: "nginx: error_page"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#error_page
  - title: "nginx: recursive_error_pages"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#recursive_error_pages
  - title: "nginx: msie_padding"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#msie_padding
  - title: "nginx: internal"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#internal
  - title: "nginx: named locations"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#location_named
  - title: "nginx source: ngx_http_try_files_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_try_files_module.c
  - title: "nginx source: ngx_http_special_response.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_special_response.c
---

## try_files

| Syntax | Default | Context |
| --- | --- | --- |
| `try_files file ... uri;` or `try_files file ... =code;` | none | `server`, `location` |

[try_files](https://nginx.org/en/docs/http/ngx_http_core_module.html#try_files) "Checks the existence of files in the specified order and uses the first found file for request processing; the processing is performed in the current context." Each `file` is built from `root` or `alias` like any other path. A name that ends in a slash, such as `$uri/`, tests for a folder instead of a file. "If none of the files were found, an internal redirect to the uri specified in the last parameter is made", and since 0.7.51 the last parameter can be `=code` instead, which ends the request with that status. The last parameter is never tested itself; it is where nginx goes when nothing else was there. So `try_files` needs at least two parameters.

**`$uri`** is the request's path, decoded and normalized, without its query string: the variable nearly every `try_files` starts with.

An application of the kind a JavaScript framework builds: one HTML page that draws every view itself, its scripts under `/assets/`, a folder of docs, and a shop whose static pages sit in front of an application:

```console runnable
$ mkdir -p ~/lab/app/assets ~/lab/app/docs ~/lab/app/shop; echo 'app shell' > ~/lab/app/index.html; echo "console.log('app');" > ~/lab/app/assets/app.js; echo 'the docs' > ~/lab/app/docs/index.html; echo 'sale today' > ~/lab/app/shop/sale.html; nlab backends 1
app1 on http://127.0.0.1:8081
```
<!-- capture: the line nlab prints -->

**`nlab backends 1`** starts one copy of the lab's application, `app1`, on port 8081. It answers every path with a line of JSON that describes the request it got.

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/app;

    location / {
        try_files $uri $uri/ /index.html;
    }

    location /assets/ {
        try_files $uri =404;
    }

    location /shop/ {
        try_files $uri @app;
    }

    location @app {
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

- **`try_files $uri $uri/ /index.html;`**: the file, else the folder, else the application's page.
- **`try_files $uri =404;`** for `/assets/`: the file, else 404.
- **`try_files $uri @app;`** for `/shop/`: the file, else the named location `@app`.
- **`location @app { proxy_pass http://127.0.0.1:8081; }`**: a **named location**. "Such a location is not used for a regular request processing, but instead used for request redirection"; no URL reaches it, and "They cannot be nested, and cannot contain nested locations". `proxy_pass` passes the request to the application and its answer back, which [[reverse-proxy-basics]] takes apart.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 http://static.example.test/orders/42)" = 'app shell' ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for u in /assets/app.js /orders/42 /docs /docs/ /assets/missing.js; do printf '%-19s %s\n' $u "$(curl -sS -m 10 -o /dev/null -w '%{http_code} %{content_type}' http://static.example.test$u)"; done
/assets/app.js      200 application/javascript
/orders/42          200 text/html
/docs               301 text/html
/docs/              200 text/html
/assets/missing.js  404 text/html
```
<!-- capture: the five codes and types -->

**`%{content_type}`** in curl's `-w` is the response's `Content-Type`.

- **`/assets/app.js`**: the file exists, and is served from this location as it is.
- **`/orders/42`**: no such file, no such folder, so nginx redirected internally to `/index.html` and sent the application's page with **200**: the page reads `/orders/42` from the browser's address bar and draws the order. This is how a single-page application is served.
- **`/docs`**: the second test, `$uri/`, found the folder `docs`, and the request went on as `/docs`. A folder asked for without its slash gets the first lesson's 301 to `/docs/`.
- **`/docs/`**: the folder again, and with the slash the index module served `docs/index.html`. Without `$uri/` in the list, `/docs/` would have fallen through to the application's page.
- **`/assets/missing.js`** is a real 404. Without the `/assets/` location, `location /` would have sent the application's page for it, as `text/html` with 200: the browser would refuse to run it as a script, and a cache would keep the wrong answer. Give the folders of real files `=404`.

`try_files` logs nothing for the files it does not find, unlike the static module's `open() ... failed` lines, since not finding most of them is the plan:

```console runnable
$ n=$(wc -l < /var/log/nginx/error.log); curl -sS -m 10 -o /dev/null http://static.example.test/assets/gone.js; echo "$(( $(wc -l < /var/log/nginx/error.log) - n )) new lines"
0 new lines
```
<!-- capture: no error log line for a try_files =404 -->

### Files first, then the application

```console runnable
$ curl -sS -m 10 http://static.example.test/shop/sale.html; curl -sS -m 10 -D - -o /dev/null 'http://static.example.test/shop/cart?id=7' | grep -i '^x-app'; curl -sS -m 10 'http://static.example.test/shop/cart?id=7' | jq -r '"\(.path) \(.query)"'
sale today
X-App: app1
/shop/cart id=7
```
<!-- capture: the static page, then the application's X-App header and the path and query it received -->

`/shop/sale.html` is a file, so nginx sent it and the application never heard of it. `/shop/cart` is not, so `try_files` handed the request to `@app`, and the application answered. `-D - -o /dev/null` prints the headers and drops the body, and `grep` keeps the `X-App` header that every answer of the application carries. `jq -r` prints the `path` and `query` fields of its JSON.

A fallback to a named location keeps the request's own URI and arguments: the application saw `/shop/cart` and `id=7`, not a rewritten path. This is the usual front for an application: nginx serves what is on disk, fast, and passes everything else on. The docs note that `try_files $uri $uri/ @drupal;` is the same as `error_page 404 = @drupal;` with `log_not_found off;`, the next section's directive.

With `try_files`, "the processing is performed in the current context": the found file is sent from the location the request is in, with that location's settings. And it is **not inherited**: a `try_files` in a `server` block applies only to requests that match no location in it, and a location without its own has none. [[fastcgi-uwsgi-and-scgi]] uses `try_files $uri =404;` in front of PHP, where it stops nginx from passing a request for a file that does not exist to the interpreter.

## error_page

| Syntax | Default | Context |
| --- | --- | --- |
| `error_page code ... [=[response]] uri;` | none | `http`, `server`, `location`, `if in location` |

[error_page](https://nginx.org/en/docs/http/ngx_http_core_module.html#error_page) "Defines the URI that will be shown for the specified errors." The stock `default.conf` already has one, `error_page 500 502 503 504 /50x.html;`, with `location = /50x.html` to serve the page from `/usr/share/nginx/html`. A site with pages of its own:

```console runnable
$ mkdir -p ~/lab/app/errors ~/lab/app/images; echo '<html><head><title>custom 404</title></head><body>Not here.</body></html>' > ~/lab/app/errors/404.html; echo '<html><head><title>custom 50x</title></head><body>Back soon.</body></html>' > ~/lab/app/errors/50x.html; echo placeholder > ~/lab/app/images/placeholder.txt; echo secret | tee ~/lab/app/secret.txt > ~/lab/app/images/secret.txt; chmod 600 ~/lab/app/secret.txt ~/lab/app/images/secret.txt
```

`tee` writes `secret` into one file and passes it on to the redirection, which writes the other; `chmod 600` makes both unreadable to nginx's workers, so they give 403.

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/app;

    error_page 404 /errors/404.html;
    error_page 403 =404 /errors/404.html;
    error_page 500 502 503 504 /errors/50x.html;

    location /errors/ {
        internal;
    }

    location /images/ {
        error_page 404 =200 /images/placeholder.txt;
    }

    location /old/ {
        error_page 404 =301 http://static.example.test/;
    }

    location /down/ {
        return 503;
    }

    location /legacy/ {
        error_page 404 = @app;
    }

    location /r1/ {
        error_page 404 /errors/r404.html;
    }

    location /r2/ {
        recursive_error_pages on;
        error_page 404 /errors/r404.html;
    }

    location /loop/ {
        recursive_error_pages on;
        error_page 404 /loop/missing.html;
    }

    location @app {
        proxy_pass http://127.0.0.1:8081;
    }
}

server {
    listen 80;
    server_name example.test;
    root /home/learner/lab/app;
    msie_padding off;
}
EOF
```

- **`error_page 404 /errors/404.html;`**: for a 404, an internal redirect to `/errors/404.html`, and the client still gets the status 404.
- **`error_page 403 =404 /errors/404.html;`**: for a 403, the same page with the status changed to 404, so a client cannot tell a forbidden file from a missing one.
- **`error_page 500 502 503 504 /errors/50x.html;`**: one page for four codes.
- **[`internal`](https://nginx.org/en/docs/http/ngx_http_core_module.html#internal)** in `location /errors/`: "a given location can only be used for internal requests. For external requests, the client error 404 (Not Found) is returned." `error_page`, `index`, `try_files` and `random_index` redirects are internal requests; a client asking for `/errors/404.html` itself is not. [[servers-and-locations]] has the rest of its rules.
- **`return 503;`** in `/down/` ends every request there with 503, a stand-in for an outage; [[rewrites-and-redirects]] covers `return`.
- The other locations each show one more form, below.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://static.example.test/nope.txt | grep -q 'custom 404' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for u in /nope.txt /errors/404.html /secret.txt /images/none.png /images/secret.txt /down/; do c=$(curl -sS -m 10 -o ~/lab/body -w '%{http_code}' http://static.example.test$u); t=$(grep -o '<title>[^<]*' ~/lab/body | cut -c8-); printf '%-19s %s %s\n' $u $c "${t:-$(head -n 1 ~/lab/body)}"; done
/nope.txt           404 custom 404
/errors/404.html    404 custom 404
/secret.txt         404 custom 404
/images/none.png    200 placeholder
/images/secret.txt  403 403 Forbidden
/down/              503 custom 50x
```
<!-- capture: the six codes and the page each got -->

The loop saves each body in `~/lab/body`, takes its `<title>` (`cut -c8-` drops the seven characters of `<title>`), and prints the body's first line when there is no title.

- **`/nope.txt`**: 404, with the custom page.
- **`/errors/404.html`**, asked for directly: `internal` refused it with 404, and that 404 went through `error_page` to the same page, by an internal redirect this time. The page is reachable only as an error page.
- **`/secret.txt`**: a 403 from the file's mode, shown as 404 by `=404`.
- **`/images/none.png`**: **`=200`** changed the status, so a missing picture gets a placeholder and a 200. The docs' example is `error_page 404 =200 /empty.gif;`, with the one-pixel image of this module's fifth lesson.
- **`/images/secret.txt`**: **403, with nginx's own page**, though the server has `error_page 403 =404`. "These directives are inherited from the previous configuration level if and only if there are no error_page directives defined on the current level." `location /images/` has one `error_page`, so none of the server's apply in it: the array-directive rule of [[the-configuration-language]]. A location that adds one error page must repeat every other it wants.
- **`/down/`**: `return 503` went through the server's `error_page` for 503.

### Methods, redirects and named locations

```console runnable
$ curl -sS -m 10 -X POST -o /dev/null -w '%{http_code}\n' http://static.example.test/nope.txt; tail -n 1 /var/log/nginx/access.log | cut -d'"' -f2,3
404
POST /nope.txt HTTP/1.1" 404 74
```
<!-- capture: the POST gets the custom page with 404, and the access log keeps the POST -->

The internal redirect is made "with the client request method changed to GET (for all methods other than GET and HEAD)". Without that, the static module would answer a `POST` for `/errors/404.html` with 405, as the first lesson showed. The access log still records what the client sent: `cut -d'"' -f2,3` prints the request line and what follows it, the status and the 74 bytes of the page.

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' http://static.example.test/old/page; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://static.example.test/legacy/thing; curl -sS -m 10 http://static.example.test/legacy/thing | jq -r '"\(.app) \(.method) \(.path)"'
301 http://static.example.test/
200
app1 GET /legacy/thing
```
<!-- capture: the 301 and its Location; the 200 from the application -->

- **`error_page 404 =301 http://static.example.test/;`**: a URL in place of a URI makes a redirect. "In this case, by default, the response code 302 is returned to the client. It can only be changed to one of the redirect status codes (301, 302, 303, 307, and 308)." **`%{redirect_url}`** is the `Location` curl would have followed. 308 is a redirect here since 1.13.0, 307 since 1.1.16.
- **`error_page 404 = @app;`**: **`=`** with no code takes "the code it returns" from whatever handles the error, here the application through the named location, which answered 200. A named location also keeps the method and the URI: "If there is no need to change URI and method during internal redirection it is possible to pass error processing into a named location."

`error_page` handles the errors nginx makes itself. An error a proxied application returns, a 404 from `app1` say, passes through untouched unless `proxy_intercept_errors on;` hands it to `error_page`, which [[buffering-timeouts-and-errors]] covers.

## recursive_error_pages

| Syntax | Default | Context |
| --- | --- | --- |
| `recursive_error_pages on \| off;` | `recursive_error_pages off;` | `http`, `server`, `location` |

"Enables or disables doing several redirects using the error_page directive. The number of such redirects is limited." By default an error that happens while nginx serves an error page gets nginx's own page, not another `error_page`. `/r1/` and `/r2/` both point their 404s at `/errors/r404.html`, which does not exist, and `/loop/` at a page in itself that does not exist:

```console runnable
$ for u in /r1/x /r2/x /loop/x; do c=$(curl -sS -m 10 -o ~/lab/body -w '%{http_code}' http://static.example.test$u); printf '%-8s %s %s\n' $u $c "$(grep -o '<title>[^<]*' ~/lab/body | cut -c8-)"; done; grep -o 'rewrite or internal redirection cycle[^,]*' /var/log/nginx/error.log | tail -n 1
/r1/x    404 404 Not Found
/r2/x    404 custom 404
/loop/x  500 500 Internal Server Error
rewrite or internal redirection cycle while internally redirecting to "/loop/missing.html"
```
<!-- capture: the three codes and pages, and the cycle message -->

- **`/r1/x`**: 404, the redirect to `/errors/r404.html`, a second 404, and with `recursive_error_pages off` nginx stopped there and sent its own page.
- **`/r2/x`**: the same second 404, but `recursive_error_pages on` in `/r2/` let it go through `error_page` again. In `location /errors/` the server's `error_page 404 /errors/404.html` applies, and that page exists: two redirects, and the custom page.
- **`/loop/x`**: each 404 for `/loop/missing.html` redirected to `/loop/missing.html` again. nginx allows "10 internal redirects per request to prevent request processing cycles"; at the eleventh it answers 500 and logs the cycle, and with no redirects left, the 500 gets nginx's own page, not `/errors/50x.html`.

Leave it off unless a location's error page may itself be missing and should fall back to a general one, as `/r2/` does; and then make sure the last page in the chain exists.

## msie_padding

| Syntax | Default | Context |
| --- | --- | --- |
| `msie_padding on \| off;` | `msie_padding on;` | `http`, `server`, `location` |

"Enables or disables adding comments to responses for MSIE clients with status greater than 400 to increase the response size to 512 bytes." Internet Explorer, and Chrome until it stopped doing so, replaced an error page shorter than 512 bytes with a "friendly" page of their own, hiding the server's. nginx pads its built-in error pages for them, and its source pads for both: its `User-Agent` checks match `MSIE ` and also `Chrome/`.

```console runnable
$ ua='Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'; for h in static.example.test/r1/x example.test/nope; do printf '%-25s %s %s\n' $h "$(curl -sS -m 10 -o /dev/null -w '%{size_download}' http://$h)" "$(curl -sS -m 10 -A "$ua" -o /dev/null -w '%{size_download}' http://$h)"; done; curl -sS -m 10 -A "$ua" http://static.example.test/r1/x | tail -n 2
static.example.test/r1/x  153 555
example.test/nope         153 153
<!-- a padding to disable MSIE and Chrome friendly error page -->
<!-- a padding to disable MSIE and Chrome friendly error page -->
```
<!-- capture: 153 bytes for curl's own User-Agent, 555 for a Chrome one; 153 for both on the server with msie_padding off -->

**`-A`** sets the `User-Agent` header; **`%{size_download}`** is the size of the body received. The same built-in 404 page is 153 bytes for curl and 555 for a browser that says `Chrome/`: six lines of HTML comments, 402 bytes, after the page. The `example.test` server has `msie_padding off;`, and sends 153 bytes to both. The padding is harmless, applies only to nginx's own pages (never to a page of yours from `error_page`), and is one more reason to read error sizes with care. Its companion, `msie_refresh`, which answers Internet Explorer's redirects with a refresh page, is in [[rewrites-and-redirects]].

```mistakes
- **`try_files $uri /index.html;` for a whole site with scripts.** A missing script gets the HTML page with 200. Give the folders of real files `try_files $uri =404;`.
- **`try_files $uri;` alone.** It needs at least two parameters: the last is the fallback, never tested.
- **A `try_files` in `server` expected to cover the locations.** It is not inherited; each location needs its own.
- **Adding one `error_page` to a location and losing the server's.** A level with any `error_page` inherits none from above; repeat the ones it needs.
- **An error page that can be fetched directly.** Mark its location `internal`, so it answers only as an error page.
- **Expecting `error_page` to catch an application's 404.** It catches nginx's own errors; a proxied one needs `proxy_intercept_errors on;`.
- **Turning on `recursive_error_pages` with an error page that is missing.** Ten redirects later the client gets a 500.
```

## Practice

```quiz
id: fe-try-dir
question: "`location / { try_files $uri $uri/ /index.html; }`, and `docs` is a folder with an index.html. What does a request for `/docs` get?"
options:
  - The application's /index.html
  - docs/index.html directly
  - text: A 301 to /docs/
    correct: true
  - A 404
explain: "$uri/ finds the folder, and a folder asked for without its slash is redirected to it."
```

```quiz
id: fe-try-last
question: "In `try_files $uri /fallback.html;`, what does nginx do when `/fallback.html` does not exist either?"
options:
  - It tries $uri again
  - It answers 404 straight away from try_files
  - text: It redirects internally to /fallback.html anyway, and that request gets the 404
    correct: true
  - It refuses the configuration
explain: "The last parameter is never tested: it is where nginx goes."
```

```quiz
id: fe-inherit
question: "The server has `error_page 404 /404.html;` and `error_page 500 /500.html;`. A location has only `error_page 403 /403.html;`. What does a 500 in that location get?"
options:
  - /500.html
  - text: nginx's own 500 page
    correct: true
  - /403.html
  - A 404
explain: "A level with any error_page inherits none of the ones above it."
```

```quiz
id: fe-codes
question: "Which directive answers a missing picture with a placeholder and the status 200?"
options:
  - "`error_page 404 /placeholder.png;`"
  - text: "`error_page 404 =200 /placeholder.png;`"
    correct: true
  - "`error_page 200 /placeholder.png;`"
  - "`index placeholder.png;`"
explain: "=code sets the status the client gets; without it the client gets the original 404."
```

```quiz
id: fe-post
question: "A client POSTs to a missing file, and the server has `error_page 404 /404.html;`. What happens?"
options:
  - A 405, because the static module refuses POST for /404.html
  - text: The redirect is made as a GET, so the client gets /404.html with the status 404
    correct: true
  - The POST body is passed to /404.html
  - The error page is skipped
explain: "error_page changes every method other than GET and HEAD to GET; a named location keeps it."
```

```task
id: fe-spa
title: A single-page application
goal: |
  `www.example.test` on port 80 serves the application in `/home/learner/lab/spa`. Every path that is not a file or a folder must answer its page, `index.html` (`spa shell`), with 200, so that `/settings/profile` works; but under `/assets/`, a missing file must be a 404, not the page. Write the server in `/etc/nginx/conf.d/spa.conf`.
setup: |
  mkdir -p /home/learner/lab/spa/assets
  echo 'spa shell' > /home/learner/lab/spa/index.html
  echo 'main();' > /home/learner/lab/spa/assets/main.js
hints:
  - "`try_files $uri $uri/ /index.html;` in `location /`."
  - "`try_files $uri =404;` in `location /assets/`."
checks:
  - name: /settings/profile answers the page with 200
    run: curl -sS -m 10 -w '%{http_code}' http://www.example.test/settings/profile
    expect: |
      spa shell
      200
    within: 30
  - name: /assets/main.js is the script
    run: curl -sS -m 10 http://www.example.test/assets/main.js
    expect: main();
    within: 30
  - name: A missing script is 404
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test/assets/nope.js
    expect: "404"
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/spa.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/spa;

      location / {
          try_files $uri $uri/ /index.html;
      }

      location /assets/ {
          try_files $uri =404;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: fe-404
title: A 404 page of your own
goal: |
  `api.example.test` on port 80 serves `/home/learner/lab/site`. A missing file must get the page `/home/learner/lab/site/errors/404.html` (`page not found`) with the status 404, and a client must not be able to fetch `/errors/404.html` with a 200. Write the server in `/etc/nginx/conf.d/api.conf`.
setup: |
  mkdir -p /home/learner/lab/site/errors
  echo 'page not found' > /home/learner/lab/site/errors/404.html
  echo 'the api' > /home/learner/lab/site/index.html
hints:
  - "`error_page 404 /errors/404.html;` in the server."
  - "`location /errors/ { internal; }` keeps the page for internal requests."
checks:
  - name: A missing file gets the page with 404
    run: curl -sS -m 10 -w '%{http_code}' http://api.example.test/no/such/file
    expect: |
      page not found
      404
    within: 30
  - name: /errors/404.html asked for directly is not a 200
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://api.example.test/errors/404.html
    expect: "404"
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;
      root /home/learner/lab/site;

      error_page 404 /errors/404.html;

      location /errors/ {
          internal;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
