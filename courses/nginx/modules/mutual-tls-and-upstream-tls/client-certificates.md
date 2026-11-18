---
id: client-certificates
title: "Client certificates with ssl_verify_client"
summary: "In mutual TLS the client proves who it is too, with a certificate and the key that goes with it. Ask for one with ssl_verify_client, give nginx the CA to check it against with ssl_client_certificate or ssl_trusted_certificate, test with curl --cert and --key, read the 400 answers and the info-level log lines that say why, choose your own answer with error_page 495 and 496, see why a server certificate is refused as a client one, follow a chain through an intermediate CA with ssl_verify_depth, and meet the same directives in stream and mail."
minutes: 45
objectives:
  - "Explain what the client sends in mutual TLS and what nginx checks"
  - "Require a client certificate with `ssl_verify_client on` and a CA in `ssl_client_certificate` or `ssl_trusted_certificate`, and know the difference between the two"
  - "Test with `curl --cert` and `--key`, and read the 400 pages for a missing and a failed certificate"
  - "Find the reason in the error log at the `info` level"
  - "Replace the answers with `error_page 495 496`, at server level, with or without `=403`"
  - "Explain why a server certificate fails as a client certificate"
  - "Accept a chain through an intermediate CA, and set `ssl_verify_depth` knowing how OpenSSL 3 counts it"
  - "Name the same directives in the stream and mail modules"
sources:
  - title: "nginx: Module ngx_http_ssl_module"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html
  - title: "nginx: ssl_verify_client"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_verify_client
  - title: "nginx: ssl_client_certificate"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_client_certificate
  - title: "nginx: ssl_trusted_certificate"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_trusted_certificate
  - title: "nginx: ssl_verify_depth"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_verify_depth
  - title: "nginx: error processing (495, 496, 497)"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html#errors
  - title: "nginx: CHANGES (1.27.2, ssl_client_certificate no longer required)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: ngx_http_request.c (where 495 and 496 are decided)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.c
  - title: "OpenSSL 3.5: SSL_CTX_set_verify (how the depth is counted)"
    url: https://github.com/openssl/openssl/blob/openssl-3.5/doc/man3/SSL_CTX_set_verify.pod
  - title: "nginx-tests: ssl_verify_depth.t (depth with OpenSSL 1.1.0 and later)"
    url: https://nginx.googlesource.com/nginx-tests/+/nginx/ssl_verify_depth.t
  - title: "nginx: Module ngx_stream_ssl_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_ssl_module.html
  - title: "nginx: Module ngx_mail_ssl_module"
    url: https://nginx.org/en/docs/mail/ngx_mail_ssl_module.html
---

## Two certificates in one handshake

In [[tls-in-nginx]] only one side proved who it was: nginx sent its certificate, signed the handshake with the matching key, and the client checked both. Any client could connect. **Mutual TLS** (mTLS) adds the other direction:

1. The server sends a **CertificateRequest** message in the handshake, with the list of CAs it accepts.
2. The client answers with its **Certificate**, and then a **CertificateVerify**: a signature over the handshake so far, made with its private key.
3. The server checks the certificate against the CAs it trusts, and the signature against the certificate.

The second step is what makes a certificate an identity: a copy of the certificate file is useless without the key, because the key is what signs. In TLS 1.3 the client's certificate travels encrypted, after the keys are agreed; in TLS 1.2 it crossed the network in the clear.

Where you meet it: machine-to-machine APIs, admin panels open only to staff devices, devices in the field, a CDN proving to your origin that the request came through it, and service meshes, where every service has a certificate. Browsers can do it too, but asking a person to pick a certificate from a dialog is a poor experience, so mTLS is mostly for machines.

