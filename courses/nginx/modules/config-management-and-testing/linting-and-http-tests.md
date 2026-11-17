---
id: linting-and-http-tests
title: "Linting, and HTTP tests on a private nginx"
summary: "nginx -t says a configuration loads. It does not say a redirect keeps the path, a header survives in a location, or the right back end answers, and its warnings exit 0. Fail a check on those warnings, place gixy-ng, crossplane audits, formatters and editor support, then build a project whose site file runs unchanged in production and in a private nginx on 127.0.0.1:8092, and write a test runner that starts it, asserts status codes, headers, redirects and proxying with curl, and stops it. Watch a test catch a broken redirect, and meet nginx's own test suite and OpenResty's Test::Nginx."
minutes: 45
objectives:
  - "Say what `nginx -t` checks and what it lets through, and fail a check on its warnings as well as its errors"
  - "Place gixy-ng, crossplane audits, formatters and editor support in a lint step"
  - "Lay out a project whose site file runs unchanged in production and in a private nginx on a test port"
  - "Write a test runner that starts the private nginx, asserts status codes, headers, redirects and proxying with curl, reports failures and always stops it"
  - "Know nginx-tests and OpenResty's Test::Nginx, and why tests run the production version"
sources:
  - title: "nginx: Command-line parameters"
    url: https://nginx.org/en/docs/switches.html
  - title: "Module ngx_http_core_module (absolute_redirect, port_in_redirect, server_name_in_redirect)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html
  - title: "Module ngx_http_rewrite_module (rewrite)"
    url: https://nginx.org/en/docs/http/ngx_http_rewrite_module.html
  - title: "Module ngx_http_headers_module (expires, add_header)"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html
  - title: "nginx-tests: nginx's own test suite"
    url: https://github.com/nginx/nginx-tests
  - title: "OpenResty Test::Nginx"
    url: https://github.com/openresty/test-nginx
  - title: "nginx-config-formatter (nginxfmt)"
    url: https://github.com/slomkowski/nginx-config-formatter
  - title: "curl man page (--write-out: header{name}, http_code, redirect_url)"
    url: https://curl.se/docs/manpage.html
  - title: "Apache httpd: apachectl (configtest)"
    url: https://httpd.apache.org/docs/2.4/programs/apachectl.html
  - title: "HAProxy 3.2 management guide (-c)"
    url: https://docs.haproxy.org/3.2/management.html
  - title: "Caddy: command line (caddy validate)"
    url: https://caddyserver.com/docs/command-line
  - title: "Envoy: command line options (--mode validate)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/operations/cli.rst
resources:
  - title: "nginx source: contrib/vim (syntax highlighting for Vim)"
    url: https://github.com/nginx/nginx/tree/master/contrib/vim
    kind: tool
---

## What nginx -t checks

