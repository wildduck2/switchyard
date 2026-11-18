---
id: testing-tls
title: "Testing TLS with openssl and testssl.sh"
summary: "Put the module together into a baseline TLS configuration, then prove it from the outside: openssl s_client for the chain, the name, the expiry, each protocol version and resumption; testssl.sh 3.2 for the full picture, read with jq from its JSON. Then see what NGINX Plus's ssl_key_log adds and how to get the same keys from the client, and compare how Apache httpd, HAProxy, Caddy, Traefik, Envoy and the CDNs configure TLS."
minutes: 45
objectives:
  - "Write a baseline TLS configuration from the module's parts and say why each line is there"
  - "Check a live server's chain, name and expiry with `openssl s_client -verify_return_error -verify_hostname` and `openssl x509 -checkend`"
  - "Sweep protocol versions and count resumptions with `openssl s_client`"
  - "Run testssl.sh against the lab with the lab CA, and read its JSON findings with jq"
  - "Know that `ssl_key_log` is NGINX Plus only, and log TLS keys from the client with SSLKEYLOGFILE instead"
  - "Compare TLS configuration in Apache httpd, HAProxy, Caddy, Traefik, Envoy and a CDN"
sources:
  - title: "nginx: ngx_http_ssl_module (ssl_key_log)"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html
  - title: "nginx: Configuring HTTPS servers"
    url: https://nginx.org/en/docs/http/configuring_https_servers.html
  - title: "openssl-s_client(1), OpenSSL 3.5"
    url: https://docs.openssl.org/3.5/man1/openssl-s_client/
  - title: "OpenSSL 3.5: apps/lib/s_cb.c (the -brief, -msg and verification lines)"
    url: https://github.com/openssl/openssl/blob/openssl-3.5/apps/lib/s_cb.c
  - title: "openssl-x509(1), OpenSSL 3.5 (-checkend)"
    url: https://raw.githubusercontent.com/openssl/openssl/openssl-3.5/doc/man1/openssl-x509.pod.in
  - title: "testssl.sh(1), the 3.2 manual"
    url: https://raw.githubusercontent.com/testssl/testssl.sh/3.2/doc/testssl.1.md
  - title: "testssl.sh 3.2 CHANGELOG"
    url: https://raw.githubusercontent.com/testssl/testssl.sh/3.2/CHANGELOG.md
  - title: "Ubuntu resolute: testssl.sh 3.2.2"
    url: https://packages.ubuntu.com/resolute/testssl.sh
  - title: "Apache httpd: mod_ssl"
    url: https://httpd.apache.org/docs/2.4/mod/mod_ssl.html
  - title: "HAProxy 3.2: Configuration Manual"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "HAProxy: Global TLS settings (HAProxy Technologies' tutorial)"
    url: https://www.haproxy.com/documentation/haproxy-configuration-tutorials/security/ssl-tls/global-tls-settings/
  - title: "Caddy: the tls directive"
    url: https://caddyserver.com/docs/caddyfile/directives/tls
  - title: "Caddy: Automatic HTTPS"
    url: https://caddyserver.com/docs/automatic-https
  - title: "Traefik: TLS certificates"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/tls/tls-certificates/
  - title: "Traefik: TLS options"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/tls/tls-options/
  - title: "Envoy: tls.proto (DownstreamTlsContext)"
    url: https://github.com/envoyproxy/envoy/blob/main/api/envoy/extensions/transport_sockets/tls/v3/tls.proto
  - title: "Envoy: common.proto (TlsParameters)"
    url: https://github.com/envoyproxy/envoy/blob/main/api/envoy/extensions/transport_sockets/tls/v3/common.proto
  - title: "Cloudflare: Keyless SSL"
    url: https://developers.cloudflare.com/ssl/keyless-ssl/
  - title: "Cloudflare: Minimum TLS Version"
    url: https://developers.cloudflare.com/ssl/edge-certificates/additional-options/minimum-tls/
resources:
  - title: "RFC 9850: The SSLKEYLOGFILE Format for TLS"
    url: https://datatracker.ietf.org/doc/html/rfc9850
    kind: spec
    note: "The key log format ssl_key_log, curl and Wireshark share."
---

## A baseline

