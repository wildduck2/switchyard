---
id: variables-access-and-subrequests
title: "js_set, js_var, js_access and subrequests"
summary: "Most njs code does not answer requests: it computes a variable, decides access, or asks another location. Split traffic between two upstream groups with a js_set variable and count from the error log when it runs, keep values with js_var, check an HMAC-signed JWT with js_access and pass the user on, ask an auth service with r.subrequest and continue in a named location with r.internalRedirect, and know when split_clients or auth_request does the same with no code."
minutes: 45
objectives:
  - "Compute a variable with `js_set` and show that it runs once per request, only when referenced, and on every reference with `nocache`"
  - "Route an A/B split with a `js_set` variable in `proxy_pass` to upstream groups"
  - "Declare writable variables with `js_var` and pass them to the back end"
  - "Check an HS256 JWT in `js_access`: signature, expiry, and its subject passed upstream"
  - "Call an internal location with `r.subrequest`, read its answer, and continue with `r.internalRedirect`"
  - "Say when `split_clients` or `auth_request` is the better tool"
sources:
  - title: "nginx: Module ngx_http_js_module"
    url: https://nginx.org/en/docs/http/ngx_http_js_module.html
  - title: "nginx: njs reference (r.subrequest, r.internalRedirect, r.decline, crypto, Buffer)"
    url: https://nginx.org/en/docs/njs/reference.html
  - title: "nginx: njs, nginx integration"
    url: https://nginx.org/en/docs/njs/integration.html
  - title: "nginx: Module ngx_http_split_clients_module"
    url: https://nginx.org/en/docs/http/ngx_http_split_clients_module.html
  - title: "nginx: Module ngx_http_auth_request_module"
    url: https://nginx.org/en/docs/http/ngx_http_auth_request_module.html
  - title: "RFC 7519: JSON Web Token (JWT)"
    url: https://www.rfc-editor.org/rfc/rfc7519
resources:
  - title: "njs examples: JWT, auth_remote_service, route_by_form"
    url: https://github.com/nginx/njs-examples
    kind: reference
    note: "The official examples decode JWTs, sign them with crypto.subtle, check access through ngx.fetch and route by form fields."
  - title: "RFC 8725: JSON Web Token Best Current Practices"
    url: https://www.rfc-editor.org/rfc/rfc8725
    kind: spec
    note: "Why a verifier must fix the algorithm itself and never trust the token's alg header."
---

## Start from the stock configuration

Load the module and set the engine and folder as before, and start two back ends and the lab's auth service:

```sh runnable
grep -q '^load_module modules/ngx_http_js_module.so;$' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_js_module.so;' /etc/nginx/nginx.conf
sudo mkdir -p /etc/nginx/njs
sudo tee /etc/nginx/conf.d/00-njs.conf > /dev/null <<'EOF'
js_engine qjs;
js_path /etc/nginx/njs/;
EOF
sudo nginx -t && sudo nginx -s reload
nlab backends 2
nlab auth
```

`nlab backends 2` prints `app1..app2 on http://127.0.0.1:8081-8082`, and `nlab auth` says its service on 127.0.0.1:9001 answers 200 with `X-User: alice` for `Authorization: Bearer lab-token` (or the cookie `session=lab-token`) and 401 otherwise.

## js_set: a variable computed in JavaScript

```nginx
js_set $variable module.function [nocache];
```

`js_set` (context `http`, `server`, `location`; the last two since 0.7.7) defines an nginx variable whose value is what a function returns. The function gets `r` and must return at once: `js_set` is synchronous, so no `await`. The value is usable anywhere nginx takes variables: `proxy_pass`, `add_header`, `map`, `if`, `log_format`, `return`.

The classic use is a decision that needs a little code. Here, an A/B split: a client sends a `uid` cookie, a hash of it picks variant `a` or `b`, and an `X-Variant` header overrides the hash for testing. The decision lives in its own function, `pick`, that knows nothing about nginx, so the last lesson can test it outside nginx:

```sh runnable
sudo tee /etc/nginx/njs/ab.js > /dev/null <<'EOF'
function pick(uid, override) {
    if (override === 'a' || override === 'b') {
        return override;
    }
    if (typeof uid === 'string' && uid.length > 0) {
        let h = 0;
        for (const ch of uid) {
            h = (h * 31 + ch.charCodeAt(0)) % 1000;
        }
        return h < 500 ? 'a' : 'b';
    }
    return 'a';
}

function variant(r) {
    const v = pick(r.variables.cookie_uid, r.headersIn['X-Variant']);
    r.warn(`variant ${v}`);
    return v;
}

export default { pick, variant };
EOF
sudo tee /etc/nginx/conf.d/ab.conf > /dev/null <<'EOF'
upstream ab_a { server 127.0.0.1:8081; }
upstream ab_b { server 127.0.0.1:8082; }

server {
    listen 80;
    server_name www.example.test;
    default_type text/plain;

    js_import ab.js;
    js_set $variant ab.variant;
    js_set $variant_nocache ab.variant nocache;

    location / {
        proxy_pass http://ab_$variant;
        add_header X-Variant $variant always;
    }

    location = /twice {
        return 200 "$variant_nocache $variant_nocache\n";
    }

    location = /none {
        return 200 "no variant here\n";
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

- **`pick(uid, override)`**: the override wins if it is `a` or `b`; otherwise a small string hash of the cookie, kept between 0 and 999, sends the lower half to `a`; no cookie means `a`. The same `uid` always gets the same answer, which is what keeps a user in one variant.
- **`variant(r)`**: reads the cookie through `r.variables.cookie_uid` (`undefined` when there is none) and the header through `r.headersIn`, logs at `warn` so you can count the calls, and returns the string.
- **`proxy_pass http://ab_$variant;`**: with a variable in `proxy_pass`, nginx builds the address per request and first looks for an `upstream` group of that name, so `ab_a` and `ab_b` need no resolver ([[reverse-proxy-basics]]).
- **`add_header X-Variant $variant always;`** shows the decision on every response, errors included.
- **`$variant_nocache`** calls the same function with `nocache`; **`/twice`** reads it twice, and **`/none`** reads no variant at all.

Send alice, then bob, then bob with the override. The commands count the new `js: variant` lines in the error log after each request: `wc -l` remembers how long the log was, and `tail -n +N` prints from the line after:

```console runnable
$ i=0; until curl -sS -m 10 -o /dev/null -D - http://www.example.test/ 2>/dev/null | grep -qi '^x-variant' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ n=$(wc -l < /var/log/nginx/error.log); curl -sS -m 10 -o /dev/null -D - -b uid=alice http://www.example.test/ | grep -i '^x-'; tail -n +$((n + 1)) /var/log/nginx/error.log | grep -c 'js: variant'
X-App: app1
X-Variant: a
1
$ n=$(wc -l < /var/log/nginx/error.log); curl -sS -m 10 -o /dev/null -D - -b uid=bob http://www.example.test/ | grep -i '^x-'; tail -n +$((n + 1)) /var/log/nginx/error.log | grep -c 'js: variant'
X-App: app2
X-Variant: b
1
$ curl -sS -m 10 -o /dev/null -D - -b uid=bob -H 'X-Variant: a' http://www.example.test/ | grep -i '^x-'
X-App: app1
X-Variant: a
```

`-b uid=alice` sends the cookie, `-D -` prints the response headers, and `grep -i '^x-'` keeps `X-App` (the labapp that answered) and `X-Variant`. alice hashes to `a` and reaches app1; bob hashes to `b` and reaches app2; the header moves bob back to `a`. <!-- capture: alice a app1, bob b app2, override a app1; one js: variant line per request -->

The count is the interesting part: **one** call per request, although `$variant` is read twice, once by `proxy_pass` in the content phase and once by `add_header` when the response headers go out. The docs say exactly this: the function "is called when the variable is referenced for the first time for a given request", and the value is cached for the rest of the request. Now the other two locations:

```console runnable
$ n=$(wc -l < /var/log/nginx/error.log); curl -sS -m 10 -b uid=bob http://www.example.test/twice; tail -n +$((n + 1)) /var/log/nginx/error.log | grep -c 'js: variant'
b b
2
$ n=$(wc -l < /var/log/nginx/error.log); curl -sS -m 10 -b uid=bob http://www.example.test/none; tail -n +$((n + 1)) /var/log/nginx/error.log | grep -c 'js: variant'
no variant here
0
```

With **`nocache`** (since 0.8.6) the function runs on every reference, two here. Use it when the value can change during a request, for example a variable read before and after a handler changes something. And a location that never reads the variable never runs the function: `/none` cost nothing. That laziness is general nginx behaviour ([[variables-and-maps]]), and it makes `js_set` cheap to define widely. <!-- capture: twice gives 2 calls, none gives 0 -->

When it runs depends on where the variable is first read. In `proxy_pass` it is the content phase; in `set` or `if`, the rewrite phase; in `log_format` only, the log phase, after the response has gone. That is how njs code runs in phases that have no `js_` directive of their own; the docs suggest a variable referenced only in `log_format` for clean-up "right before the request is freed". One more rule from the docs: "due to current limitations of the rewrite module", a `nocache` variable read by `set` should always return a value of the same length. Assign to a `js_var` instead when that does not hold.

**When `split_clients` is enough.** The same split by cookie, with no code, is `split_clients "${cookie_uid}" $variant { 50% a; * b; }`: a MurmurHash2 of the string mapped to percentages ([[variables-and-maps]]). Prefer it for a plain percentage split. Use `js_set` when the rule has branches: an override header, a fallback when the cookie is missing, a list of users, a date.

## js_var: a variable JavaScript can write

[The last lesson](the-request-object) declared `js_var $greeting hello;` and changed it from a handler. The pattern in practice is a handler or access check that **produces** a value, and directives that **consume** it: an access check sets `$user`, then `proxy_set_header X-User $user;` sends it to the back end. Two properties make `js_var` the right container:

- It is writable from njs, which a plain variable is only if the configuration references it.
- It survives an internal redirect, "unlike variables created with the set directive": a value set before `r.internalRedirect()` is still there in the new location.

## js_access: an access check in JavaScript

```nginx
js_access module.function;
```

`js_access` (since 0.9.9; context `location`, `if` in a location, `limit_except`) runs a function in the **access phase**, with `allow`, `deny`, `auth_basic` and `auth_request`, before the content phase. The function decides:

- It **returns** without answering: access is granted, and processing goes on.
- It calls **`r.return(status[, body])`**: access is denied with that answer, 401 or 403 usually.
- It calls **`r.decline()`**: it makes no decision and leaves it to the other access modules, which matters under `satisfy any`, where one granting module is enough ([[access-control-and-auth]]).

It may be `async` and await `r.subrequest()` or `ngx.fetch()`. Before 0.9.9 the same check had to be a `js_set` variable tested with `if`, which is why [[access-control-and-auth]] mentions njs checking a JWT "in a js_set variable"; `js_access` is the direct way now. njs 1.0.1 fixed a `js_access` bypass (see the security page); the lab's 1.0.2 has the fix.

Unlike `return`, which runs in the rewrite phase before every access check, `js_access` sits in the access phase itself, and a location that combines it with `proxy_pass` or `js_content` gets the check first.

**Checking a JWT.** [[access-control-and-auth]] showed that NGINX Plus checks JSON Web Tokens with `auth_jwt`, and open source asks a service. With njs, open-source nginx can verify an HMAC-signed token (HS256) itself. A JWT is three base64url parts joined by dots: header, payload, signature. For HS256, the signature is HMAC-SHA256 of `header.payload` with a shared key. The check:

