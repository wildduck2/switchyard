---
id: acme-module-in-depth
title: "The ACME module in depth"
summary: "The rest of the ACME module: which names a certificate gets and which it cannot (leading dots, regular expressions, wildcards), what nginx logs when the CA refuses a name or cannot reach the challenge, switching to tls-alpn-01 when port 80 is closed, several issuers with their own profiles, keys and state directories, and the issuer settings for other CAs: external account binding, preferred chains, the Common Name and verification. End with how the module retries, so a failure in the log tells you what happens next."
minutes: 45
objectives:
  - "Say which identifiers `acme_certificate` requests, from its arguments or from `server_name`, and why regular expressions and wildcards fail"
  - "Read the module's errors for a refused name, an unreachable challenge and a wildcard, and know which ones wait for a reload"
  - "Get a certificate over tls-alpn-01 with `challenge` when port 80 is closed"
  - "Run several issuers with their own `profile`, `state_path` and certificate keys (`key=`), and choose an `account_key`"
  - "Know `acme_shared_zone` sizing, `external_account_key`, `preferred_chain`, `common_name_in_csr` and `ssl_verify`"
  - "Predict when the module retries after a failure"
sources:
  - title: "nginx: Module ngx_http_acme_module"
    url: https://nginx.org/en/docs/http/ngx_http_acme_module.html
  - title: "nginx-acme on GitHub (README and source)"
    url: https://github.com/nginx/nginx-acme
  - title: "nginx-acme CHANGELOG"
    url: https://github.com/nginx/nginx-acme/blob/main/CHANGELOG.md
  - title: "nginx: Server names (leading-dot and wildcard names)"
    url: https://nginx.org/en/docs/http/server_names.html
  - title: "Pebble: wfe/wfe.go (blocklist, profiles, challenges per identifier)"
    url: https://github.com/letsencrypt/pebble/blob/main/wfe/wfe.go
  - title: "Let's Encrypt: Profiles"
    url: https://letsencrypt.org/docs/profiles/
  - title: "Let's Encrypt: Integration Guide (retry backoff)"
    url: https://letsencrypt.org/docs/integration-guide/
---

## Back to where the last lesson ended

Each lesson starts from the stock configuration, so load the module again, log at `info`, start Pebble, fetch its root, and define the issuer in a file of its own:

```sh runnable
sudo sed -i '1i load_module modules/ngx_http_acme_module.so;' /etc/nginx/nginx.conf
sudo sed -i 's|^error_log .*|error_log /var/log/nginx/error.log info;|' /etc/nginx/nginx.conf
nlab acme
mkdir -p ~/lab && curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o ~/lab/pebble-root.pem https://localhost:15000/roots/0
sudo tee /etc/nginx/conf.d/issuer.conf > /dev/null <<'EOF'
resolver 127.0.0.1:8053;

acme_issuer pebble {
    uri                     https://localhost:14000/dir;
    ssl_trusted_certificate /etc/nlab/pebble/pebble.minica.pem;
    contact                 admin@example.test;
    profile                 default;
    accept_terms_of_service;
}

acme_shared_zone zone=ngx_acme_shared:1M;
EOF
```

Each step is the one from [the previous lesson](acme-module-first-certificate). The servers go in their own files below, so the issuer can change without touching them.

## Which names a certificate gets

`acme_certificate issuer [identifier ...] [key=alg[:size]];`, context `server`, "Defines a certificate with the list of identifiers requested from issuer". With identifiers listed, those are the names. Without, "the identifiers will be taken from the server_name directive in the same server block", with a warning from the docs: "Not all values accepted in the server_name are valid certificate identifiers: regular expressions and wildcards are not supported."

What the module does with each kind of `server_name`:

