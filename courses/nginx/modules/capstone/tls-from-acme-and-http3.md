---
id: tls-from-acme-and-http3
title: "TLS from ACME, and HTTP/3"
summary: "Move the front door to HTTPS. Its certificate comes from the lab's ACME CA, Pebble, through nginx's ACME module, and renews without a person; port 80 only redirects, while the module still answers the CA's challenges there. TLS 1.2 and 1.3 with a shared session cache, HSTS and two more security headers on every answer, and no OCSP stapling, for a reason. Then HTTP/3 on UDP 443, advertised with Alt-Svc and checked with openssl s_client -quic."
minutes: 40
objectives:
  - "Get the front door's certificate from an ACME CA with acme_issuer, acme_certificate and the certificate variables"
  - "Redirect port 80 to HTTPS with a 308 while the ACME module answers HTTP-01 challenges on the same port"
  - "Set the TLS protocols and a shared session cache in a snippet, and say why this door staples no OCSP response"
  - "Send HSTS and other security headers on every answer, error pages too, and keep them in locations with add_header_inherit merge"
  - "Serve HTTP/3 on UDP 443 next to HTTP/1.1 and HTTP/2 on TCP, advertise it with Alt-Svc, and check it with openssl s_client -quic"
sources:
  - title: "nginx: ngx_http_acme_module"
    url: https://nginx.org/en/docs/http/ngx_http_acme_module.html
  - title: "nginx: ngx_http_ssl_module"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html
  - title: "nginx: ngx_http_v3_module"
    url: https://nginx.org/en/docs/http/ngx_http_v3_module.html
  - title: "nginx: ngx_http_headers_module"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html
resources:
  - title: "RFC 6797: HTTP Strict Transport Security"
    url: https://www.rfc-editor.org/rfc/rfc6797
    kind: spec
  - title: "RFC 7838: HTTP Alternative Services"
    url: https://www.rfc-editor.org/rfc/rfc7838
    kind: spec
---

## Where this lesson starts

The previous lesson left a plain-HTTP skeleton. Rebuild it, since every lesson starts from the stock configuration; this is the same script the previous lesson's task solution runs, and it waits until the health page answers:

```sh runnable
@include shared/stage1.sh
@include shared/apply.sh
```

The requirements this lesson meets:

- **R1**: HTTPS only, with a certificate from an ACME CA that renews without a person; HTTP redirected to HTTPS; HSTS; TLS 1.2 and 1.3 only.
- **R2**: HTTP/2, and HTTP/3 on UDP 443, advertised with `Alt-Svc`.

## Pebble, the lab's ACME CA

On a real server the CA is Let's Encrypt or another public one. In the lab it is Pebble, the ACME test server, with its own DNS that answers `127.0.0.1` for every name, so it can reach this node's port 80 for `www.example.test`:

```console runnable
$ nlab acme
pebble: directory https://localhost:14000/dir (API certificate's root /etc/nlab/pebble/pebble.minica.pem), DNS on 127.0.0.1:8053, roots at https://localhost:15000/roots/0

$ curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o ~/lab/pebble-root.pem https://localhost:15000/roots/0; openssl x509 -in ~/lab/pebble-root.pem -noout -subject
subject=CN=Pebble Root CA 2b7a1d
```
<!-- capture: the root's name; its suffix changes every time Pebble starts -->

- **`--cacert /etc/nlab/pebble/pebble.minica.pem`**: Pebble's own API runs on a certificate from another small CA, which is not in the system store either.
- **`/roots/0`**: the root that signs the certificates Pebble issues. Pebble makes a new one each time it starts, so the smoke test and every check fetch it fresh into `~/lab/pebble-root.pem`. A browser trusts Let's Encrypt's root out of the box; here curl is told to trust this one.

## The ACME module

nginx's ACME module ships as a package and is installed, not loaded. Load it at the top of `nginx.conf`, as [[certificates-and-acme]] did, and define the issuer in `conf.d/10-acme.conf`:

