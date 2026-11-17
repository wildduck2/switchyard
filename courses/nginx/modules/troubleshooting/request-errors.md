---
id: request-errors
title: "413, 400, 403, 404, 500 and 503, reproduced"
summary: "The errors nginx gives without any back end each have a message and a level of their own. Send a body too large, a request without a Host and a header too long; deny the workers a file, a directory index and the home directory above them; misspell a root; loop an internal redirect; and trip a request limit. Read each message, learn which ones the stock level hides, and walk a path the way the worker does with namei and sudo -u nginx."
minutes: 40
objectives:
  - "Reproduce a 413, a 400 without Host, a 400 for a header too long, three kinds of 403, a 404 from a wrong root, a 500 from a redirection cycle and a 503 from a limit"
  - "Name the error log message and its level for each, and say which of them the stock `notice` level hides"
  - "Find a permission problem anywhere on a path with `namei -l` and `sudo -u nginx test -r`"
  - "Tell a missing file from a wrong `root` or `alias` by the path in the `open()` line"
  - "Fix a site with several of these faults at once"
sources:
  - title: "nginx: client_max_body_size"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#client_max_body_size
  - title: "nginx: large_client_header_buffers"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#large_client_header_buffers
  - title: "nginx: try_files"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#try_files
  - title: "nginx: ngx_http_limit_req_module"
    url: https://nginx.org/en/docs/http/ngx_http_limit_req_module.html
  - title: "nginx: ngx_http_index_module"
    url: https://nginx.org/en/docs/http/ngx_http_index_module.html
resources:
  - title: "nginx source: src/http/ngx_http_special_response.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_special_response.c
    kind: reference
    note: "The built-in error pages, including the 494 page that goes out as 400 Request Header Or Cookie Too Large."
  - title: "namei(1)"
    url: https://man7.org/linux/man-pages/man1/namei.1.html
    kind: reference
    note: "Follows a path one component at a time and prints the owner and mode of each."
---

## A site that fails in seven ways

The last lesson's errors came from back ends. These come from nginx itself, while it reads the request or looks for a file, so the error log line is the whole story: there is no back end to ask. One server, a few files, and a location for each fault:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
mkdir -p ~/lab/site/empty ~/lab/site/docs ~/lab/site/once
printf '<h1>home</h1>\n' > ~/lab/site/index.html
printf 'intro\n' > ~/lab/site/docs/intro.html
printf 'hello\n' > ~/lab/site/once/hello.txt
printf 'secret\n' > ~/lab/site/secret.html
chmod 600 ~/lab/site/secret.html
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
limit_req_zone  $binary_remote_addr  zone=one:1m  rate=1r/m;

