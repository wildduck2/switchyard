---
id: acme-module-first-certificate
title: "nginx's ACME module: a first certificate"
summary: "Since 2025, nginx can get its own certificates. ngx_http_acme_module, packaged as nginx-module-acme, runs an ACME client inside nginx: you name a CA with acme_issuer, ask for a certificate with acme_certificate, and serve it through the $acme_certificate and $acme_certificate_key variables. Load the module, point it at Pebble, watch it answer the http-01 challenge and log the issuance, check what it served, and find where it keeps its keys."
minutes: 45
objectives:
  - "Load `ngx_http_acme_module` from the `nginx-module-acme` package and say why the line goes at the top of nginx.conf"
  - "Give the module a `resolver` and an issuer with `uri`, `ssl_trusted_certificate`, `contact` and `accept_terms_of_service`"
  - "Request a certificate with `acme_certificate` and serve it with `$acme_certificate`, `$acme_certificate_key` and `ssl_certificate_cache`"
  - "Follow an issuance in nginx's error log, nginx's access log and Pebble's log, and verify the served chain against Pebble's root"
  - "Say which worker runs the client, what the variables hold, and what the state directory under `/var/cache/nginx` contains"
sources:
  - title: "nginx: Module ngx_http_acme_module"
    url: https://nginx.org/en/docs/http/ngx_http_acme_module.html
  - title: "nginx-acme on GitHub (README and source)"
    url: https://github.com/nginx/nginx-acme
  - title: "nginx-acme CHANGELOG"
    url: https://github.com/nginx/nginx-acme/blob/main/CHANGELOG.md
  - title: "nginx: ngx_http_ssl_module (ssl_certificate with variables, ssl_certificate_cache)"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html
  - title: "nginx: ngx_http_core_module (resolver)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html
  - title: "Pebble README"
    url: https://github.com/letsencrypt/pebble
---

## An ACME client inside nginx

For most of nginx's life, certificates came from outside: certbot or acme.sh got them, wrote files, and reloaded nginx ([the fifth lesson](certbot-and-acme-sh)). In August 2025 nginx released its own client, [nginx-acme](https://github.com/nginx/nginx-acme), a module written in Rust on the ngx-rust bindings. Its reference is https://nginx.org/en/docs/http/ngx_http_acme_module.html, which says it "implements the automatic certificate management (ACMEv2) protocol", and that it ships as the "prebuilt nginx-module-acme package" and for NGINX Plus as `nginx-plus-module-acme` "since 1.29.0". It is the same module in both; nothing about it is Plus-only.

What it does, and what it does not:

- **Challenges**: http-01 and, since its 0.2.0, tls-alpn-01. No dns-01, so **no wildcard certificates**.
- **State**: the account key, certificates and keys live in a shared memory zone, and since 0.2.0 in a state directory on disk too, so a restart does not ask the CA again.
- **Renewal**: on its own schedule, with ACME Renewal Information when the CA offers it (since 0.4.0). No cron job, no reload: the next handshake gets the new certificate.

The lab has version 0.4.2 installed, built for nginx 1.31.8, but not loaded:

```console runnable
$ dpkg-query -W nginx-module-acme
nginx-module-acme	1.31.8+0.4.2-1~resolute

$ ls /etc/nginx/modules/ | grep acme
ngx_http_acme_module.so
```
<!-- capture: the package version string -->

- **`dpkg-query -W PACKAGE`**: the installed version. `1.31.8+0.4.2` is the nginx version it was built for, then the module's own.
- **`/etc/nginx/modules`** links to `/usr/lib/nginx/modules`, where nginx.org's packages put their dynamic modules.

## Step 1: load the module

```console runnable
$ sudo sed -i '1i load_module modules/ngx_http_acme_module.so;' /etc/nginx/nginx.conf

$ head -n 3 /etc/nginx/nginx.conf
load_module modules/ngx_http_acme_module.so;

user  nginx;
```
<!-- capture: the stock nginx.conf's first lines (nginx.org's starts with an empty line) -->

- **`load_module`** is allowed only in the main context, before the `events` and `http` blocks that use the module's directives. **`sed -i '1i TEXT'`** inserts the line above line 1, the one place it is sure to come first.
- **`modules/...so`**: a relative path is taken from nginx's prefix, `/etc/nginx`.

