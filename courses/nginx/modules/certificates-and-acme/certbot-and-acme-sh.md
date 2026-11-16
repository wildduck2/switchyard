---
id: certbot-and-acme-sh
title: "certbot and acme.sh"
summary: "Before nginx had its own ACME client, certificates came from a program beside it that wrote files and reloaded nginx. That is still the way for wildcards, for certificates shared by several machines, and for nginx builds without the module. Serve the http-01 challenge from a webroot next to a redirect to HTTPS, get certificates from Pebble with certbot in webroot and nginx modes and with acme.sh, reload nginx from a hook, read what each tool keeps, and see why the versions Ubuntu 26.04 ships matter once certificates get shorter."
minutes: 45
objectives:
  - "Serve `/.well-known/acme-challenge/` from a webroot on port 80 while everything else redirects to HTTPS"
  - "Get a certificate with `certbot certonly --webroot`, serve its `live` files, and reload nginx from `--deploy-hook`"
  - "Read certbot's renewal configuration and know what its timer runs, and what `certbot --nginx` changes in your files"
  - "Get a certificate with acme.sh and install it with `--install-cert` and `--reloadcmd`"
  - "Know when Ubuntu's certbot 4.0.0 and acme.sh 3.1.2 renew, what they lack, and choose between them and the module"
sources:
  - title: "Certbot User Guide"
    url: https://eff-certbot.readthedocs.io/en/stable/using.html
  - title: "Certbot CHANGELOG"
    url: https://github.com/certbot/certbot/blob/main/certbot/CHANGELOG.md
  - title: "acme.sh on GitHub (README and source)"
    url: https://github.com/acmesh-official/acme.sh
  - title: "Ubuntu packages: certbot in resolute"
    url: https://packages.ubuntu.com/resolute/certbot
  - title: "Ubuntu packages: acme.sh in resolute"
    url: https://packages.ubuntu.com/resolute/acme.sh
  - title: "Let's Encrypt: Decreasing Certificate Lifetimes to 45 Days"
    url: https://letsencrypt.org/2025/12/02/from-90-to-45/
  - title: "Let's Encrypt: Six-Day and IP Address Certificates Available in Certbot"
    url: https://letsencrypt.org/2026/03/11/shorter-certs-certbot/
---

## Clients beside nginx

[The ACME module](acme-module-first-certificate) keeps certificates in nginx's memory and needs no reload. A client outside nginx works differently: it runs on a schedule, proves control of the name, writes the certificate and key to files, and runs a command that makes the server read them again, here `nginx -s reload` ([[reloads-and-upgrades]]). That is more moving parts, and it is still the right tool when:

- **you need a wildcard**, or the name is not reachable on port 80 or 443 from the CA: both need dns-01, which the module does not do and these clients do through DNS providers' APIs;
- **one certificate serves several machines** or other programs (a mail server, a database, a load balancer), so it has to exist as files somewhere;
- **the nginx in use has no module**: a distribution's own nginx, an older version, or a build without it.

The two clients here are certbot, the EFF's client in Python and the most used, and acme.sh, a single shell script with plugins for about 160 DNS providers' APIs.

## What the lab has

The lab's add-on installed both from Ubuntu's archive, with certbot's nginx plugin, so nothing here needs the internet. Their versions:

```console runnable
$ certbot --version; acme.sh --version
certbot 4.0.0
https://github.com/acmesh-official/acme.sh
v3.1.2
```
<!-- capture: the two versions Ubuntu 26.04 ships -->

- **`python3-certbot-nginx`**, the package with certbot's nginx plugin, is installed too, for `certbot --nginx` below.
- **certbot 4.0.0** is from April 2025; upstream is at 5.10.0. **acme.sh 3.1.2** is from November 2025; its latest release is 3.1.6. What that costs is at the end of this lesson.

Start Pebble and keep its root for curl, as in earlier lessons:

```console runnable
$ nlab acme
pebble: directory https://localhost:14000/dir (API certificate's root /etc/nlab/pebble/pebble.minica.pem), DNS on 127.0.0.1:8053, roots at https://localhost:15000/roots/0

$ mkdir -p ~/lab && curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o ~/lab/pebble-root.pem https://localhost:15000/roots/0
```
<!-- capture: nlab acme's line (challtestsrv may print a line before it) -->

## A webroot for the challenge

For http-01 the client writes a file named after the token into `.well-known/acme-challenge/` under a folder nginx serves, and the CA fetches it over port 80. That is "webroot" mode, and it needs nothing from nginx but a location:

```sh runnable
mkdir -p ~/lab/acme-root/.well-known/acme-challenge
sudo tee /etc/nginx/conf.d/webroot.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test api.example.test static.example.test;

    location ^~ /.well-known/acme-challenge/ {
        root /home/learner/lab/acme-root;
        default_type text/plain;
    }

    location / {
        return 301 https://$host$request_uri;
    }
}
EOF
```

- **`location ^~ /.well-known/acme-challenge/`**: a prefix location that, when it is the longest match, stops nginx from checking regular-expression locations, so a `location ~ \.php$` or a deny rule elsewhere cannot capture the token.
- **`root /home/learner/lab/acme-root;`**: the URI is appended to the root, so the token `T` is read from `~/lab/acme-root/.well-known/acme-challenge/T`. nginx's workers can read it: the home directory is 751 and `~/lab` is readable.
- **`default_type text/plain;`**: tokens have no extension, so without this they would go out with the `default_type` of the `http` block.
- **`location / { return 301 https://$host$request_uri; }`**: everything else goes to HTTPS, path and query kept.

The `mkdir` comes first, as the learner: the folders then belong to you, and clients running as root write into them without taking them over. Try it with a file of your own:

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ echo probe > ~/lab/acme-root/.well-known/acme-challenge/probe; curl -sS -m 10 -i http://shop.example.test/.well-known/acme-challenge/probe | grep -Ei '^(HTTP|content-type)|^probe'
HTTP/1.1 200 OK
Content-Type: text/plain
probe

$ curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' 'http://shop.example.test/cart?id=7'
301 https://shop.example.test/cart?id=7

$ rm ~/lab/acme-root/.well-known/acme-challenge/probe
```

## certbot in webroot mode

certbot is meant to run as root and keeps everything under `/etc/letsencrypt`, `/var/lib/letsencrypt` and `/var/log/letsencrypt`. The lab's reset does not clear those, so here the three folders go under `~/lab/le`, which it does clear:

```console runnable
$ sudo env REQUESTS_CA_BUNDLE=/etc/nlab/pebble/pebble.minica.pem certbot certonly --webroot -w /home/learner/lab/acme-root -d shop.example.test --server https://localhost:14000/dir --config-dir /home/learner/lab/le --work-dir /home/learner/lab/le/work --logs-dir /home/learner/lab/le/logs --non-interactive --agree-tos -m admin@example.test --no-eff-email --preferred-profile default --deploy-hook 'nginx -s reload'
Saving debug log to /home/learner/lab/le/logs/letsencrypt.log
Account registered.
Requesting a certificate for shop.example.test

Successfully received certificate.
Certificate is saved at: /home/learner/lab/le/live/shop.example.test/fullchain.pem
Key is saved at:         /home/learner/lab/le/live/shop.example.test/privkey.pem
This certificate expires on 2027-02-14.
These files will be updated when the certificate renews.
Certbot has set up a scheduled task to automatically renew this certificate in the background.

Running deploy-hook command: nginx -s reload
- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
If you like Certbot, please consider supporting our work by:
 * Donating to ISRG / Let's Encrypt:   https://letsencrypt.org/donate
 * Donating to EFF:                    https://eff.org/donate-le
- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
```
<!-- capture: certbot 4.0.0's output, the expiry date (90 days after today with Pebble's default profile), and whether the "scheduled task" line appears with a custom --config-dir -->

Each part:

- **`sudo env REQUESTS_CA_BUNDLE=...`**: certbot talks to the CA through Python's requests library, which takes its trusted roots from this variable when set. Pebble's API certificate is signed by `pebble.minica.pem`, which is not in the system store. For a real CA you leave it out. `env` sets it for the one command run by sudo.
- **`certonly`**: get the certificate and touch no server configuration. **`--webroot -w DIR`**: the webroot plugin, writing tokens under `DIR`. **`-d NAME`**: a name for the certificate; repeat it for more names (the first one names the certificate's folder).
- **`--server URL`**: the CA's directory; the default is Let's Encrypt's production directory.
- **`--config-dir`, `--work-dir`, `--logs-dir`**: the three folders, defaults `/etc/letsencrypt`, `/var/lib/letsencrypt`, `/var/log/letsencrypt`.
- **`--non-interactive --agree-tos -m admin@example.test --no-eff-email`**: never ask; accept the CA's terms; register with this contact; do not send the address to the EFF (which would also need the internet).
- **`--preferred-profile default`** (since certbot 4.0.0): ask for the profile if the directory lists it, else none. `--required-profile` fails instead.
- **`--deploy-hook 'nginx -s reload'`**: "Command to be run in a shell once for each successfully issued certificate", now and at every renewal, with `$RENEWED_LINEAGE` set to the certificate's `live` folder. It ran here too, before any server used the files, which is harmless.

What certbot wrote:

```console runnable
$ sudo ls -l /home/learner/lab/le/live/shop.example.test/
total 4
-rw-r--r-- 1 root root 692 Nov 16 11:02 README
lrwxrwxrwx 1 root root  41 Nov 16 11:02 cert.pem -> ../../archive/shop.example.test/cert1.pem
lrwxrwxrwx 1 root root  42 Nov 16 11:02 chain.pem -> ../../archive/shop.example.test/chain1.pem
lrwxrwxrwx 1 root root  46 Nov 16 11:02 fullchain.pem -> ../../archive/shop.example.test/fullchain1.pem
lrwxrwxrwx 1 root root  44 Nov 16 11:02 privkey.pem -> ../../archive/shop.example.test/privkey1.pem
```
<!-- capture: the listing -->

- **`live/NAME/`** holds links, **`archive/NAME/`** the files, numbered: a renewal writes `cert2.pem` and the others and moves the links. Point nginx at `live` and never copy the files.
- **The four files** are the ones from [the first lesson](certificate-authorities): `fullchain.pem` for `ssl_certificate`, `privkey.pem` for `ssl_certificate_key`, `cert.pem` and `chain.pem` for other programs. The key is mode 600, root's, which suits nginx: its master reads it as root.

Serve it:

```sh runnable
sudo tee /etc/nginx/conf.d/shop-tls.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name shop.example.test;

    ssl_certificate     /home/learner/lab/le/live/shop.example.test/fullchain.pem;
    ssl_certificate_key /home/learner/lab/le/live/shop.example.test/privkey.pem;

    default_type text/plain;
    return 200 "shop from certbot\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://shop.example.test/ 2>/dev/null || [ $i -ge 10 ]; do i=$((i+1)); sleep 1; done
shop from certbot
```

### What certbot keeps for renewal

```console runnable
$ sudo cat /home/learner/lab/le/renewal/shop.example.test.conf
# renew_before_expiry = 30 days
version = 4.0.0
archive_dir = /home/learner/lab/le/archive/shop.example.test
cert = /home/learner/lab/le/live/shop.example.test/cert.pem
privkey = /home/learner/lab/le/live/shop.example.test/privkey.pem
chain = /home/learner/lab/le/live/shop.example.test/chain.pem
fullchain = /home/learner/lab/le/live/shop.example.test/fullchain.pem

# Options used in the latest renewal; you can modify this file at your own risk
[renewalparams]
account = 3f2c9a1e7b0d4c8e9a6f5b2d1c0e7a93
deploy_hook = nginx -s reload
authenticator = webroot
webroot_path = /home/learner/lab/acme-root,
server = https://localhost:14000/dir
key_type = ecdsa
[[webroot_map]]
shop.example.test = /home/learner/lab/acme-root
```
<!-- capture: the file as certbot 4.0.0 writes it; whether the first comment line is there, and that no preferred_profile line appears -->

Everything `certbot renew` needs is here: the CA, the plugin and its folder, the key type and the hook. Two things are not:

- **The profile.** Storing `--preferred-profile` in this file came in certbot 4.1.0. With 4.0.0 a renewal asks for no profile, and gets whatever the CA gives by default (Pebble picks one at random; Let's Encrypt gives `classic`).
- **`REQUESTS_CA_BUNDLE`.** The certbot guide warns to set it "globally in the environment and not only on the CLI, or scheduled renewal will not succeed". For a private CA that means the timer's service, for example in a systemd drop-in with `Environment=`.

To renew by hand, give the same folders:

```console runnable
$ sudo env REQUESTS_CA_BUNDLE=/etc/nlab/pebble/pebble.minica.pem certbot renew --config-dir /home/learner/lab/le --work-dir /home/learner/lab/le/work --logs-dir /home/learner/lab/le/logs 2>&1 | grep -E 'not yet due|No renewals'
Certificate not yet due for renewal
No renewals were attempted.

