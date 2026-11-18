---
id: predicate-locations
title: Predicate locations
summary: "Since 1.31.5, a location can be chosen by a variable instead of the URI: location $variable matches when the value is neither empty nor 0. Place predicates in the search, after the regular expressions and only when no = or ^~ location ended it, route by a header, an argument and a cookie, combine predicates with map and nesting for content negotiation, see why a cacheable variable keeps its first value across an internal redirect and how a volatile map fixes it, and know what predicates replace of if."
minutes: 30
objectives:
  - Write a predicate location with `location $variable`, and say when it matches
  - Place predicates in the location search, after regular expressions, in file order, and skipped by `=` and `^~`
  - Route by a header, a query argument or a cookie, and by any condition a `map` can express, at the server level and nested in a folder
  - Explain why a cacheable variable keeps its value across an internal redirect, and re-evaluate a predicate with a `volatile` map
  - Say which versions have predicate locations, and what they replace of `if`
sources:
  - title: "nginx: Module ngx_http_core_module (location, predicate locations)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#location
  - title: "nginx: Module ngx_http_map_module (map, volatile)"
    url: https://nginx.org/en/docs/http/ngx_http_map_module.html#map
  - title: "nginx: CHANGES (predicate locations in 1.31.5, fixes in 1.31.6)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx: CHANGES-1.30 (the stable branch, without predicate locations)"
    url: https://nginx.org/en/CHANGES-1.30
  - title: "nginx source: the predicate search in ngx_http_core_find_location(), src/http/ngx_http_core_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c
resources:
  - title: "nginx: Alphabetical index of variables"
    url: https://nginx.org/en/docs/varindex.html
    kind: reference
    note: "Every variable a predicate can test, from $arg_name and $cookie_name to the ones modules add."
---

## location $variable

