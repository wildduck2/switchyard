---
id: converting-apache-rules
title: "Converting Apache rules"
summary: "Apache httpd's mod_rewrite does with RewriteCond and RewriteRule what nginx splits between server blocks, locations, return, try_files, map and rewrite. Read what a rule matches in a virtual host and in a .htaccess file, translate each flag, mind the query string, which the two servers treat differently, and run nginx's own converting guide: a redirect to the main site, a catch-all for every other name, and a Mongrel rule set that becomes one try_files, then a maintenance page that answers 503."
minutes: 35
objectives:
  - "Say what a `RewriteRule` pattern matches in a virtual host and in a `.htaccess` file, and add what nginx needs"
  - "Translate `RewriteCond` tests and the flags `L`, `END`, `R`, `F`, `G`, `NC`, `QSA`, `QSD`, `P`, `PT` and `N` to nginx"
  - "Convert a query string correctly, where Apache drops it and nginx appends it"
  - "Replace host conditions with server blocks and a `default_server` catch-all, as the converting guide does"
  - "Replace file-existence conditions with `try_files`, and serve a maintenance page with 503"
  - "Keep `.htaccess` files from being served once nginx takes over their folder"
sources:
  - title: "nginx: Converting rewrite rules"
    url: https://nginx.org/en/docs/http/converting_rewrite_rules.html
  - title: "nginx: Server names (catch-all names)"
    url: https://nginx.org/en/docs/http/server_names.html
  - title: "nginx: try_files"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#try_files
  - title: "Apache HTTP Server: mod_rewrite"
    url: https://httpd.apache.org/docs/2.4/mod/mod_rewrite.html
  - title: "Apache HTTP Server: RewriteRule Flags"
    url: https://httpd.apache.org/docs/2.4/rewrite/flags.html
  - title: "Apache HTTP Server: When not to use mod_rewrite"
    url: https://httpd.apache.org/docs/2.4/rewrite/avoid.html
  - title: "Apache HTTP Server: .htaccess files"
    url: https://httpd.apache.org/docs/2.4/howto/htaccess.html
---

## Two ways to say it

