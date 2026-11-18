---
id: return-and-redirects
title: "Answering with return"
summary: "return ends a request on the spot: with a status and a body, with a redirect, or by closing the connection with 444. Pick the redirect code by what the client may do with the method and with its cache, see how nginx turns a relative Location into an absolute one from the scheme, the Host header and the port the connection came in on, and change that with server_name_in_redirect, port_in_redirect and absolute_redirect, with msie_refresh for the browsers that once needed it."
minutes: 40
objectives:
  - "Answer with `return` in its three forms: a code and text, a code and a URL, and a URL alone"
  - "Predict the body and the Content-Type of a `return`, and say when `error_page` takes it over"
  - "Close a connection without an answer with `return 444`, and read it in curl and in the access log"
  - "Choose between 301, 302, 303, 307 and 308 by what the client does with the method and with its cache"
  - "Explain how nginx completes a relative redirect, and change it with `server_name_in_redirect`, `port_in_redirect` and `absolute_redirect`"
  - "Say what `msie_refresh` does and which clients it ever affected"
sources:
  - title: "nginx: Module ngx_http_rewrite_module"
    url: https://nginx.org/en/docs/http/ngx_http_rewrite_module.html
  - title: "nginx: return"
    url: https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#return
  - title: "nginx: absolute_redirect"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#absolute_redirect
  - title: "nginx: server_name_in_redirect"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#server_name_in_redirect
  - title: "nginx: port_in_redirect"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#port_in_redirect
  - title: "nginx: msie_refresh"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#msie_refresh
  - title: "nginx: embedded variables of ngx_http_core_module"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#variables
  - title: "RFC 9110: HTTP Semantics, Redirection 3xx"
    url: https://www.rfc-editor.org/rfc/rfc9110.html#section-15.4
  - title: "RFC 9110: HTTP Semantics, Location"
    url: https://www.rfc-editor.org/rfc/rfc9110.html#section-10.2.2
  - title: "nginx source: src/http/ngx_http_script.c (the return code)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_script.c
  - title: "nginx source: src/http/ngx_http_header_filter_module.c (absolute Location)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_header_filter_module.c
  - title: "nginx source: src/http/ngx_http_special_response.c (the refresh page)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_special_response.c
  - title: "curl man page: --location and --write-out"
    url: https://curl.se/docs/manpage.html
---

## The rewrite module

