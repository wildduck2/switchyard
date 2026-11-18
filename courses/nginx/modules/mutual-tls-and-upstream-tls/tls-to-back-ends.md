---
id: tls-to-back-ends
title: "TLS to back ends: verifying the server"
summary: "proxy_pass https:// encrypts the hop to the back end and, by default, checks nothing: an impostor with its own certificate gets the traffic. Turn on proxy_ssl_verify with your CA in proxy_ssl_trusted_certificate, and get the name right: an address is checked against the certificate's IP entries since 1.31.7, an upstream group needs proxy_ssl_name, and proxy_ssl_server_name sends it as SNI. Read every failure in the error log, know the depth, protocol, cipher, OpenSSL and session settings, the stream proxy's TLS, and the uwsgi_ssl_ and grpc_ssl_ twins."
minutes: 40
objectives:
  - "Proxy to an `https://` back end and explain what `proxy_ssl_verify off`, the default, accepts"
  - "Verify the back end with `proxy_ssl_verify` and `proxy_ssl_trusted_certificate`"
  - "Set the name checked and sent with `proxy_ssl_name` and `proxy_ssl_server_name`, for an address and for an upstream group"
  - "Explain what verifying back ends by IP address (1.31.7) changed"
  - "Read the error log lines of an unknown CA and a name mismatch"
  - "Know `proxy_ssl_verify_depth`, `proxy_ssl_protocols`, `proxy_ssl_ciphers`, `proxy_ssl_conf_command` and `proxy_ssl_session_reuse`"
  - "Name the same family in the stream proxy and the `uwsgi_ssl_` and `grpc_ssl_` directives"
sources:
  - title: "nginx: Module ngx_http_proxy_module"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
  - title: "nginx: proxy_ssl_verify"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ssl_verify
  - title: "nginx: proxy_ssl_name"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ssl_name
  - title: "nginx: proxy_ssl_server_name"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ssl_server_name
  - title: "nginx: CHANGES (1.31.7, back end certificates verified by IP address)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx trac #2148: proxy_ssl_verify and IP addresses"
    url: https://trac.nginx.org/nginx/ticket/2148
  - title: "nginx source: ngx_event_openssl.c (ngx_ssl_check_host, by name or by address)"
    url: https://github.com/nginx/nginx/blob/master/src/event/ngx_event_openssl.c
  - title: "nginx: Module ngx_stream_proxy_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_proxy_module.html
  - title: "nginx: Module ngx_http_uwsgi_module"
    url: https://nginx.org/en/docs/http/ngx_http_uwsgi_module.html
---

## A back end on TLS

When the network between nginx and its back ends is not entirely yours, a shared data centre, another cloud region, a service another team runs, the second hop needs TLS too. `nlab backends --tls` starts the back ends on TLS:

```console runnable
$ nlab backends --tls 2
app1..app2 on https://127.0.0.1:8081-8082

$ timeout 10 openssl s_client -connect 127.0.0.1:8081 < /dev/null 2>/dev/null | openssl x509 -noout -subject -issuer -ext subjectAltName
subject=CN=localhost
issuer=O=nlab, CN=nlab lab CA
X509v3 Subject Alternative Name: 
    DNS:localhost, DNS:backend.test, IP Address:127.0.0.1, IP Address:0:0:0:0:0:0:0:1
```
<!-- capture: openssl's way of printing the IPv6 address -->

- **`openssl s_client ... | openssl x509`** fetches the certificate the back end presents and prints its subject, its issuer and its **subject alternative names**: the names `localhost` and `backend.test`, and the addresses 127.0.0.1 and `::1`. The lab CA vouches for them, and a client may check the back end against any of them.

And an impostor: something else on another port that presents its own certificate with the same names, signed by itself. `openssl s_server -www` is enough to play it:

