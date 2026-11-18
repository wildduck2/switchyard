---
id: header-inheritance
title: "Inheritance in depth"
summary: "Each level of a configuration keeps two things for the headers module: its own list of add_header lines, and the rule, add_header_inherit, for taking its parent's. Both flow down when the configuration loads. Follow them through http, server and location on a live site: a server with one header of its own drops every site-wide one, merge appends the levels in a fixed order, and off, inherited like any value, silences levels that have no list of their own. Then audit a site in one loop, read the errors, and pick a pattern that fits your nginx version."
minutes: 30
objectives:
  - "Say what the headers module keeps per level, the list and the rule, and how each is merged from the level above"
  - "Set headers for every server at `http` level from a file in `conf.d`, and see a server with its own `add_header` lose them"
  - "Predict the headers and their order under `add_header_inherit merge` across three levels (1.29.3)"
  - "Explain why `add_header_inherit off` in a server silences its locations, and give them back a rule of their own"
  - "Audit what every path of a site sends with one loop, since `nginx -T` shows directives, not results"
  - "Read the duplicate and invalid-value errors, and know which nginx versions have the directive"
sources:
  - title: "nginx: add_header_inherit"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_header_inherit
  - title: "nginx: add_header"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_header
  - title: "nginx: add_trailer_inherit"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_trailer_inherit
  - title: "nginx source: ngx_http_headers_merge_conf(), src/http/modules/ngx_http_headers_filter_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_headers_filter_module.c
  - title: "nginx source: ngx_conf_set_enum_slot(), src/core/ngx_conf_file.c (the duplicate and invalid-value errors)"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_conf_file.c
  - title: "nginx: CHANGES (1.29.3: add_header_inherit and add_trailer_inherit)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx: CHANGES-1.30 (the stable branch that carries 1.29.x)"
    url: https://nginx.org/en/CHANGES-1.30
---

## Two settings per level

[[the-configuration-language]] showed the trap once: a server sets two security headers, a location adds one of its own, and the location loses the two. This lesson takes the mechanism apart, because with `add_header_inherit` (1.29.3) there are more cases than one, and some are not what the words suggest.

For every level, `http`, each `server`, each `location` and each `if` inside a location, the headers module keeps two settings:

- **the list**: the `add_header` lines written at that level, in order;
- **the rule**: that level's `add_header_inherit`, `on`, `merge` or `off`, or nothing if it has none.

When the configuration loads, `ngx_http_headers_merge_conf()` fills each level from its parent, top down, in two steps:

1. **The rule** is merged like any single value: a level that set none takes its parent's, and if no level set one, it is `on`. As the [docs](https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_header_inherit) put it, "The inheritance rules themselves are inherited in a standard way."
2. **The list**: unless the rule is `off` or the parent has no list, a level with no list of its own takes the parent's whole list; a level with a list of its own takes nothing, unless the rule is `merge`, which appends the parent's list after its own.

Three consequences follow, and the rest of the lesson shows each one:

| The level's rule | It has its own `add_header` lines | It has none |
| --- | --- | --- |
| `on` (the default) | only its own | the parent's list |
| `merge` | its own, then the parent's | the parent's list |
| `off` | only its own | **nothing** |

The parent's list is itself already merged, so under `merge` all the way down a location sends its own lines, then its server's, then `http`'s.

## The http level, from conf.d

The stock `nginx.conf` includes `/etc/nginx/conf.d/*.conf` inside its `http { }` block, so a file there that holds directives outside any `server` sets them at `http` level, for every server. Here one header goes to the whole site, and one server has headers of its own:

```console runnable
$ echo 'add_header X-Site lab always;' | sudo tee /etc/nginx/conf.d/00-site.conf > /dev/null

$ sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name shop.example.test;
>     default_type text/plain;
>     add_header X-Server shop always;
>
>     location / {
>         return 200 "home\n";
>     }
>     location /api/ {
>         add_header X-Api v1 always;
>         return 200 "api\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

Checking three paths by hand each time gets tedious, so a small script prints the names of the `X-` headers each URL sends:

```console runnable
$ cat > ~/lab/audit.sh <<'EOF'
> for u in "$@"; do
>     printf '%-32s' "$u"
>     curl -sS -m 10 -D - -o /dev/null "$u" | tr -d '\r' | grep -i '^x-' | cut -d: -f1 | tr '\n' ' '
>     echo
> done
> EOF

