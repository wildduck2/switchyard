---
id: nginx-sites-and-locations
title: "nginx sites and locations"
summary: "How nginx picks the `server` block for a request, by address, port and `server_name`, exact, wildcard or regular expression, and the `default_server` that gets the rest, or closes the connection with `444`; how it picks the `location` inside it, `=`, `^~`, `~`, `~*` and the longest prefix; files from `root` and `alias`, listings from `autoindex`, and fallbacks from `try_files` and named locations; the variables a request brings; redirects with `return` and `rewrite` and its flags; and access and error logs of a site's own, in a `log_format` of its own."
minutes: 45
objectives:
  - Host several sites on one address with `server_name`, exact, wildcard and regular expression, and say which `server` block answers a request, the `default_server` included
  - Say which `location` answers a URL, from `=`, `^~`, `~`, `~*` and prefixes, and serve files with `root`, `alias`, `autoindex` and `try_files`
  - Redirect with `return` and rewrite with `rewrite` and its flags, `last`, `break`, `redirect` and `permanent`, and read the variables they use
  - Give a site its own access and error logs, in a `log_format` of its own, and read them
sources:
  - title: "nginx: How nginx processes a request"
    url: https://nginx.org/en/docs/http/request_processing.html
  - title: "nginx: Server names"
    url: https://nginx.org/en/docs/http/server_names.html
  - title: "nginx: Module ngx_http_core_module"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html
  - title: "nginx: Module ngx_http_rewrite_module"
    url: https://nginx.org/en/docs/http/ngx_http_rewrite_module.html
  - title: "nginx: Module ngx_http_log_module"
    url: https://nginx.org/en/docs/http/ngx_http_log_module.html
  - title: "nginx: Module ngx_http_autoindex_module"
    url: https://nginx.org/en/docs/http/ngx_http_autoindex_module.html
resources:
  - title: "nginx: Alphabetical index of variables"
    url: https://nginx.org/en/docs/varindex.html
    kind: reference
    note: "Every variable a `return`, a `rewrite` or a `log_format` can use, and the module that sets it."
  - title: "nginx: Debugging log"
    url: https://nginx.org/en/docs/debugging_log.html
    kind: guide
    note: "The `debug` level of `error_log`, which shows each location tested and each rewrite done, in a build that has it."
  - title: "nginx: A debugging log, for selected clients"
    url: https://nginx.org/en/docs/ngx_core_module.html#debug_connection
    kind: reference
    note: "`debug_connection`, which writes the debugging log for one client's address alone."
  - title: "nginx: Converting rewrite rules"
    url: https://nginx.org/en/docs/http/converting_rewrite_rules.html
    kind: guide
    note: "Apache's `mod_rewrite` rules as nginx writes them, and why a `return` in a `server` of its own beats an `if` on `$host`."
---

## Several sites on one address

*nginx* gave the lab machine one site of its own. A server usually holds many, on the same address and port, and nginx tells them apart by the `Host` field, as Apache's name-based virtual hosts do. Two sites, with a page each:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/web-lab

$ sudo systemctl stop apache2; sudo systemctl start nginx

$ for s in shop blog; do sudo mkdir -p /var/www/$s; echo "<h1>$s</h1>" | sudo tee /var/www/$s/index.html; done; echo "192.168.10.1 shop.test www.shop.test blog.test" | sudo tee -a /etc/hosts
<h1>shop</h1>
<h1>blog</h1>
192.168.10.1 shop.test www.shop.test blog.test
```

A file for the shop with three `server` blocks, each with a `server_name` of another kind:

```console runnable
$ sudo tee /etc/nginx/sites-available/shop >/dev/null <<'EOF'
> server {
>     listen 80;
>     server_name shop.test www.shop.test;
>     root /var/www/shop;
> }
> server {
>     listen 80;
>     server_name *.shop.test;
>     return 200 "wildcard for $host\n";
> }
> server {
>     listen 80;
>     server_name ~^(?<user>[a-z]+)\.users\.test$;
>     return 200 "regex, user $user\n";
> }
> EOF

