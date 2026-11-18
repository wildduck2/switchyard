---
id: virtual-hosts-and-sections
title: "Virtual hosts, sections and merging"
summary: "An Apache site is a VirtualHost with a ServerName, as an nginx site is a server with a server_name, and an unknown name falls to the first one, as it falls to nginx's default server. Inside, the two part ways: Apache attaches settings to folders on the disk, to file names and to URL paths, and merges every section that matches a request in a fixed order, where nginx picks exactly one location. Build the same static site on both, with a custom 404 page, a redirect and a security header, and compare them by status, headers and body, minding which responses each server adds a header to."
minutes: 40
objectives:
  - "Write name-based virtual hosts with ServerName and ServerAlias, and say which one answers an unknown name"
  - "Grant a DocumentRoot outside /var/www, and read the AH01630 error that says you did not"
  - "List the order in which Directory, DirectoryMatch, Files, Location and If sections merge, against nginx's choice of one location"
  - "Serve a custom 404 page with ErrorDocument and error_page, and a redirect with Redirect and return"
  - "Say which responses Header set, Header always set, add_header and add_header always reach"
  - "Build the same static site on Apache and nginx and compare them with curl"
sources:
  - title: "Apache HTTP Server: name-based virtual hosts"
    url: https://httpd.apache.org/docs/2.4/vhosts/name-based.html
  - title: "Apache HTTP Server: configuration sections (how sections are merged)"
    url: https://httpd.apache.org/docs/2.4/sections.html
  - title: "Apache HTTP Server: core (VirtualHost, ServerName, DocumentRoot, Directory, ErrorDocument, If)"
    url: https://httpd.apache.org/docs/2.4/mod/core.html
  - title: "Apache HTTP Server: mod_alias (Redirect, RedirectMatch)"
    url: https://httpd.apache.org/docs/2.4/mod/mod_alias.html
  - title: "Apache HTTP Server: mod_headers"
    url: https://httpd.apache.org/docs/2.4/mod/mod_headers.html
  - title: "nginx: ngx_http_headers_module (add_header, add_header_inherit)"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html
  - title: "nginx: error_page"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#error_page
---

## Two sites on one port

Start Apache on the lab port:

```sh runnable
sudo sed -i 's/^Listen 80$/Listen 8180/' /etc/apache2/ports.conf
sudo sed -i 's/<VirtualHost \*:80>/<VirtualHost *:8180>/' /etc/apache2/sites-available/000-default.conf
echo 'ServerName localhost' | sudo tee /etc/apache2/conf-available/servername.conf > /dev/null
sudo a2enconf -q servername
nlab start apache /etc/apache2/apache2.conf
```

A site in Apache is a **`<VirtualHost addr:port>`** section. The address and port say which connections it may take, and must match a `Listen`; `*:8180` means any address on port 8180. Inside, **`ServerName`** is the site's main name and **`ServerAlias`** adds others, wildcards allowed. [Name-based virtual hosts](https://httpd.apache.org/docs/2.4/vhosts/name-based.html) are chosen the way nginx chooses a `server` ([[servers-and-locations]]): first the best match on address and port, then the request's `Host` against each site's `ServerName` and `ServerAlias`. "If no matching ServerName or ServerAlias is found in the set of virtual hosts containing the most specific matching IP address and port combination, then the first listed virtual host that matches that will be used." That first site is Apache's default server, and Debian names the default site `000-default.conf` so it sorts first. nginx's default is the first `server` for the port unless one says `default_server`.

One difference: Apache takes the first site whose name or alias matches, in the order the files were read, and a wildcard alias in an early file wins over an exact name in a later one. nginx ranks exact names over wildcards over regular expressions, whatever the order. The docs' advice is short: "It is best to always explicitly list a ServerName in every name-based virtual host."

Make a site for `example.test` and `www.example.test`, its files in `~/lab/site`:

```sh runnable
mkdir -p ~/lab/site/private
echo 'Home of example.test' > ~/lab/site/index.html
echo 'The new page' > ~/lab/site/new.html
echo 'Sorry, no such page' > ~/lab/site/404.html
echo 'Secret' > ~/lab/site/private/secret.html
echo 'Open to all' > ~/lab/site/private/open.html
sudo tee /etc/apache2/sites-available/site.conf > /dev/null <<'EOF'
<VirtualHost *:8180>
    ServerName example.test
    ServerAlias www.example.test
    DocumentRoot /home/learner/lab/site
</VirtualHost>
EOF
sudo a2ensite -q site
sudo apache2ctl configtest && kill -USR1 "$(cat /var/lib/nlab/run/apache/apache2.pid)"
```