nginx does all of it in [ngx_http_ssl_module](https://nginx.org/en/docs/http/ngx_http_ssl_module.html): a switch, a CA file, a depth, and variables that [the next lesson](client-identity) reads.

## A client certificate from the lab CA

The lab CA signs both kinds. A server certificate for the site, and a client certificate for a person called ada:

```console runnable
$ nlab cert admin.example.test
/home/learner/lab/certs/admin.example.test.crt and admin.example.test.key for admin.example.test, signed by the lab CA /etc/nlab/ca/ca.crt

$ nlab client-cert ada
/home/learner/lab/certs/client-ada.crt and client-ada.key for CN=ada, signed by the lab CA /etc/nlab/ca/ca.crt

$ openssl x509 -in ~/lab/certs/client-ada.crt -noout -subject -issuer -ext extendedKeyUsage
subject=CN=ada
issuer=O=nlab, CN=nlab lab CA
X509v3 Extended Key Usage: 
    TLS Web Client Authentication
```

- **`nlab client-cert ada`** writes `client-ada.crt` and `client-ada.key` next to the server pair, the key mode 600 and the learner's. The certificate has no subject alternative names: a client is not reached by a name, so there is nothing for anyone to match against an address.
- **`subject=CN=ada`**: the identity, the subject's common name. **`issuer=O=nlab, CN=nlab lab CA`**: who signed it, the lab CA, `/etc/nlab/ca/ca.crt`.
- **`-ext extendedKeyUsage`** prints the extended key usage extension, and **`TLS Web Client Authentication`** is OpenSSL's name for `clientAuth`: this certificate may be used to authenticate a TLS client. The server certificate says `TLS Web Server Authentication`, and the difference matters further down.

## Requiring a certificate

```sh runnable
sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name admin.example.test;
    ssl_certificate     /home/learner/lab/certs/admin.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/admin.example.test.key;

    ssl_client_certificate /etc/nlab/ca/ca.crt;
    ssl_verify_client      on;

    error_log /var/log/nginx/error.log info;

    default_type text/plain;
    return 200 "hello $ssl_client_s_dn, verify: $ssl_client_verify\n";
}
EOF
```

- **`ssl_verify_client on;`** makes nginx send a CertificateRequest in every handshake on this server and refuse requests that come without a valid certificate.
- **`ssl_client_certificate /etc/nlab/ca/ca.crt;`** names the CAs a client certificate must chain to, in PEM; several CAs go one after another in the same file.
- **`error_log ... info;`** in the server: this server's messages go to the usual file, down to the `info` level. nginx logs every client certificate failure at `info`, and the stock `error_log` stops at `notice`, so without this line the reasons stay invisible.
- **`$ssl_client_s_dn`** and **`$ssl_client_verify`** hold the certificate's subject and the verification result; the next lesson takes all the `$ssl_client_` variables apart.

The four directives of this lesson, from the module page:

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `ssl_verify_client on \| off \| optional \| optional_no_ca;` | `off` | `http`, `server` | `optional` 0.8.7, `optional_no_ca` 1.3.8 |
| `ssl_client_certificate file;` | none | `http`, `server` | |
| `ssl_trusted_certificate file;` | none | `http`, `server` | 1.3.7 |
| `ssl_verify_depth number;` | `1` | `http`, `server` | |

No `location` context: the certificate is checked once per request, before nginx looks for a location, so the decision belongs to the whole server. [The next lesson](client-identity) shows how `optional` gives different locations different rules.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null https://admin.example.test/ 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -w '%{http_code}\n' https://admin.example.test/
<html>
<head><title>400 No required SSL certificate was sent</title></head>
<body>
<center><h1>400 Bad Request</h1></center>
<center>No required SSL certificate was sent</center>
<hr><center>nginx/1.31.8</center>
</body>
</html>
400

$ curl -sS -m 10 --cert ~/lab/certs/client-ada.crt --key ~/lab/certs/client-ada.key https://admin.example.test/
hello CN=ada, verify: SUCCESS
```

- **The loop** waits until something answers HTTPS on the name, a quarter second at a time for ten seconds at most: before the reload nothing listened on 443.
- **Without a certificate** the TLS handshake still succeeded, and nginx answered the request with **400 Bad Request** and the line `No required SSL certificate was sent`. `-w '%{http_code}\n'` prints the status after the body.
- **`--cert FILE`** gives curl the client certificate and **`--key FILE`** its private key. curl offers them when the server asks, signs the handshake with the key, and nginx answers `hello CN=ada, verify: SUCCESS`.

That the handshake succeeds without a certificate is nginx's choice. Left to itself, OpenSSL ends a handshake whose client certificate fails with a TLS alert, and the client sees only a broken connection. nginx installs a verification callback that lets every handshake finish, and checks the result when the request arrives. So it can answer in HTTP, log the reason, and let you choose the page.

### A certificate from someone else

Anyone can make a certificate that says `CN=ada`. Make one, signed by itself instead of the lab CA:

```console runnable
$ openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out ~/lab/certs/stranger.key

$ openssl req -x509 -new -key ~/lab/certs/stranger.key -subj /CN=ada -days 30 -addext extendedKeyUsage=clientAuth -out ~/lab/certs/stranger.crt

$ curl -sS -m 10 -w '%{http_code}\n' --cert ~/lab/certs/stranger.crt --key ~/lab/certs/stranger.key https://admin.example.test/ | grep -E 'title|^[0-9]'
<head><title>400 The SSL certificate error</title></head>
400
```

- **`openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256`**: a new P-256 key, the kind `nlab` makes.
- **`openssl req -x509 -new -key KEY -subj /CN=ada`**: a certificate for that key, signed by the same key, with the subject `CN=ada`, valid for 30 days (**`-days 30`**), and **`-addext extendedKeyUsage=clientAuth`** to make it a client certificate. `-subj` gives the subject on the command line, so `openssl` asks nothing.
- **`400 The SSL certificate error`**: the same status, a different page. The name was right and the key matched the certificate; the signature on the certificate came from no CA in `ssl_client_certificate`.

### The reason, in the log

```console runnable
$ grep -E 'client sent no required|client SSL certificate verify error' /var/log/nginx/error.log | tail -n 2 | cut -d' ' -f3,6- | cut -d, -f1
[info] client sent no required SSL certificate while reading client request headers
[info] client SSL certificate verify error: (18:self-signed certificate) while reading client request headers
```
<!-- capture: the action words nginx adds ("while reading client request headers"), and OpenSSL 3.5's text for error 18 ("self-signed certificate", hyphenated since OpenSSL 3.0) -->

- **`cut -d' ' -f3,6-`** keeps the level and the message, dropping the date, time, process and connection numbers; **`cut -d, -f1`** stops at the first comma, where the client and request details begin.
- **`client sent no required SSL certificate`**: the first request.
- **`client SSL certificate verify error: (18:self-signed certificate)`**: OpenSSL's error number and text for the second. 18 is a certificate signed by its own key that nobody trusts; a certificate from an unknown CA would say `(20:unable to get local issuer certificate)`, an expired one `(10:certificate has expired)`.

Both lines are `[info]`: a client without the right certificate is the client's problem, not the server's, so nginx keeps it below the levels most logs keep. When mTLS clients complain, lower the level for that server, as here, and read.

## The CA list, and ssl_trusted_certificate

[`ssl_client_certificate`](https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_client_certificate) `file;` "Specifies a file with trusted CA certificates in the PEM format used to verify client certificates and OCSP responses if ssl_stapling is enabled. The list of certificates will be sent to clients." The list is the CertificateRequest's list of acceptable CAs, and `openssl s_client` prints it:

```console runnable
$ timeout 10 openssl s_client -connect 127.0.0.1:443 -servername admin.example.test < /dev/null 2>/dev/null | grep -A1 'client certificate CA names'
Acceptable client certificate CA names
O=nlab, CN=nlab lab CA
```
<!-- capture: that s_client prints the CA list from a TLS 1.3 CertificateRequest, and its format for the name -->

- **`openssl s_client -connect 127.0.0.1:443 -servername admin.example.test`** opens a TLS connection with that name as SNI; **`< /dev/null`** gives it nothing to send, so it ends after the handshake; **`timeout 10`** bounds it anyway.
- **`grep -A1`** prints the matching line and the one after it: the subject of each CA nginx named.

Clients use the list to pick a certificate: a browser offers the person only the certificates from those CAs. The cost: the list goes to anyone who connects, it says which CAs you trust, and with hundreds of CAs it makes every handshake bigger. [`ssl_trusted_certificate`](https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_trusted_certificate) `file;` (1.3.7) is the same trust without the advertising: "In contrast to the certificate set by ssl_client_certificate, the list of these certificates will not be sent to clients."

```console runnable
$ sudo sed -i 's/ssl_client_certificate/ssl_trusted_certificate/' /etc/nginx/conf.d/admin.conf; sudo nginx -t 2>&1 | tail -n 1; sudo nginx -s reload

$ i=0; until timeout 10 openssl s_client -connect 127.0.0.1:443 -servername admin.example.test < /dev/null 2>/dev/null | grep -q 'No client certificate CA names' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; timeout 10 openssl s_client -connect 127.0.0.1:443 -servername admin.example.test < /dev/null 2>/dev/null | grep 'client certificate CA names'
No client certificate CA names sent

$ curl -sS -m 10 --cert ~/lab/certs/client-ada.crt --key ~/lab/certs/client-ada.key https://admin.example.test/
hello CN=ada, verify: SUCCESS
```

- **`sed -i 's/A/B/'`** swaps the directive's name in place; the file is the same otherwise. **`tail -n 1`** keeps the test's last line.
- **`No client certificate CA names sent`**: the request went out with an empty list. curl sends its certificate anyway, because you named one; a browser would offer every certificate it has.

Until 1.27.2 nginx demanded `ssl_client_certificate` whenever `ssl_verify_client` was on, so `ssl_trusted_certificate` could only add CAs to it; CHANGES for 1.27.2: "now the "ssl_client_certificate" directive is not required for client SSL certificates verification." Now either one is enough, and with neither `nginx -t` refuses the server: `no ssl_client_certificate or ssl_trusted_certificate for ssl_verify_client`. Use both when you want to advertise some CAs and silently trust more.

Trust only the CAs that issue your clients' certificates, never the system bundle `/etc/ssl/certs/ca-certificates.crt`: with it, anyone with a certificate from any public CA would pass. Public CAs are leaving this business anyway: Let's Encrypt stops putting the client authentication usage in its certificates in 2026, so mTLS runs on private CAs like the lab's.

## Your own answer: error_page 495 and 496

The two 400s are three-digit codes inside nginx that never go out as themselves. The module page's [error processing](https://nginx.org/en/docs/http/ngx_http_ssl_module.html#errors) section lists them:

| Code | Means |
| --- | --- |
| 495 | "an error has occurred during the client certificate verification" |
| 496 | "a client has not presented the required certificate" |
| 497 | "a regular request has been sent to the HTTPS port" |

"The redirection happens after the request is fully parsed and the variables, such as `$request_uri`, `$uri`, `$args` and others, are available." So `error_page` can catch them:

```sh runnable
sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name admin.example.test;
    ssl_certificate     /home/learner/lab/certs/admin.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/admin.example.test.key;

    ssl_trusted_certificate /etc/nlab/ca/ca.crt;
    ssl_verify_client       on;

    error_log /var/log/nginx/error.log info;
    default_type text/plain;

    error_page 495 496 =403 @cert;

    location / {
        return 200 "hello $ssl_client_s_dn, issued by $ssl_client_i_dn\n";
    }

    location @cert {
        return 403 "a client certificate from the lab CA is needed (verify: $ssl_client_verify)\n";
    }
}
EOF
```

- **`error_page 495 496 =403 @cert;`** at server level: for either code, answer with status 403 and the named location `@cert`. It must be at server level: the check runs before any location is chosen, so an `error_page` inside `location /` never sees these codes.
- **`=403`** sets the status sent. Without `=`, nginx sends 400 for 495, 496 and 497 whatever the page says; with `=` and no number, the status is whatever the target answers.
- **`location @cert`** is a named location, reachable only from inside nginx; `return 403` gives it a body. `$ssl_client_verify` there says which case it was.
- **`$ssl_client_i_dn`** is the issuer's name, useful in a moment.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://admin.example.test/ 2>/dev/null | grep -q 'needed' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -w '%{http_code}\n' https://admin.example.test/
a client certificate from the lab CA is needed (verify: NONE)
403

$ curl -sS -m 10 -w '%{http_code}\n' --cert ~/lab/certs/stranger.crt --key ~/lab/certs/stranger.key https://admin.example.test/
a client certificate from the lab CA is needed (verify: FAILED:self-signed certificate)
403

$ curl -sS -m 10 -w '%{http_code}\n' --cert ~/lab/certs/admin.example.test.crt --key ~/lab/certs/admin.example.test.key https://admin.example.test/
a client certificate from the lab CA is needed (verify: FAILED:unsupported certificate purpose)
403

$ curl -sS -m 10 --cert ~/lab/certs/client-ada.crt --key ~/lab/certs/client-ada.key https://admin.example.test/
hello CN=ada, issued by CN=nlab lab CA,O=nlab
```
<!-- capture: OpenSSL's text for error 26 ("unsupported certificate purpose") when a serverAuth-only certificate is offered as a client certificate -->

