---
id: tls-on-web-servers
title: "TLS on web servers"
summary: "HTTPS in Apache with `mod_ssl`: `SSLEngine`, `SSLCertificateFile` with the chain and `SSLCertificateKeyFile`, two sites on one address told apart by SNI, and what happens with no SNI or a `Host` that does not match it; a key that does not fit its certificate, which `configtest` passes and a restart does not; the protocols and cipher suites allowed, with `SSLProtocol` and `SSLCipherSuite`; less about the server in its answers, with `ServerTokens`, `ServerSignature` and `TraceEnable`; and the same in nginx, with a redirect from HTTP and HSTS."
minutes: 50
objectives:
  - Serve several names over HTTPS from one address in Apache, with `SSLEngine`, `SSLCertificateFile` and `SSLCertificateKeyFile`
  - Find why Apache or nginx will not start when a certificate and its key do not match
  - Set the protocols and cipher suites a server allows, with `SSLProtocol` and `SSLCipherSuite`, and in nginx
  - Hide the server's version, and keep `TRACE` off, with `ServerTokens`, `ServerSignature` and `TraceEnable`
  - Serve HTTPS from nginx, redirect HTTP to it, and send HSTS
sources:
  - title: "Apache HTTP Server: mod_ssl"
    url: https://httpd.apache.org/docs/2.4/mod/mod_ssl.html
  - title: "Apache HTTP Server: SSL/TLS Strong Encryption: How-To"
    url: https://httpd.apache.org/docs/2.4/ssl/ssl_howto.html
  - title: "Apache HTTP Server: core directives, ServerTokens, ServerSignature and TraceEnable"
    url: https://httpd.apache.org/docs/2.4/mod/core.html#servertokens
  - title: "nginx: ngx_http_ssl_module"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html
  - title: "RFC 6797: HTTP Strict Transport Security"
    url: https://www.rfc-editor.org/rfc/rfc6797
resources:
  - title: "Mozilla SSL Configuration Generator"
    url: https://ssl-config.mozilla.org/
    kind: tool
    note: "Protocols and cipher suites for Apache, nginx, HAProxy and others, at three levels of how old the clients may be; the source of the lists in this lesson."
  - title: "Mozilla: Server Side TLS"
    url: https://wiki.mozilla.org/Security/Server_Side_TLS
    kind: guide
    note: "Why each level allows what it does, and the oldest clients each still works with."
  - title: "Apache HTTP Server: Name-based virtual hosts and SNI"
    url: https://cwiki.apache.org/confluence/display/httpd/NameBasedSSLVHostsWithSNI
    kind: article
    note: "Several HTTPS names on one address, the default host for clients without SNI, and `SSLStrictSNIVHostCheck`."
  - title: "nginx: Configuring HTTPS servers"
    url: https://nginx.org/en/docs/http/configuring_https_servers.html
    kind: docs
    note: "nginx's own guide: the chain in `ssl_certificate`, session caches, and one server for HTTP and HTTPS."
  - title: "HSTS Preload List"
    url: https://hstspreload.org/
    kind: reference
    note: "The list browsers ship of names that are HTTPS only from the first visit, what it takes to join it, and why leaving it is slow."
---

## Before the servers

The lab's CA has to be trusted for curl and `s_client` to accept the servers' certificates without options, as *Trust stores* did:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/web-lab

$ sudo /usr/local/lib/lab/tls-lab

$ sudo cp /srv/ca/root/ca.crt /usr/local/share/ca-certificates/lab-root.crt; sudo update-ca-certificates 2>/dev/null | grep added
1 added, 0 removed; done.

$ sudo mkdir -p /var/www/shop /var/www/blog; echo '<h1>Shop</h1>' | sudo tee /var/www/shop/index.html >/dev/null; echo '<h1>Blog</h1>' | sudo tee /var/www/blog/index.html >/dev/null
```

## mod_ssl

Apache does TLS with **`mod_ssl`**, which Ubuntu installs with Apache but leaves off:

```console runnable
$ sudo a2enmod ssl
Considering dependency mime for ssl:
Module mime already enabled
Considering dependency socache_shmcb for ssl:
Enabling module socache_shmcb.
Enabling module ssl.
See /usr/share/doc/apache2/README.Debian.gz on how to configure SSL and create self-signed certificates.
To activate the new configuration, you need to run:
  systemctl restart apache2

