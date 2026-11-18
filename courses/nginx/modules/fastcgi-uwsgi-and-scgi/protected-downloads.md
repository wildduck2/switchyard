---
id: protected-downloads
title: "Protected downloads with X-Accel-Redirect"
summary: "A back end that must check who may download a file should not stream the file itself: it is slow at it, and it ties up an application worker for the whole transfer. The pattern instead: the application checks the request, then returns an empty response with an X-Accel-Redirect header naming an internal location, and nginx serves the file from there, fast, while the worker is already free. The location is internal so no client can ask for it directly; the redirect changes the method to GET; a few headers from the application survive and the rest come from the file. It works the same from a proxied, FastCGI, uwsgi or SCGI back end, and proxy_ignore_headers turns it off where a back end has no business steering nginx."
minutes: 34
objectives:
  - "Make a location reachable only from inside nginx with `internal`"
  - "Have a proxied back end hand nginx a file to serve with an `X-Accel-Redirect` header"
  - "Know the redirect changes the method to GET and which response headers survive it"
  - "Do the same from a FastCGI back end (a PHP script setting the header)"
  - "Turn the behaviour off with `proxy_ignore_headers`, and still read the value with `$upstream_http_x_accel_redirect`"
sources:
  - title: "nginx: internal"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#internal
  - title: "nginx: proxy_ignore_headers (X-Accel-Redirect among the fields)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ignore_headers
  - title: "nginx: fastcgi_ignore_headers"
    url: https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_ignore_headers
  - title: "nginx: $upstream_http_ variables"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#var_upstream_http_
  - title: "nginx: X-Accel-Redirect (the examples page)"
    url: https://www.nginx.com/resources/wiki/start/topics/examples/x-accel/
  - title: "nginx source: ngx_http_upstream.c (the X-Accel-Redirect handling)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c
---

## The problem

An application has a file to hand out, a paid download, a private report, a user's own upload, and it must check the request first: is this person logged in, did they pay, is it theirs? The check is quick. Streaming the file afterwards is not: a large file ties up an application worker for the length of the transfer, and application servers are a scarce, fixed pool ([[buffering-timeouts-and-errors]] is all about shielding them). nginx streams files for a living. The pattern that marries the two: the application does the check and tells nginx which file to send, and nginx sends it.

The mechanism is a response header, `X-Accel-Redirect`, and an **internal** location.

## internal

| Syntax | Default | Context |
| --- | --- | --- |
| `internal;` | n/a | `location` |

[`internal`](https://nginx.org/en/docs/http/ngx_http_core_module.html#internal) "Specifies that a given location can only be used for internal requests. For external requests, the client error 404 (Not Found) is returned." The docs list what counts as internal: requests redirected by `error_page`, `index`, `try_files` and friends, requests changed by `rewrite`, subrequests, and "requests redirected by the `X-Accel-Redirect` response header field from an upstream server." So an `internal` location holding the real files cannot be reached by a client typing its URL, only by nginx itself following a redirect.

## The redirect

Put a protected file on disk, an internal location to serve it, and a back end that names it:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081

$ mkdir -p ~/lab/private; printf 'TOP SECRET lab report: the ducks are winning\n' > ~/lab/private/report.txt; echo made
made
```

```sh runnable
sudo tee /etc/nginx/conf.d/dl.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;

    location /download {
        proxy_pass http://127.0.0.1:8081/headers?X-Accel-Redirect=/protected/report.txt;
    }

    location /protected/ {
        internal;
        alias /home/learner/lab/private/;
    }
}
EOF
```

- **`location /download`** is what the client asks for. It proxies to app1's `/headers` endpoint, which sets the response header named in the query: here `X-Accel-Redirect: /protected/report.txt`. A real application would run its auth check and set the header only for an allowed request; the lab back end stands in for that decision.
- **`location /protected/`** is `internal`, so no client can fetch `/protected/report.txt` directly. `alias` points it at `~/lab/private/`, which nginx's workers can read (the home directory is `751`).

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test/download 2>/dev/null | grep -q 200 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo "== the download"; curl -sS -m 10 http://shop.example.test/download; echo "== asking for the file directly"; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://shop.example.test/protected/report.txt
== the download
TOP SECRET lab report: the ducks are winning
```
<!-- capture: /download returns the file's contents (served from the internal location); the direct /protected/ request returns 404 on the next line -->

