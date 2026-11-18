---
id: gzip-compression
title: "Compressing responses with gzip"
summary: "A response leaves nginx through a chain of filters, and gzip is the last one that touches the body. See where each filter of this module sits, read the negotiation in Accept-Encoding, Content-Encoding and Vary, turn gzip on and choose its types, minimum length, level, buffers and HTTP version, log $gzip_ratio, learn what gzip_proxied and gzip_disable really test, weigh BREACH, and know that Brotli and zstd come from third-party modules."
minutes: 40
objectives:
  - "Say what a response filter is, and in which order the body meets the filters of this module"
  - "Read `Accept-Encoding`, `Content-Encoding` and `Vary`, and what compression does to `Content-Length`, `ETag` and `Accept-Ranges`"
  - "Turn compression on with `gzip`, and choose `gzip_types`, `gzip_min_length`, `gzip_comp_level` and `gzip_buffers`"
  - "Log the ratio with `$gzip_ratio`, and know why `curl -I` never shows gzip"
  - "Use `gzip_http_version`, `gzip_vary`, `gzip_disable` and `gzip_proxied`, and say that the last one is about a `Via` header, not about nginx proxying"
  - "Explain BREACH, and say where Brotli and zstd come from: ngx_brotli and zstd-nginx-module"
sources:
  - title: "nginx: Module ngx_http_gzip_module"
    url: https://nginx.org/en/docs/http/ngx_http_gzip_module.html
  - title: "nginx source: src/http/modules/ngx_http_gzip_filter_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_gzip_filter_module.c
  - title: "nginx source: src/http/ngx_http_core_module.c (ngx_http_gzip_ok)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c
  - title: "nginx source: auto/modules (the filter order)"
    url: https://github.com/nginx/nginx/blob/master/auto/modules
  - title: "RFC 9110: HTTP Semantics (Content-Encoding, Accept-Encoding, Vary)"
    url: https://www.rfc-editor.org/rfc/rfc9110.html
  - title: "BREACH: Browser Reconnaissance and Exfiltration via Adaptive Compression of Hypertext"
    url: https://www.breachattack.com/
  - title: "ngx_brotli (Google)"
    url: https://github.com/google/ngx_brotli
  - title: "zstd-nginx-module"
    url: https://github.com/tokers/zstd-nginx-module
resources:
  - title: "RFC 7932: Brotli Compressed Data Format"
    url: https://www.rfc-editor.org/rfc/rfc7932.html
    kind: spec
    note: "The format behind Content-Encoding: br."
  - title: "RFC 8878: Zstandard Compression and the application/zstd Media Type"
    url: https://www.rfc-editor.org/rfc/rfc8878.html
    kind: spec
    note: "The format behind Content-Encoding: zstd, and its window limit for HTTP."
---

## Filters: what happens after the content

Every response has one **content handler** that makes it: the static module reading a file, `proxy_pass` relaying a back end, `return`, `autoindex`. Then the headers and the body pass through a chain of **filter modules** on their way to the client. Each filter sees the headers once and the body as it streams past, buffer by buffer, and may change either. The modules of this course module are almost all filters, and their order is fixed when nginx is built; the source lists it in `auto/modules`. In the order the body meets them:

| Order | Filter | What it does to the body | Taught in |
| --- | --- | --- | --- |
| 1 | gunzip | decompresses a gzipped body for a client that cannot read gzip | the next lesson |
| 2 | addition | adds the output of other requests before and after it | the third lesson |
| 3 | sub | replaces strings | the third lesson |
| 4 | image_filter | resizes, crops or rotates a picture | the fifth lesson |
| 5 | xslt | transforms XML with a stylesheet | the fifth lesson |
| 6 | charset | labels or converts the character set | the fifth lesson |
| 7 | ssi | runs Server Side Include commands | the fourth lesson |
| 8 | gzip | compresses it | this lesson |

gunzip comes first and gzip last, so every filter between them sees plain text, and what they produce is compressed once, at the end. The range filter, which cuts out the bytes a `Range` header asks for, only works on a response none of them changed, as the last lesson shows. Each filter that changes the body also changes three headers: `Content-Length` goes, because nginx cannot know the new size before it has sent it; `Accept-Ranges` goes; and the `ETag` becomes weak or goes.

Which of these this binary has:

```console runnable
$ nginx -V 2>&1 | tr ' ' '\n' | grep -E '_(sub|addition|gunzip|gzip_static|mp4|flv)_module'; ls /usr/lib/nginx/modules | grep -E 'xslt|image'
--with-http_addition_module
--with-http_flv_module
--with-http_gunzip_module
--with-http_gzip_static_module
--with-http_mp4_module
--with-http_sub_module
ngx_http_image_filter_module-debug.so
ngx_http_image_filter_module.so
ngx_http_xslt_filter_module-debug.so
ngx_http_xslt_filter_module.so
```
<!-- capture: the six configure options and the four module files -->

