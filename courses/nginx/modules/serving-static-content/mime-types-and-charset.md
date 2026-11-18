---
id: mime-types-and-charset
title: MIME types and charset
summary: "How nginx chooses a response's Content-Type: the extension of the URI, looked up in the types table that mime.types fills, and default_type for everything else. Add types without breaking the table, size the types hash, see why a types block in a server or location replaces the whole table, send every file of a folder as a download, and add the charset to text responses with charset and charset_types, whose list replaces the default one."
minutes: 35
objectives:
  - Say how nginx picks a `Content-Type` from the URI's extension, and what `default_type` covers
  - Add a type at the `http` level, and read the warning for a duplicate extension
  - Read the types hash warnings, and know which of `types_hash_max_size` and `types_hash_bucket_size` to raise
  - Explain why a `types` block in a server or location loses the whole stock table, and fix it
  - Send every file of a folder as `application/octet-stream` with an empty `types` block
  - Add `charset=utf-8` to text responses with `charset`, and extend `charset_types` without losing its defaults
sources:
  - title: "nginx: types"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#types
  - title: "nginx: default_type"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#default_type
  - title: "nginx: types_hash_max_size"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#types_hash_max_size
  - title: "nginx: types_hash_bucket_size"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#types_hash_bucket_size
  - title: "nginx: Setting up hashes"
    url: https://nginx.org/en/docs/hash.html
  - title: "nginx: Module ngx_http_charset_module"
    url: https://nginx.org/en/docs/http/ngx_http_charset_module.html
  - title: "nginx source: conf/mime.types"
    url: https://github.com/nginx/nginx/blob/master/conf/mime.types
  - title: "nginx source: src/core/ngx_hash.c"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_hash.c
resources:
  - title: "RFC 9239: Updates to ECMAScript Media Types"
    url: https://www.rfc-editor.org/rfc/rfc9239.html
    kind: spec
    note: "Why text/javascript is now the preferred type for JavaScript, and .mjs is a JavaScript extension."
  - title: "MDN: Common media types"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Guides/MIME_types/Common_types
    kind: reference
    note: "The types browsers expect for the files of a site."
---

## From an extension to a Content-Type

