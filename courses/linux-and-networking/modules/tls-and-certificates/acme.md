---
id: acme
title: "ACME"
summary: "Certificates without a person in the loop, from Pebble, a small ACME server that runs in the lab the way Let's Encrypt runs on the internet: its directory, an account, the `http-01` challenge answered from nginx's web root by `certbot certonly --webroot`, and what goes wrong when the web root is the wrong one; what certbot keeps under `/etc/letsencrypt`, and why servers read `live/` and never `archive/`; serving the result; `certbot renew`, `--dry-run` and `--force-renewal`; deploy hooks on the command line and in `renewal-hooks/deploy/`, and which of the two survives a change; the twice-daily timer; adding a name with `--expand`; revoking and deleting; and the other challenges and clients."
minutes: 50
objectives:
  - Say what an ACME server asks of a client before it issues a certificate, and how `http-01` and `dns-01` prove a name
  - Get a certificate from an ACME server with `certbot certonly --webroot`, and find why a challenge failed
  - Point a server at the files in `/etc/letsencrypt/live`, and say what each one holds
  - Renew certificates with `certbot renew`, and reload the server after each with a deploy hook that survives later changes
  - Add a name to a certificate, and revoke or delete one
sources:
  - title: "RFC 8555: Automatic Certificate Management Environment (ACME)"
    url: https://www.rfc-editor.org/rfc/rfc8555
  - title: "Certbot User Guide"
    url: https://eff-certbot.readthedocs.io/en/stable/using.html
  - title: "Pebble"
    url: https://github.com/letsencrypt/pebble
  - title: "Let's Encrypt: Challenge Types"
    url: https://letsencrypt.org/docs/challenge-types/
resources:
  - title: "Let's Encrypt: Staging Environment"
    url: https://letsencrypt.org/docs/staging-environment/
    kind: docs
    note: "The test server to try a new setup against, with its own much higher limits and certificates no browser trusts."
  - title: "Let's Encrypt: Rate Limits"
    url: https://letsencrypt.org/docs/rate-limits/
    kind: reference
    note: "How many certificates, names, failed validations and accounts the production server allows, and how long a lockout lasts."
  - title: "RFC 9773: ACME Renewal Information (ARI) Extension"
    url: https://www.rfc-editor.org/rfc/rfc9773
    kind: spec
    note: "The `renewalInfo` URL in the directory: how a CA tells clients when to renew, ahead of a mass revocation for example."
  - title: "acme.sh"
    url: https://github.com/acmesh-official/acme.sh
    kind: tool
    note: "An ACME client written in shell, with DNS API support for well over a hundred DNS providers, for `dns-01`."
  - title: "Apache: mod_md"
    url: https://httpd.apache.org/docs/2.4/mod/mod_md.html
    kind: docs
    note: "Apache's own ACME client: `MDomain shop.test` in the configuration, and Apache gets and renews the certificate itself."
---

## An ACME server of your own

ACME, the Automatic Certificate Management Environment of RFC 8555, is how Let's Encrypt and a growing number of other CAs issue certificates: a program asks for a certificate over HTTPS, proves it controls the names in it, and gets the certificate back, with no person reading a form. The lab cannot reach Let's Encrypt, and should not try: its production server limits how often it is asked. **Pebble** is Let's Encrypt's own small ACME server for tests, and `tls-lab acme` runs it on `acme.test`, as the unit `pebble.service`:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/web-lab

$ sudo /usr/local/lib/lab/tls-lab

$ sudo /usr/local/lib/lab/tls-lab acme

$ systemctl is-active pebble
active

$ sudo ss -Hltnp 'sport = :14000 or sport = :15000'
LISTEN 0      4096   *:15000 *:* users:(("pebble",pid=361,fd=7))
LISTEN 0      4096   *:14000 *:* users:(("pebble",pid=361,fd=5))

$ cat /etc/pebble/pebble-config.json
{
  "pebble": {
    "listenAddress": "0.0.0.0:14000",
    "managementListenAddress": "0.0.0.0:15000",
    "certificate": "/etc/ssl/lab/acme.test.chain.crt",
    "privateKey": "/etc/ssl/lab/acme.test.key",
    "httpPort": 80,
    "tlsPort": 443,
    "ocspResponderURL": "",
    "externalAccountBindingRequired": false,
    "certificateValidityPeriod": 7776000
  }
}

$ curl -sS https://acme.test:14000/dir
curl: (60) SSL certificate OpenSSL verify result: unable to get local issuer certificate (20)
More details here: https://curl.se/docs/sslcerts.html

curl failed to verify the legitimacy of the server and therefore could not
establish a secure connection to it. To learn more about this situation and
how to fix it, please visit the webpage mentioned above.
```

The ACME API is HTTPS, and a client checks the server it talks to like any other. Pebble's own certificate, for `acme.test`, comes from the lab's CA, which nothing trusts yet; trusting the lab's root, as in *Trust stores*, is what lets curl and certbot talk to it:

```console runnable
$ sudo cp /srv/ca/root/ca.crt /usr/local/share/ca-certificates/lab-root.crt; sudo update-ca-certificates 2>/dev/null | grep added
1 added, 0 removed; done.

