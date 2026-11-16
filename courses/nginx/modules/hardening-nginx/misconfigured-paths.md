---
id: misconfigured-paths
title: "Path mistakes: alias, regex, root and hidden files"
summary: "Most nginx security holes are not bugs in nginx but a line of configuration that maps a URI to the wrong file. Break and fix five of them on the node: the alias traversal that reads the folder above an alias, regular-expression locations that take requests away from a protected prefix or match more than they meant, a root that is missing where it should be and too wide where it is, dotfiles and editor backups served to anyone, and an autoindex left on. Then see where the course already closed the PHP try_files hole, the add_header trap and merge_slashes."
minutes: 40
objectives:
  - "Read the folder above an alias through `/static../`, and close it with matching trailing slashes or `root`"
  - "Show a regular-expression location serving a file from a protected prefix, and stop it with `^~`, `=` and anchors"
  - "Say where a location without `root` reads from, and why a server `root` wider than the site publishes it"
  - "Deny dotfiles and backup files while keeping `/.well-known/` open, and turn off a listing left on"
  - "Know which modules already fixed the PHP `try_files` hole, `add_header` inheritance and `merge_slashes`"
sources:
  - title: "nginx: alias"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#alias
  - title: "nginx: location"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#location
  - title: "nginx: root"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#root
  - title: "nginx wiki: Pitfalls and Common Mistakes"
    url: https://github.com/nginxinc/nginx-wiki/blob/master/source/start/topics/tutorials/config_pitfalls.rst
  - title: "Detectify: Common nginx misconfigurations that leave your web server open to attack (2020)"
    url: https://blog.detectify.com/2020/11/10/common-nginx-misconfigurations/
  - title: "gixy: alias traversal"
    url: https://gixy.getpagespeed.com/checks/alias-traversal/
  - title: "gixy: unanchored regex"
    url: https://gixy.getpagespeed.com/checks/unanchored-regex/
  - title: "RFC 8615: Well-Known Uniform Resource Identifiers"
    url: https://www.rfc-editor.org/rfc/rfc8615
---

## Configuration is the attack surface

In 2020 Detectify's researchers [analysed](https://blog.detectify.com/2020/11/10/common-nginx-misconfigurations/) "almost 50,000 unique Nginx configuration files" collected from the internet, looking for common mistakes, among them a `root` that publishes too much, `$uri` in redirects and `merge_slashes` turned off, and found each of them in real configurations. None of these holes is a bug in nginx: nginx does exactly what the configuration says, and the configuration maps a URI to the wrong file. Each section here builds the mistake on the node, uses it, and fixes it. The gixy lesson later in this module then finds the same mistakes without running anything.

## The alias traversal

A small application keeps its settings next to its static files, the way many frameworks lay a project out:

```console runnable
$ mkdir -p ~/lab/app/public ~/lab/app/static; echo home > ~/lab/app/public/index.html; echo 'body { color: teal; }' > ~/lab/app/static/style.css; printf "SECRET_KEY = 'lab-not-a-real-key'\nDB_PASSWORD = 'lab-only'\n" > ~/lab/app/settings.py; ls ~/lab/app
public
settings.py
static
```

nginx serves `public/` as the site and `static/` under `/static`:

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name www.example.test;
    root /home/learner/lab/app/public;

    location /static {
        alias /home/learner/lab/app/static/;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test/static/style.css)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /static/style.css /static../settings.py; do printf '%-24s %s\n' "$p" "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test$p)"; done; curl -sS -m 10 http://www.example.test/static../settings.py
/static/style.css        200
/static../settings.py    200
SECRET_KEY = 'lab-not-a-real-key'
DB_PASSWORD = 'lab-only'
```
<!-- capture: both 200, and the settings file printed through /static../ -->

The second request read a file outside both folders nginx was given. Step by step:

1. **The location matches.** `location /static` is a prefix, and `/static../settings.py` starts with `/static`. A prefix is compared character by character, not folder by folder.
2. **Normalization does not help.** nginx removes `..` from a URI only when it is a whole path segment, as in `/a/../b`. Here the segment is `static..`, an ordinary name. curl leaves it alone for the same reason, so no `--path-as-is` is needed.
3. **`alias` swaps the matched text.** [`alias`](https://nginx.org/en/docs/http/ngx_http_core_module.html#alias) replaces the part of the URI the location matched, `/static`, with its path, so the file is `/home/learner/lab/app/static/` + `../settings.py`.
4. **The kernel resolves `static/..`** to `/home/learner/lab/app`, and the worker reads `settings.py`, which is world-readable like most files in a project.

It reaches exactly one level up, the folder that holds the alias's folder, and that is usually where the secrets are: a framework's settings, `.env`, a `.git` folder, a database file. [[serving-static-content]] warned about this pairing; gixy calls it `alias_traversal`.

The fix is a trailing slash on the location, matching the one on the alias:

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name www.example.test;
    root /home/learner/lab/app/public;

    location /static/ {
        alias /home/learner/lab/app/static/;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test/static../settings.py)" = 404 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /static/style.css /static../settings.py; do printf '%-24s %s\n' "$p" "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test$p)"; done
/static/style.css        200
/static../settings.py    404
```
<!-- capture: 200 for the stylesheet and 404 for the traversal -->