```sh runnable
grep -q 'ngx_http_acme_module' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_acme_module.so;' /etc/nginx/nginx.conf
sudo tee /etc/nginx/conf.d/10-acme.conf > /dev/null <<'EOF'
# Certificates from the lab's ACME CA, Pebble
resolver 127.0.0.1:8053;

acme_issuer pebble {
    uri                     https://localhost:14000/dir;
    ssl_trusted_certificate /etc/nlab/pebble/pebble.minica.pem;
    profile                 default;
    accept_terms_of_service;
}

acme_shared_zone zone=ngx_acme_shared:1M;
EOF
```

- **`grep -q ... || sudo sed -i '1i ...'`**: add the `load_module` line only when it is not there yet, so the block can run twice. `load_module` is valid only in the main context, before `events` and `http`.
- **`resolver 127.0.0.1:8053;`**: the module finds the CA with nginx's own resolver, which never reads `/etc/hosts`; in the lab that is Pebble's DNS. On a real server, a resolver you trust.
- **`acme_issuer pebble { ... }`**: the CA and the account on it. **`uri`** is the directory URL, "This directive is mandatory"; **`ssl_trusted_certificate`** is the CA for Pebble's API certificate; **`profile default`** asks for Pebble's 90-day profile (Pebble picks one at random otherwise); **`accept_terms_of_service`** agrees to the CA's terms, which Pebble and Let's Encrypt require.
- **`acme_shared_zone zone=ngx_acme_shared:1M;`**: the shared memory for the certificates, keys and pending challenges. The default is 256k.
- The module keeps its account key and certificates on disk too, in `state_path`, by default `acme_pebble` under `/var/cache/nginx`, so a restart serves at once instead of asking the CA again.

## TLS settings and security headers

Two snippets, so that a second HTTPS server later uses the same settings:

```sh runnable
sudo tee /etc/nginx/snippets/tls.conf > /dev/null <<'EOF'
# TLS settings for every HTTPS server
ssl_protocols       TLSv1.2 TLSv1.3;
ssl_session_cache   shared:SSL:10m;
ssl_session_timeout 1h;
ssl_session_tickets off;
EOF
sudo tee /etc/nginx/snippets/security-headers.conf > /dev/null <<'EOF'
# Headers for every HTTPS response, error pages included
add_header Strict-Transport-Security "max-age=63072000" always;
add_header X-Content-Type-Options    nosniff always;
add_header Referrer-Policy           strict-origin-when-cross-origin always;
EOF
```

- **`ssl_protocols TLSv1.2 TLSv1.3;`** is already the default, "used by default since 1.23.4". Writing it makes the policy visible in `nginx -T` and keeps it if a default ever changes ([[tls-in-nginx]]).
- **`ssl_session_cache shared:SSL:10m;`**: a session cache all workers share; "one megabyte can store about 4000 sessions", so about 40,000 here. The default is `none`. A returning client resumes its session with a short handshake.
- **`ssl_session_timeout 1h;`**: how long a session can be resumed; the default is 5 minutes.
- **`ssl_session_tickets off;`**: no session tickets, so resumption goes through the server's cache. A ticket is encrypted with a key nginx keeps in memory; whoever steals that key can read every session it covered, and nginx keeps it until a restart. With tickets off and the cache on, resumption still works.
- **`Strict-Transport-Security "max-age=63072000"`**: HSTS for two years. A browser that saw this over HTTPS goes straight to HTTPS for this name for that long, even when a link says `http://`. No `includeSubDomains` and no `preload` here: both bind every name under the domain, and a preload list entry takes months to remove. Add them only when every subdomain serves HTTPS.
- **`X-Content-Type-Options nosniff`**: the browser uses the `Content-Type` nginx sent and does not guess. **`Referrer-Policy strict-origin-when-cross-origin`**: other sites see only this site's origin, never its paths ([[headers-and-cors]]).
- **`always`**: add the header to every answer, `404`, `429` and `502` included. Without it, `add_header` acts only on 200, 201, 204, 206, 301, 302, 303, 304, 307 and 308.

**No OCSP stapling.** `ssl_stapling` stays at its default, `off`. Pebble in this lab runs no OCSP responder, and its certificates name none; Let's Encrypt ended its OCSP service in 2025, so its certificates name none either. Stapling is for CAs that still answer OCSP, as [[certificates-and-acme]] showed; with no responder URL, nginx would only log a warning.

## The servers

