---
id: mutual-tls
title: "Mutual TLS"
summary: "A server that asks the client for a certificate too: client certificates from the lab's CA and their `clientAuth` purpose; Apache's `SSLVerifyClient`, `SSLVerifyDepth`, and the CAs it trusts for clients in `SSLCACertificateFile` or a hashed `SSLCACertificatePath`, which are also the names it asks for; a client that does not send its intermediate, and a server certificate offered as a client's; letting in only some clients with `Require expr`, and passing the name on to a backend; revoking a client with a CRL; the same in nginx, with `ssl_verify_client`, `$ssl_client_s_dn`, `$ssl_client_verify` and `ssl_crl`; and client certificates from curl, a PKCS#12 file and Python."
minutes: 50
objectives:
  - Say what a server's certificate request holds, and what a client proves by answering it
  - Require client certificates from a CA in Apache, with `SSLVerifyClient` and `SSLCACertificateFile` or `SSLCACertificatePath`, and in nginx, with `ssl_verify_client`
  - Find why a client certificate is refused, from curl's alert and the server's log
  - Let in only some clients, and pass the client's name to a backend in a header it cannot forge
  - Refuse a revoked client certificate with a CRL in Apache and in nginx
sources:
  - title: "Apache: mod_ssl"
    url: https://httpd.apache.org/docs/2.4/mod/mod_ssl.html
  - title: "Apache: SSL/TLS Strong Encryption: How-To, Client Authentication and Access Control"
    url: https://httpd.apache.org/docs/2.4/ssl/ssl_howto.html
  - title: "nginx: ngx_http_ssl_module"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html
  - title: "RFC 8446: The Transport Layer Security (TLS) Protocol Version 1.3, section 4.3.2: Certificate Request"
    url: https://www.rfc-editor.org/rfc/rfc8446#section-4.3.2
resources:
  - title: "Apache: Expressions"
    url: https://httpd.apache.org/docs/2.4/expr.html
    kind: reference
    note: "The language of `Require expr`: the `SSL_CLIENT_*` variables, comparisons, regular expressions and functions."
  - title: "curl: --cert"
    url: https://curl.se/docs/manpage.html#-E
    kind: reference
    note: "`--cert`, `--key`, `--cert-type` and `--pass` for client certificates, in PEM, DER or PKCS#12."
  - title: "Python: ssl.SSLContext.load_cert_chain"
    url: https://docs.python.org/3/library/ssl.html#ssl.SSLContext.load_cert_chain
    kind: reference
    note: "A client certificate and key for Python's own HTTPS; the `requests` library takes the same two files as `cert=`."
  - title: "Smallstep: step-ca"
    url: https://smallstep.com/docs/step-ca/
    kind: tool
    note: "A small private CA with short-lived certificates for machines and people, and ACME, for running mutual TLS without renewing by hand."
---

## A server that asks back

In the handshakes so far, only the server proved who it was. A server can ask the client to do the same: in TLS 1.3 it sends a **CertificateRequest** after its own certificate, and the client answers with its own **Certificate** and a **CertificateVerify**, a signature over the handshake made with the certificate's key, as *The TLS handshake* showed for the server. Both ends are then known to each other: **mutual TLS**, or mTLS.

A password says the client knows something; a client certificate says it holds a key that a CA you trust vouched for, and the key never crosses the network. It is how services prove themselves to each other inside a network, how `kubectl` usually logs in to Kubernetes, how banks' APIs and devices in the field are reached, and how an admin page can be closed to everyone without a certificate.

## Client certificates

`tls-lab client NAME` gets a certificate from the lab's issuing CA for a person or a program named `NAME`, in `/etc/ssl/lab/clients`:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/web-lab

$ sudo /usr/local/lib/lab/tls-lab

$ sudo cp /srv/ca/root/ca.crt /usr/local/share/ca-certificates/lab-root.crt; sudo update-ca-certificates 2>/dev/null | grep added
1 added, 0 removed; done.

$ sudo /usr/local/lib/lab/tls-lab client alice; sudo /usr/local/lib/lab/tls-lab client bob

$ sudo ls -l /etc/ssl/lab/clients
total 24
-rw-r--r-- 1 root root 1300 Nov  1 00:02 alice.chain.crt
-rw-r--r-- 1 root root  656 Nov  1 00:02 alice.crt
-rw------- 1 root root  241 Nov  1 00:02 alice.key
-rw-r--r-- 1 root root 1300 Nov  1 00:02 bob.chain.crt
-rw-r--r-- 1 root root  656 Nov  1 00:02 bob.crt
-rw------- 1 root root  241 Nov  1 00:02 bob.key

$ openssl x509 -in /etc/ssl/lab/clients/alice.crt -noout -subject -issuer -ext keyUsage,extendedKeyUsage,subjectAltName
subject=O=Lab, CN=alice
issuer=O=Lab, CN=Lab Issuing CA
X509v3 Key Usage: critical
    Digital Signature
X509v3 Extended Key Usage:
    TLS Web Client Authentication

$ openssl x509 -in /etc/ssl/lab/shop.test.crt -noout -ext extendedKeyUsage
X509v3 Extended Key Usage:
    TLS Web Server Authentication
