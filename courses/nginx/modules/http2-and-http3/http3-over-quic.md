---
id: http3-over-quic
title: "HTTP/3 over QUIC"
summary: "HTTP/3 runs HTTP over QUIC, a transport on UDP with TLS 1.3 built in and streams that do not wait for each other's lost packets. nginx has served it since 1.25.0 with listen ... quic beside the TCP listener on the same port, reuseport giving each worker its own UDP socket. Advertise it with Alt-Svc, read how a client remembers that, find out which HTTP/3 clients the node really has, and prove the server works anyway: the QUIC handshake with openssl s_client -quic, and a real request over QUIC with http3_hq."
minutes: 40
objectives:
  - "Explain what QUIC changes under HTTP: UDP, TLS 1.3 inside, independent streams, connection IDs"
  - "Listen with `listen 443 quic reuseport` beside `listen 443 ssl`, know the parameters `quic` refuses, and see one UDP socket per worker"
  - "Advertise HTTP/3 with an `Alt-Svc` header, read its fields, and read a client's Alt-Svc cache"
  - "Find out whether curl and h2load on a machine speak HTTP/3, and prove the QUIC handshake with `openssl s_client -quic -alpn h3`"
  - "Send a real request over QUIC with `http3_hq`, and read `$http3` in the log"
  - "Say what `http3`, `http3_max_concurrent_streams`, `http3_stream_buffer_size`, `quic_active_connection_id_limit` and `quic_bpf` set"
sources:
  - title: "nginx: Support for QUIC and HTTP/3"
    url: https://nginx.org/en/docs/quic.html
  - title: "nginx: ngx_http_v3_module"
    url: https://nginx.org/en/docs/http/ngx_http_v3_module.html
  - title: "nginx: http3"
    url: https://nginx.org/en/docs/http/ngx_http_v3_module.html#http3
  - title: "nginx: http3_hq"
    url: https://nginx.org/en/docs/http/ngx_http_v3_module.html#http3_hq
  - title: "nginx: http3_max_concurrent_streams"
    url: https://nginx.org/en/docs/http/ngx_http_v3_module.html#http3_max_concurrent_streams
  - title: "nginx: http3_stream_buffer_size"
    url: https://nginx.org/en/docs/http/ngx_http_v3_module.html#http3_stream_buffer_size
  - title: "nginx: quic_active_connection_id_limit"
    url: https://nginx.org/en/docs/http/ngx_http_v3_module.html#quic_active_connection_id_limit
  - title: "nginx: quic_bpf"
    url: https://nginx.org/en/docs/http/ngx_http_v3_module.html#quic_bpf
  - title: "nginx: listen (the quic and reuseport parameters)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#listen
  - title: "nginx: CHANGES"
    url: https://nginx.org/en/CHANGES
  - title: "nginx: security advisories"
    url: https://nginx.org/en/security_advisories.html
  - title: "nginx source: src/http/ngx_http_core_module.c (parameters incompatible with quic)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c
  - title: "RFC 9000: QUIC"
    url: https://www.rfc-editor.org/rfc/rfc9000.html
  - title: "RFC 9114: HTTP/3"
    url: https://www.rfc-editor.org/rfc/rfc9114.html
  - title: "RFC 7838: HTTP Alternative Services"
    url: https://www.rfc-editor.org/rfc/rfc7838.html
  - title: "curl: HTTP/3"
    url: https://curl.se/docs/http3.html
  - title: "curl: the alt-svc cache"
    url: https://curl.se/docs/alt-svc.html
  - title: "Ubuntu: nghttp2-client in resolute (no ngtcp2 dependency)"
    url: https://packages.ubuntu.com/resolute/nghttp2-client
  - title: "openssl-s_client(1), OpenSSL 3.5 (-quic)"
    url: https://docs.openssl.org/3.5/man1/openssl-s_client/
  - title: "HAProxy: HTTP/2 and HTTP/3 support (alt-svc)"
    url: https://www.haproxy.com/documentation/haproxy-configuration-tutorials/protocol-support/http/
  - title: "Caddy source: modules/caddyhttp/server.go (the Alt-Svc header)"
    url: https://github.com/caddyserver/caddy/blob/master/modules/caddyhttp/server.go
  - title: "Traefik: EntryPoints (http3.advertisedPort)"
    url: https://doc.traefik.io/traefik/reference/install-configuration/entrypoints/
  - title: "Envoy: HTTP/3 overview"
    url: https://github.com/envoyproxy/envoy/blob/main/docs/root/intro/arch_overview/http/http3.rst