- **`verify: NONE`**: no certificate, the 496 case.
- **`FAILED:self-signed certificate`**: the 495 case, with OpenSSL's reason after the colon.
- **`FAILED:unsupported certificate purpose`**: the third request offered nginx's *server* certificate, signed by the lab CA, with its own key. The chain is fine, but when a server checks a client, OpenSSL checks the purpose too, and this certificate's extended key usage says `TLS Web Server Authentication` only. So a stolen server key does not double as a client identity, and a client certificate needs `clientAuth`.
- **`CN=nlab lab CA,O=nlab`**: the issuer in RFC 2253 order, most specific part first, the reverse of `openssl x509`'s `O=nlab, CN=nlab lab CA`.

The access log shows each refusal with the status that went out:

```console runnable
$ tail -n 4 /var/log/nginx/access.log | cut -d'"' -f2,3 | tr -d '"' | cut -d' ' -f1-4
GET / HTTP/1.1 403
GET / HTTP/1.1 403
GET / HTTP/1.1 403
GET / HTTP/1.1 200
```

- **`cut -d'"' -f2,3`** keeps the request line and what follows it in the stock `main` format, **`tr -d '"'`** drops the quote left between them, and **`cut -d' ' -f1-4`** keeps the method, path, protocol and status. The status logged is the one sent, 403; without `=403` it would be 400, never 495 or 496.