```

A client certificate is an ordinary certificate whose **extended key usage** is `clientAuth`, *TLS Web Client Authentication*; a server's is `serverAuth`. Its subject names a person or a service, not a host, so it needs no SAN. `alice.chain.crt` is the certificate and the issuing CA's, as for servers. The keys are root's; a copy for you, in a directory of its own:

```console runnable
$ mkdir -p ~/lab/mtls; cd ~/lab/mtls

$ sudo cp /etc/ssl/lab/clients/alice.* /etc/ssl/lab/clients/bob.* .; sudo chown $(id -un): alice.* bob.*

$ ls
alice.chain.crt  alice.crt  alice.key  bob.chain.crt  bob.crt  bob.key
```

## Apache: SSLVerifyClient

A site on 443 that asks for a certificate, `/var/www/shop` as before. Three directives do it:

- **`SSLVerifyClient require`** asks every client for a certificate and refuses the handshake without a good one. `optional` asks and lets a client without one in; `none`, the default, does not ask.
- **`SSLCACertificateFile`** is the CAs whose client certificates are good, in one PEM file. It is for clients only: what the server itself trusts elsewhere does not count.
- **`SSLVerifyDepth`** is how many CA certificates a client's chain may go up. 1, the default, is a certificate signed by a CA in the file; 2 lets one intermediate stand between them, the lab's issuing CA under its root.

```console runnable
$ sudo mkdir -p /var/www/shop; echo "<h1>Shop</h1>" | sudo tee /var/www/shop/index.html >/dev/null

$ sudo a2enmod ssl headers proxy_http
Considering dependency mime for ssl:
Module mime already enabled
Considering dependency socache_shmcb for ssl:
Enabling module socache_shmcb.
Enabling module ssl.
See /usr/share/doc/apache2/README.Debian.gz on how to configure SSL and create self-signed certificates.
Enabling module headers.
Considering dependency proxy for proxy_http:
Enabling module proxy.
Enabling module proxy_http.
To activate the new configuration, you need to run:
  systemctl restart apache2

$ sudo tee /etc/apache2/sites-available/shop-mtls.conf >/dev/null <<'EOF'
> <VirtualHost *:443>
>     ServerName shop.test
>     DocumentRoot /var/www/shop
>     SSLEngine on
>     SSLCertificateFile /etc/ssl/lab/shop.test.chain.crt
>     SSLCertificateKeyFile /etc/ssl/lab/shop.test.key
>     SSLCACertificateFile /srv/ca/root/ca.crt
>     SSLVerifyClient require
>     SSLVerifyDepth 2
> </VirtualHost>
> EOF

$ sudo a2ensite shop-mtls; sudo apache2ctl configtest
Enabling site shop-mtls.
To activate the new configuration, you need to run:
  systemctl reload apache2
AH00558: apache2: Could not reliably determine the server's fully qualified domain name, using 10.200.1.2. Set the 'ServerName' directive globally to suppress this message
Syntax OK

$ sudo systemctl restart apache2

$ curl -sS https://shop.test/
curl: (56) OpenSSL SSL_read: OpenSSL/3.5.5: error:0A00045C:SSL routines::tlsv13 alert certificate required, errno 0
```

`AH00558` is the warning about the machine's own name from *Apache* in [[web-servers-and-proxies]]. No certificate, no page: the server ended the handshake with TLS 1.3's alert `certificate required`. curl's error is 56, a failure receiving data, because in TLS 1.3 the client's certificate goes after the handshake has finished on curl's side, and the alert arrives when curl reads the answer. The certificate request carries the names of the CAs the server takes, from `SSLCACertificateFile`; `s_client` shows them:

```console runnable
$ openssl s_client -connect shop.test:443 -servername shop.test </dev/null 2>/dev/null | grep -A2 'Acceptable client' | grep -v Signature
Acceptable client certificate CA names
O=Lab, CN=Lab Root CA
```

`--cert` and `--key` are the client's certificate and key:

```console runnable
$ curl -sS --cert alice.crt --key alice.key https://shop.test/
curl: (56) OpenSSL SSL_read: OpenSSL/3.5.5: error:0A000418:SSL routines::tlsv1 alert unknown ca, errno 0

$ sudo grep -o 'Certificate Verification.*' /var/log/apache2/error.log | tail -1
Certificate Verification: Error (20): unable to get local issuer certificate
```

`unknown ca`, and error 20 in Apache's log: the server has only the root, and `alice.crt` is signed by the issuing CA, which the client did not send. It is the missing intermediate of *Certificate errors*, the other way round. Either the client sends its chain:

```console runnable
$ curl -sS --cert alice.chain.crt --key alice.key https://shop.test/
<h1>Shop</h1>
```

or the server knows the intermediate. **`SSLCACertificatePath`** is a directory of CA certificates instead of one file, found by their hash links, as in *Trust stores*, so a CA is added or taken away by adding or removing a file:

```console runnable
$ sudo mkdir -p /etc/apache2/client-cas; sudo cp /srv/ca/root/ca.crt /etc/apache2/client-cas/lab-root.crt; sudo cp /srv/ca/issuing/ca.crt /etc/apache2/client-cas/lab-issuing.crt

