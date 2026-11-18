---
id: sub-filter-and-addition
title: "Rewriting bodies with sub_filter and addition"
summary: "sub_filter replaces fixed strings in a response as it streams past, case-insensitively, once or everywhere, with variables on both sides; the addition module puts the output of other requests before and after a body. Rewrite the links of a legacy page and of a proxied application, see what the rewrite does to the headers, fall into the compressed-back-end trap and climb out with proxy_set_header Accept-Encoding, and wrap pages and text files."
minutes: 35
objectives:
  - "Replace strings with `sub_filter`, once or everywhere with `sub_filter_once`, with variables in both strings"
  - "Choose the types with `sub_filter_types`, and keep `Last-Modified` with `sub_filter_last_modified`"
  - "Explain how `sub_filter` inherits, and its limit of 255 patterns"
  - "Rewrite a proxied application's answers, and avoid the compressed-back-end trap with `proxy_set_header Accept-Encoding \"\"`"
  - "Add the output of subrequests around a body with `add_before_body`, `add_after_body` and `addition_types`, and cancel an inherited one"
sources:
  - title: "nginx: Module ngx_http_sub_module"
    url: https://nginx.org/en/docs/http/ngx_http_sub_module.html
  - title: "nginx: Module ngx_http_addition_module"
    url: https://nginx.org/en/docs/http/ngx_http_addition_module.html
  - title: "nginx: proxy_set_header"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_set_header
  - title: "nginx source: src/http/modules/ngx_http_sub_filter_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_sub_filter_module.c
  - title: "nginx source: src/http/modules/ngx_http_addition_filter_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_addition_filter_module.c
---

## sub_filter

