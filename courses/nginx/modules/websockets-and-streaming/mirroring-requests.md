---
id: mirroring-requests
title: "Mirroring requests"
summary: "The mirror module copies each request to a second location in the background and throws the copy's answer away: real production traffic for a new version, a log service or a test environment, and the client never knows. Mirror requests to a shadow back end, see why the copy needs $request_uri, watch the shadow fail without harm, mirror without bodies as the docs' log example does, and meet the catch: a slow shadow holds up the client's next request on the same connection, and the access log line waits for it too."
minutes: 35
objectives:
  - "Copy every request to a shadow back end with `mirror` and an `internal` location, and keep the client's URI with `$request_uri`"
  - "Say what a mirror subrequest carries: the mirror's URI with the original arguments, the method, the headers and, by default, the body"
  - "See that the shadow's answer and its failures never reach the client, and find the failures in the error log"
  - "Mirror without bodies with `mirror_request_body off`, `proxy_pass_request_body off` and an empty `Content-Length`, and know what the default does to unbuffered uploads"
  - "Show a slow shadow delaying the next request on a keep-alive connection, and bound it with timeouts in the mirror location"
sources:
  - title: "nginx: ngx_http_mirror_module"
    url: https://nginx.org/en/docs/http/ngx_http_mirror_module.html
  - title: "nginx: internal"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#internal
  - title: "nginx: log_subrequest"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#log_subrequest
  - title: "nginx: $request_uri and the other core variables"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#variables
  - title: "nginx: proxy_pass_request_body"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass_request_body
  - title: "nginx: proxy_request_buffering"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_request_buffering
  - title: "nginx: CHANGES (the mirror module, 1.13.4)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: ngx_http_mirror_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_mirror_module.c
  - title: "nginx source: ngx_http_request.c (background subrequests and the keep-alive connection)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.c
  - title: "nginx source: ngx_http_core_module.c (a subrequest keeps the client's URI)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c
---

## Real traffic for a second back end

