---
id: cors-and-preflight
title: "CORS and the preflight"
summary: "A page's scripts may send requests to another origin but not read the answers, unless that origin's response says so. Cross-Origin Resource Sharing is those response headers, and for anything beyond a simple request the browser first asks permission with an OPTIONS preflight. curl shows the headers and obeys none of them, so this lesson walks the browser's checks one by one. Answer CORS from nginx with an allow-list map, credentials, Vary and always, answer preflights with a 204 before they reach the back end, and avoid the duplicate, wildcard, null and unanchored-regex mistakes that turn CORS into an open door."
minutes: 45
objectives:
  - "Say what an origin is, what the same-origin policy forbids, and what CORS relaxes, and why it is not access control for an API"
  - "Tell a simple request from one the browser preflights, and list the headers a preflight carries"
  - "Name each CORS response header and the browser check that reads it, including the rules for credentials and wildcards"
  - "Answer CORS from nginx: allowed origins from a `map`, `Access-Control-Allow-Credentials`, `Vary: Origin`, `always`, and preflights answered with 204 before the back end"
  - "Simulate a browser's requests with curl, and say for each response whether the browser would let the page read it"
  - "Avoid the common mistakes: two `Access-Control-Allow-Origin` lines, `*` with credentials, reflecting any origin or `null`, an unanchored regex, and preflights that hit a static location"
sources:
  - title: "MDN: Cross-Origin Resource Sharing (CORS)"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Guides/CORS
  - title: "MDN: CORS errors"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Guides/CORS/Errors
  - title: "MDN: Access-Control-Allow-Origin"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Access-Control-Allow-Origin
  - title: "MDN: Access-Control-Max-Age"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Access-Control-Max-Age
  - title: "MDN: Access-Control-Expose-Headers"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Access-Control-Expose-Headers
  - title: "WHATWG Fetch Standard: the CORS protocol (CORS check, CORS-preflight fetch)"
    url: https://fetch.spec.whatwg.org/#http-cors-protocol
  - title: "nginx: add_header"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_header
  - title: "nginx: Module ngx_http_map_module"
    url: https://nginx.org/en/docs/http/ngx_http_map_module.html
  - title: "nginx: proxy_hide_header"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_hide_header
  - title: "nginx source: src/http/modules/ngx_http_static_module.c (405 for other methods)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_static_module.c
resources:
  - title: "gixy-ng"
    url: https://github.com/dvershinin/gixy
    kind: tool
    note: "Its Origin Bypass check finds unanchored regular expressions on $http_origin like the one in this lesson."
---

## Origins, and what CORS relaxes

An **origin** is three things of a URL: the scheme, the host and the port. Two URLs are the same origin only if all three match. Seen from a page at `http://example.test/`:

| URL | Same origin? | Why |
| --- | --- | --- |
| `http://example.test/cart` | yes | same scheme, host and port 80 |
| `https://example.test/` | no | scheme |
| `http://api.example.test/` | no | host: a subdomain is another origin |
| `http://example.test:8080/` | no | port |

The browser's **same-origin policy** lets a page's scripts *send* requests to any origin but not *read* the answers from another one. A script on `evil.test` can make your browser ask `api.example.test` for your account, with your cookies; without the policy it could also read what came back. **CORS** is how the other origin says "this page may read my answer": response headers, which the browser checks before handing the response to the script ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Guides/CORS)).

Two consequences frame everything below:

- **CORS protects users, not servers.** The request still reaches nginx; only reading the answer is blocked, and only in a browser. curl, a script on a server, or an attacker's own tools ignore CORS entirely. Who may call an API is authentication's job ([[access-control-and-auth]]); CORS decides which *web pages* may use a user's browser to read it.
- **Every check happens in the browser.** nginx only sends headers. That is why this lesson pairs each curl output with what the browser would decide from it.

## What the browser does

A request is **simple** when it "meets all the following conditions" (MDN): its method is `GET`, `HEAD` or `POST`; the script set only CORS-safelisted headers (`Accept`, `Accept-Language`, `Content-Language`, `Content-Type`, and `Range` with one range); and its `Content-Type`, if any, is `application/x-www-form-urlencoded`, `multipart/form-data` or `text/plain`. The browser sends a simple request at once, with an `Origin` header naming the page's origin, and checks the response.