A browser decides what to do with a response from its `Content-Type`: render HTML, apply a stylesheet, run a script, show a picture, or save a download. nginx never looks inside a file to choose it. It takes the **extension** of the URI, the part after the last dot of its last segment, lowercased, and looks it up in its `types` table; when the extension is not there, it uses `default_type`.

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`types`](https://nginx.org/en/docs/http/ngx_http_core_module.html#types) | `types { ... }` | `text/html html; image/gif gif; image/jpeg jpg;` | `http`, `server`, `location` |
| [`default_type`](https://nginx.org/en/docs/http/ngx_http_core_module.html#default_type) | `default_type mime-type;` | `default_type text/plain;` | `http`, `server`, `location` |

Built in, nginx knows three extensions. "A sufficiently full mapping table is distributed with nginx in the conf/mime.types file", and the stock `nginx.conf` includes it:

```console runnable
$ grep -n -e 'mime.types' -e default_type /etc/nginx/nginx.conf; sed -n '2,8p' /etc/nginx/mime.types; grep -c ';' /etc/nginx/mime.types
15:    include       /etc/nginx/mime.types;
16:    default_type  application/octet-stream;
types {
    text/html                                        html htm shtml;
    text/css                                         css;
    text/xml                                         xml;
    image/gif                                        gif;
    image/jpeg                                       jpeg jpg;
    application/javascript                           js;
86
```
<!-- capture: the two lines of nginx.conf and their numbers; the head of mime.types; the count of mappings -->

`mime.types` is one `types` block: on each line a type, then the extensions it covers, so `jpeg` and `jpg` both mean `image/jpeg`. 86 lines end in `;`, one per type, with 110 extensions in all. The stock `default_type application/octet-stream` overrides the compiled-in `text/plain`: anything without a known extension is "a stream of bytes", which a browser saves instead of showing.

```console runnable
$ mkdir -p ~/lab/site/types; for f in index.html style.css app.js app.mjs data.json logo.svg notes.md README LOGO.PNG archive.tar.gz; do echo x > ~/lab/site/types/$f; done; ls ~/lab/site/types
LOGO.PNG  README  app.js  app.mjs  archive.tar.gz  data.json  index.html  logo.svg  notes.md  style.css
```
<!-- capture: the ten names, in the order ls sorts them -->

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/site;
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/types/app.js)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for f in index.html style.css app.js app.mjs data.json logo.svg notes.md README LOGO.PNG archive.tar.gz; do printf '%-15s %s\n' $f "$(curl -sS -m 10 -o /dev/null -w '%{content_type}' http://static.example.test/types/$f)"; done
index.html      text/html
style.css       text/css
app.js          application/javascript
app.mjs         application/octet-stream
data.json       application/json
logo.svg        image/svg+xml
notes.md        application/octet-stream
README          application/octet-stream
LOGO.PNG        image/png
archive.tar.gz  application/octet-stream
```
<!-- capture: the type of each file -->

Every file holds the same `x`; the types come from the names alone. **`%{content_type}`** in curl's `-w` is the response's `Content-Type`.

- **`LOGO.PNG`** is `image/png`: "Extensions are case-insensitive."
- **`README`** has no extension, and **`archive.tar.gz`** has the extension `gz`, which the table does not list: both get `default_type`.
- **`app.mjs`** is `application/octet-stream`, because `mime.types` has no `mjs`. That one matters: a browser runs a JavaScript module only if it arrives with a JavaScript type, and refuses one sent as `application/octet-stream` with an error in its console. **`notes.md`** is not listed either.

### Adding types

A `types` block with the missing extensions, in a file of `conf.d`, which `nginx.conf` includes inside `http`:

```sh runnable
sudo tee /etc/nginx/conf.d/types.conf > /dev/null <<'EOF'
types {
    application/javascript  mjs;
    text/markdown           md;
    text/javascript         js;
}
EOF
```

```console runnable
$ sudo nginx -t
nginx: [warn] duplicate extension "js", content type: "text/javascript", previous content type: "application/javascript" in /etc/nginx/conf.d/types.conf:4
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: the warning for js and its file and line -->

Two `types` blocks at the same level, `http` here, add up to one table: `mime.types` first, then this file. An extension given twice keeps the **last** type, and nginx warns, naming both. Here it is deliberate: RFC 9239 made `text/javascript` the preferred type for JavaScript in 2022, and browsers accept either. A warning you did not mean is a typo worth reading. Apply it:

```console runnable
$ sudo nginx -s reload; i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{content_type}' http://static.example.test/types/app.mjs)" = application/javascript ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for f in app.js app.mjs notes.md index.html; do printf '%-11s %s\n' $f "$(curl -sS -m 10 -o /dev/null -w '%{content_type}' http://static.example.test/types/$f)"; done
app.js      text/javascript
app.mjs     application/javascript
notes.md    text/markdown
index.html  text/html
```
<!-- capture: the four types after the reload -->

### The types hash

nginx keeps the table as a hash, built when it reads the configuration. [Setting up hashes](https://nginx.org/en/docs/hash.html) explains the two numbers behind each of nginx's hashes: the server names, `map`, the types.

| Directive | Default | Context |
| --- | --- | --- |
| [`types_hash_max_size`](https://nginx.org/en/docs/http/ngx_http_core_module.html#types_hash_max_size) `size;` | `1024` | `http`, `server`, `location` |
| [`types_hash_bucket_size`](https://nginx.org/en/docs/http/ngx_http_core_module.html#types_hash_bucket_size) `size;` | `64` | `http`, `server`, `location` |

nginx "selects the minimum possible sizes of hash tables such that the bucket size that stores keys with identical hash values does not exceed the configured parameter (hash bucket size)", trying table sizes up to the max size. The bucket size is rounded up to a multiple of the CPU's cache line, so that a lookup reads memory at most twice. Both limits can be hit:

```console runnable
$ echo 'types_hash_max_size 8;' | sudo tee /etc/nginx/conf.d/hash.conf; sudo nginx -t 2>&1 | grep -v duplicate
types_hash_max_size 8;
nginx: [warn] could not build optimal types_hash, you should increase either types_hash_max_size: 8 or types_hash_bucket_size: 64; ignoring types_hash_bucket_size
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ printf 'types { text/plain %s; }\n' "$(printf 'x%.0s' $(seq 1 50))" | sudo tee /etc/nginx/conf.d/hash.conf > /dev/null; sudo nginx -t 2>&1 | grep -v duplicate; echo 'types_hash_bucket_size 128;' | sudo tee -a /etc/nginx/conf.d/hash.conf > /dev/null; sudo nginx -t 2>&1 | grep -v duplicate; sudo rm /etc/nginx/conf.d/hash.conf
nginx: [emerg] could not build types_hash, you should increase types_hash_bucket_size: 64
nginx: configuration file /etc/nginx/nginx.conf test failed
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: the warning for a max size of 8; the emerg for a 50-character extension, and the pass with a bucket of 128 -->

`grep -v duplicate` leaves out the `js` warning of `types.conf`, which is still there.

- **A max size of 8** cannot hold the 112 extensions with each bucket within 64 bytes. nginx **warns** and builds the table anyway with 8 buckets, ignoring the bucket size: it works, a little slower.
- **A 50-character extension**, made by `printf 'x%.0s'` printing an `x` for each of 50 arguments, does not fit in a 64-byte bucket at all, whatever the table's size: that is an **emerg**, and nginx would neither start nor reload with it. A bucket of 128 bytes holds it.

"If nginx emits the message requesting to increase either hash max size or hash bucket size then the first parameter should first be increased": raise the max size, and the bucket size only for a key too long for any bucket. With nginx's own table neither ever needs touching; a site with hundreds of types of its own might. The last command removed `hash.conf`, so none of this reached the running nginx.

### A types block in a server or a location

The same addition, made where it seems to belong, in the site's own server:

```sh runnable
sudo rm /etc/nginx/conf.d/types.conf
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/site;

    types {
        text/markdown  md;
    }

    location /fixed/ {
        alias /home/learner/lab/site/types/;
        include /etc/nginx/mime.types;
        types {
            text/markdown  md;
        }
    }

    location /downloads/ {
        alias /home/learner/lab/site/types/;
        types { }
        default_type application/octet-stream;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/downloads/notes.md)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for d in types fixed downloads; do for f in notes.md index.html app.js; do printf '%-10s %-11s %s\n' $d $f "$(curl -sS -m 10 -o /dev/null -w '%{content_type}' http://static.example.test/$d/$f)"; done; done
types      notes.md    text/markdown
types      index.html  application/octet-stream
types      app.js      application/octet-stream
fixed      notes.md    text/markdown
fixed      index.html  text/html
fixed      app.js      application/javascript
downloads  notes.md    application/octet-stream
downloads  index.html  application/octet-stream
downloads  app.js      application/octet-stream
```
<!-- capture: the nine types; index.html and app.js are octet-stream under /types/ -->

The loop waits for `/downloads/notes.md`, which only the new configuration serves.

- **`/types/`**, served by the server's own settings: `notes.md` is right and everything else is now a download, `index.html` included. A `types` block at the server level does not add to the table from `http`; it **replaces** it, and the server's table has one entry. It is the array-directive rule of [[the-configuration-language]] again, and the hardest to spot, because nothing warns and the site just turns into downloads.
- **`/fixed/`** includes `mime.types` again in the location and then adds its line: two `types` blocks at one level add up, as the `http` ones did. (An `include` inside a `types { }` block would not work: `mime.types` brings its own `types {` line with it.) The simplest fix of all is the previous section's: add types at the `http` level, where every server gets them.
- **`/downloads/`** is the docs' recipe "To make a particular location emit the application/octet-stream MIME type for all requests": an **empty** `types { }` replaces the table with nothing, and `default_type` covers every file. A browser then saves `index.html` instead of showing it. To name the saved file as well, add a `Content-Disposition: attachment` header with `add_header` ([[headers-and-cors]]).

`default_type` follows the same levels: a location with `default_type text/plain;` would show `README` as text instead of offering it as a download.

## charset

The [charset module](https://nginx.org/en/docs/http/ngx_http_charset_module.html) "adds the specified charset to the Content-Type response header field". A browser that gets `text/plain` with no charset has to guess the encoding, and for a UTF-8 file with accents or other scripts in it, it often guesses wrong.

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`charset`](https://nginx.org/en/docs/http/ngx_http_charset_module.html#charset) | `charset charset \| off;` | `charset off;` | `http`, `server`, `location`, `if in location` |
| [`charset_types`](https://nginx.org/en/docs/http/ngx_http_charset_module.html#charset_types) | `charset_types mime-type ...;` | `text/html text/xml text/plain text/vnd.wap.wml application/javascript application/rss+xml` | `http`, `server`, `location` |

`charset_types` (0.7.9) "Enables module processing in responses with the specified MIME types in addition to text/html"; `*` matches any type (0.8.29). Its default has no `text/css` and no `application/json`.

```console runnable
$ mkdir -p ~/lab/site/text; echo 'some notes' > ~/lab/site/text/notes.txt; echo '<p>a page</p>' > ~/lab/site/text/index.html; echo 'p { color: red }' > ~/lab/site/text/style.css; echo '{"a": 1}' > ~/lab/site/text/data.json; ls ~/lab/site/text
data.json  index.html  notes.txt  style.css
```

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/site;
    charset utf-8;

    location /narrow/ {
        alias /home/learner/lab/site/text/;
        charset_types text/css application/json;
    }

    location /wide/ {
        alias /home/learner/lab/site/text/;
        charset_types text/plain text/css text/xml application/javascript application/json application/rss+xml;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{content_type}' http://static.example.test/text/notes.txt)" = 'text/plain; charset=utf-8' ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for d in text narrow wide; do for f in index.html notes.txt style.css data.json; do printf '%-7s %-11s %s\n' $d $f "$(curl -sS -m 10 -o /dev/null -w '%{content_type}' http://static.example.test/$d/$f)"; done; done
text    index.html  text/html; charset=utf-8
text    notes.txt   text/plain; charset=utf-8
text    style.css   text/css
text    data.json   application/json
narrow  index.html  text/html; charset=utf-8
narrow  notes.txt   text/plain
narrow  style.css   text/css; charset=utf-8
narrow  data.json   application/json; charset=utf-8
wide    index.html  text/html; charset=utf-8
wide    notes.txt   text/plain; charset=utf-8
wide    style.css   text/css; charset=utf-8
wide    data.json   application/json; charset=utf-8
```
<!-- capture: the twelve types -->

- **`charset utf-8;`** in the server added `; charset=utf-8` to the HTML and the text, which are in the default `charset_types`, and left the stylesheet and the JSON alone.
- **`/narrow/`** set `charset_types text/css application/json;` to add two, and `notes.txt` **lost** its charset: the list replaces the default, keeping only `text/html`, which is always on. The array-directive rule once more.
- **`/wide/`** lists the defaults it wants and the new ones: every file has its charset.

`charset utf-8` here only labels the files; nginx sends their bytes as they are, which is right when they are written in UTF-8, as nearly every file is today. When `source_charset` names a different encoding from `charset`, the module also **converts** the body, from one single-byte charset to another or between such a charset and UTF-8, with tables from `charset_map`, and `override_charset` decides whether proxied responses that already carry a charset are converted. Those three belong to response filtering, in [[compression-and-response-filters]]. `charset off;` turns the label off again in a location, and an application behind nginx can choose the charset of its own responses with an `X-Accel-Charset` header.

```mistakes
- **A `types` block in a server or a location to add one extension.** It replaces the whole table, and the site's HTML, CSS and JavaScript become downloads. Add types at the `http` level, or include `mime.types` again beside the block.
- **Expecting nginx to read a file to find its type.** Only the URI's extension counts; a file named `report` is `default_type` whatever it holds.
- **Serving `.mjs` with the stock table.** It is `application/octet-stream`, and browsers refuse to run it as a module. Map `mjs` to a JavaScript type.
- **`charset_types text/css;` to add CSS.** The list replaces the default, so text, XML and JavaScript lose their charset; list them all.
- **`charset_types *;`.** It labels pictures and fonts with a charset too.
- **Raising `types_hash_bucket_size` first.** Raise `types_hash_max_size` first, unless one key is too long for a bucket.
```

## Practice

```quiz
id: mt-extension
question: "How does nginx choose the Content-Type of a static file?"
options:
  - It reads the first bytes of the file
  - It asks the operating system's file command
  - text: It looks up the URI's extension in its types table, and uses default_type when it is not there
    correct: true
  - It uses the Accept header of the request
explain: "Only the extension of the URI counts, case-insensitively."
```

```quiz
id: mt-server-types
question: "nginx.conf includes mime.types in `http`. A server adds `types { text/markdown md; }`. What type does that server send for `/index.html`?"
options:
  - text/html, from mime.types
  - text/markdown
  - text: The default_type, application/octet-stream on the stock nginx.conf
    correct: true
  - text/plain, always
explain: "A types block at a lower level replaces the table above it."
```

```quiz
id: mt-charset-types
question: "With `charset utf-8;` and `charset_types text/css;`, which responses get `; charset=utf-8`? Choose all that apply."
options:
  - text: text/html
    correct: true
  - text: text/css
    correct: true
  - text: text/plain
    why: "charset_types replaced the default list, which had text/plain."
  - image/png
explain: "text/html is always processed; the list replaces the other defaults."
```

```quiz
id: mt-hash
question: "nginx -t warns: could not build optimal types_hash, you should increase either types_hash_max_size or types_hash_bucket_size. What should you raise?"
options:
  - text: types_hash_max_size first
    correct: true
  - types_hash_bucket_size first
  - Both to 1
  - Nothing; the warning means the types were dropped
explain: "The docs: increase the max size first. nginx built the table anyway."
```

```task
id: mt-modules
title: Types for a modern site
goal: |
  `www.example.test` serves `/home/learner/lab/site`, and its JavaScript modules (`.mjs`) and web app manifest (`.webmanifest`) come out as `application/octet-stream`. Make `.mjs` files `application/javascript` and `.webmanifest` files `application/manifest+json`, for every server on this nginx, without changing the type of anything else: `index.html` must stay `text/html`. Put the change in a file of its own in `/etc/nginx/conf.d/`, and leave `www.conf` as it is.
setup: |
  mkdir -p /home/learner/lab/site
  for f in index.html app.mjs site.webmanifest; do echo x > /home/learner/lab/site/$f; done
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/site;
  }
  EOF
  sudo nginx -t 2>/dev/null && sudo nginx -s reload
hints:
  - "A `types { }` block in a file of `conf.d` sits in the `http` context and adds to `mime.types`."
  - "`types { application/javascript mjs; application/manifest+json webmanifest; }`"
checks:
  - name: The three files have the right types
    run: |
      for f in app.mjs site.webmanifest index.html; do echo "$f $(curl -sS -m 10 -o /dev/null -w '%{content_type}' http://www.example.test/$f)"; done
    expect: |
      app.mjs application/javascript
      site.webmanifest application/manifest+json
      index.html text/html
    within: 30
  - name: www.conf has no types block of its own
    run: grep -c 'types' /etc/nginx/conf.d/www.conf
    expect: "0"
solution: |
  sudo tee /etc/nginx/conf.d/types.conf > /dev/null <<'EOF'
  types {
      application/javascript     mjs;
      application/manifest+json  webmanifest;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: mt-utf8
title: Label the text as UTF-8
goal: |
  `admin.example.test` serves `/home/learner/lab/admin`. Its HTML, plain text and CSS must reach browsers with `; charset=utf-8` in their `Content-Type`, and its PNG picture without one. Change `/etc/nginx/conf.d/admin.conf`.
setup: |
  mkdir -p /home/learner/lab/admin
  for f in index.html notes.txt style.css logo.png; do echo x > /home/learner/lab/admin/$f; done
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      root /home/learner/lab/admin;
  }
  EOF
  sudo nginx -t 2>/dev/null && sudo nginx -s reload
hints:
  - "`charset utf-8;` labels text/html and the default `charset_types`, which do not include `text/css`."
  - "`charset_types` replaces its default list: give it `text/plain` as well as `text/css`."
checks:
  - name: HTML, text and CSS carry the charset, the picture does not
    run: |
      for f in index.html notes.txt style.css logo.png; do echo "$f $(curl -sS -m 10 -o /dev/null -w '%{content_type}' http://admin.example.test/$f)"; done
    expect: |
      index.html text/html; charset=utf-8
      notes.txt text/plain; charset=utf-8
      style.css text/css; charset=utf-8
      logo.png image/png
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      root /home/learner/lab/admin;
      charset utf-8;
      charset_types text/plain text/css text/xml application/javascript application/rss+xml;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