[Apache httpd](https://httpd.apache.org/docs/2.4/mod/mod_rewrite.html)'s `mod_rewrite` is one module with two directives: `RewriteCond TestString [!]CondPattern [flags]`, any number of them, then the `RewriteRule Pattern Substitution [flags]` they guard. It runs in the server configuration and in per-directory context, `<Directory>` and `.htaccess` files. nginx has no single equivalent; the same jobs are spread out:

| The job | Apache httpd | nginx |
| --- | --- | --- |
| By host | `RewriteCond %{HTTP_HOST}`, or a `<VirtualHost>` | a `server` per name ([[servers-and-locations]]) |
| By path | `RewriteRule`, `<Location>` | `location`, `rewrite` |
| A fixed redirect | `Redirect`, `RedirectMatch`, `[R]` | `return` |
| File exists or not | `RewriteCond %{REQUEST_FILENAME} -f`, `FallbackResource` | `try_files` |
| A value from the request | `RewriteCond` backreferences, `RewriteMap`, `<If>` | `map`, named captures |
| Proxy | `[P]`, `ProxyPass` | `proxy_pass` |

Apache's own docs push the simple cases off `mod_rewrite` as well: [When not to use mod_rewrite](https://httpd.apache.org/docs/2.4/rewrite/avoid.html) sends redirects to `Redirect` and `RedirectMatch`, front controllers to `FallbackResource`, and host or query tests to `<If>`. A conversion that copies each rule into a `rewrite` misses that; one that asks what each rule is for usually needs few rewrites.

The other difference is where the rules live. [.htaccess files](https://httpd.apache.org/docs/2.4/howto/htaccess.html): "permitting .htaccess files causes a performance hit, whether or not you actually even use them! Also, the .htaccess file is loaded every time a document is requested", and httpd looks for one in every folder above the file too. They exist so that people without root on a shared host can configure their part of it. nginx has no per-directory file at all: everything is in the configuration, read at start and on reload, and changed by whoever may reload. A host whose users drop `.htaccess` files into their folders cannot move to nginx as it is. The Linux course's `web-servers-and-proxies` module wrote a first `RewriteRule` on Ubuntu's Apache; [[apache-httpd-compared]] runs Apache httpd beside nginx.

## What a rule matches

From the [mod_rewrite reference](https://httpd.apache.org/docs/2.4/mod/mod_rewrite.html): "In VirtualHost context, The Pattern will initially be matched against the part of the URL after the hostname and port, and before the query string (e.g. "/app1/index.html"). This is the (%-decoded) URL-path." That is nginx's `$uri`. But in a `.htaccess` file, "the Pattern is matched against only a partial path": the folder's own path is "stripped ... (up to and including a trailing slash)", so "a Pattern with ^/ never matches in per-directory context". The `.htaccess` guide's example: the same rule written three ways, in the server, in the document root and in `images/`:

```text
RewriteRule "^/images/(.+)\.jpg" "/images/$1.png"     # server or virtual host
RewriteRule "^images/(.+)\.jpg" "images/$1.png"       # .htaccess in the document root
RewriteRule "^(.+)\.jpg" "$1.png"                     # .htaccess in images/
```

All three are one nginx line: the full path, with its leading slash, which `rewrite` always sees:

```nginx
rewrite ^/images/(.+)\.jpg$ /images/$1.png last;
```

The host, the port and the query are never in the pattern: "If you wish to match against the hostname, port, or query string, use a RewriteCond with the %{HTTP_HOST}, %{SERVER_PORT}, or %{QUERY_STRING} variables respectively." nginx has `$host`, `$server_port` and `$args` for them, used in a `server_name`, a `map` or a server-level `if`.

## The parts, translated

| Apache | nginx |
| --- | --- |
| `RewriteRule p s [L]` in a virtual host | `rewrite p s last;` |
| `[L]` in `.htaccess`, `[END]` | `break` inside the location that serves the result (this module's third lesson) |
| `[R]`, `[R=302]` | `rewrite ... redirect;` or `return 302 URL;` |
| `[R=301]` | `rewrite ... permanent;` or `return 301 URL;` |
| `[R=303]`, `[R=307]`, `[R=308]` | `return 303\|307\|308 URL;` (`rewrite` makes only 301 and 302) |
| `[F]` | `return 403;` |
| `[G]` | `return 410;` |
| `[NC]` | `(?i)` at the start of a `rewrite` expression, or `~*` in `location`, `if` and `map` |
| target without a query | nginx keeps the client's query too: nothing to do |
| target with a query, no `[QSA]` | Apache drops the client's query: end the nginx replacement with `?` |
| `[QSA]` | nginx's default: the client's query is appended after `&` |
| `[QSD]` | end the replacement with `?` |
| `[P]` | `proxy_pass` in a location |
| `[PT]` | nothing: `last` always goes back through the location search |
| `[N]` | nothing: nginx stops at ten cycles and answers 500 |
| `[OR]` between conditions | one expression with `\|`, or a `map` |
| `RewriteCond ... -f`, `-d` | `try_files` |
| `RewriteCond %{HTTP_HOST}` | a `server` per name |
| `RewriteCond %{HTTPS} off` | a `server` on port 80 that does `return 301 https://$host$request_uri;` |
| `RewriteCond %{QUERY_STRING}`, `%{REQUEST_METHOD}` | `$args` or `$arg_name`, `$request_method`, in a `map` or a server-level `if` |
| `%1`, a RewriteCond backreference | a named capture in the `if` or `map` that tested it |
| `RewriteMap` | `map` (and njs for a `prg:` program, [[njs-scripting]]) |
| `-` as the substitution | no rewrite: `return`, or nothing |
| `RewriteBase` | nothing: nginx's replacements are full paths |
| `[E=...]`, `[CO=...]`, `[T=...]` | `set` or `map`; `add_header Set-Cookie`; `types` or `default_type` |

The query string is where conversions go quietly wrong. The [flags page](https://httpd.apache.org/docs/2.4/rewrite/flags.html) on `[QSA]`: "When the replacement URL contains a query string, the default behavior of RewriteRule is to discard the existing query string, and replace it with the newly generated one. Using the [QSA] flag causes the query strings to be combined." nginx's default is the other one: "If a replacement string includes the new request arguments, the previous request arguments are appended after them." A rule like `RewriteRule ^p/(.*)$ /page?id=$1 [L]` turns `/p/7?x=1` into `/page?id=7`; the literal nginx copy, `rewrite ^/p/(.*)$ /page?id=$1 last;`, makes `/page?id=7&x=1`. Without `[QSA]`, add the `?`.

## nginx's converting guide

[Converting rewrite rules](https://nginx.org/en/docs/http/converting_rewrite_rules.html) has two parts. The first, "A redirect to a main site": "People who during their shared hosting life used to configure everything using only Apache's .htaccess files, usually translate the following rules":

```text
RewriteCond  %{HTTP_HOST}  example.org
RewriteRule  (.*)          http://www.example.org$1
```

"to something like this":

```nginx
server {
    listen       80;
    server_name  www.example.org  example.org;
    if ($http_host = example.org) {
        rewrite  (.*)  http://www.example.org$1;
    }
    ...
}
```

"This is a wrong, cumbersome, and ineffective way. The right way is to define a separate server for example.org", which answers with one `return`. The second example turns the "upside-down" logic of `RewriteCond %{HTTP_HOST} !example.com` and `!www.example.com` into "example.com, www.example.com, and "everything else"", a default server. Both, with the lab's names and `www.example.test` as the main site:

```console runnable
$ mkdir -p ~/lab/www; printf 'the main site\n' > ~/lab/www/index.html; sudo tee /etc/nginx/conf.d/main-site.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name example.test;
>     return 301 http://www.example.test$request_uri;
> }
>
> server {
>     listen 80;
>     server_name www.example.test;
>     root /home/learner/lab/www;
> }
>
> server {
>     listen 80 default_server;
>     server_name _;
>     return 301 http://www.example.test$request_uri;
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://www.example.test/ 2>/dev/null | grep -q main || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for h in example.test www.example.test static.example.test anything.test localhost; do printf '%-20s ' $h; curl -sS -m 10 -o /dev/null -w '%{http_code} %header{location}\n' -H "Host: $h" 'http://127.0.0.1/?page=2'; done
example.test         301 http://www.example.test/?page=2
www.example.test     200
static.example.test  301 http://www.example.test/?page=2
anything.test        301 http://www.example.test/?page=2
localhost            200
```
<!-- capture: redirects for every name but www.example.test and localhost -->

- The loop sends each name as the `Host` of a request to 127.0.0.1, as a client that asked for that name would, so names with no line in `/etc/hosts`, `anything.test`, can be tried too.
- **`example.test`** has a server of its own whose only job is the redirect. No request for `www.example.test` ever evaluates a condition, where the `if` version tested every request.
- **`listen 80 default_server;`** makes this server the one for requests whose `Host` matches no `server_name` on port 80, `static.example.test` and `anything.test` here. **`server_name _;`**: from [Server names](https://nginx.org/en/docs/http/server_names.html), "There is nothing special about this name, it is just one of a myriad of invalid domain names which never intersect with any real name."
- **`localhost`** is still the stock `default.conf`'s, by its exact name; only the requests that match nothing lost their old default.
- The guide's older form, "On versions prior to 0.9.1", was `rewrite ^ http://www.example.org$request_uri?;`. The final `?` is the query rule above: `$request_uri` already carries the query, and without the `?` it would be appended again.

```console runnable
$ sudo rm /etc/nginx/conf.d/main-site.conf; sudo nginx -s reload
```

### Mongrel rules

The guide's second part takes "Typical Mongrel rules", for a Ruby application server of that name:

```text
DocumentRoot /var/www/myapp.com/current/public

RewriteCond %{DOCUMENT_ROOT}/system/maintenance.html -f
RewriteCond %{SCRIPT_FILENAME} !maintenance.html
RewriteRule ^.*$ %{DOCUMENT_ROOT}/system/maintenance.html [L]

RewriteCond %{REQUEST_FILENAME} -f
RewriteRule ^(.*)$ $1 [QSA,L]

RewriteCond %{REQUEST_FILENAME}/index.html -f
RewriteRule ^(.*)$ $1/index.html [QSA,L]

RewriteCond %{REQUEST_FILENAME}.html -f
RewriteRule ^(.*)$ $1.html [QSA,L]

RewriteRule ^/(.*)$ balancer://mongrel_cluster%{REQUEST_URI} [P,QSA,L]
```

Five steps: the maintenance page if it exists, the file if it exists, the folder's `index.html`, the name with `.html`, and else the application. Four of them are file tests, and nginx has one directive for an ordered list of file tests. The guide's version, with `labapp` as the application:

```console runnable
$ mkdir -p ~/lab/shop/docs ~/lab/shop/system; printf 'about us\n' > ~/lab/shop/about.html; printf 'the docs\n' > ~/lab/shop/docs/index.html; printf 'a stylesheet\n' > ~/lab/shop/style.css; nlab backends 1
app1 on http://127.0.0.1:8081

$ sudo tee /etc/nginx/conf.d/mongrel.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name shop.example.test;
>
>     location / {
>         root       /home/learner/lab/shop;
>         try_files  /system/maintenance.html
>                    $uri  $uri/index.html $uri.html
>                    @mongrel;
>     }
>
>     location @mongrel {
>         proxy_pass  http://127.0.0.1:8081;
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://shop.example.test/style.css 2>/dev/null | grep -q stylesheet || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /style.css /docs /about; do printf '%-11s ' $p; curl -sS -m 10 "http://shop.example.test$p"; done; curl -sS -m 10 'http://shop.example.test/cart?step=2' | jq -r '"/cart       \(.app) \(.path) \(.query)"'
/style.css  a stylesheet
/docs       the docs
/about      about us
/cart       app1 /cart step=2
```
<!-- capture: the file, the folder's index, the .html page, and labapp's path and query for /cart -->

- **`/style.css`**: `$uri`, the file itself.
- **`/docs`**: `$uri/index.html`, served directly: no slash redirect, as there would be for the folder.
- **`/about`**: `$uri.html`.
- **`/cart`**: nothing on disk, so the last parameter, the named location, which proxies to `labapp` with the URI unchanged.
- The query: a named location keeps the request's URI and arguments, so the application gets them, as `[QSA]` gave the Mongrel cluster.

Now the maintenance page:

```console runnable
$ printf 'back soon\n' > ~/lab/shop/system/maintenance.html; for p in /style.css /cart; do printf '%-11s ' $p; curl -sS -m 10 -w ' %{http_code}\n' http://shop.example.test$p | tr '\n' ' '; echo; done; rm ~/lab/shop/system/maintenance.html
/style.css  back soon  200
/cart       back soon  200
```
<!-- capture: both requests get the maintenance page with 200 -->

`try_files` tested `/system/maintenance.html` first and served it for everything. Two things in the Apache rules have no counterpart, and need none. `RewriteCond %{SCRIPT_FILENAME} !maintenance.html` was there to stop Apache from rewriting the maintenance page to itself on its next pass; `try_files` serves the file and makes no second pass. And both versions answer **200**: search engines and monitors take a maintenance page for the site's real content. The status for that is 503, and nginx says it with a test that holds only a `return`, one of the two safe things in a location's `if`, and `error_page`:

```console runnable
$ sudo tee /etc/nginx/conf.d/mongrel.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name shop.example.test;
>     root /home/learner/lab/shop;
>
>     error_page 503 /system/maintenance.html;
>
>     location / {
>         if (-f $document_root/system/maintenance.html) {
>             return 503;
>         }
>         try_files $uri $uri/index.html $uri.html @mongrel;
>     }
>
>     location = /system/maintenance.html {
>     }
>
>     location @mongrel {
>         proxy_pass http://127.0.0.1:8081;
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test/about 2>/dev/null | grep -q 200 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; printf 'back soon\n' > ~/lab/shop/system/maintenance.html; for p in /style.css /cart; do printf '%-11s ' $p; curl -sS -m 10 -w ' %{http_code}\n' http://shop.example.test$p | tr '\n' ' '; echo; done; rm ~/lab/shop/system/maintenance.html; curl -sS -m 10 -w ' %{http_code}\n' http://shop.example.test/about | tr '\n' ' '; echo
/style.css  back soon  503
/cart       back soon  503
about us  200
```
<!-- capture: 503 with the page during maintenance, 200 again after -->

- **`if (-f ...) { return 503; }`** in `location /`: when the file exists, `return 503` ends the location's rewrite steps; when it does not, the `if` is false, the request keeps the location's settings and `try_files` works.
- **`error_page 503 /system/maintenance.html;`** shows the page, with the 503 kept.
- **`location = /system/maintenance.html`**, empty, serves the page from the server's `root` without the test. Without it, the error page's internal redirect would land in `location /`, find the file, `return 503` again, and get nginx's own 503 page, as `error_page` does not handle the error of an error page by default ([[serving-static-content]]).
- `root` moved to the server, so both locations have it.

```console runnable
$ sudo rm /etc/nginx/conf.d/mongrel.conf; sudo nginx -s reload; nlab stop
stopped: app1
```

## Front controllers and the .htaccess file itself

Most `.htaccess` files today come with an application and end in its front controller, every path that is not a file going to one script:

```text
RewriteCond %{REQUEST_FILENAME} !-f
RewriteCond %{REQUEST_FILENAME} !-d
RewriteRule . /index.php [L]
```

Apache's own shorter form is `FallbackResource /index.php`, which "does the same thing - requests for existing files and directories are served normally, while everything else is routed to the specified resource". The nginx form is the same idea, `try_files $uri $uri/ /index.php?$args;`, with the PHP part in [[fastcgi-uwsgi-and-scgi]].

When nginx takes over a folder that Apache served, its `.htaccess` files are still there, and nginx serves them as files like any other: rules, paths and sometimes passwords for anyone who asks. Apache's stock configuration refuses every file whose name starts with `.ht`; nginx's does not. The stock `default.conf` keeps a reminder:

```console runnable
$ grep -n -A5 'deny access to .htaccess' /etc/nginx/conf.d/default.conf
37:    # deny access to .htaccess files, if Apache's document root
38-    # concurs with nginx's one
39-    #
40-    #location ~ /\.ht {
41-    #    deny  all;
42-    #}
```
<!-- capture: the commented block and its line numbers -->

`location ~ /\.ht { deny all; }` answers 403 for any path with a `/.ht` in it, `.htaccess` and `.htpasswd` alike.

```mistakes
- **Copying a `.htaccess` pattern as it is.** It has no leading slash and no folder; nginx's `rewrite` sees the full path.
- **Converting `/page?id=$1 [L]` to `/page?id=$1 last`.** Apache dropped the client's query and nginx appends it; add the final `?`.
- **An `if ($host = ...)` for each name.** A `server` per name, and a `default_server` for the rest.
- **A `rewrite` and a file test for "the file, else the application".** That is `try_files`.
- **A maintenance page with 200.** Return 503 and show the page with `error_page`.
- **Leaving `.htaccess` files servable.** Deny `/\.ht` in every server whose root Apache used.
```

## Practice

```quiz
id: ap-perdir
question: "A `.htaccess` file in the document root has `RewriteRule ^old/(.*)$ /new/$1 [R=301,L]`. Which nginx line does the same?"
options:
  - "`rewrite ^old/(.*)$ /new/$1 permanent;`"
  - text: "`rewrite ^/old/(.*)$ /new/$1 permanent;`"
    correct: true
  - "`rewrite ^/old/(.*)$ /new/$1 last;`"
  - "`rewrite ^/old/(.*)$ /new/$1 redirect;`"
explain: "In .htaccess the leading slash is stripped; nginx matches the full path. R=301 is permanent."
```

```quiz
id: ap-qsa
question: "`RewriteRule ^p/(.*)$ /page?id=$1 [L]` with no QSA. A client asks for `/p/7?x=1`. Which nginx rule gives the same query, `id=7`?"
options:
  - "`rewrite ^/p/(.*)$ /page?id=$1 last;`"
  - text: "`rewrite ^/p/(.*)$ /page?id=$1? last;`"
    correct: true
  - "`rewrite ^/p/(.*)$ /page?id=$1&$args last;`"
  - "`rewrite ^/p/(.*)$ /page last;`"
explain: "Apache drops the old query when the target has one; nginx appends it unless the replacement ends with ?."
```

```quiz
id: ap-flags
question: "Match each Apache flag to nginx: which are right?"
options:
  - text: "`[F]` is `return 403;`"
    correct: true
  - text: "`[G]` is `return 410;`"
    correct: true
  - text: "`[NC]` is `(?i)` at the start of a rewrite's expression"
    correct: true
  - text: "`[R=308]` is `rewrite ... permanent;`"
    why: "permanent is 301; a 308 needs return 308."
explain: "rewrite makes only 301 and 302 redirects."
```

```quiz
id: ap-host
question: "What does the converting guide put in place of `RewriteCond %{HTTP_HOST} example.org` and a redirect rule?"
options:
  - "An `if ($http_host = example.org)` in the main server"
  - text: "A separate server for example.org with `return 301 http://www.example.org$request_uri;`"
    correct: true
  - "A map on $http_host"
  - "A rewrite at http level"
explain: "The guide calls the if way wrong, cumbersome and ineffective."
```

```quiz
id: ap-mongrel
question: "Why does the nginx version of the Mongrel rules need no counterpart for `RewriteCond %{SCRIPT_FILENAME} !maintenance.html`?"
options:
  - "nginx never serves files named maintenance.html"
  - text: "`try_files` serves the file it finds and makes no second pass that could rewrite it again"
    correct: true
  - "The condition was wrong in Apache too"
  - "nginx's ten-cycle limit stops the loop"
explain: "The condition stopped Apache's own next pass from rewriting the page to itself."
```

```task
id: ap-htaccess
title: Convert a .htaccess file
goal: |
  The setup leaves an old site in `/home/learner/lab/legacy`: an `index.html` and the `.htaccess` that Apache used, and starts `labapp` on 127.0.0.1:8081. Read the `.htaccess` (`cat ~/lab/legacy/.htaccess`) and write `/etc/nginx/conf.d/legacy.conf` that does what it did, for the names `example.test` and `www.example.test`, with `root /home/learner/lab/legacy`:

  - `www.example.test` redirects, for good, to the same path and query on `example.test`;
  - the old blog URLs redirect as the rule says, with the query exactly as Apache would make it;
  - `/flash/` and everything under it is gone;
  - `/item/N` is proxied to the application as the rule says, the client's query kept;
  - and, as Apache never served it, `/.htaccess` must not be served either (403 or 404).

  Reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/main-site.conf && sudo nginx -s reload
  mkdir -p /home/learner/lab/legacy
  printf 'legacy home\n' > /home/learner/lab/legacy/index.html
  cat > /home/learner/lab/legacy/.htaccess <<'EOF'
  RewriteEngine On

  # One name for the site
  RewriteCond %{HTTP_HOST} ^www\.example\.test$ [NC]
  RewriteRule ^(.*)$ http://example.test/$1 [R=301,L]

  # The old blog moved; the year becomes the query
  RewriteRule ^blog/([0-9]{4})/([a-z-]+)/?$ /posts/$2?year=$1 [R=301,L]

  # The Flash games are gone for good
  RewriteRule ^flash/ - [G]

  # Item pages come from the application, the query kept
  RewriteRule ^item/([0-9]+)$ http://127.0.0.1:8081/item?id=$1 [P,QSA,L]
  EOF
  nlab backends 1 > /dev/null
hints:
  - "The first rule is a `server` for `www.example.test` with `return 301 http://example.test$request_uri;`."
  - "The blog rule has a query in its target and no QSA: Apache drops the client's query, so the nginx replacement ends with `?`. Its `{4}` needs quotes."
  - "`[G]` is 410. For `[P,QSA]`: in `location /item/`, `rewrite ^/item/([0-9]+)$ /item?id=$1 break;` and `proxy_pass http://127.0.0.1:8081;`."
  - "`location ~ /\\.ht { deny all; }`"
checks:
  - name: example.test/ serves the home page
    run: curl -sS -m 10 http://example.test/ 2>&1 | head -c 200
    expect: legacy home
    within: 30
  - name: www.example.test redirects with the path and query
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %header{location}' 'http://www.example.test/about?x=1' 2>&1
    expect: 301 http://example.test/about?x=1
  - name: the blog URL redirects with year only, the client's query dropped
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %header{location}' 'http://example.test/blog/2019/hello-world/?ref=feed' 2>&1
    expect: 301 http://example.test/posts/hello-world?year=2019
  - name: /flash/game.swf is gone (410)
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://example.test/flash/game.swf 2>&1
    expect: "410"
  - name: /item/7?color=red reaches the application as /item with both arguments
    run: |
      curl -sS -m 10 'http://example.test/item/7?color=red' 2>&1 | jq -r '"\(.path) \(.query)"' 2>&1
    expect: /item id=7&color=red
  - name: /.htaccess is not served
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://example.test/.htaccess 2>&1
    match: '40[34]'
solution: |
  sudo tee /etc/nginx/conf.d/legacy.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      return 301 http://example.test$request_uri;
  }

  server {
      listen 80;
      server_name example.test;
      root /home/learner/lab/legacy;

      rewrite "^/blog/([0-9]{4})/([a-z-]+)/?$" /posts/$2?year=$1? permanent;

      location /flash/ {
          return 410;
      }
      location /item/ {
          rewrite ^/item/([0-9]+)$ /item?id=$1 break;
          proxy_pass http://127.0.0.1:8081;
      }
      location ~ /\.ht {
          deny all;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ap-front
title: A front controller with try_files
goal: |
  The setup leaves `/home/learner/lab/front` with a `style.css` and a `.htaccess` that says `RewriteCond %{REQUEST_FILENAME} !-f` and then `RewriteRule ^(.*)$ http://127.0.0.1:8081/$1 [P,L]`, and starts `labapp` on 127.0.0.1:8081.

  Write `/etc/nginx/conf.d/front.conf`, a server for `static.example.test` with `root /home/learner/lab/front`, that serves files that exist and passes every other request to the application with its path and query unchanged, using `try_files` and a named location, and no `rewrite` or `if`. Reload.
setup: |
  mkdir -p /home/learner/lab/front
  printf 'a stylesheet\n' > /home/learner/lab/front/style.css
  cat > /home/learner/lab/front/.htaccess <<'EOF'
  RewriteEngine On
  RewriteCond %{REQUEST_FILENAME} !-f
  RewriteRule ^(.*)$ http://127.0.0.1:8081/$1 [P,L]
  EOF
  nlab backends 1 > /dev/null
hints:
  - "`try_files $uri @app;` in `location /`."
  - "`location @app { proxy_pass http://127.0.0.1:8081; }`: a named location keeps the URI and the query."
checks:
  - name: /style.css is the file
    run: curl -sS -m 10 http://static.example.test/style.css 2>&1 | head -c 200
    expect: a stylesheet
    within: 30
  - name: /orders/17?x=1 reaches the application unchanged
    run: |
      curl -sS -m 10 'http://static.example.test/orders/17?x=1' 2>&1 | jq -r '"\(.path) \(.query)"' 2>&1
    expect: /orders/17 x=1
  - name: no rewrite or if in the file
    run: sudo grep -c -E '^\s*(rewrite|if)\b' /etc/nginx/conf.d/front.conf 2>&1
    expect: "0"
solution: |
  sudo tee /etc/nginx/conf.d/front.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/front;

      location / {
          try_files $uri @app;
      }
      location @app {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
