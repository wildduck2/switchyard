---
id: filters-and-extensions
title: "Filters, Lua and external authorization"
summary: "Envoy's HTTP filters run in the order you list them, the router last, where nginx runs its modules in fixed phases. Map the built-in filters to the nginx modules that do the same jobs, answer and change requests with a Lua filter, put external authorization in front of a cluster and compare it with auth_request (which headers the auth service sees, what the client gets on a refusal, how to turn it off on one route), watch the order of two filters change who gets an answer, and meet the other ways to extend Envoy: external processing over gRPC, Wasm, dynamic modules and C++. Then the jobs Envoy does not do: files from disk, a production cache, FastCGI."
minutes: 35
objectives:
  - Explain how HTTP filters run in list order on the request and in reverse on the response, and compare that with nginx's phases
  - Map Envoy's built-in HTTP filters to the nginx modules that do the same jobs
  - Answer a request and add headers with a Lua filter, and compare it with njs
  - Configure the ext_authz filter with an HTTP auth service, pass a header from it to the back end, and turn it off on one route
  - Compare ext_authz with auth_request on the headers sent, the refusal sent back and the behaviour when the service fails
  - Name external processing, Wasm, dynamic modules and C++ filters, and the jobs Envoy leaves to other servers
sources:
  - title: "Envoy: Lua filter (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/configuration/http/http_filters/lua_filter.rst
  - title: "Envoy API: ext_authz.proto (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/extensions/filters/http/ext_authz/v3/ext_authz.proto
  - title: "Envoy source: ext_authz filter factory (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/filters/http/ext_authz/config.cc
  - title: "Envoy: external processing filter (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/configuration/http/http_filters/ext_proc_filter.rst
  - title: "Envoy: dynamic modules (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/advanced/dynamic_modules.rst
  - title: "Envoy: cache filter (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/configuration/http/http_filters/cache_filter.rst
  - title: "Envoy source: extensions and their status (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/extensions_metadata.yaml
  - title: "Envoy API: route.proto (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/route/v3/route.proto
  - title: "Envoy API: http_connection_manager.proto (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/extensions/filters/network/http_connection_manager/v3/http_connection_manager.proto
  - title: "nginx: ngx_http_auth_request_module"
    url: https://nginx.org/en/docs/http/ngx_http_auth_request_module.html
---

## Filters run in the order you write

An HTTP request inside Envoy passes through the connection manager's `http_filters` list:

- On the way in (Envoy calls it **decoding**), each filter sees the request headers, then the body, then the trailers, **in list order**. The last filter is the router, which sends the request to a cluster.
- On the way out (**encoding**), the response passes the filters **in reverse order**.
- Any filter can stop the walk: answer by itself (a **local reply**), refuse, or pause while it asks another service and resume when the answer comes.

nginx has no list. It runs a request through fixed **phases** (post-read, server rewrite, find location, rewrite, preaccess, access, content, log), and each module registers its handler in a phase when nginx is built ([[the-configuration-language]]). Where you write a directive inside a `location` does not change when it runs, which surprises people: `return` belongs to the rewrite phase and runs before `allow`, `deny`, `auth_basic` and `auth_request` in the access phase, so a `location` that pairs `return` with an access check answers everyone. In Envoy, a filter listed before the authorization filter runs before it, and one listed after runs after it. The order is yours, and so are its mistakes.

The official build has dozens of HTTP filters, each named `envoy.filters.http.` and a short name. The ones that do jobs nginx does, by their short names:

