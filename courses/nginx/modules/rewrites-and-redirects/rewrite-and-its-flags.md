---
id: rewrite-and-its-flags
title: "rewrite and its flags"
summary: "rewrite matches a regular expression against the decoded path and replaces it, with the groups it captured. Rewrites run in order, each on the result of the one before; a flag stops them, and last, break, redirect and permanent stop them in four different ways. See what happens to the query string, why a trailing question mark matters, how to match without case, and watch every step in the error log with rewrite_log."
minutes: 40
objectives:
  - "Write `rewrite regex replacement [flag]` with positional and named captures, and say what it is matched against"
  - "Predict a chain of rewrites without flags, and what `last`, `break`, `redirect` and `permanent` each stop"
  - "Turn a rewrite into a redirect with a replacement that starts with `http://`, `https://` or `$scheme`"
  - "Keep, add to or drop the client's query string, with a trailing `?`"
  - "Match without case with `(?i)`, and quote expressions that hold `{`, `}` or `;`"
  - "Read each rewrite's match and result with `rewrite_log`, and read the compiled instructions the docs describe"
sources:
  - title: "nginx: rewrite"
    url: https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#rewrite
  - title: "nginx: rewrite_log"
    url: https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#rewrite_log
  - title: "nginx: Internal Implementation of ngx_http_rewrite_module"
    url: https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#internals
  - title: "nginx: location (the normalized URI)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#location
  - title: "nginx: Regular expression captures"
    url: https://nginx.org/en/docs/regex_captures.html
  - title: "nginx source: src/http/modules/ngx_http_rewrite_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_rewrite_module.c
  - title: "nginx source: src/http/ngx_http_script.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_script.c
resources:
  - title: "PCRE2 pattern syntax: internal option setting"
    url: https://www.pcre.org/current/doc/html/pcre2pattern.html#internaloptions
    kind: reference
    note: "`(?i)` and the other options a pattern can switch on for itself."
---

## rewrite

| Syntax | Default | Context |
| --- | --- | --- |
| `rewrite regex replacement [flag];` | none | `server`, `location`, `if` |

[`rewrite`](https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#rewrite): "If the specified regular expression matches a request URI, URI is changed as specified in the replacement string. The rewrite directives are executed sequentially in order of their appearance in the configuration file. It is possible to terminate further processing of the directives using flags. If a replacement string starts with "http://", "https://", or "$scheme", the processing stops and the redirect is returned to a client."

- **What it matches**: the request's current URI, `$uri`: the path without the query string, "after decoding the text encoded in the "%XX" form, resolving references to relative path components "." and "..", and possible compression of two or more adjacent slashes into a single slash", as [`location`](https://nginx.org/en/docs/http/ngx_http_core_module.html#location) puts it. So `/a%20b` is matched as `/a b`, and no rewrite can see `?id=7`.
- **The replacement** is text with `$1` to `$9` for the expression's groups, named captures, and any variable. Its own groups are fresh when the replacement is built, so the lifetime trouble of [[the-configuration-language]] does not arise inside one `rewrite`.
- **Case**: `rewrite` has no `~*`. The source compiles its expression with no options (a `/* TODO: NGX_REGEX_CASELESS */` sits where one would go), so the expression switches case off itself, with PCRE2's `(?i)` at its start.
- **Quoting**: "If a regular expression includes the "}" or ";" characters, the whole expressions should be enclosed in single or double quotes."

The flags:

| Flag | After a match |
| --- | --- |
| none | nginx goes on to the next rewrite-module directive, with the new URI; when the list is done and the URI changed, it searches the locations again |
| `last` | "stops processing the current set of ngx_http_rewrite_module directives and starts a search for a new location matching the changed URI" |
| `break` | "stops processing the current set of ngx_http_rewrite_module directives as with the break directive": the request stays where it is |
| `redirect` | "returns a temporary redirect with the 302 code" |
| `permanent` | "returns a permanent redirect with the 301 code" |

A replacement that starts with `http://`, `https://` or `$scheme` is a 302 redirect with or without `redirect`. `rewrite` makes only these two codes: a 303, 307 or 308 takes a `return`.

## A chain of rewrites