$ i=0; until curl -sS -m 10 http://shop.example.test/api/ 2>/dev/null | grep -qx api || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; sh ~/lab/audit.sh http://localhost/ http://shop.example.test/ http://shop.example.test/api/
http://localhost/               X-Site 
http://shop.example.test/       X-Server 
http://shop.example.test/api/   X-Api 
```
<!-- capture: X-Site on localhost only, X-Server on shop /, X-Api on /api/ -->

- **`printf '%-32s'`** prints the URL padded to 32 characters; **`cut -d: -f1`** keeps each header's name, and **`tr '\n' ' '`** puts the names on one line.
- **`http://localhost/`** is the stock `default.conf` server. It has no `add_header`, nor has its `location /`, so both took `http`'s list: `X-Site`.
- **`shop.example.test/`** has no `X-Site`. Its server has one `add_header` of its own, so under the default rule it took nothing from `http`, and its `location /` took the server's list. This is the trap one level up from the one [[the-configuration-language]] showed, and it is the common one in real sites: the site-wide security headers live in `http`, and the first server that adds a header of its own quietly drops all of them.
- **`/api/`** has only `X-Api`: its own list, nothing from above.

## merge, top down

The rule written once at `http` reaches every level below:

```console runnable
$ printf 'add_header X-Site lab always;\nadd_header_inherit merge;\n' | sudo tee /etc/nginx/conf.d/00-site.conf > /dev/null; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -D - -o /dev/null http://shop.example.test/ 2>/dev/null | grep -qi '^x-site' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; sh ~/lab/audit.sh http://localhost/ http://shop.example.test/ http://shop.example.test/api/
http://localhost/               X-Site 
http://shop.example.test/       X-Server X-Site 
http://shop.example.test/api/   X-Api X-Server X-Site 
```
<!-- capture: the three lists, own headers first, then the server's, then http's -->

[`add_header_inherit`](https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_header_inherit):

| Syntax | Default | Context |
| --- | --- | --- |
| `add_header_inherit on \| off \| merge;` | `add_header_inherit on;` | `http`, `server`, `location`, `if in location` |

"The merge parameter enables appending values from the previous level to the values defined at the current level." Read the order: `/api/` sends its own `X-Api`, then the server's `X-Server`, then `http`'s `X-Site`, because the server's list had already been merged with `http`'s when `/api/` took it. Two things `merge` does not do: it does not remove a header that two levels both add, which is then sent twice; and it cannot take one inherited header away. For that there is `off`.

## off, and what it takes with it

A server that should not send the site-wide headers is a reason for `off`. Add it to the shop's server, after its own header:

```console runnable
$ sudo sed -i 's/^    add_header X-Server shop always;/&\n    add_header_inherit off;/' /etc/nginx/conf.d/shop.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -D - -o /dev/null http://shop.example.test/api/ 2>/dev/null | grep -ci '^x-site')" = 0 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; sh ~/lab/audit.sh http://localhost/ http://shop.example.test/ http://shop.example.test/api/
http://localhost/               X-Site 
http://shop.example.test/       
http://shop.example.test/api/   X-Api 
```
<!-- capture: shop / sends no X- header at all; /api/ only X-Api -->

`sed`'s `&` is the matched line, so the replacement writes it back followed by a new line with the directive. The result is surprising the first time: `shop.example.test/` now sends **nothing**, not even the server's own `X-Server`. Walk the two steps:

- The server has the rule `off` and its list `[X-Server]`: it refuses `http`'s list, as asked.
- `location /` has no rule, so it takes its parent's, `off`. Under `off` it takes no list from its parent, and it has none of its own, so it has nothing.
- `/api/` also took `off`, so it keeps its own `X-Api` and nothing more.

The server's own `add_header` lines now reach no request at all, because every request to this server ends in one of its locations. `off` means "nothing from above" for the level that says it *and* for every level below that does not say otherwise. To have the server refuse `http`'s headers but pass its own down, give the locations a rule of their own:

```console runnable
$ sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name shop.example.test;
>     default_type text/plain;
>     add_header X-Server shop always;
>     add_header_inherit off;
>
>     location / {
>         add_header_inherit merge;
>         return 200 "home\n";
>     }
>     location /api/ {
>         add_header_inherit merge;
>         add_header X-Api v1 always;
>         return 200 "api\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -D - -o /dev/null http://shop.example.test/ 2>/dev/null | grep -qi '^x-server' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; sh ~/lab/audit.sh http://localhost/ http://shop.example.test/ http://shop.example.test/api/
http://localhost/               X-Site 
http://shop.example.test/       X-Server 
http://shop.example.test/api/   X-Api X-Server 
```
<!-- capture: X-Server on both shop paths, X-Api first on /api/, X-Site on localhost only -->

`merge` in a location with no list of its own is the same as `on`: it takes the parent's list. In `/api/` it appends the server's line after its own. Usually `off` belongs where it stops, in the one location that must drop what is above it, such as a page meant to be framed by another site, which then repeats the inherited headers it keeps.

An `if` block inside a location is a level too, and the same two steps apply to it: an `if` with an `add_header` of its own drops the location's list, the trap [[rewrites-and-redirects]] showed, unless it says `add_header_inherit merge;`.

## Audit, do not read

`nginx -T` prints every directive with the file it came from ([[the-configuration-language]]), but not the list any location ends up with: that is worked out by the merge, and the merge depends on rules that may be written in another file. The only reliable check is to ask each path, as `audit.sh` does. A site's list of paths that must carry its security headers, run after every change, is a cheap test ([[config-management-and-testing]] puts such checks in CI). gixy-ng's Header Redefinition check reads the configuration for levels that drop inherited headers ([[hardening-nginx]]).

## Errors and versions

The rule is one value per level, and `conf.d` files at `http` level share one level:

```console runnable
$ echo 'add_header_inherit on;' | sudo tee /etc/nginx/conf.d/01-other.conf > /dev/null; sudo nginx -t
nginx: [emerg] "add_header_inherit" directive is duplicate in /etc/nginx/conf.d/01-other.conf:1
nginx: configuration file /etc/nginx/nginx.conf test failed

$ echo 'add_header_inherit yes;' | sudo tee /etc/nginx/conf.d/01-other.conf > /dev/null; sudo nginx -t; sudo rm /etc/nginx/conf.d/01-other.conf
nginx: [emerg] invalid value "yes" in /etc/nginx/conf.d/01-other.conf:1
nginx: configuration file /etc/nginx/nginx.conf test failed
```

- **`is duplicate`**: `00-site.conf` already set the rule at `http` level, and `01-other.conf`, read after it, sets it again at the same level. Keep the site-wide rule in one file.
- **`invalid value "yes"`**: only `on`, `off` and `merge` are accepted (in any letter case).

`add_header_inherit` and `add_trailer_inherit` appeared in 1.29.3 (28 Oct 2025), mainline. The 1.30 stable branch carries everything from 1.29.x, so 1.30.0 and later have them. Ubuntu 26.04's own nginx, 1.28.3, does not: on it, the same file fails with `unknown directive "add_header_inherit"`. A configuration that must load on both uses the older way, a snippet with the shared lines included at every level that has headers of its own ([[the-configuration-language]] showed it).

Two more lists follow the same "a level with its own drops the parent's" rule, without an `_inherit` switch or with one: `add_trailer`, whose `add_trailer_inherit` works exactly like this lesson's directive (the trailers lesson), and `proxy_hide_header`, whose list of back-end headers to hide is replaced by a level that hides one of its own (the back end lesson).

| You want | Write |
| --- | --- |
| Headers on every response of every server, whatever a level adds | the headers with `always` and `add_header_inherit merge;` in one `http`-level file |
| A location that drops one inherited header | `add_header_inherit off;` there, and the headers it keeps repeated |
| A server that drops the site-wide headers but passes its own down | `off` in the server and `merge` (or `on`) in each of its locations |
| A configuration that also loads on 1.28 | a snippet included at each level |

```console runnable
$ sudo rm /etc/nginx/conf.d/00-site.conf /etc/nginx/conf.d/shop.conf; sudo nginx -s reload
```

```mistakes
- **Adding one header to a server under site-wide `http` headers.** The server drops them all, under the default rule.
- **`add_header_inherit off;` in a server.** Its locations inherit `off` and send nothing, not even the server's own headers; set a rule in each location.
- **Expecting `merge` to remove duplicates or one header.** It only appends; use `off` and repeat what you keep.
- **Setting the rule in two `conf.d` files.** Both are `http` level: `is duplicate`.
- **Trusting `nginx -T` to show what a path sends.** It shows directives; ask the path.
- **Using `add_header_inherit` on 1.28.** It is 1.29.3 and later; use a snippet there.
```