| Envoy filter | What it does | nginx |
| --- | --- | --- |
| `envoy.filters.http.router` | sends to a cluster; always last | `proxy_pass` |
| `cors` | CORS preflight and headers per route | `add_header` with `map` ([[headers-and-cors]]) |
| `compressor` | gzip, brotli or zstd responses | `gzip`; brotli and zstd from third-party modules ([[compression-and-response-filters]]) |
| `local_ratelimit` | token bucket per Envoy, per route or descriptor | `limit_req` ([[rate-and-connection-limits]]) |
| `ratelimit` | asks a global rate limit service over gRPC | none built in |
| `rbac` | allow or deny by address, header, path or client certificate | `allow`, `deny`, `map` ([[access-control-and-auth]]) |
| `jwt_authn` | checks JWTs against keys from a URL or inline | NGINX Plus's `auth_jwt`; in open source, njs or an auth service |
| `oauth2` | the OAuth 2 login flow with a cookie | NGINX Plus's OIDC module; in open source, oauth2-proxy behind `auth_request` |
| `ext_authz` | asks an HTTP or gRPC service, below | `auth_request` |
| `lua` | runs a Lua script, below | njs ([[njs-scripting]]) |
| `fault` | injects delays and errors, for testing | none |
| `grpc_web` | turns gRPC-Web into gRPC | none |
| `health_check` | answers health checks for Envoy itself | `return 200` in a `location` |

All of these are **stable** in 1.40's list except where this lesson says otherwise. `basic_auth` exists too, but it is **alpha** and reads only `{SHA}` password hashes.

## A Lua filter

Two back ends, the lab's auth service, and a bootstrap with three filters, Lua, external authorization and the router, in that order:

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
$ nlab auth
auth on http://127.0.0.1:9001: GET /auth answers 200 with X-User: alice for Bearer lab-token, else 401
```

```sh runnable
@include shared/envoy-apply.sh
cat > ~/lab/envoy/envoy.yaml <<'EOF'
admin:
  address:
    socket_address: { address: 127.0.0.1, port_value: 8588 }
static_resources:
  listeners:
  - name: web
    address:
      socket_address: { address: 0.0.0.0, port_value: 8580 }
    filter_chains:
    - filters:
      - name: envoy.filters.network.http_connection_manager
        typed_config:
          "@type": type.googleapis.com/envoy.extensions.filters.network.http_connection_manager.v3.HttpConnectionManager
          stat_prefix: web
          route_config:
            name: local
            virtual_hosts:
            - name: all
              domains: ["*"]
              routes:
              - match: { prefix: "/public/" }
                route: { cluster: apps }
                typed_per_filter_config:
                  envoy.filters.http.ext_authz:
                    "@type": type.googleapis.com/envoy.extensions.filters.http.ext_authz.v3.ExtAuthzPerRoute
                    disabled: true
              - match: { prefix: "/" }
                route: { cluster: apps }
          http_filters:
          - name: envoy.filters.http.lua
            typed_config:
              "@type": type.googleapis.com/envoy.extensions.filters.http.lua.v3.Lua
              default_source_code:
                inline_string: |
                  function envoy_on_request(request_handle)
                    if request_handle:headers():get(":path") == "/lua" then
                      request_handle:respond({[":status"] = "200", ["content-type"] = "text/plain"}, "hello from lua\n")
                      return
                    end
                    request_handle:headers():add("x-lua-seen", "yes")
                  end
                  function envoy_on_response(response_handle)
                    local app = response_handle:headers():get("x-app")
                    if app then
                      response_handle:headers():add("x-lua", "answered by " .. app)
                    end
                  end
          - name: envoy.filters.http.ext_authz
            typed_config:
              "@type": type.googleapis.com/envoy.extensions.filters.http.ext_authz.v3.ExtAuthz
              http_service:
                server_uri:
                  uri: http://127.0.0.1:9001
                  cluster: auth
                  timeout: 1s
                path_prefix: /auth
                authorization_response:
                  allowed_upstream_headers:
                    patterns:
                    - exact: x-user
          - name: envoy.filters.http.router
            typed_config:
              "@type": type.googleapis.com/envoy.extensions.filters.http.router.v3.Router
  clusters:
  - name: apps
    type: STATIC
    connect_timeout: 1s
    load_assignment:
      cluster_name: apps
      endpoints:
      - lb_endpoints:
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8081 } } }
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8082 } } }
  - name: auth
    type: STATIC
    connect_timeout: 1s
    load_assignment:
      cluster_name: auth
      endpoints:
      - lb_endpoints:
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 9001 } } }
EOF
~/lab/envoy/apply
```

The Lua filter first:

- **`envoy.filters.http.lua`** with the type `...lua.v3.Lua`: Envoy runs Lua with **LuaJIT**, so the language is "mostly 5.1 with some 5.2 features".
- **`default_source_code.inline_string`**: the script, here inline after YAML's `|`, which keeps the lines as written. A script can also come from a file (`filename:`), and `LuaPerRoute` can turn it off or pick another script per route.
- **`envoy_on_request(request_handle)`**: called for each request; **`envoy_on_response(response_handle)`** for each response. Both are optional.
- **`request_handle:headers():get(":path")`**: read a header. The path, method, host and status are the pseudo-headers `:path`, `:method`, `:authority` and `:status`, as in HTTP/2.
- **`request_handle:respond(headers, body)`**: answer now and stop the filter walk; the headers table must set `:status`. The docs: it is "only valid in the request flow". The `return` after it ends the function.
- **`headers():add(name, value)`**: add a header; `replace` and `remove` do the rest.
- Lua's own syntax: `==` compares, `..` joins strings, `local` makes a variable local, and `if app then` is false when the header is missing (`nil`).

Each worker thread has its own Lua state ("there is no truly global data"), scripts run as coroutines, and the docs insist: "Do not perform blocking operations from scripts." For I/O a script uses Envoy's API, `httpCall` to a cluster, which pauses the script without blocking the worker. njs follows the same rules, no blocking calls and `ngx.fetch` for I/O, though it gives each request a fresh VM where Envoy keeps one Lua state per worker ([[njs-scripting]]). The other well-known way to script nginx, the Lua module best known from the OpenResty distribution, is the next module's subject ([[forks-and-relatives]]).

```console runnable
$ curl -sS -m 10 -i http://api.example.test:8580/lua
HTTP/1.1 200 OK
content-type: text/plain
content-length: 15
date: Wed, 18 Nov 2026 10:31:07 GMT
server: envoy