$ sudo openssl rehash -v /etc/apache2/client-cas
Doing /etc/apache2/client-cas
link lab-root.crt -> 5f1eee53.0
link lab-issuing.crt -> 967cd03e.0

$ sudo sed -i 's|SSLCACertificateFile /srv/ca/root/ca.crt|SSLCACertificatePath /etc/apache2/client-cas|' /etc/apache2/sites-available/shop-mtls.conf; sudo systemctl reload apache2

$ curl -sS --cert alice.crt --key alice.key https://shop.test/
<h1>Shop</h1>

$ openssl s_client -connect shop.test:443 -servername shop.test </dev/null 2>/dev/null | grep -A3 'Acceptable client' | grep -v Signature
Acceptable client certificate CA names
O=Lab, CN=Lab Issuing CA
O=Lab, CN=Lab Root CA
```

The server asks for both CAs now. A server that trusts many CAs sends a long list, and some clients choose their certificate from it; **`SSLCADNRequestFile`** sends the names in another file instead, without changing which CAs are trusted.

A certificate with the wrong purpose fails even from the right CA. `shop.test`'s own certificate, offered as a client's:

```console runnable
$ sudo curl -sS --cert /etc/ssl/lab/shop.test.crt --key /etc/ssl/lab/shop.test.key https://shop.test/
curl: (56) OpenSSL SSL_read: OpenSSL/3.5.5: error:0A000413:SSL routines::ssl/tls alert unsupported certificate, errno 0

$ sudo grep -o 'Certificate Verification.*' /var/log/apache2/error.log | tail -1
Certificate Verification: Error (26): unsuitable certificate purpose
```

## Who, not only whether

Every certificate from the lab's CA gets in now, bob's as well as alice's. Which client it was is in mod_ssl's variables: `SSL_CLIENT_S_DN` is the subject, `SSL_CLIENT_S_DN_CN` its common name, `SSL_CLIENT_I_DN` the issuer, `SSL_CLIENT_VERIFY` the result. **`Require expr`** lets in only the requests an expression is true for, here `/admin` for alice alone. **`RequestHeader set`**, from mod_headers, passes the name on to a backend, here the lab's `web1` at `10.0.80.11`, which answers with the request it got:

```console runnable
$ sudo tee /etc/apache2/sites-available/shop-mtls.conf >/dev/null <<'EOF'
> <VirtualHost *:443>
>     ServerName shop.test
>     SSLEngine on
>     SSLCertificateFile /etc/ssl/lab/shop.test.chain.crt
>     SSLCertificateKeyFile /etc/ssl/lab/shop.test.key
>     SSLCACertificatePath /etc/apache2/client-cas
>     SSLVerifyClient require
>     SSLVerifyDepth 2
>     <Location /admin>
>         Require expr "%{SSL_CLIENT_S_DN_CN} == 'alice'"
>     </Location>
>     RequestHeader set X-Client-CN "%{SSL_CLIENT_S_DN_CN}s"
>     ProxyPass / http://10.0.80.11/
> </VirtualHost>
> EOF

$ sudo apache2ctl configtest; sudo systemctl reload apache2
AH00558: apache2: Could not reliably determine the server's fully qualified domain name, using 10.200.1.2. Set the 'ServerName' directive globally to suppress this message
Syntax OK

$ curl -s --cert alice.crt --key alice.key https://shop.test/admin | grep -E '^web1|^X-Client'
web1 got GET /admin HTTP/1.1 from 10.0.80.1
X-Client-CN: alice

$ curl -s -o /dev/null -w '%{http_code}\n' --cert bob.crt --key bob.key https://shop.test/admin
403

$ sudo grep -o 'AH01630.*' /var/log/apache2/error.log | tail -1
AH01630: client denied by server configuration: proxy:http://10.0.80.11/admin

$ curl -s --cert bob.crt --key bob.key -H 'X-Client-CN: alice' https://shop.test/orders | grep -E '^web1|^X-Client'
web1 got GET /orders HTTP/1.1 from 10.0.80.1
X-Client-CN: bob
```

bob gets 403 for `/admin`, and Apache's log says why. Everywhere else bob gets in, and the backend is told it is bob, though the request carried `X-Client-CN: alice`: `set` replaces a header the client sent. `RequestHeader add` would have passed the client's on as well, and a backend that trusts the header would believe it. The backend must also be reachable only through the proxy, or anyone can send it any header.

## Revoking a client

bob's key is lost, and bob's certificate must stop working before it expires. The issuing CA revokes it and publishes a new CRL, as in *A certificate authority*:

```console runnable
$ sudo openssl ca -config /srv/ca/issuing/openssl.cnf -revoke /etc/ssl/lab/clients/bob.crt -crl_reason keyCompromise
Using configuration from /srv/ca/issuing/openssl.cnf
Revoking Certificate 8AC45F8A33401A523422B9E6E6DD32D3.
Database updated

