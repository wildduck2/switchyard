---
id: server-side-includes
title: "Server Side Includes"
summary: "SSI commands hidden in HTML comments make nginx assemble a page from files and from proxied requests, run in parallel or one after the other, keep a result in a variable, fall back to a stub when a part fails, print variables with HTML escaping and branch on them. Build a page from parts, include a back end, see what a failed include does with and without a stub, read SSI's errors, and set every ssi_ directive."
minutes: 40
objectives:
  - "Turn SSI on with `ssi` and `ssi_types`, and say what nginx does with the comments it finds"
  - "Include files and requests with `include file` and `include virtual`, run them in parallel or with `wait`, and keep a result with `set`"
  - "Fall back with `block` and `stub` when an included request fails"
  - "Print variables with `echo`, its `default` and `encoding`, set them with `set`, branch with `if`, `elif` and `else`, and format `$date_local` and `$date_gmt` with `config timefmt`"
  - "Read SSI errors, and use `ssi_silent_errors`, `config errmsg`, `ssi_value_length`, `ssi_last_modified` and `ssi_min_file_chunk`"
  - "Keep SSI away from content you do not trust"
sources:
  - title: "nginx: Module ngx_http_ssi_module"
    url: https://nginx.org/en/docs/http/ngx_http_ssi_module.html
  - title: "nginx: subrequest_output_buffer_size"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#subrequest_output_buffer_size
  - title: "nginx source: src/http/modules/ngx_http_ssi_filter_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_ssi_filter_module.c
  - title: "nginx: security advisories"
    url: https://nginx.org/en/security_advisories.html
  - title: "nginx: CHANGES"
    url: https://nginx.org/en/CHANGES
resources:
  - title: "Apache HTTP Server: Introduction to Server Side Includes"
    url: https://httpd.apache.org/docs/2.4/howto/ssi.html
    kind: guide
    note: "Where the commands come from; Apache has more of them, exec among them."
---

## Pages from parts

