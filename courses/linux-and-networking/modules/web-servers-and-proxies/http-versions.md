---
id: http-versions
title: "HTTP/1.1, HTTP/2 and HTTP/3"
summary: "The same requests in three versions of HTTP: HTTP/1.0's connection per request and HTTP/1.1's keep-alive, counted with `curl -w %{num_connects}`; HTTP/2's binary frames and streams, in clear text and over TLS, where ALPN picks it; one connection for many requests with `curl --parallel`; and HTTP/3 on QUIC, over UDP, which nginx serves and announces with `Alt-Svc`, and `openssl s_client -quic` connects to where Ubuntu's curl cannot."
minutes: 40
objectives:
  - Count the connections HTTP/1.0 and HTTP/1.1 open with `curl -w "%{num_connects}"`, and set how long and for how many requests nginx keeps one open
  - Serve HTTP/2 from nginx with `http2 on`, in clear text and over TLS, and read its pseudo-header fields and streams in `curl -v`
  - Say what multiplexing changes, and see it with `curl --parallel`
  - Serve HTTP/3 with `listen 443 quic`, announce it with `Alt-Svc`, and connect to it with `openssl s_client -quic -alpn h3`
sources:
  - title: "RFC 9113: HTTP/2"
    url: https://www.rfc-editor.org/rfc/rfc9113
  - title: "RFC 9114: HTTP/3"
    url: https://www.rfc-editor.org/rfc/rfc9114
  - title: "nginx: Support for QUIC and HTTP/3"
    url: https://nginx.org/en/docs/quic.html
  - title: "nginx: ngx_http_v2_module"
    url: https://nginx.org/en/docs/http/ngx_http_v2_module.html
resources:
  - title: "RFC 9000: QUIC"
    url: https://www.rfc-editor.org/rfc/rfc9000
    kind: reference
    note: "The transport HTTP/3 runs on: connections, streams, the handshake and loss recovery, over UDP."
  - title: "MDN: Evolution of HTTP"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Guides/Evolution_of_HTTP
    kind: guide
    note: "From HTTP/0.9 to HTTP/3, with what each version changed and why."
  - title: "curl: HTTP/3"
    url: https://curl.se/docs/http3.html
    kind: reference
    note: "Which QUIC libraries curl builds with for `--http3`, which is why a distribution's curl may have none."
---

## Three versions, one HTTP

*HTTP on the wire* sent requests as lines of text, as HTTP/1.1 writes them. Methods, status codes and header fields are the same in every version of HTTP, as RFC 9110 defines them once for all; the versions differ in how those requests cross the network: how many share a connection, whether they are text or binary, and whether they ride on TCP or on UDP. nginx in the lab machine serves all three:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo systemctl start nginx; getent hosts lab1
10.200.1.2      lab1
```

`lab1` is the lab machine's own name, at its address on `host0`, for the TLS certificate below.

## HTTP/1.0 and HTTP/1.1: connections

curl makes two requests in one run when it is given two URLs, with an `-o` for each. **`%{num_connects}`** is how many new connections a transfer opened:

```console runnable
$ curl -s -0 -o /dev/null -o /dev/null -w "%{num_connects} %{http_version}\n" http://localhost/ http://localhost/index.nginx-debian.html; curl -s -o /dev/null -o /dev/null -w "%{num_connects} %{http_version}\n" http://localhost/ http://localhost/index.nginx-debian.html
1 1.1
1 1.1
1 1.1
0 1.1
```

- **`-0`** sends the requests as HTTP/1.0. Each opened a connection of its own: `1` and `1`. nginx answers in HTTP/1.1, the highest version it speaks, which **`%{http_version}`** reports, and in a way a 1.0 client reads.
- **Without `-0`**, HTTP/1.1, the second request opened none: `1`, then `0`. It went on the connection the first left open.

`-v` shows why:

```console runnable
$ curl -s -v -o /dev/null -o /dev/null http://localhost/ http://localhost/index.nginx-debian.html 2>&1 | grep -E "^\* |^> GET|^< HTTP|^< Connection"
* Host localhost:80 was resolved.
* IPv6: ::1
* IPv4: 127.0.0.1
*   Trying [::1]:80...
* Established connection to localhost (::1 port 80) from ::1 port 55366
* using HTTP/1.x
> GET / HTTP/1.1
* Request completely sent off
< HTTP/1.1 200 OK
< Connection: keep-alive
* Connection #0 to host localhost:80 left intact
* Reusing existing http: connection with host localhost
> GET /index.nginx-debian.html HTTP/1.1
* Request completely sent off
< HTTP/1.1 200 OK
< Connection: keep-alive
* Connection #0 to host localhost:80 left intact

