---
id: ssl-preread-and-sni-routing
title: "ssl_preread and SNI routing"
summary: "Route TLS connections by the name the client asks for without decrypting them: ssl_preread reads the ClientHello in the preread phase, a map turns the SNI into a back end, and the back end's own certificate goes through untouched. Fall back to plain TCP on the same port, route on ALPN, replace the map with stream virtual servers (server_name since 1.25.5), hand connections to local http servers with pass so they keep the client's address, and learn what the preread phase costs a protocol where the server speaks first."
minutes: 40
objectives:
  - "Read the SNI, ALPN list and TLS version of a connection with `ssl_preread` without terminating TLS"
  - "Route TLS passthrough connections by name with a `map` and `proxy_pass`"
  - "Serve TLS and a plain TCP protocol on one port by routing on `$ssl_preread_protocol`"
  - "Route by name with stream virtual servers (`server_name`, since 1.25.5) and explain which directives come from the default server"
  - "Explain `preread_buffer_size` and `preread_timeout`, and why server-speaks-first protocols must not go through preread"
  - "Name the NGINX Plus MQTT modules and the open-source alternative"
sources:
  - title: "nginx: Module ngx_stream_ssl_preread_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_ssl_preread_module.html
  - title: "nginx: Module ngx_stream_core_module (server_name, preread)"
    url: https://nginx.org/en/docs/stream/ngx_stream_core_module.html
  - title: "nginx: Module ngx_stream_pass_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_pass_module.html
  - title: "nginx: Module ngx_stream_mqtt_preread_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_mqtt_preread_module.html
  - title: "nginx: Module ngx_stream_mqtt_filter_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_mqtt_filter_module.html
  - title: "nginx: TCP and UDP load balancing, how nginx processes a TCP/UDP session"
    url: https://nginx.org/en/docs/stream/stream_processing.html
  - title: "nginx source: ngx_stream_ssl_preread_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/stream/ngx_stream_ssl_preread_module.c
  - title: "RFC 6066: TLS extensions (Server Name Indication)"
    url: https://www.rfc-editor.org/rfc/rfc6066
resources:
  - title: "RFC 7301: TLS Application-Layer Protocol Negotiation"
    url: https://www.rfc-editor.org/rfc/rfc7301
    kind: spec
    note: What the ALPN list in a ClientHello means.
---

## Reading a ClientHello without decrypting it

A TLS connection starts with the client's **ClientHello**, sent in the clear: the TLS versions it supports, its cipher suites, and two extensions that matter for routing. **SNI** (Server Name Indication, [RFC 6066](https://www.rfc-editor.org/rfc/rfc6066)) is the host name the client wants, and **ALPN** is the list of application protocols it can speak (`h2`, `http/1.1`, ...). Everything after the handshake is encrypted.

