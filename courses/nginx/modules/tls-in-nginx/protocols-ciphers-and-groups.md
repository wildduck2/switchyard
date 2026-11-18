---
id: protocols-ciphers-and-groups
title: "Protocols, ciphers and key exchange"
summary: "Every handshake settles a protocol version, a cipher suite, a key exchange group and a signature algorithm. Set the versions with ssl_protocols (TLSv1 and TLSv1.1 off by default since 1.27.3) and see OpenSSL's security level stand behind it, pick TLS 1.2 ciphers with ssl_ciphers and decide whose order wins, reach TLS 1.3 suites through ssl_conf_command, and negotiate the post-quantum hybrid X25519MLKEM768 that the node's OpenSSL 3.5 offers by default."
minutes: 45
objectives:
  - "Name what a TLS handshake negotiates and who chooses each part"
  - "Set `ssl_protocols`, know the 1.27.3 default and why TLS 1.0 and 1.1 also need OpenSSL's security level 0"
  - "Read a cipher string with `openssl ciphers -v`, set `ssl_ciphers` for TLS 1.2 and make the server's order win with `ssl_prefer_server_ciphers`"
  - "Set TLS 1.3 suites and other OpenSSL options with `ssl_conf_command`, and know its all-or-nothing inheritance"
  - "List the node's ML-KEM algorithms and TLS groups, negotiate X25519MLKEM768, narrow the groups with `ssl_ecdh_curve`, and know when `ssl_dhparam` matters"
sources:
  - title: "nginx: ngx_http_ssl_module"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html
  - title: "nginx: Configuring HTTPS servers (compatibility notes)"
    url: https://nginx.org/en/docs/http/configuring_https_servers.html
  - title: "nginx: Server names (virtual server selection)"
    url: https://nginx.org/en/docs/http/server_names.html
  - title: "nginx: CHANGES"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: src/event/ngx_event_openssl.c (protocols, curves, server preference)"
    url: https://github.com/nginx/nginx/blob/master/src/event/ngx_event_openssl.c
  - title: "OpenSSL 3.5: SSL_CTX_set_security_level(3)"
    url: https://raw.githubusercontent.com/openssl/openssl/openssl-3.5/doc/man3/SSL_CTX_set_security_level.pod
  - title: "OpenSSL 3.5: SSL_CTX_set1_curves(3) (group lists, the DEFAULT list)"
    url: https://raw.githubusercontent.com/openssl/openssl/openssl-3.5/doc/man3/SSL_CTX_set1_curves.pod
  - title: "openssl-s_client(1), OpenSSL 3.5"
    url: https://docs.openssl.org/3.5/man1/openssl-s_client/
resources:
  - title: "OpenSSL 3.5: SSL_CONF_cmd(3)"
    url: https://docs.openssl.org/3.5/man3/SSL_CONF_cmd/
    kind: reference
    note: "Every name and value `ssl_conf_command` can pass: Ciphersuites, Groups, Options and the rest."
  - title: "RFC 8446: TLS 1.3"
    url: https://www.rfc-editor.org/rfc/rfc8446.html
    kind: spec
    note: "The handshake this lesson inspects: key shares, HelloRetryRequest and the cipher suite format."
---

## What a handshake settles

When a client connects, its first message, the ClientHello, lists what it can do, and the server picks from it:

- **A protocol version**: TLS 1.3 or 1.2 today.
- **A cipher suite**: how the records are encrypted and checked. In TLS 1.3 a suite names only that, an AEAD cipher and a hash, such as `TLS_AES_256_GCM_SHA384`. In TLS 1.2 it also names the key exchange and the certificate type, as in `ECDHE-ECDSA-AES256-GCM-SHA384`.
- **A key exchange group**: the algorithm both sides use to agree on a secret, such as X25519. In TLS 1.3 the client sends a key share for its likely favourites in the first message.
- **A signature algorithm**: how the server signs the handshake with its certificate's key ([the fourth lesson](sni-and-several-certificates)).

Each has an nginx directive, and some go through to OpenSSL directly. A server to watch them:

```console runnable
$ nlab cert www.example.test
/home/learner/lab/certs/www.example.test.crt and www.example.test.key for www.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```

