---
id: stream-cli-and-testing
title: "njs in stream, the CLI and testing"
summary: "njs scripts TCP sessions too: refuse a client in js_access, route a session from its first bytes in js_preread, and rewrite bytes in js_filter. Then take code out of nginx: run it in the njs command-line tool on QuickJS, test a module's functions and a mocked request object with exit codes, debug from the error log, decide when not to script at all, and see how OpenResty, Angie, Apache httpd, HAProxy, Envoy, Caddy, Traefik and the CDNs let you program the proxy."
minutes: 45
objectives:
  - "Load `ngx_stream_js_module.so` and give the `stream` block its own `js_engine`, `js_path` and `js_import`"
  - "Refuse clients with `js_access`, route a session from its first bytes with `js_preread` and `js_var`, and rewrite bytes with `js_filter`"
  - "Use the session object: `s.on`, `s.done`, `s.allow`, `s.deny`, `s.send`, `s.off`, `s.remoteAddress` and `s.variables`"
  - "Run code with the `njs` command-line tool on the QuickJS engine and read its exit status"
  - "Test a module's pure functions and a mocked request object outside nginx"
  - "Debug njs from the error log, and say when not to use njs"
  - "Compare scripting in OpenResty, Angie, Apache httpd, HAProxy, Envoy, Caddy, Traefik and the CDNs with njs"
sources:
  - title: "nginx: Module ngx_stream_js_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_js_module.html
  - title: "nginx: njs reference (the stream session object)"
    url: https://nginx.org/en/docs/njs/reference.html
  - title: "nginx: njs, command-line interface"
    url: https://nginx.org/en/docs/njs/cli.html
  - title: "nginx: njs, nginx integration"
    url: https://nginx.org/en/docs/njs/integration.html
  - title: "njs source: external/njs_shell.c (the command-line tool)"
    url: https://github.com/nginx/njs/blob/master/external/njs_shell.c
  - title: "lua-nginx-module README (OpenResty)"
    url: https://github.com/openresty/lua-nginx-module
  - title: "Apache HTTP Server: mod_lua"
    url: https://httpd.apache.org/docs/2.4/mod/mod_lua.html
  - title: "HAProxy 3.2 Lua API"
    url: https://www.arpalert.org/src/haproxy-lua-api/3.2/index.html
  - title: "HAProxy: SPOE, the Stream Processing Offload Engine"
    url: https://github.com/haproxy/haproxy/blob/master/doc/SPOE.txt
  - title: "Envoy: Lua HTTP filter"
    url: https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/lua_filter
  - title: "Envoy: Wasm HTTP filter"
    url: https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/wasm_filter
  - title: "Envoy: External Processing filter"
    url: https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/ext_proc_filter
  - title: "Caddy: Extending Caddy"
    url: https://caddyserver.com/docs/extending-caddy
  - title: "Traefik: Extend Traefik (plugins)"
    url: https://doc.traefik.io/traefik/extend/extend-traefik/
  - title: "Angie: open-source packages and modules"
    url: https://en.angie.software/angie/docs/installation/oss_packages/
  - title: "Cloudflare Workers"
    url: https://developers.cloudflare.com/workers/
  - title: "Fastly Compute: getting started"
    url: https://www.fastly.com/documentation/guides/compute/getting-started-with-compute/
  - title: "Amazon CloudFront: choosing between CloudFront Functions and Lambda@Edge"
    url: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/edge-functions-choosing.html
resources:
  - title: "njs examples: stream/detect_http and others"
    url: https://github.com/nginx/njs-examples
    kind: reference
    note: "Stream examples that inspect the first bytes of a session with js_preread."
  - title: "Traefik plugin catalog"
    url: https://plugins.traefik.io/
    kind: reference
    note: "Yaegi and Wasm plugins for Traefik, installed from static configuration."
---

## njs for TCP

[[stream-tcp-and-udp]] proxied sessions that nginx does not understand. njs can look at their bytes. The stream module has its own njs module, `ngx_stream_js_module.so`, with its own directives, the same names in a different context, and a **session object** `s` in place of `r`. Its handlers:

```nginx
js_access module.function;     # access phase: allow or refuse the session
js_preread module.function;    # preread phase: read the first bytes, then route
js_filter module.function;     # content phase: see and change bytes in both directions
```

All three take the `stream` and `server` contexts.

## Start from the stock configuration

Load njs for stream, at the top of `nginx.conf` as for http, include `/etc/nginx/stream.conf` after the `http` block as [[stream-tcp-and-udp]] did, and start the echo servers:

```sh runnable
grep -q '^load_module modules/ngx_stream_js_module.so;$' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_stream_js_module.so;' /etc/nginx/nginx.conf
grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
sudo mkdir -p /etc/nginx/njs
head -n 1 /etc/nginx/nginx.conf; tail -n 1 /etc/nginx/nginx.conf
nlab tcp
```

`head` shows the `load_module` line on line 1 and `tail` the `include` on the last line. `nlab tcp` starts tcp1 to tcp3 on 127.0.0.1:9101 to 9103; each echoes every line with its name in front. The http module stays unloaded in this part: the two are separate modules, and stream code needs only its own.