The module's useful messages ("account created", "certificate issued") are logged at `info`, and the stock `error_log` stops at `notice`. Lower it for this lesson:

```console runnable
$ sudo sed -i 's|^error_log .*|error_log /var/log/nginx/error.log info;|' /etc/nginx/nginx.conf

$ grep '^error_log' /etc/nginx/nginx.conf
error_log /var/log/nginx/error.log info;
```

`info` also logs ordinary client events (a client closing a keep-alive connection, for one), so on a busy server you would go back to `notice` once issuance works. Failures are logged at `warn` and `error`, which `notice` keeps.

## Step 2: a CA to talk to

Start Pebble and its DNS, as in [the previous lesson](acme-and-pebble):

```console runnable
$ nlab acme
pebble: directory https://localhost:14000/dir (API certificate's root /etc/nlab/pebble/pebble.minica.pem), DNS on 127.0.0.1:8053, roots at https://localhost:15000/roots/0
```
<!-- capture: nlab acme's output on a fresh lesson (with or without the challtestsrv line) -->

## Step 3: the configuration

```sh runnable
sudo tee /etc/nginx/conf.d/acme.conf > /dev/null <<'EOF'
resolver 127.0.0.1:8053;

acme_issuer pebble {
    uri                     https://localhost:14000/dir;
    ssl_trusted_certificate /etc/nlab/pebble/pebble.minica.pem;
    contact                 admin@example.test;
    profile                 default;
    accept_terms_of_service;
}

acme_shared_zone zone=ngx_acme_shared:1M;

server {
    listen 443 ssl;
    server_name shop.example.test;

    acme_certificate pebble;

    ssl_certificate       $acme_certificate;
    ssl_certificate_key   $acme_certificate_key;
    ssl_certificate_cache max=2;

    default_type text/plain;
    return 200 "shop over ACME\n";
}
EOF
```

Line by line:

- **`resolver 127.0.0.1:8053;`**: the module looks up the CA's host name with nginx's own resolver, which never reads `/etc/hosts`. It must be set at the `http` level (a file in `conf.d` is included there); without it, `nginx -t` stops (see the mistakes below). In the lab, the DNS on 8053 that `nlab acme` started answers 127.0.0.1 for every name, `localhost` included. On a real server this is a resolver you trust, such as a local caching one.
- **`acme_issuer pebble { ... }`**: an issuer, a CA and an account on it, named `pebble`. Context `http`. You may define several and pick one per certificate.
- **`uri https://localhost:14000/dir;`**: the CA's directory URL. "This directive is mandatory." For Let's Encrypt it is `https://acme-v02.api.letsencrypt.org/directory`, and its staging CA is `https://acme-staging-v02.api.letsencrypt.org/directory`.
- **`ssl_trusted_certificate FILE;`**: the CAs that may sign the ACME server's own certificate, "used to verify the certificate of the ACME server". Pebble's API certificate is signed by `pebble.minica.pem`, which is not in the system store. For a public CA you leave it out and the module uses OpenSSL's default store.
- **`contact admin@example.test;`**: a URL the CA may use about the account; "The mailto: scheme will be used unless specified explicitly". Optional.
- **`profile default;`**: ask for Pebble's 90-day profile. Pebble picks a profile at random when the order names none, so the lab always names one; [the next lesson](acme-module-in-depth) covers profiles.
- **`accept_terms_of_service;`**: agree to the CA's terms when creating the account. Let's Encrypt and Pebble refuse an account without it.
- **`acme_shared_zone zone=ngx_acme_shared:1M;`**: the shared memory that holds the certificates, keys and pending challenge answers for all issuers. Context `http`. The default, `zone=ngx_acme_shared:256k`, holds "approximately 50 ECDSA prime256v1 keys or 35 RSA 2048 keys"; 1M is room to spare.
- **`acme_certificate pebble;`**: in a `server`, ask issuer `pebble` for a certificate. With no names after the issuer, the names come from `server_name`, here `shop.example.test`.
- **`ssl_certificate $acme_certificate;`** and **`ssl_certificate_key $acme_certificate_key;`**: the module's variables, "valid in the server block with the acme_certificate directive". A certificate named by a variable is loaded per handshake ([[tls-in-nginx]]), which is how a renewed certificate reaches clients without a reload.
- **`ssl_certificate_cache max=2;`** (since 1.27.4, [[tls-in-nginx]]): keep the parsed certificate and key between handshakes instead of parsing PEM every time; the docs' example comment says "do not parse the certificate on each request". `max=2` is the certificate and the key. For a `data:` value the cache entry is keyed by the value itself, so a renewed certificate is a new entry and is served at once.

