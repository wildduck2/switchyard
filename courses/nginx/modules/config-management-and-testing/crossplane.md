---
id: crossplane
title: "crossplane: the configuration as JSON"
summary: "grep finds a directive but not the server it belongs to. crossplane parses nginx's configuration the way nginx does, includes and all, into JSON that jq and Python can query. Read its payload, list every server_name with its file and line, see why a header that comes from a snippet needs --combine, flag proxy_pass to a bare address with a Python audit, build text back from JSON without touching /etc/nginx and check that a round trip keeps the meaning, use lex, format and minify, and learn its limits: an exit status that is always 0, a parser that cannot read a conf.d fragment alone, and a directive table from 2022."
minutes: 40
objectives:
  - "Parse the loaded configuration with `crossplane parse` and read the payload: `config`, `parsed`, `directive`, `args`, `block`, `includes`"
  - "Query it with jq for directives with their file and line, and use `--combine` so the contents of included snippets are where nginx sees them"
  - "Write a Python audit with `crossplane.parse` that flags `proxy_pass` to a bare address"
  - "Build text from a payload without overwriting `/etc/nginx`, and check that a round trip keeps the meaning"
  - "Use `lex`, `format` and `minify`, and know crossplane's limits: exit status 0, no context for a fragment, a directive table from 2022"
sources:
  - title: "crossplane on GitHub (README)"
    url: https://github.com/nginxinc/crossplane
  - title: "crossplane on PyPI (release history: 0.5.8, September 2022)"
    url: https://pypi.org/project/crossplane/
  - title: "jq 1.8 Manual"
    url: https://jqlang.org/manual/
  - title: "Module ngx_http_v2_module (http2, since 1.25.1)"
    url: https://nginx.org/en/docs/http/ngx_http_v2_module.html
---

## Text is hard to query

`nginx -T` prints the configuration nginx loaded, and a `grep` on it finds every `server_name`. It cannot say which `server` block a line belongs to, whether an `add_header` sits in the server or in one of its locations, or which file an `include` pulled a line from. Answering those means parsing nginx's grammar: words, quoted strings, `;`, blocks in `{ }`, `include` and its file masks.

**crossplane**, from NGINX, does that parsing. Its project page calls it a "quick and reliable way to convert NGINX configurations into JSON and back". It reads `nginx.conf`, follows the includes as nginx would, and returns JSON; it can also build configuration text from that JSON. The node has it in the lab's Python environment:

```console runnable
$ crossplane --version; readlink -f "$(command -v crossplane)"
crossplane 0.5.8
/opt/nlab/venv/bin/crossplane
```
<!-- capture: the version and where the link points -->

Three sites give the lesson something to parse. One gets its security headers from a snippet, one sets one header itself, and one sets none:

```sh runnable
sudo mkdir -p /etc/nginx/snippets
sudo tee /etc/nginx/snippets/security-headers.conf > /dev/null <<'EOF'
add_header X-Content-Type-Options nosniff always;
add_header Referrer-Policy strict-origin-when-cross-origin always;
EOF
sudo tee /etc/nginx/conf.d/shop.example.test.conf > /dev/null <<'EOF'
upstream shop_app {
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    keepalive 16;
}

server {
    listen 80;
    server_name shop.example.test;
    include snippets/security-headers.conf;

    location / {
        proxy_pass http://shop_app;
    }
}
EOF
sudo tee /etc/nginx/conf.d/api.example.test.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name api.example.test;
    add_header X-Content-Type-Options nosniff always;

    location / {
        proxy_pass http://127.0.0.1:8083;
    }
}
EOF
sudo tee /etc/nginx/conf.d/admin.example.test.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name admin.example.test;

    location / {
        proxy_pass http://127.0.0.1:8083;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

- **`include snippets/security-headers.conf;`** is relative, so nginx looks for it under its configuration directory, `/etc/nginx/`.
- **`keepalive 16;`** keeps idle connections to the group's back ends open, so the shop reuses them. A bare `proxy_pass http://127.0.0.1:8083` creates an implicit group with no keepalive cache: every request opens a new connection.

