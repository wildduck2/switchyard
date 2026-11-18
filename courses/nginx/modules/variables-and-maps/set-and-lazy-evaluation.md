---
id: set-and-lazy-evaluation
title: set, and when values are worked out
summary: "set gives a variable a value at server or location level, worked out on the spot and copied in. See what that means for values built from other variables, why a name set in one server exists in all of them, the uninitialized-variable warning and the directive that silences it, which built-in variables set may change and the error for the rest. Then the rule behind every variable: nginx works a value out the first time something asks for it and keeps it for the rest of the request, through internal redirects too, unless the variable is not cacheable, as a volatile map is. One request ID in a header, a body and a log line shows it."
minutes: 35
objectives:
  - Set variables with `set` at server and location level, and say when each runs
  - Explain that `set` copies a value when it runs, and that a variable named anywhere exists in every server
  - Read the `using uninitialized` warning, give the variable a default, or silence it with `uninitialized_variable_warn`
  - Change `$args` with `set`, and read the duplicate-variable error for built-ins that refuse it
  - Show that a cacheable variable is worked out once per request and kept across an internal redirect, and that a `volatile` one is not
sources:
  - title: "nginx: Module ngx_http_rewrite_module (set, uninitialized_variable_warn)"
    url: https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#set
  - title: "nginx: Module ngx_http_core_module (location: cacheable variables in predicates)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#location
  - title: "nginx: Module ngx_http_core_module ($request_id)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#var_request_id
  - title: "nginx: Module ngx_http_map_module (volatile)"
    url: https://nginx.org/en/docs/http/ngx_http_map_module.html#map
  - title: "nginx: Module ngx_http_geo_module (evaluated only when used)"
    url: https://nginx.org/en/docs/http/ngx_http_geo_module.html#geo
  - title: "nginx: Module ngx_stream_set_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_set_module.html
  - title: "nginx CHANGES (1.31.3 and 1.31.7 security fixes)"
    url: https://nginx.org/en/CHANGES
resources:
  - title: "nginx security advisories"
    url: https://nginx.org/en/security_advisories.html
    kind: reference
    note: "CVE-2026-42533 (map captures and non-cacheable variables in string expressions) and CVE-2026-93479 (string expressions with variables)."
  - title: "nginx source: src/http/ngx_http_variables.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_variables.c
    kind: reference
    note: "Where each built-in variable is declared, with the flags that make it changeable or not cacheable."
---

## set

