---
id: add-header
title: "add_header and always"
summary: "add_header puts a field on the response nginx sends, whatever made it: a file, a return, a back end or an error page. But only on ten status codes unless you add always, never on an empty value, and always as one more line, so it cannot replace a header, except ETag and Last-Modified, which it overwrites or removes. See each of these on a live server, how it meets expires, and why Content-Type is not its job."
minutes: 40
objectives:
  - "Add response headers with `add_header`, with fixed values and variables"
  - "Name the status codes `add_header` acts on, and make it act on every response with `always` (1.7.5)"
  - "Use an empty value to send a header only when a variable has one"
  - "Explain that `add_header` adds a line and never replaces one, except for `ETag` and `Last-Modified`, which it overwrites and an empty value removes"
  - "Predict what `expires` and `add_header Cache-Control` send together, and set `Content-Type` with `default_type` or `types` instead"
  - "Read the errors `nginx -t` gives for a wrong `add_header`"
sources:
  - title: "nginx: Module ngx_http_headers_module"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html
  - title: "nginx source: src/http/modules/ngx_http_headers_filter_module.c (the status list, always, the special names)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_headers_filter_module.c
  - title: "nginx source: src/http/ngx_http_header_filter_module.c (the order nginx writes header lines)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_header_filter_module.c
  - title: "nginx: CHANGES (always in 1.7.5, the empty-value fixes)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx: default_type"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#default_type
  - title: "RFC 9110: HTTP Semantics, 5.3 Field Order"
    url: https://www.rfc-editor.org/rfc/rfc9110#section-5.3
resources:
  - title: "gixy-ng"
    url: https://github.com/dvershinin/gixy
    kind: tool
    note: "Its Content-Type via add_header and Multiline Headers checks find two of this lesson's mistakes in a configuration."
---

## What the headers module does

