---
id: internal-redirects-and-the-cycle-limit
title: "Internal redirects and the ten-cycle limit"
summary: "A request goes through phases, and the rewrite module runs in two of them, before nginx checks access, limits or files. A rewrite with last sends the request back to the location search, at most ten times, and break keeps it where it is. See the docs' download example both ways, a loop hit the limit and the 500 it leaves, internal locations that only rewrites reach, rewrites and returns that skip allow and deny, the break directive, and NGINX Plus's internal_redirect with the open-source way to the same order."
minutes: 35
objectives:
  - "Name the phases of a request and the ones the rewrite module, the location search, access checks and `try_files` run in"
  - "Choose `last` or `break` for a rewrite inside a location, and predict the location that serves the result"
  - "Recognise a rewrite loop, the 500 and the `rewrite or internal redirection cycle` line it leaves, and count the ten cycles"
  - "Reach an `internal` location through a rewrite"
  - "Explain why a `return` or a `rewrite ... last` skips the location's `allow` and `deny`, and fix it"
  - "Use the `break` directive, and say what NGINX Plus's `internal_redirect` does and how open source gets the same order with `try_files`"
sources:
  - title: "nginx: Module ngx_http_rewrite_module (processing order)"
    url: https://nginx.org/en/docs/http/ngx_http_rewrite_module.html
  - title: "nginx: break"
    url: https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#break
  - title: "nginx: internal"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#internal
  - title: "nginx: Module ngx_http_internal_redirect_module"
    url: https://nginx.org/en/docs/http/ngx_http_internal_redirect_module.html
  - title: "nginx: internal_redirect"
    url: https://nginx.org/en/docs/http/ngx_http_internal_redirect_module.html#internal_redirect
  - title: "nginx development guide: Phases"
    url: https://nginx.org/en/docs/dev/development_guide.html#http_phases
  - title: "nginx: Module ngx_http_access_module"
    url: https://nginx.org/en/docs/http/ngx_http_access_module.html
  - title: "nginx: proxy_pass (a URI changed with break)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass
  - title: "nginx source: src/http/ngx_http_core_module.c (post-rewrite phase and internal redirects)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c
---

## The phases of a request

