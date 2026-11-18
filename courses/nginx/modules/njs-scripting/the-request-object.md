---
id: the-request-object
title: "Content handlers and the request object"
summary: "A js_content handler gets the request as one object, r. Read its method, URI, decoded arguments and headers, answer with r.return, redirects and several Set-Cookie headers, stream a response in pieces, parse a JSON body, read and write nginx variables, and log at every level, then see what an exception does to the client and to the error log."
minutes: 40
objectives:
  - "Read a request through `r.method`, `r.uri`, `r.args`, `r.headersIn`, `r.rawHeadersIn`, `r.remoteAddress` and `r.httpVersion`"
  - "Answer with `r.return`, including redirects, and send several values of one header with an array in `r.headersOut`"
  - "Stream a response with `r.status`, `r.sendHeader`, `r.send` and `r.finish`"
  - "Parse a JSON request body from `r.requestText` and reject bad input with a 400"
  - "Read nginx variables through `r.variables` and write the ones declared with `js_var`"
  - "Log with `r.log`, `r.warn`, `r.error` and `ngx.log`, choose the `error_log` level that shows them, and read the 500 and the log line an exception leaves"
sources:
  - title: "nginx: njs reference, the HTTP request object"
    url: https://nginx.org/en/docs/njs/reference.html
  - title: "nginx: Module ngx_http_js_module"
    url: https://nginx.org/en/docs/http/ngx_http_js_module.html
  - title: "nginx: njs, nginx integration"
    url: https://nginx.org/en/docs/njs/integration.html
  - title: "nginx: Core functionality, error_log"
    url: https://nginx.org/en/docs/ngx_core_module.html
  - title: "njs source: nginx/ngx_js.c (log prefixes and exception labels)"
    url: https://github.com/nginx/njs/blob/master/nginx/ngx_js.c
---

## Start from the stock configuration

Every lesson starts with nginx's stock configuration again, so load the module and set the engine and script folder as in [the first lesson](njs-and-quickjs). The `grep` keeps the `load_module` line single if you run this twice:

```sh runnable
grep -q '^load_module modules/ngx_http_js_module.so;$' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_js_module.so;' /etc/nginx/nginx.conf
sudo mkdir -p /etc/nginx/njs
sudo tee /etc/nginx/conf.d/00-njs.conf > /dev/null <<'EOF'
js_engine qjs;
js_path /etc/nginx/njs/;
EOF
sudo nginx -t && sudo nginx -s reload
```

This lesson builds three small servers, one per topic: reading and answering on `www.example.test`, bodies and variables on `api.example.test`, logging and errors on `static.example.test`.

## Reading the request

Write the first module. Each function is a handler for one location:

