---
id: tls-termination-and-headers
title: "TLS termination and headers"
summary: "The usual reason to run a proxy is to make it the one place that speaks TLS. The client's encrypted session ends at the proxy, the proxy talks plain HTTP to the backend on a private network, and certificates live in exactly one tier. But terminating TLS throws away everything the backend would have learned from the connection: the client's address, that the request was secure. The proxy has to put that identity back by hand, in headers, and it has to do it in a way a client cannot forge. You terminate TLS at nginx, forward the client identity, and prove X-Real-IP survives a spoofing client while X-Forwarded-For does not."
minutes: 32
objectives:
  - "Terminate a client's TLS session at the proxy and forward plain HTTP to a backend"
  - "Explain why TLS termination at one tier simplifies certificate management and lets the proxy read requests"
  - "Forward the client's identity with X-Real-IP, X-Forwarded-For and X-Forwarded-Proto and say what each carries"
  - "Distinguish an address the proxy observed first-hand from a client-supplied header, and why the latter can be forged"
  - "Capture what the backend received and assert that the real client address survives a spoofed X-Forwarded-For"
sources:
  - title: "System Design Interview, volume 2 -- TLS termination at the edge"
    url: https://bytebytego.com/
  - title: "NGINX docs -- Configuring HTTPS servers"
    url: https://nginx.org/en/docs/http/configuring_https_servers.html
resources:
  - title: "RFC 7239 -- Forwarded HTTP Extension"
    url: https://www.rfc-editor.org/rfc/rfc7239
    kind: spec
  - title: "NGINX docs -- ngx_http_realip_module (trusting a forwarded address)"
    url: https://nginx.org/en/docs/http/ngx_http_realip_module.html
    kind: docs
---

The commonest single reason to run a reverse proxy is to make it the place where TLS stops. The
client opens an encrypted HTTPS session; that session is negotiated, decrypted, and ended at the
proxy. From there the proxy speaks ordinary, unencrypted HTTP to the backend across a private
network. This is **TLS termination**, and it buys three things at once.

First, certificates live in one tier. A fleet of forty backend services does not each need a copy of
the private key, a renewal cron, and a reload hook; the proxy holds the certificate and everything
behind it is plain HTTP. Second, because the proxy decrypts the request, it can *read* it -- which is
the precondition for routing on path, rewriting headers, caching, rate limiting, and everything else a
layer-7 proxy does. An encrypted stream it could only blindly forward. Third, the expensive part of
TLS -- the handshake and the symmetric crypto -- happens on a tier you can scale independently of the
application.

The cost is subtle and it is the whole rest of this lesson. The moment the proxy terminates the
connection and opens its own to the backend, the backend loses everything the original connection
would have told it. It no longer sees the client's IP address -- it sees the proxy's, as the last
lesson showed. And it has no idea the client ever used TLS, because the proxy is talking to it in
plain HTTP. If the backend wants any of that back -- to log the real client, to rate-limit per user,
to refuse to set a secure cookie over what it thinks is plain HTTP -- the proxy has to tell it, in
headers it adds on the way through.

```mermaid
sequenceDiagram
  participant C as Client
  participant P as Proxy (TLS ends here)
  participant B as Backend (plain HTTP)
  C->>P: HTTPS request (encrypted)
  Note over P: decrypt, read the request
  P->>B: HTTP request + X-Real-IP, X-Forwarded-For, X-Forwarded-Proto
  B->>P: HTTP response
  P->>C: HTTPS response (encrypted)
```

## The headers that carry the identity

Three headers do the work, and they are a convention, not a protocol the backend can verify:

- **X-Forwarded-Proto** carries the scheme the *client* used -- `https` -- even though the proxy is
  speaking `http` to the backend. A backend that decides whether to set a `Secure` cookie or issue a
  redirect reads this, not its own connection, because its own connection is always plain.
- **X-Real-IP** carries a single client address. nginx sets it from `$remote_addr`, the address the
  proxy's own connection came from -- which, for a client connecting straight to the proxy, is the
  client.
- **X-Forwarded-For** carries a *list*: the chain of proxies a request passed through, client first.
  nginx's `$proxy_add_x_forwarded_for` takes whatever `X-Forwarded-For` arrived and appends the
  address it saw. Through one proxy that is just the client; through three it is all three, in order.

The distinction between the last two is the security lesson of this whole module, so it gets its own
run.

## Terminate TLS

