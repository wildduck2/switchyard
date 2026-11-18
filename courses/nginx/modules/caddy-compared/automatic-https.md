---
id: automatic-https
title: "Automatic HTTPS"
summary: "Give Caddy a site with a host name and it gets a certificate, renews it, staples OCSP when it can, and redirects HTTP to HTTPS, with no TLS line in the file. See when that happens and what stops it, why a Caddy that does not own port 80 needs http_port, serve a site from Caddy's own local CA with tls internal, get a real ACME certificate from Pebble with acme_ca and acme_ca_root while nginx passes port 80 to Caddy, issue certificates at the first handshake behind an ask endpoint that nginx answers, and set it all beside nginx's ACME module."
minutes: 45
objectives:
  - "Say when Caddy turns automatic HTTPS on, what it does, and what turns it off"
  - "Explain why a Caddy without port 80 needs `http_port`, and how its redirect keeps the HTTPS port"
  - "Serve a site from Caddy's local CA with `tls internal`, and get its root from the data directory or the admin API"
  - "Get a certificate from Pebble with `acme_ca` and `acme_ca_root`, with nginx forwarding the HTTP-01 challenge to Caddy"
  - "Issue certificates on demand at the first handshake, guarded by an `ask` endpoint"
  - "Compare renewal, OCSP stapling, challenges and storage with nginx's ACME module"
sources:
  - title: "Caddy: Automatic HTTPS"
    url: https://caddyserver.com/docs/automatic-https
  - title: "Caddy: Global options"
    url: https://caddyserver.com/docs/caddyfile/options
  - title: "Caddy: tls"
    url: https://caddyserver.com/docs/caddyfile/directives/tls
  - title: "Caddy: Caddyfile concepts (addresses)"
    url: https://caddyserver.com/docs/caddyfile/concepts
  - title: "Caddy: Conventions (data directory)"
    url: https://caddyserver.com/docs/conventions
  - title: "Caddy: API (/pki/ca/local)"
    url: https://caddyserver.com/docs/api
  - title: "Caddy source: autohttps.go (the redirect route)"
    url: https://github.com/caddyserver/caddy/blob/v2.11.9/modules/caddyhttp/autohttps.go
  - title: "Caddy source: server.go (ACME HTTP challenges before any handler)"
    url: https://github.com/caddyserver/caddy/blob/v2.11.9/modules/caddyhttp/server.go
  - title: "Caddy source: httpcaddyfile/tlsapp.go (global ACME defaults)"
    url: https://github.com/caddyserver/caddy/blob/v2.11.9/caddyconfig/httpcaddyfile/tlsapp.go
  - title: "nginx-acme source (the http-01 solver)"
    url: https://github.com/nginx/nginx-acme
---

## When Caddy turns HTTPS on