`60-front.conf` now holds two servers: port 80 that only redirects, and 443 that serves, over TCP and QUIC:

```sh runnable
sudo tee /etc/nginx/conf.d/60-front.conf > /dev/null <<'EOF'
# The front door for www.example.test: port 80 only redirects, 443 serves over TCP and QUIC
server {
    listen 80;
    server_name www.example.test;
    server_tokens off;
    return 308 https://$host$request_uri;
}

server {
    listen 443 quic reuseport;
    listen 443 ssl;
    http2 on;
    server_name www.example.test;
    server_tokens off;

    acme_certificate      pebble;
    ssl_certificate       $acme_certificate;
    ssl_certificate_key   $acme_certificate_key;
    ssl_certificate_cache max=2;
    include snippets/tls.conf;

    add_header_inherit merge;
    include snippets/security-headers.conf;
    add_header Alt-Svc 'h3=":443"; ma=86400' always;

    gzip       on;
    gzip_vary  on;
    gzip_types text/css application/javascript application/json image/svg+xml;

    root /home/learner/lab/site;

    include front.d/*.conf;
}
EOF
```

The port 80 server:

- **`return 308 https://$host$request_uri;`**: every request goes to the same URL over HTTPS. `308` keeps the method and the body, where `301` lets a client turn a `POST` into a `GET` ([[rewrites-and-redirects]]).
- The CA's challenge requests, `GET /.well-known/acme-challenge/TOKEN`, arrive here too, and are not redirected: the module answers them in the post-read phase, before the `return` of the rewrite phase runs. The docs' example says it plainly: "listener on port 80 is required to process ACME HTTP-01 challenges".

The 443 server:

- **`listen 443 quic reuseport;`** and **`listen 443 ssl;`**: HTTP/3 over QUIC on UDP 443, and TLS on TCP 443 for HTTP/1.1 and HTTP/2. The docs recommend "the same port for http/3 and https". `reuseport` gives every worker its own UDP socket, so the kernel sends each QUIC connection's packets to one worker; only one server may set it for a given address and port ([[http2-and-http3]]).
- **`http2 on;`**: HTTP/2 on the TCP listener, chosen by ALPN.
- **`acme_certificate pebble;`**: a certificate from the issuer `pebble`, for the names in `server_name`. **`ssl_certificate $acme_certificate;`** and **`ssl_certificate_key $acme_certificate_key;`**: the module's variables, a certificate loaded per handshake, so a renewed one is served without a reload. **`ssl_certificate_cache max=2;`** (since 1.27.4) keeps the parsed certificate and key between handshakes instead of parsing them every time.
- **`include snippets/tls.conf;`** and **`include snippets/security-headers.conf;`**: the two snippets.
- **`add_header_inherit merge;`** (since 1.29.3): a location with an `add_header` of its own, such as the cache status header of a later lesson, would otherwise lose all of the server's headers, HSTS included; "The merge parameter enables appending values from the previous level to the values defined at the current level" ([[the-configuration-language]]).
- **`add_header Alt-Svc 'h3=":443"; ma=86400' always;`**: tells a browser that reached this server over TCP that HTTP/3 is on UDP port 443 of the same name, for a day. A browser's first visit is always over TCP; HTTP/3 starts from the next connection.
- **`gzip`**, **`root`** and **`include front.d/*.conf;`**: moved from the old port-80 server, unchanged. The files in `front.d` did not change at all.

