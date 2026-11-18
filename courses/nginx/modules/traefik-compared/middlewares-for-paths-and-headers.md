---
id: middlewares-for-paths-and-headers
title: "Middlewares for paths, redirects and headers"
summary: "Everything nginx does with directives inside a location, Traefik does with middlewares: named pieces in the routing configuration that a router lists in order. Strip, add and rewrite path prefixes and compare them with proxy_pass with a URI and rewrite, send redirects with RedirectScheme and RedirectRegex and read which of 301, 302, 307 and 308 each method gets, set security, custom and CORS headers with the Headers middleware and see them on error answers where nginx's add_header needs always, compress with Compress, and watch the order of a chain change the result where nginx runs its directives in fixed phases."
minutes: 35
objectives:
  - "Declare middlewares, attach them to routers in order, group them with Chain, and know that 3.7 also attaches them to services"
  - "Rewrite paths with StripPrefix, AddPrefix and ReplacePathRegex, and do the same with proxy_pass and rewrite"
  - "Redirect with RedirectScheme, RedirectRegex and an entry point's redirections, and predict 301, 302, 307 or 308"
  - "Set security, custom and CORS headers with the Headers middleware, and compare them with add_header and add_header always"
  - "Compress answers with Compress, and say what nginx needs for gzip, Brotli and zstd"
  - "Explain why a Traefik chain runs in the written order and nginx's directives run in phases"
sources:
  - title: "Traefik: middlewares overview"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/overview/
  - title: "Traefik: StripPrefix"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/stripprefix/
  - title: "Traefik: AddPrefix"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/addprefix/
  - title: "Traefik: ReplacePathRegex"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/replacepathregex/
  - title: "Traefik: RedirectScheme"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/redirectscheme/
  - title: "Traefik: RedirectRegex"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/redirectregex/
  - title: "Traefik: Headers"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/headers/
  - title: "Traefik: Compress"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/compress/
  - title: "Traefik: entry points (redirections)"
    url: https://doc.traefik.io/traefik/reference/install-configuration/entrypoints/
  - title: "nginx: ngx_http_proxy_module"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
  - title: "nginx: ngx_http_headers_module"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html
  - title: "nginx: ngx_http_gzip_module"
    url: https://nginx.org/en/docs/http/ngx_http_gzip_module.html
---

## Traefik and two back ends

The first lesson's install configuration, an empty routing folder, Traefik started, and two back ends:

```sh runnable
@include shared/traefik-on-8480.sh
nlab backends 2
```

## Where middlewares sit

A middleware is declared once under `http.middlewares`, with a name and exactly one type, and used by name:

```yaml
http:
  middlewares:
    strip-api:          # the name routers use
      stripPrefix:      # the type
        prefixes: [/api]
  routers:
    api:
      middlewares: [strip-api, secure]
```

The [overview](https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/overview/) puts it as "Attached to routers or services, pieces of middleware are a means of tweaking the requests", and the answers on their way back. A router's list runs from first to last and then reaches the service. Since 3.7 a service can carry its own `middlewares` list beside `loadBalancer`, "Applied to all requests handled by the service, regardless of which router forwards the request", and "router middlewares execute first, followed by service middlewares". A `chain` middleware names a list so several routers can reuse it, and a middleware from another provider is named with its provider, `secure@file` in a Docker label, for example.

The built-in list is about twenty-five: path rewriting (AddPrefix, StripPrefix, StripPrefixRegex, ReplacePath, ReplacePathRegex), redirects (RedirectScheme, RedirectRegex), Headers, ContentType, Compress, Buffering, Errors (custom error pages), authentication (BasicAuth, DigestAuth, ForwardAuth, PassTLSClientCert), limits (RateLimit, InFlightReq, IPAllowList), Retry, CircuitBreaker, GrpcWeb, EncodedCharacters, and Chain. JWT, OIDC, LDAP, a WAF and a distributed rate limit are sold with Traefik Hub. This lesson takes the ones that shape paths and responses; the next takes access and limits.

In nginx the same jobs are directives inside a `location`: `proxy_pass` with a URI, `rewrite`, `return`, `add_header`, `gzip`. There is no list to order: each directive belongs to a phase, and the phase decides when it runs. The end of the lesson comes back to that.

## Rewriting the path

### StripPrefix