The first five lessons, in one file. This is a reasonable starting point for a public site on nginx 1.31.8 with OpenSSL 3.5, not a rule:

```console runnable
$ nlab cert www.example.test
/home/learner/lab/certs/www.example.test.crt and www.example.test.key for www.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```

```sh runnable
sudo tee /etc/nginx/conf.d/audit.conf > /dev/null <<'EOF'
ssl_ciphers ECDHE+AESGCM:ECDHE+CHACHA20;
ssl_session_cache shared:SSL:10m;
ssl_session_timeout 1h;

server {
    listen 443 ssl default_server;
    ssl_reject_handshake on;
    return 421;
}
server {
    listen 443 ssl;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
    default_type text/plain;
    return 200 "www audited\n";
}
EOF
```

- **No `ssl_protocols`**: the 1.27.3 default, TLS 1.2 and 1.3, is the one you want. Writing it out is fine too; writing an old list is the mistake ([the second lesson](protocols-ciphers-and-groups)).
- **`ssl_ciphers ECDHE+AESGCM:ECDHE+CHACHA20;`** at `http` level: TLS 1.2 only with forward secrecy and AEAD ciphers, for RSA and ECDSA certificates alike. TLS 1.3 suites stay OpenSSL's, which are all strong.
- **No `ssl_ecdh_curve`**: `auto` keeps OpenSSL 3.5's list, X25519MLKEM768 first, and the list moves with the library.
- **`ssl_session_cache shared:SSL:10m;`** and **`ssl_session_timeout 1h;`** at `http` level, so every server, the default one included, shares them; ticket keys then live in the cache and rotate there, across reloads ([the third lesson](sessions-and-tickets)).
- **A rejecting default server** ([the fourth lesson](sni-and-several-certificates)): no certificate for scanners, 421 for unknown `Host` headers.
- **The certificate file** holds the leaf and its intermediates, leaf first ([the first lesson](certificates-and-keys)); the lab's certificates come straight from the lab CA, so there is no intermediate here.

Two things belong with it that other modules teach: `Strict-Transport-Security` ([[headers-and-cors]]) and certificates that renew themselves ([[certificates-and-acme]]).

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q 'audited' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://www.example.test/
www audited
```

## openssl s_client, in five checks

**One line per fact**, with `-brief`:

```console runnable
$ timeout 10 openssl s_client -connect www.example.test:443 -brief < /dev/null 2>&1
CONNECTION ESTABLISHED
Protocol version: TLSv1.3
Ciphersuite: TLS_AES_256_GCM_SHA384
Peer certificate: CN=www.example.test
Hash used: SHA256
Signature type: ECDSA
Verification: OK
Negotiated TLS1.3 group: X25519MLKEM768
DONE
```
<!-- capture: the exact lines and their order in OpenSSL 3.5's -brief output -->

- **`-brief`** replaces the long output with a summary, written to stderr, hence `2>&1`: the version, the suite, the certificate's subject, how the handshake was signed, whether the chain verified against the system's trust store (which holds the lab CA), and the key exchange group.

**The chain and the name, strictly.** By default s_client reports a verification failure and carries on. For a check, make it stop, and also compare the name:

```console runnable
$ timeout 10 openssl s_client -connect www.example.test:443 -verify_return_error -verify_hostname www.example.test < /dev/null 2>&1 | grep -E '^(Verification|Verified peername)'
Verification: OK
Verified peername: www.example.test