The [headers module](https://nginx.org/en/docs/http/ngx_http_headers_module.html) "allows adding the 'Expires' and 'Cache-Control' header fields, and arbitrary fields, to a response header". It is built into every nginx and has five directives: `expires`, which [[serving-static-content]] taught, `add_header` and `add_header_inherit`, this lesson and the next, and `add_trailer` and `add_trailer_inherit`, the last lesson's.

It is a **filter**: it runs on the way out, on every response nginx sends, whatever produced it. A file from disk, a `return`, a back end's answer through `proxy_pass` and nginx's own error pages all pass through it. That is what makes it the place for headers a whole site must carry. It changes responses only; the headers nginx sends to a back end are `proxy_set_header`'s ([[reverse-proxy-basics]]).

## add_header

| Syntax | Default | Context |
| --- | --- | --- |
| `add_header name value [always];` | none | `http`, `server`, `location`, `if in location` |

[`add_header`](https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_header) "Adds the specified field to a response header provided that the response code equals 200, 201 (1.3.10), 204, 206, 301, 302, 303, 304, 307 (1.1.16, 1.0.13), or 308 (1.13.0). Parameter value can contain variables." One server shows all of it:

```console runnable
$ sudo tee /etc/nginx/conf.d/example.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name example.test;
>     default_type text/plain;
>
>     add_header X-Frame-Options DENY;
>     add_header X-Host $host;
>     add_header X-Debug $arg_debug;
>     add_header X-Always yes always;
>
>     location / {
>         return 200 "hello\n";
>     }
>     location = /created { return 201 "made\n"; }
>     location = /moved   { return 301 /; }
>     location = /missing { return 404; }
>     location = /teapot  { return 418 "short and stout\n"; }
>     location = /broken  { return 500; }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -qx hello || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -i http://example.test/
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 09:30:00 GMT
Content-Type: text/plain
Content-Length: 6
Connection: keep-alive
X-Frame-Options: DENY
X-Host: example.test
X-Always: yes

hello
```
<!-- capture: the full response; the three added headers come after Connection, in the order of the config; no X-Debug line -->

The `until` loop asks until the new configuration answers, a quarter of a second at a time and at most 40 times, because a reload returns before the new workers take over. Then `curl -i` prints the response with its headers. Line by line:

- **`HTTP/1.1 200 OK`**: the status line, from `return 200`.
- **`Server: nginx/1.31.8`**: nginx names itself and its version; `server_tokens`, three lessons on, decides what it says.
- **`Date`**: when nginx sent the response, in GMT. It is on every response, and the date in your run is your own.
- **`Content-Type: text/plain`**: a `return` has no file name to take a type from, so it gets `default_type`, set in the server.
- **`Content-Length: 6`**: the body's size, `hello` and its newline.
- **`Connection: keep-alive`**: the connection stays open for the next request, up to the stock `keepalive_timeout 65;` of idle time ([[connections-and-limits]]).
- **`X-Frame-Options: DENY`**, **`X-Host: example.test`** and **`X-Always: yes`**: the three `add_header` lines that sent something, in the order they are written. nginx writes its own lines first and the list of other fields after them, which is where added headers go. `$host` is the name the client asked for ([[variables-and-maps]]).
- **No `X-Debug`**: its value, `$arg_debug`, the request's `debug` argument, is empty here. The next section explains why that sends nothing.

The header name is written as you give it; nginx keeps its case on HTTP/1.1. Over HTTP/2 and HTTP/3 every name goes on the wire in lower case, as those protocols require ([[http2-and-http3]]).

## Which responses get it

The same server, one path per status:

```console runnable
$ for p in / /created /moved /missing /teapot /broken; do printf '%-9s ' "$p"; curl -sS -m 10 -o /dev/null -w '%{http_code} frame=%header{x-frame-options} always=%header{x-always}\n' "http://example.test$p"; done
/         200 frame=DENY always=yes
/created  201 frame=DENY always=yes
/moved    301 frame=DENY always=yes
/missing  404 frame= always=yes
/teapot   418 frame= always=yes
/broken   500 frame= always=yes
```
<!-- capture: frame=DENY on 200, 201 and 301 only; always=yes on all six -->

`-w` prints what follows it after the transfer: `%{http_code}` is the status, and `%header{name}` the value of a response header, empty when there is none (curl 7.84 and later). `printf '%-9s '` pads the path to line the columns up.

`X-Frame-Options` is on the first three and missing from the 404, the 418 and the 500. The list in the docs is the whole list: in the module's source, a `switch` on the status marks exactly these as "safe", and an `add_header` without `always` is skipped for any other.

| Added by default | Not added unless `always` |
| --- | --- |
| 200, 201 (1.3.10), 204, 206 | 1xx, such as 103 Early Hints |
| 301, 302, 303, 307 (1.1.16), 308 (1.13.0) | 300 and 305 |
| 304 | every 4xx and 5xx, nginx's own and a back end's alike |

**`always`** (1.7.5): "If the always parameter is specified (1.7.5), the header field will be added regardless of the response code." `X-Always` is on all six.

Why is the default so narrow? The headers module was made for caching first: `expires` writes `Expires` and `Cache-Control`, and an error that tells every cache to keep it for a day would outlive the outage that caused it. So `expires` acts on the same ten codes, and it has no `always` at all; [[serving-static-content]] showed a 404 getting neither of its headers. `add_header` inherited the same list, and `always` came later, as the way out.

Most headers you add today want `always`. An error page is still a page: nginx's 404 is HTML that a browser renders, can be framed and can be sniffed, so the security headers of the next lessons belong on it. An API's 401 or 500 without its CORS headers looks to a browser's JavaScript like a network failure, with no status to read (this module's CORS lesson shows it). Leave `always` off where the narrow list is the point, such as a `Cache-Control` meant for good answers only.

One more case: a request that `error_page 404 /404.html;` sends to an error page keeps its 404. The page is served by whatever location matches `/404.html`, with that location's headers, and they are added only if they say `always`.

## Values: variables, quotes and nothing

The value may hold variables, worked out per response. When it works out empty, nothing is sent: in the source, the function that adds a field begins with `if (value->len)`. Ask with a `debug` argument and `X-Debug` appears:

```console runnable
$ curl -sS -m 10 -D - -o /dev/null 'http://example.test/?debug=on' | tr -d '\r' | grep '^X-'
X-Frame-Options: DENY
X-Host: example.test
X-Debug: on
X-Always: yes
```
<!-- capture: X-Debug: on between X-Host and X-Always -->

`-D -` writes the response headers to standard output and `-o /dev/null` throws the body away; `tr -d '\r'` drops the carriage return that ends every header line, so `grep` and your terminal see plain lines.

That is the way to send a header only sometimes: a `map` works the value out, empty when the header should not go, and one `add_header` sends it ([[rewrites-and-redirects]] built such maps instead of `if`). A literal empty value, `add_header X-A "";`, sends nothing either; it is useful only for the two names in the next section.

