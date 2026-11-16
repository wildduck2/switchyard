---
id: from-connection-to-server
title: From a connection to a server
summary: "A request meets several servers on its way in. The connection starts in the default server of its address and port, the request line or the Host header may name another, and a request that names nothing looks up the empty name. Follow those steps with curl, see how nginx lowercases the host, drops its port and trailing dot, and answers 400 for a missing, doubled or invalid one, tell $host from $http_host and $server_name, and close every unknown name with a catch-all that returns 444."
minutes: 30
objectives:
  - List the points at which nginx chooses a server for a request, from the connection's default server to the empty name
  - Show that a host in the request line wins over the `Host` header, and read `$host`, `$http_host`, `$server_name` and the 1.29.3 `$request_port`
  - Predict the 400s nginx sends for an HTTP/1.1 request with no `Host`, two of them, or an invalid one, and say which server sends them
  - Catch HTTP/1.0 requests with no name with `server_name ""`
  - Close the connection for unknown names with a default server that returns 444, and say which settings come from the default server whatever the name
sources:
  - title: "nginx: How nginx processes a request"
    url: https://nginx.org/en/docs/http/request_processing.html
  - title: "nginx: Server names (Virtual server selection)"
    url: https://nginx.org/en/docs/http/server_names.html#virtual_server_selection
  - title: "nginx: Module ngx_http_core_module (embedded variables)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#variables
  - title: "nginx: Module ngx_http_rewrite_module (return and 444)"
    url: https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#return
  - title: "nginx: CHANGES (host validation in 1.29.4, $request_port in 1.29.3)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: ngx_http_validate_host() and ngx_http_process_host(), src/http/ngx_http_request.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.c
resources:
  - title: "RFC 9110: Host and :authority"
    url: https://www.rfc-editor.org/rfc/rfc9110#name-host-and-authority
    kind: spec
    note: "What the Host header is for, and why a server must reject a request with none or several."
  - title: "RFC 3986: the host part of a URI"
    url: https://www.rfc-editor.org/rfc/rfc3986#section-3.2.2
    kind: spec
    note: "The grammar nginx has checked hosts against since 1.29.4."
---

## The steps

The last two lessons showed the two halves of choosing a server: the address and port, then the name. The guide's section on [virtual server selection](https://nginx.org/en/docs/http/server_names.html#virtual_server_selection) adds the timing. A request can move between servers while nginx reads it:

1. **The connection arrives** on a listening socket, and nginx starts it in the **default server** of that address and port, before it has read a byte.
2. **For TLS**, the name the client sends in the handshake, SNI, can switch to another server at once. [[tls-in-nginx]] takes that up.
3. **The request line is read.** If it holds a whole URL, `GET http://api.example.test/ HTTP/1.1`, the host in it chooses the server.
4. **The `Host` header is read.** If no name was chosen yet, its value chooses the server. In HTTP/2 and HTTP/3 the `:authority` pseudo-header plays this part.
5. **No name at all**, an HTTP/1.0 request without `Host`, looks up the empty name.

Then, in the chosen server, nginx picks a location, which is the next lesson. Three servers to watch it with:

```console runnable
$ sudo tee /etc/nginx/conf.d/hosts.conf > /dev/null <<'EOF'
> server {
>     listen 80 default_server;
>     server_name _;
>     return 444;
> }
> server {
>     listen 80;
>     server_name example.test;
>     default_type text/plain;
>     return 200 "example.test: host=$host http_host=$http_host request_port=$request_port\n";
> }
> server {
>     listen 80;
>     server_name api.example.test;
>     default_type text/plain;
>     return 200 "api.example.test: host=$host http_host=$http_host\n";
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q '^api' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://example.test/; curl -sS -m 10 http://api.example.test/
example.test: host=example.test http_host=example.test request_port=
api.example.test: host=api.example.test http_host=api.example.test
```
<!-- capture: both answers; request_port is empty when the Host header has no port -->

- **`return 444;`** in the default server: the code nginx uses to close the connection without sending a response. The next sections send it unknown names.
- **`$host`** is the name nginx used: the host from the request line if it had one, else the `Host` header, else the name of the server that matched.
- **`$http_host`** is the `Host` header exactly as the client sent it, like every `$http_` variable, which gives a request header by its lowercased name with dashes as underscores.
- **`$request_port`** (1.29.3) is the port from the request line's URL or from the `Host` header, empty when neither had one. Its companion `$is_request_port` is `:` when there is a port and empty otherwise, so `$host$is_request_port$request_port` rebuilds what the client asked for.

