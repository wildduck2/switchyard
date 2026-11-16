---
id: tls-to-grpc-backends
title: "TLS to gRPC back ends"
summary: "When the network between nginx and a gRPC service is not yours, the calls go over TLS: grpcs:// with ALPN h2. By default nginx then encrypts and checks nothing. Turn on grpc_ssl_verify, give it the CA with grpc_ssl_trusted_certificate, and get the name right with grpc_ssl_name, which an upstream group needs; send SNI with grpc_ssl_server_name; read every failure in the error log; know the depth, revocation, protocol, cipher, OpenSSL and session settings; leave client certificates to the mutual TLS module; and recognise a wrong scheme."
minutes: 35
objectives:
  - "Reach a gRPC back end over TLS with `grpcs://`, and say what it offers in ALPN and sends as `:scheme`"
  - "Explain what `grpc_ssl_verify off`, the default, accepts"
  - "Verify the back end's certificate with `grpc_ssl_verify` and `grpc_ssl_trusted_certificate`, and know that 1.31.7 verifies by IP address"
  - "Set the name to verify and send with `grpc_ssl_name` and `grpc_ssl_server_name`, and fix the name of an upstream group"
  - "Read the error log lines of a name mismatch, an unknown CA and a wrong scheme"
  - "Know `grpc_ssl_verify_depth`, `grpc_ssl_crl`, `grpc_ssl_protocols`, `grpc_ssl_ciphers`, `grpc_ssl_conf_command` and `grpc_ssl_session_reuse`"
  - "Place `grpc_ssl_certificate`, `grpc_ssl_certificate_key`, `grpc_ssl_password_file` and `grpc_ssl_certificate_cache` (client certificates) and the NGINX Plus-only `grpc_ssl_key_log`"
sources:
  - title: "nginx: Module ngx_http_grpc_module"
    url: https://nginx.org/en/docs/http/ngx_http_grpc_module.html
  - title: "nginx: grpc_ssl_verify"
    url: https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_ssl_verify
  - title: "nginx: grpc_ssl_name"
    url: https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_ssl_name
  - title: "nginx: grpc_ssl_certificate_cache"
    url: https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_ssl_certificate_cache
  - title: "nginx: CHANGES (1.31.7, back end certificates verified by IP address)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: ngx_http_grpc_module.c (ALPN h2, :scheme, the trusted certificate check)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_grpc_module.c
resources:
  - title: "gRPC: authentication (TLS on the server side)"
    url: https://grpc.io/docs/guides/auth/
    kind: docs
    note: "How gRPC servers and clients set up TLS, the other end of grpcs://."
---

## A Greeter on TLS

`nlab grpc --tls` starts the Greeters on TLS, with a certificate the lab CA signed:

```console runnable
$ nlab grpc --tls
grpc1 on grpc://127.0.0.1:50051 (helloworld.Greeter, tls)

$ lab-grpc-client --tls 127.0.0.1:50051 Ada
Hello, Ada, from grpc1

$ lab-grpc-client 127.0.0.1:50051 Ada
status UNAVAILABLE (14): failed to connect to all addresses; last error: UNAVAILABLE: ipv4:127.0.0.1:50051: Socket closed

$ timeout 10 openssl s_client -connect 127.0.0.1:50051 -alpn h2 < /dev/null 2>/dev/null | openssl x509 -noout -subject -issuer -ext subjectAltName
subject=CN=localhost
issuer=O=nlab, CN=nlab lab CA
X509v3 Subject Alternative Name: 
    DNS:localhost, DNS:grpc.test, IP Address:127.0.0.1, IP Address:0:0:0:0:0:0:0:1
```
<!-- capture: the client's wording for a cleartext call to a TLS port; openssl's way of printing the IPv6 address -->

- **`nlab grpc --tls`** prints `grpc://` for both modes; `tls` at the end is what counts. The Greeter now refuses cleartext: the plain call failed with `UNAVAILABLE` before any HTTP/2.
- **`lab-grpc-client --tls`** checks the Greeter's certificate against the trust store, which has the lab CA, and the name `127.0.0.1` against it.
- **`openssl s_client ... | openssl x509`** fetches the certificate the Greeter presents and prints its subject, its issuer and its **subject alternative names**: `localhost`, `grpc.test`, and the addresses 127.0.0.1 and `::1`. Those four are the names a client may check it against, and the lab CA, `/etc/nlab/ca/ca.crt`, is who vouches for them.