## Refuse, route and rewrite

```sh runnable
sudo tee /etc/nginx/njs/tcp.js > /dev/null <<'EOF'
function access(s) {
    if (s.remoteAddress === '127.0.0.2') {
        s.deny();
        return;
    }
    s.allow();
}

function route(s) {
    s.on('upload', (data, flags) => {
        if (data.startsWith('to:tcp2')) {
            s.variables.tcp_backend = '127.0.0.1:9102';
        }
        s.done();
    });
}

function upper(s) {
    s.on('upload', (data, flags) => {
        s.send(data.toUpperCase(), flags);
    });
}

export default { access, route, upper };
EOF
sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
stream {
    js_engine qjs;
    js_path /etc/nginx/njs/;
    js_import tcp from tcp.js;
    js_var $tcp_backend 127.0.0.1:9101;

    log_format session '$remote_addr [$time_local] $status $bytes_received "$upstream_addr"';
    access_log /var/log/nginx/stream.log session;

    server {
        listen 127.0.0.1:8092;
        js_access tcp.access;
        js_preread tcp.route;
        proxy_pass $tcp_backend;
    }

    server {
        listen 127.0.0.1:8093;
        js_filter tcp.upper;
        proxy_pass 127.0.0.1:9101;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

The `stream` block needs its own **`js_engine qjs;`** and **`js_path`**: it is a separate context from `http`, and nothing from `00-njs.conf` reaches it. `js_import tcp from tcp.js;` at the `stream` level is visible in both servers.

- **`access(s)`**, run by **`js_access`** in the access phase, before any byte is read. **`s.remoteAddress`** is the client's address. **`s.deny()`** ends the session with status 403, **`s.allow()`** lets it go on; a third choice, **`s.decline()`**, leaves the decision to the next handler. The three are shorthands for `s.done()` with a code: 403, 0 and -5.
- **`route(s)`**, run by **`js_preread`**, registers a callback with **`s.on('upload', callback)`**: it is called with data the client sent (`'upload'`; `'download'` is the other direction) and `flags`, whose `flags.last` marks the end. The code looks at the first bytes and sets **`s.variables.tcp_backend`**, then calls **`s.done()`** to end the preread phase. Without `s.done()`, nginx would wait for more data until `preread_timeout`. The bytes are not consumed: preread only looks, and everything goes to the back end afterwards.
- **`js_var $tcp_backend 127.0.0.1:9101;`** declares the variable with a default, so it is writable from njs and has a value when the code does not change it. **`proxy_pass $tcp_backend;`** reads it in the content phase, after preread. An `IP:port` value needs no resolver.
- **`upper(s)`**, run by **`js_filter`**, also listens to `'upload'`, but in a filter the data is consumed: only what the callback passes to **`s.send(data, flags)`** goes on, here in capitals. **`s.off('upload')`** would stop the filtering for the rest of the session.
- The **`log_format`** records the address, status, bytes from the client and back end, as in [[stream-tcp-and-udp]].

Why the route is in a `js_var` and not a variable in the module: a session's context can be reused by a later session under QuickJS, as in http ([the first lesson](njs-and-quickjs)), and the variable is the session's own.

```console runnable
$ i=0; until ss -Hltn 'sport = :8093' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; printf 'hello\n' | nc -q 1 -w 5 127.0.0.1 8092
tcp1: hello
$ printf 'to:tcp2 hello\n' | nc -q 1 -w 5 127.0.0.1 8092
tcp2: to:tcp2 hello
$ printf 'hello\n' | nc -s 127.0.0.2 -q 1 -w 5 127.0.0.1 8092 | wc -c
0
$ tail -n 3 /var/log/nginx/stream.log
127.0.0.1 [17/Nov/2026:10:00:00 +0000] 200 6 "127.0.0.1:9101"
127.0.0.1 [17/Nov/2026:10:00:00 +0000] 200 14 "127.0.0.1:9102"
127.0.0.2 [17/Nov/2026:10:00:01 +0000] 403 0 "-"
$ printf 'hello\n' | nc -q 1 -w 5 127.0.0.1 8093
tcp1: HELLO
```

- A plain line went to tcp1, the default of `$tcp_backend`.
- A line starting with `to:tcp2` went to tcp2, which echoed it whole: preread looked without taking anything away.
- From 127.0.0.2 (`nc -s` picks the source address; every 127.x address is on the loopback interface), nothing came back, `wc -c` counted 0 bytes, and the log says 403 with 0 bytes received and no back end: `js_access` refused before the session read anything.
- Through 8093, tcp1 received `HELLO`: the filter changed the bytes on their way up.

<!-- capture: tcp1 hello, tcp2 to:tcp2 hello, 0 bytes, the three log lines with 200/200/403, tcp1: HELLO -->

A filter sees pieces, like an http body filter: a TCP read gives whatever arrived, and a pattern can straddle two reads. `s.on('upstream', ...)` and `s.on('downstream', ...)` (0.5.0) are the same events with the data as a Buffer instead of a string, for binary protocols; `s.sendUpstream()` and `s.sendDownstream()` (0.7.8) send in a named direction from any callback. Other session properties: `s.status`, `s.variables` and `s.rawVariables`, and `s.log()`, `s.warn()` and `s.error()`.

The rules on waiting differ from http, per the integration page: in stream, `js_access` and `js_preread` may use asynchronous calls **only inside `s.on()` callbacks**, and `js_filter` and `js_set` not at all. A preread that must ask a service would `await ngx.fetch(...)` inside its upload callback and call `s.done()` when the answer is in.

### The other stream directives

The rest of the stream njs directives mirror http's:

| Directive | Context | Note |
| --- | --- | --- |
| `js_engine njs \| qjs` | stream, server | njs by default; the njs engine is deprecated since 1.0.0 |
| `js_path path` | stream, server | where imports are found |
| `js_import module.js \| name from module.js` | stream, server | one namespace per module |
| `js_set $variable module.function [nocache]` | stream, server | synchronous, lazy |
| `js_var $variable [value]` | stream, server | writable from njs |
| `js_shared_dict_zone zone=name:size ...` | stream | shared dictionaries for stream code; stream and http zones are separate |
| `js_periodic module.function [interval=time] ...` | server | timers, as in http |
| `js_context_reuse number` | stream, server | QuickJS context pool, 128 by default |
| `js_preload_object name.json` | stream, server | njs engine only |
| `js_fetch_trusted_certificate`, `js_fetch_verify`, `js_fetch_protocols`, `js_fetch_ciphers`, `js_fetch_timeout`, `js_fetch_buffer_size`, `js_fetch_max_response_buffer_size`, `js_fetch_verify_depth`, `js_fetch_proxy`, `js_fetch_keepalive`, `js_fetch_keepalive_requests`, `js_fetch_keepalive_time`, `js_fetch_keepalive_timeout` | stream, server | fetch from stream code, same defaults as http |
| `js_load_stream_native_module path [as name]` | main | 0.9.5, QuickJS only, C libraries |
| `js_include file` | stream | removed in 0.7.1; use `js_import` |

## The njs command-line tool

The `njs` binary from the package runs JavaScript outside nginx. The [CLI page](https://nginx.org/en/docs/njs/cli.html) says that "nginx objects (HTTP and Stream) are not available in the utility". Its usage line, from the tool's help text (`njs -h`), is `njs [options] [-c string | script.js | -] [script args]`:

```console runnable
$ njs -v
1.0.2
$ njs -c 'console.log(njs.engine)'
njs
$ njs -n QuickJS -c 'console.log(njs.engine, 2 ** 10, JSON.stringify([1, 2, 3].map((x) => x * 2)))'
QuickJS 1024 [2,4,6]
```

- **`-c string`** runs the string as a script.
- **`-n njs|QuickJS`** chooses the engine, also settable with the environment variable `NJS_ENGINE`. The CLI's default is the **njs** engine, as the first `console.log` shows, while every configuration in this module uses QuickJS. Pass `-n QuickJS` every time, or a test may pass on one engine and fail on the other. <!-- capture: njs -c prints njs; with -n QuickJS, QuickJS 1024 [2,4,6] -->
- **`-m`** loads the script as an ES module, so it may `import`; **`-p path`** adds a directory where imports are looked for (also `NJS_PATH`). Imports are found first next to the script, then in the `-p` paths.
- **`-q`** suppresses the interactive introduction (the CLI page's example is `echo "2**3" | njs -q`, which prints 8), **`-s`** turns on sandbox mode, **`-t script|module`** sets the source type, **`-r`** ignores unhandled promise rejections, **`-e code`** sets the exit status used on failure (1 by default, also `NJS_EXIT_CODE`), and **`-a`** and **`-d`** print the syntax tree and the disassembled code, for the curious.
- `njs` with no script opens an interactive shell: type expressions, see values, leave with Ctrl-D.

What the tool has: the language, `console.log`, `console.error` and friends, `print`, built-in modules such as `crypto`, `fs`, `querystring` and `Buffer`, and `setTimeout` with a zero delay. What it does not have: anything from nginx. There is no `r`, no `s`, and no `ngx` object, so no `ngx.fetch` and no `ngx.shared`. When a script throws, the tool prints `Thrown:` and the error with its stack on stderr, and **exits with status 1**. That exit status is all a test runner needs.

## Testing njs code

Code that lives in nginx is hard to test in nginx: each run needs a reload and requests. The way out is to keep the logic in plain functions that take values and return values, and to keep the nginx part thin. The A/B module of [the third lesson](variables-access-and-subrequests) is already built that way: `pick(uid, override)` knows nothing about nginx; `variant(r)` only reads from `r` and calls `pick`. Put it in your lab folder, with a test next to it:

```sh runnable
mkdir -p ~/lab/njs
cat > ~/lab/njs/ab.js <<'EOF'
function pick(uid, override) {
    if (override === 'a' || override === 'b') {
        return override;
    }
    if (typeof uid === 'string' && uid.length > 0) {
        let h = 0;
        for (const ch of uid) {
            h = (h * 31 + ch.charCodeAt(0)) % 1000;
        }
        return h < 500 ? 'a' : 'b';
    }
    return 'a';
}

