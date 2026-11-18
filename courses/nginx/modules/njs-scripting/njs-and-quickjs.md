---
id: njs-and-quickjs
title: "njs, QuickJS and a first handler"
summary: "njs runs JavaScript inside nginx's workers, on its own engine or on QuickJS. Find what the lab installed, see nginx refuse js_ directives until the module is loaded, load it once at the top of nginx.conf, answer a location with a first ES module, name imports and find them with js_path, watch a syntax error stop nginx -t, read the ngx and njs objects, and learn how a handler runs and why module variables are not a place to keep state."
minutes: 35
objectives:
  - "Say what njs is and is not, and tell the njs engine from QuickJS and why njs 1.0 deprecates the first"
  - "Find the njs package, its dynamic modules and the `njs` command-line tool on the node"
  - "Load `ngx_http_js_module.so` once at the top of nginx.conf and set `js_engine qjs` and `js_path` for every server"
  - "Write an ES module, import it with `js_import` (with and without a name) and answer a location with `js_content`"
  - "See a JavaScript syntax error stop `nginx -t`, and read the `ngx` and `njs` objects"
  - "Explain the execution model: a context per request, QuickJS context reuse, no threads, and which integration points may wait"
sources:
  - title: "nginx: njs scripting language"
    url: https://nginx.org/en/docs/njs/
  - title: "nginx: njs, JavaScript engines"
    url: https://nginx.org/en/docs/njs/engine.html
  - title: "nginx: njs, nginx integration"
    url: https://nginx.org/en/docs/njs/integration.html
  - title: "nginx: Module ngx_http_js_module"
    url: https://nginx.org/en/docs/http/ngx_http_js_module.html
  - title: "nginx: njs, building and installing"
    url: https://nginx.org/en/docs/njs/install.html
  - title: "nginx: njs, compatibility"
    url: https://nginx.org/en/docs/njs/compatibility.html
  - title: "nginx: njs, preloaded objects"
    url: https://nginx.org/en/docs/njs/preload_objects.html
  - title: "nginx: njs, native modules"
    url: https://nginx.org/en/docs/njs/native_modules.html
  - title: "nginx: njs, using node modules with njs"
    url: https://nginx.org/en/docs/njs/node_modules.html
  - title: "nginx: njs, writing njs code using TypeScript definition files"
    url: https://nginx.org/en/docs/njs/typescript.html
  - title: "nginx: njs security advisories"
    url: https://nginx.org/en/docs/njs/security.html
  - title: "nginx: njs changes"
    url: https://nginx.org/en/docs/njs/changes.html
  - title: "nginx: Module ngx_http_perl_module"
    url: https://nginx.org/en/docs/http/ngx_http_perl_module.html
  - title: "njs source: src/qjs.c (the njs object under QuickJS)"
    url: https://github.com/nginx/njs/blob/master/src/qjs.c
resources:
  - title: "njs examples (nginx/njs-examples)"
    url: https://github.com/nginx/njs-examples
    kind: reference
    note: "nginx's own collection of small njs programs, each with its configuration: JWT, auth, fetch, filters, stream, shared dictionaries."
  - title: "QuickJS"
    url: https://bellard.org/quickjs/
    kind: reference
    note: "Fabrice Bellard's small embeddable JavaScript engine that njs 1.0 recommends."
---

## JavaScript inside nginx

Everything in nginx so far has been configuration: directives that turn on behaviour someone wrote in C. Sometimes the behaviour you need is not there. You want to check a signed token without a separate service, pick a back end from three headers and a cookie, merge two back ends' answers into one, or add a header that depends on the body's first line. The usual answers are a helper service behind `auth_request` ([[access-control-and-auth]]), a module in C ([[modules-and-building-from-source]]), or a script.

**njs** is nginx's own scripting: JavaScript run by nginx's worker processes, in the middle of request processing. Its docs describe it as a module that "extends the server's functionality through JavaScript scripting", and list what it is for: access control and security checks, changing request and response headers, writing flexible asynchronous content handlers, and filters. They also say what it is not: njs "is not a standalone application runtime: it has no start-up script and no event loop of its own". There is no `node server.js`. nginx loads your files when it reads its configuration, and calls a function you name when a request reaches the directive that names it. Between those calls your code does not run.

## Two engines

