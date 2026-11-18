---
id: trailers
title: "Trailers"
summary: "A trailer is a header field sent after the body, for a value known only once the body is out: a checksum, a timing, a final status. nginx adds them with add_trailer, which turns an HTTP/1.1 response into chunked encoding, and drops a back end's unless proxy_pass_trailers says otherwise. See the raw bytes, the cases where no trailer is sent, add_trailer_inherit (1.29.3), proxy_pass_trailers (1.27.2) and logging them; then compare how Apache httpd, HAProxy, Caddy, Traefik, Envoy and the CDNs add and remove headers, answer CORS and name themselves."
minutes: 40
objectives:
  - "Say what a trailer is, which HTTP versions can carry one, and who reads them"
  - "Add trailers with `add_trailer`, read them on the wire with `curl --raw`, and explain why the response becomes chunked"
  - "Name the cases where nginx sends no trailer: other status codes without `always`, HTTP/1.0, HEAD, `chunked_transfer_encoding off`, an empty value"
  - "Change trailer inheritance with `add_trailer_inherit` (1.29.3), and log trailers with `$sent_trailer_NAME`"
  - "Pass a back end's trailers with `proxy_pass_trailers` (1.27.2) and the `TE` header it needs"
  - "Compare how Apache httpd, HAProxy, Caddy, Traefik, Envoy and the CDNs add and remove headers, answer CORS and name themselves, and how HAProxy treats a back end's trailers"
sources:
  - title: "nginx: add_trailer"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_trailer
  - title: "nginx: add_trailer_inherit"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_trailer_inherit
  - title: "nginx: proxy_pass_trailers"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass_trailers
  - title: "nginx: $sent_trailer_name"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#var_sent_trailer_
  - title: "nginx: $upstream_trailer_name"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#var_upstream_trailer_
  - title: "nginx: chunked_transfer_encoding"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#chunked_transfer_encoding
  - title: "nginx source: src/http/modules/ngx_http_chunked_filter_module.c (trailers force chunked)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_chunked_filter_module.c
  - title: "nginx CHANGES (add_trailer 1.13.2, proxy_pass_trailers 1.27.2, add_trailer_inherit 1.29.3, TE in HTTP/2 and HTTP/3 1.31.0)"
    url: https://nginx.org/en/CHANGES
  - title: "RFC 9110: HTTP Semantics, 6.5 Trailer Fields"
    url: https://www.rfc-editor.org/rfc/rfc9110#section-6.5
  - title: "MDN: Trailer"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Trailer
  - title: "libcurl: CURLOPT_HEADERFUNCTION (trailers go to the header callback)"
    url: https://curl.se/libcurl/c/CURLOPT_HEADERFUNCTION.html
  - title: "Apache httpd: mod_headers"
    url: https://httpd.apache.org/docs/2.4/mod/mod_headers.html
  - title: "Apache httpd: ServerTokens"
    url: https://httpd.apache.org/docs/2.4/mod/core.html#servertokens
  - title: "HAProxy 3.2 configuration manual (http-after-response, set-header, return, option http-drop-response-trailers)"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "Caddy: header directive"
    url: https://caddyserver.com/docs/caddyfile/directives/header
  - title: "Caddy source: modules/caddyhttp/server.go (the default Server header)"
    url: https://github.com/caddyserver/caddy/blob/master/modules/caddyhttp/server.go
  - title: "Traefik: Headers middleware"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/headers/
  - title: "Envoy docs source: HTTP header manipulation (custom request/response headers)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/configuration/http/http_conn_man/headers.rst
  - title: "Envoy docs source: CORS filter"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/configuration/http/http_filters/cors_filter.rst
  - title: "Envoy API: HeaderValueOption append_action (config/core/v3/base.proto)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/api/envoy/config/core/v3/base.proto
  - title: "Envoy API: server_name and server_header_transformation (http_connection_manager.proto)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/api/envoy/extensions/filters/network/http_connection_manager/v3/http_connection_manager.proto
  - title: "Amazon CloudFront: Understand response headers policies"
    url: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/understanding-response-headers-policies.html
  - title: "Cloudflare: Response Header Transform Rules"
    url: https://developers.cloudflare.com/rules/transform/response-header-modification/