## The host, cleaned up

nginx checks the host and puts it in a standard form before it looks for a server. Since 1.29.4 the check follows RFC 3986's grammar for a URI's host:

```console runnable
$ curl -sS -m 10 -H 'Host: EXAMPLE.Test:80' http://127.0.0.1/; curl -sS -m 10 -H 'Host: example.test.' http://127.0.0.1/
example.test: host=example.test http_host=EXAMPLE.Test:80 request_port=80
example.test: host=example.test http_host=example.test. request_port=
```
<!-- capture: the name is lowercased, the port and the trailing dot are dropped from $host; $http_host keeps them -->

- **`-H 'Host: ...'`** replaces the `Host` header curl would send. The URL still says where to connect, 127.0.0.1.
- **Lowercased, port dropped**: `EXAMPLE.Test:80` became `example.test` for the lookup, so `server_name example.test` matched; `$request_port` kept the 80.
- **A trailing dot dropped**: `example.test.` is the same name written as fully qualified, and it matched too.
- **`$http_host`** keeps what the client sent, which is why configurations that pass the name on use `$host`.

What it refuses:

```console runnable
$ for v in 'bad/host' 'a..b.test' 'example.test:http'; do curl -sS -m 10 -o /dev/null -w "%{http_code}  Host: $v\n" -H "Host: $v" http://127.0.0.1/; done
400  Host: bad/host
400  Host: a..b.test
400  Host: example.test:http

$ curl -sS -m 10 -o /dev/null -w '%{http_code}  no Host header\n' -H 'Host:' http://127.0.0.1/; curl -sS -m 10 -o /dev/null -w '%{http_code}  two Host headers\n' -H 'Host: example.test' -H 'Host: api.example.test' http://127.0.0.1/
400  no Host header
400  two Host headers
```
<!-- capture: five 400s; if curl sends only one of the two Host headers, the last line changes -->

- **`-o /dev/null -w '%{http_code} ...'`** drops the body and prints the status curl received.
- **`bad/host`**: a slash cannot be in a host. **`a..b.test`**: an empty label between two dots. **`example.test:http`**: a port must be digits.
- **`-H 'Host:'`**, a header with nothing after the colon, makes curl send none. HTTP/1.1 requires `Host`, so nginx answers 400, with the log message `client sent HTTP/1.1 request without "Host" header`.
- **Two `Host` headers**: nginx answers 400 rather than choose one, and logs both values.

Each 400 comes from the server the request was in when nginx refused it: the default server for the first four, and `example.test` for the doubled header, as the first `Host` had already chosen it. Neither ran its `return`, since the request was refused while nginx was still reading it. The log messages are at level `info`, which the stock `error_log ... notice;` does not record; [[logging]] turns levels up.

## The request line wins

A client can put the whole URL in the request line. Proxies are sent requests that way, and any client may do it:

```console runnable
$ curl -sS -m 10 --request-target http://api.example.test/ http://example.test/
api.example.test: host=api.example.test http_host=example.test
```
<!-- capture: the request line's host chose the server, and the Host header still said example.test -->

- **`--request-target URL`** makes curl write that in the request line, `GET http://api.example.test/ HTTP/1.1`, while it still connects to, and sends `Host:` for, `example.test`.
- **The request line won.** nginx chose the server from its host, before it read the headers. The `Host` header was still checked, and a bad one would still get 400, but it no longer chose anything. That is why `$host` says `api.example.test` and `$http_host` says `example.test`.

## The empty name

An HTTP/1.0 request may come with no `Host`. nginx then looks up the name `""`:

```console runnable
$ curl -sS -m 10 --http1.0 -H 'Host:' http://127.0.0.1/
curl: (52) Empty reply from server

$ sudo tee -a /etc/nginx/conf.d/hosts.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name "";
>     default_type text/plain;
>     return 200 "no Host header: host=[$host] server_name=[$server_name]\n";
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 --http1.0 -H 'Host:' http://127.0.0.1/ 2>/dev/null | grep -q '^no Host' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --http1.0 -H 'Host:' http://127.0.0.1/
no Host header: host=[] server_name=[]
```
<!-- capture: before, the default server closed the connection; after, the server with the empty name answers with empty $host and $server_name -->

- **`--http1.0`** sends `GET / HTTP/1.0`, and `-H 'Host:'` leaves the header out. No name came from the request line or a header.
- **First run**: no server had the empty name, so the default server took the request, and its 444 closed the connection: curl's error 52.
- **`tee -a`** appends to the file, so the new server comes after the others.
- **`server_name "";`** gives this server the empty name, and the Host-less request reached it although it is not the default. `$host` falls back to the server's name, which is empty.