## A chain through an intermediate CA

Real CAs rarely sign client certificates with their root. The root signs an **intermediate CA**, which signs the certificates, and the root's key stays offline. Make one, a team CA signed by the lab CA, and a certificate for lin signed by the team CA:

```sh runnable
cd ~/lab/certs
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out team-ca.key
openssl req -new -key team-ca.key -subj '/O=nlab/CN=team CA' -out team-ca.csr
printf 'basicConstraints = critical, CA:TRUE, pathlen:0\nkeyUsage = critical, keyCertSign, cRLSign\n' > team-ca.ext
openssl x509 -req -in team-ca.csr -CA /etc/nlab/ca/ca.crt -CAkey /etc/nlab/ca/ca.key -set_serial 0x$(openssl rand -hex 16) -days 30 -extfile team-ca.ext -out team-ca.crt
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out client-lin.key
openssl req -new -key client-lin.key -subj /CN=lin -out client-lin.csr
printf 'extendedKeyUsage = clientAuth\n' > client.ext
openssl x509 -req -in client-lin.csr -CA team-ca.crt -CAkey team-ca.key -set_serial 0x$(openssl rand -hex 16) -days 30 -extfile client.ext -out client-lin.crt
cat client-lin.crt team-ca.crt > client-lin-chain.crt
cd
```