---

## Fields after the body

A response's header fields go before its body, so their values must be known before the first byte of content. Some are not: a checksum of the body, the time the whole response took, whether a stream of data ended well. HTTP lets those come after the body, as **trailer fields**. [RFC 9110](https://www.rfc-editor.org/rfc/rfc9110#section-6.5) gives the uses, "message integrity checks, digital signatures, delivery metrics, or post-processing status information", and the limits:

- "A trailer section is only possible when supported by the version of HTTP in use and enabled by an explicit framing mechanism": in HTTP/1.1, the chunked transfer coding, which ends with a zero-length chunk and then the trailer fields; in HTTP/2 and HTTP/3, a last HEADERS frame after the data. HTTP/1.0 has no way to carry them.
- Many fields cannot be trailers, because they are needed before the content: framing, routing, authentication, `Content-Type`, `Cache-Control` and the like ([MDN's list](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Trailer)).
- Intermediaries often drop them, so "a server SHOULD NOT generate trailer fields that it believes are necessary for the user agent to receive". A request header `TE: trailers` says the client "is willing to accept trailer fields".

Who reads them: gRPC, which puts every call's final `grpc-status` in a trailer ([[grpc-and-http2-backends]]); HTTP libraries in Go, Node and others; curl. Browsers mostly do not: `fetch()` gives scripts no trailers, though MDN notes some browsers show a `Server-Timing` trailer in their developer tools.

## add_trailer

| Syntax | Default | Context |
| --- | --- | --- |
| `add_trailer name value [always];` | none | `http`, `server`, `location`, `if in location` |

[`add_trailer`](https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_trailer), since 1.13.2, "Adds the specified field to the end of a response provided that the response code equals 200, 201, 206, 301, 302, 303, 307, or 308. Parameter value can contain variables." It is `add_header`'s list without 204 and 304, which have no body to follow. `always` works the same way, and so does inheritance.

```console runnable
$ sudo tee /etc/nginx/conf.d/example.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name example.test;
>     default_type text/plain;
>
>     location / {
>         add_trailer X-Trailer-Demo done;
>         add_trailer X-Request-Time $request_time;
>         return 200 "hello\n";
>     }
>     location = /missing {
>         add_trailer X-Trailer-Demo done;
>         return 404;
>     }
>     location = /missing-always {
>         add_trailer X-Trailer-Demo done always;
>         return 404;
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -qx hello || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -i --raw http://example.test/ | tr -d '\r'
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 09:30:00 GMT
Content-Type: text/plain
Transfer-Encoding: chunked
Connection: keep-alive

6
hello

0
X-Trailer-Demo: done
X-Request-Time: 0.000

```
<!-- capture: no Content-Length, Transfer-Encoding chunked, the chunk 6, the zero chunk and the two trailers -->

`--raw` tells curl not to decode the transfer coding, so it prints the body as it came over the wire. Read it from the top:

- **No `Content-Length`, and `Transfer-Encoding: chunked`.** A `return` knows its length, and without trailers nginx would send `Content-Length: 6`. But a trailer needs chunked encoding, and the chunked filter's source says so plainly: when trailers are expected on an HTTP/1.1 response, it clears the content length and chunks the body.
- **`6`**, then **`hello`**: a chunk is its size in hexadecimal on a line, then that many bytes, then a line break. The empty line after `hello` is that line break, after the body's own newline.
- **`0`**: the zero-length last chunk, which ends the body.
- **`X-Trailer-Demo: done`** and **`X-Request-Time: 0.000`**: the trailers, in the order written, then an empty line ending the message. `$request_time` is worked out when the trailer is made, as the last of the body passes the filter, so it can hold a time a header could not; for a `return` it is close to zero.

Without `--raw`, curl decodes the chunks and passes the trailers to its header output, as libcurl does with "a trailer ... passed to the application using this callback as well", so `curl -D - -o /dev/null` prints them after the headers:

```console runnable
$ curl -sS -m 10 -D - -o /dev/null http://example.test/ | tr -d '\r' | grep -i -e '^transfer-encoding' -e '^x-'
Transfer-Encoding: chunked
X-Trailer-Demo: done
X-Request-Time: 0.000
```
<!-- capture: whether curl -D prints the trailers after the headers -->

## When there is no trailer

```console runnable
$ for p in / /missing /missing-always; do printf '%-16s %-20s ' "$p" "$(curl -sS -m 10 -o /dev/null -w '%{http_code} te=%header{transfer-encoding}' "http://example.test$p")"; curl -sS -m 10 --raw "http://example.test$p" | tr -d '\r' | grep -i '^x-trailer-demo' || echo '(no trailer)'; done
/                200 te=chunked       X-Trailer-Demo: done
/missing         404 te=              (no trailer)
/missing-always  404 te=chunked       X-Trailer-Demo: done
```
<!-- capture: the 404 without always is not chunked and has no trailer -->

The 404 without `always` is sent as nginx's usual error page, with a `Content-Length` and no trailer; with `always`, it is chunked and ends with one. The other cases:

```console runnable
$ curl -sS -m 10 --http1.0 -i --raw http://example.test/ | tr -d '\r'
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 09:30:01 GMT
Content-Type: text/plain
Content-Length: 6
Connection: close

hello
```
<!-- capture: Content-Length 6, Connection close, no trailer -->

- **HTTP/1.0** (`--http1.0`): no chunked encoding exists, so nginx keeps `Content-Length`, closes the connection after the body, and sends no trailer. Its status line still says `HTTP/1.1`, nginx's own version.
- **HEAD**: there is no body, so no chunks and no trailer.
- **`chunked_transfer_encoding off;`** ([core module](https://nginx.org/en/docs/http/ngx_http_core_module.html#chunked_transfer_encoding)), which "Allows disabling chunked transfer encoding in HTTP/1.1", for software that cannot read it: no chunks, no trailers on HTTP/1.1 either.
- **An empty value**: as with `add_header`, a trailer whose value works out empty is not sent.
- **A subrequest**: the filter acts on the main request only.

Over HTTP/2 and HTTP/3 the trailers travel as a final HEADERS frame and nothing is chunked ([[http2-and-http3]]). Since 1.31.0, nginx rejects HTTP/2 and HTTP/3 requests that carry a `TE` header "with any value other than 'trailers'", the one value those protocols allow.

## Inheritance and logging

`add_trailer` keeps its list per level exactly as `add_header` does: "These directives are inherited from the previous configuration level if and only if there are no add_trailer directives defined on the current level." [`add_trailer_inherit`](https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_trailer_inherit) (1.29.3) changes it with the same three words, and its own list and rule are separate from `add_header`'s:

| Syntax | Default | Context |
| --- | --- | --- |
| `add_trailer_inherit on \| off \| merge;` | `add_trailer_inherit on;` | `http`, `server`, `location`, `if in location` |

Everything the inheritance lesson showed holds for it: `merge` appends the parent's trailers after the level's own, `off` is inherited by the levels below, and the rule is one value per level.

What nginx sent at the end of a response is in [`$sent_trailer_NAME`](https://nginx.org/en/docs/http/ngx_http_core_module.html#var_sent_trailer_), "arbitrary field sent at the end of the response (1.13.2)", the name in lower case with dashes as underscores, ready for a `log_format` ([[logging]]):

```console runnable
$ sudo tee /etc/nginx/conf.d/example.conf > /dev/null <<'EOF'
> log_format trailers '$request_uri demo=$sent_trailer_x_trailer_demo';
>
> server {
>     listen 80;
>     server_name example.test;
>     default_type text/plain;
>     access_log /var/log/nginx/trailers.log trailers;
>
>     location / {
>         add_trailer X-Trailer-Demo done;
>         add_trailer X-Request-Time $request_time;
>         return 200 "hello\n";
>     }
>     location = /missing {
>         add_trailer X-Trailer-Demo done;
>         return 404;
>     }
>     location = /missing-always {
>         add_trailer X-Trailer-Demo done always;
>         return 404;
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until { curl -sS -m 10 -o /dev/null http://example.test/ 2>/dev/null; grep -q '^/ demo=' /var/log/nginx/trailers.log 2>/dev/null; } || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in / /missing /missing-always; do curl -sS -m 10 -o /dev/null "http://example.test$p"; done; tail -n 3 /var/log/nginx/trailers.log
/ demo=done
/missing demo=-
/missing-always demo=done
```
<!-- capture: the three log lines -->

The file is the same server with a `log_format` above it, at `http` level, and an `access_log` in it that writes this server's requests to their own file in that format. The wait loop asks for `/` until a line for it lands in the new log, the sign that the new workers are serving; then three requests, and the last three lines. A trailer that was not sent logs as `-`.

## Trailers from a back end

A back end's trailers are dropped by default. [`proxy_pass_trailers`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass_trailers), since 1.27.2, "Permits passing trailer fields from a proxied server to a client":

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_pass_trailers on \| off;` | `proxy_pass_trailers off;` | `http`, `server`, `location` |

"A trailer section should be explicitly enabled", the docs say, with an example that asks the back end for trailers: `proxy_set_header TE "trailers";`, and `proxy_set_header Connection "te";` because `TE` is a hop-by-hop header that must be named in `Connection`. "Trailer fields received from an upstream server are passed to a client as is, without interpretation." To have a back end that sends trailers, the lab uses nginx itself: a second server, on 127.0.0.1:8092, is the origin, and `www.example.test` proxies to it:

```console runnable
$ sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
> server {
>     listen 127.0.0.1:8092;
>     default_type text/plain;
>
>     location / {
>         add_trailer X-Checksum sha256-lab;
>         return 200 "from the origin\n";
>     }
> }
>
> server {
>     listen 80;
>     server_name www.example.test;
>
>     location / {
>         proxy_pass http://127.0.0.1:8092;
>     }
>     location /pass/ {
>         proxy_set_header Connection "te";
>         proxy_set_header TE "trailers";
>         proxy_pass_trailers on;
>         proxy_pass http://127.0.0.1:8092/;
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://www.example.test/pass/ 2>/dev/null | grep -q origin || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in / /pass/; do echo "== $p"; curl -sS -m 10 --raw "http://www.example.test$p" | tr -d '\r'; done
== /
10
from the origin

0

== /pass/
10
from the origin

0
X-Checksum: sha256-lab

```
<!-- capture: both chunked, the chunk size 10 (16 bytes in hex), the trailer on /pass/ only -->

- **The origin server** listens on 127.0.0.1:8092 only and, having the address to itself, needs no `server_name`. It answers with a trailer, so its response to nginx is chunked.
- **`/`** proxies with the default `proxy_pass_trailers off`: the client gets the body, still chunked because nginx does not know its length, and no trailer.
- **`/pass/`** passes it. The trailers go through nginx's `proxy_hide_header` list too, so a hidden name is dropped as a trailer as well, and a trailer that arrived is in `$upstream_trailer_NAME` ([upstream module](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#var_upstream_trailer_)) for logging, whether passed or not.

gRPC over `grpc_pass` handles its own trailers without this directive; they are the protocol ([[grpc-and-http2-backends]]).

```console runnable
$ sudo rm /etc/nginx/conf.d/example.conf /etc/nginx/conf.d/www.conf; sudo nginx -s reload
```

```mistakes
- **Expecting a trailer on a 404 or 500.** Like `add_header`, `add_trailer` needs `always` for them; 204 and 304 never get one.
- **Testing with an HTTP/1.0 client or a HEAD request.** Neither can carry a trailer.
- **Putting a value the client needs before the body in a trailer.** `Content-Type`, `Cache-Control` and the framing fields cannot be trailers, and intermediaries may drop any trailer.
- **Expecting a back end's trailers to pass.** `proxy_pass_trailers` is off by default.
- **Reading trailers in browser JavaScript.** `fetch()` does not expose them.
```

## Practice

```quiz
id: tr-chunked
question: "A `return 200 \"hello\\n\"` gets an `add_trailer`. What changes in the HTTP/1.1 response?"
options:
  - "Nothing in the headers; the trailer follows the Content-Length body"
  - text: "Content-Length goes and the body is sent chunked, so the trailer can follow the last chunk"
    correct: true
  - "nginx switches to HTTP/2"
  - "The trailer is moved into the headers"
explain: "Only chunked encoding can carry a trailer in HTTP/1.1."
```

```quiz
id: tr-codes
question: "Which response can carry an `add_trailer` field without `always`?"
options:
  - "204 No Content"
  - "304 Not Modified"
  - text: "206 Partial Content"
    correct: true
  - "404 Not Found"
explain: "The list is 200, 201, 206, 301, 302, 303, 307 and 308; 204 and 304 have no body."
```

```quiz
id: tr-http10
question: "An HTTP/1.0 client asks for a location with `add_trailer X-A 1;`. What does it get?"
options:
  - "A chunked body with the trailer"
  - text: "A Content-Length body and no trailer"
    correct: true
  - "An error"
  - "The trailer as a header"
explain: "HTTP/1.0 has no chunked encoding, so no trailer section."
```

```quiz
id: tr-pass
question: "A back end sends trailers and the location has no proxy_pass_trailers line. What reaches the client?"
options:
  - "The trailers, as sent"
  - text: "The body without the trailers"
    correct: true
  - "The trailers moved into the headers"
  - "An error, because nginx cannot read trailers"
explain: "proxy_pass_trailers (1.27.2) is off by default."
```

```task
id: tr-request-id
title: A trailer on every response
goal: |
  Write `/etc/nginx/conf.d/example.conf`: a server for `example.test` with `default_type text/plain`, where `/` answers 200 with `hello` and `/missing` answers 404. Every response of the server, the 404 included, ends with the trailer `X-Request-Id` carrying the request's ID, `$request_id`. Reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/example.conf /etc/nginx/conf.d/www.conf
  sudo nginx -s reload
hints:
  - "One `add_trailer` at server level, with `always`."
  - "`curl -sS --raw http://example.test/` shows the trailer after the `0` chunk."
checks:
  - name: / ends with X-Request-Id
    run: |
      curl -sS -m 10 --raw http://example.test/ 2>&1 | tr -d '\r' | grep -i '^x-request-id:' | tr 'A-Z' 'a-z'
    match: 'x-request-id: [0-9a-f]{32}'
    within: 30
  - name: the 404 ends with X-Request-Id
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/missing 2>&1; curl -sS -m 10 --raw http://example.test/missing 2>&1 | tr -d '\r' | grep -i '^x-request-id:' | tr 'A-Z' 'a-z'
    match: '404\nx-request-id: [0-9a-f]{32}'
  - name: / is chunked and still says hello
    run: |
      curl -sS -m 10 -o /dev/null -w '%header{transfer-encoding}\n' http://example.test/ 2>&1; curl -sS -m 10 http://example.test/ 2>&1 | head -n 1
    expect: |
      chunked
      hello
solution: |
  sudo tee /etc/nginx/conf.d/example.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name example.test;
      default_type text/plain;
      add_trailer X-Request-Id $request_id always;

      location / {
          return 200 "hello\n";
      }
      location = /missing {
          return 404;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: tr-merge
title: Keep the server's trailer
goal: |
  The setup writes `/etc/nginx/conf.d/admin.conf`: a server for `admin.example.test` with the trailer `X-Origin: lab`, and an `/api/` location with its own trailer `X-Api: v1`, which therefore loses `X-Origin`. Make `/api/` end with both trailers, without writing the `X-Origin` line a second time, and keep `/` ending with `X-Origin`. Reload.
setup: |
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      default_type text/plain;
      add_trailer X-Origin lab;

      location / {
          return 200 "admin\n";
      }
      location /api/ {
          add_trailer X-Api v1;
          return 200 "api\n";
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "The trailer list has its own inherit switch, since 1.29.3."
checks:
  - name: /api/ ends with both trailers
    run: |
      curl -sS -m 10 --raw http://admin.example.test/api/ 2>&1 | tr -d '\r' | grep -i -e '^x-api:' -e '^x-origin:' | tr 'A-Z' 'a-z' | LC_ALL=C sort
    expect: |
      x-api: v1
      x-origin: lab
    within: 30
  - name: / ends with X-Origin
    run: |
      curl -sS -m 10 --raw http://admin.example.test/ 2>&1 | tr -d '\r' | grep -i -e '^x-api:' -e '^x-origin:' | tr 'A-Z' 'a-z'
    expect: "x-origin: lab"
  - name: X-Origin is written once in the file
    run: grep -c -i 'x-origin' /etc/nginx/conf.d/admin.conf 2>&1
    expect: "1"
solution: |
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      default_type text/plain;
      add_trailer X-Origin lab;

      location / {
          return 200 "admin\n";
      }
      location /api/ {
          add_trailer_inherit merge;
          add_trailer X-Api v1;
          return 200 "api\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: tr-pass-on
title: Pass the origin's checksum
goal: |
  The setup writes `/etc/nginx/conf.d/origin.conf`: an origin server on 127.0.0.1:8092 whose answers end with the trailer `X-Checksum: sha256-lab`, and a server for `static.example.test` that proxies everything to it. Clients of `static.example.test` get the body but not the trailer. Change the `static.example.test` server so they get it, asking the origin for trailers the way the nginx docs show. Reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/www.conf
  sudo tee /etc/nginx/conf.d/origin.conf > /dev/null <<'EOF'
  server {
      listen 127.0.0.1:8092;
      default_type text/plain;

      location / {
          add_trailer X-Checksum sha256-lab;
          return 200 "from the origin\n";
      }
  }

  server {
      listen 80;
      server_name static.example.test;

      location / {
          proxy_pass http://127.0.0.1:8092;
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "`proxy_pass_trailers on;` in the location."
  - "The docs add `proxy_set_header TE \"trailers\";` and `proxy_set_header Connection \"te\";`."
checks:
  - name: the client gets the trailer
    run: |
      curl -sS -m 10 --raw http://static.example.test/report 2>&1 | tr -d '\r' | grep -i '^x-checksum:' | tr 'A-Z' 'a-z'
    expect: "x-checksum: sha256-lab"
    within: 30
  - name: the body is the origin's
    run: curl -sS -m 10 http://static.example.test/report 2>&1 | head -n 1
    expect: from the origin
solution: |
  sudo tee /etc/nginx/conf.d/origin.conf > /dev/null <<'EOF'
  server {
      listen 127.0.0.1:8092;
      default_type text/plain;

      location / {
          add_trailer X-Checksum sha256-lab;
          return 200 "from the origin\n";
      }
  }

  server {
      listen 80;
      server_name static.example.test;

      location / {
          proxy_set_header Connection "te";
          proxy_set_header TE "trailers";
          proxy_pass_trailers on;
          proxy_pass http://127.0.0.1:8092;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

## How others do it

Every server and proxy adds and removes response headers; they differ in whether an added header replaces an existing one, whether the proxy's own error responses get it, whether CORS is a feature or a recipe, and what they say about themselves.

| | Set or add a header | Remove a back end's | CORS | Its own Server header |
| --- | --- | --- | --- | --- |
| **nginx** | `add_header` adds a line, with `always` for errors; only `ETag` and `Last-Modified` are replaced | `proxy_hide_header` | a recipe: maps, `add_header ... always`, `return 204` | `server_tokens off` leaves `nginx`; the string form is NGINX Plus |
| **Apache httpd** | `Header set` replaces; `add`, `append`, `merge`, `edit`, `setifempty`; `Header always` for errors, a separate table | `Header unset` (and `always unset` for CGI and FastCGI headers) | a recipe: `Header always set` with `expr=` or environment variables | `ServerTokens Prod` leaves `Apache` |
| **HAProxy** | `http-response set-header` replaces; `add-header`, `replace-header`, `replace-value`; `http-after-response` for HAProxy's own responses too | `http-response del-header` | a recipe without Lua: `http-request return` for preflights, `http-after-response set-header` | set or deleted with `set-header` and `del-header` |
| **Caddy** | `header` sets (replaces); `+` adds, `?` sets a default, `>` defers until after the proxy | `header -Field` | a recipe: matchers on `Origin`, `header`, `respond` | `Server: Caddy`; `header -Server` removes it |
| **Traefik** | the Headers middleware's `customResponseHeaders` | an empty value in `customResponseHeaders` | built in: `accessControl*` options, preflights answered by the middleware | `customResponseHeaders` sets it, or clears it with an empty value |
| **Envoy** | `response_headers_to_add` with an `append_action`, adding up across levels | `response_headers_to_remove` | built in: the CORS filter, a `CorsPolicy` per route | `server_name`, default `envoy`, and `server_header_transformation` |

**Apache httpd.** [mod_headers](https://httpd.apache.org/docs/2.4/mod/mod_headers.html)' `Header [condition] add|append|echo|edit|edit*|merge|set|setifempty|unset|note header [value]` does what nginx's `add_header` cannot: `set` "replacing any previous header with this name", `merge` appends a value "unless the value to be appended already appears", and `edit` rewrites an existing value with a regular expression, such as adding `; Secure` to a back end's `Set-Cookie`. Its `add` is nginx's behaviour, with the same warning: it "can result in two (or more) headers having the same name. This can lead to unforeseen consequences". The condition is Apache's version of `always`, but stranger: `onsuccess` and `always` are two separate internal tables, "always is not a superset of onsuccess", and headers from CGI scripts and `mod_proxy_fcgi` live in the `always` table, so removing one can take `Header onsuccess unset X-Foo` and `Header always set X-Foo "baz"` together. Order matters, since directives run in configuration order, and `.htaccess` files may set headers too. [`ServerTokens`](https://httpd.apache.org/docs/2.4/mod/core.html#servertokens) `Prod` shortens the `Server` header to `Apache`; like nginx, Apache cannot drop it from configuration alone. There is no CORS module: allow-lists are built from `Header always set` with an `expr=` condition or environment variables, and preflights answered by the application or mod_rewrite.

**HAProxy.** Response headers are actions, per the [3.2 manual](https://docs.haproxy.org/3.2/configuration.html): `http-response set-header` "does the same as the 'add-header' action except that the header is first removed if it existed", and the manual names its use "to force certain response headers such as 'Server' to hide external information". `http-response` rules apply to the server's responses only; `http-after-response` rules "are applied on all responses, the server ones but also to all responses generated by HAProxy", which is where HSTS and CORS go if HAProxy's own 503s must carry them. CORS needs no Lua: `http-request set-var(txn.origin) req.hdr(origin) if { req.hdr(origin) -m str http://example.test http://www.example.test }`, then `http-request return status 204 hdr Access-Control-Allow-Methods "GET, POST, PUT, DELETE" ... if METH_OPTIONS { var(txn.origin) -m found }` for the preflight, and `http-after-response set-header Access-Control-Allow-Origin %[var(txn.origin)] if { var(txn.origin) -m found }` for every response, the returned 204 included. Trailers pass by default, the opposite of nginx; `option http-drop-response-trailers` drops them.

**Caddy.** The [`header`](https://caddyserver.com/docs/caddyfile/directives/header) directive sets by default: "With no prefix, the field is set (overwritten)." `+` adds "instead of overwriting (setting) the field if it already exists", `-` deletes and may use `*` wildcards, `?` sets a default ("The field is only written if it doesn't yet exist"), and `>` defers the change "until the response is being sent to the client", which a change to a proxied header needs, so that it runs "*after* the proxy writes its headers"; deletes and defaults are deferred automatically. Caddy names itself `Server: Caddy` (the constant `ServerHeader = "Caddy"` in its source), and `header -Server` removes it, a one-liner nginx lacks. There is no CORS directive: a named matcher on `Origin`, a `header` block setting the fields from `{header.Origin}`, and `respond` with 204 for `OPTIONS`.

**Traefik.** The [Headers middleware](https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/headers/) holds everything this module did as options: `customResponseHeaders` (where an empty string "Removes" a header), the security headers as `stsSeconds`, `stsIncludeSubdomains`, `stsPreload`, `frameDeny`, `customFrameOptionsValue`, `contentTypeNosniff`, `contentSecurityPolicy`, `contentSecurityPolicyReportOnly`, `referrerPolicy` and `permissionsPolicy`, and CORS as `accessControlAllowOriginList`, `accessControlAllowOriginListRegex`, `accessControlAllowCredentials`, `accessControlAllowMethods`, `accessControlAllowHeaders`, `accessControlExposeHeaders`, `accessControlMaxAge` and `addVaryHeader`. The middleware answers preflights itself, "the middleware does not pass preflight requests to any service", and overwrites a back end's `Access-Control-Allow-Origin`. The whole of this lesson's CORS server is a few lines of YAML:

```yaml
http:
  middlewares:
    api-cors:
      headers:
        accessControlAllowOriginList:
          - http://example.test
          - http://www.example.test
        accessControlAllowCredentials: true
        accessControlAllowMethods: [GET, POST, PUT, DELETE]
        accessControlAllowHeaders: [Content-Type, Authorization]
        accessControlMaxAge: 600
        addVaryHeader: true
```

**Envoy.** Headers are added "at the weighted cluster, route, virtual host, and/or global route configuration level", appended "in the following order: weighted cluster level headers, route level headers, virtual host level headers and finally global level headers" ([header manipulation](https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/configuration/http/http_conn_man/headers.rst)): levels add up instead of replacing, unlike nginx's lists. Each `response_headers_to_add` entry has an [`append_action`](https://raw.githubusercontent.com/envoyproxy/envoy/main/api/envoy/config/core/v3/base.proto): `APPEND_IF_EXISTS_OR_ADD`, `ADD_IF_ABSENT`, `OVERWRITE_IF_EXISTS_OR_ADD` or `OVERWRITE_IF_EXISTS`, the choice nginx does not offer; `response_headers_to_remove` removes. The [CORS filter](https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/configuration/http/http_filters/cors_filter.rst) takes a `CorsPolicy` (`allow_origin_string_match`, `allow_methods`, `allow_headers`, `expose_headers`, `max_age`, `allow_credentials`) per route or virtual host, and "Any legal OPTIONS requests will be responded directly by the filter". The connection manager writes [`server_name`](https://raw.githubusercontent.com/envoyproxy/envoy/main/api/envoy/extensions/filters/network/http_connection_manager/v3/http_connection_manager.proto), "If not set, the default is `envoy`", and `server_header_transformation` chooses `OVERWRITE`, `APPEND_IF_ABSENT` or `PASS_THROUGH` for a back end's.

**CDNs.** In front of any of them, the edge can own these headers for every origin. A CloudFront [response headers policy](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/understanding-response-headers-policies.html) sets the CORS headers, the security headers (HSTS, CSP, `X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy`), custom headers and headers to remove, each with an "Origin override" that decides whether the policy's value or the origin's wins: the one-owner question as a checkbox. Removing `Server` there replaces it: "the header's value is `CloudFront`". Cloudflare's [Response Header Transform Rules](https://developers.cloudflare.com/rules/transform/response-header-modification/) set, add and remove headers, but not `server` or anything starting `cf-`.

When you would pick each for this job:

- **nginx**, when header values depend on the response, its type, status or the back end's headers, through maps and variables, in the same configuration that serves and proxies, and one owner per header is kept by hiding before adding.
- **Apache httpd**, when an existing header must be edited or merged in place, or site owners must set headers from `.htaccess`.
- **HAProxy**, when every response, the balancer's own errors included, must carry the headers, and CORS belongs in the load balancer.
- **Caddy**, when a small site wants sane headers in a few lines and the `Server` header gone.
- **Traefik**, when CORS and security headers should be declared once as a middleware and attached to routes from labels or Kubernetes objects, with preflights handled for you.
- **Envoy**, when header policy spans many routes from a control plane, with explicit append or overwrite per header and a CORS filter.
- **A CDN**, when the same security headers and CORS rules should apply to every origin behind the edge.

```quiz
id: tr-others-preflight
question: "Which of these answers a CORS preflight itself, without a rule you write for OPTIONS?"
options:
  - "nginx's add_header"
  - "Apache httpd's mod_headers"
  - text: "Traefik's Headers middleware with accessControl options"
    correct: true
  - "Caddy's header directive"
explain: "Traefik's middleware and Envoy's CORS filter answer preflights; nginx, Apache and Caddy need an OPTIONS rule."
```

```quiz
id: tr-others-replace
question: "In which of these does the plain form of the directive replace an existing header of the same name?"
options:
  - "nginx's add_header"
  - text: "Caddy's header without a prefix, and HAProxy's set-header"
    correct: true
  - "Apache httpd's Header add"
  - "Envoy's response_headers_to_add with APPEND_IF_EXISTS_OR_ADD"
explain: "nginx adds a line (except ETag and Last-Modified); Apache's add and Envoy's append action add too."
```
