---
id: server-tokens-and-upstream-headers
title: "server_tokens and the back end's headers"
summary: "nginx names itself and its version in every Server header and on every error page; server_tokens decides how much, and only NGINX Plus can change the words. Behind a proxy, the back end's headers mostly pass straight through, except Date, Server and the X-Accel family, which nginx keeps for itself. Hide more with proxy_hide_header, let one through with proxy_pass_header, stop nginx obeying X-Accel-Redirect with proxy_ignore_headers, and give every header one owner so nginx and the application do not both answer."
minutes: 40
objectives:
  - "Choose what the `Server` header and the error pages say with `server_tokens` `on`, `off` and `build`, and know the string form is NGINX Plus only"
  - "Name the back end headers nginx does not pass by default, and why"
  - "Hide back end headers with `proxy_hide_header`, and know a level with its own list drops the parent's"
  - "Pass a hidden header with `proxy_pass_header`, such as the back end's own `Server`"
  - "Stop nginx acting on `X-Accel-Redirect` and the other control headers with `proxy_ignore_headers`"
  - "Keep one owner for each header: hide the back end's before adding nginx's, and know that `expires` replaces a back end's `Cache-Control` while `add_header` adds to it"
sources:
  - title: "nginx: server_tokens"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#server_tokens
  - title: "nginx: Building nginx from Sources (--build)"
    url: https://nginx.org/en/docs/configure.html
  - title: "nginx: proxy_hide_header"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_hide_header
  - title: "nginx: proxy_pass_header"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass_header
  - title: "nginx: proxy_ignore_headers"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ignore_headers
  - title: "nginx: $upstream_http_name"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#var_upstream_http_
  - title: "nginx: Module ngx_http_headers_module"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html
  - title: "nginx source: src/http/ngx_http_header_filter_module.c (the Server line)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_header_filter_module.c
  - title: "nginx source: src/http/ngx_http_special_response.c (the error page signature)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_special_response.c
  - title: "nginx source: src/http/modules/ngx_http_proxy_module.c (the hidden headers)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_proxy_module.c
  - title: "nginx source: src/http/ngx_http_upstream.c (how hide and pass lists merge)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c
  - title: "OWASP: HTTP Security Response Headers Cheat Sheet (Server, X-Powered-By)"
    url: https://cheatsheetseries.owasp.org/cheatsheets/HTTP_Headers_Cheat_Sheet.html
---

## What nginx says about itself

Every response and every error page nginx makes names it:

```console runnable
$ curl -sS -m 10 -D - -o /dev/null http://localhost/nope | tr -d '\r' | grep -i '^server'; curl -sS -m 10 http://localhost/nope
Server: nginx/1.31.8
<html>
<head><title>404 Not Found</title></head>
<body>
<center><h1>404 Not Found</h1></center>
<hr><center>nginx/1.31.8</center>
</body>
</html>
```