## The payload

`crossplane parse FILE` prints the payload as one line of compact JSON. jq makes it readable; first the files it read and their status:

```console runnable
$ crossplane parse /etc/nginx/nginx.conf | jq -r '.status, (.config[] | "\(.status) \(.file)")'
ok
ok /etc/nginx/nginx.conf
ok /etc/nginx/mime.types
ok /etc/nginx/conf.d/admin.example.test.conf
ok /etc/nginx/conf.d/api.example.test.conf
ok /etc/nginx/conf.d/default.conf
ok /etc/nginx/conf.d/shop.example.test.conf
ok /etc/nginx/snippets/security-headers.conf
```
<!-- capture: the overall status and seven files in this order -->

- **`.status`** is `ok` or `failed` for the whole parse, and **`.errors`** lists every error with its file and line.
- **`.config`** is a list with one entry per file, in the order crossplane met them: the main file first, then each included file. Each entry has its own `file`, `status`, `errors` and `parsed`.

`parsed` holds the file's directives, one object each:

```console runnable
$ crossplane parse /etc/nginx/nginx.conf | jq -c '.config[0].parsed[0:4][]'
{"directive":"user","line":1,"args":["nginx"]}
{"directive":"worker_processes","line":2,"args":["auto"]}
{"directive":"error_log","line":4,"args":["/var/log/nginx/error.log","notice"]}
{"directive":"pid","line":5,"args":["/run/nginx.pid"]}
```
<!-- capture: the first four directives of the stock nginx.conf and their lines -->

- **`directive`** is the name, **`line`** the line it starts on, and **`args`** its arguments with the quotes removed: `'$remote_addr - ...'` becomes the string inside the quotes.
- A directive that opens a block, `events` or `http` or `server`, has a **`block`** key holding its directives in the same shape.
- Comments are dropped unless `--include-comments` is given.

An `include` points into that list instead of being expanded:

```console runnable
$ crossplane parse /etc/nginx/nginx.conf | jq -c '.config[0].parsed[] | select(.directive == "http") | .block[] | select(.directive == "include")'
{"directive":"include","line":14,"args":["/etc/nginx/mime.types"],"includes":[1]}
{"directive":"include","line":30,"args":["/etc/nginx/conf.d/*.conf"],"includes":[2,3,4,5]}
```
<!-- capture: the two includes, their lines, and the indexes 1 and 2 to 5 -->

**`includes`** lists the indexes in `.config` of the files the mask matched, sorted by name as nginx sorts them: `.config[2]` to `.config[5]` are the four `conf.d` files.

## Questions jq can answer

**`--combine`** goes one step further: it inlines every included file at its `include` statement, so the result is one file entry holding the whole configuration, and it adds a **`file`** key to every statement saying where the statement came from. Every `server_name`, with its file and line:

```console runnable
$ crossplane parse --combine /etc/nginx/nginx.conf | jq -r '.. | objects | select(.directive == "server_name") | "\(.file):\(.line) \(.args | join(" "))"'
/etc/nginx/conf.d/admin.example.test.conf:3 admin.example.test
/etc/nginx/conf.d/api.example.test.conf:3 api.example.test
/etc/nginx/conf.d/default.conf:3 localhost
/etc/nginx/conf.d/shop.example.test.conf:9 shop.example.test
```
<!-- capture: four names with their files and lines -->

- **`..`** "recursively descends `.`, producing every value", so the filter visits every object at every depth.
- **`objects`** keeps only objects, and **`select(.directive == "server_name")`** keeps the statements named `server_name`.
- **`"\(.file):\(.line) ..."`** is jq's string interpolation.

The combined form matters as soon as snippets are involved. Which `server` blocks send `Referrer-Policy`? Without `--combine`, the shop's server holds only the `include` statement:

```console runnable
$ crossplane parse /etc/nginx/nginx.conf | jq -c '.config[] | select(.file | endswith("shop.example.test.conf")) | .parsed[] | select(.directive == "server") | .block[] | [.directive, .args[0]]'
["listen","80"]
["server_name","shop.example.test"]
["include","snippets/security-headers.conf"]
["location","/"]
```
<!-- capture: four statements, the include unexpanded -->