```sh runnable
sudo tee /etc/nginx/njs/jwt.js > /dev/null <<'EOF'
import crypto from 'crypto';

const KEY = 'lab-jwt-secret';

function check(r) {
    const m = (r.headersIn.Authorization || '').match(/^Bearer ([\w-]+)\.([\w-]+)\.([\w-]+)$/);
    if (m === null) {
        r.return(401, 'missing or malformed token\n');
        return;
    }
    const want = crypto.createHmac('sha256', KEY)
        .update(`${m[1]}.${m[2]}`)
        .digest('base64url')
        .replace(/=+$/, '');
    if (want === m[3]) {
        let claims;
        try {
            claims = JSON.parse(Buffer.from(m[2], 'base64url').toString());
        } catch (e) {
            r.return(401, 'unreadable payload\n');
            return;
        }
        if (typeof claims.exp === 'number' && claims.exp * 1000 > Date.now()) {
            r.variables.jwt_sub = claims.sub;
            return;
        }
        r.return(401, 'token expired\n');
        return;
    }
    r.return(401, 'bad signature\n');
}

export default { check };
EOF
sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name api.example.test;
    default_type text/plain;

    js_import jwt.js;
    js_var $jwt_sub;

    location /api/ {
        js_access jwt.check;
        proxy_set_header X-User $jwt_sub;
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

- **`import crypto from 'crypto';`** loads njs's built-in crypto module, as the reference shows it. Under QuickJS, built-in modules come in with `import`, not `require`.
- **The regular expression** takes the token from `Authorization: Bearer ...` and splits its three parts, each made of base64url characters (`\w` and `-`). Anything else is a 401.
- **`crypto.createHmac('sha256', KEY).update(text).digest('base64url')`** computes the expected signature. `digest` takes `hex`, `base64` or `base64url`. The `replace(/=+$/, '')` strips any `=` padding, since JWTs never carry it.
- **`want === m[3]`**: the token is genuine only if the signature matches. The code never reads the header's `alg`: it always computes HS256. A verifier that lets the token choose its algorithm can be fooled by `"alg": "none"` or by a key confusion (RFC 8725). A plain `===` is not a constant-time comparison; for a high-value key, compare in a way whose time does not depend on where the strings differ, or keep the check in a service that does.
- **`Buffer.from(m[2], 'base64url').toString()`** decodes the payload (`Buffer.from` takes `utf8`, `hex`, `base64` or `base64url`), and `JSON.parse` reads the claims. Only after the signature matched, since an unsigned payload is just client input.
- **`claims.exp * 1000 > Date.now()`**: `exp` is in seconds, `Date.now()` in milliseconds. A token without a numeric `exp` is refused.
- **`r.variables.jwt_sub = claims.sub;`** stores the subject in the `js_var`; `proxy_set_header X-User $jwt_sub;` sends it to app1. A client-sent `X-User` never reaches the back end: `proxy_set_header` replaces it.

Make the token from [[access-control-and-auth]], signed with `lab-jwt-secret`, and keep it in `$tok`:

```console runnable
$ h=$(printf '%s' '{"alg":"HS256","typ":"JWT"}' | openssl base64 -A | tr +/ -_ | tr -d =); p=$(printf '%s' '{"sub":"alice","role":"editor","exp":2147483647}' | openssl base64 -A | tr +/ -_ | tr -d =); s=$(printf '%s' "$h.$p" | openssl dgst -sha256 -hmac lab-jwt-secret -binary | openssl base64 -A | tr +/ -_ | tr -d =); tok="$h.$p.$s"; echo "$tok"
eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiJhbGljZSIsInJvbGUiOiJlZGl0b3IiLCJleHAiOjIxNDc0ODM2NDd9.q9tFAhQi9Q92n37BKKGo8w_lj2vDVVfmgjcJEQR6exI
```

`openssl base64 -A` encodes on one line, `tr +/ -_` and `tr -d =` turn base64 into base64url, and `openssl dgst -sha256 -hmac KEY -binary` is the HMAC. Now try the API without a token, with it (and a forged `X-User`), with a changed payload, and with an expired token:

```console runnable
$ i=0; until curl -sS -m 10 http://api.example.test/api/ 2>/dev/null | grep -q token || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -i http://api.example.test/api/orders
HTTP/1.1 401 Unauthorized
Server: nginx/1.31.8
Date: Tue, 17 Nov 2026 10:00:00 GMT
Content-Type: text/plain
Content-Length: 27
Connection: keep-alive

