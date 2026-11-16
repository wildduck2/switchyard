---
id: if-and-its-pitfalls
title: "if, and why it is evil in a location"
summary: "if tests a variable, compares it, matches it against a regular expression or checks a file, and has no else, no and, no or and no nesting. At server level it is a plain branch that can hold only the rewrite module's directives. In a location it is a nested configuration the request switches to, which is where the old nginx wiki's 'If is evil' cases come from: headers that vanish, a try_files that stops working. Run them on 1.31.8, see which still hold, and learn the safe uses and the ways around."
minutes: 40
objectives:
  - "Write `if` with each kind of condition, and capture from its regular expression"
  - "Read the errors for `else`, `&&`, a nested `if` and a non-rewrite directive in a server-level `if`"
  - "Explain why a server-level `if` is safe and a location-level `if` is a configuration of its own"
  - "Reproduce the add_header and try_files cases of the wiki's 'If is Evil', and say which of its cases nginx has since handled"
  - "Keep to the safe uses, `return` and `rewrite ... last`, and change location with the `error_page 418` trick"
sources:
  - title: "nginx: if"
    url: https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#if
  - title: "nginx: Internal Implementation of ngx_http_rewrite_module"
    url: https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#internals
  - title: "NGINX wiki (archived): If is Evil... when used in location context"
    url: https://github.com/nginxinc/nginx-wiki/blob/master/source/start/topics/depth/ifisevil.rst
  - title: "nginx: add_header"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_header
  - title: "nginx: error_page"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#error_page
  - title: "nginx source: src/http/modules/ngx_http_rewrite_module.c (ngx_http_rewrite_if)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_rewrite_module.c
  - title: "nginx source: src/http/modules/ngx_http_try_files_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_try_files_module.c
  - title: "nginx source: src/http/modules/ngx_http_proxy_module.c (merging into an if)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_proxy_module.c
resources:
  - title: "The nginx-wiki repository, archived 2023-07-06"
    url: https://github.com/nginxinc/nginx-wiki
    kind: reference
    note: "The old wiki's source, read-only; its README points to docs.nginx.com for current documentation."
---

## if

| Syntax | Default | Context |
| --- | --- | --- |
| `if (condition) { ... }` | none | `server`, `location` |

[`if`](https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#if): "The specified condition is evaluated. If true, this module directives specified inside the braces are executed, and the request is assigned the configuration inside the if directive. Configurations inside the if directives are inherited from the previous configuration level." The conditions:

| Condition | True when |
| --- | --- |
| `($var)` | the value is not empty and not `0` ("Before version 1.0.1, any string starting with "0" was considered a false value") |
| `($var = text)`, `($var != text)` | the value is, or is not, exactly the text (the source compares bytes, so case counts) |
| `($var ~ regex)`, `($var ~* regex)` | the expression matches, case-sensitively or not; its groups become `$1` to `$9` |
| `($var !~ regex)`, `($var !~* regex)` | the expression does not match |
| `(-f path)`, `(!-f path)` | a regular file exists, or does not |
| `(-d path)`, `(!-d path)` | a directory exists, or does not |
| `(-e path)`, `(!-e path)` | "a file, directory, or symbolic link" exists, or does not |
| `(-x path)`, `(!-x path)` | an executable file exists, or does not |

The docs' examples:

```nginx
if ($http_user_agent ~ MSIE) {
    rewrite ^(.*)$ /msie/$1 break;
}

if ($http_cookie ~* "id=([^;]+)(?:;|$)") {
    set $id $1;
}

if ($request_method = POST) {
    return 405;
}

if ($slow) {
    limit_rate 10k;
}

if ($invalid_referer) {
    return 403;
}
```

The cookie expression is quoted because it holds a `;`: "If a regular expression includes the "}" or ";" characters, the whole expressions should be enclosed in single or double quotes." `$invalid_referer` comes from `valid_referers` ([[access-control-and-auth]]), and `$slow` from something that sets it, a `map` say.

## What the parser refuses

`if` is one test. There is no `else`, no `&&` or `||`, and no `if` inside an `if`. Each is a configuration error:

```console runnable
$ printf 'server {\n    listen 80;\n    server_name iftest.test;\n    if ($arg_a = 1 && $arg_b = 2) {\n        return 403;\n    }\n}\n' | sudo tee /etc/nginx/conf.d/iftest.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1
nginx: [emerg] invalid condition "$arg_a" in /etc/nginx/conf.d/iftest.conf:4

$ printf 'server {\n    listen 80;\n    server_name iftest.test;\n    if ($arg_a) {\n        return 403;\n    } else {\n        return 200;\n    }\n}\n' | sudo tee /etc/nginx/conf.d/iftest.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1
nginx: [emerg] unknown directive "else" in /etc/nginx/conf.d/iftest.conf:6

$ printf 'server {\n    listen 80;\n    server_name iftest.test;\n    if ($arg_a) {\n        if ($arg_b) {\n            return 403;\n        }\n    }\n}\n' | sudo tee /etc/nginx/conf.d/iftest.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1
nginx: [emerg] "if" directive is not allowed here in /etc/nginx/conf.d/iftest.conf:5

$ printf 'server {\n    listen 80;\n    server_name iftest.test;\n    if ($arg_debug) {\n        add_header X-Debug on;\n    }\n}\n' | sudo tee /etc/nginx/conf.d/iftest.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1; sudo rm /etc/nginx/conf.d/iftest.conf
nginx: [emerg] "add_header" directive is not allowed here in /etc/nginx/conf.d/iftest.conf:5
```
<!-- capture: the four first lines of nginx -t, and their line numbers -->

- **`&&`**: a condition is one variable, or a variable, an operator and a value. Seven words is neither, and the parser names the first.
- **`else`**: the `if` block ended at its `}`, and `else` is read as a directive of its own, which no module has.
- **`if` in `if`**: `if` is allowed in `server` and `location`, and the inside of an `if` is neither.
- **`add_header` in a server-level `if`**: the headers module allows it in "if in location", not in an `if` at server level. That difference is the subject of the rest of this lesson.

What people do for "and" is set a variable in steps, `set $flags ""; if (...) { set $flags "${flags}A"; } if (...) { set $flags "${flags}B"; } if ($flags = AB) { ... }`, which works and reads badly; a `map` on both values, the next lesson, says the same in one place.

## if at server level: a branch

In the source, an `if` directly in a `server` gets no configuration to switch to (`if_code->loc_conf = NULL` in `ngx_http_rewrite_if()`), and its inside is parsed in a context of its own, `NGX_HTTP_SIF_CONF`, that only the rewrite module's directives accept: `return`, `rewrite`, `set`, `break`, `rewrite_log` and `uninitialized_variable_warn`. So a server-level `if` cannot change any setting; it can only branch among rewrite steps, and that is safe.

```console runnable
$ mkdir -p ~/lab/admin; sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name admin.example.test;
>     root /home/learner/lab/admin;
>     default_type text/plain;
>
>     set $user guest;
>     if ($request_method = DELETE) {
>         return 405;
>     }
>     if (-f $document_root/maintenance.on) {
>         return 503 "down for maintenance\n";
>     }
>     if ($http_cookie ~* "(?:^|;\s*)user=([a-z]+)") {
>         set $user $1;
>     }
>
>     location / {
>         return 200 "hello, $user\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://admin.example.test/ 2>/dev/null | grep -q '^hello' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://admin.example.test/; curl -sS -m 10 -b 'theme=dark; user=ana' http://admin.example.test/; curl -sS -m 10 -b 'superuser=eve' http://admin.example.test/; curl -sS -m 10 -X DELETE -o /dev/null -w '%{http_code}\n' http://admin.example.test/
hello, guest
hello, ana
hello, guest
405

$ touch ~/lab/admin/maintenance.on; curl -sS -m 10 -w '%{http_code}\n' http://admin.example.test/; rm ~/lab/admin/maintenance.on; curl -sS -m 10 -w '%{http_code}\n' http://admin.example.test/
down for maintenance
503
hello, guest
200
```
<!-- capture: guest, ana, guest for superuser, 405, then 503 while the file exists and 200 after -->