[`set`](https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#set) is the simplest way to make a variable:

| | |
| --- | --- |
| Syntax | `set $variable value;` |
| Default | none |
| Context | `server`, `location`, `if` |

"Sets a value for the specified variable. The value can contain text, variables, and their combination." `set` belongs to `ngx_http_rewrite_module`, with `rewrite`, `return`, `if` and `break`, and runs in their order: the ones at server level, one after another, before nginx looks for a location; then the ones in the location it chose ([[rewrites-and-redirects]] follows that order in full). There is no `set` in the `http` context. The stream module has its own `set`, in `ngx_stream_set_module` (1.19.3), for its `server` blocks; the last lesson uses it.

```console runnable
$ sudo tee /etc/nginx/conf.d/set.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name shop.example.test;
>     default_type text/plain;
>     set $tier     standard;
>     set $greeting "hello $remote_addr, tier $tier";
>
>     location / {
>         return 200 "tier=$tier greeting=$greeting\n";
>     }
>     location /vip/ {
>         set $tier vip;
>         return 200 "tier=$tier greeting=$greeting\n";
>     }
>     location /search {
>         set $args "lang=en&$args";
>         return 200 "args=$args lang=$arg_lang q=$arg_q request_uri=$request_uri\n";
>     }
> }
>
> server {
>     listen 80;
>     server_name admin.example.test;
>     default_type text/plain;
>
>     location / {
>         return 200 "tier=[$tier]\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://shop.example.test/ 2>/dev/null | grep -q '^tier=' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in / /vip/ '/search?q=boots'; do curl -sS -m 10 "http://shop.example.test$p"; done
tier=standard greeting=hello 127.0.0.1, tier standard
tier=vip greeting=hello 127.0.0.1, tier standard
args=lang=en&q=boots lang=en q=boots request_uri=/search?q=boots
```
<!-- capture: /vip/ has tier=vip but its greeting still says standard; $args changed, $request_uri did not -->

- **`set $tier standard;`** and **`set $greeting ...;`** at server level run for every request to this server, in order, before the location is chosen.
- **`/vip/` says `tier=vip` but its greeting says `tier standard`.** `set` works its value out when it runs and stores the result, a string, not a formula. The greeting was made at server level while `$tier` was still `standard`; changing `$tier` later in the location does not touch it.
- **`/search`** shows a built-in that `set` may change. `$args` is the query string, and setting it rewrites the arguments for everything after: `$arg_lang` now finds `en`, and a `proxy_pass` would send the new string. `$request_uri`, the client's original, is untouched.

### A name exists everywhere, a value only where it is set

`admin.example.test` never sets `$tier`, and nginx accepted it anyway: a `set` anywhere in the configuration declares the name for every server. Each request starts with all such variables unset, though, and this one never runs a `set` for it:

```console runnable
$ curl -sS -m 10 http://admin.example.test/; tail -n 1 /var/log/nginx/error.log
tier=[]
2026/11/16 10:20:01 [warn] 2418#2418: *21 using uninitialized "tier" variable, client: 127.0.0.1, server: admin.example.test, request: "GET / HTTP/1.1", host: "admin.example.test"
```
<!-- capture: the warn line's text; the date, PIDs and connection number vary -->

The value is empty, and the worker logs a warning at level `warn`, which the stock `error_log ... notice;` keeps. The line reads like every request-time error line: the time, `[warn]`, the worker's PID and thread ID, `*21` the connection number, the message, then the client, the server, the request line and the host. You can read the log without `sudo` because you are in the group `adm`.

"Uninitialized" is not the same as missing. A header the client did not send, `$http_x_nothing`, is just empty, without a warning: there was nothing to set. The warning is for a variable that only a `set` gives values to, used where none ran. Two fixes:

- **Give it a value everywhere** with a `set` at server level, as `shop.example.test` does, and override it in the locations that need another. That is almost always the right one.
- **Silence it** with [`uninitialized_variable_warn`](https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#uninitialized_variable_warn) `off`, which "controls whether warnings about uninitialized variables are logged". Syntax `uninitialized_variable_warn on | off;`, default `on`, contexts `http`, `server`, `location` and `if`.

```console runnable
$ sudo sed -i 's/server_name admin.example.test;/server_name admin.example.test;\n    uninitialized_variable_warn off;/' /etc/nginx/conf.d/set.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(grep -c 'using uninitialized' /var/log/nginx/error.log)" = "$(curl -sS -m 10 -o /dev/null http://admin.example.test/; grep -c 'using uninitialized' /var/log/nginx/error.log)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; before=$(grep -c 'using uninitialized' /var/log/nginx/error.log); curl -sS -m 10 http://admin.example.test/; after=$(grep -c 'using uninitialized' /var/log/nginx/error.log); echo "warnings before=$before after=$after"
tier=[]
warnings before=3 after=3
```
<!-- capture: the count does not change once the new workers serve; the number itself varies -->

The `sed` adds the line after `server_name` in the admin server. The loop waits until a request no longer adds a warning (the old workers, which still warn, take a moment to go), then the count before and after one more request is the same. The value is still empty: silencing a warning fixes nothing.

### Built-ins that refuse

Most built-in variables cannot be set. `$args` can, and so can `$limit_rate` ([[rate-and-connection-limits]]); a variable that `ngx_http_core_module` computes from the request cannot:

```console runnable
$ printf 'server {\n    listen 80;\n    set $uri /elsewhere;\n}\n' | sudo tee /etc/nginx/conf.d/dup.conf > /dev/null; sudo nginx -t; sudo rm /etc/nginx/conf.d/dup.conf
nginx: [emerg] the duplicate "uri" variable in /etc/nginx/conf.d/dup.conf:3
nginx: configuration file /etc/nginx/nginx.conf test failed
```
<!-- capture: the duplicate-variable message with its file and line -->

"Duplicate" because `set` tries to declare a variable named `uri`, and one exists that does not allow changes. To change the URI, `rewrite` it ([[rewrites-and-redirects]]).

## When nginx works a value out

Declaring variables costs nothing. The geo module's page puts it this way: "Since variables are evaluated only when used, the mere existence of even a large number of declared "geo" variables does not cause any extra costs for request processing", and the map page says the same of `map`. A variable has a function behind it, and nginx calls it the first time a directive, a log line or another variable asks for the value: **lazy evaluation**.

Then it keeps the result. The core module's page says it where it matters most, for predicate locations: "The value of a cacheable variable is evaluated once per request, and is also used when locations are searched after an internal redirect and in subrequests. To evaluate a predicate on each location search, a non-cacheable variable can be used, for example, a map variable with the `volatile` parameter."

- **Cacheable** is the normal case: worked out at first use, kept for the request.
- **Not cacheable**: worked out at every use. Built-ins whose value moves during a request are declared that way in nginx's source, among them `$uri`, `$args` and `$msec`. Your own `map` (1.11.7), `geo` (1.29.3) and Plus's `num_map` become non-cacheable with the parameter `volatile`.
- **`set` variables** are neither: `set` stores a value, and the variable is whatever was stored last.

See it with two maps of `$uri` that differ only in `volatile` (the next lesson teaches `map`; here each one's value is just the URI at the moment it is worked out), read once before a `rewrite` changes the URI and once after:

```console runnable
$ sudo tee /etc/nginx/conf.d/lazy.conf > /dev/null <<'EOF'
> map $uri $kept {
>     default $uri;
> }
> map $uri $fresh {
>     volatile;
>     default  $uri;
> }
>
> server {
>     listen 80;
>     server_name static.example.test;
>     default_type text/plain;
>
>     location /old/ {
>         set $kept_before  $kept;
>         set $fresh_before $fresh;
>         rewrite ^/old/(.*)$ /new/$1;
>     }
>     location /new/ {
>         return 200 "before rewrite: kept=$kept_before fresh=$fresh_before\nafter rewrite:  kept=$kept fresh=$fresh uri=$uri\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://static.example.test/old/page 2>/dev/null | grep -q '^before' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://static.example.test/old/page
before rewrite: kept=/old/page fresh=/old/page
after rewrite:  kept=/old/page fresh=/new/page uri=/new/page
```
<!-- capture: $kept stays /old/page after the rewrite; $fresh follows $uri -->

1. The request for `/old/page` lands in `location /old/`. The two `set`s ask for `$kept` and `$fresh` for the first time, and both maps work out `/old/page`.
2. `rewrite` changes the URI to `/new/page`. With no flag, nginx finishes the location's rewrite directives and searches the locations again, now finding `/new/`.
3. There `$kept` is asked for again, and nginx hands back the value it kept: `/old/page`, although `$uri` has moved on. `$fresh`, being `volatile`, is worked out again: `/new/page`.

That is the whole rule, and it explains surprises elsewhere. A `map` read before a `rewrite` and used after it gives the old answer; a predicate location on a cacheable map makes the same choice after an internal redirect ([[servers-and-locations]]); and a variable asked for before its value exists, such as a `$sent_http_` header read before the response header is made, is empty and stays empty for the request.

## One request, one ID

The keeping is also what you want most of the time. `$request_id` is random, and cacheable, so every place in a request that asks for it gets the same 32 digits:

```console runnable
$ sudo tee /etc/nginx/conf.d/ids.conf > /dev/null <<'EOF'
> log_format ids '$request_id $status "$request"';
>
> server {
>     listen 80;
>     server_name api.example.test;
>     default_type text/plain;
>     access_log /var/log/nginx/ids.log ids;
>     add_header X-Request-Id $request_id always;
>
>     location / {
>         return 200 "id=$request_id\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -D - http://api.example.test/ 2>/dev/null | grep -qi '^x-request-id' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -D - http://api.example.test/orders | tr -d '\r'; tail -n 1 /var/log/nginx/ids.log
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 10:24:31 GMT
Content-Type: text/plain
Content-Length: 36
Connection: keep-alive
X-Request-Id: 8d0f3c27a9b14e6f9a52c1d7e04b3f68

id=8d0f3c27a9b14e6f9a52c1d7e04b3f68
8d0f3c27a9b14e6f9a52c1d7e04b3f68 200 "GET /orders HTTP/1.1"
```
<!-- capture: the same 32 hex digits in the header, the body and the log line; the ID and the date vary -->

- **`curl -D -`** prints the response headers before the body, and **`tr -d '\r'`** drops the carriage return that ends each header line; `tail -n 1` shows the last line of the new log.
- **`log_format ids ...`** names a log line format, and **`access_log /var/log/nginx/ids.log ids;`** writes this server's requests to its own file in it. [[logging]] teaches both.
- **`add_header X-Request-Id $request_id always;`** sends the ID to the client; `always` adds it to error responses too ([[headers-and-cors]]).
- The header filter, the `return` body and the log line each asked for `$request_id`. The first worked it out, the others got the kept value. Passed to a back end with `proxy_set_header X-Request-Id $request_id;` ([[reverse-proxy-basics]]), it ties the client's report, nginx's log and the application's log to one request.

## A note on safety

Building strings from variables is code nginx runs for every request, and it has had bugs there. nginx 1.31.3 fixed CVE-2026-42533, a heap overflow "when using the map directive with regex matching if the map variable was included in a string expression after a capture affected by this map; a similar issue might happen when using a non-cacheable variable in a string expression"; 1.31.7 fixed CVE-2026-93479, a buffer overflow "while evaluating string expressions with variables". The lab's 1.31.8 has both fixes; [[hardening-nginx]] is about keeping a server that current.

```console runnable
$ sudo rm /etc/nginx/conf.d/set.conf /etc/nginx/conf.d/lazy.conf /etc/nginx/conf.d/ids.conf; sudo nginx -s reload
```

```mistakes
- **Expecting `set` to keep a formula.** It stores the value it worked out when it ran; change an input later and the result stays.
- **Using a variable in a server that never sets it.** It is empty and the log fills with `using uninitialized` warnings; set a default at server level.
- **Silencing the warning instead of fixing the value.** `uninitialized_variable_warn off` hides the message, not the empty value.
- **`set $uri ...`.** Built-ins refuse with `the duplicate "uri" variable`; use `rewrite`.
- **Reading a map before a rewrite and expecting the new answer after it.** A cacheable variable keeps its first value for the request; make the map `volatile`.
```

## Practice

```quiz
id: sl-copy
question: "A server sets `set $a 1;` then `set $b \"x$a\";`, and a location then sets `set $a 2;`. What is `$b` in that location?"
options:
  - text: "`x1`"
    correct: true
  - "`x2`"
  - "`x$a`"
  - "Empty"
explain: "`set` stores the value it worked out when it ran."
```

```quiz
id: sl-uninit
question: "Which of these logs `using uninitialized`?"
options:
  - "Using `$http_x_missing` when the header was not sent"
  - text: "Using a variable that only `set` defines, in a request where no `set` for it ran"
    correct: true
  - "Using `$arg_page` without a query string"
  - "Using `$uri` in a named location"
explain: "Missing headers and arguments are just empty; the warning is for `set` variables nobody set."
```

```quiz
id: sl-cache
question: "A map of `$uri` without `volatile` is read in a location, then a `rewrite` changes the URI and nginx moves to another location, which reads the map again. What does it get?"
options:
  - "The value for the new URI"
  - text: "The value it worked out the first time, for the old URI"
    correct: true
  - "An empty value"
  - "An error"
explain: "A cacheable variable is evaluated once per request, and the value is used after internal redirects too."
```

```quiz
id: sl-dup
question: "`sudo nginx -t` says `the duplicate \"request_id\" variable`. What did the configuration do?"
options:
  - "Used `$request_id` twice"
  - text: "Tried to `set $request_id`, a built-in that cannot be changed"
    correct: true
  - "Declared two log formats"
  - "Defined two maps"
explain: "Only a few built-ins, such as `$args`, accept `set`."
```

```task
id: sl-env
title: A default and an override
goal: |
  Write a server for `www.example.test` in `/etc/nginx/conf.d/env.conf` that sets `$env` to `production` for every request, except under `/staging/`, where it is `staging`. `/` and `/staging/` both answer status 200 with `env=$env`, as text. Reload.
hints:
  - "A `set` at server level runs before the location is chosen; one in a location runs after it."
checks:
  - name: / answers env=production
    run: curl -sS -m 10 http://www.example.test/ 2>&1 | head -c 200
    expect: env=production
    within: 30
  - name: /staging/ answers env=staging
    run: curl -sS -m 10 http://www.example.test/staging/ 2>&1 | head -c 200
    expect: env=staging
  - name: /staging/deep/page too
    run: curl -sS -m 10 http://www.example.test/staging/deep/page 2>&1 | head -c 200
    expect: env=staging
solution: |
  sudo tee /etc/nginx/conf.d/env.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      default_type text/plain;
      set $env production;

      location / {
          return 200 "env=$env\n";
      }
      location /staging/ {
          set $env staging;
          return 200 "env=$env\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: sl-plan
title: No more warnings
goal: |
  `/etc/nginx/conf.d/plan.conf` serves `admin.example.test`: `/gold/` sets `$plan` to `gold`, but `/` answers `plan=` with nothing after it and logs a `using uninitialized "plan" variable` warning for every request. Make `/` answer `plan=free` and `/gold/` still answer `plan=gold`, so that no request logs the warning. Reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/set.conf /etc/nginx/conf.d/lazy.conf /etc/nginx/conf.d/ids.conf
  sudo tee /etc/nginx/conf.d/plan.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      default_type text/plain;

      location /gold/ {
          set $plan gold;
          return 200 "plan=$plan\n";
      }
      location / {
          return 200 "plan=$plan\n";
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "Silencing the warning would leave `plan=` empty. Give `$plan` a value before any location runs."
  - "`set $plan free;` at server level; `/gold/`'s own `set` still overrides it."
checks:
  - name: / answers plan=free
    run: curl -sS -m 10 http://admin.example.test/ 2>&1 | head -c 200
    expect: plan=free
    within: 30
  - name: /gold/ answers plan=gold
    run: curl -sS -m 10 http://admin.example.test/gold/ 2>&1 | head -c 200
    expect: plan=gold
  - name: A request to / logs no uninitialized warning
    run: |
      p=/probe-$$-$(date +%s); curl -sS -m 10 -o /dev/null "http://admin.example.test$p"; sudo grep -c "using uninitialized \"plan\".*$p" /var/log/nginx/error.log || true
    expect: "0"
solution: |
  sudo tee /etc/nginx/conf.d/plan.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      default_type text/plain;
      set $plan free;

      location /gold/ {
          set $plan gold;
          return 200 "plan=$plan\n";
      }
      location / {
          return 200 "plan=$plan\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: sl-request-id
title: One ID in the header and the body
goal: |
  Write a server for `example.test` in `/etc/nginx/conf.d/reqid.conf` whose responses carry the header `X-Request-Id` with the request's ID, and whose `/` answers `id=ID` with the same ID in the body. Reload.
hints:
  - "`add_header X-Request-Id $request_id;` and `return 200 \"id=$request_id\\n\";`"
checks:
  - name: The header and the body carry the same ID
    run: |
      out=$(curl -sS -m 10 -D - http://example.test/ 2>&1 | tr -d '\r'); h=$(printf '%s\n' "$out" | grep -i '^x-request-id:' | cut -d' ' -f2); b=$(printf '%s\n' "$out" | grep '^id=' | cut -d= -f2); if [ -n "$h" ] && [ "$h" = "$b" ]; then echo same; else echo "header=[$h] body=[$b]"; fi
    expect: same
    within: 30
  - name: The ID is 32 hexadecimal digits
    run: curl -sS -m 10 http://example.test/ 2>&1 | head -c 200
    match: 'id=[0-9a-f]{32}'
  - name: Two requests get two IDs
    run: |
      a=$(curl -sS -m 10 http://example.test/ 2>&1); b=$(curl -sS -m 10 http://example.test/ 2>&1); if [ "$a" != "$b" ]; then echo different; else echo "both [$a]"; fi
    expect: different
solution: |
  sudo tee /etc/nginx/conf.d/reqid.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name example.test;
      default_type text/plain;
      add_header X-Request-Id $request_id;

      location / {
          return 200 "id=$request_id\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