$ sudo env REQUESTS_CA_BUNDLE=/etc/nlab/pebble/pebble.minica.pem certbot renew --force-renewal --config-dir /home/learner/lab/le --work-dir /home/learner/lab/le/work --logs-dir /home/learner/lab/le/logs 2>&1 | grep -E 'deploy-hook|success'
Hook 'deploy-hook' ran with output:
Congratulations, all renewals succeeded:
  /home/learner/lab/le/live/shop.example.test/fullchain.pem (success)

$ sudo ls /home/learner/lab/le/archive/shop.example.test/
cert1.pem  cert2.pem  chain1.pem  chain2.pem  fullchain1.pem  fullchain2.pem  privkey1.pem  privkey2.pem
```
<!-- capture: certbot's renew messages and the hook line, which may read "Running deploy-hook command" instead -->

- **`certbot renew`** goes through every certificate in the config folder and renews those that are due. certbot 4.0.0 renews when a third of the lifetime is left, or half for certificates under 10 days (before 4.0.0 it was 30 days before expiry). It does not ask the CA: ACME Renewal Information (ARI) came in 4.1.0.
- **`--force-renewal`**: renew now. A real CA counts these against its rate limits; use it to test, not in a schedule.
- **A new key each time**: `privkey2.pem` is a new key (`--reuse-key` keeps the old one).

The package schedules `certbot -q renew` itself, twice a day:

```console runnable
$ cat "$(dpkg -L certbot | grep 'certbot\.timer$')"; tail -n 1 /etc/cron.d/certbot
[Unit]
Description=Run certbot twice daily

[Timer]
OnCalendar=*-*-* 00,12:00:00
RandomizedDelaySec=43200
Persistent=true

[Install]
WantedBy=timers.target
0 */12 * * * root test -x /usr/bin/certbot -a \! -d /run/systemd/system && perl -e 'sleep int(rand(43200))' && certbot -q renew --no-random-sleep-on-renew
```

- **`OnCalendar=*-*-* 00,12:00:00` with `RandomizedDelaySec=43200`**: at midnight and noon, each delayed by up to 12 hours at random, so millions of machines do not hit the CA at once. **`Persistent=true`**: a run missed while the machine was off happens at the next boot.
- **The cron line** does the same where systemd is not running (`! -d /run/systemd/system`), with a random sleep of its own.
- Both run `certbot -q renew` on `/etc/letsencrypt`: the `~/lab/le` tree above is yours to renew.

### certbot's nginx mode

`certbot --nginx` does the challenge and the configuration: it finds the `server` block whose `server_name` matches, answers the challenge through it, and then adds the TLS lines to it. Give it a plain port-80 site:

```sh runnable
sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name admin.example.test;

    default_type text/plain;
    return 200 "admin, set up by certbot\n";
}
EOF
sudo nginx -t && sudo nginx -s reload
```

```console runnable
$ sudo env REQUESTS_CA_BUNDLE=/etc/nlab/pebble/pebble.minica.pem certbot --nginx -d admin.example.test --redirect --server https://localhost:14000/dir --config-dir /home/learner/lab/le --work-dir /home/learner/lab/le/work --logs-dir /home/learner/lab/le/logs --non-interactive --agree-tos -m admin@example.test --no-eff-email 2>&1 | grep -E 'Successfully deployed|Congratulations'
Successfully deployed certificate for admin.example.test to /etc/nginx/conf.d/admin.conf
Congratulations! You have successfully enabled HTTPS on https://admin.example.test

$ cat /etc/nginx/conf.d/admin.conf
server {
    server_name admin.example.test;

    default_type text/plain;
    return 200 "admin, set up by certbot\n";

    listen 443 ssl; # managed by Certbot
    ssl_certificate /home/learner/lab/le/live/admin.example.test/fullchain.pem; # managed by Certbot
    ssl_certificate_key /home/learner/lab/le/live/admin.example.test/privkey.pem; # managed by Certbot
    include /home/learner/lab/le/options-ssl-nginx.conf; # managed by Certbot
    ssl_dhparam /home/learner/lab/le/ssl-dhparams.pem; # managed by Certbot

}
server {
    if ($host = admin.example.test) {
        return 301 https://$host$request_uri;
    } # managed by Certbot


    listen 80;
    server_name admin.example.test;
    return 404; # managed by Certbot


}
```
<!-- capture: certbot 4.0.0's two messages and the rewritten file, exactly as it leaves it -->

- **`--nginx`** without `certonly`: authenticate with the nginx plugin and install with it. For the challenge it adds a temporary location to the matching server, reloads nginx, and takes it out again.
- **The first block** lost `listen 80` and gained `listen 443 ssl`, the certificate lines, an `include` of certbot's TLS settings and its Diffie-Hellman parameters, each marked `# managed by Certbot`.
- **`--redirect`**: a new port-80 block that sends `admin.example.test` to HTTPS and answers 404 to any other Host.
- The deploy hook is not needed: the nginx installer reloads nginx after each renewal.