$ grep -v -E '^\s*(#|$)' /etc/apache2/mods-available/ssl.conf
SSLRandomSeed startup builtin
SSLRandomSeed startup file:/dev/urandom 512
SSLRandomSeed connect builtin
SSLRandomSeed connect file:/dev/urandom 512
AddType application/x-x509-ca-cert .crt
AddType application/x-pkcs7-crl .crl
SSLPassPhraseDialog  exec:/usr/share/apache2/ask-for-passphrase
SSLSessionCache     shmcb:${APACHE_RUN_DIR}/ssl_scache(512000)
SSLSessionCacheTimeout  300
SSLCipherSuite HIGH:!aNULL
SSLProtocol all -SSLv2 -SSLv3 -TLSv1 -TLSv1.1
SSLSessionTickets off

$ grep -n -A2 'IfModule ssl_module' /etc/apache2/ports.conf
7:<IfModule ssl_module>
8-	Listen 443
9-</IfModule>
```

- **`socache_shmcb`**: a cache in shared memory, which **`SSLSessionCache`** keeps sessions in, so a client can resume one, as *The TLS handshake* did, with any of Apache's processes.
- **`SSLPassPhraseDialog`**: how Apache asks for the passphrase of an encrypted key at start. A server's key is usually left unencrypted, readable by root alone, so it can start unattended.
- **`SSLCipherSuite`** and **`SSLProtocol`**: the defaults for every site, which *Protocols and cipher suites* changes.
- **`Listen 443`**: once `mod_ssl` is on, Apache listens on 443 as well as 80.

Ubuntu ships a site for it, **`default-ssl`**, with the self-signed "snakeoil" certificate made when the package is installed. Sites of your own replace it.

## Two sites on one address

A site's `<VirtualHost *:443>` turns TLS on with **`SSLEngine on`**, and names its certificate with **`SSLCertificateFile`** and its key with **`SSLCertificateKeyFile`**. The certificate file holds the chain the server sends: the site's certificate first, then the issuing CA's. Two sites, in one file:

```console runnable
$ sudo tee /etc/apache2/sites-available/tls-sites.conf >/dev/null <<'EOF'
> <VirtualHost *:443>
>     ServerName shop.test
>     ServerAlias www.shop.test
>     DocumentRoot /var/www/shop
>     SSLEngine on
>     SSLCertificateFile /etc/ssl/lab/shop.test.chain.crt
>     SSLCertificateKeyFile /etc/ssl/lab/shop.test.key
> </VirtualHost>
>
> <VirtualHost *:443>
>     ServerName blog.test
>     DocumentRoot /var/www/blog
>     SSLEngine on
>     SSLCertificateFile /etc/ssl/lab/blog.test.chain.crt
>     SSLCertificateKeyFile /etc/ssl/lab/blog.test.key
> </VirtualHost>
> EOF

$ sudo a2ensite tls-sites; sudo apache2ctl configtest 2>&1 | tail -1; sudo systemctl start apache2
Enabling site tls-sites.
To activate the new configuration, you need to run:
  systemctl reload apache2
Syntax OK

$ sudo apache2ctl -S 2>&1 | grep -E '443|default server|namevhost|alias'
*:443                  is a NameVirtualHost
         default server shop.test (/etc/apache2/sites-enabled/tls-sites.conf:1)
         port 443 namevhost shop.test (/etc/apache2/sites-enabled/tls-sites.conf:1)
                 alias www.shop.test
         port 443 namevhost blog.test (/etc/apache2/sites-enabled/tls-sites.conf:10)

$ for h in shop.test www.shop.test blog.test; do curl -s https://$h/; done
<h1>Shop</h1>
<h1>Shop</h1>
<h1>Blog</h1>
```

All three names are on one address, `192.168.10.1`. Apache chooses the site before it can read the request, as the certificate comes first, so it goes by the name in the ClientHello's **SNI**. A client that sends none gets the **default server**, the first site for the address:

```console runnable
$ openssl s_client -connect shop.test:443 -noservername -brief </dev/null 2>&1 | grep -E 'Peer cert|Verif'
Peer certificate: CN=shop.test
Verification: OK

$ openssl s_client -connect shop.test:443 -servername blog.test -brief </dev/null 2>&1 | grep -E 'Peer cert|Verif'
Peer certificate: CN=blog.test
Verification: OK