[`ssl_preread`](https://nginx.org/en/docs/stream/ngx_stream_ssl_preread_module.html) (1.11.5) "allows extracting information from the ClientHello message without terminating SSL/TLS". In the preread phase it reads the client's first bytes, parses the ClientHello, and sets three variables:

| Variable | Holds | Since |
| --- | --- | --- |
| `$ssl_preread_server_name` | "server name requested through SNI" | 1.11.5 |
| `$ssl_preread_alpn_protocols` | "list of protocols advertised by the client through ALPN", comma-separated | 1.13.10 |
| `$ssl_preread_protocol` | "the highest SSL protocol version supported by the client", such as `TLSv1.3`; empty when the bytes are not TLS | 1.15.2 |

nginx then proxies the whole connection, ClientHello included, to whatever back end those values chose. The back end does the handshake with its own certificate, and nginx never holds a key. That is **TLS passthrough**: end-to-end encryption, routing by name, and a proxy that cannot read the traffic, which is also why it cannot add headers, log URLs or cache anything.

## Two TLS sites behind one port

Two certificates and two http servers, each answering on its own port with TLS:

```console runnable
$ nlab cert www.example.test; nlab cert api.example.test
/home/learner/lab/certs/www.example.test.crt and www.example.test.key for www.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
/home/learner/lab/certs/api.example.test.crt and api.example.test.key for api.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```

```sh runnable
sudo tee /etc/nginx/conf.d/tls-sites.conf > /dev/null <<'EOF'
server {
    listen              127.0.0.1:8095 ssl;
    server_name         www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
    default_type        text/plain;
    return 200 "www over TLS, client $remote_addr\n";
}

server {
    listen              127.0.0.1:8096 ssl;
    server_name         api.example.test;
    ssl_certificate     /home/learner/lab/certs/api.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/api.example.test.key;
    default_type        text/plain;
    return 200 "api over TLS, client $remote_addr\n";
}
EOF
```

These are ordinary http servers from [[tls-in-nginx]]: each has its own port, certificate and key, and answers every request with one line naming the site and the client address it sees. In a real deployment they would be separate machines or containers, each holding its own key. Now the router, listening on 443:

```console runnable
$ grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
```

```sh runnable
sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
stream {
    log_format sni '$remote_addr [$time_local] $status "$ssl_preread_server_name" '
                   '"$ssl_preread_protocol" "$ssl_preread_alpn_protocols" "$upstream_addr"';
    access_log /var/log/nginx/sni.log sni;

    map $ssl_preread_server_name $tls_backend {
        www.example.test  127.0.0.1:8095;
        api.example.test  127.0.0.1:8096;
        default           127.0.0.1:8095;
    }

    server {
        listen      443;
        ssl_preread on;
        proxy_pass  $tls_backend;
    }
}
EOF
```

- **`ssl_preread on;`** (default `off`, in `stream` or `server`) "Enables extracting information from the ClientHello message at the preread phase."
- **`map $ssl_preread_server_name $tls_backend`** is the stream `map` ([[variables-and-maps]] taught the http one; this one works the same): each name gives an address and port, and `default` catches a client with no SNI or an unknown name.
- **`proxy_pass $tls_backend;`** takes the address from the variable per session. An IP address and port need no resolver; a host name would need a `resolver`, and the name of a stream `upstream` group would pick that group.
- **`listen 443;`** with no `ssl`: nginx does not terminate TLS here, it only looks.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until ss -Hltn 'sport = :443' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://www.example.test/; curl -sS -m 10 https://api.example.test/
www over TLS, client 127.0.0.1
api over TLS, client 127.0.0.1
```

`curl` verified each server's certificate against the lab CA, so each connection reached the server holding that name's key. The stream router shows only what it could see in the clear:

```console runnable
$ tail -n 2 /var/log/nginx/sni.log
127.0.0.1 [16/Nov/2026:11:02:10 +0000] 200 "www.example.test" "TLSv1.3" "h2,http/1.1" "127.0.0.1:8095"
127.0.0.1 [16/Nov/2026:11:02:10 +0000] 200 "api.example.test" "TLSv1.3" "h2,http/1.1" "127.0.0.1:8096"
```
<!-- capture: the SNI, TLS version and curl's ALPN list for each, and the port each went to -->

- `"www.example.test"`: the SNI from curl's ClientHello.
- `"TLSv1.3"`: the highest version curl offered.
- `"h2,http/1.1"`: curl offers HTTP/2 and HTTP/1.1. The http servers on 8095 and 8096 have no `http2 on`, so they picked `http/1.1` during the handshake, which nginx's stream side never sees.

`openssl s_client` shows whose certificate a name gets:

```console runnable
$ openssl s_client -connect 127.0.0.1:443 -servername api.example.test < /dev/null 2>/dev/null | openssl x509 -noout -subject
subject=CN=api.example.test
```

- **`-connect 127.0.0.1:443`** goes to the router; **`-servername`** puts that name in the SNI; `< /dev/null` ends the session after the handshake, and `2>/dev/null` hides the handshake chatter.
- `openssl x509 -noout -subject` reads the certificate from what `s_client` printed: `api.example.test`'s, from the server on 8096.

### What the back end sees

The http servers said `client 127.0.0.1`, which looks right only because curl ran on the same machine. Ask from another address:

```console runnable
$ curl -sS -m 10 --interface 127.0.0.5 https://www.example.test/
www over TLS, client 127.0.0.1
```

`--interface 127.0.0.5` makes curl connect from that address, but the http server still sees `127.0.0.1`: its client is the stream proxy's own connection, as in [the first lesson](how-stream-works). Two fixes come below and in [the next lesson](proxy-protocol-tls-and-pass): `pass`, which hands the very same connection to a local http server, and the PROXY protocol, which carries the address to a remote one.

## TLS and something else on one port

`$ssl_preread_protocol` is empty when the first bytes are not a TLS handshake. The docs' third example uses that to put SSH and HTTPS on one port. Send non-TLS clients to the TCP echo server instead:

```console runnable
$ nlab tcp 1
tcp1 on tcp://127.0.0.1:9101
```

```sh runnable
sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
stream {
    log_format sni '$remote_addr [$time_local] $status "$ssl_preread_server_name" '
                   '"$ssl_preread_protocol" "$ssl_preread_alpn_protocols" "$upstream_addr"';
    access_log /var/log/nginx/sni.log sni;

    map $ssl_preread_server_name $tls_backend {
        www.example.test  127.0.0.1:8095;
        api.example.test  127.0.0.1:8096;
        default           127.0.0.1:8095;
    }

    map $ssl_preread_protocol $backend {
        ""       127.0.0.1:9101;
        default  $tls_backend;
    }

    server {
        listen      443;
        ssl_preread on;
        proxy_pass  $backend;
    }
}
EOF
```

The second `map` is keyed on the protocol: `""` (not TLS) goes to `tcp1`, and anything else takes the value of `$tls_backend`, as a map's value can be another variable.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; sleep 1; printf 'hello\n' | nc -q 1 -w 5 127.0.0.1 443; curl -sS -m 10 https://api.example.test/; tail -n 2 /var/log/nginx/sni.log
tcp1: hello
api over TLS, client 127.0.0.1
127.0.0.1 [16/Nov/2026:11:05:31 +0000] 200 "-" "-" "-" "127.0.0.1:9101"
127.0.0.1 [16/Nov/2026:11:05:31 +0000] 200 "api.example.test" "TLSv1.3" "h2,http/1.1" "127.0.0.1:8096"
```
<!-- capture: the echo and the TLS answer on the same port, and "-" for the three preread variables of the plain session -->

`hello` is not a TLS record (a handshake starts with the byte `0x16`), so the preread variables stayed empty, logged as `-`, and the session went to `tcp1`. The same port served TLS for the next client.

The docs' second example routes on ALPN, which lets one port send HTTP/2 clients one way and, say, XMPP clients another:

```nginx
map $ssl_preread_alpn_protocols $proxy {
    ~\bh2\b           127.0.0.1:8001;
    ~\bhttp/1.1\b     127.0.0.1:8002;
    ~\bxmpp-client\b  127.0.0.1:8003;
}
```

The value is the whole comma-separated list the client offered, so the keys are regular expressions (`~`) with `\b` word boundaries: `~\bh2\b` matches `h2` in `h2,http/1.1` but not inside some longer name. The first matching regex wins, so a client offering both `h2` and `http/1.1` goes to 8001.

## Virtual servers instead of a map (1.25.5)

Since 1.25.5 ("Feature: virtual servers in the stream module."), stream `server` blocks can share an address and port and be told apart by `server_name`, exactly as http servers are. The [core module](https://nginx.org/en/docs/stream/ngx_stream_core_module.html#server) puts it this way: there is "no clear separation between IP-based ... and name-based (based on the TLS Server Name Indication extension (SNI, RFC 6066)) (1.25.5) virtual servers", and "The server is selected by name at the SSL or preread phase": from the handshake when the stream server terminates TLS itself ([next lesson](proxy-protocol-tls-and-pass)), or from `ssl_preread` when it does not.

This version also replaces `proxy_pass` with [`pass`](https://nginx.org/en/docs/stream/ngx_stream_pass_module.html) (1.25.5), which hands the accepted connection to another listening socket of the same nginx, here the two http servers:

```sh runnable
sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
stream {
    log_format sni '$remote_addr [$time_local] $status "$ssl_preread_server_name" '
                   '"$ssl_preread_protocol" "$ssl_preread_alpn_protocols" "$upstream_addr"';
    access_log  /var/log/nginx/sni.log sni;
    ssl_preread on;

    server {
        listen     443 default_server;
        proxy_pass 127.0.0.1:9101;
    }

    server {
        listen      443;
        server_name www.example.test;
        pass        127.0.0.1:8095;
    }

    server {
        listen      443;
        server_name api.example.test *.api.example.test;
        pass        127.0.0.1:8096;
    }
}
EOF
```

- Three servers on port 443. Before 1.25.5, `nginx -t` refused that ("Before version 1.25.5, different servers must listen on different address:port pairs").
- **`default_server`** on the `listen` (1.25.5) marks the server used when no name matches, including clients with no SNI and clients that do not speak TLS at all. Without it, the first server for the address and port is the default.
- **`ssl_preread on;`** at the `stream` level, so every server inherits it. It must at least be on in the default server: until the name is known, the session runs with the default server's configuration, and that is where the preread phase looks for `ssl_preread`.
- **`server_name`** (1.25.5, default `""`) takes the same forms as in http: exact names, `*.api.example.test` wildcards, and `~` regular expressions with captures. The search order is the http one too: the exact name, then the longest wildcard starting with `*`, then the longest ending with `*`, then the first matching regex.
- **`pass 127.0.0.1:8096;`** passes the connection to the socket nginx itself listens on at 127.0.0.1:8096, the http server with `api.example.test`'s certificate, which does the TLS handshake. No second TCP connection is made.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; sleep 1; curl -sS -m 10 --interface 127.0.0.5 https://api.example.test/; curl -sS -m 10 --interface 127.0.0.5 https://www.example.test/; printf 'hello\n' | nc -q 1 -w 5 127.0.0.1 443
api over TLS, client 127.0.0.5
www over TLS, client 127.0.0.5
tcp1: hello
```
<!-- capture: both http servers see 127.0.0.5 through pass; the plain client reaches tcp1 through the default server -->

The http servers now see **`127.0.0.5`**: with `pass` there is only the client's own connection, handed from the stream module to the http module inside one worker. `pass` works after `ssl_preread` because, on Linux, the preread phase only peeks at the bytes (`MSG_PEEK`) and leaves them in the socket for the http server's handshake; the [pass module's source](https://github.com/nginx/nginx/blob/master/src/stream/ngx_stream_pass_module.c) refuses a connection whose bytes were already consumed ("cannot pass connection with preread data"), and refuses UDP. The [next lesson](proxy-protocol-tls-and-pass) uses `pass` after terminating TLS in stream.

Two more knobs come with names: `server_names_hash_bucket_size` (default 32, 64 or 128, by the CPU's cache line) and `server_names_hash_max_size` (512) size the hash of exact and wildcard names, both in the `stream` block, both since 1.25.5. As in http, `nginx -t` asks for a bigger bucket when a long name does not fit.

### What comes from the default server

The docs add a note that matters for security: "Directives processed at earlier phases, such as set_real_ip_from, limit_conn, set, allow, and deny, are taken from the default server for the corresponding address:port pair." Post-accept, pre-access and access all run before the preread phase has read a name, so they cannot depend on it. An `allow`/`deny` list inside the `api.example.test` server is ignored for connections to that name: the default server's rules apply. Put access rules and connection limits on the default server, or check `$ssl_preread_server_name` later in a map that sends unwanted names nowhere.

## The cost of the preread phase

To read a ClientHello, nginx must wait for the client's first bytes, and two directives of the core module bound that wait:

| Directive | Default | Meaning |
| --- | --- | --- |
| `preread_buffer_size size;` | `16k` | The most that preread will read. A ClientHello larger than this (a very long list of cipher suites and extensions, or large post-quantum key shares) fails with `preread buffer full` and status 400 |
| `preread_timeout time;` | `30s` | How long preread waits for the data. When it runs out, the session is **closed with status 200** and never proxied |

That second row is the trap. In protocols where the **server speaks first**, the client connects and waits for a greeting: SMTP, POP3, IMAP, FTP, MySQL, many databases and game servers. Behind `ssl_preread`, the client waits for the server, nginx waits for the client, and after `preread_timeout` nginx hangs up. Watch it with a short timeout:

```console runnable
$ sudo sed -i 's/^    ssl_preread on;$/    ssl_preread on;\n    preread_timeout 3s;/' /etc/nginx/stream.conf; sudo nginx -t -q && sudo nginx -s reload; sleep 1; time nc -w 10 127.0.0.1 443 < /dev/null; tail -n 1 /var/log/nginx/sni.log

real	0m3.004s
user	0m0.000s
sys	0m0.002s
127.0.0.1 [16/Nov/2026:11:08:40 +0000] 200 "-" "-" "-" "-"
```
<!-- capture: about 3 s, status 200, no upstream -->

- `nc -w 10 ... < /dev/null` connects and sends nothing, like a client waiting for a greeting; `-w 10` is only a bound.
- nginx closed it after **3 seconds**, logged **200**, and contacted no back end (`"-"`). A silent client is not an error to the preread phase.

Never put `ssl_preread` (or any preread module) on a port that carries a server-speaks-first protocol. SSH works, as in the docs' example, because an SSH client sends its own version line as soon as it connects.

One more limit: with **Encrypted Client Hello** (ECH), the client encrypts the real ClientHello and sends an outer one naming only a public front name, so `$ssl_preread_server_name` holds that public name. Routing by SNI then routes by the outer name, which is the point of ECH.

## Preread for MQTT (NGINX Plus)

Two stream modules are part of NGINX Plus only, both since 1.23.4, for MQTT 3.1.1 and 5.0 (the publish-subscribe protocol of IoT devices). They are named here, not run:

- [`mqtt_preread`](https://nginx.org/en/docs/stream/ngx_stream_mqtt_preread_module.html) `on | off` (default `off`) reads the MQTT CONNECT message in the preread phase and sets `$mqtt_preread_clientid` and `$mqtt_preread_username`, so a `map` or `hash $mqtt_preread_clientid consistent` can keep each device on one broker.
- The [MQTT filter](https://nginx.org/en/docs/stream/ngx_stream_mqtt_filter_module.html): `mqtt on | off` turns on MQTT handling for a server; `mqtt_set_connect clientid|username|password value` rewrites a field of the CONNECT message (for example, a username taken from the client certificate); `mqtt_buffers number size` (default `100 1k`, since 1.25.1) sizes its buffers; `mqtt_rewrite_buffer_size` is obsolete since 1.25.1, replaced by `mqtt_buffers`.

The open-source way is njs: `js_preread` runs a JavaScript function in the preread phase that can read the first bytes of any protocol, parse an MQTT CONNECT (or anything else) and set variables for the map; [[njs-scripting]] shows how. Because MQTT clients speak first, the preread phase is safe for it.

```mistakes
- **`ssl_preread` on a port where the server speaks first.** Every client is closed after `preread_timeout` with status 200, and no back end is ever contacted.
- **`ssl_preread on` only in a named server.** The name is not known until preread has run; it must be on in the default server or the `stream` block.
- **Access rules in a name-based stream server.** `allow`, `deny`, `limit_conn`, `set` and `set_real_ip_from` come from the default server for the address and port.
- **Expecting passthrough to show the client's address to the back end.** `proxy_pass` opens a new connection; use `pass` to a local listener, or the PROXY protocol to a remote one.
- **Expecting passthrough to log URLs or add headers.** nginx never decrypts the traffic.
- **A map on `$ssl_preread_alpn_protocols` with plain strings.** The value is a list; match it with `~\bname\b` regular expressions.
```

## Practice

```quiz
id: sn-what
question: "With `ssl_preread on;` and `proxy_pass $backend;`, who completes the TLS handshake?"
options:
  - "nginx's stream module, with its own certificate"
  - text: "The back end, with its own certificate; nginx only reads the ClientHello"
    correct: true
  - "Both, one after the other"
  - "Nobody: preread turns TLS off"
explain: "ssl_preread extracts information \"without terminating SSL/TLS\"; the ClientHello is forwarded with everything else."
```

```quiz
id: sn-empty
question: "A client connects to a port with `ssl_preread on;` and sends `GET / HTTP/1.1`. What is `$ssl_preread_protocol`?"
options:
  - "`HTTP/1.1`"
  - "`TLSv1.0`"
  - text: "Empty, because the bytes are not a TLS handshake"
    correct: true
  - "nginx closes the connection with 400"
explain: "That is how one port can carry TLS and a plain protocol: map the empty value to another back end."
```

```quiz
id: sn-default-server
question: "Three stream servers share port 443 with `server_name`. Only the `api.example.test` server has `deny all;`. Is a client asking for `api.example.test` refused?"
options:
  - text: "No: access rules run before preread, so they come from the default server"
    correct: true
  - "Yes, once its name is matched"
  - "Only for TLS 1.3 clients"
  - "`nginx -t` refuses deny in a named server"
explain: "set_real_ip_from, limit_conn, set, allow and deny are taken from the default server for the address and port."
```

```quiz
id: sn-server-first
question: "Why should a MySQL port never go through `ssl_preread`?"
options:
  - text: "The MySQL server speaks first; the client waits, nginx waits for the client, and closes it after preread_timeout"
    correct: true
  - "MySQL cannot use TLS"
  - "ssl_preread works only on port 443"
  - "The preread buffer is too small for MySQL"
explain: "A preread timeout ends the session with status 200 without contacting any back end."
```

```quiz
id: sn-pass-address
question: "A stream server on 443 routes by SNI to a local http server. Which choice lets the http server see the real client address without any header?"
options:
  - "`proxy_pass 127.0.0.1:8096;`"
  - text: "`pass 127.0.0.1:8096;`"
    correct: true
  - "`proxy_bind 127.0.0.1;`"
  - "`ssl_preread off;`"
explain: "pass hands the same connection to the http listener; proxy_pass opens a new one from nginx's own address."
```

```quiz
id: sn-alpn
question: "A client offers ALPN `h2,http/1.1`. Which map key matches it and would also match a client offering only `h2`?"
options:
  - "`h2`"
  - text: "`~\\bh2\\b`"
    correct: true
  - "`\"h2,http/1.1\"`"
  - "`*h2*`"
explain: "The variable holds the whole list; a regular expression with word boundaries finds one protocol in it."
```

```quiz
id: sn-mqtt
question: "Which statement about MQTT in nginx is right?"
options:
  - text: "`mqtt_preread` and `mqtt` are NGINX Plus only; open-source nginx can parse MQTT CONNECT in njs with `js_preread`"
    correct: true
  - "`mqtt_preread` is part of open-source nginx since 1.25.5"
  - "MQTT cannot go through a preread phase because the server speaks first"
  - "`mqtt_rewrite_buffer_size` replaced `mqtt_buffers` in 1.25.1"
explain: "MQTT clients send CONNECT first, so preread suits it; mqtt_buffers replaced mqtt_rewrite_buffer_size."
```

```task
id: sn-router
title: An SNI router with a fallback
goal: |
  The setup writes `/etc/nginx/conf.d/tls-sites.conf`: two TLS http servers, `www.example.test` on 127.0.0.1:8095 and `api.example.test` on 127.0.0.1:8096, each with its own lab certificate, answering `www over TLS, ...` and `api over TLS, ...`. It also makes sure `nginx.conf` includes `/etc/nginx/stream.conf`.

  Write `/etc/nginx/stream.conf` so that a stream server on port 443, without terminating TLS, sends connections for `www.example.test` to 8095, for `api.example.test` to 8096, and every other TLS connection (another name or no SNI) to 8095. Reload.
setup: |
  [ -s /home/learner/lab/certs/www.example.test.crt ] && [ -s /home/learner/lab/certs/www.example.test.key ] || nlab cert www.example.test > /dev/null 2>&1
  [ -s /home/learner/lab/certs/api.example.test.crt ] && [ -s /home/learner/lab/certs/api.example.test.key ] || nlab cert api.example.test > /dev/null 2>&1
  sudo tee /etc/nginx/conf.d/tls-sites.conf > /dev/null <<'EOF'
  server {
      listen              127.0.0.1:8095 ssl;
      server_name         www.example.test;
      ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
      default_type        text/plain;
      return 200 "www over TLS, client $remote_addr\n";
  }

  server {
      listen              127.0.0.1:8096 ssl;
      server_name         api.example.test;
      ssl_certificate     /home/learner/lab/certs/api.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/api.example.test.key;
      default_type        text/plain;
      return 200 "api over TLS, client $remote_addr\n";
  }
  EOF
  grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
  [ -f /etc/nginx/stream.conf ] || printf 'stream {\n}\n' | sudo tee /etc/nginx/stream.conf > /dev/null
  sudo nginx -t -q && sudo nginx -s reload
hints:
  - "`ssl_preread on;` in a server with `listen 443;`, and `proxy_pass` to a variable set by `map $ssl_preread_server_name ...`."
  - "Or, since 1.25.5, three servers on 443: a `default_server` passing to 8095, and two with `server_name` (keep `ssl_preread on` in the `stream` block)."
checks:
  - name: www.example.test reaches the www site through 443
    run: curl -sS -m 10 https://www.example.test/ 2>&1 | cut -d, -f1
    expect: "www over TLS"
    within: 30
  - name: api.example.test reaches the api site through 443
    run: curl -sS -m 10 https://api.example.test/ 2>&1 | cut -d, -f1
    expect: "api over TLS"
  - name: another name gets the www site's certificate
    run: openssl s_client -connect 127.0.0.1:443 -servername shop.example.test < /dev/null 2>/dev/null | openssl x509 -noout -subject 2>&1
    expect: "subject=CN=www.example.test"
  - name: the stream side does not terminate TLS
    run: sudo nginx -T 2>/dev/null | grep -Eq '^\s*ssl_preread\s+on;' && echo preread || echo "no ssl_preread on;"
    expect: "preread"
solution: |
  sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
  stream {
      map $ssl_preread_server_name $tls_backend {
          www.example.test  127.0.0.1:8095;
          api.example.test  127.0.0.1:8096;
          default           127.0.0.1:8095;
      }

      server {
          listen      443;
          ssl_preread on;
          proxy_pass  $tls_backend;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