[Automatic HTTPS](https://caddyserver.com/docs/automatic-https) is Caddy's best-known feature, and it is on by default: "Automatic HTTPS is enabled if your site's address contains a hostname or IP address." For such a site Caddy, with no TLS line in the file:

- **gets a certificate** over ACME, from Let's Encrypt, falling back to ZeroSSL if that fails, or, for `localhost`, internal names and IP addresses, from its own **local CA**;
- **renews it** before it expires, and staples **OCSP** responses when the certificate names a responder;
- **redirects HTTP to HTTPS**, by adding a site on its HTTP port that answers every request with a redirect.

It stays off for a site whose address starts with **`http://`**, one with **no host name** (`:8380` in the last lesson), a server that listens **only on the HTTP port**, names covered by certificates you load yourself with `tls cert.pem key.pem`, and everywhere with the global option **`auto_https off`** (`disable_redirects` keeps the certificates and drops the redirects; `disable_certs` the reverse).

The CA proves you control a name with a **challenge**. Caddy can answer two without help: **HTTP-01**, where the CA fetches `http://NAME/.well-known/acme-challenge/TOKEN` on **port 80**, and **TLS-ALPN-01**, where it opens a TLS connection to **port 443** asking for the protocol `acme-tls/1`. The CA always uses those two ports. If a challenge fails, Caddy tries again, switches to the other type, then to the other CA, and backs off up to a day between attempts. **DNS-01**, a TXT record, needs a DNS provider module compiled in (the last lesson's xcaddy) and is the only way to a **wildcard** certificate.

## Port 80 belongs to nginx

Caddy runs here as you, beside an nginx that holds ports 80 and 443. Write a site with a name and see what happens:

```sh runnable
tee ~/lab/Caddyfile > /dev/null <<'EOF'
{
    skip_install_trust
}

admin.example.test:8380 {
    tls internal
    respond "admin, over Caddy's local CA"
}
EOF
```

- **`{ ... }` at the top**, a block with no address, is the **global options** block. It must come first.
- **`skip_install_trust`**: on first use of its local CA, Caddy tries to add the CA's root to the system's trust store, which takes root privileges. This Caddy runs as you and cannot, and the lesson wants you to see what a client that does not trust the root sees; the option skips the attempt and its warning.
- **`admin.example.test:8380`**: a host name, so HTTPS, on port 8380 instead of 443.
- **`tls internal`**: take this site's certificate from the local CA instead of an ACME CA, below.
- **`respond "..."`**: answer every request with that text and status 200; nginx's `return 200 "...";`.

```console runnable
$ nlab start caddy ~/lab/Caddyfile
nlab: caddy exited as it started. The end of /var/lib/nlab/log/caddy.log:
{"level":"info","ts":1795080000.1,"logger":"http","msg":"enabling automatic HTTP->HTTPS redirects","server_name":"srv0"}
{"level":"info","ts":1795080000.1,"logger":"http","msg":"enabling HTTP/3 listener","addr":":8380"}
{"level":"info","ts":1795080000.1,"msg":"failed to sufficiently increase receive buffer size (was: 208 kiB, wanted: 7168 kiB, got: 416 kiB). See https://github.com/quic-go/quic-go/wiki/UDP-Buffer-Sizes for details."}
{"level":"error","ts":1795080000.1,"msg":"loading initial config: loading new config: http app module: start: listening on :80: listen tcp :80: bind: address already in use"}
Error: loading initial config: loading new config: http app module: start: listening on :80: listen tcp :80: bind: address already in use
```
<!-- capture: the last lines nlab shows, and whether the bind error says "address already in use" or "permission denied" (it depends on the node's ip_unprivileged_port_start) -->

Caddy did not start. **`enabling automatic HTTP->HTTPS redirects`** says it set out to add the redirect site, and that site listens on Caddy's **HTTP port**, the global option `http_port`, which is 80 by default. nginx has port 80, so the whole configuration failed (the bind error names the cause), and nothing ran: Caddy loads a configuration completely or not at all. The last line, `Error: ...`, is plain text: Caddy's exit message, which is why the last lesson's `jq` used `fromjson?`.

Give Caddy an HTTP port of its own:

```sh runnable
tee ~/lab/Caddyfile > /dev/null <<'EOF'
{
    http_port 8381
    skip_install_trust
}

admin.example.test:8380 {
    tls internal
    respond "admin, over Caddy's local CA"
}
EOF
```

**`http_port 8381`**: "The port for the server to use for HTTP." Its twin, `https_port`, is the port for sites without one, 443 by default; this file names 8380 in the address, so it is left alone, for a reason the redirect below shows.

```console runnable
$ nlab start caddy ~/lab/Caddyfile
caddy runs /home/learner/lab/Caddyfile, listening on 2019 8380 8380/udp 8381
```
<!-- capture: the four ports -->

Four listeners: the admin API on **2019**, the site on **8380** over TCP, **8380/udp** for HTTP/3 over QUIC, which Caddy turns on for every HTTPS server, and **8381**, the redirect site.

## The local CA

`tls internal` uses Caddy's own certificate authority, which it creates in its data directory the first time a site needs it:

```console runnable
$ ls ~/.local/share/caddy/pki/authorities/local/
intermediate.crt  intermediate.key  root.crt  root.key
$ openssl x509 -noout -subject -enddate -in ~/.local/share/caddy/pki/authorities/local/root.crt
subject=CN=Caddy Local Authority - 2026 ECC Root
notAfter=Sep 27 09:20:11 2036 GMT
$ openssl x509 -noout -subject -enddate -in ~/.local/share/caddy/pki/authorities/local/intermediate.crt
subject=CN=Caddy Local Authority - ECC Intermediate
notAfter=Nov 25 09:20:11 2026 GMT
```
<!-- capture: both subjects and dates (the root's year is the year it was made; the intermediate lasts 7 days) -->

A **root** that lives about ten years and an **intermediate** that lives seven days (the `pki` option `intermediate_lifetime`, default `7d`), both with ECC keys. Caddy signs site certificates with the intermediate and replaces it before it runs out. The root's key never leaves this folder, which is why the data directory "must not be treated as a cache".

```console runnable
$ i=0; until curl -sS -m 10 -w '\n' --cacert ~/.local/share/caddy/pki/authorities/local/root.crt https://admin.example.test:8380/ 2>/dev/null || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
admin, over Caddy's local CA
$ curl -sS -m 10 https://admin.example.test:8380/
curl: (60) SSL certificate problem: unable to get local issuer certificate
More details here: https://curl.se/docs/sslcerts.html

curl failed to verify the legitimacy of the server and therefore could not
establish a secure connection to it. To learn more about this situation and
how to fix it, please visit the webpage mentioned above.
$ echo | timeout 10 openssl s_client -connect 127.0.0.1:8380 -servername admin.example.test 2>/dev/null | openssl x509 -noout -issuer -dates -ext subjectAltName
issuer=CN=Caddy Local Authority - ECC Intermediate
notBefore=Nov 18 09:20:12 2026 GMT
notAfter=Nov 18 21:20:12 2026 GMT
X509v3 Subject Alternative Name: critical
    DNS:admin.example.test
```
<!-- capture: the first curl's answer, curl's error text for the untrusted root, and the leaf's issuer, 12-hour lifetime and SAN -->

- The **first command** asks until the site answers, trusting Caddy's root with **`--cacert`**: the certificate is made in the background right after start, so the first handshake may come too early. **`-w '\n'`** adds the newline `respond` does not send.
- **Without `--cacert`**, curl checks the certificate against the system's trust store, which holds the lab's own CA but not Caddy's, and refuses: error 60.
- **`openssl s_client -connect 127.0.0.1:8380 -servername admin.example.test`** opens a TLS connection with that name in the SNI extension, which is how Caddy chooses a certificate. `echo |` closes the connection once the handshake is done, and `timeout 10` bounds it. The second `openssl x509` reads the certificate the server sent: issued by the **intermediate**, valid **12 hours** (the `internal` issuer's `lifetime`, "Default: `12h`"), for the one name in its **Subject Alternative Name**. Caddy renews it long before that, with no one noticing: short lifetimes cost nothing when renewal is automatic.

On a developer's machine, `caddy trust` installs the root in the system's trust store (with root privileges), fetching it from the admin API, and `caddy untrust` takes it out. The API also hands the root to anyone who asks on this machine, the easiest way to get it into a test client:

```console runnable
$ curl -sS -m 10 localhost:2019/pki/ca/local | jq '{id, name, root_common_name, intermediate_common_name}'
{
  "id": "local",
  "name": "Caddy Local Authority",
  "root_common_name": "Caddy Local Authority - 2026 ECC Root",
  "intermediate_common_name": "Caddy Local Authority - ECC Intermediate"
}
$ curl -sS -m 10 localhost:2019/pki/ca/local | jq -r .root_certificate | openssl x509 -noout -subject
subject=CN=Caddy Local Authority - 2026 ECC Root
```
<!-- capture: the four fields as 2.11.9 returns them -->

The redirect site on 8381:

```console runnable
$ curl -sS -m 10 -D - -o /dev/null 'http://admin.example.test:8381/report?week=46' | tr -d '\r'
HTTP/1.1 308 Permanent Redirect
Connection: close
Location: https://admin.example.test:8380/report?week=46
Server: Caddy
Date: Wed, 18 Nov 2026 09:21:40 GMT
Content-Length: 0

```
<!-- capture: the status line and headers -->

**308**, a permanent redirect that keeps the method and body (a POST stays a POST), to the same path and query on the HTTPS site, and `Connection: close`. The `:8380` in `Location` is deliberate in Caddy's source: it adds the port unless the port is 80, 443, `http_port` or `https_port`, because a client cannot be told to use another HTTPS port than the one it expects. Had this file set `https_port 8380`, the redirect would point at `https://admin.example.test/`, port 443, where nginx answers. nginx's version of the redirect is a server you write yourself, `return 308 https://$host$request_uri;`, and with a port other than 443 you write it into the URL too.

Two global options change the local CA's role: **`local_certs`** makes every site use it, the usual setting for a development machine, and the `pki` block renames the CA or changes its lifetimes.

## Certificates from Pebble

Now a real ACME exchange, with Pebble, the lab's test CA ([[certificates-and-acme]] set it up for nginx). Start it, if it is not running:

```console runnable
$ nlab acme
pebble: directory https://localhost:14000/dir (API certificate's root /etc/nlab/pebble/pebble.minica.pem), DNS on 127.0.0.1:8053, roots at https://localhost:15000/roots/0
```

Pebble checks HTTP-01 on port 80 and TLS-ALPN-01 on port 443 of the name, as a public CA does, and it finds names through the lab DNS on 127.0.0.1:8053, which answers 127.0.0.1 for every one. Both ports are nginx's. The [tls docs](https://caddyserver.com/docs/caddyfile/directives/tls) spell out the rule for a Caddy on another port: the challenge "has to happen on port 80 so you must forward packets to this alternate port". So nginx forwards port 80 for `shop.example.test` to Caddy's HTTP port:

```sh runnable
sudo tee /etc/nginx/conf.d/to-caddy.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;

    location / {
        proxy_pass http://127.0.0.1:8381;
        proxy_set_header Host $host;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

- **`proxy_pass http://127.0.0.1:8381;`**: everything for this name on port 80 goes to Caddy's HTTP port: the CA's challenge requests, and the clients Caddy will redirect.
- **`proxy_set_header Host $host;`** is required. nginx otherwise sends `Host: 127.0.0.1:8381`, and Caddy finds the challenge by the name in `Host`.

TLS-ALPN-01 cannot be forwarded this way: nginx would have to pass the raw TLS connection, which an `http` server cannot do (a `stream` server with `ssl_preread` could, [[stream-tcp-and-udp]]). So Caddy is told not to try it. The Caddyfile:

```sh runnable
tee ~/lab/Caddyfile > /dev/null <<'EOF'
{
    http_port 8381
    skip_install_trust
    acme_ca https://localhost:14000/dir
    acme_ca_root /etc/nlab/pebble/pebble.minica.pem
}

shop.example.test:8380 {
    tls {
        issuer acme {
            disable_tlsalpn_challenge
            profile default
        }
    }
    respond "shop, over ACME from Caddy"
}
EOF
nlab start caddy ~/lab/Caddyfile
```

- **`acme_ca https://localhost:14000/dir`**: "Specifies the URL to the ACME CA's directory", for every site, instead of Let's Encrypt and ZeroSSL. Let's Encrypt's staging directory is the usual value while testing a real server.
- **`acme_ca_root /etc/nlab/pebble/pebble.minica.pem`**: "Specifies a PEM file that contains a trusted root certificate for ACME CA endpoints, if not in the system trust store." **Caddy needs it here**: Pebble's API certificate is signed by a root the system does not trust, and without this line Caddy cannot connect to the directory at all. It is the twin of `ssl_trusted_certificate` in nginx's `acme_issuer`.
- **`tls { issuer acme { ... } }`**: this site's issuer, an ACME CA. It names no directory, so Caddy fills in `acme_ca` and adds `acme_ca_root` to its trusted roots; the source's `fillInGlobalACMEDefaults` does this for every ACME issuer. The same could be said in the site alone: `issuer acme https://localhost:14000/dir { trusted_roots /etc/nlab/pebble/pebble.minica.pem }`.
- **`disable_tlsalpn_challenge`**: "will disable the TLS-ALPN challenge", so Caddy asks only for HTTP-01. Left on, Caddy might try TLS-ALPN-01 first, fail on nginx's port 443, and switch to HTTP-01 on the retry: a slower start, not a failure.
- **`profile default`**: ask Pebble for its `default` profile, 90-day certificates, as nginx's `profile default;` did. ACME profiles are recent; Pebble's `shortlived`, like Let's Encrypt's, gives certificates of about six days.
- **No email**: Caddy registers an ACME account without a contact address, which Pebble and Let's Encrypt accept. The global `email` option adds one, for expiry warnings from the CA.
- **`http_port 8381`** does a second job here: Caddy also uses it as the port for its HTTP-01 answers, so the challenge arrives where its server already listens. Caddy's server answers ACME challenges "separately from any user-defined handlers", before any of the site's directives, so `respond` does not get in the way.

Fetch Pebble's root, which signs the certificates it issues, and ask until the certificate is there:

```console runnable
$ curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o ~/lab/pebble-root.pem https://localhost:15000/roots/0
$ i=0; until curl -sS -m 10 -w '\n' --cacert ~/lab/pebble-root.pem https://shop.example.test:8380/ 2>/dev/null || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
shop, over ACME from Caddy
```

What Caddy did, from its log:

```console runnable
$ jq -rR 'fromjson? | select((.logger // "") | startswith("tls")) | [.logger, .msg, (.challenge_type // .challenge // "")] | @tsv' /var/lib/nlab/log/caddy.log
tls.cache.maintenance	started background certificate maintenance	
tls	cleaning storage unit	
tls	finished cleaning storage units	
tls.obtain	acquiring lock	
tls.obtain	lock acquired	
tls.obtain	obtaining certificate	
tls.issuance.acme	waiting on internal rate limiter	
tls.issuance.acme	done waiting on internal rate limiter	
tls.issuance.acme	using ACME account	
tls.issuance.acme.acme_client	trying to solve challenge	http-01
tls.issuance.acme	served key authentication	http-01
tls.issuance.acme.acme_client	authorization finalized	
tls.issuance.acme.acme_client	validations succeeded; finalizing order	
tls.issuance.acme.acme_client	successfully downloaded available certificate chains	
tls.obtain	certificate obtained successfully	
tls.obtain	releasing lock	
```
<!-- capture: the tls lines 2.11.9 writes for one issuance, any ARI or OCSP line among them, and the challenge column -->

- **`acquiring lock`**, **`lock acquired`**: Caddy takes a lock in its storage before ordering, so several Caddy instances sharing one storage (the global `storage` option, a database or a shared folder) never order the same certificate twice. nginx's module keeps its state per machine.
- **`obtaining certificate`**, **`using ACME account`**: the order begins; the account was registered on the first use.
- **`trying to solve challenge`** with **`http-01`**, then **`served key authentication`**: Pebble came on port 80, nginx passed it on, and Caddy answered with the key authorization.
- **`validations succeeded; finalizing order`**: Caddy sent its certificate request; **`successfully downloaded available certificate chains`**: the certificate and its chain came back.

Pebble's request through nginx is in nginx's access log, the challenge's path and Caddy's 200:

```console runnable
$ grep acme-challenge /var/log/nginx/access.log | awk '{print $7, $9}'
/.well-known/acme-challenge/Q8bq9K2mY0r7xRUcB0W4w8Hn3pVv6dA1sTzF5eLgN2c 200
```
<!-- capture: one line per challenge request (Pebble may validate from more than one perspective) -->

The certificate:

```console runnable
$ echo | timeout 10 openssl s_client -connect 127.0.0.1:8380 -servername shop.example.test 2>/dev/null | openssl x509 -noout -issuer -dates
issuer=CN=Pebble Intermediate CA 3f1c27
notBefore=Nov 18 09:31:02 2026 GMT
notAfter=Feb 16 09:31:01 2027 GMT
$ curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:15000/intermediates/0 | openssl x509 -noout -subject
subject=CN=Pebble Intermediate CA 3f1c27
$ find ~/.local/share/caddy/certificates -type f | sort
/home/learner/.local/share/caddy/certificates/local/admin.example.test/admin.example.test.crt
/home/learner/.local/share/caddy/certificates/local/admin.example.test/admin.example.test.json
/home/learner/.local/share/caddy/certificates/local/admin.example.test/admin.example.test.key
/home/learner/.local/share/caddy/certificates/localhost-14000-dir/shop.example.test/shop.example.test.crt
/home/learner/.local/share/caddy/certificates/localhost-14000-dir/shop.example.test/shop.example.test.json
/home/learner/.local/share/caddy/certificates/localhost-14000-dir/shop.example.test/shop.example.test.key
```
<!-- capture: the Pebble intermediate's random suffix matches in both; 90 days; the folder names under certificates/ -->

The issuer is Pebble's intermediate, the same one `/intermediates/0` serves, and the lifetime is 90 days. In the data directory, certificates sit in a folder per issuer, named after the CA's directory URL (`localhost-14000-dir`) or `local`, then one folder per name: the certificate with its chain (`.crt`), the private key (`.key`), and a `.json` with what Caddy knows about it, such as the issuer's data and renewal information. The certificate for `admin.example.test` is still there from the previous file: storage outlives configurations.

The redirect, through nginx's port 80:

```console runnable
$ curl -sS -m 10 -D - -o /dev/null http://shop.example.test/cart | tr -d '\r' | grep -iE '^(HTTP|location|server):?'
HTTP/1.1 308 Permanent Redirect
Server: nginx/1.31.8
Location: https://shop.example.test:8380/cart
```
<!-- capture: the three lines -->

Caddy's redirect site made the 308; nginx passed it on with its own `Server` header, which it puts in place of the back end's.

## Certificates on demand

Every name so far was in the file, and Caddy got its certificate at start. **On-demand TLS** gets one at the first TLS handshake that asks for a name: the way to serve customers' own domains, which you do not know in advance. Anyone can send a handshake for any name, so the [tls docs](https://caddyserver.com/docs/caddyfile/directives/tls) warn that enabling it "in production is insecure unless you also configure" the global `on_demand_tls` with an **`ask`** URL: before issuing, Caddy requests that URL with `?domain=NAME`, and only a 2xx answer lets it go ahead. Otherwise anyone could make your server order certificates for names of their choosing, into the CA's rate limits.

The ask endpoint is yours to write. nginx can be it, with a `map` of allowed names:

```sh runnable
sudo tee /etc/nginx/conf.d/ask.conf > /dev/null <<'EOF'
map $arg_domain $caddy_may_issue {
    shop.example.test   yes;
    admin.example.test  yes;
    default             "";
}
server {
    listen 127.0.0.1:8099;

    location = /ask {
        if ($caddy_may_issue) {
            return 200;
        }
        return 404;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

- **`map $arg_domain $caddy_may_issue`**: `$arg_domain` is the query argument `domain`; the map gives `yes` for the two allowed names and an empty string for anything else ([[variables-and-maps]]).
- **`listen 127.0.0.1:8099;`**: a port on loopback only, since the question is between Caddy and you.
- **`if ($caddy_may_issue) { return 200; }`**: a variable is false when empty or `0`. `return` inside `if` in a location is one of the safe uses of `if`. Anything else gets **404**.

```console runnable
$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' 'http://127.0.0.1:8099/ask?domain=shop.example.test' 2>/dev/null)" = 200 ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done
$ for d in shop.example.test other.example.test; do curl -sS -m 10 -o /dev/null -w "$d %{http_code}\n" "http://127.0.0.1:8099/ask?domain=$d"; done
shop.example.test 200
other.example.test 404
```

The first line waits until the reloaded nginx answers. Now Caddy, with one site for any name on 8380:

```sh runnable
tee ~/lab/Caddyfile > /dev/null <<'EOF'
{
    http_port 8381
    skip_install_trust
    on_demand_tls {
        ask http://127.0.0.1:8099/ask
    }
}

https://:8380 {
    tls internal {
        on_demand
    }
    respond "made on demand for {host}"
}
EOF
nlab start caddy ~/lab/Caddyfile
```

- **`on_demand_tls { ask URL }`**: "ask will cause Caddy to make an HTTP request to the given URL" before each on-demand certificate.
- **`https://:8380`**: HTTPS, any host name, port 8380. With no name, nothing is issued at start.
- **`tls internal { on_demand }`**: this site's certificates come from the local CA, at the first handshake for each name. With an ACME issuer it works the same, with a CA's delay instead of an instant signature.
- **`{host}`** is a placeholder for the request's host name, so the answer shows which certificate was made.

```console runnable
$ curl -sS -m 10 localhost:2019/pki/ca/local | jq -r .root_certificate > ~/lab/caddy-root.pem
$ curl -sS -m 10 -w '\n' --cacert ~/lab/caddy-root.pem https://shop.example.test:8380/
made on demand for shop.example.test
$ curl -sS -m 10 -w '\n' --cacert ~/lab/caddy-root.pem --resolve other.example.test:8380:127.0.0.1 https://other.example.test:8380/
curl: (35) TLS connect error: error:0A000438:SSL routines::tlsv1 alert internal error
$ tail -n 2 /var/log/nginx/access.log | awk '{print $7, $9}'
/ask?domain=shop.example.test 200
/ask?domain=other.example.test 404
```
<!-- capture: curl's error for the refused name, and the two ask requests in nginx's log -->

- The root came from the API this time; on-demand certificates come from the same local CA.
- **`--resolve other.example.test:8380:127.0.0.1`** makes curl connect to 127.0.0.1 for a name `/etc/hosts` does not know, while still sending it in SNI and `Host`.
- `shop.example.test` was allowed and got a certificate at its first handshake; `other.example.test` was refused, and the handshake failed with a TLS alert: there is no certificate to fall back to. nginx's log shows the two questions Caddy asked.

nginx has nothing like this in open source: its certificates, from files or from the ACME module, are named in the configuration. OpenResty does it in Lua ([[forks-and-relatives]]).

## Renewal, OCSP and failures

- **Renewal.** Caddy checks its certificates every `renew_interval` (10 minutes by default) and renews when a third of the lifetime is left (`renewal_window_ratio`, default `0.3333`), about day 60 of 90, unless the CA's **ARI** answer (ACME Renewal Information) names another window, which Caddy has followed since 2.8. A renewed certificate is used for the next handshake: no reload, as with nginx's module.
- **OCSP stapling** is on by default: Caddy fetches the CA's signed "not revoked" answer, refreshes it (`ocsp_interval`, 1 hour), keeps it in the data directory with the certificate ("OCSP staples" are on the conventions page's list), and sends it in the handshake. A certificate that names no OCSP responder has nothing to staple: Pebble's here name none, and Let's Encrypt switched its OCSP service off in 2025 ([[certificates-and-acme]]). nginx staples only with `ssl_stapling on;` and a `resolver`.
- **Failures.** A failed order is retried with the other challenge, then the other CA, with growing pauses up to a day. Meanwhile a site with no certificate cannot complete a handshake, as with nginx's module. Watch the `tls` loggers in the log, and test with a staging CA first: Let's Encrypt's production rate limits are counted per registered domain.

## Next to nginx's ACME module

| | nginx with the ACME module ([[certificates-and-acme]]) | Caddy |
| --- | --- | --- |
| Turned on by | `load_module`, an `acme_issuer`, `acme_certificate` in the server, `ssl_certificate $acme_certificate;`, a `resolver`, `acme_shared_zone` | a host name in the site address |
| CA | named in each issuer (`uri`); no default | Let's Encrypt, then ZeroSSL; `acme_ca` or `issuer acme DIR` to change |
| CA's own root, if private | `ssl_trusted_certificate` in the issuer | `acme_ca_root`, or `trusted_roots` in the issuer |
| Challenges | `challenge http-01` (default) or `tls-alpn-01`, one per issuer | HTTP-01 and TLS-ALPN-01 together, switching on failure; DNS-01 with a plugin |
| Wildcards | no (no DNS-01) | yes, over DNS-01 |
| Who answers HTTP-01 | the module, in any server on port 80, before location matching | Caddy's server, before any handler |
| Redirect to HTTPS | you write `return 308 https://$host$request_uri;` | automatic, 308, on `http_port` |
| Renewal | about two thirds in, or the CA's ARI window | a third of the lifetime left, or the ARI window |
| OCSP stapling | off; `ssl_stapling on` | on by default |
| Local CA, on-demand | no | `tls internal`, `local_certs`; `on_demand` with `ask` |
| State | `/var/cache/nginx/acme_NAME/` and the shared zone, per machine | the data directory or shared `storage`, with locks for a cluster |

The difference in kind: nginx's module is a feature you configure, name by name; in Caddy, HTTPS is what a named site *is*, and the work is in saying when it should not be.

```mistakes
- **A named site on a Caddy that cannot bind port 80.** The redirect site fails to listen and the whole configuration is refused; set `http_port` (or `auto_https disable_redirects`).
- **Setting `https_port` to a non-standard port the site uses.** Redirects then drop the port and send clients to 443.
- **Forwarding port 80 to Caddy without `proxy_set_header Host $host;`.** Caddy cannot match the challenge to a name, and validation fails.
- **Leaving TLS-ALPN-01 on behind something else's port 443.** The CA reaches the wrong server; disable it or forward the raw TLS stream.
- **A private ACME CA without `acme_ca_root`.** Caddy cannot even fetch the directory.
- **On-demand TLS without `ask`.** Anyone who can point a name at the server makes it order certificates.
- **Deleting the data directory as if it were a cache.** It holds the local CA's root key and every certificate, and a lost one means new orders against the CA's rate limits.
```

## Practice

```quiz
id: ah-when
question: "Which of these Caddy site addresses get automatic HTTPS? Choose all that apply."
options:
  - text: "shop.example.test:8380"
    correct: true
  - "http://shop.example.test:8380"
  - ":8380"
  - text: "localhost"
    correct: true
explain: "A host name or IP address turns it on; the http:// scheme and an address without a name do not. localhost gets a certificate from the local CA."
```

```quiz
id: ah-http-port
question: "Caddy, running beside nginx, refuses to start a file with the site `admin.example.test:8380 { tls internal }`, naming port 80. Why, and what fixes it?"
options:
  - "tls internal needs port 80; use an ACME issuer"
  - text: "Automatic HTTPS adds a redirect site on the HTTP port, 80 by default, which nginx holds; set http_port to a free port such as 8381"
    correct: true
  - "Port 8380 is not allowed for HTTPS; use 8443"
  - "The admin API needs port 80"
explain: "auto_https disable_redirects would also do, without the redirects."
```

```quiz
id: ah-acme-ca-root
question: "Why does the Pebble configuration need `acme_ca_root /etc/nlab/pebble/pebble.minica.pem`?"
options:
  - "It is the root that signs the certificates Caddy gets"
  - text: "Pebble's API is served over HTTPS with a certificate whose root the system does not trust, so Caddy could not talk to the directory without it"
    correct: true
  - "Caddy puts it into the system trust store"
  - "It replaces the local CA's root"
explain: "The certificates Pebble issues chain to a different root, served at /roots/0. nginx's issuer needs the same file in ssl_trusted_certificate."
```

```quiz
id: ah-forward
question: "Caddy listens for HTTP on 8381, and nginx has port 80. What must nginx do for Caddy's HTTP-01 challenges to succeed?"
options:
  - "Nothing; Pebble connects to 8381"
  - text: "Proxy the name's port-80 requests to 127.0.0.1:8381 and keep the client's Host with proxy_set_header Host $host"
    correct: true
  - "Proxy port 443 to Caddy"
  - "Return 308 to https://NAME:8380"
explain: "The CA always validates HTTP-01 on port 80, by name. Caddy looks the challenge up by Host."
```

```quiz
id: ah-redirect-port
question: "With `http_port 8381` and no `https_port`, where does Caddy redirect `http://shop.example.test:8381/a?b=1` for the site `shop.example.test:8380`?"
options:
  - "302 to https://shop.example.test/a?b=1"
  - text: "308 to https://shop.example.test:8380/a?b=1"
    correct: true
  - "301 to https://shop.example.test:8381/a?b=1"
  - "It does not redirect on a non-standard port"
explain: "Caddy adds the port unless it is 80, 443, http_port or https_port."
```

```quiz
id: ah-ondemand
question: "What protects a Caddy with on-demand TLS from ordering certificates for any name someone points at it?"
options:
  - "Nothing is needed; CAs refuse unknown names"
  - text: "The ask URL in on_demand_tls: Caddy asks it with ?domain=NAME and issues only on a 2xx answer"
    correct: true
  - "skip_install_trust"
  - "The CA's rate limits"
explain: "Rate limits are exactly what an attacker would exhaust. In this lesson nginx answered the question with a map."
```

```task
id: ah-local
title: A site on the local CA
goal: |
  Write `/home/learner/lab/Caddyfile` and start Caddy with it, so that:

  - `https://static.example.test:8380/` answers `static, over the local CA` with a certificate from **Caddy's local CA**;
  - `http://static.example.test:8381/` redirects to the HTTPS site;
  - Caddy does not try to install its root into the trust store.
hints:
  - "In the global options: `http_port 8381` and `skip_install_trust`."
  - "The site: `static.example.test:8380 { tls internal; respond \"...\" }`, with each directive on its own line."
  - "Test with `curl -sS -m 10 --cacert ~/.local/share/caddy/pki/authorities/local/root.crt https://static.example.test:8380/`."
checks:
  - name: The certificate comes from Caddy's local CA
    run: |
      echo | timeout 10 openssl s_client -connect 127.0.0.1:8380 -servername static.example.test 2>/dev/null | openssl x509 -noout -issuer 2>&1 | sed -n 's/.*CN *= *//p'
    expect: Caddy Local Authority - ECC Intermediate
    within: 30
  - name: The site answers over HTTPS, trusted through the local root
    run: |
      curl -sS -m 10 --cacert /home/learner/.local/share/caddy/pki/authorities/local/root.crt https://static.example.test:8380/ 2>&1
    expect: static, over the local CA
    within: 30
  - name: Port 8381 redirects to the HTTPS site
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}' http://static.example.test:8381/x 2>&1
    expect: 308 https://static.example.test:8380/x
    within: 30
solution: |
  tee ~/lab/Caddyfile > /dev/null <<'EOF'
  {
      http_port 8381
      skip_install_trust
  }

  static.example.test:8380 {
      tls internal
      respond "static, over the local CA"
  }
  EOF
  nlab start caddy ~/lab/Caddyfile
```

```task
id: ah-pebble
title: A Pebble certificate for the shop
goal: |
  Pebble is running (the setup started it if needed). Get Caddy a certificate for `shop.example.test` from Pebble over HTTP-01:

  - `https://shop.example.test:8380/` answers `shop, over ACME`, with a certificate issued by Pebble;
  - nginx passes port 80 for `shop.example.test` to Caddy's HTTP port 8381 (in `/etc/nginx/conf.d/to-caddy.conf`), so that `http://shop.example.test/cart` redirects to `https://shop.example.test:8380/cart`.

  Caddy's file is `/home/learner/lab/Caddyfile`. Pebble's directory is `https://localhost:14000/dir`; its API certificate's root is `/etc/nlab/pebble/pebble.minica.pem`.
hints:
  - "Global options: `http_port 8381`, `acme_ca https://localhost:14000/dir` and `acme_ca_root /etc/nlab/pebble/pebble.minica.pem`."
  - "In the site, `tls { issuer acme { disable_tlsalpn_challenge } }`: Pebble would test TLS-ALPN-01 on nginx's port 443."
  - "nginx: a `listen 80;` server for `shop.example.test` with `proxy_pass http://127.0.0.1:8381;` and `proxy_set_header Host $host;`, then `sudo nginx -t && sudo nginx -s reload`."
setup: |
  @include shared/pebble-up.sh
checks:
  - name: The certificate is issued by Pebble's intermediate
    run: |
      p=$(curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:15000/intermediates/0 2>&1 | openssl x509 -noout -subject 2>&1 | sed -n 's/.*CN *= *//p')
      s=$(echo | timeout 10 openssl s_client -connect 127.0.0.1:8380 -servername shop.example.test 2>/dev/null | openssl x509 -noout -issuer 2>&1 | sed -n 's/.*CN *= *//p')
      if [ -n "$p" ] && [ "$s" = "$p" ]; then echo "issued by Pebble"; else echo "served issuer: ${s:-none}; Pebble's intermediate: ${p:-unknown}"; fi
    expect: issued by Pebble
    within: 90
  - name: The site answers, trusted through Pebble's root
    run: |
      r=$(mktemp); curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o "$r" https://localhost:15000/roots/0 2>&1; curl -sS -m 10 --cacert "$r" https://shop.example.test:8380/ 2>&1; rm -f "$r"
    expect: shop, over ACME
    within: 90
  - name: Port 80 redirects through nginx to Caddy's HTTPS site
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}' http://shop.example.test/cart 2>&1
    expect: 308 https://shop.example.test:8380/cart
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/to-caddy.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;

      location / {
          proxy_pass http://127.0.0.1:8381;
          proxy_set_header Host $host;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
  tee ~/lab/Caddyfile > /dev/null <<'EOF'
  {
      http_port 8381
      skip_install_trust
      acme_ca https://localhost:14000/dir
      acme_ca_root /etc/nlab/pebble/pebble.minica.pem
  }

  shop.example.test:8380 {
      tls {
          issuer acme {
              disable_tlsalpn_challenge
          }
      }
      respond "shop, over ACME"
  }
  EOF
  nlab start caddy ~/lab/Caddyfile
```