```console runnable
$ openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out ~/lab/certs/impostor.key

$ openssl req -x509 -new -key ~/lab/certs/impostor.key -subj /CN=localhost -addext 'subjectAltName = DNS:localhost, DNS:backend.test, IP:127.0.0.1' -days 30 -out ~/lab/certs/impostor.crt

$ openssl s_server -accept 8093 -cert ~/lab/certs/impostor.crt -key ~/lab/certs/impostor.key -www > /dev/null 2>&1 < /dev/null &
[1] 2716

$ i=0; until ss -Hltn '( sport = :8093 )' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ss -Hltn '( sport = :8093 )' | wc -l
1
```
<!-- capture: the job number and PID vary -->

- **`openssl s_server -accept 8093 -cert CERT -key KEY -www`**: a TLS server on port 8093 that answers any `GET` with a status page about the connection, in HTML.
- **`> /dev/null 2>&1 < /dev/null &`**: no output, no input, in the background of this shell; `[1] 2716` is the job number and process ID.
- **`ss -Hltn '( sport = :8093 )'`**: listening TCP sockets on that port, without the header line; the loop waits until there is one.

## https://, and what it checks by default

```sh runnable
sudo tee /etc/nginx/conf.d/tls-backends.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name api.example.test;
    location / {
        proxy_pass https://127.0.0.1:8082;
    }
}

server {
    listen 80;
    server_name static.example.test;
    location / {
        proxy_pass https://127.0.0.1:8093;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q app2 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://api.example.test/ | jq -r .app; curl -sS -m 10 -o /dev/null -w '%{http_code} %{content_type}\n' http://static.example.test/
app2
200 text/html
```

- **`proxy_pass https://...`**: nginx opens a TLS connection to the back end and sends the request through it. The client side is unchanged, plain HTTP on port 80 here.
- **app2** answered, and so did **the impostor**: a 200 with its HTML page.

[`proxy_ssl_verify`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ssl_verify) `on | off;` "Enables or disables verification of the proxied HTTPS server certificate", and its default is `off`. The connection is encrypted, but anything on that address that presents any certificate at all gets the requests, with whatever cookies and tokens they carry. Encryption without verification protects against someone who only listens, not against someone who answers: an attacker on the path, or a process that took the port.

## Verifying the certificate

`proxy_ssl_verify on` needs a list of CAs, and nginx refuses the configuration without one:

```console runnable
$ sudo sed -i 's|proxy_pass https://127.0.0.1:8093;|proxy_pass https://127.0.0.1:8093;\n        proxy_ssl_verify on;|' /etc/nginx/conf.d/tls-backends.conf; sudo nginx -t
nginx: [emerg] no proxy_ssl_trusted_certificate for proxy_ssl_verify
nginx: configuration file /etc/nginx/nginx.conf test failed
```
<!-- capture: whether nginx adds a file and line to the message -->

[`proxy_ssl_trusted_certificate`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ssl_trusted_certificate) `file;` "Specifies a file with trusted CA certificates in the PEM format used to verify the certificate of the proxied HTTPS server." Give it the CA that issues your back ends' certificates, the lab's here. The system bundle, `/etc/ssl/certs/ca-certificates.crt`, is right only for a back end with a public certificate, a SaaS API for one; for your own services it would let anyone with a public certificate for the name pass.

The other half is the **name**: a certificate from the right CA for the wrong service must fail too.

- [`proxy_ssl_name`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ssl_name) `name;` (1.7.0) "Allows overriding the server name used to verify the certificate of the proxied HTTPS server and to be passed through SNI when establishing a connection with the proxied HTTPS server." Its default is `$proxy_host`, the host part of `proxy_pass`, from which nginx strips any port.
- [`proxy_ssl_server_name`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ssl_server_name) `on | off;` (1.7.0), `off` by default, "Enables or disables passing of the server name through TLS Server Name Indication extension (SNI, RFC 6066) when establishing a connection with the proxied HTTPS server." A back end that serves several names on one address needs it to choose its certificate. An address is never sent as SNI: RFC 6066 allows only host names there, and nginx skips the extension for one.

Five servers, five ways:

```sh runnable
sudo tee /etc/nginx/conf.d/tls-backends.conf > /dev/null <<'EOF'
upstream app_tls {
    server 127.0.0.1:8081;
}

upstream backends_tls {
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}

# TLS, nothing checked
server {
    listen 80;
    server_name api.example.test;
    location / {
        proxy_pass https://127.0.0.1:8082;
    }
}

# checked: the lab CA, and the address as the name
server {
    listen 80;
    server_name shop.example.test;
    location / {
        proxy_pass https://127.0.0.1:8081;
        proxy_ssl_verify on;
        proxy_ssl_trusted_certificate /etc/nlab/ca/ca.crt;
    }
}

# checked, through a group: the name is the group's
server {
    listen 80;
    server_name admin.example.test;
    location / {
        proxy_pass https://app_tls;
        proxy_ssl_verify on;
        proxy_ssl_trusted_certificate /etc/nlab/ca/ca.crt;
    }
}

# checked, through a group, with a name the certificate has, sent as SNI
server {
    listen 80;
    server_name www.example.test;
    location / {
        proxy_pass https://backends_tls;
        proxy_ssl_verify on;
        proxy_ssl_trusted_certificate /etc/nlab/ca/ca.crt;
        proxy_ssl_name backend.test;
        proxy_ssl_server_name on;
    }
}

# checked: the impostor
server {
    listen 80;
    server_name static.example.test;
    location / {
        proxy_pass https://127.0.0.1:8093;
        proxy_ssl_verify on;
        proxy_ssl_trusted_certificate /etc/nlab/ca/ca.crt;
    }
}
EOF
```

- **Two groups**: `app_tls` with one server, `backends_tls` with two. They are kept apart because a failed handshake counts against the server in its group: had `admin`'s failures marked both of `backends_tls`'s servers down, `www` would get `no live upstreams` for ten seconds. A group of one server is never marked down.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://www.example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for h in api shop admin www static; do printf '%-21s ' $h.example.test; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://$h.example.test/; done
api.example.test      200
shop.example.test     200
admin.example.test    502
www.example.test      200
static.example.test   502

$ grep '\[error\]' /var/log/nginx/error.log | tail -n 2 | cut -d' ' -f3,6- | cut -d, -f1
[error] upstream SSL certificate does not match "app_tls" while SSL handshaking to upstream
[error] upstream SSL certificate verify error: (18:self-signed certificate) while SSL handshaking to upstream

$ for n in 1 2; do curl -sS -m 10 http://www.example.test/ | jq -r .app; done
app1
app2
```
<!-- capture: the two error lines as nginx words them; the order app1, app2 may start with either -->

Server by server:

- **`api.example.test`**: TLS, nothing checked, as before.
- **`shop.example.test`**: verified. The name was the host part of `https://127.0.0.1:8081`, an address, and the certificate has `IP Address:127.0.0.1`.
- **`admin.example.test`**: the certificate is good, the name is not. The host part of `https://app_tls` is the group's name, `app_tls`, and no certificate says that: `upstream SSL certificate does not match "app_tls"`. Every `upstream` group reached over TLS with verification needs a `proxy_ssl_name`.
- **`www.example.test`**: the same kind of group with `proxy_ssl_name backend.test;`, a name in the certificate, and `proxy_ssl_server_name on;`, which sends `backend.test` in the handshake as SNI. Verified, and the group balances across both back ends.
- **`static.example.test`**: the impostor's certificate had the right names but no trusted signer: `upstream SSL certificate verify error: (18:self-signed certificate)`. The number and text are OpenSSL's; a certificate from another CA would say `(20:unable to get local issuer certificate)`.

The failures reached the client as 502 Bad Gateway, the same as a back end that is down: read the error log line to tell them apart. `cut -d, -f1` keeps each line up to its first comma, where the client and request details begin.

The impostor's job is done:

```console runnable
$ pkill -x -u learner openssl; i=0; while ss -Hltn '( sport = :8093 )' | grep -q . && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; ss -Hltn '( sport = :8093 )' | wc -l
0
```

- **`pkill -x -u learner openssl`**: signal every process of the learner's whose name is exactly `openssl`; the loop waits until the port is free.