```sh runnable
cat > ~/lab/traefik/dynamic/api.yml <<'EOF'
http:
  routers:
    api:
      entryPoints: [web]
      rule: "Host(`api.example.test`) && PathPrefix(`/api/`)"
      middlewares: [strip-api]
      service: pair
  middlewares:
    strip-api:
      stripPrefix:
        prefixes: [/api]
  services:
    pair:
      loadBalancer:
        servers:
          - url: "http://127.0.0.1:8081"
          - url: "http://127.0.0.1:8082"
EOF
```

- **`stripPrefix.prefixes: [/api]`**: remove the first of these prefixes the path starts with. The back end gets the rest, and a header **`X-Forwarded-Prefix`** with what was removed, so an application that builds links can put it back. A path that would end up empty becomes `/`.

```console runnable
$ i=0; until curl -sS -m 10 http://api.example.test:8480/api/users 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ curl -sS -m 10 'http://api.example.test:8480/api/users?page=2' | jq -c '{path, query, prefix: .headers["X-Forwarded-Prefix"]}'
{"path":"/users","query":"page=2","prefix":"/api"}
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://api.example.test:8480/apiary
404
```
<!-- capture: the back end sees /users with the query and X-Forwarded-Prefix /api; /apiary is not routed (404) -->

`/apiary` gets 404 because the rule asks for `/api/`. The prefix in `stripPrefix` is a plain string match, like the rule's, so with ``PathPrefix(`/api`)`` in the rule the same middleware would turn `/apiary` into `/ary` and send it on. Keep the slash in the rule.

nginx does this with a URI part on `proxy_pass`: "the part of a normalized request URI matching the location is replaced by a URI specified in the directive". The same `api` host on nginx, with a second location for the next section:

```sh runnable
sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
upstream pair {
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}
server {
    listen 80;
    server_name api.example.test;

    location /api/ {
        proxy_pass http://pair/;
    }
    location /users/ {
        rewrite ^/users/([0-9]+)$ /v2/user/$1 break;
        proxy_pass http://pair;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

- **`location /api/ { proxy_pass http://pair/; }`**: the matched `/api/` is replaced by `/`.
- **`rewrite ^/users/([0-9]+)$ /v2/user/$1 break;`**: a regular expression on the path; `break` stops rewriting and keeps the request in this location, and `proxy_pass` without a URI then sends the rewritten path ([[rewrites-and-redirects]]).

```console runnable
$ i=0; until curl -sS -m 10 http://api.example.test/api/users 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ curl -sS -m 10 'http://api.example.test/api/users?page=2' | jq -c '{path, query, prefix: .headers["X-Forwarded-Prefix"]}'
{"path":"/users","query":"page=2","prefix":null}
$ curl -sS -m 10 -o /dev/null -D - http://api.example.test/api | tr -d '\r' | grep -E '^(HTTP|Location)'
HTTP/1.1 301 Moved Permanently
Location: http://api.example.test/api/
```
<!-- capture: nginx strips the prefix too but adds no X-Forwarded-Prefix; /api without the slash gets a 301 to /api/ -->

Same path, no prefix header; nginx sends one only if you add `proxy_set_header X-Forwarded-Prefix /api;`. And `/api` without the slash: when a location's prefix ends in `/` and it proxies, nginx answers a request for the name without the slash with a 301 that adds it. Traefik's rule simply does not match `/api`, and the client gets 404; a second rule, ``Path(`/api`)``, or a redirect would cover it.

### AddPrefix and ReplacePathRegex

```sh runnable
cat > ~/lab/traefik/dynamic/paths.yml <<'EOF'
http:
  routers:
    users:
      entryPoints: [web]
      rule: "Host(`api.example.test`) && PathPrefix(`/users/`)"
      middlewares: [users-v2]
      service: pair
    legacy:
      entryPoints: [web]
      rule: "Host(`api.example.test`) && PathPrefix(`/legacy/`)"
      middlewares: [add-v1]
      service: pair
  middlewares:
    users-v2:
      replacePathRegex:
        regex: '^/users/([0-9]+)$'
        replacement: '/v2/user/${1}'
    add-v1:
      addPrefix:
        prefix: /v1
EOF
```

- **`replacePathRegex.regex`** and **`replacement`**: a Go regular expression on the path and its replacement, `${1}` for the first group. Single quotes keep YAML away from the backslashes and `$`; `${1}` rather than `$1` because Go would read `$1x` as a group named `1x`. A path that does not match is left alone. The original path travels in **`X-Replaced-Path`**.
- **`addPrefix.prefix: /v1`**: put `/v1` in front of the path.

```console runnable
$ i=0; until curl -sS -m 10 http://api.example.test:8480/legacy/x 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for p in /users/42 /users/abc /legacy/report; do curl -sS -m 10 "http://api.example.test:8480$p" | jq -r --arg p "$p" '"\($p) -> \(.path)  X-Replaced-Path: \(.headers["X-Replaced-Path"])"'; done
/users/42 -> /v2/user/42  X-Replaced-Path: /users/42
/users/abc -> /users/abc  X-Replaced-Path: null
/legacy/report -> /v1/legacy/report  X-Replaced-Path: null
$ curl -sS -m 10 http://api.example.test/users/42 | jq -r .path
/v2/user/42
```
<!-- capture: 42 is rewritten with X-Replaced-Path, abc is not, legacy gets /v1 in front; nginx's rewrite gives the same /v2/user/42 -->

`jq --arg p "$p"` passes the shell's `$p` into the filter as `$p`, and `\(...)` inside a jq string inserts a value. nginx's `rewrite` gave the same `/v2/user/42`. AddPrefix on nginx is a URI on `proxy_pass` (`location /legacy/ { proxy_pass http://pair/v1/legacy/; }`) or `rewrite ^ /v1$uri break;`.

### Order in a list

Put two path middlewares on one router and the order decides the result. Add `add-v1` after `strip-api`:

```console runnable
$ sed -i 's/middlewares: \[strip-api\]/middlewares: [strip-api, add-v1]/' ~/lab/traefik/dynamic/api.yml
$ i=0; until [ "$(curl -sS -m 10 http://api.example.test:8480/api/users | jq -r .path)" = /v1/users ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ curl -sS -m 10 http://api.example.test:8480/api/users | jq -r .path
/v1/users
$ sed -i 's/\[strip-api, add-v1\]/[add-v1, strip-api]/' ~/lab/traefik/dynamic/api.yml
$ i=0; until [ "$(curl -sS -m 10 http://api.example.test:8480/api/users | jq -r .path)" = /v1/api/users ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ curl -sS -m 10 http://api.example.test:8480/api/users | jq -r .path
/v1/api/users
```
<!-- capture: strip then add gives /v1/users; add then strip gives /v1/api/users -->

`add-v1` from `paths.yml` works here because all files of the provider are one configuration. Strip then add: `/api/users`, `/users`, `/v1/users`. Add then strip: `/v1/api/users`, which no longer starts with `/api`, so nothing is stripped. Each middleware sees what the one before it made.

## Redirects

```sh runnable
cat > ~/lab/traefik/dynamic/redirects.yml <<'EOF'
http:
  routers:
    shop:
      entryPoints: [web]
      rule: "Host(`shop.example.test`)"
      middlewares: [to-https]
      service: pair
    www:
      entryPoints: [web]
      rule: "Host(`www.example.test`)"
      middlewares: [to-apex]
      service: pair
  middlewares:
    to-https:
      redirectScheme:
        scheme: https
        port: "8443"
        permanent: true
    to-apex:
      redirectRegex:
        regex: '^http://www\.example\.test(:[0-9]+)?/(.*)'
        replacement: 'http://example.test${1}/${2}'
        permanent: true
EOF
```

- **`redirectScheme.scheme: https`**: send the client to the same URL with this scheme. A request that already has it passes on to the service, so the middleware cannot loop.
- **`port: "8443"`**: the port to put in the new URL, a string. Without it the port is dropped, which is right when HTTPS is on 443; the lab's is on 8443.
- **`permanent: true`**: 301 for GET and 308 for any other method. With `false`, the default, 302 and 307. 307 and 308 tell the client to repeat the same method with the same body.
- **`redirectRegex.regex`**: matched against the **whole** URL, scheme, host and port included, `http://www.example.test:8480/...`. `(:[0-9]+)?` keeps an optional port, `(.*)` the rest of the path and the query.
- **`replacement`**: the new URL, with `${1}` and `${2}` for the groups.

The router still names a service: a router without one is an error, and a redirect never reaches it.

```console runnable
$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test:8480/ 2>/dev/null | grep -q 301 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for m in GET POST; do curl -sS -m 10 -X $m -o /dev/null -w "$m %{http_code} %{redirect_url}\n" 'http://shop.example.test:8480/cart?id=7'; done
GET 301 https://shop.example.test:8443/cart?id=7
POST 308 https://shop.example.test:8443/cart?id=7
$ curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' 'http://www.example.test:8480/blog/post?id=7'
301 http://example.test:8480/blog/post?id=7
```
<!-- capture: GET gets 301 and POST 308 to the 8443 URL with the query; www goes to example.test with the port, path and query kept -->

`-w` prints after the transfer: `%{http_code}` the status, `%{redirect_url}` the `Location` curl would follow (it does not follow without `-L`). nginx writes these as `return 301 https://$host:8443$request_uri;` and `return 301 http://example.test$request_uri;` in their own `server` blocks. Its `return 301` answers 301 to every method: a POST that must stay a POST needs `return 308` ([[rewrites-and-redirects]]).

For a whole entry point there is a shorter form in the **install** configuration, so it needs a restart, not a file change:

```yaml
entryPoints:
  web:
    address: ":8480"
    http:
      redirections:
        entryPoint:
          to: websecure
          scheme: https
```

- **`http.redirections.entryPoint.to: websecure`**: every request on `web` is sent to the `websecure` entry point; the new URL takes that entry point's port, dropped when it is 443.
- **`scheme: https`** is the default; **`permanent`** defaults to true, so GET gets 301; Traefik adds this as a router of its own with `priority` 9223372036854775806 (`MaxInt - 1`), above every user router, so no rule on `web` answers first.

It is nginx's `server { listen 80 default_server; return 301 https://$host$request_uri; }`. The last lesson of this module uses it.

## Headers

```sh runnable
cat > ~/lab/traefik/dynamic/headers.yml <<'EOF'
http:
  routers:
    static:
      entryPoints: [web]
      rule: "Host(`static.example.test`)"
      middlewares: [secure, tidy, cors]
      service: pair
  middlewares:
    secure:
      headers:
        frameDeny: true
        contentTypeNosniff: true
        referrerPolicy: strict-origin-when-cross-origin
        stsSeconds: 31536000
    tidy:
      headers:
        customRequestHeaders:
          X-Env: lab
        customResponseHeaders:
          Server: ""
          X-Served-By: traefik
    cors:
      headers:
        accessControlAllowOriginList:
          - https://shop.example.test
        accessControlAllowMethods: [GET, PUT]
        accessControlAllowHeaders: [Content-Type]
        accessControlMaxAge: 600
        addVaryHeader: true
EOF
```

The `headers` type does three jobs, split here into three middlewares so each is easy to read:

- **Security headers.** `frameDeny: true` sends `X-Frame-Options: DENY` (`customFrameOptionsValue` sets another value); `contentTypeNosniff: true` sends `X-Content-Type-Options: nosniff`; `referrerPolicy` sends `Referrer-Policy`; `stsSeconds` sends `Strict-Transport-Security: max-age=N`, with `stsIncludeSubdomains` and `stsPreload` adding their words. Also `contentSecurityPolicy`, `permissionsPolicy` and `browserXssFilter` (`X-XSS-Protection: 1; mode=block`, which today's browsers ignore).
- **Custom headers.** `customRequestHeaders` set headers on the request to the back end, `customResponseHeaders` on the answer to the client. An empty value removes a header: `Server: ""` drops the back end's `Server`.
- **CORS.** `accessControlAllowOriginList` is the list of allowed origins (`*` for any); the rest set `Access-Control-Allow-Methods`, `-Headers`, `-Max-Age` and, with `accessControlAllowCredentials`, `-Allow-Credentials`. `addVaryHeader` adds `Vary: Origin`, so a cache keeps one answer per origin.

```console runnable
$ i=0; until curl -sS -m 10 http://static.example.test:8480/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ curl -sS -m 10 -o /dev/null -D - http://static.example.test:8480/status/404 | tr -d '\r' | grep -i -E '^(HTTP|server|strict|referrer|x-)'
HTTP/1.1 404 Not Found
Referrer-Policy: strict-origin-when-cross-origin
X-App: app1
X-Content-Type-Options: nosniff
X-Frame-Options: DENY
X-Served-By: traefik
$ curl -sS -m 10 http://static.example.test:8480/ | jq -r '.headers["X-Env"]'
lab
```
<!-- capture: the back end's 404 carries the security and custom headers, no Server and no Strict-Transport-Security; the back end received X-Env: lab -->

Read what is there and what is not:

- The back end's own **404 got every header**. The Headers middleware sets its response headers on whatever answer passes through it, whatever the status.
- **No `Server`**: labapp sends `Server: labapp`, and Traefik, which adds no `Server` of its own, passed it on until `Server: ""` removed it.
- **No `Strict-Transport-Security`**: Traefik adds it only to HTTPS answers, because browsers ignore it over plain HTTP. `forceSTSHeader: true` sends it anyway, for a Traefik behind another TLS proxy that talks plain HTTP to it.

The same on nginx, one header with `always` and one without:

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;

    add_header X-Frame-Options DENY;
    add_header X-Content-Type-Options nosniff always;

    location / {
        proxy_pass http://pair;
        proxy_set_header X-Env lab;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

```console runnable
$ i=0; until curl -sS -m 10 http://static.example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for p in / /status/404; do echo "== $p"; curl -sS -m 10 -o /dev/null -D - "http://static.example.test$p" | tr -d '\r' | grep -i -E '^(HTTP|server|x-frame|x-content)'; done
== /
HTTP/1.1 200 OK
Server: nginx/1.31.8
X-Frame-Options: DENY
X-Content-Type-Options: nosniff
== /status/404
HTTP/1.1 404 Not Found
Server: nginx/1.31.8
X-Content-Type-Options: nosniff
```
<!-- capture: X-Frame-Options is on the 200 but missing from the 404; the always header is on both; Server is nginx's own -->

`add_header` adds its field only when the response code is 200, 201, 204, 206, 301, 302, 303, 304, 307 or 308, so the 404 lost `X-Frame-Options`; `always` (since 1.7.5) adds it "regardless of the response code". nginx also hides the back end's `Server` by default (with `Date`, `X-Pad` and `X-Accel-...`) and sends its own, where Traefik passes the back end's. `upstream pair` comes from `api.conf`: every file in `conf.d` is part of one `http` block. One more nginx trap Traefik does not have: `add_header` lines are inherited from the outer level only when the inner level has none ([[headers-and-cors]]); 1.29.3 added `add_header_inherit` to change that. Traefik's middlewares are additive: each in the list adds its own.

Now CORS. A browser asks before a cross-origin PUT with a **preflight**, an `OPTIONS` request with `Origin` and `Access-Control-Request-Method`:

```console runnable
$ curl -sS -m 10 -X OPTIONS -H 'Origin: https://shop.example.test' -H 'Access-Control-Request-Method: PUT' -o /dev/null -D - http://static.example.test:8480/ | tr -d '\r' | grep -i -E '^(HTTP|access-control|vary|x-app)'
HTTP/1.1 200 OK
Access-Control-Allow-Headers: Content-Type
Access-Control-Allow-Methods: GET,PUT
Access-Control-Allow-Origin: https://shop.example.test
Access-Control-Max-Age: 600
$ for o in https://shop.example.test https://www.example.test; do printf '%-26s' "$o"; curl -sS -m 10 -H "Origin: $o" -o /dev/null -D - http://static.example.test:8480/ | tr -d '\r' | sed -n 's/^Access-Control-Allow-Origin: //p' | grep . || echo '(none)'; done
https://shop.example.test https://shop.example.test
https://www.example.test  (none)
```
<!-- capture: the preflight is answered by Traefik with the allow headers and no X-App; a GET from shop gets its origin back, one from www gets no Access-Control-Allow-Origin -->

No `X-App`: "If CORS headers are set, then the middleware does not pass preflight requests to any service", it answers them itself. For a normal request it lets the request through and adds `Access-Control-Allow-Origin` with the caller's origin when that origin is in the list, and nothing when it is not, so the browser refuses to hand the answer to the page. `grep .` prints the line if there is one and fails if not, which runs `echo '(none)'`. nginx builds the same from a `map` on `$http_origin`, `add_header ... always`, and a preflight answered by `return 204` in an `if ($request_method = OPTIONS)` block ([[headers-and-cors]]).

## Compression

```sh runnable
cat > ~/lab/traefik/dynamic/compress.yml <<'EOF'
http:
  routers:
    files:
      entryPoints: [web]
      rule: "Host(`example.test`)"
      middlewares: [squeeze]
      service: pair
  middlewares:
    squeeze:
      compress: {}
EOF
```

- **`compress: {}`**: compress with the defaults. Traefik picks gzip, Brotli or zstd from the request's `Accept-Encoding` (`encodings` lists the ones it may use and `defaultEncoding` the one for `Accept-Encoding: *`), skips bodies under `minResponseBodyBytes` (1024), answers already encoded, and `application/grpc`, and sends nothing compressed to a client that did not ask. `excludedContentTypes` or `includedContentTypes` narrow the types.

```console runnable
$ i=0; until curl -sS -m 10 http://example.test:8480/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for n in 100 5000; do curl -sS -m 10 -H 'Accept-Encoding: gzip' -o /dev/null -w "$n bytes, gzip asked: sent %{size_download}, Content-Encoding: %header{content-encoding}\n" "http://example.test:8480/bytes/$n"; done
100 bytes, gzip asked: sent 100, Content-Encoding: 
5000 bytes, gzip asked: sent 61, Content-Encoding: gzip
$ curl -sS -m 10 -H 'Accept-Encoding: br' -o /dev/null -w '5000 bytes, br asked: sent %{size_download}, Content-Encoding: %header{content-encoding}\n' http://example.test:8480/bytes/5000
5000 bytes, br asked: sent 22, Content-Encoding: br
```
<!-- capture: 100 bytes go out uncompressed; 5000 go out gzip and br, much smaller (the exact sizes depend on labapp's text) -->

`%{size_download}` is the bytes curl received, before it would decode them (it does not decode without `--compressed`), and `%header{content-encoding}` prints one response header (curl 7.84 and later). nginx's `gzip on;` needs `gzip_types` beyond the default `text/html`, has a `gzip_min_length` of 20, and compresses a request with a `Via` header only if `gzip_proxied` allows; Brotli and zstd come from third-party modules ([[compression-and-response-filters]]). Traefik has the three built in, and no equivalent of `gzip_static` for files compressed ahead of time, because it serves no files.

## A written order against phases

The strip and add example showed a Traefik list running in the order written. nginx does not read a `location` that way. Each directive belongs to a phase, and phases run in a fixed order: the rewrite phase (`rewrite`, `return`, `set`), preaccess (`limit_req`, `limit_conn`), access (`allow`, `deny`, `auth_basic`, `auth_request`), content (`proxy_pass`, `try_files`), and the header and body filters (`add_header`, `gzip`) on the way out. So in

```nginx
location /admin {
    auth_basic "admin";
    auth_basic_user_file /etc/nginx/admin.htpasswd;
    return 301 /admin/;
}
```

the `return` answers before `auth_basic` is ever asked, and everyone gets the redirect without a password. The same intent in Traefik, `middlewares: [admin-auth, to-slash]`, asks for the password first because it comes first. The cost of Traefik's way is that you must get the order right yourself: a redirect placed before authentication answers everyone, just as in nginx, and a header middleware placed after a redirect never sees the redirect's answer.

```mistakes
- **StripPrefix with a rule that has no slash.** ``PathPrefix(`/api`)`` with `prefixes: [/api]` sends `/apiary` on as `/ary`.
- **Middlewares in the wrong order.** A list runs first to last: strip before add, authentication before a redirect, a header middleware before anything that answers early.
- **Expecting `Strict-Transport-Security` on HTTP.** Traefik adds it to HTTPS answers only, unless `forceSTSHeader`.
- **A regex replacement written `$1x`.** Go reads a group named `1x`; write `${1}x`.
- **`add_header` without `always` in nginx.** Error answers lose the header; Traefik's Headers middleware has no such rule.
- **Forgetting the service on a redirect router.** A router needs a service even if no request reaches it.
```

## Practice

```quiz
id: mp-order
question: "A router lists `middlewares: [add-v1, strip-api]`, where add-v1 is AddPrefix /v1 and strip-api is StripPrefix /api. What path does the back end see for `/api/users`?"
options:
  - "/v1/users"
  - "/users"
  - text: "/v1/api/users"
    correct: true
  - "/api/users"
explain: "add-v1 runs first and makes /v1/api/users; that no longer starts with /api, so nothing is stripped."
```

```quiz
id: mp-boundary
question: "A router has ``PathPrefix(`/api`)`` and StripPrefix with `prefixes: [/api]`. What reaches the back end for `/apiary`?"
options:
  - "Nothing: the router does not match /apiary"
  - text: "/ary"
    correct: true
  - "/apiary"
  - "/"
explain: "Both the rule and the prefix are plain string matches. Write the rule with /api/."
```

```quiz
id: mp-codes
question: "RedirectScheme has `scheme: https` and `permanent: true`. Which status does a POST get?"
options:
  - "301"
  - "302"
  - "307"
  - text: "308"
    correct: true
explain: "Permanent gives 301 to GET and 308 to other methods; not permanent gives 302 and 307. 308 tells the client to repeat the POST with its body."
```

```quiz
id: mp-error-headers
question: "A back end answers 404. Traefik has a Headers middleware with frameDeny; nginx has `add_header X-Frame-Options DENY;` without always. Which answers carry X-Frame-Options?"
options:
  - "Both"
  - "Neither"
  - text: "Traefik's only"
    correct: true
  - "nginx's only"
explain: "add_header without always applies to 200, 201, 204, 206 and the 30x codes only. Traefik's middleware sets headers on every answer that passes through it."
```

```quiz
id: mp-preflight
question: "A Headers middleware with CORS settings sits on a router. A browser sends an OPTIONS preflight with Origin and Access-Control-Request-Method. What happens?"
options:
  - "The back end answers it and the middleware adds the CORS headers"
  - text: "Traefik answers it itself and the back end never sees it"
    correct: true
  - "Traefik answers 405"
  - "It is passed on unchanged"
explain: "The docs: the middleware does not pass preflight requests to any service; the response is generated and sent back directly."
```

```task
id: mp-api-front
title: An API front on Traefik
goal: |
  The setup started Traefik as in the lesson and two back ends. In a file in `~/lab/traefik/dynamic`, on the `web` entry point:

  - `http://api.example.test:8480/api/...` reaches `app1` and `app2` with `/api` removed, so `/api/users` arrives as `/users`.
  - Every answer from that route, the back end's error answers too, carries `X-Frame-Options: DENY` and `X-Content-Type-Options: nosniff`.
  - `http://www.example.test:8480/...` is sent with a **301** to the same path and query on `http://example.test:8480`.
hints:
  - "Three middlewares: `stripPrefix` with `prefixes: [/api]`, `headers` with `frameDeny` and `contentTypeNosniff`, and `redirectRegex` with `permanent: true`."
  - "The api router's rule: ``Host(`api.example.test`) && PathPrefix(`/api/`)``. The www router still needs a service."
  - "The regex: `'^http://www\\.example\\.test(:[0-9]+)?/(.*)'`, the replacement `'http://example.test${1}/${2}'`, in single quotes."
setup: |
  nlab backends 2 > /dev/null
  @include shared/traefik-on-8480.sh
checks:
  - name: /api/users arrives as /users
    run: |
      curl -sS -m 10 http://api.example.test:8480/api/users 2>&1 | jq -r .path 2>&1
    expect: /users
    within: 30
  - name: A back-end 404 keeps both headers
    run: |
      curl -sS -m 10 -o /dev/null -D - http://api.example.test:8480/api/status/404 2>&1 | tr -d '\r' | sed -n -e 's/^HTTP\/[0-9.]* \([0-9]*\).*/\1/p' -e 's/^X-App: app[0-9]*/backend/p' -e 's/^X-Frame-Options: /xfo=/p' -e 's/^X-Content-Type-Options: /xcto=/p' | LC_ALL=C sort | tr '\n' ' '
    expect: 404 backend xcto=nosniff xfo=DENY
    within: 30
  - name: www is sent with a 301 to example.test
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}' 'http://www.example.test:8480/blog/post?id=7' 2>&1
    expect: 301 http://example.test:8480/blog/post?id=7
    within: 30
solution: |
  cat > ~/lab/traefik/dynamic/front.yml <<'EOF'
  http:
    routers:
      api:
        entryPoints: [web]
        rule: "Host(`api.example.test`) && PathPrefix(`/api/`)"
        middlewares: [strip-api, secure]
        service: pair
      www:
        entryPoints: [web]
        rule: "Host(`www.example.test`)"
        middlewares: [to-apex]
        service: pair
    middlewares:
      strip-api:
        stripPrefix:
          prefixes: [/api]
      secure:
        headers:
          frameDeny: true
          contentTypeNosniff: true
      to-apex:
        redirectRegex:
          regex: '^http://www\.example\.test(:[0-9]+)?/(.*)'
          replacement: 'http://example.test${1}/${2}'
          permanent: true
    services:
      pair:
        loadBalancer:
          servers:
            - url: "http://127.0.0.1:8081"
            - url: "http://127.0.0.1:8082"
  EOF
```