$ curl -s https://acme.test:14000/dir
{
   "keyChange": "https://acme.test:14000/rollover-account-key",
   "meta": {
      "externalAccountRequired": false,
      "termsOfService": "data:text/plain,Do%20what%20thou%20wilt"
   },
   "newAccount": "https://acme.test:14000/sign-me-up",
   "newNonce": "https://acme.test:14000/nonce-plz",
   "newOrder": "https://acme.test:14000/order-plz",
   "renewalInfo": "https://acme.test:14000/draft-ietf-acme-ari-03/renewalInfo",
   "revokeCert": "https://acme.test:14000/revoke-cert"
}
```

That is the **directory**, the one URL a client is given. Every other URL comes from it:

- **`newNonce`** hands out a nonce. Every request a client sends is signed with its account key, and carries a nonce used once, so a request seen on the way cannot be sent again.
- **`newAccount`** makes an account: a key pair of the client's, with an optional e-mail address. `termsOfService` in `meta` is what `--agree-tos` agrees to.
- **`newOrder`** asks for a certificate for a list of names.
- **`revokeCert`** revokes one, and **`keyChange`** replaces an account's key.
- **`renewalInfo`** is ACME Renewal Information, RFC 9773: the CA's say in when each certificate should be renewed.

Port 14000 is the ACME API. Port 15000 is Pebble's own, outside ACME, where a test fetches the root it signs with. The configuration file names both, the certificate Pebble serves, the ports it checks challenges on, and `certificateValidityPeriod`, 7776000 seconds, which is 90 days, the lifetime Let's Encrypt has given since it began.

## How a name is proved

An order is not a certificate yet. For each name in it, the server makes an **authorization**, and in each authorization a few **challenges**, ways of proving the name; the client answers one of them for each name:

| Challenge | What the client does | What the server checks |
|---|---|---|
| `http-01` | Serves a file at `http://NAME/.well-known/acme-challenge/TOKEN` | Fetches it, on port 80, from the address the name resolves to |
| `dns-01` | Puts a `TXT` record at `_acme-challenge.NAME` | Looks it up in DNS |
| `tls-alpn-01` | Serves a special self-signed certificate on port 443, to clients that ask for ALPN `acme-tls/1` | Connects, on port 443, and reads it |

The file or record holds the token joined to a hash of the account's public key, so it proves the name's server is run by this account, not just by someone. `http-01` is the simplest, and what this lesson uses. It cannot prove a wildcard such as `*.shop.test`: a wildcard can only be proved in DNS, with `dns-01`, which also works for names no CA can reach over HTTP, such as servers inside a company.

Once every authorization is valid, the client **finalizes** the order with a CSR, as in *A certificate authority*, for a key it has just made, and downloads the certificate from the URL the order then gives. certbot does all of this in one command.

## An account

The account comes first. `--server` is the directory; without it certbot uses Let's Encrypt's production server. `-n` is non-interactive, so every question needs its answer on the command line: `--agree-tos`, and an e-mail address with `-m`, which a real CA writes to about expiring certificates; `--no-eff-email` declines the EFF's mailing list:

```console runnable
$ sudo certbot register --server https://acme.test:14000/dir --agree-tos -m admin@shop.test --no-eff-email -n
Saving debug log to /var/log/letsencrypt/letsencrypt.log
Account registered.

$ sudo find /etc/letsencrypt/accounts -type f
/etc/letsencrypt/accounts/acme.test:14000/dir/407d55e981d2b4b2773c49a5fc1b7865/regr.json
/etc/letsencrypt/accounts/acme.test:14000/dir/407d55e981d2b4b2773c49a5fc1b7865/meta.json
/etc/letsencrypt/accounts/acme.test:14000/dir/407d55e981d2b4b2773c49a5fc1b7865/private_key.json

$ sudo sh -c 'cat /etc/letsencrypt/accounts/acme.test:14000/dir/*/regr.json'; echo
{"body": {}, "uri": "https://acme.test:14000/my-account/3a9b55875f4988da"}

$ cat /etc/letsencrypt/cli.ini
# Because we are using logrotate for greater flexibility, disable the
# internal certbot logrotation.
max-log-backups = 0
# Adjust interactive output regarding automated renewal
preconfigured-renewal = True
```

The account lives under the server's host and path, as a directory named after the account's ID: `private_key.json` is the account's key, a JWK, which only root can read; `regr.json` is the account's own URL on the server, which every later request names; `meta.json` is certbot's notes, such as when and on which machine it was made. A new account on another machine is a new account: keep `/etc/letsencrypt` in backups.

`cli.ini` holds defaults for every certbot command, the long option names without their dashes. Ubuntu's `preconfigured-renewal = True` says that the package renews certificates itself, on a timer; it is what makes certbot say it has *set up a scheduled task* below.

## A site for the challenge

`--webroot` is the way of answering `http-01` that changes nothing in the server: certbot writes the challenge file into a directory, and the web server already serving that directory sends it. Apache stops, to leave port 80 to nginx, and nginx serves `shop.test` from `/var/www/shop`:

```console runnable
$ sudo systemctl stop apache2; sudo mkdir -p /var/www/shop; echo "<h1>Shop</h1>" | sudo tee /var/www/shop/index.html >/dev/null

$ printf "%s\n" "server {" "    listen 80;" "    server_name shop.test www.shop.test;" "    root /var/www/shop;" "}" | sudo tee /etc/nginx/sites-available/shop
server {
    listen 80;
    server_name shop.test www.shop.test;
    root /var/www/shop;
}

$ sudo ln -sf /etc/nginx/sites-available/shop /etc/nginx/sites-enabled/shop; sudo systemctl start nginx

$ curl -s http://shop.test/
<h1>Shop</h1>
```

## Asking for a certificate

`certonly` gets a certificate and leaves the server's configuration alone. `-w` is the web root, `-d` each name; the first name is the certificate's name in certbot, unless `--cert-name` gives another. The first try gives the wrong web root, `/var/www/html`, which is the default site's and not the one nginx serves `shop.test` from:

```console runnable
$ sudo certbot certonly --webroot -w /var/www/html -d shop.test --server https://acme.test:14000/dir -n
Saving debug log to /var/log/letsencrypt/letsencrypt.log
Requesting a certificate for shop.test

Certbot failed to authenticate some domains (authenticator: webroot). The Certificate Authority reported these problems:
  Domain: shop.test
  Type:   unauthorized
  Detail: Non-200 status code from HTTP: http://shop.test:80/.well-known/acme-challenge/N6RRE60xDj4msNygs3uv9USKyV9XVjhupknGJbt1LHA returned 404

Hint: The Certificate Authority failed to download the temporary challenge files created by Certbot. Ensure that the listed domains serve their content from the provided --webroot-path/-w and that files created there can be downloaded from the internet.

Some challenges have failed.
Ask for help or search for solutions at https://community.letsencrypt.org. See the logfile /var/log/letsencrypt/letsencrypt.log or re-run Certbot with -v for more details.
```

certbot wrote the file under `/var/www/html`, Pebble asked for it, and nginx answered 404, because it looks for `shop.test`'s files in `/var/www/shop`. `unauthorized` is the CA saying the name was not proved; the detail says what it saw. The access log shows it from the server's side: Pebble asked three times, from the lab machine's address, and got 404 each time. Let's Encrypt asks from several places on the internet at once, and nearly all of them must get the file:

```console runnable
$ sudo grep acme-challenge /var/log/nginx/access.log
192.168.10.1 - - [31/Oct/2026:23:54:10 +0000] "GET /.well-known/acme-challenge/N6RRE60xDj4msNygs3uv9USKyV9XVjhupknGJbt1LHA HTTP/1.1" 404 134 "-" "LetsEncrypt-Pebble-VA (linux; arm64)"
192.168.10.1 - - [31/Oct/2026:23:54:10 +0000] "GET /.well-known/acme-challenge/N6RRE60xDj4msNygs3uv9USKyV9XVjhupknGJbt1LHA HTTP/1.1" 404 134 "-" "LetsEncrypt-Pebble-VA (linux; arm64)"
192.168.10.1 - - [31/Oct/2026:23:54:10 +0000] "GET /.well-known/acme-challenge/N6RRE60xDj4msNygs3uv9USKyV9XVjhupknGJbt1LHA HTTP/1.1" 404 134 "-" "LetsEncrypt-Pebble-VA (linux; arm64)"
```

With the right web root:

```console runnable
$ sudo certbot certonly --webroot -w /var/www/shop -d shop.test --server https://acme.test:14000/dir -n
Saving debug log to /var/log/letsencrypt/letsencrypt.log
Requesting a certificate for shop.test

Successfully received certificate.
Certificate is saved at: /etc/letsencrypt/live/shop.test/fullchain.pem
Key is saved at:         /etc/letsencrypt/live/shop.test/privkey.pem
This certificate expires on 2027-01-29.
These files will be updated when the certificate renews.
Certbot has set up a scheduled task to automatically renew this certificate in the background.

- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
If you like Certbot, please consider supporting our work by:
 * Donating to ISRG / Let's Encrypt:   https://letsencrypt.org/donate
 * Donating to EFF:                    https://eff.org/donate-le
- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -

$ sudo grep acme-challenge /var/log/nginx/access.log | tail -1
192.168.10.1 - - [31/Oct/2026:23:54:12 +0000] "GET /.well-known/acme-challenge/rJ-6KMsNfGSw29WO5mUod8-gJMz_LcTfj-r-5-3U6DE HTTP/1.1" 200 87 "-" "LetsEncrypt-Pebble-VA (linux; arm64)"

$ sudo ls -A /var/www/shop
index.html
```

Once the challenge is over, certbot deletes the file, and the `.well-known` directories it made for it. The certificate's lifetime is Pebble's 90 days.

## What certbot keeps

```console runnable
$ sudo ls -l /etc/letsencrypt /etc/letsencrypt/archive/shop.test /etc/letsencrypt/live/shop.test
/etc/letsencrypt:
total 4
drwx------ 3 root root  60 Oct 31 23:54 accounts
drwx------ 3 root root  60 Oct 31 23:54 archive
-rw-r--r-- 1 root root 207 Nov 12  2021 cli.ini
drwx------ 3 root root  80 Oct 31 23:54 live
drwxr-xr-x 2 root root  60 Oct 31 23:54 renewal
drwxr-xr-x 5 root root 100 Oct 31 23:54 renewal-hooks

/etc/letsencrypt/archive/shop.test:
total 16
-rw-r--r-- 1 root root  920 Oct 31 23:54 cert1.pem
-rw-r--r-- 1 root root 1208 Oct 31 23:54 chain1.pem
-rw-r--r-- 1 root root 2128 Oct 31 23:54 fullchain1.pem
-rw------- 1 root root  241 Oct 31 23:54 privkey1.pem

/etc/letsencrypt/live/shop.test:
total 4
-rw-r--r-- 1 root root 692 Oct 31 23:54 README
lrwxrwxrwx 1 root root  33 Oct 31 23:54 cert.pem -> ../../archive/shop.test/cert1.pem
lrwxrwxrwx 1 root root  34 Oct 31 23:54 chain.pem -> ../../archive/shop.test/chain1.pem
lrwxrwxrwx 1 root root  38 Oct 31 23:54 fullchain.pem -> ../../archive/shop.test/fullchain1.pem
lrwxrwxrwx 1 root root  36 Oct 31 23:54 privkey.pem -> ../../archive/shop.test/privkey1.pem

$ sudo cat /etc/letsencrypt/renewal/shop.test.conf
# renew_before_expiry = 30 days
version = 4.0.0
archive_dir = /etc/letsencrypt/archive/shop.test
cert = /etc/letsencrypt/live/shop.test/cert.pem
privkey = /etc/letsencrypt/live/shop.test/privkey.pem
chain = /etc/letsencrypt/live/shop.test/chain.pem
fullchain = /etc/letsencrypt/live/shop.test/fullchain.pem

# Options used in the renewal process
[renewalparams]
account = 407d55e981d2b4b2773c49a5fc1b7865
server = https://acme.test:14000/dir
authenticator = webroot
webroot_path = /var/www/shop,
key_type = ecdsa
[[webroot_map]]
shop.test = /var/www/shop
```

- **`archive/shop.test/`** has every version certbot has fetched, each file numbered: `cert1.pem` is the certificate, `chain1.pem` the CA certificates above it, `fullchain1.pem` the two together, and `privkey1.pem` the key, which only root can read.
- **`live/shop.test/`** has links to the newest version, under names with no numbers. A renewal adds `cert2.pem` and the rest, and moves the links. **A server is pointed at `live/`**, so it finds the new files after a renewal without a change to its configuration.
- **`renewal/shop.test.conf`** is everything certbot needs to renew the certificate on its own later: the account, the server, how the names were proved, and the web root for each name. `renew_before_expiry` is commented out; the default is to renew when a third of the certificate's lifetime is left, 30 days of 90.
- **`renewal-hooks/`** holds programs to run around renewals, below.