$ timeout 10 openssl s_client -connect www.example.test:443 -verify_return_error -verify_hostname api.example.test < /dev/null 2>&1 | grep -o -m 1 'verify error:num=[0-9]*:[a-z ]*'
verify error:num=62:hostname mismatch
```
<!-- capture: the verify error line for a name mismatch in OpenSSL 3.5 -->

- **`-verify_return_error`** aborts the handshake on any verification error, so a broken chain fails the command instead of printing a warning in the middle of the output.
- **`-verify_hostname NAME`** checks the certificate against NAME, as a browser would. The second command connects to `www` but checks for `api`: error 62, a name mismatch.

**The expiry.** `-checkend SECONDS` exits with status 1 if the certificate expires within that many seconds, and says so:

```console runnable
$ timeout 10 openssl s_client -connect www.example.test:443 < /dev/null 2>/dev/null | openssl x509 -noout -enddate -checkend 2592000
notAfter=Nov 16 10:00:00 2027 GMT
Certificate will not expire
```
<!-- capture: the date is a year after the certificate was made -->

- **`-enddate`** prints `notAfter`; **`-checkend 2592000`**, thirty days in seconds, is the warning window a monitoring check would use. Asking the live server rather than the file catches the classic outage: a renewed file on disk and an nginx that was never reloaded.

**Every protocol version.** Each `s_client` exits with status 0 when its handshake succeeds:

```console runnable
$ for v in tls1 tls1_1 tls1_2 tls1_3; do printf '%-7s ' $v; timeout 10 openssl s_client -connect www.example.test:443 -$v -cipher 'DEFAULT:@SECLEVEL=0' < /dev/null > /dev/null 2>&1 && echo accepted || echo refused; done
tls1    refused
tls1_1  refused
tls1_2  accepted
tls1_3  accepted
```

- **`-cipher 'DEFAULT:@SECLEVEL=0'`** lowers the client's own security level, so a refusal comes from the server and not from the client's OpenSSL ([the second lesson](protocols-ciphers-and-groups)). It changes nothing for TLS 1.3.
- **`&& echo accepted || echo refused`** turns the exit status into a word.

**Resumption.** `-reconnect` connects, then reconnects five times offering the same session:

```console runnable
$ timeout 20 openssl s_client -connect www.example.test:443 -tls1_2 -reconnect < /dev/null 2>/dev/null | grep -c '^Reused,'
5
```
<!-- capture: that all five reconnections are reused -->

Five of five: the shared cache and tickets work for TLS 1.2. The third lesson's `-sess_out` and `-sess_in` do the same for TLS 1.3.

## testssl.sh

testssl.sh is a shell script that tests a TLS server from the outside: protocols, every cipher per protocol, key exchange groups, the certificate and its chain, resumption, known vulnerabilities and HTTP security headers, each with a rating. Ubuntu 26.04 ships version 3.2.2; the lab has it as `testssl.sh`. Against the lab it needs a few options:

- **`--ip 127.0.0.1`** and **`--nodns none`**: test that address and look nothing up in DNS. The lab has no outside network, and testssl.sh would otherwise query records such as CAA.
- **`--add-ca FILE`**: testssl.sh judges the chain against its own copies of the Mozilla, Microsoft, Apple, Java and Linux stores, not the system's, so the lab CA must be added, as a PEM file (or a directory of `.pem` files).
- **`--quiet`** drops the banner, **`--color 0`** the colours, and **`--warnings batch`** means it never stops to ask for a key press.

The protocols first, with `-p`:

```console runnable
$ cp /etc/nlab/ca/ca.crt ~/lab/nlab-ca.pem; testssl.sh --quiet --color 0 --warnings batch --nodns none --ip 127.0.0.1 -p www.example.test 2>&1 | grep -E '^ *(SSLv2|SSLv3|TLS 1|TLS 1\.[123]|ALPN/HTTP2) '
 SSLv2      not offered (OK)
 SSLv3      not offered (OK)
 TLS 1      not offered
 TLS 1.1    not offered
 TLS 1.2    offered (OK)
 TLS 1.3    offered (OK): final
 ALPN/HTTP2 http/1.1 (offered)
```
<!-- capture: testssl.sh 3.2.2's protocol lines, their spacing and wording -->

- **`-p`** checks SSLv2 through TLS 1.3 and ALPN, mostly with its own hand-made handshakes over sockets, so it can test versions the node's OpenSSL refuses to speak.
- **`final`**: TLS 1.3 as RFC 8446 defines it, not one of its drafts.
- **`ALPN/HTTP2`**: only `http/1.1`, since this server has no `http2 on;` ([[http2-and-http3]]).

The server defaults, with `-S`, and the trust question:

```console runnable
$ testssl.sh --quiet --color 0 --warnings batch --nodns none --ip 127.0.0.1 --add-ca ~/lab/nlab-ca.pem -S www.example.test 2>&1 | grep -E 'Chain of trust|Session Resumption|Server key size|Certificate Validity'
 Session Resumption           Tickets: yes, ID: yes
 Server key size              EC 256 bits (curve P-256)
 Chain of trust               Ok
 Certificate Validity (UTC)   365 >= 60 days (2026-11-16 10:00 --> 2027-11-16 10:00)
