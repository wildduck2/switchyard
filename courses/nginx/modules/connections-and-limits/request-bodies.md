---
id: request-bodies
title: "Request bodies and 413"
summary: "nginx reads a request body only for a handler that wants it, refuses one that is too large with 413, and keeps it in memory or in a temporary file on the way. Limit bodies per location with client_max_body_size, and see why a Content-Length body, a body behind Expect: 100-continue and a chunked body are refused at different moments. Follow a body from client_body_buffer_size into a file under client_body_temp_path, keep it with client_body_in_file_only, read $request_body and $request_body_file, and switch off chunked responses with chunked_transfer_encoding."
minutes: 40
objectives:
  - "Limit request bodies per server and location with `client_max_body_size`, and read the 413 in both logs"
  - "Explain why a too-large `Content-Length` is refused before a byte of body is read, even where nothing reads the body"
  - "Show what `Expect: 100-continue` saves the client, and why a chunked body is checked only where the body is read"
  - "Follow a body from `client_body_buffer_size` into a temporary file under `client_body_temp_path`, with its levels"
  - "Keep bodies on disk with `client_body_in_file_only`, and read `$request_body` and `$request_body_file`"
  - "Say what `client_body_in_single_buffer` is for"
  - "Turn chunked responses off with `chunked_transfer_encoding`, and say what nginx does instead"
sources:
  - title: "nginx: client_max_body_size"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#client_max_body_size
  - title: "nginx: client_body_buffer_size"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#client_body_buffer_size
  - title: "nginx: client_body_temp_path"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#client_body_temp_path
  - title: "nginx: client_body_in_file_only"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#client_body_in_file_only
  - title: "nginx: client_body_in_single_buffer"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#client_body_in_single_buffer
  - title: "nginx: chunked_transfer_encoding"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#chunked_transfer_encoding
  - title: "nginx: $request_body and $request_body_file"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#var_request_body
  - title: "nginx source: src/http/ngx_http_core_module.c (the Content-Length check)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c
  - title: "nginx source: src/http/ngx_http_request_body.c (chunked limits, 100 Continue, temporary files)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request_body.c
  - title: "nginx: CHANGES (client_body_early_read in 1.31.5, the HTTP/3 body limit fix in 1.31.7)"
    url: https://nginx.org/en/CHANGES
  - title: "curl man page: --expect100-timeout, -H and --write-out"
    url: https://curl.se/docs/manpage.html
  - title: "RFC 9112: HTTP/1.1, Transfer-Encoding and message body length"
    url: https://www.rfc-editor.org/rfc/rfc9112.html#section-6
---

## When nginx reads a body