## Apply, and wait for the certificate

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -fsS -m 5 -o /dev/null --cacert ~/lab/pebble-root.pem https://www.example.test/healthz 2>/dev/null || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://www.example.test/healthz
ok
```

After the reload the module creates an account at Pebble, orders a certificate for `www.example.test`, answers Pebble's HTTP-01 challenge on port 80 and fetches the certificate, all in a few seconds. Until then the TLS handshake fails, which is what the loop waits out. The module logs its progress at `info`, below the stock `notice` level; a failure shows as a `[warn]` or `[error]` line with `acme issuer:` in it:

```console runnable
$ grep -cE '\[(warn|error)\].*acme issuer' /var/log/nginx/error.log; grep acme-challenge /var/log/nginx/access.log | tail -n 1 | cut -d'"' -f2,3
0
GET /.well-known/acme-challenge/kM4rP2... HTTP/1.1" 200
```
<!-- capture: no acme warnings; the challenge request answered 200 on port 80 (the token varies; on some runs Pebble asks more than once) -->

The challenge request went to the port-80 server, which redirects everything else, and got a `200`, from the module. Pebble's validator asked from this machine, as Let's Encrypt's would ask from the internet.

## Check it from outside

**The certificate.** Its issuer must be Pebble's current intermediate:

```console runnable
$ echo | timeout 10 openssl s_client -connect www.example.test:443 -servername www.example.test 2>/dev/null | openssl x509 -noout -issuer -subject -dates
issuer=CN=Pebble Intermediate CA 5c41d9
subject=
notBefore=Nov 18 10:10:00 2026 GMT
notAfter=Feb 16 10:09:59 2027 GMT

$ curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:15000/intermediates/0 | openssl x509 -noout -subject
subject=CN=Pebble Intermediate CA 5c41d9
```
<!-- capture: the intermediate's name (it changes with every Pebble start) matches in both; Pebble leaves the subject empty and puts the name in the SAN; the 90-day dates -->

- **`openssl s_client -connect ... -servername www.example.test`**: a TLS handshake with SNI, as a browser makes; **`openssl x509 -noout -issuer -subject -dates`** prints who signed the certificate, whom it is for, and its validity. Pebble, like Let's Encrypt for most names, leaves the subject empty and puts the name in the Subject Alternative Name.
- **90 days** between `notBefore` and `notAfter`: the `default` profile. The module renews at about two thirds of the lifetime, or when the CA's renewal information says so; the failure drill makes the CA say so.

**The protocols.** TLS 1.2 and 1.3, each forced in turn:

```console runnable
$ for v in -tls1_2 -tls1_3; do echo | timeout 10 openssl s_client $v -connect www.example.test:443 -servername www.example.test 2>/dev/null | grep -E '^ *Protocol *:' | head -n 1; done
    Protocol  : TLSv1.2
    Protocol  : TLSv1.3
```
<!-- capture: the lines as OpenSSL 3.5 prints them in the session block -->

`-tls1_2` and `-tls1_3` let the client offer only that version. TLS 1.1 is off on both sides; `testssl.sh --protocols https://www.example.test/` lists all of them with one command, as [[tls-in-nginx]] did.

**The redirect and the headers:**

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' 'http://www.example.test/assets/app.css?v=2'
308 https://www.example.test/assets/app.css?v=2

$ curl -sS -m 10 --cacert ~/lab/pebble-root.pem -D - -o /dev/null https://www.example.test/nothing | tr -d '\r' | grep -iE '^(HTTP|server|strict-transport|x-content-type|referrer-policy|alt-svc)'
HTTP/2 404
server: nginx
strict-transport-security: max-age=63072000
x-content-type-options: nosniff
referrer-policy: strict-origin-when-cross-origin
alt-svc: h3=":443"; ma=86400
```
<!-- capture: the 404's headers over HTTP/2, in this order -->

- **`308`** with the path and the query string kept, from `$request_uri`.
- **`HTTP/2 404`**: curl negotiated HTTP/2 by ALPN, so header names come in lower case. A `404`, and still every header, because of `always`.

**HTTP/3.** curl on this node has no HTTP/3, so ask with OpenSSL, and look at the sockets:

```console runnable
$ timeout 10 openssl s_client -quic -alpn h3 -connect www.example.test:443 -servername www.example.test < /dev/null 2>/dev/null | grep -E '^(Protocol:|ALPN protocol)'
Protocol: QUICv1
ALPN protocol: h3

