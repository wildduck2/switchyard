---
id: middlewares-for-access-and-limits
title: "Middlewares for access, limits and failures"
summary: "The access phase of nginx, auth_basic, auth_request, allow and deny, and its limits, limit_req and limit_conn, are middlewares in Traefik, and so are its answers to failing back ends. Put BasicAuth on the same htpasswd file nginx reads, check requests with ForwardAuth against the lab's auth service and see the service's whole answer reach the client where auth_request sends nginx's own page, allow addresses with IPAllowList, limit rates with RateLimit and its 429 with Retry-After against limit_req's 503 by default, cap concurrent requests with InFlightReq against limit_conn, retry a dead server with Retry, and watch CircuitBreaker take a failing route out for ten seconds, something open-source nginx does only per server."
minutes: 40
objectives:
  - "Protect a route with BasicAuth from an htpasswd file, pass the user on and drop the Authorization header, and compare auth_basic"
  - "Check requests with ForwardAuth, and say what reaches the client for each answer of the auth service, compared with auth_request"
  - "Allow client addresses with IPAllowList and compare allow and deny"
  - "Limit request rates with RateLimit, read its 429, Retry-After and X-Retry-In, and compare limit_req with burst, nodelay and limit_req_status"
  - "Cap concurrent requests with InFlightReq and know its default key, compared with limit_conn"
  - "Retry failed connections with Retry and open a route's circuit with CircuitBreaker, compared with proxy_next_upstream and max_fails"
sources:
  - title: "Traefik: BasicAuth"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/basicauth/
  - title: "Traefik: ForwardAuth"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/forwardauth/
  - title: "Traefik: IPAllowList"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/ipallowlist/
  - title: "Traefik: RateLimit"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/ratelimit/
  - title: "Traefik: InFlightReq"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/inflightreq/
  - title: "Traefik: Retry"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/retry/
  - title: "Traefik: CircuitBreaker"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/circuitbreaker/
  - title: "nginx: ngx_http_auth_request_module"
    url: https://nginx.org/en/docs/http/ngx_http_auth_request_module.html
  - title: "nginx: ngx_http_limit_req_module"
    url: https://nginx.org/en/docs/http/ngx_http_limit_req_module.html
  - title: "nginx: ngx_http_limit_conn_module"
    url: https://nginx.org/en/docs/http/ngx_http_limit_conn_module.html
  - title: "nginx: ngx_http_proxy_module"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
---

## Traefik, back ends, the auth service and a password file

Traefik as in the first lesson, two back ends, the lab's auth service on 127.0.0.1:9001, and one htpasswd file that both servers will read:

```sh runnable
@include shared/traefik-on-8480.sh
nlab backends 2
nlab auth
printf '%s\n' lab-pass | htpasswd -i -c ~/lab/admin.htpasswd admin
chmod 644 ~/lab/admin.htpasswd
```

`htpasswd -i` reads the password from standard input instead of asking twice, and `-c` creates the file. Its default hash is Apache's MD5 variant, a line `admin:$apr1$...`, which both nginx and Traefik read. Mode 644 lets nginx's workers read it; Traefik runs as the learner and could read it anyway.

## Who may come in

Three routes, each with one access middleware:

```sh runnable
cat > ~/lab/traefik/dynamic/access.yml <<'EOF'
http:
  routers:
    admin:
      entryPoints: [web]
      rule: "Host(`admin.example.test`)"
      middlewares: [admin-auth]
      service: pair
    shop:
      entryPoints: [web]
      rule: "Host(`shop.example.test`)"
      middlewares: [sso]
      service: pair
    internal:
      entryPoints: [web]
      rule: "Host(`static.example.test`)"
      middlewares: [local-only]
      service: pair
  middlewares:
    admin-auth:
      basicAuth:
        usersFile: /home/learner/lab/admin.htpasswd
        realm: admin
        headerField: X-Auth-User
        removeHeader: true
    sso:
      forwardAuth:
        address: http://127.0.0.1:9001/auth
        authResponseHeaders: [X-User]
    local-only:
      ipAllowList:
        sourceRange: [127.0.0.1/32, 192.0.2.0/24]
  services:
    pair:
      loadBalancer:
        servers:
          - url: "http://127.0.0.1:8081"
          - url: "http://127.0.0.1:8082"
EOF
```

And the same three on nginx:

```sh runnable
sudo tee /etc/nginx/conf.d/access.conf > /dev/null <<'EOF'
upstream pair {
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}
server {
    listen 80;
    server_name admin.example.test;

    location / {
        auth_basic "admin";
        auth_basic_user_file /home/learner/lab/admin.htpasswd;
        proxy_set_header X-Auth-User $remote_user;
        proxy_set_header Authorization "";
        proxy_pass http://pair;
    }
}
server {
    listen 80;
    server_name shop.example.test;

    location / {
        auth_request /_auth;
        auth_request_set $user $upstream_http_x_user;
        proxy_set_header X-User $user;
        proxy_pass http://pair;
    }
    location = /_auth {
        internal;
        proxy_pass http://127.0.0.1:9001/auth;
        proxy_pass_request_body off;
        proxy_set_header Content-Length "";
        proxy_set_header X-Original-URI $request_uri;
    }
}
server {
    listen 80;
    server_name static.example.test;

    location / {
        allow 127.0.0.1;
        allow 192.0.2.0/24;
        deny all;
        proxy_pass http://pair;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

### BasicAuth

- **`basicAuth.usersFile`**: an htpasswd file, one `user:hash` per line; Traefik accepts MD5 (`$apr1$`), SHA1 and bcrypt hashes. `users` takes the same lines inline in the configuration; given both, the two are merged. The file is read when the configuration loads, so a new user means touching the routing configuration, where nginx reads `auth_basic_user_file` on every request and needs no reload at all.
- **`realm: admin`**: the name in `WWW-Authenticate: Basic realm="admin"`, which browsers show in the password box; `traefik` by default. nginx's realm is the `auth_basic` value.
- **`headerField: X-Auth-User`**: put the user's name in this request header for the back end, what `proxy_set_header X-Auth-User $remote_user;` does on nginx.
- **`removeHeader: true`**: drop `Authorization` before the request goes on, so the back end never sees the password. It is `false` by default, and nginx passes the header on by default too, hence `proxy_set_header Authorization "";` (an empty value removes a header).

In a Docker label or a Compose file, every `$` of a hash must be doubled to `$$`, or Compose eats it as a variable.

```console runnable
$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://admin.example.test:8480/ 2>/dev/null | grep -q 401 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for b in http://admin.example.test http://admin.example.test:8480; do printf '%-32s' $b; curl -sS -m 10 -o /dev/null -D - "$b/" | tr -d '\r' | grep -i -E '^(HTTP|www-authenticate)' | tr '\n' ' '; echo; done
http://admin.example.test       HTTP/1.1 401 Unauthorized WWW-Authenticate: Basic realm="admin"
http://admin.example.test:8480  HTTP/1.1 401 Unauthorized Www-Authenticate: Basic realm="admin"
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -u admin:wrong http://admin.example.test:8480/
401
$ for b in http://admin.example.test http://admin.example.test:8480; do curl -sS -m 10 -u admin:lab-pass "$b/" | jq -c '{app, user: .headers["X-Auth-User"], authorization: .headers["Authorization"]}'; done
{"app":"app1","user":"admin","authorization":null}
{"app":"app1","user":"admin","authorization":null}
```
<!-- capture: both answer 401 with realm admin, Traefik's header written Www-Authenticate; a wrong password is 401; with the right one both back ends see X-Auth-User admin and no Authorization; which app answers varies -->

The same file worked on both. Traefik writes the header name as `Www-Authenticate`, the form Go gives every header name; names are case-insensitive, so clients do not care, but a `grep` for `^WWW-Authenticate` would miss it, which is why these commands use `grep -i`. Traefik's 401 body is the plain text `401 Unauthorized`, nginx's an HTML page.

### ForwardAuth

- **`forwardAuth.address`**: the auth service. For every request Traefik sends it a GET with the client's headers (`authRequestHeaders` lists the only ones to copy) and `X-Forwarded-Method`, `-Proto`, `-Host`, `-Uri` and `-For` describing the original request. No body unless `forwardBody: true`, bounded by `maxBodySize`; `preserveRequestMethod: true` sends the client's method instead of GET.
- **`authResponseHeaders: [X-User]`**: when the service answers 2xx, copy these headers from its answer into the request that goes on, like `auth_request_set $user $upstream_http_x_user;` with `proxy_set_header X-User $user;`.

```console runnable
$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test:8480/ 2>/dev/null | grep -q 401 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for b in http://shop.example.test http://shop.example.test:8480; do echo "== $b"; curl -sS -m 10 -D - "$b/" | tr -d '\r' | grep -i -E '^(HTTP|www-authenticate)|<title>|"error"'; done
== http://shop.example.test
HTTP/1.1 401 Unauthorized
WWW-Authenticate: Bearer realm="lab"
<head><title>401 Authorization Required</title></head>
== http://shop.example.test:8480
HTTP/1.1 401 Unauthorized
Www-Authenticate: Bearer realm="lab"
{"error": "unauthorized"}
$ for b in http://shop.example.test http://shop.example.test:8480; do curl -sS -m 10 -H 'Authorization: Bearer lab-token' "$b/" | jq -c '{app, user: .headers["X-User"]}'; done
{"app":"app2","user":"alice"}
{"app":"app2","user":"alice"}
```
<!-- capture: both deny with 401 and the service's Bearer header; nginx's body is its own HTML page, Traefik's is the service's JSON; with the token both back ends see X-User alice -->

With the token, both let the request through with `X-User: alice`. Without it, the difference is the body. nginx's `auth_request` uses only the status of the subrequest: "If it returns 401 or 403, the access is denied with the corresponding error code", "the client also receives the 'WWW-Authenticate' header", and the page is nginx's; any other status is an error, a 500. Traefik's rule is simpler: a 2xx lets the request through, and **any other answer goes to the client as it is**, status, headers and body. So an auth service that answers 302 to a login page works with Traefik as it is, where nginx turns the 302 into a 500 and needs `error_page 401 = @login;` with a redirect of its own ([[access-control-and-auth]]). Since 3.7 ForwardAuth can also turn a 401 into a redirect to a sign-in URL itself. Note the `/_auth` location nginx needs and Traefik does not: the subrequest is a location of its own, with the body and its length removed by hand.

### IPAllowList

- **`ipAllowList.sourceRange`**: the addresses and CIDR ranges allowed; everyone else gets 403 (`rejectStatusCode` changes it). In Traefik 2 it was called IPWhiteList.
- **`ipStrategy`**: by default the client is the address of the connection. Behind another proxy, `ipStrategy.depth: 1` takes the last address in `X-Forwarded-For` instead, and `excludedIPs` skips known proxies, nginx's `set_real_ip_from` and `real_ip_header` ([[access-control-and-auth]]). Never use them where clients connect directly: they can write `X-Forwarded-For` themselves.

```console runnable
$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test:8480/ 2>/dev/null | grep -q 200 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for src in 127.0.0.1 127.0.0.2; do for b in http://static.example.test http://static.example.test:8480; do printf '%-10s %-33s' $src $b; curl -sS -m 10 --interface $src -o /dev/null -w '%{http_code}\n' "$b/"; done; done
127.0.0.1  http://static.example.test        200
127.0.0.1  http://static.example.test:8480   200
127.0.0.2  http://static.example.test        403
127.0.0.2  http://static.example.test:8480   403
```
<!-- capture: 127.0.0.1 gets 200 from both, 127.0.0.2 gets 403 from both -->

`--interface 127.0.0.2` makes curl connect from that address: Linux answers the whole 127.0.0.0/8 on the loopback interface, so one machine can play several clients. nginx checks `allow` and `deny` lines in order and stops at the first match; Traefik has only an allow list, with everything else refused.

## Limits

```sh runnable
cat > ~/lab/traefik/dynamic/limits.yml <<'EOF'
http:
  routers:
    api:
      entryPoints: [web]
      rule: "Host(`api.example.test`)"
      middlewares: [api-limit]
      service: pair
    www:
      entryPoints: [web]
      rule: "Host(`www.example.test`)"
      middlewares: [one-at-a-time]
      service: pair
  middlewares:
    api-limit:
      rateLimit:
        average: 5
        period: 1s
        burst: 10
    one-at-a-time:
      inFlightReq:
        amount: 1