It is the quickest way from nothing to HTTPS on one machine. It also means a program edits your configuration, which fights with configuration kept in git or written by a tool such as Ansible. There, use `certonly --webroot` and a deploy hook, as above.

## acme.sh

acme.sh needs no root and no Python. Run it as the learner with its own home folder in `~/lab`:

```console runnable
$ NO_TIMESTAMP=1 acme.sh --home ~/lab/acme.sh --no-color --server https://localhost:14000/dir --ca-bundle /etc/nlab/pebble/pebble.minica.pem --issue -d api.example.test -w ~/lab/acme-root --cert-profile default | sed '/-----BEGIN CERTIFICATE-----/,/-----END CERTIFICATE-----/d'
Using CA: https://localhost:14000/dir
Create account key ok.
Registering account: https://localhost:14000/dir
Registered
ACCOUNT_THUMBPRINT='kq2vT8xW0mZ3yB7nC5rD1eF9gH4jK6lP2sQ8uV0wX3c'
Creating domain key
The domain key is here: /home/learner/lab/acme.sh/api.example.test_ecc/api.example.test.key
Single domain='api.example.test'
Getting webroot for domain='api.example.test'
Verifying: api.example.test
Processing. The CA is processing your order, please wait. (1/30)
Success
Verification finished, beginning signing.
Let's finalize the order.
Le_OrderFinalize='https://localhost:14000/finalize-order/Xa9...'
Downloading cert.
Le_LinkCert='https://localhost:14000/certZ/5b1e...'
Cert success.
Your cert is in: /home/learner/lab/acme.sh/api.example.test_ecc/api.example.test.cer
Your cert key is in: /home/learner/lab/acme.sh/api.example.test_ecc/api.example.test.key
The intermediate CA cert is in: /home/learner/lab/acme.sh/api.example.test_ecc/ca.cer
And the full-chain cert is in: /home/learner/lab/acme.sh/api.example.test_ecc/fullchain.cer
```
<!-- capture: acme.sh 3.1.2's lines (which progress line it prints, and whether a line warns that acme.sh is not installed in its home), with the thumbprint and URLs as they come -->

- **`NO_TIMESTAMP=1`**: leave the date off each line, for readability.
- **`--home DIR`**: where acme.sh keeps its account, settings and certificates; the default is `~/.acme.sh`, which the reset does not clear.
- **`--server URL`**: the CA. Without it acme.sh 3.1.2 uses ZeroSSL, its default since 2021; `--set-default-ca --server letsencrypt` changes the default.
- **`--ca-bundle FILE`**: the roots for the CA's API certificate, handed to curl as `--cacert` and saved for later runs.
- **`--issue -d NAME -w DIR`**: get a certificate, http-01 through the webroot. Other modes are `--standalone` (its own server on port 80), `--alpn` (tls-alpn-01 on 443), `--nginx` and `--dns dns_PROVIDER` for dns-01 and wildcards.
- **`--cert-profile default`**: the profile; support for profiles came in this very version, 3.1.2.
- **`api.example.test_ecc`**: the key is ECDSA P-256 (`ec-256`, the default), and ECDSA certificates live in an `_ecc` folder. `-k 2048` would make an RSA one in a folder without the suffix.
- **The sed** removes the certificate acme.sh prints after `Cert success.`.

### Install the certificate, never serve its folder

The files in `~/lab/acme.sh` are acme.sh's working copies. Its README says of them: "they are for internal use only, the folder structure may change in the future". `--install-cert` copies them where the server wants them and remembers to do it again at each renewal, followed by the reload:

```console runnable
$ mkdir -p ~/lab/tls && NO_TIMESTAMP=1 acme.sh --home ~/lab/acme.sh --no-color --install-cert -d api.example.test --ecc --key-file ~/lab/tls/api.key --fullchain-file ~/lab/tls/api.crt --reloadcmd 'sudo nginx -s reload'
Installing key to: /home/learner/lab/tls/api.key
Installing full chain to: /home/learner/lab/tls/api.crt
Running reload cmd: sudo nginx -s reload
Reload successful
```
<!-- capture: the four lines -->