$ sudo ln -s /etc/nginx/sites-available/shop /etc/nginx/sites-enabled/; sudo nginx -t -q && sudo systemctl reload nginx; sleep 1
```

- **`server_name shop.test www.shop.test`**: two **exact names**, for one site.
- **`*.shop.test`**: a **wildcard**, for any name that ends in `.shop.test`. **`return 200 "..."`** answers with that text, and **`$host`** is the name the client asked for.
- **`~^(?<user>[a-z]+)\.users\.test$`**: a **regular expression**, after the `~`, with a named capture, `(?<user>...)`, which the block reads as `$user`.

Six names sent to the same address, each with `-H "Host: ..."`, as they need no entry in `/etc/hosts` that way:

```console runnable
$ for h in shop.test www.shop.test api.shop.test a.b.shop.test dana.users.test other.test; do printf "%-16s " $h; curl -s -H "Host: $h" http://192.168.10.1/ | head -n 1 | cut -c1-60; done
shop.test        <h1>shop</h1>
www.shop.test    <h1>shop</h1>
api.shop.test    wildcard for api.shop.test
a.b.shop.test    wildcard for a.b.shop.test
dana.users.test  regex, user dana
other.test       <!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Transitional//E
```

nginx first finds the `listen` that took the connection, the address and port, and looks only at the `server` blocks on it. Among those, by the `Host` field:

| Order | Kind of name | Example |
| --- | --- | --- |
| 1 | The exact name | `shop.test`, `www.shop.test` |
| 2 | The longest wildcard that starts with `*` | `*.shop.test`, which matches `a.b.shop.test` too, at any depth |
| 3 | The longest wildcard that ends with `*` | `shop.*`, for `shop.test` and `shop.example` |
| 4 | The first regular expression that matches, in the order of the files | `~^(?<user>[a-z]+)\.users\.test$` |
| 5 | The **default server** of the address and port | Ubuntu's `default` site, which got `other.test` |

`www.shop.test` is exact in the first block and matches the wildcard of the second, and exact wins. **`.shop.test`**, with a leading dot, is a short way to write `shop.test` and `*.shop.test` together. The name is matched without its case, a dot at its end, or a port:

```console runnable
$ curl -s -H "Host: SHOP.TEST" http://192.168.10.1/; curl -s -H "Host: shop.test." http://192.168.10.1/; curl -s -H "Host: shop.test:80" http://192.168.10.1/
<h1>shop</h1>
<h1>shop</h1>
<h1>shop</h1>
```

A request with no `Host` at all, as HTTP/1.0 allows, goes to the default server:

```console runnable
$ printf "GET / HTTP/1.0\r\n\r\n" | nc -N 192.168.10.1 80 | head -n 1; curl -s -0 -H "Host:" http://192.168.10.1/ | grep -o "<title>[^<]*"
HTTP/1.1 200 OK
<title>Apache2 Ubuntu Default Page: It works
```

**`-H "Host:"`**, a field with no value, makes curl send none.

## The default server

Each address and port has one default server: the block whose `listen` says **`default_server`**, or, if none does, the first block for it that nginx read. Ubuntu's `default` site has `listen 80 default_server`, so it gets every name the others do not claim, and serves it a page. A server that hosts only its own names is better off refusing the rest: a scanner, or a name that points at the machine by mistake, should not get a site. A block for them:

```console runnable
$ sudo tee /etc/nginx/sites-available/catchall >/dev/null <<'EOF'
> server {
>     listen 80;
>     server_name _;
>     return 444;
> }
> EOF

$ sudo ln -s /etc/nginx/sites-available/catchall /etc/nginx/sites-enabled/; sudo nginx -t
2026/10/31 20:58:21 [warn] 359#359: conflicting server name "_" on 0.0.0.0:80, ignored
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

**`conflicting server name`** is a warning: two blocks on `0.0.0.0:80` have the name `_`, and nginx keeps the first. The test passes, and the new block would never be used. `_` is only a name no client sends; it is `default_server` that makes a block the default:

```console runnable
$ sudo sed -i "s/listen 80;/listen 80 default_server;/" /etc/nginx/sites-available/catchall; sudo nginx -t
2026/10/31 20:58:21 [emerg] 365#365: a duplicate default server for 0.0.0.0:80 in /etc/nginx/sites-enabled/default:22
nginx: configuration file /etc/nginx/nginx.conf test failed
```

One default for each address and port, and Ubuntu's site has it. Its link goes:

```console runnable
$ sudo rm /etc/nginx/sites-enabled/default; sudo nginx -t -q && sudo systemctl reload nginx; sleep 1; curl -s -H "Host: other.test" http://192.168.10.1/; echo "curl exit $?"; curl -s http://shop.test/
curl exit 52
<h1>shop</h1>

$ sudo tail -n 2 /var/log/nginx/access.log
192.168.10.1 - - [31/Oct/2026:20:58:22 +0000] "GET / HTTP/1.1" 444 0 "-" "curl/8.18.0"
192.168.10.1 - - [31/Oct/2026:20:58:22 +0000] "GET / HTTP/1.1" 200 14 "-" "curl/8.18.0"
```

**`return 444`** is not an HTTP status: nginx closes the connection without an answer, and curl reports **exit status 52**, "Empty reply from server". The access log records it as `444`, with 0 bytes, so the requests can still be counted. The file in `sites-available` stays, to be linked again.

## Locations

Inside a site, the **`location`** blocks say what to do with each URL. A test site on port 8080, where each block answers with its own name:

```console runnable
$ sudo tee /etc/nginx/sites-available/loc >/dev/null <<'EOF'
> server {
>     listen 8080;
>     location = / { return 200 "= /\n"; }
>     location / { return 200 "/\n"; }
>     location /images/ { return 200 "/images/\n"; }
>     location ^~ /static/ { return 200 "^~ /static/\n"; }
>     location ~ \.png$ { return 200 "~ png\n"; }
>     location ~* \.jpg$ { return 200 "~* jpg\n"; }
> }
> EOF

$ sudo ln -s /etc/nginx/sites-available/loc /etc/nginx/sites-enabled/; sudo nginx -t -q && sudo systemctl reload nginx; sleep 1

$ for u in / /index.html /images/ /images/a.png /static/a.png /a.PNG /b.jpg /images/c.JPG /imagesX /Images/; do printf "%-16s " $u; curl -s http://localhost:8080$u; done
/                = /
/index.html      /
/images/         /images/
/images/a.png    ~ png
/static/a.png    ^~ /static/
/a.PNG           /
/b.jpg           ~* jpg
/images/c.JPG    ~* jpg
/imagesX         /
/Images/         /
```

| Form | Matches | When it wins |
| --- | --- | --- |
| `location = /` | That URL alone | At once, if it matches |
| `location /images/` | Every URL that starts with it: a **prefix** | If it is the longest prefix that matches, and no regular expression matches |
| `location ^~ /static/` | A prefix | If it is the longest prefix that matches: the regular expressions are not tried |
| `location ~ \.png$` | A regular expression, with case | If it is the first one in the file that matches |
| `location ~* \.jpg$` | A regular expression, without case | The same |

How nginx goes about it, for a URL:

1. A `=` location for it ends the search.
2. Among the prefixes, it keeps the longest that matches. If that one has `^~`, the search ends there.
3. It tries the regular expressions, in the order they are written, and the first that matches wins.
4. If none does, the longest prefix from step 2 wins.

So **`/images/a.png`** goes to `~ png`, not to `/images/`: a matching regular expression beats a prefix, however long. **`/static/a.png`** stays in `^~ /static/`, which keeps the regular expressions out. **`/a.PNG`** does not match `~`, which keeps case, and falls back to `/`; `/b.jpg` and `/images/c.JPG` match `~*`. Prefixes keep case too, so **`/Images/`** is not `/images/`, and **`/imagesX`** does not start with `/images/`. `/` matches every URL, and is the fallback of a site. Where the prefix order is a measure of length, the regular expressions' order is the order of the file: two that match the same URL are a trap that a later edit springs.

## Files: root, alias and autoindex

Files for the shop, from two places outside its `root`:

```console runnable
$ sudo mkdir -p /srv/pics /srv/images; echo pic | sudo tee /srv/pics/a.txt /srv/images/a.txt >/dev/null

$ sudo tee /etc/nginx/sites-available/shop >/dev/null <<'EOF'
> server {
>     listen 80;
>     server_name shop.test www.shop.test;
>     root /var/www/shop;
>     location /images/ {
>         root /srv;
>     }
>     location /pics/ {
>         alias /srv/pics/;
>     }
>     location /files/ {
>         alias /srv/pics/;
>         autoindex on;
>     }
> }
> EOF

$ sudo nginx -t -q && sudo systemctl reload nginx; sleep 1; curl -s http://shop.test/images/a.txt; curl -s http://shop.test/pics/a.txt; curl -s -o /dev/null -w "%{http_code}\n" http://shop.test/images/b.txt; curl -s -o /dev/null -w "%{http_code}\n" http://shop.test/pics/b.txt; sudo tail -n 2 /var/log/nginx/error.log
pic
pic
404
404
2026/10/31 20:58:26 [error] 445#445: *26 open() "/srv/images/b.txt" failed (2: No such file or directory), client: 192.168.10.1, server: shop.test, request: "GET /images/b.txt HTTP/1.1", host: "shop.test"
2026/10/31 20:58:26 [error] 443#443: *27 open() "/srv/pics/b.txt" failed (2: No such file or directory), client: 192.168.10.1, server: shop.test, request: "GET /pics/b.txt HTTP/1.1", host: "shop.test"
```

The error log names the file each one looked for, which is how to tell them apart:

- **`root /srv`** puts the whole URL after the directory: `/images/b.txt` is `/srv` + `/images/b.txt`. The location's prefix stays in the path.
- **`alias /srv/pics/`** puts the directory in place of the location's prefix: `/pics/b.txt` is `/srv/pics/` + `b.txt`. A slash at the end of one and not the other makes paths like `/srv/picsb.txt`; give both or neither.
- **`root`** in the `server` block holds for every location that sets none, as `/` does here.

