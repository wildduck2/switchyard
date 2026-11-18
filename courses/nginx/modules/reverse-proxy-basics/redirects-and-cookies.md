---
id: redirects-and-cookies
title: "proxy_redirect and cookies"
summary: "An application behind nginx writes redirects and cookies from what it sees: its own address, the Host it was sent, the path it thinks it lives at. Mounted under a prefix, its Location headers point at 127.0.0.1:8081 or miss the prefix, and its cookies are scoped to the wrong path and domain. proxy_redirect rewrites Location and Refresh, by default undoing exactly what proxy_pass did; proxy_cookie_path, proxy_cookie_domain and proxy_cookie_flags fix Set-Cookie. See what the default catches and what it misses, write explicit, relative, regex and variable rules, and know the first match wins."
minutes: 35
objectives:
  - "Say what `proxy_redirect default` is built from, and see which Location values it rewrites and which it misses"
  - "Write explicit, relative and regex rules, with variables, and know the first match wins"
  - "Switch the rewriting off, and know it is not available with variables in `proxy_pass`"
  - "See the Refresh header rewritten too, and body links not"
  - "Rewrite a cookie's path with `proxy_cookie_path` and its domain with `proxy_cookie_domain`"
  - "Add and remove `Secure`, `HttpOnly` and `SameSite` with `proxy_cookie_flags`"
sources:
  - title: "nginx: proxy_redirect"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_redirect
  - title: "nginx: proxy_cookie_path"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cookie_path
  - title: "nginx: proxy_cookie_domain"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cookie_domain
  - title: "nginx: proxy_cookie_flags"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cookie_flags
  - title: "nginx: absolute_redirect"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#absolute_redirect
  - title: "nginx: CHANGES (proxy_cookie_flags 1.19.3, variables in its flags 1.19.8)"
    url: https://nginx.org/en/CHANGES
  - title: "RFC 6265: HTTP State Management (Set-Cookie attributes)"
    url: https://www.rfc-editor.org/rfc/rfc6265.html#section-4.1
  - title: "Apache httpd: ProxyPassReverse and ProxyPassReverseCookiePath"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy.html#proxypassreverse
---

## A back end's redirects