The two `add_header` lines are in another entry of `.config`, the snippet's, with nothing saying which servers include it. With `--combine` they are where nginx sees them, inside the server, and `file` still says where they were written:

```console runnable
$ crossplane parse --combine /etc/nginx/nginx.conf | jq -r '.config[0].parsed[] | select(.directive == "http") | .block[] | select(.directive == "server") | select(any(.block[]; .directive == "add_header" and .args[0] == "Referrer-Policy")) | (.block[] | select(.directive == "server_name") | .args[0]), (.block[] | select(.directive == "add_header") | "  \(.file):\(.line) \(.args | join(" "))")'
shop.example.test
  /etc/nginx/snippets/security-headers.conf:1 X-Content-Type-Options nosniff always
  /etc/nginx/snippets/security-headers.conf:2 Referrer-Policy strict-origin-when-cross-origin always
```
<!-- capture: only the shop, with both headers from the snippet's lines 1 and 2 -->

- **`.config[0].parsed[] | select(.directive == "http") | .block[] | select(.directive == "server")`** walks down to the `server` blocks; with `--combine`, `.config` has one entry.
- **`any(.block[]; COND)`** is true when at least one statement in the server's own block meets the condition. Headers set in a `location` are not in `.block`, which is the point: this asks about the server level.
- The last part prints the server's name and then each of its `add_header` lines with their origin.

## An audit in Python

jq is good for questions; a check that a team runs on every change reads better as a program. crossplane is a Python library too: `crossplane.parse(path, combine=True)` returns the same payload as a dictionary. An audit that flags every `proxy_pass` to a bare address, which means an implicit group with no keepalive:

```sh runnable
mkdir -p ~/lab
tee ~/lab/bare-proxy-pass.py > /dev/null <<'EOF'
# bare-proxy-pass.py: flag proxy_pass to an address instead of an upstream group
import sys

import crossplane


def statements(block):
    for stmt in block:
        yield stmt
        yield from statements(stmt.get("block", []))


payload = crossplane.parse(sys.argv[1], combine=True)
if not payload["status"] == "ok":
    for error in payload["errors"]:
        print("parse error:", error["error"])
    sys.exit(2)

config = payload["config"][0]["parsed"]
groups = {s["args"][0] for s in statements(config) if s["directive"] == "upstream"}
found = 0
for s in statements(config):
    if s["directive"] == "proxy_pass":
        target = s["args"][0]
        host = target.split("://", 1)[-1].split("/", 1)[0]
        if "$" in target or host in groups:
            continue
        print(f'{s["file"]}:{s["line"]} proxy_pass {target}: no upstream group, so no keepalive')
        found += 1
sys.exit(1 if found else 0)
EOF
```

- **`statements(block)`** yields every statement at every depth, the Python version of jq's `..`.
- **`if not payload["status"] == "ok"`**: a configuration that does not parse fails the audit with status 2 instead of passing it with nothing found.
- **`groups`** collects the names of the `upstream` blocks.
- **`host`** is the part of the target between `://` and the first `/`: `shop_app` for `http://shop_app`, `127.0.0.1:8083` for `http://127.0.0.1:8083`. A name in `groups` is fine; a target with a variable is skipped, since its group is chosen per request.
- **`sys.exit(1 if found else 0)`** makes the result usable in a script or a CI job.

```console runnable
$ /opt/nlab/venv/bin/python3 ~/lab/bare-proxy-pass.py /etc/nginx/nginx.conf; echo "exit $?"
/etc/nginx/conf.d/admin.example.test.conf:6 proxy_pass http://127.0.0.1:8083: no upstream group, so no keepalive
/etc/nginx/conf.d/api.example.test.conf:7 proxy_pass http://127.0.0.1:8083: no upstream group, so no keepalive
exit 1
```
<!-- capture: the two bare proxy_pass lines and exit 1 -->

The script runs with the venv's `python3`, the one that can import `crossplane`.