Backend first -- a plain-HTTP nginx that reports the forwarded fields it received:

```nginx
server {
  listen 80;
  server_name _;
  location / {
    default_type text/plain;
    return 200 "proto=$http_x_forwarded_proto xreal=$http_x_real_ip xff=$http_x_forwarded_for remote=$remote_addr";
  }
}
```

```console runnable
$ docker network create tls
df16c6848f64c6ab69daf1be6116e1a4cc3b1f3ac4f7a1e4d4bd9c11c981aebc
$ docker run -d --name backend --network tls nginx:1.27-alpine
c8682421fe692e86bd7d4cea1f6f2b00c5175501627242fe8824b99c0db26dbb
$ docker run -d --name proxy   --network tls nginx:1.27-alpine
8fc9531395b6f83314e97381467e324dc29d3d91f1b42e37ccfda5fff23c35c8
$ docker exec backend sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgc2VydmVyX25hbWUgXzsKICBsb2NhdGlvbiAvIHsKICAgIGRlZmF1bHRfdHlwZSB0ZXh0L3BsYWluOwogICAgcmV0dXJuIDIwMCAicHJvdG89JGh0dHBfeF9mb3J3YXJkZWRfcHJvdG8geHJlYWw9JGh0dHBfeF9yZWFsX2lwIHhmZj0kaHR0cF94X2ZvcndhcmRlZF9mb3IgcmVtb3RlPSRyZW1vdGVfYWRkciI7CiAgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf'
$ docker exec backend nginx -s reload
2026/11/14 09:41:22 [notice] 41#41: signal process started
```

The proxy needs a certificate before it can listen on 443. nginx:alpine ships without the openssl CLI,
so add it, then generate a self-signed cert for a made-up hostname (a real deployment uses a CA-issued
one; the TLS mechanics are identical):

```console runnable
$ docker exec proxy sh -c 'apk add --no-cache openssl >/dev/null && mkdir -p /etc/nginx/tls'
$ docker exec proxy openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout /etc/nginx/tls/key.pem -out /etc/nginx/tls/cert.pem \
    -days 2 -subj "/CN=shop.test"
..+...+.+.....+.+........+.+++++++++++++++++++++++++++++++++++++++*...+...........+....+...+..+......+.+......+..............+.+...+..+...+.......+........+......+......+...+++++++++++++++++++++++++++++++++++++++*...+...............+...+.......+..+.+......+.....+...+.+..............................++++++
.............+..+......+.+..............+.+.........+.....+....+...........+.+......+.....+...+++++++++++++++++++++++++++++++++++++++*..+.+..+.+......+.....+.+..+.+++++++++++++++++++++++++++++++++++++++*.....+.+..............+............+..........+......+..+.+............+..+......+.++++++
-----
```

The proxy config listens on 443 with that cert, terminates TLS, and forwards plain HTTP to the backend
with the three identity headers. `X-Real-IP` comes from `$remote_addr` -- what the proxy saw
first-hand -- and `X-Forwarded-Proto` from `$scheme`, which is `https` on this TLS listener:

```nginx
server {
  listen 443 ssl;
  server_name _;

  ssl_certificate     /etc/nginx/tls/cert.pem;
  ssl_certificate_key /etc/nginx/tls/key.pem;

  location / {
    proxy_pass http://backend;
    proxy_set_header Host              $host;
    proxy_set_header X-Real-IP         $remote_addr;
    proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
  }
}
```

```console runnable
$ docker exec proxy sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gNDQzIHNzbDsKICBzZXJ2ZXJfbmFtZSBfOwoKICBzc2xfY2VydGlmaWNhdGUgICAgIC9ldGMvbmdpbngvdGxzL2NlcnQucGVtOwogIHNzbF9jZXJ0aWZpY2F0ZV9rZXkgL2V0Yy9uZ2lueC90bHMva2V5LnBlbTsKCiAgbG9jYXRpb24gLyB7CiAgICBwcm94eV9wYXNzIGh0dHA6Ly9iYWNrZW5kOwogICAgcHJveHlfc2V0X2hlYWRlciBIb3N0ICAgICAgICAgICAgICAkaG9zdDsKICAgIHByb3h5X3NldF9oZWFkZXIgWC1SZWFsLUlQICAgICAgICAgJHJlbW90ZV9hZGRyOwogICAgcHJveHlfc2V0X2hlYWRlciBYLUZvcndhcmRlZC1Gb3IgICAkcHJveHlfYWRkX3hfZm9yd2FyZGVkX2ZvcjsKICAgIHByb3h5X3NldF9oZWFkZXIgWC1Gb3J3YXJkZWQtUHJvdG8gJHNjaGVtZTsKICB9Cn0K | base64 -d > /etc/nginx/conf.d/default.conf'
$ docker exec proxy nginx -s reload
2026/11/14 09:41:31 [notice] 61#61: signal process started
```