The client asked for `/download`. app1 answered with an `X-Accel-Redirect` header and an empty-ish JSON body; nginx threw its body away, followed the header inside to `/protected/report.txt`, and served the file from disk. A direct request for `/protected/report.txt` gets 404, because the location is `internal`. The application never touched the file's bytes, and was free again the moment it set the header.

## What survives the redirect

The redirect is an internal redirect, with the same rules [[servers-and-locations]] gave for `error_page` and named locations, plus a few of its own from the upstream code:

- **The method becomes GET** (unless it was HEAD). A `POST /download` that the application accepts turns into a `GET /protected/...` for the file. That is almost always what you want for a download, but it means the internal location cannot see the original body.
- **The URI can carry a query and can be a named location.** `X-Accel-Redirect: /protected/report.txt?v=2` passes the args on; `X-Accel-Redirect: @somewhere` jumps to a named location. An unsafe URI (`..` escaping the root) is refused with 404.
- **Some of the application's headers come along, most do not.** nginx copies a fixed set of "redirect" headers from the upstream response to the new request, `Content-Type`, `Content-Disposition`, `Set-Cookie`, `Cache-Control`, `Expires` and `Accept-Ranges` among them, so the application can set the download's file name and caching. Everything else is dropped and the served file supplies its own (its `Content-Type`, `Content-Length`, `Last-Modified`, `ETag`). So an application sets `Content-Disposition: attachment` to make the browser save rather than show, and it survives the redirect; the next section proves it from PHP, which sets the header outright. The `X-Accel-` headers themselves never reach the client, hidden like `Status` ([[headers-and-cors]]).

## The same from FastCGI

The `X-Accel-Redirect` header is honoured from any upstream module, not just the proxy one. A PHP script sets it, and a `Content-Disposition`, with `header()`:

```console runnable
$ nlab php
php-fpm on unix:/run/php/php-fpm.sock, as the learner, scripts in /srv/php
```
<!-- capture: php-fpm's line -->

```sh runnable
cat > /srv/php/download.php <<'PHP'
<?php
// Pretend we checked the user may have this file.
header('X-Accel-Redirect: /protected/report.txt');
header('Content-Disposition: attachment; filename="report.txt"');
PHP

sudo tee /etc/nginx/conf.d/dl-php.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name admin.example.test;
    root /srv/php;

    location ~ \.php$ {
        try_files $uri =404;
        include fastcgi_params;
        fastcgi_pass unix:/run/php/php-fpm.sock;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
    }

    location /protected/ {
        internal;
        alias /home/learner/lab/private/;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

The PHP file does its check (here, nothing) and sets the header; it sends no body. nginx reads the header from the FastCGI response and serves the file.

```console runnable
$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://admin.example.test/download.php 2>/dev/null | grep -q 200 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://admin.example.test/download.php; echo "== headers =="; curl -sS -m 10 -D - -o /dev/null http://admin.example.test/download.php | tr -d '\r' | grep -i -e '^content-disposition' -e '^content-type' -e '^content-length'
TOP SECRET lab report: the ducks are winning
== headers ==
Content-Disposition: attachment; filename="report.txt"
Content-Type: text/plain
Content-Length: 45
```
<!-- capture: the PHP X-Accel-Redirect was followed and the file served; the app's Content-Disposition survived the redirect, while Content-Type and Content-Length came from the file on disk -->

The `Content-Disposition` the PHP script set is carried through the redirect to the client; the `Content-Type` and `Content-Length` are the served file's own, and the `X-Accel-Redirect` header is hidden. That is the division: the application names the file and its disposition, nginx supplies the bytes and their length.

[`fastcgi_ignore_headers`](https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_ignore_headers) and its `uwsgi_` and `scgi_` twins honour the same `X-Accel-Redirect`, so the pattern is identical behind PHP-FPM, uWSGI or an SCGI app.

## Turning it off

A back end that steers nginx is a feature when it is your application and a hole when a back end can be tricked into emitting a header the attacker chose (a header injection, an open proxy, a back end that is not yours). [`proxy_ignore_headers`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ignore_headers) (and `fastcgi_ignore_headers`, `uwsgi_ignore_headers`, `scgi_ignore_headers`) stops nginx acting on `X-Accel-Redirect` where a back end has no business doing so, as [[headers-and-cors]] showed. Ignoring it does not pass it to the client either; the `X-Accel-` family stays hidden. nginx still has the value in `$upstream_http_x_accel_redirect` for a log or a `map`, so you can see that a back end tried.

Use the redirect only where the application is trusted to choose the file, and keep it off elsewhere.

```console runnable
$ sudo rm /etc/nginx/conf.d/dl.conf /etc/nginx/conf.d/dl-php.conf; sudo nginx -s reload; rm -f /srv/php/download.php
```

```mistakes
- **A `/protected/` location without `internal`.** Anyone can then download the file by guessing its path, defeating the whole point.
- **Expecting the back end's body to reach the client.** It is discarded; the served file is the body. The application should send only headers.
- **Expecting the method to stay.** `X-Accel-Redirect` forces GET (except HEAD); a POST body is not available to the internal location.
- **Relying on a header the redirect drops.** Only a fixed set survives (`Content-Type`, `Content-Disposition`, `Set-Cookie`, `Cache-Control`, `Expires`, `Accept-Ranges`); set the file name with `Content-Disposition`, which does.
- **Leaving `X-Accel-Redirect` honoured for an untrusted back end.** `proxy_ignore_headers X-Accel-Redirect;` closes it where the back end should not steer nginx.
```

## Practice

```quiz
id: xa-internal
question: "What does `internal;` in a location do?"
options:
  - "Makes it faster"
  - text: "Allows only internal requests (redirects, X-Accel-Redirect, subrequests); a direct client request gets 404"
    correct: true
  - "Hides it from `nginx -T`"
  - "Disables logging"