```console runnable
$ sudo openssl x509 -in /etc/letsencrypt/live/shop.test/cert.pem -noout -subject -issuer -dates -ext subjectAltName
subject=
issuer=CN=Pebble Intermediate CA 6ceba7
notBefore=Oct 31 23:54:13 2026 GMT
notAfter=Jan 29 23:54:12 2027 GMT
X509v3 Subject Alternative Name: critical
    DNS:shop.test

$ sudo grep -c BEGIN /etc/letsencrypt/live/shop.test/fullchain.pem /etc/letsencrypt/live/shop.test/chain.pem
/etc/letsencrypt/live/shop.test/fullchain.pem:2
/etc/letsencrypt/live/shop.test/chain.pem:1

$ sudo openssl x509 -in /etc/letsencrypt/live/shop.test/chain.pem -noout -subject -issuer
subject=CN=Pebble Intermediate CA 6ceba7
issuer=CN=Pebble Root CA 308619
```

Pebble leaves the subject empty and puts the name only in the subject alternative name, which is then marked critical, as RFC 5280 requires of a certificate with no subject. Clients match only the SAN anyway, as *Certificate errors* showed. The issuer is Pebble's intermediate, and `fullchain.pem` is the certificate and that intermediate: what `ssl_certificate` in nginx and `SSLCertificateFile` in Apache want.

## Serving it

The same site on 443, with the files in `live/`:

```console runnable
$ printf "%s\n" "server {" "    listen 443 ssl;" "    server_name shop.test www.shop.test;" "    ssl_certificate /etc/letsencrypt/live/shop.test/fullchain.pem;" "    ssl_certificate_key /etc/letsencrypt/live/shop.test/privkey.pem;" "    root /var/www/shop;" "}" | sudo tee /etc/nginx/sites-available/shop-ssl >/dev/null

$ sudo ln -sf /etc/nginx/sites-available/shop-ssl /etc/nginx/sites-enabled/shop-ssl; sudo nginx -t -q && sudo systemctl reload nginx

$ curl -sS https://shop.test/
curl: (60) SSL certificate OpenSSL verify result: unable to get local issuer certificate (20)
More details here: https://curl.se/docs/sslcerts.html

curl failed to verify the legitimacy of the server and therefore could not
establish a secure connection to it. To learn more about this situation and
how to fix it, please visit the webpage mentioned above.
```

A certificate from Let's Encrypt works at once, because its roots are in every store. Pebble's root is not, and is made new each time Pebble starts, so that no test comes to depend on it; port 15000 hands it out:

```console runnable
$ curl -s https://acme.test:15000/roots/0 | sudo tee /usr/local/share/ca-certificates/pebble-root.crt | openssl x509 -noout -subject
subject=CN=Pebble Root CA 308619

$ sudo update-ca-certificates 2>/dev/null | grep added
1 added, 0 removed; done.

$ curl -s https://shop.test/
<h1>Shop</h1>

$ openssl s_client -connect shop.test:443 -servername shop.test -showcerts </dev/null 2>/dev/null | grep -E '^ [0-9] s:|^   i:'
 0 s:
   i:CN=Pebble Intermediate CA 6ceba7
 1 s:CN=Pebble Intermediate CA 6ceba7
   i:CN=Pebble Root CA 308619
```

## Renewing

```console runnable
$ sudo certbot certificates
Saving debug log to /var/log/letsencrypt/letsencrypt.log

- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
Found the following certs:
  Certificate Name: shop.test
    Serial Number: 7f5a5c0d2bf494f6
    Key Type: ECDSA
    Domains: shop.test
    Expiry Date: 2027-01-29 23:54:12+00:00 (VALID: 89 days)
    Certificate Path: /etc/letsencrypt/live/shop.test/fullchain.pem
    Private Key Path: /etc/letsencrypt/live/shop.test/privkey.pem
- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -

$ sudo certbot renew --no-random-sleep-on-renew
Saving debug log to /var/log/letsencrypt/letsencrypt.log

- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
Processing /etc/letsencrypt/renewal/shop.test.conf
- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
Certificate not yet due for renewal

- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
The following certificates are not due for renewal yet:
  /etc/letsencrypt/live/shop.test/fullchain.pem expires on 2027-01-29 (skipped)
No renewals were attempted.
- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
```

`certbot renew` renews every certificate it has a renewal file for that is due, and skips the rest; so it can run twice a day, and does nothing nearly every time. When it runs with no terminal, as it does from a timer, it first sleeps a random time of up to eight minutes, so that a CA's clients do not all arrive on the hour; `--no-random-sleep-on-renew` skips that. Without `--cert-name` it handles every certificate.

`--dry-run` goes through a renewal against the server and saves nothing, to test that one would work. It goes to Let's Encrypt's staging server unless it is told another, even for a certificate whose renewal file names another, so a test of a private CA gives `--server`:

```console runnable
$ sudo certbot renew --dry-run --no-random-sleep-on-renew --server https://acme.test:14000/dir
Saving debug log to /var/log/letsencrypt/letsencrypt.log

- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
Processing /etc/letsencrypt/renewal/shop.test.conf
- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
Simulating renewal of an existing certificate for shop.test

- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
Congratulations, all simulated renewals succeeded:
  /etc/letsencrypt/live/shop.test/fullchain.pem (success)
- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
```

`--force-renewal` renews whether it is due or not. `--deploy-hook` is a command to run after each certificate that is renewed, and here it is the one thing the server needs: nginx loaded the certificate when it started, and keeps sending that one until it loads the files again:

```console runnable
$ sudo certbot renew --cert-name shop.test --force-renewal --no-random-sleep-on-renew --deploy-hook "systemctl reload nginx"
Saving debug log to /var/log/letsencrypt/letsencrypt.log

- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
Processing /etc/letsencrypt/renewal/shop.test.conf
- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
Renewing an existing certificate for shop.test

- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
Congratulations, all renewals succeeded:
  /etc/letsencrypt/live/shop.test/fullchain.pem (success)
- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -

$ sudo ls -l /etc/letsencrypt/live/shop.test
total 4
-rw-r--r-- 1 root root 692 Oct 31 23:54 README
lrwxrwxrwx 1 root root  33 Oct 31 23:54 cert.pem -> ../../archive/shop.test/cert2.pem
lrwxrwxrwx 1 root root  34 Oct 31 23:54 chain.pem -> ../../archive/shop.test/chain2.pem
lrwxrwxrwx 1 root root  38 Oct 31 23:54 fullchain.pem -> ../../archive/shop.test/fullchain2.pem
lrwxrwxrwx 1 root root  36 Oct 31 23:54 privkey.pem -> ../../archive/shop.test/privkey2.pem

$ sudo tail -6 /etc/letsencrypt/renewal/shop.test.conf
authenticator = webroot
webroot_path = /var/www/shop,
key_type = ecdsa
renew_hook = systemctl reload nginx
[[webroot_map]]
shop.test = /var/www/shop

$ openssl s_client -connect shop.test:443 -servername shop.test </dev/null 2>/dev/null | openssl x509 -noout -serial; sudo openssl x509 -in /etc/letsencrypt/live/shop.test/cert.pem -noout -serial
serial=5A9F6E3422BA61FB
serial=5A9F6E3422BA61FB
```