An application that redirects writes a `Location` header, and it writes it from what it knows: the address it listens on, the `Host` it received, the path it believes it is served at. Behind nginx at a prefix, all three can be wrong. labapp has no redirects of its own, but `/headers?NAME=VALUE` answers with any header, `Location` included, which is all nginx looks at: it rewrites the header whatever the status.

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test;

    location /one/ {
        proxy_pass http://127.0.0.1:8081/;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/one/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for l in http://127.0.0.1:8081/login http://localhost:8081/login /login https://www.example.org/; do printf '%-28s -> %s\n' "$l" "$(curl -sS -m 10 -o /dev/null -w '%header{location}' "http://example.test/one/headers?Location=$l")"; done
http://127.0.0.1:8081/login  -> http://example.test/one/login
http://localhost:8081/login  -> http://localhost:8081/login
/login                       -> /login
https://www.example.org/     -> https://www.example.org/
```
<!-- capture: only the first is rewritten, and made absolute with example.test -->

`-w '%header{location}'` prints the response's `Location` header after the transfer. Each line is what the back end sent and what the client got:

- **`http://127.0.0.1:8081/login`** became **`http://example.test/one/login`**. A client sent to 127.0.0.1:8081 would reach nothing, or the application directly, past nginx.
- **`http://localhost:8081/login`** went through unchanged: the same back end under another name, and the default rule did not recognize it.
- **`/login`** went through unchanged. The browser resolves it against the page, to `http://example.test/login`, without the `/one/` prefix, and lands outside the application.
- **`https://www.example.org/`**, a redirect elsewhere, unchanged, as it should be.

The rewriting is [`proxy_redirect`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_redirect):

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_redirect default;` `proxy_redirect off;` `proxy_redirect redirect replacement;` | `proxy_redirect default;` | `http`, `server`, `location` |

"Sets the text that should be changed in the "Location" and "Refresh" header fields of a proxied server response." A rule is a `redirect` string and its `replacement`: a `Location` that starts with the string has that part replaced. **`default`** is the rule `proxy_pass` implies, built from the location and the address: "The default replacement specified by the default parameter uses the parameters of the location and proxy_pass directives." Here it is

```
proxy_redirect http://127.0.0.1:8081/ /one/;
```

the exact undoing of what `proxy_pass` did: what the back end calls `http://127.0.0.1:8081/` the client calls `/one/`. Without a URI part in `proxy_pass` it is `proxy_redirect http://127.0.0.1:8081/ /;`. It matches the text of the address as written, so `localhost` for `127.0.0.1`, or a different port, is not recognized.

The replacement `/one/` has no host: "A server name may be omitted in the replacement string ... then the primary server's name and port, if different from 80, will be inserted." In practice a rewritten `Location` that starts with `/` is finished the way nginx finishes its own redirects ([[rewrites-and-redirects]]): with the name the client used, unless `server_name_in_redirect on`, the port when it is not the default, and not at all with `absolute_redirect off`. A `Location` no rule matched is never touched, which is why `/login` stayed relative.

## Writing the rules

Several rules can stand at one level, `default` among them, and "If several directives can be applied to the header fields of a proxied server response, the first matching directive will be chosen."

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test;

    location /one/ {
        proxy_pass     http://127.0.0.1:8081/;
        proxy_redirect default;
        proxy_redirect http://localhost:8081/ /one/;
        proxy_redirect / /one/;
    }
    location /two/ {
        proxy_pass     http://127.0.0.1:8081/;
        proxy_redirect ~^http://[^/]+:8081/(.*)$ /two/$1;
    }
    location /raw/ {
        proxy_pass     http://127.0.0.1:8081/;
        proxy_redirect off;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/raw/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in one two raw; do echo "== /$p/"; for l in http://127.0.0.1:8081/login http://localhost:8081/login /login https://www.example.org/; do printf '%-28s -> %s\n' "$l" "$(curl -sS -m 10 -o /dev/null -w '%header{location}' "http://example.test/$p/headers?Location=$l")"; done; done
== /one/
http://127.0.0.1:8081/login  -> http://example.test/one/login
http://localhost:8081/login  -> http://example.test/one/login
/login                       -> http://example.test/one/login
https://www.example.org/     -> https://www.example.org/
== /two/
http://127.0.0.1:8081/login  -> http://example.test/two/login
http://localhost:8081/login  -> http://example.test/two/login
/login                       -> /login
https://www.example.org/     -> https://www.example.org/
== /raw/
http://127.0.0.1:8081/login  -> http://127.0.0.1:8081/login
http://localhost:8081/login  -> http://localhost:8081/login
/login                       -> /login
https://www.example.org/     -> https://www.example.org/
```
<!-- capture: /one/ fixes the first three, /two/ the two absolute ones, /raw/ nothing -->

- **`/one/`** has three rules, tried in order. `default` catches the address as written; `http://localhost:8081/ /one/` catches the other name; and **`proxy_redirect / /one/;`** catches every relative `Location` starting with `/`, and the docs' own form of it, `proxy_redirect / /;`, adds host names to relative redirects without changing the path. The external redirect starts with neither, and passes. One trap: an application that already knows its prefix and sends `/one/x` would now get `/one/one/x`; prefix rules suit applications that believe they live at `/`.
- **`/two/`** uses a regular expression (1.1.11): "redirect should either start with the "~" symbol for a case-sensitive matching, or with the "~*" symbols for case-insensitive matching", and the replacement may use its captures. `~^http://[^/]+:8081/(.*)$` matches any host on port 8081, so both absolute forms are fixed with one rule. A rule of its own at this level means no `default` here.
- **`/raw/`**: "The off parameter cancels the effect of the proxy_redirect directives inherited from the previous configuration level", the default included. The back end's internal address reaches the client.

Both sides of a rule take variables. The case that comes up most: TLS ends at nginx, the application sees plain HTTP and writes `http://` redirects, and `proxy_redirect http://$host/ https://$host/;` turns them into `https://` ones. Better still, send it `X-Forwarded-Proto` (the third lesson) and let it write the right ones. The [docs](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_redirect) also show `proxy_redirect http://$proxy_host:8000/ /;`, the address from a variable. One limit: "The default parameter is not permitted if proxy_pass is specified using variables", and with variables in `proxy_pass` there is no implied default either, so such a location rewrites nothing unless it has rules of its own.

## Refresh, and what is not rewritten

`Refresh` is the other header the rules apply to, an older way to redirect after a delay. nginx rewrites the URL after its `url=`:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%header{refresh}\n' 'http://example.test/one/headers?Refresh=5;%20url=http://127.0.0.1:8081/next'
5; url=/one/next
```
<!-- capture: the url part rewritten to /one/next, and not made absolute -->

`%20` is the space in `5; url=...`, encoded for the URL. The rewritten `Refresh` stays relative: only `Location` is completed with a host.

Nothing else is rewritten. Absolute links in the application's HTML, JavaScript and JSON still say `http://127.0.0.1:8081/` or lack the prefix. `sub_filter` can patch them ([[compression-and-response-filters]]), but the lasting fix is in the application: let it build URLs from the `Host`, `X-Forwarded-Proto` and `X-Forwarded-Host` nginx sends, or tell it its public prefix. Apache httpd's `ProxyPassReverse` is the same tool as `proxy_redirect`, for "the Location, Content-Location and URI headers on HTTP redirect responses".

## Cookies

A `Set-Cookie` header carries attributes that scope the cookie ([RFC 6265](https://www.rfc-editor.org/rfc/rfc6265.html#section-4.1)): `Path`, the URL paths it is sent back for; `Domain`, the hosts; and the flags `Secure` (HTTPS only), `HttpOnly` (hidden from JavaScript) and `SameSite` (whether it goes with requests from other sites). An application at `/` behind `/one/` scopes its cookies to `/`, the whole site, and one that knows itself as `app.internal` names that domain, which the browser rejects for `example.test`. Three directives fix them:

| Syntax | Default | Since |
| --- | --- | --- |
| `proxy_cookie_path off;` `proxy_cookie_path path replacement;` | `proxy_cookie_path off;` | 1.1.15 |
| `proxy_cookie_domain off;` `proxy_cookie_domain domain replacement;` | `proxy_cookie_domain off;` | 1.1.15 |
| `proxy_cookie_flags off \| cookie [flag ...];` | `proxy_cookie_flags off;` | 1.19.3 |

All three take `http`, `server` and `location`, several lines at one level with the first match winning, `off` to cancel the inherited ones, and `~` (and `~*` for paths) for regular expressions with captures, like `proxy_redirect`. What the back end sends first:

```console runnable
$ for q in 'cookie?session=abc' 'headers?Set-Cookie=pref%3Ddark%3B%20Domain%3Dapp.internal%3B%20Path%3D%2F'; do curl -sS -m 10 -D - -o /dev/null "http://example.test/one/$q" | tr -d '\r' | grep -i '^set-cookie:'; done
Set-Cookie: session=abc; Path=/
Set-Cookie: pref=dark; Domain=app.internal; Path=/
```
<!-- capture: the two cookies as app1 sends them -->

`/cookie?session=abc` is labapp's own cookie endpoint, which always adds `Path=/`; `/headers` sends a `Set-Cookie` of any shape, its value URL-encoded in the query (`%3D` is `=`, `%3B` is `;`, `%2F` is `/`). Now the three directives in `/one/`:

```console runnable
$ sudo sed -i 's|^        proxy_redirect / /one/;|&\n        proxy_cookie_path   / /one/;\n        proxy_cookie_domain app.internal $host;\n        proxy_cookie_flags  ~ httponly samesite=lax;|' /etc/nginx/conf.d/app.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -D - -o /dev/null 'http://example.test/one/cookie?session=abc' 2>/dev/null | grep -q 'Path=/one/' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for q in 'cookie?session=abc' 'headers?Set-Cookie=pref%3Ddark%3B%20Domain%3Dapp.internal%3B%20Path%3D%2F'; do curl -sS -m 10 -D - -o /dev/null "http://example.test/one/$q" | tr -d '\r' | grep -i '^set-cookie:'; done
Set-Cookie: session=abc; Path=/one/; HttpOnly; SameSite=Lax
Set-Cookie: pref=dark; Domain=example.test; Path=/one/; HttpOnly; SameSite=Lax
```
<!-- capture: Path=/one/ on both, Domain=example.test, and the two flags added; check the case and order nginx writes them in -->

- **[`proxy_cookie_path`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cookie_path) `/ /one/`** replaced the start of the path: `Path=/` became `Path=/one/`, and a `Path=/cart` would become `/one/cart`. The docs' example goes the other way: `proxy_cookie_path /two/ /;` turns `path=/two/some/uri/` into `path=/some/uri/`.
- **[`proxy_cookie_domain`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cookie_domain) `app.internal $host`**: the domain the back end knows replaced by the one the client asked for. "A dot at the beginning of the domain and replacement strings and the domain attribute is ignored. Matching is case-insensitive." A cookie with no `Domain`, like `session`, is left alone, and is then scoped to the exact host, which is usually right.
- **[`proxy_cookie_flags`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cookie_flags) `~ httponly samesite=lax`**: the cookie name `~` is a regular expression matching every cookie, and the flags were added at the end. "The secure, httponly, samesite=strict, samesite=lax, samesite=none parameters add the corresponding flags. The nosecure, nohttponly, nosamesite parameters remove the corresponding flags." The flags take variables since 1.19.8.

`secure` is left out here because the lab's site is plain HTTP, and a browser refuses a `Secure` cookie set over plain HTTP from anywhere but `localhost`. Behind HTTPS, `proxy_cookie_flags ~ secure httponly samesite=lax;` is the line that hardens every cookie of an application you cannot change. One cookie can have its own line before the catch-all, since the first match wins: the docs' `proxy_cookie_flags one httponly; proxy_cookie_flags ~ nosecure samesite=strict;`. Apache's `ProxyPassReverseCookiePath` and `ProxyPassReverseCookieDomain` are the same two rewrites.

```console runnable
$ sudo rm /etc/nginx/conf.d/app.conf; sudo nginx -s reload
```

```mistakes
- **Relying on `default` when the application names itself differently.** It matches the `proxy_pass` text only; add a rule for `localhost` or use a regex.
- **Forgetting relative redirects.** `/login` from an application mounted at `/one/` leaves the prefix; add `proxy_redirect / /one/;`.
- **A prefix rule for an application that knows its prefix.** `/one/x` becomes `/one/one/x`.
- **`proxy_redirect default` with variables in `proxy_pass`.** Not permitted, and nothing is rewritten without rules.
- **Expecting links in the page to change.** Only `Location` and `Refresh` are rewritten.
- **`proxy_cookie_flags ~ secure` on a plain HTTP site.** The browser drops the cookie.
```

## Practice

```quiz
id: rc-default
question: "`location /app/ { proxy_pass http://10.0.0.5:3000/; }`. What rule does `proxy_redirect default` mean here?"
options:
  - "`proxy_redirect / /app/;`"
  - text: "`proxy_redirect http://10.0.0.5:3000/ /app/;`"
    correct: true
  - "`proxy_redirect http://10.0.0.5:3000/ /;`"
  - "No rule: default means off"
explain: "It undoes exactly what proxy_pass did: the address as written becomes the location's prefix."
```

```quiz
id: rc-miss
question: "With that default, which Location headers from the back end are left unchanged? Choose all that apply."
options:
  - "`http://10.0.0.5:3000/login`"
  - text: "`http://localhost:3000/login`"
    correct: true
  - text: "`/login`"
    correct: true
  - text: "`https://accounts.example.org/`"
    correct: true
explain: "The default matches the proxy_pass text only; other names and relative paths need rules of their own."
```

```quiz
id: rc-first
question: "The server `example.test` has `location /shop/` with, in this order, `proxy_pass http://127.0.0.1:8081/;`, `proxy_redirect / /shop/;` and `proxy_redirect default;`. The back end sends `Location: http://127.0.0.1:8081/cart`. What does the client get?"
options:
  - text: "`http://example.test/shop/cart`: the first rule does not match, the default does"
    correct: true
  - "`/shop/http://127.0.0.1:8081/cart`"
  - "`http://127.0.0.1:8081/cart`"
  - "nginx -t fails: default must come first"
explain: "`/` does not match a Location starting with `http:`; the first rule that matches is used."
```

```quiz
id: rc-off
question: "What does `proxy_redirect off;` in a location do?"
options:
  - "Removes the Location header"
  - text: "Cancels every inherited rule and the default, so Location passes as the back end wrote it"
    correct: true
  - "Turns redirects into 200 answers"
  - "Makes redirects relative"
explain: "Rules written after it at the same level still apply."
```

```quiz
id: rc-path
question: "The back end sends `Set-Cookie: id=1; Path=/` and the location has `proxy_cookie_path / /shop/;`. What does the client get?"
options:
  - text: "`Set-Cookie: id=1; Path=/shop/`"
    correct: true
  - "`Set-Cookie: id=1; Path=/`"
  - "Two Set-Cookie headers"
  - "`Set-Cookie: id=1; Path=/shop/; Domain=shop`"
explain: "The start of the path that matches is replaced."
```

```quiz
id: rc-flags
question: "Which line adds HttpOnly and Secure to every cookie the back end sets?"
options:
  - "`proxy_cookie_path ~ secure httponly;`"
  - text: "`proxy_cookie_flags ~ secure httponly;`"
    correct: true
  - "`add_header Set-Cookie \"secure; httponly\";`"
  - "`proxy_cookie_domain ~ secure;`"
explain: "`~` as the cookie name is a regular expression that matches every cookie."
```

```task
id: rc-redirects
title: Redirects under /portal/
goal: |
  `app1` runs on 127.0.0.1:8081, and the setup writes `/etc/nginx/conf.d/portal.conf`: `shop.example.test` serves the application under `/portal/` with `proxy_pass http://127.0.0.1:8081/;`. The application writes its redirects in two ways: `http://localhost:8081/...` and relative ones such as `/login`. Change the file so that both reach the client as `http://shop.example.test/portal/...`, and a redirect to another site, `https://www.example.org/`, passes unchanged. `/portal/headers?Location=VALUE` makes app1 send `Location: VALUE`. Reload.
setup: |
  nlab backends 1 > /dev/null
  sudo tee /etc/nginx/conf.d/portal.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;

      location /portal/ {
          proxy_pass http://127.0.0.1:8081/;
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "The default rule only knows `http://127.0.0.1:8081/`."
  - "`proxy_redirect http://localhost:8081/ /portal/;` and `proxy_redirect / /portal/;`."
checks:
  - name: http://localhost:8081/login becomes http://shop.example.test/portal/login
    run: curl -sS -m 10 -o /dev/null -w '%header{location}' 'http://shop.example.test/portal/headers?Location=http://localhost:8081/login' 2>&1
    expect: http://shop.example.test/portal/login
    within: 30
  - name: /login becomes http://shop.example.test/portal/login
    run: curl -sS -m 10 -o /dev/null -w '%header{location}' 'http://shop.example.test/portal/headers?Location=/login' 2>&1
    expect: http://shop.example.test/portal/login
  - name: a redirect to another site is unchanged
    run: curl -sS -m 10 -o /dev/null -w '%header{location}' 'http://shop.example.test/portal/headers?Location=https://www.example.org/' 2>&1
    expect: https://www.example.org/
solution: |
  sudo tee /etc/nginx/conf.d/portal.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;

      location /portal/ {
          proxy_pass     http://127.0.0.1:8081/;
          proxy_redirect http://localhost:8081/ /portal/;
          proxy_redirect / /portal/;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: rc-cookies
title: Cookies for /portal/
goal: |
  `app1` runs on 127.0.0.1:8081, and the setup writes `/etc/nginx/conf.d/portal.conf` as in the last task. The application scopes its cookies to `Path=/` and, for some, `Domain=app.internal`. Change the file so that every cookie from `/portal/` reaches the browser with its path under `/portal/` instead of `/`, `Domain=app.internal` replaced by the host the client asked for, and the `HttpOnly` flag. `/portal/cookie?cart=7` sets a plain cookie, and `/portal/headers?Set-Cookie=pref%3Ddark%3B%20Domain%3Dapp.internal%3B%20Path%3D%2F` one with a domain. Reload.
setup: |
  nlab backends 1 > /dev/null
  sudo tee /etc/nginx/conf.d/portal.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;

      location /portal/ {
          proxy_pass http://127.0.0.1:8081/;
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "`proxy_cookie_path / /portal/;`"
  - "`proxy_cookie_domain app.internal $host;` and `proxy_cookie_flags ~ httponly;`"
checks:
  - name: the plain cookie gets Path=/portal/ and HttpOnly
    run: |
      curl -sS -m 10 -D - -o /dev/null 'http://shop.example.test/portal/cookie?cart=7' 2>&1 | tr -d '\r' | grep -i '^set-cookie:' | tr 'A-Z' 'a-z' | grep -o -e 'path=[^;]*' -e 'domain=[^;]*' -e 'httponly'
    expect: |
      path=/portal/
      httponly
    within: 30
  - name: the cookie with a domain gets the client's host
    run: |
      curl -sS -m 10 -D - -o /dev/null 'http://shop.example.test/portal/headers?Set-Cookie=pref%3Ddark%3B%20Domain%3Dapp.internal%3B%20Path%3D%2F' 2>&1 | tr -d '\r' | grep -i '^set-cookie:' | tr 'A-Z' 'a-z' | grep -o -e 'path=[^;]*' -e 'domain=[^;]*' -e 'httponly'
    expect: |
      domain=shop.example.test
      path=/portal/
      httponly
solution: |
  sudo tee /etc/nginx/conf.d/portal.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;

      location /portal/ {
          proxy_pass          http://127.0.0.1:8081/;
          proxy_cookie_path   / /portal/;
          proxy_cookie_domain app.internal $host;
          proxy_cookie_flags  ~ httponly;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