- **`openssl req -new -key KEY -subj ... -out CSR`** writes a certificate signing request: the public key and the name, signed by the key to prove the requester holds it.
- **`team-ca.ext`**: `basicConstraints = critical, CA:TRUE, pathlen:0` makes the certificate a CA that may sign leaf certificates but no further CAs; `keyUsage = keyCertSign, cRLSign` lets its key sign certificates and revocation lists.
- **`openssl x509 -req -in CSR -CA CERT -CAkey KEY`** signs the request with a CA's certificate and key. The lab CA's key, `/etc/nlab/ca/ca.key`, is the learner's in this lab; on a real CA it would never be on a web server. **`-set_serial 0x$(openssl rand -hex 16)`** gives a random 16-byte serial number, as `nlab` does, and **`-extfile`** adds the extensions.
- **`client-lin-chain.crt`**: lin's certificate followed by the team CA's. A client sends its certificate and the intermediates; the server holds only the root.

```console runnable
$ curl -sS -m 10 --cert ~/lab/certs/client-lin-chain.crt --key ~/lab/certs/client-lin.key https://admin.example.test/
hello CN=lin, issued by CN=team CA,O=nlab
```

- **`--cert client-lin-chain.crt`**: curl sends every certificate in the file, the leaf first. With only `client-lin.crt` nginx could not link it to the lab CA, and lin would get `FAILED:unable to get local issuer certificate`, unless the team CA's certificate was also in nginx's CA file.

