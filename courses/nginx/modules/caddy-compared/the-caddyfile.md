---
id: the-caddyfile
title: "The Caddyfile"
summary: "The Caddyfile is Caddy's short configuration language, translated to JSON before it runs. Read its parts (global options, snippets, site blocks with one or more addresses, placeholders), write path, host, header and named matchers and see that a path matches exactly unless it ends in *, and meet the directives a site is built from. Then the rule that surprises nginx users: Caddy runs directives in a fixed order, not the order you wrote them, and handle, handle_path and route are how you take control, which is where nginx's location matching has its counterpart. Finish with caddy adapt, validate, fmt and reload, and turn on an access log."
minutes: 45
objectives:
  - "Read a Caddyfile's global options block, snippets with import, site blocks and placeholders"
  - "Write path, host, header and named matchers, and know that `/path` is exact and `/path/*` a prefix"
  - "Map file_server, reverse_proxy, redir, rewrite, handle, handle_path, route, header, encode, respond and log to nginx directives"
  - "Predict the order Caddy runs directives in, and change it with handle, handle_path and route"
  - "Compare handle blocks with nginx's location matching"
  - "Check, format and apply a file with caddy adapt, validate, fmt and reload, and read a refused reload"
sources:
  - title: "Caddy: Caddyfile concepts"
    url: https://caddyserver.com/docs/caddyfile/concepts
  - title: "Caddy: Caddyfile directives (directive order)"
    url: https://caddyserver.com/docs/caddyfile/directives
  - title: "Caddy: Request matchers"
    url: https://caddyserver.com/docs/caddyfile/matchers
  - title: "Caddy: handle_path"
    url: https://caddyserver.com/docs/caddyfile/directives/handle_path
  - title: "Caddy: route"
    url: https://caddyserver.com/docs/caddyfile/directives/route
  - title: "Caddy: respond"
    url: https://caddyserver.com/docs/caddyfile/directives/respond
  - title: "Caddy: redir"
    url: https://caddyserver.com/docs/caddyfile/directives/redir
  - title: "Caddy: header"
    url: https://caddyserver.com/docs/caddyfile/directives/header
  - title: "Caddy: encode"
    url: https://caddyserver.com/docs/caddyfile/directives/encode
  - title: "Caddy: log"
    url: https://caddyserver.com/docs/caddyfile/directives/log
  - title: "Caddy: Global options (order)"
    url: https://caddyserver.com/docs/caddyfile/options
  - title: "Caddy: Command line (adapt, validate, fmt, reload)"
    url: https://caddyserver.com/docs/command-line
  - title: "Caddy source: httpcaddyfile/directives.go (the default order and its sorting)"
    url: https://github.com/caddyserver/caddy/blob/v2.11.9/caddyconfig/httpcaddyfile/directives.go
  - title: "Caddy source: caddyhttp/routes.go (route groups)"
    url: https://github.com/caddyserver/caddy/blob/v2.11.9/modules/caddyhttp/routes.go
---

## The shape of a file