Every server with no `server_name` line has the empty name too, so two such servers on one port give `conflicting server name "" on 0.0.0.0:80, ignored`.

## Closing unknown names

The default server above is the usual catch-all: `listen 80 default_server;`, a name no real host has, and `return 444;`:

```console runnable
$ curl -sS -m 10 http://127.0.0.1/; curl -sS -m 10 --resolve old.example.test:80:127.0.0.1 http://old.example.test/; tail -n 2 /var/log/nginx/access.log
curl: (52) Empty reply from server
curl: (52) Empty reply from server
127.0.0.1 - - [16/Nov/2026:12:00:00 +0000] "GET / HTTP/1.1" 444 0 "-" "curl/8.18.0" "-"
127.0.0.1 - - [16/Nov/2026:12:00:00 +0000] "GET / HTTP/1.1" 444 0 "-" "curl/8.18.0" "-"
```
<!-- capture: two empty replies and two access log lines with 444 and 0 bytes -->

- **`444`** is not an HTTP status: "the non-standard code 444 closes a connection without sending a response header". No status line, no headers, no body; curl reports an empty reply.
- **The access log** still records the request with status 444 and 0 bytes sent, so scans of the bare address show up there. The learner is in the group `adm`, so the log needs no `sudo`.
- **Why**: a request by IP, a misspelt name, or an old DNS record pointing at the machine gets nothing, instead of the first site's pages. It also avoids answering requests whose `Host` names someone else's site.

The alternatives are a plain `return 404;`, kinder to a person who typed a wrong name, and for HTTPS, refusing the TLS handshake itself with `ssl_reject_handshake on;`, as [[tls-in-nginx]] shows, since a 444 can only come after a certificate was sent.

## What the default server decides for everyone

Some settings are read before the name is known, so they come from the server that holds the connection at that moment: the default server of the address and port, or the one SNI chose. The guide names `client_header_buffer_size`, the buffer the request line and headers are read into ([[connections-and-limits]]), and `merge_slashes`, which shapes the URI as the request line is read (next lesson). Setting either in a name-based server that is not the default has no effect on requests that start in the default. For TLS, the session cache and tickets work the same way ([[tls-in-nginx]]).

And an error found while nginx is still reading, such as the 400s above, is answered by the server the request is in at that moment, with that server's `error_page` settings.

```console runnable
$ sudo rm /etc/nginx/conf.d/hosts.conf; sudo nginx -s reload
```

```mistakes
- **Using `$http_host` to rebuild a URL or pass the name on.** It is what the client sent, port, capitals and all; `$host` is the checked, lowercased name.
- **Assuming the `Host` header chose the server.** A host in the request line wins over it.
- **Expecting a missing `Host` to reach the default server.** In HTTP/1.1 it gets 400 before any server is chosen by name; in HTTP/1.0 it looks up the empty name first.
- **Leaving the default to a real site.** Unknown names then get that site. A catch-all with `return 444;` or `return 404;` keeps them off it.
- **Setting `merge_slashes` or `client_header_buffer_size` in a site that is not the default.** They are read before the site is known.
```

## Practice

```quiz
id: fc-line
question: "A request arrives as GET http://api.example.test/ HTTP/1.1 with Host: example.test. Both names are servers on the port. Which answers?"
options:
  - "example.test, from the Host header"
  - text: "api.example.test, from the request line, which nginx reads first"
    correct: true
  - "The default server, as the two names disagree"
  - "nginx answers 400"
explain: "The request line's host chooses the server; the Host header is checked but chooses nothing."
```

```quiz
id: fc-host
question: "A client sends Host: Shop.Example.Test:80. What are $host and $http_host?"
options:
  - text: "$host is shop.example.test; $http_host is Shop.Example.Test:80"
    correct: true
  - "Both are Shop.Example.Test:80"
  - "$host is shop.example.test:80; $http_host is shop.example.test"
  - "Both are shop.example.test"
explain: "$host is lowercased, without the port; $http_host is the header as sent."
```

```quiz
id: fc-nohost-quiz
question: "What does nginx do with an HTTP/1.1 request that has no Host header?"
options:
  - "Passes it to the default server"
  - "Looks up the empty name"
  - text: "Answers 400"
    correct: true
  - "Uses the request line's path as the name"
explain: "HTTP/1.1 requires Host. An HTTP/1.0 request without one looks up the empty name instead."
```