## What crossplane cannot see

**A fragment is not a configuration.** Parse one `conf.d` file on its own:

```console runnable
$ crossplane parse /etc/nginx/conf.d/admin.example.test.conf | jq -r '.status, .errors[0].error'; crossplane parse /etc/nginx/conf.d/admin.example.test.conf > /dev/null; echo "exit $?"
failed
"server" directive is not allowed here in /etc/nginx/conf.d/admin.example.test.conf:1
exit 0
```
<!-- capture: failed, the context error at line 1, and exit 0 -->

crossplane checks each directive against the context it appears in, and a file parsed on its own is the main context, where `server` is not allowed. nginx gives the same error for the same reason. When nginx.conf includes this file, crossplane parses it in the `http` context of the `include`. The command line has no option to name a context, so audits always start from `nginx.conf`.

**The exit status is always 0.** The same command printed `failed` and exited 0. A script that relies on crossplane checks `.status` itself, as the Python audit does, or with `jq -e`, which exits 1 when the last value is `false` or `null`:

```console runnable
$ crossplane parse /etc/nginx/conf.d/admin.example.test.conf | jq -e '.status == "ok"' > /dev/null || echo "does not parse"
does not parse
```

**The directive table is from 2022.** crossplane 0.5.8 was released in September 2022, and its table of directives, contexts and argument counts is older. Directives it does not know are passed through without checks, so `parse` does not complain. `--strict` turns an unknown directive into an error, and that shows what it does not know:

```sh runnable
tee ~/lab/h2.conf > /dev/null <<'EOF'
events {}
http {
    server {
        listen 127.0.0.1:8092;
        http2 on;
    }
}
EOF
```

```console runnable
$ crossplane parse ~/lab/h2.conf | jq -r .status; crossplane parse --strict ~/lab/h2.conf | jq -r '.errors[].error'
ok
unknown directive "http2" in /home/learner/lab/h2.conf:5
```
<!-- capture: ok without --strict, and the unknown http2 error with it -->

`http2` exists since 1.25.1; crossplane also lacks `ssl_reject_handshake` (1.19.4), `keepalive_time` (1.19.10), `add_header_inherit` (1.29.3) and every njs, OpenTelemetry and ACME directive. `--strict` also counts the MIME types inside `types { }` and the entries of a `map` as unknown directives, so on a real configuration it reports an error for every MIME type in `mime.types`:

```console runnable
$ crossplane parse --strict /etc/nginx/nginx.conf | jq -r '.errors | length, .[0].error'
109
unknown directive "text/html" in /etc/nginx/mime.types:3
```
<!-- capture: the error count (it varies with mime.types) and the first error -->

So `nginx -t` stays the authority on what is valid; crossplane is for the structure. It also never evaluates anything: no variables, no `map`, no answer to "which server takes this request".

## Building text from JSON

`crossplane build PAYLOAD.json` turns a payload back into configuration files, at the paths in each entry's `file`. Those are `/etc/nginx/...`, so a careless build overwrites the live configuration: without `-f` it lists the files that exist and asks `overwrite? (y/n [n])`, and with `-f` it does not ask. **`--stdout`** prints instead, each file after a `# PATH` line, as `nginx -T` does, and **`--no-headers`** leaves out the comment crossplane puts at the top of each file:

```console runnable
$ crossplane parse /etc/nginx/nginx.conf > ~/lab/payload.json; crossplane build --stdout --no-headers ~/lab/payload.json | sed -n '1,9p'
# /etc/nginx/nginx.conf
user nginx;
worker_processes auto;
error_log /var/log/nginx/error.log notice;
pid /run/nginx.pid;
events {
    worker_connections 1024;
}
http {
```
<!-- capture: the first nine lines of the rebuilt nginx.conf -->

The builder writes one statement per line with four spaces per level, no blank lines and no comments, and adds quotes back where an argument needs them, such as `log_format`'s strings with spaces.

To write the files somewhere else, make the paths relative and give **`-d DIR`**, the base for relative paths:

```console runnable
$ jq '.config[].file |= ltrimstr("/etc/nginx/")' ~/lab/payload.json > ~/lab/relative.json; crossplane build -f -d ~/lab/rebuilt ~/lab/relative.json; find ~/lab/rebuilt -type f | sort; head -n 6 ~/lab/rebuilt/conf.d/admin.example.test.conf
/home/learner/lab/rebuilt/conf.d/admin.example.test.conf
/home/learner/lab/rebuilt/conf.d/api.example.test.conf
/home/learner/lab/rebuilt/conf.d/default.conf
/home/learner/lab/rebuilt/conf.d/shop.example.test.conf
/home/learner/lab/rebuilt/mime.types
/home/learner/lab/rebuilt/nginx.conf
/home/learner/lab/rebuilt/snippets/security-headers.conf
# This config was built from JSON using NGINX crossplane.
# If you encounter any bugs please report them here:
# https://github.com/nginxinc/crossplane/issues

server {
    listen 80;
```
<!-- capture: seven files under ~/lab/rebuilt and the header -->

- **`.config[].file |= ltrimstr("/etc/nginx/")`** rewrites each `file`, removing the prefix; `|=` updates the value in place.
- **`-f`** writes without asking, and the directories are created as needed.
- The `include` lines inside the files still name `/etc/nginx/...`: only where the files are written changed.

Did the round trip keep the meaning? Parse both `nginx.conf` files on their own, **`--single-file`** so the includes are not followed, drop the line numbers, which changed, and compare:

```console runnable
$ for f in /etc/nginx/nginx.conf ~/lab/rebuilt/nginx.conf; do crossplane parse --single-file "$f" | jq -c '.config[0].parsed | walk(if type == "object" then del(.line) else . end)'; done > ~/lab/both.json; sort -u ~/lab/both.json | wc -l
1
```
<!-- capture: 1, the two parses are identical without line numbers -->

- **`walk(f)`** "applies f recursively to every component", here deleting `line` from every object.
- **`sort -u ... | wc -l`**: two identical lines collapse to one.

The layout changed and the comments are gone; the directives and arguments are the same. That is what a generated configuration needs: a program edits the payload, for example adds a statement to a server's `block`, and `build` writes valid text.

## lex, format and minify

Three smaller commands work on one file without following includes.

**`lex`** prints the tokens, and **`-n`** adds the line of each:

```console runnable
$ crossplane lex -n /etc/nginx/conf.d/admin.example.test.conf | jq -c '.[0:6]'
[["server",1],["{",1],["listen",2],["80",2],[";",2],["server_name",3]]
```

**`format`** rewrites a file in the builder's layout and keeps the comments, which makes it a formatter; it also removes blank lines, which the next lesson comes back to:

```console runnable
$ crossplane format /etc/nginx/conf.d/default.conf | head -n 8
server {
    listen 80;
    server_name localhost;
    #access_log  /var/log/nginx/host.access.log  main;
    location / {
        root /usr/share/nginx/html;
        index index.html index.htm;
    }
```
<!-- capture: the formatted stock default.conf, single spaces, no blank lines, the comment kept -->

**`minify`** removes every space it can, on one line:

```console runnable
$ crossplane minify /etc/nginx/conf.d/admin.example.test.conf
server {listen 80;server_name admin.example.test;location /{proxy_pass http://127.0.0.1:8083;}}
```
<!-- capture: the minified admin site -->

All three print to standard output, or to a file with `-o`, and none of them changes the file they read.

```mistakes
- **Trusting crossplane's exit status.** It is 0 when the parse failed; check `.status`.
- **Parsing a `conf.d` file on its own.** It fails the context check; parse `nginx.conf` and select the file.
- **Auditing headers without `--combine`.** Directives from snippets stay in the snippet's entry, so servers look like they lack them.
- **Using `--strict` as a linter on a current configuration.** It flags directives newer than its table, MIME types and `map` entries.
- **Running `crossplane build -f` on a payload with `/etc/nginx` paths.** It overwrites the live files; use `--stdout`, or rewrite the paths and use `-d`.
- **Treating a parse that succeeds as a valid configuration.** crossplane does not check values or know newer directives; `nginx -t` decides.
```