The [sub module](https://nginx.org/en/docs/http/ngx_http_sub_module.html) "is a filter that modifies a response by replacing one specified string by another". It is how a site moved to a new name keeps serving old pages with old links in them, or how nginx in front of an application that writes its own internal address into pages makes them point at the public name. It matches fixed strings, not regular expressions.

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`sub_filter`](https://nginx.org/en/docs/http/ngx_http_sub_module.html#sub_filter) | `sub_filter string replacement;` | none | `http`, `server`, `location` |
| [`sub_filter_once`](https://nginx.org/en/docs/http/ngx_http_sub_module.html#sub_filter_once) | `sub_filter_once on \| off;` | `sub_filter_once on;` | `http`, `server`, `location` |
| [`sub_filter_types`](https://nginx.org/en/docs/http/ngx_http_sub_module.html#sub_filter_types) | `sub_filter_types mime-type ...;` | `sub_filter_types text/html;` | `http`, `server`, `location` |
| [`sub_filter_last_modified`](https://nginx.org/en/docs/http/ngx_http_sub_module.html#sub_filter_last_modified) | `sub_filter_last_modified on \| off;` | `sub_filter_last_modified off;` | `http`, `server`, `location` |

A page from the old site, with three links to its old name, one of them in capitals:

```sh runnable
mkdir -p ~/lab/site/fragments
tee ~/lab/site/page.html > /dev/null <<'EOF'
<html>
<head><title>Old Shop</title></head>
<body>
<p><a href="http://old.example.test/sale">Sale</a> and <a href="http://OLD.example.test/help">help</a>.</p>
<p><img src="http://old.example.test/logo.png"></p>
</body>
</html>
EOF
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/site;

    location /once/ {
        alias /home/learner/lab/site/;
        sub_filter 'http://old.example.test/' 'https://www.example.test/';
    }

    location /all/ {
        alias /home/learner/lab/site/;
        sub_filter      'http://old.example.test/' 'https://$host/';
        sub_filter      '</body>' '<p>Served by $host.</p></body>';
        sub_filter_once off;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/all/page.html)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in once all; do echo "== $p"; curl -sS -m 10 http://static.example.test/$p/page.html | grep -o -e 'https*://[A-Za-z.]*/[a-z.]*' -e '<p>Served.*'; done
== once
https://www.example.test/sale
http://OLD.example.test/help
http://old.example.test/logo.png
== all
https://static.example.test/sale
https://static.example.test/help
https://static.example.test/logo.png
<p>Served by static.example.test.</p></body>
```
<!-- capture: the two lists -->

`grep -o` prints each match on a line of its own, in the order they appear; the first pattern finds the links, the second the line the `</body>` rule wrote.

- **`/once/`**: with the default `sub_filter_once on`, each string is replaced at its **first** occurrence only. The other two links still point at the old site.
- **`/all/`**: `sub_filter_once off` replaces every occurrence, and **`http://OLD.example.test/`** was caught too: "The string to replace is matched ignoring the case." The replacement keeps its own case.
- **`$host`** in the replacement became the request's host name. Both strings can contain variables (the search string since 1.9.4), evaluated for each request.
- **Two `sub_filter` lines** on one level (1.9.4): up to 255, the source's limit, and every one is searched for in one pass. Replacing `</body>` is the usual way to insert something at the end of a page, a script tag, a notice.

### What the rewrite does to the headers

```console runnable
$ curl -sS -m 10 -D - -o /dev/null http://static.example.test/all/page.html
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 12:20:00 GMT
Content-Type: text/html
Transfer-Encoding: chunked
Connection: keep-alive

```
<!-- capture: no Content-Length, Last-Modified, ETag or Accept-Ranges -->

The file's `Content-Length`, `Last-Modified`, `ETag` and `Accept-Ranges` are all gone. The length because a replacement can change it; the other three because the body is no longer the file's, and the docs say the `Last-Modified` "is removed as contents of the response are modified during processing". With **`sub_filter_last_modified on`** (1.5.1) the filter keeps `Last-Modified` "to facilitate response caching", and keeps the `ETag` too, made weak: worth it when the replacements depend only on the configuration, not on the request.

### Types and inheritance

`sub_filter_types` "Enables string replacement in responses with the specified MIME types in addition to text/html", `*` for any type (0.8.29). The filter needs to see text, so it is for HTML, JSON, JavaScript, XML and the like. A proxied JSON API shows it, with a back end:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee -a /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'

server {
    listen 80;
    server_name api.example.test;
    sub_filter '"app1"' '"backend"';

    location /plain/ {
        proxy_pass http://127.0.0.1:8081/;
    }

    location /json/ {
        proxy_pass       http://127.0.0.1:8081/;
        sub_filter_types application/json;
    }

    location /own/ {
        proxy_pass       http://127.0.0.1:8081/;
        sub_filter_types application/json;
        sub_filter       '"GET"' '"get"';
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://api.example.test/own/)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in plain json own; do printf '%-6s %s\n' $p "$(curl -sS -m 10 http://api.example.test/$p/ | jq -r '[.app, .method] | join(" ")')"; done
plain  app1 GET
json   backend GET
own    app1 get
```
<!-- capture: the three lines -->

`jq -r '[.app, .method] | join(" ")'` prints two fields of labapp's JSON on one line.

- **`/plain/`**: the server-level `sub_filter` applies, but labapp answers `application/json`, which is not in the default `sub_filter_types`: nothing changed.
- **`/json/`** adds the type, and `"app1"` became `"backend"`. The quotes in the search string keep it from matching inside a longer word.
- **`/own/`** has a `sub_filter` of its own, and the server's is gone: the directives "are inherited from the previous configuration level if and only if there are no sub_filter directives defined on the current level". It is the array-directive rule of [[the-configuration-language]]; a location that adds one replacement must repeat the others.

## The compressed back end

A filter that matches text cannot match gzip. In front of a back end that compresses, `sub_filter` silently does nothing. The source shows why: the sub filter does not look at `Content-Encoding` at all, it searches whatever bytes arrive. To see it, `static.example.test` becomes the "application" with `gzip on`, and `www.example.test` proxies it and rewrites its links:

```sh runnable
sudo sed -i 's|^    root /home/learner/lab/site;$|    root /home/learner/lab/site;\n    gzip on;|' /etc/nginx/conf.d/static.conf
sudo tee /etc/nginx/conf.d/front.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name www.example.test;

    location / {
        proxy_pass       http://127.0.0.1;
        proxy_set_header Host static.example.test;
        sub_filter       'http://old.example.test/' 'https://www.example.test/';
        sub_filter_once  off;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test/page.html)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; printf 'no gzip: '; curl -sS -m 10 http://www.example.test/page.html | grep -o -i 'old.example.test' | wc -l; printf 'gzip:    '; curl -sS -m 10 -H 'Accept-Encoding: gzip' http://www.example.test/page.html | gzip -dc | grep -o -i 'old.example.test' | wc -l
no gzip: 0
gzip:    3
```
<!-- capture: 0 old links without gzip, 3 with it -->

- **Without `Accept-Encoding`**, the application sent plain HTML, and all three links were rewritten.
- **With `Accept-Encoding: gzip`**, nginx passed the client's header on to the application, as it passes every header by default; the application compressed, `sub_filter` searched gzip bytes and found nothing, and the browser, the client that matters, got the old links.

The fix is to ask the application for plain text and compress in front, after the rewrite. [`proxy_set_header`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_set_header) with an empty value removes a header from the proxied request: "If the value of a header field is an empty string then this field will not be passed to a proxied server."

```sh runnable
sudo sed -i 's|^        proxy_set_header Host static.example.test;$|        proxy_set_header Host static.example.test;\n        proxy_set_header Accept-Encoding "";\n        gzip             on;|' /etc/nginx/conf.d/front.conf
grep -n -E 'proxy_set_header|gzip' /etc/nginx/conf.d/front.conf
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -H 'Accept-Encoding: gzip' http://www.example.test/page.html | gzip -dc | grep -c -i 'old.example.test')" = 0 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -H 'Accept-Encoding: gzip' -o /dev/null -w '[%header{content-encoding}] ' http://www.example.test/page.html; curl -sS -m 10 -H 'Accept-Encoding: gzip' http://www.example.test/page.html | gzip -dc | grep -o -i 'old.example.test' | wc -l
[gzip] 0
```
<!-- capture: the response is gzip and holds no old links -->

The application now always answers in plain text, the sub filter rewrites it, and the gzip filter, last in the chain, compresses the result for the client. The same trap catches SSI, `add_before_body`, charset conversion and XSLT in front of a compressing back end, and has the same fix. `gunzip on` is no way out: it decompresses only for clients that do not accept gzip.

`sub_filter` cannot use regular expressions. For those, njs can rewrite a body in JavaScript with `js_body_filter` ([[njs-scripting]]); Ubuntu's archive also has the third-party substitutions module, which adds a `subs_filter` with regular expressions, built for Ubuntu's own nginx.

## addition: text before and after the body

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`add_before_body`](https://nginx.org/en/docs/http/ngx_http_addition_module.html#add_before_body) | `add_before_body uri;` | none | `http`, `server`, `location` |
| [`add_after_body`](https://nginx.org/en/docs/http/ngx_http_addition_module.html#add_after_body) | `add_after_body uri;` | none | `http`, `server`, `location` |
| [`addition_types`](https://nginx.org/en/docs/http/ngx_http_addition_module.html#addition_types) | `addition_types mime-type ...;` | `addition_types text/html;` | `http`, `server`, `location` |

The [addition module](https://nginx.org/en/docs/http/ngx_http_addition_module.html) "adds text before and after a response": the text "returned as a result of processing a given subrequest". A **subrequest** is a request nginx makes to itself, through location matching like any other, whose body is spliced into the response; its headers are dropped. Two fragments, a text file, and a location for them that clients cannot reach:

```sh runnable
echo '<div class="banner">Maintenance tonight from 22:00</div>' > ~/lab/site/fragments/top.html
echo '<div class="footer">Old Shop, since 1999</div>' > ~/lab/site/fragments/bottom.html
echo 'Licensed under the lab licence.' > ~/lab/site/fragments/licence.txt
printf 'line one\nline two\n' > ~/lab/site/notes.txt
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/site;

    location /fragments/ {
        internal;
    }

    location /wrapped/ {
        alias /home/learner/lab/site/;
        add_before_body /fragments/top.html;
        add_after_body  /fragments/bottom.html;

        location ~ \.txt$ {
            add_before_body /fragments/licence.txt;
            add_after_body  "";
            addition_types  text/plain;
        }
    }

    location /broken/ {
        alias /home/learner/lab/site/;
        add_after_body /fragments/missing.html;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/wrapped/notes.txt)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://static.example.test/wrapped/page.html | sed -n '1,2p;$p'; echo ==; curl -sS -m 10 http://static.example.test/wrapped/notes.txt; echo ==; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://static.example.test/fragments/top.html; curl -sS -m 10 http://static.example.test/wrapped/missing.html | head -n 1
<div class="banner">Maintenance tonight from 22:00</div>
<html>
<div class="footer">Old Shop, since 1999</div>
==
Licensed under the lab licence.
line one
line two
==
404
<html>
```
<!-- capture: the wrapped page's first two lines and last line; the wrapped text file; the 404 for the fragment; a 404 page with nothing added -->

- **`page.html`** starts with the banner and ends with the footer. The text goes before and after the **whole body**, so here it lands outside `<html>`: browsers cope, but it is not valid HTML. The module suits fragments and plain text; to put something inside `<body>`, replace `</body>` with `sub_filter` or include it with SSI, in the next lesson.
- **`notes.txt`**, in the nested regular-expression location, got the licence line, because `addition_types text/plain` lets the module touch it, and no footer: **`add_after_body ""`** "cancels addition inherited from the previous configuration level".
- **`/fragments/top.html`** asked for directly is a 404: `internal` lets only nginx's own requests in, and subrequests are internal.
- **`missing.html`** got nginx's ordinary 404 page with nothing added: the module only works on responses with status 200, and only on the main request, not on subrequests.

The URI is a plain string, with no variables, and the subrequest goes through the location it matches, so a fragment can as well come from a back end with `proxy_pass`. Like `sub_filter`, the module removes `Content-Length` and `Accept-Ranges` and weakens the `ETag`. A broken fragment breaks every page that adds it:

```console runnable
$ curl -sS -m 10 http://static.example.test/broken/page.html | tail -n 4
<center><h1>404 Not Found</h1></center>
<hr><center>nginx/1.31.8</center>
</body>
</html>
```
<!-- capture: the end of the page is nginx's 404 page for /fragments/missing.html -->

The page itself was served with status 200, and the subrequest's error page, for a fragment that does not exist, became its last lines. The error log has the open() failure for `missing.html`; nothing in the response's status tells a monitor.

```mistakes
- **Rewriting a back end's answers while it compresses them.** sub_filter, SSI, addition and charset conversion see gzip and do nothing; set `proxy_set_header Accept-Encoding "";` and compress in nginx.
- **Forgetting `sub_filter_types` for JSON or JavaScript.** Only `text/html` is filtered by default.
- **One `sub_filter` in a location, expecting the server's too.** A level with any `sub_filter` loses all inherited ones.
- **Expecting every occurrence replaced.** `sub_filter_once` is on by default: one replacement per string.
- **Using `add_before_body` to insert inside `<body>`.** It goes before the whole response; use `sub_filter` on `</body>` or SSI.
- **Leaving fragments reachable.** Mark their location `internal`.
```

## Practice

```quiz
id: sa-once
question: "A page contains `http://old.test/` five times. The location has `sub_filter 'http://old.test/' 'https://new.test/';` and nothing else. How many are replaced?"
options:
  - text: "One"
    correct: true
  - "Five"
  - "None, because the strings contain slashes"
  - "Five, but only in lowercase"
explain: "sub_filter_once is on by default; set it off to replace every occurrence."
```

```quiz
id: sa-gzip-trap
question: "nginx proxies an application that compresses its answers, and `sub_filter` works for curl without Accept-Encoding but not for browsers. What is the usual fix?"
options:
  - "gunzip on; in the location"
  - text: "proxy_set_header Accept-Encoding \"\"; so the application answers in plain text, and gzip on; in nginx to compress after the rewrite"
    correct: true
  - "sub_filter_types *;"
  - "sub_filter_once off;"
explain: "gunzip decompresses only for clients that cannot read gzip, and browsers can."
```

```quiz
id: sa-inherit
question: "The server has `sub_filter 'a.test' 'b.test';`. A location inside it has `sub_filter 'x.test' 'y.test';`. Which replacements happen in that location?"
options:
  - "Both"
  - text: "Only x.test to y.test"
    correct: true
  - "Only a.test to b.test"
  - "Neither: two levels conflict"
explain: "sub_filter is inherited only by levels that have none of their own."
```

```quiz
id: sa-addition
question: "A location has `add_before_body /fragments/top.html;`. Which responses get the fragment? Choose all that apply."
options:
  - text: "A 200 text/html page"
    correct: true
  - text: "A 404 page"
    why: "The module only works on status 200."
  - text: "A 200 text/plain file, by default"
    why: "addition_types defaults to text/html only."
  - text: "A 200 text/plain file with addition_types text/plain"
    correct: true
explain: "Status 200, the main request, and a type in addition_types."
```

```task
id: sa-rebrand
title: The legacy site's new name
goal: |
  `www.example.test` serves `/home/learner/lab/legacy` (the setup removes the lesson's `front.conf`, which also answered for that name), whose pages and JSON still point at `http://legacy.example.test/`, sometimes in capitals. Change `/etc/nginx/conf.d/www.conf` so that every occurrence, in `page.html` and in `links.json` (served as `application/json`), becomes `https://www.example.test/`, and the pages keep their `Last-Modified` header. Test and reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/front.conf
  mkdir -p /home/learner/lab/legacy
  cat > /home/learner/lab/legacy/page.html <<'EOF'
  <html><body>
  <a href="http://legacy.example.test/">Home</a>
  <a href="http://legacy.example.test/shop">Shop</a>
  <a href="HTTP://LEGACY.EXAMPLE.TEST/help">Help</a>
  </body></html>
  EOF
  cat > /home/learner/lab/legacy/links.json <<'EOF'
  {"home": "http://legacy.example.test/", "api": "http://legacy.example.test/api"}
  EOF
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/legacy;
  }
  EOF
  sudo nginx -t 2>/dev/null && sudo nginx -s reload
hints:
  - "`sub_filter 'http://legacy.example.test/' 'https://www.example.test/';` matches in any case."
  - "`sub_filter_once off;`, `sub_filter_types application/json;`, `sub_filter_last_modified on;`"
checks:
  - name: No old links are left in page.html and links.json
    run: |
      for f in page.html links.json; do echo "$f $(curl -sS -m 10 http://www.example.test/$f 2>&1 | grep -o -i 'legacy\.example\.test' | wc -l | tr -d ' ')"; done
    expect: |
      page.html 0
      links.json 0
    within: 30
  - name: Every link points at the new name
    run: |
      for f in page.html links.json; do echo "$f $(curl -sS -m 10 http://www.example.test/$f 2>&1 | grep -o 'https://www\.example\.test/' | wc -l | tr -d ' ')"; done
    expect: |
      page.html 3
      links.json 2
  - name: page.html keeps its Last-Modified
    run: |
      lm=$(curl -sS -m 10 -o /dev/null -w '%header{last-modified}' http://www.example.test/page.html 2>&1)
      if [ -n "$lm" ]; then echo kept; else echo 'no Last-Modified'; fi
    expect: kept
solution: |
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/legacy;

      sub_filter               'http://legacy.example.test/' 'https://www.example.test/';
      sub_filter_once          off;
      sub_filter_types         application/json;
      sub_filter_last_modified on;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: sa-banner
title: A banner on every notice
goal: |
  `admin.example.test` serves `/home/learner/lab/admin`. Every `.txt` file under `/notices/` must start with the contents of `/banner/banner.txt`, added by nginx, and `/banner/banner.txt` must not be reachable by clients (404). Change `/etc/nginx/conf.d/admin.conf`, test and reload.
setup: |
  mkdir -p /home/learner/lab/admin/notices /home/learner/lab/admin/banner
  echo 'NOTICE from the admin team' > /home/learner/lab/admin/banner/banner.txt
  printf 'The lab closes at six.\nBring your badge.\n' > /home/learner/lab/admin/notices/closing.txt
  printf 'New printers arrive Monday.\n' > /home/learner/lab/admin/notices/printers.txt
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      root /home/learner/lab/admin;
  }
  EOF
  sudo nginx -t 2>/dev/null && sudo nginx -s reload
hints:
  - "`location /notices/ { add_before_body /banner/banner.txt; addition_types text/plain; }`"
  - "`location /banner/ { internal; }`: subrequests are internal, clients are not."
checks:
  - name: closing.txt starts with the banner
    run: curl -sS -m 10 http://admin.example.test/notices/closing.txt 2>&1 | head -n 2
    expect: |
      NOTICE from the admin team
      The lab closes at six.
    within: 30
  - name: printers.txt starts with the banner
    run: curl -sS -m 10 http://admin.example.test/notices/printers.txt 2>&1 | head -n 2
    expect: |
      NOTICE from the admin team
      New printers arrive Monday.
  - name: The banner itself is a 404 for clients
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://admin.example.test/banner/banner.txt 2>&1
    expect: "404"
solution: |
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      root /home/learner/lab/admin;

      location /notices/ {
          add_before_body /banner/banner.txt;
          addition_types  text/plain;
      }

      location /banner/ {
          internal;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