**`DocumentRoot`** is nginx's `root`: the folder URL paths map into, written without a trailing slash. Ask `apache2ctl -S` what Apache now has on the port:

```console runnable
$ sudo apache2ctl -S 2>&1 | head -n 5
VirtualHost configuration:
*:8180                 is a NameVirtualHost
         default server localhost (/etc/apache2/sites-enabled/000-default.conf:1)
         port 8180 namevhost localhost (/etc/apache2/sites-enabled/000-default.conf:1)
         port 8180 namevhost example.test (/etc/apache2/sites-enabled/site.conf:1)
```
<!-- capture: -S lists the default server and both name-based sites, the alias may follow on its own line -->

`is a NameVirtualHost` says several sites share `*:8180` and are told apart by name; **`default server`** is the one an unknown name gets; each **`namevhost`** line is a site with its file and line. The default site has no `ServerName` of its own and inherits the global one, `localhost`.

## The folder must be granted

Ask the new site for its home page:

```console runnable
$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://example.test:8180/ 2>/dev/null | grep -q 403 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test:8180/
403
$ tail -n 1 /var/lib/nlab/log/apache/error.log
[Wed Nov 18 10:20:31.902117 2026] [authz_core:error] [pid 4412:tid 4440] [client 127.0.0.1:51874] AH01630: client denied by server configuration: /home/learner/lab/site/
```
<!-- capture: 403, and the AH01630 line naming the folder; the PID, thread and client port vary -->

403 Forbidden, and the error log says why: **`AH01630: client denied by server configuration`**, from `authz_core`, the module that evaluates `Require`. `apache2.conf` refuses the whole disk with `<Directory />` and `Require all denied`, and grants back only `/usr/share` and `/var/www`. A document root anywhere else needs its own grant. nginx has no such layer: it serves whatever its `root` points at, if the worker's user can read it.

## Sections, and how they merge

Apache attaches settings to **sections**, and several kinds can match one request:

| Section | Matches | nginx's nearest |
| --- | --- | --- |
| `<Directory /path>`, `<DirectoryMatch regex>` | A folder on the disk and everything under it | nothing; nginx matches URIs, never disk paths |
| `<Files name>`, `<FilesMatch regex>` | A file name, in any folder | `location ~ regex` on the URI |
| `<Location /path>`, `<LocationMatch regex>` | The URL path | `location` |
| `<If "expression">` | Any expression on the request, at run time | `if` or a `map` |
| `<VirtualHost>` | The site | `server` |
| `<Proxy url>` | Proxied requests to that URL | the `location` with `proxy_pass` |

