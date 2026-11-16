---
id: retry-host-keys-and-0-rtt
title: "Retry, host keys and 0-RTT"
summary: "UDP has no handshake, so a QUIC server cannot trust a client's address until it proves it can receive: quic_retry makes it prove it with a Retry, which a private nginx-debug's log shows happening. quic_host_key keeps the secret behind those tokens across reloads and machines, and quic_gso batches what nginx sends. Then 0-RTT: with ssl_early_data a returning client sends its request before the handshake ends, which saves a round trip and can be replayed, so see it accepted and replayed, pass $ssl_early_data to the back end as Early-Data, and answer unsafe early requests with 425."
minutes: 40
objectives:
  - "Explain why a QUIC server validates client addresses, and what Retry and NEW_TOKEN do"
  - "Turn on address validation with `quic_retry`, and watch the Retry in a private `nginx-debug`'s log"
  - "Keep the token keys across reloads and machines with `quic_host_key`, and make a key file"
  - "Say what `quic_gso` batches and when to turn it on"
  - "Accept TLS 1.3 early data with `ssl_early_data`, and see it accepted and replayed with `openssl s_client -early_data`"
  - "Protect a back end with `$ssl_early_data`, the `Early-Data` header and 425 Too Early, and know what 0-RTT over QUIC needs"
sources:
  - title: "nginx: Support for QUIC and HTTP/3 (configuration tips)"
    url: https://nginx.org/en/docs/quic.html
  - title: "nginx: quic_retry"
    url: https://nginx.org/en/docs/http/ngx_http_v3_module.html#quic_retry
  - title: "nginx: quic_host_key"
    url: https://nginx.org/en/docs/http/ngx_http_v3_module.html#quic_host_key
  - title: "nginx: quic_gso"
    url: https://nginx.org/en/docs/http/ngx_http_v3_module.html#quic_gso
  - title: "nginx: ssl_early_data"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_early_data
  - title: "nginx: $ssl_early_data"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html#var_ssl_early_data
  - title: "nginx: CHANGES (0-RTT in QUIC with OpenSSL 3.5.1 in 1.29.1)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: src/event/quic/ngx_event_quic.c (Retry and token checks)"
    url: https://github.com/nginx/nginx/blob/master/src/event/quic/ngx_event_quic.c
  - title: "nginx source: src/event/quic/ngx_event_quic_output.c (token lifetimes, GSO)"
    url: https://github.com/nginx/nginx/blob/master/src/event/quic/ngx_event_quic_output.c
  - title: "nginx source: src/http/v3/ngx_http_v3_module.c (quic_host_key)"
    url: https://github.com/nginx/nginx/blob/master/src/http/v3/ngx_http_v3_module.c
  - title: "nginx source: src/event/ngx_event_openssl.c (early data and anti-replay)"
    url: https://github.com/nginx/nginx/blob/master/src/event/ngx_event_openssl.c
  - title: "RFC 9000: QUIC, section 8 (address validation)"
    url: https://www.rfc-editor.org/rfc/rfc9000.html#section-8
  - title: "RFC 8446: TLS 1.3, section 8 (0-RTT and anti-replay)"
    url: https://www.rfc-editor.org/rfc/rfc8446.html#section-8
  - title: "RFC 8470: Using Early Data in HTTP"
    url: https://www.rfc-editor.org/rfc/rfc8470.html
  - title: "openssl-s_client(1), OpenSSL 3.5 (-sess_out, -sess_in, -early_data)"
    url: https://docs.openssl.org/3.5/man1/openssl-s_client/
  - title: "openssl-quic(7), OpenSSL 3.5 (what its QUIC lacks)"
    url: https://docs.openssl.org/3.5/man7/openssl-quic/
  - title: "HAProxy 3.2 configuration manual (tune.quic.retry-threshold)"
    url: https://docs.haproxy.org/3.2/configuration.html
resources:
  - title: "Linux kernel: Segmentation Offloads"
    url: https://docs.kernel.org/networking/segmentation-offloads.html
    kind: reference
    note: "How the kernel and network cards cut one large send into packets, UDP's GSO among them."
---

## Why a QUIC server checks addresses

