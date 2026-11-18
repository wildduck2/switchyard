---
id: modules-tls-and-http2
title: "Modules, TLS and HTTP/2"
summary: "Almost everything Apache does is a module, and Debian builds nearly all of them as shared objects you switch with a2enmod, where nginx compiles most of its features in. Tell the static modules from the shared ones, read a .load file and the Depends and Conflicts lines a2enmod follows, see what apxs is for, and map Apache's best-known modules to the nginx directives this course taught. Then put the same TLS front with HTTP/2 on both servers from a lab-CA certificate, compare them with curl and openssl, watch Apache upgrade a plain connection to h2c where nginx will not, and place mod_md and ModSecurity beside nginx's ACME module and its ModSecurity connector."
minutes: 40
objectives:
  - "List Apache's compiled-in modules with apache2 -l and the loaded ones with apache2ctl -M"
  - "Read a .load file's LoadModule line and the Depends and Conflicts comments that a2enmod follows"
  - "Say what apxs builds and compare it with nginx's dynamic modules"
  - "Map Apache's best-known modules to nginx's directives"
  - "Serve the same site over TLS with HTTP/2 on Apache and nginx and compare them with curl and openssl"
  - "Explain Apache's h2c upgrade, HTTP/2's limits on prefork, and that httpd 2.4 has no HTTP/3"
  - "Compare mod_md with nginx's ACME module, and ModSecurity on Apache with its nginx connector"
sources:
  - title: "Apache HTTP Server: Dynamic Shared Object (DSO) support"
    url: https://httpd.apache.org/docs/2.4/dso.html
  - title: "Debian's apache2 build rules (static modules)"
    url: https://salsa.debian.org/apache-team/apache2/-/raw/master/debian/rules
  - title: "Debian's ssl.load (packaging source)"
    url: https://salsa.debian.org/apache-team/apache2/-/raw/master/debian/config-dir/mods-available/ssl.load
  - title: "Debian's ssl.conf (packaging source)"
    url: https://salsa.debian.org/apache-team/apache2/-/raw/master/debian/config-dir/mods-available/ssl.conf
  - title: "Debian's http2.conf (packaging source)"
    url: https://salsa.debian.org/apache-team/apache2/-/raw/master/debian/config-dir/mods-available/http2.conf
  - title: "Debian's ports.conf (packaging source)"
    url: https://salsa.debian.org/apache-team/apache2/-/raw/master/debian/config-dir/ports.conf
  - title: "Apache HTTP Server: mod_ssl"
    url: https://httpd.apache.org/docs/2.4/mod/mod_ssl.html
  - title: "Apache HTTP Server: HTTP/2 guide"
    url: https://httpd.apache.org/docs/2.4/howto/http2.html
  - title: "Apache HTTP Server: mod_md"
    url: https://httpd.apache.org/docs/2.4/mod/mod_md.html
  - title: "ModSecurity (OWASP)"
    url: https://github.com/owasp-modsecurity/ModSecurity
---

## Compiled in, or loaded

Start Apache on the lab port:

```sh runnable
sudo sed -i 's/^Listen 80$/Listen 8180/' /etc/apache2/ports.conf
sudo sed -i 's/<VirtualHost \*:80>/<VirtualHost *:8180>/' /etc/apache2/sites-available/000-default.conf
echo 'ServerName localhost' | sudo tee /etc/apache2/conf-available/servername.conf > /dev/null
sudo a2enconf -q servername
nlab start apache /etc/apache2/apache2.conf
```

Apache's core does little by itself: authentication, rewriting, proxying, TLS, compression, even the access log are modules. [DSO support](https://httpd.apache.org/docs/2.4/dso.html) lets them "exist separately from the main httpd binary file", loaded at start by `LoadModule`. That loader is itself a module, `mod_so`, which "must be statically compiled into the Apache httpd core. It is the only module besides core which cannot be put into a DSO itself." What Debian compiles in, `apache2 -l` lists:

```console runnable
$ apache2 -l
Compiled in modules:
  core.c
  mod_so.c
  mod_watchdog.c
  http_core.c
  mod_log_config.c
  mod_logio.c
  mod_version.c
  mod_unixd.c
  mod_systemd.c
$ ls /etc/apache2/mods-available/*.load | wc -l
128
$ sudo apache2ctl -M 2>&1 | grep -c '(shared)'
19
```
<!-- capture: the compiled-in list (its order, and whether mod_systemd.c is there), the number of .load files and the number of shared modules loaded all vary with the build -->

Debian's [build rules](https://salsa.debian.org/apache-team/apache2/-/raw/master/debian/rules) say `--enable-mods-static="unixd logio watchdog version $(SYSTEMD_MOD)"` and `--enable-log-config=static`: the core, the module loader, the user switch (`mod_unixd`), the timer thread other modules use (`mod_watchdog`), `<IfVersion>` (`mod_version`), the log modules and systemd's notifier. Everything else, the MPMs too (`--enable-mpms-shared=all`), is a shared object in `/usr/lib/apache2/modules`, with a `.load` file in `mods-available`; about twenty are loaded on a fresh install.

nginx went the other way. Most of its features are compiled into the binary, chosen with `--with-...` and `--without-...` when it is built; dynamic modules exist since 1.9.11 and the nginx.org packages ship some (njs, the ACME module, GeoIP), each loaded with `load_module` at the top of `nginx.conf`, as [[modules-and-building-from-source]] showed. The docs price Apache's flexibility: a server built of DSOs starts "approximately 20% slower" and can run "approximately 5% slower under some platforms". Neither is what you notice on a server today; what you notice is that Apache's feature set changes with `a2enmod` and a restart, and nginx's with a different package or a rebuild.

## What a2enmod reads

A `.load` file is a `LoadModule` line and, in Debian's packaging, comments that `a2enmod` follows:

```console runnable
$ grep -H '' /etc/apache2/mods-available/ssl.load /etc/apache2/mods-available/proxy_balancer.load /etc/apache2/mods-available/mpm_prefork.load
/etc/apache2/mods-available/ssl.load:# Depends: mime socache_shmcb
/etc/apache2/mods-available/ssl.load:LoadModule ssl_module /usr/lib/apache2/modules/mod_ssl.so
/etc/apache2/mods-available/proxy_balancer.load:# Depends: proxy alias slotmem_shm
/etc/apache2/mods-available/proxy_balancer.load:LoadModule proxy_balancer_module /usr/lib/apache2/modules/mod_proxy_balancer.so
/etc/apache2/mods-available/mpm_prefork.load:# Conflicts: mpm_event mpm_worker
/etc/apache2/mods-available/mpm_prefork.load:LoadModule mpm_prefork_module /usr/lib/apache2/modules/mod_mpm_prefork.so
```

`grep -H ''` prints every line with its file name. **`LoadModule ssl_module /usr/lib/apache2/modules/mod_ssl.so`** names the module structure inside the object and the file to load. **`# Depends:`** lists modules `a2enmod` enables first: mod_ssl needs `mime` and `socache_shmcb`, the shared-memory cache its session cache uses. **`# Conflicts:`** lists modules that must be off, which is how `a2enmod` refused prefork beside event in this module's second lesson. A `.conf` file of the same name holds the module's settings and is enabled with it. These comments are Debian's; Apache itself ignores them, and a `LoadModule` line whose module needs another simply fails at start.

**apxs**, the APache eXtenSion tool, builds a module from source outside Apache's tree: "`apxs -cia mod_foo.c`" compiles it (`-c`), installs it (`-i`) and activates it with a `LoadModule` line (`-a`). On Ubuntu it comes with the `apache2-dev` package, which this lab does not install:

```console runnable
$ command -v apxs || echo 'no apxs here: it comes with apache2-dev'
no apxs here: it comes with apache2-dev
```

A module built against Apache 2.4's headers keeps loading across 2.4 releases. nginx's dynamic modules are stricter: one must be built from the same nginx version's source, configured with `--with-compat`, so every nginx upgrade means rebuilding third-party modules, which is why the nginx.org packages pin a module package to each nginx release.