The difference that matters is what happens when several match. [Configuration sections](https://httpd.apache.org/docs/2.4/sections.html) gives the rule: Apache applies **all** of them, merging each into the result in a fixed order:

1. `<Directory>` (without regular expression) and `.htaccess` files, together, from the shortest path to the longest
2. `<DirectoryMatch>` and `<Directory ~ regex>`
3. `<Files>` and `<FilesMatch>`
4. `<Location>` and `<LocationMatch>`
5. `<If>`

Within groups 2 to 5, sections apply in the order they appear in the files. A site's sections merge after the main server's, so a `<VirtualHost>` can override the global ones, and only one site is ever used for a request. Later wins: a `Require` in a `<Location>` replaces one from a `<Directory>`, because Location comes later in the order.

nginx does not merge sibling blocks. For each request it chooses **one** `location` (an exact `=` match; else the first regular expression that matches, unless the longest matching prefix has `^~`; else that longest prefix), and the request gets that location's directives plus what it inherits from its `server` and `http` blocks. Two locations never combine. Even inheritance stops at the first level that sets something: an `add_header` in a location hides every `add_header` above it, the classic surprise from [[headers-and-cors]], unless `add_header_inherit merge;` (since 1.29.3) appends the parent's to the location's, which is what Apache does by default.

Grant the site, refuse a subfolder, and open one file in it again with a `<Location>`, then add the rest of the site: a 404 page, a redirect and a header. `Header` belongs to mod_headers, which Ubuntu does not enable, and a new module calls for a restart:

```sh runnable
sudo tee /etc/apache2/sites-available/site.conf > /dev/null <<'EOF'
<VirtualHost *:8180>
    ServerName example.test
    ServerAlias www.example.test
    DocumentRoot /home/learner/lab/site

    <Directory /home/learner/lab/site>
        Require all granted
    </Directory>
    <Directory /home/learner/lab/site/private>
        Require all denied
    </Directory>
    <Location "/private/open.html">
        Require all granted
    </Location>

    ErrorDocument 404 /404.html
    Redirect permanent /old /new.html
    Header always set X-Frame-Options "DENY"
</VirtualHost>
EOF
sudo a2enmod -q headers
sudo apache2ctl configtest && nlab start apache /etc/apache2/apache2.conf
```

- **`Require all granted`** in `<Directory /home/learner/lab/site>` grants the site's folder; **`Require all denied`** in the longer `<Directory .../private>` refuses the subfolder, since longer paths merge later.
- **`<Location "/private/open.html">`** with `Require all granted` merges after both and grants that one file back. The sections page warns against this direction too: "It is important to never use `<Location>` when trying to restrict access to objects in the filesystem", as many URLs can map to one file; use `<Directory>` and `<Files>` for files. Here it only shows the order.
- **`ErrorDocument 404 /404.html`**: answer a 404 with that page. A local path keeps the status 404; a full URL (`http://...`) turns the error into a redirect and loses the status, as nginx's `error_page` does with a URL.
- **`Redirect permanent /old /new.html`** ([mod_alias](https://httpd.apache.org/docs/2.4/mod/mod_alias.html)): answer `/old` with 301 and `Location` pointing at `/new.html`. Without `permanent` it would be a 302. A target that is a path gets the scheme and host added.
- **`Header always set X-Frame-Options "DENY"`** ([mod_headers](https://httpd.apache.org/docs/2.4/mod/mod_headers.html)): set that response header, `always` explained below.

The same site in nginx, beside it:

```sh runnable
sudo tee /etc/nginx/conf.d/site.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test www.example.test;
    root /home/learner/lab/site;

    error_page 404 /404.html;
    add_header X-Frame-Options "DENY" always;

    location = /old {
        return 301 /new.html;
    }
    location /private/ {
        deny all;
    }
    location = /private/open.html {
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

`location /private/` with `deny all` refuses the subfolder, and the exact `location = /private/open.html` wins for that one URI because exact matches are checked first; it is empty, so it serves the file with the server's `root`. One location per request, no merging, and the result is the same.

## The same site, compared

Ask both servers the same five paths:

```console runnable
$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://example.test/old 2>/dev/null | grep -q 301 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for b in http://example.test http://example.test:8180; do for p in / /missing /old /private/secret.html /private/open.html; do printf '%-25s %-21s ' "$b" "$p"; curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' "$b$p"; done; done
http://example.test       /                     200
http://example.test       /missing              404
http://example.test       /old                  301 http://example.test/new.html
http://example.test       /private/secret.html  403
http://example.test       /private/open.html    200
http://example.test:8180  /                     200
http://example.test:8180  /missing              404
http://example.test:8180  /old                  301 http://example.test:8180/new.html
http://example.test:8180  /private/secret.html  403
http://example.test:8180  /private/open.html    200
```

The first line waits for nginx's reload to take effect. Then `-w '%{http_code} %{redirect_url}\n'` prints the status and, for a redirect, the absolute URL curl would follow. Both build an absolute `Location` from the request's `Host`, Apache keeping the port 8180 the client used. Same statuses, same targets. The bodies of the 404 and the headers:

```console runnable
$ for b in http://example.test http://example.test:8180; do curl -sS -m 10 -D - "$b/missing" | tr -d '\r' | grep -iE '^(HTTP|x-frame-options|server)|Sorry'; done
HTTP/1.1 404 Not Found
Server: nginx/1.31.8
X-Frame-Options: DENY
Sorry, no such page
HTTP/1.1 404 Not Found
Server: Apache/2.4.66 (Ubuntu)
X-Frame-Options: DENY
Sorry, no such page
```
<!-- capture: both answer 404 with the custom page and X-Frame-Options; header order may differ -->

`tr -d '\r'` removes the carriage returns that end HTTP header lines, so `grep` patterns behave. One difference the paths above do not show: `Redirect` matches a **prefix**, whole segments at a time, so Apache sends `/old/page` to `/new.html/page`, while nginx's `location = /old` matches only `/old`:

```console runnable
$ for b in http://example.test http://example.test:8180; do curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' "$b/old/page"; done
404
301 http://example.test:8180/new.html/page
```

For an exact match, Apache has `RedirectMatch permanent "^/old$" "/new.html"`, with a regular expression.

## Which responses get the header

Both servers skip error responses unless told otherwise, but they draw the line in different places:

| Directive | 200 | A redirect the server makes itself | 404, 403, 500 |
| --- | --- | --- | --- |
| nginx `add_header X v;` | yes | yes (301, 302, 303, 307, 308) | no |
| nginx `add_header X v always;` | yes | yes | yes |
| Apache `Header set X v` | yes | no | no |
| Apache `Header always set X v` | yes | yes | yes |

nginx's [add_header](https://nginx.org/en/docs/http/ngx_http_headers_module.html) adds a field when "the response code equals 200, 201, 204, 206, 301, 302, 303, 304, 307, or 308", and with `always` (1.7.5) "regardless of the response code". Apache's `Header` has two tables: the default, `onsuccess`, and `always`, whose headers "are added to the response even on error, and persisted across internal redirects (for example, ErrorDocument handlers)". For a response Apache generates itself that is not a success, "such as a redirect", only the `always` table is used. So a plain `Header set` misses the 301 that nginx's plain `add_header` would cover; write `always` on both when a header must be on every answer.

The last kind of section, **`<If>`**, takes an expression evaluated per request, such as `<If "%{HTTP_HOST} == 'www.example.test'">`; it merges last and is the equivalent of an `if` or a `map` in nginx. Prefer a separate `<VirtualHost>` or `server` for a host test, as [[rewrites-and-redirects]] did.

```mistakes
- **A DocumentRoot outside `/var/www` with no `<Directory>` grant.** Every request answers 403 with `AH01630` in the error log.
- **Expecting the first matching `<Directory>` to win.** All matching sections merge, shortest path first and `<Location>` after `<Directory>`; the last one to set something wins.
- **Expecting nginx to merge locations as Apache merges sections.** nginx picks one location; inherited `add_header`s vanish once the location has its own, unless `add_header_inherit merge;`.
- **`Header set` for a header that must be on every response.** Apache's own redirects and errors get only `Header always set`.
- **Using `Redirect` for one exact path.** It matches a prefix; use `RedirectMatch` with `^...$`.
```

## Practice

```quiz
id: vh-default
question: "Apache has `000-default.conf` and `site.conf` on `*:8180`. A request for `Host: unknown.test` arrives. Which site answers?"
options:
  - "None; Apache answers 400"
  - text: "000-default, the first site listed for that address and port"
    correct: true
  - "site.conf, the newest"
  - "The one with the most aliases"
explain: "With no matching ServerName or ServerAlias, the first listed virtual host for the address and port answers, which is why Debian names the default site 000-default."
```

```quiz
id: vh-merge-order
question: "A file is refused by `<Directory /srv/site/private>` and granted by `<Location /private/open.html>`. What does a request for /private/open.html get?"
options:
  - "403: Directory sections always win"
  - text: "200: Location sections merge after Directory sections, so the grant wins"
    correct: true
  - "500: the sections conflict"
  - "It depends on which section comes first in the file"
explain: "Directory, then DirectoryMatch, then Files, then Location, then If. Order in the file matters only within one group."
```

```quiz
id: vh-nginx-one-location
question: "How does nginx combine `location /private/ { deny all; }` and `location = /private/open.html { }` for a request to /private/open.html?"
options:
  - "It merges both, so the request is denied"
  - text: "It does not combine them: the exact match is chosen and only its settings, plus what it inherits from server and http, apply"
    correct: true
  - "It applies them in file order"
  - "It refuses to start"
explain: "nginx chooses one location per request; Apache merges every matching section."
```

```quiz
id: vh-header-redirect
question: "Which of these puts a header on the 301 that `Redirect permanent /old /new.html` produces?"
options:
  - "Header set X-Frame-Options DENY"
  - text: "Header always set X-Frame-Options DENY"
    correct: true
  - "Header onsuccess set X-Frame-Options DENY"
  - "None; redirects cannot carry headers"
explain: "A redirect Apache makes itself is not a success, so only the always table applies. nginx's plain add_header would cover a 301; Apache's plain Header does not."
```

```quiz
id: vh-redirect-prefix
question: "Apache has `Redirect permanent /old /new.html`. What does a request for /old/page get?"
options:
  - "404"
  - text: "301 to /new.html/page, because Redirect matches a prefix of whole segments"
    correct: true
  - "301 to /new.html"
  - "200"
explain: "Use RedirectMatch with ^/old$ for exactly /old, which is what nginx's location = /old does."
```

```task
id: vh-same-site
title: The same shop on both servers
goal: |
  The setup left a small site in `/home/learner/lab/shop` (`index.html`, `offers.html` and `404.html`) and started Apache on 8180. Serve it for `shop.example.test` on **both** servers, nginx on port 80 and Apache on port 8180, so that on each:

  - the home page is the site's `index.html`;
  - a missing page answers 404 with the body of `404.html`;
  - `/sale` answers 301 to `/offers.html`;
  - every response, the 404 and the 301 included, carries `X-Content-Type-Options: nosniff`.

  Write Apache's site as `/etc/apache2/sites-available/shop.conf` and nginx's as `/etc/nginx/conf.d/shop.conf`.
hints:
  - "Apache: `ErrorDocument 404 /404.html`, `Redirect permanent /sale /offers.html`, `Header always set X-Content-Type-Options \"nosniff\"`, and a `<Directory>` grant. `Header` needs `sudo a2enmod headers` and a restart."
  - "nginx: `error_page 404 /404.html;`, `location = /sale { return 301 /offers.html; }` and `add_header X-Content-Type-Options \"nosniff\" always;`."
setup: |
  mkdir -p /home/learner/lab/shop
  echo 'Welcome to the shop' > /home/learner/lab/shop/index.html
  echo 'This week only' > /home/learner/lab/shop/offers.html
  echo 'No such product' > /home/learner/lab/shop/404.html
  @include shared/apache-on-8180.sh
checks:
  - name: The home page is the same on both
    run: |
      a=$(curl -sS -m 10 http://shop.example.test/ 2>&1); b=$(curl -sS -m 10 http://shop.example.test:8180/ 2>&1); if [ "$a" = "Welcome to the shop" ] && [ "$a" = "$b" ]; then echo same; else echo "nginx [$a] apache [$b]"; fi
    expect: same
    within: 30
  - name: Both answer a missing page with 404 and the shop's page
    run: |
      for b in http://shop.example.test http://shop.example.test:8180; do printf '%s %s|' "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' "$b/nothing" 2>&1)" "$(curl -sS -m 10 "$b/nothing" 2>&1 | head -c 100)"; done; echo
    expect: "404 No such product|404 No such product|"
    within: 30
  - name: Both redirect /sale permanently to /offers.html
    run: |
      for b in http://shop.example.test http://shop.example.test:8180; do curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}|' "$b/sale" 2>&1; done; echo
    match: '301 http://shop\.example\.test/offers\.html\|301 http://shop\.example\.test:8180/offers\.html\|'
    within: 30
  - name: Both send nosniff on the 404 and on the 301
    run: |
      for b in http://shop.example.test http://shop.example.test:8180; do for p in /nothing /sale; do curl -sS -m 10 -o /dev/null -D - "$b$p" 2>&1 | tr -d '\r' | grep -ci '^x-content-type-options: nosniff$'; done; done | tr '\n' ' '
    expect: 1 1 1 1
    within: 30
solution: |
  sudo tee /etc/apache2/sites-available/shop.conf > /dev/null <<'EOF'
  <VirtualHost *:8180>
      ServerName shop.example.test
      DocumentRoot /home/learner/lab/shop
      <Directory /home/learner/lab/shop>
          Require all granted
      </Directory>
      ErrorDocument 404 /404.html
      Redirect permanent /sale /offers.html
      Header always set X-Content-Type-Options "nosniff"
  </VirtualHost>
  EOF
  sudo a2enmod headers
  sudo a2ensite shop
  sudo apache2ctl configtest && nlab start apache /etc/apache2/apache2.conf
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      root /home/learner/lab/shop;

      error_page 404 /404.html;
      add_header X-Content-Type-Options "nosniff" always;

      location = /sale {
          return 301 /offers.html;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