A TCP handshake proves the client's address before any data flows: a forged source address never sees the server's SYN-ACK. UDP has no such step. A QUIC server that answered every first packet with its whole handshake, a few kilobytes of certificate, could be aimed at a victim by forging the victim's address: small packets in, large ones out, an amplification attack.

[RFC 9000 section 8](https://www.rfc-editor.org/rfc/rfc9000.html#section-8) limits that and offers a way out:

- **The three-times limit.** "Prior to validating the client address, servers MUST NOT send more than three times as many bytes as the number of bytes they have received." Every QUIC server does this, nginx included; clients pad their first packet to 1200 bytes so the server has room.
- **Retry.** The server answers the first Initial packet with a small Retry packet holding a token, and keeps no state. The client sends its Initial again with the token, which proves it receives packets at that address. It costs one round trip.
- **NEW_TOKEN.** After a connection is up, the server can give the client a token for its next visit, so a later connection carries it in its first packet and skips the Retry.

## quic_retry

[`quic_retry`](https://nginx.org/en/docs/http/ngx_http_v3_module.html#quic_retry) "Enables the QUIC Address Validation feature. This includes sending a new token in a `Retry` packet or a `NEW_TOKEN` frame and validating a token received in the `Initial` packet."

| Syntax | Default | Context |
| --- | --- | --- |
| `quic_retry on \| off;` | `quic_retry off;` | `http`, `server` |

From nginx's source:

- **A token is bound to the client's address**, encrypted with a key nginx derives from its host key, and carries an expiry: 3 seconds for a Retry token, 600 seconds for a NEW_TOKEN ([ngx_event_quic_output.c](https://github.com/nginx/nginx/blob/master/src/event/quic/ngx_event_quic_output.c)).
- **NEW_TOKEN frames are sent only with `quic_retry on`**, after the handshake.
- **A token nginx cannot decrypt**, one made with another key, ends the attempt with the error INVALID_TOKEN ("cannot decrypt token"), and nginx logs "quic garbage token" at `info`. **An expired NEW_TOKEN, or one from another address**, earns a Retry; a bad Retry token ends the attempt ([ngx_event_quic.c](https://github.com/nginx/nginx/blob/master/src/event/quic/ngx_event_quic.c), [ngx_event_quic_tokens.c](https://github.com/nginx/nginx/blob/master/src/event/quic/ngx_event_quic_tokens.c)).

With `off`, the default, nginx relies on the three-times limit alone and saves every client the round trip. Turn it on when the server is a target, or is attacked with spoofed packets: each connection then costs one round trip more on a first visit, and nothing on a visit with a NEW_TOKEN still valid. nginx's switch is static; HAProxy can turn Retry on by itself once too many handshakes are half open, as the last lesson's comparison shows.

## Watching a Retry

No client on the node reports a Retry; it happens inside the QUIC handshake. nginx's debug log does, and nginx.org's packages ship `nginx-debug` ([[logging]]). A private nginx, as in [[installing-and-running]], run with `nginx-debug` on UDP port 8093:

```console runnable
$ nlab cert www.example.test
/home/learner/lab/certs/www.example.test.crt and www.example.test.key for www.example.test, signed by the lab CA /etc/nlab/ca/ca.crt

$ mkdir -p ~/lab/q/logs ~/lab/q/temp
```

```sh runnable
tee ~/lab/q/nginx.conf > /dev/null <<'EOF'
worker_processes  1;
pid        logs/nginx.pid;
error_log  logs/error.log debug;

events {
    worker_connections  64;
}

http {
    access_log  logs/access.log;
    client_body_temp_path  temp/client_body;
    proxy_temp_path        temp/proxy;
    fastcgi_temp_path      temp/fastcgi;
    uwsgi_temp_path        temp/uwsgi;
    scgi_temp_path         temp/scgi;

    server {
        listen  127.0.0.1:8093 quic;
        server_name  www.example.test;
        ssl_certificate      /home/learner/lab/certs/www.example.test.crt;
        ssl_certificate_key  /home/learner/lab/certs/www.example.test.key;
        quic_retry  on;
        return  200 "retry demo\n";
    }
}
EOF
```

- **`error_log logs/error.log debug;`**: every step, which only `nginx-debug` writes.
- **`worker_processes 1;`** and no `reuseport`: one worker, one UDP socket.
- **`listen 127.0.0.1:8093 quic;`** alone: a server can be QUIC only. The certificate key is the learner's, and this nginx runs as the learner, so it can read it.
- The rest is module 2's private nginx: its own pid file, logs and temporary folders.

```console runnable
$ nginx-debug -p ~/lab/q -c nginx.conf -e logs/error.log; i=0; until ss -Hlun 'sport = :8093' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; openssl s_client -quic -alpn h3 -connect 127.0.0.1:8093 -servername www.example.test < /dev/null 2>/dev/null | grep '^ALPN protocol'; grep -o -E 'quic retry packet sent|quic address validation token len:[0-9]+' ~/lab/q/logs/error.log | sort -u
ALPN protocol: h3
quic address validation token len:77
quic retry packet sent
```
<!-- capture: the handshake succeeds, one Retry is sent, and the Initial packets after it carry a token; its length may differ -->

- **`-servername www.example.test`**: s_client connects to an address, so the name for SNI is given separately.
- **`quic retry packet sent`**: the first Initial had no token, so nginx answered with a Retry and kept nothing.
- **`quic address validation token len:77`**: the client's next Initial packets carried the token, nginx validated it, and only then created the connection. nginx writes this line for each Initial packet it processes; `sort -u` shows each kind once.

The same without Retry:

```console runnable
$ sed -i 's/quic_retry  on;/quic_retry  off;/' ~/lab/q/nginx.conf; : > ~/lab/q/logs/error.log; nginx-debug -p ~/lab/q -c nginx.conf -e logs/error.log -s reload; i=0; until grep -q 'start worker process' ~/lab/q/logs/error.log || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; openssl s_client -quic -alpn h3 -connect 127.0.0.1:8093 -servername www.example.test < /dev/null 2>/dev/null | grep '^ALPN protocol'; grep -o -E 'quic retry packet sent|quic address validation token len:[0-9]+' ~/lab/q/logs/error.log | sort -u
ALPN protocol: h3
quic address validation token len:0
```
<!-- capture: no retry line, and tokens of length 0 -->

- **`: > ~/lab/q/logs/error.log`** empties the log, so only the new attempt is in it; nginx appends to the file it has open.
- **The loop** waits for the reload's `start worker process` line.
- **`token len:0`** and no Retry: nginx created the connection from the first packet.

Stop it:

```console runnable
$ nginx-debug -p ~/lab/q -c nginx.conf -e logs/error.log -s quit; i=0; while [ -e ~/lab/q/logs/nginx.pid ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; ss -Hlun 'sport = :8093' | wc -l
0
```

## quic_host_key

Address validation tokens are encrypted, and stateless reset tokens, which let a server that lost a connection's state tell the client to stop at once instead of waiting for a timeout, are derived from a secret. [`quic_host_key`](https://nginx.org/en/docs/http/ngx_http_v3_module.html#quic_host_key) "Sets a file with the secret key used to encrypt stateless reset and address validation tokens. By default, a random key is generated on each reload. Tokens generated with old keys are not accepted."

| Syntax | Default | Context |
| --- | --- | --- |
| `quic_host_key file;` | none: a random key per reload | `http`, `server` |

Two consequences of the random default:

- **A reload forgets.** With `quic_retry on`, every NEW_TOKEN that clients hold was made with the old key; after a reload nginx cannot decrypt it, and a returning client's first attempt is closed with INVALID_TOKEN, so it must start again without the token, or over TCP.
- **Machines differ.** Behind a load balancer or anycast, a client's next connection may reach another machine with another key, which cannot decrypt its token either, and a stateless reset from it will not match.

The key file is any non-empty file; nginx reads all of it as the secret ([ngx_http_v3_module.c](https://github.com/nginx/nginx/blob/master/src/http/v3/ngx_http_v3_module.c)). Thirty-two random bytes, readable by root only, since the master reads it as root:

```console runnable
$ sudo install -d -m 700 /etc/nginx/quic && sudo openssl rand -out /etc/nginx/quic/host.key 32 && sudo chmod 600 /etc/nginx/quic/host.key && sudo ls -l /etc/nginx/quic/host.key
-rw------- 1 root root 32 Nov 16 12:00 /etc/nginx/quic/host.key

$ sudo truncate -s 0 /etc/nginx/quic/empty.key; echo 'quic_host_key /etc/nginx/quic/empty.key;' | sudo tee /etc/nginx/conf.d/key-test.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1; sudo rm /etc/nginx/conf.d/key-test.conf /etc/nginx/quic/empty.key
nginx: [emerg] "/etc/nginx/quic/empty.key" zero key size in /etc/nginx/conf.d/key-test.conf:1
```
<!-- capture: the key file's mode and size, then the zero key size error -->

- **`install -d -m 700`** makes the folder, root's only.
- **`openssl rand -out FILE 32`**: 32 random bytes, written with the default mode, so **`chmod 600`** after it.
- **`zero key size`**: an empty file is refused, so a key cannot silently be nothing.

Copy the same file to every machine that answers for the same name, and keep it secret: whoever has it can mint tokens nginx accepts. A key written in `http` serves every QUIC server; one in a server overrides it there; and writing it twice at one level is "is duplicate".

## quic_gso

Sending a packet costs a system call. [`quic_gso`](https://nginx.org/en/docs/http/ngx_http_v3_module.html#quic_gso) "Enables sending in optimized batch mode using segmentation offloading. Optimized sending is supported only on Linux featuring `UDP_SEGMENT`."

| Syntax | Default | Context |
| --- | --- | --- |
| `quic_gso on \| off;` | `quic_gso off;` | `http`, `server` |

With it, nginx hands the kernel one large buffer and a segment size, the path's packet size, in one `sendmsg` call with the `UDP_SEGMENT` option, up to 64 packets at a time ([ngx_event_quic_output.c](https://github.com/nginx/nginx/blob/master/src/event/quic/ngx_event_quic_output.c)), and the kernel, or the network card, cuts it into packets. quic.html: "By default, GSO Linux-specific optimization is disabled. Enable it in case a corresponding network interface is configured to support GSO." `ethtool -k eth0` shows `tx-udp-segmentation` for a card. It changes nothing a client can see, only the CPU a busy server spends sending; on this node's loopback there is nothing to measure.

## 0-RTT: a request before the handshake ends

TLS 1.3 lets a client that has been here before resume: the server gave it a session ticket, and on the next connection the client can send data along with its very first message, encrypted with a key from the ticket, before the handshake is done. Over TCP that saves the TLS round trip; over QUIC, where TLS is the transport's handshake, the request leaves in the first packet. That is early data, or 0-RTT.

The price is in [RFC 8446 section 8](https://www.rfc-editor.org/rfc/rfc8446.html#section-8): early data is not protected against replay. Someone who recorded the client's first packets can send them again, and the server cannot tell the copy from the original. A `GET` of a page is harmless twice; a `POST` that places an order is not. [RFC 8470](https://www.rfc-editor.org/rfc/rfc8470.html) gives HTTP the tools: a proxy that forwards a request received in early data adds `Early-Data: 1`, and a server that will not risk it answers **425 Too Early**, which makes the client send the request again after the handshake.

[`ssl_early_data`](https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_early_data) "Enables or disables TLS 1.3 early data":

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `ssl_early_data on \| off;` | `ssl_early_data off;` | `http`, `server` | 1.15.3 |

The page adds what matters:

- "The directive is supported when using OpenSSL 1.1.1 or higher (1.15.4) and BoringSSL." "If the directive is specified on the server level, the value from the default server can be used."
- "Requests sent within early data are subject to replay attacks. To protect against such attacks at the application layer, the [`$ssl_early_data`](https://nginx.org/en/docs/http/ngx_http_ssl_module.html#var_ssl_early_data) variable should be used": it "returns 1 if TLS 1.3 early data is used and the handshake is not complete", and the page's example is `proxy_set_header Early-Data $ssl_early_data;`.
- "OpenSSL built-in replay protection is disabled, because it interferes with session resumption. It can be turned back if deemed necessary": `ssl_conf_command Options AntiReplay;`.

For QUIC, the same directive in the QUIC server, with a condition from the v3 module page: "0-RTT support requires the OpenSSL library version 3.5.1 or higher", and "Before version 1.29.1, 0-RTT support could not be enabled with OpenSSL regardless of the ssl_early_data directive value" (CHANGES 1.29.1: "Feature: support for 0-RTT in QUIC when using OpenSSL 3.5.1 or newer"). This node's nginx is built with OpenSSL 3.5, so it can. OpenSSL's own QUIC client cannot send it: [openssl-quic(7)](https://docs.openssl.org/3.5/man7/openssl-quic/) lists "TLSv1.3 Early Data" among what its QUIC lacks. Early data over TCP works the same way and `s_client` sends it, so the rest of the lesson uses TCP.

## Early data, accepted and replayed

A back end that shows the headers it got, and a server with early data still off:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/early.conf > /dev/null <<'EOF'
map $request_method $early_unsafe {
    GET      0;
    HEAD     0;
    OPTIONS  0;
    default  $ssl_early_data;
}

server {
    listen 443 ssl;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
    ssl_early_data off;

    location / {
        if ($early_unsafe) {
            return 425 "too early: send it again after the handshake\n";
        }
        proxy_set_header Early-Data $ssl_early_data;
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

- **`map $request_method $early_unsafe`** ([[variables-and-maps]]): `0` for the safe methods, and for any other the value of `$ssl_early_data`, `1` in early data and empty otherwise. So `$early_unsafe` is true only for an unsafe request that came in early data.
- **`if ($early_unsafe) { return 425 ...; }`**: a `return` inside `if`, the safe use of `if` ([[rewrites-and-redirects]]). nginx has no reason phrase for 425, so the status line will read `HTTP/1.1 425` and nothing after it; the text says why.
- **`proxy_set_header Early-Data $ssl_early_data;`**: the docs' line. An empty value sends no header, so the back end sees `Early-Data: 1` only for requests that came early.
- **`ssl_early_data off;`**, for now, written out so the next step can flip it.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ printf 'GET /early HTTP/1.1\r\nHost: www.example.test\r\nConnection: close\r\n\r\n' > ~/lab/get.txt; printf 'POST /upload HTTP/1.1\r\nHost: www.example.test\r\nContent-Length: 5\r\nConnection: close\r\n\r\nhello' > ~/lab/post.txt; i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q '"app": "app1"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; timeout 10 openssl s_client -connect www.example.test:443 -sess_out ~/lab/sess.pem -ign_eof -quiet < ~/lab/get.txt > ~/lab/first.txt 2>/dev/null; head -n 1 ~/lab/first.txt; openssl sess_id -in ~/lab/sess.pem -noout -text | grep -E 'Protocol  :|lifetime hint|Max Early Data'
HTTP/1.1 200 OK
    Protocol  : TLSv1.3
    TLS session ticket lifetime hint: 300 (seconds)
    Max Early Data: 0
```
<!-- capture: the first response line and the three session fields -->

- **`get.txt`** and **`post.txt`**: whole HTTP/1.1 requests, with `Connection: close` so nginx closes the connection after answering and s_client ends.
- **`-sess_out ~/lab/sess.pem`**: save the session, written when the server's ticket arrives after the handshake. **`-ign_eof`**: keep reading after the input ends, until nginx closes. **`-quiet`**: only what the server sends.
- **`openssl sess_id -noout -text`** prints the saved session: TLS 1.3, a ticket valid 300 seconds (`ssl_session_timeout`'s default of 5 minutes, [[tls-in-nginx]]), and **`Max Early Data: 0`**: this server allows none.

Resume with it and offer the request as early data:

```console runnable
$ timeout 10 openssl s_client -connect www.example.test:443 -sess_in ~/lab/sess.pem -early_data ~/lab/get.txt < /dev/null 2>/dev/null | grep -E '^(Reused|Early data)'
Reused, TLSv1.3, Cipher is TLS_AES_256_GCM_SHA384
Early data was not sent
```
<!-- capture: the session is reused and no early data is sent; the cipher may differ -->

- **`-sess_in`**: resume the saved session; **`Reused`** says it was.
- **`-early_data FILE`** "attempts to send it as early data to the server. This will only work with resumed sessions that support early data": the ticket said 0, so s_client did not even try.

Now turn it on:

```console runnable
$ sudo sed -i 's/ssl_early_data off;/ssl_early_data on;/' /etc/nginx/conf.d/early.conf; sudo nginx -t 2>&1 | tail -n 1; sudo nginx -s reload
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until timeout 10 openssl s_client -connect www.example.test:443 -sess_out ~/lab/sess.pem -ign_eof -quiet < ~/lab/get.txt > /dev/null 2>&1 && openssl sess_id -in ~/lab/sess.pem -noout -text | grep -q 'Max Early Data: 16384' || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.5; done; openssl sess_id -in ~/lab/sess.pem -noout -text | grep 'Max Early Data'
    Max Early Data: 16384

$ for n in 1 2; do timeout 10 openssl s_client -connect www.example.test:443 -sess_in ~/lab/sess.pem -early_data ~/lab/get.txt -ign_eof < /dev/null 2>/dev/null | grep -o -E '^Early data was [a-z]+|^HTTP/1.1 [0-9]+|"Early-Data": "[^"]*"'; done
Early data was accepted
HTTP/1.1 200
"Early-Data": "1"
Early data was accepted
HTTP/1.1 200
"Early-Data": "1"
```
<!-- capture: 16384, then the same early request accepted twice with Early-Data 1 at app1 -->

- **The loop** saves a new session until its ticket allows early data: the new workers' tickets do.
- **`Max Early Data: 16384`**: how many bytes of early data nginx accepts, a constant in its source ([ngx_event_openssl.c](https://github.com/nginx/nginx/blob/master/src/event/ngx_event_openssl.c)).
- **`Early data was accepted`**: the request went before the handshake ended, and nginx processed it at once.
- **`"Early-Data": "1"`**: from app1's JSON, which echoes the headers it got: nginx told it the request came early.
- **The second run** replayed the same ticket and the same request, and nginx accepted it again. That is the replay the docs warn about: an attacker with a recording could do the same. OpenSSL has a protection of its own, which nginx turns off "because it interferes with session resumption" and `ssl_conf_command Options AntiReplay;` would bring back; either way, the docs' answer is to judge each request by `$ssl_early_data`.

An unsafe request in early data:

```console runnable
$ timeout 10 openssl s_client -connect www.example.test:443 -sess_in ~/lab/sess.pem -early_data ~/lab/post.txt -ign_eof < /dev/null 2>/dev/null | grep -o -E '^Early data was [a-z]+|^HTTP/1.1 [0-9]+|^too early.*'
Early data was accepted
HTTP/1.1 425
too early: send it again after the handshake

$ curl -sS -m 10 --data-binary hello https://www.example.test/upload; curl -sS -m 10 https://www.example.test/ | grep -c '"Early-Data"'
{"bytes": 5}
0
```

- **`Early data was accepted`, then `425`**: TLS took the data; nginx's rule refused to act on it. A browser that gets 425 sends the request again once the handshake is complete, where `$ssl_early_data` is empty and the `POST` goes through.
- **curl's `POST`** used a full handshake, so app1 got it: `{"bytes": 5}`.
- **`0`**: a request after a full handshake carries no `Early-Data` header.

Letting the back end decide, with the header, and refusing at nginx, with 425, are the two halves of RFC 8470; this server does both. A back end that ignores `Early-Data` needs nginx's rule.

```mistakes
- **Turning on `ssl_early_data` in front of an application that does not know about replay.** Refuse unsafe methods in early data, or pass `Early-Data` to an application that answers 425.
- **Setting `ssl_early_data` only in a server that is not the default.** The default server's value can be the one used.
- **Expecting 0-RTT over QUIC with an old nginx or OpenSSL.** It needs nginx 1.29.1 and OpenSSL 3.5.1.
- **Leaving `quic_host_key` to the random default behind a load balancer.** Tokens and stateless resets from one machine fail on the next, and every reload invalidates them.
- **A world-readable host key.** Whoever has it can mint tokens; keep it root's, mode 600.
- **Turning `quic_retry` on everywhere by reflex.** It costs every first connection a round trip; the three-times limit already applies.
```

## Practice

```quiz
id: rk-why
question: "Why does a QUIC server need address validation at all?"
options:
  - "To encrypt the handshake"
  - text: "UDP has no handshake, so a forged source address could make the server send its large handshake to a victim"
    correct: true
  - "To pick a worker"
  - "To negotiate ALPN"
explain: "Until an address is validated, a server may send at most three times what it received."
```

```quiz
id: rk-retry
question: "With `quic_retry on;`, what does nginx do with a client's first Initial packet that has no token?"
options:
  - "Drops it"
  - text: "Answers with a Retry packet holding a token, keeping no state, and creates the connection when the Initial comes back with it"
    correct: true
  - "Creates the connection and sends a token later"
  - "Sends a stateless reset"
explain: "The debug log shows 'quic retry packet sent', then Initial packets with a token."
```

```quiz
id: rk-hostkey
question: "Three nginx machines answer for one name behind a load balancer, with `quic_retry on` and no `quic_host_key`. What goes wrong?"
options:
  - "Nothing"
  - text: "Each has its own random key, renewed at every reload, so tokens issued by one are refused by the others and after reloads"
    correct: true
  - "HTTP/3 is disabled"
  - "TLS certificates stop matching"
explain: "A token nginx cannot decrypt ends the attempt with INVALID_TOKEN. Give all of them the same key file."
```

```quiz
id: rk-gso
question: "What does `quic_gso on;` change?"
options:
  - "It enables QUIC"
  - text: "nginx sends many UDP packets in one system call with UDP_SEGMENT, and the kernel or the card cuts them"
    correct: true
  - "It compresses responses"
  - "It validates addresses"
explain: "Off by default; turn it on where the interface supports GSO."
```

```quiz
id: rk-early-var
question: "A request arrives in TLS 1.3 early data, before the handshake completes. What is `$ssl_early_data`, and what does `proxy_set_header Early-Data $ssl_early_data;` send for a request after a full handshake?"
options:
  - "`on`; `Early-Data: 0`"
  - text: "`1`; no Early-Data header at all, since the value is empty"
    correct: true
  - "`true`; `Early-Data: false`"
  - "empty; `Early-Data: 1`"
explain: "An empty proxy_set_header value is not sent."
```

```quiz
id: rk-replay
question: "Why does the same early-data request succeed twice from one saved session against stock nginx?"
options:
  - "It is a bug in s_client"
  - text: "nginx disables OpenSSL's anti-replay because it interferes with session resumption; replay protection is left to the application, with $ssl_early_data"
    correct: true
  - "Tickets are always single-use"
  - "Early data is never replayable"
explain: "ssl_conf_command Options AntiReplay; turns OpenSSL's protection back on."
```

```quiz
id: rk-quic-0rtt
question: "What does 0-RTT over QUIC need in nginx?"
options:
  - "Nothing beyond `listen ... quic`"
  - text: "`ssl_early_data on;`, nginx 1.29.1 or later, and OpenSSL 3.5.1 or later (or BoringSSL, LibreSSL, QuicTLS)"
    correct: true
  - "`quic_retry on;`"
  - "`http3_hq on;`"
explain: "Before 1.29.1, OpenSSL builds could not enable it whatever ssl_early_data said."
```

```task
id: rk-retry-key
title: Address validation with a shared key
goal: |
  The certificate `/home/learner/lab/certs/api.example.test.crt` (and its `.key`) is ready. Make `/etc/nginx/quic/host.key`, 32 random bytes readable by root only, and write `/etc/nginx/conf.d/api.conf` with a server for `api.example.test` that listens for QUIC on UDP 443 with a socket per worker, and TCP 443 with TLS, answers `api` to every request, validates client addresses with Retry, and uses that key for its tokens. Reload.
hints:
  - "`sudo install -d -m 700 /etc/nginx/quic`, then `sudo openssl rand -out /etc/nginx/quic/host.key 32` and `sudo chmod 600` it."
  - "`quic_retry on;` and `quic_host_key /etc/nginx/quic/host.key;` in the server."
setup: |
  nlab cert api.example.test > /dev/null
checks:
  - name: A QUIC handshake with api.example.test succeeds
    run: timeout 10 openssl s_client -quic -alpn h3 -connect api.example.test:443 < /dev/null 2>/dev/null | grep '^ALPN protocol'
    expect: "ALPN protocol: h3"
    within: 30
  - name: The key file is root's, mode 600, and not empty
    run: sudo stat -c '%a %U %s' /etc/nginx/quic/host.key 2>&1
    match: '600 root [1-9][0-9]*'
  - name: The running configuration validates addresses with that key
    run: sudo nginx -T 2>/dev/null | grep -E '^\s*quic_(retry|host_key)\s' | tr -s ' ' | sed 's/^ //' | sort
    expect: |
      quic_host_key /etc/nginx/quic/host.key;
      quic_retry on;
solution: |
  sudo install -d -m 700 /etc/nginx/quic
  sudo openssl rand -out /etc/nginx/quic/host.key 32
  sudo chmod 600 /etc/nginx/quic/host.key
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  server {
      listen 443 quic reuseport;
      listen 443 ssl;
      server_name api.example.test;
      ssl_certificate     /home/learner/lab/certs/api.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/api.example.test.key;
      quic_retry on;
      quic_host_key /etc/nginx/quic/host.key;
      default_type text/plain;
      return 200 "api\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: rk-safe-0rtt
title: Early data, safely
goal: |
  app1 runs on 127.0.0.1:8081, the certificate `/home/learner/lab/certs/www.example.test.crt` (and its `.key`) is ready, and the setup removed this lesson's `early.conf`. Write `/etc/nginx/conf.d/early.conf` with an HTTPS server for `www.example.test` that is the default server of TCP port 443, so that its early-data setting is the one used, passes every request to app1, and accepts TLS 1.3 early data. app1 must be told, with the header `Early-Data: 1`, when a request came in early data, and a request with any method other than `GET`, `HEAD` and `OPTIONS` that comes in early data must be answered 425 by nginx. Reload.
hints:
  - "`listen 443 ssl default_server;`, `ssl_early_data on;` and `proxy_set_header Early-Data $ssl_early_data;`."
  - "A map from `$request_method` that is `0` for the safe methods and `$ssl_early_data` for the rest, then `if ($early_unsafe) { return 425; }`."
setup: |
  nlab backends 1 > /dev/null
  nlab cert www.example.test > /dev/null
  if [ -e /etc/nginx/conf.d/early.conf ]; then sudo rm -f /etc/nginx/conf.d/early.conf; sudo nginx -s reload; fi
checks:
  - name: A request after a full handshake reaches app1 without Early-Data
    run: |
      curl -sS -m 10 https://www.example.test/ 2>&1 | grep -o -E '"app": "app1"|"Early-Data"'
    expect: '"app": "app1"'
    within: 30
  - name: An early GET is accepted and app1 sees Early-Data 1
    run: |
      d=$(mktemp -d)
      printf 'GET /check HTTP/1.1\r\nHost: www.example.test\r\nConnection: close\r\n\r\n' > $d/get.txt
      timeout 10 openssl s_client -connect www.example.test:443 -sess_out $d/s.pem -ign_eof -quiet < $d/get.txt > /dev/null 2>&1
      timeout 10 openssl s_client -connect www.example.test:443 -sess_in $d/s.pem -early_data $d/get.txt -ign_eof < /dev/null 2>/dev/null | grep -o -E '^Early data was [a-z]+|"Early-Data": "[^"]*"'
      rm -rf $d
    expect: |
      Early data was accepted
      "Early-Data": "1"
  - name: An early POST is answered 425
    run: |
      d=$(mktemp -d)
      printf 'GET / HTTP/1.1\r\nHost: www.example.test\r\nConnection: close\r\n\r\n' > $d/get.txt
      printf 'POST /upload HTTP/1.1\r\nHost: www.example.test\r\nContent-Length: 5\r\nConnection: close\r\n\r\nhello' > $d/post.txt
      timeout 10 openssl s_client -connect www.example.test:443 -sess_out $d/s.pem -ign_eof -quiet < $d/get.txt > /dev/null 2>&1
      timeout 10 openssl s_client -connect www.example.test:443 -sess_in $d/s.pem -early_data $d/post.txt -ign_eof < /dev/null 2>/dev/null | grep -o -E '^Early data was [a-z]+|^HTTP/1.1 [0-9]+'
      rm -rf $d
    expect: |
      Early data was accepted
      HTTP/1.1 425
  - name: The same POST after a full handshake reaches app1
    run: curl -sS -m 10 --data-binary hello https://www.example.test/upload 2>&1
    expect: '{"bytes": 5}'
solution: |
  sudo tee /etc/nginx/conf.d/early.conf > /dev/null <<'EOF'
  map $request_method $early_unsafe {
      GET      0;
      HEAD     0;
      OPTIONS  0;
      default  $ssl_early_data;
  }

  server {
      listen 443 ssl default_server;
      server_name www.example.test;
      ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
      ssl_early_data on;

      location / {
          if ($early_unsafe) {
              return 425;
          }
          proxy_set_header Early-Data $ssl_early_data;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