$ sudo openssl ca -config /srv/ca/issuing/openssl.cnf -gencrl -out /etc/apache2/issuing.crl
Using configuration from /srv/ca/issuing/openssl.cnf

$ openssl crl -in /etc/apache2/issuing.crl -noout -text | grep -A6 'Revoked Certificates'
Revoked Certificates:
    Serial Number: 8AC45F8A33401A523422B9E6E6DD32D3
        Revocation Date: Nov  1 00:02:28 2026 GMT
        CRL entry extensions:
            X509v3 CRL Reason Code:
                Key Compromise
    Signature Algorithm: ecdsa-with-SHA256
```

Apache reads it from **`SSLCARevocationFile`**, or a hashed directory with `SSLCARevocationPath`. **`SSLCARevocationCheck leaf`** checks the client's own certificate against it; `chain` checks every CA's as well, and then needs a list from each, the root's too:

```console runnable
$ sudo sed -i 's|^    SSLVerifyDepth 2$|    SSLVerifyDepth 2\n    SSLCARevocationFile /etc/apache2/issuing.crl\n    SSLCARevocationCheck leaf|' /etc/apache2/sites-available/shop-mtls.conf; sudo systemctl reload apache2

$ curl -sS --cert bob.crt --key bob.key https://shop.test/
curl: (56) OpenSSL SSL_read: OpenSSL/3.5.5: error:0A000414:SSL routines::ssl/tls alert certificate revoked, errno 0

$ sudo grep -o 'Certificate Verification.*' /var/log/apache2/error.log | tail -1
Certificate Verification: Error (23): certificate revoked

$ curl -s --cert alice.crt --key alice.key https://shop.test/ | head -1
web1 got GET / HTTP/1.1 from 10.0.80.1
```

A CRL has an end, its `Next Update`, 7 days after it was made here. A server checking against a list that has expired refuses every client, so the CA must publish a new one well before, and every server must fetch it.

## nginx: ssl_verify_client

The same in nginx, which takes the CAs for clients in one file, **`ssl_client_certificate`**; its certificates are also the names nginx asks for. **`ssl_verify_client optional`** asks for a certificate and lets a client without one in, and the result is in variables for the configuration and the backend: **`$ssl_client_verify`** is `SUCCESS`, `FAILED:` and the reason, or `NONE`; **`$ssl_client_s_dn`** is the subject. An `error_log` at level `info` for the site shows why a certificate was refused, which the default level does not:

```console runnable
$ sudo systemctl stop apache2

$ sudo sh -c 'cat /srv/ca/issuing/ca.crt /srv/ca/root/ca.crt > /etc/nginx/client-cas.crt'

$ printf "%s\n" "server {" "    listen 443 ssl;" "    server_name shop.test;" "    ssl_certificate /etc/ssl/lab/shop.test.chain.crt;" "    ssl_certificate_key /etc/ssl/lab/shop.test.key;" "    ssl_client_certificate /etc/nginx/client-cas.crt;" "    ssl_verify_client optional;" "    ssl_verify_depth 2;" "    error_log /var/log/nginx/shop-mtls.log info;" "    location / {" "        proxy_set_header X-Client-DN \$ssl_client_s_dn;" "        proxy_set_header X-Client-Verify \$ssl_client_verify;" "        proxy_pass http://10.0.80.11;" "    }" "}" | sudo tee /etc/nginx/sites-available/shop-mtls >/dev/null

$ sudo ln -sf /etc/nginx/sites-available/shop-mtls /etc/nginx/sites-enabled/shop-mtls; sudo nginx -t -q && sudo systemctl start nginx

$ curl -s https://shop.test/a | grep -E '^web1|^X-Client'
web1 got GET /a HTTP/1.0 from 10.0.80.1
X-Client-Verify: NONE

$ curl -s --cert alice.crt --key alice.key https://shop.test/b | grep -E '^web1|^X-Client'
web1 got GET /b HTTP/1.0 from 10.0.80.1
X-Client-DN: CN=alice,O=Lab
X-Client-Verify: SUCCESS

$ curl -s --cert bob.crt --key bob.key https://shop.test/c | grep -E '^web1|^X-Client'
web1 got GET /c HTTP/1.0 from 10.0.80.1
X-Client-DN: CN=bob,O=Lab
X-Client-Verify: SUCCESS

$ sudo curl -s --cert /etc/ssl/lab/shop.test.crt --key /etc/ssl/lab/shop.test.key https://shop.test/d | grep -E '^web1|^X-Client|title'
<head><title>400 The SSL certificate error</title></head>
```

`$ssl_client_s_dn` is written the other way round from OpenSSL's, as RFC 4514 has it, the common name first. bob got in: bob's certificate is revoked at the CA, but this server has not been given the list. The server's certificate as a client's is refused even with `optional`, which lets in clients without a certificate, not clients with a bad one. Unlike Apache, nginx finishes the handshake and refuses at the HTTP level, with a 400 page; **`ssl_verify_client on`** refuses clients without a certificate the same way:

```console runnable
$ sudo sed -i 's/ssl_verify_client optional;/ssl_verify_client on;/' /etc/nginx/sites-available/shop-mtls; sudo nginx -t -q && sudo systemctl reload nginx