function variant(r) {
    const v = pick(r.variables.cookie_uid, r.headersIn['X-Variant']);
    r.warn(`variant ${v}`);
    return v;
}

export default { pick, variant };
EOF
cat > ~/lab/njs/ab.test.js <<'EOF'
import ab from 'ab.js';

let failed = 0;

function eq(name, got, want) {
    if (got === want) {
        console.log(`ok   ${name}`);
        return;
    }
    failed += 1;
    console.log(`FAIL ${name}: got ${JSON.stringify(got)}, want ${JSON.stringify(want)}`);
}

function fakeRequest(cookie, header) {
    return {
        variables: { cookie_uid: cookie },
        headersIn: { 'X-Variant': header },
        logs: [],
        warn(msg) {
            this.logs.push(msg);
        },
    };
}

eq('alice hashes to a', ab.pick('alice'), 'a');
eq('bob hashes to b', ab.pick('bob'), 'b');
eq('no cookie means a', ab.pick(undefined), 'a');
eq('the header wins', ab.pick('bob', 'a'), 'a');
eq('an unknown header is ignored', ab.pick('bob', 'c'), 'b');

const r = fakeRequest('bob');
eq('variant reads the cookie', ab.variant(r), 'b');
eq('variant logs its choice', r.logs[0], 'variant b');
eq('variant reads the header', ab.variant(fakeRequest('bob', 'a')), 'a');