hello from lua
```
<!-- capture: Lua's answer, 200 text/plain with the body and server: envoy; the date varies and the header order may differ -->

No token was sent, and the answer came anyway: Lua is above the authorization filter, so its `respond()` ended the walk before `ext_authz` was asked. Swap the two entries and `/lua` would need a token like everything else.

## External authorization

Ask for the root without credentials, then with the lab's token:

```console runnable
$ curl -sS -m 10 -i http://api.example.test:8580/
HTTP/1.1 401 Unauthorized
www-authenticate: Bearer realm="lab"
content-type: application/json
content-length: 26
date: Wed, 18 Nov 2026 10:31:20 GMT
server: envoy

{"error": "unauthorized"}
$ curl -sS -m 10 -H 'Authorization: Bearer lab-token' -o /dev/null -D - http://api.example.test:8580/ | tr -d '\r' | grep -E '^x-(app|lua):'
x-app: app1
x-lua: answered by app1
$ curl -sS -m 10 -H 'Authorization: Bearer lab-token' http://api.example.test:8580/ | jq -c '{app, user: .headers["x-user"], lua: .headers["x-lua-seen"], auth: .headers["authorization"]}'
{"app":"app2","user":"alice","lua":"yes","auth":"Bearer lab-token"}
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://api.example.test:8580/public/
200
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -b 'session=lab-token' http://api.example.test:8580/
401
$ tail -n 4 /var/lib/nlab/log/auth.log
auth GET /auth/ -> 401
auth GET /auth/ -> 200
auth GET /auth/ -> 200
auth GET /auth/ -> 401
```
<!-- capture: the 401 carries the auth service's own headers and body; with the token the back end gets x-user alice and x-lua-seen, and the response gains x-lua; /public/ answers without asking; the cookie is refused; the auth log has four checks, all on /auth/ (which app answers varies) -->

The `ext_authz` configuration:

- **`http_service`**: ask an HTTP service. The other choice, `grpc_service`, speaks Envoy's `Authorization/Check` gRPC API, which sends the whole request's attributes (addresses, headers, TLS details) in one message; policy engines that plug into Envoy use it.
- **`server_uri`**: the service's **`uri`**, the **`cluster`** that reaches it (defined at the bottom, port 9001), and a **`timeout`** for the check.
- **`path_prefix: /auth`**: the check request's path is this prefix and the client's path, so `/` was checked as `/auth/` and `/items` would be `/auth/items`. `path_override` sets one fixed path instead.
- **`authorization_response.allowed_upstream_headers`**: headers of the service's answer to copy into the request that goes on to the back end, here `x-user`, overwriting any `x-user` the client sent. `allowed_client_headers_on_success` would add some to the client's response instead.
- **`typed_per_filter_config`** on the `/public/` route: settings for one filter on one route, keyed by the filter's name; **`ExtAuthzPerRoute`** with **`disabled: true`** skips the check there. It is nginx's `auth_request off;` in a `location`.

The same job in nginx, as [[access-control-and-auth]] built it:

```nginx
location / {
    auth_request /_auth;
    auth_request_set $user $upstream_http_x_user;
    proxy_set_header X-User $user;
    proxy_pass http://apps;
}
location /public/ {
    proxy_pass http://apps;
}
location = /_auth {
    internal;
    proxy_pass http://127.0.0.1:9001/auth;
    proxy_pass_request_body off;
    proxy_set_header Content-Length "";
    proxy_set_header X-Original-URI $request_uri;
}
```

`auth_request` makes a subrequest to `/_auth`, an `internal` location that proxies to the service without the body; `auth_request_set` copies the service's `X-User` into a variable, and `proxy_set_header` sends it on. Where they differ:

| | nginx `auth_request` | Envoy `ext_authz` (HTTP) |
| --- | --- | --- |
| Client headers the service sees | all of them; the subrequest copies the request's headers | only `Host`, `Method`, `Path`, `Content-Length` and `Authorization`, plus those listed in `allowed_headers` |
| Path the service sees | the `proxy_pass` URI; the original goes in a header you add | the prefix and the original path |
| Refusal | 401 or 403 with nginx's own error page; `WWW-Authenticate` is passed on for 401 | the service's status, headers and body, all passed on (`allowed_client_headers` narrows them) |
| Service down, or another status | 500 | 403 (`status_on_error`), or let the request through with `failure_mode_allow: true` |
| Body sent to the service | never | optional, `with_request_body` |
| Turned off for a path | `auth_request off;` | `ExtAuthzPerRoute` with `disabled: true` |

The cookie test shows the first row. The lab service accepts `session=lab-token` as a cookie, nginx's subrequest would have passed it, and Envoy did not send it, so the service said 401. The proto spells out the difference: without `allowed_headers`, "all client request headers are included in the check request to a gRPC authorization server, whereas no client request headers (besides the ones allowed by default ...) are included in the check request to an HTTP authorization server". Adding the cookie is one more field on the filter, at the same level as `http_service`:

```yaml
allowed_headers:
  patterns:
  - exact: cookie