## grpcs://, and what it checks by default

```sh runnable
sudo rm /etc/nginx/conf.d/default.conf
sudo tee /etc/nginx/conf.d/grpc.conf > /dev/null <<'EOF'
server {
    listen 80 default_server;
    http2 on;
    server_name api.example.test;

    location /helloworld.Greeter/ {
        grpc_pass grpcs://127.0.0.1:50051;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until lab-grpc-client --timeout 2 api.example.test:80 x 2>/dev/null | grep -q Hello || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; lab-grpc-client api.example.test:80 Ada
Hello, Ada, from grpc1
```

`grpcs://` makes the connection to the back end TLS. In the module's source, nginx offers `h2` in ALPN for it (`SSL_CTX_set_alpn_protos(..., "\x02h2", 3)`), since a gRPC server speaks nothing else, and sends `:scheme https` instead of `http`. The client side is unchanged: still cleartext HTTP/2 to nginx on port 80.

It worked, and nginx checked nothing. [`grpc_ssl_verify`](https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_ssl_verify) `on | off;` "Enables or disables verification of the gRPC SSL server certificate", and its default is `off`. The connection is encrypted, but nginx would talk just as happily to anything on that address that presents any certificate at all, its own self-signed one included, and an attacker on the path between nginx and the service can be that thing. Encryption without verification protects against someone who only listens, not against someone who answers.

## Verifying the certificate

`grpc_ssl_verify on` needs a list of CAs to verify against, and nginx refuses the configuration without one:

```sh runnable
sudo tee /etc/nginx/conf.d/grpc-check.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;

    location /helloworld.Greeter/ {
        grpc_pass grpcs://127.0.0.1:50051;
        grpc_ssl_verify on;
    }
}
EOF
```

```console runnable
$ sudo nginx -t
nginx: [emerg] no grpc_ssl_trusted_certificate for grpc_ssl_verify
nginx: configuration file /etc/nginx/nginx.conf test failed

$ sudo rm /etc/nginx/conf.d/grpc-check.conf
```
<!-- capture: whether nginx adds a file and line to the message -->

[`grpc_ssl_trusted_certificate`](https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_ssl_trusted_certificate) `file;` "Specifies a file with trusted CA certificates in the PEM format used to verify the certificate of the gRPC SSL server." Give it your own CA, the lab's here, and not the system's bundle, `/etc/ssl/certs/ca-certificates.crt`, unless the back end really has a public certificate: the bundle trusts every public CA, so anyone who can get a certificate for the name from any of them would pass.

The other half of verification is the **name**. [`grpc_ssl_name`](https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_ssl_name) `name;` "Allows overriding the server name used to verify the certificate of the gRPC SSL server and to be passed through SNI when establishing a connection with the gRPC SSL server. By default, the host part from grpc_pass is used." Its default is written `grpc_ssl_name host from grpc_pass;`. And [`grpc_ssl_server_name`](https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_ssl_server_name) `on | off;`, `off` by default, "Enables or disables passing of the server name through TLS Server Name Indication extension (SNI, RFC 6066)": a back end that serves several names on one address needs it to choose its certificate.

Five servers, one name each, try five ways at once:

```sh runnable
sudo tee /etc/nginx/conf.d/grpc.conf > /dev/null <<'EOF'
upstream greeters_tls {
    server 127.0.0.1:50051;
}

# TLS, nothing checked
server {
    listen 80 default_server;
    http2 on;
    server_name api.example.test;
    location /helloworld.Greeter/ {
        grpc_pass grpcs://127.0.0.1:50051;
    }
}

# checked: the lab CA, and the address as the name
server {
    listen 80;
    server_name shop.example.test;
    location /helloworld.Greeter/ {
        grpc_pass grpcs://127.0.0.1:50051;
        grpc_ssl_verify on;
        grpc_ssl_trusted_certificate /etc/nlab/ca/ca.crt;
    }
}

# checked, through a group: the name is the group's
server {
    listen 80;
    server_name admin.example.test;
    location /helloworld.Greeter/ {
        grpc_pass grpcs://greeters_tls;
        grpc_ssl_verify on;
        grpc_ssl_trusted_certificate /etc/nlab/ca/ca.crt;
    }
}

# checked, through a group, with a name the certificate has, sent as SNI
server {
    listen 80;
    server_name www.example.test;
    location /helloworld.Greeter/ {
        grpc_pass grpcs://greeters_tls;
        grpc_ssl_verify on;
        grpc_ssl_trusted_certificate /etc/nlab/ca/ca.crt;
        grpc_ssl_name grpc.test;
        grpc_ssl_server_name on;
    }
}

# checked against another CA
server {
    listen 80;
    server_name static.example.test;
    location /helloworld.Greeter/ {
        grpc_pass grpcs://127.0.0.1:50051;
        grpc_ssl_verify on;
        grpc_ssl_trusted_certificate /etc/nlab/pebble/pebble.minica.pem;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until lab-grpc-client --timeout 2 www.example.test:80 x 2>/dev/null | grep -q Hello || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for h in api shop admin www static; do printf '%-21s ' $h.example.test; lab-grpc-client --timeout 5 $h.example.test:80 Ada; done
api.example.test      Hello, Ada, from grpc1
shop.example.test     Hello, Ada, from grpc1
admin.example.test    status UNAVAILABLE (14): Received http2 header with status: 502
www.example.test      Hello, Ada, from grpc1
static.example.test   status UNAVAILABLE (14): Received http2 header with status: 502

$ grep '\[error\]' /var/log/nginx/error.log | tail -n 2 | cut -d' ' -f3,6- | cut -d, -f1
[error] upstream SSL certificate does not match "greeters_tls" while SSL handshaking to upstream
[error] upstream SSL certificate verify error: (20:unable to get local issuer certificate) while SSL handshaking to upstream
```
<!-- capture: shop.example.test passes because 1.31.7 verifies an address against the IP SANs; the two error lines as nginx words them; the verify error code (20 or 21) for a leaf from an unknown CA -->

`api.example.test` is the server of the section before, and the rest, server by server:

- **`shop.example.test`**: verified. The name was the host part of `grpcs://127.0.0.1:50051`, an address, and since 1.31.7 nginx checks an address against the certificate's IP entries: "Feature: now backend SSL certificates can be verified by IP address." Before it, that line failed the name check, and the usual fix was `grpc_ssl_name localhost;`. [[mutual-tls-and-upstream-tls]] looks at verifying by address in depth.
- **`admin.example.test`**: the certificate is good, the name is not. The host part of `grpcs://greeters_tls` is the group's name, `greeters_tls`, and no certificate says that: `upstream SSL certificate does not match "greeters_tls" while SSL handshaking to upstream`. Every `upstream` group reached over TLS with verification needs a `grpc_ssl_name`.
- **`www.example.test`**: the same group with `grpc_ssl_name grpc.test;`, a name in the certificate, and `grpc_ssl_server_name on;`, which sends `grpc.test` in the handshake as SNI. Verified.
- **`static.example.test`**: trusted only Pebble's root, which did not sign the Greeter's certificate: `upstream SSL certificate verify error: (20:unable to get local issuer certificate)`. The number and text are OpenSSL's verification error: it found no trusted certificate that issued this one.

Each failure reached the client as a 502 from nginx, which gRPC's mapping turns into `UNAVAILABLE`; the last lesson makes such answers proper gRPC. `cut -d, -f1` keeps each error line up to its first comma, where the client and request details begin.

## The rest of the grpc_ssl_ directives

These work as their `proxy_ssl_` twins do, which [[mutual-tls-and-upstream-tls]] teaches in depth:

| Directive | Default | Does |
| --- | --- | --- |
| `grpc_ssl_verify_depth number;` | `1` | "Sets the verification depth in the gRPC SSL server certificates chain." Since OpenSSL 1.1.0 it counts the certificates between the back end's own and the trusted CA, so 1 already allows one intermediate CA, sent by the back end with its certificate; 0 allows none ([[mutual-tls-and-upstream-tls]] shows the count) |
| `grpc_ssl_crl file;` | none | "Specifies a file with revoked certificates (CRL) in the PEM format used to verify the certificate of the gRPC SSL server. When using intermediate certificates, their CRLs should be specified in the same file." |
| `grpc_ssl_protocols ...;` | `TLSv1.2 TLSv1.3` | The protocols offered to the back end; "The TLSv1.3 parameter is used by default since 1.23.4." |
| `grpc_ssl_ciphers ciphers;` | `DEFAULT` | "Specifies the enabled ciphers for requests to a gRPC SSL server", in OpenSSL's format; the list is `openssl ciphers` |
| `grpc_ssl_conf_command name value;` | none | (1.19.4) "Sets arbitrary OpenSSL configuration commands when establishing a connection with the gRPC SSL server", with OpenSSL 1.0.2 or later, such as `grpc_ssl_conf_command Groups X25519MLKEM768:X25519;`; "Note that configuring OpenSSL directly might result in unexpected behavior." Several may be given, and they are inherited only when the level has none |
| `grpc_ssl_session_reuse on \| off;` | `on` | "Determines whether SSL sessions can be reused when working with the gRPC server. If the errors "digest check failed" appear in the logs, try disabling session reuse." |

A kept connection needs no handshake at all, and a reused session makes the next one short: an `upstream` group with its default keepalive cache does more for TLS back ends than any cipher setting.

## Client certificates, and what NGINX Plus adds

A back end that asks *nginx* for a certificate, mutual TLS, is the subject of [[mutual-tls-and-upstream-tls]]. The gRPC module's directives for it, named here:

- **`grpc_ssl_certificate file;`** "Specifies a file with the certificate in the PEM format used for authentication to a gRPC SSL server", and **`grpc_ssl_certificate_key file;`** its key, which can also be `engine:name:id` from an OpenSSL engine or, since 1.29.0, `store:scheme:id` from an OpenSSL provider "such as pkcs11". Both take variables since 1.21.0.
- **`grpc_ssl_password_file file;`** "Specifies a file with passphrases for secret keys where each passphrase is specified on a separate line. Passphrases are tried in turn when loading the key."
- **[`grpc_ssl_certificate_cache`](https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_ssl_certificate_cache)** `off;` or `max=N [inactive=time] [valid=time];` (1.27.4) "Defines a cache that stores SSL certificates and secret keys specified with variables": `max` elements, removed least recently used first, `inactive` 10 seconds by default, `valid` 60 seconds, after which they are loaded again. Without it, a certificate named by a variable is read from disk for every connection.

**`grpc_ssl_key_log path;`** (1.27.2) "Enables logging of gRPC SSL server connection SSL keys and specifies the path to the key log file. Keys are logged in the SSLKEYLOGFILE format compatible with Wireshark", and it is NGINX Plus only. In open source, decrypt a capture from the other end instead, if the back end's TLS library writes a key log, or test the back end with `openssl s_client -keylogfile FILE` as above, which writes one for its own connection.

## The wrong scheme

`grpc://` to a TLS port, or `grpcs://` to a cleartext one, fails at once and looks like a dead back end:

```sh runnable
sudo tee /etc/nginx/conf.d/grpc.conf > /dev/null <<'EOF'
server {
    listen 80 default_server;
    http2 on;
    server_name api.example.test;
    location /helloworld.Greeter/ {
        grpc_pass grpc://127.0.0.1:50051;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until lab-grpc-client --timeout 2 api.example.test:80 x 2>/dev/null | grep -q 502 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; lab-grpc-client api.example.test:80 Ada; grep '\[error\]' /var/log/nginx/error.log | tail -n 1 | cut -d' ' -f3,6- | cut -d, -f1,5
status UNAVAILABLE (14): Received http2 header with status: 502
[error] upstream prematurely closed connection while reading response header from upstream, upstream: "grpc://127.0.0.1:50051"
```
<!-- capture: how nginx words a TLS server closing on HTTP/2's preface (perhaps a reset instead) -->

