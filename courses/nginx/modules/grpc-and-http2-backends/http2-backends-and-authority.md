---
id: http2-backends-and-authority
title: "HTTP/2 back ends, metadata and :authority"
summary: "Since 1.29.4 proxy_pass can speak HTTP/2 to an ordinary back end with proxy_http_version 2, in cleartext by prior knowledge or over TLS by ALPN, with no way back to HTTP/1.1 if the back end cannot. Watch an HTTP/2 back end read what nginx sends, for proxy_pass and for grpc_pass: the :authority and the 1.31.4 rule that it is always sent, the metadata grpc_set_header adds, what is never passed, and the back end's headers that grpc_hide_header, grpc_pass_header and grpc_ignore_headers filter. Then decide when HTTP/2 to a back end is worth it."
minutes: 40
objectives:
  - "Speak HTTP/2 to a back end with `proxy_http_version 2` (1.29.4): cleartext by prior knowledge for `http://`, ALPN `h2` for `https://`"
  - "See an HTTP/1.1-only back end fail behind `proxy_http_version 2`, with no downgrade"
  - "Keep HTTP/2 back end connections with an `upstream` group, and prove the reuse"
  - "Choose the `:authority` with `proxy_set_header Host` and `grpc_set_header Host`, and apply the 1.31.4 rule that it is always sent"
  - "Add metadata with `grpc_set_header`, know its inheritance and empty values, and which headers nginx never passes"
  - "Filter the back end's headers with `grpc_hide_header`, `grpc_pass_header` and `grpc_ignore_headers`"
  - "Decide when HTTP/2 to a back end is worth it, and know the CVEs of its first releases"
sources:
  - title: "nginx: proxy_http_version"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_http_version
  - title: "nginx: proxy_set_header (Host and :authority)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_set_header
  - title: "nginx: Module ngx_http_grpc_module"
    url: https://nginx.org/en/docs/http/ngx_http_grpc_module.html
  - title: "nginx: grpc_set_header"
    url: https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_set_header
  - title: "nginx: grpc_hide_header"
    url: https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_hide_header
  - title: "nginx: CHANGES (1.29.4 HTTP/2 to back ends, 1.31.0 and 1.31.2 fixes, 1.31.4 :authority)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx: security advisories"
    url: https://nginx.org/en/security_advisories.html
  - title: "nginx source: ngx_http_proxy_v2_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_proxy_v2_module.c
  - title: "nginx source: ngx_http_grpc_module.c (default headers, TE, :authority)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_grpc_module.c
  - title: "Apache httpd: mod_proxy_http2"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy_http2.html
---

## proxy_http_version 2

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_http_version 1.0 \| 1.1 \| 2;` | `proxy_http_version 1.1;` | `http`, `server`, `location` |

The gRPC module has spoken HTTP/2 to back ends since 1.13.10. For ordinary HTTP, nginx 1.29.4 (December 2025) added it to the proxy module: "Feature: the ngx_http_proxy_module supports HTTP/2." [`proxy_http_version`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_http_version) took a third value, and its docs say "Version 1.1 or 2 (1.29.4) is recommended for use with keepalive connections" and "Version 2 requires the ngx_http_v2_module module." nginx.org's stable 1.30 has it; Ubuntu's own 1.28.3 does not. The code lives in a module of its own, `ngx_http_proxy_v2_module`, as the changelog names it ([source](https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_proxy_v2_module.c)), and it is built the way the gRPC module is:

- **`proxy_pass http://...`** starts the connection with HTTP/2's preface, `PRI * HTTP/2.0`, at once: cleartext HTTP/2 by prior knowledge, as h2c clients do. There is no `Upgrade`.
- **`proxy_pass https://...`** offers `h2` in ALPN during the TLS handshake, as `grpcs://` does.
- **One request at a time on each connection**, with the stream identifier going up on a kept connection, exactly as the previous lesson counted for gRPC.

## An HTTP/2 back end to look at

labapp speaks HTTP/1.1 only. An HTTP/2 back end that says what it received is one more server in the same nginx, listening on 127.0.0.1:8093 with `http2 on`, answering every request with a line built from variables. The front server on port 80 passes to it three ways:

```sh runnable
sudo rm /etc/nginx/conf.d/default.conf
sudo tee /etc/nginx/conf.d/h2.conf > /dev/null <<'EOF'
upstream h2back {
    server 127.0.0.1:8093;
}

# the back end: HTTP/2 in cleartext, answering with what it received
server {
    listen 127.0.0.1:8093;
    http2 on;
    default_type text/plain;
    return 200 "$server_protocol h2=$http2 host=$http_host $request_method $request_uri te=$http_te ct=$content_type xff=$http_x_forwarded_for conn=$connection\n";
}

server {
    listen 80 default_server;
    http2 on;
    server_name api.example.test;

    location /h1/ {
        proxy_pass http://h2back;
    }
    location /h2/ {
        proxy_http_version 2;
        proxy_pass http://h2back;
    }
    location /echo.Echo/ {
        grpc_pass grpc://h2back;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/h2/ 2>/dev/null | grep -q '^HTTP/2.0' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /h1/ /h2/; do curl -sS -m 10 http://api.example.test$p; done
HTTP/1.1 h2= host=h2back GET /h1/ te= ct= xff= conn=12
HTTP/2.0 h2=h2c host=h2back GET /h2/ te= ct= xff= conn=14
```
<!-- capture: the conn= numbers vary -->

The back end server:

- **`listen 127.0.0.1:8093;`** with **`http2 on;`**: a cleartext port of its own, so this server is its default and HTTP/2 by prior knowledge is detected on it.
- **`return 200 "...";`** in the server answers everything. `$server_protocol` is the request's protocol, `$http2` is `h2c` for cleartext HTTP/2 and empty otherwise, `$http_host` the `Host`, or for HTTP/2 the `:authority`; `$http_te`, `$content_type` and `$http_x_forwarded_for` three request headers; `$connection` the connection's serial number, the same number twice meaning the same connection.

What it saw:

- **`/h1/`**, the default `proxy_http_version 1.1`: an HTTP/1.1 request, `Host: h2back`, the group's name, which is `$proxy_host`.
- **`/h2/`**, `proxy_http_version 2`: `HTTP/2.0` and `h2=h2c`, the same `host=h2back`, now carried as `:authority`. The curl that asked was HTTP/1.1; nginx speaks to each side in its own version.

And what a gRPC back end gets from `grpc_pass`, with the hand-made call of the first lesson:

```console runnable
$ printf '\000\000\000\000\005\012\003Ada' > ~/lab/hello.bin; u=http://api.example.test/echo.Echo/Say; curl -sS -m 10 --http2-prior-knowledge -H 'content-type: application/grpc' -H 'te: trailers' --data-binary @$HOME/lab/hello.bin $u --next -sS -m 10 --http2-prior-knowledge -H 'content-type: application/grpc' --data-binary @$HOME/lab/hello.bin $u
HTTP/2.0 h2=h2c host=h2back POST /echo.Echo/Say te=trailers ct=application/grpc xff= conn=17
HTTP/2.0 h2=h2c host=h2back POST /echo.Echo/Say te= ct=application/grpc xff= conn=17
```
<!-- capture: both calls went on curl's one connection, so the same worker served them and the second reused the first one's back end connection: equal conn= numbers -->

`--next` starts a second set of options for the next URL, here the same call without `te: trailers`, and curl keeps its connection to nginx across it.

- **The same `:authority`** rule: the host of the `grpc_pass` address, here the group's name.
- **`te=trailers`** only when the client sent it. The gRPC module's default headers set `TE` from an internal variable that is "trailers" when the client's `TE` contains it and absent otherwise ([source](https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_grpc_module.c)); a client that does not accept trailers cannot read a `grpc-status`, so nginx does not promise the server that it can.
- **`conn=` twice the same**: the group's connection cache gave the second call the first one's connection, after the first call had finished with it.

## No way back to HTTP/1.1

`proxy_http_version 2` is a promise that the back end speaks HTTP/2. labapp does not:

```sh runnable
sudo tee -a /etc/nginx/conf.d/h2.conf > /dev/null <<'EOF'

server {
    listen 80;
    server_name www.example.test;

    location / {
        proxy_http_version 2;
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test/ 2>/dev/null)" = 502 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://www.example.test/; grep '\[error\]' /var/log/nginx/error.log | tail -n 1 | cut -d' ' -f3,6-; tail -n 2 /var/lib/nlab/log/app1.log
502
[error] upstream prematurely closed connection while reading response header from upstream, client: 127.0.0.1, server: www.example.test, request: "GET / HTTP/1.1", upstream: "http://127.0.0.1:8081/", host: "www.example.test"
app1 127.0.0.1 - code 505, message Invalid HTTP version (2.0)
app1 127.0.0.1 - "PRI * HTTP/2.0" 505 -
```
<!-- capture: the error log's wording for an HTTP/1.1 answer to HTTP/2; labapp's two lines from Python's http.server -->

labapp read HTTP/2's preface as a request line, `PRI * HTTP/2.0`, and answered `505 HTTP Version Not Supported` in HTTP/1.1, which is not HTTP/2, and closed. nginx gave the client a 502. There is no fallback: nginx does not retry in HTTP/1.1, and it does not ask the back end what it speaks. Apache's [mod_proxy_http2](https://httpd.apache.org/docs/2.4/mod/mod_proxy_http2.html) says the same of itself: it "supports HTTP/2 only, it does not provide any downgrades to HTTP/1.1." Over TLS the same applies: an HTTPS back end that offers only `http/1.1` in ALPN, as labapp with `--tls` does, cannot take `proxy_http_version 2`.

## :authority and Host

HTTP/1.1 has a `Host` header; HTTP/2 has the `:authority` pseudo-header in its place. nginx's rule for proxied HTTP/2, from [`proxy_set_header`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_set_header): "For HTTP/2, the ":authority" pseudo-header field with the $proxy_host value is sent by default, unless it is replaced with an explicit "Host" header field." So **`proxy_set_header Host ...`** sets the `:authority`, and in the gRPC module **`grpc_set_header Host ...`** does: in its source, a `Host` line is kept apart from the other headers and becomes the `:authority`, with the host of the `grpc_pass` address when it is empty.

1.31.4 made it a rule for both: "Change: now HTTP/2 and gRPC requests to backends are always sent with the ":authority" pseudo-header, and HTTP/1.1 requests - with the "Host" header." An empty value, which removes any other header, cannot leave a request without one any more. Six ways to set it:

```sh runnable
sudo tee /etc/nginx/conf.d/h2.conf > /dev/null <<'EOF'
upstream h2back {
    server 127.0.0.1:8093;
}

server {
    listen 127.0.0.1:8093;
    http2 on;
    default_type text/plain;
    return 200 "$server_protocol h2=$http2 host=$http_host $request_method $request_uri te=$http_te ct=$content_type xff=$http_x_forwarded_for conn=$connection\n";
}

server {
    listen 80 default_server;
    http2 on;
    server_name api.example.test;

    location /h2/ {
        proxy_http_version 2;
        proxy_pass http://h2back;
    }
    location /h2-host/ {
        proxy_http_version 2;
        proxy_set_header Host $host;
        proxy_pass http://h2back;
    }
    location /h2-empty/ {
        proxy_http_version 2;
        proxy_set_header Host "";
        proxy_pass http://h2back;
    }
    location /echo.Addr/ {
        grpc_pass grpc://127.0.0.1:8093;
    }
    location /echo.Host/ {
        grpc_set_header Host $host;
        grpc_pass grpc://h2back;
    }
    location /echo.Empty/ {
        grpc_set_header Host "";
        grpc_pass grpc://h2back;
    }
    location /echo.Meta/ {
        grpc_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        grpc_set_header Content-Type "";
        grpc_pass grpc://h2back;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/h2-host/ 2>/dev/null | grep -q 'host=api.example.test' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /h2/ /h2-host/ /h2-empty/; do printf '%-14s ' $p; curl -sS -m 10 http://api.example.test$p | grep -o 'host=[^ ]*'; done; for p in /echo.Addr/Say /echo.Host/Say /echo.Empty/Say; do printf '%-14s ' $p; curl -sS -m 10 --http2-prior-knowledge -H 'content-type: application/grpc' -H 'te: trailers' --data-binary @$HOME/lab/hello.bin http://api.example.test$p | grep -o 'host=[^ ]*'; done
/h2/           host=h2back
/h2-host/      host=api.example.test
/h2-empty/     host=h2back
/echo.Addr/Say host=127.0.0.1:8093
/echo.Host/Say host=api.example.test
/echo.Empty/Say host=h2back
```
<!-- capture: the empty values fall back to the address's host (1.31.4) -->

- **`/h2/`** and **`/echo.Addr/`**: by default, the host and port of the address in `proxy_pass` or `grpc_pass`: the group's name, or `127.0.0.1:8093` for a bare address.
- **`/h2-host/`** and **`/echo.Host/`**: `Host $host` replaced it with the client's host name, `api.example.test`. A back end that routes by name, as gRPC servers behind a mesh often do, needs that, or a fixed name: `grpc_set_header Host billing.internal;`.
- **`/h2-empty/`** and **`/echo.Empty/`**: the empty value fell back to the address's host. The `:authority` went all the same.

## Metadata: grpc_set_header

| Syntax | Default | Context |
| --- | --- | --- |
| `grpc_set_header field value;` | `grpc_set_header Content-Length $content_length;` | `http`, `server`, `location` |

[`grpc_set_header`](https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_set_header) "Allows redefining or appending fields to the request header passed to the gRPC server. The value can contain text, variables, and their combinations." gRPC metadata is HTTP/2 headers, so this is how nginx adds metadata to a call: who the client was, a request ID, an authenticated user from `auth_request` ([[access-control-and-auth]]). Its rules are `proxy_set_header`'s:

- **Inheritance**: "These directives are inherited from the previous configuration level if and only if there are no grpc_set_header directives defined on the current level." One `grpc_set_header` in a location drops every one from the server level, the array-directive trap of [[the-configuration-language]].
- **An empty value removes a header**: "If the value of a header field is an empty string then this field will not be passed to a gRPC server", such as `grpc_set_header Accept-Encoding "";`. `Host` is the exception, as above.
- **The client's own headers pass**, the call's metadata among them, except those nginx's defaults leave out: in the module's source, `Host`, `Connection`, `Proxy-Connection`, `Transfer-Encoding`, `Keep-Alive`, `Expect` and `Upgrade` are set to empty, and `TE` is passed only as `trailers`. Connection headers mean nothing in HTTP/2, and since 1.31.0 nginx rejects HTTP/2 requests that carry them ([[http2-and-http3]]).

`/echo.Meta/` adds `X-Forwarded-For` and removes the client's `Content-Type`:

```console runnable
$ curl -sS -m 10 --http2-prior-knowledge -H 'content-type: application/grpc' -H 'te: trailers' -H 'x-forwarded-for: 192.0.2.7' --data-binary @$HOME/lab/hello.bin http://api.example.test/echo.Meta/Say
HTTP/2.0 h2=h2c host=h2back POST /echo.Meta/Say te=trailers ct= xff=192.0.2.7, 127.0.0.1 conn=31
```
<!-- capture: the conn= number varies -->

`$proxy_add_x_forwarded_for` is the client's `X-Forwarded-For` with `$remote_addr` added, `192.0.2.7, 127.0.0.1`, which only a trusted proxy in front should be allowed to start ([[reverse-proxy-basics]]). `ct=` is empty: the removal worked, and a real gRPC server would now refuse the call, which is why nobody removes it. The default `Content-Length $content_length` sends a length when the client gave one; gRPC clients stream and give none, and then there is none.

## The back end's headers

Three directives decide what of the back end's response headers reaches the client, `proxy_hide_header`, `proxy_pass_header` and `proxy_ignore_headers` in the gRPC module ([[headers-and-cors]]):

- **[`grpc_hide_header`](https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_hide_header)** `field;`: "By default, nginx does not pass the header fields "Date", "Server", and "X-Accel-..." from the response of a gRPC server to a client. The grpc_hide_header directive sets additional fields that will not be passed." nginx adds its own `Date` and `Server`.
- **[`grpc_pass_header`](https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_pass_header)** `field;` "Permits passing otherwise disabled header fields from a gRPC server to a client", such as `grpc_pass_header Server;`.
- **[`grpc_ignore_headers`](https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_ignore_headers)** `field ...;` "Disables processing of certain response header fields from the gRPC server. The following fields can be ignored: "X-Accel-Redirect" and "X-Accel-Charset"." Unless ignored, a back end's `X-Accel-Redirect` makes nginx do an internal redirect to the URI it names and `X-Accel-Charset` sets the response's charset. A gRPC back end has no business sending either, and one you do not fully trust should not be able to: `grpc_ignore_headers X-Accel-Redirect X-Accel-Charset;` makes them plain headers, which `X-Accel-...` hiding then drops.

Metadata a service sends only for its own debugging, an internal host name or a build ID, is what `grpc_hide_header` is for. The Greeter's `x-app`:

```console runnable
$ nlab grpc
grpc1 on grpc://127.0.0.1:50051 (helloworld.Greeter, plaintext)
```

```sh runnable
sudo tee /etc/nginx/conf.d/greeter.conf > /dev/null <<'EOF'
upstream greeters {
    server 127.0.0.1:50051;
}

server {
    listen 80;
    server_name shop.example.test;

    location /helloworld.Greeter/ {
        grpc_hide_header x-app;
        grpc_pass grpc://greeters;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until lab-grpc-client --timeout 2 shop.example.test:80 x 2>/dev/null | grep -q Hello || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; lab-grpc-client --metadata 127.0.0.1:50051 Ada | grep -c '^x-app'; lab-grpc-client --metadata shop.example.test:80 Ada | grep -c '^x-app'
1
0
```
<!-- capture: the h2c call to shop.example.test, a server without http2 on, works because the port's default server has it -->

Straight from the Greeter, one `x-app`; through nginx, none. The `shop.example.test` server needs no `http2 on` of its own: the default server of port 80, `api.example.test`'s, has it, and that is the setting that counts in cleartext. Its calls reach it by name like any request.

## When HTTP/2 to a back end is worth it

- **The back end speaks only HTTP/2**: a gRPC server for `grpc_pass`, and for `proxy_http_version 2` the services and sidecars that listen in h2c only.
- **Streaming bodies without chunks**: from the docs of `proxy_request_buffering`, a chunked request body is buffered "regardless of the directive value unless HTTP/1.1 or HTTP/2 is enabled for proxying" ([[buffering-timeouts-and-errors]]).
- **Not fewer connections.** One request at a time on each connection, as with HTTP/1.1 and keepalive; multiplexing stays on the client's side of nginx.
- **Caching works** as with HTTP/1.1: the 1.31.3 changes fixed a message "when sending a cached HTTP/2 response in the ngx_http_proxy_v2_module".

The code is young, and its first releases had holes ([security advisories](https://nginx.org/en/security_advisories.html)): CVE-2026-42926, "HTTP/2 request injection in the ngx_http_proxy_module", rated medium, in 1.29.4 to 1.30.0 and fixed in 1.31.0 and 1.30.1, of which CHANGES says "when using the "proxy_set_body" directive, an attacker might inject data in the proxied request to an HTTP/2 backend"; and CVE-2026-42055, "Buffer overflow in the ngx_http_proxy_v2_module and ngx_http_grpc_module", rated medium, in 1.13.10 to 1.31.1 and fixed in 1.31.2 and 1.30.3. 1.31.8 has both fixes; keep it current ([[hardening-nginx]]).

```console runnable
$ sudo rm /etc/nginx/conf.d/h2.conf /etc/nginx/conf.d/greeter.conf; sudo nginx -s reload
```

```mistakes
- **`proxy_http_version 2` to a back end that speaks HTTP/1.1.** No downgrade: every request is a 502.
- **Expecting `proxy_http_version 2` to use fewer back end connections.** nginx sends one request per connection at a time.
- **A bare address after `proxy_http_version 2`.** No connection cache, and an HTTP/2 handshake for every request; use an `upstream` group.
- **Forgetting that the default `:authority` is the group's name.** A back end that routes by name gets `greeters`; set `grpc_set_header Host` or `proxy_set_header Host`.
- **One `grpc_set_header` in a location, the rest at server level.** The location's list replaces the server's.
- **Removing `Content-Type` or `TE` on the way to a gRPC server.** It refuses the call.
- **Trusting every back end's `X-Accel-Redirect`.** `grpc_ignore_headers X-Accel-Redirect` stops a back end from redirecting nginx internally.
```

## Practice

```quiz
id: h2-version
question: "Since which version can `proxy_pass` speak HTTP/2 to a back end, and how?"
options:
  - text: "1.29.4, with `proxy_http_version 2;`"
    correct: true
  - "1.13.10, with `http2 on;` in the location"
  - "1.25.1, with `listen ... http2`"
  - "It cannot; only grpc_pass speaks HTTP/2"
explain: "The proxy module's HTTP/2 arrived in 1.29.4; the gRPC module has had it since 1.13.10."
```

```quiz
id: h2-start
question: "With `proxy_http_version 2` and `proxy_pass http://app;`, how does nginx start HTTP/2 on the connection?"
options:
  - "With Upgrade: h2c"
  - text: "By prior knowledge: it sends HTTP/2's preface at once"
    correct: true
  - "By ALPN"
  - "It tries HTTP/1.1 first"
explain: "In cleartext, prior knowledge; over https://, ALPN h2."
```

```quiz
id: h2-downgrade
question: "The back end of a location with `proxy_http_version 2` speaks only HTTP/1.1. What does the client get?"
options:
  - "The answer, over HTTP/1.1 to the back end"
  - text: "A 502"
    correct: true
  - "A 505 from nginx"
  - "A redirect"
explain: "nginx does not downgrade; the back end cannot read the HTTP/2 preface and nginx reports a bad gateway."
```

```quiz
id: h2-authority
question: "`upstream billing { ... }` and `location /shop.Billing/ { grpc_pass grpc://billing; }`. What `:authority` does the back end get?"
options:
  - "The client's :authority"
  - text: "`billing`, the host part of the grpc_pass address"
    correct: true
  - "None"
  - "127.0.0.1"
explain: "Set grpc_set_header Host $host; or a fixed name to change it."
```

```quiz
id: h2-empty
question: "nginx 1.31.8, `grpc_set_header Host \"\";` and `grpc_pass grpc://billing;`. What happens to the `:authority`?"
options:
  - "It is left out"
  - text: "It is sent as `billing`: since 1.31.4 it is always sent"
    correct: true
  - "nginx -t fails"
  - "It is sent empty"
explain: "An empty Host falls back to the address's host; for HTTP/1.1 back ends Host likewise always goes."
```

```quiz
id: h2-inherit
question: "The server has `grpc_set_header X-Real-IP $remote_addr;` and a location has `grpc_set_header X-Request-ID $request_id;`. What does that location send?"
options:
  - "Both headers"
  - text: "Only X-Request-ID: the location's list replaces the server's"
    correct: true
  - "Only X-Real-IP"
  - "Neither"
explain: "grpc_set_header is inherited only when the current level has none."
```

```quiz
id: h2-hide
question: "Which response headers from a gRPC back end does nginx drop without being told? Choose all that apply."
options:
  - text: "Date"
    correct: true
  - text: "Server"
    correct: true
  - text: "X-Accel-Buffering"
    correct: true
  - "grpc-status"
explain: "Date, Server and X-Accel-... are hidden by default; grpc_pass_header brings one back; grpc-status is a trailer and passes as is."
```

```task
id: h2-kept
title: HTTP/2 to the back end, on kept connections
goal: |
  The setup writes `/etc/nginx/conf.d/h2back.conf`, an HTTP/2 back end on 127.0.0.1:8093 (another server in the same nginx) that answers every request with `PROTOCOL host=HOST conn=N`: the request's protocol, its `Host` or `:authority`, and the number of the connection it came on. Write `/etc/nginx/conf.d/api.conf` with a server for `api.example.test` on port 80 whose `/h2/` proxies to that back end over HTTP/2, through an upstream group named `h2back` so connections are kept, with the client's host name as the `:authority`. Reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/api.conf
  sudo tee /etc/nginx/conf.d/h2back.conf > /dev/null <<'EOF'
  server {
      listen 127.0.0.1:8093;
      http2 on;
      default_type text/plain;
      return 200 "$server_protocol host=$http_host conn=$connection\n";
  }
  EOF
  sudo nginx -s reload
hints:
  - "`upstream h2back { server 127.0.0.1:8093; }`, then `proxy_http_version 2;` and `proxy_pass http://h2back;`."
  - "`proxy_set_header Host $host;` sets the `:authority` for HTTP/2."
checks:
  - name: /h2/ reaches the back end in HTTP/2 with the client's host
    run: curl -sS -m 10 http://api.example.test/h2/ 2>&1 | cut -d' ' -f1,2
    expect: "HTTP/2.0 host=api.example.test"
    within: 30
  - name: two requests on one client connection use one back end connection
    run: |
      curl -sS -m 10 http://api.example.test/h2/ http://api.example.test/h2/ 2>&1 | grep -o 'conn=[0-9]*' | sort -u | wc -l | tr -d ' '
    expect: "1"
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  upstream h2back {
      server 127.0.0.1:8093;
  }

  server {
      listen 80;
      server_name api.example.test;

      location /h2/ {
          proxy_http_version 2;
          proxy_set_header Host $host;
          proxy_pass http://h2back;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: h2-meta
title: Metadata and a name for a gRPC back end
goal: |
  The setup writes `/etc/nginx/conf.d/h2back.conf`, an HTTP/2 back end on 127.0.0.1:8093 that answers every request with `host=HOST xff=VALUE`: its `:authority` and its `X-Forwarded-For`. It stands in for a gRPC service that routes by name and wants to know the client. Write `/etc/nginx/conf.d/api.conf` with a server for `api.example.test` on port 80 that accepts gRPC in cleartext and passes the calls of the service `billing.Billing` to the back end with `grpc_pass`, with the `:authority` `billing.internal` and the client's address added to `X-Forwarded-For`. Reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/default.conf /etc/nginx/conf.d/api.conf
  sudo tee /etc/nginx/conf.d/h2back.conf > /dev/null <<'EOF'
  server {
      listen 127.0.0.1:8093;
      http2 on;
      default_type text/plain;
      return 200 "host=$http_host xff=$http_x_forwarded_for\n";
  }
  EOF
  sudo nginx -s reload
hints:
  - "`listen 80 default_server;` and `http2 on;`, then `location /billing.Billing/`."
  - "`grpc_set_header Host billing.internal;` and `grpc_set_header X-Forwarded-For $proxy_add_x_forwarded_for;`, both in the same location."
checks:
  - name: a call to billing.Billing reaches the back end with the :authority billing.internal
    run: |
      printf '\000\000\000\000\000' > /tmp/h2-meta-empty.bin
      curl -sS -m 10 --http2-prior-knowledge -H 'content-type: application/grpc' -H 'te: trailers' --data-binary @/tmp/h2-meta-empty.bin http://api.example.test/billing.Billing/Charge 2>&1 | grep -o 'host=[^ ]*'
    expect: "host=billing.internal"
    within: 30
  - name: X-Forwarded-For carries the client's address after the one it sent
    run: |
      curl -sS -m 10 --http2-prior-knowledge -H 'content-type: application/grpc' -H 'te: trailers' -H 'x-forwarded-for: 192.0.2.9' --data-binary @/tmp/h2-meta-empty.bin http://api.example.test/billing.Billing/Charge 2>&1 | sed 's/^.*xff=//'
    expect: "192.0.2.9, 127.0.0.1"
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  server {
      listen 80 default_server;
      http2 on;
      server_name api.example.test;

      location /billing.Billing/ {
          grpc_set_header Host billing.internal;
          grpc_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
          grpc_pass grpc://127.0.0.1:8093;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
