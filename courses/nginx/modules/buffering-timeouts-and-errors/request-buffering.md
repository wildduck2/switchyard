---
id: request-buffering
title: "Request buffering and early reading"
summary: "Request bodies go the other way, and nginx makes the same choice: by default it reads the whole upload before it connects to the back end, so a slow phone holds nginx, not the application; with proxy_request_buffering off it streams the body as it arrives. Compare the two in the logs, see why chunked uploads streamed only to HTTP/1.1 back ends and do now by default, and what streaming costs. Then read a body before nginx chooses a location, with the 1.31.5 client_body_early_read, to route a request by what it carries, and see that an early read follows the server's limits, not the location's."
minutes: 35
objectives:
  - "Say what nginx does with a request body when `proxy_request_buffering` is on and when it is off"
  - "Compare a buffered and a streamed slow upload in `$upstream_response_time` and in the error log's temporary-file lines"
  - "Explain why a chunked upload is buffered for an HTTP/1.0 back end whatever the directive says, and streams to HTTP/1.1 ones"
  - "List what streaming a body costs: no retry once it has started, and slow clients reach the back end"
  - "Route a request by its body with `client_body_early_read` (1.31.5) and a `map`"
  - "Show that an early read uses the server's body settings, and limit it to the requests that need it"
sources:
  - title: "nginx: proxy_request_buffering"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_request_buffering
  - title: "nginx: client_body_early_read"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#client_body_early_read
  - title: "nginx: $request_body"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#var_request_body
  - title: "nginx: proxy_http_version"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_http_version
  - title: "nginx source: src/http/ngx_http_request.c (ngx_http_read_early_body)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.c
  - title: "nginx source: src/http/ngx_http_request_body.c (when unbuffered reading is switched off)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request_body.c
  - title: "nginx source: src/http/modules/ngx_http_proxy_module.c (chunked bodies and the HTTP version)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_proxy_module.c
  - title: "nginx: CHANGES (client_body_early_read in 1.31.5, the proxy defaults in 1.29.7)"
    url: https://nginx.org/en/CHANGES
---

## The same choice, the other way

A request body can be as slow as a response: a photo uploaded from a phone, a form posted over a bad link. [`proxy_request_buffering`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_request_buffering) (1.7.11) chooses who waits for it:

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_request_buffering on \| off;` | `proxy_request_buffering on;` | `http`, `server`, `location` |

- **On**: "the entire request body is read from the client before sending the request to a proxied server." nginx keeps the body in memory, `client_body_buffer_size`, and beyond that in a temporary file under `client_body_temp_path`, both from [[connections-and-limits]]. Only when the last byte is in does nginx connect to the back end.
- **Off**: "the request body is sent to the proxied server immediately as it is received. In this case, the request cannot be passed to the next server if nginx already started sending the request body."

[[connections-and-limits]] followed a body into nginx and stopped at the handler. Here the handler is `proxy_pass`, and the question is when the back end starts to see the body.

## The lab

Two back ends, app2 for the second half, and three locations for uploads:

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
```
<!-- capture: nlab's one line for two back ends -->

```sh runnable
sudo tee /etc/nginx/conf.d/bodies.conf > /dev/null <<'EOF'
log_format req '$status rt=$request_time urt=$upstream_response_time "$request"';

server {
    listen 80;
    server_name example.test;
    access_log /var/log/nginx/req.log req;
    client_max_body_size 10m;

    location / {
        proxy_pass http://127.0.0.1:8081;
    }

    location /streamed/ {
        proxy_request_buffering off;
        proxy_pass http://127.0.0.1:8081/;
    }

    location /streamed10/ {
        proxy_request_buffering off;
        proxy_http_version 1.0;
        proxy_pass http://127.0.0.1:8081/;
    }
}
EOF
```

