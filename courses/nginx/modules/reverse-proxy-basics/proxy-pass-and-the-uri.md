---
id: proxy-pass-and-the-uri
title: "proxy_pass and the URI rule"
summary: "proxy_pass hands a request to another server and its answer back to the client. The one line has a rule that decides the URI the back end receives: with no URI part in the address, the URI goes as the client sent it; with one, even a single slash, the part the location matched is replaced and the rest is sent normalized. Watch the back end's request line while slashes move, see why `location /api` with `proxy_pass .../` sends `//users`, and see where nginx refuses a URI part: regex and named locations, `if` and `limit_except`."
minutes: 40
objectives:
  - "Proxy a location with `proxy_pass` and read what the back end received, in its JSON echo and in its log"
  - "Name the forms of the address: `http` or `https`, a host and port, a `unix:` socket, a name, an upstream group"
  - "Predict the URI the back end gets without a URI part: the client's own, `..` and `%20` and all"
  - "Predict it with a URI part: the matched prefix replaced, the rest normalized and escaped again"
  - "Spot the slash mistakes that send `//users`, `/ary` and `/v2users`"
  - "Know where a URI part is refused (regex and named locations, `if`, `limit_except`) and change the URI there with `rewrite ... break`"
sources:
  - title: "nginx: Module ngx_http_proxy_module"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
  - title: "nginx: proxy_pass"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass
  - title: "nginx: location (the normalized URI)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#location
  - title: "nginx: rewrite"
    url: https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#rewrite
  - title: "nginx source: src/http/modules/ngx_http_proxy_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_proxy_module.c
  - title: "Apache httpd: ProxyPass (the same trailing slash rule)"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy.html#proxypass
---

## The first proxy

Most modules so far answered from nginx itself: files, `return`, error pages. A few used `proxy_pass` in passing and pointed here; this module takes it apart. From here on nginx stands in front of an **application** and passes requests to it. That is what a **reverse proxy** is: the client talks to nginx as if it were the site, nginx opens its own connection to the application, the **back end** (also called the **upstream** or the **origin**), sends it a request, and passes the answer back. The client never sees the back end.

The lab's back end is `labapp`. Start one copy, and ask it something directly first:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081

$ curl -sS -m 10 'http://127.0.0.1:8081/hello?x=1' | jq .
{
  "app": "app1",
  "port": 8081,
  "method": "GET",
  "path": "/hello",
  "query": "x=1",
  "headers": {
    "Host": "127.0.0.1:8081",
    "User-Agent": "curl/8.18.0",
    "Accept": "*/*"
  },
  "client": "127.0.0.1:41630"
}
```
<!-- capture: the JSON fields; curl's version and the client port vary -->

- **`nlab backends 1`** starts `app1`, one copy of labapp on 127.0.0.1:8081, waits until it answers, and prints where it is. It stops at the next reset.
- **`jq .`** pretty-prints the JSON labapp sends on one line.
- **`app`** and **`port`**: which copy answered. With several copies ([[upstreams-and-load-balancing]]) this tells them apart.
- **`method`**, **`path`** and **`query`**: the request line labapp received, the query raw, as it came.
- **`headers`**: every request header it received, in order. Here, curl's three.
- **`client`**: the address and port of whoever connected to labapp, here curl.

Now put nginx in front:

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test;

    location / {
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 'http://example.test/hello?x=1' | jq .
{
  "app": "app1",
  "port": 8081,
  "method": "GET",
  "path": "/hello",
  "query": "x=1",
  "headers": {
    "Host": "127.0.0.1:8081",
    "User-Agent": "curl/8.18.0",
    "Accept": "*/*"
  },
  "client": "127.0.0.1:41644"
}
```
<!-- capture: the same fields through nginx; Host is still 127.0.0.1:8081, not example.test -->

The loop before the request waits, a quarter second at a time and ten seconds at most, until the new workers answer, since a reload returns at once ([[installing-and-running]]). The answer looks the same, and that is the point: labapp cannot tell that nginx is there, apart from two things.

