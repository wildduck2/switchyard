---
id: auth-request
title: "Asking a service: auth_request"
summary: "auth_request hands the access decision to another HTTP service: before the request goes on, nginx sends a subrequest, and the service's status code allows or refuses it. Protect a location with the lab's auth service, pass the user it names to the back end without letting clients forge it, see exactly what the subrequest carries and why Content-Length must go, map every answer from 2xx to a dead service onto what the client gets, send browsers to a login page instead of a 401, and cache the answers."
minutes: 45
objectives:
  - "Protect a location with `auth_request` and an `internal` location that proxies to an auth service, with the body and Content-Length removed"
  - "Pass the service's answer on with `auth_request_set` and `proxy_set_header`, so the back end gets a user name clients cannot forge"
  - "Predict the client's status for each answer of the service: 2xx, 401 with its WWW-Authenticate, 403, anything else, no answer"
  - "Send unauthenticated browsers to a login page with `error_page 401` and a named location"
  - "Cache the service's answers with `proxy_cache` in the auth location, with a key that holds everything the answer depends on"
sources:
  - title: "nginx: ngx_http_auth_request_module"
    url: https://nginx.org/en/docs/http/ngx_http_auth_request_module.html
  - title: "nginx: internal (core module)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#internal
  - title: "nginx: error_page (core module)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#error_page
  - title: "nginx: proxy_pass_request_body"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass_request_body
  - title: "nginx: proxy_cache_key"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_key
  - title: "nginx source: src/http/modules/ngx_http_auth_request_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_auth_request_module.c
  - title: "nginx source: src/http/ngx_http_core_module.c (ngx_http_subrequest, the access phase)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c
  - title: "nginx source: src/http/modules/ngx_http_proxy_module.c (the Content-Length it sends)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_proxy_module.c
resources:
  - title: "oauth2-proxy: configuring nginx with auth_request"
    url: https://oauth2-proxy.github.io/oauth2-proxy/configuration/integrations/nginx
    kind: guide
    note: "The most common service behind auth_request; the module's final lesson shows its configuration."
---

## The decision somewhere else