The links now point at the second version, and the server sends it. The deploy hook is saved in the renewal file, as `renew_hook`, so the next renewal runs it too.

## Hooks that stay

A hook saved in a renewal file belongs to that one certificate, and lasts only until the file is written again. A program in `/etc/letsencrypt/renewal-hooks/` runs for every certificate, whatever its renewal file says:

- **`pre/`** runs before certbot renews anything, once per run; **`post/`** after, once. They are for stopping and starting a server that holds port 80, for `--standalone`, where certbot answers `http-01` itself.
- **`deploy/`** runs after each certificate that was renewed, with **`RENEWED_LINEAGE`**, the certificate's directory in `live/`, and **`RENEWED_DOMAINS`**, its names, in the environment.

Programs in the directories run only from `certbot renew`, or when another command renews an existing certificate, and only if they are executable. The script's first line is `#!/bin/sh`; `\041` is printf's way of writing `!`, which an interactive shell would read as history:

```console runnable
$ printf '#\041/bin/sh\necho "$RENEWED_LINEAGE: $RENEWED_DOMAINS" >> /var/log/cert-deploys.log\nsystemctl reload nginx\n' | sudo tee /etc/letsencrypt/renewal-hooks/deploy/reload.sh
#!/bin/sh
echo "$RENEWED_LINEAGE: $RENEWED_DOMAINS" >> /var/log/cert-deploys.log
systemctl reload nginx

$ sudo chmod 755 /etc/letsencrypt/renewal-hooks/deploy/reload.sh

$ sudo certbot renew --cert-name shop.test --force-renewal --no-random-sleep-on-renew -q; echo "exit $?"
exit 0

$ sudo cat /var/log/cert-deploys.log
/etc/letsencrypt/live/shop.test: shop.test
```

`-q` prints only errors. The script ran, and wrote the certificate's directory and names. The `renew_hook` from the renewal file ran too, a second reload, which does no harm.

## On a timer

```console runnable
$ systemctl is-enabled certbot.timer
disabled

$ grep -E '^(OnCalendar|RandomizedDelaySec|Persistent|ExecStart)' /usr/lib/systemd/system/certbot.timer /usr/lib/systemd/system/certbot.service
/usr/lib/systemd/system/certbot.timer:OnCalendar=*-*-* 00,12:00:00
/usr/lib/systemd/system/certbot.timer:RandomizedDelaySec=43200
/usr/lib/systemd/system/certbot.timer:Persistent=true
/usr/lib/systemd/system/certbot.service:ExecStart=/usr/bin/certbot -q renew --no-random-sleep-on-renew

$ sudo systemctl enable --now certbot.timer
Created symlink '/etc/systemd/system/timers.target.wants/certbot.timer' → '/usr/lib/systemd/system/certbot.timer'.

$ systemctl list-timers certbot.timer --no-pager
NEXT                           LEFT LAST PASSED UNIT          ACTIVATES
Sun 2026-11-01 04:54:51 UTC 5h 0min -         - certbot.timer certbot.service

1 timers listed.
Pass --all to see loaded but inactive timers, too.
```

The package's timer runs `certbot -q renew` at midnight and noon, each time up to twelve hours late at random, and catches up after the machine has been off, as in *Timers* in [[systemd]]. The randomness is the timer's, so the service turns off certbot's own sleep. The lab machine leaves the timer off until you enable it; on an ordinary Ubuntu server it is on as soon as the package is installed, which is what the *scheduled task* certbot mentioned means.

## More names

The server answers for `www.shop.test` too, with a certificate that does not hold the name:

```console runnable
$ curl -sS https://www.shop.test/
curl: (60) SSL: no alternative certificate subject name matches target hostname 'www.shop.test'
More details here: https://curl.se/docs/sslcerts.html

curl failed to verify the legitimacy of the server and therefore could not
establish a secure connection to it. To learn more about this situation and
how to fix it, please visit the webpage mentioned above.
```

A certificate cannot change: a name is added by getting a new one for every name. Asked for a list that is more than an existing certificate's, certbot asks whether to replace that one, and with `-n` there is nobody to answer:

```console runnable
$ sudo certbot certonly --webroot -w /var/www/shop -d shop.test -d www.shop.test --server https://acme.test:14000/dir -n
Saving debug log to /var/log/letsencrypt/letsencrypt.log
Missing command line flag or config entry for this setting:
You have an existing certificate that contains a portion of the domains you requested (ref: /etc/letsencrypt/renewal/shop.test.conf)

It contains these names: shop.test

You requested these names for the new certificate: shop.test, www.shop.test.

Do you want to expand and replace this existing certificate with the new certificate?

(You can set this with the --expand flag)
Ask for help or search for solutions at https://community.letsencrypt.org. See the logfile /var/log/letsencrypt/letsencrypt.log or re-run Certbot with -v for more details.
```

`--expand` is the answer, and so is naming the certificate to replace with `--cert-name shop.test`, which can also take names away:

```console runnable
$ sudo certbot certonly --webroot -w /var/www/shop -d shop.test -d www.shop.test --server https://acme.test:14000/dir -n --expand
Saving debug log to /var/log/letsencrypt/letsencrypt.log
Renewing an existing certificate for shop.test and www.shop.test

Successfully received certificate.
Certificate is saved at: /etc/letsencrypt/live/shop.test/fullchain.pem
Key is saved at:         /etc/letsencrypt/live/shop.test/privkey.pem
This certificate expires on 2027-01-29.
These files will be updated when the certificate renews.
Certbot has set up a scheduled task to automatically renew this certificate in the background.

- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
If you like Certbot, please consider supporting our work by:
 * Donating to ISRG / Let's Encrypt:   https://letsencrypt.org/donate
 * Donating to EFF:                    https://eff.org/donate-le
- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -

$ sudo grep -c renew_hook /etc/letsencrypt/renewal/shop.test.conf
0

$ sudo cat /var/log/cert-deploys.log
/etc/letsencrypt/live/shop.test: shop.test
/etc/letsencrypt/live/shop.test: shop.test www.shop.test

$ curl -s https://www.shop.test/
<h1>Shop</h1>
```

