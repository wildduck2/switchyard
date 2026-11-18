---
id: directives-and-contexts
title: Directives, blocks and contexts
summary: "nginx's configuration is a tree of directives: simple ones that end with a semicolon, and blocks whose braces hold more directives. Read the stock files as that tree, from the main context through events and http to server and location, read any directive's Syntax, Default and Context in the docs, split a line into parameters the way nginx's parser does, and read every kind of syntax error it reports, including the missing semicolon it never reports."
minutes: 40
objectives:
  - Tell a simple directive from a block directive, and name the contexts of the stock files, main, `events`, `http`, `server` and `location`
  - Read a directive's Syntax, Default and Context rows in the docs, and find any directive in the alphabetical index
  - Split a line into parameters as nginx does, with whitespace, `;`, braces, `#`, quotes and backslashes
  - Read the parser's errors, `unknown directive`, `is not allowed here`, `invalid number of arguments`, `is duplicate` and `unexpected end of file`, and find the real mistake behind each
  - Spot the missing semicolon that `nginx -t` accepts
sources:
  - title: "nginx: Beginner's Guide (configuration file's structure)"
    url: https://nginx.org/en/docs/beginners_guide.html
  - title: "nginx: Core functionality (events, include)"
    url: https://nginx.org/en/docs/ngx_core_module.html
  - title: "nginx: Module ngx_http_core_module (http, server, location)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html
  - title: "nginx: Alphabetical index of directives"
    url: https://nginx.org/en/docs/dirindex.html
  - title: "nginx: Development guide (configuration directives)"
    url: https://nginx.org/en/docs/dev/development_guide.html
  - title: "nginx source: the configuration parser, src/core/ngx_conf_file.c"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_conf_file.c
resources:
  - title: "nginx: Module ngx_http_rewrite_module (return)"
    url: https://nginx.org/en/docs/http/ngx_http_rewrite_module.html
    kind: reference
    note: "`return`, which this module uses to answer without files; [[rewrites-and-redirects]] teaches it in full."
---

## Two kinds of directive

