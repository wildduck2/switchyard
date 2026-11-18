---
id: grpc-pass
title: "gRPC through nginx: grpc_pass"
summary: "gRPC is HTTP/2 with rules of its own: every call is a POST to /package.Service/Method, its body is a run of length-prefixed messages, and its result travels in a grpc-status trailer. Accept it on a server with http2 on, in cleartext on the port's default server or over TLS, pass it with grpc_pass, route it by service and method in locations, make a call by hand with curl to see every byte, and log each call's gRPC status, which the HTTP status does not tell."
minutes: 40
objectives:
  - "Read a gRPC call as HTTP/2: the POST, the `:path` of service and method, `content-type: application/grpc`, `te: trailers`, the length-prefixed messages and the `grpc-status` trailer"
  - "Accept gRPC with `http2 on`, in cleartext on the port's default server or over TLS with ALPN"
  - "Pass calls with `grpc_pass` to an address, a `grpc://` or `grpcs://` URL, a UNIX socket, a group or a variable"
  - "Route gRPC by package, service and method with prefix and exact locations, and read what a client sees for a path nginx does not route"
  - "Make a gRPC call by hand with curl and read the reply's bytes and trailers"
  - "Log every call's gRPC status with `$upstream_trailer_grpc_status` and `$sent_http_grpc_status`"
sources:
  - title: "nginx: Module ngx_http_grpc_module"
    url: https://nginx.org/en/docs/http/ngx_http_grpc_module.html
  - title: "nginx: grpc_pass"
    url: https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_pass
  - title: "nginx: the http2 directive"
    url: https://nginx.org/en/docs/http/ngx_http_v2_module.html#http2
  - title: "nginx: $upstream_trailer_name and the other upstream variables"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#variables
  - title: "nginx: CHANGES (1.13.10, the gRPC module; 1.17.8, variables in grpc_pass)"
    url: https://nginx.org/en/CHANGES
  - title: "gRPC over HTTP2 (the wire protocol)"
    url: https://github.com/grpc/grpc/blob/master/doc/PROTOCOL-HTTP2.md
  - title: "gRPC: status codes"
    url: https://grpc.io/docs/guides/status-codes/
  - title: "NGINX blog: Introducing gRPC Support with NGINX 1.13.10 (2018)"
    url: https://blog.nginx.org/blog/nginx-1-13-10-grpc
  - title: "F5 NGINX blog: Deploying NGINX as an API Gateway, Part 3: Publishing gRPC Services"
    url: https://www.f5.com/company/blog/nginx/deploying-nginx-plus-as-an-api-gateway-part-3-publishing-grpc-services
resources:
  - title: "gRPC: core concepts (unary and streaming calls)"
    url: https://grpc.io/docs/what-is-grpc/core-concepts/
    kind: docs
    note: "The four kinds of call nginx carries: unary, server streaming, client streaming and bidirectional."
  - title: "Protocol Buffers: encoding"
    url: https://protobuf.dev/programming-guides/encoding/
    kind: reference
    note: "How the bytes of a message are laid out, the field tags and lengths the hand-made call writes."
---

## What a gRPC call is on the wire

