---
id: caddy-the-model
title: "One binary, modules and goroutines"
summary: "Caddy is a web server and reverse proxy written in Go: one static binary, a small core, and modules compiled into it, where nginx has a C core, dynamic modules and a master with worker processes. Look at the binary and the modules it carries, see how a plugin gets in with xcaddy, compare Caddy's goroutines in one process with nginx's workers and what Go's memory safety buys and costs, then run a first Caddyfile on the lab port, read Caddy's JSON log, and find that the running configuration lives in memory behind an admin API on localhost:2019."
minutes: 30
objectives:
  - "Say what Caddy is made of: a single static Go binary, a core and modules, and how plugins get in with xcaddy"
  - "Contrast Caddy's goroutines in one process with nginx's master and worker processes, and say what memory safety buys and costs"
  - "Run a Caddyfile on the lab port with nlab start caddy, serve files with root and file_server, and read the JSON log"
  - "Read the running configuration from the admin API on localhost:2019 and find its autosaved copy"
sources:
  - title: "Caddy: README"
    url: https://github.com/caddyserver/caddy
  - title: "Caddy: Architecture"
    url: https://caddyserver.com/docs/architecture
  - title: "Caddy: Command line"
    url: https://caddyserver.com/docs/command-line
  - title: "Caddy: Build from source (xcaddy)"
    url: https://caddyserver.com/docs/build
  - title: "Caddy: Conventions (data and config directories)"
    url: https://caddyserver.com/docs/conventions
  - title: "Caddy: API"
    url: https://caddyserver.com/docs/api
  - title: "Caddy: Caddyfile concepts (addresses)"
    url: https://caddyserver.com/docs/caddyfile/concepts
  - title: "Caddy: root"
    url: https://caddyserver.com/docs/caddyfile/directives/root
  - title: "Caddy: file_server"
    url: https://caddyserver.com/docs/caddyfile/directives/file_server
  - title: "Caddy: log"
    url: https://caddyserver.com/docs/caddyfile/directives/log
  - title: "Go 1.25 release notes (container-aware GOMAXPROCS)"
    url: https://go.dev/doc/go1.25
---

## The server in this module