`/static../settings.py` no longer starts with `/static/`, so no location claims it and the server's `root` serves it: `/home/learner/lab/app/public/static../settings.py`, which does not exist.

The rules that keep `alias` safe:

- **Both end in `/`, or neither does.** `location /static` with `alias .../static` (no slash on either) is the milder form: `/static_old/dump.sql` becomes `.../static_old/dump.sql`, any sibling folder whose name starts with `static`. gixy rates that MEDIUM and the slash-on-the-alias-only form HIGH.
- **Prefer `root` when you can.** Here the URL's folder has the same name as the disk's, so `location /static/ { root /home/learner/lab/app; }` serves the same files with nothing to swap. The [docs](https://nginx.org/en/docs/http/ngx_http_core_module.html#alias) say so: "it is better to use the root directive instead".
- **In a regex location**, the alias is a whole file path built from captures. A capture that may start with `.` or contain `/` gives the same climb; capture the name only, as `(?<name>[^/]+)`, never `(.*)`.

## Regular expressions that take requests

A shop keeps internal files under a prefix that only the office may read, gives images a long cache time with a regex, and keeps health checks out of the access log with another:

```console runnable
$ mkdir -p ~/lab/shop/internal; echo plan > ~/lab/shop/internal/plan.txt; echo 'not really a png' > ~/lab/shop/internal/plan.png; echo 'customer list' > ~/lab/shop/internal/health-report.txt; echo ok > ~/lab/shop/health; ls ~/lab/shop/internal
health-report.txt
plan.png
plan.txt
```

```sh runnable
sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;
    root /home/learner/lab/shop;

    location /internal/ {
        allow 127.0.0.1;
        deny all;
    }
    location ~* \.(png|css|js)$ {
        expires 7d;
    }
    location ~ /health {
        access_log off;
    }
}
EOF
```

The office is 127.0.0.1; everyone else is played by 127.0.0.2, with curl's `--interface` as in [[access-control-and-auth]]:

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test/health)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /internal/plan.txt /internal/plan.png /internal/health-report.txt /health; do printf '%-30s %s\n' "$p" "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' --interface 127.0.0.2 http://shop.example.test$p)"; done
/internal/plan.txt             403
/internal/plan.png             200
/internal/health-report.txt    200
/health                        200
```
<!-- capture: 403, 200, 200, 200 from 127.0.0.2 -->

Only the first is refused. [[servers-and-locations]] gave the order nginx chooses a location in, and it explains the other two:

1. nginx finds the longest matching prefix, here `/internal/`, and **remembers** it.
2. It then tries the regular expressions in the order of the file. **The first that matches wins**, and the remembered prefix is forgotten.
3. Only when no regex matches does the prefix serve the request.

- **`/internal/plan.png`** matches `\.(png|css|js)$`, a location with no `allow` or `deny`, so everyone gets it. The rule that protects a folder can be taken away by any regex written for a file type.
- **`/internal/health-report.txt`** matches `~ /health`: a regular expression without anchors matches anywhere in the path, and `/internal/health-report.txt` contains `/health`. The author meant one URI.

Two different fixes, one for each:

```sh runnable
sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;
    root /home/learner/lab/shop;

    location ^~ /internal/ {
        allow 127.0.0.1;
        deny all;
    }
    location ~* \.(png|css|js)$ {
        expires 7d;
    }
    location = /health {
        access_log off;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' --interface 127.0.0.2 http://shop.example.test/internal/plan.png)" = 403 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /internal/plan.txt /internal/plan.png /internal/health-report.txt /health; do printf '%-30s %s\n' "$p" "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' --interface 127.0.0.2 http://shop.example.test$p)"; done; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://shop.example.test/internal/plan.png
/internal/plan.txt             403
/internal/plan.png             403
/internal/health-report.txt    403
/health                        200
200
```
<!-- capture: three 403s and a 200 from 127.0.0.2, then 200 for plan.png from 127.0.0.1 -->

- **`^~ /internal/`**: when this prefix is the longest match, nginx does not try the regular expressions at all. Every URI under `/internal/` stays with its rules, whatever its extension. The office, 127.0.0.1, still gets `plan.png`.
- **`= /health`**: an exact match, which ends the search at once and matches `/health` and nothing else. The regex form of the same thing needs both anchors, `location ~ ^/health$`: `^` ties the pattern to the start of the path, `$` to its end.

The missing `$` is as common as the missing `^`. `location ~* \.(png|css|js)` without it also matches `/api/users.json`, because `.js` is the start of `.json`, and `/report.png.txt`. gixy reports a regex location without anchors as `unanchored_regex`. The general rule: protect a prefix with `^~`, prefer `=` and prefixes to regular expressions, and anchor the regular expressions you keep.

## root: in the server, not only in locations

The [nginx wiki](https://github.com/nginxinc/nginx-wiki/blob/master/source/start/topics/tutorials/config_pitfalls.rst) lists this first among its pitfalls: "If you add a root to every location block then a location block that isn't matched will have no root." An API server with its documentation under `/docs/`:

```sh runnable
mkdir -p ~/lab/api/docs
echo 'API docs' > ~/lab/api/docs/index.html
sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name api.example.test;

    location /docs/ {
        root /home/learner/lab/api;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/docs/ 2>/dev/null | grep -q 'API docs' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://api.example.test/robots.txt; tail -n 1 /var/log/nginx/error.log | grep -o 'open() .*)'
404
open() "/etc/nginx/html/robots.txt" failed (2: No such file or directory)
```
<!-- capture: 404, and the error log naming /etc/nginx/html/robots.txt -->

`/robots.txt` matched no location, so the server's settings served it, and the server has no `root`: nginx used the default, `root html;`, relative to its prefix `/etc/nginx`, as [[serving-static-content]] showed. Here that folder does not exist, so the answer is a harmless 404. On a build whose prefix holds something, it is not harmless.

The opposite mistake is worse: a server `root` wider than the site. Say someone puts one in, pointed at a folder they needed a file from once:

```sh runnable
sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name api.example.test;
    root /etc/nginx;

    location /docs/ {
        root /home/learner/lab/api;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://api.example.test/nginx.conf)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://api.example.test/nginx.conf | grep -m 1 '^user'; curl -sS -m 10 http://api.example.test/conf.d/api.conf | grep root
user  nginx;
    root /etc/nginx;
        root /home/learner/lab/api;
```
<!-- capture: the user line of the system nginx.conf and both root lines of api.conf, read over HTTP -->

Every URI no location claims is now a path under `/etc/nginx`: the main configuration, every file in `conf.d`, and anything else a worker can read there. Configuration files are world-readable (644) because nothing but root writes them; that is fine on disk and fatal under a web root. The extreme case, `root /;`, publishes every readable file on the machine, and gixy reports it as `filesystem_root_exposure`.

Set `root` once, in the server, to the folder that is the site, and let the locations inherit it; set it in a location only when that location really serves another folder:

```sh runnable
sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name api.example.test;
    root /home/learner/lab/api;

    location /docs/ {
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://api.example.test/nginx.conf)" = 404 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /docs/ /nginx.conf /robots.txt; do printf '%-12s %s\n' "$p" "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://api.example.test$p)"; done
/docs/       200
/nginx.conf  404
/robots.txt  404
```
<!-- capture: 200, 404, 404 -->

The empty `location /docs/ { }` is valid and inherits the server's `root`; it is where this location's own settings would go.

## Dotfiles and backups

A site deployed by copying a working folder brings along what the folder held. Build one:

```console runnable
$ mkdir -p ~/lab/static/.git ~/lab/static/downloads ~/lab/static/.well-known/acme-challenge; cd ~/lab/static; echo welcome > index.html; echo 'DB_PASSWORD=lab-only' > .env; printf '[remote "origin"]\n\turl = https://git.example.test/shop.git\n' > .git/config; echo '<?php $db_password = "lab-only";' > config.php.bak; echo 'welcome, old version' > 'index.html~'; echo 'INSERT INTO customers VALUES (1);' > backup.sql; echo 'price list' > downloads/prices.txt; echo 'customer list' > downloads/customers.csv.old; echo token1.thumbprint > .well-known/acme-challenge/token1; cd; find ~/lab/static -type f | sort
/home/learner/lab/static/.env
/home/learner/lab/static/.git/config
/home/learner/lab/static/.well-known/acme-challenge/token1
/home/learner/lab/static/backup.sql
/home/learner/lab/static/config.php.bak
/home/learner/lab/static/downloads/customers.csv.old
/home/learner/lab/static/downloads/prices.txt
/home/learner/lab/static/index.html
/home/learner/lab/static/index.html~
```

- **`.env`**: environment settings, often passwords and API keys.
- **`.git/`**: a repository. Its `config` names the remote, and the objects beside it rebuild the whole source history, deleted secrets included.
- **`config.php.bak`**: a copy someone made before an edit. As `.php` it would go to PHP and run; as `.bak` nginx serves the source as a download.
- **`index.html~`**: the backup file several editors leave behind.
- **`backup.sql`**: a database dump left where the deploy script made it.
- **`.well-known/acme-challenge/token1`**: the file an ACME HTTP-01 challenge reads ([[certificates-and-acme]]). It must stay public.

The server lists `downloads/` too, the way someone turned it on once to share a file:

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/static;

    location /downloads/ {
        autoindex on;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/.env)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /.env /.git/config /config.php.bak '/index.html~' /backup.sql /downloads/ /.well-known/acme-challenge/token1; do printf '%-36s %s\n' "$p" "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' "http://static.example.test$p")"; done; curl -sS -m 10 http://static.example.test/downloads/ | grep -o 'href="[^"]*"'
/.env                                200
/.git/config                         200
/config.php.bak                      200
/index.html~                         200
/backup.sql                          200
/downloads/                          200
/.well-known/acme-challenge/token1   200
href="../"
href="customers.csv.old"
href="prices.txt"
```
<!-- capture: seven 200s, and the listing's three links -->

Everything is served, and the listing hands out a name nobody would have guessed. Scanners request `/.git/config`, `/.env` and common backup names on every site they find, so "nobody knows it is there" lasts minutes.

The fix keeps these files out of the web root in the first place: deploy from a build folder or an archive, never from a working copy. nginx adds a second line, in three locations:

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/static;

    location ^~ /.well-known/ {
    }
    location ~ /\. {
        deny all;
    }
    location ~ (~|\.(bak|old|orig|save|swp|sql))$ {
        deny all;
    }
    location /downloads/ {
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/.env)" = 403 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /.env /.git/config /config.php.bak '/index.html~' /backup.sql /downloads/ /downloads/customers.csv.old /downloads/prices.txt /.well-known/acme-challenge/token1; do printf '%-36s %s\n' "$p" "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' "http://static.example.test$p")"; done
/.env                                403
/.git/config                         403
/config.php.bak                      403
/index.html~                         403
/backup.sql                          403
/downloads/                          403
/downloads/customers.csv.old         403
/downloads/prices.txt                200
/.well-known/acme-challenge/token1   200
```
<!-- capture: 403 for the hidden, backup and listing requests, 200 for prices.txt and the challenge token -->

- **`location ~ /\. { deny all; }`**: any path with a segment that starts with a dot, `/.env`, `/.git/config`, `/sub/.htpasswd`. `\.` is a literal dot; the `/` before it makes it the start of a segment, so `/config.php` is not caught.
- **`location ^~ /.well-known/ { }`**: [RFC 8615](https://www.rfc-editor.org/rfc/rfc8615) puts public, standard files under `/.well-known/`: ACME challenges, `security.txt`, `openid-configuration`. `^~` keeps the dotfile regex from ever seeing them.
- **`location ~ (~|\.(bak|old|orig|save|swp|sql))$ { deny all; }`**: names that end in `~` or in a backup or dump extension. `$` anchors it to the end of the path; without it, `/backup.sqlite-guide.html` would be refused too.
- **`location /downloads/ { }`**: the same folder without `autoindex`, which is off by default. A folder with no index file now answers 403, logged as `directory index of ... is forbidden`. The files in it are still served, so the folder must hold only what may be published.
- **`deny all` answers 403**, which confirms the file exists. `return 404;` in place of `deny all;` hides even that. `return` alone in a location is fine; it is pairing `return` with `allow` or `deny` that skips them, because `return` runs first ([[access-control-and-auth]]).

## Fixed elsewhere in the course

Three more classics have lessons of their own; here is what to check on any server:

- **The PHP hole** ([[fastcgi-uwsgi-and-scgi]]): `location ~ \.php$ { fastcgi_pass ...; }` with no check that the script exists lets `/uploads/avatar.jpg/x.php` run an uploaded image as PHP, through PHP's `cgi.fix_pathinfo`. `try_files $uri =404;` (or `$fastcgi_script_name`) in the location closes it at nginx, `cgi.fix_pathinfo=0` and `security.limit_extensions` at PHP. The wiki calls it "Passing Uncontrolled Requests to PHP".
- **`add_header` inheritance** ([[headers-and-cors]]): a location with one `add_header` of its own drops every header it would have inherited, the security headers with them. `add_header_inherit merge;` (1.29.3) changes that. The next lesson comes back to headers.
- **`merge_slashes`** ([[servers-and-locations]]): on by default, it turns `//` into `/` before the location is chosen. Turned off, `//internal/` is not under `location /internal/`, and access rules written for the single-slash form are skipped. Detectify found 33 configurations with it off. It is read from the default server of the address, so it is set there.

```mistakes
- **A prefix location without its slash in front of an alias with one.** `location /static` plus `alias .../static/;` reads the folder above through `/static../`.
- **Protecting a prefix with a plain prefix location while regex locations exist.** Any regex that matches a file type takes those files away from the rules; write `location ^~ /private/`.
- **Regular expressions without anchors.** `~ /health` matches `/internal/health-report.txt`, and `~ \.js` matches `.json`. Use `=`, or `^` and `$`.
- **`root` only inside locations.** Unmatched URIs fall back to the build's `html` folder; set it in the server.
- **A server `root` wider than the site.** `/etc/nginx` publishes the configuration, `/` publishes the machine.
- **Deploying a working copy.** `.git`, `.env` and editor backups come with it; deny them in nginx and keep them out of the root.
- **A dotfile rule that also catches `/.well-known/`.** ACME renewals then fail; exempt it with `^~`.
- **`autoindex on` on a folder that ever holds something private.** Names are published as soon as the files are there.
```

## Practice

```quiz
id: mp-alias
question: "`location /media { alias /srv/site/media/; }`. Which file does `/media../config.yml` read?"
options:
  - "`/srv/site/media/config.yml`"
  - text: "`/srv/site/config.yml`: alias swaps `/media` for the path, which gives `/srv/site/media/../config.yml`"
    correct: true
  - "None: nginx removes `..` from every URI"
  - "`/srv/config.yml`"
explain: "`media..` is not a `..` segment, so normalization keeps it, and the kernel resolves `media/..` to the parent folder."
```

```quiz
id: mp-alias-fix
question: "Which configurations close the alias traversal for `/media`? Choose all that apply."
options:
  - text: "`location /media/ { alias /srv/site/media/; }`"
    correct: true
  - text: "`location /media/ { root /srv/site; }`"
    correct: true
  - "`location /media { alias /srv/site/media; }`"
  - "`location /media { alias /srv/site/media/; disable_symlinks on; }`"
explain: "The location and alias must end in `/` together; `root` avoids the swap entirely. Without slashes, `/media_old/` still reaches a sibling folder, and symlink checks have nothing to do with `..`."
```

```quiz
id: mp-regex-order
question: "`location /private/ { deny all; }` and `location ~* \\.pdf$ { }`. Who can download `/private/report.pdf`?"
options:
  - "Nobody: the longer prefix wins"
  - text: "Everybody: the regex matches, and a matching regex wins over the remembered prefix"
    correct: true
  - "Only clients that `allow` lists"
  - "nginx refuses the configuration as ambiguous"
explain: "nginx remembers the longest prefix, then tries the regexes in order; the first match serves. `^~ /private/` skips the regexes."
```

```quiz
id: mp-anchor
question: "Which location matches only the URI `/status`?"
options:
  - "`location ~ /status`"
  - "`location ~ ^/status`"
  - text: "`location = /status`"
    correct: true
  - "`location /status`"
explain: "`= /status` is an exact match. `~ /status` matches anywhere, `^/status` also matches `/status-old`, and the prefix matches `/statusreport`."
```

```quiz
id: mp-root
question: "A server has no `root`, and every location sets its own. Where does nginx.org's nginx look for a URI that no location matches?"
options:
  - "Nowhere: it answers 404 without opening anything"
  - text: "In `/etc/nginx/html`, the default `root html` under the build's prefix"
    correct: true
  - "In the root of the last location in the file"
  - "In `/usr/share/nginx/html`"
explain: "The default is `root html;`, relative to the prefix, `/etc/nginx` on nginx.org's package; the error log names the path it tried."
```

```quiz
id: mp-dotfiles
question: "A site adds `location ~ /\\. { deny all; }`. What else does it need so Let's Encrypt renewals over HTTP-01 keep working?"
options:
  - "Nothing: the challenge files have no dot in their names"
  - text: "`location ^~ /.well-known/ { }`, so the dotfile regex is never tried for those paths"
    correct: true
  - "`location /.well-known/ { allow all; }`"
  - "`autoindex on` in `/.well-known/acme-challenge/`"
explain: "The path `/.well-known/` contains `/.`. A plain prefix loses to the regex; `^~` stops the regex search."
```

```task
id: mp-store-task
title: Close three holes in a store
goal: |
  The setup wrote `/etc/nginx/conf.d/store.conf` for `example.test`, serving `/home/learner/lab/task-mp/public`, with `/assets` from `/home/learner/lab/task-mp/assets`. It has three holes:

  - `/assets../site.ini` reads the settings file next to the assets folder;
  - `/.env` and `/index.html.bak` are served;
  - `/files/` lists its folder.

  Close all three: `/assets../site.ini`, `/.env` and `/index.html.bak` must answer 403 or 404, `/files/` must not list anything (403 or 404), while `/`, `/assets/app.css`, `/files/report.txt` and the ACME challenge file `/.well-known/acme-challenge/t1` still answer 200. Keep the server in `store.conf`, test, and reload.
hints:
  - "The alias needs a location that ends in `/` like the alias, or use `root /home/learner/lab/task-mp;` in `location /assets/`."
  - "`location ~ /\\. { deny all; }` denies dotfiles; `location ^~ /.well-known/ { }` keeps the challenge open."
  - "A regex such as `~ \\.(bak|old|sql)$` with `deny all;` catches backups. Remove `autoindex on;`."
setup: |
  mkdir -p /home/learner/lab/task-mp/public/files /home/learner/lab/task-mp/assets /home/learner/lab/task-mp/public/.well-known/acme-challenge
  printf 'store\n' > /home/learner/lab/task-mp/public/index.html
  printf 'old store\n' > /home/learner/lab/task-mp/public/index.html.bak
  printf 'DB_PASSWORD=lab-only\n' > /home/learner/lab/task-mp/public/.env
  printf 'q3 report\n' > /home/learner/lab/task-mp/public/files/report.txt
  printf 'challenge-ok\n' > /home/learner/lab/task-mp/public/.well-known/acme-challenge/t1
  printf 'body { margin: 0; }\n' > /home/learner/lab/task-mp/assets/app.css
  printf 'db_password = lab-only\n' > /home/learner/lab/task-mp/site.ini
  sudo tee /etc/nginx/conf.d/store.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name example.test;
      root /home/learner/lab/task-mp/public;

      location /assets {
          alias /home/learner/lab/task-mp/assets/;
      }
      location /files/ {
          autoindex on;
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: The store still answers
    run: curl -sS -m 10 http://example.test/ 2>&1
    expect: "store"
    within: 30
  - name: The assets still load
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://example.test/assets/app.css 2>&1
    expect: "200"
    within: 30
  - name: The alias no longer climbs to site.ini
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://example.test/assets../site.ini 2>&1
    match: "^(403|404)$"
    within: 30
  - name: The dotfile is refused
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://example.test/.env 2>&1
    match: "^(403|404)$"
    within: 30
  - name: The backup file is refused
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://example.test/index.html.bak 2>&1
    match: "^(403|404)$"
    within: 30
  - name: The folder is no longer listed
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://example.test/files/ 2>&1
    match: "^(403|404)$"
    within: 30
  - name: The report itself is still served
    run: curl -sS -m 10 http://example.test/files/report.txt 2>&1
    expect: "q3 report"
  - name: The ACME challenge still answers
    run: curl -sS -m 10 http://example.test/.well-known/acme-challenge/t1 2>&1
    expect: "challenge-ok"
solution: |
  sudo tee /etc/nginx/conf.d/store.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name example.test;
      root /home/learner/lab/task-mp/public;

      location ^~ /.well-known/ {
      }
      location ~ /\. {
          deny all;
      }
      location ~ (~|\.(bak|old|orig|save|swp|sql))$ {
          deny all;
      }
      location /assets/ {
          alias /home/learner/lab/task-mp/assets/;
      }
      location /files/ {
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