- **`log_format req`**: the client's time, `$request_time`, and the back end's, `$upstream_response_time`, which starts when nginx begins to connect to it.
- **`client_max_body_size 10m`**: room for the uploads below; the default is 1 MB.
- **`/streamed10/`** also speaks HTTP/1.0 to app1, for the chunked case below. `proxy_http_version` has defaulted to 1.1 since 1.29.7 ([[reverse-proxy-basics]]).

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 --data-binary 'hello' http://example.test/streamed/upload 2>/dev/null | grep -q '"bytes": 5' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --data-binary 'hello' http://example.test/upload
{"bytes": 5}
```
<!-- capture: labapp counted five bytes -->

`POST /upload` makes labapp read the body and answer how many bytes it had, `{"bytes": N}`.

## A slow upload, both ways

300 KB at 100 KB a second, three seconds for the client, to the buffered location and the streamed one:

```console runnable
$ head -c 307200 /dev/zero > ~/lab/300k.bin; for p in / /streamed/; do curl -sS -m 20 --limit-rate 100k --data-binary @$HOME/lab/300k.bin "http://example.test${p}upload"; echo; done; tail -n 2 /var/log/nginx/req.log; grep 'client request body' /var/log/nginx/error.log
{"bytes": 307200}
{"bytes": 307200}
200 rt=3.001 urt=0.002 "POST /upload HTTP/1.1"
200 rt=3.002 urt=2.998 "POST /streamed/upload HTTP/1.1"
2026/11/16 12:40:02 [warn] 2401#2401: *3 a client request body is buffered to a temporary file /var/cache/nginx/client_temp/0000000001, client: 127.0.0.1, server: example.test, request: "POST /upload HTTP/1.1", host: "example.test"
```
<!-- capture: both uploads take about 3 s and arrive whole; urt is milliseconds for / and about 3 s for /streamed/; one temporary-file line, for /upload; the numbers vary -->

- **`--limit-rate 100k`** caps curl's upload at 100 KB a second, and `--data-binary @file` sends the file as it is.
- **`/upload`, buffered**: `urt=0.002`. For three seconds nginx read the body, kept 8 KB in memory and the rest in a temporary file, and app1 heard nothing. Then nginx connected and handed over 300 KB in two milliseconds.
- **`/streamed/upload`**: `urt=2.998`. nginx connected to app1 as soon as the headers were in and passed each piece on; app1 spent the three seconds reading at the client's pace.
- **One temporary-file line**, for the buffered request. The streamed one never touched the disk: nginx kept each piece only until app1 took it.

The default protects the application for the same reason as response buffering in the first lesson: a worker that reads an upload at the speed of a phone is a worker that serves nobody else, and slow uploads are as cheap to send on purpose as slow downloads.

When streaming the body is right:

- **Very large uploads.** A buffered 10 GB upload is written to nginx's disk and then read again for the back end, which writes it once more. Streamed, it crosses once, and nginx's disk is never full of half-finished uploads.
- **An application that works as the body arrives**: one that passes an upload on to object storage, hashes it, or reports progress to the user.
- **A back end built for it**, an async server or one with its own protection against slow clients.

## What streaming costs

- **No second chance.** With the body going out as it comes, nginx keeps no copy, so if the back end fails after the body has started, the request cannot go to another server. The last lesson of this module shows it in `$upstream_addr`.
- **Slow clients reach the back end.** `client_body_timeout` still guards nginx's side; the application now waits through the gaps too.
- **The limits still hold.** `client_max_body_size` is checked against `Content-Length` before a byte is read, and nginx counts a chunked body as it passes it on ([[connections-and-limits]]).

One shortcut in the [source](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request_body.c): if the whole body has already arrived when the proxy asks for it, as a small form usually has, nginx switches unbuffered mode off for that request. There is nothing left to stream, and the request keeps its second chance.

## Chunked uploads

A client that does not know the size in advance sends the body chunked, with `Transfer-Encoding: chunked` and no `Content-Length`. The docs: "When HTTP/1.1 chunked transfer encoding is used to send the original request body, the request body will be buffered regardless of the directive value unless HTTP/1.1 or HTTP/2 is enabled for proxying." HTTP/1.0 has no chunks, so to an HTTP/1.0 back end nginx must send a `Content-Length`, and to know it, it must read the whole body first:

```console runnable
$ for p in /streamed/ /streamed10/; do curl -sS -m 20 --limit-rate 100k -H 'Transfer-Encoding: chunked' --data-binary @$HOME/lab/300k.bin "http://example.test${p}upload"; echo; done; tail -n 2 /var/log/nginx/req.log; grep -c 'client request body' /var/log/nginx/error.log
{"bytes": 307200}
{"bytes": 307200}
200 rt=3.002 urt=2.999 "POST /streamed/upload HTTP/1.1"
200 rt=3.001 urt=0.002 "POST /streamed10/upload HTTP/1.1"
2
```
<!-- capture: the chunked upload streams to /streamed/ (urt about 3 s) and is buffered for /streamed10/ (urt milliseconds); a second temporary-file line -->

- **`-H 'Transfer-Encoding: chunked'`** makes curl send the body in chunks, without `Content-Length`.
- **`/streamed/`**: streamed, chunked, to app1 over HTTP/1.1.
- **`/streamed10/`**: buffered, `urt=0.002`, and a second temporary-file line, although `proxy_request_buffering off` is set: nginx read it all, then sent it with a `Content-Length` over HTTP/1.0.

Before 1.29.7, HTTP/1.0 was the default to back ends, so `proxy_request_buffering off` alone did not stream chunked uploads, a frequent surprise; the copied fix was `proxy_http_version 1.1;`. On 1.31.8 it is the default. The condition is in [ngx_http_proxy_module.c](https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_proxy_module.c): unbuffered reading needs the body not to be chunked, or the version to be 1.1.

```console runnable
$ sudo rm /etc/nginx/conf.d/bodies.conf; sudo nginx -s reload
```

## Reading the body early (1.31.5)

nginx reads a body only when a handler asks for it, and the handler is chosen with the location. Everything that happens before, choosing a location, evaluating `map`s for `proxy_pass`, cannot see the body. The docs say it of [`$request_body`](https://nginx.org/en/docs/http/ngx_http_core_module.html#var_request_body): "The variable's value is made available in locations processed by the `proxy_pass`, `fastcgi_pass`, `uwsgi_pass`, and `scgi_pass` directives when the request body was read to a memory buffer."

Try to route by the body anyway: requests whose body says `priority=high` to app2, the rest to app1.

```sh runnable
sudo tee /etc/nginx/conf.d/early.conf > /dev/null <<'EOF'
log_format req '$status rt=$request_time urt=$upstream_response_time "$request"';