There is no port-80 server in the file. The http-01 answer does not need one of its own: the module answers `GET /.well-known/acme-challenge/TOKEN` on every server, early in the request (the post-read phase), before any `location` is chosen. The stock `default.conf` listens on 80, so it will answer for `shop.example.test`. The docs' example adds a port-80 server with the comment "listener on port 80 is required to process ACME HTTP-01 challenges": what matters is that something in nginx listens on 80.

## Step 4: reload and watch

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until grep -q 'certificate issued' /var/log/nginx/error.log || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; grep 'acme issuer' /var/log/nginx/error.log
2026/11/16 10:10:00 [info] 2481#2481: account "https://localhost:14000/my-account/1" created, acme issuer: "pebble", order: "shop.example.test-9f3c51e0b2a7d684"
2026/11/16 10:10:02 [info] 2481#2481: certificate issued, renewal scheduled at 2027-01-15T02:41:19Z, acme issuer: "pebble", order: "shop.example.test-9f3c51e0b2a7d684"
2026/11/16 10:10:02 [info] 2481#2481: CA suggested renewal window: 2027-01-14T10:09:59Z..2027-01-16T10:09:59Z, acme issuer: "pebble", order: "shop.example.test-9f3c51e0b2a7d684", identifier: "q9Vn3n2s7mZq8dZp3s6Yc1lJb0c.AQIDBAUGBwgJCgsMDQ4PEA"
```
<!-- capture: the three lines as 0.4.2 writes them, the order name's hash, the dates (90-day profile: the module's own schedule near day 60, Pebble's ARI window around two thirds of the lifetime) and the identifier -->

- **The loop** waits up to 60 seconds for the issuance line, then prints every line that names an issuer. Issuance against Pebble takes a second or two.
- **`account "URL" created`**: the first `newAccount`. The account URL is saved in the state directory, so a restart finds the account instead of making another.
- **`order: "shop.example.test-9f3c..."`**: how the module names this certificate: its first name, then a hash of the names and the key type. Change either and it is a new order, with new files.
- **`certificate issued, renewal scheduled at ...`**: the certificate is in the shared zone and on disk. Without other information the module renews at about two thirds of the lifetime (half for certificates of 10 days or less), the rule the Let's Encrypt integration guide gives.
- **`CA suggested renewal window: START..END`**: right after issuance the module asked the CA's `renewalInfo` endpoint (ARI, RFC 9773) when to renew, and the CA's answer now wins. **`identifier`** is the certificate's ARI name, the base64url authority key identifier and serial number joined by a dot. [The last lesson](renewal-and-lets-encrypt-changes) moves this window on purpose.
- **`2481#2481`**: the process and thread. All the lines come from one worker: the client runs only in worker 0 (or the single process), so several workers never ask for the same certificate.

The two other sides of the same exchange:

```console runnable
$ grep acme-challenge /var/log/nginx/access.log
127.0.0.1 - - [16/Nov/2026:10:10:01 +0000] "GET /.well-known/acme-challenge/iTb3NX6Q2l7Lw1k3cS9yYV0iZrO8tFQ4mJm2x5bKpDQ HTTP/1.1" 200 87 "-" "LetsEncrypt-Pebble-VA (linux; amd64)" "-"

$ grep 'Attempting to validate' /var/lib/nlab/log/pebble.log
Pebble 2026/11/16 10:10:01 Attempting to validate w/ HTTP: http://shop.example.test:80/.well-known/acme-challenge/iTb3NX6Q2l7Lw1k3cS9yYV0iZrO8tFQ4mJm2x5bKpDQ
```
<!-- capture: the token, the body size (87 expected: a 43-character token, a dot and a 43-character thumbprint), the VA's user agent and architecture -->

