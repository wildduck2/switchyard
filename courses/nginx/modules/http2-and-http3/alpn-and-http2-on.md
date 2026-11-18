---
id: alpn-and-http2-on
title: "ALPN and http2 on"
summary: "HTTP/2 keeps HTTP's meaning and changes how it travels: one connection, binary frames, many streams at once, compressed headers. Over TLS the client and nginx agree on it inside the handshake with ALPN, in nginx's order of preference. Turn it on per server with the http2 directive of 1.25.1, see why the deprecated listen parameter reached every server on the port, check the result with curl, openssl s_client -alpn and three variables, and serve cleartext h2c beside HTTP/1.1 on one port."
minutes: 40
objectives:
  - "Say what HTTP/2 changes on the wire and what it keeps from HTTP/1.1"
  - "Explain how ALPN chooses the protocol inside the TLS handshake, why nginx's own order wins, and what happens when nothing matches"
  - "Turn HTTP/2 on per server with `http2 on` (1.25.1), and see why the deprecated `listen ... http2` reaches every server on the port"
  - "Check the protocol with `curl -v`, `--http1.1`, `-w '%{http_version}'` and `openssl s_client -alpn`, and with `$http2`, `$server_protocol` and `$ssl_alpn_protocol`"
  - "Accept cleartext HTTP/2 (h2c) by prior knowledge beside HTTP/1.1 on one port, and know that nginx ignores `Upgrade: h2c`"
sources:
  - title: "nginx: ngx_http_v2_module"
    url: https://nginx.org/en/docs/http/ngx_http_v2_module.html
  - title: "nginx: http2"
    url: https://nginx.org/en/docs/http/ngx_http_v2_module.html#http2
  - title: "nginx: listen (the http2 and ssl parameters)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#listen
  - title: "nginx: $server_protocol"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#var_server_protocol
  - title: "nginx: $ssl_alpn_protocol"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html#var_ssl_alpn_protocol
  - title: "nginx: CHANGES (the http2 directive and server push's removal in 1.25.1)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: src/http/modules/ngx_http_ssl_module.c (ngx_http_ssl_alpn_select)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_ssl_module.c
  - title: "nginx source: src/http/ngx_http_request.c (the HTTP/2 preface on a plain port)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.c
  - title: "nginx source: src/http/ngx_http_core_module.c (the listen ... http2 warning)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c
  - title: "RFC 9113: HTTP/2"
    url: https://www.rfc-editor.org/rfc/rfc9113.html
  - title: "RFC 7301: TLS Application-Layer Protocol Negotiation Extension"
    url: https://www.rfc-editor.org/rfc/rfc7301.html
  - title: "curl man page (--http2, --http1.1, --http2-prior-knowledge, -w http_version)"
    url: https://curl.se/docs/manpage.html
  - title: "openssl-s_client(1), OpenSSL 3.5"
    url: https://docs.openssl.org/3.5/man1/openssl-s_client/
  - title: "Apache httpd: mod_http2 (Protocols)"
    url: https://httpd.apache.org/docs/2.4/mod/mod_http2.html
resources:
  - title: "RFC 7541: HPACK"
    url: https://www.rfc-editor.org/rfc/rfc7541.html
    kind: spec
    note: "The header compression HTTP/2 uses; the next lesson measures what it saves."
---

## What HTTP/2 changes

An HTTP/1.1 connection carries one exchange at a time: the client sends a request and waits for the whole response before the next one on that connection. To fetch a page's thirty files at once, a browser opens up to six connections to each host, and each response that is slow holds up the requests queued behind it on its connection. The headers travel as text, the same cookies and user agent again in every request.