$ echo "UDP sockets on 443: $(ss -Hlun 'sport = :443' | wc -l), workers: $(pgrep -c -P "$(cat /run/nginx.pid)")"
UDP sockets on 443: 4, workers: 4
```
<!-- capture: the two QUIC lines; the socket count equals the worker count, both the host's CPU count (4 is an example) -->

- **`Protocol: QUICv1`** and **`ALPN protocol: h3`**: a QUIC version 1 connection that agreed on HTTP/3.
- **One UDP socket per worker**: `reuseport`. **`pgrep -c -P PID`** counts the master's children, the workers; their number is this machine's CPU count, since the stock configuration says `worker_processes auto`.

**The smoke test:**

```console runnable
$ sh ~/lab/smoke.sh
PASS R1 http redirects to https
PASS R1 https, trusted
PASS R1 hsts
PASS R2 http/3
PASS R3 assets kept a year
PASS R3 pages compressed
FAIL R4 api through the group: got "", want "app"
FAIL R5 account through php-fpm: got "", want "php"
FAIL R6 api cache hits: got "", want "x-cache: hit"
FAIL R8 json access log: got "", want "true"
FAIL R8 metrics: got "0", want "1"
```

R1 to R3 pass. R3 passed now, not in the last lesson, only because every check asks over HTTPS; the files behind it are the same.

## Why the redirect and HSTS go together

The first time someone types `www.example.test`, the browser asks over HTTP. That one request is open to anyone on the path, who could answer it instead of nginx. The `308` sends the browser to HTTPS, and the `Strict-Transport-Security` header on the HTTPS answer makes the browser skip HTTP for two years. A browser ignores HSTS sent over plain HTTP, which is why the port-80 server does not send it. Only the HSTS preload list, built into browsers, protects the very first visit.

```mistakes
- **Redirecting the ACME challenge path to HTTPS.** With nginx's module it does not matter, since it answers first; with certbot's webroot or another client behind nginx, a `location /.well-known/acme-challenge/` must answer over HTTP.
- **`add_header` without `always`.** The security headers vanish from `404`, `429` and `502` pages.
- **A location's own `add_header` without `add_header_inherit merge`.** That location loses HSTS and every other server-level header.
- **`includeSubDomains` or `preload` on the first day.** Every name under the domain must serve HTTPS for years after.
- **`reuseport` on a second server's `listen 443 quic`.** Only one server may set it for an address and port; `nginx -t` refuses the second.
- **Turning on `ssl_stapling` for a CA without OCSP.** It does nothing but log warnings.
```

## Practice

```quiz
id: ta-challenge
question: "The port-80 server answers every request with `return 308`. How does Pebble's HTTP-01 challenge still succeed?"
options:
  - "Pebble follows the redirect to HTTPS"
  - text: "The ACME module answers challenge requests in the post-read phase, before the rewrite phase where return runs"
    correct: true
  - "The module uses TLS-ALPN-01 on port 443 instead"
  - "It does not; a location for /.well-known/acme-challenge/ is required"
explain: "The module answers its own tokens on any server listening on port 80, before any location or return."
```

```quiz
id: ta-always
question: "Why does every `add_header` in the security snippet end in `always`?"
options:
  - "So the header is sent over HTTP/3 too"
  - text: "Without it, the header is added only to answers such as 200, 301 or 304, not to 404, 429 or 502"
    correct: true
  - "So that locations inherit it"
  - "It makes the header override one from the back end"
explain: "always (since 1.7.5) adds the header regardless of the response code."
```

```quiz
id: ta-altsvc
question: "A browser visits `https://www.example.test/` for the first time. Which protocol carries that first request?"
options:
  - "HTTP/3, because the server listens on UDP 443"
  - text: "HTTP/2 or HTTP/1.1 over TCP; the Alt-Svc header in the answer tells the browser it may use HTTP/3 from then on"
    correct: true
  - "HTTP/1.0, then an upgrade"
  - "QUIC, since HSTS requires it"
explain: "A browser learns about HTTP/3 from Alt-Svc (or an HTTPS DNS record) on an earlier answer."
```

```quiz
id: ta-tickets
question: "With `ssl_session_tickets off;` and `ssl_session_cache shared:SSL:10m;`, what happens when a client returns ten minutes later?"
options:
  - "It must do a full handshake, since tickets are off"
  - text: "It resumes its session from the shared cache, which every worker can read, for up to the one-hour timeout"
    correct: true
  - "It resumes only if it reaches the same worker"
  - "nginx refuses the connection"
