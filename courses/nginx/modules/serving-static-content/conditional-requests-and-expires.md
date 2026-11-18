---
id: conditional-requests-and-expires
title: Validators, conditional requests and expires
summary: "How a browser keeps a file and asks again cheaply. nginx sends a Last-Modified and an ETag made from the file's modification time and size, and answers If-None-Match and If-Modified-Since with 304, If-Match and If-Unmodified-Since with 412; etag and if_modified_since change how. expires sets how long a copy stays fresh, in every form it takes, and empty_gif answers with a one-pixel image from memory."
minutes: 40
objectives:
  - Read `Last-Modified` and `ETag` on a static file, and compute the ETag from the file's modification time and size
  - Get a 304 with `If-None-Match` and `If-Modified-Since`, and say what a 304 leaves out
  - Choose `if_modified_since exact`, `before` or `off`, and turn the ETag off with `etag off`
  - Get a 412 with `If-Match` and `If-Unmodified-Since`, and tell weak from strong comparison
  - Set freshness with `expires` in each of its forms, and read the `Expires` and `Cache-Control` it writes
  - Serve a one-pixel GIF with `empty_gif`
sources:
  - title: "nginx: etag"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#etag
  - title: "nginx: if_modified_since"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#if_modified_since
  - title: "nginx: expires"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html#expires
  - title: "nginx: Module ngx_http_empty_gif_module"
    url: https://nginx.org/en/docs/http/ngx_http_empty_gif_module.html
  - title: "nginx source: ngx_http_not_modified_filter_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_not_modified_filter_module.c
  - title: "RFC 9110: HTTP Semantics, Conditional Requests"
    url: https://www.rfc-editor.org/rfc/rfc9110.html#name-conditional-requests
  - title: "RFC 9111: HTTP Caching"
    url: https://www.rfc-editor.org/rfc/rfc9111.html
resources:
  - title: "MDN: HTTP caching"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Guides/Caching
    kind: guide
    note: "How browsers use freshness and validators, with the headers in context."
  - title: "curl: --etag-compare and --etag-save"
    url: https://curl.se/docs/manpage.html#--etag-compare
    kind: reference
    note: "The two options that make curl behave like a cache with an ETag."
---

## Two validators for every file

A browser that has a copy of a file wants to know whether it is still good without downloading it again. HTTP gives the server two ways to name a version of a file, called **validators**: the time it last changed, in `Last-Modified`, and an opaque tag, in `ETag`. The client sends one back in a **conditional request**, and the server answers **304 Not Modified**, with no body, when the copy is current. This lesson is nginx's side of that, for static files; [[proxy-caching]] is the side where nginx itself is the cache.

```console runnable
$ mkdir -p ~/lab/site; echo hello > ~/lab/site/hello.txt; touch -d @1767225600 ~/lab/site/hello.txt; stat -c '%Y %s %n' ~/lab/site/hello.txt; printf '"%x-%x"\n' $(stat -c '%Y %s' ~/lab/site/hello.txt)
1767225600 6 /home/learner/lab/site/hello.txt
"6955b900-6"
```

**`stat -c '%Y %s %n'`** prints the file's modification time in seconds since 1970, its size in bytes and its name. `touch -d @1767225600` fixed the time at midnight on 1 January 2026, UTC, so the values below are the same on every machine. **`printf '"%x-%x"'`** prints both numbers in hexadecimal, joined by a dash, in quotes: that is exactly the ETag nginx makes for a static file.

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/site;

    location /noetag/ {
        alias /home/learner/lab/site/;
        etag off;
    }

    location /before/ {
        alias /home/learner/lab/site/;
        if_modified_since before;
    }

    location /never/ {
        alias /home/learner/lab/site/;
        if_modified_since off;
    }
}
EOF
```

The site's root and three more URLs for the same folder, each with one setting changed; the sections below use them.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/noetag/hello.txt)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -i http://static.example.test/hello.txt
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 11:00:00 GMT
Content-Type: text/plain
Content-Length: 6
Last-Modified: Thu, 01 Jan 2026 00:00:00 GMT
Connection: keep-alive
ETag: "6955b900-6"
Accept-Ranges: bytes

hello
```
<!-- capture: the headers in nginx's order, the Last-Modified and the ETag computed above -->