## Practice

```quiz
id: xp-exit
question: "A CI step runs `crossplane parse /etc/nginx/nginx.conf > payload.json` on a configuration with a syntax error. What happens?"
options:
  - text: "The step passes: crossplane exits 0 and writes `\"status\": \"failed\"` into the payload"
    correct: true
  - text: "The step fails: crossplane exits 1"
    why: "crossplane's command line never sets a failing exit status for a parse error."
  - text: "crossplane prints nothing and exits 2"
  - text: "crossplane fixes the syntax error"
explain: "Check the payload: `jq -e '.status == \"ok\"'`."
```

```quiz
id: xp-includes
question: "In a payload, a statement reads `{\"directive\":\"include\",\"line\":30,\"args\":[\"/etc/nginx/conf.d/*.conf\"],\"includes\":[2,3]}`. What are 2 and 3?"
options:
  - text: "Indexes into `.config`: the entries for the two files the mask matched"
    correct: true
  - text: "Line numbers in the included files"
  - text: "The number of server blocks in each file"
  - text: "Error codes for files that could not be read"
explain: "Without `--combine`, each file is its own entry in `.config`, and `includes` points to them."
```

```quiz
id: xp-combine
question: "A server gets `add_header X-Content-Type-Options nosniff` from `include snippets/security-headers.conf;`. An audit lists servers whose `block` has no such `add_header`. Without `--combine`, what does it report?"
options:
  - text: "That server, wrongly: its block holds the `include`, and the header is in the snippet's entry"
    correct: true
  - text: "Nothing: crossplane expands includes by default"
    why: "By default an include points to other entries; `--combine` inlines them."
  - text: "A parse error for the snippet"
  - text: "The snippet file as a server"
explain: "`--combine` puts included statements where nginx sees them and adds a `file` key to each."
```

```quiz
id: xp-fragment
question: "Why does `crossplane parse /etc/nginx/conf.d/shop.conf` fail with `\"server\" directive is not allowed here`?"
options:
  - text: "A file parsed on its own is the main context, and `server` belongs in `http`"
    correct: true
  - text: "The file has a syntax error"
  - text: "crossplane does not support `server` blocks"
  - text: "The file is not readable"
explain: "Parse `nginx.conf`, which includes the file from inside `http`, and select the file's entry."
```

```quiz
id: xp-strict
question: "`crossplane parse --strict` on a 1.31 configuration reports `unknown directive \"http2\"`. What does it mean?"
options:
  - text: "crossplane's directive table predates `http2` (1.25.1); nginx accepts the directive"
    correct: true
  - text: "`http2` was removed from nginx"
    why: "`listen ... http2` is the deprecated form; the `http2` directive is current."
  - text: "The configuration will fail `nginx -t`"
  - text: "The http2 module is not loaded"
explain: "crossplane 0.5.8 is from September 2022; `nginx -t` is the authority on what is valid."
```

```quiz
id: xp-build
question: "Which command prints the configuration built from `payload.json` without writing any file?"
options:
  - text: "`crossplane build --stdout payload.json`"
    correct: true
  - text: "`crossplane build payload.json`"
    why: "That writes to the paths in the payload, after asking about existing files."
  - text: "`crossplane build -f payload.json`"
    why: "That writes to the paths in the payload without asking."
  - text: "`crossplane minify payload.json`"
    why: "`minify` reads a configuration file, not a payload."
explain: "To write elsewhere, make the paths relative and give `-d DIR`."
```

```quiz
id: xp-format
question: "What does `crossplane format site.conf` change? Choose all that apply."
options:
  - text: "Indentation becomes four spaces per level"
    correct: true
  - text: "Runs of spaces between arguments become one space"
    correct: true
  - text: "Blank lines are removed"
    correct: true
  - text: "Comments are removed"
    why: "`format` keeps comments; `build` from a plain parse drops them."
  - text: "The file is rewritten in place"
    why: "It prints to standard output, or to a file with `-o`."