$ curl -s -o /dev/null -w '%{http_code}\n' -H 'Host: blog.test' https://shop.test/
421
```

- **`-noservername`**: no SNI; `shop.test`'s certificate, the default's. A client that sends no SNI is rare by now; **`SSLStrictSNIVHostCheck on`** answers those with `403 Forbidden`.
- **`-servername blog.test`**: the same address, the other site.
- **`421`**, Misdirected Request: the connection was made for `shop.test`, by its SNI, and the request asks for `blog.test`. Apache refuses rather than answer for a site whose certificate the client never checked.

Before Apache 2.4.8 the chain went in a separate **`SSLCertificateChainFile`**; it still works, and is obsolete.

## A key that does not fit

A renewal makes a new key; a site still naming the old one, or another site's, has a certificate and a key that do not belong together:

```console runnable
$ sudo openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out /etc/ssl/lab/shop.test.key.new

$ sudo sed -i 's|shop.test.key$|shop.test.key.new|' /etc/apache2/sites-available/tls-sites.conf; sudo apache2ctl configtest 2>&1 | tail -1
Syntax OK

$ sudo systemctl restart apache2; echo "restart $?"
Job for apache2.service failed because the control process exited with error code.
See "systemctl status apache2.service" and "journalctl -xeu apache2.service" for details.
restart 1

$ sudo grep -o 'AH02565.*' /var/log/apache2/error.log
AH02565: Certificate and private key shop.test:443:0 from /etc/ssl/lab/shop.test.chain.crt and /etc/ssl/lab/shop.test.key.new do not match
```

- **`Syntax OK`**: `configtest` checks the files' syntax and does not open the certificates.
- **`restart 1`**: Apache loads them at start, finds the mismatch, and stops. A **`reload`** would have kept the old processes running, and the mistake hidden, until the next restart.
- **`AH02565`**: the site, and both files. `openssl x509 -noout -pubkey` and `openssl pkey -pubout`, as *Certificates* did, show which key fits.

Back to the right key, and Apache starts:

```console runnable
$ sudo sed -i 's|shop.test.key.new$|shop.test.key|' /etc/apache2/sites-available/tls-sites.conf; sudo rm /etc/ssl/lab/shop.test.key.new; sudo systemctl start apache2; systemctl is-active apache2
active
```

## Protocols and cipher suites

The defaults allow TLS 1.2 and 1.3, and for TLS 1.2 **`HIGH:!aNULL`**: every cipher suite OpenSSL rates high, without those that skip the certificate. That still includes suites with CBC and SHA-1:

```console runnable
$ openssl s_client -connect shop.test:443 -servername shop.test -tls1_2 -brief </dev/null 2>&1 | grep -E '^(Protocol|Ciphersuite)'
Protocol version: TLSv1.2
Ciphersuite: ECDHE-ECDSA-AES256-GCM-SHA384

$ openssl s_client -connect shop.test:443 -servername shop.test -tls1_2 -cipher ECDHE-ECDSA-AES128-SHA -brief </dev/null 2>&1 | grep -E '^(Protocol|Ciphersuite)'
Protocol version: TLSv1.2
Ciphersuite: ECDHE-ECDSA-AES128-SHA
```

A file in `conf-available` sets them for every site. These are Mozilla's "intermediate" lists, for this ECDSA key:

```console runnable
$ sudo tee /etc/apache2/conf-available/tls.conf >/dev/null <<'EOF'
> SSLProtocol -all +TLSv1.2 +TLSv1.3
> SSLCipherSuite ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305
> SSLCipherSuite TLSv1.3 TLS_AES_128_GCM_SHA256:TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256
> SSLHonorCipherOrder off
> EOF

$ sudo a2enconf tls >/dev/null; sudo apache2ctl configtest 2>&1 | tail -1; sudo systemctl reload apache2
Syntax OK

$ openssl s_client -connect shop.test:443 -servername shop.test -tls1_2 -cipher ECDHE-ECDSA-AES128-SHA -brief </dev/null 2>&1 | grep -o -E 'alert [a-z ]+failure|alert number [0-9]+'
alert handshake failure
alert number 40