- **The access log** has Pebble's validator fetching the token over port 80 from the stock `default.conf` server. **`200 87`**: the module answered with the 87-byte key authorization, the token, a dot, and the account key's thumbprint. **`LetsEncrypt-Pebble-VA`** is the validator's user agent.
- **Pebble's log** (`nlab` writes each service's output to `/var/lib/nlab/log/NAME.log`) shows the same request from the CA's side: it asked the lab DNS for `shop.example.test`, got 127.0.0.1, and connected to port 80.

## Step 5: check what nginx serves

curl does not trust Pebble's certificates, so the first try fails:

```console runnable
$ curl -sS -m 10 https://shop.example.test/
curl: (60) SSL certificate problem: unable to get local issuer certificate
```
<!-- capture: curl's error 60 in curl 8.18's wording -->

Fetch the root Pebble is using now and trust it for this request:

```console runnable
$ curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o ~/lab/pebble-root.pem https://localhost:15000/roots/0

$ curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://shop.example.test/
shop over ACME
```

Look at the chain and the certificate:

```console runnable
$ timeout 10 openssl s_client -connect shop.example.test:443 -servername shop.example.test -showcerts < /dev/null 2>/dev/null | grep -E '^ [0-9] s:|^   i:'
 0 s:
   i:CN = Pebble Intermediate CA 2a91c4
 1 s:CN = Pebble Intermediate CA 2a91c4
   i:CN = Pebble Root CA 5d7b3f

$ timeout 10 openssl s_client -connect shop.example.test:443 -servername shop.example.test < /dev/null 2>/dev/null | openssl x509 -noout -subject -dates -ext subjectAltName
subject=
notBefore=Nov 16 10:10:01 2026 GMT
notAfter=Feb 14 10:10:00 2027 GMT
X509v3 Subject Alternative Name: critical
    DNS:shop.example.test
```
<!-- capture: the empty subject line's exact form in OpenSSL 3.5, the random CA names, the dates (90 days minus one second) and whether the SAN is marked critical -->

- **Two certificates sent**: the leaf and Pebble's intermediate. `$acme_certificate` holds the full chain the CA returned, so there is no `fullchain.pem` to get wrong.
- **`subject=` is empty.** Since 0.4.0 the module leaves the Common Name out of the CSR, because it "is optional, cannot accommodate long domain names and can be rejected by some ACME issuers", and Pebble's profile does not add one. Clients check only the subject alternative names, which carry the name; with an empty subject, the extension is marked `critical`. The `common_name_in_csr` directive brings the old behaviour back.
- **`notAfter`** is 90 days less one second after `notBefore`: Pebble's `default` profile.

## Where the module keeps things

The certificate lives in two places.

**The shared zone** (`acme_shared_zone`): every worker reads the certificate from there at each handshake. The variables hold it in a form `ssl_certificate` accepts: the PEM text with a `data:` prefix, which tells nginx the value is the certificate itself, not a file name. That is also why nginx needs no file permissions to load it, and why `$acme_certificate_key` must never appear in a `log_format` or a `return`: it is the private key. Until a certificate is ready the variables are empty, and a handshake for that server fails: there is no fallback certificate.

**The state directory**, "for storing the module data that can be persisted across restarts". Its default is `state_path acme_<issuer>`, relative to a prefix the package sets to `/var/cache/nginx`:

```console runnable
$ sudo ls -l /var/cache/nginx/acme_pebble/
total 16
-rw------- 1 root  root   227 Nov 16 10:10 account.key
-rw------- 1 nginx root    39 Nov 16 10:10 account.url
-rw------- 1 nginx root  1606 Nov 16 10:10 shop.example.test-9f3c51e0b2a7d684.crt
-rw------- 1 nginx root   241 Nov 16 10:10 shop.example.test-9f3c51e0b2a7d684.key
```
<!-- capture: the owners, groups and modes 0.4.2 gives each file (the master writes account.key as root; the worker writes the rest as nginx), the sizes and the order hash -->