## Practice

```quiz
id: hi-order
question: "`http` has `add_header X-A 1;` and `add_header_inherit merge;`, the server `add_header X-B 1;`, the location `add_header X-C 1;`. What does the location send, in order?"
options:
  - "X-A, X-B, X-C"
  - text: "X-C, X-B, X-A"
    correct: true
  - "Only X-C"
  - "X-C and X-A, but not X-B"
explain: "merge appends the parent's list after the level's own, and the parent's list was already merged."
```

```quiz
id: hi-server-own
question: "`http` sets two security headers with the default rule. A server adds `add_header X-Server 1;`. What do its locations without add_header send?"
options:
  - "The two security headers and X-Server"
  - text: "Only X-Server"
    correct: true
  - "Only the two security headers"
  - "Nothing"
explain: "The server has a list of its own, so under on it takes nothing from http, and its locations take its list."
```

```quiz
id: hi-off
question: "A server has `add_header X-S 1;` and `add_header_inherit off;`. Its `location /` has no headers module directives. What does `/` send?"
options:
  - "X-S"
  - "X-S and the http-level headers"
  - text: "No added header at all"
    correct: true
  - "nginx -t refuses off without a list"
explain: "The location inherits the rule off, takes no list from its parent, and has none of its own."
```

```quiz
id: hi-conf-d
question: "Why does a file in `/etc/nginx/conf.d/` holding only `add_header X-A 1;` affect every server?"
options:
  - "conf.d files are applied to each server separately"
  - text: "The stock nginx.conf includes conf.d inside its http block, so the line is at http level"
    correct: true
  - "add_header outside a server is always global"
  - "It does not; nginx -t refuses it"
explain: "Directives outside any server in a conf.d file are http-level directives."
```

```quiz
id: hi-version
question: "A configuration with `add_header_inherit merge;` is loaded by Ubuntu 26.04's own nginx 1.28.3. What happens?"
options:
  - "It loads, and merge acts like on"
  - text: "nginx -t fails with unknown directive \"add_header_inherit\""
    correct: true
  - "It loads with a warning"
  - "It loads, and merge works as in 1.31"
explain: "The directive appeared in 1.29.3; 1.30 stable has it, 1.28 does not."
```