The `Server` header and the last line of the page, its **signature**, say the same: nginx, version 1.31.8. [`server_tokens`](https://nginx.org/en/docs/http/ngx_http_core_module.html#server_tokens) decides it:

| Syntax | Default | Context |
| --- | --- | --- |
| `server_tokens on \| off \| build \| string;` | `server_tokens on;` | `http`, `server`, `location` |

"Enables or disables emitting nginx version on error pages and in the 'Server' response header field." Set it for every server, from a file at `http` level:

```console runnable
$ echo 'server_tokens off;' | sudo tee /etc/nginx/conf.d/00-tokens.conf > /dev/null; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -D - -o /dev/null http://localhost/nope 2>/dev/null | tr -d '\r' | grep -qx 'Server: nginx' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -D - -o /dev/null http://localhost/nope | tr -d '\r' | grep -i '^server'; curl -sS -m 10 http://localhost/nope | grep '<hr>'
Server: nginx
<hr><center>nginx</center>
```

The name stays and the version goes. In the source the header filter has three fixed strings, `Server: nginx`, `Server: nginx/1.31.8` and the same with a build name, and `off` picks the first; the error page has the same three signatures.

**`build`** (1.11.10) "enables emitting a build name along with nginx version": the name given to `./configure --build=name`, which "sets an optional nginx build name" ([configure](https://nginx.org/en/docs/configure.html)). nginx.org's packages are built without one:

```console runnable
$ nginx -V 2>&1 | grep -c -e '--build='
0
```
<!-- capture: 0, so server_tokens build prints the same as on for these packages -->

`nginx -V` prints the configure arguments on standard error, hence `2>&1`; `grep -e` lets a pattern start with dashes, and `-c` counts the matching lines: none. So on the lab, `build` says `nginx/1.31.8`, the same as `on`. A build of your own from source ([[modules-and-building-from-source]]) can carry one, such as a commit id.

**The string form is NGINX Plus only.** "Additionally, as part of our commercial subscription, starting from version 1.9.13 the signature on error pages and the 'Server' response header field value can be set explicitly using the string with variables. An empty string disables the emission of the 'Server' field." Open-source nginx accepts only the three words:

```console runnable
$ echo 'server_tokens webserver;' | sudo tee /etc/nginx/conf.d/00-tokens.conf > /dev/null; sudo nginx -t; echo 'server_tokens off;' | sudo tee /etc/nginx/conf.d/00-tokens.conf > /dev/null
nginx: [emerg] invalid value "webserver" in /etc/nginx/conf.d/00-tokens.conf:1
nginx: configuration file /etc/nginx/nginx.conf test failed
```

The last command puts `off` back, so the running configuration and the file agree again.

`add_header Server ...` is no substitute. The `Server` line is not in the list `add_header` writes to: nginx writes it itself, unless a back end's `Server` was let through (below). So `add_header` only adds a second one:

```console runnable
$ sudo tee /etc/nginx/conf.d/example.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name example.test;
>     default_type text/plain;
>     add_header Server webserver;
>
>     location / {
>         return 200 "hello\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -qx hello || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -D - -o /dev/null http://example.test/ | tr -d '\r' | grep -i '^server'; sudo rm /etc/nginx/conf.d/example.conf; sudo nginx -s reload
Server: nginx
Server: webserver
```
<!-- capture: two Server lines, nginx's first -->

How to say less, or nothing, in open-source nginx:

- **`server_tokens off`**, which hides the version and keeps the name. That is what OWASP asks for in substance ("Remove this header or set non-informative values"), with its own caveat: "attackers have other means of fingerprinting the server technology". The version matters more than the name: it is what an attacker matches against the advisories.
- **A third-party module**: headers-more's `more_clear_headers Server;` and `more_set_headers` change or remove any header. It is not in nginx.org's packages; a dynamic module has to be built against the exact nginx version it loads into ([[modules-and-building-from-source]]).
- **Something in front**: a CDN or load balancer that replaces the header (the module's last lesson has which do).

## What the back end sends

A back end answers with headers of its own, and nginx, as a proxy, decides which reach the client. Start one copy of the lab's back end and look at it directly:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081

$ curl -sS -m 10 -i 'http://127.0.0.1:8081/headers?X-Powered-By=PHP/8.4&X-Debug-Token=5f2a'
HTTP/1.1 200 OK
Server: labapp
Date: Mon, 16 Nov 2026 09:30:00 GMT
X-App: app1
Content-Type: application/json
Content-Length: 77
X-Powered-By: PHP/8.4
X-Debug-Token: 5f2a

{"app": "app1", "set": {"X-Powered-By": "PHP/8.4", "X-Debug-Token": "5f2a"}}
```
<!-- capture: labapp's own Server and Date lines, X-App, and the two headers the query asked for -->

`/headers` answers with a header for each `NAME=VALUE` in the query, here the two leaks real applications are known for: a framework's `X-Powered-By` and a debug token. Now put nginx in front, with the one line [[reverse-proxy-basics]] teaches in full:

```console runnable
$ sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name api.example.test;
>
>     location / {
>         proxy_pass http://127.0.0.1:8081;
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -i 'http://api.example.test/headers?X-Powered-By=PHP/8.4&X-Debug-Token=5f2a'
HTTP/1.1 200 OK
Server: nginx
Date: Mon, 16 Nov 2026 09:30:01 GMT
Content-Type: application/json
Content-Length: 77
Connection: keep-alive
X-App: app1
X-Powered-By: PHP/8.4
X-Debug-Token: 5f2a

{"app": "app1", "set": {"X-Powered-By": "PHP/8.4", "X-Debug-Token": "5f2a"}}
```
<!-- capture: Server is nginx's, the back end's three own headers pass through in order -->

Compare the two:

- **`Server` and `Date`** are nginx's now, `Server: nginx` because `server_tokens off` is still on. The back end's two were dropped: [`proxy_hide_header`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_hide_header) says "By default, nginx does not pass the header fields 'Date', 'Server', 'X-Pad', and 'X-Accel-...' from the response of a proxied server to a client." The client is talking to nginx, so nginx's clock and name are the true ones; `X-Pad` is an old Apache filler; and the `X-Accel-` headers are instructions to nginx, never meant for clients (the last section).
- **`Content-Type` and `Content-Length`** are the back end's values, written by nginx in its own place in the header.
- **`Connection: keep-alive`** is nginx's, about its connection with this client. Headers about a single connection, such as the back end's `Connection` or `Keep-Alive`, are never passed on.
- **`X-App`, `X-Powered-By` and `X-Debug-Token`** went through unchanged, in the back end's order. Everything not on the hidden list does.

## proxy_hide_header

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_hide_header field;` | none | `http`, `server`, `location` |

"The proxy_hide_header directive sets additional fields that will not be passed." One field per line, matched without regard to case, added to the default list, which always applies. It is a list directive too, and the source merges it the way [[the-configuration-language]] warned about: a level with `proxy_hide_header` lines of its own does not inherit its parent's. There is no `_inherit` switch for it. Both at once:

```console runnable
$ sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name api.example.test;
>     proxy_hide_header X-Powered-By;
>     proxy_hide_header X-Debug-Token;
>
>     location / {
>         proxy_pass http://127.0.0.1:8081;
>     }
>     location /v2/ {
>         proxy_hide_header X-App;
>         proxy_pass http://127.0.0.1:8081/;
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -D - -o /dev/null 'http://api.example.test/headers?X-Powered-By=x' 2>/dev/null | grep -c '^X-Powered-By' | grep -qx 0 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in / /v2/; do echo "== $p"; curl -sS -m 10 -D - -o /dev/null "http://api.example.test${p}headers?X-Powered-By=PHP/8.4&X-Debug-Token=5f2a" | tr -d '\r' | grep '^X-'; done
== /
X-App: app1
== /v2/
X-Powered-By: PHP/8.4
X-Debug-Token: 5f2a
```
<!-- capture: / shows only X-App; /v2/ shows the two leaks and no X-App -->

- **`/`** hides the server's two, and `X-App` passes.
- **`/v2/`** hid `X-App`, and with its own line it lost the server's list: the two leaks are back. Repeat them in the location, or keep the list in a snippet included at each level.
- **`proxy_pass http://127.0.0.1:8081/;`** ends with a `/`, which replaces the matched `/v2/` with `/`, so app1 sees `/headers` ([[reverse-proxy-basics]] has the rule).

`add_header X-Powered-By "";` would not have helped: an empty value adds nothing and removes nothing (lesson one). Removing a back end's header is `proxy_hide_header`'s job, and the same directive exists for every back end protocol: `fastcgi_hide_header`, `uwsgi_hide_header`, `scgi_hide_header` and `grpc_hide_header` ([[fastcgi-uwsgi-and-scgi]], [[grpc-and-http2-backends]]).

## proxy_pass_header

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_pass_header field;` | none | `http`, `server`, `location` |

[`proxy_pass_header`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass_header) "Permits passing otherwise disabled header fields from a proxied server to a client": one of the default four, or one hidden at a higher level. Let the back end's `Server` through:

```console runnable
$ sudo sed -i 's|^    location / {|&\n        proxy_pass_header Server;|' /etc/nginx/conf.d/api.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -D - -o /dev/null http://api.example.test/ 2>/dev/null | grep -q '^Server: labapp' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -D - -o /dev/null 'http://api.example.test/headers?X-Powered-By=PHP/8.4&X-Debug-Token=5f2a' | tr -d '\r' | grep -i -e '^server' -e '^x-'
Server: labapp
X-App: app1
```
<!-- capture: one Server line, labapp's; the two leaks still hidden -->

One `Server` line, the back end's: nginx writes its own only when the response has none, so passing the back end's replaces it rather than adding one. And the leaks stay hidden. In the source, the hide list and the pass list are two settings: a level that sets one still inherits the other, so `/` kept the server's `proxy_hide_header` lines. Passing `Server` is rare (it tells the world what runs behind nginx); passing `Date` is the other common case, when the application's clock is the one that counts.

```console runnable
$ sudo rm /etc/nginx/conf.d/api.conf; sudo nginx -s reload
```

## One owner for each header

`add_header` adds a line, and the back end's header passes through, so when both set a field the client gets both:

```console runnable
$ sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name api.example.test;
>     add_header X-Frame-Options DENY always;
>
>     location / {
>         proxy_pass http://127.0.0.1:8081;
>     }
>     location /owned/ {
>         proxy_hide_header X-Frame-Options;
>         proxy_pass http://127.0.0.1:8081/;
>     }
>     location /hour/ {
>         expires 1h;
>         proxy_pass http://127.0.0.1:8081/;
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/owned/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in / /owned/; do echo "== $p"; curl -sS -m 10 -D - -o /dev/null "http://api.example.test${p}headers?X-Frame-Options=SAMEORIGIN" | tr -d '\r' | grep -i '^x-frame'; done
== /
X-Frame-Options: SAMEORIGIN
X-Frame-Options: DENY
== /owned/
X-Frame-Options: DENY
```
<!-- capture: two lines on /, the back end's first; one on /owned/ -->

Two answers to one question on `/`: the application's, which came first, and nginx's. A browser sees an `X-Frame-Options` with two different values, and what it makes of that is not what either side meant. `/owned/` hides the back end's and adds nginx's: one owner. The same goes for every single-valued header: the security headers of the last lesson, the CORS headers of the next, `Content-Security-Policy` most of all, since two policies both apply. Decide per header who owns it; when it is nginx, hide the application's.

`expires` is the exception: it "adds or modifies" its two fields, so it replaces a back end's `Cache-Control` and `Expires` rather than adding a line:

```console runnable
$ for p in / /hour/; do echo "== $p"; curl -sS -m 10 -D - -o /dev/null "http://api.example.test${p}cache?max_age=60" | tr -d '\r' | grep -i -e '^cache-control' -e '^expires'; done
== /
Cache-Control: max-age=60
== /hour/
Cache-Control: max-age=3600
Expires: Mon, 16 Nov 2026 10:30:01 GMT
```
<!-- capture: the back end's max-age=60 on /; one Cache-Control of 3600 and an Expires on /hour/, in whatever order the capture shows -->

The back end's `/cache` sends `Cache-Control: max-age=60`. Under `/hour/`, `expires 1h` rewrote that line in place, to `max-age=3600`, and added an `Expires` after the back end's headers. An `add_header Cache-Control ...` there would have added a second line instead. To drop the back end's caching headers altogether, `proxy_hide_header Cache-Control;` and `proxy_hide_header Expires;`; to have nginx's own cache ignore them, the next section.

## proxy_ignore_headers

Some back end headers are instructions nginx carries out. [`proxy_ignore_headers`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ignore_headers) "Disables processing of certain response header fields from the proxied server":

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_ignore_headers field ...;` | none | `http`, `server`, `location` |

| Field | What nginx does with it, unless ignored | Taught in |
| --- | --- | --- |
| `X-Accel-Redirect` | An internal redirect to the URI it names | [[fastcgi-uwsgi-and-scgi]] |
| `X-Accel-Expires`, `Expires`, `Cache-Control`, `Set-Cookie` (0.8.44), `Vary` (1.7.7) | Decides whether and how long nginx's own cache keeps the response | [[proxy-caching]] |
| `X-Accel-Limit-Rate` (1.1.6) | Limits the rate the response is sent at | [[rate-and-connection-limits]] |
| `X-Accel-Buffering` (1.1.6) | Turns buffering of this response on or off | [[websockets-and-streaming]] |
| `X-Accel-Charset` (1.1.6) | Sets the response's charset | [[compression-and-response-filters]] |

Ignoring a field stops nginx acting on it; it does not pass it to the client, since the `X-Accel-` family stays hidden. `X-Accel-Redirect` shows why the switch exists: it lets the back end send the client anything nginx can reach, internal locations included.

```console runnable
$ sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name api.example.test;
>     default_type text/plain;
>
>     location / {
>         proxy_pass http://127.0.0.1:8081;
>     }
>     location /internal/ {
>         internal;
>         return 200 "internal report, never public\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://api.example.test/internal/report; curl -sS -m 10 'http://api.example.test/headers?X-Accel-Redirect=/internal/report'
404
internal report, never public
```
<!-- capture: 404 asked directly, the internal text through the back end's header -->

`internal` makes `/internal/` answer 404 to anyone who asks for it ([[servers-and-locations]]). But the back end answered `/headers` with `X-Accel-Redirect: /internal/report`, and nginx followed it inside, so the client got the internal page. That is a feature when the application decides who may download a file and nginx serves it; it is a hole when a back end can be made to send a header the attacker chose, through a header injection bug, an open redirect turned into a header, or a back end that is not yours. Where the back end has no business steering nginx:

```console runnable
$ sudo sed -i 's|^        proxy_pass http://127.0.0.1:8081;|        proxy_ignore_headers X-Accel-Redirect;\n&|' /etc/nginx/conf.d/api.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 'http://api.example.test/headers?X-Accel-Redirect=/internal/report' 2>/dev/null | grep -q '"set"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -i 'http://api.example.test/headers?X-Accel-Redirect=/internal/report' | tr -d '\r' | grep -v '^Date'
HTTP/1.1 200 OK
Server: nginx
Content-Type: application/json
Content-Length: 65
Connection: keep-alive
X-App: app1

{"app": "app1", "set": {"X-Accel-Redirect": "/internal/report"}}
```
<!-- capture: the back end's JSON, and no X-Accel-Redirect header in the response -->

The back end's own answer arrives, and its `X-Accel-Redirect` is still hidden from the client. `grep -v '^Date'` only leaves out the line that changes every second.

A hidden header is not gone for nginx: `$upstream_http_x_powered_by`, `$upstream_http_x_accel_redirect` and every other [`$upstream_http_NAME`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#var_upstream_http_) still hold the back end's values, for a `log_format` ([[logging]]) or a `map`.

```console runnable
$ sudo rm /etc/nginx/conf.d/api.conf /etc/nginx/conf.d/00-tokens.conf; sudo nginx -s reload
```

```mistakes
- **`server_tokens "";` or a string in open-source nginx.** `invalid value`: the string form is NGINX Plus only.
- **`add_header Server ...`.** A second `Server` line; use `server_tokens off`.
- **`add_header X-Powered-By "";` to remove a back end header.** It removes nothing; use `proxy_hide_header`.
- **One `proxy_hide_header` in a location under a server's list.** The location drops the server's list.
- **`add_header` for a field the application also sends.** Two answers; hide the application's first, or let it own the field.
- **Expecting `proxy_ignore_headers` to show the header to clients.** It stops nginx acting on it; the `X-Accel-` family stays hidden.
```

## Practice

```quiz
id: st-off
question: "With `server_tokens off;`, what do the Server header and the error page signature say?"
options:
  - "Nothing: there is no Server header"
  - text: "`nginx`, without the version"
    correct: true
  - "`nginx/1.31.8`"
  - "Whatever the back end said"
explain: "off keeps the name and drops the version; removing the header is NGINX Plus (an empty string) or a third-party module."
```

```quiz
id: st-hidden
question: "Which back end response headers does nginx not pass to the client by default? Choose all that apply."
options:
  - text: "`Server`"
    correct: true
  - text: "`Date`"
    correct: true
  - text: "`X-Accel-Redirect`"
    correct: true
  - "`X-Powered-By`"
explain: "Date, Server, X-Pad and the X-Accel- family; X-Powered-By needs proxy_hide_header."
```

```quiz
id: st-pass
question: "A location has `proxy_pass_header Server;`. How many Server lines does a proxied response carry?"
options:
  - text: "One: the back end's, since nginx writes its own only when there is none"
    correct: true
  - "Two: nginx's and the back end's"
  - "One: nginx's"
  - "None"
explain: "Passing the back end's Server replaces nginx's."
```

```quiz
id: st-hide-list
question: "The server has `proxy_hide_header X-Powered-By;`. A location adds `proxy_hide_header X-App;`. Does that location hide X-Powered-By?"
options:
  - "Yes: the lists add up"
  - text: "No: a level with its own proxy_hide_header drops the parent's list"
    correct: true
  - "Only if proxy_pass_header is also set"
  - "nginx -t refuses two lists"
explain: "Repeat the line or use a snippet; the default hidden fields always apply."
```

```quiz
id: st-accel
question: "What does `proxy_ignore_headers X-Accel-Redirect;` change?"
options:
  - "The X-Accel-Redirect header is passed to the client"
  - text: "nginx no longer redirects internally to the URI the back end names"
    correct: true
  - "nginx rejects responses that carry it"
  - "internal locations become public"
explain: "The header stays hidden; nginx just does not act on it."
```

```quiz
id: st-owner
question: "The application sends `X-Frame-Options: SAMEORIGIN` and nginx has `add_header X-Frame-Options DENY always;`. What reaches the browser?"
options:
  - "Only DENY: add_header replaces it"
  - "Only SAMEORIGIN: the back end wins"
  - text: "Both lines, unless nginx hides the application's with proxy_hide_header"
    correct: true
  - "nginx refuses to proxy the response"
explain: "add_header adds; give the header one owner."
```

```task
id: uh-hide
title: Say less about what runs here
goal: |
  The setup starts `app1` and writes `/etc/nginx/conf.d/api.conf`, a server for `api.example.test` that proxies everything to it. Change the file so that, for this server, the back end's `X-Powered-By` and `X-Debug-Token` never reach clients, the `Server` header says only `nginx`, and the back end's `X-App` still passes. Try it with `http://api.example.test/headers?X-Powered-By=PHP/8.4&X-Debug-Token=5f2a`. Reload.
setup: |
  nlab backends 1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/00-tokens.conf /etc/nginx/conf.d/example.conf
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;

      location / {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "One `proxy_hide_header` per field."
  - "`server_tokens` works in a server block too."
checks:
  - name: the two leaks are hidden
    run: |
      curl -sS -m 10 -D - -o /dev/null 'http://api.example.test/headers?X-Powered-By=PHP/8.4&X-Debug-Token=5f2a' 2>&1 | tr -d '\r' | grep -ci -e '^x-powered-by:' -e '^x-debug-token:'
    expect: "0"
    within: 30
  - name: Server says nginx, without a version
    run: |
      curl -sS -m 10 -D - -o /dev/null 'http://api.example.test/headers?X-Powered-By=PHP/8.4' 2>&1 | tr -d '\r' | grep -i '^server:' | tr 'A-Z' 'a-z'
    expect: "server: nginx"
  - name: X-App still passes, and the body is the back end's
    run: |
      curl -sS -m 10 -D - -o /dev/null http://api.example.test/ 2>&1 | tr -d '\r' | grep -i '^x-app:' | tr 'A-Z' 'a-z'; curl -sS -m 10 http://api.example.test/ 2>&1 | jq -r .app 2>&1
    expect: |
      x-app: app1
      app1
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;
      server_tokens off;
      proxy_hide_header X-Powered-By;
      proxy_hide_header X-Debug-Token;

      location / {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: uh-one-owner
title: nginx owns two headers
goal: |
  The setup starts `app1` and writes `/etc/nginx/conf.d/api.conf`: `api.example.test` proxies to it and adds `X-Frame-Options: DENY`. When the application sends its own `X-Frame-Options`, as `/headers?X-Frame-Options=SAMEORIGIN` makes it do, clients get two. Change the file so that every proxied response carries exactly one `X-Frame-Options`, `DENY`, and so that nginx also owns caching: every response gets `Cache-Control: max-age=600` and nothing else in `Cache-Control`, even `/cache?max_age=60`, where the application sends its own. Reload.
setup: |
  nlab backends 1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/00-tokens.conf /etc/nginx/conf.d/example.conf
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;
      add_header X-Frame-Options DENY always;

      location / {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "`proxy_hide_header X-Frame-Options;` before nginx adds its own."
  - "`expires 10m;` replaces the back end's Cache-Control, where `add_header Cache-Control` would add a second line."
checks:
  - name: one X-Frame-Options, DENY, when the application sends SAMEORIGIN
    run: |
      curl -sS -m 10 -D - -o /dev/null 'http://api.example.test/headers?X-Frame-Options=SAMEORIGIN' 2>&1 | tr -d '\r' | grep -i '^x-frame-options:' | tr 'A-Z' 'a-z'
    expect: "x-frame-options: deny"
    within: 30
  - name: the application's Cache-Control is replaced by nginx's
    run: |
      curl -sS -m 10 -D - -o /dev/null 'http://api.example.test/cache?max_age=60' 2>&1 | tr -d '\r' | grep -i '^cache-control:' | tr 'A-Z' 'a-z'
    expect: "cache-control: max-age=600"
  - name: an ordinary response gets nginx's Cache-Control and one X-Frame-Options
    run: |
      curl -sS -m 10 -D - -o /dev/null http://api.example.test/ 2>&1 | tr -d '\r' | grep -i -e '^cache-control:' -e '^x-frame-options:' | tr 'A-Z' 'a-z' | LC_ALL=C sort
    expect: |
      cache-control: max-age=600
      x-frame-options: deny
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;
      add_header X-Frame-Options DENY always;
      proxy_hide_header X-Frame-Options;
      expires 10m;

      location / {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: uh-accel
title: The back end does not steer nginx
optional: true
goal: |
  The setup starts `app1` and writes `/etc/nginx/conf.d/api.conf`: `api.example.test` proxies `/` to it and has an `internal` location `/internal/`. Right now `http://api.example.test/headers?X-Accel-Redirect=/internal/report` makes nginx serve the internal page. Change the file so that nginx no longer acts on `X-Accel-Redirect` from this back end: that URL must answer with the application's own JSON, the header must still not reach the client, and `/internal/report` asked directly must still be a 404. Reload.
setup: |
  nlab backends 1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/00-tokens.conf /etc/nginx/conf.d/example.conf
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;
      default_type text/plain;

      location / {
          proxy_pass http://127.0.0.1:8081;
      }
      location /internal/ {
          internal;
          return 200 "internal report, never public\n";
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "`proxy_ignore_headers` takes the field name."
checks:
  - name: the application's JSON comes back
    run: |
      curl -sS -m 10 'http://api.example.test/headers?X-Accel-Redirect=/internal/report' 2>&1 | jq -r '.set["X-Accel-Redirect"]' 2>&1
    expect: /internal/report
    within: 30
  - name: the header does not reach the client
    run: |
      curl -sS -m 10 -D - -o /dev/null 'http://api.example.test/headers?X-Accel-Redirect=/internal/report' 2>&1 | tr -d '\r' | grep -ci '^x-accel-redirect:'
    expect: "0"
  - name: /internal/report is still a 404 when asked for
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://api.example.test/internal/report 2>&1
    expect: "404"
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;
      default_type text/plain;

      location / {
          proxy_ignore_headers X-Accel-Redirect;
          proxy_pass http://127.0.0.1:8081;
      }
      location /internal/ {
          internal;
          return 200 "internal report, never public\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