A value with spaces or a `;` needs quotes, as any nginx parameter does: `add_header Content-Security-Policy "default-src 'self'";`. nginx does not check that a value is valid HTTP; it sends what you wrote. Keep a long value on one line, however long: a quoted value that runs over several lines keeps its line breaks, and a header value with a line break in it is a malformed header that clients reject or, worse, read differently. gixy-ng's Multiline Headers check looks for it.

Two mistakes `nginx -t` does catch:

```console runnable
$ printf 'server {\n    listen 80;\n    server_name bad.test;\n    add_header X-Lonely;\n}\n' | sudo tee /etc/nginx/conf.d/bad.conf > /dev/null; sudo nginx -t
nginx: [emerg] invalid number of arguments in "add_header" directive in /etc/nginx/conf.d/bad.conf:4
nginx: configuration file /etc/nginx/nginx.conf test failed

$ printf 'server {\n    listen 80;\n    server_name bad.test;\n    add_header X-A 1 sometimes;\n}\n' | sudo tee /etc/nginx/conf.d/bad.conf > /dev/null; sudo nginx -t; sudo rm /etc/nginx/conf.d/bad.conf
nginx: [emerg] invalid parameter "sometimes" in /etc/nginx/conf.d/bad.conf:4
nginx: configuration file /etc/nginx/nginx.conf test failed
```

- **`invalid number of arguments`**: `add_header` takes two or three: a name, a value and optionally `always`. A name alone is one.
- **`invalid parameter "sometimes"`**: the third word can only be `always`.
- The `printf` writes a small file with `\n` for each line break, and the last command removes it, so the running configuration, which `nginx -t` does not touch, stays as it was.

## It adds a line