HTTP/2 keeps everything HTTP means, the methods, the status codes, the header fields and the URLs, and changes how it travels. [RFC 9113](https://www.rfc-editor.org/rfc/rfc9113.html), which replaced the first HTTP/2 RFC, 7540, in 2022:

- **One connection per origin.** All of a page's requests share one TCP connection.
- **Binary frames.** Everything is sent in frames, each with a type (HEADERS, DATA, SETTINGS and so on), flags and a stream number.
- **Streams.** Each request and its response are one stream. A client opens streams with odd numbers, as many as the server allows at once, and frames of different streams are interleaved, so a slow response no longer blocks the others on the connection. That is multiplexing.
- **Compressed headers.** HPACK ([RFC 7541](https://www.rfc-editor.org/rfc/rfc7541.html)) sends a header that was already sent as a small index.
- **Flow control** per stream and per connection, so one big download cannot take all of a receiver's buffers.
- **Pseudo-headers.** The request line becomes `:method`, `:scheme`, `:authority` and `:path`, the status line becomes `:status`, every header name is lower case, and connection-level headers such as `Connection` do not exist.

There are two ways to start it. **h2** is HTTP/2 over TLS, agreed inside the TLS handshake; it is the only kind browsers speak. **h2c** is HTTP/2 over plain TCP, which a client starts by simply sending HTTP/2; it is used between proxies and back ends, gRPC among them ([[grpc-and-http2-backends]]). HTTP/2 also had server push, which nginx removed in 1.25.1; the last lesson of this module tells why and what replaced it.

nginx's HTTP/2 is [ngx_http_v2_module](https://nginx.org/en/docs/http/ngx_http_v2_module.html) (1.9.5). The page says it "is not built by default, it should be enabled with the `--with-http_v2_module` configuration parameter": nginx.org's packages are built with it, and with the HTTP/3 module that the third lesson uses:

```console runnable
$ nginx -V 2>&1 | grep -o -E -e 'built with OpenSSL [0-9.]+' -e '--with-http_v[23]_module'
built with OpenSSL 3.5.5
--with-http_v2_module
--with-http_v3_module
```
<!-- capture: the OpenSSL version nginx was built with (3.5.x on Ubuntu 26.04), and both module flags -->

- **`nginx -V`** prints the version, the compiler, the TLS library and the `configure` arguments, on standard error, hence `2>&1` ([[installing-and-running]]).
- **`grep -o -E -e ... -e ...`** prints only the parts that match either pattern; `-e` is needed because the second pattern starts with `--`.
- **`built with OpenSSL 3.5.5`**: the package uses Ubuntu 26.04's OpenSSL. The module page notes that HTTP/2 over TLS "requires the Application-Layer Protocol Negotiation (ALPN) TLS extension support, which is available since OpenSSL version 1.0.2", so any OpenSSL of the last ten years does.

## ALPN: agreeing inside the handshake

A client cannot send an HTTP/2 frame to a TLS port and hope: the server might speak only HTTP/1.1. [RFC 7301](https://www.rfc-editor.org/rfc/rfc7301.html) solves it in the TLS handshake itself. The client's first message, the ClientHello, carries a list of protocol names in its order of preference, such as `h2` and `http/1.1`; the server picks one and names it in its reply. No round trip is added, and both sides know the protocol before the first byte of HTTP.

How nginx picks is in its source, [ngx_http_ssl_alpn_select](https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_ssl_module.c):

- **Its own list** for a server with HTTP/2 is `h2`, `http/1.1`, `http/1.0`, `http/0.9`; without HTTP/2 it is the same list without `h2`.
- **The server's order wins.** nginx hands its list first to OpenSSL's `SSL_select_next_proto`, which takes the first protocol of nginx's list that the client also offered. A client that prefers `http/1.1` and also offers `h2` gets `h2`.
- **Nothing in common** fails the handshake with the TLS alert `no_application_protocol`, as RFC 7301 section 3.2 requires: "the server SHALL respond with a fatal 'no_application_protocol' alert".
- **No ALPN at all** from the client, as from an old client or a script, means HTTP/1.x, and no alert.

The ClientHello also carries the name of the site, SNI, and nginx reads it before it chooses a protocol: it picks the server by name first ([[servers-and-locations]]), then answers ALPN with that server's setting. That is what lets HTTP/2 be switched on for one server and not another on the same port.

## Two HTTPS servers, one with HTTP/2

A certificate from the lab's CA, for two names:

```console runnable
$ nlab cert www.example.test api.example.test
/home/learner/lab/certs/www.example.test.crt and www.example.test.key for www.example.test api.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```

One certificate covers both names, and its files are named after the first. Two servers on port 443 share it; only the first has HTTP/2:

```sh runnable
sudo tee /etc/nginx/conf.d/h2.conf > /dev/null <<'EOF'
log_format h2 '$server_name $server_protocol alpn=$ssl_alpn_protocol http2=$http2 "$request" $status';

server {
    listen 443 ssl;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
    http2 on;
    access_log /var/log/nginx/h2.log h2;
    default_type text/plain;
    return 200 "www: $server_protocol alpn=$ssl_alpn_protocol http2=$http2\n";
}

server {
    listen 443 ssl;
    server_name api.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
    access_log /var/log/nginx/h2.log h2;
    default_type text/plain;
    return 200 "api: $server_protocol alpn=$ssl_alpn_protocol http2=$http2\n";
}
EOF
```

- **`listen 443 ssl;`**: connections to port 443 speak TLS. The two servers share the port, and the first one in the file is its default server.
- **`ssl_certificate`** and **`ssl_certificate_key`**: the certificate nginx presents and its private key. The master reads them as root when it starts or reloads, so the key's mode, 600 and the learner's, is fine. These are the minimum lines for HTTPS; protocols, ciphers, session resumption and the rest are [[tls-in-nginx]]'s.
- **`log_format h2 ...`** at the top of the file is in the `http` context, where `conf.d` files are included, and both servers log to `/var/log/nginx/h2.log` with it.
- **`return 200 "..."`** answers every request of the server with the values of three variables, so each response says how it travelled.

[`http2`](https://nginx.org/en/docs/http/ngx_http_v2_module.html#http2) "Enables the HTTP/2 protocol":

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `http2 on \| off;` | `http2 off;` | `http`, `server` | 1.25.1 |

The three variables:

- **`$http2`** (ngx_http_v2_module): "negotiated protocol identifier: `h2` for HTTP/2 over TLS, `h2c` for HTTP/2 over cleartext TCP, or an empty string otherwise".
- **`$server_protocol`** ([core](https://nginx.org/en/docs/http/ngx_http_core_module.html#var_server_protocol)): "request protocol, usually `HTTP/1.0`, `HTTP/1.1`, `HTTP/2.0`, or `HTTP/3.0`".
- **`$ssl_alpn_protocol`** ([ssl module](https://nginx.org/en/docs/http/ngx_http_ssl_module.html#var_ssl_alpn_protocol), 1.21.4): "returns the protocol selected by ALPN during the SSL handshake, or an empty string otherwise".

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q '^www:' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://www.example.test/ https://api.example.test/
www: HTTP/2.0 alpn=h2 http2=h2
api: HTTP/1.1 alpn=http/1.1 http2=
```

- **The loop** waits, a quarter second at a time and ten seconds at most, until the new workers answer, since a reload returns before they take over.
- **One curl, two URLs**: curl fetches them in turn, here over two connections because the hosts differ. Without options it offers `h2` and `http/1.1` on HTTPS: curl has asked for HTTP/2 by default on HTTPS since 7.62.0, when it is built with nghttp2, as Ubuntu's is.
- **`www: HTTP/2.0 alpn=h2 http2=h2`**: nginx chose `h2`, and the request arrived as HTTP/2.
- **`api: HTTP/1.1 alpn=http/1.1 http2=`**: the same port, the same certificate, the same client offer, but this server has no `http2 on`, so nginx's list for it had no `h2` and it chose `http/1.1`.

The access log says the same, a line per request:

```console runnable
$ cat /var/log/nginx/h2.log
www.example.test HTTP/2.0 alpn=h2 http2=h2 "GET / HTTP/2.0" 200
www.example.test HTTP/2.0 alpn=h2 http2=h2 "GET / HTTP/2.0" 200
api.example.test HTTP/1.1 alpn=http/1.1 http2= "GET / HTTP/1.1" 200
```
<!-- capture: the waiting loop's request and the two of the second curl; the order and count follow the loop -->

`$request` shows an HTTP/2 request as `GET / HTTP/2.0`: nginx builds a request line from the pseudo-headers, so logs and `if` conditions written for HTTP/1.1 keep working.

## Watching the choice

`curl -v` shows both halves of ALPN:

```console runnable
$ curl -sS -m 10 -v -o /dev/null https://www.example.test/ 2>&1 | grep -E 'ALPN|using HTTP|^> GET|^< HTTP'
* ALPN: curl offers h2,http/1.1
* ALPN: server accepted h2
* using HTTP/2
> GET / HTTP/2
< HTTP/2 200
```
<!-- capture: the five lines in curl 8.18's wording -->

- **`-v`** writes curl's own notes (`*`), the request it sends (`>`) and the response headers (`<`) to standard error; `2>&1` sends them into `grep`, and `-o /dev/null` drops the body.
- **`ALPN: curl offers h2,http/1.1`**: the list in the ClientHello, in curl's order.
- **`ALPN: server accepted h2`**: nginx's choice.
- **`using HTTP/2`**, **`> GET / HTTP/2`** and **`< HTTP/2 200`**: curl shows the HEADERS frames as if they were HTTP/1.1 lines; on the wire they are pseudo-headers in binary frames, and an HTTP/2 response has no reason phrase, only `:status 200`.

Three curl options decide what it offers, and `-w` prints what it got:

```console runnable
$ for v in --http1.1 --http2; do curl -sS -m 10 $v -o /dev/null -w "$v %{http_version}\n" https://www.example.test/; done
--http1.1 1.1
--http2 2
```

- **`--http1.1`**: offer only `http/1.1`.
- **`--http2`**: offer `h2` and `http/1.1`, the default on HTTPS anyway. On `http://` it means something else, an upgrade, shown below.
- **`-w '%{http_version}'`**: write, after the transfer, the HTTP version used: `1.1`, `2` or `3`. It makes a short check, which this lesson's tasks use.

## ALPN by hand: openssl s_client

`openssl s_client` makes a TLS connection and prints what was agreed, and `-alpn` sets its offer:

```console runnable
$ for a in h2,http/1.1 http/1.1,h2 http/1.1; do printf '%-12s ' "$a"; openssl s_client -connect www.example.test:443 -alpn "$a" < /dev/null 2>/dev/null | grep -E '^(ALPN protocol|No ALPN)'; done
h2,http/1.1  ALPN protocol: h2
http/1.1,h2  ALPN protocol: h2
http/1.1     ALPN protocol: http/1.1

$ openssl s_client -connect www.example.test:443 < /dev/null 2>/dev/null | grep -E '^(ALPN protocol|No ALPN)'
No ALPN negotiated

$ openssl s_client -connect api.example.test:443 -alpn h2,http/1.1 < /dev/null 2>/dev/null | grep -E '^(ALPN protocol|No ALPN)'
ALPN protocol: http/1.1

$ openssl s_client -connect www.example.test:443 -alpn h3 < /dev/null 2>&1 | grep -o -m 1 'no application protocol'
no application protocol
```
<!-- capture: the four results; the last is OpenSSL's "tlsv1 alert no application protocol" error, matched in part -->

- **`-connect host:port`**: where to connect; the host name also goes into the ClientHello as SNI, so nginx picks the server by it.
- **`-alpn list`**: the protocols to offer, comma-separated, "the most desirable protocols first". Without it, s_client sends no ALPN.
- **`< /dev/null`**: s_client sends what it reads on standard input; an empty input ends the connection right after the handshake. **`2>/dev/null`** drops the certificate checks it writes to standard error.
- **`ALPN protocol: h2`** for `http/1.1,h2`: the client put `http/1.1` first and still got `h2`. nginx's order won.
- **`No ALPN negotiated`**: no offer, no choice; such a client gets HTTP/1.1.
- **`api` with `h2,http/1.1`**: `http/1.1`, the server's setting, chosen by its SNI name.
- **`-alpn h3`** over TCP: nginx speaks `h3` only over QUIC, so there was nothing in common and nginx refused the handshake with the alert; the client reports "tlsv1 alert no application protocol". nginx logs such failed handshakes at `info`, below the stock `notice`, so its error log stays quiet.

## The old listen parameter

Until 1.25.1, HTTP/2 was a parameter of `listen`, and many configurations on the internet still read `listen 443 ssl http2;`. The [CHANGES](https://nginx.org/en/CHANGES) entry for 1.25.1: "Feature: the "http2" directive, which enables HTTP/2 on a per-server basis; the "http2" parameter of the "listen" directive is now deprecated." The [listen](https://nginx.org/en/docs/http/ngx_http_core_module.html#listen) page still describes it: "The `http2` parameter (1.9.5) configures the port to accept HTTP/2 connections ... The parameter is deprecated, the http2 directive should be used instead."

The difference is more than a name. A `listen` parameter belongs to the address and port, which every server on it shares. Move HTTP/2 from `www`'s `http2 on` to a parameter on `api`'s `listen`, the second of the two `listen` lines (line 15 of the file):

```console runnable
$ sudo sed -i -e '/http2 on;/d' -e '15s/listen 443 ssl;/listen 443 ssl http2;/' /etc/nginx/conf.d/h2.conf; grep -n -E 'listen|http2 on' /etc/nginx/conf.d/h2.conf
4:    listen 443 ssl;
14:    listen 443 ssl http2;

$ sudo nginx -t && sudo nginx -s reload
nginx: [warn] the "listen ... http2" directive is deprecated, use the "http2" directive instead in /etc/nginx/conf.d/h2.conf:14
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
nginx: [warn] the "listen ... http2" directive is deprecated, use the "http2" directive instead in /etc/nginx/conf.d/h2.conf:14

$ i=0; until curl -sS -m 10 https://api.example.test/ 2>/dev/null | grep -q 'HTTP/2.0' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://www.example.test/ https://api.example.test/
www: HTTP/2.0 alpn=h2 http2=h2
api: HTTP/2.0 alpn=h2 http2=h2
```
<!-- capture: the warning twice (once from -t, once from -s reload, which reads the configuration again), and both servers on HTTP/2 -->

- **`sed -e '/http2 on;/d' -e '15s/.../.../'`**: one pass, two edits. The first deletes the `http2 on;` line; the second changes line 15 of the input, the `api` server's `listen`. After the deletion that line is line 14.
- **The warning**, a `warn`, does not stop the test or the reload. `-s reload` reads the configuration too before it signals the master, so the warning comes twice.
- **`www: HTTP/2.0`** although `www` no longer asks for HTTP/2: the parameter was set on `0.0.0.0:443`, which both servers share, and nginx offers `h2` on that address whatever server the SNI picks. A parameter in one file switched HTTP/2 on for every site on the port, which is why it became a per-server directive.

Put it back the current way:

```console runnable
$ sudo sed -i -e 's/listen 443 ssl http2;/listen 443 ssl;/' -e 's/^\(    server_name www.example.test;\)$/\1\n    http2 on;/' /etc/nginx/conf.d/h2.conf; sudo nginx -t 2>&1 | grep -c warn; sudo nginx -s reload
0
```

- **`s/^\(...\)$/\1\n    http2 on;/`** keeps the `server_name www.example.test;` line and adds `    http2 on;` after it; GNU sed reads `\n` in the replacement as a new line.
- **`grep -c warn`** counts the warnings: none.

`http2 on` can also go in the `http` block, for every server at once, and a server that should not speak it says `http2 off;`. Other servers make the same choice per site: Apache httpd lists the protocols a virtual host speaks with `Protocols h2 http/1.1`, and Caddy and Traefik speak HTTP/2 unless told not to; the last lesson compares them.

## Cleartext HTTP/2: h2c

Without TLS there is no ALPN. RFC 9113 section 3.3 has the client that knows the server speaks HTTP/2, "prior knowledge", open with the connection preface, the bytes `PRI * HTTP/2.0` and so on, and go straight to frames. nginx 1.25.1 and later look for that preface on a plain port where HTTP/2 is on: in [ngx_http_request.c](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.c), a connection whose first bytes are the preface becomes HTTP/2, and any other becomes HTTP/1.x, so one port serves both. A port of its own:

```sh runnable
sudo tee /etc/nginx/conf.d/h2c.conf > /dev/null <<'EOF'
server {
    listen 8094;
    http2 on;
    default_type text/plain;
    return 200 "8094: $server_protocol http2=$http2\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://127.0.0.1:8094/ 2>/dev/null | grep -q '^8094:' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for v in --http1.1 --http2 --http2-prior-knowledge; do printf '%-24s ' "$v"; curl -sS -m 10 $v http://127.0.0.1:8094/; done
--http1.1                8094: HTTP/1.1 http2=
--http2                  8094: HTTP/1.1 http2=
--http2-prior-knowledge  8094: HTTP/2.0 http2=h2c
```

- **`--http1.1`**: plain HTTP/1.1, still served on the HTTP/2 port.
- **`--http2-prior-knowledge`**: curl sends the preface at once; nginx answers in HTTP/2, and `$http2` is `h2c`.
- **`--http2`** on `http://` asks for an upgrade, and got HTTP/1.1. What curl sent:

```console runnable
$ curl -sS -m 10 -v --http2 -o /dev/null http://127.0.0.1:8094/ 2>&1 | grep -E '^> (Connection|Upgrade|HTTP2-Settings)|^< HTTP'
> Connection: Upgrade, HTTP2-Settings
> Upgrade: h2c
> HTTP2-Settings: AAMAAABkAAQAoAAAAAIAAAAA
< HTTP/1.1 200 OK
```
<!-- capture: the HTTP2-Settings value is curl's own settings in base64 and may differ -->

- **`Upgrade: h2c`** with **`HTTP2-Settings`**, its HTTP/2 settings in base64, is HTTP/1.1's upgrade mechanism: the client asks, and a server that agrees answers `101 Switching Protocols` and goes on in HTTP/2.
- **`< HTTP/1.1 200 OK`**: nginx does not implement that upgrade and simply answers the request in HTTP/1.1. RFC 9113 deprecated the `h2c` upgrade token, as it "was never widely deployed", so clients of h2c use prior knowledge.

One trap: before the first request, nginx knows only the address and port, so it looks for the preface with the setting of the port's default server. `http2 on` in a server that is not the default on port 80 does nothing for h2c there. A port of its own, as here, or `http2 on` in the default server avoids it.

```mistakes
- **Copying `listen 443 ssl http2;`.** It still works, with a warning, and turns HTTP/2 on for every server on the address. Write `http2 on;` in the server.
- **Expecting the client's ALPN order to win.** nginx takes the first of its own list that the client offered: `h2` before `http/1.1`.
- **Offering only `h3` or an unknown name over TCP.** No common protocol means a failed handshake, not HTTP/1.1.
- **Testing h2c with `curl --http2 http://...`.** nginx ignores the upgrade; use `--http2-prior-knowledge`.
- **Putting `http2 on` in a non-default server for h2c.** The preface is checked against the default server of the port.
- **Reading `GET / HTTP/2.0` in the log as what the client sent.** nginx builds that line from the pseudo-headers.
```

## Practice

```quiz
id: an-alpn-order
question: "A client offers ALPN `http/1.1,h2`, in that order, to a server with `http2 on`. What does nginx choose?"
options:
  - "`http/1.1`, the client's first choice"
  - text: "`h2`, the first protocol of nginx's own list that the client offered"
    correct: true
  - "Nothing: the handshake fails"
  - "`http/1.0`"
explain: "nginx passes its list first to SSL_select_next_proto, so the server's preference wins."
```

```quiz
id: an-no-overlap
question: "A client offers only `h3` on TCP port 443. What happens?"
options:
  - "nginx falls back to HTTP/1.1"
  - "nginx switches the connection to QUIC"
  - text: "The handshake fails with the TLS alert no_application_protocol"
    correct: true
  - "nginx answers with Alt-Svc"
explain: "RFC 7301: no protocol in common is a fatal alert. A client that sends no ALPN at all gets HTTP/1.1."
```

```quiz
id: an-listen-param
question: "Server A has `listen 443 ssl http2;` and server B, on the same port, `listen 443 ssl;` with no `http2` directive. Which speaks HTTP/2?"
options:
  - "Only A"
  - text: "Both: the parameter belongs to the address and port, which both share"
    correct: true
  - "Neither: the parameter is ignored since 1.25.1"
  - "Only B"
explain: "That is why 1.25.1 made it the per-server `http2` directive, and deprecated the parameter with a warning."
```

```quiz
id: an-vars
question: "Over cleartext HTTP/2 with prior knowledge, what do `$http2` and `$server_protocol` hold?"
options:
  - "`h2` and `HTTP/2`"
  - text: "`h2c` and `HTTP/2.0`"
    correct: true
  - "an empty string and `HTTP/1.1`"
  - "`h2c` and an empty string"
explain: "`h2` is HTTP/2 over TLS; `$server_protocol` writes HTTP/2 as HTTP/2.0."
```

```quiz
id: an-upgrade
question: "`curl --http2 http://127.0.0.1:8094/` reaches a server with `http2 on`. What comes back?"
options:
  - "101 Switching Protocols, then HTTP/2"
  - text: "An HTTP/1.1 response: nginx ignores `Upgrade: h2c`"
    correct: true
  - "400 Bad Request"
  - "An HTTP/2 response straight away"
explain: "nginx detects HTTP/2 on a plain port only by the preface that prior knowledge sends."
```

```task
id: an-shop-admin
title: HTTP/2 for one site, not the other
goal: |
  The certificate `/home/learner/lab/certs/shop.example.test.crt` (with its `.key`) covers `shop.example.test` and `admin.example.test`. Write `/etc/nginx/conf.d/shop.conf` with two HTTPS servers on port 443 using it: `shop.example.test`, which speaks HTTP/2 and answers `shop` to every request, and `admin.example.test`, which stays on HTTP/1.1 even for clients that offer `h2`, and answers `admin`. Use the current directive, not the deprecated `listen` parameter. Reload.
hints:
  - "`listen 443 ssl;` and the two `ssl_certificate` lines in each server; `http2 on;` in the shop server only."
  - "`return 200 \"shop\\n\";`, with `default_type text/plain;` if you like."
setup: |
  nlab cert shop.example.test admin.example.test > /dev/null
checks:
  - name: shop.example.test answers over HTTP/2
    run: curl -sS -m 10 -o /dev/null -w '%{http_version}' https://shop.example.test/ 2>&1
    expect: "2"
    within: 30
  - name: admin.example.test answers over HTTP/1.1 to a client that offers h2
    run: curl -sS -m 10 --http2 -w ' %{http_version}' https://admin.example.test/ 2>&1
    match: 'admin\s+1\.1'
  - name: nginx chooses http/1.1 for admin in the handshake
    run: timeout 10 openssl s_client -connect admin.example.test:443 -alpn h2,http/1.1 < /dev/null 2>/dev/null | grep -E '^(ALPN protocol|No ALPN)'
    expect: "ALPN protocol: http/1.1"
  - name: No deprecated listen parameter
    run: sudo nginx -t 2>&1 | grep -c 'deprecated'
    expect: "0"
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 443 ssl;
      server_name shop.example.test;
      ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;
      http2 on;
      default_type text/plain;
      return 200 "shop\n";
  }

  server {
      listen 443 ssl;
      server_name admin.example.test;
      ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;
      default_type text/plain;
      return 200 "admin\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: an-h2c-port
title: One port, both protocols, no TLS
goal: |
  Make nginx accept, on port 8095, both plain HTTP/1.1 and cleartext HTTP/2 from clients with prior knowledge, answering `h2c port` to every request. Write the server in `/etc/nginx/conf.d/h2c.conf` and reload.
hints:
  - "`listen 8095;` and `http2 on;` in the same server, the only one on that port."
  - "Test with `curl --http2-prior-knowledge http://127.0.0.1:8095/`."
checks:
  - name: HTTP/2 by prior knowledge
    run: curl -sS -m 10 --http2-prior-knowledge -o /dev/null -w '%{http_version}' http://127.0.0.1:8095/ 2>&1
    expect: "2"
    within: 30
  - name: HTTP/1.1 on the same port
    run: curl -sS -m 10 --http1.1 -w ' %{http_version}' http://127.0.0.1:8095/ 2>&1
    match: 'h2c port\s+1\.1'
solution: |
  sudo tee /etc/nginx/conf.d/h2c.conf > /dev/null <<'EOF'
  server {
      listen 8095;
      http2 on;
      default_type text/plain;
      return 200 "h2c port\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