## Verifying by address, since 1.31.7

`shop.example.test` passed because of a feature in nginx 1.31.7. CHANGES: "Feature: now backend SSL certificates can be verified by IP address." In the source, `ngx_ssl_check_host()` now looks at the name it is given: an IPv4 address, or an IPv6 one in brackets, is checked with OpenSSL's `X509_check_ip()` against the certificate's IP entries; anything else with `X509_check_host()` against its DNS names.

Before 1.31.7 nginx checked DNS names only, and `proxy_pass https://127.0.0.1:8081;` with verification failed with `upstream SSL certificate does not match "127.0.0.1"`. [Trac ticket #2148](https://trac.nginx.org/nginx/ticket/2148) is that report, answered with: "proxy_ssl_verify does not try to check IP addresses, but only supports DNS names." The usual fix was a `proxy_ssl_name` with a DNS name the certificate has, `proxy_ssl_name localhost;` here, and many configurations still carry one. What changes for you:

- **Back ends known only by address** (containers, VMs on a private network, Kubernetes pods) can be verified as they are, if their certificates carry IP entries, which many internal CAs issue.
- **A certificate without the address** still fails, now with the address in the message: keep `proxy_ssl_name` for those.
- **SNI** is unchanged: nginx never sends an address as SNI, so a back end that picks its certificate by SNI still needs a name.
- **Older nginx** behind the same configuration fails the check; a configuration shared across versions should keep the `proxy_ssl_name`.

## Choosing the name

`proxy_ssl_name` takes variables. Two common values:

| Value | When |
| --- | --- |
| a fixed name, `backend.test` | a group of back ends that share one certificate name, as above |
| `$host` | a back end that serves many names, each with its own certificate, chosen by SNI: nginx sends and checks the name the client asked for |

`proxy_set_header Host` changes the `Host` header of the request, which the back end uses to route; it does not change the name the TLS handshake checks. When the two must agree, set both.

## The rest of the proxy_ssl_ directives

All of them work in `http`, `server` and `location`:

| Directive | Default | Does |
| --- | --- | --- |
| `proxy_ssl_verify_depth number;` | `1` | (1.7.0) "Sets the verification depth in the proxied HTTPS server certificates chain." As with `ssl_verify_depth` in [the first lesson](client-certificates), OpenSSL 3 counts only the intermediate CAs: 1 allows a back end certificate issued through one intermediate, 0 only certificates the trusted CA signed itself |
| `proxy_ssl_crl file;` | none | (1.7.0) a file of revoked certificates (CRL) in PEM; [the last lesson](revocation-ocsp-and-ech) uses it |
| `proxy_ssl_protocols ...;` | `TLSv1.2 TLSv1.3` | the protocols offered to the back end; TLSv1.3 has been in the default since 1.23.4. An old back end that speaks only TLS 1.1 needs it, and the node's OpenSSL security level may refuse it anyway |
| `proxy_ssl_ciphers ciphers;` | `DEFAULT` | the TLS 1.2 ciphers offered, in OpenSSL's format; `openssl ciphers -v DEFAULT` lists them |
| `proxy_ssl_conf_command name value;` | none | (1.19.4) any OpenSSL configuration command for the connection to the back end, such as `proxy_ssl_conf_command Ciphersuites TLS_AES_256_GCM_SHA384;` for the TLS 1.3 suites or `proxy_ssl_conf_command Groups X25519MLKEM768:X25519;`; it needs OpenSSL 1.0.2 or later, and "Note that configuring OpenSSL directly might result in unexpected behavior." Several may be given; a level inherits them only when it has none of its own |
| `proxy_ssl_session_reuse on \| off;` | `on` | "Determines whether SSL sessions can be reused when working with the proxied server. If the errors “digest check failed” appear in the logs, try disabling session reuse." |

Two settings matter more for speed than any cipher. A **kept-alive connection** to the back end needs no handshake at all: since 1.29.7 an `upstream` group keeps idle connections by default, `keepalive 32 local` ([[upstreams-and-load-balancing]]), TLS ones included, while a bare `proxy_pass https://ADDRESS` gets no such cache. And **session reuse**, on by default, makes the handshakes that do happen short: nginx remembers a session for each back end server and resumes it on the next connection, which skips the certificate exchange. A resumed session keeps the verification result and the certificates of the handshake that made it.

The client certificate directives, `proxy_ssl_certificate`, `proxy_ssl_certificate_key`, `proxy_ssl_password_file` and `proxy_ssl_certificate_cache`, and the NGINX Plus-only `proxy_ssl_key_log`, are [the next lesson's](mtls-to-back-ends).

## TLS to TCP back ends: the stream proxy

The [stream proxy](https://nginx.org/en/docs/stream/ngx_stream_proxy_module.html) speaks TLS to its back end with `proxy_ssl on;`, and has the same family with the same meanings in `stream` and `server`: `proxy_ssl_verify`, `proxy_ssl_trusted_certificate`, `proxy_ssl_verify_depth`, `proxy_ssl_name`, `proxy_ssl_server_name`, `proxy_ssl_protocols`, `proxy_ssl_ciphers`, `proxy_ssl_conf_command`, `proxy_ssl_crl`, `proxy_ssl_session_reuse`, the client certificate ones, and, since 1.31.0, `proxy_ssl_alpn` for the protocols offered in ALPN. A plain TCP port in front, TLS behind:

```nginx
stream {
    server {
        listen 127.0.0.1:6379;
        proxy_pass 192.0.2.20:6380;
        proxy_ssl on;
        proxy_ssl_verify on;
        proxy_ssl_trusted_certificate /etc/nginx/tls/internal-ca.crt;
        proxy_ssl_name cache.internal;
        proxy_ssl_server_name on;
    }
}
```

A client on the machine talks plain TCP to 127.0.0.1:6379, and nginx carries it over verified TLS to a TLS-only service on another machine. The name `stream {}` blocks are outside `http {}`, so they go in `nginx.conf`, not in `conf.d`.

## The uwsgi_ssl_ and grpc_ssl_ twins

The gRPC module's `grpc_ssl_` directives, with `grpcs://`, were [[grpc-and-http2-backends]]'s. The uwsgi module has the same set for `uwsgi_pass suwsgi://ADDRESS;`, uwsgi over TLS (1.5.8), in `http`, `server` and `location`:

| Directive | Default | Since | Twin of |
| --- | --- | --- | --- |
| `uwsgi_ssl_verify` | `off` | 1.7.0 | `proxy_ssl_verify` |
| `uwsgi_ssl_trusted_certificate` | none | 1.7.0 | `proxy_ssl_trusted_certificate` |
| `uwsgi_ssl_verify_depth` | `1` | 1.7.0 | `proxy_ssl_verify_depth` |
| `uwsgi_ssl_name` | the host from `uwsgi_pass` | 1.7.0 | `proxy_ssl_name` |
| `uwsgi_ssl_server_name` | `off` | 1.7.0 | `proxy_ssl_server_name` |
| `uwsgi_ssl_crl` | none | 1.7.0 | `proxy_ssl_crl` |
| `uwsgi_ssl_protocols` | `TLSv1.2 TLSv1.3` | 1.5.8 | `proxy_ssl_protocols` |
| `uwsgi_ssl_ciphers` | `DEFAULT` | 1.5.8 | `proxy_ssl_ciphers` |
| `uwsgi_ssl_conf_command` | none | 1.19.4 | `proxy_ssl_conf_command` |
| `uwsgi_ssl_session_reuse` | `on` | 1.5.8 | `proxy_ssl_session_reuse` |
| `uwsgi_ssl_certificate` | none | 1.7.8 | `proxy_ssl_certificate` |
| `uwsgi_ssl_certificate_key` | none | 1.7.8 | `proxy_ssl_certificate_key` |
| `uwsgi_ssl_password_file` | none | 1.7.8 | `proxy_ssl_password_file` |
| `uwsgi_ssl_certificate_cache` | `off` | 1.27.4 | `proxy_ssl_certificate_cache` |
| `uwsgi_ssl_key_log` | none | 1.27.2, NGINX Plus only | `proxy_ssl_key_log` |

What you learn for one family works for the others; only the prefix and the scheme change.

```console runnable
$ sudo rm /etc/nginx/conf.d/tls-backends.conf; sudo nginx -s reload
```

```mistakes
- **`proxy_pass https://` and nothing else.** Encrypted, not verified: `proxy_ssl_verify` is off by default.
- **`proxy_ssl_verify on` without `proxy_ssl_trusted_certificate`.** `nginx -t` refuses it.
- **Trusting the system bundle for a private service.** Any public certificate for the name passes; trust your own CA.
- **Verifying through an upstream group without `proxy_ssl_name`.** The name checked is the group's; every request is a 502.
- **Thinking `proxy_set_header Host` changes the name checked.** That is `proxy_ssl_name`'s job.
- **Expecting SNI by default, or for an address.** `proxy_ssl_server_name` is off, and addresses are never sent.
- **Assuming every nginx verifies addresses.** Before 1.31.7 only DNS names were checked.
- **Reading a 502 as a dead back end.** A failed verification is a 502 too; the error log says which.
```

## Practice

```quiz
id: tb-default
question: "`proxy_pass https://192.0.2.5:8443;` and no other proxy_ssl_ line. What does nginx check about the back end's certificate?"
options:
  - "Its chain against the system's CAs"
  - "Its name only"
  - text: "Nothing: the connection is encrypted, but proxy_ssl_verify is off by default"
    correct: true
  - "That it is not self-signed"
explain: "Turn on proxy_ssl_verify and give proxy_ssl_trusted_certificate."
```

```quiz
id: tb-group
question: "`proxy_pass https://payments;` to `upstream payments { server 192.0.2.5:8443; }`, with verification on and the right CA. The certificate is for payments.internal. What happens?"
options:
  - "It works: the CA is right"
  - text: "502: the name checked is payments, the group's name"
    correct: true
  - "It works: nginx checks the address instead"
  - "nginx -t fails"
explain: "Add proxy_ssl_name payments.internal; and, for SNI, proxy_ssl_server_name on;."
```

```quiz
id: tb-ip
question: "nginx 1.31.8 with `proxy_pass https://127.0.0.1:8081;`, verification on, and a certificate whose SANs include `IP Address:127.0.0.1`. What happens?"
options:
  - text: "It passes: since 1.31.7 back end certificates can be verified by IP address"
    correct: true
  - "It fails: nginx checks only DNS names"
  - "It passes only with proxy_ssl_server_name on"
  - "It fails because SNI cannot carry an address"
explain: "Before 1.31.7 it failed with does not match \"127.0.0.1\", and the fix was a proxy_ssl_name the certificate has as a DNS name."
```

```quiz
id: tb-sni
question: "What does `proxy_ssl_server_name on;` do?"
options:
  - "Checks the name in the back end's certificate"
  - text: "Sends the name, proxy_ssl_name or the host of proxy_pass, in the TLS handshake as SNI"
    correct: true
  - "Sends the client's SNI unchanged"
  - "Sets the Host header"
explain: "Checking is proxy_ssl_verify's; the Host header is proxy_set_header's."
```

```quiz
id: tb-log
question: "Requests through nginx get 502, and the error log says `upstream SSL certificate verify error: (20:unable to get local issuer certificate) while SSL handshaking to upstream`. What is the likely cause?"
options:
  - "The back end is down"
  - "The name does not match"
  - text: "The back end's certificate is not signed by a CA in proxy_ssl_trusted_certificate (or its intermediate is missing)"
    correct: true
  - "proxy_ssl_server_name is off"
explain: "A name problem says does not match; a down back end says connect() failed."
```

```quiz
id: tb-host
question: "A back end serves many names on one address, each with its own certificate chosen by SNI. Which pair makes nginx ask for and check the name the client asked for?"
options:
  - "proxy_set_header Host $host; alone"
  - text: "proxy_ssl_name $host; and proxy_ssl_server_name on;"
    correct: true
  - "proxy_ssl_verify off;"
  - "proxy_ssl_name localhost;"
explain: "Add proxy_set_header Host $host; too if the back end routes by Host."
```

```quiz
id: tb-uwsgi
question: "Which pair turns on TLS with verification to a uwsgi back end?"
options:
  - "uwsgi_pass uwsgis://...; and uwsgi_ssl on;"
  - text: "uwsgi_pass suwsgi://...; and uwsgi_ssl_verify on; with uwsgi_ssl_trusted_certificate"
    correct: true
  - "proxy_pass https://...; and uwsgi_ssl_verify on;"
  - "uwsgi_ssl_server_name on; alone"
explain: "suwsgi:// is uwsgi over TLS; the uwsgi_ssl_ family mirrors proxy_ssl_."
```

```task
id: tb-verify-group
title: Verify the payments back ends
goal: |
  Two payments back ends run on TLS at 127.0.0.1:8081 and 8082, with a lab-CA certificate whose names are `localhost`, `backend.test`, 127.0.0.1 and `::1`. The setup writes `/etc/nginx/conf.d/payments.conf`: `shop.example.test` on port 80 passes everything to the group `payments_tls` over TLS, and nginx checks nothing about them.

  Make nginx verify the back ends against the lab CA, `/etc/nlab/ca/ca.crt`, check them against the name `backend.test`, and send that name as SNI. Requests must keep working through both back ends. Reload.
setup: |
  nlab backends --tls 2 > /dev/null
  sudo tee /etc/nginx/conf.d/payments.conf > /dev/null <<'EOF'
  upstream payments_tls {
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
  }

  server {
      listen 80;
      server_name shop.example.test;

      location / {
          proxy_pass https://payments_tls;
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "`proxy_ssl_verify on;` and `proxy_ssl_trusted_certificate /etc/nlab/ca/ca.crt;`."
  - "With only those two, every request is a 502: `grep '\\[error\\]' /var/log/nginx/error.log | tail -n 1` says which name nginx checked."
  - "`proxy_ssl_name backend.test;` and `proxy_ssl_server_name on;`."
checks:
  - name: the certificate is verified against the lab CA
    run: |
      sudo nginx -T 2>/dev/null | grep -E '^[[:space:]]*proxy_ssl_(verify|trusted_certificate)[[:space:]]' | sed 's/^[[:space:]]*//; s/[[:space:]]\{1,\}/ /g' | sort -u
    expect: |
      proxy_ssl_trusted_certificate /etc/nlab/ca/ca.crt;
      proxy_ssl_verify on;
    within: 30
  - name: the name is backend.test and is sent as SNI
    run: |
      n=$(sudo nginx -T 2>/dev/null | grep -Ec '^[[:space:]]*proxy_ssl_name[[:space:]]+backend\.test;'); s=$(sudo nginx -T 2>/dev/null | grep -Ec '^[[:space:]]*proxy_ssl_server_name[[:space:]]+on;'); echo "name lines: $n, sni lines: $s"
    expect: "name lines: 1, sni lines: 1"
  - name: requests reach both back ends
    run: |
      i=0; seen=""; while [ $i -lt 10 ]; do a=$(curl -sS -m 10 http://shop.example.test/ 2>&1 | jq -r .app 2>&1); case " $seen " in *" $a "*) ;; *) seen="$seen $a" ;; esac; i=$((i+1)); done; echo $seen | tr ' ' '\n' | sort | tr '\n' ' ' | sed 's/ $//'; echo
    expect: "app1 app2"
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/payments.conf > /dev/null <<'EOF'
  upstream payments_tls {
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
  }

  server {
      listen 80;
      server_name shop.example.test;

      location / {
          proxy_pass https://payments_tls;
          proxy_ssl_verify on;
          proxy_ssl_trusted_certificate /etc/nlab/ca/ca.crt;
          proxy_ssl_name backend.test;
          proxy_ssl_server_name on;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
