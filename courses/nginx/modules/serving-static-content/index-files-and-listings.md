---
id: index-files-and-listings
title: Index files and listings
summary: "What nginx answers for a URI that ends in a slash: index tries its files in order and makes an internal redirect to the first it finds, which can land the request in another location; random_index picks a file at random; autoindex lists the folder as HTML, JSON, JSONP or XML; and with none of them, a folder is 403 and a missing one 404."
minutes: 35
objectives:
  - Give `index` several names, a variable and an absolute last element, and say what each does
  - Explain why an index file is an internal redirect, and predict the location that serves it
  - Tell a 403 for a folder with no index from a 404 for a missing folder, by their error log lines
  - Turn on `random_index`, and check that the build has it with `nginx -V`
  - List a folder with `autoindex` in each `autoindex_format`, and set `autoindex_exact_size` and `autoindex_localtime`
sources:
  - title: "nginx: Module ngx_http_index_module"
    url: https://nginx.org/en/docs/http/ngx_http_index_module.html
  - title: "nginx: Module ngx_http_random_index_module"
    url: https://nginx.org/en/docs/http/ngx_http_random_index_module.html
  - title: "nginx: Module ngx_http_autoindex_module"
    url: https://nginx.org/en/docs/http/ngx_http_autoindex_module.html
  - title: "nginx source: ngx_http_autoindex_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_autoindex_module.c
  - title: "nginx source: ngx_http_index_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_index_module.c
---

## Three modules for a slash

A URI that ends in `/` names a folder, and the static module of the last lesson leaves it alone. Three modules answer it instead, in this order:

1. **`random_index`**, when it is on in the location, serves a file from the folder at random.
2. **`index`** tries the index files it is given and serves the first that exists.
3. **`autoindex`**, when it is on, lists the folder.

If none of them answers, nginx refuses with 403. The [index module](https://nginx.org/en/docs/http/ngx_http_index_module.html) is always there; the others are off until a location turns them on.

## index

| Syntax | Default | Context |
| --- | --- | --- |
| `index file ...;` | `index index.html;` | `http`, `server`, `location` |

"Files are checked in the specified order. The last element of the list can be a file with an absolute path." The file names can contain variables. A site with folders that have different index files, one that has none, and a second root for the home page:

```console runnable
$ mkdir -p ~/lab/site/docs ~/lab/site/empty ~/lab/site/old ~/lab/landing; echo 'site home' > ~/lab/site/index.html; echo 'the docs' > ~/lab/site/docs/index.htm; echo 'la doc' > ~/lab/site/docs/index.fr.html; echo 'the landing page' > ~/lab/landing/index.html; find ~/lab -type f | sort
/home/learner/lab/landing/index.html
/home/learner/lab/site/docs/index.fr.html
/home/learner/lab/site/docs/index.htm
/home/learner/lab/site/index.html
```

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/site;
    index index.$arg_lang.html index.html index.htm;

    location = / {
        root /home/learner/lab/landing;
    }

    location /old/ {
        index index.html /index.html;
    }
}
EOF
```

- **`index index.$arg_lang.html index.html index.htm;`** in the server: three names to try, in that order, for every location that sets no `index` of its own. **`$arg_lang`** is the `lang` argument of the query string, so `?lang=fr` makes the first name `index.fr.html`; without it the first name is `index..html`, which never exists. [[variables-and-maps]] lists the variables.
- **`location = / { root /home/learner/lab/landing; }`**: `=` makes a location that matches the URI `/` exactly and nothing else, and it has a root of its own.
- **`location /old/ { index index.html /index.html; }`**: its own list, which replaces the server's, ending in an absolute path.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 http://static.example.test/docs/)" = 'the docs' ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for u in /docs/ '/docs/?lang=fr' / /old/; do printf '%-14s %s\n' "$u" "$(curl -sS -m 10 "http://static.example.test$u")"; done
/docs/         the docs
/docs/?lang=fr la doc
/              site home
/old/          site home
```
<!-- capture: the four answers -->