if (failed > 0) {
    throw new Error(`${failed} failed`);
}
console.log('all passed');
EOF
```

- **`import ab from 'ab.js';`** finds `ab.js` next to the test, the first place the tool looks.
- **`eq(name, got, want)`** is the whole test framework: print `ok` or `FAIL` with both values, and count failures.
- **`fakeRequest`** is a **mock** of `r`: an object with just the properties `variant` uses, `variables`, `headersIn` and a `warn` that records its messages instead of logging them. Any nginx object can be faked this way, because njs code only ever uses it through properties and methods.
- **`throw`** at the end turns failures into an exit status of 1.

```console runnable
$ cd ~/lab/njs && njs -n QuickJS -m ab.test.js; echo "exit $?"
ok   alice hashes to a
ok   bob hashes to b
ok   no cookie means a
ok   the header wins
ok   an unknown header is ignored
ok   variant reads the cookie
ok   variant logs its choice
ok   variant reads the header
all passed
exit 0
```

Now break `pick` the way a hurried edit might, flipping the comparison, and run again:

```console runnable
$ sed -i 's/h < 500/h >= 500/' ~/lab/njs/ab.js; njs -n QuickJS -m ab.test.js; echo "exit $?"
FAIL alice hashes to a: got "b", want "a"
FAIL bob hashes to b: got "a", want "b"
ok   no cookie means a
ok   the header wins
FAIL an unknown header is ignored: got "a", want "b"
FAIL variant reads the cookie: got "a", want "b"
FAIL variant logs its choice: got "variant a", want "variant b"
ok   variant reads the header
Thrown:
Error: 5 failed
    at <eval> (ab.test.js:37)