A server with seven rewrites at server level and `rewrite_log` on, so the error log shows every step:

```sh runnable
sudo tee /etc/nginx/conf.d/rw.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test;
    default_type text/plain;
    rewrite_log on;

    rewrite ^/a/(.*)$         /b/$1;
    rewrite ^/b/(.*)$         /c/$1;
    rewrite ^/x/(.*)$         /b/$1 last;
    rewrite ^/old/(.*)$       /new/$1 permanent;
    rewrite ^/tmp/(.*)$       /new/$1 redirect;
    rewrite ^/out/(.*)$       https://www.example.test/$1;
    rewrite (?i)^/docs/(.*)$  /c/manual/$1;

    location /b/   { return 200 "b: uri=$uri args=$args request_uri=$request_uri\n"; }
    location /c/   { return 200 "c: uri=$uri args=$args request_uri=$request_uri\n"; }
    location /new/ { return 200 "new: uri=$uri\n"; }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/a/1 2>/dev/null | grep -q '^c:' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /a/1 /b/1 /x/1 /DOCS/intro '/a/2?lang=en'; do curl -sS -m 10 "http://example.test$p"; done
c: uri=/c/1 args= request_uri=/a/1
c: uri=/c/1 args= request_uri=/b/1
b: uri=/b/1 args= request_uri=/x/1
c: uri=/c/manual/intro args= request_uri=/DOCS/intro
c: uri=/c/2 args=lang=en request_uri=/a/2?lang=en
```
<!-- capture: which location answered each request, and the three variables -->

- **`/a/1`**: the first rewrite made it `/b/1`, and with no flag the list went on: the second rewrite saw `/b/1` and made it `/c/1`. The rest did not match, and the location search with `/c/1` found `location /c/`.
- **`/b/1`**, asked for directly, went the same way from the second rewrite: every rewrite sees what the ones before it left, whoever wrote the URI.
- **`/x/1`**: the third rewrite made it `/b/1` with **`last`**, which ended the list; the second rewrite, above it, never runs again, so `/b/1` stayed and `location /b/` answered.
- **`/DOCS/intro`**: only the last rewrite matched, thanks to **`(?i)`**; the others are case-sensitive.
- **`$uri`** is the rewritten path; **`$request_uri`** is still what the client sent, and so is the request line in the access log. **`$args`** is the query, which the rewrites passed on untouched.

The redirects:

```console runnable
$ for p in '/old/page?id=7' /tmp/page /out/page; do printf '%-15s ' $p; curl -sS -m 10 -o /dev/null -w '%{http_code} %header{location}\n' "http://example.test$p"; done
/old/page?id=7  301 http://example.test/new/page?id=7
/tmp/page       302 http://example.test/new/page
/out/page       302 https://www.example.test/page
```
<!-- capture: 301, 302 and 302, with the Locations -->

**`permanent`** gave 301 and **`redirect`** 302, and nginx completed their relative replacements as the first lesson showed, keeping the query. The replacement that starts with **`https://`** redirected with no flag at all. At server level, a redirect ends the request before any location is chosen: `location /new/` never answered here.

### rewrite_log

| Syntax | Default | Context |
| --- | --- | --- |
| `rewrite_log on \| off;` | `rewrite_log off;` | `http`, `server`, `location`, `if` |