```

## Other ways to extend Envoy

| Way | Where the code runs | Status in 1.40 | nginx's nearest |
| --- | --- | --- | --- |
| **Lua** | inside each worker, LuaJIT | stable | njs; OpenResty's Lua |
| **External processing** (`ext_proc`) | a separate gRPC service that sees and changes headers, body and trailers of request and response, or answers itself | stable | none; njs or a proxy hop |
| **External authorization** (`ext_authz`) | a separate HTTP or gRPC service that says yes or no | stable | `auth_request` |
| **Wasm** (`envoy.filters.http.wasm`) | a WebAssembly module written against the Proxy-Wasm ABI, in a sandboxed VM inside Envoy | alpha | none |
| **Dynamic modules** | a shared library loaded with the configuration, built with an SDK in C++, Go or Rust against a C ABI | stable | dynamic modules ([[modules-and-building-from-source]]) |
| **C++ filters** | compiled into your own Envoy build | as Envoy itself | static modules |

Dynamic modules are the closest match to nginx's, with one difference that matters in operations. An nginx dynamic module must be built for the exact nginx version that loads it. Envoy's ABI policy says "Released ABI is frozen", so "a dynamic module built with the SDK for Envoy version X.Y keeps working with later Envoy versions", and anything superseded keeps working for at least four release cycles.

The out-of-process choices, `ext_proc` and `ext_authz`, cost a network round trip per request but let a team write the logic in any language, deploy it on its own schedule and crash it without crashing the proxy. That trade decides most real choices between them and Lua or Wasm.

## What Envoy does not do

Envoy is a proxy. Some jobs nginx does every day are not in its build:

- **Files from disk.** There is no static file handler and no `try_files`. A route can answer with `direct_response`, whose body is inline or read from a file once, when the configuration loads; the route configuration's `max_direct_response_body_size_bytes` caps it at 4,096 bytes unless raised. Sites put their files in a back end or an object store and let Envoy proxy to it ([[serving-static-content]]).
- **A production cache.** The HTTP cache filter exists, with an in-memory and a file system store, but 1.40's extension list marks it **wip**, work in progress. nginx's `proxy_cache` is what most teams put in front of Envoy, or a CDN ([[proxy-caching]]).
- **FastCGI, uwsgi and SCGI.** Envoy speaks HTTP/1.1, HTTP/2, HTTP/3, gRPC and raw TCP to back ends; PHP-FPM needs nginx or another server in between ([[fastcgi-uwsgi-and-scgi]]).
- **Short configuration.** The first lesson's bootstrap took 28 lines to answer `hello`. The comparison in the last lesson counts both sides honestly.

```mistakes
- **Listing the router before another filter.** The router ends the walk; a filter listed after it never sees a request. Envoy refuses a router that is not last.
- **Putting a filter that answers after the one that checks.** Order is policy: an answer meant for everyone goes above `ext_authz`, one for signed-in users below it.
- **Expecting the HTTP auth service to see cookies.** Only five headers go by default; list the rest in `allowed_headers`.
- **Trusting a header the client could send.** `allowed_upstream_headers` overwrites `x-user`; a route with the check `disabled` does not, so the back end must not trust `x-user` there.
- **Blocking in Lua.** A blocking call stops a whole worker thread and every connection on it; use `httpCall`.
- **Planning to serve a site's files from Envoy.** `direct_response` is for small fixed answers.
```

## Practice

```quiz
id: fx-order
question: "`http_filters` lists, in order, `lua`, `ext_authz`, `router`. On the way back to the client, which filter sees the back end's response first?"
options:
  - "lua"
  - text: "ext_authz, then lua: responses pass the filters in reverse order"
    correct: true
  - "The router never passes responses through filters"
  - "lua and ext_authz at the same time, on two threads"