```quiz
id: fc-444
question: "What does return 444; send?"
options:
  - "A status line 444 and no body"
  - text: "Nothing: nginx closes the connection without a response"
    correct: true
  - "A 404 page"
  - "A TCP reset before the request is read"
explain: "The access log records 444; the client sees an empty reply."
```

```quiz
id: fc-early
question: "merge_slashes off; is set in a server for shop.example.test, which is not the default server of its port. Does it apply to requests for shop.example.test?"
options:
  - "Yes, as for any server setting"
  - text: "No: it is read before the name is known, from the default server or the one SNI chose"
    correct: true
  - "Only for HTTP/1.0 requests"
  - "nginx refuses it in a non-default server"
explain: "The guide names client_header_buffer_size and merge_slashes as taken from the default server."
```

```task
id: fc-catchall
title: Nothing for strangers
goal: |
  The setup writes `/etc/nginx/conf.d/shop.conf`, a server for `shop.example.test` that answers `shop`. Write `/etc/nginx/conf.d/catchall.conf` with a default server for port 80 that closes the connection without an answer for every name no server claims, and for a request to the bare address. `shop.example.test` must still answer `shop`, and `localhost` the stock welcome page. Reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/hosts.conf /etc/nginx/conf.d/catchall.conf /etc/nginx/conf.d/nohost.conf
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      default_type text/plain;
      return 200 "shop\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
hints:
  - "`listen 80 default_server;` makes it the default whatever the file is called."
  - "`return 444;` closes the connection; the access log records 444."
checks:
  - name: An unknown name gets no answer, and the log says 444
    run: "curl -sS -m 10 -o /dev/null -w '%{http_code}\\n' --resolve nosuch.example.test:80:127.0.0.1 http://nosuch.example.test/ 2>/dev/null; tail -n 1 /var/log/nginx/access.log | awk '{print $9}'"
    expect: |
      000
      444
    within: 30
  - name: The bare address gets no answer either
    run: "curl -sS -m 10 -o /dev/null -w '%{http_code}\\n' http://127.0.0.1/ 2>/dev/null; tail -n 1 /var/log/nginx/access.log | awk '{print $9}'"
    expect: |
      000
      444
  - name: shop.example.test answers shop
    run: curl -sS -m 10 http://shop.example.test/ 2>&1 | head -n 1
    expect: shop
  - name: localhost gets the welcome page
    run: "r=$(curl -sS -m 10 -H 'Host: localhost' http://127.0.0.1/ 2>&1); printf '%s\\n' \"$r\" | grep -o -m 1 '<title>[^<]*' || printf '%s\\n' \"$r\" | head -n 1"
    expect: "<title>Welcome to nginx!"
solution: |
  sudo tee /etc/nginx/conf.d/catchall.conf > /dev/null <<'EOF'
  server {
      listen 80 default_server;
      server_name _;
      return 444;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: fc-nohost
title: Requests with no name
goal: |
  The setup writes a catch-all, `/etc/nginx/conf.d/catchall.conf`, the default server for port 80, which closes the connection for unknown names. Make HTTP/1.0 requests that carry no `Host` header get the answer `no host` from a new server in `/etc/nginx/conf.d/nohost.conf`, while requests for unknown names still get no answer at all. Reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/hosts.conf /etc/nginx/conf.d/nohost.conf
  sudo tee /etc/nginx/conf.d/catchall.conf > /dev/null <<'EOF'
  server {
      listen 80 default_server;
      server_name _;
      return 444;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
hints:
  - "`curl -sS -m 10 --http1.0 -H 'Host:' http://127.0.0.1/` sends such a request."
  - "The empty name is written `server_name \"\";`, in a server that is not the default."
checks:
  - name: A request with no Host gets no host
    run: curl -sS -m 10 --http1.0 -H 'Host:' http://127.0.0.1/ 2>&1 | head -n 1
    expect: no host
    within: 30
  - name: An unknown name still gets no answer
    run: "curl -sS -m 10 -o /dev/null -w '%{http_code}\\n' --resolve nosuch.example.test:80:127.0.0.1 http://nosuch.example.test/ 2>/dev/null; tail -n 1 /var/log/nginx/access.log | awk '{print $9}'"
    expect: |
      000
      444
  - name: The catch-all is still the default server
    run: sudo nginx -T 2>/dev/null | grep -c 'listen 80 default_server;'
    expect: "1"
solution: |
  sudo tee /etc/nginx/conf.d/nohost.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name "";
      default_type text/plain;
      return 200 "no host\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