$ openssl s_client -connect shop.test:443 -servername shop.test -tls1_3 -ciphersuites TLS_CHACHA20_POLY1305_SHA256 -brief </dev/null 2>&1 | grep -E '^(Protocol|Ciphersuite)'
Protocol version: TLSv1.3
Ciphersuite: TLS_CHACHA20_POLY1305_SHA256
```

- **`SSLProtocol -all +TLSv1.2 +TLSv1.3`**: none, then these two. TLS 1.0 and 1.1 are deprecated, by RFC 8996, and Ubuntu's OpenSSL will not speak them at its default security level anyway.
- **`SSLCipherSuite`** alone is for TLS 1.2 and older; with **`TLSv1.3`** first, it sets TLS 1.3's suites, which are named differently and are all strong.
- **`ECDHE-ECDSA`**: these certificates have EC keys. A site with an RSA key needs the `ECDHE-RSA` suites as well; the generator in the resources writes both.
- **`SSLHonorCipherOrder off`**: the client's order wins, as every suite listed is good, and a phone without AES in hardware prefers ChaCha20.
- **`alert handshake failure`**, **`alert number 40`**: nothing in common; the client gets no connection at all.

## Less about the server

Ubuntu's `security.conf` sets how much Apache tells about itself:

```console runnable
$ grep -E '^(ServerTokens|ServerSignature|TraceEnable)' /etc/apache2/conf-available/security.conf
ServerTokens OS
ServerSignature On
TraceEnable Off

$ curl -sI https://shop.test/ | grep -i ^server; curl -s https://shop.test/nothing | grep address; curl -s -o /dev/null -w '%{http_code}\n' -X TRACE https://shop.test/
Server: Apache/2.4.66 (Ubuntu)
<address>Apache/2.4.66 (Ubuntu) Server at shop.test Port 443</address>
405
```

- **`ServerTokens`**: what the `Server` header says. **`OS`** is the version and the system; **`Prod`** says only `Apache`.
- **`ServerSignature`**: the line at the foot of Apache's own pages, such as a 404. **`Off`** leaves it out.
- **`TraceEnable Off`**: `TRACE`, which sends the request back as it came, cookies and all, is refused with **`405`**. With it on, a script that can make a browser send `TRACE` reads cookies it is not allowed to.

```console runnable
$ sudo sed -i 's/^ServerTokens OS/ServerTokens Prod/; s/^ServerSignature On/ServerSignature Off/' /etc/apache2/conf-available/security.conf; sudo systemctl reload apache2

$ curl -sI https://shop.test/ | grep -i ^server; curl -s https://shop.test/nothing | grep -c address
Server: Apache
0
```

A version hidden does not make it safe, but a scan for one that has a known flaw passes it by. Keeping it patched is what makes it safe.

## nginx

nginx turns TLS on per `listen`, with **`ssl`**, and takes the chain in **`ssl_certificate`**, the site's certificate first, and the key in **`ssl_certificate_key`**. Apache and nginx cannot both have port 443:

```console runnable
$ sudo systemctl stop apache2

$ sudo tee /etc/nginx/sites-available/blog-tls >/dev/null <<'EOF'
> server {
>     listen 443 ssl;
>     server_name blog.test;
>     ssl_certificate /etc/ssl/lab/blog.test.chain.crt;
>     ssl_certificate_key /etc/ssl/lab/blog.test.key;
>     ssl_protocols TLSv1.2 TLSv1.3;
>     add_header Strict-Transport-Security "max-age=31536000" always;
>     root /var/www/blog;
> }
>
> server {
>     listen 80;
>     server_name blog.test;
>     return 301 https://$host$request_uri;
> }
> EOF

$ sudo ln -s /etc/nginx/sites-available/blog-tls /etc/nginx/sites-enabled/; sudo nginx -t && sudo systemctl start nginx
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ curl -s https://blog.test/; curl -sI https://blog.test/ | grep -i -E '^(server|strict)'
<h1>Blog</h1>
Server: nginx/1.28.3 (Ubuntu)
Strict-Transport-Security: max-age=31536000
```

- **`ssl_protocols`**: as `SSLProtocol`; TLS 1.2 and 1.3 is also nginx's default. **`ssl_ciphers`** sets TLS 1.2's suites, `HIGH:!aNULL:!MD5` by default, and **`ssl_conf_command Ciphersuites`** TLS 1.3's.
- **`return 301 https://$host$request_uri`**: the port 80 site sends every request to the same path over HTTPS.
- **`Strict-Transport-Security`**, HSTS: the browser goes straight to HTTPS for this name for `max-age` seconds, a year here, and refuses a certificate error rather than letting its user click through. **`always`** adds it to error pages too.