```
<!-- capture: the wording, order and spacing of these -S lines in testssl.sh 3.2.2 -->

- **`Session Resumption`**: both tickets and session IDs resume, thanks to the shared cache.
- **`Chain of trust Ok`** only because of `--add-ca`; without it testssl.sh reports the chain as not trusted, which for a lab CA is correct.

Other options worth knowing: `-E` lists every suite per protocol, `-f` the forward-secret key exchanges and the groups, `-P` the server's order, `-U` the vulnerability checks, and no option at all runs everything, which takes minutes. testssl.sh's 3.2 changelog adds checks for ML-KEM key exchanges and for RFC 8879 certificate compression; whether 3.2.2 already has them is something its output on the node shows.

**Machine-readable output.** `--jsonfile FILE` writes every finding as a JSON object with an `id`, a `severity` and a `finding`. testssl.sh refuses to overwrite an existing file unless given `--overwrite`:

```console runnable
$ testssl.sh --quiet --color 0 --warnings batch --nodns none --ip 127.0.0.1 -p --overwrite --jsonfile ~/lab/tls.json www.example.test > /dev/null 2>&1; jq -r '.[] | select(.id | test("^(SSLv2|SSLv3|TLS1|TLS1_1|TLS1_2|TLS1_3)$")) | "\(.id) \(.severity) \(.finding)"' ~/lab/tls.json
SSLv2 OK not offered
SSLv3 OK not offered
TLS1 INFO not offered
TLS1_1 INFO not offered
TLS1_2 OK offered
TLS1_3 OK offered with final
```
<!-- capture: the ids, severities and finding texts testssl.sh 3.2.2 writes for -p -->

- **`jq -r '.[] | select(...) | ...'`**: for each object in the array, keep those whose `id` is a protocol, and print three fields; `\(...)` puts a field into the string.

That is the form a CI job or a scheduled check wants: run testssl.sh against each site, and fail when `TLS1` says `offered` or the chain stops being `Ok`.

## Keys for Wireshark: ssl_key_log

To decrypt a capture of TLS traffic in Wireshark, you need the session keys. [`ssl_key_log`](https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_key_log) "Enables logging of client connection SSL keys and specifies the path to the key log file", in the SSLKEYLOGFILE format of RFC 9850 that Wireshark reads:

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `ssl_key_log path;` | n/a | `http`, `server` | 1.27.2 |

It "is available as part of our commercial subscription": NGINX Plus only, so the lab's open-source nginx does not have it. A file of keys decrypts every logged connection, so even where it exists it belongs on a test system, briefly.

The open-source way is to log the keys at the client, when the client is yours. curl and `openssl s_client` both can:

```console runnable
$ SSLKEYLOGFILE=$HOME/lab/keys.log curl -sS -m 10 https://www.example.test/; cut -d ' ' -f 1 ~/lab/keys.log | sort
www audited
CLIENT_HANDSHAKE_TRAFFIC_SECRET
CLIENT_TRAFFIC_SECRET_0
EXPORTER_SECRET
SERVER_HANDSHAKE_TRAFFIC_SECRET
SERVER_TRAFFIC_SECRET_0
```
<!-- capture: the labels curl 8.18 with OpenSSL 3.5 writes for one TLS 1.3 connection -->

- **`SSLKEYLOGFILE=FILE curl ...`** sets the variable for that one command; curl appends the secrets of each connection to the file.
- **`cut -d ' ' -f 1`** keeps only each line's label, not the secrets: one line per TLS 1.3 secret, each followed in the file by the connection's client random and the secret itself.
- **`openssl s_client -keylogfile FILE`** does the same.

Point Wireshark's TLS settings at the file and a `tcpdump` capture of those connections decrypts.

## How others do it

| | Certificates | Protocols by default | Ciphers and groups | Sessions | Names no server has |
| --- | --- | --- | --- | --- | --- |
| **nginx** | `ssl_certificate` and `ssl_certificate_key`, repeated for RSA and ECDSA; by variable per handshake | TLS 1.2 and 1.3 since 1.27.3 | `ssl_ciphers` for TLS 1.2, `ssl_conf_command Ciphersuites` for 1.3; `ssl_ecdh_curve auto`, X25519MLKEM768 first with OpenSSL 3.5 | no cache by default, tickets on; a shared cache keeps and rotates ticket keys; key files of 80 or 48 bytes | the default server's certificate; `ssl_reject_handshake on` refuses them |
| **Apache httpd** | `SSLCertificateFile`, "multiple times ... typically RSA, DSA, and ECC" | `SSLProtocol all -SSLv3`; OpenSSL's security level keeps TLS 1.0 and 1.1 out | `SSLCipherSuite`, with a `TLSv1.3` protocol specifier for 1.3; `SSLHonorCipherOrder off`; anything else through `SSLOpenSSLConfCmd` (2.4.8) | `SSLSessionCache none` by default, `shmcb:` for shared memory; `SSLSessionTickets on`; a 48-byte `SSLSessionTicketKeyFile` | `SSLStrictSNIVHostCheck on` refuses clients without SNI |
| **HAProxy** | `bind :443 ssl crt FILE`, one PEM with certificates and key; `crt-list`, a list of certificate files, each with its own TLS settings and names | `ssl-min-ver` defaults to TLSv1.2; `ssl-default-bind-options` sets it for every bind | `ciphers`, `ciphersuites` and `curves` on the bind or as `ssl-default-bind-*` | `tls-ticket-keys FILE`; `no-tls-tickets` | the first certificate, or the one `default-crt` names; `strict-sni` refuses them |
| **Caddy** | obtained and renewed automatically: public names from an ACME CA, local names from its own CA (`tls internal`); `tls cert key` for your own | TLS 1.2 to 1.3 | TLS 1.3 suites cannot be changed; the `curves` default includes x25519mlkem768, and the docs say it is "recommended to not change the defaults" | n/a | n/a |
| **Traefik** | `tls.certificates` with `certFile` and `keyFile`, chosen by SNI; the `default` store's `defaultCertificate`, else one Traefik generates | `minVersion` and `maxVersion` in TLS options | `cipherSuites`, `curvePreferences` | `disableSessionTickets`, false by default | `sniStrict: true` refuses them |
| **Envoy** | `DownstreamTlsContext` with `tls_certificates`; filter chains matched by server name | `tls_minimum_protocol_version`, TLS 1.2 by default | `cipher_suites`; `ecdh_curves` default X25519 and P-256, no hybrid | `session_ticket_keys`, 80 bytes each, the first encrypts; `disable_stateless_session_resumption`, `disable_stateful_session_resumption`, `session_timeout` | "the first provided certificate will be used" unless `full_scan_certs_on_sni_mismatch` is on |
| **Cloudflare** | edge certificates at the CDN; with Keyless SSL the private key stays on your own servers (Enterprise only) | a Minimum TLS Version setting per zone | n/a | n/a | n/a |

A dash means the documents read for this lesson say nothing about it. Sources: Apache's [mod_ssl](https://httpd.apache.org/docs/2.4/mod/mod_ssl.html); HAProxy's [configuration manual](https://docs.haproxy.org/3.2/configuration.html) and HAProxy Technologies' [global TLS settings tutorial](https://www.haproxy.com/documentation/haproxy-configuration-tutorials/security/ssl-tls/global-tls-settings/); Caddy's [tls directive](https://caddyserver.com/docs/caddyfile/directives/tls) and [Automatic HTTPS](https://caddyserver.com/docs/automatic-https); Traefik's [TLS certificates](https://doc.traefik.io/traefik/reference/routing-configuration/http/tls/tls-certificates/) and [TLS options](https://doc.traefik.io/traefik/reference/routing-configuration/http/tls/tls-options/); Envoy's [tls.proto](https://github.com/envoyproxy/envoy/blob/main/api/envoy/extensions/transport_sockets/tls/v3/tls.proto) and [common.proto](https://github.com/envoyproxy/envoy/blob/main/api/envoy/extensions/transport_sockets/tls/v3/common.proto); Cloudflare's [Keyless SSL](https://developers.cloudflare.com/ssl/keyless-ssl/) and [Minimum TLS Version](https://developers.cloudflare.com/ssl/edge-certificates/additional-options/minimum-tls/).

What stands out:

- **TLS 1.2 as the floor.** nginx since 1.27.3, HAProxy's `ssl-min-ver`, Envoy and Caddy all start at TLS 1.2. Apache's `SSLProtocol` default still reads `all -SSLv3`, and with OpenSSL 3 the library's security level is what keeps TLS 1.0 and 1.1 out.
- **Post-quantum key exchange by default.** nginx gets X25519MLKEM768 from OpenSSL 3.5's defaults as long as `ssl_ecdh_curve` is left alone; Caddy lists it in its own defaults; Envoy's documented default list has no hybrid.
- **Unknown names.** nginx, HAProxy and Traefik can each refuse a name no site has (`ssl_reject_handshake`, `strict-sni`, `sniStrict`); Apache's `SSLStrictSNIVHostCheck` is about clients that send no name at all.
- **Ticket keys are the same idea everywhere.** nginx and Envoy both take 80-byte keys with the first one encrypting; Apache takes 48 bytes; HAProxy a file. nginx alone can also keep self-rotating keys in its shared cache.
- **TLS 1.3 suites.** nginx reaches them through `ssl_conf_command`, Apache through a protocol specifier on `SSLCipherSuite`, and Caddy does not let you change them at all.
- **Certificates.** Caddy obtains its own; nginx needs its ACME module or an outside tool ([[certificates-and-acme]]). A CDN can even terminate TLS without holding your key.

When you would pick each, for this job:

- **nginx**: TLS for a few or many sites with every OpenSSL setting in reach, certificates by file or loaded per handshake, when you bring your own certificate process.
- **Apache httpd**: TLS in front of applications already run by Apache, with OpenSSL's options through `SSLOpenSSLConfCmd`.
- **HAProxy**: TLS termination for many certificates at once, each with its own settings in a `crt-list`, in front of a load-balanced fleet.
- **Caddy**: HTTPS with certificates and safe defaults and no TLS configuration at all.
- **Traefik**: TLS options and certificates attached to routes that come from containers or Kubernetes.
- **Envoy**: TLS contexts per filter chain in a fleet configured over xDS.
- **A CDN**: TLS at the edge for browsers worldwide, with Keyless SSL if the private key must not leave your servers, while nginx at the origin speaks TLS to the CDN. [[cdns-and-cloud-load-balancers]] compares them, and Part 8 runs the servers beside nginx.

```mistakes
- **Checking with plain s_client and reading past the warning.** Use `-verify_return_error -verify_hostname` so a bad chain or name fails the check.
- **Testing a protocol with a client that cannot speak it.** Lower the client's security level, or a refusal tells you about OpenSSL on your laptop, not the server.
- **Checking the certificate file instead of the server.** A renewed file and an nginx that was never reloaded look fine on disk.
- **testssl.sh without `--add-ca` for a private CA.** The chain is reported untrusted, correctly; add the CA for internal hosts.
- **Looking for `ssl_key_log` in open-source nginx.** It is NGINX Plus only; log keys at the client.
```

## Practice

```quiz
id: tt-verify-flags
question: "Which s_client options make the command fail when the chain does not verify or the certificate is for another name?"
options:
  - "`-showcerts -brief`"
  - text: "`-verify_return_error -verify_hostname NAME`"
    correct: true
  - "`-servername NAME`"
  - "`-reconnect`"
