---
id: misconfigured-hosts-and-proxies
title: "Header, host and proxy mistakes"
summary: "The second half of the classic mistakes is about what nginx sends and to whom it connects. Split a response with $uri in a redirect and fix it with $request_uri, find the server that answers every name once default.conf is gone and replace it with a catch-all that closes the connection and refuses TLS, pass the client's Host to an application only after nginx has checked it, and turn an image proxy with a variable in proxy_pass into a server-side request forgery that reaches an internal service, first by address and then by any name once a resolver is added; close it with a map to upstream groups."
minutes: 40
objectives:
  - "Inject a header through `$uri` in a redirect, and know which variables are decoded and which are not"
  - "Replace the server that answers every name with a catch-all that returns 444 and rejects TLS handshakes"
  - "Explain why `$http_host` can carry a name nginx never routed by, and pass `$host` instead"
  - "Reach an internal service through a variable in `proxy_pass`, by address and, with a resolver, by any name"
  - "Close the proxy with a `map` to `upstream` groups, and say what a resolver adds to the risk"
sources:
  - title: "nginx: return"
    url: https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#return
  - title: "nginx: embedded variables ($uri, $request_uri, $host, $http_host)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#variables
  - title: "nginx: How nginx processes a request"
    url: https://nginx.org/en/docs/http/request_processing.html
  - title: "nginx: ssl_reject_handshake"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_reject_handshake
  - title: "nginx: proxy_pass"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass
  - title: "nginx: resolver"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#resolver
  - title: "gixy: HTTP splitting"
    url: https://gixy.getpagespeed.com/checks/http-splitting/
  - title: "gixy: SSRF"
    url: https://gixy.getpagespeed.com/checks/ssrf/
  - title: "gixy: host spoofing"
    url: https://gixy.getpagespeed.com/checks/host-spoofing/
  - title: "RFC 9112: HTTP/1.1, 3.2.2 Absolute Form"
    url: https://www.rfc-editor.org/rfc/rfc9112#section-3.2.2
---

## $uri splits a response

The redirect that sends plain HTTP to HTTPS is in nearly every configuration, and one common way to write it is unsafe:

```sh runnable
sudo tee /etc/nginx/conf.d/redirect.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name www.example.test;
    return 301 https://$host$uri;
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test/)" = 301 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -D - 'http://www.example.test/%0d%0aSet-Cookie:%20session=attacker'
HTTP/1.1 301 Moved Permanently
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 10:20:00 GMT
Content-Type: text/html
Content-Length: 169
Connection: keep-alive
Location: https://www.example.test/
Set-Cookie: session=attacker

```
<!-- capture: a Location header cut short at the slash, followed by a separate Set-Cookie: session=attacker header line -->

The response has a header nginx was never told to send. The request asked for a path with `%0d%0a` in it, the percent-encoded carriage return and line feed that end a header line:

- **`$uri` is decoded.** It holds the normalized URI nginx matches locations against, with every `%XX` turned back into its byte. `%0d%0a` became a real CR and LF.
- **[`return`](https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#return) copied it into `Location`.** The header line ended after `https://www.example.test/`, and `Set-Cookie: session=attacker` became a line of its own.

Whoever sends a victim that link sets a cookie in the victim's browser for the site, a session fixation, or with more lines injects other headers. This is HTTP response splitting; gixy reports it as `http_splitting`, "Using variables that can contain "\n" may lead to http injection". Detectify found `return 302 https://example.com$uri;` among the configurations it analysed.

The fix is the variable that is not decoded:

```console runnable
$ sudo sed -i 's/\$host\$uri;/$host$request_uri;/' /etc/nginx/conf.d/redirect.conf; grep return /etc/nginx/conf.d/redirect.conf; sudo nginx -t && sudo nginx -s reload
    return 301 https://$host$request_uri;
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -D - 'http://www.example.test/%0d%0aSet-Cookie:%20session=attacker' | grep -q '%0d' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -D - 'http://www.example.test/%0d%0aSet-Cookie:%20session=attacker' | grep -i -E '^(location|set-cookie)'
Location: https://www.example.test/%0d%0aSet-Cookie:%20session=attacker
```
<!-- capture: one Location line that keeps the %0d%0a encoded, and no Set-Cookie line -->

**`$request_uri`** is "full original request URI (with arguments)", exactly as the client sent it, still encoded, so the browser gets back the same harmless path it asked for, query string included. Which variables to watch:

| Decoded: can hold CR and LF | Not decoded |
| --- | --- |
| `$uri` and `$document_uri` | `$request_uri` |
| captures from a `location` or `rewrite` regex: `$1`, `(?<name>...)` | `$args`, `$arg_name`, `$query_string` |

Header values from the client, `$http_name`, cannot hold a line break: nginx reads headers line by line. The rule is the same wherever a decoded value lands in a header line: `return`, `add_header`, and `proxy_set_header`, where it splits the request nginx sends to the back end instead. Use `$request_uri`, or a capture that cannot contain line breaks, such as `([^\r\n]*)`.

## Headers that disappear

The opposite mistake drops headers instead of adding them. [[headers-and-cors]] showed it: a location with one `add_header` of its own takes none from its server, so a site whose security headers (HSTS, `X-Content-Type-Options`, `Content-Security-Policy`) are set at the server level loses all of them on the one location that adds a `Cache-Control`. Check with curl on every distinct location, not only on `/`, or use `add_header_inherit merge;` (1.29.3) so the levels add up. gixy reports the dropped headers as `add_header_redefinition`.

## The server that answers every name

nginx picks a server by the name in the request ([[servers-and-locations]]). A name that matches none goes to the default server of the address and port: the one marked `default_server`, or else the first one in the configuration. On this node that is the stock `default.conf`. Remove it, as a real deployment would, and put an application behind a name:

```console runnable
$ sudo rm /etc/nginx/conf.d/default.conf; nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
```

```sh runnable
sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name api.example.test;

    location / {
        proxy_pass http://127.0.0.1:8081;
        proxy_set_header Host $http_host;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q app1 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -H 'Host: evil.test' http://127.0.0.1/ | jq -c '{app, host: .headers.Host}'
{"app":"app1","host":"evil.test"}
```
<!-- capture: app1 answered a request for evil.test, and received that name as Host -->

`api.conf` comes before `redirect.conf` in the alphabetical order `include` reads `conf.d` in, so with `default.conf` gone the API is the first server on port 80, and the default for every name. Anyone who points a DNS name at the address, or just sends a `Host` header, gets the application, and the application gets their name. Applications build absolute links from it: a password reset mail with a link to `evil.test` is the classic result, called Host header injection.

A catch-all server takes the default away from every real site:

```sh runnable
sudo tee /etc/nginx/conf.d/catch-all.conf > /dev/null <<'EOF'
server {
    listen 80 default_server;
    listen 443 ssl default_server;
    server_name _;
    ssl_reject_handshake on;
    return 444;
}
EOF
```

- **`default_server`** on both `listen` lines makes this server the default for port 80 and port 443, wherever it sits in the files.
- **`server_name _;`**: `_` is not special, just a name no request uses, so this server is reached only as a default. Any invalid name would do.
- **[`ssl_reject_handshake on;`](https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_reject_handshake)** (1.19.4): "If enabled, SSL handshakes in the server block will be rejected." A TLS client whose SNI name matches no server is refused during the handshake, so the server needs no certificate and reveals none of the real sites' certificates to a scanner.
- **`return 444;`**: "The non-standard code 444 closes a connection without sending a response header." A plain HTTP request for an unknown name gets nothing at all.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' -H 'Host: evil.test' http://127.0.0.1/ 2>/dev/null)" = 000 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -H 'Host: evil.test' http://127.0.0.1/; curl -sS -m 10 https://127.0.0.1/; curl -sS -m 10 http://api.example.test/ | jq -r .app
curl: (52) Empty reply from server
curl: (35) OpenSSL/3.5.3: error:0A000458:SSL routines::tlsv1 unrecognized name
app1
```
<!-- capture: (52) for the unknown name on port 80, (35) with OpenSSL's unrecognized name alert on 443, and the API still answering by its name -->

- **`(52) Empty reply from server`**: curl's word for a connection closed with no response, the 444.
- **`(35) ... tlsv1 unrecognized name`**: the handshake was refused with TLS's `unrecognized_name` alert. curl sends no SNI name for an IP address, which counts as no match.
- **`api.example.test`** still reaches its own server by name.

gixy's `default_server_flag` check asks for an explicit `default_server` wherever several servers share a port, so the default is a decision rather than the order of the files.

## $host and $http_host

The catch-all decides by the name nginx routed the request with. That name does not always come from the `Host` header. HTTP/1.1 also allows the request line to carry a full URL, the absolute form proxies use, and [RFC 9112](https://www.rfc-editor.org/rfc/rfc9112#section-3.2.2) says a server must then ignore `Host`. nginx does, for choosing the server, but the header is still there:

```console runnable
$ curl -sS -m 10 --request-target http://api.example.test/ -H 'Host: evil.test' http://127.0.0.1/ | jq -c '{app, host: .headers.Host}'
{"app":"app1","host":"evil.test"}
```
<!-- capture: the request reached app1 through the api.example.test server, and app1 still received Host evil.test -->

**`--request-target URL`** makes curl send `GET http://api.example.test/ HTTP/1.1` as its request line, with `Host: evil.test` as the header. nginx routed by the request line, past the catch-all, into the API's server, and `proxy_set_header Host $http_host;` passed the header as it came. The [variables](https://nginx.org/en/docs/http/ngx_http_core_module.html#variables) differ exactly here:

- **`$http_host`** is the `Host` header as the client sent it, port and case included.
- **`$host`** is "in this order of precedence: host name from the request line, or host name from the "Host" request header field, or the server name matching a request", lower-cased and without a port: the name nginx routed by.

```console runnable
$ sudo sed -i 's/Host \$http_host;/Host $host;/' /etc/nginx/conf.d/api.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 --request-target http://api.example.test/ -H 'Host: evil.test' http://127.0.0.1/ 2>/dev/null | grep -q '"Host": "api.example.test"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --request-target http://api.example.test/ -H 'Host: evil.test' http://127.0.0.1/ | jq -c '{app, host: .headers.Host}'
{"app":"app1","host":"api.example.test"}
```
<!-- capture: the Host app1 receives is now api.example.test -->

With a catch-all in front and `$host` passed on, the application only ever sees names that one of your `server_name` lines accepted. gixy calls `proxy_set_header Host $http_host` `host_spoofing`. An exact `server_name` in each server is part of the same defence: a server named `*.example.test` or with a regex accepts names you never meant.

## An open proxy

A variable in `proxy_pass` lets the request decide where nginx connects ([[reverse-proxy-basics]]). An image proxy that fetches pictures from partner hosts, with the host in the path:

```sh runnable
sudo tee /etc/nginx/conf.d/media.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;

    location ~ ^/img/(?<img_host>[^/]+)/(?<img_path>.*)$ {
        proxy_pass http://$img_host/$img_path;
    }
}
EOF
```

- **`(?<img_host>[^/]+)`** captures the first path segment after `/img/` as `$img_host`, **`(?<img_path>.*)`** the rest.
- **`proxy_pass http://$img_host/$img_path;`**: with a variable, nginx works the address out per request. A name is "searched among the described server groups, and, if not found, is determined using a resolver"; an IP address needs neither.

app2 on port 8082 plays an internal admin service that only listens on loopback, never meant to be reached from outside:

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://static.example.test/img/127.0.0.1:8081/ 2>/dev/null | grep -q app1 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://static.example.test/img/127.0.0.1:8082/admin/users | jq -c '{app, path}'; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://static.example.test/img/images.example.test/cat.png; tail -n 1 /var/log/nginx/error.log | grep -o 'no resolver defined to resolve [^,]*'
{"app":"app2","path":"/admin/users"}
502
no resolver defined to resolve images.example.test
```
<!-- capture: app2 answered /admin/users through the image proxy, the partner name gave 502, and the log says no resolver -->

- **`/img/127.0.0.1:8082/admin/users`** made nginx connect to the internal service and hand its answer to the client. This is a **server-side request forgery** (SSRF): the attacker uses your server's position on the network. On a cloud machine the classic target is the metadata service at `169.254.169.254`, which hands out the machine's credentials to anyone who asks from inside.
- **The partner name failed** with 502 and `no resolver defined to resolve`: nginx's own resolver needs a `resolver` line and never reads `/etc/hosts`. So the feature does not even work, and it is still an open door: addresses need no resolver.

Add the resolver the feature needs, and names open up too:

```console runnable
$ nlab dns; sudo sed -i 's/^    server_name static.example.test;/&\n    resolver 127.0.0.1:8053 valid=5s ipv6=off;/' /etc/nginx/conf.d/media.conf; sudo nginx -t && sudo nginx -s reload
challtestsrv: DNS on 127.0.0.1:8053 answers 127.0.0.1 for every name, its API on http://127.0.0.1:8055
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://static.example.test/img/anything.test:8082/ 2>/dev/null | grep -q app2 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://static.example.test/img/anything.test:8082/admin/users | jq -c '{app, path}'
{"app":"app2","path":"/admin/users"}
```
<!-- capture: nlab dns's line, and app2 reached through an arbitrary name -->

The sed adds `resolver 127.0.0.1:8053 valid=5s ipv6=off;` after the `server_name` line: the lab's DNS server, answers cached for 5 seconds, no IPv6 lookups. Now any name works, and any name the attacker controls can resolve to any address, internal ones included.

The fix is to stop letting the request choose. Partner names map to `upstream` groups, and anything else is refused before `proxy_pass` runs:

```sh runnable
sudo tee /etc/nginx/conf.d/media.conf > /dev/null <<'EOF'
upstream images {
    server 127.0.0.1:8081;
}

map $img_host $img_backend {
    images.example.test  images;
    default              "";
}

server {
    listen 80;
    server_name static.example.test;

    location ~ ^/img/(?<img_host>[^/]+)/(?<img_path>.*)$ {
        if ($img_backend = "") {
            return 403;
        }
        proxy_pass http://$img_backend/$img_path;
    }
}
EOF
```

- **`map $img_host $img_backend`** turns the name from the request into the name of a group: `images.example.test` gives `images`, anything else the empty string. A `map` is worked out when its variable is first used, after the location's regex has set `$img_host`.
- **`if ($img_backend = "") { return 403; }`** refuses unknown hosts. `return` inside `if` is one of the uses of `if` that are always safe.
- **`proxy_pass http://$img_backend/$img_path;`** can now only be `http://images/...`, the name of an `upstream` group, found among the groups with no DNS at all. The `resolver` line is gone, because nothing is looked up.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/img/127.0.0.1:8082/)" = 403 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://static.example.test/img/images.example.test/cat.png | jq -c '{app, path}'; for p in /img/127.0.0.1:8082/ /img/anything.test:8082/; do printf '%-28s %s\n' "$p" "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test$p)"; done
{"app":"app1","path":"/cat.png"}
/img/127.0.0.1:8082/         403
/img/anything.test:8082/     403
```
<!-- capture: the partner name reaches app1 with /cat.png, and both forged targets get 403 -->

What else belongs to the same picture:

- **Hard-code when you can.** A single partner needs no variable at all: `location /img/ { proxy_pass http://images/; }`. gixy's `ssrf` check, "Possible SSRF (Server Side Request Forgery) vulnerability", reports a `proxy_pass` whose host a client can set.
- **`internal;`** makes a location reachable only by nginx's own redirects, such as `X-Accel-Redirect` from an application, never by a client's URI. gixy skips internal locations, but a `rewrite ... last` that sends client URIs into one makes it public again.
- **`proxy_pass http://$http_host$request_uri;`** turns nginx into an open forward proxy for the whole internet. Since 1.31.0 nginx has a real forward proxy, the tunnel module for `CONNECT`, with `auth_basic` able to ask clients for proxy credentials; a forward proxy should be one on purpose, behind authentication.
- **NGINX Plus only:** `proxy_allow_upstream` (1.29.3) checks every connection's address before it is made. In open source, fix the set of targets in the configuration as above, and add an egress firewall that keeps nginx's user from reaching what it never should.
- **The resolver itself is input.** nginx's DNS client sends queries over UDP to the servers `resolver` names, so they should be local and trusted: gixy's `resolver_external` reports public resolvers such as `8.8.8.8`, whose answers travel over networks you do not control. Every feature that uses the resolver also runs code on DNS answers: CVE-2026-40701, a use-after-free in the resolver during OCSP checks, affected 1.19.0 to 1.30.0 and was fixed in 1.31.0. gixy's `missing_resolver` reports names in variables with no `resolver` line, the 502 above.

```mistakes
- **`$uri` or a regex capture in a redirect or a header.** They are decoded, so `%0d%0a` splits the response; use `$request_uri`.
- **Removing `default.conf` and adding nothing.** The first server in the files answers every name; add a catch-all with `return 444` and `ssl_reject_handshake on`.
- **`proxy_set_header Host $http_host`.** A request line can route by one name and carry another in `Host`; pass `$host`.
- **A request choosing the host in `proxy_pass`.** It reaches whatever nginx can reach; map names to `upstream` groups and refuse the rest.
- **Counting on a missing `resolver` as protection.** IP addresses need no resolver.
- **A public DNS server in `resolver`.** Use a local one you trust.
```

## Practice

```quiz
id: mh-uri
question: "Which `return` lines can be made to inject a header through the request path? Choose all that apply."
options:
  - text: "`return 301 https://$host$uri;`"
    correct: true
  - "`return 301 https://$host$request_uri;`"
  - text: "`return 302 https://example.test/$1;` in `location ~ ^/go/([^/]+)$`"
    correct: true
  - "`return 301 https://example.test$is_args$args;`"
explain: "`$uri` and regex captures come from the decoded URI, and `[^/]+` matches line breaks, so `%0d%0a` becomes a real one. `$request_uri` and `$args` stay encoded."
```

```quiz
id: mh-default
question: "conf.d holds `a.conf` (server_name a.example.test) and `b.conf` (server_name b.example.test), both `listen 80;`, and nothing else. Which server answers `Host: unknown.test`?"
options:
  - "Neither: nginx answers 404 for unknown names"
  - text: "`a.example.test`, the first server on the port, which is the default when none is marked `default_server`"
    correct: true
  - "`b.example.test`, the last one read"
  - "nginx closes the connection"
explain: "Without `default_server`, the first server for the address and port is the default; conf.d is read in alphabetical order."
```

```quiz
id: mh-catch-all
question: "What does each line of a catch-all do? Choose all that are true."
options:
  - text: "`return 444` closes the connection without sending a response"
    correct: true
  - text: "`ssl_reject_handshake on` refuses TLS handshakes for names no server matches, so the catch-all needs no certificate"
    correct: true
  - "`server_name _` matches every name"
  - text: "`default_server` on each `listen` makes the server the default for that port wherever it is in the files"
    correct: true
explain: "`_` is just a name that never matches; `default_server` is what makes the server catch everything else."
```

```quiz
id: mh-host
question: "A client sends `GET http://api.example.test/ HTTP/1.1` with `Host: evil.test`. What do `$host` and `$http_host` hold?"
options:
  - "Both `evil.test`"
  - text: "`$host` is `api.example.test` and `$http_host` is `evil.test`"
    correct: true
  - "`$host` is `evil.test` and `$http_host` is `api.example.test`"
  - "nginx rejects the request with 400"
explain: "`$host` takes the request line's host first; `$http_host` is always the header as sent."
```

```quiz
id: mh-ssrf
question: "`proxy_pass http://$h/;` takes `$h` from the URI, and the server has no `resolver`. Which statement is true?"
options:
  - "It is safe: without a resolver nginx cannot connect anywhere"
  - text: "IP addresses such as `127.0.0.1:8082` or `169.254.169.254` still work, so internal services are reachable"
    correct: true
  - "Only names of `upstream` groups work"
  - "nginx refuses a variable in `proxy_pass` without a resolver"
explain: "Names need a resolver, addresses do not; group names are looked up first."
```

```task
id: mh-proxy-task
title: Close the redirect and the image proxy
goal: |
  The setup started app1 and app2 and wrote `/etc/nginx/conf.d/img-proxy.conf` for `admin.example.test` with two mistakes:

  - `location /old/` redirects with `$uri`, so `/old/x%0d%0aSet-Cookie:%20a=b` injects a `Set-Cookie` header;
  - `location ~ ^/img/...` proxies to whatever host the path names, so `/img/127.0.0.1:8082/` reaches app2, an internal service.

  Fix both. `/old/page` must still redirect to `http://shop.example.test/old/page`, without any injected header. `/img/images.example.test/PATH` must reach app1 (127.0.0.1:8081) with the path `/PATH`, and any other host in `/img/HOST/` must be refused with 403. Test and reload.
hints:
  - "`$request_uri` holds the original, still-encoded URI."
  - "An `upstream partners { server 127.0.0.1:8081; }` (a name no other file uses), a `map $img_host $partner_group` whose default is empty, and `if ($partner_group = \"\") { return 403; }` before `proxy_pass http://$partner_group/$img_path;`."
setup: |
  nlab backends 2 > /dev/null
  sudo tee /etc/nginx/conf.d/img-proxy.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;

      location /old/ {
          return 301 http://shop.example.test$uri;
      }
      location ~ ^/img/(?<img_host>[^/]+)/(?<img_path>.*)$ {
          proxy_pass http://$img_host/$img_path;
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: The old pages still redirect to the shop
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}' http://admin.example.test/old/page 2>&1
    expect: "301 http://shop.example.test/old/page"
    within: 30
  - name: An encoded line break no longer adds a header
    run: |
      curl -sS -m 10 -o /dev/null -D - 'http://admin.example.test/old/x%0d%0aSet-Cookie:%20a=b' 2>&1 | tr -d '\r' | grep -i '^set-cookie' || echo "no Set-Cookie header"
    expect: "no Set-Cookie header"
    within: 30
  - name: The partner host reaches app1 with the path
    run: curl -sS -m 10 http://admin.example.test/img/images.example.test/cat.png 2>&1 | jq -r '"\(.app) \(.path)"' 2>&1
    expect: "app1 /cat.png"
    within: 30
  - name: An address in the path is refused
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://admin.example.test/img/127.0.0.1:8082/ 2>&1
    expect: "403"
    within: 30
  - name: A name in the path is refused
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://admin.example.test/img/localhost:8082/ 2>&1
    expect: "403"
solution: |
  sudo tee /etc/nginx/conf.d/img-proxy.conf > /dev/null <<'EOF'
  upstream partners {
      server 127.0.0.1:8081;
  }

  map $img_host $partner_group {
      images.example.test  partners;
      default              "";
  }

  server {
      listen 80;
      server_name admin.example.test;

      location /old/ {
          return 301 http://shop.example.test$request_uri;
      }
      location ~ ^/img/(?<img_host>[^/]+)/(?<img_path>.*)$ {
          if ($partner_group = "") {
              return 403;
          }
          proxy_pass http://$partner_group/$img_path;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: mh-default-task
title: Answer unknown names with nothing
goal: |
  The setup wrote `/etc/nginx/conf.d/site.conf`, a server for `shop.example.test` that answers `site`. Make sure no other name gets an answer: a plain HTTP request to port 80 for any name no server lists must get its connection closed with no response, and a TLS handshake on port 443 for such a name must be refused, while `http://shop.example.test/` still answers. Remove the stock default server if you like; test and reload.
hints:
  - "One server with `listen 80 default_server;` and `listen 443 ssl default_server;`."
  - "`ssl_reject_handshake on;` refuses the handshake without a certificate, and `return 444;` closes the connection."
setup: |
  mkdir -p /home/learner/lab/task-mh
  printf 'site\n' > /home/learner/lab/task-mh/index.html
  sudo tee /etc/nginx/conf.d/site.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      root /home/learner/lab/task-mh;
  }
  EOF
  sudo nginx -s reload
checks:
  - name: The site still answers by its name
    run: curl -sS -m 10 http://shop.example.test/ 2>&1
    expect: "site"
    within: 30
  - name: An unknown name on port 80 gets an empty reply
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}' -H 'Host: unknown.test' http://127.0.0.1/ 2>/dev/null; echo " exit=$?"
    expect: "000 exit=52"
    within: 30
  - name: A handshake for an unknown name on port 443 is refused
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}' --resolve unknown.test:443:127.0.0.1 https://unknown.test/ 2>/dev/null; echo " exit=$?"
    expect: "000 exit=35"
    within: 30
solution: |
  sudo rm -f /etc/nginx/conf.d/default.conf
  sudo tee /etc/nginx/conf.d/catch-all.conf > /dev/null <<'EOF'
  server {
      listen 80 default_server;
      listen 443 ssl default_server;
      server_name _;
      ssl_reject_handshake on;
      return 444;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