nginx loads the certificate and key in **`nginx -t`**, so it finds a mismatch before anything restarts:

```console runnable
$ sudo sed -i 's|blog.test.key|shop.test.key|' /etc/nginx/sites-available/blog-tls; sudo nginx -t
2026/10/31 23:36:51 [emerg] 1768#1768: SSL_CTX_use_PrivateKey("/etc/ssl/lab/shop.test.key") failed (SSL: error:05800074:x509 certificate routines::key values mismatch)
nginx: configuration file /etc/nginx/nginx.conf test failed

$ sudo sed -i 's|shop.test.key|blog.test.key|' /etc/nginx/sites-available/blog-tls; sudo nginx -t -q; echo "test $?"
test 0
```

A chain file with the CA's certificate first gives the same error: nginx pairs the key with the first certificate in the file.

The redirect, and curl keeping HSTS in a file of its own, as a browser does:

```console runnable
$ curl -sI http://blog.test/x | grep -i -E '^(HTTP|location)'
HTTP/1.1 301 Moved Permanently
Location: https://blog.test/x

$ rm -f ~/lab/hsts.txt; curl -s -o /dev/null --hsts ~/lab/hsts.txt https://blog.test/; tail -1 ~/lab/hsts.txt
blog.test "20271031 23:36:51"

$ curl -sv --hsts ~/lab/hsts.txt http://blog.test/ 2>&1 | grep -E '^\* Switched|^> GET|Blog'
* Switched from HTTP to HTTPS due to HSTS => https://blog.test/
> GET / HTTP/1.1
<h1>Blog</h1>
```

- **`20271031`**: when the HSTS entry ends, a year on.
- **`Switched from HTTP to HTTPS`**: the second request asked for `http://`, and never used it. Without HSTS, that first plain request is where an attacker on the path could answer instead.
- A browser takes HSTS only over HTTPS, and `includeSubDomains` would cover every name under `blog.test`, so it waits until each has HTTPS. The **preload** list makes a name HTTPS only from the very first visit, and takes months to leave.

In Apache the same are **`Redirect permanent / https://shop.test/`** in the port 80 site, and **`Header always set Strict-Transport-Security "max-age=31536000"`**, with `mod_headers`, in the 443 one. Ubuntu's `nginx.conf` sets **`server_tokens build`**, the version and the build's name, with a comment advising against it; **`off`** leaves `nginx` alone:

```console runnable
$ sudo sed -i 's/server_tokens build;/server_tokens off;/' /etc/nginx/nginx.conf; sudo systemctl reload nginx

$ curl -sI https://blog.test/ | grep -i ^server
Server: nginx
```

## Cleaning up

```console runnable
$ sudo systemctl stop nginx; sudo rm /etc/nginx/sites-enabled/blog-tls /usr/local/share/ca-certificates/lab-root.crt; sudo update-ca-certificates 2>/dev/null | grep added; rm -f ~/lab/hsts.txt
0 added, 0 removed; done.
```

```mistakes
- **Trusting `apache2ctl configtest` after changing a certificate or key.** It checks syntax only; a key that does not fit fails at the next restart, `AH02565`. Restart, or compare the public keys, before you leave it.
- **Pointing `SSLCertificateFile` or `ssl_certificate` at the site's certificate alone.** Browsers that already hold the intermediate work, and other clients fail with `unable to get local issuer certificate`. Name the chain.
- **Putting the CA's certificate first in the chain file.** The server pairs the key with the first certificate, and refuses to start. The site's certificate goes first.
- **Leaving the private key readable by others.** Mode 600, or 640 with group `ssl-cert`, owned by root; Apache and nginx read it before they drop to `www-data`.
- **Listing TLS 1.0 or 1.1 for old clients.** They are deprecated, and Ubuntu's OpenSSL refuses them anyway. A client that needs them needs replacing.
- **Sending HSTS with `includeSubDomains` or `preload` before every name under the domain has HTTPS.** Browsers then refuse those names for as long as `max-age`, or for months after leaving the preload list.
- **Sending HSTS only over HTTP.** Browsers ignore it there; it has to come with an HTTPS answer.
- **Turning `TraceEnable` on.** It echoes requests, cookies included, to whatever made them. Keep it off; nginx has no `TRACE` at all.
```

