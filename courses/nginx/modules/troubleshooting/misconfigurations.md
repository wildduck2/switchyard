---
id: misconfigurations
title: "A catalogue of misconfigurations"
summary: "Eleven mistakes that pass `nginx -t` and still break a site: a proxy_pass with half a slash, a root that doubles the path, a try_files that loops, a regex location that takes a prefix's requests, an if that drops try_files, a back end told the wrong Host, a server_name typo that hands the site to the welcome page, an add_header that loses the server's headers, a variable with no resolver, a return that skips allow and deny, and TLS or HTTP/2 on the wrong listen. Reproduce each with one command, read the evidence it leaves, fix all of them, then see how Apache httpd, HAProxy, Caddy, Traefik, Envoy and the CDNs help you find the same faults."
minutes: 45
objectives:
  - "Reproduce eleven common misconfigurations, each with one command, and say what evidence each leaves: a path in an `open()` line, an error log message, a status, a header that is missing, or nothing at all"
  - "Fix each one, and name the module that explains it"
  - "Find the faults that leave no error log line with `curl -D -`, `jq` and `nginx -T`"
  - "Tell TLS on a plain listen from plain HTTP on a TLS listen by the client's error and the server's log"
  - "Compare how Apache httpd, HAProxy, Caddy, Traefik, Envoy and the CDNs report the same failures"
sources:
  - title: "nginx: FAQ"
    url: https://nginx.org/en/docs/faq.html
  - title: "nginx FAQ: the Welcome to nginx! page"
    url: https://nginx.org/en/docs/welcome_nginx_facebook.html
  - title: "nginx: proxy_pass"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass
  - title: "nginx: alias"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#alias
  - title: "nginx: location"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#location
  - title: "nginx: add_header_inherit"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_header_inherit
  - title: "nginx: http2"
    url: https://nginx.org/en/docs/http/ngx_http_v2_module.html#http2
  - title: "Apache httpd: LogLevel"
    url: https://httpd.apache.org/docs/2.4/mod/core.html#loglevel
  - title: "Apache httpd: httpd"
    url: https://httpd.apache.org/docs/2.4/programs/httpd.html
  - title: "Apache httpd: mod_info"
    url: https://httpd.apache.org/docs/2.4/mod/mod_info.html
  - title: "HAProxy 3.2 management guide"
    url: https://docs.haproxy.org/3.2/management.html
  - title: "HAProxy 3.2 configuration manual, 8.5 Stream state at disconnection"
    url: https://docs.haproxy.org/3.2/configuration.html#8.5
  - title: "Caddy: API"
    url: https://caddyserver.com/docs/api
  - title: "Caddy: logging"
    url: https://caddyserver.com/docs/logging
  - title: "Caddy: global options"
    url: https://caddyserver.com/docs/caddyfile/options
  - title: "Traefik: API and dashboard"
    url: https://doc.traefik.io/traefik/reference/install-configuration/api-dashboard/
  - title: "Traefik: logs and access logs"
    url: https://doc.traefik.io/traefik/reference/install-configuration/observability/logs-and-accesslogs/
  - title: "Envoy: administration interface"
    url: https://www.envoyproxy.io/docs/envoy/latest/operations/admin
  - title: "Envoy: substitution formatter, response flags"
    url: https://github.com/envoyproxy/envoy/blob/main/docs/root/configuration/advanced/substitution_formatter.rst
  - title: "Cloudflare: Ray ID"
    url: https://developers.cloudflare.com/fundamentals/reference/cloudflare-ray-id/
  - title: "Cloudflare: 5xx errors"
    url: https://developers.cloudflare.com/support/troubleshooting/http-status-codes/cloudflare-5xx-errors/
  - title: "AWS: request tracing for your Application Load Balancer"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-request-tracing.html
resources:
  - title: "nginx source: src/http/ngx_http.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http.c
    kind: reference
    note: "Where listen options for one address and port are merged, and where `protocol options redefined` is warned."
  - title: "HAProxy: introduction to HAProxy logging"
    url: https://www.haproxy.com/blog/introduction-to-haproxy-logging
    kind: article
    note: "The vendor's walk through the log line, the termination state and halog."
---

## Eleven faults that pass the test

Everything so far in this module started from a status or an error log line. The mistakes here are worse: `nginx -t` accepts them, the reload succeeds, and most of them write nothing to the error log at any level. They are the ones that reach production, each a small thing taught somewhere in the course and forgotten once. This lesson keeps them as a catalogue: for each, the **symptom** you would be told about, the **evidence** to look for, the **cause**, and the **fix**, with a one-line reproduction.

One back end, a small site, and one configuration with ten of the faults in it:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
mkdir -p ~/lab/site/static ~/lab/site/images ~/lab/site/nocache
printf '<h1>home</h1>\n' > ~/lab/site/index.html
printf 'body{}\n' > ~/lab/site/static/app.css
printf 'not really a png\n' > ~/lab/site/images/logo.png
printf 'read me\n' > ~/lab/site/images/readme.txt
printf 'fresh\n' > ~/lab/site/nocache/index.html
sudo tee /etc/nginx/conf.d/trouble.conf > /dev/null <<'EOF'
server {
    listen       80;
    server_name  example.test;
    root         /home/learner/lab/site;
    error_log    /var/log/nginx/trouble.error.log  info;
    add_header   X-Frame-Options  DENY;

    location /api/ {
        proxy_pass  http://127.0.0.1:8081/v1;
    }
    location /static/ {
        root  /home/learner/lab/site/static/;
    }
    location /help/ {
        try_files  $uri  $uri/  /help/index.html;
    }
    location /images/ {
        expires  7d;
    }
    location ~* \.(png|jpg)$ {
        expires  1h;
    }
    location /docs/ {
        try_files  $uri  @docs;
        if ($arg_debug) {
        }
    }
    location @docs {
        return  200 "docs: fallback\n";
    }
    location /app/ {
        proxy_pass  http://127.0.0.1:8081;
    }
    location /nocache/ {
        add_header  Cache-Control  no-store;
    }
    location /dyn/ {
        set         $backend  api.example.test;
        proxy_pass  http://$backend:8081;
    }
    location /admin/ {
        allow   127.0.0.2;
        deny    all;
        return  200 "admin: welcome\n";
    }
}