gzip, SSI and charset are built by default, so they need no `--with-` option; the other six are optional modules nginx.org's packages compile in. XSLT and image_filter need libraries the main package does not depend on, libxml2, libxslt and libgd, so they come as dynamic modules in their own packages, installed here but not loaded; the fifth lesson loads them.

## Negotiation: Accept-Encoding, Content-Encoding and Vary

Compression in HTTP is a three-header conversation ([RFC 9110](https://www.rfc-editor.org/rfc/rfc9110.html#name-content-encoding)):

- **`Accept-Encoding`**, in the request, lists the codings the client can decode, each optionally with a weight: `gzip, deflate, br, zstd` from a current browser. `q=0` means "not this one".
- **`Content-Encoding`**, in the response, names the coding applied to the body. The `Content-Type` stays the type of the decoded content: a gzipped stylesheet is still `text/css`.
- **`Vary: Accept-Encoding`**, in the response, tells caches that the body depends on that request header, so they keep the compressed and the plain copy apart.

nginx's gzip module only ever produces `gzip`. `deflate` is the zlib format nobody should send any more, `br` is Brotli and `zstd` is Zstandard; the last two need third-party modules, at the end of this lesson.

## gzip on

Four files to compress: the stock welcome page, nginx's `mime.types` as a text file, a JSON list of 2,000 items made by Python, and a 16-byte stylesheet:

```console runnable
$ mkdir -p ~/lab/site; cp /usr/share/nginx/html/index.html ~/lab/site/; cp /etc/nginx/mime.types ~/lab/site/mime.txt; python3 -c 'import json; print(json.dumps([{"id": i, "sku": "SKU-%05d" % i, "name": "Item number %d" % i, "price": round(i * 0.37, 2), "in_stock": i % 3 > 0} for i in range(1, 2001)], indent=1))' > ~/lab/site/items.json; printf 'p { margin: 0 }\n' > ~/lab/site/tiny.css; ls -l ~/lab/site | awk 'NR > 1 {print $5, $9}'
896 index.html
219958 items.json
5349 mime.txt
16 tiny.css
```
<!-- capture: the four sizes; the welcome page and mime.types are the package's own -->

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`gzip`](https://nginx.org/en/docs/http/ngx_http_gzip_module.html#gzip) | `gzip on \| off;` | `gzip off;` | `http`, `server`, `location`, `if in location` |

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/site;
    gzip on;
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -H 'Accept-Encoding: gzip' -o /dev/null -w '%header{content-encoding}' http://static.example.test/index.html)" = gzip ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for f in index.html mime.txt items.json tiny.css; do printf '%-11s %s\n' $f "$(curl -sS -m 10 -H 'Accept-Encoding: gzip' -o /dev/null -w '%{size_download} [%header{content-encoding}]' http://static.example.test/$f)"; done
index.html  524 [gzip]
mime.txt    5349 []
items.json  219958 []
tiny.css    16 []
```
<!-- capture: only index.html is compressed; its compressed size -->

- **`-H 'Accept-Encoding: gzip'`** says the client can decode gzip; without it nginx never compresses. curl's `--compressed` would send its own list and decompress the answer, which hides what came over the wire; here curl keeps the bytes as they arrived.
- **`%{size_download}`** is the number of body bytes received, so the compressed size; **`%header{content-encoding}`** (curl 7.84 and later) prints that response header, empty when there is none.
- Only **`index.html`** was compressed, from 896 to 524 bytes. The other three are `text/plain`, `application/json` and `text/css`, and `gzip on` alone compresses `text/html` only.

## Types and the minimum length

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`gzip_types`](https://nginx.org/en/docs/http/ngx_http_gzip_module.html#gzip_types) | `gzip_types mime-type ...;` | `gzip_types text/html;` | `http`, `server`, `location` |
| [`gzip_min_length`](https://nginx.org/en/docs/http/ngx_http_gzip_module.html#gzip_min_length) | `gzip_min_length length;` | `gzip_min_length 20;` | `http`, `server`, `location` |

`gzip_types` "Enables gzipping of responses for the specified MIME types in addition to text/html", which is always in; `*` matches any type (0.8.29). It is an array directive, so a `gzip_types` in a location replaces the one above it ([[the-configuration-language]]). Pictures, video, fonts in WOFF2 and archives are compressed already, and gzipping them costs CPU for nothing: list text types only.

`gzip_min_length` skips small responses, and "The length is determined only from the Content-Length response header field". A proxied response sent in chunks has none, so it is compressed whatever its size. To see that, a back end that streams:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/site;

    gzip            on;
    gzip_types      text/plain text/css application/json application/javascript image/svg+xml;
    gzip_min_length 1000;

    location /app/ {
        proxy_pass http://127.0.0.1:8081/;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -H 'Accept-Encoding: gzip' -o /dev/null -w '%header{content-encoding}' http://static.example.test/mime.txt)" = gzip ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for f in index.html mime.txt items.json tiny.css 'app/stream?n=1'; do printf '%-15s %s\n' "$f" "$(curl -sS -m 10 -H 'Accept-Encoding: gzip' -o /dev/null -w '%{size_download} [%header{content-encoding}]' "http://static.example.test/$f")"; done; curl -sS -m 10 http://static.example.test/app/stream?n=1 | wc -c
index.html      896 []
mime.txt        1155 [gzip]
items.json      29753 [gzip]
tiny.css        16 []
app/stream?n=1  34 [gzip]
14
```
<!-- capture: the five results; the stream's 14 bytes grew to 34; the exact compressed sizes depend on the node's zlib -->

- **`mime.txt`** and **`items.json`** are now compressed: 5,349 bytes to 1,155, 219,958 to 29,753, a seventh of the size.
- **`index.html`** is 896 bytes, under the 1,000 of this `gzip_min_length`, and **`tiny.css`** is under any sensible minimum.
- **`/app/stream?n=1`** is labapp's one line, `app1 line 1/1`, 14 bytes sent chunked. With no `Content-Length` to compare, nginx compressed it, and the gzip header and trailer alone are 18 bytes: 34 out for 14 in.

A minimum of a few hundred bytes to a kilobyte is usual: of the servers compared in the last lesson, Caddy uses 512 and Traefik 1,024, and CloudFront compresses nothing under 1,000 bytes. The docs' 20 is about the size of the gzip header and trailer themselves.

## What compression does to the headers

```console runnable
$ curl -sS -m 10 -D - -o /dev/null http://static.example.test/items.json; curl -sS -m 10 -H 'Accept-Encoding: gzip' -D - -o /dev/null http://static.example.test/items.json
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 12:00:00 GMT
Content-Type: application/json
Content-Length: 219958
Last-Modified: Mon, 16 Nov 2026 11:58:00 GMT
Connection: keep-alive
ETag: "6afaefc8-35b36"
Accept-Ranges: bytes

HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 12:00:00 GMT
Content-Type: application/json
Last-Modified: Mon, 16 Nov 2026 11:58:00 GMT
Transfer-Encoding: chunked
Connection: keep-alive
ETag: W/"6afaefc8-35b36"
Content-Encoding: gzip

```
<!-- capture: the two header sets; the dates and the ETag's first half vary -->

`-D -` dumps the response headers to standard output and `-o /dev/null` throws the body away. Side by side:

- **`Content-Length: 219958`** is gone from the compressed one, replaced by **`Transfer-Encoding: chunked`**: nginx compresses as it sends and cannot know the final size in advance, so an HTTP/1.1 client gets the body in chunks, the last of them empty.
- **`ETag: "6afaefc8-35b36"`**, the file's modification time and size in hexadecimal (0x35b36 is 219,958), became **`W/"6afaefc8-35b36"`**: a weak tag, "the same meaning, not the same bytes", which [[serving-static-content]] showed nginx doing since 1.7.3.
- **`Accept-Ranges: bytes`** is gone: a client cannot ask for bytes 1,000 to 2,000 of a compressed stream that is different every time it is made.
- **`Content-Encoding: gzip`** was added, and `Content-Type` stayed `application/json`.

The gzip filter only compresses responses with status 200, 403 or 404 (so 403 and 404 pages are compressed, a 500 page is not), and it skips any response that already has a `Content-Encoding`. It also skips **HEAD** requests, which have no body to compress:

```console runnable
$ curl -sS -m 10 -I -H 'Accept-Encoding: gzip' http://static.example.test/items.json | grep -i -E '^(content-length|content-encoding|etag)'
Content-Length: 219958
ETag: "6afaefc8-35b36"
```
<!-- capture: no Content-Encoding on HEAD, the full length and a strong ETag -->

So `curl -I` is the wrong tool to check compression: test with a GET and `-D - -o /dev/null`.

## Levels, buffers and the ratio

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`gzip_comp_level`](https://nginx.org/en/docs/http/ngx_http_gzip_module.html#gzip_comp_level) | `gzip_comp_level level;` | `gzip_comp_level 1;` | `http`, `server`, `location` |
| [`gzip_buffers`](https://nginx.org/en/docs/http/ngx_http_gzip_module.html#gzip_buffers) | `gzip_buffers number size;` | `gzip_buffers 32 4k\|16 8k;` | `http`, `server`, `location` |

The level goes from 1 to 9, and each step costs more CPU for less gain. nginx compresses every response anew, in the worker, while other connections wait for the same CPU ([[what-nginx-is]]), so the level is a CPU budget. The **`$gzip_ratio`** variable holds the "achieved compression ratio, computed as the ratio between the original and compressed response sizes", and exists only once the response is done, so a log is where to read it:

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
log_format ratio '$uri $gzip_ratio';

server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/site;
    access_log /var/log/nginx/ratio.log ratio;

    gzip            on;
    gzip_types      text/plain text/css application/json application/javascript image/svg+xml;
    gzip_min_length 256;

    location /l1/ { alias /home/learner/lab/site/; gzip_comp_level 1; }
    location /l5/ { alias /home/learner/lab/site/; gzip_comp_level 5; }
    location /l9/ { alias /home/learner/lab/site/; gzip_comp_level 9; }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/l9/items.json)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for l in l1 l5 l9; do curl -sS -m 10 -H 'Accept-Encoding: gzip' -o /dev/null -w "$l %{size_download}\n" http://static.example.test/$l/items.json; done; curl -sS -m 10 -o /dev/null http://static.example.test/l9/items.json; tail -n 4 /var/log/nginx/ratio.log
l1 29753
l5 25972
l9 24850
/l1/items.json 7.39
/l5/items.json 8.47
/l9/items.json 8.85
/l9/items.json -
```
<!-- capture: the three sizes and the four log lines; the sizes depend on the node's zlib; the last line is the request without Accept-Encoding -->

- **Level 1** already took the file to a seventh of its size, **5** to an eighth, and **9** saved another 4 per cent on top of 5 for noticeably more work per byte. The default of 1 is a fair choice for dynamic responses on a busy server; 4 to 6 is the common compromise. Files that do not change are better compressed once, at 9, ahead of time, which the next lesson does.
- **`$gzip_ratio`** is 219,958 divided by the compressed size, with two decimals; for the request without `Accept-Encoding` nothing was compressed and the variable is empty, logged as `-`.
- **`log_format ratio`** is at the top of the file, outside the server: a format belongs to the `http` level, and the files of `conf.d` are included inside `http` ([[logging]]).

`gzip_buffers` sets the buffers the compressed output is written into before it goes to the client: by default 32 of one memory page each, 128 KB per response being compressed, which is plenty. Fewer only means more rounds of writing. The bigger cost is zlib's own state, which nginx allocates in one piece for every response it compresses, "200K-400K" as a comment in the source puts it: about 260 KB with the full 32 KB window. For a response whose `Content-Length` is known and small, nginx shrinks the window and the memory to fit.

The source also has four directives the documentation does not list, `gzip_window`, `gzip_hash`, `gzip_no_buffer` and `postpone_gzipping`. Undocumented means unsupported: leave them alone.

## HTTP/1.0, Vary and old browsers

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`gzip_http_version`](https://nginx.org/en/docs/http/ngx_http_gzip_module.html#gzip_http_version) | `gzip_http_version 1.0 \| 1.1;` | `gzip_http_version 1.1;` | `http`, `server`, `location` |
| [`gzip_vary`](https://nginx.org/en/docs/http/ngx_http_gzip_module.html#gzip_vary) | `gzip_vary on \| off;` | `gzip_vary off;` | `http`, `server`, `location` |
| [`gzip_disable`](https://nginx.org/en/docs/http/ngx_http_gzip_module.html#gzip_disable) | `gzip_disable regex ...;` | none | `http`, `server`, `location` |

- **`gzip_http_version`** "Sets the minimum HTTP version of a request required to compress a response". HTTP/1.0 has no chunked encoding, so a compressed body there can only end by closing the connection, and HTTP/1.0 proxies cached one copy for everyone. HTTP/2 and HTTP/3 count as above 1.1.
- **`gzip_vary on`** adds `Vary: Accept-Encoding` whenever gzip, `gzip_static` or `gunzip` is active for the response, compressed or not, so a cache in front never hands the gzipped copy to a client that did not ask for it.
- **`gzip_disable`** turns compression off for requests whose `User-Agent` matches one of the regular expressions (0.6.23). The mask `msie6` (0.7.12) stands for `MSIE [4-6]\.` "but works faster", and since 0.8.11 leaves out `MSIE 6.0; ... SV1`, the Windows XP SP2 build that handles gzip. Those browsers are long gone; the directive remains for a client of your own that mishandles gzip.

The three together, in the server of `static.conf`:

```sh runnable
sudo sed -i 's|^    gzip_min_length 256;|    gzip_min_length 256;\n    gzip_vary       on;\n    gzip_disable    msie6 "^labbot/";|' /etc/nginx/conf.d/static.conf
grep -n -E 'gzip_(vary|disable)' /etc/nginx/conf.d/static.conf
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ -n "$(curl -sS -m 10 -o /dev/null -w '%header{vary}' http://static.example.test/items.json)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; u=http://static.example.test/items.json; ae='Accept-Encoding: gzip'; w='[%header{content-encoding}] vary=%header{vary}\n'; printf 'http/1.0   '; curl -sS -m 10 --http1.0 -H "$ae" -o /dev/null -w "$w" $u; printf 'no gzip    '; curl -sS -m 10 -o /dev/null -w "$w" $u; printf 'tiny.css   '; curl -sS -m 10 -H "$ae" -o /dev/null -w "$w" http://static.example.test/tiny.css; printf 'labbot     '; curl -sS -m 10 -A 'labbot/2.0' -H "$ae" -o /dev/null -w "$w" $u; printf 'msie 6     '; curl -sS -m 10 -A 'Mozilla/4.0 (compatible; MSIE 6.0; Windows NT 5.1)' -H "$ae" -o /dev/null -w "$w" $u; printf 'msie 6 sv1 '; curl -sS -m 10 -A 'Mozilla/4.0 (compatible; MSIE 6.0; Windows NT 5.1; SV1)' -H "$ae" -o /dev/null -w "$w" $u
http/1.0   [] vary=Accept-Encoding
no gzip    [] vary=Accept-Encoding
tiny.css   [] vary=
labbot     [] vary=Accept-Encoding
msie 6     [] vary=Accept-Encoding
msie 6 sv1 [gzip] vary=Accept-Encoding
```
<!-- capture: the six lines; only the SV1 user agent is compressed; tiny.css has no Vary -->

The `sed` added two lines after `gzip_min_length 256;`; the `grep` shows them with their line numbers. In the test, `--http1.0` sends an HTTP/1.0 request and `-A` sets the `User-Agent`.

- **HTTP/1.0** and the request **without gzip** were not compressed, and both still carry `Vary: Accept-Encoding`: a cache must know the answer would differ for other clients.
- **`tiny.css`** carries no `Vary`: at 16 bytes it is under `gzip_min_length`, so it would never be compressed for anyone, and nothing varies.
- **`labbot/2.0`** matched the regular expression, and **MSIE 6.0** the `msie6` mask; **MSIE 6.0 with `SV1`** did not, and was compressed.

## gzip_proxied: the request came through a proxy

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`gzip_proxied`](https://nginx.org/en/docs/http/ngx_http_gzip_module.html#gzip_proxied) | `gzip_proxied off \| expired \| no-cache \| no-store \| private \| no_last_modified \| no_etag \| auth \| any ...;` | `gzip_proxied off;` | `http`, `server`, `location` |

The name misleads. It is not about nginx proxying to a back end: the `/app/` stream above was compressed under the default `off`. "The fact that the request is proxied is determined by the presence of the Via request header field": it is about nginx standing **behind** a proxy or a CDN that adds `Via`, as many proxies and CDNs do. With the default, nginx compresses nothing for such requests: an old shared cache might store the gzipped copy and hand it to everyone. The parameters list when compression is safe anyway, because the response is not one a cache keeps:

| Parameter | Compress when |
| --- | --- |
| `expired` | the response has an `Expires` that disables caching |
| `no-cache`, `no-store`, `private` | its `Cache-Control` has that value |
| `no_last_modified` | it has no `Last-Modified` |
| `no_etag` | it has no `ETag` |
| `auth` | the request has an `Authorization` header |
| `any` | always |
| `off` | never, whatever else is listed |

The source, `ngx_http_gzip_ok` in the core module, applies them in an order the table does not show: `auth` first; then, if the response has an `Expires`, only `expired` decides; otherwise, if it has a `Cache-Control`, only `no-cache`, `no-store` and `private` decide; and a response with neither header is compressed unless `no_last_modified` or `no_etag` holds it back. Three locations show it, with the docs' own example line:

```sh runnable
sudo sed -i 's|^    gzip_vary       on;|    gzip_vary       on;\n    gzip_proxied    expired no-cache no-store private auth;\n\n    location /fresh/ { alias /home/learner/lab/site/; expires 1h; }\n    location /stale/ { alias /home/learner/lab/site/; expires epoch; }|' /etc/nginx/conf.d/static.conf
grep -n -E 'gzip_proxied|location /(fresh|stale)/' /etc/nginx/conf.d/static.conf
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/stale/items.json)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in items.json fresh/items.json stale/items.json; do printf '%-17s %s\n' $p "$(curl -sS -m 10 -H 'Via: 1.1 cdn.example.test' -H 'Accept-Encoding: gzip' -o /dev/null -w '[%header{content-encoding}] %header{cache-control}' http://static.example.test/$p)"; done; printf '%-17s %s\n' 'fresh + auth' "$(curl -sS -m 10 -H 'Via: 1.1 cdn.example.test' -H 'Authorization: Bearer x' -H 'Accept-Encoding: gzip' -o /dev/null -w '[%header{content-encoding}]' http://static.example.test/fresh/items.json)"
items.json        [gzip] 
fresh/items.json  [] max-age=3600
stale/items.json  [gzip] no-cache
fresh + auth      [gzip]
```
<!-- capture: the four lines -->

- **`items.json`** has neither `Expires` nor `Cache-Control`, and the list has neither `no_last_modified` nor `no_etag`, so it falls through to "compress". Behind a CDN, every plain static file is compressed with the docs' example.
- **`fresh/`**: `expires 1h` sets an `Expires` an hour ahead (and `Cache-Control: max-age=3600`). An `Expires` that still allows caching means no compression.
- **`stale/`**: `expires epoch` sets `Expires` to 1 January 1970 and `Cache-Control: no-cache`; `expired` allows it.
- **`fresh + auth`**: an `Authorization` header and `auth` win before any of that is looked at.

Today's caches and CDNs key on `Vary: Accept-Encoding`, so the old fear is mostly history: behind a CDN, `gzip_proxied any;` with `gzip_vary on;` compresses everything correctly. `gzip_static` and `gunzip` read the same `gzip_proxied`, `gzip_http_version` and `gzip_disable`: they are directives of the core module, documented on the gzip page.

## Which Accept-Encoding values count

nginx reads `Accept-Encoding` itself, in `ngx_http_gzip_ok`:

```console runnable
$ for ae in 'gzip' 'gzip;q=0' 'br, gzip;q=0.5' 'deflate, br' 'x-gzip' '*' 'GZIP'; do printf '%-15s %s\n' "$ae" "$(curl -sS -m 10 -H "Accept-Encoding: $ae" -o /dev/null -w '[%header{content-encoding}]' http://static.example.test/items.json)"; done
gzip            [gzip]
gzip;q=0        []
br, gzip;q=0.5  [gzip]
deflate, br     []
x-gzip          []
*               []
GZIP            [gzip]
```
<!-- capture: the seven lines -->

`gzip` anywhere in the list, in any case, with no weight or a weight above 0, turns compression on, and `q=0` or `q=0.000` turns it off. `x-gzip`, which RFC 9110 says a recipient should treat as gzip, and `*`, "anything", do not count: nginx looks for the word `gzip` at the start of an entry.

## BREACH

"When using the SSL/TLS protocol, compressed responses may be subject to BREACH attacks", the gzip docs warn. [BREACH](https://www.breachattack.com/) needs three things in one response: HTTP compression, input from the attacker reflected in the body (a search term, a query parameter), and a secret in the same body (a CSRF token). An attacker who can make the victim's browser send many requests and can see the size of the encrypted responses guesses the secret one character at a time: a right guess compresses better against the secret and the response gets a byte shorter. TLS does not help, because it hides the bytes, not the length.

Turning gzip off everywhere is the bluntest fix. The usual ones are narrower: no compression on the pages that hold secrets and echo input (`gzip off;` in those locations), secrets masked with a fresh random value on every response so they never repeat, and the secret kept out of the body (in a cookie flagged `SameSite`). Static files, scripts and stylesheets hold no secrets and are safe to compress.

## Brotli and zstd

nginx has no Brotli or Zstandard in its source. Both come from third-party modules, built as dynamic modules against the exact nginx they will be loaded into:

| Module | Directives | Notes |
| --- | --- | --- |
| [ngx_brotli](https://github.com/google/ngx_brotli), from Google | `brotli`, `brotli_types`, `brotli_comp_level` (default 6), `brotli_static`, `brotli_window`, `brotli_min_length`, `$brotli_ratio` | two modules, a filter and a static one; the README builds them with `./configure --with-compat --add-dynamic-module=/path/to/ngx_brotli` and "exactly the same ./configure arguments as your Nginx" |
| [zstd-nginx-module](https://github.com/tokers/zstd-nginx-module) | `zstd`, `zstd_types`, `zstd_comp_level` (default 1), `zstd_min_length`, `zstd_buffers`, `zstd_static` | "currently considered experimental" by its author |

They mirror the gzip module directive for directive, so one configuration can offer all three, and a client that lists `br` or `zstd` in `Accept-Encoding` gets that coding. Brotli, in the words of the ngx_brotli README, "is similar in speed with deflate but offers more dense compression". Ubuntu's archive has a Brotli module package for Ubuntu's own nginx 1.28, and nginx refuses to load a module built for another version, so on nginx.org's packages you build it yourself, which [[modules-and-building-from-source]] does with `--with-compat`. Many sites skip the module and serve files compressed ahead of time, or let a CDN in front do Brotli and zstd while nginx sends gzip.

```mistakes
- **`gzip on;` and nothing else.** Only `text/html` is compressed; CSS, JavaScript and JSON need `gzip_types`.
- **Checking compression with `curl -I`.** HEAD responses are never compressed; use a GET with `-H 'Accept-Encoding: gzip' -D - -o /dev/null`.
- **Compressing pictures, video and archives.** They are compressed already; list text types, not `*`.
- **Trusting `gzip_min_length` for proxied streams.** It reads only `Content-Length`, so chunked responses of any size are compressed.
- **Reading `gzip_proxied` as "compress what nginx proxies".** It is about requests that arrive with a `Via` header; behind a CDN, set it, and `gzip_vary on`.
- **Level 9 for dynamic responses.** It costs several times the CPU of level 1 for a few per cent; compress static files ahead of time instead.
- **Compressing pages that echo input next to a secret, over TLS.** That is the BREACH setup; switch gzip off there or mask the secret.
```

## Practice

```quiz
id: gc-only-html
question: "A server has `gzip on;` and nothing else about gzip. A client sends `Accept-Encoding: gzip`. Which of these responses are compressed?"
options:
  - text: "A 5 KB `text/html` page"
    correct: true
  - text: "A 50 KB `text/css` file"
    why: "text/css is not in the default gzip_types."
  - text: "A 50 KB `application/json` response"
    why: "Only text/html is compressed until gzip_types lists more."
  - text: "Every response over 20 bytes"
explain: "gzip_types defaults to text/html, which is always included."
```

```quiz
id: gc-head
question: "`curl -I -H 'Accept-Encoding: gzip'` against a server with gzip on shows `Content-Length` and no `Content-Encoding`. Why?"
options:
  - "gzip_vary is off"
  - text: "curl -I sends HEAD, and the gzip filter skips responses with no body"
    correct: true
  - "The response is smaller than gzip_min_length"
  - "curl does not send Accept-Encoding with -I"
explain: "Test compression with a GET, -D - and -o /dev/null."
```

```quiz
id: gc-headers
question: "What happens to the headers of a static file when nginx gzips it on the fly? Choose all that apply."
options:
  - text: "Content-Length is removed and the body is sent chunked"
    correct: true
  - text: "The ETag becomes weak, W/\"...\""
    correct: true
  - text: "Accept-Ranges is removed"
    correct: true
  - text: "Content-Type becomes application/gzip"
    why: "Content-Type stays the type of the decoded content; Content-Encoding says it is gzipped."
explain: "Any filter that changes the body changes these three headers."
```

```quiz
id: gc-proxied
question: "nginx proxies `/api/` to a back end, has `gzip on;` with `application/json` in `gzip_types`, and `gzip_proxied` is left at `off`. A browser with `Accept-Encoding: gzip` and no proxy in between asks for `/api/items`. Is the JSON compressed?"
options:
  - text: "Yes: gzip_proxied looks for a Via header in the request, and this request has none"
    correct: true
  - text: "No: gzip_proxied off disables compression of proxied responses"
    why: "That is the common misreading; the directive is about the request having come through a proxy."
  - "Only if the back end sends Content-Length"
  - "Only with gzip_vary on"
explain: "gzip_proxied matters when nginx sits behind a CDN or proxy that adds Via."
```

```quiz
id: gc-chunked
question: "`gzip_min_length 1000;` is set. A back end streams a 40-byte `text/plain` response in chunks, without Content-Length. What does nginx do?"
options:
  - "Skips it: 40 is under 1000"
  - text: "Compresses it: the length is taken only from Content-Length, which it does not have"
    correct: true
  - "Buffers it to measure it first"
  - "Returns 411"
explain: "Small chunked responses can come out bigger than they went in."
```

```task
id: gc-shop
title: Compress the shop's text
goal: |
  `shop.example.test` serves `/home/learner/lab/shop`, in `/etc/nginx/conf.d/shop.conf`, and compresses nothing. Change that file so that, for clients that accept gzip:

  - CSS, JavaScript, JSON, SVG and plain text are compressed (`text/css`, `application/javascript`, `application/json`, `image/svg+xml`, `text/plain`), as well as HTML;
  - nothing under 256 bytes is compressed;
  - the level is 5;
  - every response that could be compressed carries `Vary: Accept-Encoding`.

  The PNG must not be compressed. Test and reload.
setup: |
  mkdir -p /home/learner/lab/shop
  cd /home/learner/lab/shop
  i=0; while [ $i -lt 40 ]; do echo ".item-$i { color: #333333; margin: ${i}px; }"; i=$((i+1)); done > app.css
  i=0; while [ $i -lt 40 ]; do echo "function item$i() { return document.getElementById('item-$i'); }"; i=$((i+1)); done > app.js
  python3 -c 'import json; print(json.dumps([{"id": i, "name": "item %d" % i} for i in range(200)]))' > data.json
  python3 -c 'print("<svg xmlns=\"http://www.w3.org/2000/svg\">" + "".join("<circle cx=\"%d\" cy=\"%d\" r=\"5\"/>" % (i, i) for i in range(40)) + "</svg>")' > logo.svg
  seq 1 1000 > big.txt
  seq 1 60 > small.txt
  head -c 3000 /dev/urandom > photo.png
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      root /home/learner/lab/shop;
  }
  EOF
  sudo nginx -t 2>/dev/null && sudo nginx -s reload