- **An exact name** (`shop.example.test`): requested as is.
- **A leading dot** (`.example.test`): nginx's own matching treats it as `example.test` and `*.example.test` ([server names](https://nginx.org/en/docs/http/server_names.html)). The module requests `www.example.test` and `example.test` only.
- **A regular expression** (`~^(.+)\.example\.test$`): skipped, with a warning at `nginx -t`: `"acme_certificate": unsupported regular expression in server_name`.
- **A wildcard** (`*.example.test`): passed to the CA, which offers only DNS challenges for it; the order fails (below).
- **An IP address**: requested as an IP identifier, since 0.3.0. Let's Encrypt issues those only in its `shortlived` profile.

Try the leading dot:

```sh runnable
sudo tee /etc/nginx/conf.d/site.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name .example.test;

    acme_certificate pebble;

    ssl_certificate       $acme_certificate;
    ssl_certificate_key   $acme_certificate_key;
    ssl_certificate_cache max=2;

    default_type text/plain;
    return 200 "$host, leading dot\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until grep -q 'certificate issued.*order: "www\.example\.test-' /var/log/nginx/error.log || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; timeout 10 openssl s_client -connect example.test:443 -servername example.test < /dev/null 2>/dev/null | openssl x509 -noout -ext subjectAltName
X509v3 Subject Alternative Name: critical
    DNS:www.example.test, DNS:example.test

$ curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://example.test/ https://www.example.test/
example.test, leading dot
www.example.test, leading dot

$ curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://shop.example.test/
curl: (60) SSL: no alternative certificate subject name matches target hostname 'shop.example.test'
```
<!-- capture: the order of the two names in the certificate, and curl 8.18's wording of the name mismatch -->