Anything else is **preflighted**: a `PUT` or `DELETE`, an `Authorization` or custom header, a JSON body. Before sending it, the browser asks with an `OPTIONS` request that carries:

- **`Origin`**: the page's origin;
- **`Access-Control-Request-Method`**: the method the real request will use;
- **`Access-Control-Request-Headers`**: the names of the non-safelisted headers it will send, in lower case, comma-separated.

"CORS-preflight requests must never include credentials": no cookies, no `Authorization`. Only if the preflight passes does the browser send the real request, and it checks that response again. A page at `http://example.test` running `fetch("http://api.example.test/items", {method: "PUT", headers: {"Content-Type": "application/json"}, credentials: "include", body: "..."})` makes this exchange:

```
browser                                              api.example.test
   |  OPTIONS /items                                        |
   |  Origin: http://example.test                           |
   |  Access-Control-Request-Method: PUT                    |
   |  Access-Control-Request-Headers: content-type          |
   |------------------------------------------------------->|
   |  204, Access-Control-Allow-Origin: http://example.test |
   |  Access-Control-Allow-Credentials: true                |
   |  Access-Control-Allow-Methods / -Headers / Max-Age     |
   |<-------------------------------------------------------|
   |  checks pass: PUT /items, with cookies                 |
   |  Origin: http://example.test                           |
   |------------------------------------------------------->|
   |  200 + the same Allow-Origin and Allow-Credentials     |
   |<-------------------------------------------------------|
   |  checks pass: the script gets the response             |
```

The checks, from the [Fetch Standard](https://fetch.spec.whatwg.org/#http-cors-protocol), which defines CORS:

1. **The CORS check, on every cross-origin response.** Take `Access-Control-Allow-Origin`; if there is none, fail. If the request has no credentials and the value is `*`, pass. If the value is not exactly the request's origin, fail. If the request has no credentials, pass. Otherwise pass only if `Access-Control-Allow-Credentials` is `true`.
2. **The preflight, in addition**: the CORS check passes "and response's status is an ok status", which is 200 to 299; the method is in `Access-Control-Allow-Methods` (or is `GET`, `HEAD` or `POST`); every non-safelisted header is in `Access-Control-Allow-Headers`. `*` in either list means "any" only without credentials, and `*` never covers `Authorization`. The result is cached for `Access-Control-Max-Age` seconds, 5 if absent.
3. **What the script may read**: the status, the body, and only the CORS-safelisted response headers (`Cache-Control`, `Content-Language`, `Content-Length`, `Content-Type`, `Expires`, `Last-Modified`, `Pragma`) plus those named in `Access-Control-Expose-Headers`.

When a check fails, the script gets only an error: "specifics about the error *are not available to JavaScript*. All the code knows is that an error occurred. The only way to determine what specifically went wrong is to look at the browser's console". Firefox's console says `Cross-Origin Request Blocked: The Same Origin Policy disallows reading the remote resource at ... (Reason: ...)`, with reasons such as `CORS header 'Access-Control-Allow-Origin' missing` or `Multiple CORS header 'Access-Control-Allow-Origin' not allowed` ([CORS errors](https://developer.mozilla.org/en-US/docs/Web/HTTP/Guides/CORS/Errors)); other browsers word theirs differently.

## The response headers

| Header | Sent on | Value | Read by |
| --- | --- | --- | --- |
| `Access-Control-Allow-Origin` | every CORS response | one origin, exactly as the browser sent it, or `*` | check 1 |
| `Access-Control-Allow-Credentials` | every CORS response, if cookies or authorization are allowed | `true`, the only value | check 1 |
| `Access-Control-Allow-Methods` | preflights | methods, comma-separated | check 2 |
| `Access-Control-Allow-Headers` | preflights | header names, comma-separated, any case | check 2 |
| `Access-Control-Max-Age` | preflights | seconds to cache the result: Firefox "caps this at 24 hours (86400 seconds)", Chromium at 2 hours (7200) since version 76 ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Access-Control-Max-Age)) | the preflight cache |
| `Access-Control-Expose-Headers` | real responses | header names the script may read | check 3 |
| `Vary: Origin` | every response whose CORS headers depend on `Origin` | `Origin` | every cache on the way |

