---
id: precompressed-files-and-gunzip
title: "Precompressed files and gunzip"
summary: "Files that do not change are better compressed once, at the highest level, than on every request. gzip_static serves a .gz file made ahead of time to the clients that accept it, with a real Content-Length, a strong ETag and ranges; with always it serves the .gz to everyone, and gunzip decompresses it for the clients that cannot read gzip. Make the files, read their headers against on-the-fly gzip, catch a stale .gz, and keep only compressed files on disk."
minutes: 30
objectives:
  - "Serve `.gz` files made with `gzip -k -9` with `gzip_static on`, and read their `Content-Length`, `ETag`, `Last-Modified` and `Accept-Ranges`"
  - "Say which gzip directives `gzip_static` also obeys, and what happens when a `.gz` is missing"
  - "Catch a stale `.gz` and regenerate the files in a deploy step that keeps their modification times"
  - "Keep only compressed files on disk with `gzip_static always` and `gunzip on`, and size `gunzip_buffers`"
  - "Name `brotli_static` and `zstd_static`, the same idea for Brotli and zstd"
sources:
  - title: "nginx: Module ngx_http_gzip_static_module"
    url: https://nginx.org/en/docs/http/ngx_http_gzip_static_module.html
  - title: "nginx: Module ngx_http_gunzip_module"
    url: https://nginx.org/en/docs/http/ngx_http_gunzip_module.html
  - title: "nginx source: src/http/modules/ngx_http_gzip_static_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_gzip_static_module.c
  - title: "nginx source: src/http/modules/ngx_http_gunzip_filter_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_gunzip_filter_module.c
  - title: "GNU Gzip manual"
    url: https://www.gnu.org/software/gzip/manual/gzip.html
resources:
  - title: "Caddy: file_server precompressed"
    url: https://caddyserver.com/docs/caddyfile/directives/file_server
    kind: docs
    note: "The same idea in Caddy, with .br, .zst and .gz sidecar files."
---

## Compress once