```sh runnable
sudo tee /etc/nginx/njs/req.js > /dev/null <<'EOF'
function info(r) {
    const out = {
        method: r.method,
        uri: r.uri,
        args: r.args,
        agent: r.headersIn['User-Agent'],
        remote: r.remoteAddress,
        http: r.httpVersion,
    };
    r.headersOut['Content-Type'] = 'application/json';
    r.return(200, JSON.stringify(out) + '\n');
}

function cookies(r) {
    r.headersOut['Set-Cookie'] = ['theme=dark; Path=/', 'lang=en; Path=/'];
    r.headersOut['X-Handled-By'] = 'njs';
    r.return(204);
}

function moved(r) {
    r.return(301, '/new');
}

function chunks(r) {
    r.status = 200;
    r.headersOut['Content-Type'] = 'text/plain';
    r.sendHeader();
    r.send('one\n');
    r.send('two\n');
    r.finish();
}

export default { info, cookies, moved, chunks };
EOF
sudo tee /etc/nginx/conf.d/req.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name www.example.test;
    default_type text/plain;

    js_import req.js;

    location /info/       { js_content req.info; }
    location = /cookies   { js_content req.cookies; }
    location = /old       { js_content req.moved; }
    location = /chunks    { js_content req.chunks; }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

Ask `/info/` with an encoded path, a repeated argument and an encoded space:

```console runnable
$ i=0; until curl -sS -m 10 http://www.example.test/info/ 2>/dev/null | grep -q method || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -A lab 'http://www.example.test/info/a%20b?tag=x&tag=y&q=hello%20world'
{"method":"GET","uri":"/info/a b","args":{"tag":["x","y"],"q":"hello world"},"agent":"lab","remote":"127.0.0.1","http":"1.1"}
```

`-A lab` sets the `User-Agent` header. What each property gave: <!-- capture: the JSON line, in particular uri decoded and tag as an array -->

- **`r.method`**: the request method, `GET`.
- **`r.uri`**: the current URI, **decoded and normalized**: `%20` became a space, and `..` or `//` would have been resolved. It is nginx's `$uri`, not `$request_uri`, and it has no arguments. After an internal redirect it is the new URI. For the URI exactly as the client sent it, read `r.variables.request_uri`.
- **`r.args`**: the arguments as an object, **decoded** (since 0.7.6, `hello%20world` arrives as `hello world`). A name given twice becomes an array, `tag: ["x", "y"]`, so code that expects a string must check: `typeof r.args.tag === 'string'`. For the raw query string, read `r.variables.args`.
- **`r.headersIn['User-Agent']`**: request headers by name, case-insensitive (`r.headersIn['user-agent']` is the same). Headers that may appear once, such as `Host`, `Authorization`, `Content-Type`, `Content-Length` or `User-Agent`, keep only their first value when a client sends them twice; several `Cookie` headers are joined with `;`, other repeated headers with `,`. `r.rawHeadersIn` is the untouched list, an array of `[name, value]` pairs in the order received, for when duplicates matter.
- **`r.remoteAddress`**: the client's address, nginx's `$remote_addr`, which realip changes when it is configured ([[access-control-and-auth]]).
- **`r.httpVersion`**: `"1.0"`, `"1.1"`, `"2.0"` or `"3.0"`.

Other read-only properties worth knowing: `r.internal` (true when the location was reached by an internal redirect or subrequest), `r.parent` (the parent request, in a subrequest) and `r.status` (the response status so far, also writable before the header is sent).

## Answering

`r.return(status[, body])` sends the whole response in one go. Its second argument is a body for most codes, but for 301, 302, 303, 307 and 308 it is the redirect URL:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' http://www.example.test/old
301 http://www.example.test/new
```

`-w '%{http_code} %{redirect_url}'` prints the status and the `Location` the response carried. The handler gave `/new`; nginx made it absolute from the request's `Host`, as it does for `return 301 /new` in the configuration, because `absolute_redirect` is on by default ([[rewrites-and-redirects]]). <!-- capture: 301 and the absolute Location -->

Headers go in `r.headersOut` before the response starts. An array gives one header line per value, and `Set-Cookie` is always an array when you read it:

```console runnable
$ curl -sS -m 10 -i http://www.example.test/cookies
HTTP/1.1 204 No Content
Server: nginx/1.31.8
Date: Tue, 17 Nov 2026 10:00:00 GMT
Connection: keep-alive
Set-Cookie: theme=dark; Path=/
Set-Cookie: lang=en; Path=/
X-Handled-By: njs
```

Two `Set-Cookie` lines, as browsers need (cookies cannot be joined with commas), plus the custom header. `r.return(204)` sent no body. <!-- capture: two Set-Cookie lines and X-Handled-By -->

When the body is not known in advance, send it in parts. Set `r.status` and the headers, call `r.sendHeader()` to send them, `r.send(data)` for each piece, and `r.finish()` to end the response:

```console runnable
$ curl -sS -m 10 -i http://www.example.test/chunks
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Tue, 17 Nov 2026 10:00:00 GMT
Content-Type: text/plain
Transfer-Encoding: chunked
Connection: keep-alive

one
two
```

nginx did not know the length when the headers left, so it used chunked encoding for this HTTP/1.1 client. In a real handler the pieces would come from awaited calls; the handler can be `async` and `await` between `r.send()` calls. Mixing styles does not work: after `r.return()` the response is complete, and after `r.sendHeader()` headers can no longer change. <!-- capture: Transfer-Encoding chunked and the two lines -->

## Bodies and variables

The second module reads a JSON body and works with nginx variables:

```sh runnable
sudo tee /etc/nginx/njs/body.js > /dev/null <<'EOF'
function keys(r) {
    let data;
    try {
        data = JSON.parse(r.requestText);
    } catch (e) {
        r.return(400, 'the body is not JSON\n');
        return;
    }
    r.headersOut['Content-Type'] = 'application/json';
    r.return(200, JSON.stringify({ keys: Object.keys(data), bytes: r.requestText.length }) + '\n');
}