```console runnable
$ curl -s http://shop.test/files/; curl -s -o /dev/null -w "%{http_code}\n" http://shop.test/pics/
<html>
<head><title>Index of /files/</title></head>
<body>
<h1>Index of /files/</h1><hr><pre><a href="../">../</a>
<a href="a.txt">a.txt</a>                                              31-Oct-2026 20:58                   4
</pre><hr></body>
</html>
403
```

**`autoindex on`** lists a directory with no index file: each file, its time and its size, in bytes. Without it, as for `/pics/`, a directory with no `index.html` is **`403 Forbidden`**, as *HTTP on the wire* saw: nginx will not say what is in it. `autoindex_exact_size off` gives the sizes in K and M, and `autoindex_format json` gives the list to a script.

## try_files and named locations

**`try_files`** tries paths in order and serves the first that exists, and its last argument is where to go when none does: a URL, a named location, or a `=` status. The blog, with a log of its own to watch:

```console runnable
$ sudo mkdir -p /var/www/blog/posts; echo "<h1>first post</h1>" | sudo tee /var/www/blog/posts/first.html
<h1>first post</h1>

$ sudo tee /etc/nginx/sites-available/blog >/dev/null <<'EOF'
> log_format timing "$remote_addr $status $request_time $request_uri";
> server {
>     listen 80;
>     server_name blog.test;
>     root /var/www/blog;
>     access_log /var/log/nginx/blog-access.log timing;
>     error_log /var/log/nginx/blog-error.log info;
>     rewrite ^/old/(.*)$ /posts/$1 permanent;
>     rewrite ^/tmp/(.*)$ /posts/$1 redirect;
>     rewrite ^/p/(.*)$ /posts/$1 last;
>     location / {
>         try_files $uri $uri/ /index.html;
>     }
>     location /posts/ {
>         try_files $uri @missing;
>     }
>     location @missing {
>         return 404 "no such post: $uri\n";
>     }
>     location = /favicon.ico {
>         access_log off;
>         log_not_found off;
>     }
>     location /vars {
>         return 200 "uri=$uri args=$args request_uri=$request_uri host=$host scheme=$scheme remote_addr=$remote_addr\n";
>     }
> }
> EOF

$ sudo ln -s /etc/nginx/sites-available/blog /etc/nginx/sites-enabled/; sudo nginx -t -q && sudo systemctl reload nginx; sleep 1
```

The logs and the `rewrite` lines come below. The locations:

```console runnable
$ curl -s http://blog.test/anything/at/all; curl -s http://blog.test/posts/first.html; curl -s -i http://blog.test/posts/second.html | sed -n "1p;\$p"; curl -s -o /dev/null -w "%{http_code}\n" http://blog.test/favicon.ico
<h1>blog</h1>
<h1>first post</h1>
HTTP/1.1 404 Not Found
no such post: /posts/second.html
404
```

- **`try_files $uri $uri/ /index.html`**: the file, then the directory, then the site's `/index.html`, for any path at all. It is how a single-page application is served, where the page reads the path and draws the view itself.
- **`try_files $uri @missing`**: a post that exists, else the **named location** `@missing`. A name that starts with `@` is never matched by a URL; only `try_files` and `error_page` send a request there. Its `404` carries a text of its own.
- **`location = /favicon.ico`** with **`access_log off`** and **`log_not_found off`**: browsers ask for the icon on every site, and the blog has none. It is still a `404`, logged nowhere.

## Variables

A request brings variables with it, which `return`, `rewrite`, `try_files` and `log_format` read:

```console runnable
$ curl -s "http://blog.test/vars/a%20b?x=1&y=2"
uri=/vars/a b args=x=1&y=2 request_uri=/vars/a%20b?x=1&y=2 host=blog.test scheme=http remote_addr=192.168.10.1
```

| Variable | What it holds |
| --- | --- |
| `$uri` | The path, decoded, `%20` made a space, and cleaned of `//` and `..`, as a rewrite last left it |
| `$request_uri` | The request target as the client sent it, with its query, never changed |
| `$args` | The query, after the `?`; **`$arg_x`** is the one argument named `x` |
| `$host` | The name from `Host`, in lower case and without its port, or the `server_name` if there was none |
| `$scheme` | `http` or `https` |
| `$remote_addr` | The client's address, the other end of the TCP connection |

`$uri` is what nginx matches locations against, and `$request_uri` what to pass on when the URL must stay as it came, as in a redirect to another site.

## Redirects and rewrites

The three `rewrite` lines in the blog's `server` block, each with another flag:

```console runnable
$ curl -s -o /dev/null -w "%{http_code} %{redirect_url}\n" http://blog.test/old/first.html; curl -s -o /dev/null -w "%{http_code} %{redirect_url}\n" http://blog.test/tmp/first.html; curl -s -w "%{http_code}\n" http://blog.test/p/first.html
301 http://blog.test/posts/first.html
302 http://blog.test/posts/first.html
<h1>first post</h1>
200
```