A new version of an application passes its tests, and still nobody knows how it behaves under the requests real users send: their odd query strings, their broken clients, their volume. **Mirroring**, also called shadowing, sends it a copy of production traffic while production keeps answering. [`ngx_http_mirror_module`](https://nginx.org/en/docs/http/ngx_http_mirror_module.html) (1.13.4, built by default) "implements mirroring of an original request by creating background mirror subrequests. Responses to mirror subrequests are ignored."

| Syntax | Default | Context |
| --- | --- | --- |
| `mirror uri \| off;` | `mirror off;` | `http`, `server`, `location` |
| `mirror_request_body on \| off;` | `mirror_request_body on;` | `http`, `server`, `location` |

[`mirror`](https://nginx.org/en/docs/http/ngx_http_mirror_module.html#mirror) "Sets the URI to which an original request will be mirrored. Several mirrors can be specified on the same configuration level." The URI is a location of the same server, and that location decides where the copy goes.

## A shadow back end

app1 is production, app2 the shadow:

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
```

```sh runnable
sudo tee /etc/nginx/conf.d/mirror.conf > /dev/null <<'EOF'
upstream prod {
    server 127.0.0.1:8081;
}

upstream shadow {
    server 127.0.0.1:8082;
}

server {
    listen 80;
    server_name example.test;

    location / {
        mirror /mirror;
        proxy_pass http://prod;
    }

    location = /mirror {
        internal;
        proxy_pass http://shadow$request_uri;
    }

    location /bare/ {
        mirror /mirror-bare;
        proxy_pass http://prod;
    }

    location = /mirror-bare {
        internal;
        proxy_pass http://shadow;
    }
}
EOF
```

- **`mirror /mirror;`**: for every request that reaches `location /`, nginx makes a background subrequest to `/mirror` before passing the request to `prod`.
- **`internal;`**: [`internal`](https://nginx.org/en/docs/http/ngx_http_core_module.html#internal) "Specifies that a given location can only be used for internal requests. For external requests, the client error 404 (Not Found) is returned." Mirror subrequests are on its list of internal requests.
- **`proxy_pass http://shadow$request_uri;`**: the docs' own example. `$request_uri` is the "full original request URI (with arguments)", the client's, which a subrequest keeps (in `ngx_http_core_module.c` it copies the parent's unparsed URI). With a variable in `proxy_pass`, the name `shadow` is looked up among the `upstream` groups first, so no resolver is needed ([[reverse-proxy-basics]]).
- **`/bare/`** mirrors to a location that passes to the shadow without `$request_uri`, to see what that sends.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -q '"app1"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 'http://example.test/orders?id=7' | jq -c '{app, path, query}'; curl -sS -m 10 'http://example.test/bare/orders?id=8' | jq -c '{app, path, query}'; curl -sS -m 10 -o /dev/null -w 'external /mirror: %{http_code}\n' http://example.test/mirror
{"app":"app1","path":"/orders","query":"id=7"}
{"app":"app1","path":"/bare/orders","query":"id=8"}
external /mirror: 404
```

The client only ever saw app1. What app2 received is in its log, `/var/lib/nlab/log/app2.log`:

```console runnable
$ i=0; until grep -q 'mirror-bare' /var/lib/nlab/log/app2.log || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; grep '"GET' /var/lib/nlab/log/app2.log
app2 127.0.0.1 - "GET / HTTP/1.1" 200 -
app2 127.0.0.1 - "GET /orders?id=7 HTTP/1.1" 200 -
app2 127.0.0.1 - "GET /mirror-bare?id=8 HTTP/1.1" 200 -
```
<!-- capture: the readiness request's copy first, then /orders?id=7 and /mirror-bare?id=8 -->

The copies run alongside the requests, so the loop first waits, ten seconds at most, for the last one to be logged.

- **`GET /`**: the loop that waited for the reload made a request too, and the first one the new workers served was mirrored like any other.
- **`GET /orders?id=7`**: an exact copy of the client's request line, thanks to `$request_uri`.
- **`GET /mirror-bare?id=8`**: without it, the shadow got the subrequest's own URI. In [`ngx_http_mirror_module.c`](https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_mirror_module.c) each subrequest is created for the mirror's URI with the original request's arguments, and given the original method; a `proxy_pass` without a URI passes that URI on. The path is lost, and the arguments survive only by accident.
- **`external /mirror: 404`**: nobody outside can call the mirror location.

The subrequest also carries the client's request headers, and the copy's `Host` is `$proxy_host`, here `shadow`. The source marks each copy "header only", and whatever the shadow answers goes nowhere.

## The shadow's failures stay with the shadow

Stop the shadow, and send another request:

```console runnable
$ nlab kill app2
app2 stopped

$ curl -sS -m 10 -o /dev/null -w '%{http_code} from %header{x-app}\n' 'http://example.test/orders?id=9'; i=0; until grep -q 'subrequest' /var/log/nginx/error.log || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; grep 'subrequest' /var/log/nginx/error.log | tail -n 1
200 from app1
2026/11/16 12:45:10 [error] 2301#2301: *12 connect() failed (111: Connection refused) while connecting to upstream, client: 127.0.0.1, server: example.test, request: "GET /orders?id=9 HTTP/1.1", subrequest: "/mirror", upstream: "http://127.0.0.1:8082/orders?id=9", host: "example.test"

$ nlab revive app2
app2 on http://127.0.0.1:8082
```
<!-- capture: app1 answers with 200; the error line names subrequest "/mirror" -->

- **The client got app1's 200**, as if nothing had happened. `%header{x-app}` in curl's `-w` prints one header of the answer, here labapp's `X-App`.
- **`subrequest: "/mirror"`** in the error line says which part failed: not the request, its copy. `connect() failed (111: Connection refused)` is the stopped app2, and `upstream:` shows the URI the copy was going to.

The shadow's own 500s and timeouts stay out of the client's answer the same way, and show up only in the error log, and in the access log if [`log_subrequest`](https://nginx.org/en/docs/http/ngx_http_core_module.html#log_subrequest) `on` logs the subrequests too (it is `off` by default).

## Bodies

[`mirror_request_body`](https://nginx.org/en/docs/http/ngx_http_mirror_module.html#mirror_request_body) is `on` by default: "Indicates whether the client request body is mirrored. When enabled, the client request body will be read prior to creating mirror subrequests. In this case, unbuffered client request body proxying set by the `proxy_request_buffering`, `fastcgi_request_buffering`, `scgi_request_buffering`, and `uwsgi_request_buffering` directives will be disabled." A body has to be read in full before it can be sent twice, so an upload location with [`proxy_request_buffering off`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_request_buffering) ([[buffering-timeouts-and-errors]]) quietly buffers again once it is mirrored.

The docs' second example mirrors to a log service that wants to know a request happened, not its body:

```nginx
location / {
    mirror /mirror;
    mirror_request_body off;
    proxy_pass http://backend;
}

location = /mirror {
    internal;
    proxy_pass http://log_backend;
    proxy_pass_request_body off;
    proxy_set_header Content-Length "";
    proxy_set_header X-Original-URI $request_uri;
}
```

- **`mirror_request_body off;`**: the copy is made at once, without waiting for the body.
- **`proxy_pass_request_body off;`**: [`proxy_pass_request_body`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass_request_body) "Indicates whether the original request body is passed to the proxied server."
- **`proxy_set_header Content-Length "";`**: the copy still carries the client's headers, and a `Content-Length` with no body behind it would leave the log service waiting for bytes that never come. An empty value removes the header.
- **`proxy_set_header X-Original-URI $request_uri;`**: the log service is sent `/mirror`, so the original URI travels in a header.

A log service of the lab's own, a server in nginx that logs what it receives and answers 204, and the two ways side by side:

```sh runnable
sudo tee /etc/nginx/conf.d/mirror.conf > /dev/null <<'EOF'
log_format sink '$request_method $request_uri length=$content_length original=$http_x_original_uri';

# the log service: it logs what it receives and answers 204
server {
    listen 127.0.0.1:8099;
    access_log /var/log/nginx/sink.log sink;
    return 204;
}

upstream prod {
    server 127.0.0.1:8081;
}

server {
    listen 80;
    server_name example.test;

    location /full/ {
        mirror /copy-full;
        proxy_pass http://prod/;
    }

    location = /copy-full {
        internal;
        proxy_pass http://127.0.0.1:8099$request_uri;
    }

    location /api/ {
        mirror /copy-log;
        mirror_request_body off;
        proxy_pass http://prod/;
    }

    location = /copy-log {
        internal;
        proxy_pass http://127.0.0.1:8099;
        proxy_pass_request_body off;
        proxy_set_header Content-Length "";
        proxy_set_header X-Original-URI $request_uri;
    }
}
EOF
```

- **`log_format sink`**: the method and URI the log service received, the `Content-Length` it was told (`$content_length`), and the `X-Original-URI` header.
- **`return 204;`** at server level answers every request with "No Content".
- **`--data-binary @$HOME/lab/body.bin`** sends the file's 1000 bytes as a `POST` body. The last loop waits for both copies to be logged, since they finish alongside the requests.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://127.0.0.1:8099/ 2>/dev/null | grep -qx 204 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; head -c 1000 /dev/zero > ~/lab/body.bin; for p in full api; do curl -sS -m 10 --data-binary @$HOME/lab/body.bin "http://example.test/$p/upload"; done; i=0; until [ "$(grep -c '^POST' /var/log/nginx/sink.log)" -ge 2 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; grep '^POST' /var/log/nginx/sink.log
{"bytes": 1000}
{"bytes": 1000}
POST /full/upload length=1000 original=-
POST /copy-log length=- original=/api/upload
```
<!-- capture: app1 got 1000 bytes both times; the sink saw length=1000 for /full/ and length=- with the original URI for /api/ -->

- **`{"bytes": 1000}`** twice: app1's `POST /upload` counted the body both times. Production is never short of a body.
- **`POST /full/upload length=1000`**: the default copy, with its body. The method is the client's, `POST`.
- **`POST /copy-log length=- original=/api/upload`**: the docs' way, no body and no length; the URI the client asked for is in the header.

## A slow shadow slows the next request

"Responses to mirror subrequests are ignored" is true of their content, not their timing. In [`ngx_http_request.c`](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.c), a request is not finished while a background subrequest of it runs: the client gets the whole answer at once, but the connection is handed back for keep-alive, and the request is logged, only when the last mirror is done. A shadow that takes two seconds:

```sh runnable
sudo tee /etc/nginx/conf.d/mirror.conf > /dev/null <<'EOF'
log_format mirror '$status rt=$request_time "$request"';

upstream prod {
    server 127.0.0.1:8081;
}

upstream shadow {
    server 127.0.0.1:8082;
}

server {
    listen 80;
    server_name example.test;
    access_log /var/log/nginx/mirror.log mirror;

    location / {
        mirror /slow-copy;
        proxy_pass http://prod;
    }

    location = /slow-copy {
        internal;
        proxy_pass http://shadow/slow?s=2;
    }
}
EOF
```

**`proxy_pass http://shadow/slow?s=2;`** sends every copy to labapp's `/slow?s=2`, which answers after two seconds. One curl with two URLs sends them one after the other on one connection; **`-o /dev/null`** twice, one for each URL, and **`%{url}`** names each in the `-w` line:

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://example.test/ready 2>/dev/null | grep -qx 200 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 20 -o /dev/null -o /dev/null -w '%{url} %{time_total} s\n' http://example.test/a http://example.test/b; grep '"GET /a ' /var/log/nginx/mirror.log
http://example.test/a 0.004 s
http://example.test/b 1.996 s
200 rt=2.003 "GET /a HTTP/1.1"
```
<!-- capture: /a at once, /b after about 2 s; the log line for /a with rt about 2 -->

- **The loop** waits until `/ready` answers 200: the last configuration had no `location /` and answered it 404, the new one passes it to app1.
- **`/a` in 4 milliseconds**: app1 answered, and nginx sent the answer at once.
- **`/b` after two seconds**: curl sent it on the same connection right away, and nginx did not read it until `/a`'s copy had finished. Every client on a keep-alive connection pays the shadow's time on its next request.
- **`rt=2.003`** for `/a`: `$request_time` includes the mirror, so a slow shadow also makes production look slow in the access log.

HTTP/2 clients are spared the wait (each request is a stream, and the source hands HTTP/2 streams straight back), but the log line still waits. The fix is to give the copy a deadline in its own location, short for connecting and for answering:

```sh runnable
sudo tee /etc/nginx/conf.d/mirror.conf > /dev/null <<'EOF'
log_format mirror '$status rt=$request_time "$request"';

upstream prod {
    server 127.0.0.1:8081;
}

upstream shadow {
    server 127.0.0.1:8082;
}

server {
    listen 80;
    server_name example.test;
    access_log /var/log/nginx/mirror.log mirror;

    location = /ready {
        return 204;
    }

    location / {
        mirror /slow-copy;
        proxy_pass http://prod;
    }

    location = /slow-copy {
        internal;
        proxy_pass http://shadow/slow?s=2;
        proxy_connect_timeout 500ms;
        proxy_read_timeout 500ms;
    }
}
EOF
```

- **`proxy_connect_timeout 500ms;`** and **`proxy_read_timeout 500ms;`** in the mirror location: half a second to connect to the shadow, half a second for its answer to start.
- **`location = /ready`** answers 204 from nginx itself, so the wait below can tell the new configuration from the last one.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://example.test/ready 2>/dev/null | grep -qx 204 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 20 -o /dev/null -o /dev/null -w '%{url} %{time_total} s\n' http://example.test/a http://example.test/b; i=0; until grep -q 'subrequest: "/slow-copy"' /var/log/nginx/error.log || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; grep 'subrequest' /var/log/nginx/error.log | tail -n 1
http://example.test/a 0.003 s
http://example.test/b 0.498 s
2026/11/16 12:47:31 [error] 2380#2380: *58 upstream timed out (110: Connection timed out) while reading response header from upstream, client: 127.0.0.1, server: example.test, request: "GET /a HTTP/1.1", subrequest: "/slow-copy", upstream: "http://127.0.0.1:8082/slow?s=2", host: "example.test"
```
<!-- capture: /b after about 0.5 s; a timed-out line for subrequest "/slow-copy" -->

- **`/b` after half a second**: the copy gave up, and the connection moved on.
- **`upstream timed out ... while reading response header from upstream`**, for **`subrequest: "/slow-copy"`**: the shadow was too slow, and only the shadow paid. The connect timeout matters as much: a shadow that drops packets would otherwise hold each client for the 60-second default.

```console runnable
$ sudo rm /etc/nginx/conf.d/mirror.conf; sudo nginx -s reload
```

## Using it well

- **A copy is a real request.** A mirrored `POST /orders` is an order on the shadow too: the shadow must not write to production's database, send mail or charge cards.
- **The shadow gets all of the traffic.** `mirror` takes a fixed URI, with no percentage; to copy a share, decide in the mirror location and `return 204;` for the rest, or give the shadow the capacity.
- **Inheritance replaces, it does not add.** A location with its own `mirror` lines drops the ones from `server` level, as with every directive that can repeat ([[the-configuration-language]]); `mirror off;` cancels the inherited ones.
- **Mirrors run after access checks.** The module works in the precontent phase, after `allow`, `deny` and authentication, so a refused request is never copied.
- **Bound every mirror** with `proxy_connect_timeout` and `proxy_read_timeout` in its location.

```mistakes
- **`proxy_pass http://shadow;` in the mirror location.** The shadow gets `/mirror?args` for every request; use `proxy_pass http://shadow$request_uri;`.
- **Forgetting `internal` on the mirror location.** Anyone can then send requests straight to the shadow through it.
- **`mirror_request_body off` without `proxy_pass_request_body off` and `Content-Length ""`.** The copy announces a body it never sends, and the shadow waits for it.
- **Mirroring uploads that were meant to stream.** `mirror_request_body on`, the default, turns `proxy_request_buffering off` off.
- **A shadow with no timeouts.** Its slowness becomes the client's next request's slowness and production's `$request_time`.
- **Mirroring writes to a shadow that shares production's data.** Every write happens twice.
```

## Practice

```quiz
id: mr-what
question: "What does the client receive when a request is mirrored?"
options:
  - "Both answers, production's first"
  - text: "Only the answer of the main request; the mirror's answer is ignored"
    correct: true
  - "The faster of the two answers"
  - "The mirror's answer if production fails"
explain: "Responses to mirror subrequests are ignored, and so are their failures."
```

```quiz
id: mr-uri
question: "`mirror /m;` and `location = /m { internal; proxy_pass http://shadow; }`. The client asks for `/cart?item=3`. What does the shadow receive?"
options:
  - "`/cart?item=3`"
  - text: "`/m?item=3`"
    correct: true
  - "`/m`"
  - "Nothing"
explain: "The subrequest is for the mirror's URI with the original arguments; $request_uri restores the client's URI."
```

```quiz
id: mr-body
question: "What does `mirror_request_body on`, the default, do to a location with `proxy_request_buffering off`?"
options:
  - "Nothing"
  - text: "The body is read in full before the mirrors are created, so unbuffered request body proxying is disabled"
    correct: true
  - "The copy is sent without a body"
  - "nginx refuses the configuration"
explain: "A body has to be complete before it can be sent twice."
```

```quiz
id: mr-slow
question: "A shadow answers after 3 seconds. A client sends two requests on one keep-alive connection. When does the second one get its answer?"
options:
  - "At once: mirrors run in the background"
  - text: "After about 3 seconds: nginx reads the next request only when the first one's mirror is done"
    correct: true
  - "Never, the connection is closed"
  - "After 60 seconds"
explain: "Bound the mirror location with proxy_connect_timeout and proxy_read_timeout."
```

```quiz
id: mr-log
question: "Why can `$request_time` in the access log grow when only the shadow is slow?"
options:
  - "The client waits for the shadow"
  - text: "The main request is finished and logged only when its mirror subrequests are done"
    correct: true
  - "nginx logs the shadow's time instead"
  - "It cannot"
explain: "The client already had its answer; the log line waited."
```

```task
id: mr-shadow
title: "A shadow for the shop"
goal: |
  Write `/etc/nginx/conf.d/shop.conf` with a server for `shop.example.test` on port 80 that passes every request to app1 (`127.0.0.1:8081`) and sends a copy of each to app2 (`127.0.0.1:8082`) with the client's own URI and query string. Clients only ever get app1's answers. Reload. app2's log is `/var/lib/nlab/log/app2.log`.
hints:
  - "`mirror /shadow;` in `location /`, and a `location = /shadow` with `internal;`."
  - "In the mirror location, `proxy_pass http://127.0.0.1:8082$request_uri;` keeps the URI; an IP address in a variable `proxy_pass` needs no resolver."
setup: |
  nlab backends 2 > /dev/null
checks:
  - name: "The client gets app1's answer"
    run: |
      curl -sS -m 10 -o /dev/null -w '%header{x-app}' 'http://shop.example.test/cart?item=42' 2>&1
    expect: app1
    within: 30
  - name: "app2 receives GET /cart?item=42"
    run: |
      curl -sS -m 10 -o /dev/null 'http://shop.example.test/cart?item=42' 2>&1; i=0; until grep -q '"GET /cart?item=42 ' /var/lib/nlab/log/app2.log 2>/dev/null || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; grep -q '"GET /cart?item=42 ' /var/lib/nlab/log/app2.log && echo "copied with its URI" || grep '"GET' /var/lib/nlab/log/app2.log | tail -n 1
    expect: "copied with its URI"
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;

      location / {
          mirror /shadow;
          proxy_pass http://127.0.0.1:8081;
      }

      location = /shadow {
          internal;
          proxy_pass http://127.0.0.1:8082$request_uri;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: mr-bounded
title: "Keep the slow shadow, lose the wait"
goal: |
  The setup wrote `/etc/nginx/conf.d/www.conf`: `www.example.test` passes requests to app1 and mirrors each to app2's `/slow?s=3`, which answers after 3 seconds, so every client's next request on a connection waits 3 seconds. Rewrite it so that the copies still go to app2, but nginx gives up on a copy after 1 second, both for connecting and for the answer. Reload.
hints:
  - "The copies' location is `location = /copy`; the timeouts go there, not in `location /`."
  - "`proxy_connect_timeout 1s;` and `proxy_read_timeout 1s;`"
setup: |
  nlab backends 2 > /dev/null
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;

      location / {
          mirror /copy;
          proxy_pass http://127.0.0.1:8081;
      }

      location = /copy {
          internal;
          proxy_pass http://127.0.0.1:8082/slow?s=3;
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: "The second of two requests on one connection waits no more than about a second"
    run: |
      t=$(curl -sS -m 20 -o /dev/null -o /dev/null -w '%{time_total}\n' http://www.example.test/a http://www.example.test/b 2>/dev/null | tail -n 1); awk -v t="$t" 'BEGIN { print ((t != "" && t < 1.6) ? "quick" : "waited " t " s") }'
    expect: quick
    within: 30
  - name: "app2 still receives the copies"
    run: |
      f=/var/lib/nlab/log/app2.log; b=$(grep -c '"GET /slow?s=3 ' $f 2>/dev/null); curl -sS -m 10 -o /dev/null http://www.example.test/c 2>&1; i=0; until [ "$(grep -c '"GET /slow?s=3 ' $f 2>/dev/null)" -gt "${b:-0}" ] || [ $i -ge 24 ]; do i=$((i+1)); sleep 0.25; done; [ "$(grep -c '"GET /slow?s=3 ' $f 2>/dev/null)" -gt "${b:-0}" ] && echo "copied" || echo "no new copy reached app2"
    expect: copied
solution: |
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;

      location / {
          mirror /copy;
          proxy_pass http://127.0.0.1:8081;
      }

      location = /copy {
          internal;
          proxy_pass http://127.0.0.1:8082/slow?s=3;
          proxy_connect_timeout 1s;
          proxy_read_timeout 1s;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