$ curl -s https://shop.test/ | grep title
<head><title>400 No required SSL certificate was sent</title></head>

$ sudo tail -2 /var/log/nginx/access.log
192.168.10.1 - - [01/Nov/2026:00:02:29 +0000] "GET /d HTTP/1.1" 400 224 "-" "curl/8.18.0"
192.168.10.1 - - [01/Nov/2026:00:02:30 +0000] "GET / HTTP/1.1" 400 246 "-" "curl/8.18.0"

$ sudo grep -o 'client SSL certificate verify error.*' /var/log/nginx/shop-mtls.log | tail -1
client SSL certificate verify error: (26:unsuitable certificate purpose) while reading client request headers, client: 192.168.10.1, server: shop.test, request: "GET /d HTTP/1.1", host: "shop.test"
```

The access log has both refusals as plain 400s, with nothing about why; the site's `info` log has the reason, OpenSSL's number and text, as Apache's error log did.

**`ssl_crl`** gives nginx revocation lists. It checks every certificate in the chain, so it needs the list of every CA, the root's as well; with only the issuing CA's, nobody gets in:

```console runnable
$ sudo cp /etc/apache2/issuing.crl /etc/nginx/client-cas.crl

$ sudo sed -i 's|    ssl_verify_depth 2;|    ssl_verify_depth 2;\n    ssl_crl /etc/nginx/client-cas.crl;|' /etc/nginx/sites-available/shop-mtls; sudo nginx -t -q && sudo systemctl reload nginx

$ curl -s --cert alice.crt --key alice.key https://shop.test/ | grep title
<head><title>400 The SSL certificate error</title></head>

$ sudo grep -o 'client SSL certificate verify error.*' /var/log/nginx/shop-mtls.log | tail -1
client SSL certificate verify error: (3:unable to get certificate CRL) while reading client request headers, client: 192.168.10.1, server: shop.test, request: "GET / HTTP/1.1", host: "shop.test"

$ sudo openssl ca -config /srv/ca/root/openssl.cnf -gencrl -out /etc/nginx/root.crl
Using configuration from /srv/ca/root/openssl.cnf

$ sudo sh -c 'cat /etc/apache2/issuing.crl /etc/nginx/root.crl > /etc/nginx/client-cas.crl'; sudo systemctl reload nginx

$ curl -s --cert alice.crt --key alice.key https://shop.test/ | head -1
web1 got GET / HTTP/1.0 from 10.0.80.1

$ curl -s --cert bob.crt --key bob.key https://shop.test/ | grep title
<head><title>400 The SSL certificate error</title></head>

$ sudo grep -o 'client SSL certificate verify error.*' /var/log/nginx/shop-mtls.log | tail -1
client SSL certificate verify error: (23:certificate revoked) while reading client request headers, client: 192.168.10.1, server: shop.test, request: "GET / HTTP/1.1", host: "shop.test"
```

## Other clients

Browsers, and many programs, take a client certificate as one **PKCS#12** file, as in *Certificates*: the certificate, its chain and its key, under a password. curl reads it with `--cert-type P12`, the password after a colon:

```console runnable
$ openssl pkcs12 -export -in alice.crt -inkey alice.key -certfile /srv/ca/issuing/ca.crt -out alice.p12 -passout pass:lab-p12

$ curl -s --cert-type P12 --cert alice.p12:lab-p12 https://shop.test/p12 | grep -E '^web1|^X-Client-DN'
web1 got GET /p12 HTTP/1.0 from 10.0.80.1
X-Client-DN: CN=alice,O=Lab
```

Python's own HTTPS takes the certificate and key with `load_cert_chain`; the `requests` library takes them as `cert=("alice.crt", "alice.key")`:

```console runnable
$ python3 -c 'import ssl, urllib.request; c = ssl.create_default_context(); c.load_cert_chain("alice.crt", "alice.key"); print(urllib.request.urlopen("https://shop.test/py", context=c).read().decode())' | grep -E '^web1|^X-Client-DN'
web1 got GET /py HTTP/1.0 from 10.0.80.1
X-Client-DN: CN=alice,O=Lab
```

- **`openssl s_client`** takes `-cert` and `-key`, and reads only the first certificate in the `-cert` file; the rest of the chain goes in `-cert_chain`.
- **`wget`** takes `--certificate` and `--private-key`.
- **Browsers** import the `.p12` into their own store, Firefox's or the system's, and ask which certificate to send when a site requests one; the CA names in the request are how they choose.

## Cleaning up

```console runnable
$ cd ~; rm -r ~/lab/mtls