## Apache's modules, in nginx terms

The modules you will meet in Apache configurations, and what this course used for each:

| Apache module | Does | nginx |
| --- | --- | --- |
| `mod_rewrite`, `mod_alias` | Rewrites, redirects, aliases | `rewrite`, `return`, `try_files`, `alias`, `map` ([[rewrites-and-redirects]]) |
| `mod_headers` | Response and request headers | `add_header`, `proxy_set_header` ([[headers-and-cors]]) |
| `mod_proxy`, `mod_proxy_http` | Reverse proxy | `proxy_pass` ([[reverse-proxy-basics]]) |
| `mod_proxy_balancer`, `mod_lbmethod_*` | Load balancing | `upstream` ([[upstreams-and-load-balancing]]) |
| `mod_proxy_hcheck` | Active health checks | `health_check`, NGINX Plus only; passive checks in open source ([[health-failover-and-affinity]]) |
| `mod_proxy_fcgi` | FastCGI, PHP-FPM | `fastcgi_pass` ([[fastcgi-uwsgi-and-scgi]]) |
| `mod_ssl` | TLS | `ssl_*` ([[tls-in-nginx]]) |
| `mod_http2` | HTTP/2 | `http2 on` ([[http2-and-http3]]) |
| `mod_md` | ACME certificates | `ngx_http_acme_module` ([[certificates-and-acme]]) |
| `mod_cache`, `mod_cache_disk` | Caching | `proxy_cache` ([[proxy-caching]]) |
| `mod_deflate` | Compression | `gzip` ([[compression-and-response-filters]]) |
| `mod_auth_basic`, `mod_authn_file`, `mod_authz_*` | Passwords and access rules | `auth_basic`, `allow`, `deny` ([[access-control-and-auth]]) |
| `mod_remoteip` | Client address from a proxy header | `realip` (this module's last lesson) |
| `mod_status` | Status page | `stub_status` ([[observability]]) |
| `mod_reqtimeout` | Timeouts for reading requests | `client_header_timeout`, `client_body_timeout` ([[buffering-timeouts-and-errors]]) |
| `mod_lua` | Scripting | njs ([[njs-scripting]]) |
| `mod_php` | PHP inside the worker | none: PHP-FPM, as in the second lesson |

## The same TLS front on both

Get a certificate for `example.test` and `www.example.test` from the lab CA, turn on mod_ssl and mod_http2, and move Debian's TLS port from 443 to 8443:

```console runnable
$ nlab cert example.test www.example.test
/home/learner/lab/certs/example.test.crt and example.test.key for example.test www.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
$ sudo a2enmod -q ssl http2
Enabling module socache_shmcb.
Enabling module ssl.
Enabling module http2.
$ grep -A2 'ssl_module' /etc/apache2/ports.conf
<IfModule ssl_module>
	Listen 443
</IfModule>
$ sudo sed -i 's/Listen 443$/Listen 8443/' /etc/apache2/ports.conf
```
<!-- capture: a2enmod enables socache_shmcb for ssl; the order of its lines may differ -->

`a2enmod` followed `ssl.load`'s `Depends` line and enabled `socache_shmcb` first; `mime` was already on. Debian's [ports.conf](https://salsa.debian.org/apache-team/apache2/-/raw/master/debian/config-dir/ports.conf) listens on 443 only inside `<IfModule ssl_module>`, so the port appears with the module, and the `sed` moves it to 8443 beside nginx's 443. Enabling ssl also brings Debian's [ssl.conf](https://salsa.debian.org/apache-team/apache2/-/raw/master/debian/config-dir/mods-available/ssl.conf), whose settings you would otherwise write yourself: `SSLProtocol all -SSLv2 -SSLv3 -TLSv1 -TLSv1.1` (TLS 1.2 and 1.3), `SSLCipherSuite HIGH:!aNULL`, `SSLSessionCache shmcb:${APACHE_RUN_DIR}/ssl_scache(512000)` and `SSLSessionTickets off`. And [http2.conf](https://salsa.debian.org/apache-team/apache2/-/raw/master/debian/config-dir/mods-available/http2.conf) sets `Protocols h2 h2c http/1.1` for the whole server.

The site, with its own folder:

```sh runnable
mkdir -p ~/lab/tls
echo 'Served over TLS' > ~/lab/tls/index.html
sudo tee /etc/apache2/sites-available/tls.conf > /dev/null <<'EOF'
<VirtualHost *:8443>
    ServerName www.example.test
    ServerAlias example.test
    DocumentRoot /home/learner/lab/tls
    <Directory /home/learner/lab/tls>
        Require all granted
    </Directory>

    SSLEngine on
    SSLCertificateFile /home/learner/lab/certs/example.test.crt
    SSLCertificateKeyFile /home/learner/lab/certs/example.test.key
    Protocols h2 http/1.1
</VirtualHost>
EOF
sudo a2ensite -q tls
sudo apache2ctl configtest && nlab start apache /etc/apache2/apache2.conf
```

From [mod_ssl](https://httpd.apache.org/docs/2.4/mod/mod_ssl.html):

- **`SSLEngine on`** "toggles the usage of the SSL/TLS Protocol Engine" for this virtual host: nginx's `ssl` on the `listen` line.
- **`SSLCertificateFile`**: the certificate, which since 2.4.8 "may also include intermediate CA certificates, sorted from leaf to root", as nginx's `ssl_certificate` does; `SSLCertificateChainFile` is the obsolete separate form you will see in old guides.
- **`SSLCertificateKeyFile`**: "the PEM-encoded private key file for the server": `ssl_certificate_key`.
- **`Protocols h2 http/1.1`**: this site offers HTTP/2 over TLS and HTTP/1.1, in that order of preference, through ALPN: nginx's `http2 on`. Leaving out `h2c` here is harmless; it only matters on plain ports.

Ports and modules changed, so it is a full restart. `nlab start` should now report both ports, `listening on 8180 8443`. The same front in nginx:

```sh runnable
sudo tee /etc/nginx/conf.d/tls.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    http2 on;
    server_name www.example.test example.test;
    root /home/learner/lab/tls;

    ssl_certificate /home/learner/lab/certs/example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/example.test.key;
}
EOF
sudo nginx -t && sudo nginx -s reload
```

Compare them with curl, which trusts the lab CA:

```console runnable
$ i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q TLS || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for u in https://www.example.test/ https://www.example.test:8443/; do printf '%-31s ' "$u"; curl -sS -m 10 -o /dev/null -w 'HTTP/%{http_version} %{http_code} verify=%{ssl_verify_result}\n' "$u"; done
https://www.example.test/       HTTP/2 200 verify=0
https://www.example.test:8443/  HTTP/2 200 verify=0
$ for u in https://www.example.test/ https://www.example.test:8443/; do curl -sS -m 10 "$u"; done
Served over TLS
Served over TLS
```

The loop first waits for nginx's reload. `%{http_version}` is the protocol curl used, `2` for HTTP/2; `%{ssl_verify_result}` is 0 when the certificate chain checked out. The handshake itself, with `openssl s_client` asking for `h2` by ALPN:

```console runnable
$ for p in 443 8443; do echo "port $p"; openssl s_client -connect 127.0.0.1:$p -servername www.example.test -alpn h2 < /dev/null 2>/dev/null | grep -E '^(New,|ALPN|Verify return)'; done
port 443
New, TLSv1.3, Cipher is TLS_AES_256_GCM_SHA384
ALPN protocol: h2
Verify return code: 0 (ok)
port 8443
New, TLSv1.3, Cipher is TLS_AES_256_GCM_SHA384
ALPN protocol: h2
Verify return code: 0 (ok)
```
<!-- capture: both ports agree on TLS 1.3, h2 and a verified chain; the cipher may differ -->

`-servername` sends SNI, so each server picks the right site and certificate; `-alpn h2` offers HTTP/2; `< /dev/null` closes the connection after the handshake. Same protocol, same ALPN answer, same chain. The configurations differ in words, not in shape: a site, a certificate and key, a protocol list.

## HTTP/2 without TLS, and the limits

[Apache's HTTP/2 guide](https://httpd.apache.org/docs/2.4/howto/http2.html) names the variants: `h2` over TLS, and `h2c` in cleartext. Debian's `Protocols h2 h2c http/1.1` gives every plain-port site h2c, and Apache accepts both ways of starting it: the HTTP/2 preface sent straight away, and an HTTP/1.1 request that asks to switch with `Upgrade: h2c`. nginx accepts only the first, as [[http2-and-http3]] showed. curl's `--http2` on an `http://` URL asks for the upgrade:

```console runnable
$ curl -sS -m 10 --http2 -o /dev/null -w 'apache %{http_version}\n' http://localhost:8180/
apache 2
$ curl -sS -m 10 --http2 -o /dev/null -w 'nginx %{http_version}\n' http://localhost/
nginx 1.1
```
<!-- capture: Apache switches to HTTP/2 on the upgrade, nginx answers in HTTP/1.1 -->

Browsers speak HTTP/2 only over TLS, so h2c matters between proxies and back ends. Two limits from the same guide: HTTP/2 "is supported in all multi-processing modules that come with httpd. However, if you use the prefork mpm, there will be severe restrictions": "mod_http2 will only process one request at a time per connection", which undoes HTTP/2's point, so a server held on prefork by mod_php gets little from it. And Apache httpd 2.4 has no HTTP/3; the guide covers only h2, h2c and HTTP/1.1. nginx serves HTTP/3 over QUIC with `listen 443 quic`.

## Certificates by ACME: mod_md

[mod_md](https://httpd.apache.org/docs/2.4/mod/mod_md.html) (2.4.30 and later, still marked experimental) is Apache's ACME client: "Managing domains across virtual hosts, certificate provisioning via the ACME protocol". You name the domain with `MDomain`, and a TLS site with that name needs no certificate lines:

```apache
MDContactEmail admin@example.org
MDCertificateAgreement accepted
MDomain example.org

<VirtualHost *:443>
    ServerName example.org
    SSLEngine on
</VirtualHost>
```

It answers http-01 when the server listens on 80, adds tls-alpn-01 when it listens on 443, and dns-01 through a script you give `MDChallengeDns01`, which wildcards require. Until the first certificate arrives, requests for the domain get "a '503 Service Unavailable'". A renewed certificate waits in a staging area and "will be activated on the next server restart/reload": the log says "A graceful server restart now is recommended", and you arrange it, with `MDMessageCmd` for example.

nginx's `ngx_http_acme_module` from [[certificates-and-acme]] is the same idea a decade later: `acme_issuer` and `acme_certificate` in place of `MDomain`, http-01 and tls-alpn-01 but no dns-01, so no wildcards, and a renewed certificate served through `$acme_certificate` without a reload. Both are configured where the site is, which is the point: no certbot cron job and no separate reload hook. [[certificates-and-acme]] compares the renewal timing of both with the other servers.

## ModSecurity

The best-known web application firewall began here: the [ModSecurity README](https://github.com/owasp-modsecurity/ModSecurity) says it "started as just an Apache module" and later grew "to support other platforms". Version 2 is still the Apache module, mod_security2, which Ubuntu packages for Apache. Version 3, libModSecurity, is a "complete rewrite" without the Apache dependency, and web servers reach it through connectors; nginx's is ModSecurity-nginx. Its sponsor stepped back ("Sponsorship will end July 1, 2024") and the project now lives under OWASP. On Apache, the WAF and its rules run in the same process with the module it grew up in; on nginx, it is a third-party dynamic module, and [[hardening-nginx]] weighed it and its alternatives.

## A light look with h2load

`h2load`, from nghttp2, loads a server over HTTP/2. Give both TLS fronts the same short run:

```console runnable
$ for u in https://www.example.test/ https://www.example.test:8443/; do echo "$u"; h2load -n 2000 -c 10 -m 10 "$u" | grep -E '^(finished in|requests:|status codes:)'; done
https://www.example.test/
finished in 160.82ms, 12436.51 req/s, 1.29MB/s
requests: 2000 total, 2000 started, 2000 done, 2000 succeeded, 0 failed, 0 errored, 0 timeout
status codes: 2000 2xx, 0 3xx, 0 4xx, 0 5xx
https://www.example.test:8443/
finished in 248.30ms, 8054.77 req/s, 1.10MB/s
requests: 2000 total, 2000 started, 2000 done, 2000 succeeded, 0 failed, 0 errored, 0 timeout
status codes: 2000 2xx, 0 3xx, 0 4xx, 0 5xx
```
<!-- capture: 2000 succeeded and 2000 2xx on both; times and rates vary from run to run -->

`-n 2000` requests over `-c 10` connections with up to `-m 10` streams at once on each: HTTP/2's multiplexing at work. **`requests:`** and **`status codes:`** are the lines to read: every request succeeded on both, with 2xx. The rate line is a fraction of a second on a shared machine, the load tool included, and ranks nothing, as in the second lesson.

```mistakes
- **Enabling ssl and keeping port 443 in ports.conf beside nginx.** Debian's `Listen 443` appears with the module; move it, or Apache fails to start with the port taken.
- **Changing modules with a graceful restart in mind.** A new `LoadModule` needs the server stopped and started; in the lab, `nlab start`.
- **Copying `SSLCertificateChainFile` from an old guide.** Since 2.4.8 the chain goes into `SSLCertificateFile`, leaf first.
- **Expecting HTTP/2 to help on prefork.** One request at a time per connection; move to event, and PHP to PHP-FPM.
- **Looking for HTTP/3 in Apache 2.4.** There is none; put a server that has it in front.
```

## Practice

```quiz
id: mt-static
question: "Which module must be compiled into Apache, because it is what loads the others?"
options:
  - "mod_ssl"
  - text: "mod_so"
    correct: true
  - "mod_rewrite"
  - "mpm_event"
explain: "mod_so implements LoadModule; it is the only module besides core that cannot be a DSO."
```

```quiz
id: mt-depends
question: "`ssl.load` begins with `# Depends: mime socache_shmcb`. What reads that line?"
options:
  - "Apache, at start"
  - text: "Debian's a2enmod, which enables those modules first"
    correct: true
  - "apxs"
  - "apache2ctl configtest"
explain: "Depends and Conflicts are Debian's comments for a2enmod; to Apache they are comments."
```

```quiz
id: mt-sslengine
question: "Which pair is Apache's equivalent of nginx's `listen 443 ssl;` with `http2 on;` in one server?"
options:
  - text: "SSLEngine on and Protocols h2 http/1.1 in a <VirtualHost *:443>"
    correct: true
  - "SSLProtocol h2 and Listen 443 http2"
  - "LoadModule ssl_module and H2Direct on"
  - "SSLEngine optional and Protocols h2c"
explain: "SSLEngine turns TLS on for the virtual host; Protocols lists what ALPN may agree, in order of preference."
```

```quiz
id: mt-h2c
question: "curl sends `Upgrade: h2c` on a plain HTTP/1.1 request. What do Apache with Debian's http2.conf and nginx with http2 on do?"
options:
  - "Both switch to HTTP/2"
  - text: "Apache switches to HTTP/2; nginx ignores the upgrade and answers in HTTP/1.1"
    correct: true
  - "Both refuse the request"
  - "nginx switches; Apache needs TLS"
explain: "nginx accepts cleartext HTTP/2 only by prior knowledge, the preface sent first."
```

```quiz
id: mt-md
question: "What does mod_md do with a renewed certificate?"
options:
  - "Serves it at once"
  - text: "Keeps it in a staging area until the next restart or graceful restart"
    correct: true
  - "Writes it over the files named by SSLCertificateFile"
  - "Emails it to MDContactEmail"
explain: "The log recommends a graceful restart; MDMessageCmd can trigger one. nginx's ACME module serves a renewed certificate without a reload."
```

```task
id: mt-tls-front
title: The same TLS front for admin.example.test
goal: |
  The setup left `/home/learner/lab/secure/index.html` and started Apache on 8180. Serve that folder for `admin.example.test` over TLS with HTTP/2 on **both** servers, with a certificate from the lab CA:

  - nginx on port 443, and Apache on port **8443**;
  - each answering `Secure page` over HTTP/2 with a certificate curl verifies;
  - and each sending plain HTTP to its TLS port with a 301 that keeps the path: nginx from port 80 to `https://admin.example.test/...`, Apache from 8180 to `https://admin.example.test:8443/...`.

  Write Apache's sites in `/etc/apache2/sites-available/admin.conf` and nginx's in `/etc/nginx/conf.d/admin.conf`.
hints:
  - "`nlab cert admin.example.test` writes `/home/learner/lab/certs/admin.example.test.crt` and `.key`."
  - "Apache: `sudo a2enmod ssl http2`, `sudo sed -i 's/Listen 443$/Listen 8443/' /etc/apache2/ports.conf`, a `<VirtualHost *:8443>` with `SSLEngine on`, the two certificate lines and `Protocols h2 http/1.1`, and a `<VirtualHost *:8180>` with `Redirect permanent / https://admin.example.test:8443/`. Then a full restart: `nlab start apache /etc/apache2/apache2.conf`."
  - "nginx: one server with `listen 443 ssl;` and `http2 on;`, another on 80 with `return 301 https://$host$request_uri;`."
setup: |
  mkdir -p /home/learner/lab/secure
  echo 'Secure page' > /home/learner/lab/secure/index.html
  @include shared/apache-on-8180.sh
checks:
  - name: Apache serves it over HTTP/2 with a verified certificate on 8443
    run: |
      curl -sS -m 10 -w '%{http_version} %{ssl_verify_result}' https://admin.example.test:8443/ 2>&1 | tr '\n' ' '
    expect: Secure page 2 0
    within: 30
  - name: nginx serves it over HTTP/2 with a verified certificate on 443
    run: |
      curl -sS -m 10 -w '%{http_version} %{ssl_verify_result}' https://admin.example.test/ 2>&1 | tr '\n' ' '
    expect: Secure page 2 0
    within: 30
  - name: Both send plain HTTP to their TLS port, keeping the path
    run: |
      for u in http://admin.example.test/a/b http://admin.example.test:8180/a/b; do curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}|' "$u" 2>&1; done; echo
    expect: "301 https://admin.example.test/a/b|301 https://admin.example.test:8443/a/b|"
    within: 30
solution: |
  nlab cert admin.example.test
  sudo a2enmod ssl http2
  sudo sed -i 's/Listen 443$/Listen 8443/' /etc/apache2/ports.conf
  sudo tee /etc/apache2/sites-available/admin.conf > /dev/null <<'EOF'
  <VirtualHost *:8180>
      ServerName admin.example.test
      Redirect permanent / https://admin.example.test:8443/
  </VirtualHost>
  <VirtualHost *:8443>
      ServerName admin.example.test
      DocumentRoot /home/learner/lab/secure
      <Directory /home/learner/lab/secure>
          Require all granted
      </Directory>
      SSLEngine on
      SSLCertificateFile /home/learner/lab/certs/admin.example.test.crt
      SSLCertificateKeyFile /home/learner/lab/certs/admin.example.test.key
      Protocols h2 http/1.1
  </VirtualHost>
  EOF
  sudo a2ensite admin
  sudo apache2ctl configtest && nlab start apache /etc/apache2/apache2.conf
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      return 301 https://$host$request_uri;
  }
  server {
      listen 443 ssl;
      http2 on;
      server_name admin.example.test;
      root /home/learner/lab/secure;

      ssl_certificate /home/learner/lab/certs/admin.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/admin.example.test.key;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
