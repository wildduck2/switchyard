---
id: sni-and-several-certificates
title: "SNI, several certificates and ssl_reject_handshake"
summary: "Many HTTPS sites share one address because the client names the site in its first message. Watch SNI pick the server and its certificate while the Host header picks the server for the request, cover several names with SAN and wildcard certificates, serve an RSA and an ECDSA certificate from one server and see which client gets which, and stop handing your certificate to anyone who asks with ssl_reject_handshake."
minutes: 40
objectives:
  - "Explain why HTTPS needed one address per site before SNI, and how nginx picks a server from the name in the ClientHello"
  - "Tell the certificate's server (chosen by SNI) from the request's server (chosen by Host), and predict what a mismatch does"
  - "Cover several names with SAN and wildcard certificates, and know what a wildcard does not match"
  - "Serve RSA and ECDSA certificates from one server with two `ssl_certificate` pairs, and show which one a client gets with `openssl s_client -sigalgs` and `$ssl_sigalg`"
  - "Refuse handshakes for unknown names and clients without SNI with `ssl_reject_handshake`, and answer unknown Host headers with 421"
sources:
  - title: "nginx: Configuring HTTPS servers (name-based HTTPS servers, several names, SNI)"
    url: https://nginx.org/en/docs/http/configuring_https_servers.html
  - title: "nginx: ngx_http_ssl_module"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html
  - title: "nginx: ngx_stream_ssl_module (ssl_reject_handshake since 1.25.5)"
    url: https://nginx.org/en/docs/stream/ngx_stream_ssl_module.html
  - title: "nginx: Server names"
    url: https://nginx.org/en/docs/http/server_names.html
  - title: "nginx: CHANGES"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: src/http/ngx_http_request.c (ngx_http_ssl_servername, ngx_http_set_virtual_server)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.c
  - title: "openssl-s_client(1), OpenSSL 3.5 (-servername, -noservername, -sigalgs)"
    url: https://docs.openssl.org/3.5/man1/openssl-s_client/
resources:
  - title: "RFC 6066, section 3: Server Name Indication"
    url: https://www.rfc-editor.org/rfc/rfc6066.html#section-3
    kind: spec
    note: "The extension itself: host names only, no IP addresses, and the unrecognized_name alert."
  - title: "RFC 6125: Representation and Verification of Domain-Based Application Service Identity"
    url: https://www.rfc-editor.org/rfc/rfc6125.html
    kind: spec
    note: "How a client matches a name against a certificate, wildcards included."
---

## One address, many sites