server {
    listen       80;
    server_name  shop.example.tst;
    return       200 "shop: open\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload; i=0; until curl -sS -m 10 -D - -o /dev/null http://example.test/ 2>/dev/null | grep -q '^X-Frame-Options' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://example.test/
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
<h1>home</h1>
```

No warning. `nginx -t` checks that the file parses, that every directive is allowed where it stands, and that files and addresses it must open at start exist; it cannot know what you meant. [[hardening-nginx]] runs gixy, which reads a configuration for some known patterns; the rest need a request. The server logs at `info` to `/var/log/nginx/trouble.error.log`, so whatever these faults do write, it lands there.

## Paths: asking for the wrong thing

### 1. The proxy_pass slash

```console runnable
$ curl -sS -m 10 http://example.test/api/users | jq -r .path
/v1users
```
<!-- capture: labapp reports the path /v1users -->

- **Symptom:** every API call fails, usually with the application's 404, which nginx passes on as it is.
- **Evidence:** none in nginx's error log, since nginx did what it was told. The back end's log, or labapp's echo of `path` here, shows `/v1users`.
- **Cause:** a [`proxy_pass`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass) with a URI part replaces "the part of a normalized request URI matching the location" with that URI, as a plain string. `/api/` was swapped for `/v1`, so `/api/users` became `/v1` + `users`.
- **Fix:** make both end alike: `location /api/` with `proxy_pass http://127.0.0.1:8081/v1/;`. The URI rule, and the cases where nginx cannot replace a prefix, are in [[reverse-proxy-basics]].

### 2. root where alias was meant

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/static/app.css; tail -n 1 /var/log/nginx/trouble.error.log
404
2026/11/17 11:00:05 [error] 1502#1502: *3 open() "/home/learner/lab/site/static/static/app.css" failed (2: No such file or directory), client: 127.0.0.1, server: example.test, request: "GET /static/app.css HTTP/1.1", host: "example.test"
```
<!-- capture: 404 and the open() line with static twice in the path -->

- **Symptom:** 404 for files that are plainly on disk.
- **Evidence:** the `open()` line prints the path nginx built: `static/static/`.
- **Cause:** `root` appends the whole URI, location prefix included, to the path. nginx also drops a trailing slash from a `root` value when it reads the configuration, so the slash at the end of `.../static/` changes nothing.
- **Fix:** `root /home/learner/lab/site;` (the server's root already does it), or [`alias`](https://nginx.org/en/docs/http/ngx_http_core_module.html#alias) `/home/learner/lab/site/static/;`, which replaces the location's prefix instead. The docs prefer `root` when the location matches the end of the alias path. `alias` in a location without a trailing slash is a security hole, the traversal in [[hardening-nginx]]; `root` and `alias` themselves are [[serving-static-content]].

### 3. A try_files that loops

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/help/intro; tail -n 1 /var/log/nginx/trouble.error.log | grep -o 'rewrite or internal redirection cycle[^,]*'
500
rewrite or internal redirection cycle while internally redirecting to "/help/index.html"
```
<!-- capture: 500 and the cycle message naming /help/index.html -->

- **Symptom:** 500 for every page that is not a file.
- **Evidence:** the cycle line, at `error`.
- **Cause:** the last argument of `try_files` is a URI, and the internal redirect to it lands in the same location; `/help/index.html` does not exist either, so the location sends the request to itself again, until nginx stops it after ten changes of URI. The fourth lesson of this module met the same line from a single-page application's fallback.
- **Fix:** a fallback that exists, `=404` as the last argument, or a named location. Internal redirects and their limit are in [[rewrites-and-redirects]].

### 4. A regex location that takes a prefix's requests

```console runnable
$ for p in /images/readme.txt /images/logo.png; do printf '%-20s %s\n' $p "$(curl -sS -m 10 -D - -o /dev/null http://example.test$p | tr -d '\r' | grep -i '^cache-control')"; done
/images/readme.txt   Cache-Control: max-age=604800
/images/logo.png     Cache-Control: max-age=3600
```
<!-- capture: 604800 for the text file, 3600 for the png -->

**`expires 7d`** sends `Cache-Control: max-age=604800`, seven days in seconds; **`expires 1h`** sends 3600.

- **Symptom:** settings in `location /images/` work for some files and not others: here a cache lifetime, often a `root`, a `limit_req` or an `auth_basic`.
- **Evidence:** a response header, or the debug log's `test location` lines, as in the second lesson of this module; nothing in the error log.
- **Cause:** "nginx first checks locations defined using the prefix strings ... the location with the longest matching prefix is selected and remembered. Then regular expressions are checked, in the order of their appearance in the configuration file. The search of regular expressions terminates on the first match" ([location](https://nginx.org/en/docs/http/ngx_http_core_module.html#location)). `/images/` matched and was remembered; `\.(png|jpg)$` matched too and won.
- **Fix:** `location ^~ /images/`: "If the longest matching prefix location has the `^~` modifier, then regular expressions ... are not checked". Or nest the regex inside the prefix location. The search order is [[servers-and-locations]].

## Configuration that does less than it says

### 5. An if that drops try_files

```console runnable
$ curl -sS -m 10 http://example.test/docs/missing; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' 'http://example.test/docs/missing?debug=1'; tail -n 1 /var/log/nginx/trouble.error.log | grep -o 'open() "[^"]*" failed'
docs: fallback
404
open() "/home/learner/lab/site/docs/missing" failed
```
<!-- capture: the fallback without the argument; 404 and an open() line with debug=1 -->

- **Symptom:** a fallback works, except for some requests, here those with `?debug=1`.
- **Evidence:** an `open()` line for a path `try_files` should have caught.
- **Cause:** a true `if` in a location switches the request to the `if` block's own configuration. It inherits most settings from the location, but `try_files` is kept per location and is never inherited, so the request went straight to the static module. The block is empty, and it still broke the location.
- **Fix:** keep `if` out of locations that use `try_files` or `proxy_pass`; compute the condition with `map` and act on it with `return` or a named location. [[rewrites-and-redirects]] runs the wiki's "if is evil" cases on 1.31.8.

### 6. An add_header that hides the server's

```console runnable
$ for p in / /nocache/; do printf '%-10s %s\n' $p "$(curl -sS -m 10 -D - -o /dev/null http://example.test$p | tr -d '\r' | grep -i -e '^x-frame-options' -e '^cache-control' | paste -sd ' ' -)"; done
/          X-Frame-Options: DENY
/nocache/  Cache-Control: no-store
```
<!-- capture: X-Frame-Options on /, only Cache-Control on /nocache/ -->

**`paste -sd ' ' -`** joins its input lines with spaces, so each URL's headers fit on one line.

- **Symptom:** a security scanner reports a missing header on some pages only.
- **Evidence:** the response headers. nginx logs nothing; nothing failed.
- **Cause:** `add_header` lines "are inherited from the previous configuration level if and only if there are no `add_header` directives defined on the current level" ([add_header](https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_header)). One `add_header` in a location drops all of the server's.
- **Fix:** repeat the server's headers in that location, or, since 1.29.3, `add_header_inherit merge;`, which "enables appending values from the previous level to the values defined at the current level". Set at the `http` level, it is inherited by every level below. [[headers-and-cors]] has the whole model.

### 7. A return that answers before allow and deny

```console runnable
$ curl -sS -m 10 http://example.test/admin/; curl -sS -m 10 --interface 127.0.0.2 http://example.test/admin/
admin: welcome
admin: welcome
```
<!-- capture: both clients get the answer -->

- **Symptom:** a page meant for one address answers everybody.
- **Evidence:** a 200 in the access log for an address `deny all` should have refused; nothing else.
- **Cause:** `return` runs in the rewrite phase, `allow` and `deny` in the access phase, which comes later: the phase table in the second lesson. The request was answered before the access phase ever ran. `auth_basic`, `auth_request` and `limit_req` are skipped the same way.
- **Fix:** answer from a named location that `try_files` passes the request to, since `try_files` runs after the access phase:

```text
location /admin/ {
    allow      127.0.0.2;
    deny       all;
    try_files  /nothing-here  @admin;
}
location @admin {
    return  200 "admin: welcome\n";
}
```

`/nothing-here` is a file that does not exist, so `try_files` always moves on to `@admin`. [[access-control-and-auth]] taught the phases behind it.

## Proxies: what the back end is told

### 8. The Host the back end gets

```console runnable
$ curl -sS -m 10 http://example.test/app/ | jq -r .headers.Host
127.0.0.1:8081
```
<!-- capture: the back end saw Host 127.0.0.1:8081 -->

- **Symptom:** the application builds links and redirects to `http://127.0.0.1:8081/...`, sets cookies for the wrong domain, or, when it hosts several sites, answers with its default one.
- **Evidence:** the back end's view of the request: labapp echoes its headers; a real application logs them, or the proxy header dump of the debug log shows them.
- **Cause:** nginx sends `Host: $proxy_host` by default, the host and port written in `proxy_pass`, not the name the client asked for.
- **Fix:** `proxy_set_header Host $host;` in the location. [[reverse-proxy-basics]] covers `$host` against `$http_host`, and the `X-Forwarded-*` headers that usually go with it.

### 9. A name in a variable, and no resolver

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/dyn/; tail -n 1 /var/log/nginx/trouble.error.log | grep -o 'no resolver defined to resolve [^,]*'
502
no resolver defined to resolve api.example.test
```
<!-- capture: 502 and the no-resolver line -->

- **Symptom:** a 502 from a location whose back end is up, often after someone moved its address into a variable or a `map`.
- **Evidence:** `no resolver defined to resolve api.example.test`, at `error`.
- **Cause:** a name in a plain `proxy_pass` is resolved once at start-up, through `/etc/hosts` like any program. A name in a variable is resolved per request, by nginx's own DNS client, which asks the servers `resolver` names and never reads `/etc/hosts`. There is none here.
- **Fix:** `resolver 127.0.0.1:8053;` in the server or `http`, with a DNS server there: the lab's `nlab dns`. [[reverse-proxy-basics]] and [[upstreams-and-load-balancing]] cover the resolver and its `valid=` time.

## Servers and listeners: who answers

### 10. A server_name typo

```console runnable
$ curl -sS -m 10 http://shop.example.test/ | grep -o '<title>.*</title>'; sudo nginx -T 2>/dev/null | grep -E '^\s*server_name\s'
<title>Welcome to nginx!</title>
    server_name  localhost;
    server_name  example.test;
    server_name  shop.example.tst;
```
<!-- capture: the welcome page's title, then the three server_name lines in include order -->

- **Symptom:** the shop shows "Welcome to nginx!", or another site's pages.
- **Evidence:** the page itself, and `$server_name` in an access log format that has it, like the `trouble` format of the first lesson: it reads `localhost`, the name of `default.conf`'s server.
- **Cause:** no `server_name` matched `shop.example.test`, so the default server for port 80 took the request: the first one nginx read, since none says `default_server`. `conf.d/*.conf` is read in alphabetical order, so that is `default.conf`.
- **Fix:** correct the name. Then give every port a default server of your own that answers something unmistakable, such as `return 444;` or a page that names itself, so the next typo shows as an error instead of someone else's site.

nginx's [FAQ](https://nginx.org/en/docs/faq.html) has an entry for people who meet that page on a site they did not expect: "the 'Welcome to nginx!' page you see is NOT our website ... [it] is just a diagnostics response that can be produced by any of the websites out there, running nginx web server". For whoever runs the server, it is a diagnosis too: the request reached nginx, and no server of yours claimed it. [[servers-and-locations]] explains the choice of server, and [[hardening-nginx]] the server that answers every name.

### 11. TLS and HTTP/2 on the wrong listen

A certificate, and a server that has every TLS line except one:

```console runnable
$ nlab cert www.example.test
/home/learner/lab/certs/www.example.test.crt and www.example.test.key for www.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```

```sh runnable
sudo tee /etc/nginx/conf.d/tls.conf > /dev/null <<'EOF'
server {
    listen               443;
    server_name          www.example.test;
    error_log            /var/log/nginx/trouble.error.log  info;
    ssl_certificate      /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key  /home/learner/lab/certs/www.example.test.key;
    return               200 "www: secure\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload; i=0; until ss -Hltn '( sport = :443 )' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://www.example.test/; i=0; until tail -n 1 /var/log/nginx/access.log | grep -q '"\\x16' || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; tail -n 1 /var/log/nginx/access.log | cut -c 1-56; tail -n 1 /var/log/nginx/access.log | sed 's/.*" \([0-9]\{3\}\) .*/status \1/'; grep -c 'client sent invalid method' /var/log/nginx/trouble.error.log
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
curl: (35) TLS connect error: error:0A00010B:SSL routines::wrong version number
127.0.0.1 - - [17/Nov/2026:11:01:10 +0000] "\x16\x03\x01
status 400
1
```
<!-- capture: nginx -t is silent about the certificate lines; curl's (35) wording varies by version but ends in "wrong version number"; the access log line starts with \x16\x03; status 400; one "client sent invalid method" line -->

- **`ss -Hltn '( sport = :443 )'`** waits until a socket listens on port 443, which the reload adds.
- **`curl: (35) ... wrong version number`**: curl sent a TLS ClientHello. nginx, listening for plain HTTP, read it as a request line, met byte `0x16` (a TLS handshake record) where a method's first letter should be, logged **`client sent invalid method`** at `info`, and answered with a plain-text 400. curl read `HTTP/1.1 400` as a TLS record header and found no TLS version in it.
- **The access log line**: `$request` holds what nginx read up to the first line break, the ClientHello's bytes, escaped as `\xHH`. `\x16\x03\x01` at the start of a request is always TLS sent to a plain port. A `sed` picks out the status, 400, since the escaped bytes have no fixed length.
- **`nginx -t` said nothing** about `ssl_certificate` in a server with no TLS listener: the lines are valid and unused. The deprecated `ssl on;`, which some old guides still show, does fail: it has not existed since 1.25.1, so `nginx -t` reports `unknown directive "ssl"`.

The fix is the `ssl` parameter. Then the opposite mistake, plain HTTP to the TLS port, and the HTTP version:

```console runnable
$ sudo sed -i 's|^    listen               443;|    listen               443 ssl;|' /etc/nginx/conf.d/tls.conf; sudo nginx -t && sudo nginx -s reload; i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -q secure || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://www.example.test/
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
www: secure

$ curl -sS -m 10 http://www.example.test:443/ | grep -o '<title>.*</title>'; tail -n 1 /var/log/nginx/trouble.error.log | grep -o 'client sent plain HTTP request to HTTPS port'
<title>400 The plain HTTP request was sent to HTTPS port</title>
client sent plain HTTP request to HTTPS port

$ curl -sS -m 10 -o /dev/null -w '%{http_version}\n' https://www.example.test/
1.1
```
<!-- capture: www: secure; the plain-HTTP page title and its info line; HTTP version 1.1 -->

- **`400 The plain HTTP request was sent to HTTPS port`**: nginx's own page for the reverse mistake, internally status 497, which `error_page 497` can turn into a redirect to `https://`; the reason is logged at `info`.
- **`%{http_version}`** prints the HTTP version curl used: **1.1**, although curl offers HTTP/2 to every HTTPS server. Over TLS the version is agreed in the handshake (ALPN), and nginx offers `h2` only in a server with [`http2`](https://nginx.org/en/docs/http/ngx_http_v2_module.html#http2) `on`, whose default is `off`.

```console runnable
$ sudo sed -i 's|^    listen               443 ssl;|&\n    http2                on;|' /etc/nginx/conf.d/tls.conf; sudo nginx -t && sudo nginx -s reload; i=0; until curl -sS -m 10 -o /dev/null -w '%{http_version}' https://www.example.test/ 2>/dev/null | grep -qx 2 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%{http_version}\n' https://www.example.test/
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
2
```
<!-- capture: HTTP version 2 after http2 on -->

Two more listen mistakes, which `nginx -t` does warn about, and which are easy to read past:

```text
listen 443 ssl http2;
nginx: [warn] the "listen ... http2" directive is deprecated, use the "http2" directive instead in /etc/nginx/conf.d/tls.conf:2

listen 443 ssl;   in one server, and   listen 443;   in another
nginx: [warn] protocol options redefined for 0.0.0.0:443 in /etc/nginx/conf.d/other.conf:2
```

- **`listen ... http2`** still works, and has been deprecated since 1.25.1, when the `http2` directive arrived to set it per server.
- **`protocol options redefined`**: `ssl` belongs to the socket, not the server, and one address and port has one socket. nginx merges the servers' options into it, so the second server's plain `listen 443;` gets TLS too; a configuration that meant plain HTTP there has a TLS port instead. The warning names the address, and says the options of a socket were set two different ways.

TLS is [[tls-in-nginx]]; ALPN and `http2 on` are [[http2-and-http3]].

## Fix them all

The fixed `trouble.conf`, each change on the line that had the fault. `/dyn/` needs a DNS server for its resolver:

```console runnable
$ nlab dns
challtestsrv: DNS on 127.0.0.1:8053 answers 127.0.0.1 for every name, its API on http://127.0.0.1:8055
```

```sh runnable
sudo tee /etc/nginx/conf.d/trouble.conf > /dev/null <<'EOF'
server {
    listen       80;
    server_name  example.test;
    root         /home/learner/lab/site;
    error_log    /var/log/nginx/trouble.error.log  info;
    add_header   X-Frame-Options  DENY;
    resolver     127.0.0.1:8053;

    location /api/ {
        proxy_pass  http://127.0.0.1:8081/v1/;
    }
    location /static/ {
        root  /home/learner/lab/site;
    }
    location /help/ {
        try_files  $uri  $uri/  =404;
    }
    location ^~ /images/ {
        expires  7d;
    }
    location ~* \.(png|jpg)$ {
        expires  1h;
    }
    location /docs/ {
        try_files  $uri  @docs;
    }
    location @docs {
        return  200 "docs: fallback\n";
    }
    location /app/ {
        proxy_pass        http://127.0.0.1:8081;
        proxy_set_header  Host  $host;
    }
    location /nocache/ {
        add_header_inherit  merge;
        add_header          Cache-Control  no-store;
    }
    location /dyn/ {
        set         $backend  api.example.test;
        proxy_pass  http://$backend:8081;
    }
    location /admin/ {
        allow      127.0.0.2;
        deny       all;
        try_files  /nothing-here  @admin;
    }
    location @admin {
        return  200 "admin: welcome\n";
    }
}

server {
    listen       80;
    server_name  shop.example.test;
    return       200 "shop: open\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload; i=0; until curl -sS -m 10 http://shop.example.test/ 2>/dev/null | grep -q 'shop: open' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://shop.example.test/
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
shop: open

$ curl -sS -m 10 http://example.test/api/users | jq -r .path
/v1/users

$ curl -sS -m 10 http://example.test/static/app.css; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/help/intro
body{}
404

$ curl -sS -m 10 -D - -o /dev/null http://example.test/images/logo.png | tr -d '\r' | grep -i '^cache-control'; curl -sS -m 10 'http://example.test/docs/missing?debug=1'
Cache-Control: max-age=604800
docs: fallback

$ curl -sS -m 10 http://example.test/app/ | jq -r .headers.Host; curl -sS -m 10 -D - -o /dev/null http://example.test/nocache/ | tr -d '\r' | grep -i -e '^x-frame-options' -e '^cache-control' | paste -sd ' ' -
example.test
Cache-Control: no-store X-Frame-Options: DENY

$ curl -sS -m 10 http://example.test/dyn/ | jq -r .app; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/admin/; curl -sS -m 10 --interface 127.0.0.2 http://example.test/admin/
app1
403
admin: welcome
```
<!-- capture: every line as shown; with merge, Cache-Control comes before the inherited X-Frame-Options -->

- **`/v1/users`**: the slash on both sides.
- **`404`** for `/help/intro`: a plain not-found instead of a 500, and no cycle line.
- **`max-age=604800`** for the PNG: `^~` stopped the regex search.
- **`docs: fallback`** with `?debug=1`: no `if`, nothing to drop `try_files`.
- **`example.test`**: the name the client asked for.
- **Both headers** on `/nocache/`, the location's first: `merge` appends the inherited ones after the location's own.
- **`app1`** through the name: the resolver asked `nlab dns`, which answers 127.0.0.1 for every name.
- **403 and `admin: welcome`**: the access phase ran first, and `@admin` answered only the allowed address.

## The catalogue

| # | Fault | Symptom | Evidence | Fix | Taught in |
| --- | --- | --- | --- | --- | --- |
| 1 | `location /api/` with `proxy_pass .../v1` | back end 404s | back end's log: `/v1users` | slash on both or neither | [[reverse-proxy-basics]] |
| 2 | `root` ending in the location's path | 404 for files on disk | `open()` path with the prefix twice | `root` one level up, or `alias` | [[serving-static-content]] |
| 3 | `try_files` falling back to a missing URI in the same location | 500 | `rewrite or internal redirection cycle` | a fallback that exists, `=404` | [[rewrites-and-redirects]] |
| 4 | a regex location after a prefix | prefix settings ignored for some files | headers; debug log `test location` | `^~` | [[servers-and-locations]] |
| 5 | `if` in a location with `try_files` | fallback fails for some requests | `open()` line | `map`, no `if` there | [[rewrites-and-redirects]] |
| 6 | `add_header` in a location | server's headers missing there | response headers only | repeat them, or `add_header_inherit merge` (1.29.3) | [[headers-and-cors]] |
| 7 | `return` with `allow`/`deny` | everyone is answered | access log 200s | `try_files /nothing-here @name;` | [[access-control-and-auth]] |
| 8 | no `proxy_set_header Host` | wrong links, wrong site at the back end | back end sees `$proxy_host` | `proxy_set_header Host $host;` | [[reverse-proxy-basics]] |
| 9 | a name in a variable, no `resolver` | 502 | `no resolver defined to resolve` | `resolver` and a DNS server | [[reverse-proxy-basics]] |
| 10 | `server_name` typo | "Welcome to nginx!" | `$server_name` is `localhost` | correct it; a default server of your own | [[servers-and-locations]] |
| 11 | `listen 443;` without `ssl`; no `http2 on` | curl (35) `wrong version number`; HTTP/1.1 only | access log `"\x16\x03\x01..." 400`; `%{http_version}` | `listen 443 ssl;`, `http2 on;` | [[tls-in-nginx]], [[http2-and-http3]] |

Five of the eleven write an error log line, and one of those, the TLS case, only at `info`, below the stock level. The other six show only in a response: read the headers with `curl -D -`, what the back end received with its own log, and what nginx is running with `nginx -T`. When a symptom matches none of these, go back to the method of the first lesson.

```mistakes
- **Trusting `nginx -t` as proof.** It checks syntax and what nginx must open at start; none of these eleven fail it.
- **Reading only the error log.** Six of these faults write nothing there; compare headers and the back end's view.
- **Adding one `add_header` to a location and testing only that header.** Check the server's headers on the same URL.
- **Putting `return` after `allow` and `deny` and testing from the allowed address.** Test from a denied one too.
- **Ignoring `[warn]` lines from `nginx -t`.** `protocol options redefined` means one of your servers did not get the listener it asked for.
- **Calling the welcome page an outage.** It means nginx answered and no `server_name` of yours matched.
```

## Practice

```quiz
id: mc-slash
question: "`location /shop/ { proxy_pass http://127.0.0.1:8081/store; }`. What path does the back end get for `/shop/cart`?"
options:
  - text: "`/storecart`"
    correct: true
  - text: "`/store/cart`"
    why: "That needs `/store/` in `proxy_pass`, with the slash."
  - text: "`/shop/cart`"
    why: "That is what a `proxy_pass` with no URI part sends."
  - text: "`/store/shop/cart`"
explain: "The matched prefix `/shop/` is replaced, as a string, by `/store`."
```

```quiz
id: mc-precedence
question: "`location /media/ { root /srv/media; }` and later `location ~ \\.mp4$ { root /srv/video; }`. Where does nginx look for `/media/a.mp4`?"
options:
  - text: "`/srv/video/media/a.mp4`: the regex matched after the prefix was remembered, so it wins"
    correct: true
  - text: "`/srv/media/media/a.mp4`: the longest prefix always wins"
    why: "Only with `^~`, or an exact `=` match."
  - text: "Both, in turn"
  - text: "Neither: nginx -t refuses overlapping locations"
explain: "`location ^~ /media/` stops the regex search for that prefix."
```

```quiz
id: mc-return
question: "`location /stats/ { auth_basic \"stats\"; auth_basic_user_file /etc/nginx/htpasswd; return 200 \"ok\\n\"; }`. What does a client without credentials get?"
options:
  - text: "200 and `ok`: `return` runs in the rewrite phase, before the access phase where `auth_basic` would ask"
    correct: true
  - text: "401 with a `WWW-Authenticate` header"
    why: "The access phase never runs: `return` already answered."
  - text: "403"
  - text: "500, because `return` and `auth_basic` conflict"
    why: "`nginx -t` accepts the pair; that is the problem."
explain: "Send the request on with `try_files /nothing-here @stats;` and `return` from `@stats`."
```

```quiz
id: mc-welcome
question: "`http://blog.example.test/` shows \"Welcome to nginx!\" after a deploy, and the blog's file is in `conf.d`. What is the first thing to check?"
options:
  - text: "The blog server's `server_name` and `listen` in `nginx -T`, since the default server answered"
    correct: true
  - text: "Whether nginx is running"
    why: "It answered, so it is."
  - text: "The blog's back end"
    why: "The request never reached the blog's server."
  - text: "The browser's cache"
explain: "No server of yours claimed the name on that address and port, so the default server, here `default.conf`, answered."
```

```quiz
id: mc-version
question: "`curl https://example.test/` fails with `(35) ... wrong version number`, and the access log has `\"\\x16\\x03\\x01...\" 400`. What is wrong?"
options:
  - text: "The `listen 443` line lacks `ssl`, so nginx read the TLS handshake as an HTTP request"
    correct: true
  - text: "The certificate has expired"
    why: "That fails certificate verification, with a different error, after a TLS handshake."
  - text: "The client sent plain HTTP to a TLS port"
    why: "That is the reverse: nginx answers `400 The plain HTTP request was sent to HTTPS port`."
  - text: "`http2 on` is missing"
    why: "Without it the connection uses HTTP/1.1; it does not fail."
explain: "`0x16 0x03 0x01` opens a TLS handshake record, and a request line never starts with it."
```

```task
id: mc-four-faults
title: Fix four faults in a site
goal: |
  The setup starts app1 and the lab DNS (`nlab dns`, on 127.0.0.1:8053), and writes `/etc/nginx/conf.d/catalog.conf`. It passes `nginx -t`, and four things are wrong:

  - `http://example.test/api/users` should reach app1 with the path `/v2/users`;
  - `http://example.test/assets/app.css` should carry both `X-Content-Type-Options: nosniff` (set for the whole server) and `Cache-Control: max-age=86400`;
  - `http://example.test/dyn/` should reach app1 through the name `api.example.test`, as the location says, without writing an address in its place;
  - `http://www.example.test/` should answer `www`.

  Fix `catalog.conf` and reload.
setup: |
  nlab backends 1 > /dev/null
  nlab dns > /dev/null
  mkdir -p /home/learner/lab/cat/assets
  printf 'body{}\n' > /home/learner/lab/cat/assets/app.css
  sudo tee /etc/nginx/conf.d/catalog.conf > /dev/null <<'EOF'
  server {
      listen       80;
      server_name  example.test;
      root         /home/learner/lab/cat;
      add_header   X-Content-Type-Options  nosniff;

      location /api/ {
          proxy_pass  http://127.0.0.1:8081/v2;
      }
      location /assets/ {
          add_header  Cache-Control  "max-age=86400";
      }
      location /dyn/ {
          set         $backend  api.example.test;
          proxy_pass  http://$backend:8081;
      }
  }

  server {
      listen       80;
      server_name  www.example.tst;
      return       200 "www\n";
  }
  EOF
  sudo nginx -t -q && sudo nginx -s reload
  i=0; until curl -s -m 2 -o /dev/null -w '%{http_code}' http://example.test/dyn/ | grep -qx 502 || [ $i -ge 40 ]; do i=$((i + 1)); sleep 0.25; done
hints:
  - "Check each URL: `curl -sS -m 10 http://example.test/api/users | jq -r .path`, `curl -sS -m 10 -D - -o /dev/null http://example.test/assets/app.css`, `curl -sS -m 10 http://example.test/dyn/`, `curl -sS -m 10 http://www.example.test/`."
  - "Two of the faults are one character each; one needs a directive in the server; one needs a header repeated, or `add_header_inherit merge;`."
  - "After editing, run `sudo nginx -t && sudo nginx -s reload`."
checks:
  - name: /api/users reaches app1 as /v2/users
    run: curl -sS -m 5 http://example.test/api/users 2>&1 | jq -r .path 2>&1
    expect: /v2/users
    within: 15
  - name: The stylesheet has both headers
    run: curl -sS -m 5 -D - -o /dev/null http://example.test/assets/app.css 2>&1 | tr -d '\r' | grep -i -e '^x-content-type-options:' -e '^cache-control:' | tr 'A-Z' 'a-z' | sort -u
    expect: |
      cache-control: max-age=86400
      x-content-type-options: nosniff
    within: 15
  - name: /dyn/ reaches app1 by name
    run: curl -sS -m 5 http://example.test/dyn/ 2>&1 | jq -r .app 2>&1
    expect: app1
    within: 15
  - name: The location still names its back end through the variable
    run: sudo nginx -T 2>/dev/null | grep -c 'proxy_pass *http://\$backend:8081;'
    expect: "1"
  - name: www.example.test has its own server
    run: curl -sS -m 5 http://www.example.test/ 2>&1
    expect: www
    within: 15
solution: |
  sudo sed -i 's|8081/v2;|8081/v2/;|; s|www.example.tst;|www.example.test;|; s|^    add_header   X-Content-Type-Options  nosniff;|&\n    resolver     127.0.0.1:8053;|; s|"max-age=86400";|&\n        add_header  X-Content-Type-Options  nosniff;|' /etc/nginx/conf.d/catalog.conf
  sudo nginx -t && sudo nginx -s reload
```

## How others do it

Every server in the comparison fails in the same few ways: a back end refuses, hangs, or closes; a client gives up; a request reaches the wrong site. They differ in how loudly they say so, and in whether you can ask the running process what it is doing instead of reading files.

| | Turn up the detail | See what is running | Name an upstream failure | Follow one request |
| --- | --- | --- | --- | --- |
| **nginx** | `error_log ... debug` with `nginx-debug`; `debug_connection` for one client | `nginx -T`, which reads the files on disk; NGINX Plus's `api` for live upstream state | a sentence in the error log: `connect() failed (111: ...)`, `upstream timed out` | `*N` connection ids; `$connection`, `$request_id` in the access log |
| **Apache httpd** | `LogLevel` per module and per directory, down to `trace8` | `httpd -S` for virtual hosts; mod_info's `/server-info` | a sentence in the error log | `%L` log IDs, shared by the error and access logs |
| **HAProxy** | `log` lines with timers; the runtime API | the runtime API: `show sess`, `show errors`, `show stat` | a termination state on every log line: `SC`, `SH`, `sH`, `CH`, `PH` | the log line itself, read by `halog` |
| **Caddy** | the global `debug` option | the admin API: `GET /config/` returns the running configuration as JSON | JSON log fields, and DEBUG lines from the reverse proxy | structured fields in every log line |
| **Traefik** | `log.level`, `TRACE` to `PANIC` | the dashboard, and `/api/rawdata` with errors per router and service | access log fields; the dashboard's error states | the access log |
| **Envoy** | log levels changed at run time, `POST /logging` | `/config_dump`, `/clusters`, `/stats` | a response flag on every access log line: `UF`, `UT`, `UC`, `DC` | the access log's flags and timings |
| **CDNs** | the provider's logs and dashboards | the provider's dashboard | their own codes: Cloudflare's 521, 522, 524 | `cf-ray`, `X-Amzn-Trace-Id` |

The same five failures from the third lesson, in each one's words:

| What happened | nginx | HAProxy | Envoy | Cloudflare |
| --- | --- | --- | --- | --- |
| back end refused the connection | 502, `connect() failed (111: Connection refused)` | `SC` | `UF`, with a 503 | 521, web server is down |
| back end closed before its headers | 502, `upstream prematurely closed connection` | `SH` | `UC`, with a 503 | |
| back end sent an invalid header | 502, `upstream sent invalid header` | `PH`, with a 502 | | |
| no headers before the timeout | 504, `upstream timed out` | `sH` | `UT`, with a 504 | 524, a timeout occurred |
| client gave up first | 499 | `CH`, or `CD` during the body | `DC` | |

**Apache httpd** ([LogLevel](https://httpd.apache.org/docs/2.4/mod/core.html#loglevel), [httpd](https://httpd.apache.org/docs/2.4/programs/httpd.html), [mod_info](https://httpd.apache.org/docs/2.4/mod/mod_info.html)) raises detail without a second binary. `LogLevel` takes a level for the server and others per module, `LogLevel [module:]level [module:level] ...`, so `LogLevel warn proxy:trace5` shows mod_proxy's work in detail and keeps the rest quiet; the default is `warn`, the levels run from `emerg` to `debug` and then `trace1` to `trace8`, and since 2.3.6 a level can also be set per directory. nginx's `error_log` can differ per server and per location too, but with one level for every module. Its `ErrorLogFormat` has `%L`, a log ID for each request and connection, "also available in `mod_log_config` to allow to correlate access log entries with error log lines", the job `*N` and `$connection` do in nginx. `httpd -S` (or `apachectl -S`) will "Show the settings as parsed from the config file (currently only shows the virtualhost settings)", the quick answer to fault 10, and mod_info's `/server-info?config` shows the configuration the server parsed, with a warning that it "can leak sensitive information". `httpd -X` runs one worker in the foreground for debugging; [nginx's FAQ](https://nginx.org/en/docs/faq/daemon_master_process_off.html) compares its own `master_process off` to it, and says never to run that in production. [[apache-httpd-compared]] runs it.

**HAProxy** ([management guide](https://docs.haproxy.org/3.2/management.html), [stream state at disconnection](https://docs.haproxy.org/3.2/configuration.html#8.5)) puts the diagnosis in every log line. Its **termination state**, two characters in TCP mode and four in HTTP mode, gives first "the first event which caused the stream to terminate" (`C` client, `S` server, `P` proxy, `c` and `s` for the client and server timeouts, and more) and then the phase it happened in (`R` waiting for the request, `C` connecting, `H` waiting for response headers, `D` data). `sH`, "the 'timeout server' stroke before the server could return its response headers", is "the most common anomaly"; `SC` is a refused connection, `SH` a server that closed before its headers, `PH` a response the proxy blocked as invalid, such as a header name with a character it does not allow, and `CH` a client that gave up while waiting. The **runtime API** on the stats socket answers `show sess`, which will "Dump all known active streams", and `show errors`, which will "Dump last known HTTP/1.x request and response errors collected by frontends and backends", with the offending bytes; nginx keeps no such record. `halog`, shipped with HAProxy, is "sort of a grep-like utility designed to process HAProxy log files at a very fast data rate", filtering by status, termination state or response time. [[haproxy-compared]] runs it.

**Caddy** ([API](https://caddyserver.com/docs/api), [logging](https://caddyserver.com/docs/logging), [global options](https://caddyserver.com/docs/caddyfile/options)) logs in JSON from the start, so a request's `status`, `duration`, `request.host` and `request.uri` are fields, not columns to count. The global `debug` option "Enables debug mode, which sets the log level to DEBUG for the default logger", with no special build. Its admin API, on `localhost:2019` by default, answers `GET /config/`, which "Exports Caddy's current configuration": what is running, which `nginx -T` cannot promise, as the first lesson's disk-versus-running trap showed. `GET /reverse_proxy/upstreams` returns each upstream's active requests and recent failures. [[caddy-compared]] runs it.

**Traefik** ([dashboard](https://doc.traefik.io/traefik/reference/install-configuration/api-dashboard/), [logs](https://doc.traefik.io/traefik/reference/install-configuration/observability/logs-and-accesslogs/)) builds its routes from providers such as container labels, so the first question is often whether it built the route at all. The **dashboard** "displays the current active routes handled by Traefik"; `api.insecure` serves it, and the API, on the entry point named `traefik`; `/api/rawdata` returns "information about dynamic configurations, errors, status, and dependency relations". `log.level` takes `TRACE`, `DEBUG`, `INFO`, `WARN`, `ERROR`, `FATAL` or `PANIC`, and defaults to `ERROR`. [[traefik-compared]] runs it.

**Envoy** ([admin](https://www.envoyproxy.io/docs/envoy/latest/operations/admin), [response flags](https://github.com/envoyproxy/envoy/blob/main/docs/root/configuration/advanced/substitution_formatter.rst)) has an admin interface that answers what nginx makes you work out: `/config_dump` will "Dump currently loaded configuration from various Envoy components as JSON-serialized proto messages", `/clusters` lists every upstream host "along with per host statistics", `/stats` "Outputs all statistics on demand", and `POST /logging` changes log levels without a restart. The docs warn that the interface allows destructive operations, such as shutting the server down, so it must stay on a protected address. Its access log's `%RESPONSE_FLAGS%` names the failure: `UF`, "Upstream connection failure in addition to 503 response code"; `UT`, "Upstream request timeout in addition to 504 response code"; `UC`, "Upstream connection termination in addition to 503 response code"; `DC`, "Downstream connection termination", nginx's 499; `UH`, no healthy upstream; `NR`, no route. Note the 503 where nginx says 502. [[envoy-compared]] runs it.

**CDNs** add a hop you cannot log into, so the request ID is what joins their logs to yours. Cloudflare gives every request a **Ray ID** and sends it to the origin as the `cf-ray` request header; log `$http_cf_ray` in nginx and a Ray ID from Cloudflare's logs leads to your access log line, though "Ray IDs are not guaranteed to be unique for every request" ([Ray ID](https://developers.cloudflare.com/fundamentals/reference/cloudflare-ray-id/)). When the origin fails, Cloudflare answers with codes of its own ([5xx errors](https://developers.cloudflare.com/support/troubleshooting/http-status-codes/cloudflare-5xx-errors/)), among them 521 "web server is down", 522 "connection timed out" and 524 "a timeout occurred", which are the edge's view of nginx's 502 and 504 one hop further out. An AWS Application Load Balancer "adds or updates the X-Amzn-Trace-Id header before sending the request to the target", as `Root=1-...`, and writes it to its access logs ([request tracing](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-request-tracing.html)); `$http_x_amzn_trace_id` in a `log_format` joins the two. [[cdns-and-cloud-load-balancers]] compares them.

When you would pick it, for troubleshooting:

- **nginx** when plain-sentence error lines, `debug_connection` for one client and logs you shape yourself are enough, and a reload to change a level is acceptable; NGINX Plus when you want upstream and zone state from a live API.
- **Apache httpd** when you need trace output for one module or one directory, without a debug build.
- **HAProxy** when every log line must say who ended the connection and in which phase, and the last malformed messages must be kept for inspection.
- **Caddy** when JSON logs and the running configuration from an API should come without any setup.
- **Traefik** when routes come from containers and the question is which routes it built.
- **Envoy** when per-host statistics, run-time log levels and a failure flag on every access line are worth an admin interface to guard.
- **A CDN or cloud load balancer** is not chosen for troubleshooting, but when one sits in front, log its request ID in nginx from the first day.

```quiz
id: mc-haproxy-sh
question: "An HAProxy log line ends a request with the termination state `sH--` and a 504. What happened, in nginx's words?"
options:
  - text: "The back end sent no response headers before the timeout: nginx's `upstream timed out ... while reading response header from upstream`"
    correct: true
  - text: "The back end refused the connection: nginx's `connect() failed (111: Connection refused)`"
    why: "That is `SC`."
  - text: "The client gave up: nginx's 499"
    why: "That starts with `C`."
  - text: "The back end sent an invalid header"
    why: "That is `PH`."
explain: "Lower-case `s` is the server-side timeout; `H` is the phase, waiting for response headers."
```

```quiz
id: mc-running-config
question: "Which of these shows the configuration a server is running now, rather than the files on disk?"
options:
  - text: "Caddy's `GET /config/` on its admin API, and Envoy's `/config_dump`"
    correct: true
  - text: "`nginx -T`"
    why: "It reads and prints the files, which may have changed since the last reload."
  - text: "`apachectl -t`"
    why: "It tests the files' syntax."
  - text: "`haproxy -c`"
    why: "It checks a configuration file."
explain: "In nginx, compare the files' modification time with the last reload, as the first lesson did, or reload after every change."
```