```quiz
id: tls-sni-choice
question: "Three HTTPS sites share one address in Apache. How does Apache know which certificate to send?"
options:
  - text: "By the name in the ClientHello's SNI extension"
    correct: true
  - "By the `Host` header of the request"
  - "By the client's address"
  - "It sends all three certificates"
explain: "The certificate is sent before any HTTP, so the `Host` header is not yet there; SNI carries the name in the handshake."
```

```quiz
id: tls-no-sni
question: "A client connects to that address with no SNI. Which site answers?"
options:
  - text: "The first site defined for the address, its default server, as `apache2ctl -S` shows"
    correct: true
  - "None: Apache always refuses it"
  - "The site whose name sorts first"
  - "The `default-ssl` site, whether or not it is enabled"
explain: "`SSLStrictSNIVHostCheck on` makes Apache refuse such clients with 403 instead."
```

```quiz
id: tls-421
question: "`curl -H 'Host: blog.test' https://shop.test/` gets `421`. Why?"
options:
  - text: "The connection was made for `shop.test`, by SNI, and the request asks for another site"
    correct: true
  - "blog.test's certificate has expired"
  - "curl sent no SNI"
  - "Apache does not serve blog.test over HTTPS"
explain: "421 Misdirected Request tells the client to open a new connection for that name, whose certificate it can check."
```

```quiz
id: tls-configtest
question: "After changing `SSLCertificateKeyFile` to a key that does not fit, `apache2ctl configtest` says `Syntax OK`. What happens at `systemctl restart apache2`?"
options:
  - text: "Apache fails to start, and the error log says AH02565, certificate and private key do not match"
    correct: true
  - "Apache starts and serves the old key"
  - "Apache starts with TLS off for that site"
  - "Apache asks for the key's passphrase"
explain: "`configtest` does not load the certificates. nginx's `nginx -t` does, and fails with `key values mismatch`."
```

```quiz
id: tls-ciphersuite-13
question: "What does `SSLCipherSuite TLSv1.3 TLS_AES_256_GCM_SHA384` set, compared with `SSLCipherSuite ECDHE-ECDSA-AES256-GCM-SHA384`?"
options:
  - text: "TLS 1.3's suites; the other sets those for TLS 1.2 and older"
    correct: true
  - "Both set the same list, in different spellings"
  - "The first turns TLS 1.2 off"
  - "The first is for clients, the second for servers"
explain: "TLS 1.3's suites name only the cipher and hash, as the key exchange and signature are chosen apart; OpenSSL keeps the two lists separately."
```

```quiz
id: tls-hsts
question: "What does `Strict-Transport-Security: max-age=31536000` make a browser do?"
options:
  - text: "Use HTTPS for that name for a year, even when given an `http://` link, and refuse certificate errors without a way past"
    correct: true
  - "Reject any certificate that lasts more than a year"
  - "Redirect to HTTP if HTTPS fails"
  - "Cache the page for a year"
explain: "The browser rewrites the request before sending it, so no plain request reaches the network for an attacker to answer."
```

```quiz
id: tls-servertokens
question: "With `ServerTokens Prod`, what does Apache's `Server` header say?"
options:
  - text: "`Apache`"
    correct: true
  - "`Apache/2.4.66 (Ubuntu)`"
  - "Nothing: the header is left out"
  - "`Apache/2.4.66`"
explain: "`OS`, Ubuntu's default, adds the version and the system. `ServerSignature Off` takes the same out of Apache's own pages."
```

```quiz
id: tls-chain-order
question: "nginx refuses a configuration with `key values mismatch` though the key is the site's. The chain file was made with `cat ca.crt site.crt`. What is wrong?"
options:
  - text: "The site's certificate must come first; nginx pairs the key with the first certificate in the file"
    correct: true
  - "nginx cannot read a chain"
  - "The CA's certificate must be in a separate directive"
  - "The key must be in the same file"
