---
id: certificates-and-keys
title: "Certificates, keys and chains"
summary: "An HTTPS server needs three things from you: a port that speaks TLS, a certificate that names the site, and the private key that matches it. Read a certificate and match it to its key, build a chain through an intermediate CA and see what a missing or misplaced certificate does, keep an encrypted key usable with ssl_password_file, and meet the key forms and the directive that nginx removed in 1.25.1."
minutes: 45
objectives:
  - "Turn on HTTPS with `listen 443 ssl`, `ssl_certificate` and `ssl_certificate_key`, redirect HTTP to it, and say who reads the key and when"
  - "Read a certificate's subject, issuer, dates and names with `openssl x509`, and prove a key belongs to a certificate"
  - "Build a chain through an intermediate CA, put it in the file in the right order, and recognise the errors a missing or misplaced certificate gives"
  - "Load an encrypted key with `ssl_password_file`, and know the `engine:`, `store:` (1.29.0) and `data:` key forms and `ssl_engine`"
  - "Know that `ssl on;` was removed in 1.25.1, and that the same directives work in `stream` and `mail`"
sources:
  - title: "nginx: Configuring HTTPS servers"
    url: https://nginx.org/en/docs/http/configuring_https_servers.html
  - title: "nginx: ngx_http_ssl_module"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html
  - title: "nginx: ssl_engine (core module)"
    url: https://nginx.org/en/docs/ngx_core_module.html#ssl_engine
  - title: "nginx: ngx_stream_ssl_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_ssl_module.html
  - title: "nginx: ngx_mail_ssl_module"
    url: https://nginx.org/en/docs/mail/ngx_mail_ssl_module.html
  - title: "nginx: CHANGES"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: src/event/ngx_event_openssl.c (loading certificates and keys)"
    url: https://github.com/nginx/nginx/blob/master/src/event/ngx_event_openssl.c
  - title: "openssl-x509(1), OpenSSL 3.5"
    url: https://raw.githubusercontent.com/openssl/openssl/openssl-3.5/doc/man1/openssl-x509.pod.in
  - title: "openssl-s_client(1), OpenSSL 3.5"
    url: https://docs.openssl.org/3.5/man1/openssl-s_client/
resources:
  - title: "RFC 7512: The PKCS #11 URI Scheme"
    url: https://datatracker.ietf.org/doc/html/rfc7512
    kind: spec
    note: "The URI form a hardware token's key takes in `ssl_certificate_key store:...` (1.29.0)."
---

## What an HTTPS server needs

[[http2-and-http3]] put two TLS lines in a server and moved on. This module goes through what they do, starting with nginx's own guide, [Configuring HTTPS servers](https://nginx.org/en/docs/http/configuring_https_servers.html), and the [ngx_http_ssl_module](https://nginx.org/en/docs/http/ngx_http_ssl_module.html) page.

In a TLS handshake the server sends its certificate, and with it the certificates that link it to a root the client trusts. Then it proves it holds the private key that matches the certificate, by signing the handshake with it. The guide puts the two halves plainly:

- "The server certificate is a public entity. It is sent to every client that connects to the server."
- "The private key is a secure entity and should be stored in a file with restricted access, however, it must be readable by nginx's master process."