$ sudo systemctl stop nginx; sudo rm /etc/nginx/sites-enabled/shop-mtls; sudo a2dissite -q shop-mtls; sudo rm /usr/local/share/ca-certificates/lab-root.crt; sudo update-ca-certificates 2>/dev/null | grep added
Site shop-mtls disabled.
0 added, 0 removed; done.
```

```mistakes
- **Putting every CA the system trusts in `SSLCACertificateFile`.** Anyone with a certificate from any public CA would get in; trust only the CA that issues your clients'.
- **Taking `optional` for "only good certificates or none".** In Apache and nginx it lets in clients without a certificate; check `SSL_CLIENT_VERIFY` or `$ssl_client_verify` for each one that matters.
- **Letting in every certificate from the CA when only some clients should.** Authentication is not authorization; `Require expr`, or a check of the subject in nginx, says who.
- **Passing the client's name with `RequestHeader add`, or not clearing it.** A client sends the header itself and the backend believes it; `set` replaces it.
- **Sending a client certificate without its intermediate to a server that has only the root.** The alert is `unknown ca`; send the chain, or give the server the intermediate.
- **Issuing a client a certificate with only `serverAuth`.** It is refused as `unsuitable certificate purpose` however good its CA.
- **Revoking a certificate and not giving the servers the list.** Every server keeps letting it in until it has the new CRL, and refuses everyone once the list it has expires.
- **Looking for nginx's reason in its default error log.** It logs client certificate failures at `info`; set an `error_log` at that level for the site.
```

```quiz
id: mtls-what-proves
question: "What does a client prove by answering a server's certificate request?"
options:
  - text: "That it holds the private key of a certificate a CA the server trusts issued"
    correct: true
  - "That it knows the server's private key"
  - "That its address is in the certificate"
  - "That it has the server's root CA"
explain: "Its CertificateVerify is a signature over the handshake with the certificate's key, which never crosses the network."
```

```quiz
id: mtls-unknown-ca
question: "Apache has `SSLCACertificateFile` with the lab's root only. curl sends `alice.crt`, signed by the lab's issuing CA, and gets `alert unknown ca`. What fixes it?"
options:
  - text: "Sending `alice.chain.crt`, or giving Apache the issuing CA's certificate too"
    correct: true
  - "Trusting the root on the client"
  - "Setting `SSLVerifyDepth 0`"
  - "Setting `SSLVerifyClient optional`"
explain: "The server could not link alice's certificate to its root without the intermediate; one end or the other must supply it."
```

```quiz
id: mtls-depth
question: "With only the lab's root in `SSLCACertificateFile`, why must `SSLVerifyDepth` be 2 for alice's certificate?"
options:
  - text: "The chain goes up two CA certificates, the issuing CA's and then the root's"
    correct: true
  - "Because alice sends two files"
  - "Because TLS 1.3 needs it"
  - "It need not; depth only limits server certificates"
explain: "The default, 1, allows only a certificate signed by a CA in the file."
```

```quiz
id: mtls-purpose
question: "A certificate from the right CA is refused as a client's with `unsuitable certificate purpose`. Why?"
options:
  - text: "Its extended key usage allows only `serverAuth`, not `clientAuth`"
    correct: true
  - "It has expired"
  - "Its key is too short"
  - "It has no SAN"
explain: "Error 26 is the purpose check; client certificates need `clientAuth`."
```

```quiz
id: mtls-header
question: "Apache passes the client's name to a backend in `X-Client-CN`. Why `RequestHeader set` and not `add`?"
options:
  - text: "`set` replaces any `X-Client-CN` the client sent itself"
    correct: true
  - "`add` is not allowed with a proxy"
  - "`set` is faster"
  - "`add` sends it only on the first request"
explain: "With `add`, a client's own header goes through as well, and a backend that trusts it can be fooled."
```

```quiz
id: mtls-nginx-optional
question: "nginx has `ssl_verify_client optional`. A client sends a certificate that fails verification. What happens?"
options:
  - text: "nginx answers 400 `The SSL certificate error`"
    correct: true
  - "It is let in, with `$ssl_client_verify` set to `FAILED`"
  - "The handshake ends with an alert"
  - "It is let in as a client without a certificate"
explain: "`optional` lets in clients with no certificate; a bad one is refused at the HTTP level, after the handshake."
```

```quiz
id: mtls-nginx-crl
question: "nginx is given `ssl_crl` with the issuing CA's CRL only, and now refuses every client. Why?"
options:
  - text: "It checks every certificate in the chain, and has no list for the root"
    correct: true
  - "The CRL is in the wrong format"
  - "`ssl_crl` turns off `ssl_client_certificate`"
  - "Every client was revoked"
explain: "The log says `unable to get certificate CRL`; a file with the root's CRL as well fixes it."
```

```quiz
id: mtls-acceptable-names
question: "What are the `Acceptable client certificate CA names` that `s_client` shows?"
options:
  - text: "The names of the CAs the server takes client certificates from, sent in its request"
    correct: true
  - "The CAs the client trusts"
  - "The names in the server's certificate"
  - "The clients the server will let in"