explain: "Without them, s_client reports the error and carries on."
```

```quiz
id: tt-checkend
question: "`openssl x509 -noout -checkend 2592000` says what?"
options:
  - "Whether the certificate is older than 30 days"
  - text: "Whether it expires within the next 30 days, through its exit status and a line of text"
    correct: true
  - "How many days it has left"
  - "Whether the chain verifies"
explain: "2592000 seconds is 30 days."
```

```quiz
id: tt-seclevel
question: "`openssl s_client -tls1_1` on OpenSSL 3.5 fails against a server. What can you conclude?"
options:
  - "The server refuses TLS 1.1"
  - text: "Nothing yet: the client's own security level forbids TLS 1.1; add `-cipher 'DEFAULT:@SECLEVEL=0'` and try again"
    correct: true
  - "The server has no certificate"
  - "The server needs SNI"
explain: "Level 1 and above disable TLS 1.0 and 1.1 in OpenSSL itself."
```

```quiz
id: tt-addca
question: "Why does testssl.sh need `--add-ca` for the lab, though curl trusts the lab CA?"
options:
  - "Because testssl.sh does not verify chains"
  - text: "Because testssl.sh judges chains against its own copies of the browser and OS stores, not the system's"
    correct: true
  - "Because the lab CA is not in PEM format"
  - "Because of `--nodns none`"