- **`/docs/`**: `index..html` and `index.html` are not there, `index.htm` is.
- **`/docs/?lang=fr`**: the variable made the first name `index.fr.html`, which is there.
- **`/`** answered `site home`, not `the landing page`, though `location = /` has the landing root. "Using an index file causes an internal redirect, and the request can be processed in a different location." The index module found `/home/learner/lab/landing/index.html`, and then, instead of sending it, changed the URI to `/index.html` and started over. `/index.html` does not match `location = /`, so the server's own root served `/home/learner/lab/site/index.html`. The docs' own example is the same: with `location = / { index index.html; }` and `location / { ... }`, a request for `/` "will actually be processed in the second location as /index.html".
- **`/old/`**: the folder exists and has no `index.html`, so nginx went to the absolute last element, `/index.html`, without checking that it exists: an internal redirect to it, and the site's home.

Because it is an internal redirect, every rule that applies to `/index.html`, its location, its headers, its caching, applies to the index file, and none of those of the location the folder matched.

### No index file

```console runnable
$ for u in /empty/ /nothing/; do curl -sS -m 10 -o /dev/null -w "$u %{http_code}\n" http://static.example.test$u; done; tail -n 2 /var/log/nginx/error.log | sed 's/, client.*//'
/empty/ 403
/nothing/ 404
2026/11/16 10:50:04 [error] 1411#1411: *12 directory index of "/home/learner/lab/site/empty/" is forbidden
2026/11/16 10:50:04 [error] 1411#1411: *13 "/home/learner/lab/site/nothing/index..html" is not found (2: No such file or directory)
```
<!-- capture: the two codes and the two messages, which differ in form -->

`-w` prints `$u` too, because the shell put it into the format before curl saw it. `sed 's/, client.*//'` cuts each log line before its `client:` part, which the last lesson read.

- **`/empty/` is 403.** The folder exists and has none of the index files; `autoindex` is off; nothing answered, and nginx logged **`directory index of "..." is forbidden`**. It refuses rather than lists, because a listing can show files no one meant to publish.
- **`/nothing/` is 404.** When the first index file is missing, the index module checks the folder itself, and there is none: **`"..." is not found`**, naming the first index file it tried, `index..html`, the name the empty `$arg_lang` made.

So a 403 on a URI ending in `/` usually means "there is a folder and no index file", and a 404 means "there is no folder". [[the-configuration-language]] covered why the `/old/` location's `index` replaced the server's list instead of adding to it: an array directive at one level replaces the one above.

## random_index

| Syntax | Default | Context |
| --- | --- | --- |
| `random_index on \| off;` | `random_index off;` | `location` |