Passwords in a file stop working when the users live in a single sign-on system, when a session cookie or a token decides, or when the rule is "members of the billing team, on weekdays". The [ngx_http_auth_request_module](https://nginx.org/en/docs/http/ngx_http_auth_request_module.html) (1.5.4) hands the decision to any HTTP service:

1. A request arrives at a protected location.
2. In the access phase, nginx sends a **subrequest** to a URI you name, usually a location that proxies to the auth service.
3. The service answers with a status code, and nginx acts on it: "If the subrequest returns a 2xx response code, the access is allowed. If it returns 401 or 403, the access is denied with the corresponding error code. Any other response code returned by the subrequest is considered an error."
4. If allowed, the request goes on as if nothing happened, to `proxy_pass`, files or anything else.

| Syntax | Default | Context |
| --- | --- | --- |
| `auth_request uri \| off;` | `auth_request off;` | `http`, `server`, `location` |
| `auth_request_set $variable value;` | none | `http`, `server`, `location` |

- **`auth_request /auth;`** names the URI of the subrequest; `off` turns an inherited one off.
- **`auth_request_set $user $upstream_http_x_user;`** copies something from the service's answer into a variable of the main request, "after the authorization request completes". `$upstream_http_*` are the answer's headers.

The module is not built by default; nginx.org's packages have it:

```console runnable
$ nginx -V 2>&1 | tr ' ' '\n' | grep auth_request
--with-http_auth_request_module
```

## The lab's auth service

`nlab auth` starts one on 127.0.0.1:9001, and `nlab backends 1` the application to protect:

```console runnable
$ nlab auth; nlab backends 1
auth on http://127.0.0.1:9001: GET /auth answers 200 with X-User: alice for Bearer lab-token, else 401
app1 on http://127.0.0.1:8081
```

Ask it directly, without and with the token:

```console runnable
$ curl -sS -m 10 -i http://127.0.0.1:9001/auth
HTTP/1.1 401 Unauthorized
Server: lab-auth
Date: Mon, 16 Nov 2026 10:30:00 GMT
WWW-Authenticate: Bearer realm="lab"
Content-Type: application/json
Content-Length: 26

{"error": "unauthorized"}

$ curl -sS -m 10 -i -H 'Authorization: Bearer lab-token' http://127.0.0.1:9001/auth
HTTP/1.1 200 OK
Server: lab-auth
Date: Mon, 16 Nov 2026 10:30:00 GMT
X-User: alice
Content-Type: application/json
Content-Length: 18

{"user": "alice"}
```

- **401 with `WWW-Authenticate: Bearer realm="lab"`**: no valid credentials. `Bearer` is the token scheme of [RFC 6750](https://www.rfc-editor.org/rfc/rfc6750.txt), the one OAuth access tokens use.
- **200 with `X-User: alice`**: the token `lab-token` belongs to alice. A cookie `session=lab-token` works too.
- It never answers 403; the lesson borrows labapp for that below. Every request it gets goes to `/var/lib/nlab/log/auth.log`.

## A protected location

```sh runnable
sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;

    location /account/ {
        auth_request     /auth;
        auth_request_set $user $upstream_http_x_user;

        proxy_set_header X-User $user;
        proxy_set_header Authorization "";
        proxy_pass       http://127.0.0.1:8081;
    }

    location = /auth {
        internal;
        proxy_pass              http://127.0.0.1:9001;
        proxy_pass_request_body off;
        proxy_set_header        Content-Length "";
        proxy_set_header        X-Original-URI $request_uri;
        proxy_set_header        X-Original-Method $request_method;
        proxy_set_header        X-Forwarded-For $proxy_add_x_forwarded_for;
    }

    # three ways for the check to go wrong
    location /closed/ { auth_request /auth-as/403; proxy_pass http://127.0.0.1:8081; }
    location /odd/    { auth_request /auth-as/302; proxy_pass http://127.0.0.1:8081; }
    location /gone/   { auth_request /auth-gone;   proxy_pass http://127.0.0.1:8081; }

    location /auth-as/ {
        internal;
        proxy_pass              http://127.0.0.1:8081/status/;
        proxy_pass_request_body off;
        proxy_set_header        Content-Length "";
    }

    location = /auth-gone {
        internal;
        proxy_pass http://127.0.0.1:9099;
    }
}
EOF
```

The `/account/` location:

- **`auth_request /auth;`**: every request here is first checked by a subrequest to `/auth`.
- **`auth_request_set $user $upstream_http_x_user;`**: after the check, `$user` holds the service's `X-User` header.
- **`proxy_set_header X-User $user;`**: the back end learns who the user is. `proxy_set_header` replaces any `X-User` the client sent, so a client cannot name itself.
- **`proxy_set_header Authorization "";`**: the token was for the auth service; the back end does not need it, and an empty value removes the header.

The `/auth` location, the target of the subrequest:

- **`internal;`**: [`internal`](https://nginx.org/en/docs/http/ngx_http_core_module.html#internal) means "a given location can only be used for internal requests"; a client asking for `/auth` gets 404. Subrequests are internal, so the check still works.
- **`proxy_pass http://127.0.0.1:9001;`**: no URI part, so the service sees the subrequest's own URI, `/auth`.
- **`proxy_pass_request_body off;` and `proxy_set_header Content-Length "";`**: the pair from the module's docs. The next section shows why the second one matters.
- **`X-Original-URI` and `X-Original-Method`**: the subrequest's URI is `/auth` and its method is GET, so the service learns what was really asked only from headers you add. `$request_uri` and `$request_method` give the main request's values. These two names are a convention, not a standard; check which your service reads (oauth2-proxy and others read `X-Forwarded-Uri` and `X-Forwarded-Method` too).
- **`X-Forwarded-For`**: the client's address, for a service that logs or decides by it.

The rest is for the section on failures: `/closed/`, `/odd/` and `/gone/` each ask a different, badly behaved "service". `/auth-as/403` becomes labapp's `/status/403`, which answers 403, and `/auth-as/302` its `/status/302`. Port 9099 has nothing listening.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test/account/orders 2>/dev/null | grep -qx 401 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -i http://shop.example.test/account/orders
HTTP/1.1 401 Unauthorized
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 10:31:00 GMT
Content-Type: text/html
Content-Length: 179
Connection: keep-alive
WWW-Authenticate: Bearer realm="lab"

<html>
<head><title>401 Authorization Required</title></head>
<body>
<center><h1>401 Authorization Required</h1></center>
<hr><center>nginx/1.31.8</center>
</body>
</html>
```
<!-- capture: nginx's own 401 page with the service's WWW-Authenticate -->

- **The page is nginx's**, the same 401 page as `auth_basic`: the service's JSON body is not used.
- **`WWW-Authenticate: Bearer realm="lab"`** is the service's. For a 401, the docs say, "the client also receives the 'WWW-Authenticate' header from the subrequest response". It is the only thing of the answer that reaches the client.

With the token, and a forged `X-User` for good measure:

```console runnable
$ curl -sS -m 10 -H 'Authorization: Bearer lab-token' -H 'X-User: mallory' http://shop.example.test/account/orders | jq -c '{path, user: .headers["X-User"], auth: .headers.Authorization}'
{"path":"/account/orders","user":"alice","auth":null}

$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -H 'X-User: alice' http://shop.example.test/account/orders; tail -n 2 /var/lib/nlab/log/auth.log
401
auth GET /auth -> 200 X-Original-URI=/account/orders X-Original-Method=GET X-Forwarded-For=127.0.0.1
auth GET /auth -> 401 X-Original-URI=/account/orders X-Original-Method=GET X-Forwarded-For=127.0.0.1
```
<!-- capture: alice and null in the JSON; 401; the two log lines -->

- **`jq -c '{path, user: .headers["X-User"], auth: .headers.Authorization}'`** picks from labapp's echo the path, and the `X-User` and `Authorization` headers as app1 received them.
- **`"user":"alice"`**: the service's answer, not the client's `mallory`.
- **`"auth":null`**: app1 never saw the token.
- **The second request** sent `X-User: alice` with no token, and got a 401: a header the client invents decides nothing.
- **The log** shows what the service saw: a GET to `/auth`, with the original URI and method in the headers nginx added.

The pattern holds for every identity header: set it on every request with `proxy_set_header`, never only when the check passes, or a client sends its own where the setting is missing.

## What the subrequest carries

The subrequest is built in `ngx_http_subrequest()` and the auth module, and the source shows its shape:

- **Method GET**, URI `/auth`, no query string.
- **The client's headers**, all of them: the subrequest shares the main request's headers. That is how `Authorization` and `Cookie` reach the service with no configuration.
- **No body.** The module gives it an empty one and asks only for the answer's headers (`header_only`); the service's body is read and dropped.

The client's headers include `Content-Length` when the client sent a body, and the proxy module passes the main request's length on, whatever body it actually sends. Without `proxy_set_header Content-Length "";`, a POST with a body would make nginx tell the service "a body of 5 bytes follows" and then send none; the service waits for it, nginx waits for the answer, and after `proxy_read_timeout` (60 s) the client gets a 500. With the line:

```console runnable
$ curl -sS -m 10 -X POST -d 'qty=2' -H 'Authorization: Bearer lab-token' http://shop.example.test/account/cart | jq -c '{method, path}'; tail -n 1 /var/lib/nlab/log/auth.log
{"method":"POST","path":"/account/cart"}
auth GET /auth -> 200 X-Original-URI=/account/cart X-Original-Method=POST X-Forwarded-For=127.0.0.1
```
<!-- capture: POST reaches app1; the log line says GET with X-Original-Method=POST -->

- **The service saw a GET**, with `X-Original-Method=POST`: a service that allows reading to some users and writing to others decides by that header. This is also how to check only some methods, since `auth_request` is not allowed in `limit_except` ([the last lesson](satisfy-and-limit-except)).
- **The body went to app1**, after the check: nginx reads the client's body only once the access phase is over.

And `internal`:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://shop.example.test/auth
404
```

Without `internal`, any client could ask `/auth` and use nginx as a free oracle for tokens. Do not try to protect the auth location with `allow` and `deny` instead: the access phase skips subrequests entirely (`if (r != r->main)` in the core module), so rules there would never apply to the check, only to clients.

## Every answer, and what the client gets

```console runnable
$ for p in closed odd gone; do printf '/%s/ %s\n' $p "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' -H 'Authorization: Bearer lab-token' http://shop.example.test/$p/)"; done; tail -n 3 /var/log/nginx/error.log | grep -o 'auth request unexpected status: [0-9]*\|connect() failed ([^)]*)'
/closed/ 403
/odd/ 500
/gone/ 500
auth request unexpected status: 302
connect() failed (111: Connection refused)
auth request unexpected status: 502
```
<!-- capture: the three codes and the three log fragments -->

The whole table:

| The service answers | The client gets |
| --- | --- |
| 2xx | the request goes on |
| 401 | 401, with the service's `WWW-Authenticate` |
| 403 | 403 |
| any other status, a 3xx too | 500, and `[error] auth request unexpected status: N` |
| nothing (refused, timed out) | 500: the subrequest's own 502 or 504 is "unexpected" |

- **A redirect from the service is an error.** Some services answer 302 to the login page when there is no session; nginx turns that into a 500. Traefik's ForwardAuth and Caddy's `forward_auth` would pass that 302 on to the client; with nginx, the service must answer 401 and nginx does the redirect, as the next section shows.
- **A dead service locks everyone out** with 500s. The service is now part of every request's path: run more than one, in an `upstream` group, with timeouts set ([[upstreams-and-load-balancing]]).
- **A 403 means "known, not allowed".** It is how a service says the user exists but lacks a role. Open source nginx has no directive to require a claim or a group; the service decides and answers 403.

Two things that look like they should work and do not:

- **`if ($user = "") { return 403; }`** in the protected location: `if` runs in the rewrite phase, before the access phase, so `$user` is always empty there. Variables from `auth_request_set` are for later phases: headers to the back end, `add_header`, the access log.
- **`auth_request` with `satisfy any`** does combine: with `allow 192.0.2.0/24; deny all;` beside it, the office passes without a subrequest at all, and everyone else is asked. `auth_delay`, from [the lesson on passwords](basic-auth), delays the 401s of `auth_request` too.

## A login page instead of a 401

Browsers do not know what to do with `WWW-Authenticate: Bearer`; they need to be sent to a login page. `error_page` ([[serving-static-content]]) catches the 401 and a named location answers with a redirect:

```sh runnable
sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
proxy_cache_path /var/cache/nginx/auth levels=1 keys_zone=auth:1m max_size=10m inactive=1m;

server {
    listen 80;
    server_name shop.example.test;

    location /account/ {
        auth_request     /auth;
        auth_request_set $user $upstream_http_x_user;
        auth_request_set $auth_cache $upstream_cache_status;
        add_header       X-Auth-Cache $auth_cache always;
        error_page       401 = @login;

        proxy_set_header X-User $user;
        proxy_set_header Authorization "";
        proxy_pass       http://127.0.0.1:8081;
    }

    location = /auth {
        internal;
        proxy_pass              http://127.0.0.1:9001;
        proxy_pass_request_body off;
        proxy_set_header        Content-Length "";
        proxy_set_header        X-Original-URI $request_uri;
        proxy_set_header        X-Original-Method $request_method;
        proxy_set_header        X-Forwarded-For $proxy_add_x_forwarded_for;

        proxy_cache       auth;
        proxy_cache_key   "$http_authorization|$cookie_session";
        proxy_cache_valid 200 401 30s;
    }

    location @login {
        return 302 /login?next=$request_uri;
    }

    # a stand-in for a real sign-in page: it hands out the session cookie
    location = /login {
        add_header   Set-Cookie "session=lab-token; Path=/; HttpOnly";
        default_type text/plain;
        return 200 "signed in\n";
    }
}
EOF
```

For the login:

- **`error_page 401 = @login;`**: a 401 from the check goes to `@login` instead of the client. The `=` lets the named location's answer set the status.
- **`return 302 /login?next=$request_uri;`**: the redirect, with where to come back to. nginx makes the `Location` absolute.
- **`location = /login`**: a stand-in for the real sign-in page, which would check a password and then set the cookie. This one sets `session=lab-token` for anyone.

The cache lines are for the next section.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test/account/orders 2>/dev/null | grep -qx 302 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' http://shop.example.test/account/orders
302 http://shop.example.test/login?next=/account/orders

$ curl -sS -m 10 -c ~/lab/jar 'http://shop.example.test/login?next=/account/orders'; curl -sS -m 10 -b ~/lab/jar http://shop.example.test/account/orders | jq -c '{path, user: .headers["X-User"], cookie: .headers.Cookie}'
signed in
{"path":"/account/orders","user":"alice","cookie":"session=lab-token"}
```
<!-- capture: the 302 and its Location; alice with the cookie -->

- **`%{redirect_url}`** prints the URL the redirect points to.
- **`-c ~/lab/jar`** saves the cookies the server sets into a file; **`-b ~/lab/jar`** sends them back, as a browser would.
- **The cookie got alice in**: the subrequest carried the client's `Cookie` header to the service, which accepts `session=lab-token`.
- **The cookie reached app1 too.** If the application has no use for the session cookie, `proxy_set_header Cookie "";` keeps it out.

This is the shape of every single sign-on setup with nginx: a service such as oauth2-proxy answers the subrequests, and its own pages do the login with the identity provider. The module's final lesson, [JWT, OIDC and the others](jwt-oidc-and-the-others), shows its configuration.

## Caching the answers

Every request to `/account/` now costs a round trip to the service. The `/auth` location is a normal proxied location, so `proxy_cache` ([[proxy-caching]]) works in it, and has since 1.7.3; the docs: "Before version 1.7.3, responses to authorization subrequests could not be cached".

- **`proxy_cache_path ... keys_zone=auth:1m ...`** at the top of the file, in the `http` context, declares the cache.
- **`proxy_cache_key "$http_authorization|$cookie_session";`**: the key is everything the service's answer depends on, the token and the session cookie. The `|` keeps the two apart.
- **`proxy_cache_valid 200 401 30s;`**: answers are reused for 30 seconds.
- **`auth_request_set $auth_cache $upstream_cache_status;`** and **`add_header X-Auth-Cache $auth_cache always;`**: shows on each response whether the check came from the cache.

```console runnable
$ before=$(grep -c ' -> ' /var/lib/nlab/log/auth.log); for i in 1 2 3; do curl -sS -m 10 -o /dev/null -D - -H 'Authorization: Bearer lab-token' http://shop.example.test/account/orders | tr -d '\r' | grep '^X-Auth-Cache'; done; echo "lab-auth asked $(( $(grep -c ' -> ' /var/lib/nlab/log/auth.log) - before )) time(s)"
X-Auth-Cache: MISS
X-Auth-Cache: HIT
X-Auth-Cache: HIT
lab-auth asked 1 time(s)

$ sudo grep -rah '^KEY: ' /var/cache/nginx/auth | LC_ALL=C sort
KEY: Bearer lab-token|
KEY: |
KEY: |lab-token
```
<!-- capture: MISS HIT HIT and one call; the three keys (the no-credentials, token and cookie requests made since the reload) -->

- **`grep -c ' -> '`** counts the service's request lines, before and after.
- **MISS, HIT, HIT, one call**: two of the three checks never left nginx.
- **The keys** are in the cache files, readable: the token in plain text, on disk. `/var/cache/nginx` belongs to nginx; keep it that way.

What caching costs:

- **A token revoked at the service still works** until its cached 200 expires. Keep the time short; 30 seconds to a few minutes is usual.
- **A key that misses something is a hole.** With `proxy_cache_key $http_authorization;` alone, a cookie user's 200 would be stored under the empty key, and every client with no token at all would get it. If the service decides by URI, method or address, those go in the key too.
- **An answer with `Set-Cookie` is not cached** (nginx's proxy cache skips them by default). Services that refresh their session cookie on each check will always MISS; that is the safe behaviour.

```mistakes
- **No `internal` on the auth location.** Clients can call the service through nginx and test tokens.
- **Leaving out `proxy_set_header Content-Length "";`.** A request with a body makes the service wait for one that never comes, and the client gets a 500 a minute later.
- **Setting `X-User` only on success, or not at all.** Overwrite every identity header on every request with `proxy_set_header`.
- **An auth service that answers 302.** nginx gives the client a 500; answer 401 and redirect with `error_page 401`.
- **`if` on an `auth_request_set` variable.** The rewrite phase runs before the check, so the variable is empty there.
- **A cache key without the cookie or token the answer depends on.** One user's 200 becomes everyone's.
```

## Practice

```quiz
id: ar-unexpected
question: "The auth service answers a subrequest with 302 and a Location header. What does the client get?"
options:
  - "The 302, so the browser follows it to the login page"
  - "401"
  - text: "500, with `auth request unexpected status: 302` in the error log"
    correct: true
  - "200: 3xx counts as success"
explain: "Only 2xx, 401 and 403 have a meaning; anything else is an error. Redirect with `error_page 401` instead."
```

```quiz
id: ar-content-length
question: "Why does the auth location set `proxy_set_header Content-Length \"\";`?"
options:
  - text: "The subrequest carries the client's headers, so without it the service is told a body follows that is never sent"
    correct: true
  - "To make the subrequest a GET"
  - "Because the service's answer must have no body"
  - "To stop the client's body from being read twice"
explain: "The service waits for the body until a timeout, and the client gets a 500."
```

```quiz
id: ar-forge
question: "The protected location has `proxy_set_header X-User $user;` after `auth_request_set $user $upstream_http_x_user;`. A client with a valid token sends `X-User: admin`. What does the back end see?"
options:
  - "`admin`"
  - "`admin, alice`"
  - text: "The user the service named"
    correct: true
  - "No X-User header"
explain: "`proxy_set_header` replaces the client's header of the same name."
```

```quiz
id: ar-if
question: "A location has `auth_request /auth; auth_request_set $role $upstream_http_x_role; if ($role != \"admin\") { return 403; }`. What happens?"
options:
  - "Admins pass, others get 403"
  - text: "Everyone gets 403: `if` runs in the rewrite phase, before the check sets `$role`"
    correct: true
  - "nginx -t refuses the configuration"
  - "Everyone passes: `if` is ignored after auth_request"
explain: "Let the service answer 403 for the wrong role; NGINX Plus has `auth_require` for this."
```

```quiz
id: ar-internal
question: "Which statements about the `internal` auth location are true? Choose all that apply."
options:
  - text: "A client asking for its URI gets 404"
    correct: true
  - text: "The subrequest from `auth_request` still reaches it"
    correct: true
  - "`allow 127.0.0.1; deny all;` in it would apply to the subrequest"
  - "It stops the service's WWW-Authenticate header from reaching the client"
explain: "Subrequests skip the access phase, so allow and deny there would only affect direct clients."
```

```quiz
id: ar-cache-key
question: "The service accepts a token or a session cookie. The auth location caches its answers with `proxy_cache_key $http_authorization;`. What can go wrong?"
options:
  - "Nothing: the token is the only secret"
  - text: "A cookie user's 200 is cached under the empty key, and clients with neither get it"
    correct: true
  - "Tokens are never cached"
  - "Every answer is a MISS"
explain: "The key must hold everything the answer depends on: here the token and the cookie."
```

```task
id: ar-protect-task
title: Protect an application with the auth service
goal: |
  The setup started lab-auth on 127.0.0.1:9001 and app1 on 127.0.0.1:8081, and wrote `/etc/nginx/conf.d/portal.conf`, which proxies `www.example.test/app/` to app1 with no check. Change it so that every request to `/app/` is checked by `auth_request` against lab-auth through an internal `location = /auth`, which clients cannot reach (404). app1 must get the user's name in `X-User` (a client must not be able to set it) and must not get the `Authorization` header. A POST with a body must work, and lab-auth must get the original URI in `X-Original-URI`. Reload when done.
hints:
  - "`auth_request /auth;` and `auth_request_set $user $upstream_http_x_user;` in `/app/`."
  - "`proxy_set_header X-User $user;` and `proxy_set_header Authorization \"\";` in `/app/`."
  - "In `location = /auth`: `internal;`, `proxy_pass http://127.0.0.1:9001;`, `proxy_pass_request_body off;`, `proxy_set_header Content-Length \"\";`, `proxy_set_header X-Original-URI $request_uri;`."
setup: |
  ss -Hltn '( sport = :9001 )' | grep -q . || nlab auth > /dev/null
  ss -Hltn '( sport = :8081 )' | grep -q . || nlab backends 1 > /dev/null
  sudo tee /etc/nginx/conf.d/portal.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;

      location /app/ {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: Without a token the answer is 401 with the service's challenge
    run: curl -sS -m 10 -o /dev/null -D - http://www.example.test/app/ 2>&1 | tr -d '\r' | grep -i '^www-authenticate'
    expect: 'WWW-Authenticate: Bearer realm="lab"'
    within: 30
  - name: With the token app1 gets alice, whatever X-User the client sends
    run: |
      curl -sS -m 10 -H 'Authorization: Bearer lab-token' -H 'X-User: mallory' http://www.example.test/app/ 2>&1 | jq -r '.headers["X-User"]' 2>&1
    expect: "alice"
  - name: app1 does not get the Authorization header
    run: |
      curl -sS -m 10 -H 'Authorization: Bearer lab-token' http://www.example.test/app/ 2>&1 | jq -r '.headers.Authorization // "none"' 2>&1
    expect: "none"
  - name: A POST with a body gets through
    run: |
      curl -sS -m 10 -X POST -d 'qty=2' -H 'Authorization: Bearer lab-token' http://www.example.test/app/cart 2>&1 | jq -r .method 2>&1
    expect: "POST"
  - name: Clients cannot ask /auth
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test/auth 2>&1
    expect: "404"
  - name: lab-auth gets the original URI
    run: |
      u="/app/check-$$"
      curl -sS -m 10 -o /dev/null -H 'Authorization: Bearer lab-token' "http://www.example.test$u" 2>&1
      i=0; until grep -q "X-Original-URI=$u" /var/lib/nlab/log/auth.log || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done
      grep -c "X-Original-URI=$u" /var/lib/nlab/log/auth.log
    expect: "1"
solution: |
  sudo tee /etc/nginx/conf.d/portal.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;

      location /app/ {
          auth_request     /auth;
          auth_request_set $user $upstream_http_x_user;
          proxy_set_header X-User $user;
          proxy_set_header Authorization "";
          proxy_pass       http://127.0.0.1:8081;
      }

      location = /auth {
          internal;
          proxy_pass              http://127.0.0.1:9001;
          proxy_pass_request_body off;
          proxy_set_header        Content-Length "";
          proxy_set_header        X-Original-URI $request_uri;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ar-login-task
title: A login redirect and cached checks
goal: |
  The setup started lab-auth and app1 and wrote `/etc/nginx/conf.d/orders.conf`: `api.example.test/orders/` is protected by `auth_request`, and `/login` answers a stand-in sign-in page. Change the file so that a request to `/orders/` without valid credentials gets a 302 to `/login?next=` followed by the original URI, and the answers of lab-auth are cached for 30 seconds in a cache under `/var/cache/nginx/orders` (zone name `orders`), keyed on both the `Authorization` header and the `session` cookie. Every response from `/orders/` must carry `X-Auth-Cache` with the cache status of the check. Reload when done.
hints:
  - "`error_page 401 = @login;` and `location @login { return 302 /login?next=$request_uri; }`."
  - "`proxy_cache_path /var/cache/nginx/orders levels=1 keys_zone=orders:1m;` at the top of the file."
  - "In `/auth`: `proxy_cache orders;`, `proxy_cache_key \"$http_authorization|$cookie_session\";`, `proxy_cache_valid 200 401 30s;`."
  - "In `/orders/`: `auth_request_set $auth_cache $upstream_cache_status;` and `add_header X-Auth-Cache $auth_cache always;`."
setup: |
  ss -Hltn '( sport = :9001 )' | grep -q . || nlab auth > /dev/null
  ss -Hltn '( sport = :8081 )' | grep -q . || nlab backends 1 > /dev/null
  sudo tee /etc/nginx/conf.d/orders.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;

      location /orders/ {
          auth_request     /auth;
          auth_request_set $user $upstream_http_x_user;
          proxy_set_header X-User $user;
          proxy_pass       http://127.0.0.1:8081;
      }

      location = /auth {
          internal;
          proxy_pass              http://127.0.0.1:9001;
          proxy_pass_request_body off;
          proxy_set_header        Content-Length "";
          proxy_set_header        X-Original-URI $request_uri;
      }

      location = /login {
          default_type text/plain;
          return 200 "sign in here\n";
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: Without credentials the answer is a redirect to the login page
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}' http://api.example.test/orders/7 2>&1
    expect: "302 http://api.example.test/login?next=/orders/7"
    within: 30
  - name: The session cookie gets alice in
    run: curl -sS -m 10 -b session=lab-token http://api.example.test/orders/7 2>&1 | jq -r '.headers["X-User"]' 2>&1
    expect: "alice"
  - name: The second of two identical checks comes from the cache
    run: |
      curl -sS -m 10 -o /dev/null -H 'Authorization: Bearer lab-token' http://api.example.test/orders/ 2>&1
      curl -sS -m 10 -o /dev/null -D - -H 'Authorization: Bearer lab-token' http://api.example.test/orders/ 2>&1 | tr -d '\r' | grep -i '^x-auth-cache:'
    expect: "X-Auth-Cache: HIT"
  - name: A wrong token is not let in by a cached answer
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}' -H 'Authorization: Bearer nope' http://api.example.test/orders/ 2>&1
    expect: "302"
  - name: The cache lives under /var/cache/nginx/orders
    run: |
      sudo grep -rah '^KEY: ' /var/cache/nginx/orders 2>&1 | grep -c '^KEY: Bearer lab-token|$'
    expect: "1"
solution: |
  sudo tee /etc/nginx/conf.d/orders.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/orders levels=1 keys_zone=orders:1m max_size=10m inactive=1m;

  server {
      listen 80;
      server_name api.example.test;

      location /orders/ {
          auth_request     /auth;
          auth_request_set $user $upstream_http_x_user;
          auth_request_set $auth_cache $upstream_cache_status;
          add_header       X-Auth-Cache $auth_cache always;
          error_page       401 = @login;
          proxy_set_header X-User $user;
          proxy_pass       http://127.0.0.1:8081;
      }

      location = /auth {
          internal;
          proxy_pass              http://127.0.0.1:9001;
          proxy_pass_request_body off;
          proxy_set_header        Content-Length "";
          proxy_set_header        X-Original-URI $request_uri;
          proxy_cache             orders;
          proxy_cache_key         "$http_authorization|$cookie_session";
          proxy_cache_valid       200 401 30s;
      }

      location @login {
          return 302 /login?next=$request_uri;
      }

      location = /login {
          default_type text/plain;
          return 200 "sign in here\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