missing or malformed token
$ curl -sS -m 10 -H "Authorization: Bearer $tok" -H 'X-User: mallory' http://api.example.test/api/orders | jq -c '{app, path, user: .headers["X-User"]}'
{"app":"app1","path":"/api/orders","user":"alice"}
$ p2=$(printf '%s' '{"sub":"alice","role":"admin","exp":2147483647}' | openssl base64 -A | tr +/ -_ | tr -d =); curl -sS -m 10 -H "Authorization: Bearer $h.$p2.$s" http://api.example.test/api/orders
bad signature
$ p3=$(printf '%s' '{"sub":"alice","exp":1000000000}' | openssl base64 -A | tr +/ -_ | tr -d =); s3=$(printf '%s' "$h.$p3" | openssl dgst -sha256 -hmac lab-jwt-secret -binary | openssl base64 -A | tr +/ -_ | tr -d =); curl -sS -m 10 -H "Authorization: Bearer $h.$p3.$s3" http://api.example.test/api/orders
token expired
```

The 401 carries the handler's text. With the token, app1 saw `X-User: alice`, not the forged `mallory`. The changed payload (`role` raised to `admin`) kept the old signature, which no longer matches. The last token is correctly signed, but its `exp`, 1000000000, was in 2001. <!-- capture: the 401 with its body; alice reaches app1; bad signature; token expired -->

What this check does not do, and a production one should: check `nbf`, `iss` and `aud` claims, accept the token from a cookie as well, rotate keys (several keys, picked by the header's `kid`), and verify RS256 or ES256 tokens from an identity provider's public key set. njs has `crypto.subtle` (WebCrypto) for those (`crypto.subtle.importKey` and `crypto.subtle.verify`; the `gen_hs_jwt` example in njs-examples uses it to sign). At that point a maintained service behind `auth_request`, or NGINX Plus's `auth_jwt`, may be less code to own.

## Subrequests and internal redirects

`r.subrequest(uri[, options])` sends a request to another **location of the same server**, inside nginx, and returns a Promise of the reply. It is how njs uses what nginx already does well: a location with `proxy_pass` and its timeouts, keep-alive, caching and logging. The options are `args`, `body`, `method` and `detached` (a subrequest whose reply nobody waits for, for logging or warming a cache). The reply has `status`, `responseText`, `responseBuffer` and `headersOut`. Two limits from the reference: a subrequest shares the client request's headers, and its answer must fit in `subrequest_output_buffer_size` (4k or 8k by default), or it fails.

`r.internalRedirect(uri)` moves the request to another URI or, with a leading `@`, a named location; the move happens when the handler has finished. Together they make a gate: ask the auth service, then hand the request to the application:

```sh runnable
sudo tee /etc/nginx/njs/auth.js > /dev/null <<'EOF'
async function gate(r) {
    const reply = await r.subrequest('/_auth');
    if (reply.status === 200) {
        r.variables.user = JSON.parse(reply.responseText).user;
        r.internalRedirect('@app');
        return;
    }
    if (reply.status === 401) {
        r.headersOut['WWW-Authenticate'] = 'Bearer realm="lab"';
        r.return(401, 'sign in first\n');
        return;
    }
    r.return(502, 'the auth service failed\n');
}