explain: "They come from `SSLCACertificateFile`, the directory in `SSLCACertificatePath`, `SSLCADNRequestFile`, or nginx's `ssl_client_certificate`, and help a client choose a certificate."
```

```task
id: mtls-nginx-require
title: No certificate, no entry
goal: |
  In the lab machine, nginx serves `https://shop.test/` from `/etc/nginx/sites-available/shop-mtls` and proxies it to a backend, which answers with the request it got. It asks for client certificates from the lab's CA but lets clients without one in. Make it refuse clients without a certificate, and pass the client's subject to the backend in a header `X-Client-DN`. carol's certificate and key are `~/lab/carol.crt` and `~/lab/carol.key`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab; cp /srv/ca/root/ca.crt /usr/local/share/ca-certificates/lab-root.crt; update-ca-certificates >/dev/null 2>&1; /usr/local/lib/lab/tls-lab client carol; mkdir -p /home/learner/lab; cp /etc/ssl/lab/clients/carol.crt /etc/ssl/lab/clients/carol.key /home/learner/lab/; chown learner: /home/learner/lab /home/learner/lab/carol.crt /home/learner/lab/carol.key; systemctl stop apache2; cat /srv/ca/issuing/ca.crt /srv/ca/root/ca.crt > /etc/nginx/client-cas.crt; printf "%s\n" "server {" "    listen 443 ssl;" "    server_name shop.test;" "    ssl_certificate /etc/ssl/lab/shop.test.chain.crt;" "    ssl_certificate_key /etc/ssl/lab/shop.test.key;" "    ssl_client_certificate /etc/nginx/client-cas.crt;" "    ssl_verify_client optional;" "    location / {" "        proxy_set_header X-Client-Verify \$ssl_client_verify;" "        proxy_pass http://10.0.80.11;" "    }" "}" > /etc/nginx/sites-available/shop-mtls; ln -sf /etc/nginx/sites-available/shop-mtls /etc/nginx/sites-enabled/shop-mtls; systemctl start nginx'
hints:
  - '`ssl_verify_client` has three useful values: `off`, `optional` and `on`.'
  - 'The client''s subject is `$ssl_client_s_dn`; `proxy_set_header X-Client-DN $ssl_client_s_dn;` beside the other `proxy_set_header` passes it on.'
  - 'Test with `curl -s https://shop.test/` and with `curl -s --cert ~/lab/carol.crt --key ~/lab/carol.key https://shop.test/`, after `sudo nginx -t && sudo systemctl reload nginx`.'
checks:
  - name: a client without a certificate gets nginx's 400
    run: |
      lab run 'for i in $(seq 20); do r=$(curl -s https://shop.test/ | grep -o "<title>.*</title>"); [ "$r" = "<title>400 No required SSL certificate was sent</title>" ] && break; sleep 0.5; done; echo "$r"'
    expect: "<title>400 No required SSL certificate was sent</title>"
  - name: the backend is told carol's subject
    run: |
      lab run 'for i in $(seq 20); do r=$(curl -s --cert /home/learner/lab/carol.crt --key /home/learner/lab/carol.key https://shop.test/x | grep "^X-Client-DN:"); [ -n "$r" ] && break; sleep 0.5; done; echo "$r"'
    expect: "X-Client-DN: CN=carol,O=Lab"
  - name: carol's certificate is verified
    run: |
      lab run 'curl -s --cert /home/learner/lab/carol.crt --key /home/learner/lab/carol.key https://shop.test/y | grep "^X-Client-Verify:"'
    expect: "X-Client-Verify: SUCCESS"
solution: |
  lab run 'sed -i -e "s/ssl_verify_client optional;/ssl_verify_client on;/" -e "s|^\(        proxy_set_header X-Client-Verify .*\)$|\1\n        proxy_set_header X-Client-DN \$ssl_client_s_dn;|" /etc/nginx/sites-available/shop-mtls; nginx -t && systemctl reload nginx'
```

```task
id: mtls-only-alice
title: Only alice
goal: |
  In the lab machine, Apache serves `https://shop.test/` from `/var/www/shop`, configured in `/etc/apache2/sites-available/shop-mtls.conf`, to any client with a certificate from the lab's CA. Make `/admin/` answer only alice, and every other client 403, leaving the rest of the site to everyone. alice's and bob's certificates and keys are in `~/lab`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab; cp /srv/ca/root/ca.crt /usr/local/share/ca-certificates/lab-root.crt; update-ca-certificates >/dev/null 2>&1; /usr/local/lib/lab/tls-lab client alice; /usr/local/lib/lab/tls-lab client bob; mkdir -p /home/learner/lab; cp /etc/ssl/lab/clients/alice.chain.crt /etc/ssl/lab/clients/alice.key /etc/ssl/lab/clients/bob.chain.crt /etc/ssl/lab/clients/bob.key /home/learner/lab/; chown learner: /home/learner/lab /home/learner/lab/alice.chain.crt /home/learner/lab/alice.key /home/learner/lab/bob.chain.crt /home/learner/lab/bob.key; mkdir -p /var/www/shop/admin; echo shop > /var/www/shop/index.html; echo admin > /var/www/shop/admin/index.html; printf "%s\n" "<VirtualHost *:443>" "    ServerName shop.test" "    DocumentRoot /var/www/shop" "    SSLEngine on" "    SSLCertificateFile /etc/ssl/lab/shop.test.chain.crt" "    SSLCertificateKeyFile /etc/ssl/lab/shop.test.key" "    SSLCACertificateFile /srv/ca/root/ca.crt" "    SSLVerifyClient require" "    SSLVerifyDepth 2" "</VirtualHost>" > /etc/apache2/sites-available/shop-mtls.conf; a2enmod -q ssl; a2ensite -q shop-mtls; systemctl restart apache2'
