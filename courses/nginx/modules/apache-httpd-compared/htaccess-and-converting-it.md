---
id: htaccess-and-converting-it
title: ".htaccess files and converting them"
summary: "Apache reads a .htaccess file in every folder a request passes through, on every request, so a site's owner can change rules without root and without a restart. Turn them on with AllowOverride, watch a change and a typo take effect on the next request while configtest still says Syntax OK, see a parent folder's file apply below it, and narrow what the files may say with AllowOverrideList. Then do what Apache's own docs advise and nginx requires: move the rules into the configuration, where a front controller is one FallbackResource line on Apache and one try_files line on nginx, and convert the classic WordPress rules."
minutes: 40
objectives:
  - "Turn .htaccess files on for a folder with AllowOverride, and say which category allows which directives"
  - "Show that a .htaccess change, or a mistake in one, takes effect on the next request, and that configtest does not read them"
  - "Explain what per-directory files cost on every request, and why nginx has none"
  - "Narrow .htaccess files to named directives with AllowOverrideList"
  - "Move .htaccess rules into a Directory section or the virtual host, minding what REQUEST_FILENAME holds in each"
  - "Convert a front controller and the WordPress rules to FallbackResource and to try_files"
sources:
  - title: "Apache HTTP Server: .htaccess files"
    url: https://httpd.apache.org/docs/2.4/howto/htaccess.html
  - title: "Apache HTTP Server: core (AllowOverride, AllowOverrideList, AccessFileName)"
    url: https://httpd.apache.org/docs/2.4/mod/core.html
  - title: "Apache HTTP Server: performance tuning (AllowOverride)"
    url: https://httpd.apache.org/docs/2.4/misc/perf-tuning.html
  - title: "Apache HTTP Server: mod_rewrite"
    url: https://httpd.apache.org/docs/2.4/mod/mod_rewrite.html
  - title: "Apache HTTP Server: mod_dir (FallbackResource)"
    url: https://httpd.apache.org/docs/2.4/mod/mod_dir.html
  - title: "WordPress: Apache HTTPD / .htaccess"
    url: https://developer.wordpress.org/advanced-administration/server/web-server/httpd/
  - title: "WordPress: Nginx"
    url: https://developer.wordpress.org/advanced-administration/server/web-server/nginx/
  - title: "nginx: try_files"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#try_files
---

## Configuration in the content folders

Start Apache on the lab port:

```sh runnable
sudo sed -i 's/^Listen 80$/Listen 8180/' /etc/apache2/ports.conf
sudo sed -i 's/<VirtualHost \*:80>/<VirtualHost *:8180>/' /etc/apache2/sites-available/000-default.conf
echo 'ServerName localhost' | sudo tee /etc/apache2/conf-available/servername.conf > /dev/null
sudo a2enconf -q servername
nlab start apache /etc/apache2/apache2.conf
```