hints:
  - "`gzip on;`, then `gzip_types` with the five types; text/html is always included."
  - "`gzip_min_length 256;`, `gzip_comp_level 5;`, `gzip_vary on;`"
  - "Check with `curl -sS -H 'Accept-Encoding: gzip' -o /dev/null -w '%header{content-encoding}\\n' http://shop.example.test/app.css`."
checks:
  - name: CSS, JavaScript, JSON, SVG and big.txt arrive gzipped
    run: |
      for f in app.css app.js data.json logo.svg big.txt; do echo "$f $(curl -sS -m 10 -H 'Accept-Encoding: gzip' -o /dev/null -w '[%header{content-encoding}]' http://shop.example.test/$f 2>&1)"; done
    expect: |
      app.css [gzip]
      app.js [gzip]
      data.json [gzip]
      logo.svg [gzip]
      big.txt [gzip]
    within: 30
  - name: The PNG and the 171-byte small.txt are not compressed
    run: |
      for f in photo.png small.txt; do echo "$f $(curl -sS -m 10 -H 'Accept-Encoding: gzip' -o /dev/null -w '[%header{content-encoding}]' http://shop.example.test/$f 2>&1)"; done
    expect: |
      photo.png []
      small.txt []
  - name: A compressible response varies on Accept-Encoding, even uncompressed
    run: curl -sS -m 10 -o /dev/null -w '%header{vary}' http://shop.example.test/app.css 2>&1
    expect: Accept-Encoding
  - name: The level is 5
    run: sudo nginx -T 2>/dev/null | grep -c -E '^\s*gzip_comp_level\s+5;' || true
    match: '[1-9][0-9]*'
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      root /home/learner/lab/shop;

      gzip            on;
      gzip_types      text/plain text/css application/javascript application/json image/svg+xml;
      gzip_min_length 256;
      gzip_comp_level 5;
      gzip_vary       on;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: gc-cdn
