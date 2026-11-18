---
id: files-from-disk
title: From a URL to a file
summary: "How nginx turns the path of a request into a file name: root adds the whole URI to a directory, alias puts a directory in place of the location's prefix, and a regular-expression location makes alias a complete path. Where each may go and how a location inherits root, the default root no one sets, the trailing-slash mismatch, and what nginx answers and logs when a file is missing, unreadable, a directory asked for without its slash, or asked for with POST or DELETE."
minutes: 40
objectives:
  - Build the file path for a URI under `root`, say where `root` may appear, and how a location inherits it
  - Explain the default `root html` and where it points on nginx.org's package
  - Replace a location's prefix with `alias`, in a prefix location and in a regular-expression location, and avoid the trailing-slash mismatch
  - Read a 404, a 403 and a 405 for a static file and the error log line behind each
  - Explain the 301 nginx sends for a directory asked for without its slash
sources:
  - title: "nginx: root"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#root
  - title: "nginx: alias"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#alias
  - title: "nginx: Beginner's Guide, Serving Static Content"
    url: https://nginx.org/en/docs/beginners_guide.html#static
  - title: "NGINX docs: Serving Static Content"
    url: https://docs.nginx.com/nginx/admin-guide/web-server/serving-static-content/
  - title: "nginx CHANGES (CVE-2026-15176 in 1.31.7)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: ngx_http_static_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_static_module.c
resources:
  - title: "nginx security advisories"
    url: https://nginx.org/en/security_advisories.html
    kind: reference
    note: "Every advisory with the versions it affects; the alias bugs of 2026 are on it."
---

## How a request becomes a file

[[what-nginx-is]] ended with nginx serving a folder of files in front of an application, and the Linux course's nginx lessons served a site with `root`, `alias`, `autoindex` and `try_files` on Ubuntu's package. This module goes through every directive nginx has for serving files, on nginx.org's 1.31.8, and shows each one working.

When a request reaches a `location` that hands it to nothing else (no `proxy_pass`, no `return`), nginx's content modules take it in turn:

| The URI | Who answers | Lesson |
| --- | --- | --- |
| Ends in `/`, such as `/docs/` | `random_index` if it is on, then `index`, then `autoindex` if it is on, else 403 | The next lesson |
| Anything else, such as `/docs/guide.html` | The static module: it opens the file and sends it | This one |

Both build a **file path** from the URI and the `root` or `alias` in force. This lesson is that path.

The locations here are prefix locations: `location / { }` matches every URI, `location /images/ { }` every URI that starts with `/images/`, and when several match, nginx takes the longest. [[servers-and-locations]] has every kind of location and the order nginx tries them in.

## A site to serve

```console runnable
$ mkdir -p ~/lab/site/images ~/lab/site/docs; echo hello > ~/lab/site/hello.txt; echo 'a cat' > ~/lab/site/images/cat.txt; echo 'the docs' > ~/lab/site/docs/index.html; namei -l ~/lab/site/images/cat.txt
f: /home/learner/lab/site/images/cat.txt
drwxr-xr-x root    root    /
drwxr-xr-x root    root    home
drwxr-x--x learner learner learner
drwxr-xr-x learner learner lab
drwxr-xr-x learner learner site
drwxr-xr-x learner learner images
-rw-r--r-- learner learner cat.txt
```
<!-- capture: the modes along the path, in particular drwxr-x--x on /home/learner -->

**`namei -l`** walks a path one component at a time and prints each one's mode, owner and group. nginx's workers run as the user `nginx`, and to open the file they need **`x`** (search) on every directory on the way and **`r`** on the file. The learner's home is `drwxr-x--x`: others may pass through it but not list it, which is all a worker needs. Everything below it is `755` and `644`, the shell's defaults.

## root

| Syntax | Default | Context |
| --- | --- | --- |
| `root path;` | `root html;` | `http`, `server`, `location`, `if in location` |