explain: "curl and openssl read the system store, which holds the lab CA; testssl.sh brings its own stores."
```

```quiz
id: tt-json
question: "Which testssl.sh option writes findings with an `id`, a `severity` and a `finding` for jq to read?"
options:
  - "`--csvfile`"
  - text: "`--jsonfile FILE`"
    correct: true
  - "`--quiet`"
  - "`--severity`"
explain: "Add `--overwrite` to replace an existing file."
```

```quiz
id: tt-keylog
question: "You want to decrypt a capture of TLS traffic to the lab's open-source nginx in Wireshark. What works?"
options:
  - "`ssl_key_log /var/log/nginx/keys.log;`"
  - text: "Run the client with `SSLKEYLOGFILE=FILE` and give Wireshark that file"
    correct: true
  - "`error_log ... debug;`"
  - "`ssl_session_tickets off;`"
explain: "`ssl_key_log` exists only in NGINX Plus."
```

```quiz
id: tt-compare
question: "Which of these refuses a TLS handshake for a name no site has, the way `ssl_reject_handshake` does?"
options:
  - "Apache's `SSLStrictSNIVHostCheck on`"
  - text: "HAProxy's `strict-sni`"
    correct: true
  - "Envoy's default"
  - "Caddy's `tls internal`"
explain: "Apache's directive is about clients without SNI; Envoy falls back to its first certificate."
```

```command
id: tt-cmd-brief
question: "Type the s_client command that prints a short summary of a connection to www.example.test on port 443."
accept:
  - "openssl s_client -connect www.example.test:443 -brief"
  - "openssl s_client -brief -connect www.example.test:443"