- **`Last-Modified: Thu, 01 Jan 2026 00:00:00 GMT`**: the file's modification time, as an HTTP date in GMT.
- **`ETag: "6955b900-6"`**: [`etag`](https://nginx.org/en/docs/http/ngx_http_core_module.html#etag), `etag on | off;`, default `on`, in `http`, `server` and `location` (1.3.3), "Enables or disables automatic generation of the ETag response header field for static resources". nginx builds it from the same modification time, `6955b900`, and the size, `6`: it changes when either does, and needs no reading of the file.
- **`Accept-Ranges: bytes`**: the client may ask for part of the file with a `Range` header, which [[compression-and-response-filters]] covers with range requests.

Because both validators come from the modification time, a deploy that rewrites every file, changed or not, gives every file a new ETag and a new date, and every browser downloads everything again. Two servers behind a load balancer with copies made at different times give the same file two ETags. Deploy with a tool that keeps modification times, such as `rsync -a`, whose `-t` part copies them.

## Conditional GETs

```console runnable
$ curl -sS -m 10 -i -H 'If-None-Match: "6955b900-6"' http://static.example.test/hello.txt
HTTP/1.1 304 Not Modified
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 11:00:04 GMT
Last-Modified: Thu, 01 Jan 2026 00:00:00 GMT
Connection: keep-alive
ETag: "6955b900-6"

$ curl -sS -m 10 --etag-save ~/lab/etag -o /dev/null -w '%{http_code}\n' http://static.example.test/hello.txt; cat ~/lab/etag; curl -sS -m 10 --etag-compare ~/lab/etag -o /dev/null -w '%{http_code}\n' http://static.example.test/hello.txt
200
"6955b900-6"
304

$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -z 'Thu, 01 Jan 2026 00:00:00 GMT' http://static.example.test/hello.txt; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -z ~/lab/site/hello.txt http://static.example.test/hello.txt
304
304
```
<!-- capture: the 304's headers, and the four codes -->

- **`-H 'If-None-Match: "6955b900-6"'`**: "send it unless its ETag is this one". It is, so **304 Not Modified**: the status line, the validators, no `Content-Type`, no `Content-Length`, no `Accept-Ranges`, and no body. RFC 9110 asks a 304 to carry the headers a cache needs to refresh its copy (`Date`, `ETag`, `Cache-Control`, `Expires`), and nginx drops the ones that describe a body it is not sending.
- **`--etag-save ~/lab/etag`** writes the response's ETag to a file, and **`--etag-compare ~/lab/etag`** sends it back as `If-None-Match`: curl behaving like a browser's cache.
- **`-z DATE`** sends `If-Modified-Since: DATE`, "send it if it changed after this"; **`-z FILE`** takes the date from a local file's modification time. Both are the file's own date, so 304.

A file that changes gets a new ETag, and the old tag no longer matches:

```console runnable
$ echo 'news, take one' > ~/lab/site/news.txt; e=$(curl -sS -m 10 -I http://static.example.test/news.txt | tr -d '\r' | sed -n 's/^ETag: //p'); echo "$e"; echo 'news, the second take' > ~/lab/site/news.txt; curl -sS -m 10 -H "If-None-Match: $e" -w '%{http_code}\n' http://static.example.test/news.txt
"6afadf30-f"
news, the second take
200
```
<!-- capture: an ETag whose first half is the current time in hex and second half f (15 bytes); the new body with 200 -->

`-I` sends a `HEAD`, and `sed -n 's/^ETag: //p'` prints the value of the `ETag` line: the time the file was written, in hexadecimal, and its 15 bytes, `f`. The second version is 22 bytes, so its ETag differs at least in its size half, and the client got the new body with 200. Two versions of the same size written within one second would get the same ETag, since the time is counted in whole seconds: rare, but possible for a file a script rewrites in a hurry.

### if_modified_since

| Syntax | Default | Context |
| --- | --- | --- |
| `if_modified_since off \| exact \| before;` | `if_modified_since exact;` | `http`, `server`, `location` |

[if_modified_since](https://nginx.org/en/docs/http/ngx_http_core_module.html#if_modified_since) (0.7.24) "Specifies how to compare modification time of a response with the time in the If-Modified-Since request header field": **`exact`**, a 304 only for the exact time; **`before`**, a 304 when the file's time is "less than or equal to" the client's; **`off`** (0.7.34), "the response is always considered modified".

```console runnable
$ printf '%-9s %-6s %-6s %s\n' location equal later earlier; for d in / /before/ /never/; do printf '%-9s' $d; for t in 'Thu, 01 Jan 2026 00:00:00 GMT' 'Fri, 02 Jan 2026 00:00:00 GMT' 'Wed, 31 Dec 2025 00:00:00 GMT'; do printf ' %-6s' "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' -H "If-Modified-Since: $t" http://static.example.test${d}hello.txt)"; done; echo; done
location  equal  later  earlier
/         304    200    200
/before/  304    304    200
/never/   200    200    200
```
<!-- capture: the nine codes -->

Each row is one location, each column an `If-Modified-Since` equal to the file's time, a day later, and a day earlier. A date later than the file's, `later`, is what a client sends when it took its date from somewhere other than `Last-Modified`, the time it received the copy, say. With `exact` that is a 200: nginx takes it to be a different version. RFC 9110 explains why a server may want exactly that: files "that appear to go back in time" when a server's clock is corrected or a file is restored from a backup. Under `before`, a client holding the newer copy would be told its copy is current. Keep `exact`; use `off` where a client must always get the full answer.

### When both are sent

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -H 'If-None-Match: "6955b900-6"' -H 'If-Modified-Since: Wed, 31 Dec 2025 00:00:00 GMT' http://static.example.test/hello.txt
200
```
<!-- capture: 200, though the ETag matches -->

The ETag matched and the date did not, and nginx sent the file: it gives a 304 only when every validator the client sent says the copy is current. RFC 9110 says a server "MUST ignore If-Modified-Since if the request contains an If-None-Match header field", which would have made this a 304. Browsers send both from the same stored response, so both agree and nothing differs in practice; it matters only for a client that builds its headers by hand.

### Several tags, weak tags, and the other two conditions

```console runnable
$ for h in 'If-None-Match: "x", "6955b900-6"' 'If-None-Match: *' 'If-None-Match: W/"6955b900-6"' 'If-Match: "6955b900-6"' 'If-Match: W/"6955b900-6"' 'If-Match: "nope"' 'If-Unmodified-Since: Wed, 31 Dec 2025 00:00:00 GMT'; do printf '%-51s %s\n' "$h" "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' -H "$h" http://static.example.test/hello.txt)"; done
If-None-Match: "x", "6955b900-6"                    304
If-None-Match: *                                    304
If-None-Match: W/"6955b900-6"                       304
If-Match: "6955b900-6"                              200
If-Match: W/"6955b900-6"                            412
If-Match: "nope"                                    412
If-Unmodified-Since: Wed, 31 Dec 2025 00:00:00 GMT  412
```
<!-- capture: the seven codes -->

- **A list** in `If-None-Match` matches if any tag in it does, and **`*`** matches any version at all.
- **`W/"..."`** is a **weak** tag: "the same meaning", not "the same bytes". `If-None-Match` uses the weak comparison, which ignores the `W/`, so it matched. nginx makes weak tags itself: since 1.7.3, a filter that changes the body, such as gzip in [[compression-and-response-filters]], turns `"6955b900-6"` into `W/"6955b900-6"`.
- **`If-Match`** is the opposite question, "go on only if it is still this version", and uses the **strong** comparison: the exact tag passes and gets the file with 200, the weak form and a wrong tag fail with **412 Precondition Failed**.
- **`If-Unmodified-Since`** fails with 412 when the file changed after the date: here it changed on 1 January, after 31 December.

The 412 conditions guard against lost updates: a client that edits a document sends `If-Match` with the tag it read, and the server refuses its change if someone else saved first. For files nginx only serves, they come up with WebDAV ([[fastcgi-uwsgi-and-scgi]]) and with download managers that resume a file only if it did not change. nginx checks conditions only for 200 responses, so a 404 stays a 404 whatever the request says.

### etag off

```console runnable
$ curl -sS -m 10 -I http://static.example.test/noetag/hello.txt | tr -d '\r' | grep -c '^ETag'; for h in 'If-None-Match: "6955b900-6"' 'If-Modified-Since: Thu, 01 Jan 2026 00:00:00 GMT'; do curl -sS -m 10 -o /dev/null -w "%{http_code} $h\n" -H "$h" http://static.example.test/noetag/hello.txt; done
0
200 If-None-Match: "6955b900-6"
304 If-Modified-Since: Thu, 01 Jan 2026 00:00:00 GMT
```
<!-- capture: no ETag, then 200 and 304 -->

`grep -c` counts the matching lines: no `ETag`. Without one, no `If-None-Match` can match (except `*`), so it is a 200; `Last-Modified` is still sent and still answers `If-Modified-Since` with 304. An ETag costs nothing to make and gives caches the stronger check, so turn it off only for a reason, such as a cache or CDN in front of nginx that should rely on `Last-Modified` alone.

## expires

| Syntax | Default | Context |
| --- | --- | --- |
| `expires [modified] time;` or `expires epoch \| max \| off;` | `expires off;` | `http`, `server`, `location`, `if in location` |

A validator lets a client ask cheaply; **freshness** lets it not ask at all. [expires](https://nginx.org/en/docs/http/ngx_http_headers_module.html#expires), in the headers module, "Enables or disables adding or modifying the Expires and Cache-Control response header fields". `Expires` is a date after which the copy is stale, from HTTP/1.0; `Cache-Control: max-age=N`, the number of seconds it stays fresh, wins over it in any HTTP/1.1 cache (RFC 9111). `expires` writes both. One location for each of its forms:

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/site;

    location /e-1h/       { alias /home/learner/lab/site/; expires 1h; }
    location /e-modified/ { alias /home/learner/lab/site/; expires modified +1h; }
    location /e-daily/    { alias /home/learner/lab/site/; expires @23h59m; }
    location /e-zero/     { alias /home/learner/lab/site/; expires 0; }
    location /e-minus/    { alias /home/learner/lab/site/; expires -1; }
    location /e-epoch/    { alias /home/learner/lab/site/; expires epoch; }
    location /e-max/      { alias /home/learner/lab/site/; expires max; }

    location = /pixel.gif {
        empty_gif;
        expires epoch;
    }
}
EOF
```

A location may sit on one line; nginx reads `;` and `{ }`, not line breaks.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/e-max/hello.txt)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; date -u; for e in 1h modified daily zero minus epoch max; do h=$(curl -sS -m 10 -I http://static.example.test/e-$e/hello.txt | tr -d '\r'); printf '%-9s %-30s %s\n' $e "$(echo "$h" | sed -n 's/^Expires: //p')" "$(echo "$h" | sed -n 's/^Cache-Control: //p')"; done
Mon Nov 16 11:05:00 UTC 2026
1h        Mon, 16 Nov 2026 12:05:00 GMT  max-age=3600
modified  Thu, 01 Jan 2026 01:00:00 GMT  no-cache
daily     Mon, 16 Nov 2026 23:59:00 GMT  max-age=46440
zero      Mon, 16 Nov 2026 11:05:00 GMT  max-age=0
minus     Mon, 16 Nov 2026 11:04:59 GMT  no-cache
epoch     Thu, 01 Jan 1970 00:00:01 GMT  no-cache
max       Thu, 31 Dec 2037 23:55:55 GMT  max-age=315360000
```
<!-- capture: the dates relative to date -u, and the seven Cache-Control values -->

| Form | Expires | Cache-Control |
| --- | --- | --- |
| `expires 1h;` | now plus the time | `max-age=3600`, the time in seconds |
| `expires modified +1h;` (0.7.0) | the file's modification time plus the time | the seconds left until then, or `no-cache` once it is past, as here: the file changed in January |
| `expires @23h59m;` (0.7.9) | the next 23:59 in the server's local time | the seconds until then, so every copy goes stale at the same moment of the day |
| `expires 0;` | now | `max-age=0`: stale at once, ask again every time |
| `expires -1;` (any negative time) | a second ago | `no-cache` |
| `expires epoch;` | `Thu, 01 Jan 1970 00:00:01 GMT` | `no-cache` |
| `expires max;` | `Thu, 31 Dec 2037 23:55:55 GMT` | `max-age=315360000`, ten years |
| `expires off;` | not touched | not touched |

`no-cache` does not mean "do not store": it means "store, but check with the server before each use", which, with the validators above, is a 304 of a few hundred bytes. The header that forbids storing is `no-store`, which `expires` never writes; [[headers-and-cors]] adds such headers with `add_header`. The time may also come from a variable (1.7.9), as in the docs' example that chooses it by type with a `map`, which [[variables-and-maps]] teaches:

```nginx
map $sent_http_content_type $expires {
    default         off;
    application/pdf 42d;
    ~image/         max;
}

expires $expires;
```

### Which responses get it

```console runnable
$ for u in /e-1h/hello.txt /e-1h/nope.txt; do printf '%-16s %s\n' $u "$(curl -sS -m 10 -I http://static.example.test$u | tr -d '\r' | grep -c -e '^Expires' -e '^Cache-Control') header(s)"; done; curl -sS -m 10 -I -H 'If-None-Match: "6955b900-6"' http://static.example.test/e-1h/hello.txt | tr -d '\r' | grep -e '^HTTP' -e '^Expires' -e '^Cache-Control'
/e-1h/hello.txt  2 header(s)
/e-1h/nope.txt   0 header(s)
HTTP/1.1 304 Not Modified
Expires: Mon, 16 Nov 2026 12:05:04 GMT
Cache-Control: max-age=3600
```
<!-- capture: two headers on the 200, none on the 404, both on the 304 -->

`expires` acts only when "the response code equals 200, 201 (1.3.10), 204, 206, 301, 302, 303, 304, 307 (1.1.16, 1.0.13), or 308 (1.13.0)". A 404 gets neither header, so an error is never kept as fresh; a 304 gets both, so a cache that revalidates its copy also renews its freshness, as RFC 9110 asks.

The usual plan for a site: files whose names change with their content, such as `app.3f9a1c.js` from a build tool, get `expires max;`, since a new version has a new name; the HTML that names them gets `expires -1;` or `0`, so browsers check it every time and learn the new names, at the cost of a 304.

## empty_gif

| Syntax | Default | Context |
| --- | --- | --- |
| `empty_gif;` | none | `location` |

The [empty GIF module](https://nginx.org/en/docs/http/ngx_http_empty_gif_module.html) "emits single-pixel transparent GIF", from memory, without a file:

```console runnable
$ curl -sS -m 10 -D - -o ~/lab/pixel.gif 'http://static.example.test/pixel.gif?event=signup' | tr -d '\r'; file ~/lab/pixel.gif; tail -n 1 /var/log/nginx/access.log | cut -d'"' -f2,3
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 11:05:10 GMT
Content-Type: image/gif
Content-Length: 43
Last-Modified: Mon, 28 Sep 1970 06:00:00 GMT
Connection: keep-alive
Expires: Thu, 01 Jan 1970 00:00:01 GMT
Cache-Control: no-cache

/home/learner/lab/pixel.gif: GIF image data, version 89a, 1 x 1
GET /pixel.gif?event=signup HTTP/1.1" 200 43
```
<!-- capture: the GIF's headers, 43 bytes, the fixed Last-Modified, file's verdict, and the access log line -->

- **`Content-Type: image/gif`** and **`Content-Length: 43`**: the smallest valid GIF there is, one transparent pixel, compiled into nginx. **`file`** recognises it: GIF version 89a, 1 by 1.
- **`Last-Modified: Mon, 28 Sep 1970 06:00:00 GMT`**: a fixed date in nginx's source, and **no `ETag`**, which only the static module makes.
- **`Expires`** and **`Cache-Control`**: from `expires epoch;`, so a browser asks again every time the pixel appears on a page.
- **The access log** has the request with its query string: that is the use. A page loads `/pixel.gif?event=signup`, nginx answers from memory, and the log keeps one line per event, a beacon with no application behind it. [[logging]] gives such requests a log of their own. The docs' other use is a stand-in for missing pictures, `error_page 404 =200 /empty.gif;`, from this module's third lesson.

```mistakes
- **Deploying files with new modification times.** Every ETag and date changes and every browser downloads everything again; keep the times (`rsync -a`).
- **Reading `Cache-Control: no-cache` as "not cached".** It means stored and revalidated each time; `no-store` is the one that forbids storing.
- **`if_modified_since before` to get more 304s.** A file restored with an older date would leave clients on the newer copy; keep `exact`.
- **Expecting `expires` on an error.** It applies to 200, 201, 204, 206, the redirects and 304 only.
- **`expires max` on a file whose name stays the same.** A changed file under the same name stays stale in caches for up to ten years; reserve it for names that change with the content.
- **Using `If-Match` with a weak tag.** It uses the strong comparison, so a `W/` tag never matches.
```

## Practice

```quiz
id: cr-etag
question: "A static file was last modified at 1767225600 (0x6955b900) and is 255 bytes long. What ETag does nginx send for it?"
options:
  - A hash of the file's contents
  - text: '"6955b900-ff"'
    correct: true
  - '"1767225600-255"'
  - 'W/"6955b900-ff"'
explain: "The modification time and the size, each in hexadecimal; 255 is ff."
```

```quiz
id: cr-304
question: "What does nginx leave out of a 304 Not Modified for a static file? Choose all that apply."
options:
  - text: The body
    correct: true
  - text: Content-Length and Content-Type
    correct: true
  - The ETag
  - The Date
explain: "A 304 carries the validators and the freshness headers, not the body or its description."
```

```quiz
id: cr-ims
question: "With the default `if_modified_since exact`, a client sends an If-Modified-Since one day later than the file's modification time. What does it get?"
options:
  - 304, because the file is older than the date
  - text: 200, because the date is not exactly the file's
    correct: true
  - 412
  - 400
explain: "exact gives 304 only for the exact time; before would give 304 here."
```

```quiz
id: cr-no-cache
question: "`expires -1;` writes `Cache-Control: no-cache`. What does a browser do with the file?"
options:
  - Never stores it
  - text: Stores it, and checks with the server, by its validators, before each use
    correct: true
  - Uses it for one second without asking
  - Deletes its stored copy
explain: "no-cache means revalidate every time; no-store forbids storing."
```

```quiz
id: cr-expires-404
question: "A location has `expires 1h;`. Which responses from it get Expires and Cache-Control? Choose all that apply."
options:
  - text: A 200 for a file
    correct: true
  - A 404 for a missing file
  - text: A 304 to a conditional request
    correct: true
  - text: A 301 for a folder without its slash
    correct: true
explain: "expires applies to 200, 201, 204, 206, 301, 302, 303, 304, 307 and 308."
```

```task
id: cr-assets
title: Fresh assets, checked pages
goal: |
  `www.example.test` serves `/home/learner/lab/www`. Its build gives the files under `/assets/` names that change with their content, so they must stay fresh for ten years (`expires max`); every other response must be checked by the browser each time (`Cache-Control: no-cache`, with `expires -1`). Keep the ETags on, so those checks get 304s. Write the server in `/etc/nginx/conf.d/www.conf`.
setup: |
  mkdir -p /home/learner/lab/www/assets
  echo 'the home page' > /home/learner/lab/www/index.html
  echo 'main();' > /home/learner/lab/www/assets/app.3f9a1c.js
hints:
  - "`expires -1;` in the server, `location /assets/ { expires max; }`."
  - "nginx's ETag for a file is its modification time and size in hexadecimal: `printf '\"%x-%x\"' $(stat -c '%Y %s' FILE)`."
checks:
  - name: /assets/ files are fresh for ten years
    run: |
      curl -sS -m 10 -I http://www.example.test/assets/app.3f9a1c.js | tr -d '\r' | sed -n 's/^Cache-Control: //p'
    expect: max-age=315360000
    within: 30
  - name: The home page is revalidated each time
    run: |
      curl -sS -m 10 -I http://www.example.test/index.html | tr -d '\r' | sed -n 's/^Cache-Control: //p'
    expect: no-cache
    within: 30
  - name: A check with the page's ETag gets 304
    run: |
      e=$(printf '"%x-%x"' $(stat -c '%Y %s' /home/learner/lab/www/index.html))
      curl -sS -m 10 -o /dev/null -w '%{http_code}' -H "If-None-Match: $e" http://www.example.test/index.html
    expect: "304"
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/www;
      expires -1;

      location /assets/ {
          expires max;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: cr-beacon
title: A beacon
goal: |
  `api.example.test` needs a beacon at exactly `/hit.gif`: a one-pixel GIF made by nginx with no file behind it, which browsers must never use from their cache (`Expires` in 1970, `Cache-Control: no-cache`). Write the server in `/etc/nginx/conf.d/beacon.conf`.
hints:
  - "`location = /hit.gif { empty_gif; expires epoch; }`"
checks:
  - name: /hit.gif is a 43-byte GIF
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %{content_type} %{size_download}' http://api.example.test/hit.gif
    expect: 200 image/gif 43
    within: 30
  - name: It is never fresh in a cache
    run: curl -sS -m 10 -I http://api.example.test/hit.gif | tr -d '\r' | grep -e '^Expires' -e '^Cache-Control'
    expect: |
      Expires: Thu, 01 Jan 1970 00:00:01 GMT
      Cache-Control: no-cache
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/beacon.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;

      location = /hit.gif {
          empty_gif;
          expires epoch;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