[ngx_http_rewrite_module](https://nginx.org/en/docs/http/ngx_http_rewrite_module.html) "is used to change request URI using PCRE regular expressions, return redirects, and conditionally select configurations." It is built into nginx by default, and its regular expressions come from the PCRE2 library the packages are linked with. It has seven directives:

| Directive | Context | Taught in |
| --- | --- | --- |
| `return` | `server`, `location`, `if` | this lesson |
| `rewrite` | `server`, `location`, `if` | the next lesson |
| `rewrite_log` | `http`, `server`, `location`, `if` | the next lesson |
| `break` | `server`, `location`, `if` | the third lesson |
| `if` | `server`, `location` | the fourth lesson |
| `set` | `server`, `location`, `if` | [[variables-and-maps]] |
| `uninitialized_variable_warn` | `http`, `server`, `location`, `if` | [[variables-and-maps]] |

`return`, `rewrite`, `break`, `if` and `set` are steps, not settings: they run where they are written, in the order written, as [[the-configuration-language]] said. The docs give the order: "the directives of this module specified on the server level are executed sequentially; repeatedly: a location is searched based on a request URI; the directives of this module specified inside the found location are executed sequentially; the loop is repeated if a request URI was rewritten, but not more than 10 times." The third lesson takes that loop apart.

Earlier modules used `return 200` to answer without files, and the Linux course's `web-servers-and-proxies` module used `return` and `rewrite` for a first site on Ubuntu's nginx. This module goes through all of it on nginx 1.31.8.

## return

| Syntax | Default | Context |
| --- | --- | --- |
| `return code [text];` or `return code URL;` or `return URL;` | none | `server`, `location`, `if` |

[`return`](https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#return) "Stops processing and returns the specified code to a client. The non-standard code 444 closes a connection without sending a response header." Since 0.8.42 the second parameter is "either a redirect URL (for codes 301, 302, 303, 307, and 308) or the response body text (for other codes)", and both "can contain variables". A URL alone makes a 302, and must then "start with the "http://", "https://", or "$scheme" string". 307 counts as a redirect since 1.1.16 and 1.0.13, 308 since 1.13.0. The code is a number up to 999; `nginx -t` refuses anything larger with `invalid return code`.

"Stops processing" means more than the rewrite directives after it: a `return` ends the request inside the rewrite phase, so nothing that comes later runs, no access check, no `try_files`, no file, no proxy. The third lesson shows what that does to `allow` and `deny`.

The lesson's server answers on port 80 and on 8092, which nothing else uses:

```sh runnable
sudo tee /etc/nginx/conf.d/answers.conf > /dev/null <<'EOF'
server {
    listen 80;
    listen 8092;
    server_name example.test www.example.test;
    default_type text/plain;

    location = /hello      { return 200 "hello from $host\n"; }
    location = /hello.json { return 200 '{"greeting": "hello"}\n'; }
    location = /empty      { return 204; }
    location = /gone       { return 410; }
    location = /gone-text  { return 410 "this page has gone\n"; }
    location = /close      { return 444; }
    location = /old        { return 301 /new; }
    location = /away       { return https://www.example.test/; }
    location = /new        { return 200 "the new page\n"; }

    location = /form301    { return 301 /echo; }
    location = /form303    { return 303 /echo; }
    location = /form307    { return 307 /echo; }
    location = /form308    { return 308 /echo; }
    location = /echo       { return 200 "$request_method $uri\n"; }

    location /primary/     { server_name_in_redirect on; return 301 /new; }
    location /noport/      { port_in_redirect off;       return 301 /new; }
    location /relative/    { absolute_redirect off;      return 301 /new; }
    location /ie/          { msie_refresh on;            return 301 /new; }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/hello 2>/dev/null | grep -q '^hello' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /hello /hello.json /empty /gone /gone-text /old /away; do printf '%-11s ' $p; curl -sS -m 10 -o /dev/null -w '%{http_code} %{content_type} %header{location}\n' http://example.test$p; done
/hello      200 text/plain
/hello.json 200 application/json
/empty      204
/gone       410 text/html
/gone-text  410 text/plain
/old        301 text/html http://example.test/new
/away       302 text/html https://www.example.test/
```
<!-- capture: the seven codes, the three content types, and the two Location values -->

**`-w`** is curl's write-out: **`%{http_code}`** the status, **`%{content_type}`** the Content-Type header, and **`%header{location}`** (curl 7.84.0) the raw `Location` header, empty when there is none. `-o /dev/null` throws the body away.

```console runnable
$ curl -sS -m 10 http://example.test/hello; curl -sS -m 10 http://example.test/hello.json; curl -sS -m 10 http://example.test/gone-text; curl -sS -m 10 http://example.test/gone | head -n 2
hello from example.test
{"greeting": "hello"}
this page has gone
<html>
<head><title>410 Gone</title></head>
```
<!-- capture: the three texts, then the first two lines of nginx's own 410 page -->

- **`/hello`**: the text is the body, with `$host`, the name the client asked for, filled in. `\n` in a quoted string is a newline, in single quotes as in double.
- **The Content-Type** of a text answer is the one nginx would give a file of that name: its extension looked up in `types`, else `default_type`. `/hello` has no extension and got `text/plain` from the server's `default_type`; `/hello.json` got `application/json` from `mime.types`. Without the `default_type` line, the stock `http` block's `application/octet-stream` would apply and a browser would save the text as a download, which is why every earlier module that used `return 200` set it. The source shows the rule: `ngx_http_send_response()` calls `ngx_http_set_content_type()`, the function the static module uses.
- **`/empty`**: 204 No Content, with no body and no Content-Type.
- **`/gone`**: a code of 400 or more with no text goes the way of nginx's own errors, so it got nginx's 410 page, as HTML, and an `error_page 410` would replace it, as `return 503` went through `error_page` in [[serving-static-content]].
- **`/gone-text`**: the same code with text sends the text as it is, and `error_page` never sees it. In `ngx_http_script_return_code()` a code below 400, or any code with text, goes straight to `ngx_http_send_response()`; only a bare error code is handed to the error pages.
- **`/old`**: `return 301 /new` gave a URI, and nginx made it `http://example.test/new`; how comes below.
- **`/away`**: a URL alone is a 302. The page that comes with every redirect is nginx's small HTML one, `302 Found`, for clients that do not follow.

### 444: no answer at all

```console runnable
$ curl -sS -m 10 http://example.test/close; echo "exit $?"; tail -n 1 /var/log/nginx/access.log | cut -d'"' -f2,3
curl: (52) Empty reply from server
exit 52
GET /close HTTP/1.1" 444 0
```
<!-- capture: curl's error 52, and the access log's 444 with 0 bytes -->

nginx closed the connection without a status line or a header. curl says **`(52) Empty reply from server`** and exits with 52, which `echo "exit $?"` prints; a browser shows a connection error. `cut -d'"' -f2,3` keeps the part of the access log line between its first and third double quote: the request line, then the status and the bytes sent. The access log still writes the request, with the status `444` and 0 bytes sent, so scanners and requests for names you do not serve can be counted while getting nothing. 444 is not an HTTP status and never goes on the wire. Its common home is a default server that answers every name you do not serve with it ([[servers-and-locations]] covers default servers).

## Which redirect code

The five codes are defined in [RFC 9110 section 15.4](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.4):

| Code | Name | Lasting | What a client does with a POST |
| --- | --- | --- | --- |
| 301 | Moved Permanently | yes | "For historical reasons, a user agent MAY change the request method from POST to GET" |
| 302 | Found | no | the same: it may turn a POST into a GET |
| 303 | See Other | no | follows with a GET (or HEAD): "an indirect response to the original request" |
| 307 | Temporary Redirect | no | "MUST NOT change the request method" |
| 308 | Permanent Redirect | yes | must not change it either |

The RFC's own advice: if a 301 or a 302 must not turn a POST into a GET, use 308 or 307 instead. curl does what browsers do:

```console runnable
$ for c in 301 303 307 308; do printf '%s: ' $c; curl -sS -m 10 -L -d q=1 http://example.test/form$c; done
301: GET /echo
303: GET /echo
307: POST /echo
308: POST /echo
```
<!-- capture: GET after 301 and 303, POST after 307 and 308 -->

**`-d q=1`** sends a POST with that body, and **`-L`** follows redirects. The curl man page: "When curl follows a redirect and if the request is a POST, it sends the following request with a GET if the HTTP response was 301, 302, or 303. If the response code was any other 3xx code, curl resends the following request using the same unmodified method." `/echo` answers any method, as every `return` does; a file would have refused the POST with 405.

"Lasting" matters to caches: the RFC says "A 301 response is heuristically cacheable", and browsers keep 301 and 308 answers, often until the cache is cleared. A wrong permanent redirect stays wrong in every browser that saw it, after the configuration is fixed. Try a new redirect with 302 or 307 and with curl, and make it permanent when it is right. The rule of thumb:

- a page that moved for good: **301** (or **308** when the method must survive, as for an API);
- for now, or one that depends on the request: **302** (or **307**);
- after a form is handled, send the browser to a result page: **303**.

### Redirects that keep the request

A redirect for a whole server rarely names a fixed URL: it builds one from the request.

```console runnable
$ sudo tee /etc/nginx/conf.d/to-https.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name shop.example.test;
>     return 301 https://$host$request_uri;
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test/ 2>/dev/null | grep -q 301 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%{http_code} %header{location}\n' 'http://shop.example.test/cart/add?item=7&qty=2'; curl -sS -m 10 -o /dev/null -w '%{http_code} %header{location}\n' 'http://shop.example.test/%7Eana/a%20b'
301 https://shop.example.test/cart/add?item=7&qty=2
301 https://shop.example.test/%7Eana/a%20b
```
<!-- capture: both Locations carry the path and query exactly as sent -->

- **A `return` at server level** runs in the server's own rewrite step, before nginx looks for a location, so this server needs no location at all, and nothing else in it would ever run.
- **`$host`** is, "in this order of precedence: host name from the request line, or host name from the "Host" request header field, or the server name matching a request", in lower case and without a port.
- **`$request_uri`** is the "full original request URI (with arguments)", exactly as the client sent it, `%7E` and `%20` included. **`$uri`** would be the decoded, normalized path, `/~ana/a b`, without the query: wrong for a redirect, which must hand the client back what it asked for.
- Nothing listens on 443 yet, so curl does not follow; [[tls-in-nginx]] puts the HTTPS server behind that address.

## How a relative redirect becomes absolute

`return 301 /new` gave a URI, and the client got `http://example.test/new`. nginx completes every `Location` that starts with `/` itself, in the header filter, for its own redirects: `return`, `rewrite` with `redirect` or `permanent`, and the slash it adds to a directory's URI ([[serving-static-content]]). The parts:

- **the scheme**: `https` on a TLS connection, `http` otherwise;
- **the host**: the request's `Host`, without its port, unless `server_name_in_redirect` says otherwise, and the server's own address when there is no `Host`;
- **the port**: the port the connection came in on, left out when it is 80 for `http` or 443 for `https`, and never the port written in `Host`.

Three directives change it, all in `http`, `server` and `location`:

| Syntax | Default | Since |
| --- | --- | --- |
| `server_name_in_redirect on \| off;` | `server_name_in_redirect off;` | |
| `port_in_redirect on \| off;` | `port_in_redirect on;` | |
| `absolute_redirect on \| off;` | `absolute_redirect on;` | 1.11.8 |

[`server_name_in_redirect`](https://nginx.org/en/docs/http/ngx_http_core_module.html#server_name_in_redirect) "Enables or disables the use of the primary server name, specified by the server_name directive, in absolute redirects issued by nginx. When the use of the primary server name is disabled, the name from the "Host" request header field is used. If this field is not present, the IP address of the server is used." [`port_in_redirect`](https://nginx.org/en/docs/http/ngx_http_core_module.html#port_in_redirect) "Enables or disables specifying the port in absolute redirects issued by nginx." [`absolute_redirect`](https://nginx.org/en/docs/http/ngx_http_core_module.html#absolute_redirect): "If disabled, redirects issued by nginx will be relative."

```console runnable
$ for u in http://www.example.test/old http://www.example.test/primary/ http://example.test:8092/old http://example.test:8092/noport/ http://example.test:8092/relative/; do printf '%-36s ' $u; curl -sS -m 10 -o /dev/null -w '%header{location}\n' $u; done
http://www.example.test/old          http://www.example.test/new
http://www.example.test/primary/     http://example.test/new
http://example.test:8092/old         http://example.test:8092/new
http://example.test:8092/noport/     http://example.test/new
http://example.test:8092/relative/   /new
```
<!-- capture: the five Location values -->

- **`www.example.test/old`**: the host from the request, `www.example.test`, and no port, since the connection came in on 80.
- **`/primary/`**: `server_name_in_redirect on` put the primary name, the first in `server_name`, `example.test`, in place of the one the client used.
- **`:8092/old`**: a connection on 8092 gets `:8092` in its redirect.
- **`/noport/`**: `port_in_redirect off` left the port out, though the connection came in on 8092.
- **`/relative/`**: `absolute_redirect off` sent `/new` as it was written.

The port comes from the connection, not from the client's `Host`, and with no `Host` at all the host is the server's own address:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%header{location}\n' -H 'Host: example.test:9000' http://127.0.0.1:8092/old; curl -sS -m 10 --http1.0 -H 'Host:' -o /dev/null -w '%header{location}\n' http://127.0.0.1:8092/old
http://example.test:8092/new
http://127.0.0.1:8092/new
```
<!-- capture: the Host's port 9000 is ignored; with no Host the address 127.0.0.1 is used -->

**`-H 'Host: example.test:9000'`** claims port 9000; nginx kept the name and used its own port, 8092. **`--http1.0 -H 'Host:'`** sends an HTTP/1.0 request with no `Host` (HTTP/1.1 requires one, and nginx would answer 400); this server is the only one on 8092, so it got the request and wrote `127.0.0.1`.

That rule is where absolute redirects go wrong. A container that publishes port 8080 to nginx's 80 gets redirects to `http://host/...`, without the 8080; nginx behind a TLS terminator, which takes HTTPS and passes HTTP, sends `http://` to a client that used `https://`. `absolute_redirect off` fixes both, and every current client accepts it: [RFC 9110 section 10.2.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-10.2.2) makes `Location` a URI-reference, and "When it has the form of a relative reference ..., the final value is computed by resolving it against the target URI." A `return` with a full URL is never changed, and redirects from a proxied application are a different matter, which `proxy_redirect` handles in [[reverse-proxy-basics]].

## msie_refresh

| Syntax | Default | Context |
| --- | --- | --- |
| `msie_refresh on \| off;` | `msie_refresh off;` | `http`, `server`, `location` |

[`msie_refresh`](https://nginx.org/en/docs/http/ngx_http_core_module.html#msie_refresh) "Enables or disables issuing refreshes instead of redirects for MSIE clients." The companion of the `msie_padding` of [[serving-static-content]]:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code} %header{location}\n' http://example.test/ie/; curl -sS -m 10 -i -A 'Mozilla/4.0 (compatible; MSIE 8.0; Windows NT 6.1)' http://example.test/ie/ | tr -d '\r' | grep -v -e '^Date:' -e '^Server:'
301 http://example.test/new
HTTP/1.1 200 OK
Content-Type: text/html
Content-Length: 90
Connection: keep-alive

<html><head><meta http-equiv="Refresh" content="0; URL=/new"></head><body></body></html>
```
<!-- capture: curl's own User-Agent gets the 301; an MSIE one gets a 200 page with a refresh to /new and no Location -->

**`-A`** sets the `User-Agent`, and **`-i`** prints the headers with the body. For a client whose `User-Agent` contains `MSIE `, nginx answered its 301 with a **200** and a tiny HTML page whose `<meta http-equiv="Refresh" content="0; URL=/new">` sends the browser on at once, with no `Location` header and with the URI as written, not made absolute. In the source it applies to 301 and 302 answers made by nginx itself. No current browser says `MSIE `: Internet Explorer 11 identified itself with `Trident/7.0; rv:11.0` and Microsoft retired it in 2022, so the directive does nothing for real traffic today. Leave it off.

```console runnable
$ sudo rm /etc/nginx/conf.d/answers.conf /etc/nginx/conf.d/to-https.conf; sudo nginx -s reload
```

```mistakes
- **No `default_type` with `return 200 "text"`.** The answer goes out as `application/octet-stream` and browsers download it.
- **Expecting `error_page` to replace `return 404 "text"`.** With text, the text is sent as it is; only a bare `return 404;` goes to the error pages.
- **A 301 where the method matters.** Clients may turn a POST into a GET; use 308 (or 307).
- **Trying out a redirect as 301 in a browser.** The browser keeps it; test with curl and with 302 first.
- **`$uri` in a redirect.** It is decoded and has no query; `$request_uri` gives back what the client sent.
- **Wrong ports or `http://` behind a proxy or a port mapping.** nginx builds the Location from its own connection; set `absolute_redirect off`.
```

## Practice

```quiz
id: rt-text-type
question: "A location has `return 200 \"ok\\n\";` and the request is for `/status.json`. The server has `default_type text/plain;`. What Content-Type does the answer have?"
options:
  - "`text/plain`, from `default_type`"
  - text: "`application/json`, from the URI's extension in `mime.types`"
    correct: true
  - "None: `return` sends no Content-Type"
  - "`text/html`"
explain: "A return's text gets the type a file of that name would get; default_type applies only when the extension is unknown."
```

```quiz
id: rt-error-page
question: "The server has `error_page 404 /errors/404.html;`. Which of these answers shows that page?"
options:
  - text: "`return 404;`"
    correct: true
  - text: "`return 404 \"not here\\n\";`"
    why: "With text, the text is the body and error_page is not used."
  - "Both"
  - "Neither: return never uses error_page"
explain: "Only a bare error code goes to nginx's error handling."
```

```quiz
id: rt-444
question: "What does `return 444;` send?"
options:
  - "A status line `444` and an empty body"
  - text: "Nothing: nginx closes the connection, and the access log records 444"
    correct: true
  - "A 400 Bad Request"
  - "nginx's own error page"
explain: "curl reports error 52, Empty reply from server."
```

```quiz
id: rt-method
question: "An API endpoint moved for good, and clients POST to it. Which redirect keeps their POST a POST?"
options:
  - "301"
  - "302"
  - "303"
  - text: "308"
    correct: true
explain: "301 and 302 may be followed with a GET, 303 always is; 307 and 308 must keep the method, and 308 is the permanent one."
```

```quiz
id: rt-port
question: "nginx listens on 80 in a container, and the host publishes it as port 8080. A client asks for `http://site.test:8080/docs`, a directory. Where does nginx's slash redirect send it, with the defaults?"
options:
  - "`http://site.test:8080/docs/`"
  - text: "`http://site.test/docs/`"
    correct: true
  - "`/docs/`"
  - "`http://127.0.0.1/docs/`"
explain: "The port comes from nginx's own connection, port 80, which is left out. absolute_redirect off would send /docs/, which the client resolves against :8080."
```

```quiz
id: rt-request-uri
question: "Which line sends every request to the same path and query on https?"
options:
  - "`return 301 https://$host$uri;`"
  - text: "`return 301 https://$host$request_uri;`"
    correct: true
  - "`return 301 https://$host;`"
  - "`return https://$host$request_uri;`, which is a 301"
explain: "$uri has no query and is decoded; a URL alone makes a 302, not a 301."
```

```task
id: rt-api
title: An API's fixed answers
goal: |
  Write `/etc/nginx/conf.d/api.conf` with a server for `api.example.test` that answers, with `return` only:

  - `/health`: status 200, the text `ok`, as `text/plain`;
  - `/legacy`: status 410 with the text `legacy API removed`;
  - `/upload`: a redirect that keeps a POST a POST and is permanent, to `/v2/upload`, with a relative `Location`;
  - `/scan`: no answer at all.

  Reload.
hints:
  - "`default_type text/plain;` in the server makes the text answers `text/plain`."
  - "`absolute_redirect off;` keeps a `Location` as you wrote it; the permanent, method-keeping code is 308."
  - "The code that closes the connection is 444."
checks:
  - name: /health answers ok
    run: curl -sS -m 10 http://api.example.test/health 2>&1 | head -c 200
    expect: ok
    within: 30
  - name: /health is a 200 as text/plain
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %{content_type}' http://api.example.test/health 2>&1
    expect: 200 text/plain
  - name: /legacy is a 410 with the text
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://api.example.test/legacy 2>&1; curl -sS -m 10 http://api.example.test/legacy 2>&1 | head -n 1
    expect: |
      410
      legacy API removed
  - name: a POST to /upload gets 308 to /v2/upload, relative
    run: curl -sS -m 10 -X POST -o /dev/null -w '%{http_code} %header{location}' http://api.example.test/upload 2>&1
    expect: 308 /v2/upload
  - name: /scan closes the connection (curl exit 52)
    run: curl -s -m 10 -o /dev/null http://api.example.test/scan; echo $?
    expect: "52"
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;
      default_type text/plain;
      absolute_redirect off;

      location = /health { return 200 "ok\n"; }
      location = /legacy { return 410 "legacy API removed\n"; }
      location = /upload { return 308 /v2/upload; }
      location = /scan   { return 444; }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: rt-https
title: Everything to HTTPS
goal: |
  Write `/etc/nginx/conf.d/admin-https.conf` with a server for `admin.example.test` that answers every request with a permanent redirect to the same URL on `https`: the same host, and the path and query exactly as the client sent them, escapes included. Use no `location` in the file. Reload.
hints:
  - "A `return` at server level runs before any location is looked for."
  - "`$request_uri` is the path and query as sent; `$uri` is decoded and has no query."
checks:
  - name: a path with a query
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %header{location}' 'http://admin.example.test/users/list?page=2&sort=name' 2>&1
    expect: 301 https://admin.example.test/users/list?page=2&sort=name
    within: 30
  - name: escapes stay as sent
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %header{location}' 'http://admin.example.test/%7Eops/a%20b' 2>&1
    expect: 301 https://admin.example.test/%7Eops/a%20b
  - name: the file has no location
    run: sudo grep -c location /etc/nginx/conf.d/admin-https.conf 2>&1
    expect: "0"
solution: |
  sudo tee /etc/nginx/conf.d/admin-https.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      return 301 https://$host$request_uri;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