On-the-fly gzip compresses the same stylesheet again for every client that asks, at a level chosen for speed. A file that only changes when you deploy can be compressed once, at level 9, and stored beside the original. The [gzip_static module](https://nginx.org/en/docs/http/ngx_http_gzip_static_module.html) "allows sending precompressed files with the “.gz” filename extension instead of regular files".

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`gzip_static`](https://nginx.org/en/docs/http/ngx_http_gzip_static_module.html#gzip_static) | `gzip_static on \| off \| always;` | `gzip_static off;` | `http`, `server`, `location` |

It is not a filter but a content handler, and it runs before the static module: for a GET or HEAD request whose URI does not end in `/`, it maps the URI to a file path as `root` or `alias` would, adds `.gz`, and serves that file if it exists and the client accepts gzip. Otherwise it declines and the static module serves the original. A JavaScript file and a stylesheet, made by Python, and their compressed copies:

```console runnable
$ mkdir -p ~/lab/assets; cd ~/lab/assets; python3 -c 'print("\n".join("export function item%d(el) { return el.querySelector(\"#item-%d\").dataset.price * %d; }" % (i, i, i) for i in range(300)))' > app.js; python3 -c 'print("\n".join(".card-%d { padding: %dpx; border: 1px solid #ddd; color: #%06x; }" % (i, i % 16, i * 4099) for i in range(300)))' > style.css; gzip -k -9 app.js style.css; ls -l | awk 'NR > 1 {print $5, $9}'; [ "$(stat -c %Y app.js)" = "$(stat -c %Y app.js.gz)" ] && echo 'app.js and app.js.gz have the same modification time'; cd
26670 app.js
2508 app.js.gz
20400 style.css
2384 style.css.gz
app.js and app.js.gz have the same modification time
```
<!-- capture: the four sizes (the .gz ones are GNU gzip's at -9) and the line about the modification times -->

- **`gzip -k -9`** compresses at the best level, `-9`, and keeps the original, `-k`; without `-k` gzip replaces the file with its `.gz`. "gzip normally preserves the mode and modification timestamp of a file when compressing", so the `.gz` has the original's time, which matters below. `stat -c %Y` prints a file's modification time in seconds since 1970.
- The stored files are 9 and 12 per cent of the originals; each request costs nginx nothing but a file read.

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/assets;
    gzip_static on;
    gzip_vary   on;
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -H 'Accept-Encoding: gzip' -o /dev/null -w '%header{content-encoding}' http://static.example.test/app.js)" = gzip ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -H 'Accept-Encoding: gzip' -D - -o /dev/null http://static.example.test/app.js; curl -sS -m 10 -D - -o /dev/null http://static.example.test/app.js
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 12:10:00 GMT
Content-Type: application/javascript
Content-Length: 2508
Last-Modified: Mon, 16 Nov 2026 12:09:00 GMT
Connection: keep-alive
Vary: Accept-Encoding
ETag: "6afaf2ec-9cc"
Content-Encoding: gzip
Accept-Ranges: bytes

HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 12:10:00 GMT
Content-Type: application/javascript
Content-Length: 26670
Last-Modified: Mon, 16 Nov 2026 12:09:00 GMT
Connection: keep-alive
Vary: Accept-Encoding
ETag: "6afaf2ec-682e"
Accept-Ranges: bytes

```
<!-- capture: the two header sets; dates and the ETags' first halves vary; the lengths are the two file sizes -->

The first response is the `.gz` file, sent the way the static module sends any file, and differs from on-the-fly gzip in every header that matters:

- **`Content-Length: 2508`**, the size of `app.js.gz`, instead of chunked encoding. A client knows how much is coming and can show progress.
- **`ETag: "6afaf2ec-9cc"`** is **strong**, made from the `.gz` file's time and size (0x9cc is 2,508). The plain copy's tag, `"6afaf2ec-682e"`, ends in its own size, 0x682e or 26,670: two representations, two tags, as HTTP wants.
- **`Last-Modified`** is the same in both, because `gzip` kept the original's time. That is why the docs say "It is recommended that the modification date and time of original and compressed files be the same": a cache or a client revalidating with `If-Modified-Since` then gets one answer for the resource whichever copy it holds.
- **`Accept-Ranges: bytes`**: ranges of the `.gz` are allowed, and a resumed download of the compressed file works.
- **`Content-Type: application/javascript`** comes from the URI's extension, `.js`, not from the `.gz` on disk.
- **`Vary: Accept-Encoding`** is on both answers: with `gzip_vary on`, `gzip_static` sets it whenever a `.gz` exists, whether or not this client got it.

## What gzip_static also obeys

"The following directives are also taken into account: gzip_http_version, gzip_proxied, gzip_disable, and gzip_vary". They are the core module's directives from the previous lesson, and `gzip_static on` asks the same question as the gzip filter, "may this client get gzip?", before using a `.gz`:

```console runnable
$ u=http://static.example.test/style.css; ae='Accept-Encoding: gzip'; w='%{size_download} [%header{content-encoding}]\n'; printf 'gzip        '; curl -sS -m 10 -H "$ae" -o /dev/null -w "$w" $u; printf 'via a CDN   '; curl -sS -m 10 -H "$ae" -H 'Via: 1.1 cdn.example.test' -o /dev/null -w "$w" $u; printf 'http/1.0    '; curl -sS -m 10 --http1.0 -H "$ae" -o /dev/null -w "$w" $u; printf 'head        '; curl -sS -m 10 -I -H "$ae" $u | grep -i '^content-encoding'
gzip        2384 [gzip]
via a CDN   20400 []
http/1.0    20400 []
head        Content-Encoding: gzip
```
<!-- capture: the four lines -->

- **Through a CDN**, with `Via` and the default `gzip_proxied off`, and over **HTTP/1.0**, below the default `gzip_http_version 1.1`, the client gets the original.
- **HEAD** shows `Content-Encoding: gzip`, unlike on-the-fly gzip in the last lesson: `gzip_static` serves a file, headers and all, and has nothing to skip.

A `.gz` that is missing is no error: `gzip_static` declines and the original is served, and compressed on the fly if `gzip on` is also set. Many sites set both, so whatever the build step forgot is still compressed. `$gzip_ratio` stays empty for a `.gz` sent by `gzip_static`: nothing was compressed while the request ran.

## A stale .gz

nginx never compares the `.gz` with its original. Change `app.js` and forget the `.gz`:

```console runnable
$ echo '// version 2' >> ~/lab/assets/app.js; curl -sS -m 10 http://static.example.test/app.js | tail -n 1; curl -sS -m 10 -H 'Accept-Encoding: gzip' http://static.example.test/app.js | gzip -dc | tail -n 1
// version 2
export function item299(el) { return el.querySelector("#item-299").dataset.price * 299; }
```
<!-- capture: the new last line from the original, the old one from the .gz -->

Clients without gzip see version 2, which is almost nobody; every browser gets version 1, from the `.gz`. **`gzip -dc`** decompresses to standard output. The fix belongs in the deploy step, after the files are written: compress every text file again, forcing over the old `.gz`:

```console runnable
$ find ~/lab/assets -type f \( -name '*.js' -o -name '*.css' \) -exec gzip -k -f -9 {} +; curl -sS -m 10 -H 'Accept-Encoding: gzip' http://static.example.test/app.js | gzip -dc | tail -n 1
// version 2
```
<!-- capture: the .gz now ends with version 2 -->

`find ... -exec gzip -k -f -9 {} +` runs one `gzip` over every `.js` and `.css` file; **`-f`** overwrites the `.gz` that is there, and `-k` keeps the original, with its new modification time copied to the new `.gz`. Build tools for front-end code have a step that does the same, and some write Brotli files beside the gzip ones.

## Only compressed files on disk

With `always` (1.3.6), "gzipped file is used in all cases, without checking if the client supports it. It is useful if there are no uncompressed files on the disk anyway or the ngx_http_gunzip_module is used." A folder that keeps only compressed files, such as old reports:

```console runnable
$ mkdir -p ~/lab/packed; seq 1 2000 > ~/lab/packed/report.txt; gzip -9 ~/lab/packed/report.txt; ls -l ~/lab/packed | awk 'NR > 1 {print $5, $9}'
4229 report.txt.gz
```
<!-- capture: the size of report.txt.gz; report.txt itself is gone -->

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/assets;
    gzip_static on;
    gzip_vary   on;

    location /packed/ {
        alias /home/learner/lab/packed/;
        gzip_static always;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/packed/report.txt)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -D - http://static.example.test/packed/report.txt -o ~/lab/report.body | grep -i -E '^(content-length|content-encoding)'; head -c 2 ~/lab/report.body | od -An -tx1; rm ~/lab/report.body
Content-Length: 4229
Content-Encoding: gzip
 1f 8b
```
<!-- capture: the two headers and the first two bytes, 1f 8b -->

A client that sent no `Accept-Encoding` at all got the compressed file: **`1f 8b`** are the two bytes every gzip stream starts with. curl without `--compressed` saves them as they are; a browser that could not decode gzip would show garbage. `always` alone is only right when every client is known to accept gzip. The fix is the gunzip filter.

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`gunzip`](https://nginx.org/en/docs/http/ngx_http_gunzip_module.html#gunzip) | `gunzip on \| off;` | `gunzip off;` | `http`, `server`, `location` |
| [`gunzip_buffers`](https://nginx.org/en/docs/http/ngx_http_gunzip_module.html#gunzip_buffers) | `gunzip_buffers number size;` | `gunzip_buffers 32 4k\|16 8k;` | `http`, `server`, `location` |

The [gunzip module](https://nginx.org/en/docs/http/ngx_http_gunzip_module.html) "decompresses responses with “Content-Encoding: gzip” for clients that do not support “gzip” encoding method", deciding which clients those are with the same `gzip_http_version`, `gzip_proxied` and `gzip_disable`. It "will be useful when it is desirable to store data compressed to save space and reduce I/O costs". `gunzip_buffers` are the buffers it decompresses into, one memory page each by default, like `gzip_buffers`.

```sh runnable
sudo sed -i 's|^        gzip_static always;|        gzip_static always;\n        gunzip      on;|' /etc/nginx/conf.d/static.conf
grep -n -A1 'gzip_static always' /etc/nginx/conf.d/static.conf
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ -z "$(curl -sS -m 10 -o /dev/null -w '%header{content-encoding}' http://static.example.test/packed/report.txt)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; u=http://static.example.test/packed/report.txt; curl -sS -m 10 -D - -o /dev/null $u | grep -i -E '^(content-length|transfer-encoding|content-encoding|vary|etag)'; curl -sS -m 10 $u | sed -n '1p;$p'; curl -sS -m 10 -H 'Accept-Encoding: gzip' -o /dev/null -w '%{size_download} [%header{content-encoding}]\n' $u
Transfer-Encoding: chunked
Vary: Accept-Encoding
ETag: W/"6afaf3a0-1085"
1
2000
4229 [gzip]
```
<!-- capture: the plain response's headers, its first and last lines, and the gzip client's 4229 bytes -->

- **Without `Accept-Encoding`**, gunzip decompressed the file on the way out: the body is `seq`'s 2,000 lines again, sent chunked, with no `Content-Encoding`, and the tag weakened, as any filter that changes the body does. `sed -n '1p;$p'` prints the first and the last line.
- **With `Accept-Encoding: gzip`**, gunzip let the 4,229 stored bytes through untouched.
- **`Vary: Accept-Encoding`**: gunzip sets it like gzip does, with `gzip_vary on`.

Disk holds one compressed copy, nearly every client takes it as it is, and the few that cannot read gzip cost a decompression, which is far cheaper than compression. The same filter works for any response that arrives gzipped, a proxied object store keeping compressed objects, say. It only ever decompresses for clients without gzip: the source carries a TODO for an "always gunzip" mode, so a filter such as `sub_filter` that needs plain text cannot use gunzip to see inside a compressed back end's answers. The next lesson shows the way round that.

## Brotli and zstd files

The third-party modules of the last lesson have the same handler: `brotli_static on | off | always` serves `.br` files, and `zstd_static on | off | always` serves `.zst`. A deploy step then writes three files beside each original, `gzip -k -9`, `brotli -k -q 11` and `zstd -k -19`, and a client gets the best one its `Accept-Encoding` lists. Neither `brotli` nor `zstd` the command is on this node, and nginx.org's nginx cannot load those modules without building them ([[modules-and-building-from-source]]). Caddy's `file_server` does the same with its `precompressed` option, looking for `.br`, `.zst` and `.gz` files in that order by default.

```mistakes
- **Deploying new files and keeping old `.gz` files.** Browsers get the old version; regenerate every `.gz` in the same deploy step, with `-f`.
- **`gzip` without `-k`.** The original is replaced, and clients without gzip get a 404 unless `gzip_static always` and `gunzip` are set.
- **Compressing with a tool that does not keep the modification time.** The two copies then have different `Last-Modified` dates; copy the time back with `touch -r original original.gz`.
- **`gzip_static always` without `gunzip`.** Clients that cannot decode gzip get gzip anyway.
- **Expecting gunzip to decompress for every client.** It only decompresses for clients without gzip support.
- **Testing a `.gz` through a CDN.** With `Via` and the default `gzip_proxied off`, `gzip_static on` serves the original.
```

## Practice

```quiz
id: pg-headers
question: "`gzip_static on;` serves `app.js.gz` to a gzip client. How do its headers differ from on-the-fly gzip of `app.js`? Choose all that apply."
options:
  - text: "It has a Content-Length, the size of the .gz, instead of chunked encoding"
    correct: true
  - text: "Its ETag is strong, made from the .gz file"
    correct: true
  - text: "It allows ranges: Accept-Ranges: bytes"
    correct: true
  - text: "Its Content-Type is application/gzip"
    why: "The type comes from the URI's extension, .js."
explain: "A .gz served by gzip_static is a file on disk like any other."
```

```quiz
id: pg-missing
question: "`gzip_static on;` and `gzip on;` are both set, and `style.css.gz` does not exist. A gzip client asks for `/style.css`. What does it get?"
options:
  - "404"
  - text: "style.css, compressed on the fly by the gzip filter"
    correct: true
  - "style.css uncompressed, always"
  - "An error in the log and a 500"
explain: "gzip_static declines when the .gz is missing, the static module serves the file, and the filter compresses it."
```

```quiz
id: pg-always
question: "A folder holds only `.gz` files, served with `gzip_static always;`. What else is needed so a client that sends no Accept-Encoding gets readable text?"
options:
  - "gzip on;"
  - text: "gunzip on;"
    correct: true
  - "gzip_vary on;"
  - "Nothing: always checks the client"
explain: "always serves the .gz to everyone; gunzip decompresses it for clients that cannot read gzip."
```

```quiz
id: pg-stale
question: "A deploy changes `app.js` but leaves `app.js.gz` as it was. Who sees the new version?"
options:
  - "Everyone: nginx compares the two files"
  - text: "Only clients that do not accept gzip, which is almost nobody"
    correct: true
  - "Only HTTP/2 clients"
  - "Nobody until a reload"
explain: "nginx never compares a .gz with its original; regenerate the .gz files in the deploy."
```

```task
id: pg-precompress
title: Serve precompressed assets
goal: |
  `www.example.test` serves `/home/learner/lab/www`, which holds `app.js` and `app.css`. Make `app.js.gz` and `app.css.gz` beside them at level 9, keeping the originals and their modification times, and change `/etc/nginx/conf.d/www.conf` so that gzip clients get the `.gz` files, and every answer for them carries `Vary: Accept-Encoding`. Test and reload.
setup: |
  mkdir -p /home/learner/lab/www
  cd /home/learner/lab/www
  rm -f app.js.gz app.css.gz
  i=0; while [ $i -lt 300 ]; do echo "export function card$i(el) { return el.querySelector('#card-$i').dataset.total * $i; }"; i=$((i+1)); done > app.js
  i=0; while [ $i -lt 300 ]; do echo ".card-$i { padding: ${i}px; border: 1px solid #dddddd; }"; i=$((i+1)); done > app.css
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/www;
  }
  EOF
  sudo nginx -t 2>/dev/null && sudo nginx -s reload
hints:
  - "`cd ~/lab/www && gzip -k -9 app.js app.css`"
  - "`gzip_static on;` and `gzip_vary on;` in the server."
checks:
  - name: The originals and the .gz files are in the folder
    run: ls /home/learner/lab/www | sort
    expect: |
      app.css
      app.css.gz
      app.js
      app.js.gz
  - name: A gzip client gets each .gz, with its size as Content-Length
    run: |
      cd /home/learner/lab/www
      for f in app.js app.css; do
        got=$(curl -sS -m 10 -H 'Accept-Encoding: gzip' -o /dev/null -w '%header{content-encoding} %header{content-length}' http://www.example.test/$f 2>&1)
        want="gzip $(stat -c %s $f.gz 2>&1)"
        if [ "$got" = "$want" ]; then echo "$f served from $f.gz"; else echo "$f: got '$got', the .gz would be '$want'"; fi
      done
    expect: |
      app.js served from app.js.gz
      app.css served from app.css.gz
    within: 30
  - name: Both copies have the same Last-Modified
    run: |
      a=$(curl -sS -m 10 -H 'Accept-Encoding: gzip' -o /dev/null -w '%header{last-modified}' http://www.example.test/app.js 2>&1)
      b=$(curl -sS -m 10 -o /dev/null -w '%header{last-modified}' http://www.example.test/app.js 2>&1)
      if [ -n "$a" ] && [ "$a" = "$b" ]; then echo same; else echo "gzip '$a', plain '$b'"; fi
    expect: same
  - name: The plain answer varies on Accept-Encoding
    run: curl -sS -m 10 -o /dev/null -w '%header{vary}' http://www.example.test/app.css 2>&1
    expect: Accept-Encoding
solution: |
  cd ~/lab/www && gzip -k -9 app.js app.css && cd
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/www;
      gzip_static on;
      gzip_vary   on;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: pg-only-gz
title: Only the compressed copy
goal: |
  `admin.example.test` serves `/home/learner/lab/archive`, which holds only `report.txt.gz`. Change `/etc/nginx/conf.d/admin.conf` so that `/report.txt` reaches every client: as the stored gzip for clients that accept gzip, and as plain text for those that do not. Leave the folder as it is: no uncompressed copy on disk. Test and reload.
setup: |
  mkdir -p /home/learner/lab/archive
  rm -f /home/learner/lab/archive/report.txt /home/learner/lab/archive/report.txt.gz
  seq 1 2000 > /home/learner/lab/archive/report.txt
  gzip -9 /home/learner/lab/archive/report.txt
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      root /home/learner/lab/archive;
  }
  EOF
  sudo nginx -t 2>/dev/null && sudo nginx -s reload
hints:
  - "`gzip_static always;` serves the `.gz` to everyone."
  - "`gunzip on;` decompresses it for clients that cannot read gzip."
checks:
  - name: A client without gzip gets the 2000 lines in plain text
    run: curl -sS -m 10 http://admin.example.test/report.txt 2>&1 | sed -n '1p;$p' | tr '\n' ' '
    expect: 1 2000
    within: 30
  - name: A gzip client gets the stored gzip
    run: |
      curl -sS -m 10 -H 'Accept-Encoding: gzip' http://admin.example.test/report.txt 2>&1 | head -c 2 | od -An -tx1 | tr -d ' \n'
    expect: 1f8b
  - name: Only the compressed file is on disk
    run: ls /home/learner/lab/archive
    expect: report.txt.gz
solution: |
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      root /home/learner/lab/archive;
      gzip_static always;
      gunzip      on;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