pattern: '^openssl s_client (-connect www\.example\.test:443 -brief|-brief -connect www\.example\.test:443)( < /dev/null)?$'
```

```task
id: tt-fix-task
title: Fix the chain a check found
goal: |
  The setup made an intermediate CA and a certificate for `static.example.test` signed by it, in `/home/learner/lab/task-fix` (`int.crt`, `static.crt`, `static.key`), and a server on port 8098 in `/etc/nginx/conf.d/static-tls.conf` that serves `static.crt` alone. A strict check fails:

  `openssl s_client -connect static.example.test:8098 -verify_return_error -verify_hostname static.example.test < /dev/null`

  Fix the server so that check prints `Verification: OK`, sending the leaf and the intermediate and nothing more. Reload.
hints:
  - "Run the check first and read the verify error."
  - "Concatenate `static.crt` and `int.crt`, leaf first, into a new file and point `ssl_certificate` at it."
setup: |
  d=/home/learner/lab/task-fix; mkdir -p $d
  [ -s $d/int.crt ] && [ -s $d/static.crt ] || {
    openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out $d/int.key &&
    openssl req -new -key $d/int.key -subj '/O=lab/CN=lab audit intermediate' -out $d/int.csr &&
    printf '%s\n' 'basicConstraints = critical, CA:TRUE, pathlen:0' 'keyUsage = critical, keyCertSign, cRLSign' > $d/int.ext &&
    openssl x509 -req -in $d/int.csr -CA /etc/nlab/ca/ca.crt -CAkey /etc/nlab/ca/ca.key -days 30 -extfile $d/int.ext -out $d/int.crt &&
    openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out $d/static.key &&
    openssl req -new -key $d/static.key -subj '/CN=static.example.test' -out $d/static.csr &&
    printf '%s\n' 'basicConstraints = CA:FALSE' 'extendedKeyUsage = serverAuth' 'subjectAltName = DNS:static.example.test' > $d/static.ext &&
    openssl x509 -req -in $d/static.csr -CA $d/int.crt -CAkey $d/int.key -days 30 -extfile $d/static.ext -out $d/static.crt
  } > /dev/null 2>&1
  sudo tee /etc/nginx/conf.d/static-tls.conf > /dev/null <<'EOF'
  server {
      listen 8098 ssl;
      server_name static.example.test;
      ssl_certificate     /home/learner/lab/task-fix/static.crt;
      ssl_certificate_key /home/learner/lab/task-fix/static.key;
      default_type text/plain;
      return 200 "static tls\n";
  }
  EOF
  sudo nginx -t > /dev/null 2>&1 && sudo nginx -s reload
