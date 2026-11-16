---
id: proxy-protocol-tls-and-pass
title: "The PROXY protocol, TLS termination and pass"
summary: "A TCP proxy hides the client's address from the back end; the PROXY protocol puts it back with one header line before the data. Send version 1 and version 2 (since 1.31.4) to the echo server and read them, receive them with listen proxy_protocol, trust them with set_real_ip_from and see how a typed header lies when you trust too much. Then terminate TLS in stream with a certificate of your own, re-encrypt to a TLS back end with proxy_ssl, read the TLS details a version 2 header carries, and hand a decrypted connection to an http server with pass."
minutes: 45
objectives:
  - "Send the PROXY protocol, version 1 or 2, from a stream server to its back end with `proxy_protocol`"
  - "Read a PROXY header with `listen ... proxy_protocol` and its `$proxy_protocol_` variables"
  - "Replace the client address with `set_real_ip_from` in stream, and keep a typed header from being trusted"
  - "Terminate TLS in a stream server, set `ssl_alpn` and `ssl_handshake_timeout`, and re-encrypt with `proxy_ssl`"
  - "Read the TLS details a PROXY version 2 header carries, and name the NGINX Plus vendor TLV modules"
  - "Hand a connection to another listener of the same nginx with `pass`"
sources:
  - title: "The PROXY protocol, versions 1 and 2 (HAProxy Technologies)"
    url: https://www.haproxy.org/download/1.8/doc/proxy-protocol.txt
  - title: "nginx: Module ngx_stream_proxy_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_proxy_module.html
  - title: "nginx: Module ngx_stream_core_module (listen, proxy_protocol_timeout, variables)"
    url: https://nginx.org/en/docs/stream/ngx_stream_core_module.html
  - title: "nginx: Module ngx_stream_realip_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_realip_module.html
  - title: "nginx: Module ngx_stream_ssl_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_ssl_module.html
  - title: "nginx: Module ngx_stream_pass_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_pass_module.html
  - title: "nginx: Module ngx_stream_proxy_protocol_vendor_module (NGINX Plus)"
    url: https://nginx.org/en/docs/stream/ngx_stream_proxy_protocol_vendor_module.html
  - title: "nginx: Module ngx_http_proxy_protocol_vendor_module (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_protocol_vendor_module.html
  - title: "nginx source: ngx_proxy_protocol.c (what nginx writes and reads)"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_proxy_protocol.c
  - title: "AWS: Edit target group attributes for your Network Load Balancer (proxy protocol v2)"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/network/edit-target-group-attributes.html
---

## One line before the data

[The first lesson](how-stream-works) showed that a back end behind a stream proxy sees nginx's address, because there are two TCP connections. HTTP proxies fix this with a header such as `X-Forwarded-For`, but a TCP proxy cannot add a header to a protocol it does not parse. The **PROXY protocol** solves it below the application: the proxy sends one header first, before any of the client's bytes, saying who the client was, and the receiver strips it off and passes the rest to the application.