```sh runnable
sudo tee /etc/nginx/conf.d/policy.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
    default_type text/plain;
    return 200 "v1 $ssl_protocol $ssl_cipher $ssl_curve\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q '^v1' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://www.example.test/
v1 TLSv1.3 TLS_AES_256_GCM_SHA384 X25519MLKEM768
```
<!-- capture: the group nginx reports in $ssl_curve for the hybrid (a name, or hex such as 0x11ec) -->

- **`$ssl_protocol`**, **`$ssl_cipher`**: the version and the suite.
- **`$ssl_curve`** (1.21.5) "returns the negotiated curve used for SSL handshake key exchange process", with OpenSSL 3.0 or later. Here it is not a classic curve at all but a post-quantum hybrid, which the last section explains.

## Versions: ssl_protocols

[`ssl_protocols`](https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_protocols) "Enables the specified protocols":

| Syntax | Default | Context |
| --- | --- | --- |
| `ssl_protocols [SSLv2] [SSLv3] [TLSv1] [TLSv1.1] [TLSv1.2] [TLSv1.3];` | `ssl_protocols TLSv1.2 TLSv1.3;` | `http`, `server` |

The default changed over the years, and the guide's compatibility notes list it:

| nginx | Default protocols |
| --- | --- |
| 1.27.3 and later | TLSv1.2, TLSv1.3 |
| 1.23.4 to 1.27.2 | TLSv1, TLSv1.1, TLSv1.2, TLSv1.3 |
| 1.9.1 to 1.23.3 | TLSv1, TLSv1.1, TLSv1.2 |
| 0.7.65, 0.8.19 to 1.9.0 | SSLv3, TLSv1, TLSv1.1, TLSv1.2 |
| earlier | SSLv2, SSLv3, TLSv1 |

CHANGES for 1.27.3: "now TLSv1 and TLSv1.1 protocols are disabled by default". So a configuration that never names `ssl_protocols` speaks TLS 1.2 and 1.3 on 1.31.8, and one copied from an old guide that names `TLSv1 TLSv1.1 TLSv1.2` has quietly turned TLS 1.3 off. The `TLSv1.3` parameter needs OpenSSL 1.1.1 and appeared in 1.13.0.

Ask for each version in turn:

```console runnable
$ for v in -tls1_2 -tls1_3; do timeout 10 openssl s_client -connect www.example.test:443 $v < /dev/null 2>/dev/null | grep -E '^(New|Reused),'; done
New, TLSv1.2, Cipher is ECDHE-ECDSA-AES256-GCM-SHA384
New, TLSv1.3, Cipher is TLS_AES_256_GCM_SHA384
```
<!-- capture: the TLS 1.2 suite chosen with OpenSSL 3.5's default client list -->

- **`-tls1_2`**, **`-tls1_3`**: offer only that version.
- **`New, TLSv1.2, Cipher is ...`**: s_client's summary line, `New` for a full handshake (`Reused` for a resumed one, [the next lesson](sessions-and-tickets)), the version and the suite. The TLS 1.2 suite carries `ECDSA` because the lab's certificates have ECDSA keys.

TLS 1.1:

```console runnable
$ timeout 10 openssl s_client -connect www.example.test:443 -tls1_1 < /dev/null 2>&1 | grep -o -m 1 -E 'no protocols available|alert protocol version'
no protocols available

$ timeout 10 openssl s_client -connect www.example.test:443 -tls1_1 -cipher 'DEFAULT:@SECLEVEL=0' < /dev/null 2>&1 | grep -o -m 1 -E 'no protocols available|alert protocol version'
alert protocol version
```
<!-- capture: both messages, from OpenSSL 3.5 on Ubuntu 26.04 -->

- **The first try never left the client.** OpenSSL's own security level forbids it: at level 1, "SSLv3, TLS 1.0, TLS 1.1 and DTLS 1.0 are all disabled", and the default level is 2 ([SSL_CTX_set_security_level](https://raw.githubusercontent.com/openssl/openssl/openssl-3.5/doc/man3/SSL_CTX_set_security_level.pod)). **`2>&1`** keeps s_client's error lines, and **`grep -o -m 1`** prints only the phrase, once.
- **`-cipher 'DEFAULT:@SECLEVEL=0'`** drops the client to level 0, so it sends a TLS 1.1 ClientHello. nginx refuses it with the `protocol_version` alert: `tlsv1 alert protocol version` on the client's side. nginx logs a failed handshake at the `info` level, below the stock `notice`, so its error log stays quiet.