A request body is what a client sends after the headers: a form, a JSON document, a file. Its length comes one of two ways in HTTP/1.1 ([RFC 9112 section 6](https://www.rfc-editor.org/rfc/rfc9112.html#section-6)): a `Content-Length` header gives it in advance, or `Transfer-Encoding: chunked` sends the body in pieces, each with its size in front, ending with a piece of size zero.

nginx does not read a body on its own. A handler asks for it: `proxy_pass` and the other `*_pass` directives, the DAV module's `PUT`, njs. A location that answers from a file or with `return` has nothing to do with a body, so nginx **discards** it: reads it and throws it away, so the connection can carry the next request. This decides where the limits below can act.

Six directives of the core module shape the body:

| Syntax | Default | Context |
| --- | --- | --- |
| `client_max_body_size size;` | `client_max_body_size 1m;` | `http`, `server`, `location` |
| `client_body_buffer_size size;` | `client_body_buffer_size 8k\|16k;` | `http`, `server`, `location` |
| `client_body_temp_path path [level1 [level2 [level3]]];` | `client_body_temp_path client_body_temp;` | `http`, `server`, `location` |
| `client_body_in_file_only on \| clean \| off;` | `client_body_in_file_only off;` | `http`, `server`, `location` |
| `client_body_in_single_buffer on \| off;` | `client_body_in_single_buffer off;` | `http`, `server`, `location` |
| `client_body_timeout time;` | `client_body_timeout 60s;` | `http`, `server`, `location` |

`client_body_timeout` was the previous lesson's. A seventh, `chunked_transfer_encoding`, is about the other direction, and closes this lesson.

## The lab

Three servers: `example.test` with a 1 KB limit, `www.example.test` with a large one, and `static.example.test`, which keeps bodies on disk. All three log to one file in a format that shows the body:

```console runnable
$ nlab backends 1
app1 ready on 127.0.0.1:8081
```
<!-- capture: nlab's one line -->

```sh runnable
sudo tee /etc/nginx/conf.d/bodies.conf > /dev/null <<'EOF'
log_format bodies '$status sent=$body_bytes_sent len=$request_length body="$request_body" file=$request_body_file';

server {
    listen 80;
    server_name example.test;
    default_type text/plain;
    access_log /var/log/nginx/bodies.log bodies;
    client_max_body_size 1k;

    location /upload { proxy_pass http://127.0.0.1:8081; }
    location = /answer { return 200 "answered without reading the body\n"; }
    location /stream { proxy_pass http://127.0.0.1:8081; }
}

server {
    listen 80;
    server_name www.example.test;
    access_log /var/log/nginx/bodies.log bodies;
    client_max_body_size 50m;

    location /upload { proxy_pass http://127.0.0.1:8081; }
    location /stream {
        chunked_transfer_encoding off;
        proxy_pass http://127.0.0.1:8081;
    }
}

server {
    listen 80;
    server_name static.example.test;
    access_log /var/log/nginx/bodies.log bodies;
    client_body_in_file_only on;
    client_body_temp_path /var/cache/nginx/kept 1 2;

    location /upload { proxy_pass http://127.0.0.1:8081; }
}
EOF
```

- **`$request_length`**: the "request length (including request line, header, and request body)".
- **`$request_body`**: the "request body", "made available in locations processed by the proxy_pass, fastcgi_pass, uwsgi_pass, and scgi_pass directives when the request body was read to a memory buffer". **`$request_body_file`**: the "name of a temporary file with the request body". Each is `-` in the log when it has no value.
- **`proxy_pass http://127.0.0.1:8081;`** passes the request to app1, whose `POST /upload` answers with the number of bytes it received; [[reverse-proxy-basics]] covers the directive.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -X POST http://example.test/answer 2>/dev/null | grep -q '^answered' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --data-binary 'hello' http://example.test/upload; echo
{"bytes": 5}
```
<!-- capture: app1 counted 5 bytes -->

## client_max_body_size

[`client_max_body_size`](https://nginx.org/en/docs/http/ngx_http_core_module.html#client_max_body_size) "sets the maximum allowed size of the client request body. If the size in a request exceeds the configured value, the 413 (Request Entity Too Large) error is returned to the client. Please be aware that browsers cannot correctly display this error. Setting size to 0 disables checking of client request body size." [[the-configuration-language]] showed `1k` is 1024 bytes to the byte; here are the logs:

```console runnable
$ for n in 1024 1025; do printf '%s bytes: ' $n; head -c $n /dev/zero | curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --data-binary @- http://example.test/upload; done; tail -n 2 /var/log/nginx/bodies.log | cut -d' ' -f1-3; grep 'too large' /var/log/nginx/error.log | tail -n 1
1024 bytes: 200
1025 bytes: 413
200 sent=15 len=1171
413 sent=183 len=147
2026/11/16 12:10:04 [error] 1602#1602: *5 client intended to send too large body: 1025 bytes, client: 127.0.0.1, server: example.test, request: "POST /upload HTTP/1.1", host: "example.test"
```
<!-- capture: 200 then 413; the 413 request's length has no body in it; the error line at level error -->

- **`head -c N /dev/zero`** makes N zero bytes, and **`--data-binary @-`** POSTs standard input as it is, with a `Content-Length`.
- **`cut -d' ' -f1-3`** keeps the status, the bytes sent and the request length; the bodies of zeros would fill the screen.
- **`413 sent=183`**: nginx's own 413 page. **`len=147`**: the request line and headers only. The body was never read.
- **`client intended to send too large body: 1025 bytes`**, at level **`error`**, so the stock `error_log ... notice` shows it, unlike the timeouts.

The check is in `ngx_http_core_find_config_phase()` ([source](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c)): as soon as the location is chosen, nginx compares that location's `client_max_body_size` with the `Content-Length` header, and refuses before it reads a byte of body. It then discards what the client sends anyway, and closes the connection after the 413, since nginx turns keep-alive off for a 413.

The limit is per location, so the usual layout is a small limit for the site and a large one where uploads go:

```nginx
server {
    client_max_body_size 1m;        # forms and API calls
    location /upload/ {
        client_max_body_size 200m;  # files
        proxy_pass http://app;
    }
}
```

## Three ways a body arrives

Because the check runs when the location is chosen, it applies to a location that reads no body too. A chunked body has no `Content-Length` to check, so nginx counts it while it reads, which happens only where a handler reads it. 2 KB both ways, to a location that reads the body and to one that does not:

```console runnable
$ head -c 2048 /dev/zero > ~/lab/2k.bin; for u in /upload /answer; do printf '%-8s Content-Length: ' $u; curl -sS -m 10 -o /dev/null -w '%{http_code}' --data-binary @$HOME/lab/2k.bin http://example.test$u; printf '   chunked: '; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -H 'Transfer-Encoding: chunked' --data-binary @$HOME/lab/2k.bin http://example.test$u; done; grep 'chunked body' /var/log/nginx/error.log | tail -n 1
/upload  Content-Length: 413   chunked: 413
/answer  Content-Length: 413   chunked: 200
2026/11/16 12:10:30 [error] 1602#1602: *9 client intended to send too large chunked body: 0+2048 bytes, client: 127.0.0.1, server: example.test, request: "POST /upload HTTP/1.1", host: "example.test"
```
<!-- capture: three 413s and one 200, for the chunked body to /answer; the chunked error line -->

- **`-H 'Transfer-Encoding: chunked'`** makes curl send the body chunked, with no `Content-Length`.
- **`/answer` refused the `Content-Length` body** that it would never have read: the check knows only the header and the location.
- **`/answer` took the chunked body**: `return` discarded it, and the discard path has no size check (`ngx_http_discard_request_body()` in [ngx_http_request_body.c](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request_body.c) reads and drops chunks, whatever their sum).
- **`client intended to send too large chunked body: 0+2048 bytes`**: the bytes already accepted, 0, and the size of the chunk that would have crossed the limit, 2048. nginx refuses at the chunk's size line, before it reads the chunk.

`client_max_body_size` protects what reads bodies: a back end, a disk. A location that discards bodies is not the place to count on it.

### Expect: 100-continue

A client about to send a large body can ask first. It sends the headers with `Expect: 100-continue` and waits; the server answers `100 Continue` to say "send it", or a final status to say no. In nginx's source, the interim `HTTP/1.1 100 Continue` is sent when nginx starts to read the body, or to discard it, for HTTP/1.1 only (HTTP/2 and HTTP/3 are excluded); a request refused on its `Content-Length` gets its 413 instead, and never a 100. The 5 MB, with and without the header:

```console runnable
$ head -c 5000000 /dev/zero > ~/lab/5m.bin; for e in 'Expect: 100-continue' 'Expect:'; do printf '%-21s ' "$e"; curl -sS -m 10 -o /dev/null -w '%{http_code}, %{size_upload} bytes uploaded\n' -H "$e" --data-binary @$HOME/lab/5m.bin http://example.test/upload; done
Expect: 100-continue  413, 0 bytes uploaded
Expect:               413, 131072 bytes uploaded
```
<!-- capture: no body bytes sent with Expect; some bytes, a number that varies, without it -->

- **`-H 'Expect: 100-continue'`** sends the header; curl then waits up to a second, its `--expect100-timeout`, for the answer. **`-H 'Expect:'`**, with nothing after the colon, removes it.
- **`%{size_upload}`**: "the total amount of bytes that were uploaded", the body only.
- **With `Expect`**: nginx said 413 to the headers, and curl sent none of the 5 MB.
- **Without it**: curl began sending at once, and part of the body, or on a fast link all of it, crossed for nothing before the 413 stopped it; nginx read and dropped what came. On a slow link a user waits through that part of the upload to see it fail. Browsers do not send `Expect`, which is one reason the docs warn they "cannot correctly display" a 413: the answer arrives while they are still sending.

## Where the body goes

nginx reads a body into a memory buffer of `client_body_buffer_size`, and "in case the request body is larger than the buffer, the whole body or only its part is written to a temporary file". The default "is equal to two memory pages". The temporary files go to `client_body_temp_path`; its default, `client_body_temp`, is a path relative to nginx's prefix, which packages replace at build time:

```console runnable
$ getconf PAGESIZE; nginx -V 2>&1 | tr ' ' '\n' | grep body-temp
4096
--http-client-body-temp-path=/var/cache/nginx/client_temp
```
<!-- capture: 4096-byte pages, so the buffer is 8k; the package's compiled temp path -->

- **`getconf PAGESIZE`**: 4096-byte pages, so the buffer is 8 KB.
- **`nginx -V`** prints the build options, one per line after `tr`; `--http-client-body-temp-path` is the compiled-in `client_body_temp_path`.

A small body and a 20 KB one to `www.example.test`, which allows 50 MB:

```console runnable
$ curl -sS -m 10 --data-binary 'hello' http://www.example.test/upload; echo; head -c 20000 /dev/zero | tr '\0' a | curl -sS -m 10 --data-binary @- http://www.example.test/upload; echo; tail -n 2 /var/log/nginx/bodies.log | cut -c1-100; grep 'temporary file' /var/log/nginx/error.log | tail -n 1; sudo ls -A /var/cache/nginx/client_temp | wc -l
{"bytes": 5}
{"bytes": 20000}
200 sent=12 len=176 body="hello" file=-
200 sent=16 len=20178 body="-" file=/var/cache/nginx/client_temp/0000000001
2026/11/16 12:11:02 [warn] 1602#1602: *14 a client request body is buffered to a temporary file /var/cache/nginx/client_temp/0000000001, client: 127.0.0.1, server: www.example.test, request: "POST /upload HTTP/1.1", host: "www.example.test"
0
```
<!-- capture: hello stays in memory; the 20000-byte body goes to a file whose name is in the log and the warn line; the folder is empty afterwards; the file number varies -->

- **`tr '\0' a`** turns the zeros into `a`s, a body that is readable in a log.
- **`body="hello" file=-`**: five bytes fit in memory, so `$request_body` has them and there is no file.
- **`body="-" file=/var/cache/nginx/client_temp/0000000001`**: 20000 bytes do not fit in 8 KB. nginx wrote the body to a temporary file, and `$request_body` is empty, since it holds only what is in memory.
- **`[warn] a client request body is buffered to a temporary file`**: written once per such request, at `warn`, so the stock log shows it. Many of these lines mean uploads are larger than the buffer; raise `client_body_buffer_size` if they should stay in memory, or accept the disk writes for large files.
- **`ls -A ... | wc -l`** counts the entries in the folder, with `sudo`, as it belongs to the `nginx` user: **0**. nginx deletes a temporary file when the request ends.

`client_body_temp_path` "defines a directory for storing temporary files holding client request bodies. Up to three-level subdirectory hierarchy can be used under the specified directory." The levels are digit counts, taken from the end of the file name, so the files spread over subfolders and no folder gets huge: with `1 2`, the docs' example, a file is stored as `/spool/nginx/client_temp/7/45/00000123457`.

### Keeping bodies: client_body_in_file_only

[`client_body_in_file_only`](https://nginx.org/en/docs/http/ngx_http_core_module.html#client_body_in_file_only) "determines whether nginx should save the entire client request body into a file":

- **`on`**: every body goes to a file, whatever its size, "and temporary files are not removed after request processing";
- **`clean`**: every body goes to a file, and the files are removed after the request;
- **`off`**: the default, memory first.

`static.example.test` has `on`, and its own temporary path with levels `1 2`:

```console runnable
$ curl -sS -m 10 --data-binary 'kept body' http://static.example.test/upload; echo; tail -n 1 /var/log/nginx/bodies.log; f=$(sudo find /var/cache/nginx/kept -type f | head -n 1); echo "$f"; sudo cat "$f"; echo
{"bytes": 9}
200 sent=12 len=184 body="-" file=/var/cache/nginx/kept/1/00/0000000001
/var/cache/nginx/kept/1/00/0000000001
kept body
```
<!-- capture: the file path with one-digit and two-digit subfolders, and the body still on disk; the number varies, and the explanation's example name should match it -->

- **`/var/cache/nginx/kept`** did not exist; nginx created it at the reload, owned by its user. Paths of this kind are created when the configuration is loaded.
- **`1/00/0000000001`**: the last digit of the file's name is the first level, and the two digits before it are the second, so `0000000001` lands in `1/00/`.
- **The file stayed**, nine bytes of body. With `on`, nothing ever removes these files: a disk that fills with every upload. It is for debugging, or for the pattern the docs name, a back end that takes the file instead of the body: pass `$request_body_file` in a header and switch the body off with `proxy_pass_request_body off;`, "At the end of processing, the file needs to be removed", by the back end. With `clean`, nginx removes them.

### client_body_in_single_buffer

[`client_body_in_single_buffer`](https://nginx.org/en/docs/http/ngx_http_core_module.html#client_body_in_single_buffer) "determines whether nginx should save the entire client request body in a single buffer. The directive is recommended when using the `$request_body` variable, to save the number of copy operations involved." A body that arrives partly with the headers and partly later sits in two buffers, and `$request_body` has to join them into a new one. In one buffer, sized for the whole body, the variable points at it as it is. It changes nothing for a body larger than `client_body_buffer_size`, which goes to a file either way; it matters for configurations that log or pass `$request_body`.

Since 1.31.5, `client_body_early_read` reads the body right after the headers, so that `$request_body` can be used before a handler asks for it; [[buffering-timeouts-and-errors]] covers it with the proxy's request buffering. And one fix shows why the body limit matters: 1.31.7 closed CVE-2026-95101, where "when using HTTP/3 a part of an unknown frame might be treated as the request body, which might result in bypassing the "client_max_body_size" limit" ([CHANGES](https://nginx.org/en/CHANGES)).

## chunked_transfer_encoding: the response side

Bodies go the other way too. A response whose length nginx does not know in advance, such as one streamed from a back end or compressed on the fly, is sent chunked to HTTP/1.1 clients. [`chunked_transfer_encoding`](https://nginx.org/en/docs/http/ngx_http_core_module.html#chunked_transfer_encoding) "allows disabling chunked transfer encoding in HTTP/1.1. It may come in handy when using a software failing to support chunked encoding despite the standard's requirement." It has no effect on request bodies: nginx accepts chunked uploads either way. app1's `/stream` sends lines without a length; `www.example.test` has the directive off:

```console runnable
$ for h in example.test www.example.test; do echo "== $h"; curl -sS -m 10 -D - "http://$h/stream?n=2&every=0" | tr -d '\r' | grep -v -e '^Date:' -e '^Server:'; done
== example.test
HTTP/1.1 200 OK
Content-Type: text/plain
Transfer-Encoding: chunked
Connection: keep-alive
X-App: app1

app1 line 1/2
app1 line 2/2
== www.example.test
HTTP/1.1 200 OK
Content-Type: text/plain
Connection: close
X-App: app1

app1 line 1/2
app1 line 2/2
```
<!-- capture: chunked and keep-alive on example.test; no Transfer-Encoding and Connection: close on www.example.test; the Content-Type is app1's -->

- **`Transfer-Encoding: chunked`** with **`Connection: keep-alive`**: the end of the body is the zero-size chunk, so the connection can carry another request.
- **Off**: no `Transfer-Encoding`, no `Content-Length`, and **`Connection: close`**. The only way left to mark the end of a body of unknown length is to close the connection, as HTTP/1.0 did, so the client loses keep-alive.
- **`X-App: app1`**: app1's own header, passed on.

HTTP/2 and HTTP/3 have frames of their own and never use chunked encoding. Turn it off only for a client that breaks on it.

```console runnable
$ sudo rm /etc/nginx/conf.d/bodies.conf; sudo nginx -s reload
```

```mistakes
- **Raising `client_max_body_size` in the server and forgetting the location that has its own.** The location's value wins; check the one the request ends in.
- **Counting on `client_max_body_size` where `return` or a file answers.** A chunked body is discarded there without a size check.
- **Expecting browsers to show a 413 page.** They send without `Expect` and often show a connection error; API clients with `Expect: 100-continue` see it cleanly.
- **Leaving `client_body_in_file_only on`.** Every body stays on disk forever; use `clean`, or remove the files in the back end.
- **Reading `$request_body` for large bodies.** It is empty when the body went to a file; log `$request_body_file`, or raise the buffer.
- **Turning `chunked_transfer_encoding` off globally.** Every response of unknown length then closes its connection.
```

## Practice

```quiz
id: bd-cl-early
question: "A location has `client_max_body_size 10m;` and answers with `return 204;`. A client POSTs with `Content-Length: 20000000`. What happens?"
options:
  - "204: the location never reads the body"
  - text: "413, before nginx reads a byte of the body"
    correct: true
  - "nginx reads 10 MB, then answers 413"
  - "400 Bad Request"
explain: "The Content-Length check runs when the location is chosen, whatever the handler."
```

```quiz
id: bd-chunked
question: "The same location gets 20 MB as `Transfer-Encoding: chunked`. What happens?"
options:
  - "413 at the first chunk"
  - text: "204: return discards the body, and discarding does not count it"
    correct: true
  - "413 after 10 MB"
  - "411 Length Required"
explain: "A chunked body is counted only where a handler reads it, such as proxy_pass."
```

```quiz
id: bd-expect
question: "Why does a client send `Expect: 100-continue` with a large upload?"
options:
  - "To ask for a faster connection"
  - text: "So the server can refuse it, with 413 for example, before the body is sent"
    correct: true
  - "To ask for chunked responses"
  - "HTTP/1.1 requires it for every POST"
explain: "nginx sends 100 Continue when a handler starts reading, or the final status if it refuses first."
```

```quiz
id: bd-temp
question: "A 30 KB upload goes to a proxied location with the defaults. Where is the body while nginx sends it to the back end?"
options:
  - "In a 30 KB memory buffer"
  - text: "Partly in memory, the rest in a temporary file under the client body temp path, removed after the request"
    correct: true
  - "Nowhere: nginx streams it to the back end byte by byte"
  - "In a file under /tmp that stays"
explain: "The buffer is two memory pages, 8 KB here; the rest goes to a file, and nginx logs a warn line."
```

```quiz
id: bd-file-only
question: "What is the difference between `client_body_in_file_only on;` and `clean;`?"
options:
  - "on writes only large bodies to files; clean writes all"
  - text: "Both write every body to a file; on keeps the files, clean removes them after the request"
    correct: true
  - "clean also removes old files at start-up"
  - "on is for proxy_pass, clean for fastcgi_pass"
explain: "With on, something else must delete the files."
```

```quiz
id: bd-chunked-off
question: "`chunked_transfer_encoding off;` and a proxied response of unknown length to an HTTP/1.1 client. How does the client know where the body ends?"
options:
  - "From a Content-Length that nginx computes first"
  - text: "nginx closes the connection after the body, and says Connection: close"
    correct: true
  - "From a final empty chunk"
  - "It cannot; the response is refused"
explain: "Without chunks or a length, the end of the connection is the only end of the body."
```

```task
id: bd-limits
title: Two limits for two kinds of upload
goal: |
  Write `/etc/nginx/conf.d/api.conf` with a server for `api.example.test` on port 80 with two locations, both passing to app1 with `proxy_pass http://127.0.0.1:8081;`:

  - `/upload` accepts request bodies up to 2 megabytes;
  - `/avatar` accepts at most 100 kilobytes.

  Reload.
hints:
  - "`client_max_body_size` goes in each location: `2m` and `100k`."
  - "`2m` is 2097152 bytes and `100k` is 102400."
setup: |
  nlab backends 1
checks:
  - name: /upload takes 2097152 bytes and refuses 2097153
    run: for n in 2097152 2097153; do head -c $n /dev/zero | curl -sS -m 10 -o /dev/null -w '%{http_code} ' --data-binary @- http://api.example.test/upload 2>&1; done
    expect: 200 413
    within: 30
  - name: /avatar takes 102400 bytes and refuses 102401
    run: for n in 102400 102401; do head -c $n /dev/zero | curl -sS -m 10 -o /dev/null -w '%{http_code} ' --data-binary @- http://api.example.test/avatar 2>&1; done
    expect: 200 413
  - name: /avatar refuses a chunked body over 100k
    run: |
      head -c 102401 /dev/zero | curl -sS -m 10 -o /dev/null -w '%{http_code}' -H 'Transfer-Encoding: chunked' --data-binary @- http://api.example.test/avatar 2>&1
    expect: "413"
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;

      location /upload {
          client_max_body_size 2m;
          proxy_pass http://127.0.0.1:8081;
      }
      location /avatar {
          client_max_body_size 100k;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: bd-keep
title: Keep uploads for inspection
goal: |
  Write `/etc/nginx/conf.d/admin.conf` with a server for `admin.example.test` on port 80 whose `/upload` passes to app1 (`proxy_pass http://127.0.0.1:8081;`) and keeps every request body as a file under `/var/cache/nginx/bodies`, spread over two levels of subfolders: one digit, then two digits. The files must stay after the request. Reload.
hints:
  - "`client_body_in_file_only on;` writes every body to a file and keeps it."
  - "`client_body_temp_path /var/cache/nginx/bodies 1 2;` sets the folder and the levels."
setup: |
  nlab backends 1
checks:
  - name: An upload reaches app1
    run: curl -sS -m 10 --data-binary 'hello' http://admin.example.test/upload 2>&1
    expect: '{"bytes": 5}'
    within: 30
  - name: A 12345-byte body is kept at the right depth
    run: head -c 12345 /dev/zero | curl -sS -m 10 -o /dev/null --data-binary @- http://admin.example.test/upload 2>&1; sudo find /var/cache/nginx/bodies -type f -size 12345c 2>&1 | head -n 1
    match: '/var/cache/nginx/bodies/[0-9]/[0-9]{2}/[0-9]{10}'
solution: |
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;

      location /upload {
          client_body_in_file_only on;
          client_body_temp_path /var/cache/nginx/bodies 1 2;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