exit 1
```

Five failures, each naming what it got, then the thrown error on stderr and exit status 1. In a CI job ([[config-management-and-testing]]), that status fails the build before a broken split reaches nginx. Put the line back with `sed -i 's/h >= 500/h < 500/' ~/lab/njs/ab.js`. <!-- capture: the passing run with exit 0; the failing run's FAIL lines, Thrown:, and exit 1; the stack line's exact form -->

The unit tests cover the logic. Two more layers catch what they cannot:

- **`nginx -t`** compiles every imported module, so a syntax error or a missing import fails before a reload (the first lesson).
- **A smoke test against a real nginx**: reload a test instance, send requests with `curl`, and compare status codes, headers and bodies, as the graded checks in this course do. Only this layer tests the configuration around the code (`js_set` in the right server, `js_var` declared, `proxy_pass` to the right group) and the parts the CLI lacks, such as `ngx.fetch` and shared dictionaries. A private nginx on a port of its own ([[installing-and-running]]) keeps it away from the real one.

For editor support, the package's TypeScript definitions describe `r`, `s` and `ngx` (the first lesson), so an editor can flag `r.headerIn` before any test runs.

## Debugging

What helps, in the order to try it:

- **The error log at the right level.** Exceptions are logged at `error` with `js call exception` (or `js exception` on the njs engine), the message and the stack. `error_log /var/log/nginx/error.log info;` in the server you are debugging shows `r.log` lines too ([the second lesson](the-request-object)).
- **Breadcrumbs.** `r.warn(JSON.stringify(value))` prints any value at the stock level. There is no `njs.dump()` under QuickJS.
- **Small reproductions in the CLI.** Copy the failing logic into a test and feed it the input from the log.
- **The debug log.** `nginx-debug` with `error_log ... debug;` logs njs internals with nginx's own ([[logging]]); rarely needed for script bugs.

## When not to use njs

njs is good glue. It is a poor home for:

- **Anything nginx already does in configuration**: `map`, `split_clients`, `auth_request`, `sub_filter`, `proxy_cookie_flags`, `limit_req`, `proxy_cache`. C is faster and has no bugs of yours in it.
- **Heavy computation**: it runs on the worker's only thread and stalls every connection of that worker.
- **Large bodies**: body filters copy every byte through JavaScript.
- **Application logic**: an application belongs behind `proxy_pass`, where it can be deployed, scaled and debugged on its own. A proxy that holds business rules is a second application with fewer tools.
- **Libraries from npm**: only bundled, transpiled code runs, with no Node APIs.
- **Code you cannot test**: if the logic cannot be pulled into plain functions, it is probably doing too much in the proxy.

## How others do it

Every proxy needs a way out for logic its configuration cannot express, and there are four shapes of it: a script interpreter inside the proxy's workers, WebAssembly in a sandbox, an external process the proxy calls per request, and plugins compiled into the binary.

| | Language | Where it runs | Waits without blocking | Hooks |
| --- | --- | --- | --- | --- |
| **nginx (njs)** | JavaScript, ES2023 on QuickJS | in the worker | `ngx.fetch`, `r.subrequest` | content, access, variables, header and body filters, timers; stream access, preread, filter |
| **OpenResty** | Lua on LuaJIT | in the worker | cosockets (TCP, UDP, HTTP through libraries) | every phase: init, rewrite, access, content, filters, log, balancer, TLS certificate |
| **Angie** | njs; its own Wasm and Perl modules | in the worker | as njs | as njs, plus Wasm modules |
| **Apache httpd** | Lua (mod_lua) | in the server process | no | translate name, access check, handler, fixups, output filter |
| **HAProxy** | Lua; SPOE agents | Lua in the process; SPOE agents outside | `core.tcp`, `core.httpclient` | actions, services, fetches, converters, tasks |
| **Envoy** | Lua; Wasm (proxy-wasm); ext_proc | Lua and Wasm in the worker thread; ext_proc outside | `httpCall` from Lua | request and response of each HTTP filter |
| **Caddy** | Go | compiled into the binary | Go itself | any module type |
| **Traefik** | Go interpreted by Yaegi; Wasm | in the process | Go itself | middlewares and providers |

**OpenResty.** OpenResty is nginx with [lua-nginx-module](https://github.com/openresty/lua-nginx-module) and a set of Lua libraries built in. It runs Lua on LuaJIT 2.1 (standard PUC-Rio Lua "is not supported anymore" since v0.10.16), with a directive for nearly every phase: `init_by_lua_block`, `init_worker_by_lua_block`, `rewrite_by_lua_block`, `access_by_lua_block`, `content_by_lua_block`, header and body filters, `log_by_lua_block`, `balancer_by_lua_block` and `ssl_certificate_by_lua_block`. Its **cosockets** are "100% non-blocking" TCP and UDP sockets, which libraries use to talk to Redis, MySQL, PostgreSQL and HTTP services from inside a request, and `ngx.shared.DICT` is its shared dictionary, older than njs's. It has been in production since long before njs, with a much larger ecosystem (the `lua-resty-*` libraries, Kong and APISIX are built on it). The README calls building the module into a stock nginx "discouraged" and recommends OpenResty's own releases, so in practice you run OpenResty instead of nginx.org's nginx. Compared with njs, it reaches more phases (rewrite, log, balancer, TLS) and has more libraries; njs has the more familiar language, ships with nginx.org's packages, and is maintained by the nginx team.

**Angie.** Angie, the nginx fork from former nginx developers, packages njs as `angie-module-njs` for http and stream, so njs code moves over unchanged. It also has modules of its own for WebAssembly (`angie-module-wasm`, `angie-module-wamr`, `angie-module-wasmtime`) and Perl ([its package list](https://en.angie.software/angie/docs/installation/oss_packages/)).

**Apache httpd.** [mod_lua](https://httpd.apache.org/docs/2.4/mod/mod_lua.html) embeds Lua with hooks into request processing: `LuaHookTranslateName` (map a URL to a file), `LuaHookAccessChecker`, `LuaHookFixups`, `LuaMapHandler` (a Lua handler for URLs matching a pattern), `LuaOutputFilter` (2.4.5) and `LuaScope` for how long a Lua state lives. Its status is "Extension", and the docs warn against using it on a server shared with untrusted users, since a script can do anything the server can.

**HAProxy.** HAProxy embeds Lua, loaded with `lua-load` (one state) or `lua-load-per-thread`. The [Lua API](https://www.arpalert.org/src/haproxy-lua-api/3.2/index.html) registers code as `core.register_action` (a step in `http-request` or `tcp-request` rules), `core.register_service` (an applet that answers TCP or HTTP itself, like `js_content`), `core.register_fetches` and `core.register_converters` (new sample fetches and converters, like `js_set`), and `core.register_task` (background work, like `js_periodic`); `core.tcp` and `core.httpclient` make outbound calls. For work outside the process there is [SPOE](https://github.com/haproxy/haproxy/blob/master/doc/SPOE.txt), the Stream Processing Offload Engine, since 1.7: HAProxy sends chosen data about a stream to external agents (Stream Processing Offload Agents, SPOAs) over "an in-house binary protocol", SPOP, and acts on the variables they set. Its document motivates it with single sign-on, whose LDAP libraries block, and walks through an IP reputation service. SPOE is the nearest thing to nginx's `auth_request`, generalised.

**Envoy.** Envoy has three. The [Lua filter](https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/lua_filter) runs LuaJIT scripts with `envoy_on_request` and `envoy_on_response`, one Lua state per worker thread, and coroutines so that `httpCall` to another cluster does not block; its docs say: "Do not perform blocking operations". The [Wasm filter](https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/wasm_filter) runs WebAssembly modules written against the proxy-wasm ABI, in Rust, Go, C++ or AssemblyScript, and is documented as "experimental and is currently under active development". [ext_proc](https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/ext_proc_filter) streams each request's headers, body and trailers over a bidirectional gRPC stream to an external processor you write in any language, which can change any of them: the most flexible and the most expensive per request.

**Caddy.** Caddy has no run-time scripting. Everything is a Go module registered with `caddy.RegisterModule`, and [extending it](https://caddyserver.com/docs/extending-caddy) means building a new binary with `xcaddy build --with <module>`. It is how nginx C modules work ([[modules-and-building-from-source]]), in a safer language and with a much simpler build.

**Traefik.** Traefik [plugins](https://doc.traefik.io/traefik/extend/extend-traefik/) are Go source interpreted by Yaegi, "executed on the fly" with no rebuild, or WebAssembly modules through http-wasm (middlewares only). Yaegi plugins may be middlewares or providers. They are declared in the static configuration and fetched from the [plugin catalog](https://plugins.traefik.io/) at start-up.

**NGINX Plus** runs the same njs, as a module from F5's repository, and adds directives that remove the need for some scripts: `auth_jwt` and OIDC ([[access-control-and-auth]]), `keyval` ([the previous lesson](fetch-shared-dicts-and-timers)), active health checks ([[health-failover-and-affinity]]).

**CDNs: code at the edge.** The CDNs run your code in their own points of presence, before traffic reaches your nginx. [Cloudflare Workers](https://developers.cloudflare.com/workers/) run JavaScript and TypeScript, and Python and Rust, on Cloudflare's network. [Fastly Compute](https://www.fastly.com/documentation/guides/compute/getting-started-with-compute/) compiles your code to WebAssembly and runs it on Wasmtime, with SDKs for Rust, JavaScript, Go and C++, by default in a fresh sandbox for each request. Amazon CloudFront has two kinds, which [its comparison page](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/edge-functions-choosing.html) sets side by side:

| | CloudFront Functions | Lambda@Edge |
| --- | --- | --- |
| Language | JavaScript (ECMAScript 5.1 compliant) | Node.js and Python |
| Events | viewer request and viewer response | viewer and origin, request and response |
| Run time | under a millisecond | up to 30 seconds |
| Memory | 2 MB | 128 MB on viewer events, up to 10 GB on origin events |
| Code size | 10 KB | 50 MB |
| Network access, request body | no | yes |

CloudFront Functions is the closest in spirit to `js_set` and header filters: small, synchronous, no network. Lambda@Edge is closer to `js_content` with `ngx.fetch`.

When you would pick each to program the proxy:

- **nginx with njs**, when nginx.org's nginx is what you run and the logic is glue: a variable, an access check, a header, a small aggregation, in a language most teams read.
- **OpenResty**, when the proxy really is the platform: logic in the rewrite, balancer or TLS phases, outbound calls to databases, or a Lua ecosystem such as Kong or APISIX.
- **Angie**, when you want nginx's model with njs and WebAssembly modules from one vendor.
- **Apache httpd with mod_lua**, when Apache is already the server and a handler or access hook in Lua saves a module in C.
- **HAProxy**, Lua for actions and small services at the load balancer, SPOE when the decision belongs in a separate, scalable service.
- **Envoy**, Lua for small changes, Wasm for portable compiled filters, ext_proc for a service in any language that sees every request.
- **Caddy**, when a compiled Go module is acceptable and you want a typed, tested extension rather than a script.
- **Traefik**, when plugins should come from a catalog and load at start-up without a rebuild.
- **A CDN's edge functions**, when the logic should run before traffic reaches your network at all: redirects, header rewrites, A/B decisions, authentication at the edge.

## Practice

```quiz
id: sc-stream-engine
question: "`/etc/nginx/conf.d/00-njs.conf` has `js_engine qjs;`. Which engine does a `js_preread` handler in the `stream` block use, if stream sets none?"
options:
  - text: "njs: the stream block is a separate context and has its own js_engine, njs by default"
    correct: true
  - "qjs, inherited from http"
  - "qjs, the only engine in stream"
  - "None: nginx -t refuses the configuration"