explain: "Requests are decoded in list order and responses encoded in reverse; the router is where the response enters the chain."
```

```quiz
id: fx-return
question: "In nginx, a `location` has `auth_request /_auth;` and then `return 200 \"hi\";`. In Envoy, a route answers with `direct_response` and `ext_authz` is the first HTTP filter. Who needs credentials to get `hi`?"
options:
  - "Nobody on either"
  - "Everybody on both"
  - text: "Nobody on nginx, where return runs in the rewrite phase before the access phase; everybody on Envoy, where ext_authz runs before the router sends the direct response"
    correct: true
  - "Everybody on nginx, nobody on Envoy"
explain: "nginx's phases fix the order whatever you write; in Envoy the filter list fixes it, and direct_response is sent by the router, which is last."
```

```quiz
id: fx-headers
question: "With `http_service` and no `allowed_headers`, which client header does Envoy's ext_authz send to the auth service?"
options:
  - "Cookie"
  - text: "Authorization"
    correct: true
  - "X-Forwarded-For"
  - "Every header, as auth_request does"
explain: "An HTTP check carries Host, Method, Path, Content-Length and Authorization, plus whatever allowed_headers lists. A gRPC check carries every header unless told otherwise."
```

```quiz
id: fx-down
question: "The auth service is unreachable. What does a client get from nginx's auth_request and from Envoy's ext_authz with their defaults?"
options:
  - "200 from both: they fail open"
  - text: "500 from nginx, 403 from Envoy"
    correct: true
  - "401 from both"
  - "502 from both"
explain: "nginx treats any status other than 2xx, 401 and 403, or no answer, as an error, 500. Envoy answers status_on_error, 403 by default, or passes the request with failure_mode_allow."
```

```quiz
id: fx-lacks
question: "Which of these does Envoy 1.40's official build NOT do?"
options:
  - "Proxy raw TCP"
  - "Answer a request with a fixed small body"
  - text: "Serve a directory of files from disk"
    correct: true
  - "Check JWTs"