A client with a real `curl` (busybox's is too limited for what comes next), then wait for TLS to serve:

```console runnable
$ docker run -d --name client --network tls alpine:3.21 tail -f /dev/null
e8b269b3a9f03594d18b8062bab357e496147df8e7b27a4250a42df5c1fa1634
$ docker exec client sh -c 'apk add --no-cache curl >/dev/null'
$ wait-for "docker exec client curl -sk https://proxy/ -o /dev/null" --timeout 30
```

## What the backend learns

Make an HTTPS request through the proxy. `-k` tells curl to accept the self-signed cert:

```console runnable
$ docker exec client curl -sk https://proxy/; echo
proto=https xreal=172.18.0.4 xff=172.18.0.4 remote=172.18.0.3
```

The backend's line reads `proto=https` even though the backend itself was spoken to in plain HTTP --
the proxy told it the client's scheme. `xreal=` is the client's address. `remote=` is the proxy's,
because that is who connected to the backend. The backend has recovered, from headers, the two facts
termination took away. And to prove the backend really is plain HTTP, reach it directly:

```console runnable
$ docker exec client curl -s http://backend/; echo
proto= xreal= xff= remote=172.18.0.4
```

That works with no TLS at all -- the backend has no certificate and wants none. TLS stops at the
proxy, by design.

## The header a client can forge

Here is the trap. `X-Forwarded-For` is just a request header, and a client can send whatever it likes
in it. When the proxy uses `$proxy_add_x_forwarded_for`, it *appends* to what the client sent -- so a
lying client can inject a fake address as the first entry:

```console runnable
$ docker exec client curl -sk https://proxy/ -H 'X-Forwarded-For: 203.0.113.9'; echo
proto=https xreal=172.18.0.4 xff=203.0.113.9, 172.18.0.4 remote=172.18.0.3
```

The backend now sees `xff=203.0.113.9, <real client address>` -- the forged address sits in front,
exactly where naive code looks for "the client". But look at `xreal=` in the same response: it is
still the client's real address, untouched by the header, because the proxy set it from `$remote_addr`
-- the address of the TCP connection it is actually talking to, which no header can change.

That is the rule to carry out of this course: **an address the proxy observed first-hand cannot be
forged; an address a client put in a header can.** At the very edge, where the client is untrusted,
you do not append to `X-Forwarded-For` -- you *reset* it, or you trust only `$remote_addr`. You append
only when the thing in front of you is itself a proxy you trust. nginx's real-IP module formalises
this: `set_real_ip_from <trusted CIDR>` tells nginx which upstream addresses are allowed to speak for
a client, and it ignores forwarded addresses from anyone else. Any system that rate-limits, geo-locates
or audits by client IP and trusts `X-Forwarded-For` blindly can be lied to by every client it has.

## Capture the identity, then assert

The practice task makes two requests -- an honest one and a spoofing one -- captures the fields the
backend reported for each, and asserts the invariants: the backend saw `proto=https` across the
termination boundary, the honest request's real client address matched, and the spoofed
`X-Forwarded-For` did *not* change the address the proxy observed first-hand.

```task
id: tls-forward-identity
title: "Terminate TLS and resist a spoof"
goal: |
  The setup has built a network `tls`, a plain-HTTP `backend` that reports `proto=`, `xreal=`, `xff=`
  and `remote=` as it received them, a `proxy` that terminates TLS on 443 with a self-signed cert and
  forwards X-Real-IP (from the observed address), X-Forwarded-For (appended) and X-Forwarded-Proto,
  and a `client` with curl installed.

  Make two HTTPS requests through the proxy and capture what the backend reported:

  1. An honest request to `https://proxy/`. Capture the event `honest` with field `proto=<the proto=
     value the backend returned>`, and field `realclient=yes` if the backend's `xreal=` equals the
     client's own address on the `tls` network (`realclient=no` otherwise).
  2. A spoofing request to `https://proxy/` that sends the header `X-Forwarded-For: 203.0.113.9`.
     Capture the event `spoof` with field `realip_safe=yes` if the backend's `xreal=` is still the
     client's real address and NOT `203.0.113.9` (`realip_safe=no` otherwise).

  Use `curl -sk` so the self-signed certificate is accepted; pull a `k=v` field out with `sed`.
hints:
  - "The client's own address is `docker exec client hostname -i | awk '{print $1}'`."
  - "Send the forged header with `curl -sk https://proxy/ -H 'X-Forwarded-For: 203.0.113.9'`."
  - "Grab a field: `echo \"$line\" | sed -n 's/.*xreal=\\([^ ]*\\).*/\\1/p'` gives the xreal= value."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f backend proxy client >/dev/null 2>&1
  docker network rm tls >/dev/null 2>&1
  docker network create tls >/dev/null
  docker run -d --name backend --network tls nginx:1.27-alpine >/dev/null
  docker run -d --name proxy   --network tls nginx:1.27-alpine >/dev/null
  docker run -d --name client  --network tls alpine:3.21 tail -f /dev/null >/dev/null
  docker exec backend sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgc2VydmVyX25hbWUgXzsKICBsb2NhdGlvbiAvIHsKICAgIGRlZmF1bHRfdHlwZSB0ZXh0L3BsYWluOwogICAgcmV0dXJuIDIwMCAicHJvdG89JGh0dHBfeF9mb3J3YXJkZWRfcHJvdG8geHJlYWw9JGh0dHBfeF9yZWFsX2lwIHhmZj0kaHR0cF94X2ZvcndhcmRlZF9mb3IgcmVtb3RlPSRyZW1vdGVfYWRkciI7CiAgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf'
  docker exec backend nginx -s reload
  docker exec proxy sh -c 'apk add --no-cache openssl >/dev/null && mkdir -p /etc/nginx/tls'
  docker exec proxy openssl req -x509 -newkey rsa:2048 -nodes -keyout /etc/nginx/tls/key.pem -out /etc/nginx/tls/cert.pem -days 2 -subj "/CN=shop.test" >/dev/null 2>&1
  docker exec proxy sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gNDQzIHNzbDsKICBzZXJ2ZXJfbmFtZSBfOwoKICBzc2xfY2VydGlmaWNhdGUgICAgIC9ldGMvbmdpbngvdGxzL2NlcnQucGVtOwogIHNzbF9jZXJ0aWZpY2F0ZV9rZXkgL2V0Yy9uZ2lueC90bHMva2V5LnBlbTsKCiAgbG9jYXRpb24gLyB7CiAgICBwcm94eV9wYXNzIGh0dHA6Ly9iYWNrZW5kOwogICAgcHJveHlfc2V0X2hlYWRlciBIb3N0ICAgICAgICAgICAgICAkaG9zdDsKICAgIHByb3h5X3NldF9oZWFkZXIgWC1SZWFsLUlQICAgICAgICAgJHJlbW90ZV9hZGRyOwogICAgcHJveHlfc2V0X2hlYWRlciBYLUZvcndhcmRlZC1Gb3IgICAkcHJveHlfYWRkX3hfZm9yd2FyZGVkX2ZvcjsKICAgIHByb3h5X3NldF9oZWFkZXIgWC1Gb3J3YXJkZWQtUHJvdG8gJHNjaGVtZTsKICB9Cn0K | base64 -d > /etc/nginx/conf.d/default.conf'
  docker exec proxy nginx -s reload
  docker exec client sh -c 'apk add --no-cache curl >/dev/null'
  wait-for "docker exec client curl -sk https://proxy/ -o /dev/null" --timeout 30
checks:
  - name: "the backend learned the client used https across the termination boundary"
    run: assert-evidence honest --where proto=https >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the honest request's real client address reached the backend"
    run: assert-evidence honest --where realclient=yes >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "a spoofed X-Forwarded-For did not change the address the proxy observed"
    run: assert-evidence spoof --where realip_safe=yes >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  myip=$(docker exec client hostname -i | awk '{print $1}')
  h=$(docker exec client curl -sk https://proxy/)
  proto=$(echo "$h" | sed -n 's/.*proto=\([^ ]*\).*/\1/p')
  xreal=$(echo "$h" | sed -n 's/.*xreal=\([^ ]*\).*/\1/p')
  cap honest proto="$proto"
  if [ "$xreal" = "$myip" ]; then cap honest realclient=yes; else cap honest realclient=no; fi
  s=$(docker exec client curl -sk https://proxy/ -H 'X-Forwarded-For: 203.0.113.9')
  sxreal=$(echo "$s" | sed -n 's/.*xreal=\([^ ]*\).*/\1/p')
  if [ "$sxreal" = "$myip" ] && [ "$sxreal" != "203.0.113.9" ]; then cap spoof realip_safe=yes; else cap spoof realip_safe=no; fi
```

```console runnable
$ docker rm -f backend proxy client
backend
proxy
client
$ docker network rm tls
tls
```

TLS termination moves certificates and crypto to one tier and lets the proxy read what it forwards,
at the price of hiding the client from the backend. The proxy puts the client back with headers --
`X-Forwarded-Proto` for the scheme, `X-Real-IP` and `X-Forwarded-For` for the address -- and the one
that matters for security is the distinction between an address it observed and an address a client
claimed. The next lesson is about the connections themselves: how the proxy reuses them with the
client and with the backend, and what each choice costs the backend.

```quiz
id: tls-why-terminate
question: "Why is terminating TLS at the proxy, rather than passing encrypted traffic through to each backend, the common design?"
options:
  - text: "Certificates and crypto live in one tier, and because the proxy decrypts the request it can route, rewrite, cache and rate-limit on its contents -- which it cannot do with an opaque encrypted stream"
    correct: true
  - text: "Backends are not capable of speaking TLS, so the proxy must do it for them"
    correct: false
  - text: "TLS termination makes the connection faster by removing encryption end to end"
    correct: false
  - text: "It is required by HTTP; a backend may not receive a request over plain HTTP"
    correct: false
explain: "Termination concentrates certificate management and the cost of the handshake on one scalable tier, and it gives the proxy the decrypted request to work with -- the precondition for every layer-7 feature, since an encrypted stream can only be forwarded blindly. Backends can speak TLS; they simply do not need to behind a trusted private network. And the traffic from proxy to backend is still real HTTP, just unencrypted."
```

```quiz
id: tls-xfp
question: "A backend behind a TLS-terminating proxy needs to know whether the client used HTTPS -- for instance to set a Secure cookie. What should it read, and why not its own connection?"
options:
  - text: "X-Forwarded-Proto, because the proxy speaks plain HTTP to the backend, so the backend's own connection is always http and tells it nothing about the client's scheme"
    correct: true
  - text: "Its own connection's scheme, which the proxy preserves end to end"
    correct: false
  - text: "The X-Real-IP header, which encodes the scheme in its format"
    correct: false
  - text: "Nothing is needed; a backend behind a proxy never sets Secure cookies"
    correct: false
explain: "After termination the proxy-to-backend connection is plain HTTP, so the backend inspecting its own scheme always sees http regardless of what the client used. The proxy carries the client's real scheme in X-Forwarded-Proto. A backend that ignores it and trusts its own connection will refuse to set Secure cookies, or build http:// redirects, for clients who actually arrived over HTTPS."
```

```quiz
id: tls-spoof
question: "A client sends `X-Forwarded-For: 203.0.113.9` to an edge proxy that uses `$proxy_add_x_forwarded_for` and sets X-Real-IP from `$remote_addr`. What does the backend see, and which value is trustworthy?"
options:
  - text: "X-Forwarded-For has 203.0.113.9 as its first entry (the client forged it); X-Real-IP is the client's actual address, because the proxy set it from the connection it observed, which no header can change"
    correct: true
  - text: "Both headers show 203.0.113.9, since the proxy trusts what the client sent"
    correct: false
  - text: "Both headers show the client's real address; nginx strips forged X-Forwarded-For automatically"
    correct: false
  - text: "X-Forwarded-For is empty because the forged value is rejected, and X-Real-IP is 203.0.113.9"
    correct: false
explain: "$proxy_add_x_forwarded_for appends the observed address to whatever the client sent, so the forged 203.0.113.9 lands first -- exactly where naive 'the client is the first XFF entry' code looks. $remote_addr is the peer address of the TCP connection the proxy is actually handling, which a request header cannot alter, so X-Real-IP stays correct. At an untrusted edge you reset X-Forwarded-For rather than append, or trust only the observed address; append only behind a proxy you trust, which is what nginx's set_real_ip_from encodes."
```