**`rewrite REGEX REPLACEMENT FLAG`** matches the regular expression against `$uri`, and puts the replacement in its place, with `$1` for the first group in `( )`:

| Flag | What it does |
| --- | --- |
| `permanent` | Answers `301 Moved Permanently`, with the new URL in `Location`. Clients and search engines keep it |
| `redirect` | Answers `302 Found`, a redirect for now |
| `last` | No answer to the client: the new URL is matched against the locations again, inside nginx. The client never learns of it |
| `break` | Like `last`, but stays in the location it is in, with no new search |

`rewrite` lines in a `server` block run before a location is chosen; in a `location`, after. **`/p/first.html`** came back with the post and a `200`: the client asked for one URL and got another's file. For a redirect of a whole site, **`return`** is shorter and quicker, as it needs no regular expression. A site that answers to `www.shop.test` and `shop.test` should have one address, and send the other there, in a `server` block of its own:

```console runnable
$ sudo sed -i "s/server_name shop.test www.shop.test;/server_name shop.test;/" /etc/nginx/sites-available/shop; printf "%s\n" "server {" "    listen 80;" "    server_name www.shop.test;" "    return 301 http://shop.test\$request_uri;" "}" | sudo tee -a /etc/nginx/sites-available/shop
server {
    listen 80;
    server_name www.shop.test;
    return 301 http://shop.test$request_uri;
}

$ sudo nginx -t -q && sudo systemctl reload nginx; sleep 1; curl -s -o /dev/null -w "%{http_code} %{redirect_url}\n" "http://www.shop.test/pics/a.txt?x=1"
301 http://shop.test/pics/a.txt?x=1
```

The `\$` keeps the shell from reading `$request_uri` as a variable of its own. **`$request_uri`** carries the path and the query over as they came, so every old link lands on the same page of the other name. An **`if ($host = www.shop.test)`** in the shop's block would do the same and test every request; nginx's documentation advises against `if` for what a `server` or a `location` can say. Inside a `location`, `if` can only safely hold a `return` or a `rewrite ... last`.

## Logs of a site's own

The blog's log, in its own format:

```console runnable
$ sudo cat /var/log/nginx/blog-access.log
192.168.10.1 200 0.000 /anything/at/all
192.168.10.1 200 0.000 /posts/first.html
192.168.10.1 404 0.000 /posts/second.html
192.168.10.1 200 0.000 /vars/a%20b?x=1&y=2
192.168.10.1 301 0.000 /old/first.html
192.168.10.1 302 0.000 /tmp/first.html
192.168.10.1 200 0.000 /p/first.html
```

- **`log_format timing "..."`** names a format, made of variables and text. It may stand only in `http`, so it is at the top of the blog's file, outside the `server` block: `sites-enabled` is read inside `http`. Every site can use it then.
- **`$request_time`**: the seconds from the request's first byte to the answer's last, to the millisecond: a file from the page cache takes less than one.
- **`access_log /var/log/nginx/blog-access.log timing`**: the file, and the format; without one, it is **`combined`**, which nginx has built in and no file defines.
- `/p/first.html` is logged as it was asked for: **`$request_uri`** does not change with a `rewrite ... last`. The favicon is not there at all.

The site's error log, at the level `info`:

```console runnable
$ sudo head -n 3 /var/log/nginx/blog-error.log
2026/10/31 20:58:29 [info] 485#485: *30 client 192.168.10.1 closed keepalive connection
2026/10/31 20:58:29 [info] 488#488: *31 client 192.168.10.1 closed keepalive connection
2026/10/31 20:58:29 [info] 486#486: *32 client 192.168.10.1 closed keepalive connection
```

`error_log FILE LEVEL` writes that level and the ones above it:

| Level | What it adds |
| --- | --- |
| `emerg`, `alert`, `crit` | nginx cannot run, or a worker died, or ran out of connections |
| `error` | A request failed: a file not found, a back end that did not answer. The default |
| `warn` | Something that works but is likely wrong, as a `conflicting server name` |
| `notice` | Signals and the processes they start and stop |
| `info` | Each connection a client closed: on a busy server, a line for every client |
| `debug` | Each step of each request, from a build with `--with-debug` |

`info` is for looking at a problem, not for every day. The sites and their names, from the whole configuration:

```console runnable
$ sudo nginx -T 2>/dev/null | grep -E "^\s*(server_name|listen)" | sort | uniq -c
      1     listen 80 default_server;
      1     listen 8080;
      3     listen 80;
      1     server_name _;
      1     server_name blog.test;
      1     server_name shop.test;
      1     server_name www.shop.test;
```