explain: "tcp_proxy, direct_response and jwt_authn are all there; there is no static file handler."
```

```task
id: fx-lua
title: A teapot in Lua
goal: |
  Two back ends run, and the setup started an Envoy (`~/lab/envoy/envoy.yaml`) that sends every request on 8580 to them.

  Add a **Lua** filter so that:

  - `/teapot` gets **418** with the body `short and stout` and a newline, answered by Envoy without reaching a back end;
  - every response that comes from a back end carries the header `x-served-by: envoy-lua`.

  Apply it with `~/lab/envoy/apply`.
hints:
  - "The Lua filter goes in `http_filters` before the router, with the type `type.googleapis.com/envoy.extensions.filters.http.lua.v3.Lua` and the script in `default_source_code.inline_string`."
  - "In `envoy_on_request`, compare `request_handle:headers():get(\":path\")` with `\"/teapot\"` and call `request_handle:respond({[\":status\"] = \"418\"}, \"short and stout\\n\")`."
  - "In `envoy_on_response`, `response_handle:headers():add(\"x-served-by\", \"envoy-lua\")`."
setup: |
  nlab backends 2 > /dev/null
  @include shared/envoy-apps.sh
checks:
  - name: /teapot gets 418 short and stout
    run: |
      printf '%s %s\n' "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://api.example.test:8580/teapot 2>&1)" "$(curl -sS -m 10 http://api.example.test:8580/teapot 2>&1)"
    expect: 418 short and stout
    within: 30
  - name: A back end's response carries x-served-by envoy-lua
    run: |
      h=$(curl -sS -m 10 -o /dev/null -D - http://api.example.test:8580/ 2>&1 | tr -d '\r')
      a=$(printf '%s\n' "$h" | sed -n 's/^x-app: //Ip'); s=$(printf '%s\n' "$h" | sed -n 's/^x-served-by: //Ip')
      echo "app=${a:-none} served-by=${s:-none}"
    match: 'app=app[12] served-by=envoy-lua'
    within: 30
  - name: The answer comes from a Lua filter in the running configuration
    run: |
      n=$(curl -sS -m 10 http://127.0.0.1:8588/config_dump 2>/dev/null | grep -c 'envoy.extensions.filters.http.lua.v3.Lua')
      if [ "${n:-0}" -ge 1 ]; then echo "lua filter loaded"; else echo "no Lua filter in /config_dump"; fi
    expect: lua filter loaded
    within: 30
solution: |
  cat > ~/lab/envoy/envoy.yaml <<'EOF'
  admin:
    address:
      socket_address: { address: 127.0.0.1, port_value: 8588 }
  static_resources:
    listeners:
    - name: web
      address:
        socket_address: { address: 0.0.0.0, port_value: 8580 }
      filter_chains:
      - filters:
        - name: envoy.filters.network.http_connection_manager
          typed_config:
            "@type": type.googleapis.com/envoy.extensions.filters.network.http_connection_manager.v3.HttpConnectionManager
            stat_prefix: web
            route_config:
              name: local
              virtual_hosts:
              - name: all
                domains: ["*"]
                routes:
                - match: { prefix: "/" }
                  route: { cluster: apps }
            http_filters:
            - name: envoy.filters.http.lua
              typed_config:
                "@type": type.googleapis.com/envoy.extensions.filters.http.lua.v3.Lua
                default_source_code:
                  inline_string: |
                    function envoy_on_request(request_handle)
                      if request_handle:headers():get(":path") == "/teapot" then
                        request_handle:respond({[":status"] = "418", ["content-type"] = "text/plain"}, "short and stout\n")
                        return
                      end
                    end
                    function envoy_on_response(response_handle)
                      response_handle:headers():add("x-served-by", "envoy-lua")
                    end
            - name: envoy.filters.http.router
              typed_config:
                "@type": type.googleapis.com/envoy.extensions.filters.http.router.v3.Router
    clusters:
    - name: apps
      type: STATIC
      connect_timeout: 1s
      load_assignment:
        cluster_name: apps
        endpoints:
        - lb_endpoints:
          - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8081 } } }
          - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8082 } } }
  EOF
  ~/lab/envoy/apply
