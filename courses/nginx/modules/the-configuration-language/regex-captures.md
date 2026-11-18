---
id: regex-captures
title: Regular expression captures
summary: "A regular expression in location, server_name, map or if can capture parts of what it matched, by position as $1 to $9 or by name as a variable. Use both on a live server, see why positional captures are one shared set that the next match replaces, even a match inside a map nobody looked at, keep values safe with named captures or set, and quote the expressions nginx's parser would otherwise cut in two."
minutes: 35
objectives:
  - Capture parts of a match with positional groups, `$1` to `$9`, and with named groups, in `location` and `server_name`
  - Explain why positional captures are a single set that the next successful match replaces, and watch a `map` replace them
  - Keep a captured value with a named capture, or copy a positional one with `set` right after the match
  - Quote a regular expression that holds `{`, `}` or `;`, and say why there is no `$10`
sources:
  - title: "nginx: Regular expression captures"
    url: https://nginx.org/en/docs/regex_captures.html
  - title: "nginx: Server names (regular expressions names)"
    url: https://nginx.org/en/docs/http/server_names.html#regex_names
  - title: "nginx: Module ngx_http_core_module (location)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#location
  - title: "nginx: Module ngx_http_map_module (map)"
    url: https://nginx.org/en/docs/http/ngx_http_map_module.html#map
  - title: "nginx: Module ngx_http_rewrite_module (set)"
    url: https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#set
  - title: "nginx source: the script compiler's $1 to $9, src/http/ngx_http_script.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_script.c
resources:
  - title: "nginx security advisories"
    url: https://nginx.org/en/security_advisories.html
    kind: reference
    note: "CVE-2026-9256 (captures in rewrite) and CVE-2026-42533 (map with captures) were fixed in 1.31.1 and 1.31.3; run a current nginx."
  - title: "PCRE2 pattern syntax"
    url: https://www.pcre.org/current/doc/html/pcre2pattern.html
    kind: reference
    note: "The full regular-expression language nginx uses: groups, classes, anchors, flags."
---

## Where captures come from