The [Beginner's Guide](https://nginx.org/en/docs/beginners_guide.html) puts the whole language in a paragraph: "nginx consists of modules which are controlled by directives specified in the configuration file. Directives are divided into simple directives and block directives. A simple directive consists of the name and parameters separated by spaces and ends with a semicolon (;). A block directive has the same structure as a simple directive, but instead of the semicolon it ends with a set of additional instructions surrounded by braces ({ and }). If a block directive can have other directives inside braces, it is called a context."

The stock `nginx.conf`, without its blank lines:

```console runnable
$ grep -n -v '^$' /etc/nginx/nginx.conf
2:user  nginx;
3:worker_processes  auto;
5:error_log  /var/log/nginx/error.log notice;
6:pid        /run/nginx.pid;
9:events {
10:    worker_connections  1024;
11:}
14:http {
15:    include       /etc/nginx/mime.types;
16:    default_type  application/octet-stream;
18:    log_format  main  '$remote_addr - $remote_user [$time_local] "$request" '
19:                      '$status $body_bytes_sent "$http_referer" '
20:                      '"$http_user_agent" "$http_x_forwarded_for"';
22:    access_log  /var/log/nginx/access.log  main;
24:    sendfile        on;
25:    #tcp_nopush     on;
27:    keepalive_timeout  65;
29:    #gzip  on;
31:    include /etc/nginx/conf.d/*.conf;
32:}
```
<!-- capture: the stock file's lines and their numbers; later lessons quote line 27 (keepalive_timeout) and line 31 (the conf.d include) -->

`grep -n -v '^$'` prints every line that is not empty, with its number. Read it as nginx does:

| Lines | What they are | Context they sit in |
| --- | --- | --- |
| 2 to 6 | Simple directives: a name, parameters, `;` | **main**, outside every block |
| 9 to 11 | `events { ... }`, a block holding `worker_connections` | main; its inside is the `events` context |
| 14 to 32 | `http { ... }`, a block holding everything about HTTP | main; its inside is the `http` context |
| 18 to 20 | One directive over three lines: `log_format` ends at the `;` on line 20 | `http` |
| 25, 29 | Comments: from `#` to the end of the line | none, nginx skips them |
| 31 | `include`, which reads every `conf.d/*.conf` file here, inside `http` | `http` |

The first four lines belong to the core module, and [[what-nginx-is]] and [[installing-and-running]] explained what they do. Here they matter for where they stand: "Directives placed in the configuration file outside of any contexts are considered to be in the main context."

The two blocks of the main context come from the docs like this:

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`events`](https://nginx.org/en/docs/ngx_core_module.html#events) | `events { ... }` | none | main |
| [`http`](https://nginx.org/en/docs/http/ngx_http_core_module.html#http) | `http { ... }` | none | main |

`events` "provides the configuration file context in which the directives that affect connection processing are specified", and `http` the one "in which the HTTP server directives are specified". There is one of each: a second `http` block has been refused since 1.9.3 as `"http" directive is duplicate`.

The file the last `include` reads, `default.conf`, holds the next two levels:

```console runnable
$ grep -n -v -e '^\s*#' -e '^\s*$' /etc/nginx/conf.d/default.conf
1:server {
2:    listen       80;
3:    server_name  localhost;
7:    location / {
8:        root   /usr/share/nginx/html;
9:        index  index.html index.htm;
10:    }
16:    error_page   500 502 503 504  /50x.html;
17:    location = /50x.html {
18:        root   /usr/share/nginx/html;
19:    }
43:}
```
<!-- capture: the line numbers of default.conf without its comments -->

`-v -e '^\s*#' -e '^\s*$'` drops the comment lines and the empty ones, so the commented-out examples vanish. What is left is a `server` block, one virtual server, and inside it two `location` blocks, each a set of directives for the requests whose path they match. [[servers-and-locations]] is about how nginx picks them.

## The tree of contexts

Every directive lives in some context, and the contexts nest:

```
main                  user, worker_processes, error_log, pid, load_module ...
  events              worker_connections, use, multi_accept ...
  http                include, default_type, sendfile, keepalive_timeout ...
    server            listen, server_name, and most http directives again
      location        root, index, return, proxy_pass ...
        location      (nested)
        if            (inside a location)
    upstream          server, keepalive, zone ...
    map, geo, split_clients, types   (blocks with entries of their own)
  stream              TCP and UDP: server, upstream, map ...
  mail                the mail proxy
```

The parser enforces it. The [Development guide](https://nginx.org/en/docs/dev/development_guide.html) shows each directive declared with flags for the contexts it may appear in, `NGX_MAIN_CONF`, `NGX_EVENT_CONF`, `NGX_HTTP_MAIN_CONF` (the `http` block), `NGX_HTTP_SRV_CONF`, `NGX_HTTP_LOC_CONF`, `NGX_HTTP_UPS_CONF`, `NGX_HTTP_LIF_CONF` (an `if` in a location) and more, and "the configuration parser uses these flags to throw an error in case of a misplaced directive".

Some blocks are not contexts. `types`, `map`, `geo`, `split_clients` and `charset_map` hold entries in a small syntax of their own: the first word of each line is a value, not a directive name. `mime.types` is one `types` block:

```console runnable
$ head -5 /etc/nginx/mime.types; grep -c ';' /etc/nginx/mime.types

types {
    text/html                                        html htm shtml;
    text/css                                         css;
    text/xml                                         xml;
86
```
<!-- capture: the first lines and the number of entries in the package's mime.types -->

`text/html html htm shtml;` is not a directive called `text/html`: the `types` handler reads it as "these extensions get this type". There are 86 entries in all, each ending in `;`.

### One name, several directives

A context also decides which directive a name means. `server` inside `http` opens a virtual server; inside an `upstream` it adds a back end to a group; inside `stream` it opens a TCP or UDP server, and inside a `stream` `upstream` it adds a TCP back end; inside `mail` it opens a mail proxy server. Five directives, from five modules, share the name.

## Reading a directive's documentation

Every module page on nginx.org gives each directive the same rows. [`include`](https://nginx.org/en/docs/ngx_core_module.html#include), and [`keepalive_timeout`](https://nginx.org/en/docs/http/ngx_http_core_module.html#keepalive_timeout) for contrast:

| Row | `include` | `keepalive_timeout` |
| --- | --- | --- |
| Syntax | `include file \| mask;` | `keepalive_timeout timeout [header_timeout];` |
| Default | none | `keepalive_timeout 75s;` |
| Context | any | `http`, `server`, `location` |

- **Syntax**: the name, then the parameters. `a | b` is a choice, `[x]` may be left out, `...` may repeat, and `{ ... }` marks a block. Words in italics on the page, like *timeout*, are values you write; words in plain type, like `on`, are literal.
- **Default**: the value when no level of the configuration sets it; a dash, none, means the directive does nothing unless written. The stock file sets `keepalive_timeout 65;`, so 75 seconds is the default it overrides.
- **Context**: where it may appear. `any` means every context; `if in location` means inside an `if` block that is inside a `location`.
- A line such as **This directive appeared in version 1.9.11** (from `load_module`'s entry), or a version in brackets after a parameter, says when it arrived. This course names every version after 1.26 for that reason.

To find a directive without knowing its module, the [alphabetical index of directives](https://nginx.org/en/docs/dirindex.html) lists all of them, about a thousand, each linked to its module page. A name in more than one module appears once per module, with the module in brackets: `server` has five lines, `server (ngx_http_core_module)`, `server (ngx_http_upstream_module)`, `server (ngx_mail_core_module)`, `server (ngx_stream_core_module)` and `server (ngx_stream_upstream_module)`.

## A server of your own

A file in `conf.d` is read inside `http`, so it may hold a `server` block:

```console runnable
$ sudo tee /etc/nginx/conf.d/first.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name example.test;
>
>     location / {
>         return 200 "hello from example.test\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -q 'hello from' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -i http://example.test/
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 12:00:00 GMT
Content-Type: application/octet-stream
Content-Length: 24
Connection: keep-alive

hello from example.test
```
<!-- capture: the response headers; Content-Type is application/octet-stream from the http block's default_type -->

| Line | What it does |
| --- | --- |
| `server { ... }` | A virtual server, in the `http` context the `include` put it in |
| `listen 80;` | Accept connections on port 80 for it |
| `server_name example.test;` | Answer requests whose `Host` is `example.test`; the lab maps the name to 127.0.0.1 |
| `location / { ... }` | Every path, as every path starts with `/` |
| `return 200 "hello from example.test\n";` | Answer at once with status 200 and this text, no file involved; `\n` is a newline |

- **`sudo tee ... <<'EOF'`** writes the lines up to `EOF` to the file as root; the quotes around `'EOF'` stop the shell from touching the `$` and `\` inside.
- **`nginx -t && nginx -s reload`** tests every file and reloads only if the test passed. The loop then waits, ten seconds at most, for the new workers to answer, since a reload returns before they do.
- **`Content-Type: application/octet-stream`** comes from `default_type application/octet-stream;` on line 16 of `nginx.conf`. Nothing in this server set a type, so it got the one set two levels up, in `http`. That is inheritance, which this module's lesson on inheritance takes apart.
- **`Content-Length: 24`**: the 23 characters of the text and its newline.
- **`HTTP/1.1 200 OK`** is the status `return` asked for; **`Server`**, **`Date`** and **`Connection: keep-alive`** are the lines nginx adds to every response, as in [[what-nginx-is]].

## How nginx reads a line

The parser, `ngx_conf_read_token()` in [`src/core/ngx_conf_file.c`](https://github.com/nginx/nginx/blob/master/src/core/ngx_conf_file.c), turns the text into words and stops at `;`, `{` or `}`:

| Character | What it does |
| --- | --- |
| Space, tab, newline | Separate parameters. Any number of them counts as one, so a directive may run over many lines |
| `;` | Ends a simple directive |
| `{` and `}` | Open and close a block. `{` right after `$`, as in `${name}`, belongs to a variable name instead |
| `#` | Starts a comment, but only where a new parameter could start: in `a#b` it is an ordinary character |
| `"..."` or `'...'` | One parameter, which may hold spaces, `;`, `{`, `}` and `#`. After the closing quote must come a space, `;` or `{` |
| `\` | Makes the next character ordinary, so `\;` or `\ ` stay inside a parameter. Then `\"`, `\'` and `\\` become the character, and `\n`, `\t`, `\r` a newline, a tab, a carriage return. Any other pair, like `\d` or `\.` in a regular expression, stays as written |

A server that needs every rule at once:

```console runnable
$ sudo tee /etc/nginx/conf.d/quotes.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name www.example.test;
>     default_type text/plain;
>
>     location / {
>         return 200 "one;two {three} #four 'five'\n";   # a comment after the directive
>     }
>     location /single {
>         return 200 'a "double" quote, a tab:\tthen text\n';
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://www.example.test/ 2>/dev/null | grep -q '^one;two' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://www.example.test/; curl -sS -m 10 http://www.example.test/single | cat -A
one;two {three} #four 'five'
a "double" quote, a tab:^Ithen text$
```
<!-- capture: both bodies; cat -A shows the tab as ^I and the line end as $ -->

- Inside the double quotes, `;`, the braces, `#` and the single quotes are text. The `#` after the closing `;` starts a real comment.
- **`default_type text/plain;`** in the server overrides the `application/octet-stream` of `http`, so these answers are text.
- **`cat -A`** shows invisible characters: `^I` is the tab that `\t` made, `$` the end of the line.

## When nginx cannot read it

`nginx -t` names the file and line of each error. A small function writes a test file and prints the first line of the verdict; `printf '%b\n'` turns each `\n` in its argument into a new line:

```console runnable
$ try() { printf '%b\n' "$1" | sudo tee /etc/nginx/conf.d/broken.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1; }

$ try 'retrun 204;'
nginx: [emerg] unknown directive "retrun" in /etc/nginx/conf.d/broken.conf:1

$ try 'listen 80;'
nginx: [emerg] "listen" directive is not allowed here in /etc/nginx/conf.d/broken.conf:1

$ try 'keepalive_timeout 30;'
nginx: [emerg] "keepalive_timeout" directive is duplicate in /etc/nginx/conf.d/broken.conf:1

$ try 'server { listen 80; sendfile yes; }'
nginx: [emerg] invalid value "yes" in "sendfile" directive, it must be "on" or "off" in /etc/nginx/conf.d/broken.conf:1

$ try 'server {\n    listen 80;\n    server_name api.example.test;\n    default_type text/plain\n    return 204;\n}'
nginx: [emerg] invalid number of arguments in "default_type" directive in /etc/nginx/conf.d/broken.conf:5

$ try 'server {\n    listen 80;\n    location / {\n        return 204;\n}'
nginx: [emerg] unexpected end of file, expecting "}" in /etc/nginx/conf.d/broken.conf:6

$ try 'server { listen 80; } }'
nginx: [emerg] unexpected "}" in /etc/nginx/conf.d/broken.conf:1

$ try 'server { listen 80; return 200 "unclosed; }'
nginx: [emerg] unexpected end of file, expecting ";" or "}" in /etc/nginx/conf.d/broken.conf:2

$ sudo rm /etc/nginx/conf.d/broken.conf
```
<!-- capture: each message and its line number; the end-of-file errors report the line after the last newline -->

| Message | What happened |
| --- | --- |
| `unknown directive "retrun"` | No module, built in or loaded, defines that name: a typo, or a module that is not loaded |
| `"listen" directive is not allowed here` | A real directive in the wrong context: `conf.d` files are read in `http`, and `listen` belongs in `server` |
| `"keepalive_timeout" directive is duplicate` | The same single-value directive twice at one level: `nginx.conf` already sets it in `http`, and this file is in `http` too. In a `server` it would be fine, as that is another level |
| `invalid value "yes" ... it must be "on" or "off"` | An on/off directive, a **flag**, given something else |
| `invalid number of arguments in "default_type"` on line 5 | The `;` is missing on line 4, so the parser read on to the next `;` and got `default_type text/plain return 204`. The error points at the line where that `;` was, one after the mistake |
| `unexpected end of file, expecting "}"` | A block was never closed. The file ended inside `server`; the line is the one after the file's last newline |
| `unexpected "}"` | One brace too many |
| `unexpected end of file, expecting ";" or "}"` | A quote was opened and never closed, so the rest of the file became one parameter |

Every message is `[emerg]`, the level of a configuration nginx cannot run with: a reload with one of them keeps the old configuration, and a start fails, as [[what-nginx-is]] showed.

## The missing semicolon nobody reports

A missing `;` is an error only when the joined directive ends up with the wrong number of parameters, or runs into a `{`. When the directive that lost its `;` takes any number of parameters, nothing complains:

```console runnable
$ sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
> server {
>     server_name shop.example.test
>     listen 8090;
>     return 200 "shop\n";
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://shop.example.test/ 2>/dev/null | grep -qx shop || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://shop.example.test:8090/; curl -sS -m 10 http://shop.example.test/
curl: (7) Failed to connect to shop.example.test port 8090 after 0 ms: Could not connect to server
shop
```
<!-- capture: curl's exact wording for the refused connection; the second request answers shop -->

[`server_name`](https://nginx.org/en/docs/http/ngx_http_core_module.html#server_name) takes `name ...`, any number of names, so the server got three: `shop.example.test`, `listen` and `8090`. It has no `listen` at all, and a server without one listens on `*:80` when nginx runs as root (the default is `listen *:80 | *:8000;`), so it answers on 80 and nothing listens on 8090. `nginx -t` checks that the text parses, not that it means what you meant.

```console runnable
$ sudo rm /etc/nginx/conf.d/shop.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

## Order

Most directives are declarations: within a block, `listen` before `server_name` or after it makes no difference, and a block's directives apply to its whole block wherever in it they stand. Three things do depend on order: the directives of the rewrite module (`return`, `rewrite`, `set`, `if`), which run in the order written; regular-expression locations, tried in the order they appear ([[servers-and-locations]]); and `include`, whose text lands exactly where the line is, the next lesson's subject.

```mistakes
- **Forgetting a `;`.** Sometimes `nginx -t` reports it one line late as `invalid number of arguments`; after a directive that takes many values, like `server_name` or `index`, it reports nothing.
- **Putting a directive in the wrong context.** `listen` in a `conf.d` file outside `server`, `worker_processes` anywhere but main: the docs' Context row says where each may go.
- **Setting a single-value directive twice at one level.** `keepalive_timeout` in a `conf.d` file collides with the one in `nginx.conf`'s `http`; set it in a `server` or edit the original.
- **Quoting only half a value, or leaving a quote open.** An open quote swallows the rest of the file.
- **Reading `text/html html;` in `mime.types` as a directive.** Inside `types`, `map` and `geo`, the lines are entries of the block's own syntax.
```

## Practice

```quiz
id: dc-context
question: "Which of these is a context, in the docs' sense?"
options:
  - "`worker_processes auto;`"
  - text: "`location / { ... }`"
    correct: true
    why: "A block whose braces hold other directives."
  - "`types { text/html html; }`"
  - "`keepalive_timeout 65;`"
explain: "`types` is a block, but its lines are entries, not directives."
```

```quiz
id: dc-conf-d
question: "In which context is a directive written at the top of a file in /etc/nginx/conf.d/, outside every block?"
options:
  - main
  - text: "`http`"
    correct: true
  - "`server`"
  - "`events`"
explain: "nginx.conf includes conf.d/*.conf inside its http block."
```

```quiz
id: dc-late
question: "nginx -t says invalid number of arguments in \"root\" directive in /etc/nginx/conf.d/a.conf:8. Where is the mistake most likely?"
options:
  - text: "A missing `;` at the end of the `root` line, line 7 or earlier"
    correct: true
  - "On line 8, which has too many words"
  - "In nginx.conf"
  - "`root` is not allowed in that context"
explain: "Without its `;`, the root line ran on until the next `;`, on line 8."
```

```quiz
id: dc-quote
question: "Which parameter needs quotes?"
options:
  - "`/usr/share/nginx/html`"
  - text: "A text with a space or a `;` in it"
    correct: true
  - "`application/json`"
  - "`$host`"
explain: "Unquoted, a space ends the parameter and a `;` ends the directive."
```

```quiz
id: dc-duplicate
question: "Why does `keepalive_timeout 30;` in a conf.d file fail as \"is duplicate\", when the same line in a server block works?"
options:
  - text: "The conf.d file is in the http block, which already sets it; a server is another level"
    correct: true
  - "keepalive_timeout may appear only once in the whole configuration"
  - "conf.d files cannot set timeouts"
  - "The value 30 is too small"
explain: "A single-value directive may be set once per level; each level below may set its own."
```

```task
id: dc-fix
title: Make a broken file load
goal: |
  `/etc/nginx/conf.d/admin.conf` has three mistakes. Fix them, without removing what the file is for, so that `nginx -t` passes, and reload: `http://admin.example.test/` must answer `admin ok` as `text/plain`.
setup: |
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80
      server_name admin.example.test;

      location / {
          default_type text/plain;
          retrun 200 "admin ok\n";
      }
  EOF
hints:
  - "Run `sudo nginx -t` after each fix: it names the next mistake and its line."
  - "One line lacks its `;`, one name is misspelt, and one brace is missing."
checks:
  - name: The configuration tests clean
    run: sudo nginx -t 2>&1 | tail -n 1
    expect: "nginx: configuration file /etc/nginx/nginx.conf test is successful"
  - name: admin.example.test answers admin ok
    run: curl -sS -m 10 http://admin.example.test/ 2>&1 | head -c 200
    expect: admin ok
    within: 30
  - name: As text/plain
    run: curl -sS -m 10 -o /dev/null -w '%{content_type}\n' http://admin.example.test/
    expect: text/plain
solution: |
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;

      location / {
          default_type text/plain;
          return 200 "admin ok\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: dc-quoted
title: A text with punctuation
goal: |
  Write a server for `static.example.test`, in `/etc/nginx/conf.d/static.conf`, whose every path answers status 200 with exactly this line, as `text/plain`, and reload:

      price: 5; size: {M} # final

hints:
  - "A `;`, braces and a `#` inside a parameter need quotes."
  - "`return 200 \"...\\n\";`, with `default_type text/plain;` in the server."
checks:
  - name: The body is the line, exactly
    run: curl -sS -m 10 http://static.example.test/anything 2>&1 | head -c 200
    expect: "price: 5; size: {M} # final"
    within: 30
  - name: As text/plain
    run: curl -sS -m 10 -o /dev/null -w '%{content_type}\n' http://static.example.test/
    expect: text/plain
solution: |
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      default_type text/plain;

      location / {
          return 200 "price: 5; size: {M} # final\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