[Caddy](https://github.com/caddyserver/caddy) is a web server and reverse proxy, open source under the Apache 2.0 licence, best known for getting and renewing HTTPS certificates without being asked. Its README lists what sets it apart from nginx, and this module tests three of those claims one by one: automatic HTTPS by default, a configuration you change at run time through a JSON API, and a server "written in Go, a language with higher memory safety guarantees than other servers".

The lab has the release binary of Caddy 2.11.9 from the add-on `nginx-compare`, which Apache httpd ([[apache-httpd-compared]]) and HAProxy ([[haproxy-compared]]) also came from. As there, `nlab start caddy CONFIG` runs it as you, in the background, and waits until it listens on the lab port **8380**; `nlab stop caddy` stops it; the reset at the start of every lesson stops it and deletes everything it stored. nginx keeps ports 80 and 443.

```console runnable
$ caddy version
v2.11.9 h1:Qx0yKx1C8x1QK8xp6mYjVd7aBqJx0P4b9R7sK1vZkzM=
$ ls -lh /usr/local/bin/caddy
-rwxr-xr-x 1 root root 41M Nov  5 14:02 /usr/local/bin/caddy
$ ldd /usr/local/bin/caddy
	not a dynamic executable
$ ldd /usr/sbin/nginx | awk '{print $1}'
linux-vdso.so.1
libcrypt.so.1
libpcre2-8.so.0
libssl.so.3
libcrypto.so.3
libz.so.1
libc.so.6
/lib64/ld-linux-x86-64.so.2
```
<!-- capture: the version line and its h1: hash, the binary's size and date, ldd's answer for caddy, and nginx's library list on this node's architecture (arm64 shows ld-linux-aarch64.so.1) -->

- **`caddy version`** prints the release, `v2.11.9`, and after it the checksum Go recorded for the module, which identifies the exact source the binary was built from.
- **`ls -lh`**: one file of a few tens of megabytes. That is all of Caddy: TLS, HTTP/1.1, HTTP/2 and HTTP/3, the ACME client, the certificate authority, the reverse proxy, the admin API. nginx's binary is a few megabytes, and the system's OpenSSL, PCRE2 and zlib do part of its work.
- **`ldd`** lists the shared libraries a program loads. For Caddy it says **`not a dynamic executable`**: Go linked everything in, so it depends on "no external dependencies (not even libc)", in the README's words. Copying the file to another Linux machine of the same architecture is the whole installation. nginx loads libc, OpenSSL (`libssl`, `libcrypto`), PCRE2 for regular expressions, zlib for gzip, and `libcrypt` for `auth_basic`'s password hashes, so a security fix in OpenSSL reaches nginx through the system's package, while Caddy needs a new binary.

`caddy build-info` shows what went into the binary:

```console runnable
$ caddy build-info | head -n 3
go	go1.26.3
path	github.com/caddyserver/caddy/v2/cmd/caddy
mod	github.com/caddyserver/caddy/v2	v2.11.9	h1:Qx0yKx1C8x1QK8xp6mYjVd7aBqJx0P4b9R7sK1vZkzM=
```
<!-- capture: the Go release that built 2.11.9 (the GOMAXPROCS paragraph below assumes Go 1.25 or later) -->

The first line is the Go release the binary was built with; the rest of the output, cut here, lists every Go module compiled in, with its version, which is the list a security scanner wants.

## A core and its modules

The [architecture](https://caddyserver.com/docs/architecture) page divides Caddy into three parts: the **command** you run, the **core library** that loads, changes and stops configurations, and **modules**: "Modules do everything else." The HTTP server is a module (the `http` app), and so is every handler in it, every matcher, the TLS app, the ACME issuer, the log encoders and the storage that keeps certificates. Each has an ID in a dotted namespace: `http.handlers.reverse_proxy` is the reverse proxy, a module in the namespace `http.handlers`.

```console runnable
$ caddy list-modules | grep '^http\.handlers\.'
http.handlers.acme_server
http.handlers.authentication
http.handlers.copy_response
http.handlers.copy_response_headers
http.handlers.encode
http.handlers.error
http.handlers.file_server
http.handlers.headers
http.handlers.intercept
http.handlers.invoke
http.handlers.log_append
http.handlers.map
http.handlers.metrics
http.handlers.push
http.handlers.request_body
http.handlers.reverse_proxy
http.handlers.rewrite
http.handlers.static_response
http.handlers.subroute
http.handlers.templates
http.handlers.tracing
http.handlers.vars
$ caddy list-modules | tail -n 5

  Standard modules: 128

  Non-standard modules: 0

  Unknown modules: 0
```
<!-- capture: the handler list and the three counts as 2.11.9 prints them -->

- **`caddy list-modules`** prints every module ID in the binary, then counts them. **Standard modules** come with Caddy's own source; **non-standard** ones are plugins someone compiled in; **unknown** ones could not be told apart. This binary has no plugins.
- The handlers are what a site does with a request. Some names differ from the Caddyfile words you will write: `respond` and `redir` both become `static_response`, and `header` becomes `headers`. [The JSON lesson](json-config-and-admin-api) uses these names directly.

Every module goes through the same life: it is **loaded** from its JSON, **provisioned** (set up) and **validated**, then **used**, and finally **cleaned up** when a newer configuration replaces it. A configuration change runs the first two steps for the new modules while the old ones still serve, and the old ones are cleaned up only once all the new ones succeeded: "For a brief period, two configs are operational at the same time." That is the next lessons' reload.

**Plugins are compiled in.** Caddy has no `load_module`: a module not in the binary means a new binary. The tool for it is [xcaddy](https://caddyserver.com/docs/build), which needs a Go toolchain and the internet, neither of which the lab has:

```sh
xcaddy build v2.11.9 --with github.com/caddyserver/cache-handler
```

- **`xcaddy build v2.11.9`** fetches that Caddy release and builds it, stamping in its version information.
- **`--with MODULE[@VERSION]`** adds a plugin's Go module; repeat it for each. Here, the HTTP cache this module's [fifth lesson](reverse-proxy-in-caddy) finds missing.

The [download page](https://caddyserver.com/download) builds the same thing on Caddy's server and hands you the binary, and `caddy add-package MODULE`, marked experimental, swaps the running binary for such a download. nginx sits at the other end: dynamic modules are `.so` files loaded at start, but each must be built against the same nginx version and build options ([[modules-and-building-from-source]]). Neither is plug-and-play; Caddy's way is one rebuild of one file.

## Goroutines, not worker processes

nginx is a master process and worker processes, each worker a single thread running an event loop over thousands of connections, one worker per CPU with `worker_processes auto` ([[performance-tuning]]). Caddy is one process. Go's runtime runs every connection, and every HTTP/2 stream, in a **goroutine**, a function with its own small, growable stack, and schedules all of them over a pool of operating-system threads, about one per CPU it may use (`GOMAXPROCS`). Blocking code inside a goroutine, a slow disk read for example, parks that goroutine and the thread runs another; in nginx, a blocking call stalls every connection of that worker, which is why nginx has thread pools for `aio threads`.

Start a first site and compare the two side by side:

```sh runnable
mkdir -p ~/lab/site
echo 'Hello from Caddy' > ~/lab/site/index.html
tee ~/lab/Caddyfile > /dev/null <<'EOF'
:8380 {
    root * /home/learner/lab/site
    file_server
}
EOF
```

- **`:8380`** is the site's **address**: port 8380, any host name, plain HTTP. The [address table](https://caddyserver.com/docs/caddyfile/concepts) reads `:8080` as "HTTP on a non-standard port, with no Host matcher". A host name in the address would turn on automatic HTTPS, [the next lesson](automatic-https).
- **`{ ... }`** holds the site's directives. Braces are optional for a file with a single site.
- **`root * /home/learner/lab/site`**: the folder files are served from. [`root`](https://caddyserver.com/docs/caddyfile/directives/root) only sets a variable, `{http.vars.root}`, and "does not automatically enable serving static files". The `*` is a matcher meaning every request; since 2.8.0 it may be left out, but before that a path starting with `/` was read as a matcher, so you see it in most examples.
- **`file_server`**: serve the file the path names under the root, with `index.html` (then `index.txt`) for a folder, and 404 for a missing file.
- The file is indented with spaces, not tabs. That matters to Caddy only as a warning in its log, shortly.

```console runnable
$ nlab start caddy ~/lab/Caddyfile
caddy runs /home/learner/lab/Caddyfile, listening on 2019 8380
$ curl -sS -m 10 -i http://127.0.0.1:8380/
HTTP/1.1 200 OK
Accept-Ranges: bytes
Content-Length: 17
Content-Type: text/html; charset=utf-8
Etag: "dn2xmjf3n0vah"
Last-Modified: Wed, 18 Nov 2026 09:12:04 GMT
Server: Caddy
Vary: Accept-Encoding
Date: Wed, 18 Nov 2026 09:12:06 GMT

Hello from Caddy
```
<!-- capture: the ports nlab lists (2019 is the admin API), the headers in Caddy's order, and whether Vary appears without encode -->

**`nlab start caddy`** ran `caddy run --config /home/learner/lab/Caddyfile --adapter caddyfile`, and reported the ports the new process listens on: **8380** for the site, and **2019**, which no line of the file asked for: the admin API, below. The response:

- **`Server: Caddy`**, with no version, where nginx says `nginx/1.31.8` until `server_tokens off`.
- **`Etag`** and **`Last-Modified`** let a client revalidate a cached copy, as nginx's `etag` and `if_modified_since` do. Go writes header names in its canonical form, so `ETag` comes out as `Etag`; HTTP header names are case-insensitive, so clients do not care.
- **`Accept-Ranges: bytes`**: ranges are served, as in nginx.

Now the processes:

```console runnable
$ ps -o pid,ppid,nlwp,rss,args -C nginx
    PID    PPID NLWP   RSS COMMAND
     41       1    1  2816 nginx: master process /usr/sbin/nginx
     42      41    1  4480 nginx: worker process
     43      41    1  4480 nginx: worker process
$ ps -o pid,ppid,nlwp,rss,args -C caddy
    PID    PPID NLWP   RSS COMMAND
    612       1   11 41216 caddy run --config /home/learner/lab/Caddyfile --adapter caddyfile
```
<!-- capture: nginx's worker count is the host's CPU count; Caddy's thread count and RSS; never assert them -->

- **`-C NAME`** selects processes by command name; **`NLWP`** is the number of threads in each ("light-weight processes"); **`RSS`** is the memory resident in RAM, in KiB.
- nginx: one master and one single-threaded worker per CPU of the **host** (`worker_processes auto` counts the CPUs the machine has, not the node's CPU quota). The workers are separate processes: a crash in one (a segfault in a third-party module, say) kills only that worker, and the master starts another.
- Caddy: one process with several threads. Its memory is several times nginx's at rest: the Go runtime, its garbage collector and a much larger program. Since [Go 1.25](https://go.dev/doc/go1.25), the runtime sets `GOMAXPROCS` from the container's CPU limit: "If the CPU bandwidth limit is lower than the number of logical CPUs available, GOMAXPROCS will default to the lower limit." So Caddy sizes itself to the node's quota, where nginx's `auto` sees the host.

**What memory safety buys.** Go checks every array and slice access against its bounds and frees memory through its garbage collector, so a bug that would overwrite memory in C, an off-by-one in a parser or a use after free, stops with a panic instead, and Go's HTTP server recovers a panic in one request's goroutine and closes that connection while the rest go on. nginx is C, and its [security advisories](https://nginx.org/en/security_advisories.html) include memory bugs such as the 2021 resolver one (CVE-2021-23017), a one-byte overwrite triggered by a DNS answer. nginx's record is good for a C program of its age, but a whole class of mistakes cannot happen in Caddy's own code. **What it costs:** memory, as you just saw, garbage-collection work proportional to how much a busy server allocates, and less control over exactly when that work happens. The last lesson measures both servers briefly.

## Caddy's log

Caddy logs JSON lines to stderr, which `nlab` sends to `/var/lib/nlab/log/caddy.log`. With `jq`, each line's level, logger and message:

```console runnable
$ jq -rR 'fromjson? | [.level, (.logger // "-"), .msg] | @tsv' /var/lib/nlab/log/caddy.log
info	-	using config from file
info	-	adapted config to JSON
warn	caddyfile	Caddyfile input is not formatted; run 'caddy fmt --overwrite' to fix inconsistencies
info	admin	admin endpoint started
warn	http	HTTP/2 skipped because it requires TLS
warn	http	HTTP/3 skipped because it requires TLS
info	http.log	server running
info	-	autosaved config (load with --resume flag)
info	-	serving initial configuration
info	tls.cache.maintenance	started background certificate maintenance
info	tls	cleaning storage unit
info	tls	finished cleaning storage units
```
<!-- capture: the lines and loggers 2.11.9 writes for this file, in order -->

- **`-R`** reads each line as a string, and **`fromjson?`** parses it as JSON, skipping any line that is not, so a stray plain-text line cannot stop `jq`. **`.logger // "-"`** prints `-` for lines without a logger. **`@tsv`** joins the fields with tabs.
- **`using config from file`**, **`adapted config to JSON`**: Caddy read the Caddyfile and turned it into JSON, its native format, before anything else. Caddy runs JSON only; the Caddyfile is a front end, an *adapter*.
- **`Caddyfile input is not formatted`**: the file is valid, but not in the layout `caddy fmt` writes, which indents with tabs. Lessons in this course type files with spaces, because a tab typed into a terminal triggers completion. [The Caddyfile lesson](the-caddyfile) runs `caddy fmt`.
- **`admin endpoint started`**: the API on `localhost:2019`.
- **`HTTP/2 skipped because it requires TLS`**, and the same for HTTP/3: Caddy enables HTTP/1.1, HTTP/2 and HTTP/3 by default, and the last two need TLS on this server. nginx needs `http2 on;` and a `quic` listener for them ([[http2-and-http3]]).
- **`autosaved config`**: a copy of the running JSON was written to disk, below.
- **`started background certificate maintenance`**, **`cleaning storage unit`**: the TLS app runs even with no certificates, and tidies old ones from storage at start.

Request logs are off until a site asks for them with the [`log`](https://caddyserver.com/docs/caddyfile/directives/log) directive; nginx writes `access.log` from the start.

## The configuration lives in memory

nginx's configuration is its files: the master parses them at start and at each reload, and nothing else can change what it runs. Caddy's configuration is a JSON document in memory, and the file you started it with is only where the first version came from. The [admin API](https://caddyserver.com/docs/api) shows the running one:

```console runnable
$ ss -Hltn '( sport = :2019 )'
LISTEN 0      4096       127.0.0.1:2019       0.0.0.0:*
$ curl -sS -m 10 localhost:2019/config/ | jq .
{
  "apps": {
    "http": {
      "servers": {
        "srv0": {
          "listen": [
            ":8380"
          ],
          "routes": [
            {
              "handle": [
                {
                  "handler": "vars",
                  "root": "/home/learner/lab/site"
                },
                {
                  "handler": "file_server",
                  "hide": [
                    "/home/learner/lab/Caddyfile"
                  ]
                }
              ]
            }
          ]
        }
      }
    }
  }
}
```
<!-- capture: the JSON the adapter made, especially the server name srv0 and the hide list -->

- **`ss -Hltn '( sport = :2019 )'`**: the listening TCP socket on port 2019, bound to **127.0.0.1** only. Any process on this machine can reach it; no other machine can.
- **`GET /config/`** returns the whole running configuration. Its shape is the subject of [the JSON lesson](json-config-and-admin-api); for now, read it as the adapter's translation: one server, named **`srv0`** because the Caddyfile gave it no name, listening on `:8380`, with one route whose handlers run in order. **`vars`** with `root` is the `root` directive; **`file_server`** is `file_server`, with a **`hide`** list holding the Caddyfile itself, which the adapter adds so the site never serves its own configuration.

The same JSON is on disk, in Caddy's configuration directory ([conventions](https://caddyserver.com/docs/conventions): `$HOME/.config/caddy` on Linux):

```console runnable
$ ls ~/.config/caddy/
autosave.json
$ cmp <(jq -S . ~/.config/caddy/autosave.json) <(curl -sS -m 10 localhost:2019/config/ | jq -S .) && echo same
same
```

**`cmp`** compares the two JSON documents, sorted by key with `jq -S`, and is silent when they are equal. Every change through the API is saved there, and `caddy run --resume` starts from that file instead of the one named by `--config`. Certificates and keys go elsewhere, to the data directory, `$HOME/.local/share/caddy`, which "must not be treated as a cache". The reset between lessons deletes both directories.

Stop it the lab's way, or Caddy's:

```console runnable
$ nlab stop caddy
stopped: caddy
```

`caddy stop` does the same through the API, `POST /stop` on `localhost:2019`, so it works only while the API is reachable. `caddy start` runs Caddy in the background; `nlab` uses `caddy run`, which stays in the foreground, the way a service manager runs it. For quick jobs, `caddy file-server --listen :8380 --root DIR` and `caddy reverse-proxy --from :8380 --to 127.0.0.1:8081` serve a folder or proxy a port with no file at all; both stay in the foreground until Ctrl-C.

```mistakes
- **Expecting `load_module` for a plugin.** Caddy's modules are compiled in; a plugin means a new binary from xcaddy or the download page.
- **Reading `nginx -T` habits into Caddy.** The file can differ from what runs: changes made through the API live in memory and in `autosave.json`, not in your Caddyfile.
- **Leaving out the `*` in `root * /path` on Caddy older than 2.8.0.** The path is then read as a path matcher.
- **Looking for access logs that were never turned on.** Caddy logs requests only for sites with a `log` directive.
- **Counting threads to size Caddy.** There is nothing to size: the Go runtime picks its threads from the CPUs it may use.
```

## Practice

```quiz
id: cm-plugin
question: "A team needs a Caddy module that is not in the standard build. What does it take?"
options:
  - "A load_module line in the Caddyfile and a restart"
  - text: "A new caddy binary with the module compiled in, from xcaddy build --with or the download page"
    correct: true
  - "Copying the module's .so file into /usr/lib/caddy"
  - "Enabling it through the admin API"
explain: "Caddy has no dynamic loading. caddy list-modules shows what a binary carries."
```

```quiz
id: cm-processes
question: "How does Caddy serve thousands of connections at once?"
options:
  - "A master process and one single-threaded worker process per CPU"
  - "One operating-system thread per connection"
  - text: "One process; each connection runs in a goroutine, and Go's runtime schedules the goroutines over a few threads"
    correct: true
  - "A pool of processes forked per request"
explain: "nginx's model is the first option. The goroutine's stack is small and grows as needed."
```

```quiz
id: cm-config-where
question: "Caddy was started from ~/lab/Caddyfile and later changed through its admin API. Where is the configuration it is running now? Choose all that apply."
options:
  - text: "In memory, returned by GET localhost:2019/config/"
    correct: true
  - text: "In ~/.config/caddy/autosave.json"
    correct: true
  - "In ~/lab/Caddyfile, which the API rewrites"
  - "In /etc/caddy/Caddyfile"
explain: "The API never edits your file. caddy run --resume starts from autosave.json."
```

```quiz
id: cm-fmt-warning
question: "Caddy logs `Caddyfile input is not formatted; run 'caddy fmt --overwrite' to fix inconsistencies`. What does it mean?"
options:
  - "The file has a syntax error and the old configuration stays"
  - text: "The file works, but its layout (indentation with spaces here) differs from what caddy fmt writes"
    correct: true
  - "The file must be converted to JSON first"
  - "A directive is unknown"
explain: "It is a warning at level warn; the site runs. caddy fmt indents with tabs."
```

```quiz
id: cm-safety
question: "What does Go's memory safety change for a bug that reads past the end of a buffer in Caddy's own code?"
options:
  - text: "The access is checked and panics instead of reading or overwriting other memory; Go's HTTP server recovers the panic and closes that one connection"
    correct: true
  - "Nothing; Go and C behave the same"
  - "The whole process exits, as a segfault would"
  - "The garbage collector repairs the buffer"
explain: "In C the same bug can leak or corrupt memory silently. The price is the garbage collector's memory and CPU."
```

```task
id: cm-browse
title: A folder Caddy lists
goal: |
  The setup made `/home/learner/lab/docs`, with `a.txt` and `b.txt` in it and no index file.

  Write `/home/learner/lab/Caddyfile` with a site on port **8380** that serves that folder and shows a **listing** of its files at `/`, and start Caddy with it the lab's way.
hints:
  - "The site address is `:8380`; `root * /home/learner/lab/docs` sets the folder."
  - "`file_server` takes a word that turns on listings for folders without an index file: `file_server browse`."
  - "`nlab start caddy ~/lab/Caddyfile` (re)starts Caddy with the file."
setup: |
  mkdir -p /home/learner/lab/docs
  echo 'first file' > /home/learner/lab/docs/a.txt
  echo 'second file' > /home/learner/lab/docs/b.txt
checks:
  - name: Caddy answers on 8380
    run: |
      curl -sS -m 10 -o /dev/null -D - http://127.0.0.1:8380/a.txt 2>&1 | tr -d '\r' | sed -n 's/^Server: //p'
    expect: Caddy
    within: 30
  - name: The listing at / names both files
    run: |
      for f in a.txt b.txt; do curl -sS -m 10 http://127.0.0.1:8380/ 2>&1 | grep -q "$f" && printf '%s ' "$f"; done
    expect: a.txt b.txt
    within: 30
  - name: The running file_server has browse on
    run: |
      curl -sS -m 10 localhost:2019/config/ 2>&1 | jq -c '[.. | objects | select(.handler? == "file_server") | has("browse")] | any' 2>&1
    expect: "true"
    within: 30
solution: |
  tee ~/lab/Caddyfile > /dev/null <<'EOF'
  :8380 {
      root * /home/learner/lab/docs
      file_server browse
  }
  EOF
  nlab start caddy ~/lab/Caddyfile
```