[Regular expression captures](https://nginx.org/en/docs/regex_captures.html): "Regular expressions used in the location, server_name, if, map, and several other directives can contain captures. A captured substring is referred to either positionally, as "$1"..."$9", or by name. The two forms differ in how long the captured value stays available." The page adds that all of it "also applies to the server_name and map directives of the stream module".

nginx's regular expressions are PCRE2's, the library nginx has built with by default since 1.21.5, and Perl-compatible. In `location`, `map` and `if`, `~` matches case-sensitively and `~*` ignoring case; a `server_name` is a regular expression when it starts with `~`. `rewrite`, `proxy_redirect` and a few others take them too, and [[rewrites-and-redirects]] uses their captures most.

## Positional captures

"Positional captures are numbered in the order the capturing groups appear in a regular expression", counting each opening `(`. A group written `(?:...)` groups without capturing and gets no number.

```console runnable
$ sudo tee /etc/nginx/conf.d/captures.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name static.example.test;
>     default_type text/plain;
>
>     location ~ ^/images/(.+)\.(jpg|png)$ {
>         return 200 "file=$1 ext=$2\n";
>     }
>     location ~ ^/u/(?<user>[a-z]+)/(?<id>[0-9]+)$ {
>         return 200 "user=$user id=$id\n";
>     }
>     location ~ ^/ten/(.)(.)(.)(.)(.)(.)(.)(.)(.)(.)$ {
>         return 200 "nine=$9 ten=$10\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://static.example.test/images/logo.png 2>/dev/null | grep -q '^file=' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /images/cats/tom.jpg /images/logo.png /u/ana/42 /ten/abcdefghij; do curl -sS -m 10 "http://static.example.test$p"; done; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://static.example.test/images/anim.gif
file=cats/tom ext=jpg
file=logo ext=png
user=ana id=42
nine=i ten=a0
404
```
<!-- capture: each body; the gif matches no location and gets 404 -->

- **`^/images/(.+)\.(jpg|png)$`**: `^` and `$` anchor the expression to the whole path, `(.+)` is group 1, `\.` a literal dot, `(jpg|png)` group 2. `.+` takes as much as it can, so `cats/tom` keeps its slash.
- **`(?<user>[a-z]+)`** is a named group: it creates the variable `$user`.
- **`$10` is not the tenth group.** The script compiler reads one digit after `$`, so `$10` is `$1` followed by `0`: `a0`. Positional captures stop at `$9`; a tenth value needs a name.
- **`anim.gif`** matches no location, and this server has no `location /`, so it falls back to the server's own settings, a file under the default `root`, which does not exist: 404.

## Named captures

"Named captures create ordinary nginx variables ... Their values are not replaced when another regular expression is matched, unless it uses the same capture name. This makes named captures the preferred way to pass a captured value to a directive other than the one that has performed the match." PCRE2 accepts three spellings:

| Syntax | Style |
| --- | --- |
| `(?<name>...)` | Perl |
| `(?'name'...)` | Perl |
| `(?P<name>...)` | Python |

A named group still has a number: in `^/u/(?<user>[a-z]+)/(?<id>[0-9]+)$`, `$1` is the user as well as `$user`.

## Captures in server_name

A server name that starts with `~` is a regular expression, matched against the request's host after the exact and wildcard names fail ([[servers-and-locations]]). [Server names](https://nginx.org/en/docs/http/server_names.html#regex_names): "Do not forget to set "^" and "$" anchors. They are not required syntactically, but logically. Also note that domain name dots should be escaped with a backslash." Its captures are there for the whole request, until something replaces them:

```console runnable
$ sudo tee -a /etc/nginx/conf.d/captures.conf > /dev/null <<'EOF'
>
> server {
>     listen 80;
>     server_name ~^(?<sub>[a-z]+)\.example\.test$;
>     default_type text/plain;
>     set $copied $1;
>
>     location / {
>         return 200 "sub=$sub copied=$copied\n";
>     }
>     location ~ ^/img/(.+)$ {
>         return 200 "sub=$sub copied=$copied one=$1\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://www.example.test/ 2>/dev/null | grep -q '^sub=' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://www.example.test/; curl -sS -m 10 http://admin.example.test/img/cat.png
sub=www copied=www
sub=admin copied=admin one=cat.png
```
<!-- capture: the copy keeps the server name's capture; in the regex location one= is the location's -->

- **`^(?<sub>[a-z]+)\.example\.test$`** matches `www.example.test` and `admin.example.test`, not `static.example.test`, whose exact name in the first server is checked first.
- **`set $copied $1;`** at server level runs right after nginx picks the server and before it looks for a location, while `$1` is still the server name's. [`set`](https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#set) copies the value into a variable of its own.
- In **`location ~ ^/img/(.+)$`**, the location's match replaced the set, so `$1` is `cat.png`, while `$sub` and `$copied` kept `admin`.

The docs' own warning: positional captures from `server_name` "should be limited to simple cases ... since positional captures are easily overwritten by other regular expressions."

### Quote braces

A `{` ends a parameter and opens a block, so an unquoted `{3}` cuts the expression in two:

```console runnable
$ printf 'server {\n    listen 80;\n    server_name ~^[a-z]{3}\\.example\\.test$;\n}\n' | sudo tee /etc/nginx/conf.d/braces.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1
nginx: [emerg] directive "server_name" is not terminated by ";" in /etc/nginx/conf.d/braces.conf:3

$ printf 'server {\n    listen 80;\n    server_name "~^[a-z]{3}\\.example\\.test$";\n}\n' | sudo tee /etc/nginx/conf.d/braces.conf > /dev/null; grep server_name /etc/nginx/conf.d/braces.conf; sudo nginx -t 2>&1 | tail -n 1; sudo rm /etc/nginx/conf.d/braces.conf
    server_name "~^[a-z]{3}\.example\.test$";
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: the error the docs predict, then the quoted line and a clean test -->

The same goes for `location`, `map` and `rewrite`: "If a regular expression includes the "}" or ";" characters, the whole expressions should be enclosed in single or double quotes." The quotes are the configuration's, not part of the expression, and `\.` survives them, as the parser keeps any backslash pair it has no meaning for. Escaping the braces instead, `\{3\}`, also loads, and means something else: to PCRE2, `\{` is a literal brace.

## Captures do not last

"Positional captures are not variables. They form a single set of values shared by all these directives while a request or a connection is processed. A successful match replaces the whole set, and an unsuccessful match may clear it. The values therefore remain available only until the next match, which may happen in an unrelated directive."

The match can even be one nobody wrote at that spot. A [`map`](https://nginx.org/en/docs/http/ngx_http_map_module.html#map) variable is worked out the first time a request uses it, and if its source values are regular expressions, using it runs them: "a successful match replaces the positional captures "$1"..."$9" set by previously matched regular expressions". The docs' example, live:

```console runnable
$ sudo tee /etc/nginx/conf.d/section.conf > /dev/null <<'EOF'
> map $uri $section {
>     ~^/(?<top>[^/]+)/  $top;
>     default            none;
> }
>
> server {
>     listen 80;
>     server_name api.example.test;
>     default_type text/plain;
>
>     location ~ ^/images/(.+)$ {
>         set $before $1;
>         set $s      $section;
>         set $after  $1;
>         return 200 "before=$before section=$s after=$after\n";
>     }
>     location ~ ^/files/(?<file>.+)$ {
>         set $s $section;
>         return 200 "file=$file section=$s\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/images/cats/tom.jpg 2>/dev/null | grep -q '^before=' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://api.example.test/images/cats/tom.jpg; curl -sS -m 10 http://api.example.test/files/docs/a.txt
before=cats/tom.jpg section=images after=images
file=docs/a.txt section=files
```
<!-- capture: after= is the map's capture, not the location's; the named $file survives -->

- **`map $uri $section { ... }`** defines `$section` from `$uri`: the first path segment, by the named group `top`, or `none` ([[variables-and-maps]] teaches `map`). Being in `http`, it is available to every server.
- **`set $before $1;`** copies the location's capture while it is fresh: `cats/tom.jpg`.
- **`set $s $section;`** uses the map for the first time in this request, which runs its expression on `/images/cats/tom.jpg`. It matched, and `(?<top>...)`, group 1 of the map's expression, became the new `$1`.
- **`set $after $1;`** therefore got `images`. Nothing in that location says so.
- In `/files/`, **`$file`** is a named capture, a variable of its own, and the map's match left it alone.

The rule that falls out: use a positional capture only in the directive that matched, or copy it with `set` straight after; for anything else, name it.

## Captures and security

Captures are also where nginx's own code has had bugs: in 2026, CVE-2026-9256, a heap overflow with overlapping captures in the rewrite module, fixed in 1.31.1 and 1.30.2, and CVE-2026-42533, a heap overflow with `map` and regex captures, fixed in 1.31.3 and 1.30.4, both on the [security advisories](https://nginx.org/en/security_advisories.html) page. The lab's 1.31.8 has both fixes. [[hardening-nginx]] is about keeping up.

```console runnable
$ sudo rm /etc/nginx/conf.d/captures.conf /etc/nginx/conf.d/section.conf; sudo nginx -s reload
```

```mistakes
- **Using `$1` far from its match.** Any later regular expression, a `map` lookup included, replaces it; name the group or copy it with `set` at once.
- **Writing `$10`.** It is `$1` and a `0`; past nine groups, use names.
- **Leaving out `^` and `$`.** `~example\.test` also matches `notexample.test.evil`; anchor both ends.
- **Forgetting to escape dots.** In `~^www.example.test$` each `.` matches any character.
- **Not quoting an expression with `{`, `}` or `;`.** The parser cuts it at that character.
```

## Practice

```quiz
id: rc-number
question: "In `location ~ ^/(a|b)/(?:x|y)/([0-9]+)$`, which group is $2?"
options:
  - "`(?:x|y)`"
  - text: "`([0-9]+)`"
    correct: true
  - "`(a|b)`"
  - "There is no $2"
explain: "(?:...) does not capture, so the digits are the second capturing group."
```

```quiz
id: rc-shared
question: "A location captures $1 and then evaluates a map whose source values are regular expressions, and the map matches. What is $1 now?"
options:
  - "Still the location's capture"
  - text: "The map's first group, or empty if it has none"
    correct: true
  - "The map's resulting value"
  - "An error"
explain: "Positional captures are one set; the map's successful match replaced it."
```

```quiz
id: rc-named
question: "Why are named captures the preferred way to use a value in another directive?"
options:
  - "They are faster"
  - text: "They are variables, and another match replaces them only if it uses the same name"
    correct: true
  - "They can hold more than nine values"
  - "Positional captures do not work in return"
explain: "From Regular expression captures."
```

```quiz
id: rc-ten
question: "A location has ten groups and its return uses $10. What does it print?"
options:
  - "The tenth group"
  - text: "The first group followed by 0"
    correct: true
  - "Nothing; nginx -t fails"
  - "The whole match"
explain: "Positional captures are $1 to $9: one digit after the $."
```

```quiz
id: rc-quote
question: "Which line gives a server for www.example.test?"
options:
  - text: "`server_name ~^w{3}\\.example\\.test$;`"
    why: "nginx refuses it: the { opens a block, and the directive is not terminated by \";\"."
  - text: "`server_name \"~^w{3}\\.example\\.test$\";`"
    correct: true
  - text: "`server_name ~^w\\{3\\}\\.example\\.test$;`"
    why: "nginx loads it, but \\{ is a literal brace to PCRE2, so it matches w{3}.example.test."
  - "None: braces are not allowed in server names"
explain: "Quote any expression with braces or a semicolon."
```

```task
id: rc-products
title: Products by name
goal: |
  Write a server for `shop.example.test` in `/etc/nginx/conf.d/shop.conf` with one regex location for paths `/p/CATEGORY/ID`, where CATEGORY is lowercase letters and ID is digits. It answers status 200 with `category=CATEGORY id=ID`, using named captures, `(?<name>...)`. Any other path, `/p/shoes/12x` included, must get 404, so add no `location /`. Reload.
hints:
  - "`location ~ ^/p/(?<category>[a-z]+)/(?<id>[0-9]+)$ { ... }`"
  - "`return 200 \"category=$category id=$id\\n\";`"
checks:
  - name: /p/shoes/1234
    run: curl -sS -m 10 http://shop.example.test/p/shoes/1234 2>&1 | head -c 200
    expect: category=shoes id=1234
    within: 30
  - name: /p/hats/7
    run: curl -sS -m 10 http://shop.example.test/p/hats/7 2>&1 | head -c 200
    expect: category=hats id=7
  - name: /p/shoes/12x gets 404
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://shop.example.test/p/shoes/12x 2>&1
    expect: "404"
  - name: The location uses named captures
    run: sudo grep -c -E '\(\?P?<[a-z_]+>' /etc/nginx/conf.d/shop.conf 2>&1
    match: '[1-9][0-9]*'
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      default_type text/plain;

      location ~ ^/p/(?<category>[a-z]+)/(?<id>[0-9]+)$ {
          return 200 "category=$category id=$id\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: rc-sites
title: The site name survives
goal: |
  Write one server in `/etc/nginx/conf.d/sites.conf` for every name of the form `NAME.example.test` with a lowercase NAME, through a regular expression in `server_name` with a named capture. `/` answers `site=NAME`, and a regex location for `/img/FILE` answers `site=NAME file=FILE`. Reload. (The setup removes the lesson's `captures.conf`, whose regex server would match the same names.)
setup: sudo rm -f /etc/nginx/conf.d/captures.conf /etc/nginx/conf.d/section.conf /etc/nginx/conf.d/braces.conf
hints:
  - "`server_name ~^(?<site>[a-z]+)\\.example\\.test$;`"
  - "In `location ~ ^/img/(?<file>.+)$`, a positional `$1` would be the file, not the site: use the names."
checks:
  - name: admin.example.test/ answers site=admin
    run: curl -sS -m 10 http://admin.example.test/ 2>&1 | head -c 200
    expect: site=admin
    within: 30
  - name: www.example.test/img/logo.png
    run: curl -sS -m 10 http://www.example.test/img/logo.png 2>&1 | head -c 200
    expect: site=www file=logo.png
  - name: news.example.test/img/a/b.jpg keeps the slash
    run: "curl -sS -m 10 -H 'Host: news.example.test' http://127.0.0.1/img/a/b.jpg 2>&1 | head -c 200"
    expect: site=news file=a/b.jpg
solution: |
  sudo tee /etc/nginx/conf.d/sites.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name ~^(?<site>[a-z]+)\.example\.test$;
      default_type text/plain;

      location / {
          return 200 "site=$site\n";
      }
      location ~ ^/img/(?<file>.+)$ {
          return 200 "site=$site file=$file\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