map $request_body $pool {
    ~priority=high  127.0.0.1:8082;
    default         127.0.0.1:8081;
}

server {
    listen 80;
    server_name api.example.test;
    access_log /var/log/nginx/req.log req;
    client_max_body_size 16k;
    client_body_buffer_size 16k;

    location / {
        proxy_pass http://$pool;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for b in priority=high priority=low; do curl -sS -m 10 -d "$b&item=7" http://api.example.test/order | jq -r .app; done
app1
app1
```
<!-- capture: both requests reach app1: the map saw no body -->

- **`map $request_body $pool`**: `~priority=high` is a regular expression; a match gives app2's address, anything else app1's.
- **`proxy_pass http://$pool`**: an address in a variable, evaluated per request; an IP address needs no resolver ([[reverse-proxy-basics]]).
- **`-d "$b&item=7"`** posts a form body.
- **Both went to app1.** The proxy works out where to connect before it reads the body, so `$request_body` was empty when the map ran, and the map's answer is kept for the rest of the request.

[`client_body_early_read`](https://nginx.org/en/docs/http/ngx_http_core_module.html#client_body_early_read), since 1.31.5, "enables reading of the client request body immediately after the request headers are received, using the request body read settings from the server block. If at least one value of the string parameters is not empty and is not equal to "0", then nginx reads the request body early."

| Syntax | Default | Context |
| --- | --- | --- |
| `client_body_early_read string ...;` | none | `http`, `server` |

It is new in mainline: nginx.org's stable 1.30 does not have it.

Add it to the server, after the buffer size:

```sh runnable
sudo sed -i 's/client_body_buffer_size 16k;/client_body_buffer_size 16k;\n    client_body_early_read 1;/' /etc/nginx/conf.d/early.conf
```

GNU sed turns the `\n` in the replacement into a new line.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -d 'priority=high' http://api.example.test/order 2>/dev/null | jq -r .app 2>/dev/null)" = app2 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for b in priority=high priority=low; do curl -sS -m 10 -d "$b&item=7" http://api.example.test/order | jq -r .app; done
app2
app1
```
<!-- capture: the high-priority request now reaches app2 -->

- **`client_body_early_read 1;`**: `1` is a string that is not empty and not `0`, so every request's body is read early, right after its headers.
- **`app2`**: the body was in memory before the location was chosen, the map saw `priority=high`, and the proxy connected to app2.
- **`client_body_buffer_size 16k`**, equal to `client_max_body_size`, keeps every accepted body in memory. A body that went to a temporary file would leave `$request_body` empty, and the map would route it to app1.

The same works for anything evaluated before the handler: a predicate location ([[servers-and-locations]]) whose variable comes from the body, or the json module's `json_set` that pulls a field out of a JSON body ([[variables-and-maps]]).

### The server's limits, not the location's

"Using the request body read settings from the server block": the early read happens before any location is chosen, so `client_max_body_size`, `client_body_buffer_size`, `client_body_timeout` and the temporary path all come from the server. In the [source](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.c), `ngx_http_read_early_body()` checks `Content-Length` against the server's `client_max_body_size` and answers 413 itself. A location that allows more does not help. The same server, with a location for bulk uploads that allows 1 MB:

```sh runnable
sudo tee /etc/nginx/conf.d/early.conf > /dev/null <<'EOF'
log_format req '$status rt=$request_time urt=$upstream_response_time "$request"';

map $request_body $pool {
    ~priority=high  127.0.0.1:8082;
    default         127.0.0.1:8081;
}

server {
    listen 80;
    server_name api.example.test;
    access_log /var/log/nginx/req.log req;
    client_max_body_size 16k;
    client_body_buffer_size 16k;
    client_body_early_read 1;

    location /bulk/ {
        client_max_body_size 1m;
        proxy_pass http://127.0.0.1:8081/;
    }

    location / {
        proxy_pass http://$pool;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ head -c 102400 /dev/zero > ~/lab/100k.bin; i=0; until curl -sS -m 10 http://api.example.test/bulk/ 2>/dev/null | grep -q '"path": "/"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --data-binary @$HOME/lab/100k.bin http://api.example.test/bulk/upload; tail -n 1 /var/log/nginx/error.log
413
2026/11/16 12:44:10 [error] 2410#2410: *12 client intended to send too large body: 102400 bytes, client: 127.0.0.1, server: api.example.test, request: "POST /bulk/upload HTTP/1.1", host: "api.example.test"
```
<!-- capture: 413 for the 100 KB upload although /bulk/ allows 1m; the "client intended to send too large body" line -->

- **The wait** asks `/bulk/` for its path: app1 answers `"path": "/"` once the new location is live, where before it answered `"/bulk/"` through `location /`.
- **`413`** with `client intended to send too large body: 102400 bytes`: the server's 16 KB applied, because the body was read early, before nginx knew the request was for `/bulk/`.

So read early only what needs it. The parameters are strings with variables, so a `map` decides per request:

```sh runnable
sudo tee /etc/nginx/conf.d/early.conf > /dev/null <<'EOF'
log_format req '$status rt=$request_time urt=$upstream_response_time "$request"';

map $uri $read_early {
    /order  1;
}

map $request_body $pool {
    ~priority=high  127.0.0.1:8082;
    default         127.0.0.1:8081;
}

server {
    listen 80;
    server_name api.example.test;
    access_log /var/log/nginx/req.log req;
    client_max_body_size 16k;
    client_body_buffer_size 16k;
    client_body_early_read $read_early;

    location /bulk/ {
        client_max_body_size 1m;
        proxy_pass http://127.0.0.1:8081/;
    }

    location / {
        proxy_pass http://$pool;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 --data-binary @$HOME/lab/100k.bin http://api.example.test/bulk/upload 2>/dev/null | grep -q '"bytes": 102400' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --data-binary @$HOME/lab/100k.bin http://api.example.test/bulk/upload; echo; curl -sS -m 10 -d 'priority=high' http://api.example.test/order | jq -r .app
{"bytes": 102400}
app2
```
<!-- capture: the bulk upload passes with the location's 1m; /order still routes by its body -->

- **`map $uri $read_early`**: `1` for the URI `/order`, empty for everything else, so only `/order` is read early. `$uri` is known as soon as the request line is.
- **`/bulk/upload`** is read the usual way, by the proxy, with its location's 1 MB limit.

The page names three more limits. Early reading "is incompatible with modules that use unbuffered request body processing, such as the ngx_http_grpc_module module" ([[grpc-and-http2-backends]]), and "with modules which write the request body to a file, such as ngx_http_dav_module module"; and "the `client_body_in_file_only` directive is ignored when the request body is read early." A body read early is also a buffered body: `proxy_request_buffering off` has nothing left to stream.

```console runnable
$ sudo rm /etc/nginx/conf.d/early.conf; sudo nginx -s reload
```

```mistakes
- **Turning `proxy_request_buffering off` for all uploads.** Every slow upload then holds an application worker; stream only where the application is built for it or the files are huge.
- **Expecting `proxy_request_buffering off` to stream chunked uploads to an HTTP/1.0 back end.** nginx must buffer them to send a `Content-Length`.
- **Counting on retries for streamed bodies.** Once the body has started, the request is not passed to the next server.
- **Routing by `$request_body` without `client_body_early_read`.** The proxy chooses its address before it reads the body; the variable is empty.
- **Raising `client_max_body_size` in a location for bodies read early.** The early read uses the server's limits; read early only the requests that need it.
- **A body larger than `client_body_buffer_size`.** It goes to a file, and `$request_body` is empty for maps and logs.
```

## Practice

```quiz
id: rq-default
question: "With the defaults, a client uploads 50 MB over a slow link to a proxied location. When does the back end receive the first byte?"
options:
  - "As soon as the headers arrive"
  - text: "After nginx has read the whole body"
    correct: true
  - "After client_body_timeout"
  - "Never: nginx sends it as a file"
explain: "proxy_request_buffering is on by default."
```

```quiz
id: rq-cost
question: "Which of these does `proxy_request_buffering off` give up?"
options:
  - text: "Passing the request to the next server once the body has started"
    correct: true
  - text: "Keeping slow uploads away from the back end"
    correct: true
  - "Enforcing client_max_body_size"
  - "Accepting chunked bodies"
explain: "The size limit still holds; nginx counts a chunked body as it passes it on."
```

```quiz
id: rq-chunked
question: "A location has `proxy_request_buffering off;` and `proxy_http_version 1.0;`. A client sends a chunked upload. What does nginx do?"
options:
  - "Streams it in chunks"
  - "Refuses it with 411"
  - text: "Reads the whole body, then sends it with a Content-Length"
    correct: true
  - "Sends it without a length and closes the connection"
explain: "HTTP/1.0 has no chunked encoding; HTTP/1.1, the default since 1.29.7, lets it stream."
```

```quiz
id: rq-early-why
question: "Why does `map $request_body $backend` used in `proxy_pass http://$backend;` see an empty body without `client_body_early_read`?"
options:
  - "Maps cannot read the body"
  - text: "The proxy evaluates its address before it reads the body, and the map's value is kept"
    correct: true
  - "The body is in a temporary file"
  - "$request_body works only in log_format"
explain: "With client_body_early_read, the body is read right after the headers."
```

```quiz
id: rq-early-limit
question: "The server has `client_max_body_size 16k;` and `client_body_early_read 1;`. `location /upload/` sets `client_max_body_size 100m;`. A client posts 1 MB to /upload/. What happens?"
options:
  - "It is accepted: the location's limit applies"
  - text: "413: the early read uses the server's limit, before the location is known"
    correct: true
  - "nginx reads it twice"
  - "The early read is skipped for large bodies"
explain: "Limit the early read with a map, so /upload/ is read the usual way."
```

```task
id: rq-stream
title: Stream uploads to the application
goal: |
  Write `/etc/nginx/conf.d/uploads.conf` with a server for `static.example.test` on port 80 that passes every request to app1 (`127.0.0.1:8081`), accepts bodies up to 50 megabytes, and sends request bodies to app1 as they arrive, without writing them to a temporary file. Reload.
hints:
  - "`client_max_body_size 50m;` and `proxy_request_buffering off;` with `proxy_pass http://127.0.0.1:8081;`."
setup: |
  nlab backends 1
checks:
  - name: A 2 MB upload arrives whole
    run: head -c 2097152 /dev/zero | curl -sS -m 20 --data-binary @- http://static.example.test/upload 2>&1
    expect: '{"bytes": 2097152}'
    within: 30
  - name: The upload wrote no temporary file
    run: |
      n=$(grep -c 'client request body is buffered' /var/log/nginx/error.log); r=$(head -c 2097152 /dev/zero | curl -sS -m 20 --data-binary @- http://static.example.test/upload 2>&1); m=$(grep -c 'client request body is buffered' /var/log/nginx/error.log); if [ "$r" != '{"bytes": 2097152}' ]; then echo "got $r"; elif [ "$m" -eq "$n" ]; then echo streamed; else echo "buffered to a temporary file"; fi
    expect: streamed
solution: |
  sudo tee /etc/nginx/conf.d/uploads.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      client_max_body_size 50m;

      location / {
          proxy_request_buffering off;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: rq-rush
title: Route rush orders by their body
goal: |
  Write `/etc/nginx/conf.d/orders.conf` with a server for `api.example.test` on port 80. Requests whose body contains `rush=yes` go to app2 (`127.0.0.1:8082`); every other request goes to app1 (`127.0.0.1:8081`). Read bodies early only for the URI `/order`. Reload.
hints:
  - "`map $request_body $order_pool { ~rush=yes 127.0.0.1:8082; default 127.0.0.1:8081; }` and `proxy_pass http://$order_pool;`."
  - "`map $uri $order_early { /order 1; }` and `client_body_early_read $order_early;` in the server."
setup: |
  nlab backends 2
checks:
  - name: A rush order reaches app2
    run: curl -sS -m 10 -d 'item=7&rush=yes' http://api.example.test/order 2>&1 | jq -r '.app // .' 2>&1
    expect: app2
    within: 30
  - name: An ordinary order reaches app1
    run: curl -sS -m 10 -d 'item=7&rush=no' http://api.example.test/order 2>&1 | jq -r '.app // .' 2>&1
    expect: app1
  - name: Another URI is not read early, so its body does not route it
    run: curl -sS -m 10 -d 'item=7&rush=yes' http://api.example.test/other 2>&1 | jq -r '.app // .' 2>&1
    expect: app1
solution: |
  sudo tee /etc/nginx/conf.d/orders.conf > /dev/null <<'EOF'
  map $uri $order_early {
      /order  1;
  }

  map $request_body $order_pool {
      ~rush=yes  127.0.0.1:8082;
      default    127.0.0.1:8081;
  }

  server {
      listen 80;
      server_name api.example.test;
      client_body_buffer_size 16k;
      client_body_early_read $order_early;

      location / {
          proxy_pass http://$order_pool;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