explain: "The server-side cache does resumption without a ticket key in nginx's memory that could decrypt old sessions if stolen."
```

```quiz
id: ta-ocsp
question: "Why does this front door not turn on `ssl_stapling`?"
options:
  - "nginx cannot staple with a certificate loaded from a variable"
  - "HTTP/3 forbids stapling"
  - text: "Its CA runs no OCSP responder, as Let's Encrypt no longer does since 2025, so there is nothing to staple"
    correct: true
  - "Stapling is NGINX Plus only"
explain: "Stapling fetches the CA's OCSP answer and sends it in the handshake; without a responder URL in the certificate there is none to fetch."
```

```task
id: ta-https
title: Put the front door on HTTPS and HTTP/3
goal: |
  The setup rebuilt the skeleton of the previous lesson: `www.example.test` on plain HTTP, with its files in `/etc/nginx/front.d`. Move it to HTTPS, as this lesson did:

  - a certificate from Pebble (directory `https://localhost:14000/dir`, its API's root `/etc/nlab/pebble/pebble.minica.pem`, the `default` profile) through the ACME module;
  - port 80 answers every request with a `308` to the same URL over HTTPS;
  - on every HTTPS answer, a `404` too: `Strict-Transport-Security: max-age=63072000` and `Alt-Svc: h3=":443"; ma=86400`;
  - HTTP/3 on UDP 443;
  - the site and `/healthz` as before, now over HTTPS.
hints:
  - "`nlab acme`, then `load_module modules/ngx_http_acme_module.so;` at the top of `nginx.conf`, and `resolver 127.0.0.1:8053;` with an `acme_issuer` block."
  - "`listen 443 quic reuseport;` and `listen 443 ssl;` in one server, with `acme_certificate pebble;` and the two variables."
  - "`add_header ... always;` for both headers, and `include front.d/*.conf;` in the new server."
setup: |
  @include shared/stage1.sh
  @include shared/apply.sh
checks:
  - name: The certificate is issued by Pebble's intermediate
    run: |
      p=$(curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:15000/intermediates/0 2>&1 | openssl x509 -noout -subject 2>&1 | sed -n 's/.*CN *= *//p')
      s=$(echo | timeout 10 openssl s_client -connect 127.0.0.1:443 -servername www.example.test 2>/dev/null | openssl x509 -noout -issuer 2>&1 | sed -n 's/.*CN *= *//p')
      if [ -n "$p" ] && [ "$s" = "$p" ]; then echo "issued by Pebble"; else echo "served issuer: ${s:-none}; Pebble's intermediate: ${p:-unknown}"; fi
    expect: issued by Pebble
    within: 90
  - name: Port 80 redirects to the same URL over HTTPS
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}' 'http://www.example.test/assets/app.css?v=2' 2>&1
    expect: "308 https://www.example.test/assets/app.css?v=2"
    within: 30
  - name: HSTS and Alt-Svc on a 404
    run: |
      r=$(mktemp); curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o "$r" https://localhost:15000/roots/0 2>&1
      curl -sS -m 10 --cacert "$r" -D - -o /dev/null https://www.example.test/nothing 2>&1 | tr -d '\r' | grep -iE '^(strict-transport-security|alt-svc):' | tr 'A-Z' 'a-z' | sort | paste -sd ' ' -; rm -f "$r"
    expect: 'alt-svc: h3=":443"; ma=86400 strict-transport-security: max-age=63072000'
    within: 30
  - name: HTTP/3 over QUIC on UDP 443
    run: timeout 10 openssl s_client -quic -alpn h3 -connect www.example.test:443 -servername www.example.test < /dev/null 2>/dev/null | grep -E '^(Protocol:|ALPN protocol)' | paste -sd ' ' -
    expect: "Protocol: QUICv1 ALPN protocol: h3"
    within: 30
  - name: The site and the health page over HTTPS, trusted through Pebble's root
    run: |
      r=$(mktemp); curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o "$r" https://localhost:15000/roots/0 2>&1
      echo "$(curl -sS -m 10 --cacert "$r" https://www.example.test/ 2>&1 | grep -c '<h1>The front door</h1>') $(curl -sS -m 10 --cacert "$r" https://www.example.test/healthz 2>&1)"; rm -f "$r"
    expect: 1 ok
    within: 30
solution: |
  @include shared/stage2.sh
  @include shared/apply.sh
```
