---
id: built-in-acme-and-http3
title: "Built-in ACME, HTTP/3 and the console"
summary: "nginx gets certificates from an ACME module you load; Angie has a client built in. Get a certificate from the lab's Pebble with acme_client and one acme line in a server, with nginx on port 80 passing the challenge along; follow the order in the status API, find the files on disk, read the certificate and call the site with Pebble's root. Then set every line against nginx's module, see what Angie adds (DNS challenges and wildcards, hooks) and what it does not say (renewal windows from the CA), check both builds for HTTP/3, see that Angie also speaks HTTP/3 to back ends, and know what Console Light shows."
minutes: 40
objectives:
  - "Configure Angie's ACME client with `acme_client`, `acme`, `acme_http_port` and the `$acme_cert_<name>` variables, behind an nginx that owns port 80"
  - "Follow a certificate in `/status/http/acme_clients/` and in `/var/lib/angie/acme`, read it with openssl and call the site with Pebble's root"
  - "Set Angie's configuration line by line against nginx's `ngx_http_acme_module`, and say what each has that the other lacks"
  - "Say what `challenge=dns`, `challenge=alpn`, `acme_hook` and `renew_before_expiry` do"
  - "Check both builds for HTTP/3, and say what `proxy_http_version 3` gives Angie that nginx does not have"
  - "Say what Console Light shows, which package installs it, and what only its PRO edition can change"
sources:
  - title: "Angie: http_acme"
    url: https://en.angie.software/angie/docs/configuration/modules/http/http_acme/
  - title: "Angie: http_api (acme_clients)"
    url: https://en.angie.software/angie/docs/configuration/modules/http/http_api/
  - title: "Angie: http_proxy (proxy_http_version and the proxy_http3 directives)"
    url: https://en.angie.software/angie/docs/configuration/modules/http/http_proxy/
  - title: "Angie: Console Light web monitoring panel"
    url: https://en.angie.software/angie/docs/configuration/monitoring/
  - title: "nginx: ngx_http_acme_module"
    url: https://nginx.org/en/docs/http/ngx_http_acme_module.html
  - title: "nginx: proxy_http_version"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_http_version
resources:
  - title: "Angie Console Light demo"
    url: https://console.angie.software/
    kind: tool
  - title: "Angie Console Light source (read-only mirror)"
    url: https://github.com/webserver-llc/angie-console-light
    kind: tool
---

## Two ways to the same certificate