"A path to the file is constructed by merely adding a URI to the value of the root directive" ([root](https://nginx.org/en/docs/http/ngx_http_core_module.html#root)). Two servers, one with a `root` and one without:

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/site;

    location / {
    }

    location /images/ {
    }
}

server {
    listen 80;
    server_name example.test;
}
EOF
```

- **`listen 80;`** and **`server_name static.example.test;`**: a server on port 80 for requests whose `Host` header says `static.example.test`. curl sends the host of the URL in that header, and the lab's `/etc/hosts` points every `.test` name at 127.0.0.1.
- **`root /home/learner/lab/site;`** in the server: every location in it that sets no `root` of its own uses this one.
- **`location / { }`** and **`location /images/ { }`**: empty, so both inherit the server's `root`. They are here to show that inheritance; without them the server's own configuration would serve every request the same way.
- The second server, **`example.test`**, sets no `root` at all.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/hello.txt)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://static.example.test/hello.txt http://static.example.test/images/cat.txt
hello
a cat
```

`nginx -s reload` returns before the new workers take over ([[what-nginx-is]] watched a reload step by step), so the loop asks for `/hello.txt` every quarter of a second until it answers 200, ten seconds at most. Until then the old workers answer, with the stock server that gets every name it does not know, and it has no `hello.txt`. In curl, **`-sS`** hides the progress meter but still shows errors, **`-m 10`** gives up after ten seconds, **`-o /dev/null`** throws the body away and **`-w '%{http_code}'`** prints the status code instead.

`/hello.txt` was `/home/learner/lab/site` + `/hello.txt`, and `/images/cat.txt` was `/home/learner/lab/site` + `/images/cat.txt`: the whole URI, `/images/` included, goes after the root. A file that is not there:

```console runnable
$ curl -sS -m 10 -i http://static.example.test/images/dog.txt; tail -n 1 /var/log/nginx/error.log
HTTP/1.1 404 Not Found
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 10:40:02 GMT
Content-Type: text/html
Content-Length: 153
Connection: keep-alive

<html>
<head><title>404 Not Found</title></head>
<body>
<center><h1>404 Not Found</h1></center>
<hr><center>nginx/1.31.8</center>
</body>
</html>
2026/11/16 10:40:02 [error] 1311#1311: *5 open() "/home/learner/lab/site/images/dog.txt" failed (2: No such file or directory), client: 127.0.0.1, server: static.example.test, request: "GET /images/dog.txt HTTP/1.1", host: "static.example.test"
```
<!-- capture: the 404 headers and the 153-byte built-in page; the error log line's path -->

**`-i`** prints the response's status line and headers before its body.

- **`HTTP/1.1 404 Not Found`**: the status line. **`Server: nginx/1.31.8`** names the server and its version, which [[headers-and-cors]] hides with `server_tokens`. **`Date`** is when nginx answered.
- **`Content-Type: text/html`** and **`Content-Length: 153`**: the body is nginx's own built-in error page, 153 bytes of HTML with the version in its last line. Lesson 3 replaces it with a page of your own.
- **`Connection: keep-alive`**: the connection stays open for another request.

The error log line, which the learner can read without `sudo` as a member of the group `adm`, says exactly which file nginx looked for:

| Part | Meaning |
| --- | --- |
| `2026/11/16 10:40:02 [error]` | When, and the level: `error`, a request that failed |
| `1311#1311:` | The worker's process ID and thread ID |
| `*5` | The connection's serial number, the same on every line about it |
| `open() "/home/learner/lab/site/images/dog.txt" failed` | The system call and the path it was given: the root plus the URI |
| `(2: No such file or directory)` | The error number the kernel returned, `ENOENT`, and its text |
| `client:`, `server:`, `request:`, `host:` | Who asked, which `server_name` handled it, the request line, the `Host` header |

When a site answers 404 for a file you can see on disk, this line is the first thing to read: the path in it is the one nginx built, and it is usually not the one you meant. [[logging]] shows how to turn these lines off for files that are expected to be missing, with `log_not_found`.

### Where root goes, and the one no one sets

`root` may go in `http`, `server`, `location` and `if` inside a location, and a location without its own takes the one from the level above, as both locations here took the server's. A `root` in a location replaces it for that location only.

The second server has no `root` anywhere, so it uses the default, `root html;`. A relative path in `root` is relative to nginx's **prefix**, the folder it was built with:

```console runnable
$ nginx -V 2>&1 | grep -o -- '--prefix=[^ ]*'; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/hello.txt; tail -n 1 /var/log/nginx/error.log | grep -o 'open() "[^"]*" failed ([^)]*)'
--prefix=/etc/nginx
404
open() "/etc/nginx/html/hello.txt" failed (2: No such file or directory)
```
<!-- capture: the package's --prefix and the path of the default root -->

`nginx -V` prints the build's `configure` arguments on stderr, so `2>&1` sends them into `grep`, and **`grep -o -- '--prefix=[^ ]*'`** prints only the prefix (the `--` stops `grep` reading `--prefix` as an option of its own). On nginx.org's package the prefix is `/etc/nginx`, so the default root is `/etc/nginx/html`, a folder this package does not have: its stock site is `/usr/share/nginx/html`, set by `root` in `default.conf`. On a build from source with the default prefix, the same server would serve `/usr/local/nginx/html`. Set `root` in every server, so the answer never depends on how nginx was built.

`root` may also hold variables, `root /srv/sites/$host;` for one folder per site name, except `$document_root` and `$realpath_root`, which are computed from `root` itself. [[variables-and-maps]] covers variables.

## The classic root mistake

A folder of pictures, served under `/images/`, with the folder's own path as the `root`:

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/site;

    location / {
    }

    location /images/ {
        root /home/learner/lab/site/images;
    }

    location /pics/ {
        alias /home/learner/lab/site/images/;
    }

    location /photos/ {
        alias /home/learner/lab/site/images;
    }

    location ~ ^/thumbs/(\w+)\.txt$ {
        alias /home/learner/lab/site/images/$1.txt;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/pics/cat.txt)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for u in /images/cat.txt /pics/cat.txt /photos/cat.txt /thumbs/cat.txt; do printf '%-16s %s\n' "$u" "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test$u)"; done; grep -o 'open() "[^"]*"' /var/log/nginx/error.log | tail -n 2
/images/cat.txt  404
/pics/cat.txt    200
/photos/cat.txt  404
/thumbs/cat.txt  200
open() "/home/learner/lab/site/images/images/cat.txt"
open() "/home/learner/lab/site/images/imagescat.txt"
```
<!-- capture: the four codes, and the two paths of the failures in this order -->

The new configuration has no `example.test` server, so that name falls back to the stock server again. The loop waits for `/pics/`, which only the new configuration serves, then `printf '%-16s %s\n'` prints each URI padded to 16 characters beside its code.

**`/images/cat.txt` is 404.** `root` adds the whole URI, so the path is `/home/learner/lab/site/images` + `/images/cat.txt`, with `images` twice. `root` names the folder *above* the one the location is named after: `root /home/learner/lab/site;`, which the location would have inherited anyway.

## alias

| Syntax | Default | Context |
| --- | --- | --- |
| `alias path;` | none | `location` |

"Defines a replacement for the specified location" ([alias](https://nginx.org/en/docs/http/ngx_http_core_module.html#alias)): nginx cuts the location's prefix off the URI and puts the alias in its place.

- **`/pics/cat.txt` is 200.** The location is `/pics/`; the rest of the URI is `cat.txt`; the path is `/home/learner/lab/site/images/` + `cat.txt`. `alias` is for a URL whose folder has another name on disk, as here, where `/pics/` lives in `images`.
- **`/photos/cat.txt` is 404**, and the log says why: `/home/learner/lab/site/images` + `cat.txt` is `imagescat.txt`. nginx joins the two strings as they are, so the location and the alias must both end in `/`, or neither.
- **`/thumbs/cat.txt` is 200.** `location ~` takes a case-sensitive regular expression instead of a prefix, and "If alias is used inside a location defined with a regular expression then its value specifies a complete file path" (0.7.40). The regular expression `^/thumbs/(\w+)\.txt$` captures `cat` as `$1` ([[the-configuration-language]] covered captures), and the alias builds the whole path from it, `/home/learner/lab/site/images/cat.txt`. Without `$1` in the alias, every URI the location matches would get the same file. Since 1.31.5 the same holds in a predicate location, which [[servers-and-locations]] introduces.

When the location's name is the last part of the alias, as `location /images/ { alias /home/learner/lab/site/images/; }` would be, the docs say to use `root` instead, `root /home/learner/lab/site;`: the same file, and nothing to cut.

`alias` is where nginx's file serving has had its worst bugs. A location without its final slash and an alias with one, `location /pics` with `alias .../images/;`, lets `/pics../hello.txt` climb out of the folder: the alias traversal that [[hardening-nginx]] exploits and `gixy` finds. And CVE-2026-15176, a buffer overflow with `alias` when a `rewrite` had changed the URI, was in every version from 0.1.29 until 1.31.7 and 1.30.6 fixed it in October 2026. The lab's 1.31.8 has the fix.

## When nginx does not send the file

```console runnable
$ echo secret > ~/lab/site/secret.txt; chmod 600 ~/lab/site/secret.txt; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://static.example.test/secret.txt; tail -n 1 /var/log/nginx/error.log | grep -o 'open() .*Permission denied)'
403
open() "/home/learner/lab/site/secret.txt" failed (13: Permission denied)
```

`chmod 600` leaves the file readable by the learner only. The worker, running as `nginx`, gets `EACCES`, error 13, from `open()`, and nginx answers **403 Forbidden**. A 403 on a file that exists is nearly always this: a mode, or a directory on the way without `x` for others.

```console runnable
$ curl -sS -m 10 -i http://static.example.test/docs
HTTP/1.1 301 Moved Permanently
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 10:41:10 GMT
Content-Type: text/html
Content-Length: 169
Location: http://static.example.test/docs/
Connection: keep-alive

<html>
<head><title>301 Moved Permanently</title></head>
<body>
<center><h1>301 Moved Permanently</h1></center>
<hr><center>nginx/1.31.8</center>
</body>
</html>
```
<!-- capture: the 301 and the Location header with the host and the slash added -->

`/docs` is a directory. The static module found it, saw it was not a file, and sent **`301 Moved Permanently`** with **`Location: http://static.example.test/docs/`**: the same URI with a slash, which the next lesson's `index` then answers. A browser follows it without a word; the slash matters, because relative links in `docs/index.html` resolve against `/docs/`, not against `/`. nginx made the `Location` absolute from the request's `Host`; [[rewrites-and-redirects]] covers `absolute_redirect` and the other directives that shape it.

```console runnable
$ for m in GET POST DELETE; do printf '%-6s %s %s\n' $m "$(curl -sS -m 10 -X $m -o /dev/null -w '%{http_code}' http://static.example.test/hello.txt)" "$(curl -sS -m 10 -X $m -o /dev/null -w '%{http_code}' http://static.example.test/missing.txt)"; done; curl -sS -m 10 -I http://static.example.test/hello.txt | head -n 1
GET    200 404
POST   405 404
DELETE 405 405
HTTP/1.1 200 OK
```
<!-- capture: the six codes and the HEAD status line -->

**`-X`** sets the request method; each line shows the code for `hello.txt`, which exists, then for `missing.txt`, which does not. **`-I`** sends a **`HEAD`**, which asks for the headers a `GET` would get, without the body (`-X HEAD` would make curl wait for a body that never comes). The static module serves `GET` and `HEAD`. It refuses every other method with **`405 Not Allowed`**, with one wrinkle in the order it checks: **`POST`** is refused only after the file has been found, so a `POST` to a missing file is 404, while **`DELETE`**, like `PUT`, is refused before nginx looks. A site that should accept uploads needs a handler for them, an application behind `proxy_pass` or the WebDAV module that [[fastcgi-uwsgi-and-scgi]] shows.

| Answer | Cause | Error log |
| --- | --- | --- |
| 404 Not Found | No such file, or a directory on the way is missing | `open() "..." failed (2: No such file or directory)` |
| 403 Forbidden | The worker may not read the file, or pass a directory | `open() "..." failed (13: Permission denied)` |
| 301 Moved Permanently | The URI names a directory and lacks its final `/` | nothing |
| 405 Not Allowed | A method other than `GET` and `HEAD` | nothing |

```mistakes
- **Setting `root` to the folder the location is named after.** `location /images/ { root /srv/images; }` reads `/srv/images/images/...`. Name the folder above it, or use `alias`.
- **A slash on one side of `alias` only.** `location /pics/` with `alias /srv/img;` reads `/srv/imgcat.txt`; `location /pics` with `alias /srv/img/;` lets `/pics../` escape the folder. End both with `/`.
- **An `alias` in a regular-expression location without a capture.** The alias is the complete path there, so every URI the location matches gets that one file.
- **Leaving `root` out of a server.** It falls back to `html` under the prefix: `/etc/nginx/html` on this package, nothing at all here.
- **Reading a 403 as a configuration error.** It is nearly always a file mode or a directory without `x`; the error log's `(13: Permission denied)` says so.
- **Checking a change the moment `nginx -s reload` returns.** The old workers answer for a moment more; wait for the new behaviour.
```

## Practice

```quiz
id: ff-root-path
question: "With `location /i/ { root /data/w3; }`, which file does a request for `/i/top.gif` read?"
options:
  - /data/w3/top.gif
  - text: /data/w3/i/top.gif
    correct: true
  - /data/w3/i/i/top.gif
  - /i/top.gif under the server's root
explain: "root adds the whole URI, /i/ included, to its path."
```

```quiz
id: ff-alias-path
question: "With `location /i/ { alias /data/w3/images/; }`, which file does `/i/top.gif` read?"
options:
  - text: /data/w3/images/top.gif
    correct: true
  - /data/w3/images/i/top.gif
  - /data/w3/i/top.gif
  - /data/w3/imagestop.gif
explain: "alias replaces the location's prefix, /i/, with its own path."
```

```quiz
id: ff-slash
question: "`location /pics/ { alias /srv/img; }` answers 404 for `/pics/a.png`, which exists as `/srv/img/a.png`. What does the error log show nginx tried to open?"
options:
  - /srv/img/a.png
  - /srv/img/pics/a.png
  - text: /srv/imga.png
    correct: true
  - /srv/img/
explain: "The prefix /pics/ is replaced by /srv/img with no slash between them. End both with /."
```

```quiz
id: ff-403
question: "A file exists under the root and nginx answers 403 for it, with `(13: Permission denied)` in the error log. What is the likely cause?"
options:
  - The location has no index directive
  - The file's MIME type is unknown
  - text: The worker's user, nginx, may not read the file or pass through a directory on its path
    correct: true
  - The request used HTTP/1.0
explain: "The worker needs r on the file and x on every directory above it."
```

```quiz
id: ff-methods
question: "Which requests does the static module answer with 405 Not Allowed? Choose all that apply."
options:
  - text: POST to a file that exists
    correct: true
  - text: POST to a file that does not exist
    why: "POST is refused only after the file is found, so a missing file is 404."
  - text: DELETE to any path
    correct: true
  - HEAD to a file that exists
explain: "GET and HEAD are served; other methods are refused, POST only once the file is found."
```

```task
id: ff-media
title: Media under another name
goal: |
  Requests for `www.example.test` on port 80 are files from `/home/learner/lab/www`, except that URLs under `/media/` are files from `/home/learner/lab/files/`: `/media/song.txt` must answer `a song` (the file `/home/learner/lab/files/song.txt`), and `/about.txt` must answer `about us`. Write the server in `/etc/nginx/conf.d/media.conf` and apply it.
setup: |
  mkdir -p /home/learner/lab/www /home/learner/lab/files
  echo 'about us' > /home/learner/lab/www/about.txt
  echo 'a song' > /home/learner/lab/files/song.txt
hints:
  - "The folder's name on disk, `files`, is not the one in the URL, `media`: that is a job for `alias`."
  - "`location /media/ { alias /home/learner/lab/files/; }`, with a slash at the end of both."
checks:
  - name: /media/song.txt is the file in /home/learner/lab/files
    run: curl -sS -m 10 http://www.example.test/media/song.txt
    expect: a song
    within: 30
  - name: /about.txt comes from /home/learner/lab/www
    run: curl -sS -m 10 http://www.example.test/about.txt
    expect: about us
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/media.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/www;

      location /media/ {
          alias /home/learner/lab/files/;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ff-root-fix
title: Fix the doubled folder
goal: |
  `/etc/nginx/conf.d/api-docs.conf` serves `api.example.test`, and its manual is in `/home/learner/lab/manual/docs/`, but `/docs/guide.txt` answers 404. Find in the error log which file nginx tried, and fix the `root` in the `/docs/` location so that `/docs/guide.txt` answers `the guide`. Keep `root`: do not use `alias` in that file.
setup: |
  mkdir -p /home/learner/lab/manual/docs
  echo 'the guide' > /home/learner/lab/manual/docs/guide.txt
  sudo tee /etc/nginx/conf.d/api-docs.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;

      location /docs/ {
          root /home/learner/lab/manual/docs;
      }
  }
  EOF
  sudo nginx -t 2>/dev/null && sudo nginx -s reload
hints:
  - "`curl -sS -m 10 http://api.example.test/docs/guide.txt; tail -n 1 /var/log/nginx/error.log` shows the path nginx built."
  - "`root` adds the whole URI, `/docs/guide.txt`, so it must name the folder above `docs`."
checks:
  - name: /docs/guide.txt answers the guide
    run: curl -sS -m 10 http://api.example.test/docs/guide.txt
    expect: the guide
    within: 30
  - name: api-docs.conf uses root, not alias
    run: |
      f=/etc/nginx/conf.d/api-docs.conf
      if grep -qE '^[[:space:]]*alias[[:space:]]' $f; then echo "api-docs.conf uses alias"; else sed -n 's/^[[:space:]]*\(root[[:space:]][^;]*;\).*/\1/p' $f | tr -s ' \t' '  '; fi
    match: 'root /home/learner/lab/manual/?;'
solution: |
  sudo sed -i 's|root /home/learner/lab/manual/docs;|root /home/learner/lab/manual;|' /etc/nginx/conf.d/api-docs.conf
  sudo nginx -t && sudo nginx -s reload
```