The renewal file was written again from this command, which gave no `--deploy-hook`, so `renew_hook` is gone. The script in `renewal-hooks/deploy/` ran, because this renewed an existing certificate, and reloaded nginx with the new one.

## Revoking

Revoking tells the CA that a certificate must no longer be trusted before its end date, for a key that was stolen or a name no longer yours. `--reason` says why, one of `unspecified`, `keycompromise`, `affiliationchanged`, `superseded` and `cessationofoperation`; with `-n`, certbot also deletes the certificate's files:

```console runnable
$ sudo certbot revoke --cert-name shop.test --reason superseded -n
Saving debug log to /var/log/letsencrypt/letsencrypt.log
Deleted all files relating to certificate shop.test.
Congratulations! You have successfully revoked the certificate that was located at /etc/letsencrypt/live/shop.test/cert.pem.

$ sudo certbot certificates
Saving debug log to /var/log/letsencrypt/letsencrypt.log

- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
No certificates found.
- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -

$ sudo ls /etc/letsencrypt/live
README
```

`certbot delete --cert-name NAME` deletes the files and the renewal file, and revokes nothing: the certificate stays valid until it expires, for anyone who has a copy of it and its key. nginx still has the revoked certificate loaded; it would refuse a reload now, with its files gone.

## Other clients, other challenges

- **The web server's own plugins.** `certbot --nginx` and `certbot --apache`, from the packages `python3-certbot-nginx` and `python3-certbot-apache`, answer the challenge by changing the server's configuration for a moment, and then write the certificate into it.
- **`--standalone`** runs certbot's own web server on port 80 for the challenge, for a machine with none, or with pre and post hooks to stop the one it has.
- **`dns-01`** needs a way to change DNS records: certbot's DNS plugins, such as `python3-certbot-dns-rfc2136` for a server that takes dynamic updates as in *Dynamic updates and views* in [[dns]], or `--manual` to be told what record to add by hand.
- **Other clients.** `acme.sh`, written in shell; `lego`, in Go; Apache's own `mod_md`; and servers such as Caddy and Traefik that get their certificates themselves.
- **Other CAs.** ACME is not only Let's Encrypt's: ZeroSSL, Google Trust Services and others speak it, some with an external account binding, a key from your account with them given to `--eab-kid` and `--eab-hmac-key`.

Automating renewals matters more each year. The CA/Browser Forum has voted to bring the longest lifetime a public certificate may have down from 398 days to 47 by 2029, and Let's Encrypt is moving to 45; a certificate renewed by hand once a year will not be possible.

## Cleaning up

```console runnable
$ sudo systemctl disable --now certbot.timer 2>/dev/null; sudo systemctl stop nginx pebble; sudo rm /etc/nginx/sites-enabled/shop /etc/nginx/sites-enabled/shop-ssl /etc/letsencrypt/renewal-hooks/deploy/reload.sh /usr/local/share/ca-certificates/lab-root.crt /usr/local/share/ca-certificates/pebble-root.crt; sudo update-ca-certificates 2>/dev/null | grep added
0 added, 0 removed; done.
```

```mistakes
- **Pointing a server at `archive/`.** Those files keep their numbers, and a renewal adds new ones beside them; `live/` holds the links that move.
- **Renewing and not reloading.** The server keeps sending the certificate it loaded; a deploy hook reloads it.
- **Giving the reload only as `--deploy-hook`.** The next `certonly` for that certificate writes the renewal file again and drops it; a script in `renewal-hooks/deploy/` stays.
- **Testing a new setup against Let's Encrypt's production server.** A few failed tries in an hour and it refuses that account and name for a while; test against staging or Pebble.
- **Running `--dry-run` to test a private CA without `--server`.** It goes to Let's Encrypt's staging server instead.
- **Giving `-w` a directory the server does not serve the name from.** The challenge gets a 404 and the CA answers `unauthorized`; the access log shows which file was asked for.
- **Closing port 80 on an HTTPS-only server.** `http-01` always starts on port 80; a redirect to HTTPS is fine, a closed port is not.
- **Taking certbot's *scheduled task* line on trust.** It is printed whatever the timer's state; `systemctl list-timers certbot.timer` shows whether it will run.
```

```quiz
id: acme-http-01
question: "How does an ACME server check an `http-01` challenge for `shop.test`?"
options:
  - text: "It fetches `http://shop.test/.well-known/acme-challenge/TOKEN` on port 80 and compares the answer"
    correct: true
  - "It connects to `shop.test` on port 443 and reads its certificate"
  - "It looks up a `TXT` record at `_acme-challenge.shop.test`"
  - "It e-mails the address on the account"
explain: "The answer is the token joined to a hash of the account's key. `dns-01` is the `TXT` record; `tls-alpn-01` is port 443."
```

```quiz
id: acme-wildcard
question: "Which challenge can prove `*.shop.test`?"
options:
  - text: "`dns-01`"
    correct: true
  - "`http-01`"
  - "`tls-alpn-01`"
  - "Any of them, once for each name"
explain: "Wildcards are proved only in DNS, with a `TXT` record at `_acme-challenge.shop.test`."
```

```quiz
id: acme-live
question: "Which file should nginx's `ssl_certificate` name for a certificate certbot keeps as `shop.test`?"
options:
  - text: "`/etc/letsencrypt/live/shop.test/fullchain.pem`"
    correct: true
  - "`/etc/letsencrypt/archive/shop.test/fullchain1.pem`"
  - "`/etc/letsencrypt/live/shop.test/cert.pem`"
  - "`/etc/letsencrypt/renewal/shop.test.conf`"