explain: "Set `js_engine qjs;` and `js_path` inside `stream` as well."
```

```quiz
id: sc-preread
question: "A `js_preread` handler registers `s.on('upload', ...)` but never calls `s.done()`. What happens to a session?"
options:
  - text: "The preread phase waits for more data, up to `preread_timeout`, before the session goes on"
    correct: true
  - "The session goes on at once with the first bytes consumed"
  - "The session is refused with 403"
  - "nginx -t refuses the handler"
explain: "s.done() ends the phase; the data is not consumed by preread."
```

```quiz
id: sc-filter
question: "In a stream `js_filter`, the upload callback calls `s.send(data.toUpperCase(), flags)`. What reaches the back end?"
options:
  - text: "The upper-cased data only"
    correct: true
  - "The original data, then the upper-cased copy"
  - "The original data; s.send goes to the client"
  - "Nothing until s.done()"
explain: "In a filter, data handed to the callback is consumed; only what you send goes on. In upload callbacks, s.send goes toward the back end."
```

```quiz
id: sc-cli-engine
question: "Why do this lesson's tests run `njs -n QuickJS -m test.js` rather than `njs test.js`?"
options:
  - text: "The CLI defaults to the njs engine, and -m loads the file as a module so it can import"
    correct: true
  - "-n QuickJS makes the tests run faster"
  - "Without -m the tool does not print console.log"
  - "-n QuickJS gives the tests access to ngx.fetch"