With credentials, none of `Allow-Origin`, `Allow-Headers`, `Allow-Methods` or `Expose-Headers` may be `*`: the server "must not specify the `*` wildcard ... but must instead specify an explicit" value. And because the allowed origin is echoed per request, the same URL answers differently by `Origin`, which is what `Vary` tells caches. The Fetch Standard explains the failure without it: a browser that cached the answer to a plain navigation, which has no `Access-Control-Allow-Origin`, would reuse it for a later CORS request and fail.

## CORS from nginx

The application behind is app1, and nginx answers CORS for it. The decisions live in maps, at `http` level, in a file of their own; the server uses their values:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081

$ sudo tee /etc/nginx/conf.d/cors-maps.conf > /dev/null <<'EOF'
> map $http_origin $cors_origin {
>     default                    "";
>     "http://example.test"      $http_origin;
>     "http://www.example.test"  $http_origin;
> }
> map $cors_origin $cors_credentials {
>     ""       "";
>     default  true;
> }
> map $request_method $cors_methods {
>     OPTIONS  "GET, POST, PUT, DELETE";
>     default  "";
> }
> map $request_method $cors_headers {
>     OPTIONS  "Content-Type, Authorization";
>     default  "";
> }
> map $request_method $cors_max_age {
>     OPTIONS  600;
>     default  "";
> }
> EOF

$ sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name api.example.test;
>
>     location / {
>         add_header Access-Control-Allow-Origin      $cors_origin always;
>         add_header Access-Control-Allow-Credentials $cors_credentials always;
>         add_header Access-Control-Allow-Methods     $cors_methods always;
>         add_header Access-Control-Allow-Headers     $cors_headers always;
>         add_header Access-Control-Max-Age           $cors_max_age always;
>         add_header Access-Control-Expose-Headers    X-App always;
>         add_header Vary Origin always;
>
>         if ($request_method = OPTIONS) {
>             return 204;
>         }
>         proxy_pass http://127.0.0.1:8081;
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

- **`map $http_origin $cors_origin`** is the allow-list. `$http_origin` is the request's `Origin`; the two listed origins map to it, echoed unchanged, and everything else, including no `Origin` at all, to the empty string ([[variables-and-maps]]). Exact strings, not patterns: the mistakes section shows why.
- **`map $cors_origin $cors_credentials`**: `true` exactly when an origin was allowed. A map may read another map's variable.
- **The three maps on `$request_method`** give their values to `OPTIONS` only, so the preflight-only headers appear on preflights only.
- **Every `add_header` has a variable or a fixed value and `always`.** An empty value sends no header (lesson one), so a disallowed origin gets no `Access-Control-Allow-Origin`, and the browser's check 1 fails, which is the refusal. `always` keeps the headers on the application's 4xx and 5xx, which a script must be able to read.
- **`Access-Control-Expose-Headers X-App`** lets the page's script read app1's `X-App`, which is not safelisted.
- **`if ($request_method = OPTIONS) { return 204; }`** answers every preflight from nginx: 204 is an ok status, and the request never reaches app1. A `return` inside `if` is one of the safe uses ([[rewrites-and-redirects]]). The `if` block has no `add_header` of its own, so it inherits the location's list. And since `return` runs in the rewrite phase, before the access phase where `auth_basic` and `auth_request` check credentials, a preflight, which never carries them, is answered before it could be refused.

Now be the browser. A simple request from an allowed origin, then from another:

```console runnable
$ i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for o in http://example.test http://evil.test; do echo "== Origin: $o"; curl -sS -m 10 -D - -o /dev/null -H "Origin: $o" http://api.example.test/items | tr -d '\r' | grep -i -e '^HTTP/' -e '^access-control' -e '^vary'; done
== Origin: http://example.test
HTTP/1.1 200 OK
Access-Control-Allow-Origin: http://example.test
Access-Control-Allow-Credentials: true
Access-Control-Expose-Headers: X-App
Vary: Origin
== Origin: http://evil.test
HTTP/1.1 200 OK
Access-Control-Expose-Headers: X-App
Vary: Origin
```
<!-- capture: Allow-Origin and Allow-Credentials for example.test only; both get Expose-Headers and Vary -->

**What the browser decides.** For `example.test`: `Access-Control-Allow-Origin` equals the page's origin, and with credentials `Access-Control-Allow-Credentials` is `true`: pass, the script reads the JSON and `X-App`. For `evil.test`: no `Access-Control-Allow-Origin`, check 1 fails, the script gets an error. But look at the status: both are `200 OK`. app1 answered both, curl read both, and so would any tool outside a browser.

The preflight for the `PUT` above, exactly as a browser sends it:

```console runnable
$ curl -sS -m 10 -X OPTIONS -D - -o /dev/null -H 'Origin: http://example.test' -H 'Access-Control-Request-Method: PUT' -H 'Access-Control-Request-Headers: content-type' http://api.example.test/items | tr -d '\r' | grep -i -e '^HTTP/' -e '^access-control' -e '^vary'
HTTP/1.1 204 No Content
Access-Control-Allow-Origin: http://example.test
Access-Control-Allow-Credentials: true
Access-Control-Allow-Methods: GET, POST, PUT, DELETE
Access-Control-Allow-Headers: Content-Type, Authorization
Access-Control-Max-Age: 600
Access-Control-Expose-Headers: X-App
Vary: Origin
```
<!-- capture: 204 and the seven headers in config order -->

`-X OPTIONS` sets the method, and each `-H` adds a request header. **What the browser decides**: 204 is an ok status; check 1 passes as before; `PUT` is in the methods; `content-type` matches `Content-Type` in the headers, since names compare without regard to case. Preflight passed, and the answer is cached for 600 seconds, so the page's next `PUT` to this URL within ten minutes goes without one. Then the real request, with the cookie the browser holds for `api.example.test`:

```console runnable
$ curl -sS -m 10 -X PUT -H 'Origin: http://example.test' -H 'Content-Type: application/json' -H 'Cookie: session=abc123' --data '{"name": "lamp"}' http://api.example.test/items | jq -c '{method, path, origin: .headers.Origin, cookie: .headers.Cookie}'
{"method":"PUT","path":"/items","origin":"http://example.test","cookie":"session=abc123"}

$ curl -sS -m 10 -D - -o /dev/null -H 'Origin: http://example.test' http://api.example.test/status/500 | tr -d '\r' | grep -i -e '^HTTP/' -e '^access-control-allow-origin'
HTTP/1.1 500 Internal Server Error
Access-Control-Allow-Origin: http://example.test
```
<!-- capture: app1 echoes PUT, /items, the Origin and the cookie; the 500 keeps Allow-Origin -->

- **`--data`** sends the body; **`jq -c`** picks four fields of app1's echo on one line. The `PUT`, its `Origin` and the cookie reached the application, which decides, with the session, whether the user may do it.
- **The 500** carries `Access-Control-Allow-Origin` thanks to `always`, so the script sees a 500 and can say "the server failed". Without `always`, the browser would report a CORS error instead, and the script could not even tell that the server answered.

## Mistakes that open the door

**Two `Access-Control-Allow-Origin` lines.** An application that sends its own CORS headers behind an nginx that adds them:

```console runnable
$ curl -sS -m 10 -D - -o /dev/null -H 'Origin: http://example.test' 'http://api.example.test/headers?Access-Control-Allow-Origin=*' | tr -d '\r' | grep -i '^access-control-allow-origin'
Access-Control-Allow-Origin: *
Access-Control-Allow-Origin: http://example.test
```
<!-- capture: two lines, the application's * first -->

The browser reads the two as one value, `*, http://example.test`, which is neither `*` nor the origin: check 1 fails, `Multiple CORS header 'Access-Control-Allow-Origin' not allowed`. One owner, as in the last lesson: nginx hides the application's CORS headers in the location.

```console runnable
$ sudo sed -i 's|^        proxy_pass http://127.0.0.1:8081;|        proxy_hide_header Access-Control-Allow-Origin;\n        proxy_hide_header Access-Control-Allow-Credentials;\n        proxy_hide_header Access-Control-Allow-Methods;\n        proxy_hide_header Access-Control-Allow-Headers;\n        proxy_hide_header Access-Control-Max-Age;\n        proxy_hide_header Access-Control-Expose-Headers;\n&|' /etc/nginx/conf.d/api.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -D - -o /dev/null -H 'Origin: http://example.test' 'http://api.example.test/headers?Access-Control-Allow-Origin=*' 2>/dev/null | grep -ci '^access-control-allow-origin')" = 1 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -D - -o /dev/null -H 'Origin: http://example.test' 'http://api.example.test/headers?Access-Control-Allow-Origin=*' | tr -d '\r' | grep -i '^access-control-allow-origin'
Access-Control-Allow-Origin: http://example.test
```
<!-- capture: one line, nginx's -->

The `sed` puts six `proxy_hide_header` lines before the `proxy_pass`. The other choice is to let the application own CORS entirely and have nginx add none; never both.

**An unanchored regular expression.** A map with patterns is tempting for many subdomains:

```console runnable
$ sudo sed -i -e '/"http:\/\/example.test"/d' -e 's|^    "http://www.example.test"  $http_origin;|    ~example\\.test             $http_origin;|' /etc/nginx/conf.d/cors-maps.conf; head -n 4 /etc/nginx/conf.d/cors-maps.conf; sudo nginx -t && sudo nginx -s reload
map $http_origin $cors_origin {
    default                    "";
    ~example\.test             $http_origin;
}
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -D - -o /dev/null -H 'Origin: http://example.test.evil.test' http://api.example.test/ 2>/dev/null | grep -qi '^access-control-allow-origin' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -D - -o /dev/null -H 'Origin: http://example.test.evil.test' http://api.example.test/ | tr -d '\r' | grep -i -e '^access-control-allow-origin' -e '^access-control-allow-credentials'
Access-Control-Allow-Origin: http://example.test.evil.test
Access-Control-Allow-Credentials: true
```
<!-- capture: the evil origin is echoed, with credentials -->

`~example\.test` matches anywhere in the origin, so `http://example.test.evil.test`, a name an attacker can register under their own domain, is echoed with credentials: their page can read every user's data. Anchor both ends and spell out what may vary:

```console runnable
$ sudo sed -i 's|^    ~example\\.test             $http_origin;|    ~^http://(www\\.)?example\\.test$  $http_origin;|' /etc/nginx/conf.d/cors-maps.conf; head -n 3 /etc/nginx/conf.d/cors-maps.conf | tail -n 1; sudo nginx -t && sudo nginx -s reload
    ~^http://(www\.)?example\.test$  $http_origin;
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -D - -o /dev/null -H 'Origin: http://example.test.evil.test' http://api.example.test/ 2>/dev/null | grep -ci '^access-control-allow-origin')" = 0 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for o in http://example.test.evil.test http://example.test http://www.example.test; do printf '%-32s %s\n' "$o" "$(curl -sS -m 10 -o /dev/null -w '%header{access-control-allow-origin}' -H "Origin: $o" http://api.example.test/)"; done
http://example.test.evil.test    
http://example.test              http://example.test
http://www.example.test          http://www.example.test
```
<!-- capture: nothing for the evil origin, each allowed origin echoed -->

`^` and `$` pin the whole origin; `(www\.)?` allows the one variation. gixy-ng's Origin Bypass check looks for exactly this mistake. A list of exact strings, as the map had first, has no such trap and is the better default.

**`*` with credentials, reflecting any origin, and `null`.** `Access-Control-Allow-Origin: *` with `Access-Control-Allow-Credentials: true` fails check 1 by definition (`Credential is not supported if the CORS header 'Access-Control-Allow-Origin' is '*'`), so the classic "fix" is `add_header Access-Control-Allow-Origin $http_origin;`, echoing any origin. That passes every check for every site on the web, credentials included: CORS switched off, the worst setting there is. Echoing `null` is the same hole by another door: MDN warns that sandboxed documents and `data:` URLs have the origin `null`, and "any origin can create a hostile document with a null origin". Keep `null` out of the allow-list.

**A preflight that reaches a static location.** nginx's static module answers only `GET`, `HEAD` and `POST`; anything else is 405:

```console runnable
$ curl -sS -m 10 -X OPTIONS -o /dev/null -w '%{http_code}\n' -H 'Origin: http://example.test' -H 'Access-Control-Request-Method: GET' http://localhost/index.html
405
```

405 is not an ok status, so the preflight fails whatever the headers say. A location that serves files and needs preflights answers `OPTIONS` itself, with the `if` and `return 204` above. A preflight passed to a back end works only if the back end answers it with 2xx and the headers; labapp answers every method with 200 and no CORS headers, which is why the lesson's server never lets one through.

## Public resources: the wildcard

Fonts, public images and open data are read by pages anywhere, without cookies. For them one header does it: `add_header Access-Control-Allow-Origin "*" always;`. No credentials, no allow-list, and, per the Fetch Standard, when the value is `*` or one fixed origin, "configure the server to always send `Access-Control-Allow-Origin` in responses for the resource ... and do not use `Vary`". Browsers fetch web fonts in CORS mode, which is why a font served from another host without this header does not load.

```console runnable
$ sudo rm /etc/nginx/conf.d/api.conf /etc/nginx/conf.d/cors-maps.conf; sudo nginx -s reload
```

```mistakes
- **Treating CORS as access control.** The request still runs; only browsers stop reading. Authenticate the API.
- **CORS headers without `always`.** A 401 or 500 reaches the script as a CORS error, with no status.
- **nginx and the application both sending `Access-Control-Allow-Origin`.** Two values fail the check; hide the application's or add none.
- **`$http_origin` echoed for every origin, or `null` allowed.** Every site can read your users' data.
- **An unanchored `~` pattern on `$http_origin`.** `example.test.evil.test` matches; anchor it, or list exact origins.
- **`*` with `Access-Control-Allow-Credentials: true`.** Browsers refuse it; echo the allowed origin.
- **No `Vary: Origin` when the value is echoed.** Caches serve one origin's answer to another.
- **Preflights reaching a static location or a back end that does not answer them.** Answer `OPTIONS` with `return 204` in nginx.
```

## Practice

```quiz
id: co-origin
question: "A page at `http://example.test/` calls `http://api.example.test/items`. Is that a cross-origin request?"
options:
  - "No: both are under example.test"
  - text: "Yes: the host differs, and an origin is scheme, host and port"
    correct: true
  - "Only if the ports differ"
  - "Only with HTTPS"
explain: "A subdomain is another origin."
```

```quiz
id: co-preflight
question: "Which of these makes the browser send a preflight? Choose all that apply."
options:
  - text: "`fetch(url, {method: \"PUT\"})`"
    correct: true
  - text: "A POST with `Content-Type: application/json`"
    correct: true
  - text: "A GET with an `Authorization` header"
    correct: true
  - "A GET with only `Accept: application/json`"
explain: "GET, HEAD and POST with safelisted headers and one of three form content types are simple."
```

```quiz
id: co-star-creds
question: "A response to a request with cookies carries `Access-Control-Allow-Origin: *` and `Access-Control-Allow-Credentials: true`. What does the browser do?"
options:
  - "Lets the script read it: * allows everyone"
  - text: "Blocks it: with credentials the value must be the exact origin"
    correct: true
  - "Retries without cookies"
  - "Lets it through but drops the cookies"
explain: "Firefox reports: Credential is not supported if the CORS header 'Access-Control-Allow-Origin' is '*'."
```

```quiz
id: co-list
question: "Why can't nginx send `Access-Control-Allow-Origin: http://example.test, http://www.example.test` to allow both?"
options:
  - text: "The browser compares the whole value with its origin, so a list matches neither; echo the one origin that asked"
    correct: true
  - "nginx does not allow commas in add_header"
  - "It works, but only in Chromium"
  - "Only HTTPS origins may be listed"
explain: "That is why the allow-list is a map from $http_origin."
```

```quiz
id: co-vary
question: "Why does a response that echoes the allowed origin also send `Vary: Origin`?"
options:
  - "Browsers require it for every CORS response"
  - text: "The answer differs by Origin, so caches must not reuse one origin's response for another"
    correct: true
  - "It enables credentials"
  - "It makes the preflight cacheable"
explain: "With * or one fixed origin, send the header always and skip Vary."
```

```quiz
id: co-not-acl
question: "An API sends no CORS headers. What can an attacker do with curl from their own machine?"
options:
  - "Nothing: without CORS headers the API refuses them"
  - text: "Call it like any client: CORS is enforced by browsers only"
    correct: true
  - "Only GET requests"
  - "Only if they send an Origin header"
explain: "CORS stops pages from reading through a user's browser; it is not authentication."
```

```quiz
id: co-maxage
question: "A preflight response has no `Access-Control-Max-Age`. How long does the browser cache the result?"
options:
  - "Not at all"
  - text: "5 seconds"
    correct: true
  - "10 minutes"
  - "24 hours"
explain: "The Fetch Standard's default; Firefox caps a longer value at 86400 seconds and Chromium at 7200."
```

```task
id: cors-public
title: Fonts for every site
goal: |
  The setup puts a font file at `/home/learner/lab/fonts/lab.woff2`. Write `/etc/nginx/conf.d/static.conf`: a server for `static.example.test` that serves `/home/learner/lab/fonts` and lets pages on any origin read every response, 404s included, without credentials: `Access-Control-Allow-Origin: *` and no `Access-Control-Allow-Credentials`. Reload.
setup: |
  mkdir -p /home/learner/lab/fonts && printf 'wOF2 lab font\n' > /home/learner/lab/fonts/lab.woff2
hints:
  - "`root /home/learner/lab/fonts;` and one `add_header` line."
  - "Quote the star: `\"*\"`. Without `always` the 404 goes out without it."
checks:
  - name: the font carries Allow-Origin *
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://static.example.test/lab.woff2 2>&1; curl -sS -m 10 -D - -o /dev/null -H 'Origin: http://shop.example.test' http://static.example.test/lab.woff2 2>&1 | tr -d '\r' | grep -i '^access-control-allow-origin:' | tr 'A-Z' 'a-z'
    expect: |
      200
      access-control-allow-origin: *
    within: 30
  - name: a 404 carries it too
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://static.example.test/nope.woff2 2>&1; curl -sS -m 10 -D - -o /dev/null -H 'Origin: http://shop.example.test' http://static.example.test/nope.woff2 2>&1 | tr -d '\r' | grep -i '^access-control-allow-origin:' | tr 'A-Z' 'a-z'
    expect: |
      404
      access-control-allow-origin: *
  - name: no credentials are allowed
    run: |
      curl -sS -m 10 -D - -o /dev/null -H 'Origin: http://shop.example.test' http://static.example.test/lab.woff2 2>&1 | tr -d '\r' | grep -ci '^access-control-allow-credentials:'
    expect: "0"
solution: |
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/fonts;
      add_header Access-Control-Allow-Origin "*" always;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: cors-api
title: CORS for an API, answered by nginx
goal: |
  The setup starts `app1` and writes `/etc/nginx/conf.d/api.conf`: `api.example.test` proxies everything to it, with no CORS. Make nginx answer CORS for it:

  - the origins `http://example.test` and `http://www.example.test` get `Access-Control-Allow-Origin` with their own origin and `Access-Control-Allow-Credentials: true`; any other origin gets neither header;
  - every response carries `Vary: Origin`;
  - preflights (`OPTIONS`) are answered by nginx with 204 and never reach app1, carrying `Access-Control-Allow-Methods: GET, POST, PUT, DELETE`, `Access-Control-Allow-Headers: Content-Type, Authorization` and `Access-Control-Max-Age: 600`;
  - app1's errors carry the CORS headers too;
  - app1's own `Access-Control-Allow-Origin` never reaches the client (`/headers?Access-Control-Allow-Origin=*` makes app1 send one).

  You may put the maps in `api.conf` itself, above the server. Reload.
setup: |
  nlab backends 1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/cors-maps.conf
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
  - "A `map $http_origin $cors_origin` with the two origins mapped to `$http_origin` and a `default` of `\"\"`; a second map from it to `true`."
  - "Maps on `$request_method` give the three preflight headers a value for `OPTIONS` only; `if ($request_method = OPTIONS) { return 204; }` answers them."
  - "Every `add_header` needs `always`, and `proxy_hide_header Access-Control-Allow-Origin;` keeps app1's out."
checks:
  - name: an allowed origin is echoed, with credentials
    run: |
      curl -sS -m 10 -D - -o /dev/null -H 'Origin: http://www.example.test' http://api.example.test/items 2>&1 | tr -d '\r' | grep -i -e '^access-control-allow-origin:' -e '^access-control-allow-credentials:' | tr 'A-Z' 'a-z' | LC_ALL=C sort
    expect: |
      access-control-allow-credentials: true
      access-control-allow-origin: http://www.example.test
    within: 30
  - name: another origin gets neither, and Vary is there
    run: |
      curl -sS -m 10 -D - -o /dev/null -H 'Origin: http://evil.test' http://api.example.test/items 2>&1 | tr -d '\r' | grep -ci -e '^access-control-allow-origin:' -e '^access-control-allow-credentials:'; curl -sS -m 10 -D - -o /dev/null -H 'Origin: http://evil.test' http://api.example.test/items 2>&1 | tr -d '\r' | grep -i '^vary:' | tr 'A-Z' 'a-z'
    expect: |
      0
      vary: origin
  - name: the preflight is a 204 from nginx with the five headers
    run: |
      curl -sS -m 10 -X OPTIONS -o /dev/null -w '%{http_code}\n' -H 'Origin: http://example.test' -H 'Access-Control-Request-Method: PUT' -H 'Access-Control-Request-Headers: content-type' http://api.example.test/items 2>&1; curl -sS -m 10 -X OPTIONS -D - -o /dev/null -H 'Origin: http://example.test' -H 'Access-Control-Request-Method: PUT' -H 'Access-Control-Request-Headers: content-type' http://api.example.test/items 2>&1 | tr -d '\r' | grep -i -e '^access-control-allow-origin:' -e '^access-control-allow-credentials:' -e '^access-control-allow-methods:' -e '^access-control-allow-headers:' -e '^access-control-max-age:' | tr 'A-Z' 'a-z' | LC_ALL=C sort
    expect: |
      204
      access-control-allow-credentials: true
      access-control-allow-headers: content-type, authorization
      access-control-allow-methods: get, post, put, delete
      access-control-allow-origin: http://example.test
      access-control-max-age: 600
  - name: app1's 500 carries Allow-Origin
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -H 'Origin: http://example.test' http://api.example.test/status/500 2>&1; curl -sS -m 10 -D - -o /dev/null -H 'Origin: http://example.test' http://api.example.test/status/500 2>&1 | tr -d '\r' | grep -i '^access-control-allow-origin:' | tr 'A-Z' 'a-z'
    expect: |
      500
      access-control-allow-origin: http://example.test
  - name: app1's own Allow-Origin is hidden, leaving one line
    run: |
      curl -sS -m 10 -D - -o /dev/null -H 'Origin: http://example.test' 'http://api.example.test/headers?Access-Control-Allow-Origin=*' 2>&1 | tr -d '\r' | grep -i '^access-control-allow-origin:' | tr 'A-Z' 'a-z'
    expect: "access-control-allow-origin: http://example.test"
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  map $http_origin $cors_origin {
      default                    "";
      "http://example.test"      $http_origin;
      "http://www.example.test"  $http_origin;
  }
  map $cors_origin $cors_credentials {
      ""       "";
      default  true;
  }
  map $request_method $cors_methods {
      OPTIONS  "GET, POST, PUT, DELETE";
      default  "";
  }
  map $request_method $cors_headers {
      OPTIONS  "Content-Type, Authorization";
      default  "";
  }
  map $request_method $cors_max_age {
      OPTIONS  600;
      default  "";
  }

  server {
      listen 80;
      server_name api.example.test;

      location / {
          add_header Access-Control-Allow-Origin      $cors_origin always;
          add_header Access-Control-Allow-Credentials $cors_credentials always;
          add_header Access-Control-Allow-Methods     $cors_methods always;
          add_header Access-Control-Allow-Headers     $cors_headers always;
          add_header Access-Control-Max-Age           $cors_max_age always;
          add_header Vary Origin always;

          if ($request_method = OPTIONS) {
              return 204;
          }
          proxy_hide_header Access-Control-Allow-Origin;
          proxy_hide_header Access-Control-Allow-Credentials;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