nginx handles a request in a fixed series of phases, which the [development guide](https://nginx.org/en/docs/dev/development_guide.html#http_phases) lists. The ones that matter here:

| Phase | What runs in it |
| --- | --- |
| `NGX_HTTP_POST_READ_PHASE` | `realip`, before anything else looks at the client address |
| `NGX_HTTP_SERVER_REWRITE_PHASE` | the rewrite module's directives at server level |
| `NGX_HTTP_FIND_CONFIG_PHASE` | the location search |
| `NGX_HTTP_REWRITE_PHASE` | the rewrite module's directives in the location found |
| `NGX_HTTP_POST_REWRITE_PHASE` | "the request is redirected to a new location if its URI changed during a rewrite", by going through the location search again |
| `NGX_HTTP_PREACCESS_PHASE` | `limit_req`, `limit_conn` |
| `NGX_HTTP_ACCESS_PHASE` | `allow` and `deny`, `auth_basic`, `auth_request` |
| `NGX_HTTP_POST_ACCESS_PHASE` | `satisfy any` |
| `NGX_HTTP_PRECONTENT_PHASE` | `try_files`, `mirror` |
| `NGX_HTTP_CONTENT_PHASE` | the answer: `index`, `autoindex`, the static module, or a location's handler such as `proxy_pass` |
| `NGX_HTTP_LOG_PHASE` | the access log |

The rewrite module's own description of its order is the middle of that table: "the directives of this module specified on the server level are executed sequentially; repeatedly: a location is searched based on a request URI; the directives of this module specified inside the found location are executed sequentially; the loop is repeated if a request URI was rewritten, but not more than 10 times." Two things follow. Server-level rewrites run before the loop and are not part of it; they run again only when an internal redirect to a URI, by `try_files`, `index` or `error_page`, starts the request over from the server's rewrite phase (the source sends such a request to `server_rewrite_index`; a redirect to a named location starts at the location's rewrite phase instead). And everything the rewrite module does, every `return`, every `rewrite`, happens before any limit, any access check and any file.

## last or break inside a location

The docs' example, for a server: "if these directives are put inside the "/download/" location, the last flag should be replaced by break, or otherwise nginx will make 10 cycles and return the 500 error". Here it is both ways, with a true loop beside it, and two more locations for later:

```console runnable
$ mkdir -p ~/lab/site/download/rock/mp3 ~/lab/site/fetch/rock/mp3 ~/lab/site/stop ~/lab/site/files; printf 'an mp3, honestly\n' > ~/lab/site/download/rock/mp3/song.mp3; cp ~/lab/site/download/rock/mp3/song.mp3 ~/lab/site/fetch/rock/mp3/; printf 'a static page\n' > ~/lab/site/stop/index.html; printf 'the quarterly report\n' > ~/lab/site/files/report.txt
```

```sh runnable
sudo tee /etc/nginx/conf.d/loops.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test;
    root /home/learner/lab/site;
    default_type text/plain;

    location /download/ {
        rewrite ^(/download/.*)/media/(.*)\..*$ $1/mp3/$2.mp3 break;
        return 403;
    }
    location /fetch/ {
        rewrite ^(/fetch/.*)/media/(.*)\..*$ $1/mp3/$2.mp3 last;
        return 403;
    }
    location /loop/ {
        rewrite ^/loop/(.*)$ /loop/again/$1 last;
    }

    location /stop/ {
        break;
        return 200 "never sent\n";
    }
    location /files/ {
        internal;
    }
    location /get/ {
        rewrite ^/get/(.*)$ /files/$1 last;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/get/report.txt 2>/dev/null | grep -q quarterly || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /download/rock/media/song.wma /download/rock/mp3/song.mp3 /fetch/rock/media/song.wma /loop/x; do printf '%-29s ' $p; curl -sS -m 10 -o /dev/null -w '%{http_code} %{content_type}\n' http://example.test$p; done; curl -sS -m 10 http://example.test/download/rock/media/song.wma
/download/rock/media/song.wma 200 audio/mpeg
/download/rock/mp3/song.mp3   403 text/html
/fetch/rock/media/song.wma    403 text/html
/loop/x                       500 text/html
an mp3, honestly
```
<!-- capture: 200 as audio/mpeg, 403, 403, 500, and the file's text -->

- **`/download/` with `break`**: the URI became `/download/rock/mp3/song.mp3`, the rewrite module stopped, and the request stayed in this location: the static module served the file under `root` with that path, and `.mp3` gave it `audio/mpeg`. `return 403` never ran.
- **The same file asked for directly** got 403: its URI does not match the rewrite, so the next directive, `return 403`, did. The files are reachable only through the rewrite.
- **`/fetch/` with `last`**: the new URI went back to the location search, found `/fetch/` again, and ran its directives again; this time the expression did not match (the path has `/mp3/`, not `/media/`), so `return 403`. With these expressions a second pass ends at 403; any rewrite that matches its own result loops for good, as `/loop/` does.

The rule the docs give: in a location, a `rewrite` whose result belongs to the same location takes `break`; a `rewrite` that sends the request elsewhere takes `last`. A `rewrite` at server level comes before the search anyway, and takes `last` or nothing.

`break` has one more effect, on a location that proxies: "When the URI is changed inside a proxied location using the rewrite directive, and this same configuration will be used to process a request (break) ... the URI specified in the directive is ignored and the full changed request URI is passed to the server" ([`proxy_pass`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass)). [[reverse-proxy-basics]] uses it.

## The ten cycles

`/loop/x` became `/loop/again/x`, matched `/loop/` again, became `/loop/again/again/x`, and so on. The error log says where it stopped:

```console runnable
$ grep -o 'rewrite or internal redirection cycle while processing "[^"]*"' /var/log/nginx/error.log | tail -n 1; tail -n 1 /var/log/nginx/access.log | cut -d'"' -f2,3
rewrite or internal redirection cycle while processing "/loop/again/again/again/again/again/again/again/again/again/again/again/x"
GET /loop/x HTTP/1.1" 500 177
```
<!-- capture: the cycle line with eleven again/ segments, and the 500 in the access log -->

[`internal`](https://nginx.org/en/docs/http/ngx_http_core_module.html#internal): "There is a limit of 10 internal redirects per request to prevent request processing cycles that can occur in incorrect configurations. If this limit is reached, the error 500 (Internal Server Error) is returned. In such cases, the "rewrite or internal redirection cycle" message can be seen in the error log." In the source, a request starts with a counter of eleven, `NGX_HTTP_MAX_URI_CHANGES + 1`, and every changed URI that goes back to the search takes one; when it reaches zero, the request fails. So ten trips back were allowed, and the eleventh change, the URI with eleven `again/`, is the one the line reports. The access log has the client's view: the URI it asked for, the 500, and the size of nginx's own 500 page.

The counter is the request's, not the rewrite module's. `error_page`, `try_files`, `index`, `random_index` and redirects to named locations spend the same eleven, and each writes its own ending: "while processing" for a rewrite, "while internally redirecting to" for the others ([[serving-static-content]] met one with `error_page`), "while redirect to named location" for an `@name`. A request that a location rewrites twice with `last` and that then finds an index file has used three; rewrites at server level come before the search and spend none.

## Rewrites reach internal locations

"Specifies that a given location can only be used for internal requests. For external requests, the client error 404 (Not Found) is returned." Among the internal requests the docs list: "requests changed by the rewrite directive". In the source, a rewrite marks the request internal before it goes back to the search:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/files/report.txt; curl -sS -m 10 http://example.test/get/report.txt
404
the quarterly report
```
<!-- capture: 404 for the direct request, the file through /get/ -->

`/files/` answers no client, and `/get/` hands its requests to it. That is a way to put a URL in front of files without exposing their path; `X-Accel-Redirect` from an application does the same for downloads the application authorises ([[fastcgi-uwsgi-and-scgi]]).

## The break directive

| Syntax | Default | Context |
| --- | --- | --- |
| `break;` | none | `server`, `location`, `if` |

[`break`](https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#break) "Stops processing the current set of ngx_http_rewrite_module directives. If a directive is specified inside the location, further processing of the request continues in this location." It is the `break` flag without a rewrite:

```console runnable
$ curl -sS -m 10 http://example.test/stop/
a static page
```
<!-- capture: the index file, not "never sent" -->

`break` ended the location's rewrite directives, so `return 200 "never sent\n"` did not run, and the request went on to the content phase: the index module found `index.html`. The docs' own example puts it in an `if`, `if ($slow) { limit_rate 10k; break; }`, to stop the directives that follow for slow clients; the next lesson is about `if`.

## Rewrites run before access checks

`allow` and `deny` ([[access-control-and-auth]] teaches them) work in the access phase, after the rewrite phase. So a `return` in a location answers before its `deny` is looked at, and a `rewrite ... last` leaves the location before its `deny` is looked at:

```sh runnable
sudo tee /etc/nginx/conf.d/order.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name admin.example.test;
    default_type text/plain;

    location /admin/ {
        allow 192.0.2.10;
        deny all;
        return 200 "the admin area\n";
    }
    location /moved/ {
        deny all;
        rewrite ^/moved/(.*)$ /open/$1 last;
    }
    location /open/ {
        return 200 "open to all: $uri\n";
    }

    location /panel/ {
        allow 192.0.2.10;
        deny all;
        try_files /never-there @panel;
    }
    location @panel {
        return 200 "the panel\n";
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://admin.example.test/open/ 2>/dev/null | grep -q '^open' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /admin/ /moved/x /panel/; do printf '%-9s ' $p; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://admin.example.test$p; done; curl -sS -m 10 http://admin.example.test/admin/; curl -sS -m 10 http://admin.example.test/moved/x
/admin/   200
/moved/x  200
/panel/   403
the admin area
open to all: /open/x
```
<!-- capture: /admin/ and /moved/x answer 200 despite deny all; /panel/ is refused with 403 -->

- **`allow 192.0.2.10; deny all;`** lets one address in, a documentation address no lab client has, and refuses everyone else, 127.0.0.1 included, with 403.
- **`/admin/`**: `return` answered in the rewrite phase; the access phase never came. The `deny` is decoration.
- **`/moved/x`**: the `rewrite ... last` sent the request to `/open/`, whose settings apply from then on; `/moved/`'s `deny` was never checked. Access rules belong in the location that finally answers.
- **`/panel/`**: `try_files` works in the precontent phase, after access. The `deny` refused the request before `try_files` could send it to `@panel`. `/never-there` is a file that does not exist under `root`, so for any request that gets this far, `try_files` goes straight to its last parameter.

gixy, installed in the lab, has a check for the `/admin/` mistake ("return bypasses ACL"); [[hardening-nginx]] runs it.

## NGINX Plus: internal_redirect

[ngx_http_internal_redirect_module](https://nginx.org/en/docs/http/ngx_http_internal_redirect_module.html) (1.23.4) "allows making an internal redirect. In contrast to rewriting URIs, the redirection is made after checking request and connection processing limits, and access limits." "This module is available as part of our commercial subscription": NGINX Plus only, not in the lab's nginx.

| Syntax | Default | Context |
| --- | --- | --- |
| `internal_redirect uri;` | none | `server`, `location` |

[`internal_redirect`](https://nginx.org/en/docs/http/ngx_http_internal_redirect_module.html#internal_redirect) "Sets the URI for internal redirection of the request. It is also possible to use a named location instead of the URI. The uri value can contain variables. If the uri value is empty, then the redirect will not be made." The docs' example limits each signed-in user's request rate:

```nginx
limit_req_zone $jwt_claim_sub zone=jwt_sub:10m rate=1r/s;

server {
    location / {
        auth_jwt          "realm";
        auth_jwt_key_file key.jwk;

        internal_redirect @rate_limited;
    }

    location @rate_limited {
        internal;

        limit_req  zone=jwt_sub burst=10;
        proxy_pass http://backend;
    }
}
```

"Implementation without internal_redirect is vulnerable to DoS attacks by unsigned JWTs, as normally the limit_req check is performed before auth_jwt check. Using internal_redirect allows reordering these checks." `limit_req` is a preaccess handler and `auth_jwt` (also Plus) an access one; keyed on a claim of a token nobody has checked yet, the limit would count forged tokens. Redirecting after the access phase runs the limit only on requests that passed it.

Open source gets the same order from `try_files`, as `/panel/` showed: it runs in the precontent phase, after the location's limits and access checks, and its last parameter can be a named location that holds the next set. `auth_request` to a token checker ([[access-control-and-auth]]) stands in for `auth_jwt`. What open source lacks is the variable form, a redirect target chosen per request that can also be empty.

```console runnable
$ sudo rm /etc/nginx/conf.d/loops.conf /etc/nginx/conf.d/order.conf; sudo nginx -s reload
```

```mistakes
- **`last` for a rewrite whose result stays in the same location.** The location runs again, and a rewrite that matches its own result loops to the 500; use `break`.
- **Reading a 500 without the error log.** "rewrite or internal redirection cycle" names the URI it reached; count the repeated part.
- **Forgetting that every internal redirect spends the same ten.** Rewrites, `try_files`, `index` and `error_page` share the counter.
- **`deny` beside a `return` or a `rewrite ... last`.** They run first; the `deny` is never checked.
- **Expecting `internal_redirect` in open-source nginx.** It is NGINX Plus only; `try_files` with a named location gives the same order.
```

## Practice

```quiz
id: ir-phase
question: "In which order do these run for a request, in one location?"
options:
  - "`allow`/`deny`, then `rewrite`, then `try_files`"
  - text: "`rewrite`, then `allow`/`deny`, then `try_files`"
    correct: true
  - "`try_files`, then `rewrite`, then `allow`/`deny`"
  - "`rewrite`, then `try_files`, then `allow`/`deny`"
explain: "Rewrite phase, access phase, precontent phase."
```

```quiz
id: ir-break-last
question: "`location /img/ { rewrite ^/img/(.*)$ /img/large/$1 ???; }` should serve the file `/img/large/NAME` from this same location. Which flag goes in place of ???"
options:
  - text: "`last`"
    why: "The new URI matches /img/ and the same rewrite again, every time, until the 500."
  - text: "`break`"
    correct: true
  - "`permanent`"
  - text: "No flag"
    why: "With the location's directives done and the URI changed, nginx searches again, as with last."
explain: "break keeps the request in the location with the new URI."
```

```quiz
id: ir-count
question: "`location /x/` has `rewrite ^/x/(.*)$ /x/y/$1 last;`. What does a request for `/x/a` get?"
options:
  - "A 404"
  - "The file /x/y/a"
  - text: "A 500, after the URI has been changed eleven times"
    correct: true
  - "A redirect to /x/y/a"
explain: "The result matches the same location and the same rewrite each time; ten trips back are allowed."
```

```quiz
id: ir-shared
question: "Which of these spend the same per-request counter of internal redirects?"
options:
  - text: "`rewrite ... last`"
    correct: true
  - text: "`error_page` to a URI"
    correct: true
  - text: "`try_files` falling back to its last parameter"
    correct: true
  - "`return 302`"
explain: "A redirect to the client is not an internal redirect; the other three are."
```

```quiz
id: ir-deny
question: "`location /admin/ { deny all; return 200 \"secret\\n\"; }`. What does any client get for /admin/?"
options:
  - "403"
  - text: "200 and secret"
    correct: true
  - "404"
  - "nginx -t refuses the configuration"
explain: "return runs in the rewrite phase, before the access phase where deny works."
```

```quiz
id: ir-plus
question: "What does NGINX Plus's `internal_redirect` do that `rewrite ... last` does not?"
options:
  - "It sends the client a redirect"
  - text: "It redirects after the limit and access checks, not before"
    correct: true
  - "It allows more than ten redirects"
  - "It works without a location"
explain: "Open source gets that order with try_files and a named location."
```

```task
id: ir-docs-loop
title: Stop the docs loop
goal: |
  The setup writes `/etc/nginx/conf.d/docs.conf`, a server for `api.example.test` meant to serve the second version of the docs, under `/home/learner/lab/site/docs/v2/`, for every `/docs/NAME`. Every request to it fails with 500. Fix the file so that:

  - `/docs/intro.txt` answers with the file `docs/v2/intro.txt`;
  - `/docs/v2/setup.txt` answers with `docs/v2/setup.txt` (not `v2/v2/`);
  - a missing page, `/docs/missing.txt`, gets 404, not 500.

  Reload.
setup: |
  mkdir -p /home/learner/lab/site/docs/v2
  printf 'intro, version 2\n' > /home/learner/lab/site/docs/v2/intro.txt
  printf 'setup, version 2\n' > /home/learner/lab/site/docs/v2/setup.txt
  sudo tee /etc/nginx/conf.d/docs.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;
      root /home/learner/lab/site;
      default_type text/plain;

      location /docs/ {
          rewrite ^/docs/(.*)$ /docs/v2/$1 last;
      }
  }
  EOF
  sudo nginx -t -q && sudo nginx -s reload
hints:
  - "`grep cycle /var/log/nginx/error.log | tail -n 1` shows how far the URI grew."
  - "A `location /docs/v2/` of its own, with no rewrite, is a longer prefix and wins for paths already under v2."
  - "With that location in place, `last` in `/docs/` is right: the result belongs to the other location."
checks:
  - name: /docs/intro.txt serves the v2 file
    run: curl -sS -m 10 http://api.example.test/docs/intro.txt 2>&1 | head -c 200
    expect: intro, version 2
    within: 30
  - name: /docs/v2/setup.txt serves the v2 file
    run: curl -sS -m 10 http://api.example.test/docs/v2/setup.txt 2>&1 | head -c 200
    expect: setup, version 2
  - name: /docs/missing.txt is a 404
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://api.example.test/docs/missing.txt 2>&1
    expect: "404"
solution: |
  sudo tee /etc/nginx/conf.d/docs.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;
      root /home/learner/lab/site;
      default_type text/plain;

      location /docs/v2/ {
      }
      location /docs/ {
          rewrite ^/docs/(.*)$ /docs/v2/$1 last;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ir-guard
title: Check access before answering
goal: |
  The setup writes `/etc/nginx/conf.d/reports.conf`: a server for `shop.example.test` whose `location /reports/` is meant to let only 192.0.2.10 in, and answers `the sales report` with a `return`. It answers everyone. Change the file so that the `allow 192.0.2.10; deny all;` rules are checked before the answer is made, and the answer stays `return 200 "the sales report\n";` (in another location), so that 127.0.0.1 gets 403 for anything under `/reports/`. Reload.
setup: |
  sudo tee /etc/nginx/conf.d/reports.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      default_type text/plain;

      location /reports/ {
          allow 192.0.2.10;
          deny all;
          return 200 "the sales report\n";
      }
  }
  EOF
  sudo nginx -t -q && sudo nginx -s reload
hints:
  - "`return` runs in the rewrite phase, before the access phase."
  - "`try_files /never-there @reports;` runs after the access phase; put the `return` in `location @reports`."
checks:
  - name: /reports/q3 is refused with 403
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test/reports/q3 2>&1
    expect: "403"
    within: 30
  - name: /reports/ is refused with 403
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test/reports/ 2>&1
    expect: "403"
  - name: the rules and the answer are still in the file
    run: |
      f=/etc/nginx/conf.d/reports.conf; sudo grep -q -F 'allow 192.0.2.10;' $f && echo allow; sudo grep -q -F 'return 200 "the sales report' $f && echo answer
    expect: |
      allow
      answer
solution: |
  sudo tee /etc/nginx/conf.d/reports.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      default_type text/plain;

      location /reports/ {
          allow 192.0.2.10;
          deny all;
          try_files /never-there @reports;
      }
      location @reports {
          return 200 "the sales report\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