- **`--ecc`**: pick the ECDSA certificate of that name.
- **`--key-file`, `--fullchain-file`**: where to copy them (also `--cert-file` and `--ca-file`).
- **`--reloadcmd`**: run after each copy; acme.sh runs as the learner, so it uses sudo.

```sh runnable
sudo tee /etc/nginx/conf.d/api-tls.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name api.example.test;

    ssl_certificate     /home/learner/lab/tls/api.crt;
    ssl_certificate_key /home/learner/lab/tls/api.key;

    default_type text/plain;
    return 200 "api from acme.sh\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://api.example.test/ 2>/dev/null || [ $i -ge 10 ]; do i=$((i+1)); sleep 1; done
api from acme.sh
```

### When acme.sh 3.1.2 renews

```console runnable
$ grep -E '^Le_(RenewalDays|NextRenewTimeStr)=' ~/lab/acme.sh/api.example.test_ecc/api.example.test.conf
Le_NextRenewTimeStr='2027-01-13T11:06:21Z'
Le_RenewalDays='60'
```
<!-- capture: the two lines, in the order acme.sh writes them; the date should be 59 days after issuance -->

acme.sh 3.1.2 renews 60 days after issuance, less a day, whatever the certificate's lifetime: `DEFAULT_RENEW=60` in the script. For a 90-day certificate that leaves a month. For a 45-day certificate, which Let's Encrypt's `tlsserver` profile has issued since May 2026 and its default profile will from 2028, it is two weeks too late, and for a 6-day one it is seven weeks too late. Let's Encrypt says it plainly: "renewing at a hardcoded interval of 60 days will no longer be sufficient". With this version, give `--days` at `--issue` (for example `--days 20` for 45-day certificates, `--days 3` for 6-day ones). acme.sh 3.1.4 and later check ARI by default (`NO_ARI=1` turns it off) and their cron job runs every 6 hours to catch the CA's window in time.

Renewal itself is `acme.sh --cron`, which `acme.sh --install-cronjob` adds to the user's crontab, once a day; it renews what is due, copies the files and runs the reload command.

## Choosing

| | nginx's ACME module | certbot | acme.sh |
| --- | --- | --- | --- |
| Runs | inside nginx, in a worker | from a timer, as root | from cron, as any user |
| Challenges | http-01, tls-alpn-01 | http-01 (webroot, standalone, nginx), dns-01 through plugins | http-01, tls-alpn-01, dns-01 through many DNS APIs |
| Wildcards | no | with dns-01 | with dns-01 |
| Renews (version on Ubuntu 26.04) | two thirds of the lifetime, ARI (0.4.2) | a third left, no ARI (4.0.0) | 59 days after issuance, no ARI (3.1.2) |
| nginx learns of a new certificate | at once, from memory | by a deploy hook that reloads | by a reload command |
| Files for other programs | in its state directory, not meant for others | `live/NAME/` | wherever `--install-cert` puts them |

Take the module when nginx itself terminates TLS for names it can prove on 80 or 443. Take certbot or acme.sh for wildcards, for certificates other programs share, or where nginx cannot have the module. Between the two, certbot is the one with most documentation and help; acme.sh has the widest DNS support and runs anywhere a shell does. Whichever you choose, check that the version you run renews in time for the lifetimes your CA issues, which is the subject of [the next lesson](renewal-and-lets-encrypt-changes).

```mistakes
- **Copying certbot's files to another place.** The copy never sees a renewal; point nginx at `live/NAME/`.
- **Serving acme.sh's working folder.** Use `--install-cert`, which copies again and reloads at each renewal.
- **No reload after renewal.** nginx keeps the certificate it read at the last start or reload until it is told; a renewed file on disk is not served until then.
- **A redirect or a regular-expression location catching the challenge.** Give the challenge path a `^~` location of its own on port 80.
- **`REQUESTS_CA_BUNDLE` only on the command line, for a private CA.** The first issuance works and every scheduled renewal fails.
- **acme.sh 3.1.2's default schedule with short certificates.** It renews after 59 days; a 45-day certificate has expired by then. Set `--days` or upgrade.
- **Expecting certbot 4.0.0 to keep a profile.** It forgets `--preferred-profile` at renewal; 4.1.0 and later store it.
```

## Practice

```quiz
id: cs-caret-tilde
question: "Why is the challenge location written `location ^~ /.well-known/acme-challenge/`?"
options:
  - "So that it matches case-insensitively"
  - text: "So that when it is the longest prefix match, nginx does not go on to check regular-expression locations"
    correct: true
  - "So that it matches only exact URIs"
  - "So that the CA can follow a redirect"
explain: "With `^~`, a matching prefix ends the search, so a `location ~ ...` elsewhere cannot take the token request."
```