```

```task
id: fx-authz
title: External authorization with a token or a cookie
goal: |
  Two back ends and the lab's auth service (`nlab auth`, port 9001) run, and the setup started an Envoy (`~/lab/envoy/envoy.yaml`) that sends every request on 8580 to the back ends with no check.

  Put Envoy's **ext_authz** filter in front, asking the auth service over HTTP at `/auth`, so that:

  - a request without credentials gets **401** with the service's `www-authenticate: Bearer realm="lab"`;
  - a request with `Authorization: Bearer lab-token` **or** the cookie `session=lab-token` reaches a back end, which receives the header **`x-user: alice`** from the auth service.

  Apply it with `~/lab/envoy/apply`.
hints:
  - "The lesson's `ext_authz` block works for the token: `http_service` with `server_uri` (uri, cluster, timeout), `path_prefix: /auth` and `allowed_upstream_headers` for `x-user`, plus a cluster `auth` for 127.0.0.1:9001."
  - "The cookie needs one more field, next to `http_service`: `allowed_headers: { patterns: [{ exact: cookie }] }`."
setup: |
  nlab backends 2 > /dev/null
  nlab auth > /dev/null
  @include shared/envoy-apps.sh
checks:
  - name: No credentials get 401 with the service's challenge
    run: |
      curl -sS -m 10 -o /dev/null -D - http://api.example.test:8580/ 2>&1 | tr -d '\r' | sed -n -e '1s/^HTTP\/[0-9.]* \([0-9]*\).*/\1/p' -e 's/^www-authenticate: //Ip' | tr '\n' ' '
    expect: 401 Bearer realm="lab"
    within: 30
  - name: A bearer token reaches a back end as alice
    run: |
      curl -sS -m 10 -H 'Authorization: Bearer lab-token' http://api.example.test:8580/ 2>&1 | jq -r '.headers["x-user"] // "no x-user header"' 2>/dev/null || echo "not a back end's answer"
    expect: alice
    within: 30
  - name: The session cookie reaches a back end as alice
    run: |
      curl -sS -m 10 -b 'session=lab-token' http://api.example.test:8580/ 2>&1 | jq -r '.headers["x-user"] // "no x-user header"' 2>/dev/null || echo "not a back end's answer"
    expect: alice
    within: 30
solution: |
  cat > ~/lab/envoy/envoy.yaml <<'EOF'
  admin:
    address:
      socket_address: { address: 127.0.0.1, port_value: 8588 }
  static_resources:
    listeners:
    - name: web
      address:
        socket_address: { address: 0.0.0.0, port_value: 8580 }
      filter_chains:
      - filters:
        - name: envoy.filters.network.http_connection_manager
          typed_config:
            "@type": type.googleapis.com/envoy.extensions.filters.network.http_connection_manager.v3.HttpConnectionManager
            stat_prefix: web
            route_config:
              name: local
              virtual_hosts:
              - name: all
                domains: ["*"]
                routes:
                - match: { prefix: "/" }
                  route: { cluster: apps }
            http_filters:
            - name: envoy.filters.http.ext_authz
              typed_config:
                "@type": type.googleapis.com/envoy.extensions.filters.http.ext_authz.v3.ExtAuthz
                allowed_headers:
                  patterns:
                  - exact: cookie
                http_service:
                  server_uri:
                    uri: http://127.0.0.1:9001
                    cluster: auth
                    timeout: 1s
                  path_prefix: /auth
                  authorization_response:
                    allowed_upstream_headers:
                      patterns:
                      - exact: x-user
            - name: envoy.filters.http.router
              typed_config:
                "@type": type.googleapis.com/envoy.extensions.filters.http.router.v3.Router
    clusters:
    - name: apps
      type: STATIC
      connect_timeout: 1s
      load_assignment:
        cluster_name: apps
        endpoints:
        - lb_endpoints:
          - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8081 } } }
          - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8082 } } }
    - name: auth
      type: STATIC
      connect_timeout: 1s
      load_assignment:
        cluster_name: auth
        endpoints:
        - lb_endpoints:
          - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 9001 } } }
  EOF
  ~/lab/envoy/apply
```