checks:
  - name: The strict check passes
    run: |
      timeout 10 openssl s_client -connect static.example.test:8098 -verify_return_error -verify_hostname static.example.test < /dev/null 2>&1 | grep -o -m 1 'Verification: OK'
    expect: "Verification: OK"
    within: 30
  - name: curl trusts it too
    run: curl -sS -m 10 https://static.example.test:8098/ 2>&1
    expect: "static tls"
  - name: nginx sends two certificates
    run: timeout 10 openssl s_client -connect static.example.test:8098 -showcerts < /dev/null 2>/dev/null | grep -c 'BEGIN CERTIFICATE'
    expect: "2"
  - name: The first one is the server's own
    run: timeout 10 openssl s_client -connect static.example.test:8098 < /dev/null 2>/dev/null | openssl x509 -noout -subject
    match: 'subject=\s*CN\s*=\s*static\.example\.test'
solution: |
  cat ~/lab/task-fix/static.crt ~/lab/task-fix/int.crt > ~/lab/task-fix/static.chain.crt
  sudo sed -i 's|task-fix/static\.crt|task-fix/static.chain.crt|' /etc/nginx/conf.d/static-tls.conf
  sudo nginx -t && sudo nginx -s reload
```

```task
id: tt-testssl-task
title: TLS 1.3 only, proved by testssl.sh
goal: |
  The setup made a certificate for `www.example.test` in `/home/learner/lab/certs`. In `/etc/nginx/conf.d/tls13.conf`, serve `www.example.test` on port 8099 with TLS 1.3 only, answering `tls13 only`. Reload. Then run testssl.sh's protocol check against `www.example.test:8099` at 127.0.0.1, without DNS lookups, and save its JSON findings in `/home/learner/lab/tls13.json`.
hints:
  - "`ssl_protocols TLSv1.3;`"
  - "`testssl.sh --quiet --color 0 --warnings batch --nodns none --ip 127.0.0.1 -p --overwrite --jsonfile FILE HOST:PORT`"
  - "Wait for the reload to take effect before you run testssl.sh."
setup: |
  nlab cert www.example.test > /dev/null
checks:
  - name: The server answers on 8099
    run: curl -sS -m 10 https://www.example.test:8099/ 2>&1
    expect: "tls13 only"
    within: 30
  - name: TLS 1.2 is refused
    run: timeout 10 openssl s_client -connect www.example.test:8099 -tls1_2 < /dev/null 2>&1 | grep -o -m 1 'alert protocol version'
    expect: "alert protocol version"
  - name: The report is about port 8099
    run: jq -r '[.[] | select(.id == "TLS1_3")][0].port' /home/learner/lab/tls13.json 2>&1
    expect: "8099"
  - name: testssl.sh found TLS 1.2 not offered
    run: jq -r '.[] | select(.id == "TLS1_2") | .finding' /home/learner/lab/tls13.json 2>&1
    match: 'not offered.*'
  - name: testssl.sh found TLS 1.3 offered
    run: jq -r '.[] | select(.id == "TLS1_3") | .finding' /home/learner/lab/tls13.json 2>&1
    match: 'offered.*'
solution: |
  sudo tee /etc/nginx/conf.d/tls13.conf > /dev/null <<'EOF'
  server {
      listen 8099 ssl;
      server_name www.example.test;
      ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
      ssl_protocols TLSv1.3;
      default_type text/plain;
      return 200 "tls13 only\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
  i=0; until curl -sS -m 10 https://www.example.test:8099/ 2>/dev/null | grep -q 'tls13 only' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  testssl.sh --quiet --color 0 --warnings batch --nodns none --ip 127.0.0.1 -p --overwrite --jsonfile /home/learner/lab/tls13.json www.example.test:8099
```