- **`sudo`**: the directory is mode 700, nginx's own, so the learner cannot list it.
- **`account.key`**: the ACME account's private key, made by the master process when it read the configuration. Whoever holds it can act as your account, revoke your certificates included.
- **`account.url`**: the account's URL at the CA, so a restart does not create a new account.
- **`ORDER.crt`** and **`ORDER.key`**: the certificate chain and its private key, written by the worker. Since 0.4.2 the files are mode 600; before, only the directory was protected.

The docs warn that "The directory contains sensitive content, such as the account key, issued certificates, and private keys". Back it up like a private key, and keep it out of world-readable backups. At start-up the module loads certificates from here, so a restart serves at once and does not ask the CA again; it asks only when one is due. In the lab, the reset between lessons empties `/var/cache/nginx`, and with it the module's state.

```mistakes
- **No `resolver` at the `http` level.** `nginx -t` stops with `nginx: [emerg] acme_issuer: "resolver" is not configured`, and a `resolver` inside a `server` block does not count. nginx's resolver never reads `/etc/hosts`.
- **Leaving out `ssl_trusted_certificate` for a private CA.** The module verifies the ACME server's certificate (`ssl_verify` is on by default), so the account request fails with a certificate error in the log.
- **`error_log` at `notice` and wondering whether anything happened.** Issuance is logged at `info`; failures are at `warn` and `error`.
- **Testing with `curl` and no `--cacert`.** Pebble's certificates chain to a root nobody trusts; fetch `roots/0` and pass it.
- **Removing every port-80 listener.** http-01 needs something in nginx on port 80; the module answers on any server that receives the request.
- **Putting `load_module` anywhere but the top.** It belongs in the main context, before the blocks that use the module.
```

## Practice

```quiz
id: amf-resolver
question: "Why does the ACME module need a `resolver` directive when `/etc/hosts` already maps the CA's name?"
options:
  - "It does not; `/etc/hosts` is enough"
  - text: "nginx resolves names at run time with its own resolver, which never reads `/etc/hosts`"
    correct: true
  - "The resolver is used to validate challenges"
  - "Pebble requires it"
explain: "The module looks up the directory's host when it runs, in a worker, with nginx's asynchronous resolver. Without an `http`-level `resolver`, `nginx -t` refuses the configuration."
```

```quiz
id: amf-worker
question: "With `worker_processes 8`, how many workers run the ACME client?"
options:
  - "All 8, each for its own certificates"
  - text: "One: worker 0 runs it, and every worker reads the results from the shared zone"
    correct: true
  - "The master process"
  - "A separate helper process"
explain: "Only one process talks to the CA, so certificates are not requested twice; the others read the certificate from `acme_shared_zone`."
```

```quiz
id: amf-variables
question: "What does `$acme_certificate` hold once the certificate is issued?"
options:
  - "The path of the certificate file in the state directory"
  - text: "The certificate chain itself, prefixed with `data:` so `ssl_certificate` treats it as contents rather than a file name"
    correct: true
  - "The certificate's serial number"
  - "The order name"
explain: "Because the value is the PEM itself, nginx needs no file permissions to load it, and a renewal changes it without a reload."
```

```quiz
id: amf-port80
question: "acme.conf has only a `listen 443 ssl` server, and the stock `default.conf` listens on port 80 with `server_name localhost`. Does http-01 for `shop.example.test` work?"
options:
  - text: "Yes: the module answers `/.well-known/acme-challenge/` on any server, before locations, so the default server on 80 answers it"
    correct: true
  - "No: the port-80 server must name `shop.example.test`"
  - "No: http-01 needs `acme_certificate` in the port-80 server"
  - "Only if `default.conf` has a `location /.well-known/`"
explain: "The handler runs in the post-read phase of every server. What matters is that nginx listens on port 80."
```

```quiz
id: amf-state
question: "What is in `/var/cache/nginx/acme_pebble/` after the first issuance?"
options:
  - "Only the certificate"
  - "The certificate and the CA's root"
  - text: "The account key, the account URL, and the certificate chain and private key for each order"
    correct: true
  - "Nothing: state is kept in memory only"
explain: "That is the default `state_path acme_<issuer>` under the package's prefix. It holds secrets, so treat it like a private key."
```

