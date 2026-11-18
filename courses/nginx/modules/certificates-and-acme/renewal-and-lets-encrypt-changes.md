---
id: renewal-and-lets-encrypt-changes
title: "Renewal, monitoring and Let's Encrypt's changes"
summary: "Certificates are getting shorter, and the CA now tells clients when to renew. Compare when the module, certbot and acme.sh renew, make Pebble move a certificate's renewal window and watch nginx renew at once, watch expiry from the outside as a share of the lifetime, and go through what Let's Encrypt changed since 2025: OCSP gone, expiry emails gone, profiles, 45-day certificates, no client-authentication certificates. Then use OCSP stapling where OCSP still exists, from a file and from a responder, and compare certificate automation across servers and CDNs."
minutes: 45
objectives:
  - "Say when the module, certbot and acme.sh renew, and what Let's Encrypt asks of a client that renews and retries"
  - "Read a certificate's ARI window, move it with Pebble, and make nginx's module renew at once"
  - "Monitor expiry from the served certificate as a share of its lifetime"
  - "Know Let's Encrypt's changes from 2025 to 2029: OCSP, expiry emails, profiles, lifetimes, authorization reuse and client authentication"
  - "Staple OCSP responses with `ssl_stapling`, `ssl_stapling_file`, `ssl_stapling_responder` and `ssl_stapling_verify`, in http and stream, and know why Let's Encrypt certificates cannot be stapled"
  - "Compare certificate automation in Apache httpd, HAProxy, Caddy, Traefik, Envoy, Angie and the CDNs"
sources:
  - title: "Let's Encrypt: Integration Guide"
    url: https://letsencrypt.org/docs/integration-guide/
  - title: "RFC 9773: ACME Renewal Information (ARI) Extension"
    url: https://www.rfc-editor.org/rfc/rfc9773.html
  - title: "Let's Encrypt: ARI is now an RFC"
    url: https://letsencrypt.org/2025/09/16/ari-rfc/
  - title: "Let's Encrypt: Simplifying Certificate Renewals with ARI"
    url: https://letsencrypt.org/2026/03/17/acme-renewal-information-ari/
  - title: "Let's Encrypt: Ending OCSP Support in 2025"
    url: https://letsencrypt.org/2024/12/05/ending-ocsp/
  - title: "Let's Encrypt: OCSP Service Has Reached End of Life"
    url: https://letsencrypt.org/2025/08/06/ocsp-service-has-reached-end-of-life/
  - title: "Let's Encrypt: Ending Support for Expiration Notification Emails"
    url: https://letsencrypt.org/2025/01/22/ending-expiration-emails/
  - title: "Let's Encrypt: Ending TLS Client Authentication Certificate Support in 2026"
    url: https://letsencrypt.org/2025/05/14/ending-tls-client-authentication/
  - title: "Let's Encrypt: Decreasing Certificate Lifetimes to 45 Days"
    url: https://letsencrypt.org/2025/12/02/from-90-to-45/
  - title: "Let's Encrypt: Rate Limits and 45-Day Certificates"
    url: https://letsencrypt.org/2026/02/24/rate-limits-45-day-certs/
  - title: "Let's Encrypt: Profiles"
    url: https://letsencrypt.org/docs/profiles/
  - title: "Let's Encrypt: Certificate Lifetimes"
    url: https://letsencrypt.org/docs/cert-lifetimes/
  - title: "nginx: ngx_http_ssl_module (ssl_stapling)"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html
  - title: "nginx: ngx_stream_ssl_module (ssl_stapling)"
    url: https://nginx.org/en/docs/stream/ngx_stream_ssl_module.html
  - title: "nginx: Module ngx_http_acme_module"
    url: https://nginx.org/en/docs/http/ngx_http_acme_module.html
  - title: "openssl-ocsp(1), OpenSSL 3.5"
    url: https://raw.githubusercontent.com/openssl/openssl/openssl-3.5/doc/man1/openssl-ocsp.pod.in
  - title: "Pebble: wfe/wfe.go (renewalInfo and set-renewal-info)"
    url: https://github.com/letsencrypt/pebble/blob/main/wfe/wfe.go
  - title: "Apache httpd: mod_md"
    url: https://httpd.apache.org/docs/2.4/mod/mod_md.html
  - title: "HAProxy 3.2: Configuration Manual (12.8. ACME)"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "HAProxy 3.2: Management Guide (acme renew, acme status)"
    url: https://docs.haproxy.org/3.2/management.html
  - title: "Caddy: Automatic HTTPS"
    url: https://caddyserver.com/docs/automatic-https
  - title: "Traefik: ACME certificate resolvers"
    url: https://doc.traefik.io/traefik/reference/install-configuration/tls/certificate-resolvers/acme/
  - title: "Envoy: Secret discovery service (SDS)"
    url: https://github.com/envoyproxy/envoy/blob/main/docs/root/configuration/security/secret.rst
  - title: "Angie: ACME"
    url: https://en.angie.software/angie/docs/configuration/modules/http/http_acme/
  - title: "Cloudflare: Universal SSL"
    url: https://developers.cloudflare.com/ssl/edge-certificates/universal-ssl/
  - title: "cert-manager: documentation"
    url: https://cert-manager.io/docs/
  - title: "AWS Certificate Manager: Managed certificate renewal"
    url: https://docs.aws.amazon.com/acm/latest/userguide/managed-renewal.html
---

## When each client renews