nginx sent HTTP/2's preface in cleartext, the Greeter's TLS library read it as a broken handshake and closed, and nginx saw the connection end before any answer. The opposite mistake, `grpcs://` to a cleartext Greeter, shows as an `SSL_do_handshake() failed` or `peer closed connection in SSL handshake` line, `while SSL handshaking to upstream`. Both say the same thing: look at the scheme before the back end. `cut -d, -f1,5` keeps the message and the `upstream:` field.

```console runnable
$ sudo rm /etc/nginx/conf.d/grpc.conf; sudo nginx -s reload
```

```mistakes
- **`grpcs://` and nothing else.** Encrypted, not verified: `grpc_ssl_verify` is off by default.
- **`grpc_ssl_verify on` without `grpc_ssl_trusted_certificate`.** `nginx -t` refuses it.
- **Trusting the system bundle for a private service.** Any public CA's certificate for the name passes; trust your own CA.
- **Verifying through an upstream group without `grpc_ssl_name`.** The name checked is the group's; every call is a 502.
- **Expecting SNI by default.** `grpc_ssl_server_name` is off; a back end with several certificates on one address needs it.
- **Raising `grpc_ssl_verify_depth` for one intermediate CA.** Since OpenSSL 1.1.0 the default of 1 already allows one. A chain that fails usually lacks the intermediate: the back end must send it with its certificate, or the trusted file must hold it.
- **`grpc://` to a TLS back end, or `grpcs://` to a cleartext one.** It looks like a dead server; read the error log line.
```

## Practice

```quiz
id: tl-default
question: "`grpc_pass grpcs://192.0.2.5:50051;` and no other grpc_ssl_ line. What does nginx check about the back end?"
options:
  - "Its certificate against the system's CAs"
  - "Its name only"
  - text: "Nothing: the connection is encrypted but grpc_ssl_verify is off by default"
    correct: true
  - "Its certificate against the lab CA"
explain: "Turn on grpc_ssl_verify and give grpc_ssl_trusted_certificate."
```

```quiz
id: tl-emerg
question: "What does `nginx -t` say about `grpc_ssl_verify on;` with no `grpc_ssl_trusted_certificate`?"
options:
  - "Nothing; it uses the system bundle"
  - text: "It refuses: no grpc_ssl_trusted_certificate for grpc_ssl_verify"
    correct: true
  - "A warning, and verification stays off"
  - "It verifies against the client's CA"
explain: "Verification needs a list of CAs, and nginx does not pick one for you."
```

```quiz
id: tl-group-name
question: "`grpc_pass grpcs://payments;` with `upstream payments { server 192.0.2.5:50051; }`, `grpc_ssl_verify on` and the right CA. The certificate is for payments.internal. What happens?"
options:
  - "It works: the CA is right"
  - text: "502: the name checked is payments, the group's name"
    correct: true
  - "It works: nginx checks the address instead"
  - "nginx -t fails"
explain: "Add grpc_ssl_name payments.internal; and, for SNI, grpc_ssl_server_name on;."
```

```quiz
id: tl-ip
question: "nginx 1.31.8, `grpc_pass grpcs://127.0.0.1:50051;` with verification on, and the certificate has the SAN `IP Address:127.0.0.1`. What happens?"
options:
  - text: "It passes: since 1.31.7 back end certificates can be verified by IP address"
    correct: true
  - "It fails: nginx only checks DNS names"
  - "It passes only with grpc_ssl_server_name on"
  - "It fails: SNI cannot carry an address"
explain: "Before 1.31.7 the usual fix was a grpc_ssl_name that the certificate has as a DNS name."
```

```quiz
id: tl-sni
question: "What does `grpc_ssl_server_name on;` do?"
options:
  - "Checks the name in the certificate"
  - text: "Sends the name, grpc_ssl_name or the host of grpc_pass, in the TLS handshake as SNI"
    correct: true
  - "Sends the client's SNI to the back end"
  - "Sets the :authority"