function vars(r) {
    const before = r.variables.greeting;
    r.variables.greeting = 'changed by njs';
    const out = {
        host: r.variables.host,
        request_id_length: r.variables.request_id.length,
        before: before,
        after: r.variables.greeting,
    };
    r.headersOut['Content-Type'] = 'application/json';
    r.return(200, JSON.stringify(out) + '\n');
}

export default { keys, vars };
EOF
sudo tee /etc/nginx/conf.d/body.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name api.example.test;
    default_type text/plain;
    client_max_body_size 16k;
    client_body_buffer_size 16k;

    js_import body.js;
    js_var $greeting hello;

    location = /keys { js_content body.keys; }
    location = /vars { js_content body.vars; }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

Before it calls a `js_content` handler, nginx reads the request body. `r.requestText` is that body as a string (`r.requestBuffer` as a Buffer), but only if the whole body is in memory: a body larger than `client_body_buffer_size` is written to a temporary file, and then neither property has it. So the server sets both `client_max_body_size` (larger bodies get 413) and `client_body_buffer_size` to the same 16k ([[connections-and-limits]]). The docs add that these properties exist only in `js_content`.

```console runnable
$ i=0; until curl -sS -m 10 http://api.example.test/vars 2>/dev/null | grep -q host || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -H 'Content-Type: application/json' -d '{"sku": "a1", "qty": 2}' http://api.example.test/keys
{"keys":["sku","qty"],"bytes":23}
$ curl -sS -m 10 -i -d 'sku=a1' http://api.example.test/keys
HTTP/1.1 400 Bad Request
Server: nginx/1.31.8
Date: Tue, 17 Nov 2026 10:00:00 GMT
Content-Type: text/plain
Content-Length: 21
Connection: keep-alive

the body is not JSON
```

`-d` sends a POST with that body. The first is JSON; the second is a form body, `JSON.parse` throws, and the `catch` turns it into a 400 instead of a 500. Every input a client controls deserves that `try`. <!-- capture: keys and bytes 23; the 400 -->

Since 0.9.9 there are also asynchronous readers that do not depend on the body being in memory: `await r.readRequestText()`, `r.readRequestArrayBuffer()`, `r.readRequestJSON()` and `r.readRequestForm()`, usable in `js_content` and `js_access`. Code for older njs, and most examples on the web, uses `r.requestText`.

Now the variables:

```console runnable
$ curl -sS -m 10 http://api.example.test/vars
{"host":"api.example.test","request_id_length":32,"before":"hello","after":"changed by njs"}
```

`r.variables` reads any nginx variable by name without the `$`: `host`, `request_id` (32 hex digits), `cookie_NAME`, `arg_NAME`, `http_NAME` and the rest of the variable index ([[variables-and-maps]]). After a regex location or `map` with captures, `r.variables[1]` reads the first capture (since 0.8.6). Writing is narrower. The reference says a variable is writable if it was created with `js_var` (since 0.5.3) or is referenced in the configuration, and that even then some embedded variables, such as `$http_...`, cannot be assigned.

**`js_var $variable [value];`** (since 0.5.3; context `http`, `server`, `location`, the last two since 0.7.7) declares a variable, optionally with a starting value, that njs code may change. Here `$greeting` starts as `hello` and the handler changed it. Its use is to pass a value from JavaScript to the rest of the configuration: a handler or access check sets it, then `proxy_set_header`, `add_header` or `log_format` reads it. The docs note one difference from `set`: a `js_var` "is not overwritten after a redirect", so a value set before `r.internalRedirect()` survives into the new location. The next lesson relies on that. Values are per request: the next request starts from `hello` again. <!-- capture: before hello, after changed by njs -->

There is also `r.rawVariables`, the same variables as Buffers, for binary values.

## Logging and errors

The third module logs at each level and has a bug:

```sh runnable
sudo tee /etc/nginx/njs/logs.js > /dev/null <<'EOF'
function logs(r) {
    r.log('one at info');
    r.warn('one at warn');
    r.error('one at error');
    ngx.log(ngx.WARN, 'ngx.log at warn');
    r.return(200, 'logged\n');
}

function boom(r) {
    r.return(200, `hello, ${r.args.name.toUpperCase()}\n`);
}

export default { logs, boom };
EOF
sudo tee /etc/nginx/conf.d/logs.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    default_type text/plain;

    js_import logs.js;

    location = /logs { js_content logs.logs; }
    location = /boom { js_content logs.boom; }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

- **`r.log(text)`** writes at level `info`, **`r.warn(text)`** at `warn`, **`r.error(text)`** at `error`. Only the first 2048 bytes are logged, since nginx has a maximum line length.
- **`ngx.log(level, text)`** does the same outside a request object, with `ngx.INFO`, `ngx.WARN` or `ngx.ERR`; it is the one to use in `js_periodic` handlers and shared helper code.

The learner is in group `adm`, so the log is readable without `sudo`. `grep 'js: '` keeps the lines njs wrote, which all start with that prefix:

```console runnable
$ i=0; until curl -sS -m 10 http://static.example.test/logs 2>/dev/null | grep -q logged || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; grep 'js: ' /var/log/nginx/error.log | tail -n 3
2026/11/17 10:00:00 [warn] 2345#2345: *12 js: one at warn, client: 127.0.0.1, server: static.example.test, request: "GET /logs HTTP/1.1", host: "static.example.test"
2026/11/17 10:00:00 [error] 2345#2345: *12 js: one at error, client: 127.0.0.1, server: static.example.test, request: "GET /logs HTTP/1.1", host: "static.example.test"
2026/11/17 10:00:00 [warn] 2345#2345: *12 js: ngx.log at warn, client: 127.0.0.1, server: static.example.test, request: "GET /logs HTTP/1.1", host: "static.example.test"
```

Each line has nginx's usual parts ([[logging]]): time, level, worker PID and thread, `*12` the connection number, the message after `js: `, and the request's context. The `info` line is missing. The stock `nginx.conf` has `error_log /var/log/nginx/error.log notice;`, and a level shows only that level and the more severe ones: `notice`, `warn`, `error`, `crit`, `alert`, `emerg`. <!-- capture: three js: lines (warn, error, warn), no info line; the exact prefix "js: " -->

`error_log` can be set per server, so turn on `info` only where the script runs:

```sh runnable
sudo sed -i 's|    default_type text/plain;|    default_type text/plain;\n    error_log /var/log/nginx/error.log info;|' /etc/nginx/conf.d/logs.conf
grep error_log /etc/nginx/conf.d/logs.conf
sudo nginx -t && sudo nginx -s reload
```

The `sed` adds the line after `default_type`, and `grep` shows it is there once.

```console runnable
$ i=0; until grep -q 'js: one at info' /var/log/nginx/error.log || [ $i -ge 40 ]; do i=$((i+1)); curl -sS -m 10 -o /dev/null http://static.example.test/logs; sleep 0.25; done; grep 'js: one at info' /var/log/nginx/error.log | tail -n 1
2026/11/17 10:00:01 [info] 2346#2346: *15 js: one at info, client: 127.0.0.1, server: static.example.test, request: "GET /logs HTTP/1.1", host: "static.example.test"
```

The loop asks until a new worker with the `info` level has logged the line. `info` in production fills the log with other modules' details too (every closed keep-alive connection, for one); keep it to the server you are debugging, or use `r.warn` while you work. <!-- capture: an [info] js: one at info line -->

Now the bug. `/boom?name=ada` works; `/boom` with no `name` reads `.toUpperCase` of `undefined`:

```console runnable
$ curl -sS -m 10 'http://static.example.test/boom?name=ada'
hello, ADA
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://static.example.test/boom
500
$ grep -A 1 'js call exception' /var/log/nginx/error.log | tail -n 2
2026/11/17 10:00:02 [error] 2346#2346: *17 js call exception: TypeError: cannot read property 'toUpperCase' of undefined
    at boom (/etc/nginx/njs/logs.js:10)