title: Compress for the CDN and log the ratio
goal: |
  `shop.example.test` now sits behind a CDN, whose requests carry `Via: 1.1 cdn.example.test`. Its `/data.json` is sent with `expires 1h`, and the CDN keys its cache on `Accept-Encoding`. Change `/etc/nginx/conf.d/shop.conf` so that:

  - requests that come through the CDN are compressed like any other, whatever the response's caching headers;
  - every request to the shop is logged to `/var/log/nginx/shop-ratio.log` in a format named `shopratio` with two fields: `$uri` and `$gzip_ratio`, separated by a space.

  Test and reload.
setup: |
  mkdir -p /home/learner/lab/shop
  python3 -c 'import json; print(json.dumps([{"id": i, "name": "item %d" % i} for i in range(200)]))' > /home/learner/lab/shop/data.json
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      root /home/learner/lab/shop;

      gzip       on;
      gzip_types application/json;
      gzip_vary  on;

      location = /data.json {
          expires 1h;
      }
  }
  EOF
  sudo nginx -t 2>/dev/null && sudo nginx -s reload
hints:
  - "`gzip_proxied any;` compresses requests that carry `Via`, whatever their caching headers."
  - "`log_format shopratio '$uri $gzip_ratio';` goes outside the server block, and `access_log /var/log/nginx/shop-ratio.log shopratio;` inside it. The lesson's `static.conf` already defines a format named `ratio`, and names must be unique."