explain: "Test on the engine nginx uses. The CLI has no ngx object on either engine."
```

```quiz
id: sc-exit
question: "What makes an njs CLI test run fail a CI job?"
options:
  - text: "An uncaught exception: the tool prints Thrown: and exits with status 1"
    correct: true
  - "Any console.log line starting with FAIL"
  - "Output on stderr"
  - "A non-empty return value from the script"
explain: "Collect failures and throw at the end, as ab.test.js does."
```

```quiz
id: sc-others-phases
question: "Which of these can run your code while choosing the upstream server for each request, the balancer step? Choose all that apply."
options:
  - text: "OpenResty with `balancer_by_lua_block`"
    correct: true
  - "njs with `js_set` in `proxy_pass`"
  - "Caddy with a run-time script"
  - "CloudFront Functions"
explain: "njs can choose an upstream group by name through a variable, but not run inside the balancer; Caddy has no run-time scripting; CloudFront Functions run at the edge before your proxy."
```

```quiz
id: sc-others-external
question: "Which mechanisms send request data to a separate service you write, rather than running your code inside the proxy? Choose all that apply."
options:
  - text: "HAProxy SPOE"
    correct: true
  - text: "Envoy ext_proc"
    correct: true
  - text: "nginx auth_request"
    correct: true
  - "OpenResty content_by_lua_block"
explain: "SPOE uses its own binary protocol, ext_proc gRPC, auth_request an HTTP subrequest."
```

```task
id: sc-gate-task
title: A TCP gate in njs
goal: |
  Write `/etc/nginx/stream.conf` (replacing what the lesson put there) with a stream server on `127.0.0.1:8094` that, all in njs from `/etc/nginx/njs/gate.js` on the QuickJS engine: refuses clients from 127.0.0.3 with `js_access`; sends sessions whose first bytes start with `to:tcp3` to tcp3 (127.0.0.1:9103) and all others to tcp1 (127.0.0.1:9101), decided in `js_preread`. The stream njs module must be loaded exactly once. The setup started the echo servers and included `stream.conf` in `nginx.conf`. Reload.
hints:
  - "`grep -q ... || sudo sed -i '1i load_module modules/ngx_stream_js_module.so;' /etc/nginx/nginx.conf`."
  - "Inside `stream`: `js_engine qjs;`, `js_path /etc/nginx/njs/;`, `js_import gate.js;` and `js_var $gate_backend 127.0.0.1:9101;`, then `proxy_pass $gate_backend;` in the server."
  - "In preread: `s.on('upload', (data, flags) => { ...; s.done(); });`."
  - "Test with `printf 'to:tcp3 hi\\n' | nc -q 1 -w 5 127.0.0.1 8094` and `nc -s 127.0.0.3 ...`."
setup: |
  nlab tcp 3 > /dev/null
  grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
  [ -f /etc/nginx/stream.conf ] || printf 'stream {\n}\n' | sudo tee /etc/nginx/stream.conf > /dev/null
  sudo mkdir -p /etc/nginx/njs
checks:
  - name: A plain session reaches tcp1
    run: printf 'hi\n' | nc -q 1 -w 5 127.0.0.1 8094 2>&1 | head -n 1
    expect: "tcp1: hi"
    within: 30
  - name: A session that starts with to:tcp3 reaches tcp3
    run: printf 'to:tcp3 hi\n' | nc -q 1 -w 5 127.0.0.1 8094 2>&1 | head -n 1
    expect: "tcp3: to:tcp3 hi"
  - name: 127.0.0.3 is refused
    run: |
      out=$(printf 'hi\n' | nc -s 127.0.0.3 -q 1 -w 5 127.0.0.1 8094 2>&1); [ -z "$out" ] && echo refused || echo "127.0.0.3 got: $out"
    expect: "refused"
  - name: 127.0.0.2 is still served
    run: printf 'hi\n' | nc -s 127.0.0.2 -q 1 -w 5 127.0.0.1 8094 2>&1 | head -n 1
    expect: "tcp1: hi"
  - name: The decisions are made by js_access and js_preread on QuickJS
    run: |
      f=/etc/nginx/stream.conf; grep -Eq '^[[:space:]]*js_access[[:space:]]' $f && grep -Eq '^[[:space:]]*js_preread[[:space:]]' $f && grep -Eq '^[[:space:]]*js_engine[[:space:]]+qjs;' $f && echo njs || echo "stream.conf lacks js_access, js_preread or js_engine qjs"
    expect: "njs"
  - name: The stream njs module is loaded once
    run: grep -c '^load_module modules/ngx_stream_js_module.so;$' /etc/nginx/nginx.conf
    expect: "1"