$ curl -s -0 -v -o /dev/null -o /dev/null http://localhost/ http://localhost/index.nginx-debian.html 2>&1 | grep -E "^\* |^> GET|^< HTTP|^< Connection"
* Host localhost:80 was resolved.
* IPv6: ::1
* IPv4: 127.0.0.1
*   Trying [::1]:80...
* Established connection to localhost (::1 port 80) from ::1 port 55380
* using HTTP/1.x
> GET / HTTP/1.0
* Request completely sent off
< HTTP/1.1 200 OK
< Connection: close
* shutting down connection #0
* Hostname localhost was found in DNS cache
*   Trying [::1]:80...
* Established connection to localhost (::1 port 80) from ::1 port 55384
* using HTTP/1.x
> GET /index.nginx-debian.html HTTP/1.0
* Request completely sent off
< HTTP/1.1 200 OK
< Connection: close
* shutting down connection #1
```

- **HTTP/1.1 keeps connections open** unless one side says `Connection: close`. nginx answers `Connection: keep-alive`, curl leaves **connection #0** "intact", and the next request is **"Reusing existing http: connection"**: no new TCP handshake, from local port 55366 both times.
- **HTTP/1.0 closes the connection after each answer** unless the client asks to keep it, with `Connection: keep-alive`. nginx answers `Connection: close`, and curl opens **connection #1** from a new port, 55384, for the second request.

Each new connection costs a round trip for the TCP handshake, and with TLS another one or two, before the first byte of the request; on a link with 100 ms of delay, that is a fifth of a second per request. Keep-alive pays it once. nginx sets how long an idle connection waits for its next request, and how many requests it serves:

```console runnable
$ grep -rn keepalive /etc/nginx/; echo "exit $?"
exit 1
```

Nothing in Ubuntu's files sets them, so nginx's defaults hold: **`keepalive_timeout 75s`**, after which an idle connection is closed, and **`keepalive_requests 1000`**, after which nginx closes it with the 1000th answer. A server under load lowers the timeout, as each open connection holds memory and a file descriptor.

### One request at a time

An HTTP/1.1 connection carries one request at a time: the client sends a request, and the next only after the whole answer has arrived. HTTP/1.1 allows **pipelining**, sending the next requests before the answers, but the answers must still come back in order, so a slow one holds up all behind it, and browsers never turned it on. What they do instead is open more connections to the same server, up to six each. This is **head-of-line blocking**: a request waits for the one ahead of it on its connection.

## HTTP/2

HTTP/2, RFC 9113, keeps every method, status code and header field, and changes how they cross the wire:

- **Binary frames** in place of lines of text: each frame has a length, a type, flags and a stream number.
- **Streams**: each request and its answer is a stream, with a number of its own, and the frames of many streams interleave on one connection. A slow answer no longer holds up the others: this is **multiplexing**.
- **Header compression** with HPACK: the header fields a client sends with every request, `user-agent`, `accept` and cookies, are sent once, and named by an index after.

curl speaks HTTP/2, through nghttp2; the version line and the features show which protocols it was built with:

```console runnable
$ curl -V | grep -E "^(curl|Features)"; curl --http3 -s https://lab1/; echo "exit $?"
curl 8.18.0 (aarch64-unknown-linux-gnu) libcurl/8.18.0 OpenSSL/3.5.5 zlib/1.3.1 brotli/1.2.0 zstd/1.5.7 libidn2/2.3.8 libpsl/0.21.2 libssh2/1.11.1 nghttp2/1.68.0 librtmp/2.3 mit-krb5/1.22.1 OpenLDAP/2.6.10
Features: alt-svc AsynchDNS brotli GSS-API HSTS HTTP2 HTTPS-proxy IDN IPv6 Kerberos Largefile libz NTLM PSL SPNEGO SSL threadsafe TLS-SRP UnixSockets zstd
curl: option --http3: the installed libcurl version does not support this
curl: try 'curl --help' or 'curl --manual' for more information
exit 2
```

**`HTTP2`** is in the features, and **`HTTP3`** is not: Ubuntu builds curl without a QUIC library, so **`--http3`** is an option this curl does not have, exit status 2. HTTP/3 below needs another client. The architecture, `aarch64` here, is the lab machine's; it may be `x86_64`. nginx was built with both:

```console runnable
$ nginx -V 2>&1 | tr " " "\n" | grep -E "http_v2|http_v3|ssl_module"
--with-http_ssl_module
--with-http_v2_module
--with-http_v3_module
--with-mail_ssl_module
--with-stream_ssl_module
```

`nginx -V` prints the options nginx was compiled with, on one line; `tr` puts each on a line of its own.

### HTTP/2 in clear text

A server on port 8080 with HTTP/2 turned on, in a file of its own. **`http2 on;`** turns it on for the server's `listen` lines; *nginx* reads the blocks of nginx's configuration in full:

```console runnable
$ sudo tee /etc/nginx/sites-enabled/h2c >/dev/null <<'EOF'
> server {
>     listen 8080;
>     http2 on;
>     root /var/www/html;
> }
> EOF

$ sudo nginx -t && sudo systemctl reload nginx
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

**`nginx -t`** checks the configuration, and the reload applies it only if the check passed. Three ways to ask:

```console runnable
$ curl -s -o /dev/null -w "%{http_version}\n" http://localhost:8080/; curl -s -o /dev/null -w "%{http_version}\n" --http2 http://localhost:8080/; curl -s -o /dev/null -w "%{http_version}\n" --http2-prior-knowledge http://localhost:8080/
1.1
1.1
2

$ curl -s -v --http2 -o /dev/null http://localhost:8080/ 2>&1 | grep -E "^> (GET|Connection|Upgrade|HTTP2-Settings)|^< HTTP"
> GET / HTTP/1.1
> Upgrade: h2c
> HTTP2-Settings: AAMAAABkAAQAAQAAAAIAAAAA
> Connection: Upgrade, HTTP2-Settings
< HTTP/1.1 200 OK
```