[[certificates-and-acme]] got certificates from Pebble with nginx's ACME module, `ngx_http_acme_module`: a separate package, loaded with `load_module`, configured with an `acme_issuer` block. Angie's [ACME client](https://en.angie.software/angie/docs/configuration/modules/http/http_acme/) is part of the server itself. This lesson gets the same kind of certificate with it and compares the two, line by line.

One difficulty first: the CA checks a name with the **HTTP-01** challenge on **port 80**, and port 80 here is nginx's. As for Caddy and Traefik ([[caddy-compared]], [[traefik-compared]]), nginx passes the challenge path on to the other server. Angie will answer challenges on port 8682 and serve the site over TLS on 8681.

## The lab

Pebble with its DNS server, two back ends, and nginx's forwarder:

```console runnable
$ nlab acme
pebble: directory https://localhost:14000/dir (API certificate's root /etc/nlab/pebble/pebble.minica.pem), DNS on 127.0.0.1:8053, roots at https://localhost:15000/roots/0

$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
```

```sh runnable
sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;

    location /.well-known/acme-challenge/ {
        proxy_pass http://127.0.0.1:8682;
        proxy_set_header Host $host;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

Pebble's DNS answers 127.0.0.1 for every name, so when it checks `shop.example.test` it connects to this node's port 80, nginx, which hands `/.well-known/acme-challenge/...` to port 8682. This file replaces the shop of the earlier lessons on nginx.

Angie's side: the lab's main file, the status API, the back ends, the ACME client and the site.

```sh runnable
mkdir -p ~/lab/angie/http.d
rm -f ~/lab/angie/http.d/*.conf
cat > ~/lab/angie/angie.conf <<'EOF'
worker_processes 2;
error_log /var/log/angie/error.log notice;

events {
    worker_connections 1024;
}

http {
    include /etc/angie/mime.types;
    default_type application/octet-stream;
    access_log /var/log/angie/access.log;
    sendfile on;
    keepalive_timeout 65;

    include /home/learner/lab/angie/http.d/*.conf;
}
EOF
cat > ~/lab/angie/http.d/status.conf <<'EOF'
server {
    listen 8680 default_server;

    location /status/ {
        api /status/;
        allow 127.0.0.1;
        deny all;
    }

    location / {
        return 404;
    }
}
EOF
cat > ~/lab/angie/http.d/upstream.conf <<'EOF'
upstream shop_app {
    zone shop_app 64k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}
EOF
cat > ~/lab/angie/http.d/acme.conf <<'EOF'
resolver 127.0.0.1:8053 ipv6=off;
acme_client pebble https://localhost:14000/dir profile=default;
acme_http_port 8682;
EOF
cat > ~/lab/angie/http.d/shop.conf <<'EOF'
server {
    listen 8681 ssl;
    server_name shop.example.test;

    acme pebble;
    ssl_certificate $acme_cert_pebble;
    ssl_certificate_key $acme_cert_key_pebble;

    location / {
        proxy_pass http://shop_app;
        proxy_set_header Host $host;
    }
}
EOF
angie -t -c ~/lab/angie/angie.conf && nlab start angie ~/lab/angie/angie.conf
```

`rm -f` clears the files of the earlier lessons out of `http.d`. The three ACME lines:

- **`resolver 127.0.0.1:8053 ipv6=off;`**: the client looks up the directory's host name through `resolver`, which in Angie, unlike nginx, "by default queries the DNS servers listed in `/etc/resolv.conf`". The lab names Pebble's DNS, as nginx's module needs ([[certificates-and-acme]]); `ipv6=off` asks for IPv4 addresses only.
- **`acme_client pebble https://localhost:14000/dir profile=default;`**: a client named `pebble` with the CA's directory URL. Everything else is a parameter on the same line: `key_type=` (`ecdsa` by default, or `rsa`), `email=` for the account, `renew_before_expiry=` (30 days by default), `challenge=` (`http` by default, or `dns` or `alpn`), and **`profile=`**, which "Requests a specific ACME profile from the certificate authority"; Pebble advertises `default` and `shortlived`, and the nginx lesson asked for `default` too. There is no line accepting the terms of service and no trust setting for the CA; more on that below.
- **`acme_http_port 8682;`**: where the client answers HTTP-01 challenges, 80 by default. If no server listens on that port, "the module creates a dedicated listener for HTTP challenges", which is what happens here.

In the server:

- **`acme pebble;`**: this server's names are to be covered by the client `pebble`. The names come from `server_name`: "A single certificate covers all valid domain names and IP addresses specified in the server_name directives of every server block that references the client with the given name".
- **`ssl_certificate $acme_cert_pebble;`** and **`ssl_certificate_key $acme_cert_key_pebble;`**: the certificate and key, through variables named after the client. A variable makes Angie load them per handshake, so a renewed certificate is used at once, with no reload.
- **`listen 8681 ssl`** with no certificate yet: handshakes fail until the client has one. Angie still starts, and nlab sees it on 8680.

## Following the order

The client starts as soon as Angie does: "Each time Angie starts or reloads its configuration, new certificates are requested for all identifiers that are missing a valid certificate." The status API has a branch for it:

```console runnable
$ i=0; until [ "$(curl -sS -m 10 http://127.0.0.1:8680/status/http/acme_clients/pebble | jq -r .certificate)" = valid ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; curl -sS -m 10 http://127.0.0.1:8680/status/http/acme_clients/pebble
{
    "state": "ready",
    "certificate": "valid",
    "details": "The client is ready to request a certificate.",
    "next_run": "2027-01-17T10:00:03.000Z"
}
```
<!-- capture: state ready and certificate valid within a minute; the details text and the next_run date (about 30 days before expiry) vary -->

The fields, from the [API docs](https://en.angie.software/angie/docs/configuration/modules/http/http_api/):

- **`state`**: `ready`, `requesting` (an order is in progress), `disabled` (`enabled=off`) or `failed`.
- **`certificate`**: `valid`, `expired`, `missing`, `mismatch` (it does not cover the names configured now) or `error`.
- **`details`**: "short status details from the last ACME operation", for people.
- **`next_run`**: the next attempt to request or renew; with a 90-day certificate and the 30-day margin, about 60 days from now.

Had it failed, `state` would say `failed` and the error log would say why. Pebble's request went through nginx, which logged it:

```console runnable
$ grep acme-challenge /var/log/nginx/access.log | awk '{print $7, $9}'
/.well-known/acme-challenge/kD2x0T1sYbQv9mN7cE4rHw8uLzA6pJf3gKiR5oWnVtU 200
```
<!-- capture: one or more challenge lines with status 200 (Pebble may check from more than one place; the token varies) -->

## The files and the certificate

The client keeps its state in files, one folder per client under `/var/lib/angie/acme` (the folder the add-on gave to the learner):

```console runnable
$ ls -l /var/lib/angie/acme/pebble/
total 12
-rw------- 1 learner learner  227 Nov 18 10:00 account.key
-rw-r--r-- 1 learner learner 2004 Nov 18 10:00 certificate.pem
-rw------- 1 learner learner  227 Nov 18 10:00 private.key

$ openssl x509 -in /var/lib/angie/acme/pebble/certificate.pem -noout -issuer -ext subjectAltName -enddate
issuer=CN=Pebble Intermediate CA 3f1c27
X509v3 Subject Alternative Name: 
    DNS:shop.example.test
notAfter=Feb 16 10:00:01 2027 GMT
```
<!-- capture: the three files with their modes; the issuer is a Pebble Intermediate CA (its suffix varies), the name shop.example.test, an end date about 90 days ahead -->

- **`account.key`**: the ACME account's key. Keep it: without it, the client registers a new account.
- **`private.key`** and **`certificate.pem`**: the certificate's key (ECDSA by default) and the certificate with its chain.
- **`acme_client_path`** moves the folder; `account_key=` on `acme_client` uses a key you already have.

nginx's module keeps the same things in shared memory and in its state path; Angie's are plain files you can back up, read with openssl, or copy to another server.

What clients see over TLS:

```console runnable
$ curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:15000/roots/0 > ~/lab/pebble-root.pem
$ timeout 10 openssl s_client -connect 127.0.0.1:8681 -servername shop.example.test -showcerts < /dev/null 2>/dev/null | grep -E '^ *[0-9]* *[si]:'
 0 s:CN=shop.example.test
   i:CN=Pebble Intermediate CA 3f1c27
 1 s:CN=Pebble Intermediate CA 3f1c27
   i:CN=Pebble Root CA 5a1c3d

$ curl -sS -m 10 --cacert ~/lab/pebble-root.pem -o /dev/null -w '%{http_code} %header{x-app}\n' https://shop.example.test:8681/
200 app1
```
<!-- capture: two certificates sent, the leaf for shop.example.test signed by the intermediate, and the intermediate signed by Pebble's root (suffixes vary); curl trusts the site with Pebble's root and gets 200 from a back end (which app varies) -->

- **The first curl** downloads Pebble's root for issued certificates. It is not the same as `pebble.minica.pem`, which signs only Pebble's own API certificate, and Pebble makes a new one each time it starts.
- **`-showcerts`** lists every certificate the server sent, numbered from 0: `s:` is each one's subject, `i:` its issuer. Angie sends the leaf for `shop.example.test` and the intermediate that signed it, which is what `certificate.pem` holds; the root stays with the client.
- **`--cacert`** trusts Pebble's root for this one command, and curl accepts the chain.

### Which root Angie trusts

nginx's module was told to trust Pebble's API certificate, `ssl_trusted_certificate /etc/nlab/pebble/pebble.minica.pem;` in `acme_issuer`, and it checks the CA's certificate by default. Angie's configuration above has no such line and the certificate came anyway. Angie's docs say nothing about checking the CA's certificate. They do say how the client talks to it: "The ACME module adds a named `location @acme` to the client context, which can be used to configure requests to the ACME directory; by default, this `location` contains a proxy_pass directive with the directory uri, to which other settings from the Proxy module can be added." Requests go through Angie's proxy module, which does not verify a back end's certificate unless `proxy_ssl_verify on` is set ([[mutual-tls-and-upstream-tls]]). Against a real CA on the internet, that is a difference worth knowing.

## Line by line against nginx

The same job in both, as [[certificates-and-acme]] wrote it for nginx:

| Job | nginx (`ngx_http_acme_module`) | Angie |
| --- | --- | --- |
| Get the code | a separate package; `load_module modules/ngx_http_acme_module.so;` | built in |
| Find the CA | `resolver 127.0.0.1:8053;` | the same, or `/etc/resolv.conf` by default |
| Name the CA | `acme_issuer pebble { uri https://localhost:14000/dir; ... }` | `acme_client pebble https://localhost:14000/dir ...;` |
| Trust the CA's API | `ssl_trusted_certificate` in the issuer; verified by default | not documented; proxy settings in `location @acme` |
| Contact, terms | `contact admin@example.test;`, `accept_terms_of_service;` | `email=` |
| Profile | `profile default;` | `profile=default` |
| Keep state | `acme_shared_zone` and a state path | files in `/var/lib/angie/acme/NAME/` |
| Choose names | `acme_certificate pebble;` in the server (names from `server_name`) | `acme pebble;` in the server (names from `server_name`) |
| Use the certificate | `ssl_certificate $acme_certificate;` `ssl_certificate_key $acme_certificate_key;` | `ssl_certificate $acme_cert_pebble;` `ssl_certificate_key $acme_cert_key_pebble;` |
| Answer HTTP-01 | on any server listening on port 80, before any location runs | on `acme_http_port`, 80 by default, a listener of its own if none exists |
| Challenges | http-01, tls-alpn-01 | `challenge=http`, `alpn`, `dns` |
| Wildcards | no (no dns-01) | yes, with `challenge=dns` |
| When to renew | from the CA's renewal information (ARI), else about two thirds into the lifetime | `renew_before_expiry`, 30 days by default |
| Watch it | the error log | `/status/http/acme_clients/`, Prometheus metrics, the error log |

Most rows are a rename. Three are not:

- **DNS challenges and wildcards.** With `challenge=dns`, Angie does not call a DNS provider's API: it answers the CA's DNS queries for the challenge names itself, on UDP port `acme_dns_port` (53 by default), so your DNS must send those names' queries to it. "Wildcard domains are supported only with `challenge=dns`". nginx's module has no DNS challenge, so no wildcards.
- **Hooks.** [`acme_hook`](https://en.angie.software/angie/docs/configuration/modules/http/http_acme/) in a location makes the client call it at each challenge ("Angie generates an internal request to the named `location` where this directive is placed"), so a script behind `proxy_pass` or `fastcgi_pass` can publish the proof somewhere else, for example on another server.
- **Renewal timing.** nginx's module follows the CA's renewal information, which matters as Let's Encrypt shortens lifetimes ([[certificates-and-acme]]). Angie's docs describe a fixed margin: for a 45-day certificate, `renew_before_expiry=30d` means renewing after 15 days, and for a 6-day one, at every check unless changed.

## HTTP/3

Both builds come from their vendors with HTTP/3:

```console runnable
$ for s in nginx angie; do printf '%s: ' $s; $s -V 2>&1 | tr ' ' '\n' | grep -E '^--with-http_v[23]_module$' | xargs; done
nginx: --with-http_v2_module --with-http_v3_module
angie: --with-http_v2_module --with-http_v3_module
```
<!-- capture: both lists contain the v2 and v3 modules -->

`$s -V 2>&1` prints the build options of each, `tr` puts one option per line, and `xargs` joins the two matches. Towards clients, Angie's HTTP/3 is nginx's: `listen ... quic` beside `listen ... ssl`, `http3 on`, an `Alt-Svc` header, the same directives as [[http2-and-http3]].

Towards back ends they differ. nginx speaks HTTP/1.0, 1.1 and, since 1.29.4, HTTP/2 to a proxied server; [`proxy_http_version`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_http_version) stops at 2 ([[grpc-and-http2-backends]]). Angie's [`proxy_http_version`](https://en.angie.software/angie/docs/configuration/modules/http/http_proxy/) also takes **3**:

```nginx
location / {
    proxy_pass https://h3_backends;
    proxy_http_version 3;
}
```

The back end must be an `https://` one, since QUIC always carries TLS, and, as with HTTP/2 in nginx, it must speak the version: there is no fall back to TCP. `proxy_http3_max_concurrent_streams` (128 by default), `proxy_http3_stream_buffer_size` (64k) and `proxy_http3_max_table_capacity` tune it, and `proxy_http3_hq` speaks the bare `hq-interop` protocol used in tests. labapp speaks only HTTP/1.1, so the lab has nothing to try it on. HTTP/3 between a proxy and its own back ends on a fast network rarely pays; it is for back ends far away over lossy links.

## Console Light

[Console Light](https://en.angie.software/angie/docs/configuration/monitoring/) is "a lightweight, real-time activity monitoring interface that displays key server load and performance metrics": a page of JavaScript that reads the status API and draws server zones, upstream peers with their states, caches, limits and ACME clients. It is a package of its own, `angie-console-light` (`angie-pro-console-light` for PRO), which the lab does not install; there is a public [demo](https://console.angie.software/).

Its documentation serves it from a location of its own, the page's files with `alias` from `/usr/share/angie-console-light/html/` and the API under it with `api /status/;`, kept to 127.0.0.1 with `allow` and `deny`. What it can change depends on the API behind it: on open-source Angie it only shows; on Angie PRO, with a `location /console/api/config/` that serves `api /config/;` behind `auth_basic`, it can edit upstream servers, their weight, limits and state, add them and delete them. The "Configs" view appears only with `api_config_files on`. NGINX Plus has the same idea in its dashboard, and open-source nginx has nothing like it: [[observability]] built the equivalent from an exporter and Prometheus.

```mistakes
- **Forgetting that port 80 belongs to someone.** Angie's `acme_http_port` must be reachable as port 80 from the CA; behind another server, forward `/.well-known/acme-challenge/` to it.
- **A certificate that never comes, and nobody looks.** Read `/status/http/acme_clients/NAME`; `failed` sends you to the error log.
- **Expecting a wildcard with the default challenge.** Only `challenge=dns` gets `*.` names.
- **Losing `/var/lib/angie/acme`.** The account key and certificates live there; a new server without them registers and orders again.
- **Copying `$acme_certificate` from nginx.** Angie's variables carry the client's name: `$acme_cert_pebble`, `$acme_cert_key_pebble`.
- **Assuming the 30-day margin suits short certificates.** Set `renew_before_expiry` for 45-day and 6-day lifetimes.
- **Trying `proxy_http_version 3` in nginx.** It stops at 2; HTTP/3 to back ends is Angie's.
```

## Practice

```quiz
id: ba-variables
question: "Angie's client is named `pebble`. Which lines serve its certificate in a server?"
options:
  - "`ssl_certificate $acme_certificate; ssl_certificate_key $acme_certificate_key;`"
  - text: "`ssl_certificate $acme_cert_pebble; ssl_certificate_key $acme_cert_key_pebble;`"
    correct: true
  - "`ssl_certificate /etc/angie/acme/pebble.pem;` only"
  - "`acme_certificate pebble;`"
explain: "The variables carry the client's name; the first pair and acme_certificate are nginx's module."
```

```quiz
id: ba-names
question: "Where does Angie take the names for the certificate of `acme_client pebble`?"
options:
  - "From a `domains=` parameter of acme_client"
  - text: "From the server_name of every server that has `acme pebble;`"
    correct: true
  - "From the directory URL"
  - "From /etc/hosts"
explain: "One certificate covers the names of every server that references the client."
```

```quiz
id: ba-wildcard
question: "Which can get a certificate for `*.example.test` by itself?"
options:
  - "nginx's ACME module with http-01"
  - "Angie with the default challenge"
  - text: "Angie with `challenge=dns`, answering the CA's DNS queries itself"
    correct: true
  - "Neither, ever"
explain: "CAs give wildcards only DNS challenges; nginx's module has none."
```

```quiz
id: ba-api
question: "`curl http://127.0.0.1:8680/status/http/acme_clients/pebble` shows `\"state\": \"failed\"`. Where do you look next?"
options:
  - text: "Angie's error log, for why the last attempt failed"
    correct: true
  - "nginx's error log, because nginx owns ACME"
  - "/var/lib/angie/acme/pebble/certificate.pem, which holds the error"
  - "Nowhere: Angie retries until it works"
explain: "The API gives the state and a short detail; the log has the reason. A reload also asks again for missing certificates."
```

```quiz
id: ba-h3
question: "What does Angie's `proxy_http_version 3` do that nginx cannot?"
options:
  - "Serve HTTP/3 to clients"
  - text: "Speak HTTP/3 over QUIC to an HTTPS back end"
    correct: true
  - "Fall back from HTTP/2 to HTTP/1.1"
  - "Speak HTTP/2 to a back end"
explain: "Both serve HTTP/3 to clients and HTTP/2 to back ends; HTTP/3 to back ends is Angie's."
```

```task
id: ba-acme-cert
title: A certificate from Pebble with Angie's own client
goal: |
  Pebble runs (`https://localhost:14000/dir`, its DNS on 127.0.0.1:8053). nginx on port 80 passes `/.well-known/acme-challenge/` for `shop.example.test` to 127.0.0.1:8682. Angie runs from `~/lab/angie/angie.conf` with its status API on 8680 (`status.conf`) and the upstream `shop_app` (`upstream.conf`).

  Get a certificate for `shop.example.test` from Pebble with Angie's built-in ACME client, named `pebble`, answering challenges on port 8682, and serve `https://shop.example.test:8681/` with it, proxied to `shop_app` with the `Host` header. Put the ACME lines in `~/lab/angie/http.d/acme.conf` and the server in `~/lab/angie/http.d/shop.conf`, then reload Angie.
hints:
  - "`resolver 127.0.0.1:8053 ipv6=off;`, `acme_client pebble https://localhost:14000/dir profile=default;` and `acme_http_port 8682;` at http level."
  - "In the server: `listen 8681 ssl;`, `server_name shop.example.test;`, `acme pebble;`, `ssl_certificate $acme_cert_pebble;`, `ssl_certificate_key $acme_cert_key_pebble;`."
  - "Watch `curl -sS -m 10 http://127.0.0.1:8680/status/http/acme_clients/pebble`."
setup: |
  nlab backends 2 > /dev/null
  @include shared/pebble-up.sh
  @include shared/nginx-acme-forward.sh
  @include shared/angie-main.sh
  rm -f /home/learner/lab/angie/http.d/*.conf
  find /var/lib/angie/acme -mindepth 1 -delete 2>/dev/null
  @include shared/angie-status.sh
  @include shared/angie-upstream.sh
  nlab start angie /home/learner/lab/angie/angie.conf > /dev/null
checks:
  - name: Angie's configuration is valid
    run: |
      c=/home/learner/lab/angie/angie.conf
      angie -t -q -c $c > /dev/null 2>&1 && echo valid || angie -t -c $c 2>&1 | tail -n 3
    expect: valid
  - name: The API shows the client pebble with a valid certificate
    run: curl -sS -m 10 http://127.0.0.1:8680/status/http/acme_clients/pebble 2>&1 | jq -r '.certificate' 2>&1
    expect: valid
    within: 90
  - name: Port 8681 serves a Pebble certificate for shop.example.test
    run: |
      timeout 10 openssl s_client -connect 127.0.0.1:8681 -servername shop.example.test < /dev/null 2>&1 | openssl x509 -noout -issuer -ext subjectAltName 2>&1 | grep -o -e 'Pebble Intermediate CA' -e 'DNS:shop.example.test' -e 'unable to load.*' | sort -u
    expect: |
      DNS:shop.example.test
      Pebble Intermediate CA
    within: 60
  - name: A client that trusts Pebble's root reaches a back end
    run: |
      r=$(mktemp)
      curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:15000/roots/0 > $r 2>&1
      curl -sS -m 10 --cacert $r -o /dev/null -w '%{http_code} %header{x-app}\n' https://shop.example.test:8681/ 2>&1 | sed 's/app[0-9]*$/appN/'
      rm -f $r
    expect: 200 appN
    within: 60
solution: |
  cat > ~/lab/angie/http.d/acme.conf <<'EOF'
  resolver 127.0.0.1:8053 ipv6=off;
  acme_client pebble https://localhost:14000/dir profile=default;
  acme_http_port 8682;
  EOF
  cat > ~/lab/angie/http.d/shop.conf <<'EOF'
  server {
      listen 8681 ssl;
      server_name shop.example.test;

      acme pebble;
      ssl_certificate $acme_cert_pebble;
      ssl_certificate_key $acme_cert_key_pebble;

      location / {
          proxy_pass http://shop_app;
          proxy_set_header Host $host;
      }
  }
  EOF
  angie -t -c ~/lab/angie/angie.conf && angie -s reload -c ~/lab/angie/angie.conf
```
