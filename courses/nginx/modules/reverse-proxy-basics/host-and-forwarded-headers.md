---
id: host-and-forwarded-headers
title: "Host and the X-Forwarded headers"
summary: "The request nginx sends is not the client's: Host is replaced by the address in proxy_pass, the headers about the client's connection are dropped, and nothing says who the client was. proxy_set_header fixes all three. Choose the Host from $proxy_host, $host, $http_host and $host:$proxy_port, send X-Real-IP and the X-Forwarded headers and know which a client can forge, remove a header with an empty value, keep the list when a location adds one, and change the method, the body and the headers passed with proxy_method, proxy_set_body, proxy_pass_request_headers and proxy_pass_request_body."
minutes: 40
objectives:
  - "Read the request nginx sends by default: `Host: $proxy_host`, no `Connection`, no hop-by-hop headers, the rest of the client's headers"
  - "Set and add request headers with `proxy_set_header`, and remove one with an empty value"
  - "Choose `Host` from `$proxy_host`, `$host`, `$http_host` and `$host:$proxy_port`, and know the risk of passing a client's Host"
  - "Send `X-Real-IP`, `X-Forwarded-For` with `$proxy_add_x_forwarded_for`, `X-Forwarded-Proto`, `-Host` and `-Port`, and say which values a client can forge"
  - "Keep the header list in a location that adds its own, with a snippet"
  - "Change the request with `proxy_method`, `proxy_set_body`, `proxy_pass_request_headers` and `proxy_pass_request_body`, and know the `proxy_headers_hash_*` pair"
sources:
  - title: "nginx: proxy_set_header"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_set_header
  - title: "nginx: proxy_method"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_method
  - title: "nginx: proxy_set_body"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_set_body
  - title: "nginx: proxy_pass_request_headers"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass_request_headers
  - title: "nginx: proxy_pass_request_body"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass_request_body
  - title: "nginx: proxy_headers_hash_max_size"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_headers_hash_max_size
  - title: "nginx: proxy_headers_hash_bucket_size"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_headers_hash_bucket_size
  - title: "nginx: embedded variables of ngx_http_proxy_module"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#variables
  - title: "nginx: $host and the core variables"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#var_host
  - title: "nginx: CHANGES (1.29.7: the Connection header is not sent by default)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: the default request headers in ngx_http_proxy_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_proxy_module.c
  - title: "RFC 9110: Connection and hop-by-hop fields (section 7.6.1)"
    url: https://www.rfc-editor.org/rfc/rfc9110.html#section-7.6.1
  - title: "RFC 7239: the Forwarded HTTP extension"
    url: https://www.rfc-editor.org/rfc/rfc7239.html
resources:
  - title: "Caddy: reverse_proxy headers (Host passed through by default)"
    url: https://caddyserver.com/docs/caddyfile/directives/reverse_proxy#headers
    kind: docs
    note: The opposite default to nginx's, in one paragraph.
---

## What nginx sends by default

Start the back end and a plain proxy, and send a request with a few extra headers:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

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

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -H 'Connection: keep-alive' -H 'Keep-Alive: timeout=5' -H 'Upgrade: websocket' -H 'TE: trailers' -H 'X-Trace: 7' http://example.test/ | jq .headers
{
  "Host": "127.0.0.1:8081",
  "User-Agent": "curl/8.18.0",
  "Accept": "*/*",
  "X-Trace": "7"
}
```
<!-- capture: Host from proxy_pass, no Connection, Keep-Alive, Upgrade or TE, and X-Trace passed -->

Three things happened to the client's headers:

- **`Host`** was replaced by `127.0.0.1:8081`, the host and port of the `proxy_pass` address, the value of `$proxy_host`. The docs: "By default, the header fields "Host" and "Connection" from the original request are not passed to the proxied server."
- **`Connection`, `Keep-Alive`, `Upgrade` and `TE`** were dropped. They are **hop-by-hop** headers: they describe one connection, the client's to nginx, and mean nothing on nginx's own connection to the back end ([RFC 9110, section 7.6.1](https://www.rfc-editor.org/rfc/rfc9110.html#section-7.6.1)). The source has a table of request headers nginx sets by default, and these are in it with empty values, which means "do not send": `Host`, `Connection`, `Proxy-Connection`, `Keep-Alive`, `TE`, `Expect` and `Upgrade`, plus `Content-Length` and `Transfer-Encoding`, which nginx writes itself for whatever body it sends.
- **`X-Trace`** and every other header passed as it was. nginx sends the client's headers unless told not to.

No `Connection` header at all: since 1.29.7 "the "Connection" proxy header is not sent by default anymore". The docs page still prints the old default, `proxy_set_header Connection close;`, under [`proxy_set_header`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_set_header), from before that change; the request above is what 1.31.8 does. The last lesson is about the connection itself. And nothing in the request says who the client was, or that it asked for `example.test`.

## proxy_set_header

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_set_header field value;` | `proxy_set_header Host $proxy_host;` (and, before 1.29.7, `Connection close`) | `http`, `server`, `location` |