1.31.5 added a third form of [`location`](https://nginx.org/en/docs/http/ngx_http_core_module.html#location): `location $variable { ... }`, a **predicate location**. It matches when the variable's value is not empty and not `0`. Anything nginx can put in a variable can now choose a location: a header, a query argument, a cookie, the client's address through `geo`, or any combination a `map` builds.

It is mainline only. The 1.30 stable branch, released before 1.31.5, has no predicate locations, and nothing in its changelog adds them; on a configuration meant for several nginx versions, check `nginx -v` first. The lab runs 1.31.8, which also has the two fixes 1.31.6 made: an error while evaluating a predicate is no longer taken as false, and an error in a nested lookup next to predicates is no longer ignored.

## Where predicates sit in the search

The search from the lesson on choosing a location, with the predicates in their place:

1. Every prefix location; the longest is remembered, and an exact `=` match ends the search.
2. If the longest prefix has `^~`, the search ends there.
3. The regular expressions, in order; the first match ends the search.
4. **The predicate locations, in order; the first whose variable is true is used.**
5. The remembered prefix.

So a predicate never beats an exact or `^~` location, or a regular expression that matched, but it beats any plain prefix. At a nested level the same order holds: that level's predicates come after its regular expressions. Six locations:

```console runnable
$ sudo tee /etc/nginx/conf.d/predicates.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name api.example.test;
>     default_type text/plain;
>
>     location / {
>         return 200 "prefix /\n";
>     }
>     location = /health {
>         return 200 "= /health\n";
>     }
>     location ^~ /static/ {
>         return 200 "^~ /static/\n";
>     }
>     location ~ \.json$ {
>         return 200 "regex json\n";
>     }
>     location $http_x_beta {
>         return 200 "predicate X-Beta=$http_x_beta\n";
>     }
>     location $arg_debug {
>         return 200 "predicate debug=$arg_debug\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -H 'X-Beta: yes' http://api.example.test/users 2>/dev/null | grep -q '^predicate' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for t in '-|/users' 'yes|/users' '0|/users' '-|/users?debug=1' 'on|/users?debug=1' '-|/users?debug=' 'yes|/users.json' 'yes|/static/a.css' 'yes|/health'; do b=${t%%|*}; p=${t#*|}; printf 'X-Beta: %-4s %-16s ' "$b" "$p"; if [ "$b" = - ]; then curl -sS -m 10 "http://api.example.test$p"; else curl -sS -m 10 -H "X-Beta: $b" "http://api.example.test$p"; fi; done
X-Beta: -    /users           prefix /
X-Beta: yes  /users           predicate X-Beta=yes
X-Beta: 0    /users           prefix /
X-Beta: -    /users?debug=1   predicate debug=1
X-Beta: on   /users?debug=1   predicate X-Beta=on
X-Beta: -    /users?debug=    prefix /
X-Beta: yes  /users.json      regex json
X-Beta: yes  /static/a.css    ^~ /static/
X-Beta: yes  /health          = /health
```
<!-- capture: every line; the list below explains each -->

- **The loop** takes pairs written `header|path`: `${t%%|*}` is the part before the `|`, `${t#*|}` the part after, and `-` means "send no `X-Beta` header".
- **`$http_x_beta`** is the request's `X-Beta` header, and **`$arg_debug`** the query argument `debug`.
- **`yes`** and **`on`** are true; **`0`** is false, and so is a missing header or an empty argument, `debug=`. Any other value is true, `false` and `no` included: the test is only "not empty and not `0`".
- **`X-Beta: on` with `?debug=1`**: both predicates are true, and the first in the file wins.
- **`/users.json`**: the regular expression matched in step 3, so the predicates were never tried.
- **`/static/a.css`** and **`/health`**: `^~` and `=` end the search before the predicates too.

### A predicate inside a folder

Predicates nest like other locations, and a `map` can turn any condition into a 0 or a 1 ([[variables-and-maps]] covers `map` fully). Content negotiation: a folder whose pages answer JSON to clients that ask for it in their `Accept` header:

```console runnable
$ sudo tee /etc/nginx/conf.d/reports.conf > /dev/null <<'EOF'
> map $http_accept $wants_json {
>     default            0;
>     ~application/json  1;
> }
>
> server {
>     listen 80;
>     server_name shop.example.test;
>     default_type text/plain;
>
>     location / {
>         return 200 "the shop\n";
>     }
>     location /reports/ {
>         return 200 "report page for $uri\n";
>
>         location $wants_json {
>             default_type application/json;
>             return 200 "{\"report\": \"$uri\"}\n";
>         }
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://shop.example.test/reports/q3 2>/dev/null | grep -q '^report page' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -i http://shop.example.test/reports/q3 | grep -i -e '^content-type' -e report; curl -sS -m 10 -i -H 'Accept: application/json' http://shop.example.test/reports/q3 | grep -i -e '^content-type' -e report; curl -sS -m 10 -H 'Accept: application/json' http://shop.example.test/
Content-Type: text/plain
report page for /reports/q3
Content-Type: application/json
{"report": "/reports/q3"}
the shop
```
<!-- capture: the two answers for /reports/q3 and their types, and the shop outside the folder -->

- **`map $http_accept $wants_json { ... }`**, in the `http` context, sets `$wants_json` to `1` when the `Accept` header matches the regular expression `application/json`, and to `0` otherwise. It is evaluated only when something uses the variable.
- **The nested `location $wants_json`** is searched only for URIs under `/reports/`, after `/reports/` matched. Outside the folder the same header changes nothing.
- **It is a whole location**: it has its own `default_type`, so the JSON answer says `application/json`. `\"` in a quoted nginx string is a literal quote.

## Cacheable variables and internal redirects

The docs add one rule: a cacheable variable is evaluated once per request, and that value is used again when the locations are searched after an internal redirect, and in subrequests. For a predicate that must be evaluated at each search, they suggest a variable that is not cacheable, such as a `map` with `volatile`. Most variables are cacheable, `map` results included; a few that change during a request, such as `$uri`, are not. Two maps of `$uri`, one of each kind, and an index redirect to see the difference:

```console runnable
$ mkdir -p ~/lab/site; echo 'the index file' > ~/lab/site/index.html; sudo tee /etc/nginx/conf.d/volatile.conf > /dev/null <<'EOF'
> map $uri $is_html {
>     default   0;
>     ~\.html$  1;
> }
> map $uri $is_html_now {
>     volatile;
>     default   0;
>     ~\.html$  1;
> }
>
> server {
>     listen 80;
>     server_name example.test;
>     default_type text/plain;
>     root /home/learner/lab/site;
>
>     location / {
>         index index.html;
>     }
>     location $is_html {
>         return 200 "predicate is_html: uri=$uri\n";
>     }
> }
> server {
>     listen 80;
>     server_name www.example.test;
>     default_type text/plain;
>     root /home/learner/lab/site;
>
>     location / {
>         index index.html;
>     }
>     location $is_html_now {
>         return 200 "predicate is_html_now: uri=$uri\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/page.html 2>/dev/null | grep -q '^predicate' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for u in http://example.test/page.html http://example.test/ http://www.example.test/; do printf '%-32s ' $u; curl -sS -m 10 $u; done
http://example.test/page.html    predicate is_html: uri=/page.html
http://example.test/             the index file
http://www.example.test/         predicate is_html_now: uri=/index.html
```
<!-- capture: the cached predicate stays false after the index redirect, the volatile one turns true -->

- **`/page.html`** ends in `.html`, so `$is_html` is `1` on the first search, and the predicate answered.
- **`/` on `example.test`**: the first search computed `$is_html` from `/`, which is `0`, and kept it. `index` redirected internally to `/index.html` and the search ran again, but it used the value it had, `0`, so `location /` served the file.
- **`/` on `www.example.test`**: `volatile` marks `$is_html_now` as not cacheable, so the second search computed it again from `/index.html`, and the predicate answered.

So a predicate on something that internal redirects change, the URI above all, needs a `volatile` map. A predicate on a header, a cookie or the client's address does not, as those do not change. `volatile` costs a new evaluation at every use.

## What predicates replace

Before 1.31.5, a decision by header or argument inside a location was an `if`:

```nginx
location / {
    if ($http_x_beta) {
        return 200 "beta\n";
    }
    return 200 "stable\n";
}
```

`if` in a location runs during the rewrite phase, and only some directives behave predictably inside it; [[rewrites-and-redirects]] covers its pitfalls. A predicate location is chosen by the search itself, once, before any directive runs, and it is an ordinary location: any directive, its own nested locations, its own settings inheritance. With `map` for the condition, most location-level `if` blocks that only choose what to serve can become predicates.

An unknown variable is refused when the configuration loads:

```console runnable
$ printf 'server {\n    listen 8094;\n    location $nosuch { }\n}\n' | sudo tee /etc/nginx/conf.d/pred-test.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1; sudo rm /etc/nginx/conf.d/pred-test.conf
nginx: [emerg] unknown "nosuch" variable
```
<!-- capture: the error for an unknown variable, with or without a file and line -->

```console runnable
$ sudo rm /etc/nginx/conf.d/predicates.conf /etc/nginx/conf.d/reports.conf /etc/nginx/conf.d/volatile.conf; sudo nginx -s reload
```

```mistakes
- **Expecting a predicate to beat a regular expression.** Predicates come after them; only plain prefixes lose to a predicate.
- **Expecting a predicate to apply under `^~` or `=`.** Both end the search first.
- **Testing for "false" or "no".** Only an empty value and `0` are false; map anything else to `0` first.
- **A predicate on the URI after an internal redirect.** A cacheable variable keeps its first value; use a `volatile` map.
- **Deploying predicates to stable 1.30.** They are mainline only, since 1.31.5.
```

## Practice

```quiz
id: pl-true
question: "Which values make location $http_x_flag match?"
options:
  - text: "1"
    correct: true
  - text: "yes"
    correct: true
  - "0"
  - "An empty header"
  - text: "false"
    correct: true
explain: "Anything not empty and not 0 is true, false included."
```

```quiz
id: pl-order
question: "A server has location ~ \\.php$ and location $arg_debug. Which serves /index.php?debug=1?"
options:
  - text: "~ \\.php$: regular expressions are tried before predicates"
    correct: true
  - "location $arg_debug, as its variable is true"
  - "The first in the file"
  - "Both, one after the other"
explain: "Predicates are tried only when no regular expression matched."
```

```quiz
id: pl-caret
question: "location ^~ /static/ and location $cookie_beta are both there, and a client with beta=1 asks for /static/a.css. Which answers?"
options:
  - text: "^~ /static/: it ends the search before regular expressions and predicates"
    correct: true
  - "location $cookie_beta"
  - "location / if there is one"
  - "nginx returns 500"
explain: "^~ and = both stop the search before step 3."
```

```quiz
id: pl-volatile
question: "location $is_html uses a map of $uri. A request for / is redirected by index to /index.html, and the predicate stays false. Why?"
options:
  - "Predicates are never evaluated after an internal redirect"
  - text: "The map's value is cacheable: it was computed for / and reused; a volatile map is computed again"
    correct: true
  - "index skips the location search"
  - "$uri is empty after a redirect"
explain: "The docs suggest a non-cacheable variable, such as a map with volatile, for predicates that must be evaluated at each search."
```

```quiz
id: pl-version
question: "Which nginx versions have predicate locations?"
options:
  - "Every version since 1.0"
  - "Stable 1.30 and later"
  - text: "Mainline 1.31.5 and later"
    correct: true
  - "Only NGINX Plus"
explain: "They are not in the 1.30 stable branch."
```

```task
id: pl-canary
title: A canary by header
goal: |
  Write `/etc/nginx/conf.d/canary.conf` with a server for `api.example.test` on port 80 that answers:

  - `canary` for a request carrying an `X-Canary` header whose value is neither empty nor `0`;
  - `stable` for every other request;
  - but always `ok` for `/health` and always `static` for anything under `/static/`, whatever the header says.

  Use a predicate location, and reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/canary.conf /etc/nginx/conf.d/predicates.conf /etc/nginx/conf.d/reports.conf /etc/nginx/conf.d/volatile.conf /etc/nginx/conf.d/pred-test.conf
  sudo nginx -t && sudo nginx -s reload
hints:
  - "`location $http_x_canary { ... }` reads the header."
  - "A predicate beats a plain prefix, so `/health` needs `=` and `/static/` needs `^~`."
checks:
  - name: No header answers stable, X-Canary 1 canary, X-Canary 0 stable
    run: |
      curl -sS -m 10 http://api.example.test/users 2>&1 | head -n 1; curl -sS -m 10 -H 'X-Canary: 1' http://api.example.test/users 2>&1 | head -n 1; curl -sS -m 10 -H 'X-Canary: 0' http://api.example.test/users 2>&1 | head -n 1
    expect: |
      stable
      canary
      stable
    within: 30
  - name: /health answers ok, even with the header
    run: |
      curl -sS -m 10 -H 'X-Canary: 1' http://api.example.test/health 2>&1 | head -n 1
    expect: ok
  - name: /static/ answers static, even with the header
    run: |
      curl -sS -m 10 -H 'X-Canary: 1' http://api.example.test/static/app.js 2>&1 | head -n 1
    expect: static
  - name: The configuration uses a predicate location
    run: sudo nginx -T 2>/dev/null | grep -c -E '^\s*location \$http_x_canary'
    expect: "1"
solution: |
  sudo tee /etc/nginx/conf.d/canary.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;
      default_type text/plain;

      location / {
          return 200 "stable\n";
      }
      location = /health {
          return 200 "ok\n";
      }
      location ^~ /static/ {
          return 200 "static\n";
      }
      location $http_x_canary {
          return 200 "canary\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: pl-negotiate
title: JSON for those who ask
goal: |
  Write `/etc/nginx/conf.d/negotiate.conf` with a server for `shop.example.test` on port 80. Under `/reports/`, a request whose `Accept` header contains `application/json` answers `json report`, and any other request answers `html report`. Everywhere else the server answers `site`, whatever the `Accept` header says. Use a `map` and a predicate location nested in `/reports/`, and reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/negotiate.conf /etc/nginx/conf.d/predicates.conf /etc/nginx/conf.d/reports.conf /etc/nginx/conf.d/volatile.conf /etc/nginx/conf.d/pred-test.conf
  sudo nginx -t && sudo nginx -s reload
hints:
  - "`map $http_accept $wants_json { default 0; ~application/json 1; }` goes outside the server."
  - "Inside `location /reports/`: `location $wants_json { ... }`."
checks:
  - name: /reports/ answers by the Accept header
    run: |
      curl -sS -m 10 http://shop.example.test/reports/q3 2>&1 | head -n 1; curl -sS -m 10 -H 'Accept: application/json' http://shop.example.test/reports/q3 2>&1 | head -n 1
    expect: |
      html report
      json report
    within: 30
  - name: The rest of the site ignores the header
    run: |
      curl -sS -m 10 -H 'Accept: application/json' http://shop.example.test/about 2>&1 | head -n 1
    expect: site
  - name: The predicate is nested in /reports/
    run: |
      crossplane parse /etc/nginx/nginx.conf 2>&1 | jq -r '[.. | objects | select(.directive? == "location" and .args == ["/reports/"]) | .block[]? | select(.directive == "location") | .args[0]] | join(" ")' 2>&1
    expect: "$wants_json"
solution: |
  sudo tee /etc/nginx/conf.d/negotiate.conf > /dev/null <<'EOF'
  map $http_accept $wants_json {
      default            0;
      ~application/json  1;
  }

  server {
      listen 80;
      server_name shop.example.test;
      default_type text/plain;

      location / {
          return 200 "site\n";
      }
      location /reports/ {
          return 200 "html report\n";

          location $wants_json {
              return 200 "json report\n";
          }
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
