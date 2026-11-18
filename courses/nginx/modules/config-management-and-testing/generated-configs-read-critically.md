---
id: generated-configs-read-critically
title: "Generated configurations, read critically"
summary: "nginxconfig.io writes a complete, tidy configuration from a web form, and much of it is good advice from 2024 or earlier. Read its output line by line, install it on the node, and find what nginx 1.31 warns about, what curl shows it got wrong, what gixy flags and what does not fit nginx.org's layout. Fix it until nginx -t is silent, then compare how Apache httpd, HAProxy, Caddy, Traefik, Envoy and the CDNs manage and test their configuration."
minutes: 45
objectives:
  - "Read the files nginxconfig.io generates and say what each directive does"
  - "Find what is out of date for nginx 1.31: listen http2, OCSP stapling, X-XSS-Protection, interest-cohort, proxy_http_version"
  - "Find what is risky: headers lost in a location, a wildcard redirect on the wrong certificate, public resolvers, a dhparam file, an error log sent to /dev/null"
  - "Adapt a generated site to nginx.org's layout and modernise it until nginx -t prints nothing"
  - "Compare how Apache httpd, HAProxy, Caddy, Traefik, Envoy and the CDNs split, parameterise, check and apply configuration"
sources:
  - title: "nginxconfig.io (DigitalOcean), repository"
    url: https://github.com/digitalocean/nginxconfig.io
  - title: "nginxconfig.io source: generators/conf/nginx.conf.js"
    url: https://raw.githubusercontent.com/digitalocean/nginxconfig.io/master/src/nginxconfig/generators/conf/nginx.conf.js
  - title: "nginxconfig.io source: generators/conf/website.conf.js"
    url: https://raw.githubusercontent.com/digitalocean/nginxconfig.io/master/src/nginxconfig/generators/conf/website.conf.js
  - title: "nginxconfig.io source: the security section's defaults"
    url: https://raw.githubusercontent.com/digitalocean/nginxconfig.io/master/src/nginxconfig/templates/global_sections/security.vue
  - title: "nginxconfig.io source: generators/conf/proxy.conf.js"
    url: https://raw.githubusercontent.com/digitalocean/nginxconfig.io/master/src/nginxconfig/generators/conf/proxy.conf.js
  - title: "nginx: ngx_http_v2_module (http2)"
    url: https://nginx.org/en/docs/http/ngx_http_v2_module.html
  - title: "nginx source: src/event/ngx_event_openssl_stapling.c (stapling warnings)"
    url: https://raw.githubusercontent.com/nginx/nginx/master/src/event/ngx_event_openssl_stapling.c
  - title: "WICG: Federated Learning of Cohorts (FLoC)"
    url: https://github.com/WICG/floc
  - title: "Apache httpd: core directives (Include, IncludeOptional, Define)"
    url: https://httpd.apache.org/docs/2.4/mod/core.html
  - title: "Apache httpd: mod_macro"
    url: https://httpd.apache.org/docs/2.4/mod/mod_macro.html
  - title: "Apache httpd: apachectl"
    url: https://httpd.apache.org/docs/2.4/programs/apachectl.html
  - title: "Debian: a2ensite(8)"
    url: https://manpages.debian.org/trixie/apache2/a2ensite.8.en.html
  - title: "HAProxy 3.2 configuration manual"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "HAProxy 3.2 management guide"
    url: https://docs.haproxy.org/3.2/management.html
  - title: "Caddy: command line"
    url: https://caddyserver.com/docs/command-line
  - title: "Caddy: Caddyfile concepts"
    url: https://caddyserver.com/docs/caddyfile/concepts
  - title: "Caddy: API"
    url: https://caddyserver.com/docs/api
  - title: "Traefik: providers overview"
    url: https://doc.traefik.io/traefik/reference/install-configuration/providers/overview/
  - title: "Traefik: File provider"
    url: https://doc.traefik.io/traefik/reference/install-configuration/providers/others/file/
  - title: "Envoy: command line options"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/operations/cli.rst
  - title: "Envoy: dynamic configuration (xDS)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/intro/arch_overview/operations/dynamic_configuration.rst
  - title: "Cloudflare: Terraform"
    url: https://developers.cloudflare.com/terraform/
  - title: "AWS CloudFormation: AWS::CloudFront::Distribution"
    url: https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-resource-cloudfront-distribution.html
---

## A configuration from a form

Sooner or later a configuration arrives that nobody on the team wrote: from a generator, a blog post, a vendor's guide, an AI assistant. It is usually tidy and complete, and some of it is wrong for the nginx you run, because it was right for an older one or was never right for your case. This lesson takes the best known generator and reads its output the way a reviewer would.