**Server Side Includes** are commands written as HTML comments, which the server runs as it sends the page: "include this file here", "print this variable", "show this only if". They come from the NCSA and Apache web servers of the 1990s, and they are still the cheapest way to share a header and a footer between static pages, or to drop a fragment from a back end into an otherwise static page. nginx's [SSI module](https://nginx.org/en/docs/http/ngx_http_ssi_module.html) "is a filter that processes SSI (Server Side Includes) commands in responses passing through it", and warns that "the list of supported SSI commands is incomplete".

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`ssi`](https://nginx.org/en/docs/http/ngx_http_ssi_module.html#ssi) | `ssi on \| off;` | `ssi off;` | `http`, `server`, `location`, `if in location` |
| [`ssi_types`](https://nginx.org/en/docs/http/ngx_http_ssi_module.html#ssi_types) | `ssi_types mime-type ...;` | `ssi_types text/html;` | `http`, `server`, `location` |

A command has the form `<!--# command parameter1=value1 parameter2=value2 ... -->`, values in double or single quotes. A browser would see an ordinary comment; nginx replaces the comment with the command's output. `ssi_types` adds types to `text/html` (`*` for any), like the other filters' `_types` directives.

Writing these pages from a terminal needs one precaution: bash reads `!` in a typed line as a reference to an earlier command, so `<!--#` would fail with "event not found". **`set +H`** turns that history expansion off for this terminal; every block below that writes a page starts with it.

```sh runnable
set +H
mkdir -p ~/lab/ssi/parts
tee ~/lab/ssi/parts/header.html > /dev/null <<'EOF'
<header>The Shop</header>
EOF
tee ~/lab/ssi/parts/footer.html > /dev/null <<'EOF'
<footer>Part <!--# echo var="uri" --> of <!--# echo var="host" --></footer>
EOF
tee ~/lab/ssi/index.html > /dev/null <<'EOF'
<!--# include file="parts/header.html" -->
<main>
<!--# set var="who" value="guest" -->
<!--# if expr="$http_x_name" --><!--# set var="who" value="$http_x_name" --><!--# endif -->
<p>Welcome, <!--# echo var="who" -->.</p>
</main>
<!--# include file="parts/footer.html" -->
EOF
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/ssi;
    ssi on;
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://static.example.test/ | grep -q '<header>' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://static.example.test/
<header>The Shop</header>

<main>


<p>Welcome, guest.</p>
</main>
<footer>Part /parts/footer.html of static.example.test</footer>

```
<!-- capture: the assembled page, blank lines included -->

Every command is gone from the output, replaced by what it produced:

- **`include file="parts/header.html"`** put the header file in, and the newline after the command line stayed, hence the blank line under it. A command that outputs nothing, such as **`set`** or the `if` line, leaves its line's newline behind too.
- **`set var="who" value="guest"`** made an SSI variable; the **`if`** line replaced it with the `X-Name` request header when there is one, and **`echo var="who"`** printed it.
- The footer printed **`/parts/footer.html`** for `uri`: an included part is processed as a **subrequest**, a request of its own with its own URI, so the footer's commands ran in its context, and only because the footer's location has `ssi on` too.

`echo` reads SSI variables first, then any nginx variable: `$host`, `$uri`, `$http_x_name`, `$remote_addr`. With a header:

```console runnable
$ curl -sS -m 10 -H 'X-Name: Ann' http://static.example.test/ | grep Welcome; curl -sS -m 10 -H 'X-Name: <b>Ann</b>' http://static.example.test/ | grep Welcome
<p>Welcome, Ann.</p>
<p>Welcome, &lt;b&gt;Ann&lt;/b&gt;.</p>
```
<!-- capture: the plain name, and the tags turned into entities -->

`echo` encodes with **`entity`** by default: `<`, `>`, `&` and `"` become HTML entities, so a header a client controls cannot inject markup. `encoding="url"` percent-encodes for use in a link, and `encoding="none"` prints the value raw, which is an XSS hole for anything that comes from the request. The source keeps the encoding a command chose for the commands after it on the page, so give `encoding` on every `echo` that needs a particular one.

## The commands

| Command | Parameters | What it does |
| --- | --- | --- |
| `include` | `file` or `virtual`; `stub`, `wait`, `set` | Includes "the result of another request into a response" |
| `echo` | `var`; `default`, `encoding` | Prints a variable; `default` (non-standard) prints a string when it is undefined, `(none)` without it |
| `set` | `var`, `value` | Sets an SSI variable; variables in the value are substituted |
| `if`, `elif`, `else`, `endif` | `expr` | Conditional inclusion; "Only one level of nesting is currently supported" |
| `config` | `errmsg`, `timefmt` | The error string, and the `strftime()` format of dates |
| `block`, `endblock` | `name` | Defines a block of text, with commands in it, for `include ... stub=` |

An `if` expression is a variable alone (true when it is defined and not empty), `$name = text` or `$name != text`, or `$name = /regex/` and `$name != /regex/`, whose captures are available afterwards as `$1` or by name. Variables inside the text are substituted. The module defines two variables, **`$date_local`** and **`$date_gmt`**, "current time in the local time zone" and in GMT, formatted with `config timefmt`, by default `"%A, %d-%b-%Y %H:%M:%S %Z"`.

Apache's SSI has more commands than these: `exec` (run a program), `fsize`, `flastmod`, `printenv`. nginx has none of them, and in particular nothing in a page can make nginx run a program.

## include file and include virtual

In Apache, `file` is a path on disk and `virtual` a URL. In nginx **both are subrequests** to a URI, resolved against the current page's folder when they do not start with `/`, through location matching like any request: `file="parts/header.html"` from `/index.html` asks for `/parts/header.html`. The difference is in waiting: `file` is always processed in order, while several `virtual` includes "processed by proxied or FastCGI/uwsgi/SCGI/gRPC servers run in parallel". A URI with `..` segments is refused.

A back end, a location for it, one that points at a port where nothing listens, and pages that include them:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
set +H
tee ~/lab/ssi/parallel.html > /dev/null <<'EOF'
<!--# include virtual="/api/slow?s=1" -->
<!--# include virtual="/api/slow?s=1" -->
EOF
tee ~/lab/ssi/waited.html > /dev/null <<'EOF'
<!--# include virtual="/api/slow?s=1" wait="yes" -->
<!--# include virtual="/api/slow?s=1" wait="yes" -->
EOF
tee ~/lab/ssi/live.html > /dev/null <<'EOF'
<!--# include virtual="/api/bytes/26" set="letters" -->
<p>Letters: <!--# echo var="letters" --> (<!--# echo var="nothing" default="no such variable" -->)</p>
<!--# block name="offline" --><em>prices are offline</em><!--# endblock -->
<p>With a stub: <!--# include virtual="/down/prices" stub="offline" --></p>
<p>Without one: <!--# include virtual="/down/prices" --></p>
EOF
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/ssi;
    ssi on;

    location /api/ {
        ssi off;
        proxy_pass http://127.0.0.1:8081/;
    }

    location /down/ {
        proxy_pass http://127.0.0.1:8089/;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/api/health)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in parallel waited; do curl -sS -m 10 -o /dev/null -w "$p %{time_total}\n" http://static.example.test/$p.html; done | awk '{printf "%-8s %.0f s\n", $1, $2}'
parallel 1 s
waited   2 s
```
<!-- capture: about one second for the parallel page and two for the waited one -->

labapp's `/slow?s=1` answers after a second. In **`parallel.html`** nginx started both subrequests at once and the page took one second; nginx still writes the two answers in the page's order, holding the second until the first is out. With **`wait="yes"`**, "a non-standard parameter that instructs to wait for a request to fully complete before continuing with SSI processing", the second started after the first ended: two seconds. Wait only when a later command needs an earlier result, as `set` does. `awk` rounds curl's `%{time_total}` to whole seconds.

```console runnable
$ curl -sS -m 10 http://static.example.test/live.html | grep -v '^$'; tail -n 1 /var/log/nginx/error.log
<p>Letters: abcdefghijklmnopqrstuvwxyz (no such variable)</p>
<p>With a stub: <em>prices are offline</em></p>
<p>Without one: <html>
<head><title>502 Bad Gateway</title></head>
<body>
<center><h1>502 Bad Gateway</h1></center>
<hr><center>nginx/1.31.8</center>
</body>
</html>
</p>
2026/11/16 12:30:00 [error] 2412#2412: *57 connect() failed (111: Connection refused) while connecting to upstream, client: 127.0.0.1, server: static.example.test, request: "GET /live.html HTTP/1.1", subrequest: "/down/prices", upstream: "http://127.0.0.1:8089/prices", host: "static.example.test"
```
<!-- capture: the letters, the stub, the 502 page inside the paragraph, and the error line with its subrequest field; pids, connection number and time vary -->

`grep -v '^$'` hides the blank lines the command lines leave.

- **`set="letters"`** wrote the included answer, labapp's 26 bytes, into a variable instead of the page, and `echo` printed it. `set` implies waiting. The size it can hold is `subrequest_output_buffer_size` (1.13.10), one memory page by default; a bigger answer is an error.
- **`default="no such variable"`** printed for `nothing`, which is not defined.
- **`stub="offline"`**: the `/down/` back end refused the connection, and the `offline` block was output instead, "if the included request results in an empty body or if an error occurs during the request processing". The `block` itself printed nothing where it was defined.
- **Without a stub**, the subrequest's own 502 error page landed in the middle of the paragraph, and the page was still a 200.
- **The error log** names the main request and adds **`subrequest: "/down/prices"`**, the part that failed.

`ssi off` in `/api/` keeps the SSI filter away from what the back end sends: here labapp answers `text/plain` and JSON, which `ssi_types` would skip anyway, but an application that returns HTML would otherwise have its comments run as commands, with the rights of the page that includes it. Whether subrequests are logged in the access log is `log_subrequest`, in [[logging]].

## Branching and dates

```sh runnable
set +H
tee ~/lab/ssi/who.html > /dev/null <<'EOF'
<!--# if expr="$http_user_agent = /^labbot.([0-9.]+)/" -->labbot version <!--# echo var="1" -->
<!--# elif expr="$http_user_agent = /curl/" -->curl
<!--# else -->someone else
<!--# endif -->
<!--# config timefmt="%Y" -->Year <!--# echo var="date_gmt" -->
EOF
```

```console runnable
$ for ua in 'labbot/2.5' 'curl/8' 'Mozilla/5.0'; do curl -sS -m 10 -A "$ua" http://static.example.test/who.html | grep -v '^$' | tr '\n' ' '; echo; done
labbot version 2.5 Year 2026 
curl Year 2026 
someone else Year 2026 
```
<!-- capture: the three lines; the year is the node's -->

- The first branch matched the regular expression and printed its capture, **`$1`**: `2.5`. Captures can be named, `(?P<version>...)`, and printed with `echo var="version"`.
- The **`elif`** caught any `curl`, and **`else`** the rest. Only one level of `if` may be nested in another.
- **`config timefmt="%Y"`** changed the format for the rest of the page, so `date_gmt` printed the year. `"%s"` gives seconds since 1970.

## Errors

A command nginx cannot run is replaced by an error string and logged:

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`ssi_silent_errors`](https://nginx.org/en/docs/http/ngx_http_ssi_module.html#ssi_silent_errors) | `ssi_silent_errors on \| off;` | `ssi_silent_errors off;` | `http`, `server`, `location` |
| [`ssi_value_length`](https://nginx.org/en/docs/http/ngx_http_ssi_module.html#ssi_value_length) | `ssi_value_length length;` | `ssi_value_length 256;` | `http`, `server`, `location` |

```sh runnable
set +H
mkdir -p ~/lab/ssi/strict ~/lab/ssi/quiet
tee ~/lab/ssi/strict/errors.html > /dev/null <<'EOF'
<p>1: <!--# exec cmd="id" --></p>
<!--# config errmsg="[oops]" -->
<p>2: <!--# echo --></p>
<p>3: <!--# set var="long" value="123456789" --></p>
EOF
cp ~/lab/ssi/strict/errors.html ~/lab/ssi/quiet/
sudo sed -i 's|^    location /down/ {|    location /strict/ { ssi_value_length 8; }\n    location /quiet/  { ssi_value_length 8; ssi_silent_errors on; }\n\n    location /down/ {|' /etc/nginx/conf.d/static.conf
grep -n -E 'location /(strict|quiet)/' /etc/nginx/conf.d/static.conf
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/quiet/errors.html)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for d in strict quiet; do echo "== $d"; curl -sS -m 10 http://static.example.test/$d/errors.html | grep -v '^$'; done; grep -o -E '(invalid SSI|mandatory|too long).*SSI command[^,]*' /var/log/nginx/error.log | tail -n 3
== strict
<p>1: [an error occurred while processing the directive]</p>
<p>2: [oops]</p>
<p>3: [oops]</p>
== quiet
<p>1: </p>
<p>2: </p>
<p>3: </p>
invalid SSI command: "exec"
mandatory "var" parameter is absent in "echo" SSI command
too long "123456789..." value of "value" parameter in "set" SSI command
```
<!-- capture: the two pages and the three error messages, the last three such lines in the log (the quiet page logs the same three, so tail shows those) -->

- **`exec`** does not exist in nginx: "invalid SSI command", and the default error string, `[an error occurred while processing the directive]`, in the page.
- **`config errmsg="[oops]"`** replaced that string for the rest of the page: an **`echo`** without its mandatory `var`, and a **`set`** whose value is 9 characters under an **`ssi_value_length 8`**, both print `[oops]`. The log quotes the value up to the limit, plus the character that broke it.
- **`ssi_silent_errors on`** "suppresses the output" of the error string; the errors are still logged, which is where they belong.

The value limit, 256 by default, bounds the memory each parameter takes while the page is parsed; raise it only for a long `set` value or a long URI.

## Caching headers and file chunks

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`ssi_last_modified`](https://nginx.org/en/docs/http/ngx_http_ssi_module.html#ssi_last_modified) | `ssi_last_modified on \| off;` | `ssi_last_modified off;` | `http`, `server`, `location` |
| [`ssi_min_file_chunk`](https://nginx.org/en/docs/http/ngx_http_ssi_module.html#ssi_min_file_chunk) | `ssi_min_file_chunk size;` | `ssi_min_file_chunk 1k;` | `http`, `server`, `location` |

```console runnable
$ curl -sS -m 10 -D - -o /dev/null http://static.example.test/ | grep -i -E '^(last-modified|etag|content-length|transfer-encoding)'
Transfer-Encoding: chunked
```
<!-- capture: only Transfer-Encoding: chunked; no Last-Modified, ETag or Content-Length -->

By default an SSI page loses `Last-Modified` and `ETag`, because it "may contain dynamically generated elements or parts that are changed independently of the original response": the footer may change while `index.html` does not. **`ssi_last_modified on`** (1.5.1) keeps `Last-Modified`, and a weak `ETag`, for pages whose parts change only when the page does, so browsers and caches can revalidate them. `Content-Length` and `Accept-Ranges` go in any case.

**`ssi_min_file_chunk`** is about how the static parts of a page are sent: a stretch of the file between commands at least this long is sent from the file with `sendfile`, and shorter stretches are copied through memory. The default suits pages; raise it only if a profile shows many small `sendfile` calls.

## SSI and trust

SSI runs commands found in the body, so where the body comes from matters. Two advisories on nginx's [security page](https://nginx.org/en/security_advisories.html) concern this module: CVE-2026-56434, a use-after-free "when processing a specially crafted proxied backend response with the ngx_http_ssi_filter_module", fixed in 1.31.3 and 1.30.4; and CVE-2026-97205, a use-after-free with asynchronous file I/O "if the SSI page has "include virtual" commands", fixed in 1.31.7 and 1.30.6 ([CHANGES](https://nginx.org/en/CHANGES)). This node's 1.31.8 has both fixes. The rules that follow:

- `ssi on` only in locations whose files you write, never on uploads or on HTML a back end assembles from user input;
- `ssi off` in the locations that proxy, unless the back end is meant to send commands;
- `include virtual` can reach any location, internal ones included, so a page that users can edit can read whatever those locations serve.

```mistakes
- **Typing `<!--#` into bash with history expansion on.** It fails with "event not found"; run `set +H` first.
- **`ssi on` where users upload HTML.** Their comments become commands; enable SSI only for your own files.
- **An include that fails into the middle of a page.** Without a `stub`, the subrequest's error page is inserted and the page is still a 200; define a block and use `stub=`.
- **Expecting `include file` to read a path on disk.** In nginx it is a subrequest to a URI, through location matching.
- **`encoding="none"` on request data.** It prints `<script>` as it is; keep the default `entity`.
- **Adding `wait="yes"` everywhere.** Proxied includes then run one after another; wait only when a later command needs the result.
```

## Practice

```quiz
id: ssi-file
question: "A page at `/shop/index.html` has `<!--# include file=\"menu.html\" -->`. What does nginx do?"
options:
  - "Reads the file menu.html from the folder nginx started in"
  - text: "Makes a subrequest to /shop/menu.html, through location matching, and waits for it"
    correct: true
  - "Includes the file only if it has a .shtml extension"
  - "Sends a redirect to /shop/menu.html"
explain: "file and virtual are both subrequests in nginx; file is always waited for."
```

```quiz
id: ssi-parallel
question: "A page includes three proxied URIs with `include virtual`, each taking a second. Without `wait`, about how long does the page take?"
options:
  - text: "About one second: proxied includes run in parallel"
    correct: true
  - "Three seconds"
  - "It depends on worker_processes"
  - "Zero: includes are cached"
explain: "nginx still writes them in page order; wait=\"yes\" would make it three."
```

```quiz
id: ssi-stub
question: "An included back end is down. What does `stub=\"offline\"` do?"
options:
  - text: "Outputs the block named offline instead of the error page"
    correct: true
  - "Makes the whole page return 502"
  - "Retries the subrequest"
  - "Hides the include and logs nothing"
explain: "The failed subrequest is still in the error log, with a subrequest field."
```

```quiz
id: ssi-echo
question: "`<!--# echo var=\"http_x_name\" -->` and a client sends `X-Name: <script>x()</script>`. What does the page contain?"
options:
  - "The script, which the browser runs"
  - text: "&lt;script&gt;x()&lt;/script&gt;, because echo encodes entities by default"
    correct: true
  - "(none)"
  - "An SSI error"
explain: "encoding=\"none\" would print it raw."
```

```quiz
id: ssi-errors
question: "`ssi_silent_errors on;` is set. What happens to an SSI command nginx cannot run?"
options:
  - "nginx returns 500"
  - text: "Nothing is printed in its place, and the error is still logged"
    correct: true
  - "The command is sent to the browser as a comment"
  - "The page is served without SSI processing"
explain: "Without it, the errmsg string is printed: [an error occurred while processing the directive] by default."
```

```task
id: ssi-layout
title: One header for every page
goal: |
  `www.example.test` serves `/home/learner/lab/www`, whose `index.html` and `about.html` include a shared menu and print the host name with SSI commands. Nothing processes them yet: browsers get the raw comments. Change `/etc/nginx/conf.d/www.conf` so both pages are assembled, test and reload. Do not change the pages.
setup: |
  mkdir -p /home/learner/lab/www/parts
  echo '<nav>Shop menu</nav>' > /home/learner/lab/www/parts/menu.html
  for p in index about; do
    printf '<!--# include file="parts/menu.html" -->\n<p>%s page of <!--# echo var="host" --></p>\n' $p > /home/learner/lab/www/$p.html
  done
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/www;
  }
  EOF
  sudo nginx -t 2>/dev/null && sudo nginx -s reload
hints:
  - "`ssi on;` in the server: the pages are text/html, which SSI processes by default."
checks:
  - name: index.html is assembled
    run: curl -sS -m 10 http://www.example.test/ 2>&1 | grep -v '^$'
    expect: |
      <nav>Shop menu</nav>
      <p>index page of www.example.test</p>
    within: 30
  - name: about.html is assembled
    run: curl -sS -m 10 http://www.example.test/about.html 2>&1 | grep -v '^$'
    expect: |
      <nav>Shop menu</nav>
      <p>about page of www.example.test</p>
  - name: No SSI comment reaches the client
    run: curl -sS -m 10 http://www.example.test/about.html 2>&1 | grep -c '<!--#' || true
    expect: "0"
solution: |
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/www;
      ssi on;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ssi-live
title: A page with a live part
goal: |
  `shop.example.test` serves `/home/learner/lab/live`, whose `index.html` includes `/api/bytes/12` and keeps `/api/bytes/5` in a variable, with SSI. The setup starts labapp as `app1` on `127.0.0.1:8081`. Change `/etc/nginx/conf.d/shop.conf` so that the page is processed, `/api/` is proxied to app1 (so `/api/bytes/12` is app1's `/bytes/12`), and SSI is off for what the API sends. Test and reload.
setup: |
  nlab backends 1 > /dev/null
  mkdir -p /home/learner/lab/live
  printf '%s\n' '<p>Now: <!--# include virtual="/api/bytes/12" --></p>' '<!--# include virtual="/api/bytes/5" set="code" -->' '<p>Code: <!--# echo var="code" --></p>' > /home/learner/lab/live/index.html
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      root /home/learner/lab/live;
  }
  EOF
  sudo nginx -t 2>/dev/null && sudo nginx -s reload
hints:
  - "`ssi on;` in the server, and `location /api/ { ssi off; proxy_pass http://127.0.0.1:8081/; }`"
  - "The slash at the end of `proxy_pass http://127.0.0.1:8081/` replaces `/api/` with `/`."
checks:
  - name: The page includes app1's answer and the variable
    run: curl -sS -m 10 http://shop.example.test/ 2>&1 | grep -v '^$'
    expect: |
      <p>Now: abcdefghijkl</p>
      <p>Code: abcde</p>
    within: 30
  - name: /api/ reaches app1
    run: curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://shop.example.test/api/bytes/3 2>&1
    expect: app1
  - name: SSI is off in the API location
    run: |
      sudo nginx -T 2>/dev/null | awk '/server_name shop\.example\.test/ {s=1} s && /location \/api\// {l=1} l && /ssi off;/ {print "off"; exit} l && /}/ {exit}'
    expect: "off"
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      root /home/learner/lab/live;
      ssi on;

      location /api/ {
          ssi off;
          proxy_pass http://127.0.0.1:8081/;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