The [Caddyfile](https://caddyserver.com/docs/caddyfile/concepts) has three kinds of top-level blocks. A site to try them, with one back end:

```sh runnable
nlab backends 1
mkdir -p ~/lab/site
echo 'The www site' > ~/lab/site/index.html
echo 'The new page' > ~/lab/site/new.html
tee ~/lab/Caddyfile > /dev/null <<'EOF'
# global options: first, with no address
{
    admin localhost:2019
}

# a snippet, pasted in with import
(common) {
    header X-Served-By caddy-lab
}

http://www.example.test:8380, http://example.test:8380 {
    import common
    root * /home/learner/lab/site
    file_server
}

http://api.example.test:8380 {
    import common
    reverse_proxy 127.0.0.1:8081
}
EOF
nlab start caddy ~/lab/Caddyfile
```

- **`#`** starts a comment.
- **The global options block** comes first and has no address. `admin localhost:2019` is the default, written out: the admin API's address. Options here apply to the whole server: ports, ACME, logging, the order of directives.
- **`(common) { ... }`** is a **snippet**, a named piece of configuration; **`import common`** pastes it where it stands. `import` also takes a file path or a glob, `import sites/*`, nginx's `include`.
- **A site block** starts with one or more **addresses**, separated by commas, and holds the directives for them. **`http://`** makes these sites plain HTTP, which also tells Caddy not to get certificates for the names, so these sites need no `http_port`.
- **`header X-Served-By caddy-lab`** sets a response header on every response of the site.
- **`reverse_proxy 127.0.0.1:8081`**: send every request to app1. [The fifth lesson](reverse-proxy-in-caddy) is about this directive.

```console runnable
$ curl -sS -m 10 http://www.example.test:8380/
The www site
$ curl -sS -m 10 -D - -o /dev/null http://api.example.test:8380/ | tr -d '\r' | grep -E '^(HTTP|Server|Via|X-App|X-Served-By):?'
HTTP/1.1 200 OK
Server: labapp
Via: 1.1 Caddy
X-App: app1
X-Served-By: caddy-lab
$ curl -sS -m 10 -D - http://shop.example.test:8380/ | tr -d '\r'
HTTP/1.1 200 OK
Server: Caddy
Date: Wed, 18 Nov 2026 09:50:11 GMT
Content-Length: 0

```
<!-- capture: the proxied response's Server and Via headers, and the empty 200 for a name no site matches -->

- The **proxied** response keeps the back end's `Server: labapp` and adds **`Via: 1.1 Caddy`**: Caddy's reverse proxy drops its own `Server` header and says it was there with `Via`. nginx does the opposite, putting its own `Server` in place of the back end's.
- **A name no site matches**, `shop.example.test`, gets an **empty 200**: on a port where Caddy listens, a request that no route handles is answered with nothing. nginx gives it to the port's default server ([[servers-and-locations]]). To answer such names, give Caddy a catch-all site, `http://:8380 { respond 404 }`; the most specific address always wins, so the named sites keep theirs.

Two more rules for site blocks. **Sites do not cascade**: nothing set in one site reaches another, and there is no `http {}` level whose settings servers inherit, as in nginx; repetition goes into snippets. And **placeholders**, in braces, are filled in per request: `{host}`, `{path}`, `{uri}` (path and query), `{query}`, `{method}`, `{remote_host}`, `{client_ip}`, `{header.User-Agent}`, short forms of longer names such as `{http.request.uri.path}`. An environment variable is written `{$NAME}` and is filled in once, when the file is read.

## Matchers

Most directives take a **matcher** as their first argument, saying which requests they apply to ([request matchers](https://caddyserver.com/docs/caddyfile/matchers)):

- **`*`**, or no matcher at all: every request.
- **A path**, starting with `/`: **`/old.html`** matches that path only. "Path matching is an exact match by default, not a prefix match": `/api` does not match `/api/users`. A prefix is written with a `*`: **`/api/*`** matches `/api/` and everything under it, but not `/api` itself. nginx's `location /api/` is a prefix by default, and `location = /old.html` is the exact one. Caddy's path matching is case-insensitive.
- **A named matcher**, **`@name`**, defined in the site with one or more matchers: on one line, `@post method POST`, or in a block, where all must match (AND). Several values given to one matcher are alternatives (OR): `@old path /old.html /older.html`.

The matchers a named matcher can use include `path`, `path_regexp`, `host`, `method`, `header` (with `*` for a prefix or suffix, and `!` for "absent"), `header_regexp`, `query`, `protocol`, `remote_ip` and `client_ip`, `file` (the file exists), `not` (the opposite of its contents), and `expression`, a CEL expression combining any of them.

```sh runnable
tee ~/lab/Caddyfile > /dev/null <<'EOF'
http://www.example.test:8380 {
    @old path /old.html /older.html
    redir @old /new.html 301

    @mobile header User-Agent *Mobile*
    header @mobile X-Variant mobile

    @json {
        path /data/*
        header Accept application/json
    }
    respond @json `{"ok": true}`

    respond /exact "exact match"

    root * /home/learner/lab/site
    file_server
}
EOF
nlab start caddy ~/lab/Caddyfile
```

- **`@old path /old.html /older.html`** defines `@old`: either path. **`redir @old /new.html 301`**: send those to `/new.html` with status 301. [`redir`](https://caddyserver.com/docs/caddyfile/directives/redir) takes `redir [<matcher>] <to> [<code>]`; the code defaults to 302 (`temporary`), and `permanent` means 301.
- **`@mobile header User-Agent *Mobile*`**: a `User-Agent` containing `Mobile`. **`header @mobile X-Variant mobile`** sets a header on those responses only.
- **`@json { path /data/*; header Accept application/json }`**, written on two lines: both must hold. **`respond @json `{"ok": true}``**: the backticks quote a string that contains double quotes. [`respond`](https://caddyserver.com/docs/caddyfile/directives/respond) sets `Content-Type` itself when the body is "a valid JSON object or array", `application/json`, and `text/plain` otherwise.
- **`respond /exact "exact match"`**: a path matcher written inline, without a name.

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' http://www.example.test:8380/older.html
301 http://www.example.test:8380/new.html
$ curl -sS -m 10 -A 'Lab Mobile Browser' -o /dev/null -D - http://www.example.test:8380/ | tr -d '\r' | grep '^X-Variant'
X-Variant: mobile
$ curl -sS -m 10 -H 'Accept: application/json' -D - http://www.example.test:8380/data/1 | tr -d '\r' | grep -iE '^(HTTP|content-type)|ok'
HTTP/1.1 200 OK
Content-Type: application/json
{"ok": true}
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://www.example.test:8380/data/1
404
$ for p in /exact /exact/ /EXACT; do curl -sS -m 10 -o /dev/null -w "$p %{http_code}\n" http://www.example.test:8380$p; done
/exact 200
/exact/ 404
/EXACT 200
```
<!-- capture: each status and header; /EXACT matching shows path matching ignores case -->

`/data/1` without the `Accept` header fails `@json` and falls to `file_server`, which has no such file: 404. `/exact/` is not `/exact`, and `/EXACT` is, since case does not count.

## The directives and their nginx twins

| Caddy | Does | Closest in nginx |
| --- | --- | --- |
| `file_server` | serve files from `root`, index files, `browse` listings, `precompressed` files | `root`, `index`, `autoindex`, `gzip_static` |
| `reverse_proxy` | proxy to one or more upstreams, with load balancing and health checks | `proxy_pass` and an `upstream` group |
| `redir` | answer with a redirect | `return 301 URL;` |
| `rewrite` | change the request's URI internally, for the handlers after it | `rewrite ... last;` or `try_files` |
| `handle` | a group of directives; of all `handle` blocks at one level, only the first that matches runs | `location` |
| `handle_path` | `handle` that also strips the matched prefix | `location /api/` with `proxy_pass http://x/;` |
| `route` | directives run in the order written, not sorted | none: nginx runs each phase's directives in a fixed order too |
| `header` | set, add or delete response headers | `add_header`, and `proxy_hide_header` for deleting |
| `encode` | compress responses: zstd and gzip by default | `gzip on;` (zstd needs a third-party module) |
| `respond` | answer with a status and a body | `return 200 "text";` |
| `log` | write an access log for the site | `access_log` |

Two differences in kind. [`header`](https://caddyserver.com/docs/caddyfile/directives/header) has operators nginx lacks: `header Name value` sets, `+Name` adds another value, `-Name` deletes, `?Name value` sets only if the response does not have it yet, and `>Name` (or the `defer` option) waits until the handler has written its headers, which is how you override a header a back end sent. And there is no `add_header` trap: in nginx, an `add_header` in a location drops every one inherited from the server ([[headers-and-cors]]); a Caddy `header` outside the `handle` blocks applies to all of them.

## The order directives run in

Write a site with a fallback answer and a redirect:

```sh runnable
tee ~/lab/Caddyfile > /dev/null <<'EOF'
:8380 {
    respond "fallback"
    redir /old /new.html
}
EOF
nlab start caddy ~/lab/Caddyfile
```

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' http://127.0.0.1:8380/old
302 http://127.0.0.1:8380/new.html
$ curl -sS -m 10 -w '\n' http://127.0.0.1:8380/other
fallback
```

`respond` comes first in the file and matches every request, yet `/old` was redirected. Caddy **sorts the directives of a site** into a fixed order before running them, whatever order you wrote them in, so that a file means the same however it is arranged. From the source of 2.11.9, the order is:

```
tracing, map, vars, fs, root, log_append, log_skip, log_name, log_level,
header, copy_response_headers, request_body, timeouts,
redir, method, rewrite, uri, try_files,
basic_auth, forward_auth, request_header, encode, push, intercept, templates, invoke,
handle, handle_path, route,
abort, error, copy_response, respond, metrics,
reverse_proxy, php_fastcgi, file_server, acme_server
```

The logic: settings and variables first, then headers (so they are on every response), then redirects and rewrites (which change where the request goes), then access control, then the groups, and last the handlers that write a response: `respond`, then `reverse_proxy`, then `file_server`. `redir` comes long before `respond`. Inside the order:

- **The same directive several times** is sorted by its matcher: one with a single path matcher before others, the **longest path first** (a trailing `*` not counted, and on a tie the one without `*` first); named matchers, and path matchers with several paths, keep the order you wrote; a directive with **no matcher last**.
- A handler that writes a response ends the chain, so a matching `respond` hides every handler after it.

This is not new to nginx users: nginx also runs `rewrite` and `return` in the rewrite phase, before `allow`, `deny` and `auth_basic`, whatever their order in the file. Caddy applies the same idea to everything.

**`route` keeps the order you wrote.** Its directives "will not be reordered internally":

```sh runnable
tee ~/lab/Caddyfile > /dev/null <<'EOF'
:8380 {
    route {
        respond "fallback"
        redir /old /new.html
    }
}
EOF
nlab start caddy ~/lab/Caddyfile
```

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' http://127.0.0.1:8380/old
200 
```

Now `respond` runs first and answers everything; the redirect is never reached. `route` is for the few cases where the default order is wrong. A **plugin's** directive with no place in the list must be used inside `route`, or given a place with the global **`order`** option: `order <dir1> first|last|[before|after <dir2>]`, for example `order rate_limit before basic_auth`.

## handle and handle_path, Caddy's locations

**`handle`** blocks at the same level are "mutually exclusive": the first that matches runs, the others do not, like nginx's single chosen location. They are sorted like everything else, longest single path first and the one without a matcher last:

```sh runnable
tee ~/lab/Caddyfile > /dev/null <<'EOF'
:8380 {
    handle /docs/* {
        respond "docs: {path}"
    }
    handle /docs/api/* {
        respond "api docs: {path}"
    }
    handle_path /static/* {
        respond "static, the path is now {path}"
    }
    handle {
        respond "everything else: {path}"
    }
}
EOF
nlab start caddy ~/lab/Caddyfile
```

```console runnable
$ for p in /docs/api/v1 /docs/intro /static/app.css /docs /; do curl -sS -m 10 -w '\n' http://127.0.0.1:8380$p; done
api docs: /docs/api/v1
docs: /docs/intro
static, the path is now /app.css
everything else: /docs
everything else: /
```

- **`/docs/api/v1`** reached the second block: `/docs/api/*` is the longer path, so it is tried first, whatever its place in the file. nginx gets the same answer from its longest-prefix rule.
- **[`handle_path /static/*`](https://caddyserver.com/docs/caddyfile/directives/handle_path)** "works the same as the handle directive, but implicitly uses uri strip_prefix": inside it, the path is `/app.css`. It takes exactly one path matcher, no named ones.
- **`/docs`** is not under `/docs/*`, so the catch-all `handle` took it.

The same in nginx, for comparison:

```nginx
location /docs/     { return 200 "docs: $uri\n"; }
location /docs/api/ { return 200 "api docs: $uri\n"; }
location /static/   { rewrite ^/static(/.*)$ $1 break; proxy_pass http://assets; }
location /          { return 200 "everything else: $uri\n"; }
```

Where the two differ:

| | nginx `location` | Caddy `handle` |
| --- | --- | --- |
| Exact match | `location = /x`, checked first | `handle /x`, sorted by length with the rest |
| Prefix | `location /x/`, longest wins | `handle /x/*`, longest single path first |
| Regular expressions | `~` and `~*`, tried in file order, and they beat a prefix unless `^~` | `@name path_regexp ...`, kept in file order, after every single-path `handle` |
| Fallback | `location /` | `handle` with no matcher, sorted last |
| Nesting | locations inside locations | `handle` inside `handle` or `route` |

For paths alone the two pick the same block. With regular expressions they can differ, and the cure is the same in both: fewer regular expressions, and a look at what was actually chosen, which in Caddy is the JSON.

## adapt, validate, fmt and reload

**`caddy adapt`** prints the JSON a Caddyfile becomes, which is the configuration that will run. A compact view of the last file's routes:

```console runnable
$ caddy adapt --config ~/lab/Caddyfile 2>/dev/null | jq -c '.apps.http.servers.srv0.routes[] | {group, match, handlers: [.. | .handler? // empty]}'
{"group":"group3","match":[{"path":["/docs/api/*"]}],"handlers":["subroute","static_response"]}
{"group":"group3","match":[{"path":["/docs/*"]}],"handlers":["subroute","static_response"]}
{"group":"group3","match":[{"path":["/static/*"]}],"handlers":["subroute","rewrite","static_response"]}
{"group":"group3","match":null,"handlers":["subroute","static_response"]}
```
<!-- capture: the group name, the route order, and the handlers of each (handle_path's rewrite) -->

- **`--config FILE`** is the file; the adapter is guessed from the name `Caddyfile` (`--adapter caddyfile` says it); **`--pretty`** would indent the output; warnings, such as the formatting one, go to stderr, hidden here.
- The routes are in **sorted** order: `/docs/api/*` first.
- All four share one **`group`**: in Caddy's JSON, "Grouping a route makes it mutually exclusive with others in its group". That is all `handle` is.
- **`handle_path`** became a `rewrite` handler (with `strip_path_prefix`) before the `respond`.
- `respond` became **`static_response`**, and `{path}` became `{http.request.uri.path}` in the body.

**`caddy validate`** goes one step further: it adapts the file, then loads and provisions every module without starting anything, so it also catches what only a module can see, a file that does not exist or a regular expression that does not compile. nginx's `nginx -t` does the same for nginx. A typing mistake:

```console runnable
$ caddy validate --config ~/lab/Caddyfile 2>&1 | tail -n 1
Valid configuration
$ sed -i 's/respond "everything/respnd "everything/' ~/lab/Caddyfile
$ caddy validate --config ~/lab/Caddyfile 2>&1 | tail -n 1
Error: adapting config using caddyfile: parsing caddyfile tokens for 'handle': /home/learner/lab/Caddyfile:12 - Error during parsing: unrecognized directive: respnd
$ sed -i 's/respnd "everything/respond "everything/' ~/lab/Caddyfile
```
<!-- capture: validate's last line for a good file and for the typo, with the file and line it names -->

**`caddy fmt`** prints the file in the standard layout: tabs for indentation, one blank line between blocks, aligned spacing. **`--overwrite`** (`-w`) writes it back, **`--diff`** (`-d`) shows what would change:

```console runnable
$ caddy fmt ~/lab/Caddyfile | head -n 3 | cat -A
:8380 {$
^Ihandle /docs/* {$
^I^Irespond "docs: {path}"$
$ caddy fmt --overwrite ~/lab/Caddyfile
$ caddy fmt ~/lab/Caddyfile | cmp - ~/lab/Caddyfile && echo formatted
formatted
```

`cat -A` shows a tab as `^I` and a line's end as `$`. After `--overwrite`, the formatted file and the file are the same, and Caddy will no longer log "Caddyfile input is not formatted". Files typed in this course keep spaces, because a tab in a terminal is completion; run `caddy fmt --overwrite` on them when the warning matters.

**`caddy reload`** applies a changed file to the running Caddy: it adapts the file itself, then sends the JSON to the admin API's `POST /load`, and waits for the answer. Change a text and reload:

```console runnable
$ sed -i 's/everything else/anything else/' ~/lab/Caddyfile
$ caddy reload --config ~/lab/Caddyfile
2026/11/18 09:58:20.114	INFO	using config from file	{"file": "/home/learner/lab/Caddyfile"}
2026/11/18 09:58:20.116	INFO	adapted config to JSON	{"adapter": "caddyfile"}
$ i=0; until [ "$(curl -sS -m 10 http://127.0.0.1:8380/x 2>/dev/null)" = "anything else: /x" ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -w '\n' http://127.0.0.1:8380/x
anything else: /x
```
<!-- capture: caddy reload's two log lines on the terminal and its silence otherwise -->

The two lines are `caddy reload`'s own log, in the console format a terminal gets. The loop then asks until the new text appears, with a bound: the API answered only after the new configuration was running, but checking what you changed is the habit this course keeps after every reload, Caddy's or nginx's. A file that has not changed is not reloaded unless you add `--force`. Now a change Caddy cannot carry out, listening on port 80:

```console runnable
$ sed -i 's/^:8380 {/:8380, :80 {/' ~/lab/Caddyfile
$ caddy reload --config ~/lab/Caddyfile 2> ~/lab/reload.err; echo "exit status $?"; tail -n 1 ~/lab/reload.err
exit status 1
Error: sending configuration to instance: caddy responded with error: HTTP 400: {"error":"loading config: loading new config: http app module: start: listening on :80: listen tcp :80: bind: address already in use"}
$ curl -sS -m 10 -w '\n' http://127.0.0.1:8380/x
anything else: /x
$ sed -i 's/^:8380, :80 {/:8380 {/' ~/lab/Caddyfile
```
<!-- capture: exit status 1 and the error text (address already in use, or permission denied) -->

The reload was **refused**: the command exited with status 1 and said why on stderr, kept here in `~/lab/reload.err`, and the old configuration kept serving. nginx's `nginx -s reload` signals the master and returns at once: a refused reload shows only in the error log, and the old workers go on as well. The control API of 1.31.5 ([[reloads-and-upgrades]]) gives nginx a reload that answers with its result too; [the next lesson](json-config-and-admin-api) puts them side by side.

## An access log

Request logs are off until a site has a [`log`](https://caddyserver.com/docs/caddyfile/directives/log) directive. Add one, with a file as its output:

```console runnable
$ sed -i 's|^:8380 {|:8380 {\n\tlog {\n\t\toutput file /home/learner/lab/access.log\n\t}|' ~/lab/Caddyfile
$ head -n 5 ~/lab/Caddyfile
:8380 {
	log {
		output file /home/learner/lab/access.log
	}
	handle /docs/* {
$ caddy reload --config ~/lab/Caddyfile 2>/dev/null && curl -sS -m 10 -o /dev/null http://127.0.0.1:8380/docs/intro && curl -sS -m 10 -o /dev/null http://127.0.0.1:8380/nothing
$ i=0; until [ -s ~/lab/access.log ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; jq -c '{method: .request.method, uri: .request.uri, status, size, duration}' ~/lab/access.log
{"method":"GET","uri":"/docs/intro","status":200,"size":17,"duration":0.000041}
{"method":"GET","uri":"/nothing","status":200,"size":23,"duration":0.000019}
```
<!-- capture: the two entries; sizes and durations vary -->

- **`sed`** inserts the block after the site's first line; its `\t` keeps the file in `caddy fmt` layout. A heredoc is the usual way; this is just shorter for a three-line insert.
- **`log { output file PATH }`**: log this site's requests to that file, in JSON (the default when the output is not a terminal; `format console` is the readable alternative). Caddy rotates the file itself as it grows (`roll_size`, `roll_keep`), where nginx leaves rotation to logrotate and `nginx -s reopen`.
- Each entry is one JSON object: `request` holds what came in (`remote_ip`, `method`, `uri`, `proto`, `host`, `headers`), and beside it are `status`, `size` (body bytes sent), `duration` (seconds) and `resp_headers`. The `Cookie`, `Set-Cookie`, `Authorization` and `Proxy-Authorization` headers are logged as `REDACTED`. nginx's `main` format is one text line; `log_format ... escape=json` makes JSON lines there too ([[logging]]).

```mistakes
- **Writing `/api` for a prefix.** It matches `/api` exactly; write `/api/*` (and add `/api` itself if needed).
- **Reading a Caddyfile top to bottom.** Directives run in the fixed order; `redir` beats `respond` wherever it is written. Use `handle` blocks to choose, `route` to force the written order.
- **`handle_path` with a named matcher.** It accepts a single path matcher only.
- **Expecting an unknown host name to get a 404.** On a port Caddy serves, it gets an empty 200; add a catch-all site.
- **Trusting `caddy adapt` alone.** It does not provision modules; `caddy validate` (or `caddy adapt --validate`) does.
- **Assuming `caddy reload` failed silently like a signal.** It prints the refusal and exits 1, and the old configuration stays.
- **A tab typed into a terminal heredoc.** Bash completes instead; indent with spaces and run `caddy fmt --overwrite`.
```

## Practice

```quiz
id: cf-exact
question: "Which requests does the Caddy matcher `/api` match?"
options:
  - "/api, /api/ and everything under /api/"
  - text: "/api only (and /API, since case does not count)"
    correct: true
  - "Every path starting with /api, including /apiary"
  - "Nothing; a path matcher must end in *"
explain: "Path matching is exact by default. /api/* is the prefix form; /api* would also match /apiary."
```

```quiz
id: cf-order
question: "A site has `respond \"hello\"` on its first line and `redir /old /new.html` on its second. What does a request for /old get?"
options:
  - "200 hello, because respond comes first in the file"
  - text: "A 302 redirect to /new.html, because redir comes before respond in Caddy's directive order"
    correct: true
  - "An error at load time for conflicting directives"
  - "Both: the redirect with the body hello"
explain: "Inside route { } the written order would hold, and the answer would be hello."
```

```quiz
id: cf-handle
question: "A site has `handle /docs/* { ... }`, then `handle /docs/api/* { ... }`, then `handle { ... }`. Which block answers /docs/api/v1, and which answers /docs?"
options:
  - "The first for both"
  - text: "/docs/api/* for /docs/api/v1 (longest path first), and the catch-all handle for /docs"
    correct: true
  - "Both blocks for /docs/api/v1, in file order"
  - "/docs/* for /docs and /docs/api/* for /docs/api/v1"
explain: "handle blocks are mutually exclusive and sorted by path length; /docs is not under /docs/*."
```

```quiz
id: cf-handle-path
question: "What path does the back end see for a request to /api/orders under `handle_path /api/* { reverse_proxy 127.0.0.1:8081 }`?"
options:
  - "/api/orders"
  - text: "/orders"
    correct: true
  - "/api"
  - "/"
explain: "handle_path strips the matched prefix, like nginx's location /api/ with proxy_pass http://127.0.0.1:8081/."
```

```quiz
id: cf-validate
question: "What does `caddy validate` check that `caddy adapt` does not?"
options:
  - "Nothing; they are the same command"
  - text: "It loads and provisions every module, so it also finds missing files, bad regular expressions and other errors only a module sees"
    correct: true
  - "It starts the server on a test port"
  - "It formats the file"
explain: "adapt only translates the Caddyfile into JSON. Neither starts the server."
```

```quiz
id: cf-reload-refused
question: "`caddy reload` sends a configuration that needs port 80, which nginx holds. What happens?"
options:
  - "Caddy stops, since the new configuration failed"
  - text: "The API answers 400 with the error, caddy reload prints it and exits 1, and the old configuration keeps running"
    correct: true
  - "Caddy runs the parts that work and skips the listener"
  - "Nothing is reported until the log is read"
explain: "A configuration is applied completely or not at all. nginx -s reload, by contrast, only signals; its refusal is in the error log."
```

```task
id: cf-locations
title: Locations in Caddy
goal: |
  `app1` runs on 127.0.0.1:8081, and `/home/learner/lab/site` holds `index.html` and `new.html`. Write `/home/learner/lab/Caddyfile` with one plain-HTTP site, `http://www.example.test:8380`, where:

  - paths under `/api/` go to app1 with the `/api` prefix removed, so `/api/orders` reaches app1 as `/orders`;
  - `/old.html` redirects **permanently** (301) to `/new.html`;
  - every other path is served from `/home/learner/lab/site`;
  - the file is laid out exactly as `caddy fmt` writes it.

  Start Caddy with it.
hints:
  - "`handle_path /api/* { reverse_proxy 127.0.0.1:8081 }` strips the prefix; `handle { root * /home/learner/lab/site; file_server }` (on separate lines) takes the rest."
  - "`redir /old.html /new.html permanent`, or with the code `301`."
  - "`caddy fmt --overwrite ~/lab/Caddyfile` rewrites the file with tabs; then `nlab start caddy ~/lab/Caddyfile`."
setup: |
  nlab backends 1 > /dev/null
  mkdir -p /home/learner/lab/site
  echo 'The www site' > /home/learner/lab/site/index.html
  echo 'The new page' > /home/learner/lab/site/new.html
checks:
  - name: /api/orders reaches app1 as /orders
    run: |
      curl -sS -m 10 http://www.example.test:8380/api/orders 2>&1 | jq -r '.path' 2>&1
    expect: /orders
    within: 30
  - name: /old.html redirects permanently to /new.html
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}' http://www.example.test:8380/old.html 2>&1
    expect: 301 http://www.example.test:8380/new.html
    within: 30
  - name: Other paths are served from the site folder
    run: |
      curl -sS -m 10 http://www.example.test:8380/new.html 2>&1
    expect: The new page
    within: 30
  - name: The file is in caddy fmt layout
    run: |
      caddy fmt /home/learner/lab/Caddyfile 2>/dev/null | cmp -s - /home/learner/lab/Caddyfile && echo formatted || echo "caddy fmt would change the file"
    expect: formatted
solution: |
  tee ~/lab/Caddyfile > /dev/null <<'EOF'
  http://www.example.test:8380 {
      redir /old.html /new.html permanent
      handle_path /api/* {
          reverse_proxy 127.0.0.1:8081
      }
      handle {
          root * /home/learner/lab/site
          file_server
      }
  }
  EOF
  caddy fmt --overwrite ~/lab/Caddyfile
  nlab start caddy ~/lab/Caddyfile
```

```task
id: cf-health-first
title: A health page before the redirect
goal: |
  The setup started Caddy from `/home/learner/lab/Caddyfile`:

  ```
  :8380 {
      respond /health "ok"
      redir https://www.example.test{uri} 308
  }
  ```

  The load balancer in front asks `/health` and gets a redirect instead of `ok`. Change the file so that `/health` answers `ok` with status 200 and every other path still gets the 308 redirect, keeping both directives, and apply it to the **running** Caddy with `caddy reload`.
hints:
  - "`redir` comes before `respond` in Caddy's directive order, wherever they stand in the file."
  - "Either wrap both in `route { ... }` with `respond` first, or put each in its own `handle` block: `handle /health { ... }` and `handle { ... }`."
  - "`caddy reload --config ~/lab/Caddyfile`"
setup: |
  cat > /home/learner/lab/Caddyfile <<'EOF'
  :8380 {
      respond /health "ok"
      redir https://www.example.test{uri} 308
  }
  EOF
  nlab start caddy /home/learner/lab/Caddyfile > /dev/null
  cp /var/lib/nlab/run/caddy.pid /home/learner/lab/.caddy-at-setup
checks:
  - name: /health answers ok with 200
    run: |
      curl -sS -m 10 -w ' %{http_code}' http://127.0.0.1:8380/health 2>&1
    expect: ok 200
    within: 30
  - name: Other paths still redirect with 308
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}' http://127.0.0.1:8380/shop 2>&1
    expect: 308 https://www.example.test/shop
    within: 30
  - name: The change reached the Caddy the setup started, without a restart
    run: |
      if cmp -s /var/lib/nlab/run/caddy.pid /home/learner/lab/.caddy-at-setup; then echo same process; else echo "Caddy was started again; apply the file with caddy reload"; fi
solution: |
  tee ~/lab/Caddyfile > /dev/null <<'EOF'
  :8380 {
      route {
          respond /health "ok"
          redir https://www.example.test{uri} 308
      }
  }
  EOF
  caddy reload --config ~/lab/Caddyfile
```