[.htaccess files](https://httpd.apache.org/docs/2.4/howto/htaccess.html), "distributed configuration files", "provide a way to make configuration changes on a per-directory basis. A file, containing one or more configuration directives, is placed in a particular document directory, and the directives apply to that directory, and all subdirectories thereof." The name comes from `AccessFileName .htaccess` in `apache2.conf`, and the same file refuses to serve anything whose name starts with `.ht`. They exist for shared hosting: a customer who may write files into their folder, but may not edit the server's configuration or restart it, can still set redirects, rewrites, headers and passwords. That is also why so many applications ship one.

Whether Apache reads them is set per folder by **`AllowOverride`** in the main configuration. Its default is `None`, and Debian's `<Directory />` says `AllowOverride None` too, so out of the box no `.htaccess` file is read. Make a site whose files live under `~/lab/www` and allow them from `~/lab` down:

```sh runnable
mkdir -p ~/lab/www/docs/guide
echo 'Front page of www.example.test' > ~/lab/www/index.html
echo 'body { color: navy; }' > ~/lab/www/app.css
echo 'The guide' > ~/lab/www/docs/guide/index.html
sudo tee /etc/apache2/sites-available/www.conf > /dev/null <<'EOF'
<VirtualHost *:8180>
    ServerName www.example.test
    DocumentRoot /home/learner/lab/www
    <Directory /home/learner/lab>
        AllowOverride All
    </Directory>
    <Directory /home/learner/lab/www>
        Require all granted
    </Directory>
</VirtualHost>
EOF
sudo a2ensite -q www
sudo a2enmod -q rewrite headers
sudo apache2ctl configtest && nlab start apache /etc/apache2/apache2.conf
```

- **`AllowOverride All`** in `<Directory /home/learner/lab>`: any directive that may appear in a `.htaccess` file is honoured there, in `~/lab` and below. The longer `<Directory .../www>` does not set it, so it inherits `All`.
- **`a2enmod -q rewrite headers`** turns on mod_rewrite and mod_headers, whose directives the files below use. New modules need a full restart, which `nlab start` does.

## Read on every request

Put one line in the site's folder, ask, change it, and ask again:

```console runnable
$ echo 'Header always set X-Htaccess "first"' > ~/lab/www/.htaccess
$ curl -sS -m 10 -o /dev/null -D - http://www.example.test:8180/ | tr -d '\r' | grep -i '^x-htaccess'
X-Htaccess: first
$ echo 'Header always set X-Htaccess "second"' > ~/lab/www/.htaccess
$ curl -sS -m 10 -o /dev/null -D - http://www.example.test:8180/ | tr -d '\r' | grep -i '^x-htaccess'
X-Htaccess: second
```

No `configtest`, no signal: the second request already had the new value. Apache opens and parses the `.htaccess` files on the request's path **for every request**. That is the whole appeal, and the whole cost. A mistake takes effect just as fast:

```console runnable
$ echo 'Bogus on' >> ~/lab/www/.htaccess
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://www.example.test:8180/
500
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://www.example.test:8180/docs/guide/
500
$ tail -n 1 /var/lib/nlab/log/apache/error.log
[Wed Nov 18 11:02:13.447120 2026] [core:alert] [pid 5120:tid 5151] [client 127.0.0.1:40122] /home/learner/lab/www/.htaccess: Invalid command 'Bogus', perhaps misspelled or defined by a module not included in the server configuration
$ sudo apache2ctl configtest
Syntax OK
```
<!-- capture: 500 for both paths, the core:alert line naming the file and the command, and Syntax OK from configtest; PIDs, thread and port vary -->

One unknown word answers 500 Internal Server Error for that folder and every folder under it, until someone notices. The error log names the file and the command, at level `alert`; the client sees only the 500. And `apache2ctl configtest` says `Syntax OK`, because it reads the server's configuration, not the files in content folders. nginx has nothing that takes effect without a reload, and `nginx -t` checks everything a reload would read, so a typo stops at the test and the old configuration keeps serving.

Put the file back to one good line:

```sh runnable
echo 'Header always set X-Htaccess "second"' > ~/lab/www/.htaccess
```

## Every folder on the way

The files apply to "that directory, and all subdirectories", and Apache looks for one in every folder it walks through where `AllowOverride` allows it. Add one in `~/lab`, above the document root, and ask for a page two folders down:

```console runnable
$ echo 'Header always set X-Parent "lab"' > ~/lab/.htaccess
$ curl -sS -m 10 -o /dev/null -D - http://www.example.test:8180/docs/guide/ | tr -d '\r' | grep -i '^x-'
X-Parent: lab
X-Htaccess: second
$ rm ~/lab/.htaccess
```
<!-- capture: both headers on the response; their order may differ -->

A file outside the document root, in a folder no URL reaches, changed the answer, because `AllowOverride All` started at `~/lab`. For this request Apache tried four files: `/home/learner/lab/.htaccess`, `.../www/.htaccess`, `.../www/docs/.htaccess` and `.../www/docs/guide/.htaccess`, two of which exist. `/`, `/home` and `/home/learner` were skipped, as `AllowOverride None` covers them. The `Header` lines of both files apply, because mod_headers adds a folder's lines to its parent's; mod_rewrite does the opposite, and by default a folder's rules replace its parent's.

## What that costs

The [.htaccess guide](https://httpd.apache.org/docs/2.4/howto/htaccess.html) is plain about it: "When AllowOverride is set to allow the use of .htaccess files, httpd will look in every directory for .htaccess files. Thus, permitting .htaccess files causes a performance hit, whether or not you actually even use them! Also, the .htaccess file is loaded every time a document is requested." For a file four folders down, "there are 4 additional file-system accesses, even if none of those files are present." And "In .htaccess context, regular expressions are recompiled on every request, whereas in the main server configuration they are compiled once and cached." [Performance tuning](https://httpd.apache.org/docs/2.4/misc/perf-tuning.html) concludes: "For highest performance use AllowOverride None everywhere in your filesystem."

On a fast disk with warm caches the lookups cost microseconds; on a busy server, a deep tree or a network filesystem they add up, and the regular expressions of a long rewrite file are compiled again for every image and every stylesheet. The guide's first advice is not about speed, though: "If you have access to the main server configuration file, you should put all of your configuration there instead of in .htaccess files."

nginx made the choice for you. [WordPress's nginx page](https://developer.wordpress.org/advanced-administration/server/web-server/nginx/): "With Nginx there is no directory-level configuration file like Apache's .htaccess or IIS's web.config files." Everything nginx does is in files it reads at start and on reload; changing them takes someone allowed to reload; and nothing is read per request but the files it serves. A shared host whose customers edit their own rules cannot offer that on plain nginx, which is one reason Apache, or nginx in front of Apache, still runs much shared hosting.

## Narrowing what the files may say

`AllowOverride` takes categories instead of `All`. From [core](https://httpd.apache.org/docs/2.4/mod/core.html), each directive's documentation names the category that allows it in `.htaccess`:

| Category | Allows, for example |
| --- | --- |
| `AuthConfig` | `AuthType`, `AuthName`, `AuthUserFile`, `Require` |
| `FileInfo` | `Header`, `ErrorDocument`, `Redirect`, `RewriteEngine`, `RewriteCond`, `RewriteRule`, `SetEnvIf` |
| `Indexes` | `DirectoryIndex`, `IndexOptions` |
| `Limit` | the old access directives `Allow`, `Deny`, `Order` |
| `Options[=...]` | `Options`, optionally only the named options |
| `Nonfatal=...` | turns some errors into warnings instead of a 500 |

**`AllowOverrideList`** names single directives instead, with `AllowOverride None`: "any directive not explicitly listed will cause a server error if encountered in a .htaccess file". Try the guide's own example, which allows redirects and rewrites but nothing else:

```sh runnable
sudo tee /etc/apache2/sites-available/www.conf > /dev/null <<'EOF'
<VirtualHost *:8180>
    ServerName www.example.test
    DocumentRoot /home/learner/lab/www
    <Directory /home/learner/lab>
        AllowOverride None
        AllowOverrideList Redirect RedirectMatch RewriteEngine RewriteRule RewriteCond
    </Directory>
    <Directory /home/learner/lab/www>
        Require all granted
    </Directory>
</VirtualHost>
EOF
sudo apache2ctl configtest && kill -USR1 "$(cat /var/lib/nlab/run/apache/apache2.pid)"
```

```console runnable
$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test:8180/ 2>/dev/null | grep -q 500 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://www.example.test:8180/
500
$ tail -n 1 /var/lib/nlab/log/apache/error.log
[Wed Nov 18 11:04:40.019372 2026] [core:alert] [pid 5302:tid 5330] [client 127.0.0.1:40188] /home/learner/lab/www/.htaccess: Header not allowed here
```
<!-- capture: 500 and "Header not allowed here" -->

The loop waits for the graceful restart to show. The `Header` line is not on the list, so the folder answers 500 with **`Header not allowed here`**. The same message appears when a directive's category is missing from `AllowOverride`. A host can give customers redirects and rewrites and keep headers, passwords and options to itself.

## A front controller, then moved

Most `.htaccess` files today come with an application and end in its **front controller**: every path that is not a real file goes to one script, which routes it. Here the front page plays the script, as a single-page application's `index.html` does. Allow `FileInfo`, write the rules, and add the marker line again:

```sh runnable
sudo sed -i 's/^        AllowOverride None$/        AllowOverride FileInfo/; /AllowOverrideList/d' /etc/apache2/sites-available/www.conf
sudo apache2ctl configtest && kill -USR1 "$(cat /var/lib/nlab/run/apache/apache2.pid)"
tee ~/lab/www/.htaccess > /dev/null <<'EOF'
Header always set X-Htaccess "read"
RewriteEngine On
RewriteCond %{REQUEST_FILENAME} -f [OR]
RewriteCond %{REQUEST_FILENAME} -d
RewriteRule ^ - [L]
RewriteRule ^ /index.html [L]
EOF
```

The `sed` turns the `AllowOverride None` line into `AllowOverride FileInfo` and deletes the `AllowOverrideList` line. The rules, from [mod_rewrite](https://httpd.apache.org/docs/2.4/mod/mod_rewrite.html):

- **`RewriteEngine On`** turns rewriting on for this folder.
- **`RewriteCond %{REQUEST_FILENAME} -f [OR]`**: the condition holds if the file the request maps to "exists, and is a regular file". `[OR]` joins it to the next condition "with a local OR instead of the implicit AND".
- **`RewriteCond %{REQUEST_FILENAME} -d`**: or it "exists, and is a directory".
- **`RewriteRule ^ - [L]`**: when either holds, match anything (`^`), substitute nothing (a dash means "no substitution should be performed") and stop (`[L]`): real files and folders are served as they are.
- **`RewriteRule ^ /index.html [L]`**: everything else becomes `/index.html`. In a folder's rules, a new path causes an internal redirect and a second pass, where `/index.html` is a real file and the first rule stops it.

Applications usually write the first half the other way round, `RewriteCond %{REQUEST_FILENAME} !-f`, "not a file"; the result is the same.

```console runnable
$ i=0; until curl -sS -m 10 http://www.example.test:8180/reports/2026 2>/dev/null | grep -q Front || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for p in / /app.css /reports/2026; do printf '%-14s ' "$p"; curl -sS -m 10 "http://www.example.test:8180$p"; done
/              Front page of www.example.test
/app.css       body { color: navy; }
/reports/2026  Front page of www.example.test
```

The file is served as itself, and a path with no file behind it gets the front page with status 200. Now move the rules out of the folder. The simplest move is into the `<Directory>` section, as they are, since a `<Directory>` is a per-directory context like `.htaccess` and the patterns mean the same; only now they are read once:

```apache
<Directory /home/learner/lab/www>
    Require all granted
    AllowOverride None
    RewriteEngine On
    RewriteCond %{REQUEST_FILENAME} -f [OR]
    RewriteCond %{REQUEST_FILENAME} -d
    RewriteRule ^ - [L]
    RewriteRule ^ /index.html [L]
</Directory>
```

Moved up to the `<VirtualHost>` itself, the same rules change meaning. In the virtual host, "The Pattern will initially be matched against the part of the URL after the hostname and port", with its leading slash, and the request is not yet mapped to a file, so `REQUEST_FILENAME` holds "the same value as REQUEST_URI". A `-f` test on it looks for `/reports/2026` at the root of the disk. There the test is written on the full path:

```apache
RewriteEngine On
RewriteCond %{DOCUMENT_ROOT}%{REQUEST_URI} -f [OR]
RewriteCond %{DOCUMENT_ROOT}%{REQUEST_URI} -d
RewriteRule ^ - [L]
RewriteRule ^ /index.html [L]
```

Rewrite rules are also "not inherited by virtual hosts", so each site needs its own `RewriteEngine On`. But for a front controller, Apache has a one-line form. [mod_dir](https://httpd.apache.org/docs/2.4/mod/mod_dir.html)'s **`FallbackResource`** sets "a handler for any URL that doesn't map to anything in your filesystem, and would otherwise return HTTP 404": "In earlier versions of httpd, this effect typically required mod_rewrite, and the use of the -f and -d tests for file and directory existence. This now requires only one line of configuration." Use it, and stop reading `.htaccess` files:

```sh runnable
sudo tee /etc/apache2/sites-available/www.conf > /dev/null <<'EOF'
<VirtualHost *:8180>
    ServerName www.example.test
    DocumentRoot /home/learner/lab/www
    <Directory /home/learner/lab/www>
        Require all granted
        AllowOverride None
        FallbackResource /index.html
    </Directory>
</VirtualHost>
EOF
sudo apache2ctl configtest && kill -USR1 "$(cat /var/lib/nlab/run/apache/apache2.pid)"
```

The `.htaccess` file is still there; its `X-Htaccess` line tells you whether it is read. Wait until it is gone from the answers:

```console runnable
$ i=0; while curl -sS -m 10 -o /dev/null -D - http://www.example.test:8180/ 2>/dev/null | grep -qi '^x-htaccess' && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done
$ for p in / /app.css /reports/2026; do printf '%-14s ' "$p"; curl -sS -m 10 "http://www.example.test:8180$p"; done
/              Front page of www.example.test
/app.css       body { color: navy; }
/reports/2026  Front page of www.example.test
$ curl -sS -m 10 -o /dev/null -D - http://www.example.test:8180/ | tr -d '\r' | grep -ci '^x-htaccess'
0
```

The same answers, no `.htaccess` read, no `mod_rewrite`. The `while` loop is the same poll turned round: it asks while the header is still there.

## The same on nginx

nginx's [try_files](https://nginx.org/en/docs/http/ngx_http_core_module.html#try_files) "Checks the existence of files in the specified order and uses the first found file for request processing", where "It is possible to check directory's existence by specifying a slash at the end of a name", and "If none of the files were found, an internal redirect to the uri specified in the last parameter is made":

```sh runnable
sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name www.example.test;
    root /home/learner/lab/www;

    location / {
        try_files $uri $uri/ /index.html;
    }
    location ~ /\.ht {
        deny all;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

`try_files $uri $uri/ /index.html` is the whole rule set: the file, else the folder, else the front page. `location ~ /\.ht` refuses `.htaccess` and `.htpasswd`, which Apache's stock configuration refuses and nginx's does not, as [[rewrites-and-redirects]] showed. Compare:

```console runnable
$ i=0; until curl -sS -m 10 http://www.example.test/reports/2026 2>/dev/null | grep -q Front || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for b in http://www.example.test http://www.example.test:8180; do for p in / /app.css /reports/2026 /.htaccess; do printf '%-29s %-14s ' "$b" "$p"; curl -sS -m 10 -o /dev/null -w '%{http_code} %{content_type}\n' "$b$p"; done; done
http://www.example.test       /              200 text/html
http://www.example.test       /app.css       200 text/css
http://www.example.test       /reports/2026  200 text/html
http://www.example.test       /.htaccess     403 text/html
http://www.example.test:8180  /              200 text/html
http://www.example.test:8180  /app.css       200 text/css
http://www.example.test:8180  /reports/2026  200 text/html
http://www.example.test:8180  /.htaccess     403 text/html; charset=iso-8859-1
```
<!-- capture: the same statuses on both; Apache's 403 page may name its charset -->

`%{content_type}` prints the `Content-Type` of each answer. Same statuses, same types; the two built-in 403 pages differ in wording and charset only.

## The WordPress rules

The best-known `.htaccess` in the world is [WordPress's](https://developer.wordpress.org/advanced-administration/server/web-server/httpd/) "Basic WP" block:

```apache
# BEGIN WordPress
RewriteEngine On
RewriteRule .* - [E=HTTP_AUTHORIZATION:%{HTTP:Authorization}]
RewriteBase /
RewriteRule ^index\.php$ - [L]
RewriteCond %{REQUEST_FILENAME} !-f
RewriteCond %{REQUEST_FILENAME} !-d
RewriteRule . /index.php [L]
# END WordPress
```

- **`# BEGIN WordPress`** and **`# END WordPress`** are comments WordPress itself looks for when it rewrites the file from its admin pages: an application editing the server's rules at run time, which only `.htaccess` allows.
- **`RewriteRule .* - [E=HTTP_AUTHORIZATION:%{HTTP:Authorization}]`**: for every request, change nothing but set the environment variable `HTTP_AUTHORIZATION` to the request's `Authorization` header, so that PHP sees it.
- **`RewriteBase /`**: the URL prefix for rules "that substitute a relative path"; here the target is absolute, so it is a safeguard.
- **`RewriteRule ^index\.php$ - [L]`**: a request for `index.php` itself is left alone. In a folder's rules the leading slash is stripped, so the pattern has none.
- **`RewriteCond ... !-f`**, **`!-d`**, **`RewriteRule . /index.php [L]`**: any path of at least one character that is neither a file nor a folder goes to `/index.php`. `/` itself is a folder and gets `index.php` as its index.

On Apache with access to the configuration, all of it except the header line is `FallbackResource /index.php` in the site's `<Directory>`. On nginx, WordPress's own page gives `try_files $uri $uri/ /index.php?$args;` in `location /`, and a PHP location passes `.php` files to PHP-FPM:

```nginx
location / {
    try_files $uri $uri/ /index.php?$args;
}
location ~ \.php$ {
    include fastcgi_params;
    fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
    fastcgi_pass unix:/run/php/php-fpm.sock;
}
```

`?$args` keeps the query string on the fallback, as Apache does when the target has no query of its own. The `Authorization` line has no counterpart: nginx passes every request header to the FastCGI server as an `HTTP_` parameter, `HTTP_AUTHORIZATION` included. [[fastcgi-uwsgi-and-scgi]] runs the PHP side, and [[rewrites-and-redirects]] translates `mod_rewrite` flags and harder rule sets. A WordPress plugin that writes its own rules into `.htaccess` (caching and security plugins do) writes into a file nginx never reads; on nginx those rules must be added to the configuration by hand.

```mistakes
- **`AllowOverride All` on a whole tree "to be safe".** Every request then looks for a file in every folder below the start, and anyone who can write a file there can change the server's behaviour.
- **Trusting `configtest` with `.htaccess` changes.** It never reads them; the first request does, and a typo answers 500 for the folder and all below it.
- **Copying folder rules into the `<VirtualHost>` as they are.** The pattern gains a leading slash and `REQUEST_FILENAME` is still the URL; test `%{DOCUMENT_ROOT}%{REQUEST_URI}`, or keep the rules in a `<Directory>`.
- **Moving to nginx and forgetting the files in the content folders.** nginx neither reads nor hides them; convert their rules and deny `/\.ht`.
- **Writing mod_rewrite where one line will do.** `FallbackResource` on Apache, `try_files` on nginx.
```

## Practice

```quiz
id: ht-next-request
question: "You change a line in a site's .htaccess file. When does Apache use the new line?"
options:
  - "After apache2ctl graceful"
  - "After a full restart"
  - text: "On the next request: .htaccess files are read on every request"
    correct: true
  - "When configtest is run"
explain: "That is their convenience and their cost. nginx has no such file; everything takes a reload."
```

```quiz
id: ht-configtest
question: "A .htaccess file has a misspelled directive. What do `apache2ctl configtest` and a request say?"
options:
  - "configtest fails, the request is served"
  - text: "configtest says Syntax OK, the request answers 500 and the error log names the file"
    correct: true
  - "Both succeed; the line is ignored"
  - "Apache refuses to start"
explain: "configtest reads only the server's configuration. The .htaccess error appears per request, as a core:alert line."
```

```quiz
id: ht-walk
question: "AllowOverride All is set on /srv and None above it. How many .htaccess files does Apache try to open for a request that maps to /srv/site/img/logo.png?"
options:
  - "One, in /srv/site/img"
  - text: "Three: /srv, /srv/site and /srv/site/img, present or not"
    correct: true
  - "None, unless a file exists"
  - "Five, from / down"
explain: "It looks in every folder where overrides are allowed, on every request. Folders with AllowOverride None are skipped."
```

```quiz
id: ht-vhost-filename
question: "Why does `RewriteCond %{REQUEST_FILENAME} -f` copied from a .htaccess file into a `<VirtualHost>` stop working?"
options:
  - "mod_rewrite is not allowed in virtual hosts"
  - text: "In the virtual host the request is not yet mapped to a file, so REQUEST_FILENAME holds the URL path, and the test looks for it from the root of the disk"
    correct: true
  - "-f only works with AllowOverride"
  - "The condition needs [OR]"
explain: "Test %{DOCUMENT_ROOT}%{REQUEST_URI} there, keep the rules in a <Directory>, or use FallbackResource."
```

```quiz
id: ht-allowoverridelist
question: "A folder has `AllowOverride None` and `AllowOverrideList Redirect RewriteRule RewriteCond RewriteEngine`. Its .htaccess has a `Header set` line. What happens?"
options:
  - "The Header line is ignored and the rest applies"
  - text: "Every request for the folder answers 500, and the log says Header not allowed here"
    correct: true
  - "The header is set"
  - "Apache refuses to restart"
explain: "Any directive not listed causes a server error when it is found in a .htaccess file."
```

```quiz
id: ht-wordpress-nginx
question: "Which nginx line does what WordPress's .htaccess rules do for permalinks?"
options:
  - "rewrite ^ /index.php last;"
  - text: "try_files $uri $uri/ /index.php?$args;"
    correct: true
  - "return 301 /index.php;"
  - "index index.php;"
explain: "The file, else the folder, else index.php with the query string, which is what the -f and -d conditions do. A plain rewrite would send real files to PHP too."
```

```task
id: ht-admin
title: Move an application's .htaccess into the configuration
goal: |
  The setup left an application in `/home/learner/lab/admin` (`index.html`, `app.css` and the `.htaccess` it shipped with) and an Apache site for `admin.example.test` on port 8180, `/etc/apache2/sites-available/admin.conf`, that reads the `.htaccess` with `AllowOverride All`. Read the `.htaccess` with `cat`.

  Make Apache give the same answers **without reading `.htaccess` files** for that folder: turn them off in `admin.conf` and put the routing there instead (a real file is served as itself, any other path gets `index.html`). Leave the `.htaccess` file where it is: its `X-Htaccess` line shows whether it is still read, and must no longer appear in Apache's answers.

  Then serve the same application on nginx, port 80, for `admin.example.test`, in `/etc/nginx/conf.d/admin.conf`, with the same routing, and without serving `/.htaccess`.
hints:
  - "In `admin.conf`: `AllowOverride None` and `FallbackResource /index.html` in the `<Directory>`. Then `sudo apache2ctl configtest && kill -USR1 \"$(cat /var/lib/nlab/run/apache/apache2.pid)\"`."
  - "nginx: `location / { try_files $uri $uri/ /index.html; }` and `location ~ /\\.ht { deny all; }`."
setup: |
  mkdir -p /home/learner/lab/admin
  echo 'Admin app' > /home/learner/lab/admin/index.html
  echo '/* admin styles */' > /home/learner/lab/admin/app.css
  cat > /home/learner/lab/admin/.htaccess <<'EOF'
  Header always set X-Htaccess "read"
  RewriteEngine On
  RewriteRule ^index\.html$ - [L]
  RewriteCond %{REQUEST_FILENAME} !-f
  RewriteCond %{REQUEST_FILENAME} !-d
  RewriteRule . /index.html [L]
  EOF
  sudo tee /etc/apache2/sites-available/admin.conf > /dev/null <<'EOF'
  <VirtualHost *:8180>
      ServerName admin.example.test
      DocumentRoot /home/learner/lab/admin
      <Directory /home/learner/lab/admin>
          Require all granted
          AllowOverride All
      </Directory>
  </VirtualHost>
  EOF
  sudo a2ensite -q admin > /dev/null
  sudo a2enmod -q rewrite headers > /dev/null
  @include shared/apache-on-8180.sh
checks:
  - name: Apache routes any path to the application
    run: curl -sS -m 10 http://admin.example.test:8180/reports/2026 2>&1
    expect: Admin app
    within: 30
  - name: Apache serves real files as themselves
    run: curl -sS -m 10 http://admin.example.test:8180/app.css 2>&1
    expect: "/* admin styles */"
  - name: Apache no longer reads the .htaccess, which is still there
    run: |
      n=$(grep -c 'X-Htaccess' /home/learner/lab/admin/.htaccess 2>/dev/null); h=$(curl -sS -m 10 -o /dev/null -D - http://admin.example.test:8180/ 2>&1 | tr -d '\r'); printf 'file %s, status %s, header %s\n' "${n:-0}" "$(echo "$h" | sed -n '1s/^HTTP[^ ]* \([0-9]*\).*/\1/p')" "$(echo "$h" | grep -ci '^x-htaccess:')"
    expect: "file 1, status 200, header 0"
    within: 30
  - name: nginx routes the same way and hides .htaccess
    run: |
      printf '%s|%s|%s\n' "$(curl -sS -m 10 http://admin.example.test/reports/2026 2>&1)" "$(curl -sS -m 10 http://admin.example.test/app.css 2>&1)" "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://admin.example.test/.htaccess 2>&1)"
    match: 'Admin app\|/\* admin styles \*/\|40[34]'
    within: 30
solution: |
  cat ~/lab/admin/.htaccess
  sudo tee /etc/apache2/sites-available/admin.conf > /dev/null <<'EOF'
  <VirtualHost *:8180>
      ServerName admin.example.test
      DocumentRoot /home/learner/lab/admin
      <Directory /home/learner/lab/admin>
          Require all granted
          AllowOverride None
          FallbackResource /index.html
      </Directory>
  </VirtualHost>
  EOF
  sudo apache2ctl configtest && kill -USR1 "$(cat /var/lib/nlab/run/apache/apache2.pid)"
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      root /home/learner/lab/admin;

      location / {
          try_files $uri $uri/ /index.html;
      }
      location ~ /\.ht {
          deny all;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