Willy Tarreau of HAProxy Technologies wrote it in 2010 for HAProxy, and published [the specification](https://www.haproxy.org/download/1.8/doc/proxy-protocol.txt) so that anyone could implement it; nginx, Envoy, Traefik, Apache httpd, Postfix, Varnish and the cloud load balancers all speak it now. It has two versions:

- **Version 1** is one line of text: `PROXY TCP4 <source address> <destination address> <source port> <destination port>\r\n`, at most 107 bytes, or `PROXY UNKNOWN\r\n`.
- **Version 2** is binary: a fixed 12-byte signature (`\x0D\x0A\x0D\x0A\x00\x0D\x0A\x51\x55\x49\x54\x0A`), a byte with the version and the command (`PROXY`, or `LOCAL` for the proxy's own health checks), the address family, a length, the addresses, and then optional **TLVs** (type, length, value) with extra facts such as the TLS server name.

The spec insists the receiver must be told to expect the header and must not guess: "the receiver must be configured to only receive the protocol" and to refuse a connection without it. Otherwise any client could send a header claiming any address.

## Sending it

Start the echo servers, which show exactly what they receive, and add the stream include:

```console runnable
$ nlab tcp 1
tcp1 on tcp://127.0.0.1:9101

$ grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
```

```sh runnable
sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
stream {
    server {
        listen         127.0.0.1:8093;
        proxy_pass     127.0.0.1:9101;
        proxy_protocol on;
    }
}
EOF
```

[`proxy_protocol on;`](https://nginx.org/en/docs/stream/ngx_stream_proxy_module.html#proxy_protocol) (since 1.9.2, `off` by default, in `stream` or `server`) "enables version 1 of the PROXY protocol (text format)" on the connection to the back end. A client from 127.0.0.7 makes the addresses easy to tell apart:

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until ss -Hltn 'sport = :8093' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; printf 'hello\n' | nc -s 127.0.0.7 -q 1 -w 5 127.0.0.1 8093 | cat -v
tcp1: PROXY TCP4 127.0.0.7 127.0.0.1 41672 8093^M
tcp1: hello
```
<!-- capture: the header line with the client's port, and the ^M of its carriage return -->

- The echo server received two lines and sent both back. The first is nginx's header: `TCP4`, the client's address `127.0.0.7`, the address it connected to `127.0.0.1` (nginx's listener), the client's port, and the port it connected to, `8093`.
- **`^M`** is `cat -v` showing the `\r` before the header's `\n`: version 1 lines end with CRLF.
- Then the client's own `hello`.

`tcp1` is not a PROXY-aware server, so it echoed the header as data. That is what happens to any back end that is not told to expect the header: an SSH server would reject the connection, a database would fail to parse its first packet. Turn the header on only towards servers that read it.

Since 1.31.4 ("Feature: the \"proxy_protocol\" directive in the stream and mail modules now supports the PROXY protocol version 2."), the value `v2` sends the binary form:

```console runnable
$ sudo sed -i 's/proxy_protocol on;/proxy_protocol v2;/' /etc/nginx/stream.conf; sudo nginx -t -q && sudo nginx -s reload; sleep 1; printf 'hello\n' | nc -s 127.0.0.7 -q 1 -w 5 127.0.0.1 8093
tcp1: PROXY v2 PROXY TCP4 127.0.0.7:41690 -> 127.0.0.1:8093
tcp1: hello
```
<!-- capture: the echo server's decoded v2 line -->

The echo server decodes a version 2 header instead of echoing binary: version 2, command `PROXY`, family `TCP4`, and the two endpoints. Choose the version the receiver expects: AWS's Network Load Balancer, for one, sends only version 2 (its target group attribute `proxy_protocol_v2.enabled`), so nginx behind an NLB must accept version 2, which it has done on `listen ... proxy_protocol` since 1.13.11.

## Receiving it

The receiving side is a `listen` parameter. A second stream server shows what it reads, with the first one in front of it:

```sh runnable
sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
stream {
    server {
        listen         127.0.0.1:8093;
        proxy_pass     127.0.0.1:8094;
        proxy_protocol on;
    }

    server {
        listen 127.0.0.1:8094 proxy_protocol;
        return "remote $remote_addr:$remote_port, header $proxy_protocol_addr:$proxy_protocol_port to $proxy_protocol_server_addr:$proxy_protocol_server_port\n";
    }
}
EOF
```

- **`listen 127.0.0.1:8094 proxy_protocol;`** (1.11.4): every connection on this socket must begin with a PROXY header, version 1 or 2. nginx reads it before any phase runs and keeps it in variables.
- **`$proxy_protocol_addr`** and **`$proxy_protocol_port`** (1.11.4) are the client's address and port from the header; **`$proxy_protocol_server_addr`** and **`$proxy_protocol_server_port`** (1.17.6) are the address and port the client connected to.
- `return` sends them back, so the client sees what the receiver read.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until ss -Hltn 'sport = :8094' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; nc -s 127.0.0.7 -q 1 -w 5 127.0.0.1 8093 < /dev/null
remote 127.0.0.1:52916, header 127.0.0.7:41702 to 127.0.0.1:8093
```
<!-- capture: the front's address in remote, the client's in header -->

`$remote_addr` is still the front proxy's connection (`127.0.0.1` and a port nginx picked); the header carries the client, `127.0.0.7`, and the front's listener, `8093`. The variables are enough to log the client, but every module that reads `$remote_addr` (access rules, `limit_conn`, `geo`, `hash $remote_addr`) still sees the proxy.

### set_real_ip_from makes it the client address

The stream [realip module](https://nginx.org/en/docs/stream/ngx_stream_realip_module.html) (1.11.4) changes "the client address and port to the ones sent in the PROXY protocol header", in the post-accept phase, the first of all. [`set_real_ip_from`](https://nginx.org/en/docs/stream/ngx_stream_realip_module.html#set_real_ip_from) `address | CIDR | unix:;` (in `stream` or `server`, no default) lists who is trusted to send it; `unix:` trusts every UNIX-domain socket. The original values move to `$realip_remote_addr` and `$realip_remote_port`.

Trust has to be narrow. On this machine every client and the front proxy all connect from 127.0.0.x, so trusting 127.0.0.1 would trust anyone who can type a header. Give the front its own source address with `proxy_bind` (lesson 2) and trust only that:

```sh runnable
sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
stream {
    server {
        listen         127.0.0.1:8093;
        proxy_pass     127.0.0.1:8094;
        proxy_protocol on;
        proxy_bind     127.0.0.2;
    }

    server {
        listen           127.0.0.1:8094 proxy_protocol;
        set_real_ip_from 127.0.0.2;
        return "remote $remote_addr, header $proxy_protocol_addr, connection from $realip_remote_addr\n";
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; sleep 1; nc -s 127.0.0.7 -q 1 -w 5 127.0.0.1 8093 < /dev/null
remote 127.0.0.7, header 127.0.0.7, connection from 127.0.0.2
```

Now `$remote_addr` is the client, `127.0.0.7`, for every module of this server, and `$realip_remote_addr` keeps the front proxy's `127.0.0.2`. A client that skips the front and types its own header straight into 8094:

```console runnable
$ printf 'PROXY TCP4 192.0.2.66 127.0.0.1 40000 8094\r\n' | nc -q 1 -w 5 127.0.0.1 8094
remote 127.0.0.1, header 192.0.2.66, connection from 127.0.0.1
```

- The header was read, so `$proxy_protocol_addr` says whatever the client typed, `192.0.2.66`: never log it as fact, and never base a decision on it.
- `$remote_addr` stayed `127.0.0.1`: the connection did not come from 127.0.0.2, so the header was not trusted.
- Had the trust list been `127.0.0.1` or `127.0.0.0/8`, the forged address would have become `$remote_addr`. Keep the list to the proxies' own addresses, and firewall a `proxy_protocol` port so that only they can reach it.

A client that sends no header at all is refused:

```console runnable
$ printf 'hello\n' | nc -q 1 -w 5 127.0.0.1 8094; grep 'broken header' /var/log/nginx/error.log | tail -n 1
2026/11/16 11:20:41 [error] 2502#2502: *31 broken header: "hello" while reading PROXY protocol, client: 127.0.0.1, server: 127.0.0.1:8094
```
<!-- capture: the broken header line and its fields -->

nginx expected a header, found `hello`, logged up to the first line break, and closed the connection (status 400 in a stream log). A client that connects and sends nothing waits [`proxy_protocol_timeout`](https://nginx.org/en/docs/stream/ngx_stream_core_module.html#proxy_protocol_timeout) (default `30s`, since 1.11.4), the time allowed for "reading the PROXY protocol header to complete", and is then closed.

### TLVs, and the cloud's

A version 2 header may carry TLVs, and since 1.23.2 nginx reads them into `$proxy_protocol_tlv_NAME` variables, in stream and in http. The name is a type name or the type number in hex: `$proxy_protocol_tlv_alpn` or `$proxy_protocol_tlv_0x01`, `$proxy_protocol_tlv_authority` (`0x02`, the server name the client asked for), `$proxy_protocol_tlv_unique_id` (`0x05`), `$proxy_protocol_tlv_netns` (`0x30`); and, prefixed `ssl_`, the TLS facts: `$proxy_protocol_tlv_ssl_version` (`0x21`), `_ssl_cn` (`0x22`), `_ssl_cipher` (`0x23`), `_ssl_sig_alg` (`0x24`), `_ssl_key_alg` (`0x25`) and `_ssl_verify` (zero when the client's certificate was verified). TLS termination below sends some.

Cloud load balancers put their own facts in vendor TLVs. The NGINX Plus modules [`ngx_stream_proxy_protocol_vendor_module`](https://nginx.org/en/docs/stream/ngx_stream_proxy_protocol_vendor_module.html) and its [http twin](https://nginx.org/en/docs/http/ngx_http_proxy_protocol_vendor_module.html) (both 1.23.3, NGINX Plus only) decode three: `$proxy_protocol_tlv_aws_vpce_id` (the AWS VPC endpoint ID), `$proxy_protocol_tlv_azure_pel_id` (the Azure private endpoint LinkID) and `$proxy_protocol_tlv_gcp_conn_id` (the Google Cloud Private Service Connect connection ID). Open-source nginx reads the same TLVs raw, by number: AWS uses type `0xEA`, whose value is a one-byte subtype (`0x01` for the VPC endpoint ID) followed by the ID, so `$proxy_protocol_tlv_0xea` holds the ID behind one extra byte, which a regex `map` can strip.

On the http side, the same header is read with `listen 80 proxy_protocol;`, and `real_ip_header proxy_protocol;` with `set_real_ip_from` makes it `$remote_addr`, as [[reverse-proxy-basics]] showed; `$proxy_protocol_addr` and the TLV variables exist there too.

## TLS termination in stream

So far nginx has passed TLS through untouched. A stream server can also **terminate** it, with its own certificate, and proxy the decrypted bytes: TLS in front of a database or a message broker that has none, or one certificate store for many TCP services. The `listen` parameter is `ssl`, and the certificate directives are the http ones ([[tls-in-nginx]]), in the [stream ssl module](https://nginx.org/en/docs/stream/ngx_stream_ssl_module.html). The back end here is the lab's application on TLS, so nginx re-encrypts:

```console runnable
$ nlab cert example.test; nlab backends --tls 1
/home/learner/lab/certs/example.test.crt and example.test.key for example.test, signed by the lab CA /etc/nlab/ca/ca.crt
app1 on https://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
stream {
    log_format tls '$remote_addr [$time_local] $status "$ssl_server_name" '
                   '$ssl_protocol $ssl_cipher "$ssl_alpn_protocol" "$upstream_addr"';
    access_log /var/log/nginx/stream-tls.log tls;

    server {
        listen                127.0.0.1:8096 ssl;
        ssl_certificate       /home/learner/lab/certs/example.test.crt;
        ssl_certificate_key   /home/learner/lab/certs/example.test.key;
        ssl_alpn              http/1.1;
        ssl_handshake_timeout 10s;

        proxy_pass                    127.0.0.1:8081;
        proxy_ssl                     on;
        proxy_ssl_verify              on;
        proxy_ssl_trusted_certificate /etc/nlab/ca/ca.crt;
        proxy_ssl_name                backend.test;
        proxy_ssl_server_name         on;
    }
}
EOF
```

- **`listen ... ssl`** makes nginx do the handshake with **`ssl_certificate`** and **`ssl_certificate_key`**, here `example.test`'s.
- **`ssl_alpn http/1.1;`** (1.21.4) lists the ALPN protocols this server accepts. The docs: "One of the protocols must be negotiated if the client uses ALPN". A client offering only `h2` is refused, so list what the back end really speaks; without `ssl_alpn`, nginx negotiates no ALPN at all.
- **`ssl_handshake_timeout 10s;`** (default `60s`): a client that connects and never finishes its handshake is closed after this long.
- **`proxy_ssl on;`** opens TLS to the back end, and **`proxy_ssl_verify on`** with the lab CA in **`proxy_ssl_trusted_certificate`** checks its certificate; **`proxy_ssl_name backend.test`** is the name checked (one the back end's certificate holds) and **`proxy_ssl_server_name on`** sends it as SNI. [[mutual-tls-and-upstream-tls]] went through this whole family in http and stream; it is the same here.
- **`$ssl_server_name`**, **`$ssl_protocol`**, **`$ssl_cipher`** and **`$ssl_alpn_protocol`** are the stream ssl module's variables for the client's connection.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until ss -Hltn 'sport = :8096' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://example.test:8096/ | jq -c '{app, path}'
{"app":"app1","path":"/"}
```

curl spoke HTTP over TLS to nginx's stream server; nginx decrypted it, encrypted it again towards app1, and passed the answer back. It did not parse the HTTP at all. The client saw nginx's certificate, and the back end has a different one:

```console runnable
$ openssl s_client -connect 127.0.0.1:8096 -servername example.test -alpn h2,http/1.1 < /dev/null 2>/dev/null | grep -E '^(subject|ALPN protocol)'; tail -n 1 /var/log/nginx/stream-tls.log
subject=CN=example.test
ALPN protocol: http/1.1
127.0.0.1 [16/Nov/2026:11:31:02 +0000] 200 "example.test" TLSv1.3 TLS_AES_256_GCM_SHA384 "http/1.1" "127.0.0.1:8081"
```
<!-- capture: the subject and ALPN lines from s_client, and the TLS log line; the cipher depends on the OpenSSL build -->

- `subject=CN=example.test` is nginx's certificate; app1's is `CN=localhost` ([[mutual-tls-and-upstream-tls]] showed it). With `ssl_preread` ([the previous lesson](ssl-preread-and-sni-routing)) the client would have seen the back end's.
- **`ALPN protocol: http/1.1`**: the client offered `h2,http/1.1`, and `ssl_alpn` allowed only `http/1.1`.
- The log line is s_client's session: the SNI, TLS 1.3, the cipher, the ALPN result, and the back end.

The back end's side has its own knobs: `proxy_ssl_alpn` (1.31.0) offers ALPN protocols to the back end ("`proxy_ssl_alpn h2 http/1.1;`"), for a TLS back end that chooses its protocol by ALPN, and the rest of the `proxy_ssl_` family (protocols, ciphers, client certificates, session reuse) is listed on the [proxy module's page](https://nginx.org/en/docs/stream/ngx_stream_proxy_module.html#proxy_ssl). Server-side features from http work in stream too: session caches and tickets, client certificates with `ssl_verify_client`, OCSP stapling (in stream since 1.27.2), and `ssl_reject_handshake`. Since 1.25.5, a terminating stream server also picks its virtual server by the handshake's SNI, so several `server_name`s can share a port, each with its own certificate.

### TLS facts in a version 2 header

When the client's connection is TLS and the stream server sends `proxy_protocol v2`, nginx adds TLVs for what the handshake established: the server name (`authority`), the negotiated ALPN, and an `ssl` group with the TLS version, cipher and, for a client certificate, its subject's CN. A receiver can use them without doing TLS itself. Add a TLS front on 8097 that sends version 2 to a receiver on 8095:

```sh runnable
sudo sed -i '$d' /etc/nginx/stream.conf
sudo tee -a /etc/nginx/stream.conf > /dev/null <<'EOF'

    server {
        listen              127.0.0.1:8097 ssl;
        ssl_certificate     /home/learner/lab/certs/example.test.crt;
        ssl_certificate_key /home/learner/lab/certs/example.test.key;
        ssl_alpn            http/1.1;
        proxy_pass          127.0.0.1:8095;
        proxy_protocol      v2;
    }

    server {
        listen 127.0.0.1:8095 proxy_protocol;
        return "sni $proxy_protocol_tlv_authority, alpn $proxy_protocol_tlv_alpn, $proxy_protocol_tlv_ssl_version $proxy_protocol_tlv_ssl_cipher\n";
    }
}
EOF
```

There can be only one `stream` block (a second one fails `nginx -t` with `"stream" directive is duplicate`), so the new servers go inside it: `sed -i '$d'` deletes the file's last line, the block's closing `}`, and `tee -a` appends the two servers and a new `}`. The server on 8096 stays.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until ss -Hltn 'sport = :8097' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; openssl s_client -quiet -connect 127.0.0.1:8097 -servername example.test -alpn http/1.1 < /dev/null 2>/dev/null
sni example.test, alpn http/1.1, TLSv1.3 TLS_AES_256_GCM_SHA384
```
<!-- capture: the TLVs as the receiver read them; the cipher depends on the OpenSSL build -->

`-quiet` makes `s_client` print only what the server sends. The receiver on 8095 never saw TLS: the name, ALPN, version and cipher came in the header. A plain-TCP client (no TLS on the front) gets a version 2 header with no such TLVs, and the variables are empty.

## pass: one connection, handed over

[`pass`](https://nginx.org/en/docs/stream/ngx_stream_pass_module.html) `address;` (1.25.5, in `server`) "allows passing the accepted connection directly to any configured listening socket in http, stream, mail, and other similar modules". The address is an IP and port, `unix:/path`, or a variable; it must be a socket this nginx listens on. The docs' example terminates TLS in stream and passes the connection to an http server, which then reads plain HTTP:

```sh runnable
sudo sed -i '$d' /etc/nginx/stream.conf
sudo tee -a /etc/nginx/stream.conf > /dev/null <<'EOF'

    server {
        listen              127.0.0.1:8098 ssl;
        ssl_certificate     /home/learner/lab/certs/example.test.crt;
        ssl_certificate_key /home/learner/lab/certs/example.test.key;
        pass                127.0.0.1:80;
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until ss -Hltn 'sport = :8098' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://example.test:8098/ | grep -o '<title>.*</title>'; tail -n 1 /var/log/nginx/access.log | cut -d' ' -f1,6-10
<title>Welcome to nginx!</title>
127.0.0.1 "GET / HTTP/1.1" 200 615
```
<!-- capture: the welcome page title, and the http access log line for it -->

- The stock http server on port 80 (`listen 80;`, which matches `127.0.0.1:80`) answered over HTTPS: the stream module did the TLS, and the http module read the decrypted request from the same connection.
- `cut -d' ' -f1,6-10` keeps the client address, the request, the status and the size from the `main` log line: the http module logged it like any request.

No second connection is made, so the http server sees the real client address and port, as the SNI router showed in [the previous lesson](ssl-preread-and-sni-routing). `pass` takes TCP only ("cannot pass udp connection", in the source), and only a connection whose bytes nobody has consumed yet: after TLS termination, or after a preread phase that only peeked. With the PROXY protocol, "the header is read before the connection is passed, so the proxy_protocol parameter should be specified on the listening socket of the original server", together with `set_real_ip_from` there.

`pass` versus `proxy_pass`:

| | `proxy_pass` | `pass` |
| --- | --- | --- |
| Target | Any address, an upstream group | A listening socket of this nginx |
| Connections | A second one, from nginx | The same one |
| Client address at the target | nginx's own, unless PROXY protocol | The client's |
| Balancing, retries, timeouts | Yes | No |
| UDP | Yes | No |

```mistakes
- **`proxy_protocol on` towards a back end that does not expect it.** The header arrives as data and breaks the protocol.
- **`listen ... proxy_protocol` facing clients directly.** Every client without a header gets `broken header`; only proxies that send it belong in front.
- **Trusting a wide range in `set_real_ip_from`.** Anyone in it can claim any address; trust the proxies' own addresses and firewall the port.
- **Logging `$proxy_protocol_addr` as the client.** On an untrusted connection it is whatever was typed.
- **Sending a version the receiver does not read.** nginx's `listen ... proxy_protocol` reads both versions, but other software may read only one: match `proxy_protocol on` or `v2` to the receiver. An AWS NLB sends version 2 only.
- **An `ssl_alpn` list the clients do not offer.** A client that uses ALPN and shares no protocol with the list is refused in the handshake.
- **`pass` to an address nginx does not listen on.** The log says `port not found` and the connection is closed.
```

## Practice

```quiz
id: pp-why
question: "What problem does the PROXY protocol solve?"
options:
  - text: "A TCP proxy's back end sees the proxy's address, and the proxy cannot add a header to a protocol it does not parse"
    correct: true
  - "TLS cannot be proxied without it"
  - "UDP datagrams lose their source port"
  - "nginx cannot balance TCP without it"
explain: "One header before the data carries the client's address and port to the back end."
```

```quiz
id: pp-v1
question: "nginx sends `PROXY TCP4 192.0.2.10 192.0.2.1 50012 443\\r\\n` to a back end. What is 443?"
options:
  - "The client's port"
  - text: "The port the client connected to on the proxy"
    correct: true
  - "The back end's port"
  - "The PROXY protocol version"
explain: "Source address, destination address, source port, destination port: the destination is the proxy's listener."
```

```quiz
id: pp-trust
question: "A stream server has `listen 8094 proxy_protocol;` and `set_real_ip_from 10.0.0.0/8;`. A client at 10.1.2.3 connects directly and sends `PROXY TCP4 192.0.2.66 ...`. What is `$remote_addr`?"
options:
  - text: "192.0.2.66: the connection comes from a trusted range, so its header is believed"
    correct: true
  - "10.1.2.3, because the header was typed by hand"
  - "Empty"
  - "nginx refuses the connection as spoofed"
explain: "nginx cannot tell a typed header from a proxy's; trust only the proxies' own addresses."
```

```quiz
id: pp-nlb
question: "nginx sits behind an AWS Network Load Balancer with proxy protocol enabled on the target group. What must nginx's listen have?"
options:
  - text: "`proxy_protocol`, which reads version 2 (since 1.13.11) as well as version 1"
    correct: true
  - "`proxy_protocol v2`, as a listen parameter"
  - "Nothing; the NLB rewrites the source address"
  - "`ssl_preread on`"
explain: "The NLB sends version 2 only; the listen parameter detects either version. v2 is a value of the proxy_protocol directive, for sending."
```

```quiz
id: pp-alpn
question: "A stream server terminates TLS with `ssl_alpn http/1.1;`. A client offers ALPN `h2` only. What happens?"
options:
  - "nginx negotiates h2 anyway"
  - text: "The handshake fails: one of the listed protocols must be negotiated if the client uses ALPN"
    correct: true
  - "The connection goes through with no ALPN"
  - "nginx falls back to TLS passthrough"
explain: "List the protocols the back end really speaks; a client without ALPN is unaffected."
```

```quiz
id: pp-pass
question: "Which of these can `pass` do?"
options:
  - text: "Hand a TLS connection terminated in stream to an http listener of the same nginx"
    correct: true
  - text: "Keep the client's real address at the target without any header"
    correct: true
  - text: "Balance connections over three back ends"
    why: "pass names one listening socket; balancing is proxy_pass's."
  - text: "Pass UDP datagrams to another listener"
    why: "The source refuses: cannot pass udp connection."
explain: "pass moves the same connection to another listener in the same nginx."
```

```quiz
id: pp-vendor
question: "How does open-source nginx read the AWS VPC endpoint ID from a PROXY v2 header?"
options:
  - "With `$proxy_protocol_tlv_aws_vpce_id`"
  - text: "With `$proxy_protocol_tlv_0xea`, the raw TLV, whose first byte is a subtype"
    correct: true
  - "It cannot; TLVs are NGINX Plus only"
  - "With `real_ip_header proxy_protocol`"
explain: "The named vendor variables come from the NGINX Plus vendor modules; the numbered form is open source since 1.23.2."
```

```task
id: pp-chain
title: Carry the client address through two proxies
goal: |
  `nginx.conf` includes `/etc/nginx/stream.conf` (the setup makes sure). Write `/etc/nginx/stream.conf` with two stream servers:

  - a **receiver** on 127.0.0.1:8099 that only accepts connections that start with a PROXY protocol header, trusts headers only from 127.0.0.2, and answers `client ` followed by the client address it ends up with and a newline;
  - a **front** on 127.0.0.1:8098 that proxies to the receiver, sends it the PROXY protocol (version 1 or 2), and connects from 127.0.0.2.

  A client from 127.0.0.9 that connects to the front must get `client 127.0.0.9`. Reload.
setup: |
  grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
  [ -f /etc/nginx/stream.conf ] || printf 'stream {\n}\n' | sudo tee /etc/nginx/stream.conf > /dev/null
  sudo nginx -t -q && sudo nginx -s reload
hints:
  - "Receiver: `listen 127.0.0.1:8099 proxy_protocol;`, `set_real_ip_from 127.0.0.2;` and `return \"client $remote_addr\\n\";`."
  - "Front: `proxy_pass 127.0.0.1:8099;`, `proxy_protocol on;` and `proxy_bind 127.0.0.2;`."
checks:
  - name: a client from 127.0.0.9 is seen as 127.0.0.9 through the front
    run: nc -s 127.0.0.9 -q 1 -w 5 127.0.0.1 8098 < /dev/null 2>&1 | head -n 1
    expect: "client 127.0.0.9"
    within: 30
  - name: a header typed straight into the receiver from 127.0.0.1 is not trusted
    run: printf 'PROXY TCP4 192.0.2.66 127.0.0.1 40000 8099\r\n' | nc -q 1 -w 5 127.0.0.1 8099 2>&1 | head -n 1
    expect: "client 127.0.0.1"
  - name: a client without a header gets nothing from the receiver
    run: |
      echo "bytes: $(printf 'hello\n' | nc -q 1 -w 5 127.0.0.1 8099 2>/dev/null | wc -c | tr -d ' ')"
    expect: "bytes: 0"
solution: |
  sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
  stream {
      server {
          listen         127.0.0.1:8098;
          proxy_pass     127.0.0.1:8099;
          proxy_protocol on;
          proxy_bind     127.0.0.2;
      }

      server {
          listen           127.0.0.1:8099 proxy_protocol;
          set_real_ip_from 127.0.0.2;
          return "client $remote_addr\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: pp-terminate
title: TLS in front of a plain TCP service
goal: |
  The setup starts the TCP echo servers tcp1 and tcp2 (tcp2 on 127.0.0.1:9102, a plain-text service with no TLS), makes a lab certificate for `example.test` in `/home/learner/lab/certs/`, and makes sure `nginx.conf` includes `/etc/nginx/stream.conf`. Write `/etc/nginx/stream.conf` with a stream server on 127.0.0.1:8095 that terminates TLS with that certificate and proxies the decrypted bytes to tcp2. Clients must finish their TLS handshake within 15 seconds. Reload.
setup: |
  nlab tcp 2 > /dev/null
  [ -s /home/learner/lab/certs/example.test.crt ] && [ -s /home/learner/lab/certs/example.test.key ] || nlab cert example.test > /dev/null 2>&1
  grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
  [ -f /etc/nginx/stream.conf ] || printf 'stream {\n}\n' | sudo tee /etc/nginx/stream.conf > /dev/null
  sudo nginx -t -q && sudo nginx -s reload
hints:
  - "`listen 127.0.0.1:8095 ssl;` with `ssl_certificate` and `ssl_certificate_key` pointing at `/home/learner/lab/certs/example.test.crt` and `.key`."
  - "`proxy_pass 127.0.0.1:9102;` and `ssl_handshake_timeout 15s;`. Test it with `printf 'hi\\n' | openssl s_client -quiet -connect 127.0.0.1:8095 -servername example.test`."
checks:
  - name: A line sent over TLS to 8095 comes back from tcp2
    run: printf 'hello over tls\n' | timeout 5 openssl s_client -quiet -connect 127.0.0.1:8095 -servername example.test 2>&1 | grep -m 1 -e '^tcp' -e 'rror' -e 'refused' || echo "no answer from 127.0.0.1:8095"
    expect: "tcp2: hello over tls"
    within: 30
  - name: the client sees the example.test certificate
    run: openssl s_client -connect 127.0.0.1:8095 -servername example.test < /dev/null 2>/dev/null | openssl x509 -noout -subject 2>&1
    expect: "subject=CN=example.test"
  - name: the handshake timeout is 15 s
    run: sudo nginx -T 2>/dev/null | grep -Eq '^\s*ssl_handshake_timeout\s+15s;' && echo set || echo "no ssl_handshake_timeout 15s;"
    expect: "set"
solution: |
  sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
  stream {
      server {
          listen                127.0.0.1:8095 ssl;
          ssl_certificate       /home/learner/lab/certs/example.test.crt;
          ssl_certificate_key   /home/learner/lab/certs/example.test.key;
          ssl_handshake_timeout 15s;
          proxy_pass            127.0.0.1:9102;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