Let's Encrypt's [integration guide](https://letsencrypt.org/docs/integration-guide/) asks three things of a client. Check ACME Renewal Information (ARI) "for each certificate at least twice a day". As a backstop, renew "when they have a third of their total lifetime left", or "halfway through" for certificates under 10 days. And treat a failure as something to retry, backing off to "1st retry after one minute, 2nd retry after ten minutes, 3rd retry after 100 minutes, 4th and subsequent retries after one day". Renewals do not count against its rate limits for new names, so renewing on time costs nothing.

How the clients in this module compare:

| Client | Renews without ARI | ARI |
| --- | --- | --- |
| nginx's ACME module 0.4.2 | at a random point around two thirds of the lifetime (half for 10 days or less), give or take 2% | always, since 0.4.0; the CA's window replaces its own schedule |
| certbot 4.0.0 (Ubuntu 26.04) | a third of the lifetime left, half under 10 days | no |
| certbot 4.1.0 and later | the same | yes, and an early window overrides `renew_before_expiry` |
| acme.sh 3.1.2 (Ubuntu 26.04) | 59 days after issuance, whatever the lifetime | no |
| acme.sh 3.1.4 and later | the same unless `--days`, now with a cron job every 6 hours | yes, `NO_ARI=1` turns it off |

The module also retries as the guide asks ([the fourth lesson](acme-module-in-depth)).

## ARI: the CA says when

ARI, [RFC 9773](https://www.rfc-editor.org/rfc/rfc9773.html) since September 2025, adds a `renewalInfo` resource to the directory. A client asks it about one certificate by an identifier made of the certificate's Authority Key Identifier and serial number, each base64url-encoded, joined by a dot. The answer is a `suggestedWindow` with a `start` and an `end`, and a `Retry-After` header saying when to ask again. The client renews at a random time inside the window, and the new order carries `replaces` with the old certificate's identifier. Most of the time the window sits where the client would have renewed anyway. When the CA must revoke certificates (a key leaked, a mistake in issuance), it moves the window into the past, and every client that asks renews within hours.

Set up one certificate from the module, as in [the third lesson](acme-module-first-certificate):

```sh runnable
sudo sed -i '1i load_module modules/ngx_http_acme_module.so;' /etc/nginx/nginx.conf
sudo sed -i 's|^error_log .*|error_log /var/log/nginx/error.log info;|' /etc/nginx/nginx.conf
nlab acme
mkdir -p ~/lab && curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o ~/lab/pebble-root.pem https://localhost:15000/roots/0
sudo tee /etc/nginx/conf.d/acme.conf > /dev/null <<'EOF'
resolver 127.0.0.1:8053;

acme_issuer pebble {
    uri                     https://localhost:14000/dir;
    ssl_trusted_certificate /etc/nlab/pebble/pebble.minica.pem;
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
sudo nginx -t && sudo nginx -s reload
```

```console runnable
$ i=0; until grep -q 'renewal window.*order: "shop' /var/log/nginx/error.log || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; grep -E 'certificate issued|renewal window' /var/log/nginx/error.log
2026/11/16 11:20:31 [info] 4101#4101: certificate issued, renewal scheduled at 2027-01-15T02:41:07Z, acme issuer: "pebble", order: "shop.example.test-0b6e4f2a9c71d358"
2026/11/16 11:20:31 [info] 4101#4101: CA suggested renewal window: 2027-01-14T11:20:30Z..2027-01-16T11:20:30Z, acme issuer: "pebble", order: "shop.example.test-0b6e4f2a9c71d358", identifier: "Jk0bQ2t9Hd4xV7mN1rS8wP3cF6w.ALp3T5n0Y1r8m2Q6vZ9wXg"
```
<!-- capture: the two lines; where Pebble puts its window was not read from its code (core.RenewalInfoSimple), so the sample window and the text below may need the real one -->

- **`renewal scheduled at`**: the module's own choice, about 60 days in.
- **`CA suggested renewal window: START..END`**: right after issuance the module asked Pebble, as the RFC says a client should. From now on it renews at a random point in that window, and asks again when `Retry-After` says.
- **`identifier: "..."`**: the ARI identifier, the part before the dot from the Authority Key Identifier, the part after from the serial.

Ask Pebble yourself, and note the serial nginx serves now:

```console runnable
$ id=$(grep -o 'identifier: "[^"]*"' /var/log/nginx/error.log | tail -n 1 | cut -d'"' -f2); curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -D ~/lab/ari-headers.txt "https://localhost:14000/draft-ietf-acme-ari-03/renewalInfo/$id" | jq -c .; grep -i '^retry-after' ~/lab/ari-headers.txt
{"suggestedWindow":{"start":"2027-01-14T11:20:30Z","end":"2027-01-16T11:20:30Z"}}
Retry-After: 21600

$ timeout 10 openssl s_client -connect shop.example.test:443 -servername shop.example.test < /dev/null 2>/dev/null | openssl x509 -noout -serial | tee ~/lab/serial-before.txt
serial=5A3C0E91D27B4F68
```
<!-- capture: the window, Retry-After 21600 (six hours), and the serial's form -->

- **`draft-ietf-acme-ari-03/renewalInfo/ID`**: the `renewalInfo` URL from Pebble's directory, with the identifier after a slash. The path still carries the draft's name; the protocol is the RFC's.
- **`Retry-After: 21600`**: six hours. With a CA that answers this way, the module checks each certificate four times a day.

Now play the CA that has to revoke: Pebble's management port takes a made-up answer for one certificate, here a window that ended an hour ago. The certificate itself is in the module's state directory:

```sh runnable
sudo sh -c 'cat /var/cache/nginx/acme_pebble/shop.example.test-*.crt' | python3 -c '
import datetime, json, sys
now = datetime.datetime.now(datetime.timezone.utc)
iso = lambda t: t.strftime("%Y-%m-%dT%H:%M:%SZ")
window = {"suggestedWindow": {"start": iso(now - datetime.timedelta(hours=2)), "end": iso(now - datetime.timedelta(hours=1))}}
print(json.dumps({"Certificate": sys.stdin.read(), "ARIResponse": json.dumps(window)}))
' > ~/lab/ari.json
```

- **`set-renewal-info`** on Pebble's management port (15000) takes a JSON object with the certificate in PEM (`Certificate`; Pebble reads the first certificate in it, the leaf) and the exact text `renewalInfo` should answer for it from now on (`ARIResponse`).
- **The python** builds both: a window from two hours ago to one hour ago, in RFC 3339 time.

```console runnable
$ curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o /dev/null -w '%{http_code}\n' --data @/home/learner/lab/ari.json https://localhost:15000/set-renewal-info/
200

$ curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem "https://localhost:14000/draft-ietf-acme-ari-03/renewalInfo/$(grep -o 'identifier: "[^"]*"' /var/log/nginx/error.log | tail -n 1 | cut -d'"' -f2)" | jq -c .
{"suggestedWindow":{"start":"2026-11-16T09:21:02Z","end":"2026-11-16T10:21:02Z"}}
```
<!-- capture: the 200 and the window, two hours to one hour before now -->

nginx will not see this for up to six hours: a reload keeps a ready certificate's schedule, next ARI check included. A restart does not: the module loads the certificate from its state directory and asks the CA about it at once. Stop nginx, wait for its pid file to go, and start it ([[reloads-and-upgrades]]):

```console runnable
$ sudo nginx -s quit; i=0; while [ -e /run/nginx.pid ] && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done; sudo nginx

$ i=0; until [ "$(grep -c 'certificate issued.*order: "shop' /var/log/nginx/error.log)" -ge 2 ] || [ $i -ge 90 ]; do i=$((i+1)); sleep 1; done; grep -E 'certificate issued|renewal window' /var/log/nginx/error.log | tail -n 3
2026/11/16 11:22:40 [info] 4188#4188: CA suggested renewal window: 2026-11-16T09:21:02Z..2026-11-16T10:21:02Z, acme issuer: "pebble", order: "shop.example.test-0b6e4f2a9c71d358", identifier: "Jk0bQ2t9Hd4xV7mN1rS8wP3cF6w.ALp3T5n0Y1r8m2Q6vZ9wXg"
2026/11/16 11:23:11 [info] 4188#4188: certificate issued, renewal scheduled at 2027-01-15T02:59:44Z, acme issuer: "pebble", order: "shop.example.test-0b6e4f2a9c71d358"
2026/11/16 11:23:11 [info] 4188#4188: CA suggested renewal window: 2027-01-14T11:23:10Z..2027-01-16T11:23:10Z, acme issuer: "pebble", order: "shop.example.test-0b6e4f2a9c71d358", identifier: "Jk0bQ2t9Hd4xV7mN1rS8wP3cF6w.AP1x4Yb7n2Q0r5T8wZ3mKc"

$ timeout 10 openssl s_client -connect shop.example.test:443 -servername shop.example.test < /dev/null 2>/dev/null | openssl x509 -noout -serial; cat ~/lab/serial-before.txt
serial=1F7B2C64A9E05D33
serial=5A3C0E91D27B4F68

$ curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://shop.example.test/
shop over ACME
```
<!-- capture: the three lines (the renewal should follow the window line within about 30 seconds) and two different serials -->

- **The window is in the past**, so the random point in it is too, and the module renewed on its next pass, about 30 seconds later: it never runs more often than that.
- **The same order name**: same names, same key type. The new order told Pebble it `replaces` the old certificate.
- **A new window** for the new certificate, back where Pebble normally puts it.
- **curl still trusts it**: same CA, same root; clients notice nothing.

Nothing in nginx's configuration changed and nobody ran a client. That is the point of ARI: a CA that must replace certificates in a hurry can make every ARI client do it.

## Watching expiry

Let's Encrypt stopped sending expiry emails on June 4, 2025, and suggests a monitoring service instead. Whatever you use, check the certificate the server actually sends, from outside, and measure it against its own lifetime: "fewer than 14 days left" is an emergency for a 90-day certificate and the normal state of a 6-day one. A small script that prints the share left, and fails when it falls under a sixth, which no client renewing at a third or a half should ever reach:

```sh runnable
tee ~/lab/certleft.sh > /dev/null <<'EOF'
# certleft.sh NAME [PORT]: how much of its lifetime the certificate NAME serves has left
n=$1; p=${2:-443}
d=$(timeout 10 openssl s_client -connect "$n:$p" -servername "$n" < /dev/null 2>/dev/null | openssl x509 -noout -startdate -enddate 2>/dev/null)
[ -n "$d" ] || { echo "$n: no certificate"; exit 2; }
python3 - "$n" "$d" <<'PY'
import ssl, sys, time
name, dates = sys.argv[1], dict(l.split("=", 1) for l in sys.argv[2].splitlines())
start, end = ssl.cert_time_to_seconds(dates["notBefore"]), ssl.cert_time_to_seconds(dates["notAfter"])
left = (end - time.time()) / (end - start)
print(f"{name}: {(end - time.time()) / 86400:.1f} days left, {left:.0%} of its lifetime")
sys.exit(0 if left > 1 / 6 else 1)
PY
EOF
```

```console runnable
$ sh ~/lab/certleft.sh shop.example.test; echo "exit $?"
shop.example.test: 90.0 days left, 100% of its lifetime
exit 0
```
<!-- capture: the line for a certificate issued minutes ago -->

- **`openssl x509 -noout -startdate -enddate`**: `notBefore=...` and `notAfter=...`, parsed by Python's `ssl.cert_time_to_seconds`.
- **The exit status** is what a monitoring system acts on: 0 fine, 1 renewal overdue, 2 nothing served.
- `openssl x509 -checkend SECONDS` answers a simpler question, whether the certificate expires within a fixed time. For a fleet with mixed lifetimes the share is the better alarm.

nginx's own log tells you sooner: a module failure is a `[warn]` or `[error]` line with `acme issuer:` in it ([the fourth lesson](acme-module-in-depth) lists them). `grep -E '\[(warn|error)\].*acme issuer' /var/log/nginx/error.log` is a fair first alert.

## Let's Encrypt since 2025

The largest public CA changed a great deal in two years. In order:

- **January 30, 2025**: new certificates with the OCSP Must-Staple extension refused, except for accounts that had used it before.
- **May 7, 2025**: OCSP URLs dropped from certificates, CRL URLs in their place; Must-Staple refused for everyone.
- **June 4, 2025**: no more expiry emails.
- **August 6, 2025**: the OCSP responders turned off. The reason given is privacy: an OCSP query tells the CA which site a client is visiting. At its peak the service answered "approximately 340 billion OCSP requests per month".
- **September 2025**: ARI published as RFC 9773.
- **October 1, 2025**: a `tlsclient` profile for those still needing the TLS Client Authentication EKU.
- **February 11, 2026**: the default `classic` profile drops the Client Authentication EKU. The reason is Chrome's root program, which set "a June 2026 deadline to split TLS Client and Server Authentication into separate PKIs".
- **May 13, 2026**: the `tlsserver` profile issues 45-day certificates.
- **July 8, 2026**: the `tlsclient` profile is gone; no more Let's Encrypt certificates for client authentication. Mutual TLS needs a private CA, as in [[mutual-tls-and-upstream-tls]].
- **February 10, 2027**: `classic` issues 64-day certificates, and a validation is reused for 10 days instead of 30.
- **February 16, 2028**: `classic` issues 45-day certificates, and a validation is reused for 7 hours.
- **March 15, 2029**: the CA/Browser Forum's limit of 47 days applies to every public CA.

The profiles as Let's Encrypt describes them:

| Profile | Lifetime | Validation reused for | Common Name | Names | Identifiers |
| --- | --- | --- | --- | --- | --- |
| `classic` (the default) | 90 days, then 64, then 45 | 30 days, then 10, then 7 hours | yes, if the CSR asks | 100 | DNS |
| `tlsserver` | 45 days | 7 hours | no | 25 | DNS |
| `shortlived` | 160 hours | 7 hours | no | 25 | DNS and IP |

What follows for an nginx server:

- **A validation every renewal.** With 7-hour reuse, each renewal proves control again: port 80 (or 443 for tls-alpn-01) must stay reachable for the CA, not just on the first day.
- **Renewal on the CA's schedule.** A client that renews a fixed number of days after issuance, like acme.sh 3.1.2's 59, lets a 45-day certificate expire. A share of the lifetime, or ARI, keeps working whatever the CA issues.
- **No OCSP for Let's Encrypt certificates**, so nothing to staple. Revocation information is in CRLs only; Let's Encrypt says websites and their visitors are not affected, and a server has no part in it.

## OCSP stapling, where OCSP is left

OCSP lets a client ask the CA whether a certificate has been revoked. Stapling moves the query to the server: nginx fetches a signed OCSP response from the CA's responder, keeps it, and sends it inside the TLS handshake, so clients need not ask, and the CA does not learn who visits which site. Let's Encrypt has no OCSP any more, and its notice was blunt about the servers' side: "popular web servers still implement OCSP Stapling in ways that create serious risks of downtime". Other CAs and private CAs may still run responders, and nginx still staples.

`ssl_stapling on | off;` (default `off`, since 1.3.7) turns it on for a server. It needs the certificate of the issuer, from the chain in the `ssl_certificate` file or from `ssl_trusted_certificate`, and the responder's URL from the certificate. Try it with a lab-CA certificate:

```console runnable
$ nlab cert admin.example.test
/home/learner/lab/certs/admin.example.test.crt and admin.example.test.key for admin.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```
<!-- capture: nlab cert's line -->

```sh runnable
sudo tee /etc/nginx/conf.d/stapling.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name admin.example.test;

    ssl_certificate     /home/learner/lab/certs/admin.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/admin.example.test.key;

    ssl_stapling on;

    default_type text/plain;
    return 200 "admin, stapled\n";
}
EOF
```

```console runnable
$ sudo nginx -t
nginx: [warn] "ssl_stapling" ignored, issuer certificate not found for certificate "/home/learner/lab/certs/admin.example.test.crt"
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ sudo sed -i 's|^    ssl_stapling on;|    ssl_trusted_certificate /etc/nlab/ca/ca.crt;\n    ssl_stapling on;|' /etc/nginx/conf.d/stapling.conf && sudo nginx -t
nginx: [warn] "ssl_stapling" ignored, no OCSP responder URL in the certificate "/home/learner/lab/certs/admin.example.test.crt"
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: the first warning holds only if nlab cert's file has the leaf alone; with the lab CA in it, both runs print the second warning -->

nginx looks for the issuer first in the `ssl_certificate` file after the leaf, then among the certificates it trusts, and for the URL in the leaf.

- **`issuer certificate not found`**: the file has the leaf alone, and the issuer, the lab root, is nowhere nginx looks. `ssl_trusted_certificate` supplies it without sending it to clients.
- **`no OCSP responder URL in the certificate`**: the certificate has no Authority Information Access extension with an OCSP URL, exactly like every Let's Encrypt certificate since May 2025. Both are warnings: nginx starts and simply does not staple.

### A response from a file

`ssl_stapling_file file;` (since 1.3.7): "the stapled OCSP response will be taken from the specified file instead of querying the OCSP responder", in DER "as produced by the `openssl ocsp` command". The lab CA's key is yours, so you can play the responder. `openssl ocsp` answers from an index file in the format of `openssl ca`: one line per certificate, tab-separated, with its status (`V` for valid), expiry as `YYMMDDHHMMSSZ`, an empty revocation date, the serial in hex, a file name (`unknown`) and the subject:

```sh runnable
mkdir -p ~/lab/ocsp
c=/home/learner/lab/certs/admin.example.test.crt
serial=$(openssl x509 -in $c -noout -serial | cut -d= -f2)
exp=$(python3 -c 'import ssl, sys, time; print(time.strftime("%y%m%d%H%M%SZ", time.gmtime(ssl.cert_time_to_seconds(sys.argv[1]))))' "$(openssl x509 -in $c -noout -enddate | cut -d= -f2)")
printf 'V\t%s\t\t%s\tunknown\t/CN=admin.example.test\n' "$exp" "$serial" > ~/lab/ocsp/index.txt
openssl ocsp -issuer /etc/nlab/ca/ca.crt -cert $c -no_nonce -reqout ~/lab/ocsp/admin.req
openssl ocsp -index ~/lab/ocsp/index.txt -CA /etc/nlab/ca/ca.crt -rsigner /etc/nlab/ca/ca.crt -rkey /etc/nlab/ca/ca.key -reqin ~/lab/ocsp/admin.req -respout ~/lab/ocsp/admin.ocsp -ndays 1
```

- **The first `openssl ocsp`** is a client: a request about `-cert` issued by `-issuer`, without a nonce, written to a file instead of sent.
- **The second** is the responder: `-index` switches it to responder mode; `-CA` is the CA the index belongs to; `-rsigner` and `-rkey` sign the answer (here the CA itself); `-reqin` and `-respout` read the request from a file and write the response to one; `-ndays 1` sets `nextUpdate` a day ahead.

```console runnable
$ openssl ocsp -respin ~/lab/ocsp/admin.ocsp -resp_text -noverify | grep -E 'Response Status|Cert Status|Update'
    OCSP Response Status: successful (0x0)
    Cert Status: good
    This Update: Nov 16 11:40:02 2026 GMT
    Next Update: Nov 17 11:40:02 2026 GMT
```
<!-- capture: the four lines and their indentation -->

Point nginx at it:

```console runnable
$ sudo sed -i 's|^    ssl_stapling on;|&\n    ssl_stapling_file /home/learner/lab/ocsp/admin.ocsp;|' /etc/nginx/conf.d/stapling.conf && sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until timeout 10 openssl s_client -connect admin.example.test:443 -servername admin.example.test -status < /dev/null > ~/lab/ocsp/s_client.txt 2>/dev/null; grep -q 'Cert Status' ~/lab/ocsp/s_client.txt || [ $i -ge 10 ]; do i=$((i+1)); sleep 1; done; grep -E 'OCSP response:|Response Status|Cert Status' ~/lab/ocsp/s_client.txt
OCSP response: 
    OCSP Response Status: successful (0x0)
    Cert Status: good
```
<!-- capture: the lines s_client -status prints for a stapled response -->

- **`-status`**: s_client asks for a stapled response and prints it; without one it prints `OCSP response: no response sent`.
- **The warning is gone**: with a file, nginx needs neither the issuer nor a responder URL.
- **nginx never looks at the file again** until a reload, and never checks how old the response is. A file is for when nginx cannot reach the responder; something else must fetch a new response before `nextUpdate` and reload, or clients that check will reject a stale one.

### From a responder

`ssl_stapling_responder url;` (since 1.3.7) "Overrides the URL of the OCSP responder specified in the Authority Information Access certificate extension". "Only `http://` OCSP responders are supported", since OCSP is signed and needs no TLS. Run `openssl ocsp` as a real responder on port 8888 for five minutes, and point nginx at it:

```console runnable
$ (setsid timeout 300 openssl ocsp -index /home/learner/lab/ocsp/index.txt -port 8888 -CA /etc/nlab/ca/ca.crt -rsigner /etc/nlab/ca/ca.crt -rkey /etc/nlab/ca/ca.key -ndays 1 > /home/learner/lab/ocsp/responder.log 2>&1 &); i=0; until ss -Hltn '( sport = :8888 )' | grep -q . || [ $i -ge 10 ]; do i=$((i+1)); sleep 1; done; ss -Hltn '( sport = :8888 )' | wc -l
1
```

```sh runnable
sudo tee /etc/nginx/conf.d/stapling.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name admin.example.test;

    ssl_certificate     /home/learner/lab/certs/admin.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/admin.example.test.key;

    ssl_trusted_certificate /etc/nlab/ca/ca.crt;
    ssl_stapling            on;
    ssl_stapling_responder  http://127.0.0.1:8888/;
    ssl_stapling_verify     on;

    default_type text/plain;
    return 200 "admin, stapled\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until timeout 10 openssl s_client -connect admin.example.test:443 -servername admin.example.test -status < /dev/null > ~/lab/ocsp/s_client.txt 2>/dev/null; grep -q 'Cert Status: good' ~/lab/ocsp/s_client.txt || [ $i -ge 20 ]; do i=$((i+1)); sleep 1; done; grep -E 'OCSP response:|Response Status|Cert Status' ~/lab/ocsp/s_client.txt
OCSP response: 
    OCSP Response Status: successful (0x0)
    Cert Status: good
```
<!-- capture: the three lines -->

- **The loop** keeps the output of the first handshake that came back with a staple. Each worker fetches its own response, and only after its first handshake, which goes out without one: the ones before printed `OCSP response: no response sent`, and with several workers there can be a few.
- **`ssl_stapling_verify on;`** (default `off`, since 1.3.7): check the response's signature before stapling it, which needs "the certificate of the server certificate issuer, the root certificate, and all intermediate certificates" in `ssl_trusted_certificate`. A response that fails is not stapled and the reason is logged.
- **The URL has an address**, so nginx resolved nothing. With a name, as in real certificates, nginx needs `resolver`, which never reads `/etc/hosts` (in the lab, `resolver 127.0.0.1:8053;`).

Three limits worth knowing:

- **Certificates loaded through variables are not stapled**, `$acme_certificate` included: nginx sets stapling up for the certificates it loads with the configuration.
- **`ssl_stapling` cannot be combined with `ssl_certificate_compression`** (since 1.29.1, [[tls-in-nginx]]); `nginx -t` refuses it.
- **The stream module has the same four**: `ssl_stapling`, `ssl_stapling_file`, `ssl_stapling_responder` and `ssl_stapling_verify`, in `stream` and its `server` blocks, since 1.27.2, for TLS that nginx terminates in front of a TCP service ([[stream-tcp-and-udp]]).

```console runnable
$ sudo rm /etc/nginx/conf.d/stapling.conf && sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

Checking the OCSP status of client certificates is the other side of the same protocol, `ssl_ocsp`, in [[mutual-tls-and-upstream-tls]].

## How others do it

| | ACME client built in | Challenges | Renews | ARI | A new certificate takes effect |
| --- | --- | --- | --- | --- | --- |
| **nginx** | the ACME module, a separate package (0.4.2 in the lab) | http-01, tls-alpn-01 | about two thirds in, half for short certificates | yes | at once, from shared memory |
| **Apache httpd** | mod_md (`MDomain`) | tls-alpn-01, http-01, dns-01 through `MDChallengeDns01` | `MDRenewWindow 33%`: a third of the lifetime left | `MDRenewViaARI on`, the default | after a graceful restart: "A graceful server restart now is recommended" |
| **HAProxy** | `acme` sections, experimental in 3.2 (`expose-experimental-directives`) | http-01; dns-01 needs the Data Plane API or another tool | when a twelfth of the lifetime is left, checked every 12 hours; `acme renew` on the CLI | n/a | in memory; written to disk only with `dump ssl cert` |
| **Caddy** | yes, on by default for every site with a name | http-01, tls-alpn-01, dns-01 (wildcards) | n/a | n/a | at once |
| **Traefik** | certificate resolvers | `httpChallenge`, `tlsChallenge`, `dnsChallenge` | 30 days before expiry for the default 90-day certificates; `certificatesDuration` tells it other lifetimes | n/a | at once; stored in `acme.json` |
| **Envoy** | no | n/a | n/a | n/a | certificates come over SDS, or from files Envoy watches and reloads |
| **Angie** | `acme_client` | `challenge=http`, `alpn` or `dns` (it answers the CA's DNS queries itself) | `renew_before_expiry`, default 30 days | n/a | at once, through `$acme_cert_<name>` |
| **Cloudflare** | the CDN issues and renews Universal SSL certificates for every active domain | n/a | automatic | n/a | at the edge only |
| **AWS ACM** | Amazon-issued certificates for its load balancers and CloudFront | DNS or email validation | automatic with DNS validation, else expiry emails; imported certificates, and those ACM issues through ACME, are not renewed by ACM | n/a | on the AWS services using them |

A dash means the documents read for this lesson say nothing about it. Sources: Apache's [mod_md](https://httpd.apache.org/docs/2.4/mod/mod_md.html); HAProxy's [configuration manual](https://docs.haproxy.org/3.2/configuration.html) and [management guide](https://docs.haproxy.org/3.2/management.html); Caddy's [Automatic HTTPS](https://caddyserver.com/docs/automatic-https); Traefik's [ACME resolvers](https://doc.traefik.io/traefik/reference/install-configuration/tls/certificate-resolvers/acme/); Envoy's [SDS documentation](https://github.com/envoyproxy/envoy/blob/main/docs/root/configuration/security/secret.rst); cert-manager's [documentation](https://cert-manager.io/docs/); Angie's [ACME module](https://en.angie.software/angie/docs/configuration/modules/http/http_acme/); Cloudflare's [Universal SSL](https://developers.cloudflare.com/ssl/edge-certificates/universal-ssl/); AWS's [managed renewal](https://docs.aws.amazon.com/acm/latest/userguide/managed-renewal.html).

What stands out:

- **Who uses ARI.** Of the servers, nginx's module and mod_md say they follow the CA's window. Angie and Traefik document a margin of 30 days before expiry: for a 45-day certificate that is renewal after 15 days, and for a 6-day one a renewal at every check, unless changed. HAProxy waits for the last twelfth of the lifetime, later than any CA asks.
- **dns-01 and wildcards.** nginx's module is the only one here with no dns-01 at all, and HAProxy needs an outside tool for it. Angie answers the CA's DNS queries itself, as an authoritative server for the challenge names; Caddy and Traefik use DNS provider plugins; Apache runs a command you supply.
- **Taking effect.** nginx's module, Caddy, Traefik and Angie swap certificates in memory. Apache needs a graceful restart, and HAProxy 3.2 keeps what it gets in memory, so a restart loses it unless dumped.
- **Envoy has no ACME client**: something else (cert-manager in Kubernetes, which Traefik's docs also recommend for running several instances) gets certificates and hands them to Envoy over SDS or files.
- **CDNs** issue their own certificates for the edge; the origin behind them still needs one of its own, from any of the above ([[cdns-and-cloud-load-balancers]]).

When you would pick each, for this job:

- **nginx**: nginx terminates TLS for names reachable on 80 or 443, and you want certificates without another program; add certbot or acme.sh for wildcards.
- **Apache httpd**: the same for sites already on Apache, with dns-01 through a script and stapling of its own (`MDStapling`).
- **HAProxy**: TLS termination in HAProxy itself, once its ACME support leaves the experimental stage; until then, certificates from outside.
- **Caddy**: HTTPS with no certificate work at all, including certificates obtained during the first handshake for names you cannot list ahead (on-demand TLS, behind an "ask" endpoint).
- **Traefik**: certificates attached to routes that come from containers, on a single instance.
- **Envoy**: a fleet configured over xDS, with certificates from a control plane.
- **Angie**: nginx-style configuration with ACME that also does wildcards.
- **A CDN or ACM**: certificates for the edge or the cloud load balancer you never handle, while nginx behind them keeps its own.

```mistakes
- **Restarting to pick up a renewed certificate from the module.** It is already served; only an ARI check forced early needs a restart.
- **A fixed "days left" alarm.** It fires all the time for 6-day certificates and means something different for every other lifetime; alarm on the share of the lifetime.
- **Expecting expiry emails from Let's Encrypt.** They ended in June 2025.
- **Turning on `ssl_stapling` for Let's Encrypt certificates.** They have no OCSP URL; nginx warns and staples nothing.
- **An OCSP response file nobody refreshes.** nginx staples it forever; clients reject it after `nextUpdate`.
- **Let's Encrypt certificates for mutual TLS.** They no longer carry the Client Authentication EKU; use a private CA.
- **Assuming validations are reused.** From 2028 every renewal validates again, so the challenge path must keep working.
```

## Practice

```quiz
id: rl-ari
question: "What does an ACME server's `renewalInfo` answer about a certificate?"
options:
  - "Whether it is revoked"
  - text: "A suggested window, start and end, in which to renew it, and in `Retry-After` when to ask again"
    correct: true
  - "Its remaining lifetime in days"
  - "The profile it was issued under"
explain: "RFC 9773. The client renews at a random time in the window; a CA that must revoke moves the window into the past."
```

```quiz
id: rl-reload
question: "Pebble's window for a certificate the module holds has just been moved into the past. What makes nginx renew it at once?"
options:
  - "`nginx -s reload`"
  - text: "Restarting nginx: the module loads the certificate from its state directory and asks the CA at once"
    correct: true
  - "Nothing; it renews within 30 seconds anyway"
  - "Deleting the shared zone"
explain: "A reload keeps ready certificates' schedules, the next ARI check included; otherwise the module asks again when `Retry-After` says."
```

```quiz
id: rl-monitor
question: "Your monitoring alerts when a certificate has fewer than 14 days left. What happens when you move to 6-day certificates?"
options:
  - "Nothing changes"
  - text: "It alerts on every certificate all the time; the alarm should be a share of the lifetime"
    correct: true
  - "It never alerts"
  - "The CA sends the alerts instead"
explain: "A 6-day certificate always has fewer than 14 days left. A share (here under a sixth) works for any lifetime."
```

```quiz
id: rl-le-stapling
question: "You add `ssl_stapling on;` to a server with a Let's Encrypt certificate issued in 2026. What happens?"
options:
  - "Clients get a stapled response"
  - "`nginx -t` fails"
  - text: "nginx warns that the certificate has no OCSP responder URL and staples nothing"
    correct: true
  - "nginx queries Let's Encrypt's CRLs instead"
explain: "Let's Encrypt removed OCSP URLs in May 2025 and turned the responders off in August 2025."
```

```quiz
id: rl-stapling-file
question: "A server staples from `ssl_stapling_file`. The response's `nextUpdate` passed yesterday. What does nginx do?"
options:
  - "Fetches a new response from the responder"
  - "Stops stapling"
  - text: "Keeps sending the old response until a reload reads a new file"
    correct: true
  - "Refuses handshakes"
explain: "nginx reads the file at configuration time and never checks its age. Something else must refresh the file and reload."
```

```quiz
id: rl-clientauth
question: "A service authenticates its clients with certificates from Let's Encrypt. What changed in 2026?"
options:
  - "Nothing: certificates still carry both uses"
  - text: "Let's Encrypt stopped issuing certificates with the TLS Client Authentication EKU; client certificates need another CA, typically a private one"
    correct: true
  - "Client certificates now need the `shortlived` profile"
  - "Client certificates must be stapled"
explain: "`classic` dropped the EKU on February 11, 2026, and the `tlsclient` profile ended on July 8, 2026."
```

```task
id: rl-staple-file
title: Staple an OCSP response from a file
goal: |
  The lab CA has signed a certificate for `admin.example.test`, `/home/learner/lab/certs/admin.example.test.crt` and `.key` (the setup makes them if missing). Make an OCSP response for it, signed by the lab CA (`/etc/nlab/ca/ca.crt` and `ca.key`), saying it is good, and save it as `/home/learner/lab/ocsp/admin.ocsp`. Write `/etc/nginx/conf.d/admin.conf`: a TLS server for `admin.example.test` on port 443 with that certificate, which staples that response from the file and answers `admin stapled`.
hints:
  - "An index line: `V`, the expiry as `YYMMDDHHMMSSZ`, an empty field, the serial from `openssl x509 -noout -serial`, `unknown`, a subject; tab-separated."
  - "`openssl ocsp -issuer ... -cert ... -no_nonce -reqout REQ`, then `openssl ocsp -index INDEX -CA CA -rsigner CA -rkey KEY -reqin REQ -respout RESP -ndays 1`."
  - "`ssl_stapling on;` and `ssl_stapling_file /home/learner/lab/ocsp/admin.ocsp;`"
setup: |
  [ -s /home/learner/lab/certs/admin.example.test.crt ] && [ -s /home/learner/lab/certs/admin.example.test.key ] || nlab cert admin.example.test > /dev/null 2>&1
  mkdir -p /home/learner/lab/ocsp
checks:
  - name: https://admin.example.test/ answers
    run: curl -sS -m 10 https://admin.example.test/ 2>&1
    expect: "admin stapled"
    within: 30
  - name: The handshake carries a good OCSP response
    run: |
      i=0; until timeout 10 openssl s_client -connect admin.example.test:443 -servername admin.example.test -status < /dev/null 2>/dev/null | grep -q 'Cert Status: good' || [ $i -ge 10 ]; do i=$((i+1)); sleep 1; done; timeout 10 openssl s_client -connect admin.example.test:443 -servername admin.example.test -status < /dev/null 2>&1 | grep -o -m 1 -E 'Cert Status: [a-z]+|no response sent'
    expect: "Cert Status: good"
  - name: The response is about the certificate served
    run: |
      s=$(timeout 10 openssl s_client -connect admin.example.test:443 -servername admin.example.test < /dev/null 2>/dev/null | openssl x509 -noout -serial 2>&1 | cut -d= -f2); timeout 10 openssl s_client -connect admin.example.test:443 -servername admin.example.test -status < /dev/null 2>/dev/null | grep -q "Serial Number: $s" && echo matches || echo "no response for serial $s"
    expect: "matches"
  - name: It comes from the file
    run: sudo nginx -T 2>/dev/null | grep -Eq '^[[:space:]]*ssl_stapling_file[[:space:]]+/home/learner/lab/ocsp/admin\.ocsp;' && echo "from the file" || echo "no ssl_stapling_file with that path"
    expect: "from the file"
solution: |
  c=/home/learner/lab/certs/admin.example.test.crt
  serial=$(openssl x509 -in $c -noout -serial | cut -d= -f2)
  exp=$(python3 -c 'import ssl, sys, time; print(time.strftime("%y%m%d%H%M%SZ", time.gmtime(ssl.cert_time_to_seconds(sys.argv[1]))))' "$(openssl x509 -in $c -noout -enddate | cut -d= -f2)")
  printf 'V\t%s\t\t%s\tunknown\t/CN=admin.example.test\n' "$exp" "$serial" > /home/learner/lab/ocsp/index.txt
  openssl ocsp -issuer /etc/nlab/ca/ca.crt -cert $c -no_nonce -reqout /home/learner/lab/ocsp/admin.req
  openssl ocsp -index /home/learner/lab/ocsp/index.txt -CA /etc/nlab/ca/ca.crt -rsigner /etc/nlab/ca/ca.crt -rkey /etc/nlab/ca/ca.key -reqin /home/learner/lab/ocsp/admin.req -respout /home/learner/lab/ocsp/admin.ocsp -ndays 1
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 443 ssl;
      server_name admin.example.test;
      ssl_certificate     /home/learner/lab/certs/admin.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/admin.example.test.key;
      ssl_stapling      on;
      ssl_stapling_file /home/learner/lab/ocsp/admin.ocsp;
      default_type text/plain;
      return 200 "admin stapled\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: rl-ari-renew
title: Renew through ARI, without touching nginx's configuration
goal: |
  The setup loaded the ACME module and wrote `/etc/nginx/conf.d/acme.conf`, which gets a certificate for `shop.example.test` from Pebble. Make nginx replace that certificate now, the way a CA would make it: give the certificate a renewal window in the past through Pebble's `set-renewal-info`, then get the module to look at it. Leave `acme.conf` as it is.
hints:
  - "The certificate is in `/var/cache/nginx/acme_pebble/shop.example.test-*.crt` (root's)."
  - "POST `{\"Certificate\": PEM, \"ARIResponse\": \"{\\\"suggestedWindow\\\": {...}}\"}` to `https://localhost:15000/set-renewal-info/`; python3's `json.dumps` builds it."
  - "A reload keeps the schedule. Stop nginx with `sudo nginx -s quit`, wait for `/run/nginx.pid` to go, and start it with `sudo nginx`."
setup: |
  t=/home/learner/lab/ari-task; mkdir -p $t
  curl -sS -m 5 -o /dev/null --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:14000/dir 2>/dev/null || nlab acme > /dev/null 2>&1
  grep -q ngx_http_acme_module /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_acme_module.so;' /etc/nginx/nginx.conf
  sudo sed -i 's|^error_log .*|error_log /var/log/nginx/error.log info;|' /etc/nginx/nginx.conf
  printf '%s\n' 'resolver 127.0.0.1:8053;' '' 'acme_issuer pebble {' '    uri                     https://localhost:14000/dir;' '    ssl_trusted_certificate /etc/nlab/pebble/pebble.minica.pem;' '    profile                 default;' '    accept_terms_of_service;' '}' '' 'acme_shared_zone zone=ngx_acme_shared:1M;' '' 'server {' '    listen 443 ssl;' '    server_name shop.example.test;' '    acme_certificate pebble;' '    ssl_certificate       $acme_certificate;' '    ssl_certificate_key   $acme_certificate_key;' '    default_type text/plain;' '    return 200 "shop over ACME\n";' '}' > $t/acme.conf
  sudo cmp -s $t/acme.conf /etc/nginx/conf.d/acme.conf || { sudo cp $t/acme.conf /etc/nginx/conf.d/acme.conf; sudo nginx -t > /dev/null 2>&1 && sudo nginx -s reload > /dev/null 2>&1; }
  i=0; until grep -q 'renewal window.*order: "shop' /var/log/nginx/error.log 2>/dev/null || [ $i -ge 90 ]; do i=$((i+1)); sleep 1; done
  [ -s $t/first-serial ] || timeout 10 openssl s_client -connect shop.example.test:443 -servername shop.example.test < /dev/null 2>/dev/null | openssl x509 -noout -serial > $t/first-serial 2>/dev/null
  [ -s $t/first-id ] || grep -o 'identifier: "[^"]*"' /var/log/nginx/error.log | cut -d'"' -f2 | python3 -c 'import base64, sys; s = int(sys.argv[1], 16); print(next((i for i in sys.stdin.read().split() if int.from_bytes(base64.urlsafe_b64decode(i.split(".")[1] + "=="), "big") == s), ""))' "$(cut -d= -f2 $t/first-serial)" > $t/first-id
  true
checks:
  - name: nginx serves a different certificate than at the start
    run: |
      a=$(cat /home/learner/lab/ari-task/first-serial 2>/dev/null); b=$(timeout 10 openssl s_client -connect shop.example.test:443 -servername shop.example.test < /dev/null 2>/dev/null | openssl x509 -noout -serial 2>&1); [ -n "$a" ] && [ -n "$b" ] && [ "$a" != "$b" ] && echo renewed || echo "still $b (first: $a)"
    expect: "renewed"
    within: 120
  - name: Pebble says the first certificate is due for renewal
    run: |
      curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem "https://localhost:14000/draft-ietf-acme-ari-03/renewalInfo/$(cat /home/learner/lab/ari-task/first-id 2>/dev/null)" 2>&1 | python3 -c 'import json, ssl, sys, time, datetime; s = sys.stdin.read(); w = json.loads(s)["suggestedWindow"]; t = datetime.datetime.strptime(w["start"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc).timestamp(); print("due" if t <= time.time() else "window starts " + w["start"])' 2>&1 | tail -n 1
    expect: "due"
  - name: acme.conf is unchanged
    run: sudo cmp -s /home/learner/lab/ari-task/acme.conf /etc/nginx/conf.d/acme.conf && echo unchanged || echo "acme.conf was changed"
    expect: "unchanged"
solution: |
  sudo sh -c 'cat /var/cache/nginx/acme_pebble/shop.example.test-*.crt' | python3 -c 'import datetime, json, sys; now = datetime.datetime.now(datetime.timezone.utc); iso = lambda t: t.strftime("%Y-%m-%dT%H:%M:%SZ"); w = {"suggestedWindow": {"start": iso(now - datetime.timedelta(hours=2)), "end": iso(now - datetime.timedelta(hours=1))}}; print(json.dumps({"Certificate": sys.stdin.read(), "ARIResponse": json.dumps(w)}))' > /home/learner/lab/ari-task/ari.json
  curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem --data @/home/learner/lab/ari-task/ari.json https://localhost:15000/set-renewal-info/
  sudo nginx -s quit
  i=0; while [ -e /run/nginx.pid ] && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done
  sudo nginx
```
