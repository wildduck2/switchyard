---
id: maps
title: map
summary: "map makes a variable whose value is looked up from another: a table of strings, matched ignoring case, regular expressions with captures, an empty key for missing values, and a default. Build one from several values at once, see the order in which exact names, masks and regular expressions win with hostnames, keep a redirect table in a file with include and serve it with a predicate location, read the errors a map gives at load time, and know what NGINX Plus's num_map adds for numbers and how open-source nginx gets the same result."
minutes: 45
objectives:
  - Write `map` blocks with string and regular-expression source values, captures in the result, the empty key and `default`
  - Match on several values at once by giving `map` a string with more than one variable
  - Predict the winner among exact names, prefix masks, suffix masks and regular expressions with `hostnames`
  - Keep entries in a file with `include`, use `\` for source values named like parameters, and know when to add `volatile`
  - Read the map errors `conflicting parameter`, `duplicate default map parameter` and `invalid number of the map parameters`, and name `map_hash_max_size` and `map_hash_bucket_size`
  - Say what NGINX Plus's `num_map` does and how open-source nginx maps numbers
sources:
  - title: "nginx: Module ngx_http_map_module"
    url: https://nginx.org/en/docs/http/ngx_http_map_module.html
  - title: "nginx: Module ngx_http_num_map_module (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_num_map_module.html
  - title: "nginx: Module ngx_stream_num_map_module (NGINX Plus)"
    url: https://nginx.org/en/docs/stream/ngx_stream_num_map_module.html
  - title: "nginx: Module ngx_http_core_module (predicate locations)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#location
  - title: "nginx source: src/http/modules/ngx_http_map_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_map_module.c
  - title: "nginx CHANGES (0.9.0, 0.9.6, 1.0.4, 1.3.3: the map directive's history)"
    url: https://nginx.org/en/CHANGES
resources:
  - title: "nginx: Setting up hashes"
    url: https://nginx.org/en/docs/hash.html
    kind: reference
    note: "How the exact-string and mask tables behind a map are sized."
  - title: "nginx: WebSocket proxying"
    url: https://nginx.org/en/docs/http/websocket.html
    kind: guide
    note: "The best-known map, with an empty key: Connection close when there is no Upgrade header."
---

## The directive

[`map`](https://nginx.org/en/docs/http/ngx_http_map_module.html#map) defines a variable whose value is looked up in a table:

| | |
| --- | --- |
| Syntax | `map string $variable { ... }` |
| Default | none |
| Context | `http` (and `stream`, in its own module) |

It "creates a new variable whose value depends on values of one or more of the source variables specified in the first parameter". Each line in the block is a **source value** and a **resulting value**. When something asks for `$variable`, nginx works out the first parameter, looks it up, and returns the result of the matching line, once per request as the last lesson showed.

- **Source values** are strings, matched **ignoring case**, or regular expressions (0.9.6): `~` for a case-sensitive match, `~*` (1.0.4) for one that ignores case.
- **Resulting values** "can contain text, variable (0.9.0), and their combination (1.11.0)", including the named captures of the line's own regular expression.
- **Special parameters**: `default` (the result when nothing matches; without one, the result is an empty string), `hostnames`, `include` and `volatile`. A source value that is spelt like one of them is written with a leading `\`.

A `map` block sits in `http`, outside every server, and each server can use its variable. A `map` that no request asks for costs nothing at run time.

## Strings, case and the empty key

```console runnable
$ sudo tee /etc/nginx/conf.d/quota.conf > /dev/null <<'EOF'
> map $http_x_plan $quota {
>     default   unknown;
>     ""        anonymous;
>     free      100;
>     pro       10000;
>     \default  42;
> }
>
> server {
>     listen 80;
>     server_name admin.example.test;
>     default_type text/plain;
>
>     location / {
>         return 200 "plan=[$http_x_plan] quota=$quota\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://admin.example.test/ 2>/dev/null | grep -q '^plan=' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://admin.example.test/; for p in free PRO gold default; do curl -sS -m 10 -H "X-Plan: $p" http://admin.example.test/; done
plan=[] quota=anonymous
plan=[free] quota=100
plan=[PRO] quota=10000
plan=[gold] quota=unknown
plan=[default] quota=42
```
<!-- capture: the empty key catches the missing header, PRO matches pro, the escaped \default matches the word default -->

- **`""`**, an empty source value, matches when the source is empty: here, no `X-Plan` header. The WebSocket guide's map, `'' close;` for a request without `Upgrade`, is the same trick ([[websockets-and-streaming]]).
- **`PRO` matched `pro`**: string source values ignore case. That is right for a header like this one and a trap for paths, as the next example shows.
- **`gold`** matched nothing and got the `default`.
- **`\default 42;`** is the source value `default`, the word, not the parameter. Without the backslash, the line would be a second `default` and an error.

## Several values and regular expressions

The first parameter is a string, not just one variable, so a map can look at several values at once (0.9.0). Joining them with a character that cannot appear in either keeps the parts apart:

```console runnable
$ sudo tee /etc/nginx/conf.d/routes.conf > /dev/null <<'EOF'
> map "$request_method:$uri" $route {
>     default                        page;
>     GET:/health                    health;
>     ~^POST:/api/                   api-write;
>     ~*^get:/api/v(?<ver>[0-9]+)/   api-read-v$ver;
> }
>
> server {
>     listen 80;
>     server_name static.example.test;
>     default_type text/plain;
>
>     location / {
>         return 200 "$request_method $uri -> $route\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://static.example.test/health 2>/dev/null | grep -q -- '->' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for r in 'GET /health' 'GET /HEALTH' 'POST /api/orders' 'GET /api/v2/users' 'DELETE /api/v2/users' 'GET /about'; do set -- $r; curl -sS -m 10 -X "$1" "http://static.example.test$2"; done
GET /health -> health
GET /HEALTH -> health
POST /api/orders -> api-write
GET /api/v2/users -> api-read-v2
DELETE /api/v2/users -> page
GET /about -> page
```
<!-- capture: GET:/HEALTH matches the lowercase string; the ~* expression matches GET as get and its named capture fills the result -->

- **`"$request_method:$uri"`** builds one string per request, `GET:/api/v2/users`, and the map looks that up. The quotes are not required, as the string has no spaces, but they make it read as one value.
- **`GET:/HEALTH` matched `GET:/health`.** A string source value is compared ignoring case, so `/HEALTH`, `/Health` and `/health` are one entry. Where case matters, use a `~` expression: `~^GET:/health$`.
- **`~^POST:/api/`** is case-sensitive and anchored only at the start: any POST under `/api/`.
- **`~*^get:/api/v(?<ver>[0-9]+)/`** ignores case, so `GET` matches `get`, and its named capture `ver` becomes a variable that the result `api-read-v$ver` uses. Positional captures work too, with the warning from [[the-configuration-language]]: a map's match replaces `$1` to `$9` for whatever runs after it.
- **`DELETE`** matched no line: `page`, the default.

A map can also take another map's variable as its source, or as part of its result: maps chain, and each is worked out only when the next one asks.

## The order of matching, with hostnames

When more than one line could match, the [map page](https://nginx.org/en/docs/http/ngx_http_map_module.html#map) gives the order, and the first that matches wins:

1. a string value without a mask;
2. the longest string value with a prefix mask, such as `*.example.com`;
3. the longest string value with a suffix mask, such as `mail.*`;
4. the first matching regular expression, in the order they appear in the configuration;
5. the `default` value.

Masks only exist with the parameter `hostnames`, which "indicates that source values can be hostnames with a prefix or suffix mask" and must come before the values. A value that starts with a dot, `.example.com`, covers the name itself and all its subdomains. With `hostnames`, a trailing dot on the source value is ignored, so `example.test.` looks up as `example.test`:

```console runnable
$ sudo tee /etc/nginx/conf.d/hosts.conf > /dev/null <<'EOF'
> map $http_host $site {
>     hostnames;
>     default                   other;
>
>     example.test              exact;
>     api.example.test          exact-api;
>     *.example.test            prefix-mask;
>     shop.*                    suffix-mask;
>     ~^(?<word>[a-z]+)\.lab$   regex-$word;
> }
>
> server {
>     listen 80;
>     server_name example.test *.example.test shop.other ~\.lab$;
>     default_type text/plain;
>
>     location / {
>         return 200 "$http_host -> $site\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -H 'Host: docs.lab' http://127.0.0.1/ 2>/dev/null | grep -q -- '->' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for h in example.test API.Example.Test www.example.test shop.example.test shop.other docs.lab example.test. 1.lab; do curl -sS -m 10 -H "Host: $h" http://127.0.0.1/; done
example.test -> exact
API.Example.Test -> exact-api
www.example.test -> prefix-mask
shop.example.test -> prefix-mask
shop.other -> suffix-mask
docs.lab -> regex-docs
example.test. -> exact
1.lab -> other
```
<!-- capture: shop.example.test takes the prefix mask over shop.*; the trailing dot is ignored -->

- **`API.Example.Test`** found its exact entry despite the capitals.
- **`shop.example.test`** matches both `*.example.test` and `shop.*`, and the prefix mask wins: step 2 comes before step 3, whatever the order of the lines.
- **`docs.lab`** matches no string or mask, so the regular expression decides, with its capture in the result.
- **`example.test.`** is `example.test` once `hostnames` drops the trailing dot (1.3.3 fixed that).
- **`1.lab`** fails the regular expression, which wants letters, and gets the default.

The `server_name` line only makes this server receive all those hosts ([[servers-and-locations]]); the map's own matching is separate, and works on whatever string you give it.

## A redirect table in a file

`include file` "includes a file with values", and there can be several. It keeps long tables out of the configuration, and a team that owns the table edits only that file. A table of moved pages, served with a predicate location (1.31.5, [[servers-and-locations]]), which matches when its variable is not empty and not `0`:

```console runnable
$ sudo rm /etc/nginx/conf.d/hosts.conf; sudo mkdir -p /etc/nginx/maps; sudo tee /etc/nginx/maps/moved.map > /dev/null <<'EOF'
> /old-pricing        /pricing;
> /blog/2019/hello    /archive/2019/hello;
> EOF

$ sudo tee /etc/nginx/conf.d/moved.conf > /dev/null <<'EOF'
> map $uri $moved_to {
>     include /etc/nginx/maps/moved.map;
> }
>
> server {
>     listen 80;
>     server_name www.example.test;
>     default_type text/plain;
>
>     location $moved_to {
>         return 301 $moved_to;
>     }
>     location / {
>         return 200 "page $uri\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test/old-pricing 2>/dev/null | grep -q 301 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /old-pricing /OLD-PRICING /blog/2019/hello /pricing; do curl -sS -m 10 -o /dev/null -w "$p %{http_code} %{redirect_url}\n" "http://www.example.test$p"; done
/old-pricing 301 http://www.example.test/pricing
/OLD-PRICING 301 http://www.example.test/pricing
/blog/2019/hello 301 http://www.example.test/archive/2019/hello
/pricing 200
```
<!-- capture: both spellings of old-pricing redirect; curl prints the Location as redirect_url -->

- **`curl -o /dev/null -w "$p %{http_code} %{redirect_url}\n"`** throws the body away and prints curl's own values after the transfer: the status, and the URL of the `Location` header, which curl does not follow without `-L`.
- **`/etc/nginx/maps/moved.map`** has lines in the block's own syntax, `source result;`. It is outside `conf.d`, so the `http`-level `include` of `conf.d/*.conf` does not load it a second time as a configuration file.
- **`map $uri $moved_to { include ...; }`** has no `default`, so a URI that is not in the table gives an empty value.
- **`location $moved_to`** is tried after the prefix and regular-expression locations, and wins over the remembered `location /` when the value is set. `return 301 $moved_to;` sends the new path, which nginx makes absolute with the request's host.
- **`/OLD-PRICING`** redirects too, because strings ignore case. For a redirect table that is usually what you want; where it is not, write `~^/old-pricing$` lines.
- **`/pricing`** is not in the table, so the predicate is false and `location /` serves it.

A change to `moved.map` takes a reload, like any configuration. NGINX Plus has a key-value store, `ngx_http_keyval_module`, whose variables are changed through its API without one; open-source nginx reloads (cheap and graceful, [[reloads-and-upgrades]]), or keeps such data in an njs shared dictionary ([[njs-scripting]]).

### volatile

`volatile` "indicates that the variable is not cacheable" (1.11.7): the map is worked out at every use instead of once per request. The last lesson showed the difference across a `rewrite`. Add it when the source can change during a request and you read the map after the change, as with a predicate location that must choose again after an internal redirect; leave it out otherwise, since every use then repeats the lookup.

## The errors a map gives

`nginx -t` checks a map's table when it loads it:

```console runnable
$ printf 'map $uri $x {\n    default a;\n    default b;\n}\n' | sudo tee /etc/nginx/conf.d/bad.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1
nginx: [emerg] duplicate default map parameter in /etc/nginx/conf.d/bad.conf:3

$ printf 'map $uri $x {\n    /about  one;\n    /About  two;\n}\n' | sudo tee /etc/nginx/conf.d/bad.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1
nginx: [emerg] conflicting parameter "/about" in /etc/nginx/conf.d/bad.conf:3

$ printf 'map $uri $x {\n    /about  one two;\n}\n' | sudo tee /etc/nginx/conf.d/bad.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1; sudo rm /etc/nginx/conf.d/bad.conf
nginx: [emerg] invalid number of the map parameters in /etc/nginx/conf.d/bad.conf:2
```
<!-- capture: the three messages and their lines; whether the conflicting value is printed lowercased -->

- **`duplicate default map parameter`**: two `default` lines.
- **`conflicting parameter`**: `/About` is `/about` to a table that ignores case, so the second line clashes with the first. nginx stores string source values in lowercase, which is how it can match without regard to case.
- **`invalid number of the map parameters`**: a line must have two words, or one for `hostnames` and `volatile`. A value with a space needs quotes.

The exact strings and masks go into hash tables sized by [`map_hash_max_size`](https://nginx.org/en/docs/http/ngx_http_map_module.html#map_hash_max_size) (`map_hash_max_size size;`, default 2048, context `http`) and [`map_hash_bucket_size`](https://nginx.org/en/docs/http/ngx_http_map_module.html#map_hash_bucket_size) (`map_hash_bucket_size size;`, default 32, 64 or 128 by the processor's cache line, context `http`). A very long source string, or a very large table, gives the hash errors [[the-configuration-language]] taught, naming `map_hash_bucket_size` or `map_hash_max_size`; raise the one it names. The stream module's map has the same two directives in the `stream` context.

## Numbers: num_map and the open-source way

`map` compares strings, so it cannot say "any port under 1024". **NGINX Plus** has [`num_map`](https://nginx.org/en/docs/http/ngx_http_num_map_module.html#num_map) for that, in `ngx_http_num_map_module` (1.29.3): "This module is available as part of our commercial subscription". Its syntax is `num_map [$number] $variable { ... }` in `http` (and in `stream`, in `ngx_stream_num_map_module`), with "source values ... specified as numbers or as numeric ranges", and the parameters `default`, `include` and `volatile`. The docs' example:

```nginx
num_map $remote_port $port_allow {
    default    0;

    80         1;
    443        1;
    <=1023     0;
    8080-8090  1;
}
```

Open-source nginx gets there with regular expressions over the digits, which is clumsier but works for any range you can spell:

```nginx
map $arg_age $age_group {
    default                      invalid;
    ~^([0-9]|1[0-7])$            minor;
    ~^(1[89]|[2-9][0-9]|1[0-9][0-9])$  adult;
}
```

Each expression is anchored at both ends, so `07a` or `-5` match nothing, and the ranges are written digit by digit: 0 to 17, then 18 to 199. For arithmetic, `js_set` runs a JavaScript function that returns the value ([[njs-scripting]]).

```console runnable
$ sudo rm -f /etc/nginx/conf.d/quota.conf /etc/nginx/conf.d/routes.conf /etc/nginx/conf.d/moved.conf; sudo nginx -s reload
```

```mistakes
- **Forgetting that strings ignore case.** `/Admin` matches a `/admin` line; use a `~` expression when case matters.
- **Expecting `~` lines to be tried in priority over strings.** Exact strings and masks always win; regular expressions are tried in file order after them.
- **Leaving regular expressions unanchored.** `~/api` matches `/v2/api-docs` too; write `~^/api/`.
- **Using positional captures from a map far away.** The map's match replaces `$1` to `$9`; name the groups.
- **Two `default` lines or a three-word line.** Escape a source value named `default` as `\default`, and quote a value with spaces.
- **Making every map `volatile`.** It repeats the lookup at every use; add it only where the source changes mid-request.
```

## Practice

```quiz
id: mp-order
question: "A map with `hostnames` has the lines `*.example.com a;`, `www.*  b;` and `~^www\\.  c;`. What does `www.example.com` get?"
options:
  - text: "`a`"
    correct: true
  - "`b`"
  - "`c`"
  - "The default"
explain: "A prefix mask beats a suffix mask, and both beat regular expressions."
```

```quiz
id: mp-case
question: "A map of `$uri` has the line `/admin  1;`. Which URIs get 1?"
options:
  - "Only `/admin`"
  - text: "`/admin`, `/Admin` and `/ADMIN`"
    correct: true
  - "Every URI that starts with `/admin`"
  - "None until `hostnames` is added"
explain: "String source values are matched ignoring case, and as whole strings."
```

```quiz
id: mp-empty
question: "In `map $http_upgrade $connection_upgrade { default upgrade; '' close; }`, what does a request without an `Upgrade` header get?"
options:
  - "`upgrade`"
  - text: "`close`"
    correct: true
  - "An empty value"
  - "An error"
explain: "The empty source value matches an empty source."
```

```quiz
id: mp-default-word
question: "How do you map the literal string `default` to a value?"
options:
  - "`\"default\"  x;`"
  - text: "`\\default  x;`"
    correct: true
  - "`~default  x;`"
  - "It cannot be mapped"
explain: "A source value spelt like a special parameter is prefixed with a backslash."
```

```quiz
id: mp-num-map
question: "Which statement about `num_map` is true?"
options:
  - "It is part of every nginx build since 1.29.3"
  - text: "It is NGINX Plus only; open-source nginx maps numbers with anchored regular expressions or njs"
    correct: true
  - "It replaced `map` in 1.31"
  - "It only works in `stream`"
explain: "Its page says it is available as part of the commercial subscription."
```

```task
id: mp-devices
title: Device classes
goal: |
  Write `/etc/nginx/conf.d/devices.conf` with a `map` of `$http_user_agent` to `$device` and a server for `shop.example.test` whose `/` answers `device=$device`, as text. `$device` is `mobile` when the User-Agent contains `iPhone` or `Android` in any case, `tablet` when it contains `iPad`, `none` when there is no User-Agent header, and `desktop` otherwise. Reload.
hints:
  - "`~*` makes an expression ignore case: `~*(iphone|android)  mobile;`"
  - "`\"\"  none;` catches the missing header."
checks:
  - name: An iPhone is mobile
    run: "curl -sS -m 10 -A 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)' http://shop.example.test/ 2>&1 | head -c 200"
    expect: device=mobile
    within: 30
  - name: An Android phone is mobile
    run: "curl -sS -m 10 -A 'Mozilla/5.0 (Linux; ANDROID 15; Pixel 9)' http://shop.example.test/ 2>&1 | head -c 200"
    expect: device=mobile
  - name: An iPad is a tablet
    run: "curl -sS -m 10 -A 'Mozilla/5.0 (iPad; CPU OS 18_0 like Mac OS X)' http://shop.example.test/ 2>&1 | head -c 200"
    expect: device=tablet
  - name: No User-Agent is none
    run: "curl -sS -m 10 -H 'User-Agent:' http://shop.example.test/ 2>&1 | head -c 200"
    expect: device=none
  - name: curl is desktop
    run: curl -sS -m 10 http://shop.example.test/ 2>&1 | head -c 200
    expect: device=desktop
solution: |
  sudo tee /etc/nginx/conf.d/devices.conf > /dev/null <<'EOF'
  map $http_user_agent $device {
      default                desktop;
      ""                     none;
      ~*ipad                 tablet;
      ~*(iphone|android)     mobile;
  }

  server {
      listen 80;
      server_name shop.example.test;
      default_type text/plain;

      location / {
          return 200 "device=$device\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: mp-legacy
title: A table of old addresses
goal: |
  Make `example.test` redirect old pages with status 301: `/about-us` to `/about` and `/team.html` to `/about/team`. Keep the table in `/etc/nginx/maps/legacy.map`, included from a `map` in `/etc/nginx/conf.d/legacy.conf`, and have every other path answer 200 with `page PATH`. Reload.
hints:
  - "The table's lines look like `/about-us  /about;`."
  - "`map $uri $legacy_to { include /etc/nginx/maps/legacy.map; }`, then `location $legacy_to { return 301 $legacy_to; }` beside `location /`."
checks:
  - name: /about-us redirects to /about
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' http://example.test/about-us 2>&1
    expect: 301 http://example.test/about
    within: 30
  - name: /team.html redirects to /about/team
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' http://example.test/team.html 2>&1
    expect: 301 http://example.test/about/team
  - name: /about answers page /about
    run: curl -sS -m 10 http://example.test/about 2>&1 | head -c 200
    expect: page /about
  - name: The table is an included file
    run: grep -c 'about-us' /etc/nginx/maps/legacy.map 2>&1; grep -c 'include.*legacy\.map' /etc/nginx/conf.d/legacy.conf 2>&1
    expect: |
      1
      1
solution: |
  sudo mkdir -p /etc/nginx/maps
  sudo tee /etc/nginx/maps/legacy.map > /dev/null <<'EOF'
  /about-us    /about;
  /team.html   /about/team;
  EOF
  sudo tee /etc/nginx/conf.d/legacy.conf > /dev/null <<'EOF'
  map $uri $legacy_to {
      include /etc/nginx/maps/legacy.map;
  }

  server {
      listen 80;
      server_name example.test;
      default_type text/plain;

      location $legacy_to {
          return 301 $legacy_to;
      }
      location / {
          return 200 "page $uri\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: mp-ages
title: Numbers without num_map
optional: true
goal: |
  Write a server for `api.example.test` in `/etc/nginx/conf.d/ages.conf` whose `/` answers `group=GROUP` from the query argument `age`: `minor` for 0 to 17, `adult` for 18 to 199, and `invalid` for anything else, a missing argument included. Use a `map` of anchored regular expressions. Reload.
hints:
  - "`~^([0-9]|1[0-7])$  minor;` covers 0 to 17."
  - "18 to 199 is `1[89]`, `[2-9][0-9]` or `1[0-9][0-9]`."
checks:
  - name: age=17 is minor, 18 is adult
    run: curl -sS -m 10 'http://api.example.test/?age=17' 2>&1 | head -c 100; curl -sS -m 10 'http://api.example.test/?age=18' 2>&1 | head -c 100
    expect: |
      group=minor
      group=adult
    within: 30
  - name: age=0, 99 and 199
    run: for a in 0 99 199; do curl -sS -m 10 "http://api.example.test/?age=$a" 2>&1 | head -c 100; done
    expect: |
      group=minor
      group=adult
      group=adult
  - name: 200, 17x, -5 and no age are invalid
    run: for q in age=200 age=17x age=-5 x=1; do curl -sS -m 10 "http://api.example.test/?$q" 2>&1 | head -c 100; done
    expect: |
      group=invalid
      group=invalid
      group=invalid
      group=invalid
solution: |
  sudo tee /etc/nginx/conf.d/ages.conf > /dev/null <<'EOF'
  map $arg_age $age_group {
      default                              invalid;
      ~^([0-9]|1[0-7])$                    minor;
      ~^(1[89]|[2-9][0-9]|1[0-9][0-9])$    adult;
  }

  server {
      listen 80;
      server_name api.example.test;
      default_type text/plain;

      location / {
          return 200 "group=$age_group\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
