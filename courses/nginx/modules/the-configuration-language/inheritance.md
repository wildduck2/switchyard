---
id: inheritance
title: Inheritance and the array-directive trap
summary: "A setting written in http reaches every server, and one written in a server reaches its locations, unless a lower level sets its own. For single values that is what you expect. For the directives that build a list, add_header, proxy_set_header, fastcgi_param, error_page and a dozen more, a level with even one entry of its own drops the whole inherited list. See it drop security headers and proxy headers on a live server, then fix it by repeating, with a snippet, or since 1.29.3 with add_header_inherit merge."
minutes: 45
objectives:
  - Explain how settings are merged from `http` to `server` to `location` when the configuration loads, and why they never flow sideways or up
  - Show a single-value directive inherited and overridden at each level
  - Explain why `add_header`, `proxy_set_header` and the other list directives replace what they would inherit instead of adding to it, and name them
  - Fix the trap by repeating the list, by including a snippet, or with `add_header_inherit merge` (1.29.3), and cancel inheritance with `add_header_inherit off`
sources:
  - title: "nginx: Development guide (HTTP configuration and merging)"
    url: https://nginx.org/en/docs/dev/development_guide.html#http_conf
  - title: "nginx: Module ngx_http_headers_module (add_header, add_header_inherit)"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html
  - title: "nginx: Module ngx_http_proxy_module (proxy_set_header)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_set_header
  - title: "nginx: Module ngx_http_core_module (default_type, error_page, types)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#error_page
  - title: "nginx: CHANGES (add_header_inherit and add_trailer_inherit in 1.29.3)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: ngx_http_headers_merge_conf(), src/http/modules/ngx_http_headers_filter_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_headers_filter_module.c
resources:
  - title: "gixy-ng"
    url: https://github.com/dvershinin/gixy
    kind: tool
    note: "Its add_header_redefinition check finds this lesson's trap in a configuration; [[hardening-nginx]] runs it."
---

## Settings flow down