explain: "It is what keeps the protected files unreachable except through nginx's own redirect."
```

```quiz
id: xa-method
question: "A client sends `POST /download`; the app returns `X-Accel-Redirect: /files/x`. What request does the internal location see?"
options:
  - "POST /download"
  - text: "GET /files/x"
    correct: true
  - "POST /files/x"
  - "HEAD /files/x"
explain: "X-Accel-Redirect changes the method to GET, unless the original was HEAD."
```

```quiz
id: xa-survive
question: "Which header set by the application survives the X-Accel-Redirect to the served file?"
options:
  - "A custom X-Trace header"
  - text: "Content-Disposition"
    correct: true
  - "The application's Content-Length"
  - "None; the file supplies everything"
explain: "nginx copies a fixed redirect set (Content-Type, Content-Disposition, Set-Cookie, Cache-Control, Expires, Accept-Ranges); the file supplies Content-Length and the rest."
```

```quiz
id: xa-off
question: "How do you stop nginx acting on `X-Accel-Redirect` from an untrusted proxied back end?"
options:
  - "add_header X-Accel-Redirect \"\""
  - text: "proxy_ignore_headers X-Accel-Redirect"
    correct: true
  - "internal"
  - "proxy_hide_header X-Accel-Redirect"
explain: "proxy_ignore_headers disables processing; the value is still in $upstream_http_x_accel_redirect for logging."
```

```task
id: xa-protected
title: An authorized download
goal: |
  A back end `app1` runs on `127.0.0.1:8081`, and `/home/learner/lab/private/report.txt` holds a file (the setup made both). Write `/etc/nginx/conf.d/dl.conf` with a server for `shop.example.test` on port 80 where a request for `/download` is proxied to app1's `/headers?X-Accel-Redirect=/protected/report.txt` endpoint, and `/protected/` is an `internal` location serving `/home/learner/lab/private/`. A request for `/download` must return the file's contents; a direct request for `/protected/report.txt` must return 404. Reload.
hints:
  - "`proxy_pass http://127.0.0.1:8081/headers?X-Accel-Redirect=/protected/report.txt;`"
  - "`location /protected/ { internal; alias /home/learner/lab/private/; }`"
setup: |
  nlab backends 1 >/dev/null 2>&1 || true
  mkdir -p /home/learner/lab/private
  printf 'TOP SECRET lab report: the ducks are winning\n' > /home/learner/lab/private/report.txt
checks:
  - name: The download returns the file
    run: curl -sS -m 10 http://shop.example.test/download 2>&1
    expect: "TOP SECRET lab report: the ducks are winning"
    within: 30
  - name: The protected path is not reachable directly
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://shop.example.test/protected/report.txt 2>&1
    expect: "404"
solution: |
  sudo tee /etc/nginx/conf.d/dl.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;

      location /download {
          proxy_pass http://127.0.0.1:8081/headers?X-Accel-Redirect=/protected/report.txt;
      }

      location /protected/ {
          internal;
          alias /home/learner/lab/private/;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