- **`Host: 127.0.0.1:8081`**: curl asked for `example.test`, but nginx sent the host and port written in `proxy_pass`. Lesson three is about choosing it.
- **`client`**: now nginx's own end of the connection it opened to labapp. Its port changes with each new connection, which this module's last lesson uses to see connections being reused.

labapp also writes each request line it receives to a log of its own, which shows the URI exactly, byte for byte:

```console runnable
$ tail -n 1 /var/lib/nlab/log/app1.log
app1 127.0.0.1 - "GET /hello?x=1 HTTP/1.1" 200 -
```
<!-- capture: the last request line labapp logged -->

The fields are the copy's name, the client's address, a `-`, the **request line** in quotes (method, request target, protocol version), the status, and a `-` where a size would be. `HTTP/1.1` is the version nginx spoke to labapp: since 1.29.7 that is the default, where older nginx spoke HTTP/1.0 to back ends (the last lesson). The rest of this lesson reads this line.

## proxy_pass

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_pass URL;` | none | `location`, `if` in `location`, `limit_except` |

[`proxy_pass`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass) "Sets the protocol and address of a proxied server and an optional URI to which a location should be mapped." It belongs to a location, never to a server: every proxied request is in some location. The address takes several forms:

| Form | Example | Notes |
| --- | --- | --- |
| A host and port | `proxy_pass http://127.0.0.1:8081;` | Without a port, 80 for `http` and 443 for `https` |
| HTTPS | `proxy_pass https://127.0.0.1:8443;` | nginx is a TLS client; verifying the back end is [[mutual-tls-and-upstream-tls]] |
| A UNIX-domain socket | `proxy_pass http://unix:/run/app.sock:/uri/;` | The path between `unix:` and a colon; the URI after it |
| A name | `proxy_pass http://api.example.test:8081;` | Resolved once, at start-up and on reload, from `/etc/hosts` and DNS. "If a domain name resolves to several addresses, all of them will be used in a round-robin fashion." |
| A server group | `proxy_pass http://app;` | An `upstream app { ... }` block, [[upstreams-and-load-balancing]] |
| With variables | `proxy_pass http://$backend;` | Evaluated per request, the next lesson |

The protocol is only ever `http` or `https`. Other protocols have their own directives, `fastcgi_pass`, `uwsgi_pass`, `scgi_pass` ([[fastcgi-uwsgi-and-scgi]]) and `grpc_pass` ([[grpc-and-http2-backends]]), and they share most of what this module teaches.

What happens between nginx reading the answer and sending it, buffering, timeouts and the 502 and 504 errors, is [[buffering-timeouts-and-errors]]. This module is about the request nginx sends and the headers it rewrites.

## The URI rule

The `URL` in `proxy_pass` may end in a **URI part**: everything after the host and port, starting with the first `/`. `http://127.0.0.1:8081` has none; `http://127.0.0.1:8081/` has one, a single slash, and that slash changes what the back end gets. The rule, from the docs:

- "If the `proxy_pass` directive is specified **with a URI**, then when a request is passed to the server, the part of a normalized request URI matching the location is replaced by a URI specified in the directive."
- "If `proxy_pass` is specified **without a URI**, the request URI is passed to the server in the same form as sent by a client when the original request is processed, or the full normalized request URI is passed when processing the changed URI."