It passed with the default [`ssl_verify_depth`](https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_verify_depth) of 1, which "Sets the verification depth in the client certificates chain." What the number counts changed in OpenSSL 1.1.0. Its manual for OpenSSL 3.5: the depth is "a limit on the number of certificates between the end-entity and trust-anchor certificates. Neither the end-entity nor the trust-anchor certificates count against depth." So 1 allows one intermediate CA, 2 allows two, and 0 allows only certificates the trusted CA signed itself. nginx's own tests say the same: "OpenSSL 1.1.0+ instead limits the number of intermediate certs allowed; so with depth 1 it is possible to validate not only directly signed certificates, but also chains with one intermediate certificate." Older texts, Apache's manual among them, describe the pre-1.1.0 meaning, where 1 allowed no intermediate; every current system runs OpenSSL 3.

Depth 0, then, refuses lin and keeps ada:

```console runnable
$ sudo sed -i 's/ssl_verify_client       on;/ssl_verify_client       on;\n    ssl_verify_depth        0;/' /etc/nginx/conf.d/admin.conf; grep -E 'verify_(client|depth)' /etc/nginx/conf.d/admin.conf; sudo nginx -t 2>&1 | tail -n 1; sudo nginx -s reload
    ssl_verify_client       on;
    ssl_verify_depth        0;
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 --cert ~/lab/certs/client-lin-chain.crt --key ~/lab/certs/client-lin.key https://admin.example.test/ 2>/dev/null | grep -q needed || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for c in client-lin-chain:client-lin client-ada:client-ada; do curl -sS -m 10 --cert ~/lab/certs/${c%%:*}.crt --key ~/lab/certs/${c##*:}.key https://admin.example.test/; done
a client certificate from the lab CA is needed (verify: FAILED:certificate chain too long)
hello CN=ada, issued by CN=nlab lab CA,O=nlab
```
<!-- capture: OpenSSL's reason for a chain over the depth (X509_V_ERR_CERT_CHAIN_TOO_LONG, "certificate chain too long") -->

- **`sed` with `\n`** puts a new line after the `ssl_verify_client` line; GNU sed reads `\n` in the replacement as a newline.
- **`${c%%:*}`** and **`${c##*:}`**: the part of `client-lin-chain:client-lin` before the colon and after it, the certificate's and the key's names.
- **`certificate chain too long`**: lin's chain has one intermediate, and depth 0 allows none.

Set the depth to the deepest chain your CA really issues, so a certificate from some sub-CA you never meant to accept fails here. With the CA's own `pathlen` constraints, as in `team-ca.ext`, the CA limits it too.

## In stream and mail