```

An exception that escapes a handler ends the request with a 500 and nginx's stock error page; the client learns nothing more, which is right. The error log has the label QuickJS uses for a failed call, `js call exception` (the njs engine writes `js exception`), the JavaScript error, and the stack with file and line. The fix is the habit from the body section: check what the client sent (`typeof r.args.name === 'string'`) and answer 400 yourself. <!-- capture: 500, and the exception line with its label and stack; grep -A 1 prints the stack line -->

`error_page 500` can replace nginx's page for these, like any other 500 ([[serving-static-content]]).

## Common mistakes

```mistakes
- **Treating `r.args.x` as a string**: a repeated argument is an array and a missing one is `undefined`. Check with `typeof`.
- **Using `r.uri` to rebuild the client's URL**: it is decoded and normalized. Use `r.variables.request_uri`.
- **Reading `r.requestText` for a big body**: past `client_body_buffer_size` the body is in a temporary file and the property is empty. Size the buffer, or use `r.readRequestText()` (0.9.9).
- **Writing a variable that is neither `js_var` nor used in the configuration**: declare it with `js_var`.
- **Expecting `r.log` lines at the stock level**: `r.log` is `info`, below the stock `notice`. Use `r.warn`, or set `error_log ... info` in that server.
- **Letting JSON.parse throw**: the client gets a 500 for its own mistake. Catch it and answer 400.
```

## Practice

```quiz
id: ro-args
question: "A request is `GET /p?id=7&id=8&q=a%2Bb`. What are `r.args.id` and `r.args.q`?"
options:
  - text: "`[\"7\", \"8\"]` and `\"a+b\"`"
    correct: true
  - "`\"7\"` and `\"a%2Bb\"`"
  - "`\"8\"` and `\"a b\"`"
  - "`\"7,8\"` and `\"a+b\"`"
explain: "Arguments are decoded, and a repeated name becomes an array (since 0.7.6)."
```

```quiz
id: ro-redirect
question: "A handler calls `r.return(302, '/login')`. What does the client get?"
options:
  - "A 302 with the body `/login`"
  - text: "A 302 with `Location: http://HOST/login`, made absolute by nginx"
    correct: true
  - "An internal redirect to /login"
  - "An exception: redirects need r.internalRedirect"
explain: "For 301, 302, 303, 307 and 308 the second argument is the URL. r.internalRedirect is the internal kind."
```

```quiz
id: ro-cookies
question: "How does a handler send two cookies?"
options:
  - text: "`r.headersOut['Set-Cookie'] = ['a=1; Path=/', 'b=2; Path=/'];`"
    correct: true
  - "`r.headersOut['Set-Cookie'] = 'a=1; Path=/, b=2; Path=/';`"
  - "Two assignments to `r.headersOut['Set-Cookie']`; the second appends"
  - "It cannot; njs sends one Set-Cookie"
explain: "An array gives one header line per value; a second assignment replaces the first."
```

```quiz
id: ro-writable
question: "Which variables can a handler assign through `r.variables`? Choose all that apply."
options:
  - text: "One declared with `js_var $name;`"
    correct: true
  - text: "One created with `set $name ...;` in the configuration"
    correct: true
  - "Any `$http_...` header variable"
  - "Any name at all; njs creates it"
explain: "A variable is writable if js_var created it or the configuration references it, and some embedded ones, such as $http_, never are."
```

```quiz
id: ro-level
question: "The stock `error_log ... notice;` is in effect. Which calls leave a line in the log? Choose all that apply."
options:
  - "`r.log('x')`"
  - text: "`r.warn('x')`"
    correct: true
  - text: "`r.error('x')`"
    correct: true
  - text: "`ngx.log(ngx.ERR, 'x')`"
    correct: true
explain: "r.log writes at info, below notice."
```

```quiz
id: ro-exception
question: "A js_content handler throws a TypeError. What happens?"
options:
  - "nginx retries the handler once"
  - text: "The client gets a 500, and the error log gets the error with its stack"
    correct: true
  - "The worker exits"
  - "The client gets the JavaScript error text"
explain: "Under QuickJS the log label is `js call exception`. The client sees only nginx's 500 page."
```

```task
id: ro-sum-task
title: A JSON adder
goal: |
  Make `POST http://admin.example.test/sum` with a JSON body such as `{"a": 2, "b": 3}` answer `{"sum":5}` with `Content-Type: application/json`. A body that is not JSON, or where `a` or `b` is not a number, gets a 400. Write the handler `sum` in `/etc/nginx/njs/calc.js` and the server in `/etc/nginx/conf.d/calc.conf`, with `location = /sum`. Reload.