## Cleaning up

```console runnable
$ sudo systemctl stop nginx
```

```mistakes
- **`root` set to the directory a location names.** `location /images/ { root /srv/images; }` looks for `/srv/images/images/a.png`: `root` keeps the location's prefix. Use `root /srv`, or `alias /srv/images/`.
- **An `alias` with a slash on one side only.** `location /pics/ { alias /srv/pics; }` makes `/srv/picsa.txt`. End both with `/`, or neither.
- **Counting on a long prefix to beat a regular expression.** `location /images/` loses `/images/a.png` to any `location ~ \.png$`. Give the prefix `^~` when its URLs must stay there.
- **A second `default_server` for the same address and port.** It is `a duplicate default server`, and the test fails. Take the link of Ubuntu's `default` site away, or put `default_server` in that one alone.
- **Thinking `server_name _` makes a block the default.** `_` is a name no client sends, nothing more; a block without `default_server` is the default only if it is the first nginx reads.
- **`log_format` inside a `server` block.** It is `not allowed here`; it belongs in `http`, which a file in `conf.d` or at the top of a site's file is in.
- **`rewrite` for the redirect of a whole site.** `return 301 http://shop.test$request_uri;` in a `server` block of its own does it without a regular expression, and keeps the query.
- **Leaving `error_log ... info` on a server in use.** A line for every client that closes a connection fills the disk; `info` is for the hour you look at a problem.
```

```quiz
id: sites-server-name-order
question: "One block has `server_name www.shop.test;`, another `server_name *.shop.test;`, a third `server_name ~^www\\..+$;`. Which answers `Host: www.shop.test`?"
options:
  - text: "The one with the exact name"
    correct: true
  - "The wildcard, as it is checked first"
  - "The regular expression, as it is the most specific"
  - "The first of the three in the files"
explain: "Exact names come first, then the longest leading wildcard, then the longest trailing one, then the regular expressions in their order. The order of the files counts only among regular expressions, and for the default server."
```

```quiz
id: sites-default-server
question: "Two `server` blocks listen on `80`, neither with `default_server`: `server_name a.test;` in `sites-enabled/alpha` and `server_name b.test;` in `sites-enabled/beta`. A request comes with `Host: other.test`. Which block answers?"
options:
  - text: "`a.test`'s, as nginx read `alpha` first"
    correct: true
  - "Neither: nginx closes the connection"
  - "The one with the longest `server_name`"
  - "nginx's built-in default page"
explain: "Without `default_server`, the first block read for the address and port is the default. `include sites-enabled/*` reads the files in the order of their names, so `alpha` comes before `beta`."
```

```quiz
id: sites-444
question: "What does a client get from `return 444;`?"
options:
  - text: "Nothing: nginx closes the connection without an answer"
    correct: true
  - "An answer with the status `444`"
  - "`403 Forbidden`"
  - "A `RST` before the request is read"
explain: "`444` is nginx's own: no status line, no header, the connection closed. curl calls it an empty reply, exit status 52, and the access log still writes `444`."
```

```quiz
id: sites-location-regex
question: "A site has `location /images/ { ... }` and `location ~ \\.png$ { ... }`. Which answers `/images/logo.png`?"
options:
  - text: "`~ \\.png$`: a regular expression that matches beats any prefix"
    correct: true
  - "`/images/`, as the longest prefix"
  - "Whichever comes first in the file"
  - "Neither: nginx answers `404`"
explain: "nginx keeps the longest prefix, then tries the regular expressions, and the first that matches wins. Only `^~ /images/` would keep them out."
```

```quiz
id: sites-alias-root
question: "In `location /pics/ { alias /srv/pics/; }`, which file does `/pics/cat.jpg` read? And with `root /srv;` in place of the `alias`?"
options:
  - text: "`/srv/pics/cat.jpg` both times"
    correct: true
  - "`/srv/pics/pics/cat.jpg` with `alias`, `/srv/pics/cat.jpg` with `root`"
  - "`/srv/pics/cat.jpg` with `alias`, `/srv/cat.jpg` with `root`"
  - "`/srv/pics/cat.jpg` with `alias`; `root` is not allowed in a `location`"
explain: "`alias` replaces `/pics/` with `/srv/pics/`; `root` adds the whole URL, `/pics/cat.jpg`, to `/srv`. They meet here because the directory is named like the prefix."
```

```quiz
id: sites-rewrite-last
question: "`rewrite ^/p/(.*)$ /posts/$1 last;` A client asks for `/p/first.html`. What does it get?"
options:
  - text: "The page of `/posts/first.html`, with a `200`, and never learns of the new URL"
    correct: true
  - "A `301` to `/posts/first.html`"
  - "A `302` to `/posts/first.html`"
  - "A `404`, as `last` ends the processing"