[Configuring HTTPS servers](https://nginx.org/en/docs/http/configuring_https_servers.html) starts its section on name-based servers with the problem. Two servers on one address and port, each with its own certificate: "a browser receives the default server's certificate ... regardless of the requested server name. This is caused by SSL protocol behaviour. The SSL connection is established before the browser sends an HTTP request and nginx does not know the name of the requested server." The guide's "oldest and most robust method" is "to assign a separate IP address for every HTTPS server".

The general fix is TLS Server Name Indication, "SNI, RFC 6066, which allows a browser to pass a requested server name during the SSL handshake and, therefore, the server will know which certificate it should use for the connection". It is "a mandatory-to-implement extension in TLSv1.3". Two limits the guide names: "Only domain names can be passed in SNI", so a client that connects to an IP address sends none; and nginx and the OpenSSL it runs with must both support it, which `nginx -V` reports:

```console runnable
$ nginx -V 2>&1 | grep SNI
TLS SNI support enabled
```

- **`nginx -V`** prints the version, the build options and this line on stderr; **`2>&1`** sends it into the pipe.

How nginx uses the name: when the ClientHello arrives, nginx looks the name up among the `server_name`s of the servers on that address and port, with the same rules it uses for the `Host` header ([[servers-and-locations]]): exact names, then wildcards, then regular expressions. The server it finds supplies the certificate and its TLS settings. No name, or a name no server has, means the default server.

## Two sites, two certificates

```console runnable
$ nlab cert www.example.test; nlab cert api.example.test
/home/learner/lab/certs/www.example.test.crt and www.example.test.key for www.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
/home/learner/lab/certs/api.example.test.crt and api.example.test.key for api.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```

```sh runnable
sudo tee /etc/nginx/conf.d/sni.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
    default_type text/plain;
    return 200 "www sni=$ssl_server_name host=$host\n";
}
server {
    listen 443 ssl;
    server_name api.example.test;
    ssl_certificate     /home/learner/lab/certs/api.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/api.example.test.key;
    default_type text/plain;
    return 200 "api sni=$ssl_server_name host=$host\n";
}
EOF
```

- **No `default_server`**: the first server listening on 443 that nginx reads is the default one, here `www`. `conf.d/*.conf` is read in alphabetical order, and `default.conf` listens only on port 80.
- **`$ssl_server_name`** "returns the server name requested through SNI" (1.7.0); empty when the client sent none.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://api.example.test/ 2>/dev/null | grep -q '^api' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for n in www.example.test api.example.test example.test 127.0.0.1; do printf '%-17s ' $n; timeout 10 openssl s_client -connect $n:443 < /dev/null 2>/dev/null | openssl x509 -noout -subject; done
www.example.test  subject=CN=www.example.test
api.example.test  subject=CN=api.example.test
example.test      subject=CN=www.example.test
127.0.0.1         subject=CN=www.example.test
```
<!-- capture: the subject format of OpenSSL 3.5's x509 -subject -->

- **`openssl s_client -connect NAME:443`** sends NAME as SNI, as long as NAME is a host name. For `127.0.0.1` it sends none. `-servername NAME` sets the SNI by hand and `-noservername` leaves it out.
- **`| openssl x509 -noout -subject`**: s_client prints the server's certificate in PEM among its other lines; `x509` reads the first PEM block from its input and prints its subject.
- **`printf '%-17s '`** pads the name to 17 characters, for the columns.
- **`example.test`** resolves to 127.0.0.1 too, but no server has that name: the default server's certificate, for `www`. So does the IP address, which has no SNI at all.

A client that sends SNI for one name and `Host` for another:

```console runnable
$ curl -sS -m 10 https://api.example.test/
api sni=api.example.test host=api.example.test

$ curl -sS -m 10 -H 'Host: api.example.test' https://www.example.test/
api sni=www.example.test host=api.example.test

$ curl -sS -m 10 -k https://127.0.0.1/
www sni= host=127.0.0.1
```
<!-- capture: that the second request is answered by the api server -->

- **The second request**: curl took SNI and the name it checks the certificate against from the URL, `www`, so the handshake used `www`'s server and certificate. Then nginx read `Host: api.example.test` and handed the request to `api`'s server. Two choices, two inputs: SNI picks the server for the handshake, `Host` the server for the request.
- **`-k`** tells curl not to verify the certificate, needed here since `127.0.0.1` is not in it. No SNI: the default server, and an empty `$ssl_server_name`.

The switch is normal: a browser with an HTTP/2 connection to `www` may send requests for `api` over it, if the certificate it got also covers `api` and the address is the same. nginx refuses the switch only when the server the request lands on checks client certificates (`ssl_verify_client`, [[mutual-tls-and-upstream-tls]]); then it answers 421 Misdirected Request, which since 1.11.0 tells the client to open a new connection for that name. A `Host` that matches no server on a connection with SNI goes to the default server, which the last section uses.

## Several names on one certificate

The guide names two older ways to put several sites on one address, both still in daily use. One certificate lists several names in the SubjectAltName field, though "the SubjectAltName field length is limited". Or a wildcard name: "A wildcard certificate secures all subdomains of the specified domain, but only on one level. This certificate matches `www.example.org`, but does not match `example.org` and `www.sub.example.org`."

`nlab cert` names the files after the first name, a wildcard's `*` written as `wildcard`:

```console runnable
$ nlab cert '*.example.test'
/home/learner/lab/certs/wildcard.example.test.crt and wildcard.example.test.key for *.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```

- **`'*.example.test'`**: quoted so the shell does not expand the `*` against file names.

```sh runnable
sudo tee /etc/nginx/conf.d/wild.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name example.test *.example.test;
    ssl_certificate     /home/learner/lab/certs/wildcard.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/wildcard.example.test.key;
    default_type text/plain;
    return 200 "wild sni=$ssl_server_name host=$host\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://shop.example.test/ 2>/dev/null | grep -q '^wild' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://shop.example.test/; curl -sS -m 10 https://www.example.test/
wild sni=shop.example.test host=shop.example.test
www sni=www.example.test host=www.example.test

$ curl -sS -m 10 https://example.test/ 2>&1 | head -n 1
curl: (60) SSL: no alternative certificate subject name matches target hostname 'example.test'
```
<!-- capture: curl 8.18's wording of error 60 -->

- **`shop`** matched the wildcard server name, and its certificate covers `shop`.
- **`www`** still went to the `www` server: an exact `server_name` beats a wildcard one, in SNI as in `Host`. The `*.example.test` server never sees it.
- **`example.test`** reached the wildcard server, which lists it, but the certificate does not: one level, as the guide says. nginx's name matching and the client's certificate check are separate rules, and only the second is about the certificate.

The guide's fix: "A certificate may contain exact and wildcard names in the SubjectAltName field". `nlab cert` puts every name it gets into the field:

```console runnable
$ nlab cert example.test '*.example.test'; openssl x509 -in ~/lab/certs/example.test.crt -noout -ext subjectAltName
/home/learner/lab/certs/example.test.crt and example.test.key for example.test *.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
X509v3 Subject Alternative Name: 
    DNS:example.test, DNS:*.example.test

$ sudo sed -i 's|wildcard\.example\.test|example.test|' /etc/nginx/conf.d/wild.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://example.test/ 2>/dev/null | grep -q '^wild' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://example.test/
wild sni=example.test host=example.test
```

- **`sed 's|wildcard\.example\.test|example.test|'`** points both lines at the new files; `\.` is a literal dot.

The guide adds that a certificate with several names is best placed at `http` level, so every server inherits "their single memory copy". Since 1.27.2 nginx reads a file several servers name only once anyway ([the first lesson](certificates-and-keys)); the `http` level still saves writing the same two lines in every server.

## RSA and ECDSA on one server

Since 1.11.0, `ssl_certificate` "can be specified multiple times to load certificates of different types, for example, RSA and ECDSA", each followed by its `ssl_certificate_key`, and each with its own chain since OpenSSL 1.0.2. ECDSA keys are smaller and much cheaper for the server to sign with; RSA is the type every client, however old, can use. With both, each client gets the best one it supports.

`nlab cert` makes ECDSA keys, and `nlab cert --rsa` RSA ones, but both name their files after the site, so the second would overwrite the first. Make both pairs by hand, with the lab CA as in [the first lesson](certificates-and-keys):

```sh runnable
mkdir -p ~/lab/dual
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out ~/lab/dual/rsa.key
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out ~/lab/dual/ecdsa.key
printf '%s\n' 'basicConstraints = critical, CA:FALSE' 'extendedKeyUsage = serverAuth' 'subjectAltName = DNS:static.example.test' > ~/lab/dual/site.ext
for t in rsa ecdsa; do
  openssl req -new -key ~/lab/dual/$t.key -subj /CN=static.example.test -out ~/lab/dual/$t.csr
  openssl x509 -req -in ~/lab/dual/$t.csr -CA /etc/nlab/ca/ca.crt -CAkey /etc/nlab/ca/ca.key -days 90 -extfile ~/lab/dual/site.ext -out ~/lab/dual/$t.crt
done
```

- **`-algorithm RSA -pkeyopt rsa_keygen_bits:2048`**: a 2048-bit RSA key, the smallest OpenSSL's default security level accepts. **`-algorithm EC -pkeyopt ec_paramgen_curve:P-256`**: an ECDSA key on P-256, the type `nlab cert` makes.
- **`site.ext`**: one extension file for both, since both certificates are for the same name; `printf '%s\n'` writes each argument as a line.
- **The loop** makes a request and signs it, once per key type.

```console runnable
$ for t in rsa ecdsa; do openssl x509 -in ~/lab/dual/$t.crt -noout -text | grep -o -E 'Public Key Algorithm: [A-Za-z-]+'; done
Public Key Algorithm: rsaEncryption
Public Key Algorithm: id-ecPublicKey
```

- **`x509 -noout -text`** prints the whole certificate; the line naming its key's algorithm is what tells the two apart. `rsaEncryption` is OpenSSL's name for an RSA key, `id-ecPublicKey` for an elliptic curve one.

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name static.example.test;
    ssl_certificate     /home/learner/lab/dual/rsa.crt;
    ssl_certificate_key /home/learner/lab/dual/rsa.key;
    ssl_certificate     /home/learner/lab/dual/ecdsa.crt;
    ssl_certificate_key /home/learner/lab/dual/ecdsa.key;
    default_type text/plain;
    return 200 "static $ssl_protocol $ssl_cipher $ssl_sigalg\n";
}
EOF
```

- **Two pairs**: the first `ssl_certificate_key` belongs to the first `ssl_certificate`, the second to the second. Swap two lines and `nginx -t` reports a key that does not match its certificate.
- **`$ssl_sigalg`** (1.29.3) "returns the signature algorithm for the server certificate", by its TLS name. It needs OpenSSL 3.5 and is "available only for new sessions".

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://static.example.test/ 2>/dev/null | grep -q '^static' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://static.example.test/
static TLSv1.3 TLS_AES_256_GCM_SHA384 ecdsa_secp256r1_sha256
```
<!-- capture: the value of $ssl_sigalg for curl's handshake -->

curl got the ECDSA certificate. Which one a client gets is OpenSSL's choice, from what the client offers:

- **In TLS 1.3**, from the client's `signature_algorithms` list: the first algorithm in it that one of the certificates can do. OpenSSL's clients list ECDSA first.
- **In TLS 1.2**, from the cipher suite: `ECDHE-ECDSA-...` needs the ECDSA certificate, `ECDHE-RSA-...` the RSA one.

`openssl s_client` can ask for each:

```console runnable
$ for s in ecdsa_secp256r1_sha256 rsa_pss_rsae_sha256; do timeout 10 openssl s_client -connect static.example.test:443 -sigalgs $s < /dev/null 2>/dev/null | openssl x509 -noout -text | grep -o -E 'Public Key Algorithm: [A-Za-z-]+'; done
Public Key Algorithm: id-ecPublicKey
Public Key Algorithm: rsaEncryption

$ timeout 10 openssl s_client -connect static.example.test:443 -tls1_2 -cipher ECDHE-RSA-AES128-GCM-SHA256 < /dev/null 2>/dev/null | openssl x509 -noout -text | grep -o -E 'Public Key Algorithm: [A-Za-z-]+'
Public Key Algorithm: rsaEncryption

$ printf 'GET / HTTP/1.1\r\nHost: static.example.test\r\nConnection: close\r\n\r\n' | timeout 10 openssl s_client -connect static.example.test:443 -sigalgs rsa_pss_rsae_sha256 -quiet 2>/dev/null | tail -n 1
static TLSv1.3 TLS_AES_256_GCM_SHA384 rsa_pss_rsae_sha256
```
<!-- capture: that the RSA client gets rsa_pss_rsae_sha256 in $ssl_sigalg -->

- **`-sigalgs ALG`**: the client offers only that signature algorithm. `ecdsa_secp256r1_sha256` is ECDSA on P-256 with SHA-256; `rsa_pss_rsae_sha256` is RSA-PSS with an ordinary RSA key, the RSA form TLS 1.3 allows.
- **`-tls1_2 -cipher ECDHE-RSA-AES128-GCM-SHA256`**: a TLS 1.2 client with one suite, which only the RSA certificate can serve.
- **The last command** sends a request through s_client as an RSA-only client, and nginx's variable names the algorithm it signed with.

## Refusing unknown names: ssl_reject_handshake

The default server answers every handshake that names no other server: scanners connecting by IP address, clients with a typo, someone pointing their own name at your address. Each gets a certificate, and with it the names it lists. With the lab's default server, `www`:

```console runnable
$ curl -sS -m 10 --resolve other.test:443:127.0.0.1 https://other.test/ 2>&1 | head -n 1
curl: (60) SSL: no alternative certificate subject name matches target hostname 'other.test'

$ timeout 10 openssl s_client -connect 127.0.0.1:443 < /dev/null 2>/dev/null | openssl x509 -noout -ext subjectAltName
X509v3 Subject Alternative Name: 
    DNS:www.example.test
```

- **`--resolve other.test:443:127.0.0.1`**: curl connects to 127.0.0.1 for `other.test` without asking DNS, and sends `other.test` as SNI. No server has the name: `www`'s certificate.
- **The address alone**, without SNI, shows the name on the default server's certificate to anyone.

[`ssl_reject_handshake`](https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_reject_handshake): "If enabled, SSL handshakes in the server block will be rejected."

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `ssl_reject_handshake on \| off;` | `ssl_reject_handshake off;` | `http`, `server` | 1.19.4 |

The page's example is a default server with nothing but `ssl_reject_handshake on;` in front of the real servers, so "SSL handshakes with server names other than `example.com` are rejected". Such a server needs no certificate. Add one, with a `return` for the requests that still reach it:

```sh runnable
sudo tee /etc/nginx/conf.d/reject.conf > /dev/null <<'EOF'
server {
    listen 443 ssl default_server;
    ssl_reject_handshake on;
    return 421;
}
EOF
```

- **`default_server`** makes this the default server for port 443, whatever order the files are read in.
- **`return 421;`**: a request comes here only on a connection whose handshake succeeded for another name, when its `Host` matches no server. 421 Misdirected Request says this server does not serve that name.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until timeout 10 openssl s_client -connect 127.0.0.1:443 < /dev/null 2>&1 | grep -q 'unrecognized name' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --resolve other.test:443:127.0.0.1 https://other.test/ 2>&1 | head -n 1
curl: (35) TLS connect error: error:0A000458:SSL routines::tlsv1 unrecognized name

$ timeout 10 openssl s_client -connect 127.0.0.1:443 < /dev/null 2>&1 | grep -o -m 1 'tlsv1 unrecognized name'
tlsv1 unrecognized name

$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -H 'Host: other.test' https://www.example.test/
421

$ curl -sS -m 10 https://www.example.test/
www sni=www.example.test host=www.example.test
```
<!-- capture: curl 8.18's wording of error 35 for the unrecognized_name alert -->

- **`tlsv1 unrecognized name`**: nginx answered the ClientHello with a fatal `unrecognized_name` alert, the one RFC 6066 defines for a name the server does not serve, and sent no certificate. OpenSSL names the alert with its old `tlsv1` prefix whatever the version. A client without SNI gets the same.
- **`-w '%{http_code}\n'`** prints only the status: the handshake was for `www`, the `Host` matched nothing, and the default server answered 421.
- **The named sites** work as before.

nginx logs a rejected handshake at the `info` level, so the stock error log stays quiet. Before 1.19.4 the same effect took a default server with a throwaway self-signed certificate and `return 444;`, which closes the connection without a response; that still completes the handshake and shows the throwaway certificate. `ssl_reject_handshake` also works for QUIC listeners (CHANGES for 1.29.2 fixed stray log lines in that case), and in the stream module since 1.25.5, when stream servers got names.

One more reason to keep names that need different TLS rules apart: CHANGES for 1.27.4 lists CVE-2025-23419, where TLS 1.3 sessions could be resumed in another virtual server "to bypass client SSL certificates verification". Sessions and the rules around them are shared per address, as [the previous lesson](sessions-and-tickets) showed; [[mutual-tls-and-upstream-tls]] comes back to it.

```mistakes
- **Testing a server by IP address.** No SNI is sent; you get the default server and its certificate, not the one you meant.
- **Expecting a wildcard to cover the bare domain.** `*.example.test` does not match `example.test`, nor `a.b.example.test`; list the bare name too.
- **A `server_name` the certificate does not cover.** nginx picks the server, then the client rejects its certificate.
- **The RSA and ECDSA lines out of step.** Each `ssl_certificate_key` pairs with the `ssl_certificate` in the same position.
- **A real site as the default server.** Every scanner gets its certificate; put a rejecting default server in front.
- **No `return` in the rejecting server.** Requests with an unknown `Host` arrive there after a good handshake, and get whatever the server's defaults serve.
```

## Practice

```quiz
id: sn-no-sni
question: "Port 443 has three servers with three certificates. A client connects to the IP address. Which certificate does it get?"
options:
  - "The first one whose name resolves to that address"
  - text: "The default server's: without SNI, nginx cannot know the name"
    correct: true
  - "None: nginx closes the connection"
  - "All three"
explain: "Only domain names can be passed in SNI, so a client connecting to an IP address sends none."
```

```quiz
id: sn-host-switch
question: "A client sends SNI `www.example.test` and then `Host: api.example.test`. Neither server checks client certificates. What happens?"
options:
  - "nginx answers 421"
  - "The www server answers"
  - text: "The handshake used www's certificate; the api server answers the request"
    correct: true
  - "nginx closes the connection"
explain: "SNI picks the server for the handshake, Host the server for the request. With ssl_verify_client on the api server, it would be 421."
```

```quiz
id: sn-wildcard
question: "A certificate holds only `*.example.test`. Which name does it cover?"
options:
  - "example.test"
  - text: "shop.example.test"
    correct: true
  - "a.shop.example.test"
  - "All three"
explain: "A wildcard covers one level of subdomains, not the domain itself."
```

```quiz
id: sn-exact-wins
question: "One server has `server_name example.test *.example.test;`, another `server_name www.example.test;`. A client sends SNI `www.example.test`. Which server's certificate does it get?"
options:
  - "The first one in the file"
  - text: "The www.example.test server's: an exact name beats a wildcard"
    correct: true
  - "The default server's"
  - "Both certificates"
explain: "SNI is looked up with the same rules as Host."
```

```quiz
id: sn-dual-tls12
question: "A server has an RSA and an ECDSA certificate. A TLS 1.2 client offers only `ECDHE-RSA-AES128-GCM-SHA256`. What does it get?"
options:
  - "The ECDSA certificate, which is preferred"
  - text: "The RSA certificate"
    correct: true
  - "Both certificates"
  - "A handshake failure"
explain: "In TLS 1.2 the suite names the certificate type."
```

```quiz
id: sn-dual-tls13
question: "In TLS 1.3, what decides which of the two certificates a client gets?"
options:
  - "The cipher suite"
  - "The order of the `ssl_certificate` lines"
  - text: "The signature algorithms the client offers"
    correct: true
  - "The key exchange group"
explain: "TLS 1.3 suites name only the cipher and hash; the certificate follows the client's signature_algorithms."
```

```quiz
id: sn-reject-alert
question: "The default server has `ssl_reject_handshake on;`. What does a client asking for an unknown name see?"
options:
  - "The default server's certificate, then a 421"
  - text: "A fatal unrecognized_name alert and no certificate"
    correct: true
  - "A TCP reset"
  - "A 444"
explain: "The rejecting server needs no certificate at all."
```

```quiz
id: sn-reject-host
question: "Behind a rejecting default server with `return 421;`, a client completes a handshake for `www.example.test` and sends `Host: other.test`. What happens?"
options:
  - "The www server answers"
  - text: "The request goes to the default server, which answers 421"
    correct: true
  - "The handshake is rejected"
  - "nginx answers 400"
explain: "On a connection with SNI, a Host that matches no server goes to the default server."
```

```task
id: sn-dual-task
title: One site, an RSA and an ECDSA certificate
goal: |
  In `/home/learner/lab/task-dual`, make a 2048-bit RSA key `rsa.key` and a P-256 ECDSA key `ecdsa.key`, and a certificate for each, `rsa.crt` and `ecdsa.crt`, for `shop.example.test` (in the SubjectAltName), signed by the lab CA (`/etc/nlab/ca/ca.crt`, key `/etc/nlab/ca/ca.key`).

  In `/etc/nginx/conf.d/shop-dual.conf`, serve `shop.example.test` on port 8096 with TLS and both certificates, answering `shop dual`. Reload.
hints:
  - "`openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048` and `openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256`."
  - "An extension file with `subjectAltName = DNS:shop.example.test`; then `openssl req -new` and `openssl x509 -req -CA ... -CAkey ... -extfile ...` for each key."
  - "Two `ssl_certificate` and `ssl_certificate_key` pairs in the server."
checks:
  - name: The server answers on 8096
    run: curl -sS -m 10 https://shop.example.test:8096/ 2>&1
    expect: "shop dual"
    within: 30
  - name: An RSA-only TLS 1.3 client gets the RSA certificate for shop.example.test
    run: |
      timeout 10 openssl s_client -connect shop.example.test:8096 -sigalgs rsa_pss_rsae_sha256 < /dev/null 2>/dev/null | openssl x509 -noout -text 2>&1 | grep -o -E 'Public Key Algorithm: [A-Za-z-]+|DNS:shop\.example\.test'
    expect: "Public Key Algorithm: rsaEncryption\nDNS:shop.example.test"
  - name: An ECDSA-only TLS 1.3 client gets the ECDSA certificate for shop.example.test
    run: |
      timeout 10 openssl s_client -connect shop.example.test:8096 -sigalgs ecdsa_secp256r1_sha256 < /dev/null 2>/dev/null | openssl x509 -noout -text 2>&1 | grep -o -E 'Public Key Algorithm: [A-Za-z-]+|DNS:shop\.example\.test'
    expect: "Public Key Algorithm: id-ecPublicKey\nDNS:shop.example.test"
  - name: A TLS 1.2 client with an RSA suite gets the RSA certificate
    run: |
      timeout 10 openssl s_client -connect shop.example.test:8096 -tls1_2 -cipher ECDHE-RSA-AES128-GCM-SHA256 < /dev/null 2>/dev/null | openssl x509 -noout -text 2>&1 | grep -o -E 'Public Key Algorithm: [A-Za-z-]+'
    expect: "Public Key Algorithm: rsaEncryption"
  - name: Both certificates verify against the lab CA
    run: openssl verify -CAfile /etc/nlab/ca/ca.crt /home/learner/lab/task-dual/rsa.crt /home/learner/lab/task-dual/ecdsa.crt 2>&1
    expect: "/home/learner/lab/task-dual/rsa.crt: OK\n/home/learner/lab/task-dual/ecdsa.crt: OK"
solution: |
  mkdir -p ~/lab/task-dual
  openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out ~/lab/task-dual/rsa.key
  openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out ~/lab/task-dual/ecdsa.key
  printf '%s\n' 'basicConstraints = critical, CA:FALSE' 'extendedKeyUsage = serverAuth' 'subjectAltName = DNS:shop.example.test' > ~/lab/task-dual/site.ext
  for t in rsa ecdsa; do openssl req -new -key ~/lab/task-dual/$t.key -subj /CN=shop.example.test -out ~/lab/task-dual/$t.csr && openssl x509 -req -in ~/lab/task-dual/$t.csr -CA /etc/nlab/ca/ca.crt -CAkey /etc/nlab/ca/ca.key -days 90 -extfile ~/lab/task-dual/site.ext -out ~/lab/task-dual/$t.crt; done
  sudo tee /etc/nginx/conf.d/shop-dual.conf > /dev/null <<'EOF'
  server {
      listen 8096 ssl;
      server_name shop.example.test;
      ssl_certificate     /home/learner/lab/task-dual/rsa.crt;
      ssl_certificate_key /home/learner/lab/task-dual/rsa.key;
      ssl_certificate     /home/learner/lab/task-dual/ecdsa.crt;
      ssl_certificate_key /home/learner/lab/task-dual/ecdsa.key;
      default_type text/plain;
      return 200 "shop dual\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: sn-reject-task
title: Only api.example.test on port 8097
goal: |
  The setup made a certificate for `api.example.test` in `/home/learner/lab/certs`. In `/etc/nginx/conf.d/only-api.conf`, make port 8097 serve `api.example.test` with TLS, answering `api only`, and refuse the TLS handshake for every other name and for clients that send no name. A request that reaches port 8097 over api's connection with a `Host` that names no server there gets 421. Reload.
hints:
  - "A default server for 8097 with `ssl_reject_handshake on;` needs no certificate."
  - "Give that default server `return 421;` for the requests that still reach it."
setup: |
  nlab cert api.example.test > /dev/null
checks:
  - name: api answers on 8097
    run: curl -sS -m 10 https://api.example.test:8097/ 2>&1
    expect: "api only"
    within: 30
  - name: A handshake for www.example.test is refused
    run: timeout 10 openssl s_client -connect www.example.test:8097 < /dev/null 2>&1 | grep -o -m 1 'unrecognized name'
    expect: "unrecognized name"
  - name: A handshake without SNI is refused
    run: timeout 10 openssl s_client -connect 127.0.0.1:8097 < /dev/null 2>&1 | grep -o -m 1 'unrecognized name'
    expect: "unrecognized name"
  - name: An unknown Host on api's connection gets 421
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -H 'Host: other.test' https://api.example.test:8097/ 2>&1
    expect: "421"
solution: |
  sudo tee /etc/nginx/conf.d/only-api.conf > /dev/null <<'EOF'
  server {
      listen 8097 ssl default_server;
      ssl_reject_handshake on;
      return 421;
  }
  server {
      listen 8097 ssl;
      server_name api.example.test;
      ssl_certificate     /home/learner/lab/certs/api.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/api.example.test.key;
      default_type text/plain;
      return 200 "api only\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
