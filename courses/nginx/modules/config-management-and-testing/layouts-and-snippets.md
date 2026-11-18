---
id: layouts-and-snippets
title: "Layouts, snippets and the effective configuration"
summary: "A configuration that grows past one server needs a shape: where sites go, how they are turned on and off, where shared settings live, and how you see what a change does to the whole. Compare nginx.org's conf.d layout with Debian's sites-available and sites-enabled, build Debian's on the node with symlinks, watch a dangling link and a greedy mask break it, give each site one file named after it, share security headers, proxy headers and TLS settings through snippets without losing them to inheritance, learn why nginx has no configuration variables, and diff the effective configuration before and after a change."
minutes: 40
objectives:
  - "Compare nginx.org's `conf.d` layout with Debian's `sites-available` and `sites-enabled`, and build the second on the node"
  - "Enable a site with a relative symlink and disable it, and read what a dangling link and a `*` mask do"
  - "Give each site one file named after it, keep http-wide settings in one file, and read the `is duplicate` error"
  - "Write snippets for security headers, proxy headers and TLS, and keep them where a level has its own `add_header` or `proxy_set_header`"
  - "Explain why nginx has no configuration-time variables, and what `set`, `map` and `env` are instead"
  - "Diff the effective configuration from `nginx -T` before and after a change, and read the diff"
sources:
  - title: "nginx: Core functionality (include, env)"
    url: https://nginx.org/en/docs/ngx_core_module.html
  - title: "nginx: ngx_http_headers_module (add_header, add_header_inherit)"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html
  - title: "nginx: ngx_http_proxy_module (proxy_set_header)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_set_header
  - title: "nginx: ngx_http_rewrite_module (set)"
    url: https://nginx.org/en/docs/http/ngx_http_rewrite_module.html
  - title: "nginx: ngx_http_map_module"
    url: https://nginx.org/en/docs/http/ngx_http_map_module.html
  - title: "Debian's nginx packaging: debian/conf/nginx.conf"
    url: https://salsa.debian.org/nginx-team/nginx/-/raw/debian/latest/debian/conf/nginx.conf
  - title: "Apache httpd: core directives (Define)"
    url: https://httpd.apache.org/docs/2.4/mod/core.html
  - title: "HAProxy 3.2 configuration manual (2.3 Environment variables)"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "Caddy: Caddyfile concepts (environment variables)"
    url: https://caddyserver.com/docs/caddyfile/concepts
resources:
  - title: "nginx source: src/core/ngx_conf_file.c (include, masks, open errors)"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_conf_file.c
    kind: reference
    note: "ngx_conf_include() is short: how a mask is expanded and why a file that cannot be opened stops the load."
---

## Where this module starts

[[the-configuration-language]] taught the mechanics this module stands on: `include` with a file or a mask, masks read in alphabetical order, relative paths resolved against the main file's directory, snippets kept outside `conf.d`, and `nginx -T` with its `# configuration file` headers. [[installing-and-running]] showed that nginx.org's package and Ubuntu's lay their files out differently. This module treats the configuration as code: a shape that stays readable at fifty sites, templates for what differs, a parser for audits, tests that run nginx, and a deploy that can undo itself.

## Two layouts

**nginx.org's layout**, the node's, is one rule: `nginx.conf` ends its `http` block with `include /etc/nginx/conf.d/*.conf;`, so every file in `conf.d` whose name ends in `.conf` is part of the configuration, read in alphabetical order. A site is turned off by renaming it so the mask misses it, `shop.conf` to `shop.conf.off`, or by moving it out.