explain: "`last` changes the URL inside nginx and searches the locations again; only `redirect` and `permanent` send the client a status of 3xx."
```

```quiz
id: sites-request-uri
question: "A client asks for `/a%20b?x=1`. What are `$uri` and `$request_uri`?"
options:
  - text: "`/a b` and `/a%20b?x=1`"
    correct: true
  - "`/a%20b` and `/a%20b`"
  - "`/a b?x=1` and `/a%20b`"
  - "Both `/a%20b?x=1`"
explain: "`$uri` is the path decoded, without the query, and changes with rewrites; `$request_uri` is the target as it came, query and all."
```

```quiz
id: sites-log-format
question: "Where may `log_format` stand?"
options:
  - text: "In `http` alone: in `nginx.conf`'s `http` block, a file in `conf.d`, or a site's file outside its `server` block"
    correct: true
  - "In any block, as `access_log` may"
  - "In `server` alone, beside the `access_log` that uses it"
  - "In `main`, before `http`"
explain: "A format is defined once for all sites. `conf.d` and `sites-enabled` are read inside `http`, so their top level is `http` too."
```

```task
id: sites-names
title: One name, a redirect and nothing else
goal: |
  In the lab machine, nginx runs with Ubuntu's default site, `/var/www/shop` holds a page, and `/etc/hosts` points `shop.test` and `www.shop.test` at `192.168.10.1`. Serve `/var/www/shop` for `shop.test`; send `www.shop.test` to `http://shop.test` with a `301`, path and query kept; and close the connection, with no answer, for every other name.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; mkdir -p /var/www/shop; echo "<h1>Shop</h1>" > /var/www/shop/index.html; grep -q shop.test /etc/hosts || echo "192.168.10.1 shop.test www.shop.test" >> /etc/hosts; systemctl start nginx'
hints:
  - 'Three `server` blocks: `shop.test` with its `root`, `www.shop.test` with `return 301 http://shop.test$request_uri;`, and a `listen 80 default_server;` block with `return 444;`.'
  - 'Only one block may be the `default_server` of port 80: take away the link `/etc/nginx/sites-enabled/default`.'
  - '`curl -s -H "Host: other.test" http://192.168.10.1/; echo $?` prints `52` once the catch-all works.'
checks:
  - name: pc1 gets the shop for shop.test
    run: |
      lab run 'for i in $(seq 20); do a=$(ip netns exec pc1 curl -s -m 1 http://shop.test/); [ "$a" = "<h1>Shop</h1>" ] && break; sleep 0.5; done; echo "$a"'
    expect: "<h1>Shop</h1>"
  - name: www.shop.test redirects to shop.test with its path and query
    run: |
      lab run 'for i in $(seq 20); do r=$(curl -s -o /dev/null -w "%{http_code} %{redirect_url}" "http://www.shop.test/a/b?x=1"); [ "$r" = "301 http://shop.test/a/b?x=1" ] && break; sleep 0.5; done; echo "$r"'
    expect: "301 http://shop.test/a/b?x=1"
  - name: other names get no answer
    run: |
      lab run 'curl -s -m 2 -H "Host: other.test" http://192.168.10.1/ >/dev/null; echo "curl exit $?"'
    expect: curl exit 52
solution: |
  lab run 'printf "%s\n" "server {" "    listen 80;" "    server_name shop.test;" "    root /var/www/shop;" "}" "server {" "    listen 80;" "    server_name www.shop.test;" "    return 301 http://shop.test\$request_uri;" "}" "server {" "    listen 80 default_server;" "    server_name _;" "    return 444;" "}" > /etc/nginx/sites-available/shop; rm /etc/nginx/sites-enabled/default; ln -s /etc/nginx/sites-available/shop /etc/nginx/sites-enabled/; nginx -t -q && systemctl reload nginx'
```

```task
id: sites-locations
title: A listing and a refusal
goal: |
  In the lab machine, nginx serves `docs.test` from `/etc/nginx/sites-available/docs`, with its `root` in `/var/www/docs`. Make `/downloads/` serve the files of `/srv/downloads`, with a listing of them, and refuse every URL that ends in `.bak` with `403`, in every directory of the site, `/downloads/` included.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; mkdir -p /var/www/docs /srv/downloads; echo "<h1>Docs</h1>" > /var/www/docs/index.html; echo old notes > /var/www/docs/notes.bak; echo quarterly report > /srv/downloads/report.txt; echo old report > /srv/downloads/report.bak; grep -q docs.test /etc/hosts || echo "192.168.10.1 docs.test" >> /etc/hosts; printf "%s\n" "server {" "    listen 80;" "    server_name docs.test;" "    root /var/www/docs;" "}" > /etc/nginx/sites-available/docs; ln -sf /etc/nginx/sites-available/docs /etc/nginx/sites-enabled/docs; systemctl start nginx'