- **`-b 'theme=dark; user=ana'`** makes curl send that `Cookie` header, and **`-X DELETE`** sets the method.
- **`set $user guest;`** first, so `$user` always has a value; the `if` that follows replaces it when the cookie is there. The rewrite steps run in order, every request.
- **`($request_method = DELETE)`**: an exact comparison.
- **`(-f $document_root/maintenance.on)`**: `$document_root` is the `root` in force, here the server's. The test is made on every request; with an `open_file_cache` ([[serving-static-content]]) it goes through the cache, and then sees a new file up to the cache's `valid` time late.
- **`($http_cookie ~* "(?:^|;\s*)user=([a-z]+)")`**: `$http_cookie` is the whole `Cookie` header. Anchoring the name to the start or to a `;` keeps `superuser=eve` from matching, and `set $user $1;` copies the capture at once, as [[the-configuration-language]] advised.
- **`return 503 "..."`** with text, so no `error_page` gets it.

```console runnable
$ sudo rm /etc/nginx/conf.d/admin.conf; sudo nginx -s reload
```

## if in a location: a configuration of its own

In a location, the docs' sentence "the request is assigned the configuration inside the if directive" is the whole story. `ngx_http_rewrite_if()` makes, for every `if` in a location, a complete set of location settings, one per module, gives it the location's name, marks it `noname` and adds it to the location's list of nested locations, so it is merged with the location like any nested block. When the condition is true, the request's settings become the `if`'s (`r->loc_conf = code->loc_conf`) for the rest of its life. The docs' [Internal Implementation](https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#internals): "A separate configuration is created for the if block. If the condition holds true, a request is assigned this configuration where limit_rate equals to 10k."

That is what makes `limit_rate 10k;` inside an `if` work. It is also why other directives inside, or around, an `if` misbehave: the `if`'s settings are inherited from the location by the usual merge rules, and a setting the merge does not carry over is simply missing.

The warning everyone quotes is from the old nginx wiki, whose page now lives only in an archived repository, [If is Evil... when used in location context](https://github.com/nginxinc/nginx-wiki/blob/master/source/start/topics/depth/ifisevil.rst) (its nginx.com address now leads to docs.nginx.com). "Directive if has problems when used in location context, in some cases it doesn't do what you expect but something completely different instead. In some cases it even segfaults. It's generally a good idea to avoid it if possible." And: "The only 100% safe things which may be done inside if in a location context are: return ...; rewrite ... last;". It adds that if is not random: "given two identical requests it will not randomly fail on one and work on the other". Why it stays: "Directive "if" is part of rewrite module which evaluates instructions imperatively. On the other hand, NGINX configuration in general is declarative. ... Looks like the only correct fix would be to disable non-rewrite directives inside if completely. It would break many configuration out there though, so wasn't done yet."

## The wiki's cases, on 1.31.8

```console runnable
$ mkdir -p ~/lab/site/app; printf 'a real file\n' > ~/lab/site/app/real.txt; nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/evil.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test;
    root /home/learner/lab/site;
    default_type text/plain;

    location /headers/ {
        add_header X-Frame-Options DENY;
        if ($arg_a) {
            add_header X-A yes;
        }
        if ($arg_b) {
            add_header X-B yes;
        }
        return 200 "headers\n";
    }

    location /app/ {
        try_files $uri @app;
        if ($http_x_debug) {
            # nothing in here
        }
    }
    location @app {
        return 200 "from @app\n";
    }

    location /api/ {
        proxy_pass http://127.0.0.1:8081/;
        if ($arg_trace) {
            # nothing in here either
        }
    }

    location /status/ {
        error_page 418 = @verbose;
        if ($arg_verbose) {
            return 418;
        }
        return 200 "status: ok\n";
    }
    location @verbose {
        return 200 "status: ok, 3 workers, cache warm\n";
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/headers/ 2>/dev/null | grep -q '^headers' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for q in '' '?a=1' '?b=1' '?a=1&b=1'; do printf '%-10s' "${q:-none}"; curl -sS -m 10 -D - -o /dev/null "http://example.test/headers/$q" | tr -d '\r' | grep '^X-' | tr '\n' ' '; echo; done
none      X-Frame-Options: DENY
?a=1      X-A: yes
?b=1      X-B: yes
?a=1&b=1  X-B: yes
```
<!-- capture: the location's header alone, then each if's header alone, and only X-B for both -->

**`-D -`** writes the response headers to the terminal, `tr -d '\r'` drops their carriage returns, and `grep '^X-'` keeps the three of interest.

- **`?a=1`**: the request took the first `if`'s settings. They have an `add_header` of their own, so they inherit none from the location, the array-directive rule of [[the-configuration-language]]: `X-Frame-Options` is gone, from the one response where nobody looked for it.
- **`?a=1&b=1`**: both conditions were true; the first switched the request to its settings, the second switched it to its own. Each `if` inherits from the location, not from the `if` before it, and a request has one set of settings, so only `X-B` came back. The wiki's comment on this case: "only second header will be present in response ... not really bug, just how it works".
- `add_header_inherit merge;` (1.29.3), set in the location and so inherited by both `if` blocks, would bring `X-Frame-Options` back into each; it would not make `X-A` and `X-B` meet.

```console runnable
$ for p in /app/real.txt /app/missing; do printf '%-14s %s / ' $p "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://example.test$p)"; curl -sS -m 10 -H 'X-Debug: 1' -o /dev/null -w '%{http_code}\n' http://example.test$p; done
/app/real.txt  200 / 200
/app/missing   200 / 404
```
<!-- capture: without X-Debug both answer 200 (the second from @app); with it, the missing file is a 404 -->

The first number is without the header, the second with `X-Debug: 1`. Without it, `/app/missing` fell back to `@app`. With it, the empty `if` was true, the request took its settings, and `try_files` was not among them: the try_files module keeps its setting per location and has no merge function at all, so a nested configuration never inherits one. The request went straight to the static module, which found no file: 404. An `if` that does nothing at all broke the location, but only for requests carrying a header, which is how this kind of bug reaches production.

```console runnable
$ for q in '' '?trace=1'; do curl -sS -m 10 "http://example.test/api/users$q" | jq -r '"\(.path) query=\(.query)"'; done
/users query=
/users query=trace=1
```
<!-- capture: both requests reach labapp as /users; if the second shows /api/users, the wiki's proxy_pass case still holds and the paragraph below must change -->

The wiki's third case says that with an `if` in it, a location's `proxy_pass http://127.0.0.1:8080/;` sends the request "without uri changed". On 1.31.8 both requests reached `labapp` as `/users`, `/api/` replaced by the `/` of `proxy_pass`. The proxy module now copies a location's `proxy_pass` target, URI part and all, into an `if` block that sets none (the `clcf->noname` branch of `ngx_http_proxy_merge_loc_conf()`). The wiki's list dates from nginx's early versions; some of its cases were fixed since, and the two above are how `if` is built and will not change. Two more are not run here: one with `fastcgi_pass` inside one `if` and nothing in a second, which crashed the worker, and one where an `alias` built from a named capture did not reach the `if`'s configuration. Do not put a content handler such as `proxy_pass` or `fastcgi_pass` in an `if` at all.

## What to do instead

The wiki's own list, with what nginx has added since:

- **`try_files`** for anything about files existing ([[serving-static-content]]).
- **`return` and `rewrite ... last`** as the only things inside a location-level `if`.
- **Move the `if` to server level** when it only branches: there it can hold nothing else.
- **Change location through an error code**, the wiki's trick: a code no one uses, `error_page` pointing it at a named location, and an `if` that does nothing but `return` it.
- **`map`** to compute a value that a directive takes as a variable, with no branch at all: the next lesson. And predicate locations (1.31.5), `location $variable { ... }`, which select a location by a variable's value ([[servers-and-locations]]).
- **Scripting** for real logic: the wiki said embedded Perl; today it is njs ([[njs-scripting]]).

The `/status/` location above is the trick:

```console runnable
$ curl -sS -m 10 http://example.test/status/; curl -sS -m 10 -w '%{http_code}\n' 'http://example.test/status/?verbose=1'
status: ok
status: ok, 3 workers, cache warm
200
```
<!-- capture: the plain answer, then @verbose's with status 200 -->

- **`if ($arg_verbose) { return 418; }`**: inside a location, but holding only a `return`, one of the safe two.
- **`error_page 418 = @verbose;`**: the `if`'s settings inherited it from the location, so the 418 went to the named location. **`=`** with no code let `@verbose` set the status, 200; the client never sees a 418. Any code from 300 to 599 that nothing else uses works; 418 ("I'm a teapot") is the one people pick. The wiki's version adds `recursive_error_pages on;` so that errors in the second location can use `error_page` again.

```console runnable
$ sudo rm /etc/nginx/conf.d/evil.conf; sudo nginx -s reload; nlab stop
stopped: app1
```

```mistakes
- **Writing `else`, `&&` or a nested `if`.** None exists; use a `map`, or set a variable in steps.
- **`add_header` inside a location's `if`.** Every header the location adds disappears for the requests that enter it.
- **An `if` next to `try_files`.** A true condition skips `try_files`, even when the `if` is empty.
- **A content handler, `proxy_pass` or `fastcgi_pass`, inside an `if`.** The wiki recorded crashes; route with `map` and a variable instead.
- **Two `if` blocks that should both apply.** Only the last true one's settings stay.
- **An unquoted expression with `;` or `}`.** Quote it, as the cookie test does.
- **`= text` expecting case to be ignored.** The comparison is exact; use `~*` for that.
```

## Practice

```quiz
id: if-false
question: "Which values make `if ($v)` false?"
options:
  - text: "An empty string"
    correct: true
  - text: "`0`"
    correct: true
  - "`00`"
  - "`false`"
explain: "Since 1.0.1 only an empty value and exactly 0 are false."
```

```quiz
id: if-server
question: "Why is an `if` at server level safe in a way a location-level one is not?"
options:
  - "It runs after the location's directives"
  - text: "It switches no configuration, and only rewrite-module directives are allowed inside it"
    correct: true
  - "It is evaluated once at start-up"
  - "nginx caches its result"
explain: "In a location, a true if assigns the request the if's own nested configuration."
```

```quiz
id: if-headers
question: "A location has `add_header X-Frame-Options DENY;` and `if ($arg_x) { add_header X-X 1; }`. Which headers does a request with `?x=1` get?"
options:
  - "Both"
  - text: "Only `X-X`"
    correct: true
  - "Only `X-Frame-Options`"
  - "Neither"
explain: "The if's configuration has an add_header of its own, so it inherits none from the location."
```

```quiz
id: if-tryfiles
question: "A location has `try_files $uri /index.html;` and an empty `if ($http_x_test) { }`. What happens to a request for a missing file that sends `X-Test: 1`?"
options:
  - "It gets /index.html, as without the header"
  - text: "It gets a 404: the if's configuration has no try_files"
    correct: true
  - "nginx -t refuses an empty if"
  - "It gets a 500"
explain: "try_files is never inherited by a nested configuration."
```

```quiz
id: if-safe
question: "According to the wiki, which directives are 100% safe inside an `if` in a location?"
options:
  - text: "`return`"
    correct: true
  - text: "`rewrite ... last`"
    correct: true
  - "`add_header`"
  - "`proxy_pass`"
explain: "Anything else may behave unexpectedly."
```

```command
id: if-cookie
question: "Write the condition line, with its opening brace, of an `if` that is true when `$http_cookie` contains `beta=1`, matched without case."
accept:
  - 'if ($http_cookie ~* beta=1) {'
  - 'if ($http_cookie ~* "beta=1") {'
pattern: '^if \(\$http_cookie ~\* ("beta=1"|''beta=1''|beta=1)\) ?\{$'
explain: "~* matches without case; no ; or } in the expression, so quotes are optional."
```

```task
id: if-guard
title: Maintenance and methods at server level
goal: |
  Write `/etc/nginx/conf.d/www.conf` with a server for `www.example.test` whose `root` is `/home/learner/lab/www` (the setup puts an `index.html` there) and whose `default_type` is `text/plain`. With `if` blocks at server level that hold nothing but a `return`:

  - while the file `/home/learner/lab/www/maintenance.on` exists, every request, whatever its method, gets 503 with the text `maintenance`;
  - otherwise POST, PUT, PATCH and DELETE get 405;
  - otherwise the files are served.

  Reload. The checks create and remove `maintenance.on` themselves.
setup: |
  mkdir -p /home/learner/lab/www
  printf 'www home\n' > /home/learner/lab/www/index.html
  rm -f /home/learner/lab/www/maintenance.on
hints:
  - "`if (-f $document_root/maintenance.on) { return 503 \"maintenance\\n\"; }` must come first."
  - "`($request_method ~ ^(POST|PUT|PATCH|DELETE)$)` names the methods to refuse."
checks:
  - name: GET / serves the index
    run: curl -sS -m 10 http://www.example.test/ 2>&1 | head -c 200
    expect: www home
    within: 30
  - name: POST and DELETE get 405
    run: |
      curl -sS -m 10 -X POST -o /dev/null -w '%{http_code} ' http://www.example.test/ 2>&1; curl -sS -m 10 -X DELETE -o /dev/null -w '%{http_code}' http://www.example.test/ 2>&1
    expect: 405 405
  - name: during maintenance, GET and POST get 503 and the text
    run: |
      f=/home/learner/lab/www/maintenance.on; touch $f; a=$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test/ 2>&1); b=$(curl -sS -m 10 -X POST -o /dev/null -w '%{http_code}' http://www.example.test/ 2>&1); t=$(curl -sS -m 10 http://www.example.test/ 2>&1 | head -n 1); rm -f $f; echo "$a $b $t"
    expect: 503 503 maintenance
solution: |
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/www;
      default_type text/plain;

      if (-f $document_root/maintenance.on) {
          return 503 "maintenance\n";
      }
      if ($request_method ~ ^(POST|PUT|PATCH|DELETE)$) {
          return 405;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: if-repair
title: Take the if out of the location
goal: |
  The setup writes `/etc/nginx/conf.d/spa.conf`: a single-page application on `static.example.test`, served from `/home/learner/lab/spa`, whose `location /` has `try_files`, an `add_header` and an `if` on the request header `X-Debug`. Requests that send `X-Debug` lose both the fallback and the header. Rewrite the file so that, with or without `X-Debug`:

  - any path that is not a file, `/deep/link` say, gets the `index.html` page with 200;
  - every answer carries `X-Content-Type-Options: nosniff`;
  - answers to requests that send `X-Debug` also carry `X-Debug: on`, and others do not.

  Keep every `if` out of the location. Reload.
setup: |
  mkdir -p /home/learner/lab/spa
  printf 'spa shell\n' > /home/learner/lab/spa/index.html
  sudo tee /etc/nginx/conf.d/spa.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/spa;

      location / {
          add_header X-Content-Type-Options nosniff;
          try_files $uri /index.html;
          if ($http_x_debug) {
              add_header X-Debug on;
          }
      }
  }
  EOF
  sudo nginx -t -q && sudo nginx -s reload
hints:
  - "At server level, `set $debug_header \"\";` and an `if` that sets it to `on` are safe: nothing but rewrite steps."
  - "`add_header X-Debug $debug_header;` in the location sends nothing when the value is empty."
checks:
  - name: /deep/link gets the index page
    run: curl -sS -m 10 http://static.example.test/deep/link 2>&1 | head -c 200
    expect: spa shell
    within: 30
  - name: with X-Debug, /deep/link still gets the index page
    run: "curl -sS -m 10 -H 'X-Debug: 1' http://static.example.test/deep/link 2>&1 | head -c 200"
    expect: spa shell
  - name: without X-Debug, only nosniff
    run: |
      curl -sS -m 10 -D - -o /dev/null http://static.example.test/deep/link 2>&1 | tr -d '\r' | tr 'A-Z' 'a-z' | grep -E '^x-(content-type-options|debug):' | sort
    expect: "x-content-type-options: nosniff"
  - name: with X-Debug, nosniff and X-Debug on
    run: |
      curl -sS -m 10 -D - -o /dev/null -H 'X-Debug: 1' http://static.example.test/deep/link 2>&1 | tr -d '\r' | tr 'A-Z' 'a-z' | grep -E '^x-(content-type-options|debug):' | sort
    expect: |
      x-content-type-options: nosniff
      x-debug: on
solution: |
  sudo tee /etc/nginx/conf.d/spa.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/spa;

      set $debug_header "";
      if ($http_x_debug) {
          set $debug_header on;
      }

      location / {
          add_header X-Content-Type-Options nosniff;
          add_header X-Debug $debug_header;
          try_files $uri /index.html;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