The [stream SSL module](https://nginx.org/en/docs/stream/ngx_stream_ssl_module.html) has `ssl_verify_client`, `ssl_client_certificate`, `ssl_trusted_certificate`, `ssl_verify_depth` and `ssl_crl` since 1.11.8, for TLS on any TCP service. There is no HTTP to answer in, so a client that fails is simply cut off: "the connection is closed". A TCP service behind nginx that only machines with certificates may reach:

```nginx
stream {
    server {
        listen 6380 ssl;
        ssl_certificate         /etc/nginx/tls/cache.example.test.crt;
        ssl_certificate_key     /etc/nginx/tls/cache.example.test.key;
        ssl_trusted_certificate /etc/nginx/tls/clients-ca.crt;
        ssl_verify_client       on;
        proxy_pass 192.0.2.20:6379;
    }
}
```

The [mail SSL module](https://nginx.org/en/docs/mail/ngx_mail_ssl_module.html) has `ssl_verify_client`, `ssl_client_certificate`, `ssl_trusted_certificate`, `ssl_verify_depth` and `ssl_crl` since 1.7.11, for IMAP, POP3 and SMTP clients, and passes the result to the authentication service in the `Auth-SSL-Verify` header. Its example is a mail server on 993 with `ssl_verify_depth 2`.

```mistakes
- **`ssl_verify_client on` and no CA.** `nginx -t` refuses it; give `ssl_client_certificate` or `ssl_trusted_certificate`.
- **Trusting the system's CA bundle for clients.** Every holder of a public certificate passes; trust only your own CA.
- **Looking for the reason at the default log level.** Client certificate failures are logged at `info`; lower the level for that server.
- **`error_page 495 496` inside a location.** The check runs before locations; put it at server level.
- **Expecting `error_page 496 /page` to send 200.** Without `=`, 495, 496 and 497 always go out as 400.
- **A server certificate as a client certificate.** It fails with `unsupported certificate purpose`; client certificates need `clientAuth`.
- **Counting the depth the old way.** On OpenSSL 1.1.0 and later, `ssl_verify_depth 1`, the default, already allows one intermediate CA.
- **Forgetting the intermediate.** The client must send it, or nginx's CA file must hold it.
```

## Practice

```quiz
id: cc-none
question: "`ssl_verify_client on;` with a CA, and a client connects without a certificate. What happens?"
options:
  - "The TLS handshake fails with an alert"
  - text: "The handshake completes and nginx answers 400, \"No required SSL certificate was sent\""
    correct: true
  - "nginx answers 401 Unauthorized"
  - "The request goes through with $ssl_client_verify set to NONE"
explain: "nginx lets the handshake finish so it can answer in HTTP; internally the case is 496."
```

```quiz
id: cc-list
question: "What is the difference between `ssl_client_certificate` and `ssl_trusted_certificate`?"
options:
  - "Only ssl_client_certificate can verify client certificates"
  - text: "Both verify; only ssl_client_certificate sends its CA list to clients in the handshake"
    correct: true
  - "ssl_trusted_certificate is for back ends only"
  - "ssl_trusted_certificate needs OpenSSL 3.5"
explain: "Since 1.27.2 either one is enough for ssl_verify_client."
```

```quiz
id: cc-log
question: "Clients with bad certificates get 400, and `/var/log/nginx/error.log` with the stock configuration shows nothing about them. Why?"
options:
  - "nginx does not log certificate failures"
  - text: "They are logged at the info level, and the stock error_log stops at notice"
    correct: true
  - "They go to the access log only"
  - "They are logged only with nginx-debug"
explain: "Add `error_log /var/log/nginx/error.log info;` to that server while you look."
```

```quiz
id: cc-where
question: "Where does `error_page 495 496 =403 @cert;` have to be to work?"
options:
  - "In the location that serves the page"
  - text: "At server level (or http level), because the certificate is checked before a location is chosen"
    correct: true
  - "In the @cert location"
  - "In the stream block"
explain: "The request has no location yet when nginx finalises it with 495 or 496."
```

```quiz
id: cc-status
question: "`error_page 496 /no-cert.html;` and the page exists. Which status does a client without a certificate get?"
options:
  - "200, the page's status"
  - "496"
  - text: "400"
    correct: true
  - "403"
explain: "Without `=`, nginx sends 400 for 495, 496 and 497; `=403` or another code changes it."
```

```quiz
id: cc-purpose
question: "A client offers a certificate the trusted CA signed, with its own key, and gets `FAILED:unsupported certificate purpose`. What is wrong with it?"
options:
  - "It has expired"
  - "Its key is RSA"
  - text: "Its extended key usage is serverAuth only; a client certificate needs clientAuth"
    correct: true
  - "Its name does not match the server"
explain: "OpenSSL checks the purpose when a server verifies a client."
```

```quiz
id: cc-depth
question: "nginx on OpenSSL 3. Client certificates are signed by an intermediate CA, which the trusted root signed, and the client sends the intermediate. With the default `ssl_verify_depth`, what happens?"
options:
  - text: "They pass: the default of 1 allows one intermediate CA"
    correct: true
  - "They fail with certificate chain too long; set 2"
  - "They fail unless the intermediate is in the CA file"
  - "They pass only with ssl_verify_depth 0"
explain: "Since OpenSSL 1.1.0 the depth counts intermediates only; 0 allows certificates the trusted CA signed itself."
```

```task
id: cc-lock-shop
title: Lock the shop to lab-CA certificates
goal: |
  The setup serves `https://shop.example.test/` from `/etc/nginx/conf.d/shop.conf` with a lab-CA server certificate, and makes two client certificates: `~/lab/certs/client-ada.crt` (and `.key`), signed by the lab CA, and `~/lab/certs/stranger.crt` (and `.key`), which says `CN=ada` but is signed by itself.

  Change the shop so that only clients with a certificate from the lab CA, `/etc/nlab/ca/ca.crt`, get the page. Every other request, without a certificate or with one that fails verification, gets status 403 with the body `certificate required` and a newline, not nginx's 400 page. Do not send the list of trusted CAs to clients. Reload.
setup: |
  nlab cert shop.example.test > /dev/null
  nlab client-cert ada > /dev/null
  d=/home/learner/lab/certs
  openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out $d/stranger.key 2>/dev/null
  openssl req -x509 -new -key $d/stranger.key -subj /CN=ada -days 30 -addext extendedKeyUsage=clientAuth -out $d/stranger.crt 2>/dev/null
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 443 ssl;
      server_name shop.example.test;
      ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;
      default_type text/plain;

      location / {
          return 200 "shop for $ssl_client_s_dn\n";
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "`ssl_verify_client on;` and `ssl_trusted_certificate /etc/nlab/ca/ca.crt;` in the server."
  - "`error_page 495 496 =403 @nocert;` at server level, and `location @nocert { return 403 \"certificate required\\n\"; }`."
checks:
  - name: ada's certificate gets the page
    run: curl -sS -m 10 --cert /home/learner/lab/certs/client-ada.crt --key /home/learner/lab/certs/client-ada.key https://shop.example.test/ 2>&1
    expect: "shop for CN=ada"
    within: 30
  - name: no certificate gets 403 certificate required
    run: |
      b=$(curl -sS -m 10 https://shop.example.test/ 2>&1); c=$(curl -sS -m 10 -o /dev/null -w '%{http_code}' https://shop.example.test/ 2>&1); echo "$c $b"
    expect: "403 certificate required"
  - name: the self-signed certificate gets 403 certificate required
    run: |
      k="--cert /home/learner/lab/certs/stranger.crt --key /home/learner/lab/certs/stranger.key"; b=$(curl -sS -m 10 $k https://shop.example.test/ 2>&1); c=$(curl -sS -m 10 $k -o /dev/null -w '%{http_code}' https://shop.example.test/ 2>&1); echo "$c $b"
    expect: "403 certificate required"
  - name: no CA list is sent
    run: |
      timeout 10 openssl s_client -connect 127.0.0.1:443 -servername shop.example.test < /dev/null 2>/dev/null | grep -E -o 'No client certificate CA names sent|Acceptable client certificate CA names' | head -n 1
    expect: "No client certificate CA names sent"
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 443 ssl;
      server_name shop.example.test;
      ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;

      ssl_trusted_certificate /etc/nlab/ca/ca.crt;
      ssl_verify_client       on;

      default_type text/plain;
      error_page 495 496 =403 @nocert;

      location / {
          return 200 "shop for $ssl_client_s_dn\n";
      }

      location @nocert {
          return 403 "certificate required\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