`add_header` always appends a field. If the response already has one of that name, from nginx or from a back end, the client gets both. That is right for the few fields that may repeat: [RFC 9110](https://www.rfc-editor.org/rfc/rfc9110#section-5.3) lets a recipient "combine multiple field lines ... that have the same field name into one field line ... separated by a comma", so two `Cache-Control` lines mean one list. For a field that holds one value, such as `X-Frame-Options` or `Access-Control-Allow-Origin`, two lines are two answers to one question.

The module knows four names, and the source lists them in a table, `ngx_http_set_headers[]`:

| Name | What `add_header` does |
| --- | --- |
| `Cache-Control`, `Link` | Adds a line and links it with the other lines of that name, so modules that read the header see them all |
| `ETag`, `Last-Modified` | **Replaces** the one nginx would send; an empty value **removes** it |
| Any other | Adds a line, whatever is already there |

A second server shows the three cases:

```console runnable
$ sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name www.example.test;
>     root /usr/share/nginx/html;
>
>     location = /cached {
>         default_type text/plain;
>         expires 1h;
>         add_header Cache-Control private;
>         return 200 "cached\n";
>     }
>     location = /plain.html {
>         alias /usr/share/nginx/html/index.html;
>         add_header ETag "";
>         add_header Last-Modified "";
>     }
>     location = /typed.html {
>         alias /usr/share/nginx/html/index.html;
>         add_header Content-Type text/plain;
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://www.example.test/cached 2>/dev/null | grep -qx cached || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -D - -o /dev/null http://www.example.test/cached | tr -d '\r' | grep -i -e '^expires' -e '^cache-control'
Expires: Mon, 16 Nov 2026 10:30:00 GMT
Cache-Control: max-age=3600
Cache-Control: private
```
<!-- capture: Expires an hour after the run, then the two Cache-Control lines in this order -->

`expires 1h` wrote `Expires` and `Cache-Control: max-age=3600`, and `add_header` added a second `Cache-Control` after it, because `expires` runs first in the same filter. A cache reads the pair as `max-age=3600, private`: keep it an hour, but only in the browser, never in a shared cache. That is the module's own example configuration, which ends with `add_header Cache-Control private;`. `expires` is different from `add_header` here: it "adds or modifies" its two fields, so a `Cache-Control` from a back end is replaced by it, where `add_header` would only add to it (the back end lesson shows both).

```console runnable
$ for p in /index.html /plain.html; do echo "== $p"; curl -sS -m 10 -D - -o /dev/null "http://www.example.test$p" | tr -d '\r' | grep -i -e '^content-type' -e '^last-modified' -e '^etag'; done
== /index.html
Content-Type: text/html
Last-Modified: Tue, 21 Oct 2026 14:00:00 GMT
ETag: "68f79a20-267"
== /plain.html
Content-Type: text/html
```
<!-- capture: /index.html has Last-Modified and an ETag (values vary); /plain.html has neither -->

The same file, twice. `/index.html` carries the two validators [[serving-static-content]] explained: the file's modification time, and an `ETag` made of that time and the size in hex. `/plain.html` has neither: an empty value removed `ETag`, and for `Last-Modified` it also tells nginx the response has no modification time. For `ETag`, `etag off;` is the dedicated switch; `Last-Modified` has no directive of its own.

```console runnable
$ curl -sS -m 10 -D - -o /dev/null http://www.example.test/typed.html | tr -d '\r' | grep -i '^content-type'
Content-Type: text/html
Content-Type: text/plain
```
<!-- capture: two Content-Type lines, text/html first -->

`Content-Type` is not one of the four, so `add_header` added a second line. nginx writes its own `Content-Type` from the `types` table and `default_type` (and a back end's from the back end), and nothing in `add_header` touches it. The client now has two types for one body, and what it does with them is its own choice, never the one you meant. Set types with `default_type` or a `types { }` block in the location ([[serving-static-content]]); gixy-ng's Content-Type via add_header check flags the line.

`add_header Server ...` is the same mistake, a second `Server` line beside nginx's own; the back end lesson shows it, and what to do instead.

## Where it does not reach

- **Request headers.** `add_header` writes responses only. To a back end, `proxy_set_header`; to the client's request as nginx itself sees it, nothing.
- **Subrequests.** The filter skips any request that is not the main one (`if (r != r->main)` in the source), so the pieces an SSI page includes and the checks `auth_request` makes do not get headers of their own ([[compression-and-response-filters]], [[access-control-and-auth]]). The main response does.
- **A level with an `add_header` of its own.** It does not inherit the lists above it. [[the-configuration-language]] showed it once; the next lesson takes it apart.

```console runnable
$ sudo rm /etc/nginx/conf.d/example.conf /etc/nginx/conf.d/www.conf; sudo nginx -s reload
```

```mistakes
- **Adding security headers without `always`.** Every 4xx and 5xx goes out without them, error pages included.
- **Adding `always` to a caching header.** An error then tells caches to keep it; leave `Cache-Control` meant for good answers without it.
- **Expecting `add_header` to replace a header.** It adds another line, except for `ETag` and `Last-Modified`.
- **`add_header Content-Type ...`.** It adds a second `Content-Type`; use `default_type` or `types`.
- **`add_header X-A "";` to remove a header.** It removes only `ETag` and `Last-Modified`; for anything else it sends nothing and leaves the existing one.
- **A header value spread over several lines.** The line breaks are sent; keep it on one line.
```

## Practice

```quiz
id: ah-codes
question: "A server has `add_header X-A 1;` with no `always`. Which of these responses carries X-A?"
options:
  - "A 404 Not Found"
  - "A 502 Bad Gateway from a dead back end"
  - text: "A 304 Not Modified"
    correct: true
  - "A 403 Forbidden"
explain: "304 is on the list, with 200, 201, 204, 206, 301, 302, 303, 307 and 308; every 4xx and 5xx needs always."
```

```quiz
id: ah-empty
question: "`add_header X-Debug $arg_debug;` and the request has no `debug` argument. What is sent?"
options:
  - "`X-Debug:` with an empty value"
  - "`X-Debug: -`"
  - text: "No X-Debug line at all"
    correct: true
  - "nginx -t refuses an empty variable"
explain: "A value that works out empty adds nothing, which is how a map makes a header conditional."
```

```quiz
id: ah-cc
question: "A location has `expires 1h;` and `add_header Cache-Control no-store;`. Which Cache-Control lines does a 200 carry?"
options:
  - "Only `no-store`: add_header replaces what expires wrote"
  - "Only `max-age=3600`: expires wins"
  - text: "`max-age=3600` and then `no-store`, two lines"
    correct: true
  - "None: the two directives cancel each other"
explain: "expires runs first and add_header adds a line. Use expires off where a single no-store is wanted."
```

```quiz
id: ah-etag
question: "What does `add_header ETag \"\";` do to a static file's response?"
options:
  - "Sends an empty ETag line"
  - text: "Removes the ETag nginx would have sent"
    correct: true
  - "Nothing, since an empty value adds nothing"
  - "Turns off conditional requests for the whole server"
explain: "ETag and Last-Modified are the two names add_header overwrites, and an empty value removes them."
```

```quiz
id: ah-ctype
question: "Why is `add_header Content-Type text/plain;` the wrong way to change a type?"
options:
  - "nginx -t refuses Content-Type in add_header"
  - text: "It adds a second Content-Type beside the one nginx writes from types and default_type"
    correct: true
  - "It changes the type of every response in the server"
  - "Content-Type cannot hold a variable"
explain: "Set types with default_type or a types block."
```

```task
id: ah-always
title: Headers on the errors too
goal: |
  The setup writes `/etc/nginx/conf.d/admin.conf`: a server for `admin.example.test` that sends `X-Frame-Options: DENY` and `X-Content-Type-Options: nosniff`, answers `/` with 200, `/missing` with 404 and `/broken` with 500. The two headers are missing from the 404 and the 500. Change the file so that all three responses carry both headers, and reload.
setup: |
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      default_type text/plain;
      add_header X-Frame-Options DENY;
      add_header X-Content-Type-Options nosniff;

      location / {
          return 200 "admin\n";
      }
      location = /missing {
          return 404;
      }
      location = /broken {
          return 500;
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "One word at the end of each `add_header` line."
checks:
  - name: the 404 carries both headers
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://admin.example.test/missing 2>&1; curl -sS -m 10 -D - -o /dev/null http://admin.example.test/missing 2>&1 | tr -d '\r' | grep -i -e '^x-frame-options:' -e '^x-content-type-options:' | tr 'A-Z' 'a-z' | LC_ALL=C sort
    expect: |
      404
      x-content-type-options: nosniff
      x-frame-options: deny
    within: 30
  - name: the 500 carries both headers
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://admin.example.test/broken 2>&1; curl -sS -m 10 -D - -o /dev/null http://admin.example.test/broken 2>&1 | tr -d '\r' | grep -i -e '^x-frame-options:' -e '^x-content-type-options:' | tr 'A-Z' 'a-z' | LC_ALL=C sort
    expect: |
      500
      x-content-type-options: nosniff
      x-frame-options: deny
  - name: the 200 still carries both, once each
    run: |
      curl -sS -m 10 http://admin.example.test/ 2>&1 | head -n 1; curl -sS -m 10 -D - -o /dev/null http://admin.example.test/ 2>&1 | tr -d '\r' | grep -i -e '^x-frame-options:' -e '^x-content-type-options:' | tr 'A-Z' 'a-z' | LC_ALL=C sort
    expect: |
      admin
      x-content-type-options: nosniff
      x-frame-options: deny
solution: |
  sudo sed -i 's/add_header \(.*\);/add_header \1 always;/' /etc/nginx/conf.d/admin.conf
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ah-private
title: One Cache-Control
goal: |
  The setup writes `/etc/nginx/conf.d/static.conf`: a server for `static.example.test` with `expires 1h;` for the whole server, so `/` is cached for an hour. Its `/private/` location adds `Cache-Control: no-store`, but its answers still carry the hour as well: an `Expires` line and a second `Cache-Control`. Change the file so that answers under `/private/` carry exactly one `Cache-Control`, `no-store`, and no `Expires`, while `/` keeps its hour. Reload.
setup: |
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      default_type text/plain;
      expires 1h;

      location / {
          return 200 "public\n";
      }
      location /private/ {
          add_header Cache-Control no-store;
          return 200 "private\n";
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "`curl -sS -D - -o /dev/null http://static.example.test/private/x` shows the three lines."
  - "`expires` is inherited by `/private/`; one value of it turns both of its headers off there."
checks:
  - name: /private/ sends one Cache-Control, no-store, and no Expires
    run: |
      curl -sS -m 10 -D - -o /dev/null http://static.example.test/private/report 2>&1 | tr -d '\r' | grep -i -e '^cache-control:' -e '^expires:' | tr 'A-Z' 'a-z'
    expect: "cache-control: no-store"
    within: 30
  - name: / keeps max-age=3600 and an Expires
    run: |
      curl -sS -m 10 -D - -o /dev/null http://static.example.test/ 2>&1 | tr -d '\r' | grep -i '^cache-control:' | tr 'A-Z' 'a-z'; curl -sS -m 10 -D - -o /dev/null http://static.example.test/ 2>&1 | tr -d '\r' | grep -ci '^expires:'
    expect: |
      cache-control: max-age=3600
      1
  - name: /private/ still answers private
    run: curl -sS -m 10 http://static.example.test/private/report 2>&1 | head -n 1
    expect: private
solution: |
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      default_type text/plain;
      expires 1h;

      location / {
          return 200 "public\n";
      }
      location /private/ {
          expires off;
          add_header Cache-Control no-store;
          return 200 "private\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