explain: "`cat site.crt ca.crt > chain.crt` is the right order: the site's certificate, then each CA above it, without the root."
```

```task
id: tls-apache-blog
title: A second HTTPS site
goal: |
  In the lab machine, Apache serves `shop.test` over HTTPS, and the lab's root is trusted. Make it serve `blog.test` over HTTPS too, on the same address, from `/var/www/blog`, with blog.test's certificate and key from `/etc/ssl/lab`, sending its chain. `shop.test` must keep working.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab; cp /srv/ca/root/ca.crt /usr/local/share/ca-certificates/lab-root.crt; update-ca-certificates >/dev/null 2>&1; mkdir -p /var/www/shop /var/www/blog; echo "<h1>Shop</h1>" > /var/www/shop/index.html; echo "<h1>Blog</h1>" > /var/www/blog/index.html; printf "%s\n" "<VirtualHost *:443>" "    ServerName shop.test" "    DocumentRoot /var/www/shop" "    SSLEngine on" "    SSLCertificateFile /etc/ssl/lab/shop.test.chain.crt" "    SSLCertificateKeyFile /etc/ssl/lab/shop.test.key" "</VirtualHost>" > /etc/apache2/sites-available/shop-ssl.conf; a2enmod ssl >/dev/null 2>&1; a2ensite shop-ssl >/dev/null 2>&1; systemctl start apache2'
hints:
  - 'A second `<VirtualHost *:443>`, with `ServerName blog.test` and `DocumentRoot /var/www/blog`, in a file of its own in `/etc/apache2/sites-available`, or after shop''s.'
  - 'It needs `SSLEngine on`, `SSLCertificateFile /etc/ssl/lab/blog.test.chain.crt` and `SSLCertificateKeyFile /etc/ssl/lab/blog.test.key`.'
  - '`sudo a2ensite NAME` for a new file, then `sudo systemctl reload apache2`; `openssl s_client -connect blog.test:443 -servername blog.test -brief </dev/null` shows which certificate comes back.'
checks:
  - name: https://blog.test/ is the blog
    run: |
      lab run 'for i in $(seq 20); do r=$(curl -s https://blog.test/); [ "$r" = "<h1>Blog</h1>" ] && break; sleep 0.5; done; echo "$r"'
    expect: "<h1>Blog</h1>"
  - name: it sends blog.test's certificate and the issuing CA's
    run: |
      lab run 'openssl s_client -connect blog.test:443 -servername blog.test -showcerts </dev/null 2>/dev/null | grep -E "^ [0-9] s:" | sed "s/^ //"'
    expect: |
      0 s:CN=blog.test
      1 s:O=Lab, CN=Lab Issuing CA
  - name: https://shop.test/ is still the shop
    run: |
      lab run 'curl -s https://shop.test/'
    expect: "<h1>Shop</h1>"
solution: |
  lab run 'printf "%s\n" "<VirtualHost *:443>" "    ServerName blog.test" "    DocumentRoot /var/www/blog" "    SSLEngine on" "    SSLCertificateFile /etc/ssl/lab/blog.test.chain.crt" "    SSLCertificateKeyFile /etc/ssl/lab/blog.test.key" "</VirtualHost>" > /etc/apache2/sites-available/blog-ssl.conf; a2ensite blog-ssl; systemctl reload apache2'
```

```task
id: tls-apache-wont-start
title: Apache will not start
goal: |
  In the lab machine, someone changed `shop.test`'s HTTPS site in Apache, and now Apache will not start. Find out why from Apache's own logs, and fix the site so that Apache runs and `https://shop.test/` serves the shop with shop.test's certificate.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab; cp /srv/ca/root/ca.crt /usr/local/share/ca-certificates/lab-root.crt; update-ca-certificates >/dev/null 2>&1; mkdir -p /var/www/shop; echo "<h1>Shop</h1>" > /var/www/shop/index.html; printf "%s\n" "<VirtualHost *:443>" "    ServerName shop.test" "    DocumentRoot /var/www/shop" "    SSLEngine on" "    SSLCertificateFile /etc/ssl/lab/shop.test.chain.crt" "    SSLCertificateKeyFile /etc/ssl/lab/blog.test.key" "</VirtualHost>" > /etc/apache2/sites-available/shop-ssl.conf; a2enmod ssl >/dev/null 2>&1; a2ensite shop-ssl >/dev/null 2>&1; systemctl start apache2 >/dev/null 2>&1; :'