[`rewrite_log`](https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#rewrite_log) "Enables or disables logging of ngx_http_rewrite_module module directives processing results into the error_log at the notice level." The stock `error_log /var/log/nginx/error.log notice;` keeps notices, so they are there; at `warn` or above they would not be. Each line ends with the request, which the `grep` picks, and the `sed` strips the date and process before the message and the client details after it:

```console runnable
$ grep -F 'request: "GET /a/1 ' /var/log/nginx/error.log | tail -n 9 | sed -E 's/^[^*]*\*[0-9]+ //; s/, client: .*//'
"^/a/(.*)$" matches "/a/1"
rewritten data: "/b/1", args: ""
"^/b/(.*)$" matches "/b/1"
rewritten data: "/c/1", args: ""
"^/x/(.*)$" does not match "/c/1"
"^/old/(.*)$" does not match "/c/1"
"^/tmp/(.*)$" does not match "/c/1"
"^/out/(.*)$" does not match "/c/1"
"(?i)^/docs/(.*)$" does not match "/c/1"

$ grep -F 'request: "GET /x/1 ' /var/log/nginx/error.log | tail -n 4 | sed -E 's/^[^*]*\*[0-9]+ //; s/, client: .*//'
"^/a/(.*)$" does not match "/x/1"
"^/b/(.*)$" does not match "/x/1"
"^/x/(.*)$" matches "/x/1"
rewritten data: "/b/1", args: ""

$ grep -F 'request: "GET /old/page?id=7 ' /var/log/nginx/error.log | tail -n 1 | sed -E 's/^[^*]*\*[0-9]+ //; s/, client: .*//'
rewritten redirect: "/new/page?id=7"
```
<!-- capture: the nine lines for /a/1, the four for /x/1 that stop at last, and the redirect line -->

- **`"REGEX" matches "URI"`** and **`does not match`**: every rewrite in the list is tried, in order, against the URI as it is at that moment; the `/a/1` request tried all seven.
- **`rewritten data: "/b/1", args: ""`**: the new URI and the query after an internal rewrite.
- **`rewritten redirect: "..."`**: the `Location` a redirect will carry, before nginx makes it absolute.
- For `/x/1`, nothing after the `last`: that is what "stops processing" looks like.

`rewrite_log` is for finding out what a rule does. It writes several lines per request, so turn it off when you are done. The debug log of [[logging]] shows the same and much more, location by location, but needs `nginx-debug`.

## The query string

"If a replacement string includes the new request arguments, the previous request arguments are appended after them. If this is undesired, putting a question mark at the end of a replacement string avoids having them appended":

```console runnable
$ sudo tee /etc/nginx/conf.d/args.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name api.example.test;
>     default_type text/plain;
>
>     rewrite ^/users/(.*)$    /show?user=$1? last;
>     rewrite ^/people/(.*)$   /show?user=$1 last;
>     rewrite ^/members/(.*)$  /show last;
>     rewrite ^/go/(.*)$       /show?to=$1 permanent;
>
>     location = /show { return 200 "uri=$uri args=$args user=$arg_user\n"; }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/members/x 2>/dev/null | grep -q '^uri=' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in users people members; do curl -sS -m 10 "http://api.example.test/$p/ana?tab=2"; done; curl -sS -m 10 -o /dev/null -w '%header{location}\n' 'http://api.example.test/go/home?tab=2'
uri=/show args=user=ana user=ana
uri=/show args=user=ana&tab=2 user=ana
uri=/show args=tab=2 user=
http://api.example.test/show?to=home&tab=2
```
<!-- capture: the three internal results, and the redirect with &tab=2 appended -->

- **`/show?user=$1?`**: a replacement with its own query and a final `?` replaced the query: `tab=2` was dropped.
- **`/show?user=$1`**: with no final `?`, the client's `tab=2` was appended after the new `user=ana`, with `&`.
- **`/show`**: a replacement with no query leaves the client's alone.
- **A redirect** follows the same rule: the client's query went after `to=home` in the `Location`.
- **`$arg_user`** is one argument from the query, empty when there is none.

The trailing `?` is also why the docs' old canonical-host redirect reads `rewrite ^ http://www.example.org$request_uri?;`: `$request_uri` already holds the query, and without the `?` nginx would append it a second time. This module's last lesson comes back to it.

## How rewrites are compiled

The docs' [Internal Implementation](https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#internals): the module's directives "are compiled at the configuration stage into internal instructions that are interpreted during request processing. An interpreter is a simple virtual stack machine." Its example:

```nginx
location /download/ {
    if ($forbidden) {
        return 403;
    }

    if ($slow) {
        limit_rate 10k;
    }

    rewrite ^/(download/.*)/media/(.*)\..*$ /$1/mp3/$2.mp3 break;
}
```

becomes:

```text
variable $forbidden
check against zero
    return 403
    end of code
variable $slow
check against zero
match of regular expression
copy "/"
copy $1
copy "/mp3/"
copy $2
copy ".mp3"
end of regular expression
end of code
```

The replacement is cut into copies of fixed text and of captures, done in order into a new buffer. "Note that there are no instructions for the limit_rate directive above as it is unrelated to the ngx_http_rewrite_module module": `limit_rate` is a setting of the `if` block's configuration, which this module's fourth lesson takes apart. And the docs' tip: putting the first slash inside the group, `^(/download/.*)/media/(.*)\..*$` with `$1/mp3/$2.mp3`, saves the `copy "/"` instruction. Small, but it shows what a rewrite costs: one regular expression run per rewrite tried, on every request that reaches it. That is the reason to put rewrites in the locations they belong to rather than in a long list at server level that every request walks.

## When rewrite is the wrong tool

- **A fixed redirect of a URL or a whole server**: `return 301 ...;` needs no regular expression. The [converting guide](https://nginx.org/en/docs/http/converting_rewrite_rules.html) calls the rewrite way "wrong, cumbersome, and ineffective".
- **A decision on the host or the query**: `rewrite` sees neither. A server per name ([[servers-and-locations]]), and `$arg_name`, `map` or `if` for the query (this module's fourth and fifth lessons).
- **"Serve the file if it exists, else the application"**: `try_files` ([[serving-static-content]]), not a rewrite and a file test.

```console runnable
$ sudo rm /etc/nginx/conf.d/rw.conf /etc/nginx/conf.d/args.conf; sudo nginx -s reload
```

```mistakes
- **Expecting a rewrite to see the query.** It matches `$uri`, the decoded path; use `$arg_name` or `$args`.
- **Forgetting that rewrites without a flag go on.** The next rewrite sees the new URI, and may change it again.
- **Dropping the client's query by accident, or keeping it by accident.** A final `?` drops it; a replacement with its own query appends it after `&`.
- **`~*` habits in rewrite.** There is no case-insensitive form; start the expression with `(?i)`.
- **An unquoted `{3}`.** The parser cuts the line at the brace; quote the expression.
- **Leaving `rewrite_log on` in production.** It writes several notice lines per request.
```

## Practice

```quiz
id: rw-match
question: "A client asks for `/shop/a%20b?page=2`. What string does `rewrite` match its expression against?"
options:
  - "`/shop/a%20b?page=2`"
  - "`/shop/a%20b`"
  - text: "`/shop/a b`"
    correct: true
  - "`shop/a b`"
explain: "The current URI, $uri: decoded, normalized, without the query."
```

```quiz
id: rw-chain
question: "At server level: `rewrite ^/a/(.*)$ /b/$1;` then `rewrite ^/b/(.*)$ /c/$1 last;` then `rewrite ^/c/(.*)$ /d/$1;`. What URI does nginx search the locations with, for `/a/x`?"
options:
  - "`/b/x`"
  - text: "`/c/x`"
    correct: true
  - "`/d/x`"
  - "`/a/x`"
explain: "The first rewrite has no flag, so the second sees /b/x and makes it /c/x with last, which ends the list before the third."
```

```quiz
id: rw-flags
question: "Which flags send the client a redirect?"
options:
  - "`last`"
  - "`break`"
  - text: "`redirect`"
    correct: true
  - text: "`permanent`"
    correct: true
explain: "302 and 301. A replacement that starts with http://, https:// or $scheme redirects with no flag."
```

```quiz
id: rw-args
question: "A client asks for `/u/ana?tab=2`. What query does the request end with after `rewrite ^/u/(.*)$ /profile?name=$1 last;`?"
options:
  - "`name=ana`"
  - text: "`name=ana&tab=2`"
    correct: true
  - "`tab=2`"
  - "`tab=2&name=ana`"
explain: "The client's query is appended after the new one, unless the replacement ends with ?."
```

```quiz
id: rw-case
question: "Which rewrite matches `/Images/a.png` and `/images/a.png`?"
options:
  - "`rewrite ~* ^/images/(.*)$ /img/$1;`"
  - text: "`rewrite (?i)^/images/(.*)$ /img/$1;`"
    correct: true
  - "`rewrite ^/images/(.*)$ /img/$1 nocase;`"
  - "`rewrite ^/[Ii]mages/(.*)$ /img/$1 last;`, and no other way"
explain: "rewrite takes no ~* and no case flag; the pattern switches case off itself. [Ii] works too, but is not the only way."
```

```task
id: rw-legacy
title: Old shop URLs
goal: |
  Write `/etc/nginx/conf.d/shop.conf` with a server for `static.example.test` whose `root` is `/home/learner/lab/shop` (the setup makes `products/hat.html` and `products/scarf.html` there). With `rewrite`:

  - `/p/NAME` (lowercase letters) serves the file `/products/NAME.html`, and the client never sees that path;
  - `/catalog/NAME` sends a permanent redirect to `/p/NAME`, keeping any query the client sent;
  - `/search/TERM` is rewritten inside nginx to `/find` with the query `q=TERM` and nothing else, so any query the client sent is dropped; `location = /find` answers `args=` followed by the query, `return 200 "args=$args\n";`.

  Reload.
setup: |
  mkdir -p /home/learner/lab/shop/products
  printf 'hat page\n' > /home/learner/lab/shop/products/hat.html
  printf 'scarf page\n' > /home/learner/lab/shop/products/scarf.html
hints:
  - "At server level, `rewrite ^/p/([a-z]+)$ /products/$1.html last;` leaves the file to the server's `root`."
  - "`permanent` keeps the client's query unless the replacement ends with `?`."
  - "`/find?q=$1?`: the final `?` drops the client's query."
checks:
  - name: /p/hat serves the hat page
    run: curl -sS -m 10 http://static.example.test/p/hat 2>&1 | head -c 200
    expect: hat page
    within: 30
  - name: /p/scarf is a 200 with no Location
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %header{location}' http://static.example.test/p/scarf 2>&1
    expect: "200"
  - name: /catalog/scarf?ref=mail is a 301 to /p/scarf with the query
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %header{location}' 'http://static.example.test/catalog/scarf?ref=mail' 2>&1
    expect: 301 http://static.example.test/p/scarf?ref=mail
  - name: /search/wool?page=3 ends with the query q=wool only
    run: curl -sS -m 10 'http://static.example.test/search/wool?page=3' 2>&1 | head -c 200
    expect: args=q=wool
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/shop;
      default_type text/plain;

      rewrite ^/p/([a-z]+)$       /products/$1.html last;
      rewrite ^/catalog/([a-z]+)$ /p/$1 permanent;
      rewrite ^/search/(.+)$      /find?q=$1? last;

      location = /find {
          return 200 "args=$args\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: rw-trace
title: Follow a chain in the log
goal: |
  The setup writes `/etc/nginx/conf.d/puzzle.conf`: a server for `shop.example.test` with four rewrites and `rewrite_log on`, and a `location /` that answers the same text for every URI, so the answer does not tell you where a request ended. Request `http://shop.example.test/go/x`, find in the error log the last URI the rewrites left, and write it alone on one line to `/home/learner/lab/final.txt`. Do not change the configuration.
setup: |
  mkdir -p /home/learner/lab
  sudo tee /etc/nginx/conf.d/puzzle.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      default_type text/plain;
      rewrite_log on;

      rewrite ^/go/(.*)$     /step/$1;
      rewrite ^/step/a(.*)$  /done/$1;
      rewrite ^/step/(.*)$   /step/a$1;
      rewrite ^/step/(a.*)$  /final/$1 last;

      location / {
          return 200 "you reached a page\n";
      }
  }
  EOF
  sudo nginx -t -q && sudo nginx -s reload
  i=0; until curl -sS -m 10 http://shop.example.test/ 2>/dev/null | grep -q reached || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
hints:
  - "`grep -F 'request: \"GET /go/x ' /var/log/nginx/error.log` shows the lines for that request."
  - "The lines that say `rewritten data:` hold each new URI; the last one is where the request ended."
checks:
  - name: final.txt holds the last URI
    run: cat /home/learner/lab/final.txt 2>&1
    expect: /final/ax
solution: |
  curl -sS -m 10 http://shop.example.test/go/x
  grep -F 'request: "GET /go/x ' /var/log/nginx/error.log | grep -o 'rewritten data: "[^"]*"' | tail -n 1 | cut -d'"' -f2 > ~/lab/final.txt
  cat ~/lab/final.txt
```