- **Plain curl** speaks HTTP/1.1 to an `http` URL.
- **`--http2`** sends an HTTP/1.1 request that asks to switch: **`Upgrade: h2c`**, HTTP/2 in clear text, with the client's HTTP/2 settings in **`HTTP2-Settings`**. A server that agrees answers `101 Switching Protocols`. nginx does not do the upgrade, and answers the request in HTTP/1.1. RFC 9113 deprecates this way.
- **`--http2-prior-knowledge`** starts in HTTP/2 at once, as a client that already knows the server speaks it. nginx does.

What the HTTP/2 request looked like:

```console runnable
$ curl -s -v --http2-prior-knowledge -o /dev/null http://localhost:8080/ 2>&1 | grep -E "^(\*|>|<)"
* Host localhost:8080 was resolved.
* IPv6: ::1
* IPv4: 127.0.0.1
*   Trying [::1]:8080...
* connect to ::1 port 8080 from ::1 port 58360 failed: Connection refused
*   Trying 127.0.0.1:8080...
* Established connection to localhost (127.0.0.1 port 8080) from 127.0.0.1 port 48802
* using HTTP/2
* [HTTP/2] [1] OPENED stream for http://localhost:8080/
* [HTTP/2] [1] [:method: GET]
* [HTTP/2] [1] [:scheme: http]
* [HTTP/2] [1] [:authority: localhost:8080]
* [HTTP/2] [1] [:path: /]
* [HTTP/2] [1] [user-agent: curl/8.18.0]
* [HTTP/2] [1] [accept: */*]
> GET / HTTP/2
> Host: localhost:8080
> User-Agent: curl/8.18.0
> Accept: */*
>
* Request completely sent off
< HTTP/2 200
< server: nginx/1.28.3 (Ubuntu)
< date: Sat, 31 Oct 2026 20:07:11 GMT
< content-type: text/html
< content-length: 10672
< last-modified: Sat, 31 Oct 2026 19:46:53 GMT
< etag: "6ae645ad-29b0"
< accept-ranges: bytes
<
* Connection #0 to host localhost:8080 left intact
```

- **`listen 8080`** is IPv4 alone, so `[::1]:8080` refuses, and curl goes on to `127.0.0.1`.
- **`[1] OPENED stream`**: the request is **stream 1**. A client numbers its streams with odd numbers, 1, 3, 5, and the server would use even ones.
- **`:method`, `:scheme`, `:authority` and `:path`** are **pseudo-header fields**: HTTP/2 has no request line, so its parts are fields of their own, with a colon in front. `:authority` stands for `Host`. The lines after `>` are curl's rendering of them in HTTP/1.1's shape, for people.
- **`HTTP/2 200`** has no reason phrase: HTTP/2 has none.
- **Field names are lowercase**: HTTP/2 requires it, and HTTP/1.1 field names were never case-sensitive.

The connection starts with a fixed **preface**, which is how a server tells an HTTP/2 client from an HTTP/1.1 one, and then a `SETTINGS` frame, here an empty one, nine zero bytes but the type, 4. What nginx sends back, byte by byte, from `127.0.0.1`:

```console runnable
$ printf "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n\000\000\000\004\000\000\000\000\000" | timeout 2 nc 127.0.0.1 8080 | od -A d -t x1
0000000 00 00 12 04 00 00 00 00 00 00 03 00 00 00 80 00
0000016 04 00 01 00 00 00 05 00 ff ff ff 00 00 04 08 00
0000032 00 00 00 00 7f ff 00 00 00 00 00 04 01 00 00 00
0000048 00
0000049
```

`od -t x1` prints each byte in hex. A frame starts with nine bytes: three of length, one of type, one of flags and four of stream number. nginx sent three frames:

| Bytes | Frame | What it says |
| --- | --- | --- |
| `00 00 12` `04` `00` `00 00 00 00` | `SETTINGS`, 18 bytes, stream 0 | three settings of six bytes each follow |
| `00 03` `00 00 00 80` | | `MAX_CONCURRENT_STREAMS` 128: up to 128 requests at once on this connection |
| `00 04` `00 01 00 00` | | `INITIAL_WINDOW_SIZE` 65536: how much a stream may send before the other side lets it send more |
| `00 05` `00 ff ff ff` | | `MAX_FRAME_SIZE` 16777215 |
| `00 00 04` `08` `00` `00 00 00 00` `7f ff 00 00` | `WINDOW_UPDATE`, 4 bytes, stream 0 | the whole connection may receive 2147418112 bytes more |
| `00 00 00` `04` `01` `00 00 00 00` | `SETTINGS` with flag `ACK` | nginx got the client's settings |

Stream 0 is the connection itself. A request would follow as a `HEADERS` frame on stream 1. Nothing here is text: HTTP/2 is not read with `nc`. `timeout 2` stops `nc`, as nginx keeps the connection open for the requests that never come.

### HTTP/2 over TLS

Browsers speak HTTP/2 only over TLS, to `https` URLs: in the clear, too many proxies and middleboxes on the way read HTTP/1.1 and break on anything else. Over TLS, the client and the server agree on the protocol in the TLS handshake, with **ALPN**, Application-Layer Protocol Negotiation: the client offers a list, and the server picks one. TLS needs a certificate; `openssl` makes one that vouches for itself, which *TLS and certificates* explains in full:

```console runnable
$ sudo openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 30 -subj /CN=lab1 -addext subjectAltName=DNS:lab1 -keyout /etc/ssl/private/lab1.key -out /etc/ssl/certs/lab1.crt
-----
```

A key, in `/etc/ssl/private/lab1.key`, and a certificate for the name `lab1`, valid for 30 days, in `/etc/ssl/certs/lab1.crt`. The site, with **`listen 443 ssl`** and the two files:

```console runnable
$ sudo tee /etc/nginx/sites-enabled/lab1 >/dev/null <<'EOF'
> server {
>     listen 443 ssl;
>     http2 on;
>     server_name lab1;
>     ssl_certificate /etc/ssl/certs/lab1.crt;
>     ssl_certificate_key /etc/ssl/private/lab1.key;
>     root /var/www/html;
> }
> EOF

$ sudo nginx -t && sudo systemctl reload nginx
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

Asking for it:

```console runnable
$ curl -s -o /dev/null https://lab1/; echo "exit $?"; curl -s -o /dev/null -w "%{http_version}\n" --cacert /etc/ssl/certs/lab1.crt https://lab1/; curl -s -o /dev/null -w "%{http_version}\n" --http1.1 --cacert /etc/ssl/certs/lab1.crt https://lab1/
exit 60
2
1.1
```

- **Exit status 60**: curl could not verify the certificate. No authority it trusts signed it; it signed itself.
- **`--cacert /etc/ssl/certs/lab1.crt`** trusts the certificate itself, and curl speaks **HTTP/2** to an `https` URL without being asked: it is curl's default when the server agrees.
- **`--http1.1`** offers HTTP/1.1 alone.

The handshake's part in it:

```console runnable
$ curl -s -v -o /dev/null --cacert /etc/ssl/certs/lab1.crt https://lab1/ 2>&1 | grep -E "^\* (ALPN|SSL connection|Server certificate|  subject|  SSL certificate verify|using|\[HTTP/2\])|^[<>] [^ ]"
* ALPN: curl offers h2,http/1.1
* SSL connection using TLSv1.3 / TLS_AES_256_GCM_SHA384 / X25519MLKEM768 / id-ecPublicKey
* ALPN: server accepted h2
* Server certificate:
*   subject: CN=lab1
*   subjectAltName: "lab1" matches cert's "lab1"
* using HTTP/2
* [HTTP/2] [1] OPENED stream for https://lab1/
* [HTTP/2] [1] [:method: GET]
* [HTTP/2] [1] [:scheme: https]
* [HTTP/2] [1] [:authority: lab1]
* [HTTP/2] [1] [:path: /]
* [HTTP/2] [1] [user-agent: curl/8.18.0]
* [HTTP/2] [1] [accept: */*]
> GET / HTTP/2
> Host: lab1
> User-Agent: curl/8.18.0
> Accept: */*
>
< HTTP/2 200
< server: nginx/1.28.3 (Ubuntu)
< date: Sat, 31 Oct 2026 20:07:14 GMT
< content-type: text/html
< content-length: 10672
< last-modified: Sat, 31 Oct 2026 19:46:53 GMT
< etag: "6ae645ad-29b0"
< accept-ranges: bytes
<
```

**`ALPN: curl offers h2,http/1.1`**: the names of the protocols, `h2` for HTTP/2 over TLS, in curl's order of preference; **`server accepted h2`**: nginx picked it. With `--http1.1`, curl offers `http/1.1` alone. HTTP/2 in clear text, as on port 8080, is named `h2c`.

### Many requests, one connection

**`--parallel`** makes curl run its transfers at the same time, where it otherwise runs them one after the other. **`%{local_port}`** is the port each one used on the lab machine's side, which is to say its connection:

```console runnable
$ curl -s --parallel --cacert /etc/ssl/certs/lab1.crt -o /dev/null -o /dev/null -o /dev/null -w "%{num_connects} %{http_version} %{local_port}\n" https://lab1/ https://lab1/index.nginx-debian.html https://lab1/nothing
1 2 51128
0 2 51128
0 2 51128

$ curl -s --parallel --http1.1 --cacert /etc/ssl/certs/lab1.crt -o /dev/null -o /dev/null -o /dev/null -w "%{num_connects} %{http_version} %{local_port}\n" https://lab1/ https://lab1/index.nginx-debian.html https://lab1/nothing
1 1.1 51140
1 1.1 51152
1 1.1 51154
```

- **HTTP/2**: one connection for all three requests at once, as three streams: one transfer opened it, the others count 0, and all three went from the same port. `-w` prints each line when its transfer ends, so the one that opened the connection need not come first.
- **HTTP/1.1**: three requests at once take three connections, each with its own TCP and TLS handshake, as a browser opens them.

The access log has one line per request, whatever the version:

```console runnable
$ sudo tail -n 6 /var/log/nginx/access.log
10.200.1.2 - - [31/Oct/2026:20:07:14 +0000] "GET / HTTP/2.0" 200 10672 "-" "curl/8.18.0"
10.200.1.2 - - [31/Oct/2026:20:07:14 +0000] "GET /index.nginx-debian.html HTTP/2.0" 200 615 "-" "curl/8.18.0"
10.200.1.2 - - [31/Oct/2026:20:07:14 +0000] "GET /nothing HTTP/2.0" 404 162 "-" "curl/8.18.0"
10.200.1.2 - - [31/Oct/2026:20:07:14 +0000] "GET / HTTP/1.1" 200 10672 "-" "curl/8.18.0"
10.200.1.2 - - [31/Oct/2026:20:07:14 +0000] "GET /index.nginx-debian.html HTTP/1.1" 200 615 "-" "curl/8.18.0"
10.200.1.2 - - [31/Oct/2026:20:07:14 +0000] "GET /nothing HTTP/1.1" 404 162 "-" "curl/8.18.0"
```

nginx writes the version as `HTTP/2.0`, and each line when its answer is done, so requests sent at once are logged in the order they finished.

The streams, with `-v`:

```console runnable
$ curl -s -v --parallel --cacert /etc/ssl/certs/lab1.crt -o /dev/null -o /dev/null https://lab1/ https://lab1/index.nginx-debian.html 2>&1 | grep -E "^\* (Established|Reusing|Found|multiplex|Connection #|\[HTTP/2\] \[[0-9]+\] OPENED)|^< HTTP"
* Connection #0 is not open enough, cannot reuse
* Found pending candidate for reuse and CURLOPT_PIPEWAIT is set
* Established connection to lab1 (10.200.1.2 port 443) from 10.200.1.2 port 51168
* [HTTP/2] [1] OPENED stream for https://lab1/
< HTTP/2 200
* Connection #0 to host lab1:443 left intact
* Reusing existing https: connection with host lab1
* [HTTP/2] [3] OPENED stream for https://lab1/index.nginx-debian.html
< HTTP/2 200
* Connection #0 to host lab1:443 left intact
```

The second transfer finds the first's connection still in its handshake, **"not open enough"**, and waits for it, **`PIPEWAIT`**, in place of opening one of its own. Once the connection speaks HTTP/2, the second request is **stream 3** on it.

HTTP/2 multiplexes requests, but it still runs on one TCP connection, and TCP delivers bytes in order: when a packet is lost, every stream on the connection waits for its retransmission, which *TCP in depth and traffic control* measured. The head-of-line blocking moved down a layer.

## HTTP/3 and QUIC

HTTP/3, RFC 9114, runs on **QUIC**, RFC 9000, which runs on **UDP**. QUIC does in user space what TCP and TLS did between them: connections, retransmission, flow control, and encryption, with TLS 1.3's handshake built in, so a new connection takes one round trip, where TCP and TLS take two. Its streams are its own, so a packet lost on one stream holds up that stream alone. A QUIC connection has an ID of its own, apart from the addresses, so a phone that moves from Wi-Fi to its mobile network keeps the connection.

nginx serves it with a second `listen` on the same port, for UDP:

```console runnable
$ sudo tee /etc/nginx/sites-enabled/lab1 >/dev/null <<'EOF'
> server {
>     listen 443 ssl;
>     listen 443 quic reuseport;
>     http2 on;
>     http3 on;
>     server_name lab1;
>     ssl_certificate /etc/ssl/certs/lab1.crt;
>     ssl_certificate_key /etc/ssl/private/lab1.key;
>     root /var/www/html;
>     add_header Alt-Svc 'h3=":443"; ma=86400';
> }
> EOF

$ sudo nginx -t && sudo systemctl reload nginx
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

- **`listen 443 quic`** listens on UDP port 443, beside `listen 443 ssl` on TCP. **`reuseport`** gives each worker process a socket of its own, so the kernel sends each QUIC connection's packets to the same worker every time; nginx's QUIC documentation asks for it.
- **`http3 on;`** is the default with `quic`, written out here.
- **`add_header Alt-Svc 'h3=":443"; ma=86400'`** adds a header field to each answer: an **alternative service**, HTTP/3 on port 443 of this host, for a client to use from now on, for up to 86400 seconds, `ma`, max age.

A browser does not know a site speaks HTTP/3 until it is told: its first request goes over TCP, and `Alt-Svc` in the answer says to try QUIC next time.

```console runnable
$ sudo ss -Htuln "sport = :443"
udp UNCONN 0      0      0.0.0.0:443 0.0.0.0:*
udp UNCONN 0      0      0.0.0.0:443 0.0.0.0:*
udp UNCONN 0      0      0.0.0.0:443 0.0.0.0:*
udp UNCONN 0      0      0.0.0.0:443 0.0.0.0:*
tcp LISTEN 0      511    0.0.0.0:443 0.0.0.0:*

$ nproc; grep -n worker_processes /etc/nginx/nginx.conf
4
2:worker_processes auto;

$ curl -s -I --cacert /etc/ssl/certs/lab1.crt https://lab1/ | grep -i -E "^(HTTP|alt-svc)"
HTTP/2 200
alt-svc: h3=":443"; ma=86400
```

One TCP socket listening, and a UDP socket for each worker: `worker_processes auto` starts one per CPU, and this lab machine has 4; yours may have more or fewer, and as many UDP sockets. UDP has no listening, so `ss` shows them as **`UNCONN`**. The answer over HTTP/2 carries **`alt-svc`**.

### Connecting with QUIC

Ubuntu's curl has no HTTP/3, but OpenSSL 3.5 has a QUIC client in **`openssl s_client -quic`**. It makes the QUIC connection, with its TLS handshake, and asks for HTTP/3 with **`-alpn h3`**; it sends no request, as that takes HTTP/3's own frames, but the connection is the part QUIC changes. With `tcpdump` on `lo`, as the lab machine's packets to its own address go through it:

```console runnable
$ (sudo tcpdump -i lo -nn -c 8 "udp port 443" 2>/dev/null & sleep 1; openssl s_client -quic -alpn h3 -connect lab1:443 -servername lab1 -CAfile /etc/ssl/certs/lab1.crt </dev/null >/dev/null 2>&1; wait)
20:07:16.760953 IP 10.200.1.2.32786 > 10.200.1.2.443: UDP, length 1200
20:07:16.760995 IP 10.200.1.2.32786 > 10.200.1.2.443: UDP, length 1200
20:07:16.761711 IP 10.200.1.2.443 > 10.200.1.2.32786: UDP, length 51
20:07:16.762525 IP 10.200.1.2.443 > 10.200.1.2.32786: UDP, length 1200
20:07:16.762562 IP 10.200.1.2.443 > 10.200.1.2.32786: UDP, length 1200
20:07:16.763400 IP 10.200.1.2.32786 > 10.200.1.2.443: UDP, length 1200
20:07:16.763530 IP 10.200.1.2.32786 > 10.200.1.2.443: UDP, length 52
20:07:16.763680 IP 10.200.1.2.443 > 10.200.1.2.32786: UDP, length 620
```

No SYN, no ACK: UDP datagrams, both ways, and `tcpdump` reads no more into them, as everything past QUIC's first bytes is encrypted. The client's first datagrams are exactly 1,200 bytes: RFC 9000 makes a client pad its first packets to at least that, as a server may send back no more than three times what it got before it knows the client's address is real, and its certificate needs the room. The ClientHello did not fit in one, so it took two. The handshake is done in the time TCP would take for its own.

What `s_client` agreed on:

```console runnable
$ openssl s_client -quic -alpn h3 -connect lab1:443 -servername lab1 -CAfile /etc/ssl/certs/lab1.crt </dev/null 2>/dev/null | grep -E "^(ALPN|Protocol|New,)|Verify return code"
New, TLSv1.3, Cipher is TLS_AES_256_GCM_SHA384
Protocol: QUICv1
ALPN protocol: h3
    Verify return code: 0 (ok)

$ openssl s_client -alpn h2 -connect lab1:443 -servername lab1 -CAfile /etc/ssl/certs/lab1.crt </dev/null 2>/dev/null | grep -E "^(ALPN|Protocol|New,)|Verify return code"
New, TLSv1.3, Cipher is TLS_AES_256_GCM_SHA384
Protocol: TLSv1.3
ALPN protocol: h2
Verify return code: 0 (ok)
```

- **`-connect lab1:443`** is where to connect, **`-servername lab1`** the name to ask for in the handshake, and **`-CAfile`** the certificate to trust; `</dev/null` ends the session once it is up.
- **With `-quic`**: **`Protocol: QUICv1`**, TLS 1.3's handshake inside QUIC, and **`ALPN protocol: h3`**, HTTP/3.
- **Without it**: the same TLS 1.3 handshake over TCP, `Protocol: TLSv1.3`, and `h2`.

curl remembers `Alt-Svc` in a file, given **`--alt-svc`**, and a curl built with HTTP/3 would use what it holds for its next request:

```console runnable
$ curl -s -o /dev/null --alt-svc altsvc.txt --cacert /etc/ssl/certs/lab1.crt https://lab1/; cat altsvc.txt
# Your alt-svc cache. https://curl.se/docs/alt-svc.html
# This file was generated by libcurl! Edit at your own risk.
h2 lab1 443 h3 lab1 443 "20261101 20:07:17" 0 0
```

From `h2` on `lab1:443`, the service to use is `h3` on `lab1:443`, until a day from now.

The three versions side by side:

| | HTTP/1.1 | HTTP/2 | HTTP/3 |
| --- | --- | --- | --- |
| Transport | TCP | TCP | QUIC, on UDP |
| Encryption | optional, TLS | TLS in browsers, by ALPN `h2` | always, TLS 1.3 inside QUIC |
| Format | text lines | binary frames | binary frames |
| Requests at once on a connection | one | many, as streams | many, as QUIC streams |
| A lost packet holds up | the connection | every stream on it | its own stream |
| nginx | `listen 80` | `http2 on` | `listen 443 quic`, `http3 on` |
| A client learns of it | always there | ALPN, in the TLS handshake | `Alt-Svc`, or a DNS `HTTPS` record |

The lab machine as it was:

```console runnable
$ sudo rm /etc/nginx/sites-enabled/lab1 /etc/nginx/sites-enabled/h2c; sudo systemctl stop nginx; rm -f altsvc.txt
```

```mistakes
- **Testing HTTP/3 with Ubuntu's curl.** It is built without a QUIC library: `curl -V` has no `HTTP3`, and `--http3` is an unknown option. `openssl s_client -quic -alpn h3` makes the connection.
- **Opening TCP port 443 in a firewall for HTTP/3.** QUIC runs on UDP; a firewall that drops UDP 443 leaves clients on HTTP/2, which they fall back to without a word.
- **Adding `listen 443 quic` without `Alt-Svc`.** No browser tries QUIC on its own; the first answer over TCP must tell it.
- **Expecting `curl --http2` to give HTTP/2 to an `http` URL.** It asks to upgrade, and nginx does not; `--http2-prior-knowledge` speaks it at once. Browsers speak HTTP/2 only over TLS.
- **Reading `nc`'s output on an HTTP/2 port.** HTTP/2 is binary frames; `curl -v` shows them as fields, and `od` as bytes.
- **Checking a site right after `systemctl reload nginx`.** The reload is a signal: nginx opens new listening sockets and starts new workers after `systemctl` has returned, so a request in the same instant may find the port closed.
```

```quiz
id: ver-keepalive
question: "`curl -o /dev/null -o /dev/null -w \"%{num_connects}\\n\" URL1 URL2`, to the same nginx, prints `1` and `0`. What does the `0` say?"
options:
  - text: "The second request reused the connection the first left open"
    correct: true
  - "The second request failed to connect"
  - "The second answer came from curl's cache"
  - "The server refused the second connection"
explain: "HTTP/1.1 keeps connections open unless one side sends `Connection: close`. With `-0`, HTTP/1.0, each request opens its own, and both print `1`."
```

```quiz
id: ver-alpn
question: "How do a client and a server agree on HTTP/2 for an `https` URL?"
options:
  - text: "With ALPN in the TLS handshake: the client offers `h2` and `http/1.1`, and the server picks one"
    correct: true
  - "With an `Upgrade: h2c` header field in the first request"
  - "With an `Alt-Svc` header field in the first answer"
  - "By a port of their own, 8443"
explain: "ALPN costs no extra round trip, as it rides on the handshake TLS does anyway. `Upgrade: h2c` is the deprecated way for clear text, and `Alt-Svc` announces HTTP/3."
```

```quiz
id: ver-pseudo
question: "In `curl -v` for an HTTP/2 request, what are `:method`, `:path` and `:authority`?"
options:
  - text: "Pseudo-header fields: the request line's parts and `Host`, as fields of their own"
    correct: true
  - "Header fields curl adds for its own use"
  - "HTTP/2's names for cookies"
  - "Fields nginx sends back"
explain: "HTTP/2 has no request line or status line: the method, the scheme, the target and the host go as fields named with a colon, and the status as `:status`."
```

```quiz
id: ver-multiplex
question: "Three requests at once go to an HTTP/2 server with `curl --parallel`, and each prints the same `%{local_port}`. Why?"
options:
  - text: "They went as three streams on one connection"
    correct: true
  - "curl sent them one after the other"
  - "The server answered from a cache"
  - "The port is the server's, which never changes"
explain: "HTTP/2 multiplexes streams on one connection. With `--http1.1`, three requests at once take three connections, from three ports."
```

```quiz
id: ver-quic
question: "nginx has `listen 443 ssl;`, `listen 443 quic reuseport;` and `add_header Alt-Svc 'h3=\":443\"; ma=86400';`. A browser's first request to the site uses which?"
options:
  - text: "TCP, with HTTP/2 or HTTP/1.1; `Alt-Svc` in the answer tells it HTTP/3 is on UDP 443, for its next requests"
    correct: true
  - "QUIC at once, as port 443 is HTTP/3's"
  - "Both at once, and the faster wins"
  - "QUIC, after a `101 Switching Protocols`"
explain: "A client cannot know a server speaks QUIC before it is told; `Alt-Svc`, or a DNS `HTTPS` record, tells it. Browsers then try QUIC, and stay on TCP if UDP is blocked."
```

```quiz
id: ver-hol
question: "One packet of an HTTP/2 connection is lost. What waits for its retransmission?"
options:
  - text: "Every stream on the connection, as TCP delivers bytes in order"
    correct: true
  - "Only the stream the packet belonged to"
  - "Nothing: HTTP/2 resends the frame on another stream"
  - "Only the next request"
explain: "HTTP/2's streams share TCP's one ordered byte stream. QUIC's streams are its own, so in HTTP/3 a lost packet holds up only its stream."
```

```task
id: ver-h2
title: HTTP/2 over TLS
goal: |
  In the lab machine, nginx serves its default site on port 80, and a key and a certificate for `lab1` are in `/etc/ssl/private/lab1.key` and `/etc/ssl/certs/lab1.crt`. Make nginx serve `/var/www/html` at `https://lab1/` too, with HTTP/2, so that `curl --cacert /etc/ssl/certs/lab1.crt https://lab1/` speaks HTTP/2 to it.
setup: |
  lab stop
  lab run 'openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 30 -subj /CN=lab1 -addext subjectAltName=DNS:lab1 -keyout /etc/ssl/private/lab1.key -out /etc/ssl/certs/lab1.crt 2>/dev/null; systemctl start nginx'
hints:
  - 'A site is a file in `/etc/nginx/sites-enabled` with a `server { }` block.'
  - '`listen 443 ssl;`, `http2 on;`, `ssl_certificate` and `ssl_certificate_key`, and `root /var/www/html;`.'
  - '`sudo nginx -t && sudo systemctl reload nginx` applies it. `curl -w "%{http_version}\n"` prints the version.'
checks:
  - name: https://lab1/ speaks HTTP/2
    run: |
      lab run 'for i in $(seq 30); do v=$(curl -s -o /dev/null -w "%{http_version}" --cacert /etc/ssl/certs/lab1.crt https://lab1/); [ "$v" = 2 ] && break; sleep 0.2; done; echo "HTTP/$v"'
    expect: HTTP/2
  - name: it serves /var/www/html
    run: |
      lab run 'curl -s --cacert /etc/ssl/certs/lab1.crt https://lab1/ | cmp - /var/www/html/index.html >/dev/null 2>&1 && echo the default page || echo something else'
    expect: the default page
solution: |
  lab run 'printf "%s\n" "server {" "    listen 443 ssl;" "    http2 on;" "    server_name lab1;" "    ssl_certificate /etc/ssl/certs/lab1.crt;" "    ssl_certificate_key /etc/ssl/private/lab1.key;" "    root /var/www/html;" "}" > /etc/nginx/sites-enabled/lab1; nginx -t && systemctl reload nginx'
```

```task
id: ver-h3
title: HTTP/3
goal: |
  In the lab machine, nginx serves `https://lab1/` with HTTP/2, from `/etc/nginx/sites-enabled/lab1`. Add HTTP/3: nginx must accept QUIC connections on UDP port 443 that ask for `h3`, and tell clients so in an `Alt-Svc` header field with every answer.
setup: |
  lab stop
  lab run 'openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 30 -subj /CN=lab1 -addext subjectAltName=DNS:lab1 -keyout /etc/ssl/private/lab1.key -out /etc/ssl/certs/lab1.crt 2>/dev/null'
  lab run 'printf "%s\n" "server {" "    listen 443 ssl;" "    http2 on;" "    server_name lab1;" "    ssl_certificate /etc/ssl/certs/lab1.crt;" "    ssl_certificate_key /etc/ssl/private/lab1.key;" "    root /var/www/html;" "}" > /etc/nginx/sites-enabled/lab1; systemctl start nginx'
hints:
  - 'A second `listen` line on the same port, with `quic` in place of `ssl`, listens on UDP; `reuseport` gives each worker its own socket.'
  - '`add_header Alt-Svc ''h3=":443"; ma=86400'';` announces it.'
  - '`openssl s_client -quic -alpn h3 -connect lab1:443 -CAfile /etc/ssl/certs/lab1.crt </dev/null` connects, and prints `ALPN protocol: h3`.'
checks:
  - name: a QUIC connection to lab1:443 gets h3
    run: |
      lab run 'for i in $(seq 30); do a=$(openssl s_client -quic -alpn h3 -connect lab1:443 -servername lab1 -CAfile /etc/ssl/certs/lab1.crt </dev/null 2>/dev/null | grep "^ALPN protocol"); [ -n "$a" ] && break; sleep 0.2; done; echo "${a:-no QUIC connection}"'
    expect: "ALPN protocol: h3"
  - name: the answers carry Alt-Svc for h3 on 443
    run: |
      lab run 'curl -s -I --cacert /etc/ssl/certs/lab1.crt https://lab1/ | grep -i "^alt-svc:" | grep -o "h3=\":443\"" || echo no alt-svc for h3'
    expect: h3=":443"
  - name: HTTP/2 still works
    run: |
      lab run 'curl -s -o /dev/null -w "HTTP/%{http_version}" --cacert /etc/ssl/certs/lab1.crt https://lab1/'
    expect: HTTP/2
solution: |
  lab run 'sed -i "s/^    http2 on;/    listen 443 quic reuseport;\n    http2 on;\n    add_header Alt-Svc '"'"'h3=\":443\"; ma=86400'"'"';/" /etc/nginx/sites-enabled/lab1; nginx -t && systemctl reload nginx'
```

```task
id: ver-requests
title: Three requests a connection
goal: |
  In the lab machine, nginx serves its default site on port 80, and keeps an HTTP/1.1 connection open for up to 1000 requests. Make it close each connection after its third answer, for every site it serves, in a file of its own in `/etc/nginx/conf.d`.
setup: |
  lab stop
  lab run 'systemctl start nginx'
hints:
  - 'The directive is `keepalive_requests`; files in `/etc/nginx/conf.d` are read inside the `http { }` block.'
  - '`sudo nginx -t && sudo systemctl reload nginx` applies it.'
  - '`curl -s -o /dev/null -o /dev/null -o /dev/null -o /dev/null -w "%{num_connects}\n" http://localhost/1 http://localhost/2 http://localhost/3 http://localhost/4` counts the new connections.'
checks:
  - name: six requests take two connections, three each
    run: |
      lab run 'for i in $(seq 30); do n=$(curl -s -o /dev/null -o /dev/null -o /dev/null -o /dev/null -o /dev/null -o /dev/null -w "%{num_connects}" http://localhost/1 http://localhost/2 http://localhost/3 http://localhost/4 http://localhost/5 http://localhost/6); [ "$n" = 100100 ] && break; sleep 0.2; done; echo "$n" | sed "s/./& /g; s/ $//"'
    expect: 1 0 0 1 0 0
  - name: the setting is in conf.d
    run: |
      lab run 'grep -l -E "^\s*keepalive_requests\s+3;" /etc/nginx/conf.d/*.conf >/dev/null 2>&1 && echo in conf.d || echo not in conf.d'
    expect: in conf.d
solution: |
  lab run 'echo "keepalive_requests 3;" > /etc/nginx/conf.d/keepalive.conf; nginx -t && systemctl reload nginx'
```