hints:
  - '`location /downloads/ { alias /srv/downloads/; autoindex on; }`: `alias` puts the directory in place of the prefix.'
  - 'A regular expression location, `location ~ \.bak$ { deny all; }`, beats the prefix `/downloads/` for the files under it, unless that prefix has `^~`.'
  - 'Write the file again with `sudo tee`, then `sudo nginx -t && sudo systemctl reload nginx`.'
checks:
  - name: /downloads/ lists the files of /srv/downloads
    run: |
      lab run 'for i in $(seq 20); do a=$(curl -s http://docs.test/downloads/ | grep -o "href=\"report.txt\""); [ -n "$a" ] && break; sleep 0.5; done; echo "$a"'
    expect: href="report.txt"
  - name: /downloads/report.txt is the file from /srv/downloads
    run: |
      lab run 'curl -s http://docs.test/downloads/report.txt'
    expect: quarterly report
  - name: .bak files are refused, at the top and under /downloads/
    run: |
      lab run 'for u in /notes.bak /downloads/report.bak; do curl -s -o /dev/null -w "%{http_code} " http://docs.test$u; done; echo'
    expect: "403 403"
solution: |
  lab run 'printf "%s\n" "server {" "    listen 80;" "    server_name docs.test;" "    root /var/www/docs;" "    location /downloads/ {" "        alias /srv/downloads/;" "        autoindex on;" "    }" "    location ~ \\.bak\$ {" "        deny all;" "    }" "}" > /etc/nginx/sites-available/docs; nginx -t -q && systemctl reload nginx'
```

```task
id: sites-rewrite-log
title: A short URL and a log of its own
goal: |
  In the lab machine, nginx serves `blog.test` from `/etc/nginx/sites-available/blog`, with its posts in `/var/www/blog/posts`. Make `/p/NAME` serve `/posts/NAME` inside nginx, with a `200` and no redirect. Log the site's requests to `/var/log/nginx/blog-timing.log`, in a format of your own named `timing`: the client's address, the status, the time the request took, and the request target as the client sent it, separated by spaces, as `192.168.10.11 200 0.000 /p/first.html`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; mkdir -p /var/www/blog/posts; echo "<h1>Blog</h1>" > /var/www/blog/index.html; echo "<h1>first post</h1>" > /var/www/blog/posts/first.html; grep -q blog.test /etc/hosts || echo "192.168.10.1 blog.test" >> /etc/hosts; printf "%s\n" "server {" "    listen 80;" "    server_name blog.test;" "    root /var/www/blog;" "}" > /etc/nginx/sites-available/blog; ln -sf /etc/nginx/sites-available/blog /etc/nginx/sites-enabled/blog; systemctl start nginx'
hints:
  - '`rewrite ^/p/(.*)$ /posts/$1 last;` in the `server` block changes the URL without telling the client.'
  - '`log_format timing "$remote_addr $status $request_time $request_uri";` belongs in `http`: at the top of the blog''s file, outside `server`, or in a file in `conf.d`.'
  - '`access_log /var/log/nginx/blog-timing.log timing;` in the `server` block. In a `printf` or an `echo`, write `\$` for each `$` the shell should leave alone.'
checks:
  - name: /p/first.html is the first post, with a 200
    run: |
      lab run 'for i in $(seq 20); do r=$(printf "%s %s" "$(curl -s http://blog.test/p/first.html)" "$(curl -s -o /dev/null -w "%{http_code}" http://blog.test/p/first.html)"); [ "$r" = "<h1>first post</h1> 200" ] && break; sleep 0.5; done; echo "$r"'
    expect: "<h1>first post</h1> 200"
  - name: pc1's request is in blog-timing.log in the timing format
    run: |
      lab run 'ip netns exec pc1 curl -s -o /dev/null http://blog.test/p/first.html; for i in $(seq 20); do tail -n 1 /var/log/nginx/blog-timing.log 2>/dev/null | grep -qE "^192\.168\.10\.11 200 [0-9]+\.[0-9]{3} /p/first\.html$" && break; sleep 0.25; done; tail -n 1 /var/log/nginx/blog-timing.log 2>/dev/null | sed -E "s/ [0-9]+\.[0-9]{3} / TIME /"'
    expect: 192.168.10.11 200 TIME /p/first.html
solution: |
  lab run 'printf "%s\n" "log_format timing \"\$remote_addr \$status \$request_time \$request_uri\";" "server {" "    listen 80;" "    server_name blog.test;" "    root /var/www/blog;" "    access_log /var/log/nginx/blog-timing.log timing;" "    rewrite ^/p/(.*)\$ /posts/\$1 last;" "}" > /etc/nginx/sites-available/blog; nginx -t -q && systemctl reload nginx'
```