```task
id: hi-site-policy
title: A site-wide policy
goal: |
  The setup writes `/etc/nginx/conf.d/shop.conf`: a server for `shop.example.test` with its own `X-Shop: yes`, and a `/api/` location with its own `Cache-Control: no-store`. Without editing `shop.conf`, write `/etc/nginx/conf.d/00-policy.conf` so that every response of every server, errors included, carries `X-Content-Type-Options: nosniff` and `Referrer-Policy: strict-origin-when-cross-origin`, and the shop's own headers stay where they are. Reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/00-site.conf /etc/nginx/conf.d/01-other.conf /etc/nginx/conf.d/00-merge.conf /etc/nginx/conf.d/admin.conf
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      default_type text/plain;
      add_header X-Shop yes always;

      location / {
          return 200 "home\n";
      }
      location /api/ {
          add_header Cache-Control no-store;
          return 200 "api\n";
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "A file in `conf.d` with lines outside any `server` is at `http` level."
  - "The shop's server has a header of its own, so under the default rule it takes nothing from `http`: the rule has to change, in the same file."
checks:
  - name: a 404 from the default server carries both
    run: |
      curl -sS -m 10 -D - -o /dev/null http://localhost/nope 2>&1 | tr -d '\r' | grep -i -e '^x-content-type-options:' -e '^referrer-policy:' | tr 'A-Z' 'a-z' | LC_ALL=C sort
    expect: |
      referrer-policy: strict-origin-when-cross-origin
      x-content-type-options: nosniff
    within: 30
  - name: shop / carries both and X-Shop
    run: |
      curl -sS -m 10 -D - -o /dev/null http://shop.example.test/ 2>&1 | tr -d '\r' | grep -i -e '^x-content-type-options:' -e '^referrer-policy:' -e '^x-shop:' | tr 'A-Z' 'a-z' | LC_ALL=C sort
    expect: |
      referrer-policy: strict-origin-when-cross-origin
      x-content-type-options: nosniff
      x-shop: yes
  - name: shop /api/ carries both, X-Shop and its Cache-Control
    run: |
      curl -sS -m 10 -D - -o /dev/null http://shop.example.test/api/ 2>&1 | tr -d '\r' | grep -i -e '^x-content-type-options:' -e '^referrer-policy:' -e '^x-shop:' -e '^cache-control:' | tr 'A-Z' 'a-z' | LC_ALL=C sort
    expect: |
      cache-control: no-store
      referrer-policy: strict-origin-when-cross-origin
      x-content-type-options: nosniff
      x-shop: yes
  - name: shop.conf is as the setup wrote it
    run: grep -c -i -e nosniff -e add_header_inherit -e referrer /etc/nginx/conf.d/shop.conf 2>&1
    expect: "0"
solution: |
  sudo tee /etc/nginx/conf.d/00-policy.conf > /dev/null <<'EOF'
  add_header_inherit merge;
  add_header X-Content-Type-Options nosniff always;
  add_header Referrer-Policy strict-origin-when-cross-origin always;
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: hi-widget
title: A page another site may frame
goal: |
  The setup turns on `add_header_inherit merge;` for the whole site in `/etc/nginx/conf.d/00-merge.conf`, and writes `/etc/nginx/conf.d/admin.conf`: a server for `admin.example.test` whose responses carry `Content-Security-Policy: frame-ancestors 'none'` (no site may frame them) and `X-Content-Type-Options: nosniff`. Its `/widget/` must be framed by `http://shop.example.test`, so it adds `Content-Security-Policy: frame-ancestors http://shop.example.test`; but under `merge` it sends the server's policy too, and a browser enforces every policy it gets, so `'none'` still wins. Change `admin.conf` so that `/widget/` sends exactly one `Content-Security-Policy`, its own, and still `X-Content-Type-Options: nosniff`, while `/` is unchanged. Leave `00-merge.conf` as it is. Reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/00-site.conf /etc/nginx/conf.d/01-other.conf /etc/nginx/conf.d/00-policy.conf
  echo 'add_header_inherit merge;' | sudo tee /etc/nginx/conf.d/00-merge.conf > /dev/null
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      default_type text/plain;
      add_header Content-Security-Policy "frame-ancestors 'none'" always;
      add_header X-Content-Type-Options nosniff always;

      location / {
          return 200 "admin\n";
      }
      location /widget/ {
          add_header Content-Security-Policy "frame-ancestors http://shop.example.test" always;
          return 200 "widget\n";
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "`merge` cannot take one inherited header away."
  - "`add_header_inherit off;` in `/widget/` refuses the server's list; repeat the header you keep."
checks:
  - name: /widget/ sends its own policy once, and nosniff
    run: |
      curl -sS -m 10 -D - -o /dev/null http://admin.example.test/widget/ 2>&1 | tr -d '\r' | grep -i -e '^content-security-policy:' -e '^x-content-type-options:' | tr 'A-Z' 'a-z' | LC_ALL=C sort
    expect: |
      content-security-policy: frame-ancestors http://shop.example.test
      x-content-type-options: nosniff
    within: 30
  - name: / still forbids framing and sends nosniff
    run: |
      curl -sS -m 10 -D - -o /dev/null http://admin.example.test/ 2>&1 | tr -d '\r' | grep -i -e '^content-security-policy:' -e '^x-content-type-options:' | tr 'A-Z' 'a-z' | LC_ALL=C sort
    expect: |
      content-security-policy: frame-ancestors 'none'
      x-content-type-options: nosniff
  - name: the site-wide merge is still on
    run: cat /etc/nginx/conf.d/00-merge.conf 2>&1
    expect: "add_header_inherit merge;"
solution: |
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      default_type text/plain;
      add_header Content-Security-Policy "frame-ancestors 'none'" always;
      add_header X-Content-Type-Options nosniff always;

      location / {
          return 200 "admin\n";
      }
      location /widget/ {
          add_header_inherit off;
          add_header Content-Security-Policy "frame-ancestors http://shop.example.test" always;
          add_header X-Content-Type-Options nosniff always;
          return 200 "widget\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