- **The order is named after the first name**, `www.example.test-...`, which is why the loop waits for that.
- **`shop.example.test` reaches this server** (its name matches `.example.test` in nginx's routing) but not the certificate, which has two names. A server whose names come from `server_name` should list exact names.

## When the CA says no

Pebble refuses one name by policy, `blocked-domain.example`, as a real CA refuses names on its blocklists or names it may not issue for. Ask for it, and for a wildcard:

```sh runnable
sudo tee /etc/nginx/conf.d/failures.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name blocked-domain.example;
    acme_certificate pebble;
    ssl_certificate       $acme_certificate;
    ssl_certificate_key   $acme_certificate_key;
    return 200 "blocked\n";
}

server {
    listen 443 ssl;
    server_name *.shop.example.test;
    acme_certificate pebble;
    ssl_certificate       $acme_certificate;
    ssl_certificate_key   $acme_certificate_key;
    return 200 "wildcard\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until grep -q 'no supported challenges' /var/log/nginx/error.log || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; grep -E 'rejectedIdentifier|no supported challenges' /var/log/nginx/error.log
2026/11/16 10:31:02 [error] 3120#3120: urn:ietf:params:acme:error:rejectedIdentifier: Order included an identifier for which issuance is forbidden by policy: "blocked-domain.example" while updating certificate, acme issuer: "pebble", order: "blocked-domain.example-7d03b2c9e41f8a56"
2026/11/16 10:31:02 [warn] 3120#3120: no supported challenges while updating certificate, acme issuer: "pebble", order: "*.shop.example.test-c18e9a3f27d4b605"
```
<!-- capture: both lines as 0.4.2 writes them, their levels and the order hashes -->

- **`[error] ... rejectedIdentifier: ...`**: the CA's problem document, `type: detail`, as in [the second lesson](acme-and-pebble). An `error` means the module marked the order invalid: the request itself is wrong (a refused name, a profile the CA does not know, a bad CSR), so asking again cannot help. It stays invalid until the next reload.
- **`[warn] no supported challenges`**: Pebble offered only DNS challenges for `*.shop.example.test`, and the module does http-01 and tls-alpn-01. A `warn` means the module will try again later, which here cannot succeed either: remove wildcards from `server_name`, or get wildcard certificates with a DNS-capable client ([the next lesson](certbot-and-acme-sh)).

A server whose certificate never came cannot finish a handshake, because the variables are empty and there is no fallback:

```console runnable
$ curl -sS -m 10 --cacert ~/lab/pebble-root.pem --resolve blocked-domain.example:443:127.0.0.1 https://blocked-domain.example/
curl: (35) OpenSSL/3.5.3: error:0A000438:SSL routines::tlsv1 alert internal error

$ grep 'cannot load certificate' /var/log/nginx/error.log | tail -n 1
2026/11/16 10:31:40 [error] 3121#3121: *41 cannot load certificate "": BIO_new_file() failed (SSL: error:80000002:system library::No such file or directory:calling fopen(, r) error:10000080:BIO routines::no such file) while SSL handshaking, client: 127.0.0.1, server: 0.0.0.0:443
```
<!-- capture: curl's error 35 text with the node's OpenSSL, and the line nginx logs for the empty variable (its wording here is a guess) -->

- **`--resolve NAME:443:127.0.0.1`**: connect to 127.0.0.1 for this name, which is not in `/etc/hosts`.
- **`tlsv1 alert internal error`**: nginx's certificate callback failed and it aborted the handshake. The variable was empty, so nginx tried to load a certificate named `""`, and its log says so. Every client of that server gets this until a certificate exists, which is why a new name in production goes live only after its certificate is issued.

Put the failures away before going on:

```console runnable
$ sudo rm /etc/nginx/conf.d/failures.conf && sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

## Port 80 closed: tls-alpn-01

Some servers do not listen on port 80 at all. Remove the stock server, which is the only one on 80, and ask for one more certificate:

```sh runnable
sudo rm /etc/nginx/conf.d/default.conf
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name static.example.test;
    acme_certificate pebble;
    ssl_certificate       $acme_certificate;
    ssl_certificate_key   $acme_certificate_key;
    default_type text/plain;
    return 200 "static without port 80\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until grep -q 'order: "static\.example\.test-' /var/log/nginx/error.log || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; grep 'order: "static' /var/log/nginx/error.log
2026/11/16 10:33:40 [warn] 3301#3301: urn:ietf:params:acme:error:connection: Get "http://static.example.test:80/.well-known/acme-challenge/mN4b0lV0sWJb6c3T8m6q1f2K1aEo5i0tWb9YH3dXk7s": dial tcp 127.0.0.1:80: connect: connection refused while updating certificate, acme issuer: "pebble", order: "static.example.test-1e6b85a0f3c2d947"
```
<!-- capture: Pebble's connection problem text as the module logs it -->

The challenge failed with `connection`: Pebble's validator found nothing on port 80. That is a `warn`, so the module retries on its own, after about a minute, then ten, then a hundred, then once a day, the backoff the Let's Encrypt [integration guide](https://letsencrypt.org/docs/integration-guide/) asks of clients. It would keep failing. Switch the issuer to tls-alpn-01 instead:

```sh runnable
sudo tee /etc/nginx/conf.d/issuer.conf > /dev/null <<'EOF'
resolver 127.0.0.1:8053;

acme_issuer pebble {
    uri                     https://localhost:14000/dir;
    ssl_trusted_certificate /etc/nlab/pebble/pebble.minica.pem;
    contact                 admin@example.test;
    profile                 default;
    challenge               tls-alpn-01;
    accept_terms_of_service;
}

acme_shared_zone zone=ngx_acme_shared:1M;
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until grep -q 'certificate issued.*order: "static\.example\.test-' /var/log/nginx/error.log || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done; curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://static.example.test/
static without port 80

$ ss -Hltn '( sport = :80 )' | wc -l
0
```

- **`challenge tls-alpn-01;`**: "Specifies the ACME challenge type to be used for the issuer", since 0.2.0. Values `http-01` (the default) and `tls-alpn-01`, or `http` and `tls-alpn`: "ACME challenges are versioned. If an unversioned name is specified, the module automatically selects the latest implemented version." It is an issuer setting, so it applies to every certificate from that issuer; to mix challenges, define two issuers.
- **The reload retried at once.** On a reload, a certificate that is not ready forgets its failure and is requested again immediately, because a configuration change may have fixed it. Certificates that are ready keep their schedule.
- **`ss -Hltn '( sport = :80 )'`**: listening TCP sockets on port 80, without the header; none.

How it worked: Pebble connected to port 443 offering only the ALPN protocol `acme-tls/1`. The module watches the ClientHello on every TLS listener nginx has, and when it sees `acme-tls/1` for a name it has a challenge for, it answers with the challenge certificate before nginx's own server selection runs. That is why it works before the server has any certificate, and why it needs nginx to be what terminates TLS on 443, not a balancer in front of it. The module needs OpenSSL (or BoringSSL) for this; it is not available with LibreSSL.

## Several issuers: profiles, state paths and keys

One issuer is one account at one CA with one set of settings. A second issuer can use the same CA with other settings. Add one that asks for Pebble's 6-day profile and keeps its state elsewhere, and a server that wants an RSA key from it:

```sh runnable
sudo tee /etc/nginx/conf.d/short.conf > /dev/null <<'EOF'
acme_issuer pebble-short {
    uri                     https://localhost:14000/dir;
    ssl_trusted_certificate /etc/nlab/pebble/pebble.minica.pem;
    challenge               tls-alpn-01;
    profile                 shortlived require;
    state_path              /var/cache/nginx/acme-short;
    accept_terms_of_service;
}

server {
    listen 443 ssl;
    server_name api.example.test;
    acme_certificate pebble-short key=rsa:2048;
    ssl_certificate       $acme_certificate;
    ssl_certificate_key   $acme_certificate_key;
    default_type text/plain;
    return 200 "api, short-lived RSA\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until grep -q 'certificate issued.*acme issuer: "pebble-short"' /var/log/nginx/error.log || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done; grep 'acme issuer: "pebble-short"' /var/log/nginx/error.log
2026/11/16 10:36:12 [info] 3402#3402: account "https://localhost:14000/my-account/2" created, acme issuer: "pebble-short", order: "api.example.test-5a0c7e19b3d2f864"
2026/11/16 10:36:13 [info] 3402#3402: certificate issued, renewal scheduled at 2026-11-19T09:12:51Z, acme issuer: "pebble-short", order: "api.example.test-5a0c7e19b3d2f864"
2026/11/16 10:36:13 [info] 3402#3402: CA suggested renewal window: 2026-11-19T10:36:11Z..2026-11-21T10:36:11Z, acme issuer: "pebble-short", order: "api.example.test-5a0c7e19b3d2f864", identifier: "Hn2Q5xW8r0b1kq3zJ7m9VfC4tYs.Ab3dE5fG7hI9jK1lM3nO5pQ"
```
<!-- capture: the account number, the schedule (about three days after issuance: half of a six-day lifetime) and Pebble's ARI window for a six-day certificate -->

```console runnable
$ timeout 10 openssl s_client -connect api.example.test:443 -servername api.example.test < /dev/null 2>/dev/null | openssl x509 -noout -dates
notBefore=Nov 16 10:36:12 2026 GMT
notAfter=Nov 22 10:36:11 2026 GMT

$ timeout 10 openssl s_client -connect api.example.test:443 -servername api.example.test < /dev/null 2>/dev/null | openssl x509 -noout -pubkey | openssl pkey -pubin -noout -text | head -n 1
Public-Key: (2048 bit)

$ sudo ls /var/cache/nginx/acme-short/
account.key
account.url
api.example.test-5a0c7e19b3d2f864.crt
api.example.test-5a0c7e19b3d2f864.key
```
<!-- capture: the dates (six days less a second) and the file names -->

- **A second account**: `my-account/2`. Each issuer has its own account key, so two issuers on one CA are two accounts.
- **`profile shortlived require;`**: "Requests the certificate profile name from the ACME server", since 0.3.0. Without `require`, a profile the CA does not list in its directory is dropped with a notice, `acme profile "NAME" is not supported by the server`, and the order goes out without one. With `require` it is sent anyway, and "The require parameter will cause certificate renewals to fail if the server does not support the specified profile": Pebble answers `invalidProfile`, `Order includes unrecognized profile name "NAME"`, which is an `error` that waits for a reload. Use `require` when a certificate from another profile would be wrong for you, for example IP certificates that only `shortlived` allows.
- **Six days, renewed after three**: for certificates of 10 days or less the module renews at half the lifetime (since 0.4.0), not at two thirds.
- **`state_path /var/cache/nginx/acme-short;`**: "a directory for storing the module data that can be persisted across restarts", here an absolute path. `state_path off;` (since 0.2.0) "disables storing the account information and issued certificates on disk": everything then lives in shared memory only, and a restart (a reload keeps the zone) means a new account and new certificates. The docs' reason to keep it: it can "avoid hitting request rate limits on the ACME server". Before 0.2.0 there was no state directory unless you set one.
- **`key=rsa:2048`**: the type of the certificate's private key, "ecdsa:256 (default), ecdsa:384, ecdsa:521, rsa:2048, rsa:3072, rsa:4096". ECDSA P-256 is smaller and faster; RSA is for old clients. The key type is part of the order name, so changing it means a new order, a new certificate and new files. To serve both, put two `acme_certificate` lines in different servers, or use the variables in a server with two `ssl_certificate` pairs ([[tls-in-nginx]]) and two orders.
- **`openssl pkey -pubin -noout -text`**: print the public key's details; the first line gives its size.

### The account key

`account_key alg[:size] | file;` sets the key that signs every ACME request: `ecdsa:256`, `ecdsa:384` or `ecdsa:521` ("for ES256, ES384, or ES512 JSON Web Signature algorithms"), `rsa:2048`, `rsa:3072` or `rsa:4096` ("for RS256"), or a file holding such a key. Without it the module makes one and keeps it in the state directory. "The generated account keys are preserved across reloads, but will be lost on restart unless state_path is configured." The CA knows an account by its key: a new key is a new account, and an account that has been issuing for years is worth keeping (some CAs grant rate-limit overrides per account). A file of your own looks like this:

```nginx
acme_issuer letsencrypt {
    uri          https://acme-v02.api.letsencrypt.org/directory;
    account_key  /etc/nginx/acme/letsencrypt-account.key;
    contact      mailto:hostmaster@example.com;
    accept_terms_of_service;
}
```

The master reads the file as root at start and at each reload, so it can stay mode 600, owned by root.

## The shared zone

`acme_shared_zone zone=name:size;`, context `http`, default `zone=ngx_acme_shared:256k`: "The shared memory zone will be used to store the issued certificates, keys and challenge data for all the configured certificate issuers." The default holds "approximately 50 ECDSA prime256v1 keys or 35 RSA 2048 keys". The zone is shared by all issuers and is the only place workers find certificates, so size it by the number of certificates nginx manages, counting an RSA 2048 certificate as about one and a half ECDSA ones (50 against 35), with room to spare. Memory is cheap next to a certificate that cannot be stored: the lessons in this module use `1M`, as the docs' example does.

## Other issuer settings

Four more directives, all inside `acme_issuer`, mostly for CAs other than Let's Encrypt:

- **`external_account_key kid file;`** (since 0.2.0): External Account Binding (EAB). CAs that tie an ACME account to an account in their own system hand you a key identifier and a MAC key; the module signs the new account request with them. The file holds the key "encoded in base64url"; `data:KEY` puts it in the configuration instead. Such a CA sets `externalAccountRequired: true` in its directory, and without the key the module logs `external account key required`.
- **`preferred_chain name;`** (since 0.3.0): when the CA offers several chains for the same certificate, "prefer the chain with the topmost certificate issued from the Subject Common Name name. If there are no matches, the default chain will be used." For a CA moving to a new root, this picks the chain your clients trust.
- **`common_name_in_csr on | off;`** (since 0.4.0, default `off`): put the first name in the CSR's subject, as versions before 0.4.0 always did. "Enabling this option may result in rejected certificate requests." The CA decides what the certificate says: Pebble ignores the CSR's subject, and Let's Encrypt's newer profiles leave the Common Name out.
- **`ssl_verify on | off;`** (default `on`): "Enables or disables verification of the ACME server certificate." Turning it off lets anyone between nginx and the CA impersonate the CA and read the account's requests. For a private CA, give `ssl_trusted_certificate` instead.

## How the module retries

What the log says, and what happens next:

| In the log | Level | Next attempt |
| --- | --- | --- |
| `certificate issued, renewal scheduled at T` | info | at `T`, or earlier if the CA's renewal window says so |
| a problem the CA would give again: `rejectedIdentifier`, `invalidProfile`, `badCSR`, `caa`, `malformed` | error | none until the next reload |
| an account the CA refuses: `userActionRequired` (terms not accepted), `invalidContact`, `unsupportedContact`, `externalAccountRequired` | error, "while creating account" | none for that issuer until the next reload |
| anything else: `connection`, `unauthorized` (wrong answer at the challenge URL), `no supported challenges`, a TLS or DNS error reaching the CA | warn | after about 1, 10 and 100 minutes, then daily, each with some jitter |
| `rateLimited` | warn | when the CA's `Retry-After` says |

The main loop also wakes at least once a day and never more often than every 30 seconds. A reload starts every failed or invalid certificate again at once, and a certificate loaded from the state directory at a cold start is checked against the CA's renewal information right away.

```mistakes
- **A leading-dot `server_name` and a certificate for every subdomain.** `.example.test` routes all subdomains to the server, but the module asks only for `www.example.test` and `example.test`.
- **Wildcards with the module.** It has no dns-01; the order fails with `no supported challenges`.
- **Closing port 80 with http-01 left as the challenge.** The order retries forever with `connection` errors; use `challenge tls-alpn-01` or open port 80.
- **tls-alpn-01 behind a TLS-terminating balancer.** The balancer, not nginx, receives the `acme-tls/1` handshake.
- **`state_path off` on a server that restarts.** Every restart is a new account and new certificates, against the CA's rate limits.
- **`ssl_verify off` to get past a private CA.** Give the CA's root with `ssl_trusted_certificate`.
- **Changing `key=` or the names and expecting the old files to be reused.** Both are part of the order's identity: a new order is requested.
```

## Practice

```quiz
id: amd-leading-dot
question: "A server has `server_name .shop.test;` and `acme_certificate le;`. Which names does the certificate cover?"
options:
  - "`shop.test` and every subdomain"
  - text: "`www.shop.test` and `shop.test`"
    correct: true
  - "Only `shop.test`"
  - "None; the module refuses leading dots"
explain: "The module turns a leading dot into the name with and without `www.`. nginx's routing still sends every subdomain to the server."
```

```quiz
id: amd-error-or-warn
question: "The log shows `[error] ... urn:ietf:params:acme:error:rejectedIdentifier: ...`. When will the module try that certificate again?"
options:
  - "In about a minute"
  - "In 24 hours"
  - text: "Not until the next reload: the CA would refuse the same order again"
    correct: true
  - "At the next handshake"
explain: "Errors in the order itself mark it invalid. `warn`-level failures back off and retry on their own."
```

```quiz
id: amd-alpn
question: "Port 80 is closed by a firewall, and nginx terminates TLS on 443 itself. What makes the module's issuance work?"
options:
  - "`acme_certificate le key=rsa:2048;`"
  - text: "`challenge tls-alpn-01;` in the `acme_issuer` block"
    correct: true
  - "`listen 80;` in the TLS server"
  - "`ssl_verify off;`"
explain: "tls-alpn-01 runs on port 443, inside a handshake that negotiates `acme-tls/1`, which the module answers on any TLS listener."
```

```quiz
id: amd-require
question: "An issuer has `profile tlsserver;` and the CA's directory does not list `tlsserver`. What happens?"
options:
  - "The configuration test fails"
  - text: "The module logs a notice and orders without a profile, so the CA's default applies"
    correct: true
  - "The order fails with `invalidProfile`"
  - "The module retries every minute"
explain: "Only `profile tlsserver require;` sends the name anyway, and then the CA's `invalidProfile` error stops the certificate until a reload."
```

```quiz
id: amd-key-change
question: "You change `acme_certificate le;` to `acme_certificate le key=rsa:2048;` and reload. What does the module do?"
options:
  - "Converts the existing key"
  - "Nothing until the current certificate is due"
  - text: "Requests a new certificate: the key type is part of the order's identity, so it is a new order with new files"
    correct: true
  - "Refuses the reload"
explain: "The order name is the first name plus a hash of the names and the key type."
```

```quiz
id: amd-state-off
question: "What does `state_path off;` cost?"
options:
  - "Nothing; the shared zone keeps everything"
  - text: "After a restart the account key and certificates are gone, so nginx registers a new account and asks for every certificate again"
    correct: true
  - "Certificates are no longer renewed"
  - "The module stops logging"
explain: "A reload keeps the shared zone, a restart does not. The state directory is what lets a restart skip the CA."
```

```task
id: amd-alpn-task
title: A short-lived RSA certificate over tls-alpn-01
goal: |
  Start from a clean `conf.d`: remove every file in `/etc/nginx/conf.d/` (port 80 then has no listener), and write `/etc/nginx/conf.d/alpn.conf`. In it, define an issuer named `pebble-alpn` for Pebble that uses tls-alpn-01 and asks for the `shortlived` profile, and a server for `static.example.test` that gets an RSA 2048 certificate from it and answers `static over tls-alpn`. Pebble is running (the setup starts it if needed); load the module if it is not loaded.
hints:
  - "`sudo rm -f /etc/nginx/conf.d/*.conf` empties the directory."
  - "In the issuer: `challenge tls-alpn-01;` and `profile shortlived;`, besides `uri`, `ssl_trusted_certificate` and `accept_terms_of_service`. The file also needs `resolver 127.0.0.1:8053;`."
  - "`acme_certificate pebble-alpn key=rsa:2048;`"
setup: |
  curl -sS -m 5 -o /dev/null --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:14000/dir 2>/dev/null || nlab acme > /dev/null 2>&1
  mkdir -p /home/learner/lab
checks:
  - name: Nothing listens on port 80
    run: ss -Hltn '( sport = :80 )' | grep -q . && echo "port 80 has a listener" || echo closed
    expect: "closed"
  - name: https://static.example.test/ answers with a certificate from Pebble's current root
    run: |
      r=$(mktemp); curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o $r https://localhost:15000/roots/0 2>&1; curl -sS -m 10 --cacert $r https://static.example.test/ 2>&1; rm -f $r
    expect: "static over tls-alpn"
    within: 90
  - name: It is a six-day certificate (the shortlived profile)
    run: |
      c=$(timeout 10 openssl s_client -connect static.example.test:443 -servername static.example.test < /dev/null 2>/dev/null | openssl x509 -noout -startdate -enddate 2>&1); python3 -c 'import ssl, sys; d = dict(l.split("=", 1) for l in sys.argv[1].splitlines() if "=" in l); print(round((ssl.cert_time_to_seconds(d["notAfter"]) - ssl.cert_time_to_seconds(d["notBefore"])) / 86400))' "$c" 2>&1
    expect: "6"
  - name: Its key is RSA 2048
    run: timeout 10 openssl s_client -connect static.example.test:443 -servername static.example.test < /dev/null 2>/dev/null | openssl x509 -noout -pubkey 2>&1 | openssl pkey -pubin -noout -text 2>&1 | head -n 1
    expect: "Public-Key: (2048 bit)"
  - name: The issuer pebble-alpn keeps it in its state directory
    run: sudo sh -c 'ls /var/cache/nginx/acme_pebble-alpn/' 2>&1 | grep -q '^static\.example\.test-.*\.crt$' && echo stored || echo "not in /var/cache/nginx/acme_pebble-alpn"
    expect: "stored"
solution: |
  grep -q ngx_http_acme_module /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_acme_module.so;' /etc/nginx/nginx.conf
  sudo rm -f /etc/nginx/conf.d/*.conf
  sudo tee /etc/nginx/conf.d/alpn.conf > /dev/null <<'EOF'
  resolver 127.0.0.1:8053;

  acme_issuer pebble-alpn {
      uri                     https://localhost:14000/dir;
      ssl_trusted_certificate /etc/nlab/pebble/pebble.minica.pem;
      challenge               tls-alpn-01;
      profile                 shortlived;
      accept_terms_of_service;
  }

  server {
      listen 443 ssl;
      server_name static.example.test;
      acme_certificate pebble-alpn key=rsa:2048;
      ssl_certificate       $acme_certificate;
      ssl_certificate_key   $acme_certificate_key;
      default_type text/plain;
      return 200 "static over tls-alpn\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: amd-fix
title: Read the log and fix the issuer
goal: |
  The setup replaced everything in `/etc/nginx/conf.d/` with `fix.conf`: an issuer `lab-ca` for Pebble, a port-80 server that redirects to HTTPS, and a TLS server for `shop.example.test` that should answer `shop fixed`. No certificate arrives. Find out why in nginx's error log, fix `fix.conf` without turning off verification of the CA's certificate, and reload.
hints:
  - "`grep 'lab-ca' /var/log/nginx/error.log` shows what the module tried."
  - "Pebble's API certificate is signed by `/etc/nlab/pebble/pebble.minica.pem`, which is not in the system store."
  - "The port-80 redirect does not get in the way: the module answers the challenge before `return` runs."
setup: |
  curl -sS -m 5 -o /dev/null --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:14000/dir 2>/dev/null || nlab acme > /dev/null 2>&1
  grep -q ngx_http_acme_module /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_acme_module.so;' /etc/nginx/nginx.conf
  sudo find /etc/nginx/conf.d -name '*.conf' ! -name fix.conf -delete
  sudo tee /etc/nginx/conf.d/fix.conf > /dev/null <<'EOF'
  resolver 127.0.0.1:8053;

  acme_issuer lab-ca {
      uri         https://localhost:14000/dir;
      profile     default;
      accept_terms_of_service;
  }

  server {
      listen 80;
      server_name shop.example.test;
      return 301 https://$host$request_uri;
  }

  server {
      listen 443 ssl;
      server_name shop.example.test;

      acme_certificate lab-ca;

      ssl_certificate       $acme_certificate;
      ssl_certificate_key   $acme_certificate_key;

      default_type text/plain;
      return 200 "shop fixed\n";
  }
  EOF
  sudo nginx -t > /dev/null 2>&1 && sudo nginx -s reload > /dev/null 2>&1
  true
checks:
  - name: https://shop.example.test/ answers with a certificate from Pebble's current root
    run: |
      r=$(mktemp); curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o $r https://localhost:15000/roots/0 2>&1; curl -sS -m 10 --cacert $r https://shop.example.test/ 2>&1; rm -f $r
    expect: "shop fixed"
    within: 90
  - name: The issuer still verifies the CA's certificate
    run: sudo nginx -T 2>/dev/null | grep -Eq '^[[:space:]]*ssl_verify[[:space:]]+off' && echo "ssl_verify is off" || echo verifying
    expect: "verifying"
  - name: Port 80 still redirects to HTTPS
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' http://shop.example.test/x 2>&1
    expect: "301 https://shop.example.test/x"
solution: |
  sudo sed -i 's|^    uri .*|&\n    ssl_trusted_certificate /etc/nlab/pebble/pebble.minica.pem;|' /etc/nginx/conf.d/fix.conf
  sudo nginx -t && sudo nginx -s reload
```