hints:
  - 'mod_ssl puts the client certificate''s common name in `SSL_CLIENT_S_DN_CN`.'
  - 'A `<Location /admin>` section inside the `VirtualHost` limits only that part of the site.'
  - 'In it, `Require expr "%{SSL_CLIENT_S_DN_CN} == ''alice''"`; then `sudo apache2ctl configtest && sudo systemctl reload apache2`.'
checks:
  - name: alice gets /admin/
    run: |
      lab run 'curl -s --cert /home/learner/lab/alice.chain.crt --key /home/learner/lab/alice.key https://shop.test/admin/'
    expect: admin
  - name: bob gets 403 for /admin/
    run: |
      lab run 'for i in $(seq 20); do r=$(curl -s -o /dev/null -w "%{http_code}" --cert /home/learner/lab/bob.chain.crt --key /home/learner/lab/bob.key https://shop.test/admin/); [ "$r" = "403" ] && break; sleep 0.5; done; echo "$r"'
    expect: "403"
  - name: bob still gets the rest of the site
    run: |
      lab run 'curl -s --cert /home/learner/lab/bob.chain.crt --key /home/learner/lab/bob.key https://shop.test/'
    expect: shop
solution: |
  lab run 'sed -i "s|^</VirtualHost>|    <Location /admin>\n        Require expr \"%{SSL_CLIENT_S_DN_CN} == '\''alice'\''\"\n    </Location>\n</VirtualHost>|" /etc/apache2/sites-available/shop-mtls.conf; apache2ctl configtest && systemctl reload apache2'
```

```task
id: mtls-revoke-bob
title: bob's lost key
goal: |
  In the lab machine, Apache serves `https://shop.test/`, configured in `/etc/apache2/sites-available/shop-mtls.conf`, to any client with a certificate from the lab's CA. bob has lost their key. Revoke bob's certificate, `/etc/ssl/lab/clients/bob.crt`, in the lab's issuing CA, `/srv/ca/issuing`, and make Apache refuse it, while alice still gets in.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab; cp /srv/ca/root/ca.crt /usr/local/share/ca-certificates/lab-root.crt; update-ca-certificates >/dev/null 2>&1; /usr/local/lib/lab/tls-lab client alice; /usr/local/lib/lab/tls-lab client bob; mkdir -p /var/www/shop; echo shop > /var/www/shop/index.html; printf "%s\n" "<VirtualHost *:443>" "    ServerName shop.test" "    DocumentRoot /var/www/shop" "    SSLEngine on" "    SSLCertificateFile /etc/ssl/lab/shop.test.chain.crt" "    SSLCertificateKeyFile /etc/ssl/lab/shop.test.key" "    SSLCACertificateFile /srv/ca/root/ca.crt" "    SSLVerifyClient require" "    SSLVerifyDepth 2" "</VirtualHost>" > /etc/apache2/sites-available/shop-mtls.conf; a2enmod -q ssl; a2ensite -q shop-mtls; systemctl restart apache2'
hints:
  - '`sudo openssl ca -config /srv/ca/issuing/openssl.cnf -revoke /etc/ssl/lab/clients/bob.crt` marks it revoked in the CA''s `index.txt`.'
  - '`sudo openssl ca -config /srv/ca/issuing/openssl.cnf -gencrl -out FILE` writes the CA''s list of revoked certificates.'
  - 'In the `VirtualHost`, `SSLCARevocationFile FILE` and `SSLCARevocationCheck leaf`, then `sudo systemctl reload apache2`. Test with `sudo curl --cert /etc/ssl/lab/clients/bob.chain.crt --key /etc/ssl/lab/clients/bob.key https://shop.test/`.'
checks:
  - name: bob's certificate is revoked in the issuing CA
    run: |
      lab run 'grep "/CN=bob$" /srv/ca/issuing/index.txt | cut -c1'
    expect: R
  - name: Apache refuses bob
    run: |
      lab run 'for i in $(seq 20); do if curl -s -o /dev/null --cert /etc/ssl/lab/clients/bob.chain.crt --key /etc/ssl/lab/clients/bob.key https://shop.test/; then r=accepted; else r=refused; break; fi; sleep 0.5; done; echo "$r"'
    expect: refused
  - name: alice still gets in
    run: |
      lab run 'curl -s --cert /etc/ssl/lab/clients/alice.chain.crt --key /etc/ssl/lab/clients/alice.key https://shop.test/'
    expect: shop
solution: |
  lab run 'openssl ca -config /srv/ca/issuing/openssl.cnf -revoke /etc/ssl/lab/clients/bob.crt; openssl ca -config /srv/ca/issuing/openssl.cnf -gencrl -out /etc/apache2/issuing.crl; sed -i "s|^    SSLVerifyDepth 2$|    SSLVerifyDepth 2\n    SSLCARevocationFile /etc/apache2/issuing.crl\n    SSLCARevocationCheck leaf|" /etc/apache2/sites-available/shop-mtls.conf; systemctl reload apache2'
```