gRPC is a way to call functions on another machine: a client calls `SayHello` on a `Greeter` service, and a server runs it and answers. Underneath it is ordinary HTTP/2, with a few rules on top, written down in [gRPC over HTTP2](https://github.com/grpc/grpc/blob/master/doc/PROTOCOL-HTTP2.md). A call to the method `SayHello` of the service `Greeter` in the package `helloworld` is:

- **A POST** to the path `/helloworld.Greeter/SayHello`: "Path → ":path" "/" Service-Name "/" {method name}", and "Path is case-sensitive."
- **`content-type: application/grpc`**, sometimes with `+proto` or `+json` after it.
- **`te: trailers`**, which the protocol defines as "Used to detect incompatible proxies": a proxy that drops it would also drop the trailers.
- **An optional `grpc-timeout`**, the client's deadline, such as `10S` or `250m` (S for seconds, m for milliseconds, and H, M, u and n for hours, minutes, microseconds and nanoseconds). The last lesson uses it.
- **A body of length-prefixed messages**: each message is one byte that says whether it is compressed, four bytes of length in big-endian order, then the message itself, usually a Protocol Buffers encoding.

The answer is an HTTP/2 `:status 200`, the response headers (gRPC calls them **metadata**), the reply's messages, and at the end the **trailers**: a header block after the body, with `grpc-status`, a number from 0 (`OK`) to 16, and an optional `grpc-message`. "Status must be sent in Trailers even if the status code is OK." A call that fails at once may skip the body: "Trailers-Only is permitted for calls that produce an immediate error", one header block with `:status 200` and the `grpc-status` together.

So **the HTTP status of a gRPC call is 200 whether it worked or not.** What happened is in `grpc-status`, one of these ([status codes](https://grpc.io/docs/guides/status-codes/)):

| Code | Name | | Code | Name |
| --- | --- | --- | --- | --- |
| 0 | `OK` | | 9 | `FAILED_PRECONDITION` |
| 1 | `CANCELLED` | | 10 | `ABORTED` |
| 2 | `UNKNOWN` | | 11 | `OUT_OF_RANGE` |
| 3 | `INVALID_ARGUMENT` | | 12 | `UNIMPLEMENTED` |
| 4 | `DEADLINE_EXCEEDED` | | 13 | `INTERNAL` |
| 5 | `NOT_FOUND` | | 14 | `UNAVAILABLE` |
| 6 | `ALREADY_EXISTS` | | 15 | `DATA_LOSS` |
| 7 | `PERMISSION_DENIED` | | 16 | `UNAUTHENTICATED` |
| 8 | `RESOURCE_EXHAUSTED` | | | |

A call carries one request message and one reply (**unary**), or a stream of them in either direction or both (**server streaming**, **client streaming**, **bidirectional**). They all look the same to HTTP/2: one stream whose body goes on as long as the call does.

Why HTTP/2 and nothing older: trailers, many calls at once on one connection, and long streams both ways. NGINX's announcement of gRPC support puts it as "The gRPC protocol mandates HTTP/2 in order to take advantage of the multiplexing and streaming features" ([NGINX blog, 2018](https://blog.nginx.org/blog/nginx-1-13-10-grpc)). For nginx that means two things: the client side must speak HTTP/2 to nginx, and nginx must speak HTTP/2 to the gRPC server, which is what the module [ngx_http_grpc_module](https://nginx.org/en/docs/http/ngx_http_grpc_module.html) does: it "allows passing requests to a gRPC server (1.13.10). The module requires the ngx_http_v2_module module." Both are in nginx.org's packages.

## The lab's Greeter

The add-on `nginx-apps` brings a gRPC server, the Greeter of gRPC's own hello-world example, and a client for it. `nlab grpc` starts it:

```console runnable
$ nlab grpc
grpc1 on grpc://127.0.0.1:50051 (helloworld.Greeter, plaintext)

$ lab-grpc-client 127.0.0.1:50051 Ada
Hello, Ada, from grpc1

$ lab-grpc-client --metadata 127.0.0.1:50051 Ada
Hello, Ada, from grpc1
x-app: grpc1

$ lab-grpc-client 127.0.0.1:50051 fail:14; echo "exit $?"
status UNAVAILABLE (14): grpc1 fails as asked
exit 1

$ lab-grpc-client --health 127.0.0.1:50051
SERVING
```

- **`nlab grpc [--tls] [N]`** starts N Greeters, `grpc1` on 127.0.0.1:50051, `grpc2` on 50052 and so on, one by default, in cleartext unless `--tls`. Like every `nlab` service it runs as the learner and stops at the next reset.
- **`lab-grpc-client HOST:PORT NAME`** calls `helloworld.Greeter/SayHello` with `NAME` and prints the reply's message. The Greeter answers `Hello, NAME, from grpc1`, so every reply names the server that made it.
- **`--metadata`** prints the reply's metadata as well: the Greeter sends `x-app: grpc1`, as labapp sends `X-App`.
- **`fail:CODE`** as the name makes the Greeter fail with that gRPC status, and **`sleep:N`** makes it answer after N seconds. A failed call prints `status NAME (CODE): message` on stdout and exits 1.
- **`--health`** calls the standard gRPC health check, `grpc.health.v1.Health/Check`, and prints the status; the last lesson is about it.

The client's other options are `--tls` (TLS, checked against the machine's trust store, which holds the lab CA), `--ca FILE`, `--authority NAME` and `--timeout S`, the call's deadline, 10 seconds by default.

## The first grpc_pass

A server that accepts gRPC needs HTTP/2. Over TLS, client and nginx agree on it in the handshake by ALPN; in cleartext, a gRPC client simply starts talking HTTP/2, which is h2c by prior knowledge ([[http2-and-http3]]). [`http2`](https://nginx.org/en/docs/http/ngx_http_v2_module.html#http2) `on` (1.25.1) in the server turns it on, and on a cleartext port nginx looks for HTTP/2's opening bytes with the setting of the port's **default server**, so this server takes port 80 over and the stock one goes:

```sh runnable
sudo rm /etc/nginx/conf.d/default.conf
sudo tee /etc/nginx/conf.d/grpc.conf > /dev/null <<'EOF'
server {
    listen 80 default_server;
    http2 on;
    server_name api.example.test;

    location /helloworld.Greeter/ {
        grpc_pass grpc://127.0.0.1:50051;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until lab-grpc-client --timeout 2 api.example.test:80 Ada 2>/dev/null | grep -q Hello || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; lab-grpc-client api.example.test:80 Ada
Hello, Ada, from grpc1

$ tail -n 1 /var/log/nginx/access.log
127.0.0.1 - - [16/Nov/2026:10:12:01 +0000] "POST /helloworld.Greeter/SayHello HTTP/2.0" 200 29 "-" "grpc-python/1.66.2 grpc-c/43.0.0 (linux; chttp2)" "-"
```
<!-- capture: the user agent carries the grpcio and gRPC core versions of the node; 29 bytes of body -->

- **`listen 80 default_server;`** with **`http2 on;`**: a connection to port 80 whose first bytes are HTTP/2's preface becomes HTTP/2, and any other stays HTTP/1.1, so browsers and curl still reach the port. `http2 on` in a server that is not the port's default does nothing for cleartext HTTP/2 on it, a trap [[http2-and-http3]] shows.
- **`location /helloworld.Greeter/`**: a prefix location for the service. Every method of it, `SayHello` and any other, starts with that path.
- **`grpc_pass grpc://127.0.0.1:50051;`** passes the call to the Greeter, in HTTP/2 over cleartext TCP.
- **The access log line** is a POST to `/helloworld.Greeter/SayHello` over `HTTP/2.0`, answered 200 with 29 bytes of body, from a client that calls itself `grpc-python` on the gRPC core library. Nothing in it says whether the call worked; the log section below adds that.

`lab-grpc-client api.example.test:80` connects to port 80 of `api.example.test`, which `/etc/hosts` maps to 127.0.0.1, and sends `api.example.test:80` as the call's `:authority`, the HTTP/2 form of `Host`, so the server is chosen by name as for any request.

## What grpc_pass takes

| Syntax | Default | Context |
| --- | --- | --- |
| `grpc_pass address;` | none | `location`, `if` in `location` |

[`grpc_pass`](https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_pass) "Sets the gRPC server address." Its forms:

- **A host and port**, `grpc_pass localhost:9000;`, or the same with the scheme, **`grpc_pass grpc://127.0.0.1:9000;`**: cleartext HTTP/2.
- **A UNIX-domain socket**, `grpc_pass unix:/tmp/grpc.socket;`, for a server on the same machine.
- **`grpcs://`**: "To use gRPC over SSL, the "grpcs://" scheme should be used: `grpc_pass grpcs://127.0.0.1:443;`" The fourth lesson is about it.
- **A name that resolves to several addresses**: "all of them will be used in a round-robin fashion". Names are resolved once, when the configuration loads, from `/etc/hosts` and DNS, as for `proxy_pass` ([[reverse-proxy-basics]]).
- **A server group**: `grpc_pass grpc://greeters;` with an `upstream greeters { ... }` block, the next lesson.
- **Variables** (1.17.8): "In this case, if an address is specified as a domain name, the name is searched among the described server groups, and, if not found, is determined using a resolver." The next lesson picks a group with one.

Two differences from `proxy_pass` matter at once. There is **no URI part**: the gRPC path is the method, and it goes to the server as the client sent it. And the response is not buffered: "The response is passed to the client synchronously, as soon as it is received", which is what streaming calls need. "Trailer fields received from an upstream server are passed to a client as is, without interpretation", so `grpc-status` reaches the client with no directive to ask for it, where an HTTP/1.1 back end's trailers need `proxy_pass_trailers` ([[headers-and-cors]]).

## A call by hand

A gRPC client hides the protocol. curl can make the same call, which shows every part of it. The request message is a Protocol Buffers `HelloRequest` whose field 1, `name`, is `Ada`: the byte `\n` (0x0a: field 1, of the length-delimited kind), the length 3, and the three letters. With the five bytes of gRPC's prefix in front:

```console runnable
$ printf '\000\000\000\000\005\012\003Ada' > ~/lab/hello.bin; od -An -c ~/lab/hello.bin
  \0  \0  \0  \0 005  \n 003   A   d   a
```
<!-- capture: od's spacing as the node's od prints it -->

`printf` with octal escapes writes bytes: `\000` the flag (0, not compressed), `\000\000\000\005` the length, 5, in four bytes, then `\012\003Ada`, the message. `od -An -c` prints each byte as a character, or as its octal value when it is not one, with no offsets (`-An`).

```console runnable
$ curl -sS -m 10 --http2-prior-knowledge -H 'content-type: application/grpc' -H 'te: trailers' --data-binary @$HOME/lab/hello.bin -D - -o ~/lab/reply.bin http://api.example.test/helloworld.Greeter/SayHello
HTTP/2 200 
server: nginx/1.31.8
date: Mon, 16 Nov 2026 10:12:30 GMT
content-type: application/grpc
x-app: grpc1
grpc-accept-encoding: identity, deflate, gzip

grpc-status: 0
```
<!-- capture: the trailers (grpc-status 0, perhaps grpc-message) come after the blank line; grpc-accept-encoding is the Greeter's own and may differ or be absent -->

- **`--http2-prior-knowledge`** speaks HTTP/2 at once in cleartext, as a gRPC client does; `-H` adds the two headers gRPC requires; **`--data-binary @FILE`** sends the file as the body, byte for byte, and makes the request a POST.
- **`-D -`** writes the response's headers to stdout, and for HTTP/2 curl writes the trailers there too, after the blank line that ends the headers. **`-o ~/lab/reply.bin`** keeps the body.
- **`HTTP/2 200`**, then `server` and `date`, which nginx adds as for every response, `content-type: application/grpc`, and the Greeter's metadata, `x-app: grpc1`.
- **`grpc-status: 0`**, in the trailers: `OK`.

The reply's body is one length-prefixed message:

```console runnable
$ od -An -c ~/lab/reply.bin
  \0  \0  \0  \0 030  \n 026   H   e   l   l   o   ,       A   d
   a   ,       f   r   o   m       g   r   p   c   1
```
<!-- capture: 29 bytes: 030 is 24 and 026 is 22 -->

The flag `\0`, then `\0 \0 \0 030`, a length of 24 (030 in octal), then the `HelloReply`: `\n` for field 1, `message`, 026 (22) bytes long, and the 22 bytes of `Hello, Ada, from grpc1`. 29 bytes in all, the number in the access log. nginx passed all of it without reading it: it is HTTP/2 framing nginx understands, and gRPC framing inside that it does not need to.

## Routing by service and method

The path is `/package.Service/Method`, so locations route gRPC the way they route anything else, and the F5 gRPC gateway article does exactly that: a prefix that "matches all of the services and RPC methods" of a package, and for one method, "an exact match on the URI" with `=` ([F5 NGINX blog](https://www.f5.com/company/blog/nginx/deploying-nginx-plus-as-an-api-gateway-part-3-publishing-grpc-services)).

| Location | Matches |
| --- | --- |
| `location /helloworld. { }` | every service of the package `helloworld` |
| `location /helloworld.Greeter/ { }` | every method of the service `helloworld.Greeter` |
| `location = /helloworld.Greeter/SayHello { }` | that one method |

So far only the Greeter is routed. Its health check is another service, `grpc.health.v1.Health`, and nginx has no location for it:

```console runnable
$ lab-grpc-client --health api.example.test:80
status UNIMPLEMENTED (12): Received http2 header with status: 404

$ grep '\[error\]' /var/log/nginx/error.log | tail -n 1 | cut -d' ' -f3,6-
[error] open() "/etc/nginx/html/grpc.health.v1.Health/Check" failed (2: No such file or directory), client: 127.0.0.1, server: api.example.test, request: "POST /grpc.health.v1.Health/Check HTTP/2.0", host: "api.example.test:80"
```
<!-- capture: the client's wording for a 404; the static path under the compiled-in prefix /etc/nginx -->

With no location that matches, the request went to nginx's static file handling under the default root, `html` in the prefix `/etc/nginx`, and got a **404**. The client turned the HTTP status into a gRPC one: there is no `grpc-status` in nginx's 404, and gRPC's [HTTP to gRPC status mapping](https://github.com/grpc/grpc/blob/master/doc/http-grpc-status-mapping.md) makes 404 `UNIMPLEMENTED`. `cut -d' ' -f3,6-` keeps the error log line's level and message and drops the date, time, process and connection numbers. The last lesson makes nginx answer such paths in gRPC itself.

Route the health check's one method too:

```sh runnable
sudo tee /etc/nginx/conf.d/grpc.conf > /dev/null <<'EOF'
server {
    listen 80 default_server;
    http2 on;
    server_name api.example.test;

    location /helloworld.Greeter/ {
        grpc_pass grpc://127.0.0.1:50051;
    }
    location = /grpc.health.v1.Health/Check {
        grpc_pass grpc://127.0.0.1:50051;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until lab-grpc-client --timeout 2 --health api.example.test:80 2>/dev/null | grep -qx SERVING || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; lab-grpc-client --health api.example.test:80
SERVING
```

`location = /grpc.health.v1.Health/Check` passes `Check` and nothing else: the same service's streaming `Watch` method still gets the 404. Exposing exactly the methods you mean to is the point of routing by method: an internal admin service on the same back end stays unreachable from outside.

## Logging the gRPC status

The access log said 200 for a call that worked, and it says 200 for one that failed. The status a gRPC server sent is in the trailers, and nginx keeps the back end's trailers in variables: [`$upstream_trailer_name`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#var_upstream_trailer_) "keeps fields from the end of the response obtained from the upstream server (1.13.10)", so `grpc-status` is `$upstream_trailer_grpc_status`. A Trailers-Only answer carries it as a header instead, and so does an answer nginx makes itself; that one is in `$sent_http_grpc_status`, the header nginx sent. The F5 article's log uses both through a `map`: "Under normal conditions, grpc-status is returned as an HTTP/2 trailer from the backend", but it "might be returned as an HTTP/2 header, either by the backend or by NGINX itself."

```sh runnable
sudo tee /etc/nginx/conf.d/grpc.conf > /dev/null <<'EOF'
map $upstream_trailer_grpc_status $grpc_status {
    default $upstream_trailer_grpc_status;
    ''      $sent_http_grpc_status;
}
log_format grpc '$remote_addr "$request" $status gs=$grpc_status up=$upstream_addr';

server {
    listen 80 default_server;
    http2 on;
    server_name api.example.test;
    access_log /var/log/nginx/grpc.log grpc;

    location /helloworld.Greeter/ {
        grpc_pass grpc://127.0.0.1:50051;
    }
    location = /grpc.health.v1.Health/Check {
        grpc_pass grpc://127.0.0.1:50051;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ -s /var/log/nginx/grpc.log ] || [ $i -ge 40 ]; do i=$((i+1)); lab-grpc-client --timeout 2 api.example.test:80 warmup > /dev/null 2>&1; sleep 0.25; done; for n in Ada fail:14 fail:5 fail:16; do lab-grpc-client api.example.test:80 $n; done; tail -n 4 /var/log/nginx/grpc.log
Hello, Ada, from grpc1
status UNAVAILABLE (14): grpc1 fails as asked
status NOT_FOUND (5): grpc1 fails as asked
status UNAUTHENTICATED (16): grpc1 fails as asked
127.0.0.1 "POST /helloworld.Greeter/SayHello HTTP/2.0" 200 gs=0 up=127.0.0.1:50051
127.0.0.1 "POST /helloworld.Greeter/SayHello HTTP/2.0" 200 gs=14 up=127.0.0.1:50051
127.0.0.1 "POST /helloworld.Greeter/SayHello HTTP/2.0" 200 gs=5 up=127.0.0.1:50051
127.0.0.1 "POST /helloworld.Greeter/SayHello HTTP/2.0" 200 gs=16 up=127.0.0.1:50051
```
<!-- capture: 200 on all four lines, gs= the gRPC status; if the Greeter answered a failure Trailers-Only, the map still fills gs from $sent_http_grpc_status -->

- **The `map`** makes `$grpc_status` the trailer's value, and when there is no such trailer (the empty string), the header's.
- **`log_format grpc`** writes the address, the request line, the HTTP status, the gRPC status and the server that answered, and **`access_log /var/log/nginx/grpc.log grpc;`** in the server sends this server's lines there instead of to `access.log`.
- **The wait loop** calls until the new workers have written a line, so the four calls that follow meet the new configuration.
- **Four lines, all 200.** `gs=` tells them apart: 0, then 14 `UNAVAILABLE`, 5 `NOT_FOUND` and 16 `UNAUTHENTICATED`, which nginx passed on untouched. An alert on the share of 5xx answers would never fire for this service; one on `gs` would.

nginx can also send a back end's 103 Early Hints on from gRPC back ends since 1.29.0, with `early_hints` ([[http2-and-http3]]); gRPC services rarely send them.

## gRPC over TLS

In cleartext, anything between client and nginx reads the calls. A gRPC front door listens on TLS, where HTTP/2 is agreed by ALPN in the handshake, and passes calls on in cleartext over the machine's own loopback or a trusted network; the 2018 announcement calls that "wrap TLS encryption and authentication around the service". A certificate for `api.example.test` from the lab CA:

```console runnable
$ nlab cert api.example.test
/home/learner/lab/certs/api.example.test.crt and api.example.test.key for api.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```

```sh runnable
sudo tee /etc/nginx/conf.d/grpc-tls.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    http2 on;
    server_name api.example.test;
    ssl_certificate     /home/learner/lab/certs/api.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/api.example.test.key;

    location /helloworld.Greeter/ {
        grpc_pass grpc://127.0.0.1:50051;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until lab-grpc-client --timeout 2 --tls api.example.test:443 Ada 2>/dev/null | grep -q Hello || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; lab-grpc-client --tls api.example.test:443 Ada
Hello, Ada, from grpc1

$ timeout 10 openssl s_client -connect 127.0.0.1:443 -servername api.example.test -alpn h2 < /dev/null 2>/dev/null | grep -E '^ALPN|Verify return'
ALPN protocol: h2
Verify return code: 0 (ok)
```
<!-- capture: openssl prints "Verify return code" indented in its summary; both lines as the node's OpenSSL prints them -->

- **`listen 443 ssl;`** with **`http2 on;`**: over TLS, `http2` is chosen per server, by the name the client sent (SNI). `ssl_certificate` and `ssl_certificate_key` are the files `nlab cert` made; their key is the learner's, mode 600, which is fine, since nginx's master reads it as root when the configuration loads ([[tls-in-nginx]]).
- **`lab-grpc-client --tls`** checks nginx's certificate against the machine's trust store, which has the lab CA, and the name `api.example.test`.
- **`openssl s_client -alpn h2`** offers `h2` as a gRPC client does; nginx chose it, and the chain checked out. `timeout 10` bounds the command, and `< /dev/null` makes it end after the handshake.

A gRPC client offers only `h2` in ALPN. Without `http2 on` in the TLS server there is no protocol in common, and the handshake fails: the client says `UNAVAILABLE` and never reaches a location.

```console runnable
$ sudo rm /etc/nginx/conf.d/grpc.conf /etc/nginx/conf.d/grpc-tls.conf; sudo nginx -s reload
```

```mistakes
- **`http2 on` in a server that is not the port's default, in cleartext.** nginx looks for HTTP/2 with the default server's setting; gRPC clients then fail on a port that serves HTTP/1.1 fine.
- **Reading the access log's 200 as success.** A gRPC failure is a 200 with a non-zero `grpc-status`; log `$upstream_trailer_grpc_status`.
- **Writing a URI part in `grpc_pass`.** There is none: the path is the method and goes as it came.
- **Routing a whole server to a back end with `location /`.** Every service on the back end, admin ones included, is then reachable; route the services and methods you mean to publish.
- **Testing with `curl --http2` on `http://`.** That asks for an upgrade nginx ignores; gRPC and curl's `--http2-prior-knowledge` start in HTTP/2.
- **A TLS front door without `http2 on`.** gRPC clients offer only `h2`, and the handshake fails.
```

## Practice

```quiz
id: gp-status
question: "A gRPC server answers a call with `grpc-status: 14`. What HTTP status does nginx log for it?"
options:
  - "502"
  - "503"
  - text: "200"
    correct: true
  - "14"
explain: "The gRPC status travels in the trailers of an HTTP 200; log $upstream_trailer_grpc_status to see it."
```

```quiz
id: gp-path
question: "Which `:path` does a call to the method `Charge` of the service `Billing` in the package `shop.v1` have?"
options:
  - "/shop/v1/Billing/Charge"
  - text: "/shop.v1.Billing/Charge"
    correct: true
  - "/Charge"
  - "/shop.v1/Billing.Charge"
explain: "\"/\" Service-Name \"/\" method name, where the service name includes its package."
```

```quiz
id: gp-h2c
question: "nginx has the stock `default.conf` on port 80 and a second server with `listen 80; http2 on; server_name api.example.test;`. A gRPC client calls api.example.test:80 in cleartext. What happens?"
options:
  - "It works: http2 on is set in the server the name selects"
  - text: "It fails: on a cleartext port, nginx detects HTTP/2 with the default server's setting, and the default server has no http2 on"
    correct: true
  - "nginx upgrades the connection with Upgrade: h2c"
  - "nginx answers in HTTP/1.1 and the client accepts it"
explain: "Before the first request nginx knows only the address and port; make the gRPC server the default or give it a port of its own."
```

```quiz
id: gp-forms
question: "Which of these are valid `grpc_pass` lines? Choose all that apply."
options:
  - text: "`grpc_pass localhost:9000;`"
    correct: true
  - text: "`grpc_pass unix:/run/app/grpc.sock;`"
    correct: true
  - text: "`grpc_pass grpcs://greeters;` with an `upstream greeters` block"
    correct: true
  - "`grpc_pass grpc://127.0.0.1:50051/helloworld.Greeter/;`"
explain: "An address, a grpc:// or grpcs:// URL, a UNIX socket or a group, but never a URI part."
```

```quiz
id: gp-trailer
question: "Which variable holds the `grpc-status` a back end sent in its trailers?"
options:
  - "`$upstream_http_grpc_status`"
  - text: "`$upstream_trailer_grpc_status`"
    correct: true
  - "`$sent_trailer_grpc_status`"
  - "`$grpc_status`, built in"
explain: "$upstream_trailer_name since 1.13.10; a Trailers-Only answer puts it in a header instead, which is why the log map falls back to $sent_http_grpc_status."
```

```quiz
id: gp-404
question: "A client calls a method no location routes, and nginx answers its static 404. What does the gRPC client report?"
options:
  - "NOT_FOUND (5)"
  - text: "UNIMPLEMENTED (12)"
    correct: true
  - "UNKNOWN (2)"
  - "OK, with an empty reply"
explain: "nginx's 404 has no grpc-status, and gRPC's HTTP to gRPC mapping turns 404 into UNIMPLEMENTED."
```

```quiz
id: gp-bytes
question: "The five bytes in front of a gRPC message are..."
options:
  - text: "one byte saying whether it is compressed, then its length in four bytes, big-endian"
    correct: true
  - "its stream ID"
  - "the grpc-status"
  - "a checksum"
explain: "Length-Prefixed-Message: Compressed-Flag, Message-Length, Message."
```

```task
id: gp-route
title: Publish the Greeter, and only what you mean to
goal: |
  `grpc1` runs on 127.0.0.1:50051, and the setup has removed the stock server. Write `/etc/nginx/conf.d/grpc.conf` with a server for `api.example.test` on port 80 that accepts gRPC in cleartext and passes to grpc1 every method of the service `helloworld.Greeter` and, of the service `grpc.health.v1.Health`, only its method `Check`. Reload.
setup: |
  nlab grpc 1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/default.conf /etc/nginx/conf.d/grpc.conf
  sudo nginx -s reload
hints:
  - "`listen 80 default_server;` and `http2 on;`: in cleartext, HTTP/2 is detected with the port's default server."
  - "A prefix location `/helloworld.Greeter/`, and an exact one, `location = /grpc.health.v1.Health/Check`."
checks:
  - name: a Greeter call through nginx on port 80
    run: lab-grpc-client --timeout 5 api.example.test:80 Ada 2>&1
    expect: "Hello, Ada, from grpc1"
    within: 30
  - name: the health check through nginx
    run: lab-grpc-client --timeout 5 --health api.example.test:80 2>&1
    expect: SERVING
  - name: the health service's Watch method is not routed (nginx answers 404 itself)
    run: |
      curl -sS -m 10 --http2-prior-knowledge -o /dev/null -w '%{http_code}\n' -H 'content-type: application/grpc' -H 'te: trailers' --data-binary @/dev/null http://api.example.test/grpc.health.v1.Health/Watch 2>&1
    expect: "404"
solution: |
  sudo tee /etc/nginx/conf.d/grpc.conf > /dev/null <<'EOF'
  server {
      listen 80 default_server;
      http2 on;
      server_name api.example.test;

      location /helloworld.Greeter/ {
          grpc_pass grpc://127.0.0.1:50051;
      }
      location = /grpc.health.v1.Health/Check {
          grpc_pass grpc://127.0.0.1:50051;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: gp-tls
title: A TLS front door for gRPC
goal: |
  `grpc1` runs on 127.0.0.1:50051, and `~/lab/certs/api.example.test.crt` and `.key` are a lab-CA certificate for `api.example.test`. Write `/etc/nginx/conf.d/grpc-tls.conf` with a server for `api.example.test` on port 443 that accepts gRPC over TLS with that certificate and passes the calls of `helloworld.Greeter` to grpc1 in cleartext. Reload. `lab-grpc-client --tls api.example.test:443 NAME` must work.
setup: |
  nlab grpc 1 > /dev/null
  [ -s /home/learner/lab/certs/api.example.test.crt ] || nlab cert api.example.test > /dev/null
  sudo rm -f /etc/nginx/conf.d/grpc-tls.conf
  sudo nginx -s reload
hints:
  - "`listen 443 ssl;`, `http2 on;`, `ssl_certificate` and `ssl_certificate_key` with the two files."
  - "`grpc_pass grpc://127.0.0.1:50051;` in `location /helloworld.Greeter/`."
checks:
  - name: a call over TLS through nginx
    run: lab-grpc-client --timeout 5 --tls api.example.test:443 Ada 2>&1
    expect: "Hello, Ada, from grpc1"
    within: 30
  - name: nginx agrees on h2 by ALPN for api.example.test
    run: |
      timeout 10 openssl s_client -connect 127.0.0.1:443 -servername api.example.test -alpn h2 < /dev/null 2>&1 | grep -E '^ALPN|^No ALPN' | head -n 1
    expect: "ALPN protocol: h2"
solution: |
  sudo tee /etc/nginx/conf.d/grpc-tls.conf > /dev/null <<'EOF'
  server {
      listen 443 ssl;
      http2 on;
      server_name api.example.test;
      ssl_certificate     /home/learner/lab/certs/api.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/api.example.test.key;

      location /helloworld.Greeter/ {
          grpc_pass grpc://127.0.0.1:50051;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