```quiz
id: cs-live
question: "Which path belongs in `ssl_certificate` for a certificate certbot named `shop.example.com`?"
options:
  - "`/etc/letsencrypt/archive/shop.example.com/fullchain1.pem`"
  - text: "`/etc/letsencrypt/live/shop.example.com/fullchain.pem`"
    correct: true
  - "`/etc/letsencrypt/live/shop.example.com/cert.pem`"
  - "A copy of `fullchain.pem` in `/etc/nginx`"
explain: "`live` holds links that certbot moves to the newest files at each renewal; `cert.pem` lacks the intermediate."
```

```quiz
id: cs-deploy-hook
question: "certbot renews a certificate at 03:00 on a machine where the certificate was set up with `certonly --webroot` and no hook. What does nginx serve at 09:00?"
options:
  - "The new certificate: nginx watches the files"
  - text: "The old certificate, until something reloads or restarts nginx"
    correct: true
  - "Nothing: the old files are deleted"
  - "The new certificate, because certbot always reloads nginx"
explain: "nginx reads `ssl_certificate` files at start and reload. `--deploy-hook 'nginx -s reload'` closes the gap."
```

```quiz
id: cs-acmesh-days
question: "acme.sh 3.1.2 with its defaults gets a 45-day certificate. When does it renew it?"
options:
  - "When a third of the lifetime is left"
  - "When the CA's renewal window opens"
  - text: "59 days after issuance, two weeks after it expired"
    correct: true
  - "Every day"
explain: "3.1.2 renews `DEFAULT_RENEW=60` days after issuance, less a day, unless `--days` says otherwise."
```

```quiz
id: cs-nginx-mode
question: "What does `certbot --nginx -d admin.example.com --redirect` do that `certbot certonly --webroot` does not?"
options:
  - text: "It edits the matching server block, adding `listen 443 ssl`, the certificate lines and a port-80 redirect"
    correct: true
  - "It gets a wildcard certificate"
  - "It stores the certificate in nginx's memory"
  - "It uses tls-alpn-01"
explain: "The nginx plugin installs as well as authenticates, and marks each line it adds `# managed by Certbot`."
```

```quiz
id: cs-choose
question: "You need `*.example.com` on three nginx machines behind a balancer. Which fits?"
options:
  - "nginx's ACME module on each machine"
  - text: "certbot or acme.sh with dns-01 on one machine, the files shipped to the others, each reloaded after"
    correct: true
  - "certbot in nginx mode on each machine"
  - "Any client with http-01"
explain: "Wildcards need dns-01, which the module lacks; one certificate for three machines has to exist as files."
```

```task
id: cs-webroot
title: A webroot beside the redirect
goal: |
  Write `/etc/nginx/conf.d/webroot.conf`: a port-80 server for `shop.example.test` and `api.example.test` that serves `/.well-known/acme-challenge/` from `/home/learner/lab/acme-root` as `text/plain` (404 for a token that has no file), and sends every other request to the same host and URI over HTTPS with a 301.
hints:
  - "Make `/home/learner/lab/acme-root/.well-known/acme-challenge` as the learner first."
  - "`location ^~ /.well-known/acme-challenge/ { root ...; default_type text/plain; }`"
  - "`location / { return 301 https://$host$request_uri; }`"