explain: "Removing blank lines is why many teams prefer another formatter."
```

```task
id: nosniff-audit
title: Audit the servers for X-Content-Type-Options
goal: |
  The setup wrote three sites into `/etc/nginx/conf.d/`: the shop includes `snippets/security-headers.conf`, the api sets `add_header X-Content-Type-Options nosniff always;` in its server block, and admin sets it only inside its `location /`. The stock `default.conf` is still there.

  Write `~/lab/audit.sh`, a script for `sh`, that:
  - parses the configuration file given as its first argument, `/etc/nginx/nginx.conf` when there is none, with crossplane;
  - prints the first `server_name` of every `server` block that has no `add_header X-Content-Type-Options` directly in its block, counting what its includes bring in, one name per line;
  - exits 1 when it printed a name, and 0 when every server has the header.
hints:
  - "`--combine` puts the snippet's `add_header` lines inside the shop's server."
  - "`select([.block[] | select(.directive == \"add_header\" and .args[0] == \"X-Content-Type-Options\")] | length == 0)` keeps the servers without it."
  - "Keep jq's output in a variable, print it with `printf '%s\\n'` when it is not empty, and set the exit status from that."
setup: |
  sudo mkdir -p /etc/nginx/snippets
  sudo tee /etc/nginx/snippets/security-headers.conf > /dev/null <<'EOF'
  add_header X-Content-Type-Options nosniff always;
  add_header Referrer-Policy strict-origin-when-cross-origin always;
  EOF
  sudo tee /etc/nginx/conf.d/shop.example.test.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      include snippets/security-headers.conf;
      location / {
          return 200 "shop\n";
      }
  }
  EOF
  sudo tee /etc/nginx/conf.d/api.example.test.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;
      add_header X-Content-Type-Options nosniff always;
      location / {
          return 200 "api\n";
      }
  }
  EOF
  sudo tee /etc/nginx/conf.d/admin.example.test.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      location / {
          add_header X-Content-Type-Options nosniff always;
          return 200 "admin\n";
      }
  }
  EOF
  sudo nginx -t -q && sudo nginx -s reload
  mkdir -p ~/lab
checks:
  - name: the script lists admin and localhost only
    run: |
      [ -f ~/lab/audit.sh ] || { echo "no ~/lab/audit.sh"; exit 0; }
      sh ~/lab/audit.sh 2>&1 | sort
    expect: |
      admin.example.test
      localhost
  - name: it exits 1 when a server lacks the header
    run: sh ~/lab/audit.sh > /dev/null 2>&1; echo "exit $?"
    expect: "exit 1"
  - name: it prints nothing and exits 0 when every server has it
    run: |
      d=$(mktemp -d)
      printf 'events {}\nhttp {\n    server {\n        server_name one.test;\n        add_header X-Content-Type-Options nosniff;\n    }\n    server {\n        server_name two.test;\n        include %s/h.conf;\n    }\n}\n' "$d" > "$d/nginx.conf"
      printf 'add_header X-Content-Type-Options nosniff always;\n' > "$d/h.conf"
      out=$(sh ~/lab/audit.sh "$d/nginx.conf" 2>&1); code=$?
      rm -rf "$d"
      echo "exit $code [$out]"
    expect: "exit 0 []"
solution: |
  cat > ~/lab/audit.sh <<'EOF'
  # audit.sh: print each server with no X-Content-Type-Options header; exit 1 if any
  conf=${1:-/etc/nginx/nginx.conf}
  missing=$(crossplane parse --combine "$conf" | jq -r '
      .config[0].parsed[] | select(.directive == "http") | .block[]
      | select(.directive == "server")
      | select([.block[] | select(.directive == "add_header" and (.args[0] | ascii_downcase) == "x-content-type-options")] | length == 0)
      | ([.block[] | select(.directive == "server_name")][0].args[0] // "(no server_name)")')
  if [ -n "$missing" ]; then
      printf '%s\n' "$missing"
      exit 1
  fi
  EOF
  sh ~/lab/audit.sh; echo "exit $?"
```