server {
    listen       80;
    server_name  static.example.test;
    root         /home/learner/lab/site;
    error_log    /var/log/nginx/static.error.log  info;

    location / {
    }
    location /upload {
        client_max_body_size  1k;
        proxy_pass            http://127.0.0.1:8081;
    }
    location /docs/ {
        root  /home/learner/lab/sit;
    }
    location /app/ {
        try_files  $uri  /app/index.html;
    }
    location /once/ {
        limit_req  zone=one;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload; i=0; until curl -sS -m 10 http://static.example.test/ 2>/dev/null | grep -qx '<h1>home</h1>' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://static.example.test/
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
<h1>home</h1>
```

`root /home/learner/lab/site` works because the home directory is mode 751: nginx's workers, running as the user `nginx`, may pass through it without listing it. The `/docs/` location's root is misspelled on purpose. The server logs at `info` to its own file; each case below reads the last line of it.

## 413: a body too large

```console runnable
$ head -c 100 /dev/zero | tr '\0' a | curl -sS -m 10 --data-binary @- http://static.example.test/upload; echo; head -c 2048 /dev/zero | tr '\0' a | curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --data-binary @- http://static.example.test/upload; tail -n 1 /var/log/nginx/static.error.log
{"bytes": 100}
413
2026/11/17 10:30:05 [error] 1502#1502: *4 client intended to send too large body: 2048 bytes, client: 127.0.0.1, server: static.example.test, request: "POST /upload HTTP/1.1", host: "static.example.test"
```
<!-- capture: the 100-byte body reaches labapp; the 2048-byte one gets 413 and the "intended to send" line -->

- **`head -c N /dev/zero | tr '\0' a`** makes a body of N bytes; **`--data-binary @-`** sends standard input as the body of a POST, unchanged.
- **100 bytes** reach the back end; **2048** get a 413 from nginx, and app1 never sees them.
- **`client intended to send too large body: 2048 bytes`**: nginx compared the `Content-Length` header with [`client_max_body_size`](https://nginx.org/en/docs/http/ngx_http_core_module.html#client_max_body_size), here `1k`, and refused before reading the body. The default is `1m`, the usual cause of "uploads over a megabyte fail". A body sent in chunks, with no length announced, is counted as it arrives, and the message says `too large chunked body`.

The fix is a larger `client_max_body_size` in the location that takes uploads, not in the whole server, and a matching limit in the application.

## 400: a request nginx cannot use

A request without a `Host` header, which HTTP/1.1 requires. curl always sends one, so write the request by hand:

```console runnable
$ printf 'GET / HTTP/1.1\r\n\r\n' | nc -q 1 -w 5 127.0.0.1 80 | head -n 1 | tr -d '\r'; tail -n 1 /var/log/nginx/access.log; grep -c 'without "Host"' /var/log/nginx/error.log
HTTP/1.1 400 Bad Request
127.0.0.1 - - [17/Nov/2026:10:30:10 +0000] "GET / HTTP/1.1" 400 157 "-" "-" "-"
0
```
<!-- capture: the 400 status line, the access log line, 0 lines in the main error log -->

The request named no server, so the default server for port 80 took it, `default.conf`, which logs to the main error log at `notice`. nginx's reason, `client sent HTTP/1.1 request without "Host" header`, is written at `info`, so the main error log has nothing: the stock level hides every client mistake. Only the access log shows the 400, with no `User-Agent` (`"-"`).

A header longer than nginx's buffers is the other common 400:

```console runnable
$ big=$(printf '%9000s' '' | tr ' ' a); curl -sS -m 10 -H "X-Big: $big" http://static.example.test/ | grep '<title>'; grep -o 'client sent too long header line: "X-Big: a\{20\}' /var/log/nginx/static.error.log | tail -n 1
<head><title>400 Request Header Or Cookie Too Large</title></head>
client sent too long header line: "X-Big: aaaaaaaaaaaaaaaaaaaa
```
<!-- capture: the 494 page's title; the info line, which quotes the header -->

- **`printf '%9000s' '' | tr ' ' a`**: 9000 letters, a header line longer than one 8 KB buffer of [`large_client_header_buffers`](https://nginx.org/en/docs/http/ngx_http_core_module.html#large_client_header_buffers) (default `4 8k`).
- **`400 Request Header Or Cookie Too Large`**: nginx's internal status for this is 494, so that `error_page 494` can give it a page of its own, but it goes out as **400**, and the access log records 400. nginx never sends 431, the status HTTP has for it ([[connections-and-limits]]).
- **`client sent too long header line`**, at `info`, quotes the start of the header, which is the quickest way to learn which header was too long. In real traffic it is nearly always `Cookie`, grown by one cookie too many, or a large token in `Authorization`.

The Host header came before `X-Big`, so nginx had already chosen the server, and the line went to its `info` log. A request too large before its `Host` header is read would log through the default server, like the request above.

## 403: three ways to be forbidden

A file the workers may not read, a directory without an index, and a home directory they may not pass through:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://static.example.test/secret.html; tail -n 1 /var/log/nginx/static.error.log; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://static.example.test/empty/; tail -n 1 /var/log/nginx/static.error.log
403
2026/11/17 10:30:20 [error] 1502#1502: *8 open() "/home/learner/lab/site/secret.html" failed (13: Permission denied), client: 127.0.0.1, server: static.example.test, request: "GET /secret.html HTTP/1.1", host: "static.example.test"
403
2026/11/17 10:30:20 [error] 1502#1502: *9 directory index of "/home/learner/lab/site/empty/" is forbidden, client: 127.0.0.1, server: static.example.test, request: "GET /empty/ HTTP/1.1", host: "static.example.test"
```
<!-- capture: both 403s and their lines -->

- **`open() ... failed (13: Permission denied)`**: the file exists, and the worker's user may not read it. `13` is `EACCES`, from the kernel. `secret.html` is mode 600, readable by the learner alone.
- **`directory index of ... is forbidden`**: no error number, because no system call failed. A URI ending in `/` asked for a directory, the [index module](https://nginx.org/en/docs/http/ngx_http_index_module.html) found no `index.html` in it, and `autoindex` is off, so nothing may list it. The fix is an index file, or `autoindex on;` when a listing is wanted ([[serving-static-content]]). A 403 here is often a deploy that left out `index.html`, or an `index` directive naming a file the site does not have.

The third is the one that confuses people, because the file itself is fine. Take away "others" the right to pass through the home directory, ask for the home page, and put the right back in the same line:

```console runnable
$ chmod o-x ~; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://static.example.test/; namei -l /home/learner/lab/site/index.html; sudo -u nginx test -r /home/learner/lab/site/index.html && echo "nginx can read it" || echo "nginx cannot read it"; chmod o+x ~; tail -n 1 /var/log/nginx/static.error.log
403
f: /home/learner/lab/site/index.html
drwxr-xr-x root    root    /
drwxr-xr-x root    root    home
drwxr-x--- learner learner learner
drwxr-xr-x learner learner lab
drwxr-xr-x learner learner site
-rw-r--r-- learner learner index.html
nginx cannot read it
2026/11/17 10:30:30 [error] 1502#1502: *10 "/home/learner/lab/site/index.html" is forbidden (13: Permission denied), client: 127.0.0.1, server: static.example.test, request: "GET / HTTP/1.1", host: "static.example.test"
```
<!-- capture: 403; namei's modes (lab and site may differ); "cannot read"; the index module's "is forbidden (13)" line -->

- **`index.html` is `-rw-r--r--`**, readable by all, and the worker still gets `13: Permission denied`. To open a file, a process needs `x` (search) on **every directory** above it; `learner` is now `drwxr-x---`, so the `nginx` user stops there.
- **`namei -l PATH`** walks the path one component at a time and prints the owner and mode of each, so the one directory that blocks is visible at a glance.
- **`sudo -u nginx test -r PATH`** asks the kernel the real question, as the worker's user: can it read this file?
- The message reads **`"..." is forbidden (13: Permission denied)`**, not `open() ... failed`: the index module tried the file first, on the static module's behalf.

The usual causes, in the order they turn up: a home directory at 700 or 750 (the default on many systems), a file copied with mode 600, a deploy that runs as another user with a strict `umask`, and on Red Hat systems an SELinux label, which gives the same `13` with every mode correct (the system tools lesson). Never fix it with `chmod 777`: give the workers' user `x` on the directories and `r` on the files, or serve from a directory meant for it, such as `/srv` or `/usr/share/nginx/html`.

## 404, or a wrong root?

`docs/intro.html` exists. Ask for it:

```console runnable
$ ls ~/lab/site/docs; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://static.example.test/docs/intro.html; tail -n 1 /var/log/nginx/static.error.log
intro.html
404
2026/11/17 10:30:40 [error] 1502#1502: *11 open() "/home/learner/lab/sit/docs/intro.html" failed (2: No such file or directory), client: 127.0.0.1, server: static.example.test, request: "GET /docs/intro.html HTTP/1.1", host: "static.example.test"
```
<!-- capture: the file is there; 404; the open() line with the misspelled path -->

A 404 alone cannot tell "the file is missing" from "nginx looks in the wrong place". The `open()` line can: it prints the **full path nginx built**, here `/home/learner/lab/sit/...`, the `root` of the matched location followed by the URI. Read that path, and compare it with the file you know is there. The same check finds the classic `alias` mistakes (a missing or extra slash, the location prefix appearing twice), and a request that matched another location than you thought, whose root is right for that location and wrong for this file ([[serving-static-content]], and the last lesson of this module). Asked for a directory, the same typo gives a line ending `is not found (2: No such file or directory)`, written by the index module.

Two settings hide the line: `log_not_found off;`, often set for `favicon.ico` and `robots.txt` to keep the log quiet, and an `error_log` level above `error`.

## 500: an internal redirection cycle

A single-page application's usual fallback, pointing at a file that does not exist:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://static.example.test/app/settings; tail -n 1 /var/log/nginx/static.error.log
500
2026/11/17 10:30:50 [error] 1502#1502: *12 rewrite or internal redirection cycle while internally redirecting to "/app/index.html", client: 127.0.0.1, server: static.example.test, request: "GET /app/settings HTTP/1.1", host: "static.example.test"
```
<!-- capture: 500 and the cycle line -->

[`try_files $uri /app/index.html`](https://nginx.org/en/docs/http/ngx_http_core_module.html#try_files) tries `/app/settings` as a file, finds nothing, and redirects internally to its last parameter, `/app/index.html`. That URI matches `location /app/` again, whose `try_files` looks for `/app/index.html`, which does not exist either, and redirects to it again. nginx allows ten URI changes per request, then stops with a 500 and this line. The URI in the message is where the loop goes; the fix is to make it exist, or to point the fallback at a file that does.

The same message, ending `while processing "..."`, comes from `rewrite ... last` rules that keep matching their own result, and `while redirect to named location` from a named location that sends the request back to itself. [[rewrites-and-redirects]] has the rewrite case.

## 503: a limit

```console runnable
$ for n in 1 2; do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://static.example.test/once/hello.txt; done; tail -n 1 /var/log/nginx/static.error.log
200
503
2026/11/17 10:31:00 [error] 1502#1502: *14 limiting requests, excess: 0.999 by zone "one", client: 127.0.0.1, server: static.example.test, request: "GET /once/hello.txt HTTP/1.1", host: "static.example.test"
```
<!-- capture: 200 then 503 (503 twice if run again within a minute); the excess value varies -->

`limit_req zone=one` allows one request a minute per client address and no burst: the second is refused with 503, and logged at `error` with the zone's name. A 503 can also come from `limit_conn`, from a back end that answered 503 (it carries `X-App` and an upstream header time, as in the last lesson), or from a `return 503` in a maintenance switch. The zone's name in the line points at the `limit_req_zone` to read; [[rate-and-connection-limits]] covers `burst`, `nodelay`, `limit_req_status` and dry runs.

## The table

| Status | Error log message | Level | Usual cause |
| --- | --- | --- | --- |
| 413 | `client intended to send too large body: N bytes` | `error` | `client_max_body_size`, default `1m` |
| 400 | `client sent HTTP/1.1 request without "Host" header` | `info` | a hand-made or broken client |
| 400 | `client sent too long header line` | `info` | a cookie or token larger than `large_client_header_buffers` |
| 400 | `client sent invalid method` or `invalid request` | `info` | not HTTP, often TLS sent to a plain port |
| 403 | `open() "..." failed (13: Permission denied)` | `error` | the file's mode, or a directory above it |
| 403 | `"..." is forbidden (13: Permission denied)` | `error` | the same, found by the index module |
| 403 | `directory index of "..." is forbidden` | `error` | no index file, `autoindex` off |
| 403 | `access forbidden by rule` | `error` | `deny` |
| 404 | `open() "..." failed (2: No such file or directory)` | `error` | a missing file, or a wrong `root` or `alias`: read the path |
| 500 | `rewrite or internal redirection cycle` | `error` | `try_files` or `rewrite` pointing at itself |
| 503 | `limiting requests, excess: ... by zone "..."` | `error` | `limit_req`; `limiting connections` for `limit_conn` |

```mistakes
- **Looking for client errors at the stock level.** 400s, 408s and 499s are `info`; the access log has them, the main error log does not.
- **Checking only the file's mode.** Every directory above it needs `x` for the workers' user; `namei -l` shows them all.
- **Fixing a 403 with `chmod 777`.** Give `x` on directories and `r` on files to the user that needs them, nothing more.
- **Reading a 404 without its path.** The `open()` line prints the path nginx built; compare it with where the file is.
- **Raising `client_max_body_size` for the whole server.** Raise it in the location that takes uploads.
- **Looking for 431.** nginx sends 400 for a header too large, with the title "Request Header Or Cookie Too Large".
```

## Practice

```quiz
id: re-traverse
question: "`index.html` is mode 644, and the worker logs `\"/home/deploy/www/index.html\" is forbidden (13: Permission denied)`. What is the most likely cause?"
options:
  - text: "A directory above it, such as `/home/deploy`, does not give `x` to the workers' user"
    correct: true
  - text: "The file is not readable"
    why: "644 is readable by everyone."
  - text: "There is no `index` directive"
    why: "Then the message would be about a directory index or a 404."
  - text: "`autoindex` is off"
explain: "Opening a file needs `x` on every directory on its path; `namei -l` shows which one is missing it."
```

```quiz
id: re-404-path
question: "A file exists at `/srv/site/img/logo.png`, and `/img/logo.png` gives 404 with `open() \"/srv/site/img/img/logo.png\" failed (2: ...)`. What does the path say?"
options:
  - text: "The location uses `root /srv/site/img;`, so the URI's `/img/` is added to a root that already ends in it"
    correct: true
  - text: "The file is missing"
    why: "It exists; nginx looked elsewhere."
  - text: "The workers cannot read the directory"
    why: "That would be error 13."
  - text: "`try_files` is missing"
explain: "`root` appends the whole URI. `alias /srv/site/img/;` or `root /srv/site;` is the fix."
```

```quiz
id: re-400-log
question: "The access log shows many 400s, and `/var/log/nginx/error.log` at the stock level has nothing about them. Why?"
options:
  - text: "nginx writes its reasons for a 400 at `info`, below the stock `notice`"
    correct: true
  - text: "400s are only logged by the back end"
    why: "nginx makes these 400s itself, before any back end."
  - text: "The error log is written only for 5xx"
  - text: "The access log is wrong"
explain: "Raise the level for one server, or temporarily for the main log, to read them."
```

```quiz
id: re-cycle
question: "`rewrite or internal redirection cycle while internally redirecting to \"/index.html\"`. Which configuration fits?"
options:
  - text: "`location / { try_files $uri /index.html; }` with no `/index.html` in the root"
    correct: true
  - text: "`location / { try_files $uri =404; }`"
    why: "`=404` ends with a status, not a redirect."
  - text: "`root` pointing at a missing directory with no `try_files`"
    why: "That gives a 404 with an `open()` line."
  - text: "`client_max_body_size 0;`"
explain: "The fallback URI matches the same location again, and the file is still missing, so the redirect repeats until nginx stops it."
```

```task
id: re-fix-docs
title: Fix a documentation site with three faults
goal: |
  The setup writes a site for `example.test` from `/home/learner/lab/docs`, in `/etc/nginx/conf.d/docs.conf`, logging at `info` to `/var/log/nginx/docs.error.log`. Three URLs fail:

  - `http://example.test/` should give the page `<h1>docs</h1>`;
  - `http://example.test/guide/start` (any path under `/guide/`) should fall back to the guide's page, `<h1>guide</h1>`;
  - `http://example.test/static/site.css` should give the stylesheet in `/home/learner/lab/docs/assets/site.css`.

  Find each cause in the logs and fix it. Do not make any file or directory writable by others.
setup: |
  mkdir -p /home/learner/lab/docs/guide /home/learner/lab/docs/assets
  printf '<h1>docs</h1>\n' > /home/learner/lab/docs/index.html
  chmod 600 /home/learner/lab/docs/index.html
  printf '<h1>guide</h1>\n' > /home/learner/lab/docs/guide/index.html
  printf 'body{}\n' > /home/learner/lab/docs/assets/site.css
  sudo tee /etc/nginx/conf.d/docs.conf > /dev/null <<'EOF'
  server {
      listen       80;
      server_name  example.test;
      root         /home/learner/lab/docs;
      error_log    /var/log/nginx/docs.error.log  info;

      location / {
      }
      location /guide/ {
          try_files  $uri  /guide/index.htm;
      }
      location /static/ {
          alias  /home/learner/lab/docs/asset/;
      }
  }
  EOF
  sudo nginx -t -q && sudo nginx -s reload
  i=0; until curl -s -m 2 -o /dev/null -w '%{http_code}' http://example.test/ | grep -qx 403 || [ $i -ge 40 ]; do i=$((i + 1)); sleep 0.25; done
hints:
  - "Request each URL with `curl -sS -m 10 -o /dev/null -w '%{http_code}\\n' URL`, then read `tail -n 3 /var/log/nginx/docs.error.log`: one 403, one 500 and one 404."
  - "The 403 is a file mode; the 500 is a fallback that points at a file that does not exist; the 404's `open()` line shows the path `alias` built."
  - "After editing `docs.conf`, run `sudo nginx -t && sudo nginx -s reload`."
checks:
  - name: The home page
    run: curl -sS -m 5 http://example.test/ 2>&1
    expect: "<h1>docs</h1>"
    within: 15
  - name: The guide's fallback
    run: curl -sS -m 5 http://example.test/guide/start 2>&1
    expect: "<h1>guide</h1>"
    within: 15
  - name: The stylesheet
    run: curl -sS -m 5 http://example.test/static/site.css 2>&1
    expect: "body{}"
    within: 15
  - name: Nothing under docs is writable by others
    run: find /home/learner/lab/docs -perm -o+w | head -n 3; echo done
    expect: done
solution: |
  chmod 644 ~/lab/docs/index.html
  sudo sed -i 's|/guide/index.htm;|/guide/index.html;|; s|docs/asset/;|docs/assets/;|' /etc/nginx/conf.d/docs.conf
  sudo nginx -t && sudo nginx -s reload
```