checks:
  - name: A request through the CDN is compressed
    run: |
      curl -sS -m 10 -H 'Via: 1.1 cdn.example.test' -H 'Accept-Encoding: gzip' -o /dev/null -w '[%header{content-encoding}]' http://shop.example.test/data.json 2>&1
    expect: "[gzip]"
    within: 30
  - name: The log has the URI and a ratio
    run: |
      curl -sS -m 10 -H 'Via: 1.1 cdn.example.test' -H 'Accept-Encoding: gzip' -o /dev/null http://shop.example.test/data.json 2>&1
      tail -n 1 /var/log/nginx/shop-ratio.log 2>&1
    match: '/data\.json [0-9]+\.[0-9][0-9]'
  - name: An uncompressed request logs a hyphen
    run: |
      curl -sS -m 10 -o /dev/null http://shop.example.test/data.json 2>&1
      tail -n 1 /var/log/nginx/shop-ratio.log 2>&1
    expect: /data.json -
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  log_format shopratio '$uri $gzip_ratio';

  server {
      listen 80;
      server_name shop.example.test;
      root /home/learner/lab/shop;
      access_log /var/log/nginx/shop-ratio.log shopratio;

      gzip         on;
      gzip_types   application/json;
      gzip_vary    on;
      gzip_proxied any;

      location = /data.json {
          expires 1h;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