"Allows redefining or appending fields to the request header passed to the proxied server. The value can contain text, variables, and their combinations." One field per line. A field the client also sent is replaced, not duplicated: nginx leaves out the client's header of any name it sets itself. "If the value of a header field is an empty string then this field will not be passed to a proxied server." And it is a list, with the rule [[the-configuration-language]] showed: "These directives are inherited from the previous configuration level if and only if there are no proxy_set_header directives defined on the current level."

The variables of the proxy module are made for it:

| Variable | Value |
| --- | --- |
| `$proxy_host` | "name and port of a proxied server as specified in the proxy_pass directive" |
| `$proxy_port` | "port of a proxied server as specified in the proxy_pass directive, or the protocol's default port" |
| `$proxy_add_x_forwarded_for` | "the "X-Forwarded-For" client request header field with the `$remote_addr` variable appended to it, separated by a comma", or just `$remote_addr` when the client sent none |

## Choosing the Host

The `Host` decides, for many applications, which site is asked for and how links, redirects and cookies are written. Four common choices, one per location:

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test;

    location /default/ {
        proxy_pass http://127.0.0.1:8081;
    }
    location /host/ {
        proxy_set_header Host $host;
        proxy_pass http://127.0.0.1:8081;
    }
    location /http-host/ {
        proxy_set_header Host $http_host;
        proxy_pass http://127.0.0.1:8081;
    }
    location /host-port/ {
        proxy_set_header Host $host:$proxy_port;
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/host/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /default/ /host/ /http-host/ /host-port/; do printf '%-12s %s\n' "$p" "$(curl -sS -m 10 -H 'Host: Example.TEST:80' "http://127.0.0.1$p" | jq -r .headers.Host)"; done
/default/    127.0.0.1:8081
/host/       example.test
/http-host/  Example.TEST:80
/host-port/  example.test:8081
```
<!-- capture: the four Host values app1 received -->

curl connects to 127.0.0.1 and sends `Host: Example.TEST:80`, odd case and a port, as a client may. nginx chose the server by that name, in lower case and without the port.

- **`$proxy_host`**, the default: what `proxy_pass` names. Right for a back end that knows itself by that name, such as a hosted service at `https://api.vendor.example`, where any other `Host` is a different site, or no site.
- **`$host`**: "in this order of precedence: host name from the request line, or host name from the "Host" request header field, or the server name matching a request". Lower case, no port, and never empty. The usual choice for an application that serves several names or writes absolute links.
- **`$http_host`**: the client's `Host` header exactly, port and case included, and empty when the client sent none. Useful when nginx listens on a port other than 80 or 443 and the application must put that port in its links. Ubuntu's nginx package ships a `/etc/nginx/proxy_params` file that uses it; nginx.org's package has no such file.
- **`$host:$proxy_port`**: the client's name with the back end's port, for an application that expects to see its own port.

Whatever reaches the application from the client's `Host` is the client's choice. A server that is the `default_server` gets every name nobody else claims, and its `$host` is then whatever the client typed. An application that writes password reset links from `Host` will write them to the attacker's domain. Give a proxying server explicit `server_name`s, and keep a default server that refuses the rest ([[servers-and-locations]]).

Other proxies choose differently. Apache httpd sends the host from its `ProxyPass` URL, like nginx, unless `ProxyPreserveHost On`; Caddy "passes through incoming headers, including Host, to the backend without modifications". Moving a site between them changes what the application sees.

## Who the client was

labapp's `client` is nginx; the client's address, the scheme it used and the name it asked for are lost unless nginx sends them. The headers for this are conventions, mostly not standards:

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test;

    proxy_set_header Host              $host;
    proxy_set_header X-Real-IP         $remote_addr;
    proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header X-Forwarded-Host  $host;
    proxy_set_header X-Forwarded-Port  $server_port;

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

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -q 'X-Real-IP' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://example.test/ | jq .headers
{
  "Host": "example.test",
  "X-Real-IP": "127.0.0.1",
  "X-Forwarded-For": "127.0.0.1",
  "X-Forwarded-Proto": "http",
  "X-Forwarded-Host": "example.test",
  "X-Forwarded-Port": "80",
  "User-Agent": "curl/8.18.0",
  "Accept": "*/*"
}
```
<!-- capture: the six headers nginx set, before the client's own two -->

The lines are at server level, so every location without `proxy_set_header` lines of its own sends them. Host comes first, then nginx's lines in the order written, then the client's headers.

| Header | Value | What the application does with it |
| --- | --- | --- |
| `X-Real-IP` | `$remote_addr`, one address | Logs, rate limits, geolocation. A convention from nginx's world, one address only |
| `X-Forwarded-For` | `$proxy_add_x_forwarded_for`: the list the client sent, plus this hop's view of the client | The same, through several proxies: each appends the address it saw |
| `X-Forwarded-Proto` | `$scheme`: `http` or `https` | Writes `https://` links and redirects, and marks cookies `Secure`, when TLS ended at nginx |
| `X-Forwarded-Host` | `$host` | The name the client asked for, when `Host` carries something else |
| `X-Forwarded-Port` | `$server_port` | The port the client connected to |

The standard for all of this is the `Forwarded` header of [RFC 7239](https://www.rfc-editor.org/rfc/rfc7239.html), one header with `for=`, `proto=`, `host=` and `by=` pairs. Few applications read it, and nginx has no variable that builds it; a `map` can, if an application asks.

## What a client can forge

Each of these is a request header, and the client can send it too. Send forged values:

```console runnable
$ curl -sS -m 10 -H 'X-Forwarded-For: 203.0.113.66' -H 'X-Real-IP: 203.0.113.66' -H 'X-Forwarded-Proto: https' http://example.test/ | jq -r '.headers | "X-Real-IP: \(."X-Real-IP")\nX-Forwarded-For: \(."X-Forwarded-For")\nX-Forwarded-Proto: \(."X-Forwarded-Proto")"'
X-Real-IP: 127.0.0.1
X-Forwarded-For: 203.0.113.66, 127.0.0.1
X-Forwarded-Proto: http
```
<!-- capture: X-Real-IP and X-Forwarded-Proto replaced; X-Forwarded-For keeps the forged entry and appends 127.0.0.1 -->

- **`X-Real-IP`** and **`X-Forwarded-Proto`**: nginx set them, so the client's values were left out and replaced. What the application reads is what nginx saw.
- **`X-Forwarded-For`**: `$proxy_add_x_forwarded_for` **keeps** what the client sent and appends `127.0.0.1`. That is how it must work behind a load balancer, whose list nginx extends; but on its own, the first entry is now whatever the client wanted. Only the **last** entry was written by nginx.

So an application must read `X-Forwarded-For` from the right, trusting only the entries its own proxies added; the next lesson does that inside nginx with the realip module. And where nginx is the first hop, the edge, with nobody in front it trusts, it should not keep a client's list at all:

```
proxy_set_header X-Forwarded-For $remote_addr;
```

That sends one address, the true one, whatever the client wrote. Behind a load balancer or a CDN, keep `$proxy_add_x_forwarded_for`, and let the back end trust exactly as many hops as there are.

## Removing a header

An empty value removes a header from the request:

```sh runnable
sudo tee -a /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'

server {
    listen 80;
    server_name static.example.test;

    location / {
        proxy_set_header Accept-Encoding "";
        proxy_set_header Cookie "";
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://static.example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -H 'Accept-Encoding: gzip' -H 'Cookie: session=abc' http://static.example.test/ | jq -c .headers
{"Host":"127.0.0.1:8081","User-Agent":"curl/8.18.0","Accept":"*/*"}
```
<!-- capture: neither Accept-Encoding nor Cookie reached app1 -->

`tee -a` appends a second server to the file. `jq -c` prints the object on one line.

- **`proxy_set_header Accept-Encoding "";`** asks the back end for an uncompressed answer, which nginx needs when it rewrites the body itself, with `sub_filter` ([[compression-and-response-filters]]), or compresses it itself.
- **`proxy_set_header Cookie "";`** keeps the client's cookies from a back end that has no business seeing them, such as a static file store.
- **`Host`** is `127.0.0.1:8081` here: the six lines belong to the other server, and a server never inherits from another, so this one has only nginx's built-in default, `$proxy_host`. `Host` is also the one header an empty value does not remove: since 1.31.4 nginx sends one to an HTTP/1.1 back end anyway, the last lesson shows.

## Keeping the list

[[the-configuration-language]] showed a location with one `proxy_set_header` of its own losing the rest. With the headers of this lesson that costs more than a header: the location falls back to the default `Host`.

```console runnable
$ sudo sed -i 's|^    location / {|    location /reports/ {\n        proxy_set_header X-Request-Id $request_id;\n        proxy_pass http://127.0.0.1:8081;\n    }\n&|' /etc/nginx/conf.d/app.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/reports/ 2>/dev/null | grep -q 'X-Request-Id' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://example.test/reports/ | jq -c .headers
{"Host":"127.0.0.1:8081","X-Request-Id":"5f1b9c7e2a0d4e8f9b3c6a1d2e7f4b08","User-Agent":"curl/8.18.0","Accept":"*/*"}
```
<!-- capture: /reports/ sends its X-Request-Id and the default Host, and none of the X-Forwarded headers -->

The `sed` adds a `/reports/` location before each `location / {` line, in both servers; only `example.test`'s matters here. `/reports/` set one header, so it inherited none of the server's six: the application under it sees `Host: 127.0.0.1:8081`, and nginx's address as the client. Nothing fails, so this goes unnoticed until links come out wrong. The fix is a snippet, included at every level that has lines of its own:

```sh runnable
sudo mkdir -p /etc/nginx/snippets
sudo tee /etc/nginx/snippets/proxy-headers.conf > /dev/null <<'EOF'
proxy_set_header Host              $host;
proxy_set_header X-Real-IP         $remote_addr;
proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
proxy_set_header X-Forwarded-Proto $scheme;
proxy_set_header X-Forwarded-Host  $host;
proxy_set_header X-Forwarded-Port  $server_port;
EOF
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test;
    include /etc/nginx/snippets/proxy-headers.conf;

    location /reports/ {
        include /etc/nginx/snippets/proxy-headers.conf;
        proxy_set_header X-Request-Id $request_id;
        proxy_pass http://127.0.0.1:8081;
    }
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

$ i=0; until curl -sS -m 10 http://example.test/reports/ 2>/dev/null | grep -q 'X-Forwarded-For' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://example.test/reports/ | jq -r '.headers | keys[]'
Accept
Host
User-Agent
X-Forwarded-For
X-Forwarded-Host
X-Forwarded-Port
X-Forwarded-Proto
X-Real-IP
X-Request-Id
```
<!-- capture: all nine names, sorted by jq -->

`keys[]` prints the names sorted. Every location that sets a header of its own starts with the `include`.

## Changing the request itself

Four more directives decide what goes to the back end at all:

| Directive | Default | Does |
| --- | --- | --- |
| `proxy_method method;` | the client's | "Specifies the HTTP method to use in requests forwarded to the proxied server instead of the method from the client request." Variables since 1.11.6 |
| `proxy_set_body value;` | the client's body | "Allows redefining the request body passed to the proxied server." Text and variables |
| `proxy_pass_request_headers on \| off;` | `on` | "Indicates whether the header fields of the original request are passed" |
| `proxy_pass_request_body on \| off;` | `on` | "Indicates whether the original request body is passed" |

All four take `http`, `server` and `location`. Two locations to show them:

```sh runnable
sudo tee /etc/nginx/conf.d/hooks.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name api.example.test;
    include /etc/nginx/snippets/proxy-headers.conf;

    location = /ping {
        proxy_method POST;
        proxy_set_body "ping from $remote_addr";
        proxy_pass http://127.0.0.1:8081/upload;
    }
    location /bare/ {
        proxy_pass_request_headers off;
        proxy_pass http://127.0.0.1:8081/;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/ping 2>/dev/null | grep -q bytes || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://api.example.test/ping; tail -n 1 /var/lib/nlab/log/app1.log | cut -d'"' -f2; curl -sS -m 10 -H 'Cookie: session=abc' http://api.example.test/bare/x | jq -c .headers
{"bytes": 19}
POST /upload HTTP/1.1
{"Host":"api.example.test","X-Real-IP":"127.0.0.1","X-Forwarded-For":"127.0.0.1","X-Forwarded-Proto":"http","X-Forwarded-Host":"api.example.test","X-Forwarded-Port":"80"}
```
<!-- capture: 19 bytes in a POST to /upload; /bare/ sends only nginx's six headers, no User-Agent, Accept or Cookie -->

- **`/ping`**: the client sent a `GET` with no body; labapp got a `POST /upload` whose body, `ping from 127.0.0.1`, is 19 bytes. nginx wrote the `Content-Length` itself. This turns a simple URL into a call to an internal API, a webhook or a beacon.
- **`/bare/`**: no `User-Agent`, `Accept` or `Cookie`; only the headers nginx sets itself, here the six from the snippet the server includes. An internal service that must not see a client's cookies and credentials gets this.

The docs pair them for a location that only fetches something, the target of an `X-Accel-Redirect` ([[fastcgi-uwsgi-and-scgi]]): `proxy_method GET; proxy_pass_request_body off; proxy_set_header Content-Length "";`, so a client's POST body is not sent on. `auth_request` subrequests ([[access-control-and-auth]]) use the same pair.

The names of the headers set with `proxy_set_header`, and those hidden with `proxy_hide_header`, go into a hash table, sized by `proxy_headers_hash_max_size` (512) and `proxy_headers_hash_bucket_size` (64), in `http`, `server` and `location`. Hundreds of header lines can outgrow it, and `nginx -t` then warns `could not build optimal proxy_headers_hash`, with the advice [[the-configuration-language]] explained for every such table: raise the max size first. `proxy_hide_header` and `proxy_pass_header` themselves act on the **response**, the back end's headers on their way to the client, and [[headers-and-cors]] taught them.

```console runnable
$ sudo rm -r /etc/nginx/conf.d/app.conf /etc/nginx/conf.d/hooks.conf /etc/nginx/snippets; sudo nginx -s reload
```

```mistakes
- **No `proxy_set_header Host`.** The application sees `127.0.0.1:8081` or the upstream's name, and writes links to it.
- **`$http_host` where `$host` was meant.** It can be empty, and carries the client's port and case.
- **Trusting the first `X-Forwarded-For` entry.** The client wrote it; only the entries your own proxies appended are true.
- **`$proxy_add_x_forwarded_for` at the edge.** Nobody in front is trusted, so send `$remote_addr`.
- **One `proxy_set_header` in a location.** It loses the server's list, `Host` included; include a snippet.
- **`proxy_pass_request_headers off` expecting no headers at all.** nginx still sends its own: `Host` and every `proxy_set_header`.
```

## Practice

```quiz
id: fh-default-host
question: "`location / { proxy_pass http://app; }` with `upstream app { ... }` and no `proxy_set_header`. What Host does the back end get?"
options:
  - "The client's Host"
  - text: "`app`, the value of `$proxy_host`"
    correct: true
  - "No Host header"
  - "`localhost`"
explain: "The default is `proxy_set_header Host $proxy_host;`, the address as written in proxy_pass."
```

```quiz
id: fh-hop
question: "A client sends `Connection: keep-alive`, `Keep-Alive: timeout=5`, `TE: trailers` and `X-Trace: 7` to nginx, which proxies with the defaults. Which reach the back end?"
options:
  - "All four"
  - text: "Only `X-Trace`"
    correct: true
  - "`Connection` and `X-Trace`"
  - "None of them"
explain: "Hop-by-hop headers describe the client's connection; nginx's default table drops them."
```

```quiz
id: fh-host
question: "The client sends `Host: Shop.Example.TEST:8080`. What do `$host` and `$http_host` hold?"
options:
  - text: "`shop.example.test` and `Shop.Example.TEST:8080`"
    correct: true
  - "Both `shop.example.test`"
  - "`Shop.Example.TEST` and `shop.example.test:8080`"
  - "Both `Shop.Example.TEST:8080`"
explain: "$host is lower case without the port, and falls back to the server name; $http_host is the header as sent."
```

```quiz
id: fh-xff
question: "A client at 198.51.100.7 connects straight to nginx and sends `X-Forwarded-For: 203.0.113.66`. nginx has `proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;`. What does the back end get?"
options:
  - "`198.51.100.7`"
  - text: "`203.0.113.66, 198.51.100.7`"
    correct: true
  - "`198.51.100.7, 203.0.113.66`"
  - "`203.0.113.66`"
explain: "The client's list is kept and `$remote_addr` appended; only the last entry is nginx's."
```

```quiz
id: fh-forge
question: "nginx has `proxy_set_header X-Forwarded-Proto $scheme;` and the client sends `X-Forwarded-Proto: https` over plain HTTP. What reaches the back end?"
options:
  - "Both values"
  - "`https`"
  - text: "`http`: a field nginx sets replaces the client's"
    correct: true
  - "Nothing"
explain: "nginx leaves out the client's header of any name it sets itself."
```

```quiz
id: fh-inherit
question: "The server has `proxy_set_header Host $host;` and `X-Real-IP`. A location adds only `proxy_set_header X-Debug 1;`. What Host does that location send?"
options:
  - "`$host`"
  - text: "`$proxy_host`: the location has its own list and inherits none of the server's"
    correct: true
  - "No Host"
  - "Both"
explain: "Include the common lines from a snippet at every level that sets its own."
```

```quiz
id: fh-body
question: "Which directives turn a client's `GET /ping` into a `POST` with the body `hello` to the back end? Choose all that apply."
options:
  - text: "`proxy_method POST;`"
    correct: true
  - text: "`proxy_set_body hello;`"
    correct: true
  - "`proxy_pass_request_body off;`"
  - "`proxy_set_header Method POST;`"
explain: "proxy_pass_request_body only decides whether the client's own body goes on."
```

```task
id: fh-forwarded
title: Tell the application who asked
goal: |
  `app1` runs on 127.0.0.1:8081. Write `/etc/nginx/conf.d/api.conf`, a server for `api.example.test` on port 80 that proxies every request to app1 and sends it:

  - `Host` with the name the client asked for, in lower case and without a port;
  - `X-Real-IP` with the client's address;
  - `X-Forwarded-For` with any list the client sent, plus the client's address;
  - `X-Forwarded-Proto` with the scheme the client used, whatever the client claims.

  Reload. Try it with `curl -H 'Host: API.example.test:80' -H 'X-Forwarded-For: 203.0.113.9' -H 'X-Forwarded-Proto: https' http://127.0.0.1/ | jq .headers`.
setup: |
  nlab backends 1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/api.conf
  sudo nginx -s reload
hints:
  - "`$host`, `$remote_addr`, `$proxy_add_x_forwarded_for` and `$scheme`."
  - "Put the four `proxy_set_header` lines in the server or in the location, not split between them."
checks:
  - name: Host is the client's name, lower case, no port
    run: |
      curl -sS -m 10 -H 'Host: API.example.test:80' http://127.0.0.1/ 2>&1 | jq -r .headers.Host 2>&1
    expect: api.example.test
    within: 30
  - name: X-Real-IP and X-Forwarded-For carry the client
    run: |
      curl -sS -m 10 -H 'X-Forwarded-For: 203.0.113.9' http://api.example.test/ 2>&1 | jq -r '.headers["X-Real-IP"], .headers["X-Forwarded-For"]' 2>&1
    expect: |
      127.0.0.1
      203.0.113.9, 127.0.0.1
  - name: X-Forwarded-Proto says http whatever the client claims
    run: |
      curl -sS -m 10 -H 'X-Forwarded-Proto: https' http://api.example.test/ 2>&1 | jq -r '.headers["X-Forwarded-Proto"]' 2>&1
    expect: http
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;
      proxy_set_header Host              $host;
      proxy_set_header X-Real-IP         $remote_addr;
      proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
      proxy_set_header X-Forwarded-Proto $scheme;

      location / {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: fh-keep
title: The admin area keeps the headers
goal: |
  `app1` runs on 127.0.0.1:8081, and the setup writes `/etc/nginx/conf.d/admin.conf`: `admin.example.test` sets `Host` and `X-Forwarded-For` for every location, but its `/tools/` location adds `X-Admin: 1` and so loses both. Change the file so that `/tools/` sends `Host: admin.example.test`, `X-Forwarded-For` and `X-Admin: 1`, and `/` keeps sending `Host` and `X-Forwarded-For` without `X-Admin`. Reload.
setup: |
  nlab backends 1 > /dev/null
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      proxy_set_header Host            $host;
      proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;

      location /tools/ {
          proxy_set_header X-Admin 1;
          proxy_pass http://127.0.0.1:8081;
      }
      location / {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "A location with its own `proxy_set_header` inherits none of the server's."
  - "Repeat the two lines in `/tools/`, or put them in a snippet and include it at both levels."
checks:
  - name: /tools/ sends Host, X-Forwarded-For and X-Admin
    run: |
      curl -sS -m 10 http://admin.example.test/tools/ 2>&1 | jq -r '.headers.Host, .headers["X-Forwarded-For"], .headers["X-Admin"]' 2>&1
    expect: |
      admin.example.test
      127.0.0.1
      1
    within: 30
  - name: / sends Host and X-Forwarded-For, and no X-Admin
    run: |
      curl -sS -m 10 http://admin.example.test/ 2>&1 | jq -r '.headers.Host, .headers["X-Forwarded-For"], (.headers["X-Admin"] // "no X-Admin")' 2>&1
    expect: |
      admin.example.test
      127.0.0.1
      no X-Admin
solution: |
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      proxy_set_header Host            $host;
      proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;

      location /tools/ {
          proxy_set_header Host            $host;
          proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
          proxy_set_header X-Admin 1;
          proxy_pass http://127.0.0.1:8081;
      }
      location / {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: fh-beacon
title: A beacon becomes an API call
optional: true
goal: |
  `app1` runs on 127.0.0.1:8081, and its `POST /upload` answers with the number of bytes it received. Write `/etc/nginx/conf.d/beacon.conf`, a server for `www.example.test` on port 80 whose exact location `/beacon` turns every request, a plain `GET` from a browser, into a `POST` to app1's `/upload` with the body `hit from ` followed by the client's address. Reload. `curl http://www.example.test/beacon` must answer `{"bytes": 18}`.
setup: |
  nlab backends 1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/beacon.conf
  sudo nginx -s reload
hints:
  - "`proxy_method POST;` and `proxy_set_body \"hit from $remote_addr\";`."
  - "`location = /beacon` with `proxy_pass http://127.0.0.1:8081/upload;` replaces `/beacon` with `/upload`."
checks:
  - name: the beacon answers with 18 bytes
    run: curl -sS -m 10 http://www.example.test/beacon 2>&1 | jq -r .bytes 2>&1
    expect: "18"
    within: 30
  - name: app1 received a POST to /upload
    run: |
      curl -sS -m 10 -o /dev/null http://www.example.test/beacon 2>&1; tail -n 1 /var/lib/nlab/log/app1.log | cut -d'"' -f2 | cut -d' ' -f1,2
    expect: POST /upload
solution: |
  sudo tee /etc/nginx/conf.d/beacon.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;

      location = /beacon {
          proxy_method POST;
          proxy_set_body "hit from $remote_addr";
          proxy_pass http://127.0.0.1:8081/upload;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