export default { gate };
EOF
sudo tee /etc/nginx/conf.d/account.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test;
    default_type text/plain;

    js_import auth.js;
    js_var $user;

    location /account/ {
        js_content auth.gate;
    }

    location = /_auth {
        internal;
        proxy_pass http://127.0.0.1:9001/auth;
        proxy_pass_request_body off;
        proxy_set_header Content-Length "";
    }

    location @app {
        proxy_set_header X-User $user;
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

- **`async function gate(r)`** with **`await r.subrequest('/_auth')`**: `js_content` may wait. While it waits, the worker serves other connections.
- **`location = /_auth`** is `internal`, so clients cannot call it, and proxies to lab-auth's `/auth`. Because the subrequest shares the client's headers, the `Authorization` header or `session` cookie arrives there by itself. `proxy_pass_request_body off;` and `proxy_set_header Content-Length "";` keep a client's request body out of the check, exactly as for `auth_request`.
- **`JSON.parse(reply.responseText).user`**: lab-auth's body is `{"user": "alice"}`. This is something `auth_request` cannot do: it sees only the status and headers of the check.
- **`r.variables.user = ...; r.internalRedirect('@app');`**: `$user` is a `js_var`, so it survives the redirect into `@app`, which sends it on as `X-User` and proxies to app1 with the original URI.

```console runnable
$ i=0; until curl -sS -m 10 http://example.test/account/ 2>/dev/null | grep -q sign || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -i http://example.test/account/
HTTP/1.1 401 Unauthorized
Server: nginx/1.31.8
Date: Tue, 17 Nov 2026 10:00:00 GMT
Content-Type: text/plain
Content-Length: 14
Connection: keep-alive
WWW-Authenticate: Bearer realm="lab"

sign in first
$ curl -sS -m 10 -b session=lab-token http://example.test/account/orders | jq -c '{app, path, user: .headers["X-User"]}'
{"app":"app1","path":"/account/orders","user":"alice"}
```

No session: lab-auth said 401 and the handler answered with a challenge. With the cookie: lab-auth said 200, the handler took the user from the JSON body, and app1 got the request for `/account/orders` with `X-User: alice`. <!-- capture: the 401 with WWW-Authenticate; alice at app1 with the path kept -->

**When `auth_request` is enough.** For "ask a service, allow on 2xx, copy a header", `auth_request` with `auth_request_set` is C, needs no script, and can cache the answers ([[access-control-and-auth]]). Reach for njs when the decision needs the reply's body, several calls, or logic between them. To call something outside nginx's locations, an arbitrary URL, use `ngx.fetch()`, in [the lesson after next](fetch-shared-dicts-and-timers).

## Common mistakes

```mistakes
- **`await` in a `js_set` function**: it is synchronous. Do the asynchronous work in `js_access` or `js_content` and store the result in a `js_var`.
- **Trusting the token's `alg` header**: fix the algorithm in your code.
- **Reading the payload before checking the signature**: until it verifies, it is client input.
- **Setting a plain variable from njs and expecting it after `r.internalRedirect`**: use `js_var`.
- **A subrequest to a URL**: `r.subrequest` takes a location of this server. For other hosts, `ngx.fetch`.
- **A large subrequest answer**: past `subrequest_output_buffer_size` the subrequest fails.
- **`return` in a location meant to be protected by `js_access`**: `return` answers in the rewrite phase, before the check. Answer from the content phase.
```

## Practice

```quiz
id: va-lazy
question: "A `js_set $v mod.f;` variable is read by `proxy_pass` and by `add_header` in one location. How often does `f` run for one request?"
options:
  - text: "Once: the first reference calls it and the value is cached for the request"
    correct: true
  - "Twice, once per reference"
  - "Once per worker, at start-up"
  - "Never: js_set runs only in the log phase"
explain: "With `nocache` it would run on each reference."
```

```quiz
id: va-unused
question: "A location never references `$v`, defined with js_set. What does the function cost in that location?"
options:
  - text: "Nothing: it runs only when the variable is read"
    correct: true
  - "One call per request in the rewrite phase"
  - "One call per request in the log phase"
  - "One call per reload"
explain: "Variables in nginx are evaluated lazily."
```

```quiz
id: va-access
question: "Inside a `js_access` handler, what do `return;`, `r.return(403)` and `r.decline()` do?"
options:
  - text: "Grant access, deny it with 403, and leave the decision to the other access modules"
    correct: true
  - "Deny, deny, and grant"
  - "Grant, deny with 403, and end the request with 500"
  - "All three grant; only an exception denies"
explain: "r.decline matters with `satisfy any`."
```

```quiz
id: va-alg
question: "Why does the JWT check compute HS256 without looking at the token's `alg`?"
options:
  - text: "A verifier that lets the token pick the algorithm can be tricked, for example by `alg: none`"
    correct: true
  - "njs cannot parse the header"
  - "The header is encrypted"
  - "HS256 is the only algorithm JWT defines"
explain: "RFC 8725 tells verifiers to fix the algorithms they accept."
```

```quiz
id: va-subrequest
question: "Which are true of `r.subrequest('/_auth')`? Choose all that apply."
options:
  - text: "It goes to a location of the same server, which can be `internal`"
    correct: true
  - text: "It carries the client request's headers"
    correct: true
  - text: "Its reply must fit in `subrequest_output_buffer_size`"
    correct: true
  - "It can fetch any URL on the internet"
explain: "For other hosts, use ngx.fetch."
```

```quiz
id: va-jsvar
question: "A handler sets a variable and calls `r.internalRedirect('@app')`. Which variable keeps its value in `@app`?"
options:
  - text: "One declared with `js_var`"
    correct: true
  - "One created with `set`"
  - "Any variable; redirects keep them all"
  - "None; use a cookie"
explain: "The docs: a js_var is not overwritten after a redirect, unlike variables created with set."
```

```task
id: va-roles-task
title: Editors only, by token
goal: |
  Protect `http://shop.example.test/admin/` with `js_access`: only a JWT signed with HS256 and the key `lab-jwt-secret`, with an `exp` in the future and the claim `"role": "editor"`, gets through to app1 (127.0.0.1:8081). app1 must receive the token's `sub` in `X-User` and its `role` in `X-Role`, never values the client sent. A missing, malformed, wrongly signed or expired token gets 401; a valid token with any other role gets 403. Write `/etc/nginx/njs/roles.js` and `/etc/nginx/conf.d/roles.conf`, and reload.
hints:
  - "Start from the lesson's `jwt.js`. Declare `js_var $jwt_sub;` and `js_var $jwt_role;` in the server."
  - "After the signature and expiry pass: `if (claims.role === 'editor') { ...set both...; return; } r.return(403, ...)`."
  - "`proxy_set_header X-User $jwt_sub;` and `proxy_set_header X-Role $jwt_role;` replace whatever the client sent."
setup: |
  @include shared/njs-base.sh
  nlab backends 2 > /dev/null
  @include shared/reload.sh
checks:
  - name: An editor's token reaches app1 with its sub and role, not the client's
    run: |
      @include shared/mkjwt.sh
      t=$(mk '{"sub":"bob","role":"editor","exp":2147483647}')
      curl -sS -m 10 -H "Authorization: Bearer $t" -H 'X-User: mallory' -H 'X-Role: root' http://shop.example.test/admin/x 2>&1 | jq -r '"\(.app) \(.headers["X-User"]) \(.headers["X-Role"])"' 2>&1
    expect: "app1 bob editor"
    within: 30
  - name: No token gets 401
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test/admin/x 2>&1
    expect: "401"
  - name: A token signed with another key gets 401
    run: |
      @include shared/mkjwt.sh
      t=$(mk '{"sub":"bob","role":"editor","exp":2147483647}' wrong-key)
      curl -sS -m 10 -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $t" http://shop.example.test/admin/x 2>&1
    expect: "401"
  - name: An expired token gets 401
    run: |
      @include shared/mkjwt.sh
      t=$(mk '{"sub":"bob","role":"editor","exp":1000000000}')
      curl -sS -m 10 -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $t" http://shop.example.test/admin/x 2>&1
    expect: "401"
  - name: A viewer's valid token gets 403
    run: |
      @include shared/mkjwt.sh
      t=$(mk '{"sub":"carol","role":"viewer","exp":2147483647}')
      curl -sS -m 10 -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $t" http://shop.example.test/admin/x 2>&1
    expect: "403"
solution: |
  sudo tee /etc/nginx/njs/roles.js > /dev/null <<'EOF'
  import crypto from 'crypto';

  const KEY = 'lab-jwt-secret';

  function check(r) {
      const m = (r.headersIn.Authorization || '').match(/^Bearer ([\w-]+)\.([\w-]+)\.([\w-]+)$/);
      if (m === null) {
          r.return(401, 'missing or malformed token\n');
          return;
      }
      const want = crypto.createHmac('sha256', KEY).update(`${m[1]}.${m[2]}`).digest('base64url').replace(/=+$/, '');
      if (want === m[3]) {
          let claims;
          try {
              claims = JSON.parse(Buffer.from(m[2], 'base64url').toString());
          } catch (e) {
              r.return(401, 'unreadable payload\n');
              return;
          }
          if (typeof claims.exp === 'number' && claims.exp * 1000 > Date.now()) {
              if (claims.role === 'editor') {
                  r.variables.jwt_sub = claims.sub;
                  r.variables.jwt_role = claims.role;
                  return;
              }
              r.return(403, 'editors only\n');
              return;
          }
          r.return(401, 'token expired\n');
          return;
      }
      r.return(401, 'bad signature\n');
  }

  export default { check };
  EOF
  sudo tee /etc/nginx/conf.d/roles.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      default_type text/plain;

      js_import roles.js;
      js_var $jwt_sub;
      js_var $jwt_role;

      location /admin/ {
          js_access roles.check;
          proxy_set_header X-User $jwt_sub;
          proxy_set_header X-Role $jwt_role;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: va-lane-task
title: A beta lane
goal: |
  On `http://admin.example.test/`, send requests that carry the cookie `beta=1` or the header `X-Beta: 1` to app2 (127.0.0.1:8082) and all others to app1 (127.0.0.1:8081), and show the choice in a response header `X-Lane: beta` or `X-Lane: stable`. Compute the lane with `js_set $lane` from a function in `/etc/nginx/njs/lane.js`, and proxy to upstream groups named `lane_stable` and `lane_beta` in `/etc/nginx/conf.d/lane.conf`. Reload.
hints:
  - "`r.variables.cookie_beta === '1' || r.headersIn['X-Beta'] === '1'`."
  - "`proxy_pass http://lane_$lane;` and `add_header X-Lane $lane always;`."
setup: |
  @include shared/njs-base.sh
  nlab backends 2 > /dev/null
  @include shared/reload.sh
checks:
  - name: A plain request takes the stable lane to app1
    run: |
      curl -sS -m 10 -o /dev/null -D - http://admin.example.test/ 2>&1 | tr -d '\r' | awk -F': ' 'tolower($1) == "x-app" { a = $2 } tolower($1) == "x-lane" { l = $2 } END { print a, l }'
    expect: "app1 stable"
    within: 30
  - name: The beta cookie takes the beta lane to app2
    run: |
      curl -sS -m 10 -o /dev/null -D - -b beta=1 http://admin.example.test/ 2>&1 | tr -d '\r' | awk -F': ' 'tolower($1) == "x-app" { a = $2 } tolower($1) == "x-lane" { l = $2 } END { print a, l }'
    expect: "app2 beta"
  - name: The X-Beta header takes the beta lane to app2
    run: |
      curl -sS -m 10 -o /dev/null -D - -H 'X-Beta: 1' http://admin.example.test/ 2>&1 | tr -d '\r' | awk -F': ' 'tolower($1) == "x-app" { a = $2 } tolower($1) == "x-lane" { l = $2 } END { print a, l }'
    expect: "app2 beta"
  - name: The lane is computed by js_set
    run: grep -Eq '^[[:space:]]*js_set[[:space:]]+\$lane[[:space:]]' /etc/nginx/conf.d/lane.conf 2>/dev/null && echo js_set || echo "no js_set \$lane in lane.conf"
    expect: "js_set"
solution: |
  sudo tee /etc/nginx/njs/lane.js > /dev/null <<'EOF'
  function lane(r) {
      if (r.variables.cookie_beta === '1' || r.headersIn['X-Beta'] === '1') {
          return 'beta';
      }
      return 'stable';
  }

  export default { lane };
  EOF
  sudo tee /etc/nginx/conf.d/lane.conf > /dev/null <<'EOF'
  upstream lane_stable { server 127.0.0.1:8081; }
  upstream lane_beta { server 127.0.0.1:8082; }

  server {
      listen 80;
      server_name admin.example.test;

      js_import lane.js;
      js_set $lane lane.lane;

      location / {
          proxy_pass http://lane_$lane;
          add_header X-Lane $lane always;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