The master process reads both files as root when nginx starts and at every reload, before the workers exist. So the key can be mode 600 and belong to anyone; the workers, which run as `nginx`, never open it. (One exception, certificates loaded per handshake, is [the fifth lesson](certificates-by-variable)'s.)

The lab's CA signs certificates for you. One for `www.example.test`:

```console runnable
$ nlab cert www.example.test
/home/learner/lab/certs/www.example.test.crt and www.example.test.key for www.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```

```console runnable
$ ls -l ~/lab/certs
total 8
-rw-r--r-- 1 learner learner 790 Nov 16 10:00 www.example.test.crt
-rw------- 1 learner learner 241 Nov 16 10:00 www.example.test.key
```
<!-- capture: the sizes and dates vary; the modes 644 and 600 and the owner learner are what the text uses -->

- **`www.example.test.crt`**, mode 644: the certificate, public, in PEM (base64 between `-----BEGIN CERTIFICATE-----` lines).
- **`www.example.test.key`**, mode 600, the learner's: the private key. Only the learner and root can read it, and root is enough for nginx's master.

## A first HTTPS server

```sh runnable
sudo tee /etc/nginx/conf.d/tls.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
    default_type text/plain;
    return 200 "www over $ssl_protocol with $ssl_cipher\n";
}

server {
    listen 80;
    server_name www.example.test;
    return 301 https://$host$request_uri;
}
EOF
```

- **`listen 443 ssl;`**: connections to port 443 speak TLS. The `ssl` parameter belongs to the address and port, so every server on 443 shares it.
- **`ssl_certificate`** names the certificate file, **`ssl_certificate_key`** the key file. Both are PEM, and the paths are absolute; a relative one would be read from `/etc/nginx`.
- **`$ssl_protocol`** and **`$ssl_cipher`** hold the protocol and the cipher suite of the connection, so the response says how it travelled.
- **The second server** answers plain HTTP for the same name with a redirect to the same URL on HTTPS, the pattern [[rewrites-and-redirects]] left waiting for a server behind it. `$host` is the name without a port and `$request_uri` the original path and query.

The two directives, from the module page:

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `ssl_certificate file;` | none | `http`, `server` | |
| `ssl_certificate_key file;` | none | `http`, `server` | |

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q '^www' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://www.example.test/
www over TLSv1.3 with TLS_AES_256_GCM_SHA384
```
<!-- capture: the TLS 1.3 suite curl and nginx agree on -->

- **The loop** waits, a quarter second at a time and ten seconds at most, until the new workers answer: a reload returns before they take over.
- **No `-k`**: curl checks the certificate against the system's trusted roots, and the lab's CA, `/etc/nlab/ca/ca.crt`, is one of them. A browser on your own machine would refuse this certificate, as it does not know the lab's CA.
- **`TLSv1.3`** and **`TLS_AES_256_GCM_SHA384`**: the newest protocol both sides speak, and the first suite in curl's list that nginx accepts. [The next lesson](protocols-ciphers-and-groups) takes both apart.

The plain-HTTP side:

```console runnable
$ curl -sS -m 10 -o /dev/null -D - http://www.example.test/ | grep -E '^HTTP|^Location'
HTTP/1.1 301 Moved Permanently
Location: https://www.example.test/

$ curl -sS -m 10 -L http://www.example.test/
www over TLSv1.3 with TLS_AES_256_GCM_SHA384
```

- **`-D -`** prints the response headers and **`-o /dev/null`** drops the body; **`-L`** follows the `Location`.

### One server for both, and the directive that is gone

The guide shows the other way: one server with both listen lines, when the HTTP and HTTPS sites are the same.

```nginx
server {
    listen 80;
    listen 443 ssl;
    server_name www.example.com;
    ssl_certificate     www.example.com.crt;
    ssl_certificate_key www.example.com.key;
    ...
}
```

Old configurations turned TLS on with a directive instead, `ssl on;`, which made every listen of the server TLS and so could not mix the two. The guide says the `ssl` parameter of `listen` "was added to solve this issue". The [`ssl`](https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl) directive was made obsolete in 1.15.0 and "was removed in 1.25.1": on 1.31.8, `nginx -t` stops at it with `unknown directive "ssl"`. The [mail](https://nginx.org/en/docs/mail/ngx_mail_ssl_module.html) module's `ssl` went the same way. Wherever you meet `ssl on;`, write `listen ... ssl` instead.

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `ssl on \| off;` | `ssl off;` | `http`, `server` | obsolete 1.15.0, removed 1.25.1 |

### Plain HTTP on the TLS port

```console runnable
$ curl -sS -m 10 http://www.example.test:443/ | grep -o 'The plain HTTP request was sent to HTTPS port'
The plain HTTP request was sent to HTTPS port
```

nginx reads the first bytes, sees no TLS handshake, and answers 400 with that text. Internally the code is 497, one of three non-standard codes the module page lists ("a regular request has been sent to the HTTPS port"); `error_page 497 https://$host$request_uri;` turns it into a redirect instead.

### A TLS port without a certificate

The certificate is not optional. A server alone on port 8093 with `ssl` and no certificate:

```sh runnable
sudo tee /etc/nginx/conf.d/nocert.conf > /dev/null <<'EOF'
server {
    listen 8093 ssl;
    return 200 "never\n";
}
EOF
```

```console runnable
$ sudo nginx -t; sudo rm /etc/nginx/conf.d/nocert.conf
nginx: [emerg] no "ssl_certificate" is defined for the "listen ... ssl" directive in /etc/nginx/conf.d/nocert.conf:1
nginx: configuration file /etc/nginx/nginx.conf test failed
```
<!-- capture: the message and the line it names, the server block's first line -->

The test refuses the configuration, and the running nginx goes on with the old one; the file is gone again. The one exception is a server that refuses every handshake on purpose, `ssl_reject_handshake on;`, which needs no certificate ([the fourth lesson](sni-and-several-certificates)).

## Reading a certificate

```console runnable
$ openssl x509 -in ~/lab/certs/www.example.test.crt -noout -subject -issuer -dates -ext subjectAltName,extendedKeyUsage
subject=CN = www.example.test
issuer=O = nlab, CN = nlab lab CA
notBefore=Nov 16 10:00:00 2026 GMT
notAfter=Nov 16 10:00:00 2027 GMT
X509v3 Subject Alternative Name: 
    DNS:www.example.test
X509v3 Extended Key Usage: 
    TLS Web Server Authentication
```
<!-- capture: the dates (a year apart), the spacing of the subject and issuer lines in OpenSSL 3.5, and the order of the printed fields -->

- **`openssl x509 -in FILE -noout`**: read a certificate and print none of its PEM back.
- **`-subject`**: who the certificate is for. `CN` is the common name; browsers ignore it and look only at the alternative names.
- **`-issuer`**: who signed it, here the lab's CA, organisation `nlab`.
- **`-dates`**: `notBefore` and `notAfter`, the validity window. `nlab cert` gives 365 days.
- **`-ext subjectAltName,extendedKeyUsage`** prints those extensions: the names the certificate is valid for (`DNS:www.example.test`) and what it may be used for, `TLS Web Server Authentication` (serverAuth). A client compares the name it connected to with the `DNS:` entries.

Does a key belong to a certificate? Both contain the same public key, so compare it:

```console runnable
$ openssl x509 -in ~/lab/certs/www.example.test.crt -noout -pubkey | openssl sha256; openssl pkey -in ~/lab/certs/www.example.test.key -pubout | openssl sha256
SHA2-256(stdin)= 0b5e6f3c8e1d2a4b7c9d0e1f2a3b4c5d6e7f8091a2b3c4d5e6f708192a3b4c5d
SHA2-256(stdin)= 0b5e6f3c8e1d2a4b7c9d0e1f2a3b4c5d6e7f8091a2b3c4d5e6f708192a3b4c5d
```
<!-- capture: the hash differs per key; the two lines must be equal -->

- **`x509 -pubkey`** prints the public key inside the certificate; **`pkey -pubout`** derives the public key from the private key. Equal hashes, a matching pair. This works for RSA and ECDSA keys alike, which is why it beats the older `-modulus` comparison, an RSA-only trick.

## Chains

A browser trusts a list of root CAs. Roots rarely sign server certificates themselves: they sign an intermediate CA, which signs servers. So a client that has only the root needs the intermediate from the server to build the path leaf, intermediate, root. The guide: a CA hands out "a bundle of chained certificates which should be concatenated to the signed server certificate", and "The server certificate must appear before the chained certificates in the combined file".

Make an intermediate CA in `~/lab/pki`, signed by the lab's root. The lab's CA key, `/etc/nlab/ca/ca.key`, is the learner's, so you can sign with it:

```sh runnable
mkdir -p ~/lab/pki
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out ~/lab/pki/int.key
openssl req -new -key ~/lab/pki/int.key -subj '/O=lab/CN=lab intermediate CA' -out ~/lab/pki/int.csr
printf '%s\n' 'basicConstraints = critical, CA:TRUE, pathlen:0' 'keyUsage = critical, keyCertSign, cRLSign' 'subjectKeyIdentifier = hash' 'authorityKeyIdentifier = keyid' > ~/lab/pki/int.ext
openssl x509 -req -in ~/lab/pki/int.csr -CA /etc/nlab/ca/ca.crt -CAkey /etc/nlab/ca/ca.key -days 365 -extfile ~/lab/pki/int.ext -out ~/lab/pki/int.crt
```

- **`openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256`**: a new ECDSA key on the P-256 curve. `genpkey` writes private keys with mode 600.
- **`openssl req -new -key ... -subj ...`**: a certificate signing request (CSR), the public key and the wanted name, signed by the key to prove the requester holds it.
- **The extension file**: `basicConstraints = critical, CA:TRUE, pathlen:0` makes it a CA that may sign servers but no further CAs; `keyUsage = critical, keyCertSign, cRLSign` limits the key to signing certificates and revocation lists; the two key identifiers help clients find the issuer.
- **`openssl x509 -req -in CSR -CA ... -CAkey ...`**: sign the request with the root. **`-extfile`** adds the extensions; **`-days 365`** the lifetime. With no serial file named, OpenSSL picks a random serial, which its manual calls "the recommended practice". It prints `Certificate request self-signature ok` and the subject.

Now a server certificate for `shop.example.test`, signed by the intermediate:

```sh runnable
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out ~/lab/pki/shop.key
openssl req -new -key ~/lab/pki/shop.key -subj '/CN=shop.example.test' -out ~/lab/pki/shop.csr
printf '%s\n' 'basicConstraints = CA:FALSE' 'keyUsage = critical, digitalSignature' 'extendedKeyUsage = serverAuth' 'subjectAltName = DNS:shop.example.test' 'subjectKeyIdentifier = hash' 'authorityKeyIdentifier = keyid' > ~/lab/pki/leaf.ext
openssl x509 -req -in ~/lab/pki/shop.csr -CA ~/lab/pki/int.crt -CAkey ~/lab/pki/int.key -days 90 -extfile ~/lab/pki/leaf.ext -out ~/lab/pki/shop.crt
```

- **`CA:FALSE`**, **`digitalSignature`** and **`serverAuth`**: an end certificate for a TLS server. An ECDSA key only signs, so it needs no `keyEncipherment`.
- **`subjectAltName = DNS:shop.example.test`**: the name clients check.

`openssl verify` shows the problem a server must solve:

```console runnable
$ openssl verify -CAfile /etc/nlab/ca/ca.crt ~/lab/pki/shop.crt
CN = shop.example.test
error 20 at 0 depth lookup: unable to get local issuer certificate
error /home/learner/lab/pki/shop.crt: verification failed

$ openssl verify -CAfile /etc/nlab/ca/ca.crt -untrusted ~/lab/pki/int.crt ~/lab/pki/shop.crt
/home/learner/lab/pki/shop.crt: OK
```
<!-- capture: the failure lines in OpenSSL 3.5's wording -->

- **`-CAfile`**: the trusted root, as a client has it.
- **Without the intermediate**: error 20, `unable to get local issuer certificate`, at depth 0, the leaf: nothing known signed it.
- **`-untrusted int.crt`**: an extra certificate to build the path with, not trusted by itself; with it the path reaches the root. A server sends exactly this kind of help.

### Leaf only

```sh runnable
sudo tee /etc/nginx/conf.d/chain.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name shop.example.test;
    ssl_certificate     /home/learner/lab/pki/shop.crt;
    ssl_certificate_key /home/learner/lab/pki/shop.key;
    default_type text/plain;
    return 200 "shop\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://shop.example.test/ 2>&1 | grep -q -e '^shop' -e 'issuer' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://shop.example.test/ 2>&1 | head -n 1
curl: (60) SSL certificate problem: unable to get local issuer certificate
```
<!-- capture: curl's error 60 in curl 8.18's wording -->

`nginx -t` was happy: the key matches the certificate, and nginx does not check chains. The client is not: curl stops with error 60. A browser might show the page anyway: the guide notes that "Browsers usually store intermediate certificates which they receive and which are signed by trusted authorities", so one that met this intermediate on another site fills the gap. curl, openssl and most API clients keep no such store, which is why "it works in my browser" proves nothing about a chain.

### Leaf, then intermediate

```console runnable
$ cat ~/lab/pki/shop.crt ~/lab/pki/int.crt > ~/lab/pki/shop.chain.crt; sudo sed -i 's|pki/shop.crt;|pki/shop.chain.crt;|' /etc/nginx/conf.d/chain.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://shop.example.test/ 2>/dev/null | grep -q '^shop' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://shop.example.test/
shop
```

- **`cat leaf intermediate > chain`**: the file nginx sends, the server's certificate first, as the guide asks.
- **`sed -i 's|...|...|'`** swaps the file name in place; `|` as the separator avoids escaping the slashes.

What nginx sends now:

```console runnable
$ timeout 10 openssl s_client -connect shop.example.test:443 -showcerts < /dev/null 2>/dev/null | grep -E '^ [0-9] s:|^   i:|^Verify return code'
 0 s:CN = shop.example.test
   i:O = lab, CN = lab intermediate CA
 1 s:O = lab, CN = lab intermediate CA
   i:O = nlab, CN = nlab lab CA
Verify return code: 0 (ok)
```
<!-- capture: the subject spacing in OpenSSL 3.5's s_client -->

- **`openssl s_client -connect HOST:PORT`** opens a TLS connection and prints what it learned; with a name in `-connect`, it also sends that name as SNI. **`< /dev/null`** ends it at once, and **`timeout 10`** bounds it. **`-showcerts`** prints every certificate the server sent, not only the first.
- **`0 s:` / `i:`**: certificate 0 is the leaf, its subject `s:` and issuer `i:`. Certificate 1 is the intermediate, issued by the lab's root.
- **No certificate 2**: the root is not sent and should not be. The client must already have it, or it would be worthless; sending it only adds bytes to every handshake.
- **`Verify return code: 0 (ok)`**: the path checks out against the system's roots.

### The wrong order

```console runnable
$ cat ~/lab/pki/int.crt ~/lab/pki/shop.crt > ~/lab/pki/shop.wrong.crt; sudo sed -i 's|shop.chain.crt|shop.wrong.crt|' /etc/nginx/conf.d/chain.conf; sudo nginx -t; sudo sed -i 's|shop.wrong.crt|shop.chain.crt|' /etc/nginx/conf.d/chain.conf
nginx: [emerg] SSL_CTX_use_PrivateKey("/home/learner/lab/pki/shop.key") failed (SSL: error:05800074:x509 certificate routines::key values mismatch)
nginx: configuration file /etc/nginx/nginx.conf test failed
```
<!-- capture: the function name in the message (the guide's older text shows SSL_CTX_use_PrivateKey_file) and the OpenSSL reason -->

nginx takes the first certificate of the file as the server's own. Here that is the intermediate, whose public key is not the key's: `key values mismatch`. The guide shows the same error. The test failed, so nothing changed, and the second `sed` puts the right name back.

## Encrypted keys and ssl_password_file

A key can be stored encrypted under a passphrase:

```console runnable
$ openssl pkey -in ~/lab/pki/shop.key -aes256 -passout pass:lab-secret -out ~/lab/pki/shop.enc.key; head -n 1 ~/lab/pki/shop.enc.key
-----BEGIN ENCRYPTED PRIVATE KEY-----
```

- **`openssl pkey -in KEY -aes256 -passout pass:WORD -out FILE`**: write the key again, encrypted with AES-256 under that passphrase. `pass:` puts the passphrase on the command line, where `ps` and the shell's history see it; `-passout file:PATH` reads it from a file instead.

Without help, OpenSSL asks for the passphrase on the terminal, `Enter PEM pass phrase:`, at every start and reload: no good for a service. [`ssl_password_file`](https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_password_file) gives nginx a file "with passphrases for secret keys where each passphrase is specified on a separate line. Passphrases are tried in turn when loading the key."

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `ssl_password_file file;` | none | `http`, `server` | 1.7.3 |

First a file with only a wrong passphrase:

```console runnable
$ printf 'old-secret\n' > ~/lab/pki/shop.pass; chmod 600 ~/lab/pki/shop.pass; sudo sed -i -e 's|pki/shop.key;|pki/shop.enc.key;\n    ssl_password_file /home/learner/lab/pki/shop.pass;|' /etc/nginx/conf.d/chain.conf; grep -E 'key|pass' /etc/nginx/conf.d/chain.conf; sudo nginx -t
    ssl_certificate_key /home/learner/lab/pki/shop.enc.key;
    ssl_password_file /home/learner/lab/pki/shop.pass;
nginx: [emerg] cannot load certificate key "/home/learner/lab/pki/shop.enc.key": PEM_read_bio_PrivateKey() failed (SSL: error:1C800064:Provider routines::bad decrypt)
nginx: configuration file /etc/nginx/nginx.conf test failed
```
<!-- capture: the OpenSSL reasons after "failed" may be longer or differ in OpenSSL 3.5 -->

- **`sed -e 's|A|B\nC|'`**: GNU sed turns `\n` in the replacement into a new line, so the key line becomes two lines.
- **`cannot load certificate key ... PEM_read_bio_PrivateKey() failed`**: nginx tried every line of the file, one, and none decrypted the key: `bad decrypt`. With a password file nginx never prompts, so the test fails at once instead of waiting at the terminal.

Add the right passphrase as a second line:

```console runnable
$ printf 'old-secret\nlab-secret\n' > ~/lab/pki/shop.pass; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://shop.example.test/ 2>/dev/null | grep -q '^shop' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://shop.example.test/
shop
```

The first line failed, the second worked: that is "tried in turn", and it is how you rotate a passphrase without a moment where the file and the key disagree. The master reads the file as root, like the key, so mode 600 is right. The page's example sets a file at `http` level for every server and another in one server, and notes that a named pipe "can also be used instead of a file", so a program can hand over the passphrase without it resting on disk.

## Other places a key can come from

`ssl_certificate_key` takes more than a file name:

- **`engine:NAME:ID`** (1.7.9) "loads a secret key with a specified id from the OpenSSL engine name", for keys in hardware. Engines are OpenSSL's old plug-in interface, deprecated since OpenSSL 3.0 in favour of providers.
- **`store:SCHEME:ID`** (since 1.29.0) loads the key "with a specified id and OpenSSL provider registered URI scheme, such as pkcs11": the provider way to a key on a token or an HSM, the key never leaving it. CHANGES for 1.29.0 calls it "loading of secret keys from hardware tokens with OpenSSL provider".
- **`data:$variable`** (1.15.10) takes the key from a variable instead of a file, and file names may contain variables (1.15.9). Both load per handshake: [the fifth lesson](certificates-by-variable).

The core module's [`ssl_engine`](https://nginx.org/en/docs/ngx_core_module.html#ssl_engine) "Defines the name of the hardware SSL accelerator" for the whole process:

| Syntax | Default | Context |
| --- | --- | --- |
| `ssl_engine device;` | none | `main` |

It goes at the top of `nginx.conf`, outside `http`. The page adds that the engine "may be dynamically loaded by OpenSSL during configuration testing". Without such hardware, as in the lab, it has no use.

## Files nginx loads once

Since 1.27.2, "SSL certificates, secret keys, and CRLs are now cached on start or during reconfiguration" (CHANGES): a file several servers name is read once. The guide's older advice still reads well: a certificate with several names, and its key, at the `http` level, inherited by every server. Since 1.27.4 `ssl_object_cache_inheritable` (core, `main`, on by default) also keeps those loaded objects across a reload when the files have not changed; [[reloads-and-upgrades]] covers it.

## The same directives in stream and mail

The [stream](https://nginx.org/en/docs/stream/ngx_stream_ssl_module.html) and [mail](https://nginx.org/en/docs/mail/ngx_mail_ssl_module.html) modules have their own copies of these directives, with the same syntax, inside `stream { server { ... } }` and `mail { server { ... } }`: `listen 12345 ssl;` with `ssl_certificate` and `ssl_certificate_key` for TLS in front of any TCP service, and `listen 993 ssl;` for IMAPS. The rest of this module applies to them too, with two gaps: mail has no `ssl_certificate_cache` and no `ssl_reject_handshake`. [[stream-tcp-and-udp]] uses them.

```mistakes
- **Putting the intermediate first.** nginx takes the first certificate as the server's own: `key values mismatch`. Leaf first, then intermediates.
- **Serving the leaf alone.** `nginx -t` passes and a browser may cope, but curl and API clients fail with "unable to get local issuer certificate".
- **Adding the root to the chain.** Clients ignore it; it costs bytes on every handshake.
- **Keeping `ssl on;` from an old guide.** It was removed in 1.25.1; use `listen 443 ssl;`.
- **An encrypted key with no `ssl_password_file`.** OpenSSL asks on the terminal, which a service cannot answer.
- **Loosening the key's mode for nginx.** The master reads it as root; mode 600 is enough.
```

## Practice

```quiz
id: ck-who-reads
question: "The key file is mode 600 and belongs to `learner`. nginx's workers run as `nginx`. Can a server with `ssl_certificate_key /home/learner/lab/certs/www.example.test.key;` work?"
options:
  - text: "Yes: the master reads the key as root at start and at reload, before the workers exist"
    correct: true
  - "No: the workers must read the key at every handshake"
  - "Only if the key is mode 644"
  - "Only with `user learner;`"
explain: "Static certificates and keys are loaded by the master. Keys named with variables are another matter: the workers load those."
```

```quiz
id: ck-order
question: "Which order belongs in the file `ssl_certificate` names, for a server certificate issued by an intermediate CA?"
options:
  - text: "The server certificate, then the intermediate"
    correct: true
  - "The intermediate, then the server certificate"
  - "The server certificate, the intermediate, then the root"
  - "Any order: nginx sorts them"
explain: "nginx treats the first certificate as the server's own; the root is the client's to have."
```

```quiz
id: ck-missing-intermediate
question: "nginx serves only the leaf certificate. `nginx -t` passes. What does `curl https://shop.example.test/` say?"
options:
  - "Nothing: curl downloads the intermediate"
  - text: "Error 60: unable to get local issuer certificate"
    correct: true
  - "Error 35: handshake failure"
  - "A 495 response"
explain: "Without the intermediate the client cannot build a path to a root it trusts. nginx does not check chains."
```

```quiz
id: ck-ssl-on
question: "An old configuration has `ssl on;` in a server. What does nginx 1.31.8 make of it?"
options:
  - "It works with a deprecation warning"
  - "It is ignored"
  - text: "`nginx -t` fails with an unknown directive: it was removed in 1.25.1"
    correct: true
  - "It turns TLS on for every listen of the server"
explain: "Obsolete since 1.15.0, removed in 1.25.1. The `ssl` parameter of `listen` replaces it."
```

```quiz
id: ck-passfile
question: "`ssl_password_file` names a file with three lines. How does nginx use them?"
options:
  - "Only the first line"
  - "The lines are joined into one passphrase"
  - text: "Each line is a passphrase, tried in turn until one decrypts the key"
    correct: true
  - "Line N is for the Nth key of the server"
explain: "That is what lets a new passphrase be added before the key is re-encrypted."
```

```quiz
id: ck-497
question: "A client sends plain HTTP to port 443 where nginx listens with `ssl`. What happens?"
options:
  - "The connection hangs until a timeout"
  - text: "nginx answers 400 with 'The plain HTTP request was sent to HTTPS port', internally code 497"
    correct: true
  - "nginx redirects to HTTPS by default"
  - "nginx closes the connection with a TLS alert"
explain: "`error_page 497 ...` can turn it into a redirect."
```

```task
id: ck-chain-task
title: Serve a certificate with its chain
goal: |
  The setup made an intermediate CA and a server certificate for `api.example.test` signed by it, in `/home/learner/lab/task-chain`: `api.crt`, `api.key` and `int.crt`. Make `https://api.example.test/` answer `api chained` with a certificate path a client can check: send what clients need and nothing more. Write the server in `/etc/nginx/conf.d/api-chain.conf` and reload.
hints:
  - "Concatenate the leaf and the intermediate into a new file, leaf first."
  - "Leave the root out: clients have it."
  - "`openssl s_client -connect api.example.test:443 -showcerts < /dev/null` shows what nginx sends."
setup: |
  d=/home/learner/lab/task-chain; mkdir -p $d
  [ -s $d/int.crt ] && [ -s $d/api.crt ] || {
    openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out $d/int.key &&
    openssl req -new -key $d/int.key -subj '/O=lab/CN=lab task intermediate' -out $d/int.csr &&
    printf '%s\n' 'basicConstraints = critical, CA:TRUE, pathlen:0' 'keyUsage = critical, keyCertSign, cRLSign' > $d/int.ext &&
    openssl x509 -req -in $d/int.csr -CA /etc/nlab/ca/ca.crt -CAkey /etc/nlab/ca/ca.key -days 30 -extfile $d/int.ext -out $d/int.crt &&
    openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out $d/api.key &&
    openssl req -new -key $d/api.key -subj '/CN=api.example.test' -out $d/api.csr &&
    printf '%s\n' 'basicConstraints = CA:FALSE' 'extendedKeyUsage = serverAuth' 'subjectAltName = DNS:api.example.test' > $d/api.ext &&
    openssl x509 -req -in $d/api.csr -CA $d/int.crt -CAkey $d/int.key -days 30 -extfile $d/api.ext -out $d/api.crt
  } > /dev/null 2>&1
checks:
  - name: https://api.example.test/ answers and curl trusts it
    run: curl -sS -m 10 https://api.example.test/ 2>&1
    expect: "api chained"
    within: 30
  - name: nginx sends two certificates, the leaf and the intermediate
    run: timeout 10 openssl s_client -connect api.example.test:443 -showcerts < /dev/null 2>/dev/null | grep -c 'BEGIN CERTIFICATE'
    expect: "2"
  - name: The first certificate is the server's own
    run: timeout 10 openssl s_client -connect api.example.test:443 < /dev/null 2>/dev/null | openssl x509 -noout -subject
    match: 'subject=\s*CN\s*=\s*api\.example\.test'
solution: |
  cat ~/lab/task-chain/api.crt ~/lab/task-chain/int.crt > ~/lab/task-chain/api.chain.crt
  sudo tee /etc/nginx/conf.d/api-chain.conf > /dev/null <<'EOF'
  server {
      listen 443 ssl;
      server_name api.example.test;
      ssl_certificate     /home/learner/lab/task-chain/api.chain.crt;
      ssl_certificate_key /home/learner/lab/task-chain/api.key;
      default_type text/plain;
      return 200 "api chained\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ck-passphrase-task
title: Keep the key encrypted
goal: |
  The setup made `/home/learner/lab/task-pass/admin.crt` for `admin.example.test` and its key `admin.enc.key`, encrypted under the passphrase `lab-pass-2`. Serve `https://admin.example.test/`, answering `admin`, with that encrypted key as it is: write the passphrase into `/home/learner/lab/task-pass/admin.pass`, readable only by its owner, and the server into `/etc/nginx/conf.d/admin.conf`. Reload.
hints:
  - "`printf 'lab-pass-2\\n' > FILE` and `chmod 600 FILE`."
  - "`ssl_password_file` goes in the server beside `ssl_certificate_key`."
setup: |
  d=/home/learner/lab/task-pass; mkdir -p $d
  [ -s $d/admin.crt ] && [ -s $d/admin.enc.key ] || {
    openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -aes-256-cbc -pass pass:lab-pass-2 -out $d/admin.enc.key &&
    openssl req -new -key $d/admin.enc.key -passin pass:lab-pass-2 -subj '/CN=admin.example.test' -out $d/admin.csr &&
    printf '%s\n' 'basicConstraints = CA:FALSE' 'extendedKeyUsage = serverAuth' 'subjectAltName = DNS:admin.example.test' > $d/admin.ext &&
    openssl x509 -req -in $d/admin.csr -CA /etc/nlab/ca/ca.crt -CAkey /etc/nlab/ca/ca.key -days 30 -extfile $d/admin.ext -out $d/admin.crt
  } > /dev/null 2>&1
checks:
  - name: https://admin.example.test/ answers
    run: curl -sS -m 10 https://admin.example.test/ 2>&1
    expect: "admin"
    within: 30
  - name: The server loads the encrypted key
    run: grep -c -E '^\s*ssl_certificate_key\s+/home/learner/lab/task-pass/admin\.enc\.key;' /etc/nginx/conf.d/admin.conf
    expect: "1"
  - name: The server names a password file
    run: grep -c -E '^\s*ssl_password_file\s' /etc/nginx/conf.d/admin.conf
    expect: "1"
  - name: The password file is readable only by its owner
    run: stat -c %a /home/learner/lab/task-pass/admin.pass
    expect: "600"
solution: |
  printf 'lab-pass-2\n' > ~/lab/task-pass/admin.pass
  chmod 600 ~/lab/task-pass/admin.pass
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 443 ssl;
      server_name admin.example.test;
      ssl_certificate     /home/learner/lab/task-pass/admin.crt;
      ssl_certificate_key /home/learner/lab/task-pass/admin.enc.key;
      ssl_password_file   /home/learner/lab/task-pass/admin.pass;
      default_type text/plain;
      return 200 "admin\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