**nginxconfig.io** is DigitalOcean's generator, MIT-licensed, with its source on [GitHub](https://github.com/digitalocean/nginxconfig.io). A web form asks for the domain, the document root, HTTPS, PHP, a reverse proxy and so on, and offers a tar archive of files: `nginx.conf`, one `sites-available/DOMAIN.conf` per site, and shared snippets in `nginxconfig.io/`. The repository's last push was on December 14, 2024 (GitHub's `pushed_at`), so what follows is its output today: the generator has not followed nginx since. The listings below come from reading its source with the form's defaults, the domain set to `shop.example.test` and PHP turned off, which leaves a static HTTPS site. The generator lines values up in columns; here each directive has one space after its name.

## What it generates

### nginx.conf

```nginx
# Generated by nginxconfig.io
# See nginxconfig.txt for the configuration share link
user www-data;
pid /run/nginx.pid;
worker_processes auto;
worker_rlimit_nofile 65535;

# Load modules
include /etc/nginx/modules-enabled/*.conf;

events {
    multi_accept on;
    worker_connections 65535;
}

http {
    charset utf-8;
    sendfile on;
    tcp_nopush on;
    tcp_nodelay on;
    server_tokens off;
    log_not_found off;
    types_hash_max_size 2048;
    types_hash_bucket_size 64;
    client_max_body_size 16M;

    # MIME
    include mime.types;
    default_type application/octet-stream;

    # Logging
    access_log off;
    error_log /dev/null;

    # SSL
    ssl_session_timeout 1d;
    ssl_session_cache shared:SSL:10m;
    ssl_session_tickets off;

    # Diffie-Hellman parameter for DHE ciphersuites
    ssl_dhparam /etc/nginx/dhparam.pem;

    # Mozilla Intermediate configuration
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_ciphers ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-CHACHA20-POLY1305:DHE-RSA-AES128-GCM-SHA256:DHE-RSA-AES256-GCM-SHA384;

    # OCSP Stapling
    ssl_stapling on;
    ssl_stapling_verify on;
    resolver 1.1.1.1 1.0.0.1 8.8.8.8 8.8.4.4 208.67.222.222 208.67.220.220 valid=60s;
    resolver_timeout 2s;

    # Load configs
    include /etc/nginx/conf.d/*.conf;
    include /etc/nginx/sites-enabled/*;
}
```

- **`user www-data;`** runs the workers as Debian's web user; nginx.org's packages create and use `nginx`. **`pid`**, **`worker_processes auto`**: as in the stock file.
- **`worker_rlimit_nofile 65535;`** raises the workers' open-file limit; **`worker_connections 65535;`** lets each worker hold that many connections, and every proxied connection needs two descriptors. **`multi_accept on;`** makes a worker accept every pending connection at once rather than one per event. [[performance-tuning]] covered all three.
- **`include /etc/nginx/modules-enabled/*.conf;`** is Debian's way of loading dynamic modules, one `load_module` file per package; nginx.org's packages have no such directory.
- **`charset utf-8;`** adds `; charset=utf-8` to the `Content-Type` of text responses. **`sendfile`**, **`tcp_nopush`**, **`tcp_nodelay`**: kernel copying and packet coalescing, from [[serving-static-content]]. **`server_tokens off;`** hides the version. **`log_not_found off;`** stops logging missing files to the error log. **`types_hash_max_size`** and **`types_hash_bucket_size`** size the hash of MIME types. **`client_max_body_size 16M;`** allows uploads up to 16 MB instead of 1.
- **`access_log off;`** and **`error_log /dev/null;`** at the `http` level: no access log and no error log, unless a server sets its own.
- **The `ssl_` lines**: a shared session cache of 10 MB that keeps sessions for a day, no session tickets, TLS 1.2 and 1.3 with Mozilla's "intermediate" cipher list, and a Diffie-Hellman parameter file for the two `DHE-` suites in it, as [[tls-in-nginx]] explained.
- **`ssl_stapling on; ssl_stapling_verify on;`** turn on OCSP stapling, and **`resolver ... valid=60s; resolver_timeout 2s;`** give nginx DNS servers to find the OCSP responder with: Cloudflare's, Google's and OpenDNS's public resolvers, the form's default.
- **`include .../conf.d/*.conf;`** and **`include .../sites-enabled/*;`** load sites from both layouts this module's first lesson compared.

### sites-available/shop.example.test.conf

```nginx
server {
    listen 443 ssl http2;
    listen [::]:443 ssl http2;
    server_name shop.example.test;
    root /var/www/shop.example.test/public;

    # SSL
    ssl_certificate /etc/letsencrypt/live/shop.example.test/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/shop.example.test/privkey.pem;
    ssl_trusted_certificate /etc/letsencrypt/live/shop.example.test/chain.pem;

    # security
    include nginxconfig.io/security.conf;

    # logging
    access_log /var/log/nginx/access.log combined buffer=512k flush=1m;
    error_log /var/log/nginx/error.log warn;

    # additional config
    include nginxconfig.io/general.conf;
}

# subdomains redirect
server {
    listen 443 ssl http2;
    listen [::]:443 ssl http2;
    server_name *.shop.example.test;

    # SSL
    ssl_certificate /etc/letsencrypt/live/shop.example.test/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/shop.example.test/privkey.pem;
    ssl_trusted_certificate /etc/letsencrypt/live/shop.example.test/chain.pem;
    return 301 https://shop.example.test$request_uri;
}

# HTTP redirect
server {
    listen 80;
    listen [::]:80;
    server_name .shop.example.test;
    include nginxconfig.io/letsencrypt.conf;

    location / {
        return 301 https://shop.example.test$request_uri;
    }
}
```

- **`listen 443 ssl http2;`** and the `[::]` line: TLS on port 443 over IPv4 and IPv6, with HTTP/2 switched on by a `listen` parameter.
- **`root`**: the site's files, under `/var/www/DOMAIN/public`.
- **`ssl_certificate`**, **`ssl_certificate_key`**: certbot's paths for a Let's Encrypt certificate; **`ssl_trusted_certificate`** points at the chain, which stapling verification needs.
- **`include nginxconfig.io/security.conf;`**: the security headers, below. The path is relative, so nginx reads it from `/etc/nginx/`.
- **`access_log ... combined buffer=512k flush=1m;`**: the site's own access log in the `combined` format, written from a 512 KB buffer at least once a minute. **`error_log ... warn;`**: its own error log, from `warn` up.
- **`include nginxconfig.io/general.conf;`**: caching rules, compression and two quiet locations, below.
- **The second server**, the "subdomains redirect", answers HTTPS for any name under `shop.example.test` with the same certificate and a `301` to the main name.
- **The third server** answers plain HTTP on port 80 for the domain and every subdomain (the leading dot in `.shop.example.test` covers both), serves ACME challenges from `letsencrypt.conf`, and redirects everything else to HTTPS.

### nginxconfig.io/security.conf, general.conf and letsencrypt.conf

```nginx
# security headers
add_header X-XSS-Protection "1; mode=block" always;
add_header X-Content-Type-Options "nosniff" always;
add_header Referrer-Policy "no-referrer-when-downgrade" always;
add_header Content-Security-Policy "default-src 'self' http: https: ws: wss: data: blob: 'unsafe-inline'; frame-ancestors 'self';" always;
add_header Permissions-Policy "interest-cohort=()" always;
add_header Strict-Transport-Security "max-age=31536000; includeSubDomains" always;

# . files
location ~ /\.(?!well-known) {
    deny all;
}
```

```nginx
# favicon.ico
location = /favicon.ico {
    log_not_found off;
}

# robots.txt
location = /robots.txt {
    log_not_found off;
}

# assets, media
location ~* \.(?:css(\.map)?|js(\.map)?|jpe?g|png|gif|ico|cur|heic|webp|tiff?|mp3|m4a|aac|ogg|midi?|wav|mp4|mov|webm|mpe?g|avi|ogv|flv|wmv)$ {
    expires 7d;
}

# svg, fonts
location ~* \.(?:svgz?|ttf|ttc|otf|eot|woff2?)$ {
    add_header Access-Control-Allow-Origin "*";
    expires 7d;
}

# gzip
gzip on;
gzip_vary on;
gzip_proxied any;
gzip_comp_level 6;
gzip_types text/plain text/css text/xml application/json application/javascript application/rss+xml application/atom+xml image/svg+xml;
```

```nginx
# ACME-challenge
location ^~ /.well-known/acme-challenge/ {
    root /var/www/_letsencrypt;
}
```

- **The six headers** were the subject of [[headers-and-cors]]: the XSS filter, no MIME sniffing, how much of a URL to send as `Referer`, a Content Security Policy, a Permissions Policy, and HSTS for a year including subdomains. All carry `always`, so error responses get them too. HSTS lands in this shared file because every site in the form had it on.
- **`location ~ /\.(?!well-known)`** refuses any path with a component starting with a dot, `.git` or `.env` say, except `.well-known`; `(?!...)` is a negative lookahead.
- **`favicon.ico` and `robots.txt`**: no error-log lines when they are missing.
- **The two regular-expression locations** give scripts, styles, images, audio and video, then SVG and fonts, an `Expires` header and `Cache-Control: max-age=604800` (seven days). SVG and fonts also get `Access-Control-Allow-Origin: *`, so pages on other origins may load them.
- **The `gzip_` lines** compress the listed types at level 6, for proxied requests too (`any`), with `Vary: Accept-Encoding`, as in [[compression-and-response-filters]].
- **`letsencrypt.conf`** serves certbot's webroot challenges; `^~` stops nginx from looking at regular expressions for those paths, so the dot-file rule does not catch them.

## The site on the node

The node has nginx.org's layout, not Debian's, so the generated files need adapting before nginx can load them. The copy below changes only what the node forces:

- The `http`-level lines go into `conf.d/00-generated-http.conf`, without the ones the stock `nginx.conf` already sets (`sendfile`, `include mime.types`, `default_type`, the logs) and without the main-context lines (`user`, the worker settings, `modules-enabled`).
- `ssl_dhparam` is left out: `/etc/nginx/dhparam.pem` does not exist, and with a missing file `nginx -t` stops with `BIO_new_file("/etc/nginx/dhparam.pem") failed`. The review below comes back to it.
- The site goes into `conf.d/shop.example.test.conf`, since nothing here reads `sites-enabled`; the certificate comes from the lab CA, with the CA as the trusted chain; the document root is in `~/lab`; the `[::]` lines are dropped.

A certificate, two files to serve, and the snippets:

```console runnable
$ nlab cert shop.example.test; mkdir -p ~/lab/generated/public; printf 'shop home\n' > ~/lab/generated/public/index.html; printf '<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8"/>\n' > ~/lab/generated/public/logo.svg
/home/learner/lab/certs/shop.example.test.crt and shop.example.test.key for shop.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```
<!-- capture: nlab cert's line -->

```sh runnable
sudo mkdir -p /etc/nginx/nginxconfig.io
sudo tee /etc/nginx/nginxconfig.io/security.conf > /dev/null <<'EOF'
# security headers
add_header X-XSS-Protection "1; mode=block" always;
add_header X-Content-Type-Options "nosniff" always;
add_header Referrer-Policy "no-referrer-when-downgrade" always;
add_header Content-Security-Policy "default-src 'self' http: https: ws: wss: data: blob: 'unsafe-inline'; frame-ancestors 'self';" always;
add_header Permissions-Policy "interest-cohort=()" always;
add_header Strict-Transport-Security "max-age=31536000; includeSubDomains" always;

# . files
EOF
printf 'location ~ /\\.(?\041well-known) {\n    deny all;\n}\n' | sudo tee -a /etc/nginx/nginxconfig.io/security.conf > /dev/null
sudo tee /etc/nginx/nginxconfig.io/general.conf > /dev/null <<'EOF'
# favicon.ico
location = /favicon.ico {
    log_not_found off;
}

# robots.txt
location = /robots.txt {
    log_not_found off;
}

# assets, media
location ~* \.(?:css(\.map)?|js(\.map)?|jpe?g|png|gif|ico|cur|heic|webp|tiff?|mp3|m4a|aac|ogg|midi?|wav|mp4|mov|webm|mpe?g|avi|ogv|flv|wmv)$ {
    expires 7d;
}

# svg, fonts
location ~* \.(?:svgz?|ttf|ttc|otf|eot|woff2?)$ {
    add_header Access-Control-Allow-Origin "*";
    expires 7d;
}

# gzip
gzip on;
gzip_vary on;
gzip_proxied any;
gzip_comp_level 6;
gzip_types text/plain text/css text/xml application/json application/javascript application/rss+xml application/atom+xml image/svg+xml;
EOF
sudo tee /etc/nginx/nginxconfig.io/letsencrypt.conf > /dev/null <<'EOF'
# ACME-challenge
location ^~ /.well-known/acme-challenge/ {
    root /var/www/_letsencrypt;
}
EOF
```

The dot-file rule is written with `printf` because its `(?!` would trip the lab terminal's shell, which treats `!` in a typed line as history; `\041` is the octal code of `!`, and the file gets the generator's line exactly. Now the `http` settings and the site:

```sh runnable
sudo tee /etc/nginx/conf.d/00-generated-http.conf > /dev/null <<'EOF'
# From the generated nginx.conf's http block, minus what nginx.org's nginx.conf already sets
charset utf-8;
tcp_nopush on;
tcp_nodelay on;
server_tokens off;
log_not_found off;
types_hash_max_size 2048;
types_hash_bucket_size 64;
client_max_body_size 16M;

# SSL
ssl_session_timeout 1d;
ssl_session_cache shared:SSL:10m;
ssl_session_tickets off;

# Mozilla Intermediate configuration
ssl_protocols TLSv1.2 TLSv1.3;
ssl_ciphers ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-CHACHA20-POLY1305:DHE-RSA-AES128-GCM-SHA256:DHE-RSA-AES256-GCM-SHA384;

# OCSP Stapling
ssl_stapling on;
ssl_stapling_verify on;
resolver 1.1.1.1 1.0.0.1 8.8.8.8 8.8.4.4 208.67.222.222 208.67.220.220 valid=60s;
resolver_timeout 2s;
EOF
sudo tee /etc/nginx/conf.d/shop.example.test.conf > /dev/null <<'EOF'
server {
    listen 443 ssl http2;
    server_name shop.example.test;
    root /home/learner/lab/generated/public;

    # SSL
    ssl_certificate /home/learner/lab/certs/shop.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;
    ssl_trusted_certificate /etc/nlab/ca/ca.crt;

    # security
    include nginxconfig.io/security.conf;

    # logging
    access_log /var/log/nginx/access.log combined buffer=512k flush=1m;
    error_log /var/log/nginx/error.log warn;

    # additional config
    include nginxconfig.io/general.conf;
}

# subdomains redirect
server {
    listen 443 ssl http2;
    server_name *.shop.example.test;

    # SSL
    ssl_certificate /home/learner/lab/certs/shop.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;
    ssl_trusted_certificate /etc/nlab/ca/ca.crt;
    return 301 https://shop.example.test$request_uri;
}

# HTTP redirect
server {
    listen 80;
    server_name .shop.example.test;
    include nginxconfig.io/letsencrypt.conf;

    location / {
        return 301 https://shop.example.test$request_uri;
    }
}
EOF
```

## What nginx -t says

```console runnable
$ sudo nginx -t
nginx: [warn] the "listen ... http2" directive is deprecated, use the "http2" directive instead in /etc/nginx/conf.d/shop.example.test.conf:2
nginx: [warn] the "listen ... http2" directive is deprecated, use the "http2" directive instead in /etc/nginx/conf.d/shop.example.test.conf:24
nginx: [warn] "ssl_stapling" ignored, no OCSP responder URL in the certificate "/home/learner/lab/certs/shop.example.test.crt"
nginx: [warn] "ssl_stapling" ignored, no OCSP responder URL in the certificate "/home/learner/lab/certs/shop.example.test.crt"
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: two http2 warnings (lines 2 and 24), then two stapling warnings, one per TLS server -->

The test passes, with four warnings that a strict `nginx -t` from this module's fourth lesson would fail on:

- **`the "listen ... http2" directive is deprecated`**, once per `listen` line. Since 1.25.1 HTTP/2 is switched on per server with the `http2` directive, `http2 on | off;` (default `off`, in `http` and `server`), and the `listen` parameter only survives for old configurations. The fix is `listen 443 ssl;` plus `http2 on;`.
- **`"ssl_stapling" ignored, no OCSP responder URL in the certificate`**, once per TLS server: the certificate has no OCSP address, so there is nothing to staple. The lab CA's certificates have none, and neither has any Let's Encrypt certificate since 2025: Let's Encrypt ended its OCSP service and publishes revocations only in CRLs, as [[certificates-and-acme]] told. The generator's default certificate is a Let's Encrypt one, and it turns stapling on for every HTTPS site.

Apply it as it is, warnings and all, and look at what it serves:

```console runnable
$ sudo nginx -s reload; i=0; until curl -sS -m 2 -o /dev/null https://shop.example.test/ 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 5 -o /dev/null -D - https://shop.example.test/ | grep -iE '^(x-|referrer|content-security|permissions|strict)'
x-xss-protection: 1; mode=block
x-content-type-options: nosniff
referrer-policy: no-referrer-when-downgrade
content-security-policy: default-src 'self' http: https: ws: wss: data: blob: 'unsafe-inline'; frame-ancestors 'self';
permissions-policy: interest-cohort=()
strict-transport-security: max-age=31536000; includeSubDomains
```
<!-- capture: the six headers in config order, names in lower case over HTTP/2 -->

Nothing listened on 443 before, so the loop waits until the new workers answer. curl speaks HTTP/2 here, whose header names are lower case, so `grep -i` matches either case. All six headers arrive on `/`. Now the logo:

```console runnable
$ curl -sS -m 5 -o /dev/null -D - https://shop.example.test/logo.svg | grep -iE '^(x-|referrer|content-security|permissions|strict|access-control|expires|cache-control)'
expires: Tue, 24 Nov 2026 10:42:07 GMT
cache-control: max-age=604800
access-control-allow-origin: *
```
<!-- capture: Expires a week ahead, Cache-Control and ACAO, and none of the six security headers -->

The SVG location has one `add_header` of its own, so it inherits none of the server's: no HSTS, no `nosniff`, no CSP. `expires` is a separate directive, so `Expires` and `Cache-Control` still arrive. This is the trap from [[the-configuration-language]] and [[headers-and-cors]], shipped by the generator in its default output. Since 1.29.3 one line in the location fixes it, `add_header_inherit merge;`, which adds the server's list to the location's.

The subdomain redirect next. Over HTTP it works for any name under the domain:

```console runnable
$ curl -sS -m 5 -o /dev/null -w '%{http_code} %{redirect_url}\n' --resolve www.shop.example.test:80:127.0.0.1 http://www.shop.example.test/sale
301 https://shop.example.test/sale
```

Over HTTPS, the redirect never happens:

```console runnable
$ curl -sS -m 5 -o /dev/null --resolve www.shop.example.test:443:127.0.0.1 https://www.shop.example.test/sale 2> ~/lab/curl-err.txt; echo "exit $?"; head -n 1 ~/lab/curl-err.txt
exit 60
curl: (60) SSL: no alternative certificate subject name matches target hostname 'www.shop.example.test'
```
<!-- capture: exit 60 and curl's name-mismatch line; the wording of the line may differ slightly between curl versions -->

`--resolve NAME:PORT:ADDRESS` sends the name to 127.0.0.1 without touching `/etc/hosts`. The "subdomains redirect" server presents the certificate for `shop.example.test`, which does not cover `www.shop.example.test`, so a browser shows a certificate error before it ever sees the `301`. Serving HTTPS for `*.shop.example.test` needs a wildcard certificate, and Let's Encrypt issues those only through the DNS-01 challenge, which the generated webroot setup does not do. Without one, the server does more harm than good.

gixy, from [[hardening-nginx]], finds two of the problems on its own:

```console runnable
$ sudo nginx -T 2>/dev/null | gixy -f json - | jq -r '.[].plugin' | grep -E 'add_header_redefinition|resolver_external' | sort -u
add_header_redefinition
resolver_external
```
<!-- capture: both names; without the grep, gixy also reports checks that fire on the stock nginx.conf -->

`add_header_redefinition` is the lost headers. `resolver_external` is the public resolvers: nginx's DNS client sends plain UDP queries to them across networks you do not control, and here they serve a stapling that does nothing.

## The review

Every line of the output, sorted into three groups. First, what is out of date for 1.31:

| Generated | On 1.31.8 | Write instead |
| --- | --- | --- |
| `listen 443 ssl http2;` | deprecated since 1.25.1; warns on every `nginx -t` | `listen 443 ssl;` and `http2 on;` |
| `ssl_stapling on; ssl_stapling_verify on;` | Let's Encrypt has no OCSP; nginx warns and staples nothing | remove; keep stapling only for a CA that runs OCSP, as [[certificates-and-acme]] showed |
| `X-XSS-Protection "1; mode=block"` | deprecated; the filter it controlled could itself be abused | send nothing, and rely on a real CSP |
| `Permissions-Policy "interest-cohort=()"` | opts out of FLoC, a Chrome proposal that "has been replaced by the Topics API" | name the features you want off: `camera=(), microphone=(), geolocation=()` |
| `proxy_http_version 1.1;` (in `proxy.conf`, when a reverse proxy is chosen) | the default since 1.29.7 | nothing; harmless but noise |

Then what is risky whatever the version:

- **The SVG and font location drops every security header**, as curl just showed. Add `add_header_inherit merge;` to the location, or include the headers there too.
- **The HTTPS subdomain redirect** presents a certificate that does not cover the names it answers. Drop it, or get a wildcard certificate through DNS-01.
- **Public resolvers** in `resolver`. If nginx needs DNS at run time, point it at a resolver you run, as the course does with `resolver 127.0.0.1:8053;`.
- **`ssl_dhparam /etc/nginx/dhparam.pem`** names a file that someone must create with `openssl dhparam`, and nginx will not start without it. It only matters for the two `DHE-` suites, used by TLS 1.2 clients without ECDHE, which are rare now. Either create the file as part of the deployment, or drop the line and the two `DHE-` suites.
- **`error_log /dev/null;`** at the `http` level throws away errors for every server without its own `error_log`, the stock `default.conf` among them. Leave the main context's error log in charge.
- **`Referrer-Policy "no-referrer-when-downgrade"`** sends the full URL to every other HTTPS site, more than browsers send by default, `strict-origin-when-cross-origin`. Send that, or something stricter.
- **The CSP** allows any `http:` and `https:` source and `'unsafe-inline'`, so it stops almost no script injection; only `frame-ancestors 'self'` does work. A real policy needs the site's own list of sources, as [[headers-and-cors]] built.
- **`worker_connections 65535` with `worker_rlimit_nofile 65535`**: a proxied connection takes two descriptors, so the workers run out of files long before they reach the connection limit. gixy reports it as `worker_rlimit_nofile_vs_connections`; size both from measurements, as in [[performance-tuning]].
- **No `default_server`.** The first server on port 443 answers every unknown name with the shop's certificate and site. A default server with `ssl_reject_handshake on;`, from [[tls-in-nginx]], refuses them instead.

And what does not fit nginx.org's layout:

- **`user www-data;`** is Debian's web user; nginx.org's stock file says `user nginx;`, and permissions set up for one do not carry over to the other.
- **`modules-enabled` and `sites-enabled`.** A mask that matches nothing is not an error in nginx, so on nginx.org's layout both includes silently load nothing, and a site copied into `sites-available` is never read. Keep the generated `nginx.conf` and Debian's directories, or move the site into `conf.d` as the node copy did.

None of this makes the generator useless. It writes a consistent structure, sane TLS settings and useful caching, faster than anyone types. Treat its output like a pull request from a stranger: read every line, test it with `nginx -t` as a strict check, request every kind of location with curl, and run gixy before it goes anywhere.

### The two warnings, fixed

```console runnable
$ sudo sed -i 's/listen 443 ssl http2;/listen 443 ssl;\n    http2 on;/' /etc/nginx/conf.d/shop.example.test.conf; sudo sed -i -e '/^# OCSP Stapling/d' -e '/^ssl_stapling/d' -e '/^resolver/d' /etc/nginx/conf.d/00-generated-http.conf; sudo nginx -t -q; echo "exit $?"
exit 0
```
<!-- capture: only "exit 0": the strict test is silent -->

- **The first `sed`** replaces each `listen 443 ssl http2;` with `listen 443 ssl;` and a new line, `http2 on;`; `\n` in the replacement is a newline.
- **The second** deletes the stapling comment, `ssl_stapling` and `ssl_stapling_verify` (both start with `ssl_stapling`), and `resolver` and `resolver_timeout`.
- **`nginx -t -q`** prints only problems; nothing but `exit 0` means no warnings left.

```console runnable
$ sudo nginx -s reload; i=0; until [ "$(curl -sS -m 2 -o /dev/null -w '%{http_version}' https://shop.example.test/ 2>/dev/null)" = 2 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 5 -o /dev/null -w '%{http_version}\n' https://shop.example.test/
2
```
<!-- capture: 2 -->

`%{http_version}` is the protocol curl ended up with. Old and new workers both answer `2`, so this shows only that the change kept HTTP/2 on, now through `http2 on;`; the silent `nginx -t` is the proof that the warnings are gone. The headers are left for the task.

```mistakes
- **Pasting a generated configuration without reading it.** It was right for someone, at some point; check it against your version, your layout and your certificates.
- **Accepting `nginx -t` with warnings.** Deprecations and ignored directives are the generator telling you it is out of date.
- **Checking headers on `/` only.** Request one URL from every location; the generated SVG and font location drops all of them.
- **Keeping OCSP stapling with Let's Encrypt.** There is no responder; remove it with its resolver.
- **Serving HTTPS for `*.domain` with a certificate for `domain`.** Browsers stop at the certificate error.
- **Copying `sites-available` files onto nginx.org's layout.** Nothing reads that directory; the include of an empty mask fails silently.
- **Leaving `error_log /dev/null;` at the `http` level.** Errors for every server without its own log disappear.
```

## Practice

```quiz
id: gen-http2
question: "On nginx 1.31.8, what does `listen 443 ssl http2;` do?"
options:
  - text: "Turns HTTP/2 on, with a deprecation warning on every test and start"
    correct: true
  - text: "Fails `nginx -t` with an error"
    why: "It is still accepted, with a warning."
  - text: "Is ignored: HTTP/2 stays off"
  - text: "Turns on HTTP/3 as well"
explain: "Since 1.25.1 the `http2` directive does this per server: `listen 443 ssl;` and `http2 on;`."
```

```quiz
id: gen-stapling
question: "A generated configuration turns on `ssl_stapling` for a Let's Encrypt certificate issued this year. What happens?"
options:
  - text: "nginx warns that the certificate has no OCSP responder URL and staples nothing"
    correct: true
  - text: "nginx staples a response fetched through the configured resolvers"
  - text: "nginx refuses to start"
  - text: "Clients reject the certificate"
explain: "Let's Encrypt ended OCSP in 2025; the directive and its resolver can go."
```

```quiz
id: gen-svg
question: "Why does `/logo.svg` lose HSTS and `nosniff` in the generated site?"
options:
  - text: "Its location has its own `add_header`, so it inherits none of the server's"
    correct: true
  - text: "SVG responses never carry security headers"
  - text: "`expires` replaces the headers"
    why: "`expires` adds `Expires` and `Cache-Control`; it does not touch the `add_header` list."
  - text: "The headers lack `always`"
    why: "They have it; `always` is about status codes."
explain: "`add_header_inherit merge;` (since 1.29.3) in the location keeps both lists."
```

```quiz
id: gen-wildcard
question: "The generated \"subdomains redirect\" server answers `https://www.shop.example.test/` with a certificate for `shop.example.test`. What does a browser show?"
options:
  - text: "A certificate error, before any redirect"
    correct: true
  - text: "The 301 to `https://shop.example.test/`"
  - text: "The shop's home page"
  - text: "Nothing: the connection is refused"
explain: "TLS comes first; the redirect is inside a connection the browser will not trust. HTTPS for `*.domain` needs a wildcard certificate."
```

```quiz
id: gen-layout
question: "You keep nginx.org's `nginx.conf` and copy the generated `sites-available/shop.example.test.conf` into `/etc/nginx/sites-available/`. What does `nginx -t` say about the site?"
options:
  - text: "Nothing: nothing includes that directory, so the site is never read"
    correct: true
  - text: "An error: sites-available is not a valid directory"
  - text: "A warning about a missing symlink"
  - text: "It loads the site, because nginx scans every directory under /etc/nginx"
explain: "nginx.org's `nginx.conf` includes only `conf.d/*.conf`; put the site there, or include `sites-enabled` and link it."
```

```quiz
id: gen-which
question: "Which generated lines are safe to keep on 1.31.8 as they are? Choose all that apply."
options:
  - text: "`server_tokens off;`"
    correct: true
  - text: "`add_header X-Content-Type-Options \"nosniff\" always;`"
    correct: true
  - text: "`ssl_protocols TLSv1.2 TLSv1.3;`"
    correct: true
  - text: "`add_header X-XSS-Protection \"1; mode=block\" always;`"
    why: "Deprecated; send nothing."
  - text: "`resolver 1.1.1.1 8.8.8.8 ... valid=60s;`"
    why: "Public resolvers, for stapling that does nothing; gixy rates it HIGH."
explain: "Much of the output is sound; the work is finding the lines that are not."
```

```task
id: modernise-generated
title: Modernise the generated site
goal: |
  The setup installed the generated shop site as this lesson adapted it: `/etc/nginx/conf.d/00-generated-http.conf`, `/etc/nginx/conf.d/shop.example.test.conf`, and the snippets in `/etc/nginx/nginxconfig.io/`, serving `~/lab/generated/public` on `https://shop.example.test/`.

  Fix it so that:

  - `sudo nginx -t -q` prints nothing: no deprecated `listen ... http2`, no stapling that cannot work;
  - `https://shop.example.test/` still speaks HTTP/2;
  - no `resolver` line names a public DNS server;
  - `/` sends `Referrer-Policy: strict-origin-when-cross-origin` and `X-Content-Type-Options: nosniff`, and no `X-XSS-Protection`;
  - `/logo.svg` keeps `Access-Control-Allow-Origin: *` and also gets `nosniff` and HSTS, without `X-XSS-Protection`;
  - `http://shop.example.test/...` still redirects to HTTPS with `301`.

  Test and reload.
hints:
  - "HTTP/2 moves from the `listen` line to `http2 on;` in each TLS server."
  - "The stapling lines and the resolver lines are in `00-generated-http.conf`; with Let's Encrypt or the lab CA there is nothing to staple."
  - "The headers live in `/etc/nginx/nginxconfig.io/security.conf`. The SVG location in `general.conf` needs `add_header_inherit merge;` (since 1.29.3)."
setup: |
  nlab cert shop.example.test > /dev/null
  mkdir -p ~/lab/generated/public
  printf 'shop home\n' > ~/lab/generated/public/index.html
  printf '<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8"/>\n' > ~/lab/generated/public/logo.svg
  sudo mkdir -p /etc/nginx/nginxconfig.io
  sudo tee /etc/nginx/nginxconfig.io/security.conf > /dev/null <<'EOF'
  # security headers
  add_header X-XSS-Protection "1; mode=block" always;
  add_header X-Content-Type-Options "nosniff" always;
  add_header Referrer-Policy "no-referrer-when-downgrade" always;
  add_header Content-Security-Policy "default-src 'self' http: https: ws: wss: data: blob: 'unsafe-inline'; frame-ancestors 'self';" always;
  add_header Permissions-Policy "interest-cohort=()" always;
  add_header Strict-Transport-Security "max-age=31536000; includeSubDomains" always;

  # . files
  location ~ /\.(?!well-known) {
      deny all;
  }
  EOF
  sudo tee /etc/nginx/nginxconfig.io/general.conf > /dev/null <<'EOF'
  # favicon.ico
  location = /favicon.ico {
      log_not_found off;
  }

  # robots.txt
  location = /robots.txt {
      log_not_found off;
  }

  # assets, media
  location ~* \.(?:css(\.map)?|js(\.map)?|jpe?g|png|gif|ico|cur|heic|webp|tiff?|mp3|m4a|aac|ogg|midi?|wav|mp4|mov|webm|mpe?g|avi|ogv|flv|wmv)$ {
      expires 7d;
  }

  # svg, fonts
  location ~* \.(?:svgz?|ttf|ttc|otf|eot|woff2?)$ {
      add_header Access-Control-Allow-Origin "*";
      expires 7d;
  }

  # gzip
  gzip on;
  gzip_vary on;
  gzip_proxied any;
  gzip_comp_level 6;
  gzip_types text/plain text/css text/xml application/json application/javascript application/rss+xml application/atom+xml image/svg+xml;
  EOF
  sudo tee /etc/nginx/nginxconfig.io/letsencrypt.conf > /dev/null <<'EOF'
  # ACME-challenge
  location ^~ /.well-known/acme-challenge/ {
      root /var/www/_letsencrypt;
  }
  EOF
  sudo tee /etc/nginx/conf.d/00-generated-http.conf > /dev/null <<'EOF'
  # From the generated nginx.conf's http block, minus what nginx.org's nginx.conf already sets
  charset utf-8;
  tcp_nopush on;
  tcp_nodelay on;
  server_tokens off;
  log_not_found off;
  types_hash_max_size 2048;
  types_hash_bucket_size 64;
  client_max_body_size 16M;

  # SSL
  ssl_session_timeout 1d;
  ssl_session_cache shared:SSL:10m;
  ssl_session_tickets off;

  # Mozilla Intermediate configuration
  ssl_protocols TLSv1.2 TLSv1.3;
  ssl_ciphers ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-CHACHA20-POLY1305:DHE-RSA-AES128-GCM-SHA256:DHE-RSA-AES256-GCM-SHA384;

  # OCSP Stapling
  ssl_stapling on;
  ssl_stapling_verify on;
  resolver 1.1.1.1 1.0.0.1 8.8.8.8 8.8.4.4 208.67.222.222 208.67.220.220 valid=60s;
  resolver_timeout 2s;
  EOF
  sudo tee /etc/nginx/conf.d/shop.example.test.conf > /dev/null <<'EOF'
  server {
      listen 443 ssl http2;
      server_name shop.example.test;
      root /home/learner/lab/generated/public;

      # SSL
      ssl_certificate /home/learner/lab/certs/shop.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;
      ssl_trusted_certificate /etc/nlab/ca/ca.crt;

      # security
      include nginxconfig.io/security.conf;

      # logging
      access_log /var/log/nginx/access.log combined buffer=512k flush=1m;
      error_log /var/log/nginx/error.log warn;

      # additional config
      include nginxconfig.io/general.conf;
  }

  # subdomains redirect
  server {
      listen 443 ssl http2;
      server_name *.shop.example.test;

      # SSL
      ssl_certificate /home/learner/lab/certs/shop.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;
      ssl_trusted_certificate /etc/nlab/ca/ca.crt;
      return 301 https://shop.example.test$request_uri;
  }

  # HTTP redirect
  server {
      listen 80;
      server_name .shop.example.test;
      include nginxconfig.io/letsencrypt.conf;

      location / {
          return 301 https://shop.example.test$request_uri;
      }
  }
  EOF
  sudo nginx -t -q 2>/dev/null && sudo nginx -s reload
checks:
  - name: sudo nginx -t -q prints nothing and exits 0
    run: |
      out=$(sudo nginx -t -q 2>&1); code=$?
      echo "exit $code [$out]"
    expect: "exit 0 []"
  - name: https://shop.example.test/ speaks HTTP/2
    run: curl -sS -m 5 -o /dev/null -w '%{http_version}' https://shop.example.test/ 2>&1
    expect: "2"
    within: 30
  - name: no resolver line names a public DNS server
    run: |
      n=$(sudo nginx -T 2>/dev/null | grep -E '^[[:space:]]*resolver[[:space:]]' | grep -cE '1\.1\.1\.1|1\.0\.0\.1|8\.8\.8\.8|8\.8\.4\.4|208\.67\.22[02]\.22[02]')
      echo "$n public resolver lines"
    expect: "0 public resolver lines"
  - name: / sends strict-origin-when-cross-origin and nosniff, and no X-XSS-Protection
    run: curl -sS -m 5 -o /dev/null -w '%header{referrer-policy} %header{x-content-type-options} [%header{x-xss-protection}]' https://shop.example.test/ 2>&1
    expect: "strict-origin-when-cross-origin nosniff []"
    within: 30
  - name: /logo.svg keeps ACAO and gets nosniff and HSTS, without X-XSS-Protection
    run: curl -sS -m 5 -o /dev/null -w '%header{access-control-allow-origin} %header{x-content-type-options} [%header{x-xss-protection}] %header{strict-transport-security}' https://shop.example.test/logo.svg 2>&1
    match: '^\* nosniff \[\] max-age=[0-9]+'
    within: 30
  - name: plain HTTP still redirects to HTTPS with 301
    run: curl -sS -m 5 -o /dev/null -w '%{http_code} %{redirect_url}' 'http://shop.example.test/a?b=1' 2>&1
    expect: "301 https://shop.example.test/a?b=1"
solution: |
  sudo sed -i 's/listen 443 ssl http2;/listen 443 ssl;\n    http2 on;/' /etc/nginx/conf.d/shop.example.test.conf
  sudo sed -i -e '/^# OCSP Stapling/d' -e '/^ssl_stapling/d' -e '/^resolver/d' /etc/nginx/conf.d/00-generated-http.conf
  sudo sed -i -e '/X-XSS-Protection/d' -e '/interest-cohort/d' -e 's/no-referrer-when-downgrade/strict-origin-when-cross-origin/' /etc/nginx/nginxconfig.io/security.conf
  sudo sed -i '/svgz/a\    add_header_inherit merge;' /etc/nginx/nginxconfig.io/general.conf
  sudo nginx -t && sudo nginx -s reload
```

## How others do it

Every server in the comparison needs what this module built for nginx: a way to split and reuse configuration, a way to vary it per environment, a check before it goes live, and a safe way to apply it. They differ in how much of that comes in the box.

| | Split and reuse | Values per environment | Check before applying | Apply |
| --- | --- | --- | --- | --- |
| **nginx** | `include` with masks; `conf.d`, snippets | none in the language: templates outside, envsubst or Jinja2 | `nginx -t`, `nginx -T` to dump | `nginx -s reload`; a refused reload keeps the old configuration, silently to the caller |
| **Apache httpd** | `Include` (an unmatched mask is an error), `IncludeOptional`; Debian's `a2ensite` | `Define name value` and `${name}`; `<Macro>` and `Use` (mod_macro, 2.4.5) | `apachectl configtest`, the same as `httpd -t` | `apachectl graceful`, which runs the same test first |
| **HAProxy** | one file, or `-f DIR`: every `.cfg` file in lexical order | `"${VAR}"` from the environment, in double quotes only; `${VAR-default}` | `haproxy -c -f FILE`, which exits before binding | the master re-executes itself on `SIGUSR2` |
| **Caddy** | snippets `(name) { }` and `import`, also of files by glob | `{$VAR}` and `{$VAR:default}`, before parsing | `caddy validate`; `caddy adapt` to JSON; `caddy fmt` exits 1 on differences | `caddy reload` or `POST /load`; a failed config is rolled back |
| **Traefik** | providers: Docker labels, Kubernetes objects, Consul, files | per provider | before the provider sees it | automatic: changes from a provider update the routes |
| **Envoy** | a static bootstrap, or listeners, clusters, routes and endpoints over xDS | whatever generates it, usually a control plane | `envoy --mode validate -c FILE`: exit 0 or 1, no network traffic | hot restart for static files; xDS updates at run time |
| **CDNs** | the provider's API | Terraform or CloudFormation variables | in the infrastructure-as-code tool, before it calls the API | the API call |

What the rows mean in practice:

**Apache httpd** ([core](https://httpd.apache.org/docs/2.4/mod/core.html), [mod_macro](https://httpd.apache.org/docs/2.4/mod/mod_macro.html), [apachectl](https://httpd.apache.org/docs/2.4/programs/apachectl.html)) is stricter than nginx about masks: `Include` "will fail with an error if a wildcard expression does not match any file", and `IncludeOptional` is the forgiving form, which also skips missing files since 2.4.30. It has the configuration-time variables nginx lacks: `Define servername www.example.com` and later `${servername}`, globally, whatever section the `Define` sits in. mod_macro, since 2.4.5, expands `<Macro name $param>` blocks with `Use name value`, so ten similar virtual hosts are ten `Use` lines. `apachectl configtest` "is equivalent to `apachectl -t`", and `apachectl graceful` "automatically checks the configuration files as in `configtest` before initiating the restart", which nginx's reload leaves to you. On Debian, `a2ensite` and `a2dissite` manage the `sites-enabled` links ([a2ensite(8)](https://manpages.debian.org/trixie/apache2/a2ensite.8.en.html)). [[apache-httpd-compared]] runs it.

**HAProxy** ([configuration](https://docs.haproxy.org/3.2/configuration.html), [management](https://docs.haproxy.org/3.2/management.html)) is usually one file, but `-f` takes a directory too: "all the files (and only files) it contains are added in lexical order", only those ending in `.cfg` and not hidden, which is `conf.d/*.conf` by another name. Environment variables replace templates: `bind "fd@${FD_APP1}"` or `log "${LOCAL_SYSLOG-127.0.0.1}:514" local0`, but "Those variables are interpreted only within double quotes", and the default "only replaces non existing variables, not empty ones". `haproxy -c` "only performs a check of the configuration files and exits before trying to bind", the same blind spot as `nginx -t`. [[haproxy-compared]] runs it.

**Caddy** ([command line](https://caddyserver.com/docs/command-line), [Caddyfile concepts](https://caddyserver.com/docs/caddyfile/concepts), [API](https://caddyserver.com/docs/api)) has the most built in. Snippets are `(name) { ... }` blocks used with `import name`, and `import` also reads files and "supports globs". `{$SITE}` is replaced from the environment "before Caddyfile parsing begins", with `{$SITE:localhost}` for a default. Three commands cover this module's lint step: `caddy adapt` turns a Caddyfile into the JSON Caddy really runs, which plays crossplane's part; `caddy validate` "loads and provisions all of its modules as if to start the config", so a missing certificate file fails it, which `nginx -t` would also catch; and `caddy fmt` formats a Caddyfile and "will exit with code 1 if there are any differences", a CI format check with no extra tool. Applying is the admin API's `POST /load`, which "blocks until the reload completes or fails", and "If the new config fails for any reason, the old config is rolled back into place without downtime": the rollback this module's deploy script did by hand. [[caddy-compared]] runs it.

**Traefik** ([providers](https://doc.traefik.io/traefik/reference/install-configuration/providers/overview/), [File provider](https://doc.traefik.io/traefik/reference/install-configuration/providers/others/file/)) turns the question around. Its routing configuration comes from **providers**: Docker and Kubernetes labels and objects, Consul, etcd, Redis, or YAML and TOML files, and when a provider changes, Traefik updates its routes. The File provider "listens for file system notifications", with `watch` true by default and `directory` recommended over a single `filename`. There is no reload to make safe; a change is live when it reaches the provider, so review and tests belong in front of it: in the pull request that changes the labels, manifests or files. [[traefik-compared]] runs it.

**Envoy** ([command line](https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/operations/cli.rst), [dynamic configuration](https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/intro/arch_overview/operations/dynamic_configuration.rst)) is rarely configured by hand at scale. "Simple deployments are possible with a fully static configuration", applied by a hot restart; beyond that, the discovery services deliver listeners (LDS), clusters (CDS), routes (RDS) and endpoints (EDS) at run time from a control plane, which is where templating, review and testing happen. For files, `--mode validate` will "Validate the JSON configuration and then exit, printing either an "OK" message (in which case the exit code is 0)" "or any errors generated by the configuration file (exit code 1)", and "No network traffic is generated". [[envoy-compared]] runs it.

**CDNs** keep their configuration behind an API, and the usual way to manage it as code is an infrastructure-as-code tool. Cloudflare documents a Terraform provider to "Manage your Cloudflare configuration as infrastructure as code", with configuration stored "in source code repositories like GitHub" so you can "track and version changes over time, and roll back when needed" ([Cloudflare Terraform](https://developers.cloudflare.com/terraform/)). CloudFront distributions are a CloudFormation resource, `AWS::CloudFront::Distribution`, whose `DistributionConfig` holds the origins and cache behaviours ([CloudFormation](https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-resource-cloudfront-distribution.html)). There is no `-t` and no private instance to test against: what gets reviewed is the change the tool proposes before it applies it. [[cdns-and-cloud-load-balancers]] compares them.

When you would pick it, for managing and testing configuration:

- **nginx** when you want plain files, includes and your own choice of templating, and are willing to build the checks: a strict `-t`, gixy, crossplane audits and HTTP tests on a private instance, as this module did.
- **Apache httpd** when variables and macros inside the server's own language, and a restart that tests first, matter more than an external template step.
- **HAProxy** when one file with environment variables is the whole proxy, and `haproxy -c` in CI is enough.
- **Caddy** when validation, formatting and a reload that rolls itself back should come in the box.
- **Traefik** when routes should follow containers: configuration comes from labels and watched files, and review happens before they change.
- **Envoy** when a control plane generates configuration for many proxies and pushes it at run time.
- **A CDN** when the edge is theirs: its configuration is API state, kept in Terraform or CloudFormation in git.

```quiz
id: to-caddy
question: "Caddy's admin API receives a new configuration that fails to load. What runs afterwards?"
options:
  - text: "The previous configuration: Caddy rolls it back without downtime"
    correct: true
  - text: "Nothing: Caddy stops"
  - text: "The new configuration, minus the failing parts"
  - text: "The configuration saved on disk at start-up"
explain: "nginx also keeps the old configuration after a refused reload, but tells only its error log; Caddy's `POST /load` blocks and reports the failure to the caller."
```

```quiz
id: to-apache
question: "An Apache httpd configuration has `Include conf/vhosts/*/*.conf` and no file matches. nginx's `include conf.d/*.conf;` with no match loads nothing silently. What does Apache do?"
options:
  - text: "Fails with an error; `IncludeOptional` is the form that ignores it"
    correct: true
  - text: "Loads nothing silently, like nginx"
  - text: "Logs a warning and continues"
  - text: "Creates the directory"
explain: "The core documentation says `Include` \"will fail with an error if a wildcard expression does not match any file\"."
```

```quiz
id: to-haproxy
question: "Which HAProxy line uses the environment variable `BACKEND`?"
options:
  - text: "`server app1 \"${BACKEND}\"`"
    correct: true
  - text: "`server app1 ${BACKEND}`"
    why: "Variables are interpreted only within double quotes."
  - text: "`server app1 '${BACKEND}'`"
  - text: "`server app1 {$BACKEND}`"
    why: "That is Caddy's syntax."
explain: "HAProxy expands `$VAR` or `${VAR}` inside double quotes while parsing, with `${VAR-default}` for unset variables."
```

```quiz
id: to-envoy
question: "What is Envoy's equivalent of `nginx -t` for a static configuration file?"
options:
  - text: "`envoy --mode validate -c FILE`: OK and exit 0, or the errors and exit 1, with no network traffic"
    correct: true
  - text: "`envoy -t FILE`"
  - text: "There is none; Envoy only takes configuration over xDS"
    why: "Static configuration is supported; xDS is the dynamic option."
  - text: "`envoy --hot-restart`"
explain: "In larger setups the control plane is where configuration is generated and checked."
```