The [Development guide](https://nginx.org/en/docs/dev/development_guide.html#http_conf) explains where a value comes from: "server and location configuration do not exist only at the server and location levels, but are also created for all levels above them. Specifically, a server configuration is also created at the main level and location configurations are created at the main, server, and location levels. These configurations make it possible to specify server- and location-specific settings at any level of an nginx configuration file. Eventually configurations are merged down."

Merging is a rule each module applies to each of its settings, when the configuration loads: a level that did not set a value takes its parent's; if no level set it, the default applies. So:

```
http        default_type application/octet-stream
  server A                                    -> inherits octet-stream
    location /                                -> inherits octet-stream
    location /txt/   default_type text/plain  -> text/plain, its own
  server B  default_type text/html            -> text/html, its own
    location /                                -> inherits text/html from B
```

- Values flow **down** only: `http` to each `server`, a `server` to each of its `location`s, a `location` to the locations nested in it and to its `if` blocks.
- Never **sideways**: one server's settings do not reach another, nor one location's its sibling.
- Never **up**: nothing in a `location` changes its server.
- At **load time**, not per request: each location's settings are worked out once. A request ends in one location, after any internal redirects, and gets that location's merged settings.

The same tree, live:

```console runnable
$ sudo tee /etc/nginx/conf.d/types.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name example.test;
>
>     location / {
>         return 200 "from /\n";
>     }
>     location /txt/ {
>         default_type text/plain;
>         return 200 "from /txt/\n";
>     }
> }
>
> server {
>     listen 80;
>     server_name www.example.test;
>     default_type text/html;
>
>     location / {
>         return 200 "<p>from www</p>\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://www.example.test/ 2>/dev/null | grep -q 'from www' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for u in http://example.test/ http://example.test/txt/ http://www.example.test/; do printf '%-28s ' "$u"; curl -sS -m 10 -o /dev/null -w '%{content_type}\n' "$u"; done
http://example.test/         application/octet-stream
http://example.test/txt/     text/plain
http://www.example.test/     text/html
```
<!-- capture: the three content types -->

[`default_type`](https://nginx.org/en/docs/http/ngx_http_core_module.html#default_type) sets the type of a response nginx finds no type for in the path's extension, and `return` uses it. Its Context row, `http, server, location`, is the list of levels that may set it, and each answer above came from the nearest level that did.

## Lists are replaced, not added to

A single value is either set at a level or not. A directive that may appear several times at one level builds a **list**, and the same rule applies to the list as a whole: a level that sets any entry of its own does not inherit its parent's entries at all. From [`add_header`](https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_header): "There could be several add_header directives. These directives are inherited from the previous configuration level if and only if there are no add_header directives defined on the current level."

In the source, the merge is one line, `if (conf->headers == NULL) conf->headers = prev->headers;` in `ngx_http_headers_merge_conf()`: the list is taken whole, or not at all. What it looks like in practice:

```console runnable
$ sudo tee /etc/nginx/conf.d/headers.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name shop.example.test;
>     add_header X-Frame-Options DENY;
>     add_header X-Content-Type-Options nosniff;
>
>     location / {
>         return 200 "home\n";
>     }
>     location /api/ {
>         add_header Cache-Control no-store;
>         return 200 "api\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://shop.example.test/ 2>/dev/null | grep -qx home || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in / /api/; do echo "== $p"; curl -sS -m 10 -D - -o /dev/null "http://shop.example.test$p" | tr -d '\r' | grep -i -e '^x-' -e '^cache-control'; done
== /
X-Frame-Options: DENY
X-Content-Type-Options: nosniff
== /api/
Cache-Control: no-store
```
<!-- capture: / has the two security headers; /api/ only Cache-Control -->

`/api/` added one header and lost the two its server sets for everything else. Nothing warns about it: the configuration is valid, and the missing headers are only noticed by whoever looks at that path's response. It is the classic way security headers disappear from exactly the part of a site that answers with data. `add_header` has more to it, such as `always` for error responses, which [[headers-and-cors]] covers.

## Three fixes

**Repeat the list** where a level adds to it. It is explicit, and a reader sees every header the location sends; it also breaks the day someone adds a header to the server and forgets the locations.

**Include a snippet** at every level that needs the shared lines, as the `include` lesson did. One file holds the list, and each level that sets headers of its own includes it next to them.

**`add_header_inherit merge;`**, since 1.29.3:

| Syntax | Default | Context |
| --- | --- | --- |
| `add_header_inherit on \| off \| merge;` | `add_header_inherit on;` | `http`, `server`, `location`, `if in location` |

[`add_header_inherit`](https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_header_inherit) "allows altering inheritance rules for the values specified in the add_header directives". `on` is the standard rule. "The merge parameter enables appending values from the previous level to the values defined at the current level. The off parameter cancels inheritance of the values from the previous configuration level. The inheritance rules themselves are inherited in a standard way": written once in `http`, `merge` applies to every level below.

```console runnable
$ sudo tee /etc/nginx/conf.d/headers.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name shop.example.test;
>     add_header X-Frame-Options DENY;
>     add_header X-Content-Type-Options nosniff;
>
>     location / {
>         return 200 "home\n";
>     }
>     location /api/ {
>         add_header_inherit merge;
>         add_header Cache-Control no-store;
>         return 200 "api\n";
>     }
>     location /embed/ {
>         add_header_inherit off;
>         return 200 "embed\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://shop.example.test/embed/ 2>/dev/null | grep -qx embed || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in / /api/ /embed/; do echo "== $p"; curl -sS -m 10 -D - -o /dev/null "http://shop.example.test$p" | tr -d '\r' | grep -i -e '^x-' -e '^cache-control'; done
== /
X-Frame-Options: DENY
X-Content-Type-Options: nosniff
== /api/
Cache-Control: no-store
X-Frame-Options: DENY
X-Content-Type-Options: nosniff
== /embed/
```
<!-- capture: /api/ has its own header first, then the inherited two; /embed/ has none -->

- **`/api/`** now sends its own header, then its server's two, appended after it.
- **`/embed/`** sends none: `off` refused the inherited list, and it has no list of its own. A page meant to be shown in another site's frame is a real reason to drop `X-Frame-Options`.
- `merge` does not remove duplicates: a header added at two levels is sent twice.

`add_trailer` and its [`add_trailer_inherit`](https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_trailer_inherit) (also 1.29.3) work the same way for trailers. On nginx older than 1.29.3, such as Ubuntu's 1.28, only the first two fixes exist.

## proxy_set_header has no switch

[`proxy_set_header`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_set_header) sets a header on the request nginx sends to a back end, and has the same rule: "These directives are inherited from the previous configuration level if and only if there are no proxy_set_header directives defined on the current level." There is no `proxy_set_header_inherit`. A back end that echoes what it receives shows it:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081

$ sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name api.example.test;
>     proxy_set_header X-Real-IP $remote_addr;
>     proxy_set_header X-Request-Id $request_id;
>
>     location / {
>         proxy_pass http://127.0.0.1:8081;
>     }
>     location /v2/ {
>         proxy_set_header X-Api-Version 2;
>         proxy_pass http://127.0.0.1:8081;
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in / /v2/; do echo "== $p"; curl -sS -m 10 "http://api.example.test$p" | jq -r '.headers | keys[]'; done
== /
Accept
Host
User-Agent
X-Real-IP
X-Request-Id
== /v2/
Accept
Host
User-Agent
X-Api-Version
```
<!-- capture: the header names app1 received on each path, sorted by jq; whether a Connection header is among them -->

- **`nlab backends 1`** starts `app1` of the lab's back end, which answers every path with JSON describing the request it got, its headers included.
- **`proxy_pass http://127.0.0.1:8081;`** sends the request there and passes the answer back ([[reverse-proxy-basics]]).
- **`$remote_addr`** is the client's address and **`$request_id`** 32 random hex digits that name this request ([[variables-and-maps]]).
- **`jq -r '.headers | keys[]'`** prints the names of the headers the back end received, sorted.

`/v2/` set one header of its own and lost `X-Real-IP` and `X-Request-Id`. `Host`, `Accept` and `User-Agent` survive because they are not on the list: nginx sets `Host` itself at every level, and passes the client's headers on unless told otherwise. The fix is a snippet:

```console runnable
$ sudo mkdir -p /etc/nginx/snippets; sudo tee /etc/nginx/snippets/proxy-common.conf > /dev/null <<'EOF'
> proxy_set_header X-Real-IP $remote_addr;
> proxy_set_header X-Request-Id $request_id;
> EOF

$ sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name api.example.test;
>     include /etc/nginx/snippets/proxy-common.conf;
>
>     location / {
>         proxy_pass http://127.0.0.1:8081;
>     }
>     location /v2/ {
>         include /etc/nginx/snippets/proxy-common.conf;
>         proxy_set_header X-Api-Version 2;
>         proxy_pass http://127.0.0.1:8081;
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/v2/ 2>/dev/null | grep -q 'X-Real-IP' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://api.example.test/v2/ | jq -r '.headers | keys[]' | grep '^X-'
X-Api-Version
X-Real-IP
X-Request-Id
```
<!-- capture: /v2/ now sends all three X- headers -->

The server includes the snippet for every location that sets nothing, and `/v2/` includes it again beside its own line.

## Every list directive

The docs say "inherited ... if and only if there are no ... directives defined on the current level" of these:

| Directive | Module | What the list is |
| --- | --- | --- |
| `add_header`, `add_trailer` | headers | Response headers and trailers; `add_header_inherit` and `add_trailer_inherit` change the rule (1.29.3) |
| `proxy_set_header` | proxy | Headers to the back end |
| `grpc_set_header` | grpc | Headers to a gRPC back end ([[grpc-and-http2-backends]]) |
| `fastcgi_param`, `uwsgi_param`, `scgi_param` | fastcgi, uwsgi, scgi | Parameters to the application; one `fastcgi_param` in a location drops every line of an `include fastcgi_params;` above it ([[fastcgi-uwsgi-and-scgi]]) |
| `error_page` | core | Error pages ([[serving-static-content]]) |
| `allow`, `deny` | access | Access rules, counted together ([[access-control-and-auth]]) |
| `limit_req`, `limit_conn` | limit_req, limit_conn | Rate and connection limits ([[rate-and-connection-limits]]) |
| `ssl_conf_command` | ssl | OpenSSL settings ([[tls-in-nginx]]) |
| `sub_filter` | sub | Text replacements ([[compression-and-response-filters]]) |
| `error_log_tag` | core, 1.29.8 | Extra tags on error log lines; NGINX Plus only. In open-source nginx, log the same values in the access log with `log_format` ([[logging]]) |

Two more behave the same way without that sentence: `access_log`, of which "several logs can be specified on the same configuration level", so a level with its own `access_log` stops writing the inherited ones; and a `types { ... }` block, which replaces the whole inherited table, as the docs' own example shows: `location /download/ { types { } default_type application/octet-stream; }` makes every file there a download.

## What is not inherited

- Directives that belong to one level have nothing to pass on: `listen` and `server_name` are only for a `server`.
- The rewrite module's `return`, `rewrite`, `set` and `if` are steps, not settings: they run where they are written, a server's before a location is chosen, a location's once the request is in it ([[rewrites-and-redirects]]). An `if` block itself does inherit its location's settings: "Configurations inside the if directives are inherited from the previous configuration level."

```console runnable
$ sudo rm /etc/nginx/conf.d/types.conf /etc/nginx/conf.d/headers.conf /etc/nginx/conf.d/api.conf; sudo nginx -s reload
```

```mistakes
- **Adding one `add_header` to a location under a server with security headers.** The location loses them all; repeat them, include a snippet, or use `add_header_inherit merge` (1.29.3).
- **One `fastcgi_param` or `proxy_set_header` in a location.** Same trap; there is no `_inherit` switch for them.
- **Expecting a setting in one location to reach a sibling, or its server.** Values only flow down.
- **Using `merge` where a header is already added at both levels.** It is sent twice.
- **Saving the shared list in `conf.d`.** It would also be read at `http` level; keep snippets elsewhere.
```

## Practice

```quiz
id: ih-flow
question: "default_type is set in http and in server A, not in its location /x. What does /x use?"
options:
  - "http's value"
  - text: "server A's value"
    correct: true
  - "The built-in default, text/plain"
  - "Nothing; it must be set in the location"
explain: "Each level takes the value of the nearest level above it that set one."
```

```quiz
id: ih-list
question: "The server has two add_header lines; location /api/ has one add_header of its own. What does /api/ send?"
options:
  - "All three headers"
  - text: "Only its own header"
    correct: true
  - "Only the server's two"
  - "nginx -t refuses the configuration"
explain: "A level with any add_header of its own does not inherit the parent's list."
```

```quiz
id: ih-merge
question: "What does `add_header_inherit merge;` in /api/ change?"
options:
  - text: "/api/ sends its own headers followed by the inherited ones"
    correct: true
  - "/api/ sends only the inherited ones"
  - "Duplicate headers are removed"
  - "The server sends /api/'s headers too"
explain: "merge appends the previous level's values; it appeared in 1.29.3."
```

```quiz
id: ih-proxy
question: "A server sets proxy_set_header X-Real-IP $remote_addr; and a location adds proxy_set_header X-Debug 1;. How do you keep X-Real-IP in that location?"
options:
  - "`proxy_set_header_inherit merge;`"
  - text: "Repeat it in the location, or include a snippet with it there"
    correct: true
  - "Move proxy_pass to the server"
  - "Nothing: proxy_set_header adds to the inherited list"
explain: "There is no inherit switch for proxy_set_header."
```

```quiz
id: ih-which
question: "Which directives replace their inherited list when a level sets one entry? Choose all."
options:
  - text: "`fastcgi_param`"
    correct: true
  - text: "`error_page`"
    correct: true
  - text: "`allow` and `deny`"
    correct: true
  - "`root`"
explain: "root is a single value: set or inherited, there is no list."
```

```task
id: ih-security
title: Keep the security headers
goal: |
  `/etc/nginx/conf.d/admin.conf` serves `admin.example.test`. Its server sends `X-Frame-Options: DENY` and `X-Content-Type-Options: nosniff`, but `/reports/` sends only its `Cache-Control: no-store`. Change the file so that `/reports/` sends all three headers, each once, and `/` still sends the two. Reload.
setup: |
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      add_header X-Frame-Options DENY;
      add_header X-Content-Type-Options nosniff;

      location / {
          return 200 "admin\n";
      }
      location /reports/ {
          add_header Cache-Control no-store;
          return 200 "reports\n";
      }
  }
  EOF
hints:
  - "`add_header_inherit merge;` in `/reports/`, or the two lines repeated there."
checks:
  - name: /reports/ sends all three, once each
    run: curl -sS -m 10 -D - -o /dev/null http://admin.example.test/reports/ 2>&1 | tr -d '\r' | grep -i -E '^(x-frame-options|x-content-type-options|cache-control):' | tr 'A-Z' 'a-z' | LC_ALL=C sort
    expect: |
      cache-control: no-store
      x-content-type-options: nosniff
      x-frame-options: deny
    within: 30
  - name: / still sends the two
    run: curl -sS -m 10 -D - -o /dev/null http://admin.example.test/ 2>&1 | tr -d '\r' | grep -i -E '^(x-frame-options|x-content-type-options|cache-control):' | tr 'A-Z' 'a-z' | LC_ALL=C sort
    expect: |
      x-content-type-options: nosniff
      x-frame-options: deny
  - name: /reports/ still answers reports
    run: curl -sS -m 10 http://admin.example.test/reports/ 2>&1 | head -c 200
    expect: reports
solution: |
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      add_header X-Frame-Options DENY;
      add_header X-Content-Type-Options nosniff;

      location / {
          return 200 "admin\n";
      }
      location /reports/ {
          add_header_inherit merge;
          add_header Cache-Control no-store;
          return 200 "reports\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ih-proxy-headers
title: Keep the proxy headers
goal: |
  `/etc/nginx/conf.d/static.conf` proxies `static.example.test` to `app1` on 127.0.0.1:8081. Its server sets `X-Real-IP`, but `/v2/` sets `X-Api-Version: 2` and so loses it. Make `/v2/` send both to the back end, and keep `/` sending `X-Real-IP`. Reload.
setup: |
  curl -sS -m 2 -o /dev/null http://127.0.0.1:8081/ 2>/dev/null || nlab backends 1 > /dev/null
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      proxy_set_header X-Real-IP $remote_addr;

      location / {
          proxy_pass http://127.0.0.1:8081;
      }
      location /v2/ {
          proxy_set_header X-Api-Version 2;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
hints:
  - "There is no `proxy_set_header_inherit`: repeat the `X-Real-IP` line in `/v2/`, or include a snippet there."
  - "`curl -sS -m 10 http://static.example.test/v2/ | jq .headers` shows what the back end got."
checks:
  - name: /v2/ sends X-Api-Version and X-Real-IP
    run: curl -sS -m 10 http://static.example.test/v2/ 2>&1 | jq -r '.headers | keys[]' 2>&1 | grep -i '^x-' | tr 'A-Z' 'a-z' | LC_ALL=C sort | tr '\n' ' '
    expect: x-api-version x-real-ip
    within: 30
  - name: / sends X-Real-IP
    run: curl -sS -m 10 http://static.example.test/ 2>&1 | jq -r '.headers | keys[]' 2>&1 | grep -i '^x-' | tr 'A-Z' 'a-z' | LC_ALL=C sort | tr '\n' ' '
    expect: x-real-ip
  - name: X-Real-IP carries the client address
    run: curl -sS -m 10 http://static.example.test/v2/ 2>&1 | jq -r '.headers | to_entries[] | select(.key | ascii_downcase == "x-real-ip") | .value' 2>&1
    expect: 127.0.0.1
solution: |
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      proxy_set_header X-Real-IP $remote_addr;

      location / {
          proxy_pass http://127.0.0.1:8081;
      }
      location /v2/ {
          proxy_set_header X-Real-IP $remote_addr;
          proxy_set_header X-Api-Version 2;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