hints:
  - "The setup loaded njs and wrote `00-njs.conf` for you, so only your two files are left."
  - "`JSON.parse(r.requestText)` inside `try`/`catch`; `r.return(400, ...)` in the `catch`."
  - "`typeof data.a === 'number'`, and the same for `b`, then `JSON.stringify({ sum: data.a + data.b })`."
setup: |
  @include shared/njs-base.sh
  @include shared/reload.sh
checks:
  - name: 2 and 3 add up to 5
    run: |
      curl -sS -m 10 -H 'Content-Type: application/json' -d '{"a": 2, "b": 3}' http://admin.example.test/sum 2>&1 | jq -c . 2>&1
    expect: '{"sum":5}'
    within: 30
  - name: The answer is JSON
    run: |
      curl -sS -m 10 -o /dev/null -w '%{content_type}' -d '{"a": 1, "b": 1}' http://admin.example.test/sum 2>&1
    match: 'application/json.*'
  - name: A body that is not JSON gets 400
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' -d 'a=2&b=3' http://admin.example.test/sum 2>&1
    expect: "400"
  - name: A string where a number belongs gets 400
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}' -d '{"a": "2", "b": 3}' http://admin.example.test/sum 2>&1
    expect: "400"
solution: |
  sudo tee /etc/nginx/njs/calc.js > /dev/null <<'EOF'
  function sum(r) {
      let data;
      try {
          data = JSON.parse(r.requestText);
      } catch (e) {
          r.return(400, 'the body is not JSON\n');
          return;
      }
      if (typeof data.a === 'number' && typeof data.b === 'number') {
          r.headersOut['Content-Type'] = 'application/json';
          r.return(200, JSON.stringify({ sum: data.a + data.b }) + '\n');
          return;
      }
      r.return(400, 'a and b must be numbers\n');
  }

  export default { sum };
  EOF
  sudo tee /etc/nginx/conf.d/calc.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      default_type text/plain;

      js_import calc.js;

      location = /sum {
          js_content calc.sum;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ro-go-task
title: A redirect that cannot leave the site
goal: |
  Make `http://shop.example.test/go?to=PATH` answer a 302 to PATH when PATH is a path on this site: it starts with `/` but not with `//`. Anything else, including `to` missing, given twice, `//evil.test/` or `https://evil.test/`, gets a 400 and no `Location`. Write the handler in `/etc/nginx/njs/go.js` and the server in `/etc/nginx/conf.d/go.conf`. Reload.
hints:
  - "`r.args.to` is already decoded, so `%2F%2Fevil.test` arrives as `//evil.test`."
  - "`typeof to === 'string' && to.startsWith('/') && to.startsWith('//') === false`."
  - "`r.return(302, to)`; nginx makes it absolute."
  - "Browsers also read `/\\` as `//`. The checks do not test it, but a careful handler refuses a backslash anywhere in the target too."
setup: |
  @include shared/njs-base.sh
  @include shared/reload.sh
checks:
  - name: A path on the site redirects
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}' 'http://shop.example.test/go?to=/orders/7' 2>&1
    expect: "302 http://shop.example.test/orders/7"
    within: 30
  - name: A protocol-relative URL is refused
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}' 'http://shop.example.test/go?to=%2F%2Fevil.test%2F' 2>&1
    expect: "400"
  - name: An absolute URL is refused
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}' 'http://shop.example.test/go?to=https://evil.test/' 2>&1
    expect: "400"
  - name: A missing target is refused
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' 'http://shop.example.test/go' 2>&1
    expect: "400"
  - name: A repeated target is refused
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' 'http://shop.example.test/go?to=/a&to=/b' 2>&1
    expect: "400"
solution: |
  sudo tee /etc/nginx/njs/go.js > /dev/null <<'EOF'
  function go(r) {
      const to = r.args.to;
      if (typeof to === 'string' && to.startsWith('/') && to.startsWith('//') === false && to.includes('\\') === false) {
          r.return(302, to);
          return;
      }
      r.return(400, 'bad target\n');
  }

  export default { go };
  EOF
  sudo tee /etc/nginx/conf.d/go.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      default_type text/plain;

      js_import go.js;

      location = /go {
          js_content go.go;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