The [command-line page](https://nginx.org/en/docs/switches.html) puts it in one sentence: with `-t`, "nginx checks the configuration for correct syntax, and then tries to open files referred in the configuration." In practice that covers a lot:

- **Syntax**: braces, semicolons, quotes.
- **Directives**: the name exists in a compiled or loaded module, it is allowed in this context, it has the right number of arguments and valid values, and it is not set twice where only one is allowed.
- **Files**: every explicit `include`, certificate and key is read; log files are opened.
- **Names and expressions**: host names in `upstream` and plain `proxy_pass` lines are resolved, regular expressions are compiled, and every `$variable` must exist.

And it leaves out everything that happens after start-up:

- **Behaviour.** Which server and location take a request, which headers survive inheritance, where a redirect points. The bare envsubst in this module's second lesson produced `return 301 http://www.example.test;`, a valid line that sends every old link to the home page.
- **Ports.** `nginx -t` does not bind, so a port another process holds passes the test and fails the reload, as [[reloads-and-upgrades]] showed.
- **Back ends.** Nothing is contacted; a `proxy_pass` to a dead address passes.
- **Certificates beyond loading.** An expired certificate, or one for the wrong name, loads fine.
- **Safety.** A configuration can be valid and open to path traversal or header injection; that is gixy's job.

The other servers in this course have the same step, with the same blind spots: `apachectl configtest` for Apache httpd, `haproxy -c -f FILE` for HAProxy, which "exits before trying to bind", `caddy validate` for Caddy, which also provisions modules such as TLS certificates, and `envoy --mode validate` for Envoy, which prints "OK" or the errors and generates no network traffic ([[envoy-compared]]). This module's last lesson compares them.

### Warnings exit 0

Some problems are only warnings. Two sites claim the same name:

```sh runnable
sudo tee /etc/nginx/conf.d/shop.example.test.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;
    return 200 "shop\n";
}
EOF
sudo tee /etc/nginx/conf.d/shop-old.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;
    return 200 "old shop\n";
}
EOF
```

```console runnable
$ sudo nginx -t; echo "exit $?"
nginx: [warn] conflicting server name "shop.example.test" on 0.0.0.0:80, ignored
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
exit 0
```
<!-- capture: the conflicting server name warning, the two success lines and exit 0 -->

nginx keeps the first server it read for that name and ignores the second, and the test is "successful". Other warnings are as quiet: `the "listen ... http2" directive is deprecated`, `"ssl_stapling" ignored, no OCSP responder URL in the certificate`, `protocol options redefined`. A deploy that only looks at the exit status ships all of them.

**`-q`** "suppress[es] non-error messages during configuration testing": the two success lines go, and warnings and errors stay. So with `-q`, any output at all is a problem, and a strict check fails on output as well as on the exit status:

```sh runnable
mkdir -p ~/lab
tee ~/lab/strict-t.sh > /dev/null <<'EOF'
# strict-t.sh: nginx -t that also fails on warnings; extra arguments go to nginx
out=$(nginx -t -q "$@" 2>&1)
code=$?
if [ -n "$out" ]; then
    printf '%s\n' "$out"
fi
[ "$code" -eq 0 ] && [ -z "$out" ]
EOF
```

- **`out=$(nginx -t -q "$@" 2>&1)`** keeps everything nginx printed; `"$@"` passes on options such as `-p` and `-c`.
- **The last line** is the script's exit status: 0 only when nginx succeeded and printed nothing.

```console runnable
$ sudo sh ~/lab/strict-t.sh; echo "exit $?"
nginx: [warn] conflicting server name "shop.example.test" on 0.0.0.0:80, ignored
exit 1

$ sudo rm /etc/nginx/conf.d/shop-old.conf; sudo sh ~/lab/strict-t.sh; echo "exit $?"
exit 0
```
<!-- capture: the warning with exit 1, then exit 0 after removing the duplicate -->

## The rest of a lint step

`nginx -t` is the first check, not the only one:

- **gixy-ng** reads the configuration for security mistakes: `alias` traversal, header injection, SSRF, `add_header` lost in a location, a missing `server_tokens off`. [[hardening-nginx]] taught it; in a pipeline it reads an `nginx -T` dump with `gixy -f text -ll`, which exits 1 on findings rated `MEDIUM` or higher.
- **Your own rules** as crossplane audits, as in the last lesson: every server sends `X-Content-Type-Options`, every `proxy_pass` goes to a group, no server listens on a port outside an allowed list.
- **A formatter**, so reviews show changes rather than spacing. `crossplane format` is on the node; it indents consistently but removes every blank line, which many teams find too much. [nginxfmt](https://github.com/slomkowski/nginx-config-formatter) (`pip install nginxfmt`) keeps up to two blank lines in a row (`--max-empty-lines`), collapses other whitespace except in comments and quotes, and rewrites the file unless given `-p` (print the result) or `--pipe` (stdin to stdout). In CI, a format check prints the formatted text and fails when it differs from the file.
- **Editor support**: nginx's source tree ships syntax highlighting for Vim in `contrib/vim`, and the common editors have extensions for nginx's syntax.

Every one of these reads files. None of them sends a request.

## A project nginx can test

A behaviour test needs a running nginx with the files under test, and it should not need root or touch the system's nginx. The pattern: a project directory with the site exactly as it will be deployed, plus a small `nginx.conf` that runs it as a private nginx, as in [[installing-and-running]], on a test port.

```text
~/lab/shop/
├── nginx.conf                          the test harness: a private nginx
├── conf.d/shop.example.test.conf       the site, deployed as is
├── snippets/security-headers.conf      deployed as is
├── env/shop-listen.conf                the only line that differs: listen 127.0.0.1:8092
└── test.sh                             starts nginx, tests over HTTP, stops it
```

The one line that must differ between the test and production is `listen`, so it lives in its own file: production keeps `/etc/nginx/env/shop-listen.conf` with `listen 80;`, the project has `listen 127.0.0.1:8092;`, and the site includes `env/shop-listen.conf`. Relative includes are resolved against the directory of the main configuration file, `/etc/nginx/` in production and `~/lab/shop/` here, so the same site file finds the right one in each.

```sh runnable
nlab backends 1 > /dev/null
mkdir -p ~/lab/shop/conf.d ~/lab/shop/snippets ~/lab/shop/env
tee ~/lab/shop/nginx.conf > /dev/null <<'EOF'
# nginx.conf for tests: a private nginx in this directory, as in module 2
worker_processes 1;
pid logs/nginx.pid;
error_log logs/error.log notice;

events {
    worker_connections 64;
}

http {
    include /etc/nginx/mime.types;
    default_type application/octet-stream;
    access_log logs/access.log;

    client_body_temp_path temp/client_body;
    proxy_temp_path temp/proxy;
    fastcgi_temp_path temp/fastcgi;
    uwsgi_temp_path temp/uwsgi;
    scgi_temp_path temp/scgi;

    include conf.d/*.conf;
}
EOF
tee ~/lab/shop/env/shop-listen.conf > /dev/null <<'EOF'
listen 127.0.0.1:8092;
EOF
tee ~/lab/shop/snippets/security-headers.conf > /dev/null <<'EOF'
add_header X-Content-Type-Options nosniff always;
add_header Referrer-Policy strict-origin-when-cross-origin always;
EOF
tee ~/lab/shop/conf.d/shop.example.test.conf > /dev/null <<'EOF'
upstream shop_app {
    server 127.0.0.1:8081;
    keepalive 8;
}

server {
    include env/shop-listen.conf;
    server_name shop.example.test;
    include snippets/security-headers.conf;

    location = /health {
        return 200 "ok\n";
    }

    location /old/ {
        rewrite ^/old/(.*)$ /new/$1 permanent;
    }

    location = /robots.txt {
        expires 1d;
        return 200 "User-agent: *\nDisallow: /api/\n";
    }

    location /api/ {
        proxy_pass http://shop_app;
    }
}
EOF
```

The harness, `nginx.conf`:

- **`worker_processes 1;`**, **`events { worker_connections 64; }`**: a small, fixed size for tests.
- **`pid`**, **`error_log`**, **`access_log`** and the five **`*_temp_path`** lines are relative, so they land under the prefix given with `-p`; the compiled-in paths belong to root.
- **`include conf.d/*.conf;`**: the project's sites, exactly the files that will be deployed.

The site:

- **`include env/shop-listen.conf;`** inside `server`: the address comes from the environment's file.
- **`location /old/ { rewrite ^/old/(.*)$ /new/$1 permanent; }`**: old links move to `/new/`, keeping the rest of the path; **`permanent`** answers 301.
- **`location = /robots.txt { expires 1d; return 200 "..."; }`**: **`expires 1d`** adds `Cache-Control: max-age=86400` and an `Expires` header; `return` writes the body.
- **`location /api/ { proxy_pass http://shop_app; }`**: requests go to app1 through the group, with keepalive.

## The test runner

```sh runnable
tee ~/lab/shop/test.sh > /dev/null <<'EOF'
# test.sh: start a private nginx with this project's files, test it over HTTP, stop it
P=$(cd "$(dirname "$0")" && pwd)
B=http://shop.example.test:8092
failures=0

stop() {
    nginx -p "$P" -c nginx.conf -e logs/error.log -s quit 2>/dev/null
    i=0
    while [ -e "$P/logs/nginx.pid" ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done
}

mkdir -p "$P/logs" "$P/temp"
out=$(nginx -t -q -p "$P" -c nginx.conf -e logs/error.log 2>&1)
if [ $? -ne 0 ] || [ -n "$out" ]; then
    printf '%s\n' "$out"
    echo "nginx -t failed"
    exit 2
fi
nginx -p "$P" -c nginx.conf -e logs/error.log || exit 2
trap stop EXIT
trap 'exit 1' INT TERM

i=0
until curl -sS -m 1 -o /dev/null --resolve shop.example.test:8092:127.0.0.1 "$B/health" 2>/dev/null || [ $i -ge 40 ]; do
    i=$((i+1)); sleep 0.25
done

get() {
    curl -sS -m 5 --resolve shop.example.test:8092:127.0.0.1 -o /dev/null -w "$1" "$B$2"
}

check() {
    if [ "$2" = "$3" ]; then
        echo "ok   $1"
    else
        echo "FAIL $1: expected [$3], got [$2]"
        failures=$((failures+1))
    fi
}

check "health answers 200" "$(get '%{http_code}' /health)" "200"
check "nosniff on /health" "$(get '%header{x-content-type-options}' /health)" "nosniff"
check "old links redirect for good" "$(get '%{http_code} %{redirect_url}' /old/page)" "301 $B/new/page"
check "robots.txt cached a day" "$(get '%header{cache-control}' /robots.txt)" "max-age=86400"
check "api reaches the app" "$(get '%header{x-app}' /api/)" "app1"

echo "$failures failed"
[ "$failures" -eq 0 ]
EOF
```

From the top:

- **`P=$(cd "$(dirname "$0")" && pwd)`**: the project's absolute path, wherever the script is run from. nginx gets it as `-p`, so every relative path in the harness lands inside the project.
- **`stop()`** sends `quit` to this private nginx, then waits, with a bound, for the master to remove its pid file, so the port is free when the script ends.
- **The `nginx -t -q` block** applies the strict test from above: a warning stops the run with status 2, before any HTTP.
- **`nginx -p "$P" ...`** starts the private nginx; it returns once the master is running in the background.
- **`trap stop EXIT`** runs `stop` however the script ends, a failed test included. **`trap 'exit 1' INT TERM`** turns Ctrl-C into a normal exit, so the `EXIT` trap runs then too.
- **The `until` loop** waits, at most ten seconds, for `/health` to answer instead of sleeping a fixed time.
- **`get FORMAT PATH`** makes one request and prints only what `-w` asks for. **`--resolve shop.example.test:8092:127.0.0.1`** tells curl the address of that name and port, so the test needs no `/etc/hosts` line; on the node the name resolves anyway, on a CI runner it does not. The `Host` header is still `shop.example.test:8092`.
- **The `-w` formats**: **`%{http_code}`** is the status; **`%header{name}`** is a response header, case-insensitive, since curl 7.84.0; **`%{redirect_url}`** is the URL a redirect points to.
- **`check NAME GOT WANT`** compares, prints `ok` or `FAIL` with both values, and counts failures. `failures` lives in the main shell because `check` is a function; the `get` calls run in `$( )` subshells and only print.
- **`[ "$failures" -eq 0 ]`**, the last command, is the script's exit status.

The redirect test expects `301 http://shop.example.test:8092/new/page`. nginx makes the `Location` of a redirect absolute (`absolute_redirect on` by default), with the name from the request's `Host` header (`server_name_in_redirect off`) and the port it received the request on (`port_in_redirect on`). In production on port 80 the same test would expect no port.

```console runnable
$ sh ~/lab/shop/test.sh; echo "exit $?"
ok   health answers 200
ok   nosniff on /health
ok   old links redirect for good
ok   robots.txt cached a day
ok   api reaches the app
0 failed
exit 0
```
<!-- capture: five ok lines, 0 failed, exit 0 -->

Now break the redirect the way a hurried edit would, with `redirect`, which answers 302:

```console runnable
$ sed -i 's/ permanent;/ redirect;/' ~/lab/shop/conf.d/shop.example.test.conf; sh ~/lab/shop/test.sh; echo "exit $?"
ok   health answers 200
ok   nosniff on /health
FAIL old links redirect for good: expected [301 http://shop.example.test:8092/new/page], got [302 http://shop.example.test:8092/new/page]
ok   robots.txt cached a day
ok   api reaches the app
1 failed
exit 1
```
<!-- capture: the one FAIL line with 301 expected and 302 got, 1 failed, exit 1 -->

`nginx -t` was happy with both versions; only the test knew that search engines would treat the move as temporary. Put it back and check that nothing is left running:

```console runnable
$ sed -i 's/ redirect;/ permanent;/' ~/lab/shop/conf.d/shop.example.test.conf; sh ~/lab/shop/test.sh > /dev/null; echo "exit $?"; ss -Hltn '( sport = :8092 )' | wc -l
exit 0
0
```
<!-- capture: exit 0 and no listener left on 8092 -->

What makes a test worth having:

- **Test behaviour someone relies on**: status codes, redirect targets with their paths and query strings, the headers that security and caches depend on, which back end answers which path.
- **Test the mistakes you have made.** Every incident adds a test, so it cannot come back.
- **Assert values that do not vary**: never a date, a size that changes or a timing.
- **Run the production version.** Behaviour changes between versions: nginx speaks HTTP/1.1 to back ends by default since 1.29.7, and a configuration that uses `add_header_inherit` (since 1.29.3) fails to load on anything older. A test on another version tests another server. The next lesson pins the version in CI.

### Test suites for nginx itself

Two larger tools test nginx the same way, by running it and sending requests:

- **[nginx-tests](https://github.com/nginx/nginx-tests)** is nginx's own test suite, in Perl. It runs with `TEST_NGINX_BINARY=/path/to/nginx prove .`, starts nginx with a configuration per test file, and sends requests to it on local ports in the 8000 to 8999 range. `TEST_NGINX_LEAVE` keeps each test's directory, and `TEST_NGINX_CATLOG` prints the error log. It is the reference for how a directive behaves in a given version, and the place to look before reporting a bug.
- **[Test::Nginx](https://github.com/openresty/test-nginx)**, from OpenResty, is a "data-driven test scaffold" for modules and applications built on nginx. A test file lists blocks, each with an nginx configuration, a request and the expected response; it starts nginx from `PATH` in `t/servroot/` on port 1984 and runs with `prove`. A test file looks like this:

```perl
use Test::Nginx::Socket;

plan tests => repeat_each() * 2 * blocks();
run_tests();

__DATA__

=== TEST 1: health answers ok
--- config
location = /health {
    return 200 "ok\n";
}
--- request
GET /health
--- response_body
ok
--- error_code: 200
```

A shell runner with curl, as above, is enough for a site's configuration; Test::Nginx pays off when you write modules or Lua code for OpenResty.

```mistakes
- **Treating `nginx -t` exit 0 as clean.** Warnings exit 0; run with `-q` and fail on any output.
- **Testing only with `nginx -t`.** It checks that a configuration loads, not what it answers.
- **Copying the site into the test harness and editing it there.** Then the test checks a different file from the one deployed; include the real file and move only `listen` aside.
- **Starting nginx in a test without a guaranteed stop.** A failed assertion leaves it holding the port, and the next run fails to start; use `trap ... EXIT`.
- **Sleeping a fixed time after start.** Poll the health URL with a bound.
- **Relying on `/etc/hosts` in tests.** Use `--resolve` so the test runs on any machine.
- **Testing on a different nginx version from production.** Defaults change between versions.
```

## Practice

```quiz
id: lt-warn
question: "`sudo nginx -t` prints `nginx: [warn] conflicting server name \"shop.example.test\" on 0.0.0.0:80, ignored` and the two success lines. What is its exit status, and what happens on reload?"
options:
  - text: "0; nginx loads, and the second server with that name never answers for it"
    correct: true
  - text: "1; the reload is refused"
    why: "A warning does not fail the test."
  - text: "0; both servers answer in turn"
  - text: "0; the last server read wins"
    why: "nginx keeps the first and ignores the later one."
explain: "Run `nginx -t -q` and fail on any output to catch warnings."
```

```quiz
id: lt-misses
question: "Which of these does `nginx -t` NOT catch? Choose all that apply."
options:
  - text: "A redirect that drops the path, such as `return 301 http://www.example.test;`"
    correct: true
  - text: "A port that another process already holds"
    correct: true
  - text: "A `proxy_pass` to a back end that is down"
    correct: true
  - text: "A missing semicolon"
    why: "That is a syntax error."
  - text: "A certificate file that does not exist"
    why: "`-t` opens the files the configuration names."
explain: "`-t` checks syntax and opens files; behaviour needs a test that sends requests."
```

```quiz
id: lt-resolve
question: "Why does the runner pass `--resolve shop.example.test:8092:127.0.0.1` to curl although the name already resolves on the node?"
options:
  - text: "So the test also runs on a machine without that name in `/etc/hosts`, such as a CI runner"
    correct: true
  - text: "Because curl ignores `/etc/hosts`"
  - text: "To change the `Host` header to 127.0.0.1"
    why: "The `Host` header stays `shop.example.test:8092`; only the address changes."
  - text: "To make curl use HTTP/2"
explain: "`--resolve` gives curl the address for that name and port, and nothing else changes."
```

```quiz
id: lt-trap
question: "What does `trap stop EXIT` buy the runner?"
options:
  - text: "The private nginx is stopped however the script ends, including after failed tests"
    correct: true
  - text: "Failed tests are retried"
  - text: "The script exits as soon as a test fails"
  - text: "nginx is stopped before the tests run"
explain: "Without it, an early exit would leave nginx holding port 8092 and the next run would fail to start."
```

```quiz
id: lt-listen
question: "Why does the site include `env/shop-listen.conf` instead of writing its `listen` line?"
options:
  - text: "It is the one line that differs, so the same site file runs on port 80 in production and on 127.0.0.1:8092 in tests"
    correct: true
  - text: "nginx does not allow `listen` in a site file"
  - text: "Includes load faster than directives"
  - text: "So that `nginx -t` skips the listen check"
explain: "Relative includes resolve against the main file's directory, so each environment brings its own `env/`."
```

```quiz
id: lt-redirect
question: "The private nginx listens on 8092 and a request has `Host: shop.example.test:8092`. With nginx's defaults, what `Location` does `rewrite ^/old/(.*)$ /new/$1 permanent;` send for `/old/page`?"
options:
  - text: "`http://shop.example.test:8092/new/page`"
    correct: true
  - text: "`/new/page`"
    why: "That needs `absolute_redirect off`."
  - text: "`http://shop.example.test/new/page`"
    why: "`port_in_redirect` is on by default, and the port is not 80."
  - text: "`http://127.0.0.1:8092/new/page`"
    why: "The name comes from the `Host` header while `server_name_in_redirect` is off."
explain: "The name comes from `Host`, the port from where the request arrived."
```

```quiz
id: lt-version
question: "A team tests its configuration on nginx 1.26 in CI and runs 1.31.8 in production. Which are real risks? Choose all that apply."
options:
  - text: "A configuration using `add_header_inherit` fails to load in CI, since the directive appeared in 1.29.3"
    correct: true
  - text: "Back-end behaviour differs: 1.31 speaks HTTP/1.1 to back ends by default, 1.26 HTTP/1.0"
    correct: true
  - text: "curl cannot talk to nginx 1.26"
  - text: "None: configuration syntax never changes"
explain: "Pin the test version to production's."
```

```task
id: shop-tests
title: Test that /api/ keeps the security headers, then fix it
goal: |
  The setup wrote the project `~/lab/shop` from the lesson, with one change: `location /api/` now has `add_header X-Api-Version 2;`. Since a location with its own `add_header` inherits none from the server, `/api/` lost `X-Content-Type-Options` and `Referrer-Policy`, and the five tests in `test.sh` still pass.

  1. Add a test to `~/lab/shop/test.sh` that `/api/` answers with `X-Content-Type-Options: nosniff`, and watch it fail.
  2. Fix `conf.d/shop.example.test.conf` so that `/api/` sends `X-Content-Type-Options: nosniff` and `X-Api-Version: 2`, and every test passes.

  The checks also run your `test.sh` on a copy of the project with the broken site, so the new test must fail there.
hints:
  - "One more line in the list of checks: `check \"nosniff on /api/\" \"$(get '%header{x-content-type-options}' /api/)\" \"nosniff\"`."
  - "In the location, `add_header_inherit merge;` (since 1.29.3) keeps the server's headers along with its own, as the headers module showed. Including the snippet in the location works too."
  - "Run `sh ~/lab/shop/test.sh; echo \"exit $?\"` after each change."
setup: |
  nlab backends 1 > /dev/null
  mkdir -p ~/lab/shop/conf.d ~/lab/shop/snippets ~/lab/shop/env
  rm -rf ~/lab/shop/logs ~/lab/shop/temp
  cat > ~/lab/shop/nginx.conf <<'EOF'
  # nginx.conf for tests: a private nginx in this directory, as in module 2
  worker_processes 1;
  pid logs/nginx.pid;
  error_log logs/error.log notice;

  events {
      worker_connections 64;
  }

  http {
      include /etc/nginx/mime.types;
      default_type application/octet-stream;
      access_log logs/access.log;

      client_body_temp_path temp/client_body;
      proxy_temp_path temp/proxy;
      fastcgi_temp_path temp/fastcgi;
      uwsgi_temp_path temp/uwsgi;
      scgi_temp_path temp/scgi;

      include conf.d/*.conf;
  }
  EOF
  printf 'listen 127.0.0.1:8092;\n' > ~/lab/shop/env/shop-listen.conf
  printf 'add_header X-Content-Type-Options nosniff always;\nadd_header Referrer-Policy strict-origin-when-cross-origin always;\n' > ~/lab/shop/snippets/security-headers.conf
  cat > ~/lab/shop/conf.d/shop.example.test.conf <<'EOF'
  upstream shop_app {
      server 127.0.0.1:8081;
      keepalive 8;
  }

  server {
      include env/shop-listen.conf;
      server_name shop.example.test;
      include snippets/security-headers.conf;

      location = /health {
          return 200 "ok\n";
      }

      location /old/ {
          rewrite ^/old/(.*)$ /new/$1 permanent;
      }

      location = /robots.txt {
          expires 1d;
          return 200 "User-agent: *\nDisallow: /api/\n";
      }

      location /api/ {
          add_header X-Api-Version 2;
          proxy_pass http://shop_app;
      }
  }
  EOF
  cat > ~/lab/shop/test.sh <<'EOF'
  # test.sh: start a private nginx with this project's files, test it over HTTP, stop it
  P=$(cd "$(dirname "$0")" && pwd)
  B=http://shop.example.test:8092
  failures=0

  stop() {
      nginx -p "$P" -c nginx.conf -e logs/error.log -s quit 2>/dev/null
      i=0
      while [ -e "$P/logs/nginx.pid" ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done
  }

  mkdir -p "$P/logs" "$P/temp"
  out=$(nginx -t -q -p "$P" -c nginx.conf -e logs/error.log 2>&1)
  if [ $? -ne 0 ] || [ -n "$out" ]; then
      printf '%s\n' "$out"
      echo "nginx -t failed"
      exit 2
  fi
  nginx -p "$P" -c nginx.conf -e logs/error.log || exit 2
  trap stop EXIT
  trap 'exit 1' INT TERM

  i=0
  until curl -sS -m 1 -o /dev/null --resolve shop.example.test:8092:127.0.0.1 "$B/health" 2>/dev/null || [ $i -ge 40 ]; do
      i=$((i+1)); sleep 0.25
  done

  get() {
      curl -sS -m 5 --resolve shop.example.test:8092:127.0.0.1 -o /dev/null -w "$1" "$B$2"
  }

  check() {
      if [ "$2" = "$3" ]; then
          echo "ok   $1"
      else
          echo "FAIL $1: expected [$3], got [$2]"
          failures=$((failures+1))
      fi
  }

  check "health answers 200" "$(get '%{http_code}' /health)" "200"
  check "nosniff on /health" "$(get '%header{x-content-type-options}' /health)" "nosniff"
  check "old links redirect for good" "$(get '%{http_code} %{redirect_url}' /old/page)" "301 $B/new/page"
  check "robots.txt cached a day" "$(get '%header{cache-control}' /robots.txt)" "max-age=86400"
  check "api reaches the app" "$(get '%header{x-app}' /api/)" "app1"

  echo "$failures failed"
  [ "$failures" -eq 0 ]
  EOF
  i=0; while ss -Hltn '( sport = :8092 )' | grep -q . && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done
checks:
  - name: your test.sh fails on the broken site
    run: |
      [ -f ~/lab/shop/test.sh ] || { echo "no ~/lab/shop/test.sh"; exit 0; }
      d=$(mktemp -d)
      cp -r ~/lab/shop/. "$d"
      rm -rf "$d/logs" "$d/temp"
      cat > "$d/conf.d/shop.example.test.conf" <<'EOF'
      upstream shop_app {
          server 127.0.0.1:8081;
          keepalive 8;
      }
      server {
          include env/shop-listen.conf;
          server_name shop.example.test;
          include snippets/security-headers.conf;
          location = /health {
              return 200 "ok\n";
          }
          location /old/ {
              rewrite ^/old/(.*)$ /new/$1 permanent;
          }
          location = /robots.txt {
              expires 1d;
              return 200 "User-agent: *\nDisallow: /api/\n";
          }
          location /api/ {
              add_header X-Api-Version 2;
              proxy_pass http://shop_app;
          }
      }
      EOF
      printf 'add_header X-Content-Type-Options nosniff always;\nadd_header Referrer-Policy strict-origin-when-cross-origin always;\n' > "$d/snippets/security-headers.conf"
      sh "$d/test.sh" > "$d/out.txt" 2>&1; code=$?
      echo "$(tail -n 1 "$d/out.txt"), exit $code"
      rm -rf "$d"
    match: '^[1-9][0-9]* failed, exit 1$'
  - name: test.sh passes on your fixed project
    run: |
      out=$(sh ~/lab/shop/test.sh 2>&1); code=$?
      if [ "$code" -eq 0 ]; then echo passed; else printf '%s\nexit %s\n' "$out" "$code"; fi
    expect: passed
  - name: /api/ sends nosniff, X-Api-Version 2 and reaches app1
    run: |
      d=$(mktemp -d)
      cp -r ~/lab/shop/. "$d"
      rm -rf "$d/logs" "$d/temp"
      mkdir -p "$d/logs" "$d/temp"
      nginx -p "$d" -c nginx.conf -e logs/error.log 2>&1
      i=0; until curl -sS -m 1 -o /dev/null --resolve shop.example.test:8092:127.0.0.1 http://shop.example.test:8092/health 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
      curl -sS -m 5 -o /dev/null -w '%header{x-content-type-options} %header{x-api-version} %header{x-app}\n' --resolve shop.example.test:8092:127.0.0.1 http://shop.example.test:8092/api/ 2>&1
      nginx -p "$d" -c nginx.conf -e logs/error.log -s quit 2>&1
      i=0; while [ -e "$d/logs/nginx.pid" ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done
      rm -rf "$d"
    expect: "nosniff 2 app1"
  - name: nothing is left listening on 8092
    run: |
      if ss -Hltn '( sport = :8092 )' | grep -q .; then ss -Hltnp '( sport = :8092 )'; else echo free; fi
    expect: free
    within: 10
solution: |
  sed -i 's|^check "api reaches the app".*|&\ncheck "nosniff on /api/" "$(get '"'"'%header{x-content-type-options}'"'"' /api/)" "nosniff"|' ~/lab/shop/test.sh
  sh ~/lab/shop/test.sh; echo "exit $?"
  sed -i 's|^        add_header X-Api-Version 2;|        add_header_inherit merge;\n&|' ~/lab/shop/conf.d/shop.example.test.conf
  sh ~/lab/shop/test.sh; echo "exit $?"
```