hints:
  - '`sudo apache2ctl configtest` says the syntax is fine; `sudo tail /var/log/apache2/error.log` says what failed at start.'
  - '`AH02565` names the certificate and the key that do not match.'
  - 'Point `SSLCertificateKeyFile` in `/etc/apache2/sites-available/shop-ssl.conf` at `/etc/ssl/lab/shop.test.key`, and `sudo systemctl start apache2`.'
checks:
  - name: Apache is running
    run: |
      lab run 'for i in $(seq 20); do systemctl is-active -q apache2 && break; sleep 0.5; done; systemctl is-active apache2'
    expect: active
  - name: https://shop.test/ is the shop, with shop.test's certificate
    run: |
      lab run 'curl -s https://shop.test/; openssl s_client -connect shop.test:443 -servername shop.test -brief </dev/null 2>&1 | grep -E "^(Peer cert|Verification)"'
    expect: |
      <h1>Shop</h1>
      Peer certificate: CN=shop.test
      Verification: OK
solution: |
  lab run 'sed -i "s|/etc/ssl/lab/blog.test.key|/etc/ssl/lab/shop.test.key|" /etc/apache2/sites-available/shop-ssl.conf; systemctl start apache2'
```

```task
id: tls-nginx-https-only
title: HTTPS only
goal: |
  In the lab machine, nginx serves `blog.test` over plain HTTP from `/var/www/blog`, in `/etc/nginx/sites-available/blog`, and the lab's root is trusted. Make it serve `https://blog.test/` with blog.test's chain and key from `/etc/ssl/lab`; answer every `http://blog.test/` request with a `301` to the same path over HTTPS; and send HSTS for one year, `max-age=31536000`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab; cp /srv/ca/root/ca.crt /usr/local/share/ca-certificates/lab-root.crt; update-ca-certificates >/dev/null 2>&1; mkdir -p /var/www/blog; echo "<h1>Blog</h1>" > /var/www/blog/index.html; printf "%s\n" "server {" "    listen 80;" "    server_name blog.test;" "    root /var/www/blog;" "}" > /etc/nginx/sites-available/blog; ln -sf /etc/nginx/sites-available/blog /etc/nginx/sites-enabled/blog; systemctl start nginx'
hints:
  - 'A `server` with `listen 443 ssl;`, `server_name blog.test;`, `ssl_certificate /etc/ssl/lab/blog.test.chain.crt;`, `ssl_certificate_key /etc/ssl/lab/blog.test.key;` and the `root`.'
  - 'In it, `add_header Strict-Transport-Security "max-age=31536000" always;`; the port 80 server keeps only `listen`, `server_name` and `return 301 https://$host$request_uri;`.'
  - '`sudo nginx -t && sudo systemctl reload nginx`, then `curl -sI http://blog.test/a` should show the `Location`.'
checks:
  - name: https://blog.test/ is the blog
    run: |
      lab run 'for i in $(seq 20); do r=$(curl -s https://blog.test/); [ "$r" = "<h1>Blog</h1>" ] && break; sleep 0.5; done; echo "$r"'
    expect: "<h1>Blog</h1>"
  - name: http://blog.test/a/b?c=1 is sent to https with 301
    run: |
      lab run 'curl -sI "http://blog.test/a/b?c=1" | grep -i -E "^(HTTP|location)" | tr -d "\r" | sed "s/^location/Location/I"'
    expect: |
      HTTP/1.1 301 Moved Permanently
      Location: https://blog.test/a/b?c=1
  - name: the HTTPS answer carries HSTS for a year
    run: |
      lab run 'curl -sI https://blog.test/ | grep -i "^strict-transport-security" | grep -o -i "max-age=[0-9]*"'
    expect: max-age=31536000
solution: |
  lab run 'printf "%s\n" "server {" "    listen 443 ssl;" "    server_name blog.test;" "    ssl_certificate /etc/ssl/lab/blog.test.chain.crt;" "    ssl_certificate_key /etc/ssl/lab/blog.test.key;" "    add_header Strict-Transport-Security \"max-age=31536000\" always;" "    root /var/www/blog;" "}" "server {" "    listen 80;" "    server_name blog.test;" "    return 301 https://\$host\$request_uri;" "}" > /etc/nginx/sites-available/blog; nginx -t && systemctl reload nginx'
```