njs started with its own JavaScript engine, also called njs, written for nginx: small, fast to start, and following ECMAScript 5.1 in strict mode with a growing list of later features ([compatibility page](https://nginx.org/en/docs/njs/compatibility.html)). Version 0.8.6 (October 2024) added a second engine, **QuickJS**, Fabrice Bellard's embeddable engine, which supports ES2023: modules, async functions and generators, proxies, BigInt and the rest of the modern language. The `js_engine` directive picks one:

```nginx
js_engine njs | qjs;
```

Its default is `njs`, and its context is `http`, `server` and `location`, so one configuration could even mix them. The engines page and the module's docs then say the important part: "The `njs` engine is deprecated since 1.0.0; new configurations should use the `qjs` (QuickJS) engine." njs 1.0.0 came out on 23 June 2026. So this module sets `js_engine qjs;` everywhere, and you should too: the default is the deprecated engine, kept for old configurations.

What changes under QuickJS, according to the engines page:

- The language is full ES2023 instead of ES5.1 plus extras.
- `require()` is deprecated; use `import`. Built-in modules (`crypto`, `fs`, `querystring`, `xml`, `zlib`, `buffer`) arrived for QuickJS between 0.8.5 and 0.8.10, `ngx.fetch` in 0.9.1, shared dictionaries in 0.8.8, and `atob` and `btoa` in 1.0.1.
- `njs.dump()` and `console.dump()` do not exist, and `js_preload_object` is not supported (below).
- A request's context can be reused for a later request instead of created from scratch, controlled by `js_context_reuse` (below).

njs has its own version number, separate from nginx's. The package name carries both.

## What the lab installed

The lab's nginx add-on installed nginx.org's njs package, built for this exact nginx:

```console runnable
$ dpkg-query -W nginx nginx-module-njs
nginx	1.31.8-1~resolute
nginx-module-njs	1.31.8+1.0.2-1~resolute
```

`dpkg-query -W` prints each installed package and its version, separated by a tab. `1.31.8+1.0.2` reads as njs 1.0.2 built against nginx 1.31.8. A dynamic module must match the nginx binary exactly, so the add-on pins both and holds them ([[installing-and-running]]). <!-- capture: the two versions; nginx-module-njs must read 1.31.8+1.0.2 -->

The package put two modules in nginx's module directory, each with a `-debug` copy for `nginx-debug`:

```console runnable
$ ls /usr/lib/nginx/modules/ | grep _js_
ngx_http_js_module-debug.so
ngx_http_js_module.so
ngx_stream_js_module-debug.so
ngx_stream_js_module.so
```

`ngx_http_js_module.so` is njs for HTTP, the subject of most of this module; `ngx_stream_js_module.so` is njs for the stream module of [[stream-tcp-and-udp]], used in [the last lesson](stream-cli-and-testing). nginx.org builds both with QuickJS compiled in, which is why `qjs` is available at all: a build without QuickJS refuses `js_engine qjs`.

It also installed the njs command-line tool, an interpreter for trying and testing code outside nginx:

```console runnable
$ njs -v
1.0.2
```

`-v` prints the version and exits. The last lesson uses the tool for tests. <!-- capture: njs -v prints 1.0.2 -->

Ubuntu packages njs too, as `libnginx-mod-http-js` and `libnginx-mod-stream-js`, built for Ubuntu's own nginx and at njs 0.9.4 in 26.04: older than `js_access` (0.9.9) and everything 1.0 changed. The [install page](https://nginx.org/en/docs/njs/install.html) names nginx.org's packages, `nginx-module-njs` and `nginx-module-njs-dbg` (debug symbols), and the source build: `git clone https://github.com/nginx/njs`, then nginx's `./configure --add-module=<path-to-njs>/nginx` (or `--add-dynamic-module`), with QuickJS built first from `https://github.com/bellard/quickjs` (`CFLAGS='-fPIC' make libquickjs.a`) and passed in with `--with-cc-opt="-I <path-to-quickjs>"` and `--with-ld-opt="-L <path-to-quickjs>"`. The command-line tool builds alone with `./configure && make njs`. [[modules-and-building-from-source]] does a build like that.

## nginx does not know js_ until you load it

Installed is not loaded. Write the two lines every lesson of this module starts with: QuickJS as the engine, and the folder the scripts live in. They go in a file of their own at the `http` level, since `/etc/nginx/conf.d/*.conf` is included inside `http`:

```sh runnable
sudo mkdir -p /etc/nginx/njs
sudo tee /etc/nginx/conf.d/00-njs.conf > /dev/null <<'EOF'
js_engine qjs;
js_path /etc/nginx/njs/;
EOF
```

- **`js_engine qjs;`** at the `http` level is inherited by every server and location that does not set its own.
- **`js_path /etc/nginx/njs/;`** (since 0.3.0, context `http`, `server`, `location`) adds a directory where `js_import` and `import` look for modules. Without it, a relative file name in `js_import` is taken from nginx's prefix, `/etc/nginx/` in nginx.org's layout.
- The name `00-njs.conf` sorts first in `conf.d`, which is only tidy: `http`-level directives apply wherever they sit. What matters is that `js_engine` is set once at this level, since a second `js_engine` in the same context is a duplicate that `nginx -t` refuses.

Test it:

```console runnable
$ sudo nginx -t
nginx: [emerg] unknown directive "js_engine" in /etc/nginx/conf.d/00-njs.conf:1
nginx: configuration file /etc/nginx/nginx.conf test failed
```

nginx knows only the directives of the modules compiled in or loaded. `js_engine` belongs to `ngx_http_js_module`, which is a separate `.so` file, so `load_module` must load it before any `js_` directive is read. `load_module` is allowed only in the main context, which in practice means the top of `nginx.conf`. Add the line once, at line 1:

```console runnable
$ grep -q '^load_module modules/ngx_http_js_module.so;$' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_js_module.so;' /etc/nginx/nginx.conf; head -n 3 /etc/nginx/nginx.conf
load_module modules/ngx_http_js_module.so;

user  nginx;
```

- **`grep -q '^...$' FILE ||`** runs the `sed` only if the exact line is not there yet, so running this twice still leaves one line. A second `load_module` for the same module makes `nginx -t` fail with "module ... is already loaded".
- **`sudo sed -i '1i TEXT'`** inserts TEXT before line 1, in place. The stock file starts with an empty line and `user  nginx;`, which `head -n 3` shows below it. <!-- capture: head shows load_module, an empty line, then user  nginx; -->
- **`modules/ngx_http_js_module.so`** is relative to the prefix, `/etc/nginx`, where nginx.org's packages make `modules` a link to `/usr/lib/nginx/modules`.

```console runnable
$ sudo nginx -t
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
$ grep -c '^load_module modules/ngx_http_js_module.so;$' /etc/nginx/nginx.conf
1
```

`grep -c` counts matching lines: one. Every lesson and task in this module runs the same guarded line, so repeating it never adds a second.

## A first handler

An njs script is an ES module: a file that defines functions and exports them. Write one into the `js_path` folder:

```sh runnable
sudo tee /etc/nginx/njs/hello.js > /dev/null <<'EOF'
function hello(r) {
    r.return(200, `hello from ${njs.engine} ${njs.version} in nginx ${ngx.version}\n`);
}

export default { hello };
EOF
```

- **`function hello(r)`** is a handler. nginx calls it with one argument, the request object, called `r` by convention. The next lesson goes through `r`.
- **`r.return(200, text)`** sends the whole response: status 200 and the text as the body.
- **`` `...${...}` ``** is a template literal, ES6, fine under QuickJS. `njs.engine`, `njs.version` and `ngx.version` are globals described below.
- **`export default { hello };`** exports an object holding the function. nginx finds handlers as properties of a module's default export, so a function you want to name in the configuration must be in that object.

Then a server that uses it:

```sh runnable
sudo tee /etc/nginx/conf.d/hello.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name www.example.test;
    default_type text/plain;

    js_import hello.js;

    location = /hello {
        js_content hello.hello;
    }
}
EOF
```

- **`js_import hello.js;`** (since 0.4.0; context `http`, `server`, `location`, the last two since 0.7.7) loads the module from `js_path` and makes it available under a namespace named after the file: `hello`. Modules are compiled when nginx reads its configuration, which matters in a moment.
- **`js_content hello.hello;`** (context `location`, `if` in a location, `limit_except`) makes the function the location's content handler: it runs in the content phase, where `root` would serve a file or `proxy_pass` would proxy, and it produces the response. The name is `namespace.function`.
- **`default_type text/plain;`** gives the response a `Content-Type`. `r.return` with a body sets none of its own, so without this the stock `default_type application/octet-stream` from `nginx.conf` would apply, and a browser would offer the answer as a download.

Test, reload, and poll until the new workers answer:

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
$ i=0; until curl -sS -m 10 http://www.example.test/hello 2>/dev/null | grep -q '^hello' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -i http://www.example.test/hello
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Tue, 17 Nov 2026 10:00:00 GMT
Content-Type: text/plain
Content-Length: 41
Connection: keep-alive

hello from QuickJS 1.0.2 in nginx 1.31.8
```

The `until` loop asks every quarter of a second, at most 40 times, until a new worker answers; then `curl -i` shows the headers too. The handler built the body; nginx added the status line, `Server`, `Date`, the `Content-Type` from `default_type` and the `Content-Length` of the text. `QuickJS` is the value of `njs.engine`: the `js_engine qjs` line in `00-njs.conf` reached this location. Without it, the same handler would print `njs`. <!-- capture: body reads hello from QuickJS 1.0.2 in nginx 1.31.8; Content-Length matches it -->

## Naming an import

`js_import` has a second form that names the namespace:

```nginx
js_import module.js | export_name from module.js;
```

`js_import main from hello.js;` loads the same file under the name `main`, so the location would say `js_content main.hello;`. Use it when two files have the same name in different folders, when a file name is long or contains characters that are not a valid JavaScript name (a `-`, say), or to keep configuration stable when a file is renamed. A server can import several modules, each under its own name.

Where the import sits matters. Imports at the `http` or `server` level are visible in every location below. An import inside a `location` is visible there only if no JavaScript ran earlier in the same request: the module docs warn that if a `js_set` variable or other njs code is used before the request reaches its final location, "for example from a server-level set", the request is bound to the outer scope's imports and the location's are not seen. Their advice is to declare imports in a common parent scope, which this module does: one `js_import` per `server`.

Older configurations use `js_include file;`, an `http`-level directive that loaded one script with plain functions. It was made obsolete in 0.4.0 and removed in 0.7.1; `js_import` replaced it, and njs 1.0 refuses it.

## A syntax error stops nginx -t

Because modules compile when the configuration is read, a syntax error is a configuration error. Break the file, leaving the function's closing brace out:

```sh runnable
sudo tee /etc/nginx/njs/hello.js > /dev/null <<'EOF'
function hello(r) {
    r.return(200, `hello\n`);

export default { hello };
EOF
```

```console runnable
$ sudo nginx -t
nginx: [emerg] js compile: SyntaxError: expecting '}'
    at /etc/nginx/njs/hello.js:5
nginx: configuration file /etc/nginx/nginx.conf test failed
```

nginx refuses, names the file, and says what the parser expected. A `sudo nginx -s reload` with this file would log the same error and keep the old workers, which still run the old, correct code: a running nginx never loads a module that does not compile. That is the good news. The bad news is that only syntax is checked here: a function that reads a property of `undefined`, or calls something that does not exist, compiles fine and fails on the first request that runs it, as the next lesson shows. <!-- capture: the exact compile error text and line; QuickJS logs it with the label "js compile" -->

Put the good file back:

```sh runnable
sudo tee /etc/nginx/njs/hello.js > /dev/null <<'EOF'
function hello(r) {
    r.return(200, `hello from ${njs.engine} ${njs.version} in nginx ${ngx.version}\n`);
}

export default { hello };
EOF
sudo nginx -t && sudo nginx -s reload
```

## The ngx and njs objects

Two global objects exist in every script. `njs` describes the scripting module: `njs.version` ("1.0.2"), `njs.version_number`, and under QuickJS `njs.engine` ("QuickJS"); under the njs engine it also has `njs.dump()` for pretty-printing a value. `ngx` (since 0.5.0) describes nginx and holds the functions that are not tied to a request. Add a handler that shows its properties:

```sh runnable
sudo tee /etc/nginx/njs/about.js > /dev/null <<'EOF'
function about(r) {
    const out = {
        version: ngx.version,
        version_number: ngx.version_number,
        build: ngx.build,
        prefix: ngx.prefix,
        conf_prefix: ngx.conf_prefix,
        conf_file_path: ngx.conf_file_path,
        error_log_path: ngx.error_log_path,
        worker_id: typeof ngx.worker_id,
    };
    r.headersOut['Content-Type'] = 'application/json';
    r.return(200, JSON.stringify(out, null, 1) + '\n');
}

export default { about };
EOF
sudo tee /etc/nginx/conf.d/hello.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name www.example.test;
    default_type text/plain;

    js_import hello.js;
    js_import about.js;

    location = /hello {
        js_content hello.hello;
    }

    location = /about {
        js_content about.about;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

`r.headersOut['Content-Type']` sets a response header from the handler, which wins over `default_type`. `JSON.stringify(out, null, 1)` prints one property per line, indented by a space.

```console runnable
$ i=0; until curl -sS -m 10 http://www.example.test/about 2>/dev/null | grep -q version || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://www.example.test/about
{
 "version": "1.31.8",
 "version_number": 1031008,
 "build": "",
 "prefix": "/etc/nginx/",
 "conf_prefix": "/etc/nginx/",
 "conf_file_path": "/etc/nginx/nginx.conf",
 "error_log_path": "/var/log/nginx/error.log",
 "worker_id": "number"
}
```

- **`version`** and **`version_number`**: nginx's version as a string and as a number, 1.31.8 as `1031008`, handy for comparisons.
- **`build`**: the name given to `configure --build=`, empty for nginx.org's packages. <!-- capture: build is empty and the paths are as shown -->
- **`prefix`**, **`conf_prefix`**, **`conf_file_path`**, **`error_log_path`**: where this nginx keeps its files, the same paths `nginx -V` shows ([[installing-and-running]]). A script that reads a file next to the configuration should build the path from `ngx.conf_prefix` rather than hard-code it.
- **`worker_id`** (since 0.8.0) is the number of the worker that runs the code, from 0 to the worker count minus one. The handler prints its type rather than its value, because the value depends on which worker took the connection, and the worker count depends on the machine (`worker_processes auto`).

`ngx` also has `ngx.log(level, message)` with the levels `ngx.INFO`, `ngx.WARN` and `ngx.ERR`, `ngx.fetch()` for HTTP calls and `ngx.shared` for shared dictionaries, all in later lessons.

## How a handler runs

The [integration page](https://nginx.org/en/docs/njs/integration.html) describes the model; four parts of it shape every script you write.

**A context per request.** Modules are compiled once, when the configuration loads. Each request that runs JavaScript gets a context: its own copy of the module's global state, created when njs code first runs for that request and dropped when the request ends. Under QuickJS, finished contexts go back to a pool and are reused, which saves the cost of creating them. `js_context_reuse number;` (since 0.8.6, default 128, context `http`, `server`, `location`) sets how many contexts the pool keeps.

The consequence: **module-level variables are not state**. `let hits = 0;` at the top of a file, incremented by a handler, does not count requests. With the njs engine it would be 0 for every request. With QuickJS reuse, the docs warn, a change to module scope can be "inherited" by an unrelated later request that happens to get the same context, in the same worker. Counts that persist, and work across workers, belong in a shared dictionary ([fetch, shared dictionaries and timers](fetch-shared-dicts-and-timers)); values for one request belong in nginx variables (`js_var`, next lessons).

**No threads.** A worker runs one piece of JavaScript at a time, on the same thread that handles all its connections. A loop that computes for 200 ms stalls every other connection of that worker for 200 ms. Waiting is different: a handler that awaits `ngx.fetch()` or `r.subrequest()` gives the worker back until the answer arrives, just as `proxy_pass` does.

**Some integration points may wait, others may not.** The page's table:

| Integration point | May use `await`, `ngx.fetch`, `r.subrequest`, timers |
| --- | --- |
| `js_content` (http) | yes |
| `js_access` (http, since 0.9.9) | yes |
| `js_periodic` (http and stream) | yes |
| `js_access`, `js_preread` (stream) | only inside `s.on()` callbacks |
| `js_set` (http and stream) | no |
| `js_header_filter`, `js_body_filter` (http) | no |
| `js_filter` (stream) | no |

The synchronous ones "cannot wait for a subrequest, a fetch, or a timer": nginx needs their result before it can go on.

**No rewrite or log phase handlers.** There is no `js_rewrite` or `js_log`. To run code in those phases, define a `js_set` variable and reference it from a directive that runs there (`set`, `if`, `log_format`); the function runs when the variable is first read.

## Other ways in, named for completeness

- **`js_preload_object name.json | name from file.json;`** (since 0.7.8) reads a JSON file when the configuration loads and gives every script an immutable global object of that name ([preloaded objects](https://nginx.org/en/docs/njs/preload_objects.html)). It works only with the njs engine. Under QuickJS, put the data in a module (`export default { ... }`) and import it.
- **Native modules**: `js_load_http_native_module path [as name];` (since 0.9.5, main context, QuickJS only) loads a shared library written in C against QuickJS's API, which scripts then `import` ([native modules](https://nginx.org/en/docs/njs/native_modules.html)). The docs warn that native modules "run with full process privileges": it is C in your workers, with C's failure modes.
- **npm packages** cannot be loaded at run time: there is no `require` of `node_modules` and no file system module loader for them. The [node modules page](https://nginx.org/en/docs/njs/node_modules.html) bundles a package into one file with browserify or webpack, transpiled by babel where needed, and imports that.
- **TypeScript**: njs ships type definitions (`make ts` in the source tree puts `ngx_http_js_module.d.ts` and friends in `build/ts/`), so code can be written in TypeScript against types such as `NginxHTTPRequest` and compiled with `tsc` ([TypeScript page](https://nginx.org/en/docs/njs/typescript.html)).
- **Perl**: [ngx_http_perl_module](https://nginx.org/en/docs/http/ngx_http_perl_module.html) embeds Perl with `perl`, `perl_modules`, `perl_require` and `perl_set`. It is not built by default (`--with-http_perl_module`), its docs call it "experimental, caveat emptor", long operations block the worker, and memory can grow with every reload. nginx.org ships it as a separate package that the lab does not install; it is out of scope here.

Two pages are worth a bookmark. The [changes page](https://nginx.org/en/docs/njs/changes.html) lists every njs release: 1.0.2 on 14 October 2026 fixed two XML vulnerabilities, 1.0.1 a `js_access` bypass among others. The [security advisories page](https://nginx.org/en/docs/njs/security.html) lists each CVE with the versions affected, and makes a useful point: "if no js_import directives are present in nginx.conf, nginx is safe from JavaScript-related vulnerabilities". A loaded module with no imports runs nothing. Ubuntu's 0.9.4 predates both fixes.

## Common mistakes

```mistakes
- **`unknown directive "js_import"`** (or `js_engine`, `js_content`): the module is not loaded. Add `load_module modules/ngx_http_js_module.so;` at the top of nginx.conf.
- **A second `load_module` line** for the same module: `nginx -t` fails with "already loaded". Guard the `sed` with `grep -q`.
- **Leaving out `js_engine qjs`**: everything runs on the deprecated njs engine, with ES5.1 semantics, and `import` of built-in modules behaves differently.
- **Exporting nothing**: a function that is not in the default export cannot be named from the configuration.
- **Keeping counters in module variables**: they are per context, not per server; use a shared dictionary.
- **Long loops in a handler**: they block every connection of the worker.
```

## Practice

```quiz
id: nq-engine
question: "Which engine does `js_engine` choose when the configuration does not set it, and what do njs 1.0's docs say about it?"
options:
  - text: "njs, deprecated since 1.0.0; new configurations should use qjs"
    correct: true
  - "qjs, the default since 1.0.0"
  - "njs, the only engine that supports ES modules"
  - "qjs, but only in the stream module"
explain: "The default stays njs for old configurations. Set `js_engine qjs;` at the http level (and in stream)."
```

```quiz
id: nq-load
question: "nginx -t says `unknown directive \"js_content\"`. What fixes it?"
options:
  - "`js_engine qjs;` in the http block"
  - text: "`load_module modules/ngx_http_js_module.so;` in the main context, at the top of nginx.conf"
    correct: true
  - "Installing nginx-module-njs-dbg"
  - "`js_path /etc/nginx/njs/;`"
explain: "The package installs the module; only load_module makes nginx know its directives."
```

```quiz
id: nq-namespace
question: "A server has `js_import tools from lib/helpers.js;`. How does a location call the exported function `check`?"
options:
  - "`js_content helpers.check;`"
  - text: "`js_content tools.check;`"
    correct: true
  - "`js_content lib/helpers.check;`"
  - "`js_content check;`"
explain: "The `name from file` form names the namespace; without it, the namespace is the file name without .js."
```

```quiz
id: nq-state
question: "A module has `let n = 0;` at the top and a js_content handler that does `n += 1` and returns n. Under QuickJS, what does it count?"
options:
  - "Every request the server has handled"
  - "Every request of the worker since the last reload"
  - text: "Nothing reliable: each request runs in its own context, and a reused context may carry a value from an unrelated request"
    correct: true
  - "Requests per location"
explain: "Module scope is per context. Shared dictionaries hold counters across requests and workers."
```

```quiz
id: nq-async
question: "Which of these may wait for `ngx.fetch()`? Choose all that apply."
options:
  - text: "A `js_content` handler"
    correct: true
  - text: "A `js_access` handler in http"
    correct: true
  - "A `js_set` function"
  - "A `js_body_filter` function"
explain: "js_set and the filters must return at once; nginx needs their result to go on."
```

```quiz
id: nq-syntax
question: "You reload with a script that has a syntax error. What happens?"
options:
  - "nginx starts new workers that answer 500 to every njs location"
  - text: "The reload is refused with a `js compile` error in the error log, and the old workers keep running the old code"
    correct: true
  - "nginx stops"
  - "Only the broken function is skipped"
explain: "Modules compile when the configuration is read, so a syntax error is a configuration error. Errors at run time are another story."
```

```task
id: nq-version-task
title: A version endpoint under its own name
goal: |
  Make `http://shop.example.test/version` answer, as plain text, `nginx 1.31.8, njs 1.0.2, QuickJS` (the values from `ngx.version`, `njs.version` and `njs.engine`, not typed in), followed by a newline. Write the function `version` in `/etc/nginx/njs/status.js`, import the file in `/etc/nginx/conf.d/shop.conf` under the namespace `shop` with the `name from file` form, and serve it from `location = /version`. The http njs module must be loaded exactly once, with `js_engine qjs` in effect. Reload when done.
hints:
  - "If you skipped the lesson: the guarded `grep -q ... || sudo sed -i '1i load_module ...'` line and the `00-njs.conf` file with `js_engine qjs;` and `js_path /etc/nginx/njs/;`."
  - "`js_import shop from status.js;` in the server, `js_content shop.version;` in the location."
  - "Set `r.headersOut['Content-Type'] = 'text/plain';` or `default_type text/plain;`."
checks:
  - name: The endpoint names the versions and the engine
    run: curl -sS -m 10 http://shop.example.test/version 2>&1
    match: 'nginx 1\.31\.[0-9]+, njs 1\.[0-9]+\.[0-9]+, QuickJS'
    within: 30
  - name: It is plain text
    run: curl -sS -m 10 -o /dev/null -w '%{content_type}' http://shop.example.test/version 2>&1
    match: 'text/plain.*'
  - name: The import is named shop
    run: grep -Eq '^[[:space:]]*js_import[[:space:]]+shop[[:space:]]+from[[:space:]]+status\.js;' /etc/nginx/conf.d/shop.conf 2>/dev/null && echo named || echo "no js_import shop from status.js; in shop.conf"
    expect: "named"
  - name: The module is loaded exactly once
    run: grep -c '^load_module modules/ngx_http_js_module.so;$' /etc/nginx/nginx.conf
    expect: "1"
solution: |
  grep -q '^load_module modules/ngx_http_js_module.so;$' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_js_module.so;' /etc/nginx/nginx.conf
  sudo mkdir -p /etc/nginx/njs
  sudo tee /etc/nginx/conf.d/00-njs.conf > /dev/null <<'EOF'
  js_engine qjs;
  js_path /etc/nginx/njs/;
  EOF
  sudo tee /etc/nginx/njs/status.js > /dev/null <<'EOF'
  function version(r) {
      r.headersOut['Content-Type'] = 'text/plain';
      r.return(200, `nginx ${ngx.version}, njs ${njs.version}, ${njs.engine}\n`);
  }

  export default { version };
  EOF
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;

      js_import shop from status.js;

      location = /version {
          js_content shop.version;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