```quiz
id: amf-subject
question: "The certificate from the module has an empty subject. Is that a problem for clients?"
options:
  - "Yes, browsers need the Common Name"
  - text: "No: clients match the name against the subject alternative names; the module leaves the Common Name out since 0.4.0"
    correct: true
  - "Yes, curl rejects it"
  - "Only for HTTP/2"
explain: "`common_name_in_csr on` puts it back, with the warning that it may get requests rejected."
```

```task
id: amf-api
title: Get a certificate for api.example.test from Pebble
goal: |
  Pebble is running (the setup starts it if needed). Make nginx get a certificate for `api.example.test` from Pebble with the ACME module, in `/etc/nginx/conf.d/acme.conf`, through an issuer named `pebble` that asks for the `default` profile. Serve it on `https://api.example.test/`, which answers `api over ACME`. Load the module if it is not loaded yet.
hints:
  - "`sudo sed -i '1i load_module modules/ngx_http_acme_module.so;' /etc/nginx/nginx.conf`, once."
  - "The module needs `resolver 127.0.0.1:8053;`, and the issuer needs `ssl_trusted_certificate /etc/nlab/pebble/pebble.minica.pem;` and `accept_terms_of_service;`."
  - "In the server: `acme_certificate pebble;`, `ssl_certificate $acme_certificate;`, `ssl_certificate_key $acme_certificate_key;`."
setup: |
  curl -sS -m 5 -o /dev/null --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:14000/dir 2>/dev/null || nlab acme > /dev/null 2>&1
  mkdir -p /home/learner/lab
checks:
  - name: https://api.example.test/ answers with a certificate from Pebble's current root
    run: |
      r=$(mktemp); curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o $r https://localhost:15000/roots/0 2>&1; curl -sS -m 10 --cacert $r https://api.example.test/ 2>&1; rm -f $r
    expect: "api over ACME"
    within: 90
  - name: The certificate names api.example.test
    run: timeout 10 openssl s_client -connect api.example.test:443 -servername api.example.test < /dev/null 2>/dev/null | openssl x509 -noout -checkhost api.example.test 2>&1
    expect: "Hostname api.example.test does match certificate"
  - name: Its issuer is Pebble's current intermediate
    run: |
      a=$(curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:15000/intermediates/0 2>&1 | openssl x509 -noout -subject 2>&1 | cut -d= -f2-); b=$(timeout 10 openssl s_client -connect api.example.test:443 -servername api.example.test < /dev/null 2>/dev/null | openssl x509 -noout -issuer 2>&1 | cut -d= -f2-); [ -n "$a" ] && [ "$a" = "$b" ] && echo match || echo "intermediate $a, issuer $b"
    expect: "match"
  - name: It is a 90-day certificate (the default profile)
    run: |
      c=$(timeout 10 openssl s_client -connect api.example.test:443 -servername api.example.test < /dev/null 2>/dev/null | openssl x509 -noout -startdate -enddate 2>&1); python3 -c 'import ssl, sys; d = dict(l.split("=", 1) for l in sys.argv[1].splitlines() if "=" in l); print(round((ssl.cert_time_to_seconds(d["notAfter"]) - ssl.cert_time_to_seconds(d["notBefore"])) / 86400))' "$c" 2>&1
    expect: "90"
  - name: The module keeps it in the issuer's state directory
    run: sudo sh -c 'ls /var/cache/nginx/acme_pebble/' 2>&1 | grep -q '^api\.example\.test-.*\.crt$' && echo stored || echo "not in /var/cache/nginx/acme_pebble"
    expect: "stored"
solution: |
  grep -q ngx_http_acme_module /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_acme_module.so;' /etc/nginx/nginx.conf
  sudo tee /etc/nginx/conf.d/acme.conf > /dev/null <<'EOF'
  resolver 127.0.0.1:8053;

  acme_issuer pebble {
      uri                     https://localhost:14000/dir;
      ssl_trusted_certificate /etc/nlab/pebble/pebble.minica.pem;
      contact                 admin@example.test;
      profile                 default;
      accept_terms_of_service;
  }

  server {
      listen 443 ssl;
      server_name api.example.test;

      acme_certificate pebble;

      ssl_certificate       $acme_certificate;
      ssl_certificate_key   $acme_certificate_key;
      ssl_certificate_cache max=2;

      default_type text/plain;
      return 200 "api over ACME\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