**Debian's layout**, which Ubuntu's package inherits, splits "available" from "enabled". These are the lines of [Debian's `nginx.conf`](https://salsa.debian.org/nginx-team/nginx/-/raw/debian/latest/debian/conf/nginx.conf) that matter here, comments removed:

```nginx
user www-data;
worker_processes auto;
worker_cpu_affinity auto;
pid /run/nginx.pid;
error_log /var/log/nginx/error.log;
include /etc/nginx/modules-enabled/*.conf;

events {
	worker_connections 768;
}

http {
	...
	server_tokens off;
	...
	gzip on;

	include /etc/nginx/conf.d/*.conf;
	include /etc/nginx/sites-enabled/*;
}
```

- **`include /etc/nginx/modules-enabled/*.conf;`** in the main context: each dynamic module package drops a file with one `load_module` line there. The node loads modules by hand instead, as later modules did.
- **`include /etc/nginx/conf.d/*.conf;`**: the same directory nginx.org uses, still read.
- **`include /etc/nginx/sites-enabled/*;`**: every file in `sites-enabled`, whatever its name. The sites themselves live in `sites-available/`, and `sites-enabled/` holds **symbolic links** to the ones that are on. Turning a site off removes the link and keeps the file.
- **`snippets/`** holds files to include from servers; Debian ships `fastcgi-php.conf` and `snakeoil.conf` there.
- **`server_tokens off;`** and **`gzip on;`** are already set at `http` level, which matters below: a `conf.d` file that sets either again fails.

Apache httpd's Debian package has the same split, with commands to manage it: `a2ensite` and `a2dissite` create and remove the links in `/etc/apache2/sites-enabled` ([a2ensite(8)](https://manpages.debian.org/trixie/apache2/a2ensite.8.en.html)). nginx's package has no such command; `ln -s` and `rm` are the whole tool.

| | nginx.org's | Debian's and Ubuntu's |
| --- | --- | --- |
| Sites | `conf.d/*.conf` | `sites-available/`, linked from `sites-enabled/` |
| Turning a site off | rename or move the file | remove the link |
| Mask | `*.conf` | `*`, any name |
| Shared pieces | none shipped | `snippets/` |
| Modules | `load_module` in `nginx.conf` | a file per module in `modules-enabled/` |

Neither is better in itself. What matters is that one layout is used everywhere, written down, and that nobody follows a tutorial written for the other.

## sites-available and sites-enabled on the node

Debian's layout needs one line of configuration on the node: a file in `conf.d` that includes `sites-enabled`. This one uses `*.conf`, for a reason the next section shows:

```sh runnable
sudo mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled /etc/nginx/snippets
sudo tee /etc/nginx/conf.d/sites-enabled.conf > /dev/null <<'EOF'
# sites-enabled.conf: Debian's layout on nginx.org's package
include /etc/nginx/sites-enabled/*.conf;
EOF
sudo tee /etc/nginx/snippets/security-headers.conf > /dev/null <<'EOF'
# security-headers.conf: the response headers every site sends
add_header X-Content-Type-Options "nosniff" always;
add_header Referrer-Policy "strict-origin-when-cross-origin" always;
add_header Content-Security-Policy "frame-ancestors 'none'" always;
EOF
sudo tee /etc/nginx/sites-available/shop.example.test.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;
    include /etc/nginx/snippets/security-headers.conf;

    location / {
        return 200 "shop\n";
    }
}
EOF
sudo tee /etc/nginx/sites-available/admin.example.test.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name admin.example.test;
    include /etc/nginx/snippets/security-headers.conf;

    location / {
        return 200 "admin\n";
    }
}
EOF
```

- **`include /etc/nginx/sites-enabled/*.conf;`** sits in a `conf.d` file, so it lands in the `http` context, where `server` blocks belong. The directory is empty for now, and an empty mask is not an error.
- **The snippet's three headers**, which [[headers-and-cors]] took apart: `nosniff` stops browsers guessing a type, the referrer policy sends only the origin to other sites, and `frame-ancestors 'none'` refuses framing. `always` adds them to error responses too.
- **The two sites** are written to `sites-available` only. Nothing reads that directory.

Enable the shop with a link, test and reload, and poll until a new worker answers:

```console runnable
$ sudo ln -s ../sites-available/shop.example.test.conf /etc/nginx/sites-enabled/; ls -l /etc/nginx/sites-enabled/
total 0
lrwxrwxrwx 1 root root 41 Nov 17 10:00 shop.example.test.conf -> ../sites-available/shop.example.test.conf

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 2 http://shop.example.test/ 2>/dev/null | grep -q shop || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -i http://shop.example.test/ | tr -d '\r' | grep -v '^Date'
HTTP/1.1 200 OK
Server: nginx/1.31.8
Content-Type: text/plain
Content-Length: 5
Connection: keep-alive
X-Content-Type-Options: nosniff
Referrer-Policy: strict-origin-when-cross-origin
Content-Security-Policy: frame-ancestors 'none'

shop
```
<!-- capture: the link line with its size of 41, and the response headers in this order -->

- **`ln -s ../sites-available/shop.example.test.conf /etc/nginx/sites-enabled/`**: `-s` makes a symbolic link; the first argument is what the link will contain, the second where to put it, a directory, so the link takes the file's name. A **relative** target is resolved from the link's own directory, so `../sites-available/...` keeps working if `/etc/nginx` is copied or mounted elsewhere, into a backup or a container. An absolute target would point at the original path wherever the copy goes.
- **`lrwxrwxrwx`** marks a link; its permissions are never used. **`41`** is the length of the target text, not of the file. **`->`** shows the target as written.
- **The loop** asks every quarter second, for ten seconds at most, until the answer contains `shop`, because the reload returns before new workers serve. `tr -d '\r'` strips HTTP's carriage returns and `grep -v '^Date'` drops the one header that changes every second.
- The three snippet headers arrived in the order the snippet lists them.

`nginx -T` names the file by the path nginx opened, the link's:

```console runnable
$ sudo nginx -qT | grep '^# configuration file'
# configuration file /etc/nginx/nginx.conf:
# configuration file /etc/nginx/mime.types:
# configuration file /etc/nginx/conf.d/default.conf:
# configuration file /etc/nginx/conf.d/sites-enabled.conf:
# configuration file /etc/nginx/sites-enabled/shop.example.test.conf:
# configuration file /etc/nginx/snippets/security-headers.conf:
```
<!-- capture: the six files in this order, the site under its sites-enabled path -->

The admin site is not there: nothing links to it. To turn the shop off again, remove the link, never the file, with `sudo rm /etc/nginx/sites-enabled/shop.example.test.conf`, then test and reload; to turn it back on, link it again.

## What a mask picks up

A link can outlive its target. Remove the admin site's file while a link still points at it:

```console runnable
$ sudo ln -s ../sites-available/admin.example.test.conf /etc/nginx/sites-enabled/; sudo mv /etc/nginx/sites-available/admin.example.test.conf /tmp/; sudo nginx -t 2>&1 | head -n 1
nginx: [emerg] open() "/etc/nginx/sites-enabled/admin.example.test.conf" failed (2: No such file or directory) in /etc/nginx/conf.d/sites-enabled.conf:2
```
<!-- capture: the open() error naming the link's path and the include line -->

The mask still matched the name: a directory listing has the link, whatever it points at. Opening it followed the link to nothing, and `include` treats a file it cannot open as fatal, so the whole configuration fails, and a reload would be refused. The error names the include that brought the file in, `sites-enabled.conf` line 2. `find /etc/nginx/sites-enabled -xtype l` lists the links whose targets are gone. Put the file back:

```console runnable
$ sudo mv /tmp/admin.example.test.conf /etc/nginx/sites-available/; sudo rm /etc/nginx/sites-enabled/admin.example.test.conf; sudo nginx -t 2>&1 | tail -n 1
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

The other trap is the mask itself. Debian's `*` reads every file in the directory: the backup someone made before an edit, an editor's swap or tilde file, a `.dpkg-old` left by an upgrade. Each holds a copy of a site. Try a backup with `*`:

```console runnable
$ sudo cp /etc/nginx/sites-available/shop.example.test.conf /etc/nginx/sites-enabled/shop.example.test.conf.bak; sudo sed -i 's|sites-enabled/\*\.conf|sites-enabled/*|' /etc/nginx/conf.d/sites-enabled.conf; sudo nginx -t
nginx: [warn] conflicting server name "shop.example.test" on 0.0.0.0:80, ignored
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: the conflicting server name warning, and the test passing -->

- **`[warn] conflicting server name "shop.example.test" on 0.0.0.0:80, ignored`**: two servers on the same address and port claim the same name. nginx keeps the first it read and ignores the name in the second. Here the first is the real file, because `shop.example.test.conf` sorts before `shop.example.test.conf.bak`; a backup whose name sorted first would win instead, with the same warning.
- **The test passed.** A warning does not fail `nginx -t`, so a reload would go ahead. This module's fourth lesson makes such warnings fail a check.

Back to `*.conf`, and the backup goes:

```console runnable
$ sudo rm /etc/nginx/sites-enabled/shop.example.test.conf.bak; sudo sed -i 's|sites-enabled/\*;|sites-enabled/*.conf;|' /etc/nginx/conf.d/sites-enabled.conf; sudo nginx -t 2>&1 | grep -c warn
0
```

With `*.conf`, a file is in the configuration only when its name says so, and `.bak`, `.off`, `.swp` and `~` files never are.

## One file per site

Name each site's file after the name it serves, **`shop.example.test.conf`**, and keep everything for that site in it: its `server` blocks, the port 80 redirect for an HTTPS site, its `upstream` groups and its `map` blocks. Then:

- `ls` is the list of sites, and finding a site's configuration needs no `grep`.
- Turning a site on or off, deploying it or reviewing a change to it is one file.
- Two people working on two sites never edit the same file.

Prefixes such as `00-` and `50-` are only for what depends on order. In a `conf.d` mask two things do. The **default server** for an address and port is the first server nginx reads that listens there, unless one says `default_server`, which [[servers-and-locations]] showed; say it explicitly rather than rely on a file name. And **http-wide settings**: a directive set twice at the same level fails the load. Debian's `nginx.conf` already sets `server_tokens off;`, so a tutorial's `conf.d/hardening.conf` with the same line breaks it. On the node, two files at `http` level:

```console runnable
$ echo 'server_tokens off;' | sudo tee /etc/nginx/conf.d/00-http.conf /etc/nginx/conf.d/hardening.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1
nginx: [emerg] "server_tokens" directive is duplicate in /etc/nginx/conf.d/hardening.conf:1
```
<!-- capture: the duplicate error naming hardening.conf line 1 -->

`tee` wrote the line into both files. `00-http.conf` was read first and set the value; the second setting is the error, with the file and line of the one nginx refused. Keep one file for `http`-level settings, `00-http.conf` or `nginx.conf` itself, and nothing else at that level except `upstream`, `map` and the like inside each site's file:

```console runnable
$ sudo rm /etc/nginx/conf.d/hardening.conf; sudo nginx -t 2>&1 | tail -n 1
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

## Snippets

A **snippet** is a file of directives that several servers or locations include. Three are worth having in almost every installation; [[headers-and-cors]], [[reverse-proxy-basics]] and [[tls-in-nginx]] taught every directive in them.

`snippets/security-headers.conf`, the one above. `snippets/proxy-headers.conf`, for every location that proxies:

```nginx
proxy_set_header Host $host;
proxy_set_header X-Real-IP $remote_addr;
proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
proxy_set_header X-Forwarded-Proto $scheme;
```

- **`Host $host`**: the name the client asked for, not the upstream's name.
- **`X-Real-IP $remote_addr`**: the client's address as nginx sees it.
- **`X-Forwarded-For $proxy_add_x_forwarded_for`**: the client's own `X-Forwarded-For` with `$remote_addr` appended.
- **`X-Forwarded-Proto $scheme`**: `http` or `https`, so the application builds the right links.

`snippets/tls.conf`, for every server with `listen ... ssl`:

```nginx
ssl_protocols TLSv1.2 TLSv1.3;
ssl_session_cache shared:SSL:10m;
ssl_session_timeout 1h;
```

- **`ssl_protocols TLSv1.2 TLSv1.3`** is nginx's default; writing it states the decision where reviewers see it.
- **`ssl_session_cache shared:SSL:10m`**: one 10-megabyte cache of TLS sessions shared by all workers, so a returning client can resume. Every server that includes the snippet names the same zone, which is allowed.
- **`ssl_session_timeout 1h`**: how long a session can be resumed; the default is `5m`.

What a snippet must not hold is anything that differs per site: `server_name`, `ssl_certificate`, `root`, `proxy_pass`. Those stay in the site's file, or the snippet becomes a template, which is the next lesson.

### The trap: a level with its own list

`add_header` and `proxy_set_header` are lists, and both inherit the same way: a level gets its parent's list "if and only if there are no proxy_set_header directives defined on the current level" (the proxy module's words; the headers module says the same of `add_header`). A location that adds one header of its own loses the whole snippet included in its server:

```sh runnable
sudo tee /etc/nginx/sites-available/shop.example.test.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;
    include /etc/nginx/snippets/security-headers.conf;

    location / {
        return 200 "shop\n";
    }

    location /api/ {
        add_header X-Api-Version 2;
        return 200 "api\n";
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

```console runnable
$ i=0; until curl -sS -m 2 http://shop.example.test/api/ 2>/dev/null | grep -q api || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in / /api/; do printf '%-6s ' $p; curl -sS -m 10 -o /dev/null -w '%header{x-content-type-options} %header{x-api-version}\n' http://shop.example.test$p; done
/      nosniff 
/api/   2
```
<!-- capture: nosniff on / only, and X-Api-Version 2 on /api/ without nosniff -->

`curl -w '%header{NAME}'` prints a response header's value, or nothing when it is absent (curl 7.84.0 and later). `/api/` sends its own header and none of the snippet's. Two fixes:

- **Include the snippet again** in that location, before or after its own line. It works on every version and must be remembered in every such location.
- **`add_header_inherit merge;`** in that location, since 1.29.3: it keeps the parent's list and appends its own. In `http` it applies everywhere below, because the setting itself is inherited. [[headers-and-cors]] has the details. `proxy_set_header` has no such switch; include `proxy-headers.conf` again wherever a location sets a header of its own.

```console runnable
$ sudo sed -i 's|        add_header X-Api-Version 2;|        add_header_inherit merge;\n        add_header X-Api-Version 2;|' /etc/nginx/sites-available/shop.example.test.conf; sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 2 -o /dev/null -w '%header{x-content-type-options}' http://shop.example.test/api/ 2>/dev/null | grep -q nosniff || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%header{x-content-type-options} %header{x-api-version}\n' http://shop.example.test/api/
nosniff 2
```
<!-- capture: both headers on /api/ after the merge -->

## No variables at configuration time

Sooner or later someone wants to write the back end's address once and use it in ten places. nginx has no way to do that inside its language. `set` and `map` look like variables, and are, but **at request time**: `set` "sets a value for the specified variable" while a request is processed, and the map module notes that "variables are evaluated only when they are used". Directives that nginx acts on while loading, such as `include`, `listen`, `ssl_certificate` in most uses, `upstream` servers and log paths, read their arguments as text:

```console runnable
$ printf 'server {\n    listen 80;\n    server_name api.example.test;\n    set $snippet security-headers;\n    include snippets/$snippet.conf;\n}\n' | sudo tee /etc/nginx/conf.d/api.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1; sudo rm /etc/nginx/conf.d/api.conf
nginx: [emerg] open() "/etc/nginx/snippets/$snippet.conf" failed (2: No such file or directory) in /etc/nginx/conf.d/api.conf:5
```
<!-- capture: the open() error with the literal $snippet in the path -->

`include` looked for a file literally named `$snippet.conf`, under `/etc/nginx/` because the path was relative. `set` had done nothing yet: no request had arrived.

Environment variables do not help either. The [`env`](https://nginx.org/en/docs/ngx_core_module.html#env) directive's page says "By default, nginx removes all environment variables inherited from its parent process except the TZ variable"; `env NAME;` keeps one for the workers, where only embedded code such as njs or Perl can read it, never a directive.

Other servers draw this line elsewhere. Apache httpd has `Define name value` and `${name}` in its own language ([[apache-httpd-compared]]), HAProxy expands `"${VAR}"` from the environment inside double quotes ([[haproxy-compared]]), and Caddy substitutes `{$VAR}` before it parses a Caddyfile ([[caddy-compared]]); this module's last lesson compares them.

In nginx, repetition has two answers: **`include`** when the text is the same everywhere, as with the snippets, and **a template** when it differs, rendered into plain configuration before nginx reads it. The next lesson does the second.

## The effective configuration, before and after

A change to one snippet changes every server that includes it, and a change to `nginx.conf` changes every site. Reviewing only the edited file misses that. The effective configuration is what `nginx -T` prints: every file, in the order read, so a diff of two dumps is a diff of the whole. Save one before a change:

```console runnable
$ sudo nginx -qT > ~/lab/before.conf; wc -l < ~/lab/before.conf
171
```
<!-- capture: the dump's length in lines at this point of the lesson -->

Change the snippet and a site, then save and compare:

```console runnable
$ sudo sed -i 's|"strict-origin-when-cross-origin"|"no-referrer"|' /etc/nginx/snippets/security-headers.conf; sudo sed -i 's|return 200 "shop\\n";|return 200 "shop v2\\n";|' /etc/nginx/sites-available/shop.example.test.conf; sudo nginx -qT > ~/lab/after.conf; diff -u ~/lab/before.conf ~/lab/after.conf
--- /home/learner/lab/before.conf	2026-11-17 10:20:00.000000000 +0000
+++ /home/learner/lab/after.conf	2026-11-17 10:21:00.000000000 +0000
@@ -150,7 +150,7 @@
     include /etc/nginx/snippets/security-headers.conf;
 
     location / {
-        return 200 "shop\n";
+        return 200 "shop v2\n";
     }
 
     location /api/ {
@@ -164,6 +164,6 @@
 # configuration file /etc/nginx/snippets/security-headers.conf:
 # security-headers.conf: the response headers every site sends
 add_header X-Content-Type-Options "nosniff" always;
-add_header Referrer-Policy "strict-origin-when-cross-origin" always;
+add_header Referrer-Policy "no-referrer" always;
 add_header Content-Security-Policy "frame-ancestors 'none'" always;
 
```
<!-- capture: the two hunks, their line numbers, and the timestamps' format -->

- **`--- before.conf` and `+++ after.conf`** name the old and new files, with their modification times.
- **`@@ -150,7 +150,7 @@`** opens a hunk: in the old file it starts at line 150 and spans 7 lines; in the new one, the same.
- **Lines starting with a space** are context, three on each side of a change by default, so the change can be placed. **`-`** lines are only in the old dump, **`+`** lines only in the new.
- The `# configuration file` line in the second hunk's context says which file the change is in.

Two limits. The dump prints each file **once**, so the snippet's change shows once however many servers include it; to see it inside every server, expand the includes, which crossplane does in this module's third lesson. And `-T` reads the disk: this diff, taken before any reload, is a review of what the next reload will load, not of what is running. Apply it:

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 2 http://shop.example.test/ 2>/dev/null | grep -q v2 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%header{referrer-policy}\n' http://shop.example.test/
no-referrer
```

```mistakes
- **Following an Ubuntu tutorial on nginx.org's package.** `sites-enabled` is read only if something includes it.
- **Absolute symlink targets.** A copy of `/etc/nginx` elsewhere still points into the original; link with `../sites-available/NAME`.
- **Deleting a site's file and leaving its link.** The mask matches the dangling link and every test and reload fails until it goes.
- **Including `sites-enabled/*`.** Backups and editor files become sites; prefer `*.conf`.
- **Setting an http-level directive in two files.** The second is a fatal `is duplicate`; keep http-wide settings in one file.
- **A location with one `add_header` of its own.** It drops the server's snippet; include it again or use `add_header_inherit merge;` (1.29.3).
- **Using `set` as a configuration constant.** It is evaluated per request and cannot reach `include`, `listen` or file paths.
- **Reviewing only the edited file.** Diff `nginx -T` before and after, so snippet and `nginx.conf` changes show their reach.
```

## Practice

```quiz
id: ls-mask
question: "Debian's `nginx.conf` includes `/etc/nginx/sites-enabled/*`. Someone runs `cp shop.conf shop.conf.orig` inside `sites-enabled` before editing. What happens at the next test?"
options:
  - text: "The copy is read as a second site; nginx warns about a conflicting server name and the test still passes"
    correct: true
  - text: "Nothing: nginx reads only `.conf` files"
    why: "The mask is `*`, so every name matches."
  - text: "The test fails with `is duplicate`"
    why: "Two servers with one name is a warning, not an error; `is duplicate` is for a directive set twice at one level."
  - text: "nginx follows only symbolic links in `sites-enabled`, so a regular file is skipped"
    why: "A mask matches names; links and regular files are read alike."
explain: "That is why this lesson's include uses `*.conf`: a file joins the configuration only when its name says so."
```

```quiz
id: ls-dangling
question: "A link in `sites-enabled` points at a file that was deleted. What does `nginx -t` say?"
options:
  - text: "An `[emerg] open() ... failed (2: No such file or directory)` naming the link, and the test fails"
    correct: true
  - text: "Nothing: masks skip files that do not exist"
    why: "The mask lists names in the directory, and the link's name is there."
  - text: "A warning, and the site is skipped"
  - text: "It passes, and the reload fails"
    why: "The test opens every file, so it fails first."
explain: "`find /etc/nginx/sites-enabled -xtype l` lists such links before they break a deploy."
```

```quiz
id: ls-relative
question: "Why link with `ln -s ../sites-available/shop.conf` rather than `ln -s /etc/nginx/sites-available/shop.conf`?"
options:
  - text: "A relative target resolves from the link's own directory, so the tree still works when copied or mounted elsewhere"
    correct: true
  - text: "nginx refuses absolute symlinks"
  - text: "A relative link is faster to open"
  - text: "`ln` cannot make absolute links into another directory"
explain: "In a backup, a container mount or a test tree, an absolute link would still point at the live `/etc/nginx`."
```

```quiz
id: ls-duplicate
question: "`conf.d/00-http.conf` and `conf.d/gzip.conf` both contain `gzip on;`. What does `nginx -t` report?"
options:
  - text: "`\"gzip\" directive is duplicate in /etc/nginx/conf.d/gzip.conf:1`"
    correct: true
  - text: "Nothing: the second value wins"
  - text: "A warning about a conflicting setting"
  - text: "`\"gzip\" directive is duplicate in /etc/nginx/conf.d/00-http.conf:1`"
    why: "The first file read sets the value; the error points at the second."
explain: "Both files land in `http`. A simple directive may be set once per level, so keep http-wide settings in one file."
```

```quiz
id: ls-inherit
question: "A server includes `security-headers.conf`. Which locations send its headers? Choose all that apply."
options:
  - text: "`location / { try_files $uri =404; }`"
    correct: true
  - text: "`location /api/ { add_header X-Api 1; proxy_pass http://app; }`"
    why: "It has an add_header of its own, so it inherits none."
  - text: "`location /api/ { add_header_inherit merge; add_header X-Api 1; proxy_pass http://app; }`"
    correct: true
  - text: "`location /img/ { expires 7d; }`"
    correct: true
    why: "`expires` is not an add_header line, so the list is still inherited."
explain: "Only a level with add_header lines of its own loses its parent's, unless add_header_inherit merge (1.29.3) is set there or above."
```

```quiz
id: ls-novars
question: "Why does `set $site shop; include sites/$site.conf;` not include `sites/shop.conf`?"
options:
  - text: "`include` runs while the configuration loads; `set` runs per request, so the path is the literal text `$site`"
    correct: true
  - text: "`set` cannot be used in a server block"
  - text: "Variables in `include` need braces: `${site}`"
  - text: "It does, but only after a reload"
explain: "nginx's variables exist only while a request is processed. Text that differs per site comes from a template rendered before nginx reads it."
```

```quiz
id: ls-diff
question: "You diff `nginx -T` from before and after editing a snippet that ten servers include. How many times does the changed line appear in the diff?"
options:
  - text: "Once: the dump prints each file once, under its own header"
    correct: true
  - text: "Ten times, once per server"
  - text: "Not at all: `-T` shows only nginx.conf"
  - text: "It depends on whether you reloaded"
    why: "`-T` reads the files on disk, reloaded or not."
explain: "To see a snippet expanded into each server, use crossplane's `--combine`, which the third lesson shows."
```

```task
id: debian-layout-task
title: Build Debian's layout for two sites
goal: |
  On the node, set up Debian's layout for two sites:

  - `/etc/nginx/snippets/security-headers.conf` containing `add_header X-Content-Type-Options "nosniff" always;` (other headers are up to you).
  - `/etc/nginx/sites-available/www.example.test.conf`: a server for `www.example.test` on port 80 that includes the snippet and answers `www` with status 200 at `/`.
  - `/etc/nginx/sites-available/static.example.test.conf`: the same for `static.example.test`, answering `static`.
  - `/etc/nginx/conf.d/sites-enabled.conf`, which includes `/etc/nginx/sites-enabled/*.conf`.

  Enable `www.example.test` with a relative symbolic link in `/etc/nginx/sites-enabled`; leave `static.example.test` available but not enabled. Test and reload.
hints:
  - "`sudo mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled /etc/nginx/snippets` first."
  - "Each site: `server { listen 80; server_name www.example.test; include /etc/nginx/snippets/security-headers.conf; location / { return 200 \"www\\n\"; } }`."
  - "`sudo ln -sfn ../sites-available/www.example.test.conf /etc/nginx/sites-enabled/www.example.test.conf`; the target is relative to the link's directory."
checks:
  - name: www.example.test answers www
    run: curl -sS -m 10 http://www.example.test/ 2>&1
    expect: "www"
    within: 30
  - name: it sends the snippet's nosniff header
    run: curl -sS -m 10 -o /dev/null -w '%header{x-content-type-options}\n' http://www.example.test/ 2>&1
    expect: "nosniff"
    within: 30
  - name: the www link is relative and points into sites-available
    run: readlink /etc/nginx/sites-enabled/www.example.test.conf 2>&1 || echo "no link /etc/nginx/sites-enabled/www.example.test.conf"
    expect: "../sites-available/www.example.test.conf"
  - name: static.example.test is available but not loaded
    run: |
      if [ -f /etc/nginx/sites-available/static.example.test.conf ]; then echo "available"; else echo "no file in sites-available"; fi
      sudo nginx -qT 2>&1 | grep -c 'static.example.test'
    expect: "available\n0"
  - name: sites-enabled is included with a .conf mask
    run: sudo nginx -qT 2>&1 | grep -cE '^[[:space:]]*include[[:space:]]+/etc/nginx/sites-enabled/\*\.conf;'
    expect: "1"
  - name: the snippet is read from /etc/nginx/snippets
    run: sudo nginx -qT 2>&1 | grep -c '^# configuration file /etc/nginx/snippets/security-headers.conf:'
    expect: "1"
solution: |
  sudo mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled /etc/nginx/snippets
  echo 'add_header X-Content-Type-Options "nosniff" always;' | sudo tee /etc/nginx/snippets/security-headers.conf > /dev/null
  echo 'include /etc/nginx/sites-enabled/*.conf;' | sudo tee /etc/nginx/conf.d/sites-enabled.conf > /dev/null
  sudo tee /etc/nginx/sites-available/www.example.test.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      include /etc/nginx/snippets/security-headers.conf;

      location / {
          return 200 "www\n";
      }
  }
  EOF
  sudo tee /etc/nginx/sites-available/static.example.test.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      include /etc/nginx/snippets/security-headers.conf;

      location / {
          return 200 "static\n";
      }
  }
  EOF
  sudo rm -f /etc/nginx/sites-enabled/static.example.test.conf
  sudo ln -sfn ../sites-available/www.example.test.conf /etc/nginx/sites-enabled/www.example.test.conf
  sudo nginx -t && sudo nginx -s reload
```