The [random index module](https://nginx.org/en/docs/http/ngx_http_random_index_module.html) "picks a random file in a directory to serve as an index file", and it "is processed before the ngx_http_index_module module". It is not built by default (`--with-http_random_index_module`), so check the build first:

```console runnable
$ nginx -V 2>&1 | tr ' ' '\n' | grep -e random_index -e autoindex
--with-http_random_index_module
```

`tr ' ' '\n'` puts each `configure` argument on its own line. nginx.org's packages include the module. `autoindex` is built by default, so it shows up only when a build turns it off, with `--without-http_autoindex_module`.

## autoindex

The [autoindex module](https://nginx.org/en/docs/http/ngx_http_autoindex_module.html) "produces a directory listing", and "Usually a request is passed to the ngx_http_autoindex_module module when the ngx_http_index_module module cannot find an index file."

| Directive | Default | What it sets |
| --- | --- | --- |
| `autoindex on \| off;` | `off` | Whether to list a folder with no index file |
| `autoindex_format html \| xml \| json \| jsonp;` | `html` | The listing's format (1.7.9) |
| `autoindex_exact_size on \| off;` | `on` | For HTML only: sizes in bytes, or rounded to K, M and G |
| `autoindex_localtime on \| off;` | `off` | For HTML only: times in the server's time zone, or in UTC |

All four go in `http`, `server` or `location`. A folder to list, with a hidden file, and a folder of banners for `random_index`:

```console runnable
$ mkdir -p ~/lab/site/files/old ~/lab/site/banner; echo notes > ~/lab/site/files/notes.txt; head -c 20000 /dev/zero > ~/lab/site/files/report.pdf; echo key=1 > ~/lab/site/files/.env; touch -d @1767225600 ~/lab/site/files/* ~/lab/site/files/.env; for x in a b c; do echo $x > ~/lab/site/banner/$x.txt; done; ls -lA --time-style=long-iso ~/lab/site/files
total 32
-rw-r--r-- 1 learner learner     6 2026-01-01 00:00 .env
-rw-r--r-- 1 learner learner     6 2026-01-01 00:00 notes.txt
drwxr-xr-x 2 learner learner  4096 2026-01-01 00:00 old
-rw-r--r-- 1 learner learner 20000 2026-01-01 00:00 report.pdf
```
<!-- capture: the four entries with the fixed time -->

**`head -c 20000 /dev/zero`** writes 20,000 zero bytes, a stand-in for a document. **`touch -d @1767225600`** sets each entry's modification time to that many seconds after 1970, midnight on 1 January 2026 in UTC, so the listings below show the same times on every machine. `ls -lA` lists everything but `.` and `..`, and `--time-style=long-iso` prints the times as `2026-01-01 00:00`.

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/site;

    location /banner/ {
        random_index on;
    }

    location /files/ {
        autoindex on;
    }

    location /short/ {
        alias /home/learner/lab/site/files/;
        autoindex on;
        autoindex_exact_size off;
        autoindex_localtime on;
    }

    location /api/files/ {
        alias /home/learner/lab/site/files/;
        autoindex on;
        autoindex_format jsonp;
    }

    location /xml/files/ {
        alias /home/learner/lab/site/files/;
        autoindex on;
        autoindex_format xml;
    }
}
EOF
```

One folder, listed four ways: `/files/` with the defaults, and three more URLs that reach the same folder through `alias`.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/files/)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for i in $(seq 1 30); do curl -sS -m 10 http://static.example.test/banner/; done | sort | uniq -c
     11 a
      9 b
     10 c
```
<!-- capture: all three letters appear; the counts vary from run to run -->

Thirty requests for `/banner/`, and `sort | uniq -c` counts each answer: every file came up, in proportions that change from run to run. `random_index` skips names that start with a dot and anything that is not a regular file, picks one of the rest, and makes an internal redirect to it, `/banner/b.txt` for example, so the file's own extension sets its type. Its use is small: a random banner or background, with no application behind it.

### The HTML listing

```console runnable
$ curl -sS -m 10 -i http://static.example.test/files/
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 10:52:00 GMT
Content-Type: text/html
Transfer-Encoding: chunked
Connection: keep-alive

<html>
<head><title>Index of /files/</title></head>
<body>
<h1>Index of /files/</h1><hr><pre><a href="../">../</a>
<a href="old/">old/</a>                                               01-Jan-2026 00:00                   -
<a href="notes.txt">notes.txt</a>                                          01-Jan-2026 00:00                   6
<a href="report.pdf">report.pdf</a>                                         01-Jan-2026 00:00               20000
</pre><hr></body>
</html>
```
<!-- capture: the headers (chunked: a listing has no length known in advance) and the listing, line for line -->

- **`Transfer-Encoding: chunked`** instead of a `Content-Length`: nginx builds the listing as it reads the folder and sends it in chunks.
- **`<a href="../">../</a>`** first, a link to the folder above.
- **Folders first**, with a `/` after their names and `-` for a size, then the files, each group in byte order of the names. Names are cut at 50 characters, and a longer one ends in `..>`.
- **The time** is the modification time, `01-Jan-2026 00:00`, and **the size** is in bytes.
- **`.env` is not listed.** autoindex skips every name that starts with a dot. It does not stop anyone fetching it:

```console runnable
$ curl -sS -m 10 http://static.example.test/files/.env
key=1
```

Hidden from the listing is not hidden. A folder with `autoindex on` publishes every file in it to anyone who can guess or read a name; [[access-control-and-auth]] and [[hardening-nginx]] show how to deny dot files and lock a listing down.

### Sizes and time zones

```console runnable
$ curl -sS -m 10 http://static.example.test/short/ | grep href; date +%Z
<h1>Index of /short/</h1><hr><pre><a href="../">../</a>
<a href="old/">old/</a>                                               01-Jan-2026 00:00       -
<a href="notes.txt">notes.txt</a>                                          01-Jan-2026 00:00       6
<a href="report.pdf">report.pdf</a>                                         01-Jan-2026 00:00     20K
UTC
```
<!-- capture: the rounded sizes, and the node's time zone (UTC expected, so the times do not move) -->

- **`autoindex_exact_size off`**: sizes up to 9,999 bytes stay in bytes; above that, kilobytes, megabytes and gigabytes, rounded, so 20,000 bytes is `20K`.
- **`autoindex_localtime on`**: times in the server's local time zone. `date +%Z` names it: this node runs in UTC, so the times did not change. On a server in another zone the column moves by its offset, while the JSON and XML formats below always use UTC.

### JSON, JSONP and XML

```console runnable
$ curl -sS -m 10 -D - http://static.example.test/api/files/ | tr -d '\r'; echo
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 10:52:04 GMT
Content-Type: application/json
Transfer-Encoding: chunked
Connection: keep-alive

[
{ "name":"old", "type":"directory", "mtime":"Thu, 01 Jan 2026 00:00:00 GMT" },
{ "name":"notes.txt", "type":"file", "mtime":"Thu, 01 Jan 2026 00:00:00 GMT", "size":6 },
{ "name":"report.pdf", "type":"file", "mtime":"Thu, 01 Jan 2026 00:00:00 GMT", "size":20000 }
]

$ curl -sS -m 10 http://static.example.test/api/files/ | jq -r '.[] | "\(.type) \(.name) \(.size // "-")"'
directory old -
file notes.txt 6
file report.pdf 20000
```
<!-- capture: the JSON listing and its Content-Type -->

**`-D -`** writes the response headers to standard output, `-` being stdout, and `tr -d '\r'` drops the carriage returns that end each line of the headers and of the listing. The listing's last line has no newline after it, so `echo` adds one before the next prompt. Each entry has a **`name`**, a **`type`** (`directory`, `file`, or `other` for anything else, such as a socket), an **`mtime`** as an HTTP date, and a **`size`** in bytes for files. In **`jq -r`**, `.[]` takes each entry, `"\(.type) ..."` builds a line from its fields, and `.size // "-"` gives `-` where there is no size. A script, or a small page of JavaScript, can draw its own listing from this.

The location asked for `jsonp`, and nginx sent JSON. "When the JSONP format is used, the name of a callback function is set with the callback request argument. If the argument is missing or has an empty value, then the JSON format is used." With the argument:

```console runnable
$ curl -sS -m 10 -D - 'http://static.example.test/api/files/?callback=show' | tr -d '\r' | sed -n -e '/^Content-Type/p' -e '/^\//,$p'; echo
Content-Type: application/javascript
/* callback */
show([
{ "name":"old", "type":"directory", "mtime":"Thu, 01 Jan 2026 00:00:00 GMT" },
{ "name":"notes.txt", "type":"file", "mtime":"Thu, 01 Jan 2026 00:00:00 GMT", "size":6 },
{ "name":"report.pdf", "type":"file", "mtime":"Thu, 01 Jan 2026 00:00:00 GMT", "size":20000 }
]);

$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' 'http://static.example.test/api/files/?callback=alert(1)'
400
```
<!-- capture: the JSONP wrapper and type; the 400 for a callback with parentheses -->

JSONP wraps the JSON in a call to the named function, `show(...)`, served as `application/javascript`, which a page could load with a `<script>` tag from another site, the way pages shared data before CORS ([[headers-and-cors]]). nginx accepts only letters, digits, `_` and `.` in the name, up to 128 characters, and answers **400 Bad Request** for anything else, so a request cannot inject code into the response.

```console runnable
$ curl -sS -m 10 -D - http://static.example.test/xml/files/ | tr -d '\r' | sed -n -e '/^Content-Type/p' -e '/^</,$p'
Content-Type: text/xml; charset=utf-8
<?xml version="1.0"?>
<list>
<directory mtime="2026-01-01T00:00:00Z">old</directory>
<file mtime="2026-01-01T00:00:00Z" size="6">notes.txt</file>
<file mtime="2026-01-01T00:00:00Z" size="20000">report.pdf</file>
</list>
```
<!-- capture: the XML listing and its Content-Type with the charset -->

The XML listing is one element per entry, named for its type, with the time in ISO 8601 and UTC. "The XML output can be transformed using the ngx_http_xslt_module module" into any HTML you like; [[compression-and-response-filters]] loads that module.

```mistakes
- **Putting the landing page's settings in `location = /`.** The index file is an internal redirect to `/index.html`, which that location does not match; put them where `/index.html` lands.
- **Expecting an absolute last `index` element to be checked.** It is a redirect, made whether the file exists or not, and only when the folder exists.
- **Turning on `autoindex` for a folder that holds anything private.** Every name is published; names that start with a dot are hidden from the list, not from download.
- **Reading a 403 on a folder as a permission problem.** `directory index of "..." is forbidden` means no index file and no `autoindex`.
- **Setting `autoindex_exact_size` or `autoindex_localtime` for a JSON or XML listing.** They change only the HTML format.
```

## Practice

```quiz
id: il-order
question: "A request for `/media/` reaches a location with `random_index on;`, `autoindex on;` and the default `index`, and the folder holds `index.html` and `a.jpg`. Who answers?"
options:
  - text: random_index, with one of the two files at random
    correct: true
  - index, with index.html
  - autoindex, with a listing
  - The static module
explain: "random_index runs before index, and autoindex only when index finds nothing."
```

```quiz
id: il-internal
question: "With `location = / { index index.html; }` and `location / { ... }`, which location sends the index file for a request for `/`?"
options:
  - "location = /"
  - text: "location /, as /index.html"
    correct: true
  - Neither; the request is 404
  - Both, one after the other
explain: "An index file is an internal redirect, and /index.html matches location /."
```

```quiz
id: il-403-404
question: "A URI that ends in `/` gets 403 with `directory index of ... is forbidden` in the error log. What is true?"
options:
  - The folder does not exist
  - The worker cannot read the folder
  - text: The folder exists, none of the index files is in it, and autoindex is off
    correct: true
  - The request used POST
explain: "A missing folder is 404, with \"... is not found\"."
```

```quiz
id: il-dotfiles
question: "A folder listed by autoindex holds `.env`. What can a client do?"
options:
  - Nothing; autoindex refuses dot files
  - See it in the listing but not fetch it
  - text: Not see it in the listing, but fetch it by name
    correct: true
  - Fetch it only with ?callback=
explain: "autoindex skips names that start with a dot; the static module serves them."
```

```task
id: il-shop-index
title: An index of another name
goal: |
  `shop.example.test` on port 80 serves `/home/learner/lab/shop`, whose home page is `home.html`, while its folders keep `index.html`. Make `/` answer `shop home` (from `home.html`) and `/catalog/` answer `the catalog` (from `catalog/index.html`). Write the server in `/etc/nginx/conf.d/shop.conf`.
setup: |
  mkdir -p /home/learner/lab/shop/catalog
  echo 'shop home' > /home/learner/lab/shop/home.html
  echo 'the catalog' > /home/learner/lab/shop/catalog/index.html
hints:
  - "`index` takes several names and tries them in order."
  - "`index home.html index.html;` in the server."
checks:
  - name: / answers home.html
    run: curl -sS -m 10 http://shop.example.test/
    expect: shop home
    within: 30
  - name: /catalog/ answers catalog/index.html
    run: curl -sS -m 10 http://shop.example.test/catalog/
    expect: the catalog
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      root /home/learner/lab/shop;
      index home.html index.html;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: il-releases
title: Releases as JSON
goal: |
  `admin.example.test` on port 80 must list the folder `/home/learner/lab/releases/` as JSON at `/releases/`, so that a script can read the file names with `jq`. Its draft, `.draft`, must not appear in the list. Write the server in `/etc/nginx/conf.d/releases.conf`, with `/home/learner/lab` as its root.
setup: |
  mkdir -p /home/learner/lab/releases
  echo one > /home/learner/lab/releases/v1.0.tar.gz
  echo two > /home/learner/lab/releases/v1.1.tar.gz
  echo wip > /home/learner/lab/releases/.draft
hints:
  - "`autoindex on;` and `autoindex_format json;` in `location /releases/`."
  - "autoindex leaves names that start with a dot out by itself."
checks:
  - name: /releases/ is a JSON listing
    run: curl -sS -m 10 -o /dev/null -w '%{content_type}' http://admin.example.test/releases/
    expect: application/json
    within: 30
  - name: The listing names the two releases and not the draft
    run: curl -sS -m 10 http://admin.example.test/releases/ | jq -r '.[].name' 2>&1
    expect: |
      v1.0.tar.gz
      v1.1.tar.gz
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/releases.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      root /home/learner/lab;

      location /releases/ {
          autoindex on;
          autoindex_format json;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