explain: "`live/` links to the newest version, so a renewal needs no change to nginx; `fullchain.pem` has the intermediate, which `cert.pem` lacks."
```

```quiz
id: acme-unauthorized
question: "`certbot certonly --webroot -w /var/www/html -d shop.test` fails: the CA reports `unauthorized` and a 404 for a file under `/.well-known/acme-challenge/`. What is most likely wrong?"
options:
  - text: "The server serves `shop.test` from another directory than `/var/www/html`"
    correct: true
  - "The CA's root is not trusted"
  - "Port 443 is closed"
  - "The account was never registered"
explain: "certbot wrote the file where the server does not look for it. An untrusted CA fails before any challenge, with an SSL error."
```

```quiz
id: acme-dry-run
question: "`certbot renew --dry-run` is run for a certificate from a private ACME server, with no `--server`. What does it talk to?"
options:
  - text: "Let's Encrypt's staging server"
    correct: true
  - "The server in the certificate's renewal file"
  - "Nothing; a dry run makes no requests"
  - "Let's Encrypt's production server"
explain: "A dry run goes to staging unless `--server` names another; give it the private CA's directory."
```

```quiz
id: acme-hook-survives
question: "Which deploy hook still runs after `certbot certonly --expand` has been used, without hooks, to add a name?"
options:
  - text: "An executable script in `/etc/letsencrypt/renewal-hooks/deploy/`"
    correct: true
  - "The `--deploy-hook` given with the first `certonly`"
  - "The `renew_hook` line in the renewal file"
  - "Neither; hooks must be given again each time"
explain: "The renewal file is written again from the newest command, which gave none. The directory is read on every renewal."
```

```quiz
id: acme-not-due
question: "`certbot renew` is run the day after a 90-day certificate was issued. What does it do?"
options:
  - text: "Nothing for that certificate: it is not yet due, and is skipped"
    correct: true
  - "Renews it, as every run does"
  - "Fails, because the certificate is new"
  - "Revokes it and gets a new one"
explain: "By default it renews with a third of the lifetime left, 30 days of 90, so the timer can run it twice a day safely. `--force-renewal` renews anyway."
```

```quiz
id: acme-expand
question: "A certificate holds `shop.test`. `certbot certonly ... -d shop.test -d www.shop.test -n` fails, asking whether to expand it. What makes it work?"
options:
  - text: "Adding `--expand`, or `--cert-name shop.test`"
    correct: true
  - "Running `certbot renew --force-renewal`"
  - "Deleting `www.shop.test` from the server"
  - "Adding `--dry-run`"
explain: "A certificate cannot change; certbot gets a new one for both names and, told it may, puts it in place of the old."
```

```task
id: acme-issue-blog
title: A certificate for the blog
goal: |
  In the lab machine, Pebble runs at `https://acme.test:14000/dir`, its root and the lab's are trusted, and nginx serves `http://blog.test/` from `/var/www/blog`. Get a certificate for `blog.test` from Pebble with certbot, and serve `https://blog.test/` from nginx with it, the same pages.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab; cp /srv/ca/root/ca.crt /usr/local/share/ca-certificates/lab-root.crt; update-ca-certificates >/dev/null 2>&1; /usr/local/lib/lab/tls-lab acme; curl -s https://acme.test:15000/roots/0 > /usr/local/share/ca-certificates/pebble-root.crt; update-ca-certificates >/dev/null 2>&1; systemctl stop apache2; mkdir -p /var/www/blog; echo blog > /var/www/blog/index.html; printf "%s\n" "server {" "    listen 80;" "    server_name blog.test;" "    root /var/www/blog;" "}" > /etc/nginx/sites-available/blog; ln -sf /etc/nginx/sites-available/blog /etc/nginx/sites-enabled/blog; systemctl start nginx'
hints:
  - '`sudo certbot certonly --webroot -w /var/www/blog -d blog.test --server https://acme.test:14000/dir` asks a few questions the first time; `--agree-tos -m admin@blog.test --no-eff-email -n` answers them.'
  - 'The files are in `/etc/letsencrypt/live/blog.test/`: `fullchain.pem` for `ssl_certificate`, `privkey.pem` for `ssl_certificate_key`.'
  - 'Add a `server` with `listen 443 ssl;`, `server_name blog.test;` and `root /var/www/blog;` and those two lines, then `sudo nginx -t && sudo systemctl reload nginx`.'
checks:
  - name: certbot keeps a certificate named blog.test, for blog.test
    run: |
      lab run 'certbot certificates --cert-name blog.test 2>/dev/null | grep Domains: | sed "s/^ *//"'
    expect: "Domains: blog.test"
  - name: https://blog.test/ answers with the blog
    run: |
      lab run 'for i in $(seq 20); do r=$(curl -s https://blog.test/); [ "$r" = "blog" ] && break; sleep 0.5; done; echo "$r"'
    expect: blog
  - name: the server sends the certificate from certbot
    run: |
      lab run 'a=$(openssl x509 -in /etc/letsencrypt/live/blog.test/cert.pem -noout -serial); b=$(openssl s_client -connect blog.test:443 -servername blog.test </dev/null 2>/dev/null | openssl x509 -noout -serial); [ -n "$a" ] && [ "$a" = "$b" ] && echo same'
    expect: same
solution: |
  lab run 'certbot certonly --webroot -w /var/www/blog -d blog.test --server https://acme.test:14000/dir --agree-tos -m admin@blog.test --no-eff-email -n >/dev/null 2>&1; printf "%s\n" "server {" "    listen 443 ssl;" "    server_name blog.test;" "    ssl_certificate /etc/letsencrypt/live/blog.test/fullchain.pem;" "    ssl_certificate_key /etc/letsencrypt/live/blog.test/privkey.pem;" "    root /var/www/blog;" "}" > /etc/nginx/sites-available/blog-ssl; ln -sf /etc/nginx/sites-available/blog-ssl /etc/nginx/sites-enabled/blog-ssl; nginx -t && systemctl reload nginx'