explain: "Checking is grpc_ssl_verify's; the :authority is grpc_set_header Host's."
```

```quiz
id: tl-depth
question: "The back end's certificate is signed by an intermediate CA, which your root signed. `grpc_ssl_trusted_certificate` holds the root, and the back end sends only its own certificate. Verification fails. What is the fix?"
options:
  - "grpc_ssl_verify_depth 2"
  - text: "Have the back end send the intermediate with its certificate, or add the intermediate to the trusted file"
    correct: true
  - "grpc_ssl_session_reuse off"
  - "grpc_ssl_server_name on"
explain: "Since OpenSSL 1.1.0 the default depth of 1 already allows one intermediate CA; what is missing is the intermediate itself, without which no chain to the root can be built."
```

```quiz
id: tl-plus
question: "Which grpc_ssl_ directive is NGINX Plus only?"
options:
  - "grpc_ssl_certificate_cache"
  - "grpc_ssl_conf_command"
  - text: "grpc_ssl_key_log"
    correct: true
  - "grpc_ssl_password_file"
explain: "The key log for Wireshark is part of the commercial subscription; the others are open source."
```

```task
id: tl-fix
title: Fix the verified connection to payments
goal: |
  The Greeter runs on TLS on 127.0.0.1:50051 with a lab-CA certificate whose names are `localhost`, `grpc.test`, 127.0.0.1 and `::1`. The setup writes `/etc/nginx/conf.d/grpc.conf`: `api.example.test` on port 80 passes `helloworld.Greeter` calls to the group `payments_tls` over TLS with verification against the lab CA, and every call fails. Find why in the error log, and fix it so the calls work with the certificate still verified against the lab CA, and the name the certificate is checked against also sent as SNI. Reload.
setup: |
  nlab grpc --tls 1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/default.conf
  sudo tee /etc/nginx/conf.d/grpc.conf > /dev/null <<'EOF'
  upstream payments_tls {
      server 127.0.0.1:50051;
  }

  server {
      listen 80 default_server;
      http2 on;
      server_name api.example.test;

      location /helloworld.Greeter/ {
          grpc_pass grpcs://payments_tls;
          grpc_ssl_verify on;
          grpc_ssl_trusted_certificate /etc/nlab/ca/ca.crt;
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "`grep '\\[error\\]' /var/log/nginx/error.log | tail -n 1` names what nginx checked the certificate against."
  - "`grpc_ssl_name grpc.test;` (or `localhost`) and `grpc_ssl_server_name on;`."
checks:
  - name: calls through nginx work
    run: lab-grpc-client --timeout 5 api.example.test:80 Ada 2>&1
    expect: "Hello, Ada, from grpc1"
    within: 30
  - name: the certificate is still verified against the lab CA
    run: |
      sudo nginx -T 2>/dev/null | grep -E '^[[:space:]]*grpc_ssl_(verify|trusted_certificate)[[:space:]]' | sed 's/^[[:space:]]*//; s/[[:space:]]\{1,\}/ /g' | sort -u
    expect: |
      grpc_ssl_trusted_certificate /etc/nlab/ca/ca.crt;
      grpc_ssl_verify on;
  - name: a name from the certificate is set and sent as SNI
    run: |
      n=$(sudo nginx -T 2>/dev/null | grep -Ec '^[[:space:]]*grpc_ssl_name[[:space:]]+(grpc\.test|localhost);'); s=$(sudo nginx -T 2>/dev/null | grep -Ec '^[[:space:]]*grpc_ssl_server_name[[:space:]]+on;'); echo "name lines: $n, sni lines: $s"
    expect: "name lines: 1, sni lines: 1"
solution: |
  sudo tee /etc/nginx/conf.d/grpc.conf > /dev/null <<'EOF'
  upstream payments_tls {
      server 127.0.0.1:50051;
  }

  server {
      listen 80 default_server;
      http2 on;
      server_name api.example.test;

      location /helloworld.Greeter/ {
          grpc_pass grpcs://payments_tls;
          grpc_ssl_verify on;
          grpc_ssl_trusted_certificate /etc/nlab/ca/ca.crt;
          grpc_ssl_name grpc.test;
          grpc_ssl_server_name on;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