solution: |
  grep -q '^load_module modules/ngx_stream_js_module.so;$' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_stream_js_module.so;' /etc/nginx/nginx.conf
  sudo tee /etc/nginx/njs/gate.js > /dev/null <<'EOF'
  function access(s) {
      if (s.remoteAddress === '127.0.0.3') {
          s.deny();
          return;
      }
      s.allow();
  }

  function route(s) {
      s.on('upload', (data, flags) => {
          if (data.startsWith('to:tcp3')) {
              s.variables.gate_backend = '127.0.0.1:9103';
          }
          s.done();
      });
  }

  export default { access, route };
  EOF
  sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
  stream {
      js_engine qjs;
      js_path /etc/nginx/njs/;
      js_import gate.js;
      js_var $gate_backend 127.0.0.1:9101;

      server {
          listen 127.0.0.1:8094;
          js_access gate.access;
          js_preread gate.route;
          proxy_pass $gate_backend;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: sc-slug-task
title: A test that catches the bug
goal: |
  The setup wrote `/home/learner/lab/njs/slug.js`, whose `slug()` should turn a title into a URL slug: lower case, every run of characters other than `a-z` and `0-9` replaced by one `-`, and no `-` at either end (`'  njs  in nginx '` becomes `njs-in-nginx`). It has a bug. Write `/home/learner/lab/njs/slug.test.js`, which imports `slug.js`, checks at least `'Hello, World'`, `'  njs  in nginx '` and `'A--B'`, prints `all passed` as its last line when every check passes, and throws when one fails, so that `njs -n QuickJS -m slug.test.js` exits 1 on the buggy file. Then fix `slug.js` until the test passes.
hints:
  - "Run it with `cd ~/lab/njs && njs -n QuickJS -m slug.test.js; echo \"exit $?\"`."
  - "The lesson's `ab.test.js` is a model: an `eq()` that counts failures and a `throw` at the end."
  - "The bug is at the ends: `.replace(/^-+|-+$/g, '')` after the main replacement trims them."
setup: |
  mkdir -p /home/learner/lab/njs
  cat > /home/learner/lab/njs/slug.js <<'EOF'
  function slug(s) {
      return s.toLowerCase().replace(/[^a-z0-9]+/g, '-');
  }

  export default { slug };
  EOF
checks:
  - name: Your test passes on your slug.js
    run: cd /home/learner/lab/njs && njs -n QuickJS -m slug.test.js 2>&1 | tail -n 1
    expect: "all passed"
    within: 10
  - name: slug.js is fixed
    run: |
      t=$(mktemp -d)
      cat > $t/check.js <<'EOF'
      import slug from 'slug.js';
      console.log([slug.slug('Hello, World'), slug.slug('  njs  in nginx '), slug.slug('A--B'), slug.slug('-x-')].join(' '));
      EOF
      njs -n QuickJS -m -p /home/learner/lab/njs $t/check.js 2>&1; rm -rf $t
    expect: "hello-world njs-in-nginx a-b x"
  - name: Your test fails on the buggy slug.js
    run: |
      t=$(mktemp -d); cp /home/learner/lab/njs/slug.test.js $t/ 2>/dev/null
      cat > $t/slug.js <<'EOF'
      function slug(s) {
          return s.toLowerCase().replace(/[^a-z0-9]+/g, '-');
      }

      export default { slug };
      EOF
      (cd $t && njs -n QuickJS -m slug.test.js > /dev/null 2>&1); code=$?; rm -rf $t
      if [ "$code" -eq 1 ]; then echo "catches the bug"; else echo "exit $code on the buggy slug.js"; fi
    expect: "catches the bug"
solution: |
  cat > ~/lab/njs/slug.test.js <<'EOF'
  import slug from 'slug.js';

  let failed = 0;

  function eq(name, got, want) {
      if (got === want) {
          console.log(`ok   ${name}`);
          return;
      }
      failed += 1;
      console.log(`FAIL ${name}: got ${JSON.stringify(got)}, want ${JSON.stringify(want)}`);
  }

  eq('comma and space', slug.slug('Hello, World'), 'hello-world');
  eq('spaces at the ends', slug.slug('  njs  in nginx '), 'njs-in-nginx');
  eq('repeated dashes', slug.slug('A--B'), 'a-b');

  if (failed > 0) {
      throw new Error(`${failed} failed`);
  }
  console.log('all passed');
  EOF
  cat > ~/lab/njs/slug.js <<'EOF'
  function slug(s) {
      return s.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '');
  }

  export default { slug };
  EOF
  cd ~/lab/njs && njs -n QuickJS -m slug.test.js
```