```

```task
id: acme-deploy-hook
title: Renewals the server sees
goal: |
  In the lab machine, nginx serves `https://shop.test/` with a certificate certbot got from Pebble, but nothing reloads nginx after a renewal. Add an executable deploy hook in `/etc/letsencrypt/renewal-hooks/deploy/` that reloads nginx, then renew the certificate once with certbot, so that nginx sends the renewed certificate.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab; cp /srv/ca/root/ca.crt /usr/local/share/ca-certificates/lab-root.crt; update-ca-certificates >/dev/null 2>&1; /usr/local/lib/lab/tls-lab acme; curl -s https://acme.test:15000/roots/0 > /usr/local/share/ca-certificates/pebble-root.crt; update-ca-certificates >/dev/null 2>&1; systemctl stop apache2; mkdir -p /var/www/shop; echo shop > /var/www/shop/index.html; printf "%s\n" "server {" "    listen 80;" "    server_name shop.test;" "    root /var/www/shop;" "}" > /etc/nginx/sites-available/shop; ln -sf /etc/nginx/sites-available/shop /etc/nginx/sites-enabled/shop; systemctl start nginx; certbot certonly --webroot -w /var/www/shop -d shop.test --server https://acme.test:14000/dir --agree-tos -m admin@shop.test --no-eff-email -n >/dev/null 2>&1; printf "%s\n" "server {" "    listen 443 ssl;" "    server_name shop.test;" "    ssl_certificate /etc/letsencrypt/live/shop.test/fullchain.pem;" "    ssl_certificate_key /etc/letsencrypt/live/shop.test/privkey.pem;" "    root /var/www/shop;" "}" > /etc/nginx/sites-available/shop-ssl; ln -sf /etc/nginx/sites-available/shop-ssl /etc/nginx/sites-enabled/shop-ssl; systemctl reload nginx'
hints:
  - 'A deploy hook is any executable file in `/etc/letsencrypt/renewal-hooks/deploy/`; certbot runs it after each certificate it renews.'
  - 'Two lines are enough: `#!/bin/sh` and `systemctl reload nginx`. Make it executable with `sudo chmod 755`.'
  - 'The certificate is not due, so `sudo certbot renew --cert-name shop.test --force-renewal --no-random-sleep-on-renew` renews it anyway.'
checks:
  - name: an executable deploy hook reloads nginx
    run: |
      lab run 'for f in /etc/letsencrypt/renewal-hooks/deploy/*; do if [ -x "$f" ] && grep -q "nginx" "$f"; then echo yes; break; fi; done'
    expect: "yes"
  - name: the certificate was renewed
    run: |
      lab run 'ls /etc/letsencrypt/archive/shop.test/cert2.pem >/dev/null 2>&1 && echo renewed'
    expect: renewed
  - name: nginx sends the renewed certificate
    run: |
      lab run 'a=$(openssl x509 -in /etc/letsencrypt/live/shop.test/cert.pem -noout -serial); for i in $(seq 20); do b=$(openssl s_client -connect shop.test:443 -servername shop.test </dev/null 2>/dev/null | openssl x509 -noout -serial); [ "$a" = "$b" ] && break; sleep 0.5; done; [ "$a" = "$b" ] && echo same || echo "live $a, served $b"'
    expect: same
solution: |
  lab run 'printf "#\041/bin/sh\nsystemctl reload nginx\n" > /etc/letsencrypt/renewal-hooks/deploy/reload-nginx; chmod 755 /etc/letsencrypt/renewal-hooks/deploy/reload-nginx; certbot renew --cert-name shop.test --force-renewal --no-random-sleep-on-renew -q'
```

```task
id: acme-add-a-name
title: One more name
goal: |
  In the lab machine, nginx serves `https://blog.test/` and `https://www.blog.test/` with a certificate certbot keeps as `blog.test`, from Pebble, and curl refuses `https://www.blog.test/`. Make the certificate named `blog.test` hold both names, with no second certificate beside it, and have nginx send it.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab; grep -q " www.blog.test" /etc/hosts || echo "192.168.10.1 www.blog.test" >> /etc/hosts; cp /srv/ca/root/ca.crt /usr/local/share/ca-certificates/lab-root.crt; update-ca-certificates >/dev/null 2>&1; /usr/local/lib/lab/tls-lab acme; curl -s https://acme.test:15000/roots/0 > /usr/local/share/ca-certificates/pebble-root.crt; update-ca-certificates >/dev/null 2>&1; systemctl stop apache2; mkdir -p /var/www/blog; echo blog > /var/www/blog/index.html; printf "%s\n" "server {" "    listen 80;" "    server_name blog.test www.blog.test;" "    root /var/www/blog;" "}" > /etc/nginx/sites-available/blog; ln -sf /etc/nginx/sites-available/blog /etc/nginx/sites-enabled/blog; systemctl start nginx; certbot certonly --webroot -w /var/www/blog -d blog.test --server https://acme.test:14000/dir --agree-tos -m admin@blog.test --no-eff-email -n >/dev/null 2>&1; printf "%s\n" "server {" "    listen 443 ssl;" "    server_name blog.test www.blog.test;" "    ssl_certificate /etc/letsencrypt/live/blog.test/fullchain.pem;" "    ssl_certificate_key /etc/letsencrypt/live/blog.test/privkey.pem;" "    root /var/www/blog;" "}" > /etc/nginx/sites-available/blog-ssl; ln -sf /etc/nginx/sites-available/blog-ssl /etc/nginx/sites-enabled/blog-ssl; systemctl reload nginx'
hints:
  - '`sudo certbot certificates` shows the certificate''s names; the error from `curl https://www.blog.test/` says the name is not among them.'
  - 'Ask for both names, `-d blog.test -d www.blog.test`, with the same `--webroot -w /var/www/blog` and `--server`; `--expand` lets certbot replace the existing certificate.'
  - 'certonly does not reload nginx: `sudo systemctl reload nginx` afterwards.'
checks:
  - name: the certificate named blog.test holds both names
    run: |
      lab run 'certbot certificates --cert-name blog.test 2>/dev/null | grep Domains: | sed "s/^ *//"'
    expect: "Domains: blog.test www.blog.test"
  - name: certbot keeps no other certificate
    run: |
      lab run 'ls /etc/letsencrypt/live | grep -v README'
    expect: blog.test
  - name: curl accepts https://www.blog.test/
    run: |
      lab run 'for i in $(seq 20); do r=$(curl -s https://www.blog.test/); [ "$r" = "blog" ] && break; sleep 0.5; done; echo "$r"'
    expect: blog
solution: |
  lab run 'certbot certonly --webroot -w /var/www/blog -d blog.test -d www.blog.test --server https://acme.test:14000/dir -n --expand >/dev/null 2>&1; systemctl reload nginx'
```