checks:
  - name: A token file under the webroot is served on port 80
    run: |
      d=/home/learner/lab/acme-root/.well-known/acme-challenge; mkdir -p $d; t=$(openssl rand -hex 12); echo $t > $d/check-$t; r=$(curl -sS -m 10 http://api.example.test/.well-known/acme-challenge/check-$t 2>&1); rm -f $d/check-$t; [ "$r" = "$t" ] && echo served || echo "got: $r"
    expect: "served"
    within: 30
  - name: It goes out as text/plain
    run: |
      d=/home/learner/lab/acme-root/.well-known/acme-challenge; mkdir -p $d; t=$(openssl rand -hex 12); echo $t > $d/check-$t; curl -sS -m 10 -o /dev/null -w '%{http_code} %{content_type}\n' http://shop.example.test/.well-known/acme-challenge/check-$t 2>&1; rm -f $d/check-$t
    expect: "200 text/plain"
  - name: A token without a file gets 404, not a redirect
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://shop.example.test/.well-known/acme-challenge/no-such-token 2>&1
    expect: "404"
  - name: Everything else is redirected to HTTPS with its path and query
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' 'http://api.example.test/docs/v2?page=3' 2>&1
    expect: "301 https://api.example.test/docs/v2?page=3"
solution: |
  mkdir -p /home/learner/lab/acme-root/.well-known/acme-challenge
  sudo tee /etc/nginx/conf.d/webroot.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test api.example.test;

      location ^~ /.well-known/acme-challenge/ {
          root /home/learner/lab/acme-root;
          default_type text/plain;
      }

      location / {
          return 301 https://$host$request_uri;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: cs-certbot-static
title: A certificate from certbot, served and reloaded by its hook
goal: |
  Get a certificate for `static.example.test` from Pebble with `certbot certonly --webroot`, keeping certbot's folders in `/home/learner/lab/le` (config), `/home/learner/lab/le/work` and `/home/learner/lab/le/logs`, with a deploy hook that reloads nginx. Serve it from its `live` folder in a server for `static.example.test` on 443 that answers `static from certbot`. The port-80 side is yours to write as well (a webroot at `/home/learner/lab/acme-root`).
hints:
  - "Port 80 first: a server for `static.example.test` with the `^~` challenge location, then reload."
  - "`sudo env REQUESTS_CA_BUNDLE=/etc/nlab/pebble/pebble.minica.pem certbot certonly --webroot -w /home/learner/lab/acme-root -d static.example.test --server https://localhost:14000/dir --config-dir ... --non-interactive --agree-tos -m admin@example.test --no-eff-email --deploy-hook 'nginx -s reload'`"
  - "Then a 443 server with `ssl_certificate /home/learner/lab/le/live/static.example.test/fullchain.pem;` and the matching `privkey.pem`."
setup: |
  curl -sS -m 5 -o /dev/null --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:14000/dir 2>/dev/null || nlab acme > /dev/null 2>&1
  mkdir -p /home/learner/lab/acme-root/.well-known/acme-challenge
checks:
  - name: certbot is installed
    run: command -v certbot > /dev/null && echo installed || echo "certbot is not installed"
    expect: "installed"
  - name: https://static.example.test/ answers with a certificate from Pebble's current root
    run: |
      r=$(mktemp); curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o $r https://localhost:15000/roots/0 2>&1; curl -sS -m 10 --cacert $r https://static.example.test/ 2>&1; rm -f $r
    expect: "static from certbot"
    within: 60
  - name: nginx serves the certificate in certbot's live folder
    run: |
      a=$(timeout 10 openssl s_client -connect static.example.test:443 -servername static.example.test < /dev/null 2>/dev/null | openssl x509 -noout -fingerprint -sha256 2>&1); b=$(sudo openssl x509 -in /home/learner/lab/le/live/static.example.test/cert.pem -noout -fingerprint -sha256 2>&1); [ -n "$a" ] && [ "$a" = "$b" ] && echo same || echo "served: $a / live: $b"
    expect: "same"
  - name: The renewal configuration has a deploy hook that reloads nginx
    run: sudo grep -E '^deploy_hook = .*nginx -s reload' /home/learner/lab/le/renewal/static.example.test.conf > /dev/null 2>&1 && echo hooked || echo "no deploy_hook with nginx -s reload"
    expect: "hooked"
solution: |
  sudo tee /etc/nginx/conf.d/static-80.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      location ^~ /.well-known/acme-challenge/ {
          root /home/learner/lab/acme-root;
          default_type text/plain;
      }
      location / {
          return 301 https://$host$request_uri;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
  sudo env REQUESTS_CA_BUNDLE=/etc/nlab/pebble/pebble.minica.pem certbot certonly --webroot -w /home/learner/lab/acme-root -d static.example.test --server https://localhost:14000/dir --config-dir /home/learner/lab/le --work-dir /home/learner/lab/le/work --logs-dir /home/learner/lab/le/logs --non-interactive --agree-tos -m admin@example.test --no-eff-email --deploy-hook 'nginx -s reload'
  sudo tee /etc/nginx/conf.d/static-tls.conf > /dev/null <<'EOF'
  server {
      listen 443 ssl;
      server_name static.example.test;
      ssl_certificate     /home/learner/lab/le/live/static.example.test/fullchain.pem;
      ssl_certificate_key /home/learner/lab/le/live/static.example.test/privkey.pem;
      default_type text/plain;
      return 200 "static from certbot\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