So turning TLS 1.0 or 1.1 back on for a legacy client takes two changes with OpenSSL 3, the protocol in `ssl_protocols` and `@SECLEVEL=0` at the end of `ssl_ciphers`, and level 0 also lifts the key size and SHA-1 limits for every client of that server. That is a reason to give such a client a server and an address of its own, if anything.

### One policy per address

A server picks its settings only once it knows the name, and some choices are made before. The [virtual server selection](https://nginx.org/en/docs/http/server_names.html) section says of `ssl_protocols` that "the protocol list can be applied from a virtual server configuration only if supported by the underlying library (OpenSSL 1.1.1 or higher, BoringSSL, AWS-LC)", and otherwise "protocols should be specified only for a default server". 1.29.2 fixed a bug of exactly this kind: "now the "ssl_protocols" directive works in a virtual server different from the default server when using OpenSSL 1.1.1 or newer". nginx switches to the named server's settings while reading the ClientHello, but OpenSSL has already copied some of the default server's choices into the connection. The simple rule for protocols, ciphers and groups: one policy per address and port, written at `http` level or in the default server, and an address of its own for a server that must differ.

## TLS 1.2 cipher suites: ssl_ciphers

| Syntax | Default | Context |
| --- | --- | --- |
| `ssl_ciphers ciphers;` | `ssl_ciphers HIGH:!aNULL:!MD5;` | `http`, `server` |

The value is an OpenSSL cipher string, and the page says the full list "can be viewed using the `openssl ciphers` command". The default is the same since 1.0.5. Expand it:

```console runnable
$ openssl ciphers -v 'HIGH:!aNULL:!MD5' | head -n 6
TLS_AES_256_GCM_SHA384         TLSv1.3 Kx=any      Au=any   Enc=AESGCM(256)            Mac=AEAD
TLS_CHACHA20_POLY1305_SHA256   TLSv1.3 Kx=any      Au=any   Enc=CHACHA20/POLY1305(256) Mac=AEAD
TLS_AES_128_GCM_SHA256         TLSv1.3 Kx=any      Au=any   Enc=AESGCM(128)            Mac=AEAD
ECDHE-ECDSA-AES256-GCM-SHA384  TLSv1.2 Kx=ECDH     Au=ECDSA Enc=AESGCM(256)            Mac=AEAD
ECDHE-RSA-AES256-GCM-SHA384    TLSv1.2 Kx=ECDH     Au=RSA   Enc=AESGCM(256)            Mac=AEAD
DHE-RSA-AES256-GCM-SHA384      TLSv1.2 Kx=DH       Au=RSA   Enc=AESGCM(256)            Mac=AEAD

$ openssl ciphers -v 'HIGH:!aNULL:!MD5' | grep -c 'Kx=RSA '
8
```
<!-- capture: the first six lines and the count of RSA key exchange suites in OpenSSL 3.5 -->

- **`HIGH:!aNULL:!MD5`**: every suite OpenSSL rates high strength, minus those without authentication (`!aNULL`) and those using MD5. The single quotes keep the shell away from the `!`.
- **The columns**: the suite's name; the oldest protocol it works with; `Kx`, the key exchange; `Au`, the certificate type; `Enc`, the cipher; `Mac`, the integrity check, `AEAD` when the cipher does that itself.
- **The first three lines are TLS 1.3 suites.** `openssl ciphers` lists them too, but the cipher string does not choose them: `ssl_ciphers` sets TLS 1.2 and older only. TLS 1.3 suites come from a separate setting, two sections below.
- **`Kx=RSA`**: suites where the client encrypts the secret to the certificate's RSA key. They have no forward secrecy: whoever later gets the key can decrypt recorded traffic. `HIGH` still has them, and the lab's ECDSA certificates cannot use them, but an RSA certificate could.

A shorter, deliberate list for TLS 1.2 names only ECDHE key exchange with AEAD ciphers:

```console runnable
$ openssl ciphers -v 'ECDHE+AESGCM:ECDHE+CHACHA20' | grep TLSv1.2
ECDHE-ECDSA-AES256-GCM-SHA384  TLSv1.2 Kx=ECDH     Au=ECDSA Enc=AESGCM(256)            Mac=AEAD
ECDHE-RSA-AES256-GCM-SHA384    TLSv1.2 Kx=ECDH     Au=RSA   Enc=AESGCM(256)            Mac=AEAD
ECDHE-ECDSA-AES128-GCM-SHA256  TLSv1.2 Kx=ECDH     Au=ECDSA Enc=AESGCM(128)            Mac=AEAD
ECDHE-RSA-AES128-GCM-SHA256    TLSv1.2 Kx=ECDH     Au=RSA   Enc=AESGCM(128)            Mac=AEAD
ECDHE-ECDSA-CHACHA20-POLY1305  TLSv1.2 Kx=ECDH     Au=ECDSA Enc=CHACHA20/POLY1305(256) Mac=AEAD
ECDHE-RSA-CHACHA20-POLY1305    TLSv1.2 Kx=ECDH     Au=RSA   Enc=CHACHA20/POLY1305(256) Mac=AEAD
```
<!-- capture: the order OpenSSL 3.5 gives these six -->

- **`A+B`** means suites that have both A and B; **`:`** separates entries. Both certificate types stay in, so the list works for RSA and ECDSA certificates alike, and it needs no `!`, which matters when it goes into a heredoc typed at a bash prompt.

## Whose order wins: ssl_prefer_server_ciphers

| Syntax | Default | Context |
| --- | --- | --- |
| `ssl_prefer_server_ciphers on \| off;` | `ssl_prefer_server_ciphers off;` | `http`, `server` |

"Specifies that server ciphers should be preferred over client ciphers when the SSLv3 and TLS protocols are used." With `off`, the server takes the client's first suite that it also allows. nginx's source turns `on` into OpenSSL's `SSL_OP_CIPHER_SERVER_PREFERENCE`, which governs TLS 1.3 suites as well. Two suites, in opposite orders on each side:

```sh runnable
sudo tee /etc/nginx/conf.d/policy.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
    ssl_ciphers ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-ECDSA-AES128-GCM-SHA256;
    default_type text/plain;
    return 200 "v2 $ssl_protocol $ssl_cipher\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q '^v2' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; timeout 10 openssl s_client -connect www.example.test:443 -tls1_2 -cipher ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384 < /dev/null 2>/dev/null | grep '^New,'
New, TLSv1.2, Cipher is ECDHE-ECDSA-AES128-GCM-SHA256
```

- **`-cipher`** sets the client's TLS 1.2 list, AES-128 first. With the default `off`, nginx took the client's first.

```console runnable
$ sudo sed -i 's|^    ssl_ciphers .*|&\n    ssl_prefer_server_ciphers on;|; s|"v2 |"v3 |' /etc/nginx/conf.d/policy.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q '^v3' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; timeout 10 openssl s_client -connect www.example.test:443 -tls1_2 -cipher ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384 < /dev/null 2>/dev/null | grep '^New,'
New, TLSv1.2, Cipher is ECDHE-ECDSA-AES256-GCM-SHA384
```

- **`sed 's|^    ssl_ciphers .*|&\n    ssl_prefer_server_ciphers on;|'`**: `&` is the matched line, so the new directive goes right after it; the second expression changes the marker to `v3`.
- **Now the server's first wins**: AES-256.

Which is better? When every suite on the list is strong, letting the client choose is fine and lets a phone without AES instructions pick ChaCha20. Server preference matters when the list still holds weaker suites for old clients, so that a modern client never lands on them.

## TLS 1.3 suites and the rest of OpenSSL: ssl_conf_command

[`ssl_conf_command`](https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_conf_command) "Sets arbitrary OpenSSL configuration commands":

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `ssl_conf_command name value;` | none | `http`, `server` | 1.19.4 |

It needs OpenSSL 1.0.2 or later, and several may be given on one level. It is how nginx reaches settings it has no directive for, TLS 1.3 suites first:

```console runnable
$ sudo sed -i 's|^    ssl_prefer_server_ciphers on;|&\n    ssl_conf_command Ciphersuites TLS_CHACHA20_POLY1305_SHA256:TLS_AES_256_GCM_SHA384;|; s|"v3 |"v4 |' /etc/nginx/conf.d/policy.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q '^v4' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://www.example.test/; timeout 10 openssl s_client -connect www.example.test:443 -tls1_3 -ciphersuites TLS_AES_128_GCM_SHA256 < /dev/null 2>&1 | grep -o -m 1 'alert handshake failure'
v4 TLSv1.3 TLS_CHACHA20_POLY1305_SHA256
alert handshake failure
```
<!-- capture: the suite curl gets, and the alert for a client with only AES-128 -->

- **`Ciphersuites`** is OpenSSL's name for the TLS 1.3 list, in the server's order. curl offers AES-256 first, but with server preference on, nginx chose ChaCha20.
- **`-ciphersuites TLS_AES_128_GCM_SHA256`**: a client whose only TLS 1.3 suite the server no longer allows. No suite in common: the `handshake_failure` alert.

The rule for inheritance is the one array-like directives follow ([[the-configuration-language]]): the commands are "inherited from the previous configuration level if and only if there are no `ssl_conf_command` directives defined on the current level". One `ssl_conf_command` in a server drops every one set at `http` level for it, so a server that adds one must repeat the rest.

Other commands worth knowing, all values of OpenSSL's `SSL_CONF_cmd`:

- **`ssl_conf_command Options PrioritizeChaCha;`**: with server preference, choose ChaCha20 when the client lists it first, for devices without AES hardware, and AES otherwise. The page's own example pairs it with a ChaCha20-only `Ciphersuites`.
- **`ssl_conf_command Options KTLS;`**: kernel TLS. With OpenSSL 3.0 and nginx 1.21.4 or later, the kernel encrypts, so `sendfile` works over HTTPS again ([[serving-static-content]]); whether it helps is [[performance-tuning]]'s question. 1.31.8 fixed a kTLS bug with OpenSSL 3.2 or later.
- **`ssl_conf_command Options AntiReplay;`**: replay protection for 0-RTT, met in [[http2-and-http3]].
- **`ssl_conf_command Groups ...`** and **`SignatureAlgorithms ...`**: groups have their own directive, next; signature algorithms do not.

The page warns that "configuring OpenSSL directly might result in unexpected behavior": nginx does not know what the commands change. nginx also reads OpenSSL's own configuration file at start, under the application name `nginx` since 1.25.2, so a system-wide `openssl.cnf` can set defaults for every program, nginx among them.

## Key exchange groups: ssl_ecdh_curve

[`ssl_ecdh_curve`](https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_ecdh_curve) "Specifies a curve for ECDHE ciphers":

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `ssl_ecdh_curve curve;` | `ssl_ecdh_curve auto;` | `http`, `server` | 1.1.0, 1.0.6 |

Since 1.11.0 it takes a list, such as `prime256v1:secp384r1`, and `auto` "instructs nginx to use a list built into the OpenSSL library". nginx's source leaves OpenSSL's list alone for `auto` and passes anything else to `SSL_CTX_set1_curves_list`, which is OpenSSL's group list: the name still says curve, but it covers every key exchange group, finite-field and post-quantum ones too.

OpenSSL 3.5's built-in list, from its source and its [manual](https://raw.githubusercontent.com/openssl/openssl/openssl-3.5/doc/man3/SSL_CTX_set1_curves.pod):

```text
?*X25519MLKEM768 / ?*X25519:?secp256r1 / ?X448:?secp384r1:?secp521r1 / ?ffdhe2048:?ffdhe3072
```

- **`?`**: skip the group if this build does not have it, instead of failing.
- **`*`**: a client sends a key share for it in the ClientHello. Here two: X25519MLKEM768 and X25519.
- **`/`** splits the list into tuples of equal preference, best first.

The manual says plainly that "The DEFAULT list selects X25519MLKEM768 as one of the predicted keyshares", and warns that its key share makes the ClientHello larger.

### What the node has

```console runnable
$ openssl version
OpenSSL 3.5.5 27 Jan 2026 (Library: OpenSSL 3.5.5 27 Jan 2026)

$ openssl list -kem-algorithms | grep -i mlkem
  { 2.16.840.1.101.3.4.4.1, id-alg-ml-kem-512, ML-KEM-512, MLKEM512 } @ default
  { 2.16.840.1.101.3.4.4.2, id-alg-ml-kem-768, ML-KEM-768, MLKEM768 } @ default
  { 2.16.840.1.101.3.4.4.3, id-alg-ml-kem-1024, ML-KEM-1024, MLKEM1024 } @ default
  X25519MLKEM768 @ default
  X448MLKEM1024 @ default
  SecP256r1MLKEM768 @ default
  SecP384r1MLKEM1024 @ default

$ openssl list -tls-groups | tr ':' '\n' | grep -i mlkem
MLKEM512
MLKEM768
MLKEM1024
SecP256r1MLKEM768
X25519MLKEM768
SecP384r1MLKEM1024
```
<!-- capture: the version line, which ML-KEM algorithms and hybrids OpenSSL 3.5 lists, their spelling and order, and whether -tls-groups prints one colon-separated line -->

- **`openssl version`**: the library on the node, 3.5, the release that added ML-KEM.
- **`openssl list -kem-algorithms`** lists the key encapsulation mechanisms the loaded providers offer, `@ default` naming the provider. ML-KEM (FIPS 203) at three sizes, and hybrids that join a classic exchange with ML-KEM.
- **`openssl list -tls-groups`** lists the groups usable in TLS 1.3 by their TLS names; **`tr ':' '\n'`** puts one per line.

**X25519MLKEM768** is the hybrid browsers and servers deploy. The client's key share carries an X25519 public key and an ML-KEM-768 encapsulation key, about 1.2 KB together; the shared secret mixes both results. An attacker must break both, so it is no weaker than X25519 today, and traffic recorded now stays safe if a quantum computer later breaks X25519: the "harvest now, decrypt later" threat.

Both ends here use OpenSSL 3.5's defaults, so they agreed on it:

```console runnable
$ curl -sS -m 10 -v -o /dev/null https://www.example.test/ 2>&1 | grep 'SSL connection using'
* SSL connection using TLSv1.3 / TLS_CHACHA20_POLY1305_SHA256 / X25519MLKEM768 / id-ecPublicKey

$ timeout 10 openssl s_client -connect www.example.test:443 < /dev/null 2>/dev/null | grep '^Negotiated TLS1.3 group'
Negotiated TLS1.3 group: X25519MLKEM768

$ timeout 10 openssl s_client -connect www.example.test:443 -groups X25519 < /dev/null 2>/dev/null | grep '^Negotiated TLS1.3 group'
Negotiated TLS1.3 group: X25519
```
<!-- capture: curl 8.18's handshake line and s_client's group line, spelling and case -->

- **curl's line**: the version, the suite, the group and the certificate's key type, `id-ecPublicKey` for ECDSA.
- **`-groups X25519`**: a client that offers only X25519 still connects, since it is on nginx's list.

### Narrowing the list

```sh runnable
sudo tee /etc/nginx/conf.d/policy.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
    ssl_ecdh_curve X25519:prime256v1;
    default_type text/plain;
    return 200 "v5 $ssl_curve of $ssl_curves\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q '^v5' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://www.example.test/; timeout 10 openssl s_client -connect www.example.test:443 -groups X25519MLKEM768 < /dev/null 2>&1 | grep -o -m 1 'alert handshake failure'
v5 X25519 of X25519MLKEM768:X25519:prime256v1:X448:secp384r1:secp521r1:ffdhe2048:ffdhe3072
alert handshake failure
```
<!-- capture: how $ssl_curves names the hybrid and the order curl's list arrives in -->

- **`ssl_ecdh_curve X25519:prime256v1;`**: only classic groups now; curl's first key share no longer fits, its second, X25519, does, and that is the group used. Had the client sent no usable key share but listed a group nginx accepts, nginx would answer with a HelloRetryRequest, asking for a key share in that group: one round trip more.
- **`$ssl_curves`** (1.11.7) "returns the list of curves supported by the client", "available only for new sessions". 1.27.5 fixed both variables for groups that providers add, such as the hybrids.
- **`-groups X25519MLKEM768`**: a client that will only do the hybrid finds no group in common: `handshake_failure`.

A list for today keeps the hybrid first and the classic groups behind it, for clients without ML-KEM:

```nginx
ssl_ecdh_curve X25519MLKEM768:X25519:prime256v1:secp384r1;
```

Writing the list out by hand also freezes it: with `auto`, a later OpenSSL brings its new defaults with it; with a list, you change it yourself. Names are matched without regard to case since OpenSSL 3.5, and the `?`, `*` and `/` syntax works here too, since nginx hands the string to OpenSSL as it is.

## Finite-field DH: ssl_dhparam

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `ssl_dhparam file;` | none | `http`, `server` | 0.7.2 |

"Specifies a file with DH parameters for DHE ciphers." The page adds that by default no parameters are set, so DHE ciphers are not used at all (before 1.11.0 nginx had built-in ones). That is why the `DHE-RSA-...` suites in `HIGH` cost nothing: without a file, nginx never picks them. They matter only for TLS 1.2 clients that have no ECDHE, which today is rare; such a file is made with `openssl dhparam`, 2048 bits at least. TLS 1.3 does not read this file: its finite-field groups, `ffdhe2048` and `ffdhe3072`, are fixed groups from RFC 7919 and sit at the end of OpenSSL's group list above.

```mistakes
- **Copying `ssl_protocols TLSv1 TLSv1.1 TLSv1.2;` from an old guide.** It turns TLS 1.3 off. The default, `TLSv1.2 TLSv1.3`, is right on 1.31.8.
- **Expecting `ssl_ciphers` to change TLS 1.3 suites.** It sets TLS 1.2 and older; TLS 1.3 needs `ssl_conf_command Ciphersuites`.
- **One `ssl_conf_command` in a server, others at `http`.** The server's one replaces all of them.
- **Re-enabling TLS 1.1 with `ssl_protocols` alone.** OpenSSL 3 still refuses it below security level 0.
- **Different protocols, ciphers or groups per server on one address.** Some are decided before nginx knows the name; give such a server its own address.
- **Freezing `ssl_ecdh_curve` without the hybrid.** A hand-written classic list turns post-quantum key exchange off for every client.
```

## Practice

```quiz
id: pc-default
question: "A server on nginx 1.31.8 has no `ssl_protocols` anywhere. Which versions does it accept?"
options:
  - "TLSv1, TLSv1.1, TLSv1.2 and TLSv1.3"
  - text: "TLSv1.2 and TLSv1.3"
    correct: true
  - "TLSv1.3 only"
  - "Whatever OpenSSL allows"
explain: "TLSv1 and TLSv1.1 have been off by default since 1.27.3."
```

```quiz
id: pc-seclevel
question: "A legacy client needs TLS 1.1. The server has `ssl_protocols TLSv1.1 TLSv1.2 TLSv1.3;` and the default `ssl_ciphers`, with OpenSSL 3.5. What happens?"
options:
  - "The client connects with TLS 1.1"
  - text: "The handshake still fails: OpenSSL allows TLS 1.1 only at security level 0, which `@SECLEVEL=0` in `ssl_ciphers` would set"
    correct: true
  - "nginx refuses the configuration"
  - "The client is downgraded to SSLv3"
explain: "At level 1 and above, SSLv3, TLS 1.0 and TLS 1.1 are disabled; the default level is 2."
```

```quiz
id: pc-tls13-suites
question: "A server sets `ssl_ciphers ECDHE-ECDSA-AES128-GCM-SHA256;`. Which suite does a default TLS 1.3 client get?"
options:
  - "ECDHE-ECDSA-AES128-GCM-SHA256"
  - "TLS_AES_128_GCM_SHA256, the closest match"
  - text: "One of OpenSSL's default TLS 1.3 suites: ssl_ciphers does not touch them"
    correct: true
  - "None: the handshake fails"
explain: "TLS 1.3 suites are set with `ssl_conf_command Ciphersuites ...`."
```

```quiz
id: pc-prefer
question: "The server allows `A:B`, the client offers `B:A`, both TLS 1.2 suites. Which is chosen with `ssl_prefer_server_ciphers on`, and which with the default?"
options:
  - text: "A with on, B with the default"
    correct: true
  - "B in both cases"
  - "A in both cases"
  - "B with on, A with the default"
explain: "The default is `off`: the client's first suite that the server allows."
```

```quiz
id: pc-conf-inherit
question: "`http` has `ssl_conf_command Options PrioritizeChaCha;` and `ssl_conf_command Ciphersuites ...;`. A server adds only `ssl_conf_command Options KTLS;`. What applies in that server?"
options:
  - "All three commands"
  - text: "Only `Options KTLS`"
    correct: true
  - "The two from `http`"
  - "nginx refuses the configuration"
explain: "The commands are inherited only if the current level defines none."
```

```quiz
id: pc-hybrid
question: "What does X25519MLKEM768 protect against that X25519 alone does not?"
options:
  - "A stolen certificate key"
  - text: "Traffic recorded today being decrypted later by a quantum computer"
    correct: true
  - "Replay of 0-RTT data"
  - "A downgrade to TLS 1.2"
explain: "The secret mixes X25519 and ML-KEM-768; an attacker has to break both."
```

```quiz
id: pc-ecdh-list
question: "On OpenSSL 3.5, a server sets `ssl_ecdh_curve X25519:prime256v1;`. A client offers only X25519MLKEM768. What happens?"
options:
  - "nginx accepts the hybrid anyway"
  - "nginx sends a HelloRetryRequest for X25519MLKEM768"
  - text: "No group in common: the handshake fails with handshake_failure"
    correct: true
  - "The connection falls back to TLS 1.2"
explain: "A HelloRetryRequest is only possible for a group both sides list."
```

```quiz
id: pc-dhparam
question: "No `ssl_dhparam` is set. What happens to `DHE-RSA-...` suites?"
options:
  - "nginx uses built-in 1024-bit parameters"
  - text: "They are not used"
    correct: true
  - "nginx generates parameters at start"
  - "nginx refuses to start"
explain: "Built-in parameters were the default only before 1.11.0."
```

```task
id: pc-strict-task
title: A TLS 1.3-only server with the hybrid first
goal: |
  The setup made a certificate for `api.example.test` in `/home/learner/lab/certs`. In `/etc/nginx/conf.d/api-strict.conf`, serve `api.example.test` on port 8097 with TLS, answering `api strict`, such that:

  - only TLS 1.3 is accepted;
  - the TLS 1.3 suites are `TLS_CHACHA20_POLY1305_SHA256` and `TLS_AES_256_GCM_SHA384`, and the server's order wins, so a client that lists AES-256 first still gets ChaCha20;
  - the key exchange groups are X25519MLKEM768 and X25519, the hybrid preferred.

  Reload.
hints:
  - "`ssl_protocols TLSv1.3;`"
  - "`ssl_conf_command Ciphersuites ...;` with `ssl_prefer_server_ciphers on;`"
  - "`ssl_ecdh_curve X25519MLKEM768:X25519;`"
setup: |
  nlab cert api.example.test > /dev/null
checks:
  - name: The server answers on 8097
    run: curl -sS -m 10 https://api.example.test:8097/ 2>&1
    expect: "api strict"
    within: 30
  - name: A default TLS 1.3 client gets ChaCha20
    run: timeout 10 openssl s_client -connect api.example.test:8097 -tls1_3 < /dev/null 2>/dev/null | grep -E '^New,'
    expect: "New, TLSv1.3, Cipher is TLS_CHACHA20_POLY1305_SHA256"
  - name: TLS 1.2 is refused
    run: timeout 10 openssl s_client -connect api.example.test:8097 -tls1_2 < /dev/null 2>&1 | grep -o -m 1 'alert protocol version'
    expect: "alert protocol version"
  - name: A client with only AES-128-GCM is refused
    run: timeout 10 openssl s_client -connect api.example.test:8097 -tls1_3 -ciphersuites TLS_AES_128_GCM_SHA256 < /dev/null 2>&1 | grep -o -m 1 'alert handshake failure'
    expect: "alert handshake failure"
  - name: A default client gets X25519MLKEM768
    run: timeout 10 openssl s_client -connect api.example.test:8097 < /dev/null 2>/dev/null | grep -o -i -m 1 'x25519mlkem768' | tr 'A-Z' 'a-z'
    expect: "x25519mlkem768"
  - name: A client with only P-256 is refused
    run: timeout 10 openssl s_client -connect api.example.test:8097 -groups prime256v1 < /dev/null 2>&1 | grep -o -m 1 'alert handshake failure'
    expect: "alert handshake failure"
solution: |
  sudo tee /etc/nginx/conf.d/api-strict.conf > /dev/null <<'EOF'
  server {
      listen 8097 ssl;
      server_name api.example.test;
      ssl_certificate     /home/learner/lab/certs/api.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/api.example.test.key;
      ssl_protocols TLSv1.3;
      ssl_conf_command Ciphersuites TLS_CHACHA20_POLY1305_SHA256:TLS_AES_256_GCM_SHA384;
      ssl_prefer_server_ciphers on;
      ssl_ecdh_curve X25519MLKEM768:X25519;
      default_type text/plain;
      return 200 "api strict\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