Several locations, one for each case:

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test;

    location /raw/ {
        proxy_pass http://127.0.0.1:8081;
    }
    location /strip/ {
        proxy_pass http://127.0.0.1:8081/;
    }
    location /v2/ {
        proxy_pass http://127.0.0.1:8081/api/v2/;
    }
    location /noslash {
        proxy_pass http://127.0.0.1:8081/;
    }
    location /glued/ {
        proxy_pass http://127.0.0.1:8081/app;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/strip/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /raw/users /strip/users /v2/users /noslash/users /noslashed /glued/users; do curl -sS -m 10 -o /dev/null "http://example.test$p?id=7"; printf '%-15s %s\n' "$p" "$(tail -n 1 /var/lib/nlab/log/app1.log | cut -d'"' -f2)"; done
/raw/users      GET /raw/users?id=7 HTTP/1.1
/strip/users    GET /users?id=7 HTTP/1.1
/v2/users       GET /api/v2/users?id=7 HTTP/1.1
/noslash/users  GET //users?id=7 HTTP/1.1
/noslashed      GET /ed?id=7 HTTP/1.1
/glued/users    GET /appusers?id=7 HTTP/1.1
```
<!-- capture: the six request lines app1 received -->

The loop asks for each path with `?id=7`, throws the body away with `-o /dev/null`, and prints the path beside the request line labapp logged, cut out from between the quotes with `cut -d'"' -f2`.

- **`/raw/`**, no URI part: the URI went through untouched, prefix included.
- **`/strip/`**, URI part `/`: the matched `/strip/` was replaced with `/`. This is how an application that lives at `/` is mounted under a prefix.
- **`/v2/`**, URI part `/api/v2/`: `/v2/` replaced with `/api/v2/`. The prefix can be renamed, not only removed.
- **`/noslash`** with `proxy_pass .../`: the location matched `/noslash`, without its slash, and that was replaced with `/`, leaving the request's own `/users`: **`//users`**. Many applications treat `//users` as a different path, or as a host name (labapp's own URL parser reads `//users` as one, which is why this lesson reads its log and not its JSON).
- **`/noslashed`** also matches the prefix `/noslash`, and became **`/ed`**: a location without a trailing slash catches every path that starts with the same letters.
- **`/glued/`** with `proxy_pass .../app`: `/glued/` replaced with `/app`, and no slash between them: **`/appusers`**.

In every case the query string `?id=7` was added back after the new path. The two rules of thumb fall out of the table:

- **Slash for slash.** If the location ends with `/`, so does the URI part, and the other way round. Apache httpd's `ProxyPass` has the same rule in its docs: "If the first argument ends with a trailing /, the second argument should also end with a trailing /, and vice versa."
- **No URI part unless the path must change.** Without one, the back end gets exactly what the client asked for.

```tip The same rule elsewhere
The part replaced is always what the location matched. In `location = /status { proxy_pass http://127.0.0.1:8081/health; }`, an exact location, `/status` becomes `/health`, and in `location / { proxy_pass http://127.0.0.1:8081/; }` the `/` is replaced with `/`, which looks like nothing at all, but switches nginx from the client's URI to the normalized one, as the next section shows.
```

## The raw URI and the normalized one

"The same form as sent by a client" and "a normalized request URI" are two different strings. To match a location, nginx first **normalizes** the URI ([[servers-and-locations]]): it decodes `%XX` escapes, resolves `.` and `..`, and merges repeated slashes. Without a URI part nginx sends the client's original string, the one in `$request_uri`; with one, it builds the new URI from the normalized string and escapes what needs escaping again.

```console runnable
$ for p in '/raw/a/../b%20c' '/strip/a/../b%20c' '/raw/a%2Fb' '/strip/a%2Fb'; do curl -sS -m 10 -o /dev/null --path-as-is "http://example.test$p"; printf '%-19s %s\n' "$p" "$(tail -n 1 /var/lib/nlab/log/app1.log | cut -d'"' -f2)"; done
/raw/a/../b%20c     GET /raw/a/../b%20c HTTP/1.1
/strip/a/../b%20c   GET /b%20c HTTP/1.1
/raw/a%2Fb          GET /raw/a%2Fb HTTP/1.1
/strip/a%2Fb        GET /a/b HTTP/1.1
```
<!-- capture: the raw forms through /raw/, the normalized ones through /strip/; check %2F becomes a real slash -->

**`--path-as-is`** stops curl from resolving `/../` itself, as it otherwise would, so nginx gets the path as typed.

- **`/raw/a/../b%20c`** reached labapp unchanged. nginx used the normalized form, `/raw/b c`, only to choose the location.
- **`/strip/a/../b%20c`**: normalized to `/strip/b c`, the prefix replaced, and the space escaped again: `/b%20c`. The `a/..` is gone.
- **`/raw/a%2Fb`**: the client's encoded slash went through as `%2F`.
- **`/strip/a%2Fb`**: normalization decoded `%2F` into a real `/`, and a `/` is not escaped again, so the back end got **two** path segments, `/a/b`, where the client sent one. An application that puts names containing slashes into its paths, a repository called `group/project` sent as `group%2Fproject`, breaks behind a URI part.

So the choice is also a security one. Without a URI part the back end must do its own normalizing, and may disagree with nginx about what `..` means: nginx chose the location from `/raw/b c`, but the application sees `/raw/a/../b%20c`. With one, the back end gets nginx's view, and loses the client's exact bytes. [[hardening-nginx]] has the classic misconfigurations that come from this gap.

## Where nginx cannot replace a prefix

"In some cases, the part of a request URI to be replaced cannot be determined": a regex location has no fixed prefix, and a named location (`@name`) matches no URI at all. nginx refuses a URI part there, and in `if` and `limit_except` blocks too:

```sh runnable
sudo tee /etc/nginx/conf.d/users.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name api.example.test;
    location ~ ^/u/(\d+)$ {
        proxy_pass http://127.0.0.1:8081/users/;
    }
}
EOF
```

```console runnable
$ sudo nginx -t
nginx: [emerg] "proxy_pass" cannot have URI part in location given by regular expression, or inside named location, or inside "if" statement, or inside "limit_except" block in /etc/nginx/conf.d/users.conf:5
nginx: configuration file /etc/nginx/nginx.conf test failed
```
<!-- capture: the emerg message and line 5 -->

`nginx -t` failed, so nothing was reloaded and the running configuration is the one from before. Without the URI part the regex location is valid, and passes the client's URI as it is. To change the URI there, change it before `proxy_pass` runs, with `rewrite` and its `break` flag ([[rewrites-and-redirects]]): "When the URI is changed inside a proxied location using the rewrite directive, and this same configuration will be used to process a request (`break`) ... the URI specified in the directive is ignored and the full changed request URI is passed to the server."

```sh runnable
sudo tee /etc/nginx/conf.d/users.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name api.example.test;
    location ~ ^/u/(\d+)$ {
        rewrite ^/u/(\d+)$ /users/$1 break;
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/u/1 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null 'http://api.example.test/u/42?fields=name'; tail -n 1 /var/lib/nlab/log/app1.log | cut -d'"' -f2; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://api.example.test/u/abc
GET /users/42?fields=name HTTP/1.1
404
```
<!-- capture: /users/42 with the query kept; /u/abc is a 404 from nginx -->

- **`rewrite ^/u/(\d+)$ /users/$1 break;`** changes the URI to `/users/42`; `break` stops the rewrite module there and keeps the request in this location, so `proxy_pass` sends the changed URI. `rewrite` adds the original query string back by itself, so `?fields=name` arrived.
- **`/u/abc`** matched no location: there is no `location /` in this server, so nginx looked for a file under its compiled-in root and answered 404 itself. Nothing reached labapp.

The same goes for a named location such as `location @app { proxy_pass http://127.0.0.1:8081; }`, the fallback of `try_files` in [[serving-static-content]]: it passes the URI as it stands after the redirect, "the full normalized request URI ... when processing the changed URI". A regex location can also put its captures into the address itself, `proxy_pass http://127.0.0.1:8081/users/$1;`, which is legal because the address then contains a variable. That changes the rule again, and is the next lesson.

```console runnable
$ sudo rm /etc/nginx/conf.d/app.conf /etc/nginx/conf.d/users.conf; sudo nginx -s reload
```

```mistakes
- **`location /api` with `proxy_pass http://app/`.** The back end gets `//users`, and `/apiary` is caught too. Slash for slash.
- **`proxy_pass http://app/v2` under `location /x/`.** No slash between: `/v2users`.
- **Adding a trailing `/` to `proxy_pass` "to be safe".** It switches to the normalized URI: `%2F` becomes `/`, and `..` is resolved by nginx.
- **A URI part in a regex or named location.** `nginx -t` refuses it; rewrite with `break`, or use variables.
- **Expecting `rewrite ... last` to keep the request in the location.** `last` starts the location search again; `break` stays.
- **Reading the back end's parsed path.** A framework may tidy `//x` or decode `%2F` itself; its raw request line is the truth.
```

## Practice

```quiz
id: pu-none
question: "`location /docs/ { proxy_pass http://127.0.0.1:8081; }`. The client asks for `/docs/intro?lang=en`. What does the back end receive?"
options:
  - text: "`/docs/intro?lang=en`"
    correct: true
  - "`/intro?lang=en`"
  - "`/docs/intro`"
  - "`/intro`"
explain: "No URI part in the address: the client's URI is passed as it was sent."
```

```quiz
id: pu-strip
question: "`location /docs/ { proxy_pass http://127.0.0.1:8081/; }`. The client asks for `/docs/intro?lang=en`. What does the back end receive?"
options:
  - "`/docs/intro?lang=en`"
  - text: "`/intro?lang=en`"
    correct: true
  - "`//intro?lang=en`"
  - "`/intro`, without the query"
explain: "The matched `/docs/` is replaced with `/`, and the query string is added back."
```

```quiz
id: pu-double
question: "`location /docs { proxy_pass http://127.0.0.1:8081/; }`. What reaches the back end for `/docs/intro` and for `/docsearch`?"
options:
  - "`/intro` and `/docsearch`"
  - text: "`//intro` and `/earch`"
    correct: true
  - "`/intro` and `/earch`"
  - "`nginx -t` refuses the mismatch"
explain: "The location matched `/docs`, without a slash, and that is what is replaced; it also matches every path starting with `/docs`."
```

```quiz
id: pu-normalized
question: "Which of these reach the back end in the normalized form, with `..` resolved and `%2F` decoded? Choose all that apply."
options:
  - text: "`location /a/ { proxy_pass http://b/; }`"
    correct: true
  - text: "`location /a/ { proxy_pass http://b/x/; }`"
    correct: true
  - "`location /a/ { proxy_pass http://b; }`"
  - "`location ~ ^/a/ { proxy_pass http://b; }`"
explain: "A URI part, even a single `/`, builds the new URI from the normalized one; without one, the client's string is sent."
```

```quiz
id: pu-regex
question: "Why does nginx refuse `location ~ ^/u/ { proxy_pass http://b/users/; }`?"
options:
  - "Regex locations cannot proxy at all"
  - text: "A regex has no fixed prefix, so nginx cannot tell which part of the URI to replace"
    correct: true
  - "The address must not end with a slash"
  - "`~` locations need `proxy_redirect`"
explain: "Pass the URI unchanged, change it first with `rewrite ... break`, or build the address from captures and variables."
```

```quiz
id: pu-break
question: "In a proxied location, `rewrite ^/old/(.*)$ /new/$1 break;` comes before `proxy_pass http://127.0.0.1:8081/ignored/;`. What does a request for `/old/x` send?"
options:
  - "`/ignored/x`"
  - text: "`/new/x`: after a rewrite with break, the URI part in the directive is ignored"
    correct: true
  - "`/old/x`"
  - "`/ignored/new/x`"
explain: "The docs: the URI specified in the directive is ignored and the full changed request URI is passed to the server."
```

```task
id: pu-mount
title: The shop under three prefixes
goal: |
  `app1` runs on 127.0.0.1:8081 (the setup starts it). Write `/etc/nginx/conf.d/shop.conf`, a server for `shop.example.test` on port 80, so that:

  - `/store/...` reaches app1 with `/store` removed: `/store/cart?id=3` arrives as `/cart?id=3`;
  - `/api/...` reaches app1 under `/v1/`: `/api/orders?page=2` arrives as `/v1/orders?page=2`;
  - every other path reaches app1 exactly as the client sent it: `/apiary` arrives as `/apiary`, and `/a%2Fb` as `/a%2Fb`.

  Reload. labapp logs each request line it receives in `/var/lib/nlab/log/app1.log`.
setup: |
  nlab backends 1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/shop.conf
  sudo nginx -s reload
hints:
  - "One location per prefix, each with a trailing slash, and `location /` for the rest."
  - "Slash for slash: `location /store/` with `proxy_pass http://127.0.0.1:8081/;`."
  - "The catch-all must have no URI part, or `%2F` is decoded."
checks:
  - name: /store/cart?id=3 arrives as /cart?id=3
    run: |
      curl -sS -m 10 -o /dev/null 'http://shop.example.test/store/cart?id=3' 2>&1; tail -n 1 /var/lib/nlab/log/app1.log | cut -d'"' -f2 | cut -d' ' -f1,2
    expect: GET /cart?id=3
    within: 30
  - name: /api/orders?page=2 arrives as /v1/orders?page=2
    run: |
      curl -sS -m 10 -o /dev/null 'http://shop.example.test/api/orders?page=2' 2>&1; tail -n 1 /var/lib/nlab/log/app1.log | cut -d'"' -f2 | cut -d' ' -f1,2
    expect: GET /v1/orders?page=2
  - name: /apiary is not taken for /api/
    run: |
      curl -sS -m 10 -o /dev/null 'http://shop.example.test/apiary' 2>&1; tail -n 1 /var/lib/nlab/log/app1.log | cut -d'"' -f2 | cut -d' ' -f1,2
    expect: GET /apiary
  - name: other paths keep the client's bytes
    run: |
      curl -sS -m 10 -o /dev/null --path-as-is 'http://shop.example.test/a%2Fb' 2>&1; tail -n 1 /var/lib/nlab/log/app1.log | cut -d'"' -f2 | cut -d' ' -f1,2
    expect: GET /a%2Fb
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;

      location /store/ {
          proxy_pass http://127.0.0.1:8081/;
      }
      location /api/ {
          proxy_pass http://127.0.0.1:8081/v1/;
      }
      location / {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: pu-numbered
title: Numbered users from a regex
goal: |
  `app1` runs on 127.0.0.1:8081. Write `/etc/nginx/conf.d/users.conf`, a server for `api.example.test` on port 80 whose only location is the regex location `~ ^/u/(\d+)$`. A request for `/u/42?fields=name` must reach app1 as `/users/42?fields=name`, with the query string kept, and `/u/abc` must not reach app1 at all. Reload.
setup: |
  nlab backends 1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/users.conf
  sudo nginx -s reload
hints:
  - "A URI part in `proxy_pass` is refused here."
  - "`rewrite ^/u/(\\d+)$ /users/$1 break;` before a `proxy_pass` with no URI part."
checks:
  - name: /u/42?fields=name arrives as /users/42?fields=name
    run: |
      curl -sS -m 10 -o /dev/null 'http://api.example.test/u/42?fields=name' 2>&1; tail -n 1 /var/lib/nlab/log/app1.log | cut -d'"' -f2 | cut -d' ' -f1,2
    expect: GET /users/42?fields=name
    within: 30
  - name: /u/abc is answered by nginx with 404
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code} ' http://api.example.test/u/abc 2>&1; curl -sS -m 10 -D - -o /dev/null http://api.example.test/u/abc 2>&1 | tr -d '\r' | grep -ci '^x-app:'
    expect: "404 0"
solution: |
  sudo tee /etc/nginx/conf.d/users.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;
      location ~ ^/u/(\d+)$ {
          rewrite ^/u/(\d+)$ /users/$1 break;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