resources:
  - title: "RFC 9460: SVCB and HTTPS DNS records"
    url: https://www.rfc-editor.org/rfc/rfc9460.html
    kind: spec
    note: "How a DNS record can advertise h3 before the first connection, which Alt-Svc cannot."
  - title: "RFC 9204: QPACK"
    url: https://www.rfc-editor.org/rfc/rfc9204.html
    kind: spec
    note: "HTTP/3's header compression, HPACK reworked for streams that arrive out of order."
---

## What QUIC changes

HTTP/2 fixed head-of-line blocking between requests, and kept it underneath: TCP delivers bytes in order, so one lost packet holds back every stream on the connection until it is sent again. On a lossy mobile network, HTTP/2's single connection can do worse than HTTP/1.1's six.

QUIC ([RFC 9000](https://www.rfc-editor.org/rfc/rfc9000.html)) moves the transport into the application, on top of UDP:

- **Streams in the transport.** QUIC itself knows the streams; a lost packet delays only the streams whose data it carried.
- **TLS 1.3 inside.** The TLS handshake runs within QUIC's own, so a new connection is ready after one round trip, where TCP plus TLS takes two; a client resuming a session can send its request in the first packet, 0-RTT, as the next lesson shows. Almost all of every packet is encrypted, headers included.
- **Connection IDs.** A connection is named by IDs in its packets, not by the addresses and ports, so it can survive a client changing networks, from Wi-Fi to mobile: connection migration.
- **Congestion control and loss recovery in user space**, in nginx here: CUBIC since 1.27.5 ("Feature: CUBIC congestion control in QUIC connections").

HTTP/3 ([RFC 9114](https://www.rfc-editor.org/rfc/rfc9114.html)) is HTTP mapped onto QUIC: one request per stream, HEADERS and DATA frames like HTTP/2's, and QPACK, HPACK reworked for streams that arrive out of order. The semantics are HTTP's again, and nginx's locations, variables and modules work the same.

## nginx's HTTP/3

[Support for QUIC and HTTP/3](https://nginx.org/en/docs/quic.html): "Support for QUIC and HTTP/3 protocols is available since 1.25.0, it is included in Linux binary packages." The module, [ngx_http_v3_module](https://nginx.org/en/docs/http/ngx_http_v3_module.html), is built with `--with-http_v3_module`, which the first lesson found in this nginx's `-V`. Two lines of its page matter before turning it on:

- "The `ngx_http_v3_module` module (1.25.0) provides experimental support for HTTP/3", and under known issues, "The module is experimental, caveat emptor applies." quic.html no longer uses the word, and the module ships in every Linux package; the reference page still does.
- HTTP/3 code is young, and the [security advisories](https://nginx.org/en/security_advisories.html) show it. Ten advisories since 2024 are in HTTP/3, and four of them came in 2026: a use-after-free (CVE-2026-42530, fixed in 1.31.2), address spoofing through connection migration (CVE-2026-40460, 1.31.0), a heap overflow with OpenSSL 3.5.0 and older (CVE-2026-90439, 1.31.6) and an unknown frame read as body (CVE-2026-95101, 1.31.7). An nginx that serves HTTP/3 must be kept current, which the nginx.org packages make a plain upgrade.

The TLS library matters more than for HTTP/2. The quic.html page: "The OpenSSL library version 3.5.1 or higher is recommended to build nginx with QUIC support. Otherwise, the OpenSSL compatibility layer will be used that does not support early data." BoringSSL, LibreSSL and QuicTLS also work. This package is built with Ubuntu's OpenSSL 3.5, so it uses OpenSSL's own QUIC interface and has 0-RTT. And "QUIC requires TLSv1.3 protocol version which is enabled by default in the `ssl_protocols` directive": a configuration that lists only `TLSv1.2` there leaves QUIC no protocol to speak.

## A server on TCP and UDP 443

```console runnable
$ nlab cert www.example.test
/home/learner/lab/certs/www.example.test.crt and www.example.test.key for www.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```

```sh runnable
sudo tee /etc/nginx/conf.d/h3.conf > /dev/null <<'EOF'
log_format h3 '$server_protocol http3=$http3 http2=$http2 "$request" $status';

server {
    listen 443 quic reuseport;
    listen 443 ssl;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
    http2 on;
    add_header Alt-Svc 'h3=":443"; ma=86400' always;
    access_log /var/log/nginx/h3.log h3;
    default_type text/plain;
    return 200 "proto=$server_protocol http3=$http3 http2=$http2\n";
}
EOF
```

- **`listen 443 quic reuseport;`**: the [`quic`](https://nginx.org/en/docs/http/ngx_http_core_module.html#listen) parameter (1.25.0) "configures the port to accept QUIC connections": a UDP socket on port 443. quic.html: "Along with the quic parameter it is also possible to specify the reuseport parameter to make it work properly with multiple workers."
- **`reuseport`** (1.9.1) "instructs to create an individual listening socket for each worker process (using the `SO_REUSEPORT` socket option on Linux 3.9+ ...), allowing a kernel to distribute incoming connections between worker processes." For UDP the kernel picks the socket by a hash of the client's address and port, so every packet of one QUIC connection reaches the same worker, the one that holds its state. Without it, all workers read one UDP socket and a packet can land in the wrong one. It is a socket option, written once per address and port: a second `reuseport` on `443 quic` in another server is "duplicate listen options for 0.0.0.0:443", and the other servers write `listen 443 quic;`.
- **`listen 443 ssl;`**: TCP 443 as before, for HTTP/1.1 and HTTP/2. Every client still starts here, as the Alt-Svc section shows. TCP and UDP are separate ports to the kernel, so the two lines do not clash.
- **`ssl_certificate`**: the same certificate serves TLS over TCP and inside QUIC.
- **`add_header Alt-Svc ...`**: the advertisement, below; `always` puts it on error responses too ([[headers-and-cors]]).
- **`$http3`**: "negotiated protocol identifier: `h3` for HTTP/3 connections, `hq` for hq connections, or an empty string otherwise".

The `quic` parameter refuses what only makes sense for TCP. [ngx_http_core_module.c](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c) rejects `ssl`, `http2`, `proxy_protocol`, `backlog`, `deferred`, `fastopen`, `accept_filter`, `so_keepalive` and `multipath` beside it:

```console runnable
$ printf 'server {\n    listen 8443 quic ssl;\n}\n' | sudo tee /etc/nginx/conf.d/bad.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1; sudo rm /etc/nginx/conf.d/bad.conf
nginx: [emerg] "listen" directive "ssl" parameter is incompatible with "quic" in /etc/nginx/conf.d/bad.conf:2
```

QUIC is always encrypted; `ssl` belongs on the TCP line.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q '^proto=' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ss -Hltun 'sport = :443'; echo "UDP sockets: $(ss -Hlun 'sport = :443' | wc -l), workers: $(pgrep -c -P "$(cat /run/nginx.pid)")"
udp   UNCONN 0      0            0.0.0.0:443        0.0.0.0:*
udp   UNCONN 0      0            0.0.0.0:443        0.0.0.0:*
tcp   LISTEN 0      511          0.0.0.0:443        0.0.0.0:*
UDP sockets: 2, workers: 2
```
<!-- capture: one udp line per worker (the count is the host's CPU count) and one tcp line; the two counts are equal -->

- **`ss -Hltun 'sport = :443'`**: sockets, `-l` listening ones, `-t` TCP and `-u` UDP, `-n` numbers instead of names, `-H` no header line, filtered to local port 443.
- **`UNCONN`**: a UDP socket has no connections, so a bound one shows as unconnected. There is one per worker, as `reuseport` promised.
- **`LISTEN 0 511`**: the single TCP socket all workers share, with its accept queue of 511.
- **`pgrep -c -P "$(cat /run/nginx.pid)"`** counts the master's children, the workers. The two counts match whatever the machine's CPU count, since `worker_processes auto` follows it.

## Alt-Svc: telling clients

A browser never tries UDP 443 on its own. It connects over TCP, and the response tells it that the same site is also available another way:

```console runnable
$ curl -sS -m 10 -D - -o /dev/null https://www.example.test/ | tr -d '\r' | grep -i -E '^(HTTP|alt-svc)'
HTTP/2 200
alt-svc: h3=":443"; ma=86400
```

[RFC 7838](https://www.rfc-editor.org/rfc/rfc7838.html) defines the header:

- **`h3`**: the ALPN name of the alternative protocol.
- **`=":443"`**: the alternative authority, host and port. An empty host means the same host; the port is the UDP port. Behind a load balancer that maps ports, advertise the port clients reach, not nginx's.
- **`ma=86400`**: max age, how many seconds a client may remember it; 24 hours is also the default when `ma` is absent.
- **`persist=1`**, not used here, asks clients to keep it across network changes, and **`Alt-Svc: clear`** withdraws every advertisement.

The client stores it and, from the next connection, tries QUIC, falling back to TCP if UDP is blocked, as it is on some networks. curl keeps such a cache in a file:

```console runnable
$ curl -sS -m 10 --alt-svc ~/lab/altsvc.txt -o /dev/null https://www.example.test/; cat ~/lab/altsvc.txt
# Your alt-svc cache. https://curl.se/docs/alt-svc.html
# This file was generated by libcurl! Edit at your own risk.
h2 www.example.test 443 h3 www.example.test 443 "20261117 12:00:00" 0 0
```
<!-- capture: the entry curl wrote (the expiry is now plus a day, in GMT); if this curl keeps no h3 entry, say so -->

[curl's alt-svc page](https://curl.se/docs/alt-svc.html) gives the nine fields: the source ALPN, host and port (`h2 www.example.test 443`), the destination ALPN, host and port (`h3 www.example.test 443`), the expiry in GMT, the `persist` flag and an unused priority. A curl that speaks HTTP/3 would read this file next time and go to QUIC; this one cannot, as the next section finds.

nginx sends the header only because the configuration says so, as HAProxy does with `http-response set-header alt-svc`; Caddy and Traefik add it themselves when HTTP/3 is on, and Envoy's example configuration adds it on the TCP listener. The last lesson compares them.

Alt-Svc cannot help the very first visit. A DNS record can: the HTTPS record of [RFC 9460](https://www.rfc-editor.org/rfc/rfc9460.html), such as `www.example.test. HTTPS 1 . alpn="h3,h2"`, lets a browser that asks DNS go to QUIC at once. That lives in DNS, not in nginx.

## Which clients speak HTTP/3 here

Before testing, find out what the machine has. curl lists its features:

```console runnable
$ curl -V | grep -E '^Features'
Features: alt-svc AsynchDNS brotli GSS-API HSTS HTTP2 HTTPS-proxy IDN IPv6 Kerberos Largefile libz NTLM PSL SPNEGO SSL threadsafe TLS-SRP UnixSockets zstd

$ curl -V | grep -qw HTTP3 && echo "curl speaks HTTP/3" || echo "curl has no HTTP/3"
curl has no HTTP/3

$ curl -sS -m 10 --http3-only https://www.example.test/; echo "exit $?"
curl: option --http3-only: the installed libcurl version does not support this
curl: try 'curl --help' or 'curl --manual' for more information
exit 2
```
<!-- capture: the Features line of Ubuntu 26.04's curl; if it has HTTP3, the last command instead prints proto=HTTP/3.0 http3=h3 http2= and exit 0, and the text below changes -->

- **`Features`** lists what libcurl was built with; `HTTP2` is there, `HTTP3` is not. [curl's HTTP/3 page](https://curl.se/docs/http3.html) builds it with ngtcp2 and nghttp3 ("Only the ngtcp2 backend is not experimental"); Ubuntu's curl package for 26.04 drops those libraries.
- **`--http3-only`** would use HTTP/3 and nothing else; **`--http3`** would try it and fall back to TCP. Without the feature, curl refuses the option before connecting: "the installed libcurl version does not support this", exit status 2.

h2load speaks HTTP/3 only when it is built with ngtcp2, and its `--version` does not say. Its libraries do:

```console runnable
$ h2load --version; ldd "$(command -v h2load)" | grep -c -E 'ngtcp2|nghttp3'
h2load nghttp2/1.68.0
0
```
<!-- capture: no ngtcp2 or nghttp3 among h2load's libraries; Ubuntu's nghttp2-client does not depend on them -->

No QUIC libraries: Ubuntu's [nghttp2-client](https://packages.ubuntu.com/resolute/nghttp2-client) does not depend on them. On a build that has them, `h2load --alpn-list=h3 https://...` would load-test HTTP/3.

So the node has no HTTP/3 client in curl or h2load. It has OpenSSL 3.5, whose `s_client` speaks QUIC, which is enough to prove the server.

## The QUIC handshake with s_client

```console runnable
$ openssl version | cut -d ' ' -f 1,2; openssl s_client -quic -alpn h3 -connect www.example.test:443 < /dev/null 2>/dev/null | grep -E '^(CONNECTED|Protocol:|ALPN protocol)'
OpenSSL 3.5.5
CONNECTED(00000003)
Protocol: QUICv1
ALPN protocol: h3
```
<!-- capture: the three lines from a QUIC handshake with nginx -->

- **`-quic`**: "Connect using the QUIC protocol. If specified then the -alpn option must also be provided." The connection is UDP to port 443.
- **`-alpn h3`**: offer HTTP/3. nginx's QUIC list is `h3`, and `hq-interop` when `http3_hq` is on.
- **`CONNECTED(00000003)`**: the socket, file descriptor 3.
- **`Protocol: QUICv1`**: OpenSSL names a QUIC connection by QUIC's version; TLS 1.3 runs inside it.
- **`ALPN protocol: h3`**: nginx accepted HTTP/3. The certificate was checked against the lab CA in the trust store, as for TCP.

That proves the UDP socket, the TLS 1.3 handshake inside QUIC, the certificate and the ALPN. It sends no HTTP/3 request, since `s_client` does not speak HTTP/3's frames and header compression, so the access log has nothing. To see a request, nginx has a simpler protocol.

## A request over QUIC: http3_hq

[`http3_hq`](https://nginx.org/en/docs/http/ngx_http_v3_module.html#http3_hq) "Enables HTTP/0.9 protocol negotiation used in QUIC interoperability tests": the ALPN name `hq-interop`, the QUIC test suites' way of fetching a file without HTTP/3's framing. A request is the line `GET /path`, written on a QUIC stream; the answer is the body, and the stream ends. `s_client` can do that:

```console runnable
$ sudo sed -i 's/^    http2 on;$/&\n    http3_hq on;/' /etc/nginx/conf.d/h3.conf; sudo nginx -t 2>&1 | tail -n 1; sudo nginx -s reload
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until openssl s_client -quic -alpn hq-interop -connect www.example.test:443 < /dev/null 2>/dev/null | grep -q '^ALPN protocol: hq-interop' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; printf 'GET /\r\n' | timeout 10 openssl s_client -quic -alpn hq-interop -connect www.example.test:443 -quiet 2>/dev/null; tail -n 1 /var/log/nginx/h3.log
proto= http3=hq http2=
- http3=hq http2= "GET /" 200
```
<!-- capture: the body over hq-interop and its access log line; if s_client does not exit on the end of the stream, timeout ends it after 10 s -->

- **`printf 'GET /\r\n' |`**: the request line, the whole of an HTTP/0.9 request.
- **`-quiet`**: no session or certificate output, only what the server sends; it also implies `-ign_eof`, so s_client keeps the connection open after its input ends and waits for the answer. **`timeout 10`** bounds it.
- **`proto= http3=hq http2=`**: the body. The request came over QUIC, `$http3` is `hq`, and HTTP/0.9 has no protocol name, so `$server_protocol` is empty. There are no response headers in HTTP/0.9, so no Alt-Svc either.
- **The log line**: `-` for the missing `$server_protocol`, nginx's mark for a variable with no value, and the request line as sent.

`http3_hq` is for tests: no browser uses `hq-interop`, and the request is HTTP/0.9, so leave it off in service. Here it showed what `s_client -alpn h3` could not: a worker reading a request from a QUIC stream and answering it.

A client with HTTP/3, a browser or curl built with it, gets `proto=HTTP/3.0 http3=h3` and a log line `HTTP/3.0 http3=h3 http2= "GET / HTTP/3.0" 200`. This block tries it with whatever curl is installed:

```console runnable
$ if curl -V | grep -qw HTTP3; then curl -sS -m 10 --http3-only https://www.example.test/; else echo "no HTTP/3 in this curl"; fi
no HTTP/3 in this curl
```
<!-- capture: which branch ran on the node -->

## The other HTTP/3 directives

All are in `http` and `server`, except `quic_bpf`:

| Directive | Default | What it does |
| --- | --- | --- |
| `http3 on \| off;` | `http3 on;` | "Enables HTTP/3 protocol negotiation": with `off` (and `http3_hq off`), a QUIC handshake offering `h3` fails for lack of a protocol |
| `http3_hq on \| off;` | `http3_hq off;` | the `hq-interop` ALPN, HTTP/0.9 over QUIC for tests |
| `http3_max_concurrent_streams number;` | 128 | "the maximum number of concurrent HTTP/3 request streams in a connection", HTTP/2's limit again |
| `http3_stream_buffer_size size;` | 64k | "the size of the buffer used for reading and writing of the QUIC streams" |
| `quic_active_connection_id_limit number;` | 2 | the transport parameter `active_connection_id_limit`, "the maximum number of client connection IDs which can be stored on the server" |
| `quic_bpf on \| off;` | `quic_bpf off;` | `main` context only; routes QUIC packets with eBPF |

- **`http3`** is on by default, so a `listen ... quic` is enough. nginx chooses the server by the name in the QUIC handshake, as over TCP, so `http3 off;` in one server refuses HTTP/3 for its name while the other servers on the same UDP port keep it.
- **`http3_stream_buffer_size`**: a value too small made nginx close connections with "quic flood detected", a bug from 1.27.5 fixed in 1.31.7.
- **`quic_active_connection_id_limit`**: connection IDs are what migration uses, a spare one for each new path.
- **[`quic_bpf`](https://nginx.org/en/docs/http/ngx_http_v3_module.html#quic_bpf)**: "Enables routing of QUIC packets using eBPF. When enabled, this allows supporting QUIC connection migration. Since 1.31.7, this also allows established QUIC connections to be preserved during configuration reloads and during live upgrade." `reuseport` hashes addresses, so a client whose address changed would land on another worker; eBPF routes by connection ID instead. It needs Linux 5.7+ and a restart to change, and [[reloads-and-upgrades]] takes it up with reloads and binary upgrades.

Requests over HTTP/3 follow HTTP/2's rules: since 1.31.0 nginx refuses the `Connection`, `Keep-Alive`, `Proxy-Connection`, `Transfer-Encoding` and `Upgrade` headers in both. `keepalive_timeout` ends idle HTTP/3 connections too.

```mistakes
- **Writing `reuseport` on the quic line of every server.** It is per address and port; the second one is a duplicate. Other servers write `listen 443 quic;`.
- **Forgetting `reuseport` with several workers.** Packets of one connection can reach a worker that does not know it.
- **Putting `ssl` or `http2` on the quic line.** They are refused; QUIC is always TLS, and HTTP/2 stays on TCP.
- **Advertising a port clients cannot reach.** Alt-Svc names the UDP port as seen from outside, and a firewall must let UDP 443 in.
- **Testing with a curl that lacks HTTP3.** Check `curl -V`; `--http3` fails before it connects.
- **Turning off TLSv1.3 in `ssl_protocols`.** QUIC needs it.
- **Running HTTP/3 on an old nginx.** Most nginx CVEs of the last years are in HTTP/3; keep it current.
```

## Practice

```quiz
id: hq-hol
question: "What does QUIC fix that HTTP/2 could not?"
options:
  - "Header compression"
  - text: "A lost TCP packet holding back every stream on the connection"
    correct: true
  - "Multiplexing several requests on one connection"
  - "The need for TLS"
explain: "QUIC knows the streams, so a loss delays only the streams whose data it carried."
```

```quiz
id: hq-reuseport
question: "Why does quic.html recommend `reuseport` with `listen ... quic`?"
options:
  - "It makes QUIC use TCP"
  - text: "Each worker gets its own UDP socket and the kernel keeps a client's packets on one of them, the worker holding the connection's state"
    correct: true
  - "It enables connection migration"
  - "It is required by TLS 1.3"
explain: "Migration needs quic_bpf, which routes by connection ID instead of addresses."
```

```quiz
id: hq-altsvc
question: "A browser has never visited a site that sends `Alt-Svc: h3=\":443\"; ma=86400`. How does its first request travel?"
options:
  - "Over HTTP/3, because port 443 is open"
  - text: "Over TCP, HTTP/2 or HTTP/1.1; the header makes later connections try HTTP/3"
    correct: true
  - "Over HTTP/3 after a DNS lookup of the Alt-Svc record"
  - "It is refused until it upgrades"
explain: "Only a DNS HTTPS record can advertise h3 before the first connection."
```

```quiz
id: hq-sclient
question: "`openssl s_client -quic -alpn h3` prints `ALPN protocol: h3`. What has it proved, and what not?"
options:
  - "That nginx served an HTTP/3 request"
  - text: "The UDP socket, the TLS 1.3 handshake inside QUIC, the certificate and the ALPN; it sent no HTTP/3 request"
    correct: true
  - "Only that UDP port 443 is open"
  - "That the client's curl supports HTTP/3"
explain: "The access log stays empty; http3_hq lets s_client send an HTTP/0.9 request over QUIC."
```

```quiz
id: hq-incompatible
question: "Which `listen` lines does nginx refuse?"
options:
  - text: "`listen 443 quic ssl;`"
    correct: true
  - text: "`listen 443 quic proxy_protocol;`"
    correct: true
  - "`listen 443 quic reuseport;`"
  - "`listen [::]:443 quic;`"
explain: "ssl, http2, proxy_protocol, backlog, deferred, fastopen, accept_filter, so_keepalive and multipath are incompatible with quic."
```

```quiz
id: hq-bpf
question: "Where can `quic_bpf on;` be written, and what does it add since 1.31.7?"
options:
  - "In a server; HTTP/3 to back ends"
  - text: "In the main context; besides connection migration, QUIC connections that survive reloads and binary upgrades"
    correct: true
  - "In a location; 0-RTT"
  - "Anywhere; GSO"
explain: "It needs Linux 5.7 or later, and changing it needs a restart."
```

```task
id: hq-shop
title: HTTP/3 for the shop
goal: |
  The certificate `/home/learner/lab/certs/shop.example.test.crt` (and its `.key`) is ready, and the setup removed this lesson's `h3.conf`, whose `reuseport` on UDP 443 would clash with yours. Write `/etc/nginx/conf.d/shop.conf` with a server for `shop.example.test` that listens on TCP 443 with TLS and HTTP/2, and on UDP 443 for QUIC with a socket per worker. It answers `shop` at `/` and 404 for every other path, and advertises HTTP/3 on port 443 for one hour on every response, the 404s included. Reload.
hints:
  - "`listen 443 quic reuseport;` and `listen 443 ssl;` in the same server, with `http2 on;`."
  - "`location = / { return 200 \"shop\\n\"; }` and `location / { return 404; }`."
  - "`add_header Alt-Svc 'h3=\":443\"; ma=3600' always;` at server level: without `always`, a 404 gets no added header."
  - "Prove the handshake with `openssl s_client -quic -alpn h3 -connect shop.example.test:443 < /dev/null`."
setup: |
  nlab cert shop.example.test > /dev/null
  if [ -e /etc/nginx/conf.d/h3.conf ]; then sudo rm -f /etc/nginx/conf.d/h3.conf; sudo nginx -s reload; fi
checks:
  - name: The shop answers over HTTP/2 on TCP
    run: curl -sS -m 10 -w ' %{http_version}' https://shop.example.test/ 2>&1
    match: 'shop\s+2'
    within: 30
  - name: A 404 carries Alt-Svc with h3 on port 443 for an hour
    run: curl -sS -m 10 -o /dev/null -D - https://shop.example.test/no/such/page 2>&1 | tr -d '\r' | grep -i -E '^(HTTP|alt-svc:)' | tr 'A-Z' 'a-z'
    match: 'http/2 404\nalt-svc: h3=":443"; ?ma=3600'
  - name: A QUIC handshake with ALPN h3 succeeds
    run: timeout 10 openssl s_client -quic -alpn h3 -connect shop.example.test:443 < /dev/null 2>/dev/null | grep -E '^(Protocol:|ALPN protocol)'
    expect: |
      Protocol: QUICv1
      ALPN protocol: h3
  - name: One UDP socket per worker on port 443
    run: s=$(ss -Hlun 'sport = :443' | wc -l); w=$(pgrep -c -P "$(cat /run/nginx.pid)"); [ "$s" -eq "$w" ] && echo "one per worker" || echo "$s sockets for $w workers"
    expect: one per worker
    within: 20
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 443 quic reuseport;
      listen 443 ssl;
      server_name shop.example.test;
      ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;
      http2 on;
      add_header Alt-Svc 'h3=":443"; ma=3600' always;
      default_type text/plain;

      location = / {
          return 200 "shop\n";
      }
      location / {
          return 404;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