EOF
sudo tee /etc/nginx/conf.d/limits.conf > /dev/null <<'EOF'
limit_req_zone $binary_remote_addr zone=api:10m rate=5r/s;
limit_conn_zone $host zone=perhost:10m;

server {
    listen 80;
    server_name api.example.test;

    location / {
        limit_req zone=api burst=10 nodelay;
        limit_req_status 429;
        proxy_pass http://pair;
    }
}
server {
    listen 80;
    server_name www.example.test;

    location / {
        limit_conn perhost 1;
        limit_conn_status 429;
        proxy_pass http://pair;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

### RateLimit

- **`rateLimit.average: 5`** and **`period: 1s`**: the rate, 5 requests per second. `average: 0`, the default, means no limit. A rate under one per second is a longer `period`, `average: 30` with `period: 1m`, where nginx writes `30r/m`.
- **`burst: 10`**: the size of the token bucket, the requests a client may send at once above the rate; 1 by default.
- The key is the client's address by default. **`sourceCriterion`** changes it: `ipStrategy` (as in IPAllowList), `requestHeaderName: X-Api-Key` for a limit per key, or `requestHost: true` for one per host name. nginx's key is the first argument of `limit_req_zone`, any variable.

On nginx, **`limit_req zone=api burst=10 nodelay;`** with **`rate=5r/s`** is the same bucket; `nodelay` serves the burst at once instead of spacing it out. **`limit_req_status 429;`** is needed because nginx refuses with 503 by default.

Twenty requests from one address to each, then a closer look at Traefik's refusals:

```console runnable
$ i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for b in http://api.example.test http://api.example.test:8480; do printf '%-30s' $b; for i in $(seq 20); do curl -sS -m 10 --interface 127.0.0.3 -o /dev/null -w '%{http_code}\n' "$b/"; done | sort | uniq -c | tr -s ' \n' ' '; echo; done
http://api.example.test        11 200 9 429
http://api.example.test:8480   12 200 8 429
$ for i in $(seq 20); do curl -sS -m 10 --interface 127.0.0.3 -o /dev/null -D - http://api.example.test:8480/ | tr -d '\r' | grep -i -E '^(HTTP|retry-after|x-retry-in)'; done | grep -A2 ' 429 ' | head -n 3
HTTP/1.1 429 Too Many Requests
Retry-After: 1
X-Retry-In: 163.2ms
```
<!-- capture: each server lets about 11 of 20 through and answers the rest 429 (the counts vary with timing); Traefik's 429 has Retry-After in whole seconds and X-Retry-In with a fraction -->

Both let the burst through and refuse the rest with 429, and a few more pass as tokens come back during the loop. Traefik's refusal tells the client when to come back: **`Retry-After`** in whole seconds, rounded up, the standard header, and **`X-Retry-In`** with the exact wait. Its body is `Too Many Requests`. nginx sends no `Retry-After` unless you add one ([[rate-and-connection-limits]]). One more difference: a Traefik request that would only have to wait a little, at most half the time between two tokens (here 100 ms), is held for that time instead of refused, where nginx with `nodelay` refuses at once and without it holds everything up to the burst.

Each Traefik instance counts on its own, as each nginx does. Traefik can keep the counters in Redis (`redis.endpoints`) so that several replicas share one limit; nginx shares a zone across a cluster only with NGINX Plus's `sync`.

### InFlightReq

- **`inFlightReq.amount: 1`**: at most one request at a time in progress; the next ones get 429 at once.
- Its key defaults to **the request's host**, not the client: all clients of `www.example.test` share the one slot. `sourceCriterion` with `ipStrategy` makes it per client. nginx's `limit_conn` key is the variable in `limit_conn_zone`, here `$host` to match.

Three requests at the same time, each taking two seconds at the back end:

```console runnable
$ for b in http://www.example.test http://www.example.test:8480; do printf '%-30s' $b; seq 3 | xargs -P 3 -I @@ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' "$b/slow?s=2" | sort | tr '\n' ' '; echo; done
http://www.example.test        200 429 429
http://www.example.test:8480   200 429 429
```
<!-- capture: on each server one request gets 200 and two get 429 -->

`seq 3` gives three input lines, and `xargs -P 3 -I @@` runs the curl once per line, three at a time (`@@` would be replaced by the line, and the command does not use it). On nginx, `limit_conn` counts a connection "only if it has a request being processed by the server and the whole request header has already been read", and `limit_conn_status 429;` replaced its default 503.

## When back ends fail

```sh runnable
cat > ~/lab/traefik/dynamic/failures.yml <<'EOF'
http:
  routers:
    sturdy:
      entryPoints: [web]
      rule: "Host(`example.test`)"
      middlewares: [breaker, again]
      service: pair
  middlewares:
    again:
      retry:
        attempts: 2
    breaker:
      circuitBreaker:
        expression: "ResponseCodeRatio(500, 600, 0, 600) > 0.5"
EOF
```

### Retry

- **`retry.attempts: 2`**: try a request up to twice in all. It "retries requests a given number of times to a backend server if that server does not reply": a refused or broken connection. Each attempt goes through the load balancer again, so the second one usually lands on another server. `initialInterval` adds an exponential pause between attempts, `timeout` bounds them all, and POST, LOCK and PATCH are not retried unless `retryNonIdempotentMethod: true`.
- As soon as a server answers, Retry stops, "regardless of the response status", unless the 3.7 option `status` lists codes to retry on.

`static.example.test` reaches the same `pair` without Retry, `example.test` with it. Stop `app1`:

```console runnable
$ i=0; until curl -sS -m 10 http://example.test:8480/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ nlab kill app1
app1 stopped
$ for h in static.example.test example.test; do printf '%-21s' $h; for i in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null -w '%{http_code} ' "http://$h:8480/"; done; echo; done
static.example.test  502 200 502 200 502 200
example.test         200 200 200 200 200 200
$ nlab revive app1
app1 on http://127.0.0.1:8081
```
<!-- capture: without Retry every other request is a 502; with it all six are 200 -->

This is what nginx does by default: `proxy_next_upstream error timeout` tries the next server when the connection fails or times out, `proxy_next_upstream_tries` (0, no limit) and `proxy_next_upstream_timeout` bound it, non-idempotent requests are passed on only with `non_idempotent`, and `http_500`, `http_502`, `http_503` and the others add statuses. Traefik needs the middleware, and a health check or `passiveHealthCheck` to stop trying the dead server first ([[health-failover-and-affinity]]).

### CircuitBreaker

- **`circuitBreaker.expression`**: when to open the circuit. `ResponseCodeRatio(500, 600, 0, 600)` is the share of answers with a status from 500 to 599 among all answers from 0 to 599; above 0.5, more than half are server errors. The other measures are `NetworkErrorRatio()` and `LatencyAtQuantileMS(50.0)` (the median latency in milliseconds), and `&&` and `||` combine them.
- While **closed**, it checks the expression every `checkPeriod` (100 ms). When it is true, the circuit **opens**: for `fallbackDuration` (10 s) Traefik answers every request on the route with `responseCode`, 503, without asking any server. Then it is **recovering** for `recoveryDuration` (10 s), letting more and more traffic through, and closes again if the expression stays false.

`breaker` comes first in the list so it sees the answers after Retry has done its work. Ask for server errors until it opens, then try an ordinary page:

```console runnable
$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://example.test:8480/status/500)" = 503 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.1; done; echo "open after $i errors"
open after 3 errors
$ curl -sS -m 10 -o /dev/null -D - http://example.test:8480/ | tr -d '\r' | grep -E '^(HTTP|X-App)'
HTTP/1.1 503 Service Unavailable
$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://example.test:8480/)" = 200 ] || [ $i -ge 120 ]; do i=$((i+1)); sleep 0.25; done; echo "closed again after about $((i / 4)) s"
closed again after about 10 s
```
<!-- capture: the circuit opens after some 500s (how many depends on the 200s still in its ten-second window); then even / gets 503 with no X-App; it lets requests through again after about ten seconds -->

The 503 for `/` has no `X-App`: no back end saw it. That is the point of a breaker: a back end in trouble gets a rest instead of more load, and clients get a fast answer instead of a slow failure. Open-source nginx has no breaker for a route. Its nearest tool works per server: `max_fails` and `fail_timeout` take one server out after failed attempts, where "failed" is whatever `proxy_next_upstream` counts, so adding `http_500` there makes 500s count too. When every server is out, nginx answers 502 at once, which ends in the same place by another road.

```mistakes
- **Forgetting `removeHeader: true`, or `proxy_set_header Authorization "";`.** The back end receives the password with every request.
- **Expecting nginx's `auth_request` to pass the service's body.** Only the status and, for a 401, `WWW-Authenticate` reach the client; Traefik passes the whole answer.
- **Trusting `X-Forwarded-For` with `ipStrategy.depth` on an entry point clients reach directly.** Anyone can write the header.
- **Expecting 429 from nginx by default.** `limit_req_status` and `limit_conn_status` are 503 until you set them.
- **InFlightReq without `sourceCriterion`.** The default key is the host, so one client's slow requests take the slots of everyone else.
- **Expecting Retry to retry a 500.** It retries only when no answer came, unless 3.7's `status` lists codes.
- **A circuit breaker placed after Retry in the list.** It then sees each attempt's failure instead of the final answer.
```

## Practice

```quiz
id: ac-auth-answer
question: "An auth service answers 401 with `WWW-Authenticate: Bearer realm=\"lab\"` and the JSON body `{\"error\": \"unauthorized\"}`. What does the client get from Traefik's ForwardAuth and from nginx's auth_request?"
options:
  - text: "Traefik: the service's 401 with its header and JSON body. nginx: a 401 with the service's WWW-Authenticate and nginx's own HTML page"
    correct: true
  - "Both: the service's whole answer"
  - "Both: a 401 page of their own, without WWW-Authenticate"
  - "Traefik: 403. nginx: 401"
explain: "auth_request uses the subrequest's status and, for a 401, its WWW-Authenticate. ForwardAuth returns any non-2xx answer as it is."
```

```quiz
id: ac-login-redirect
question: "The auth service answers 302 to a login page when there is no session. What reaches the browser?"
options:
  - text: "From Traefik, the 302; from nginx, a 500 unless error_page handles it"
    correct: true
  - "The 302 from both"
  - "A 500 from both"
  - "A 401 from both"
explain: "auth_request treats any status but 2xx, 401 and 403 as an error."
```

```quiz
id: ac-limit-status
question: "A client goes over the limit. Which status and headers does it get from Traefik's RateLimit and from nginx's limit_req with no limit_req_status?"
options:
  - "429 from both, with Retry-After"
  - text: "429 with Retry-After and X-Retry-In from Traefik; 503 without Retry-After from nginx"
    correct: true
  - "503 from both"
  - "429 from nginx, 503 from Traefik"
explain: "limit_req_status defaults to 503; Traefik always answers 429 and says when to come back."
```

```quiz
id: ac-inflight-key
question: "InFlightReq has `amount: 10` and no sourceCriterion. What is limited?"
options:
  - "Ten requests in progress per client address"
  - text: "Ten requests in progress per host name, all clients together"
    correct: true
  - "Ten requests per second per client"
  - "Ten connections per back end server"
explain: "Its default criterion is the request host. Use sourceCriterion.ipStrategy for a limit per client."
```

```quiz
id: ac-retry-500
question: "A router has Retry with `attempts: 3` and no `status` option. The first server answers 500. What does the client get?"
options:
  - text: "The 500: Retry stops as soon as a server answers"
    correct: true
  - "A 200 from the next server"
  - "A 502"
  - "A 503 from Retry after three attempts"
explain: "Retry acts when the server does not reply. 3.7 added status codes to retry on; nginx needs http_500 in proxy_next_upstream."
```

```task
id: ac-sso
title: Single sign-on in front of the admin site
goal: |
  The setup started Traefik as in the lesson, two back ends and the lab's auth service on `127.0.0.1:9001` (`GET /auth` answers 200 with `X-User: alice` for `Authorization: Bearer lab-token`, else 401 with `WWW-Authenticate: Bearer realm="lab"`).

  Route `admin.example.test` on the `web` entry point to `app1` and `app2`, checked by that service with ForwardAuth, so that a request without the token gets the service's 401 and a request with it reaches a back end carrying `X-User: alice`.
hints:
  - "A `forwardAuth` middleware with `address: http://127.0.0.1:9001/auth`."
  - "`authResponseHeaders: [X-User]` copies the service's header into the request that goes on."
  - "`curl -sS -m 10 -H 'Authorization: Bearer lab-token' http://admin.example.test:8480/ | jq .headers` shows what the back end received."
setup: |
  nlab backends 2 > /dev/null
  nlab auth > /dev/null
  @include shared/traefik-on-8480.sh
checks:
  - name: Without the token, the service's 401 and Bearer challenge
    run: |
      h=$(curl -sS -m 10 -o /dev/null -D - http://admin.example.test:8480/ 2>&1 | tr -d '\r')
      { printf '%s\n' "$h" | head -n 1 | cut -d' ' -f2; printf '%s\n' "$h" | grep -i '^www-authenticate:' | cut -d' ' -f2-; } | tr '\n' ' '
    expect: '401 Bearer realm="lab"'
    within: 30
  - name: With the token, a back end receives X-User alice
    run: |
      curl -sS -m 10 -H 'Authorization: Bearer lab-token' http://admin.example.test:8480/ 2>&1 | jq -r '"\(.app) \(.headers["X-User"])"' 2>&1 | sed 's/^app[12] /backend /'
    expect: backend alice
    within: 30
  - name: A wrong token is refused
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}' -H 'Authorization: Bearer nope' http://admin.example.test:8480/ 2>&1
    expect: "401"
    within: 30
solution: |
  cat > ~/lab/traefik/dynamic/admin.yml <<'EOF'
  http:
    routers:
      admin:
        entryPoints: [web]
        rule: "Host(`admin.example.test`)"
        middlewares: [sso]
        service: pair
    middlewares:
      sso:
        forwardAuth:
          address: http://127.0.0.1:9001/auth
          authResponseHeaders: [X-User]
    services:
      pair:
        loadBalancer:
          servers:
            - url: "http://127.0.0.1:8081"
            - url: "http://127.0.0.1:8082"
  EOF
```

```task
id: ac-limit
title: The same rate limit on both
goal: |
  The setup started Traefik and two back ends, and put `api.example.test` on both servers without a limit: nginx in `/etc/nginx/conf.d/api.conf` (port 80), Traefik in `~/lab/traefik/dynamic/api.yml` (port 8480).

  Limit each client address on both to **5 requests a second with a burst of 10**, and make both refuse with **429**. A quick series of 30 requests from one address must then get some 200s and some 429s from each server, and Traefik's 429 must carry `Retry-After`.
hints:
  - "nginx: `limit_req_zone $binary_remote_addr zone=api:10m rate=5r/s;` in the http context (top of the file), and in the location `limit_req zone=api burst=10 nodelay;` and `limit_req_status 429;`."
  - "Traefik: a `rateLimit` middleware with `average: 5`, `period: 1s`, `burst: 10`, listed in the router's `middlewares`."
  - "Rewrite each file whole with a heredoc; after `sudo nginx -t && sudo nginx -s reload`, wait a moment before testing."
setup: |
  nlab backends 2 > /dev/null
  @include shared/traefik-on-8480.sh
  cat > /home/learner/lab/traefik/dynamic/api.yml <<'EOF'
  http:
    routers:
      api:
        entryPoints: [web]
        rule: "Host(`api.example.test`)"
        service: pair
    services:
      pair:
        loadBalancer:
          servers:
            - url: "http://127.0.0.1:8081"
            - url: "http://127.0.0.1:8082"
  EOF
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  upstream pair {
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
  }
  server {
      listen 80;
      server_name api.example.test;

      location / {
          proxy_pass http://pair;
      }
  }
  EOF
  sudo nginx -t 2>/dev/null && sudo nginx -s reload
checks:
  - name: nginx answers 30 quick requests with 200 and 429
    run: |
      for i in $(seq 30); do curl -sS -m 10 --interface 127.0.0.4 -o /dev/null -w '%{http_code}\n' http://api.example.test/ 2>&1; done | sort -u | tr '\n' ' '
    expect: 200 429
    within: 30
  - name: Traefik answers 30 quick requests with 200 and 429
    run: |
      for i in $(seq 30); do curl -sS -m 10 --interface 127.0.0.5 -o /dev/null -w '%{http_code}\n' http://api.example.test:8480/ 2>&1; done | sort -u | tr '\n' ' '
    expect: 200 429
    within: 30
  - name: Traefik's 429 carries Retry-After
    run: |
      for i in $(seq 30); do curl -sS -m 10 --interface 127.0.0.6 -o /dev/null -D - http://api.example.test:8480/ 2>&1 | tr -d '\r' | grep -i '^retry-after:'; done | head -n 1 | cut -d: -f1 | grep . || echo "no Retry-After in 30 answers"
    expect: Retry-After
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  limit_req_zone $binary_remote_addr zone=api:10m rate=5r/s;

  upstream pair {
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
  }
  server {
      listen 80;
      server_name api.example.test;

      location / {
          limit_req zone=api burst=10 nodelay;
          limit_req_status 429;
          proxy_pass http://pair;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
  cat > ~/lab/traefik/dynamic/api.yml <<'EOF'
  http:
    routers:
      api:
        entryPoints: [web]
        rule: "Host(`api.example.test`)"
        middlewares: [api-limit]
        service: pair
    middlewares:
      api-limit:
        rateLimit:
          average: 5
          period: 1s
          burst: 10
    services:
      pair:
        loadBalancer:
          servers:
            - url: "http://127.0.0.1:8081"
            - url: "http://127.0.0.1:8082"
  EOF
```
