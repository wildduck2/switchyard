---
id: static-and-dynamic-modules
title: "Static and dynamic modules"
summary: "Everything nginx does is done by a module. Most are compiled into the binary; others live in .so files that load_module adds when the configuration is read. Read the module types, the kinds of module configure knows, what nginx.org's package compiled in and what its module packages add, and how to find the module behind a directive when nginx -t calls it unknown."
minutes: 35
objectives:
  - "Say what a module is in nginx and name the module types the development guide lists"
  - "Tell a static module from a dynamic one, and say what nginx 1.9.11 added"
  - "Read configure's kinds of module: built by default (`--without-`), built on request (`--with-`), dynamic (`=dynamic`), and third-party (`--add-module`, `--add-dynamic-module`)"
  - "List what the lab's nginx compiled in, the module packages the lab installed, their `.so` files and the libraries they pull in"
  - "Find the module a directive belongs to, and read `unknown directive` as a typo, a module not loaded or not built, or an NGINX Plus directive"
sources:
  - title: "nginx: Building nginx from Sources"
    url: https://nginx.org/en/docs/configure.html
  - title: "nginx: Development guide"
    url: https://nginx.org/en/docs/dev/development_guide.html
  - title: "nginx: Core functionality (load_module)"
    url: https://nginx.org/en/docs/ngx_core_module.html
  - title: "nginx: Alphabetical index of directives"
    url: https://nginx.org/en/docs/dirindex.html
  - title: "nginx: CHANGES (1.9.11, dynamic modules)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx: Module ngx_http_image_filter_module"
    url: https://nginx.org/en/docs/http/ngx_http_image_filter_module.html
  - title: "pkg-oss: the image-filter module package (debian/Makefile.module-image-filter)"
    url: https://github.com/nginx/pkg-oss/blob/master/debian/Makefile.module-image-filter
  - title: "Ubuntu Server docs: How to use nginx modules"
    url: https://ubuntu.com/server/docs/how-to/web-services/use-nginx-modules/
resources:
  - title: "nginx documentation index (every module's page)"
    url: https://nginx.org/en/docs/
    kind: docs
    note: "The modules grouped by area: core, http, mail, stream, each page with its directives, their syntax, defaults and contexts."
  - title: "nginx/pkg-oss"
    url: https://github.com/nginx/pkg-oss
    kind: reference
    note: "The packaging nginx.org builds its Linux packages from, the base package and one Makefile per module package."
---

## Everything is a module

[[installing-and-running]] read `nginx -V`: the version, the compiler, the TLS library and the long `configure arguments` line. This module is about what that line decides, and what can be added after it.

nginx is a small core and a long list of modules. The core reads the configuration, runs the master and the workers, and manages memory, buffers and connections. Everything else is a module: the HTTP server, each HTTP feature (`proxy_pass`, `gzip`, `limit_req`, the static file handler), TCP and UDP proxying, mail proxying, even the event loops that wait on sockets. The [development guide](https://nginx.org/en/docs/dev/development_guide.html) lists five module types:

| Type | What modules of this type are | Examples |
| --- | --- | --- |
| `NGX_CORE_MODULE` | The top level; each owns a block or main-context directives | `ngx_core_module` (`worker_processes`, `pid`), `ngx_errlog_module`, `ngx_regex_module`, `ngx_openssl_module`, and `ngx_http_module`, `ngx_stream_module`, `ngx_mail_module`, `ngx_events_module`, which own the `http`, `stream`, `mail` and `events` blocks |
| `NGX_EVENT_MODULE` | Ways to wait for sockets | `ngx_epoll_module`, `ngx_poll_module` |
| `NGX_HTTP_MODULE` | Everything inside `http` | `ngx_http_core_module`, `ngx_http_proxy_module`, `ngx_http_gzip_filter_module` |
| `NGX_STREAM_MODULE` | Everything inside `stream` | `ngx_stream_proxy_module`, `ngx_stream_ssl_preread_module` |
| `NGX_MAIL_MODULE` | Everything inside `mail` | `ngx_mail_imap_module` |

Every directive belongs to a module, and the documentation is organised the same way: one page per module, such as `ngx_http_gzip_module`, with its directives. When nginx reads a directive, it asks each module in turn whether the name is one of its own. A name no module claims is an error. That is the whole story of `unknown directive`, which the end of this lesson comes back to.

## Static modules: compiled in

A **static** module is compiled into the nginx binary. It is chosen when nginx is built, by the `configure` script that the page [Building nginx from Sources](https://nginx.org/en/docs/configure.html) documents, and it is there every time that binary runs. Nothing in the configuration turns a static module on or off: its directives are simply available.

configure knows three kinds of module, and they are written differently:

| Kind | Default | How to change it | Examples from configure.html |
| --- | --- | --- | --- |
| **Built by default** | in | `--without-...` removes it | `--without-http_gzip_module`, `--without-http_rewrite_module`, `--without-http_proxy_module`, `--without-http_limit_req_module`, `--without-http-cache` |
| **Not built by default** | out | `--with-...` adds it | `--with-http_ssl_module`, `--with-http_v2_module`, `--with-http_stub_status_module`, `--with-http_realip_module`, `--with-stream`, `--with-mail` |
| **Third-party** | out | `--add-module=path` "enables an external module" | headers-more, the Brotli module, a module of your own |

So the configure line of a build lists only the differences from a plain build. The gzip, proxy and rewrite modules are never in it as long as they are in the binary: only a `--without-` would mention them.

Each module may need a library at build time and at run time. The rewrite module: "The PCRE library is required to build and run this module." The gzip module needs zlib, the SSL module needs OpenSSL, the XSLT module libxml2 and libxslt, the image filter libgd. A library a module needs becomes a dependency of the whole binary, which is the first reason dynamic modules exist.

## Dynamic modules: loaded at start (1.9.11)

nginx 1.9.11, released on 9 February 2016, has one line in its changes: "Feature: dynamic modules." A **dynamic** module is compiled into its own shared object, a `.so` file, beside the binary rather than inside it. nginx does not load it by itself. The configuration loads it, with one directive in the main context, [`load_module`](https://nginx.org/en/docs/ngx_core_module.html#load_module):

```nginx
load_module modules/ngx_http_image_filter_module.so;
```

Once it is loaded, a dynamic module is in the same list of modules as the static ones, its directives are known, and its handlers and filters run exactly as if it had been compiled in. What changes is when it joins: every time nginx reads its configuration, at start, at `nginx -t` and at each reload. The [next lesson](loading-modules) takes `load_module` apart.

configure builds a dynamic module in two ways:

- **A module nginx ships, built as a `.so`.** Some of the optional modules accept `=dynamic` after their option. configure.html lists `--with-http_xslt_module=dynamic`, `--with-http_image_filter_module=dynamic`, `--with-http_geoip_module=dynamic`, `--with-http_perl_module=dynamic`, `--with-mail=dynamic`, `--with-stream=dynamic` and `--with-stream_geoip_module=dynamic`.
- **A third-party module**, with `--add-dynamic-module=path`, which "enables an external dynamic module".

Why bother? Look at the image filter: it needs libgd, and libgd needs libjpeg, libpng, libwebp, fontconfig and more. Built in, every server running nginx would have to install all of that, image filter or not. Built as a `.so` and shipped in a package of its own, only the servers that install that package get libgd. That is how distributions ship nginx: one binary with the common modules compiled in, and the heavy or rare ones as separate packages.

## What the lab's nginx compiled in

The `configure arguments` line of the lab's nginx, from [[installing-and-running]], has three kinds of option: paths, features such as threads and `--with-compat`, and modules. Count the modules it adds, and look for the other kinds:

```console runnable
$ nginx -V 2>&1 | tr ' ' '\n' | grep -c -E -- '^--with-(http_|mail|stream)'
23

$ nginx -V 2>&1 | grep -c -e '=dynamic' -e '--add-module' -e '--add-dynamic-module' -e '--without-'
0
```
<!-- capture: 23 module options (17 http, 2 mail, 4 stream), and no =dynamic, --add or --without option -->

- **`tr ' ' '\n'`** puts each argument on a line, and **`grep -c -E -- '^--with-(http_|mail|stream)'`** counts the ones that add an HTTP, mail or stream module. `-c` prints the count, `-E` takes the extended regular expression, and `--` stops grep from reading the pattern, which starts with dashes, as an option.
- **23**: seventeen HTTP modules (`--with-http_ssl_module`, `--with-http_v2_module`, `--with-http_v3_module`, `--with-http_json_module` and the rest), `--with-mail` and `--with-mail_ssl_module`, and four stream options.
- **The second count is 0**: no module is built `=dynamic` into this package, no third-party module is compiled in, and no default module was removed. So every module that a plain build includes by default is in, plus the 23.

The binary carries the names of its own modules, as the list `ngx_module_names` that configure generates for each build ([building from source](building-from-source) shows it). grep can find them in the file:

```console runnable
$ grep -ao 'ngx_[a-z0-9_]*_module' /usr/sbin/nginx | sort -u | grep -e gzip -e image -e rewrite
ngx_http_gzip_filter_module
ngx_http_gzip_static_module
ngx_http_rewrite_module
```
<!-- capture: the gzip and rewrite modules found, and no image_filter -->

`grep -a` reads the binary as text and `-o` prints only the matching part, every word that starts with `ngx_` and ends with `_module`. The gzip filter (on by default), `gzip_static` (`--with-http_gzip_static_module`) and rewrite are in the binary. The image filter is not: it is not built by default, and nginx.org builds it only as a dynamic module, in a package of its own.

## The module packages

The lab's nginx add-on installed six of nginx.org's module packages ([[installing-and-running]] listed them with `dpkg-query`). Their files are in the directory `--modules-path` names:

```console runnable
$ ls /usr/lib/nginx/modules | grep -v -- -debug
ngx_http_acme_module.so
ngx_http_geoip_module.so
ngx_http_image_filter_module.so
ngx_http_js_module.so
ngx_http_xslt_filter_module.so
ngx_otel_module.so
ngx_stream_geoip_module.so
ngx_stream_js_module.so

$ ls -l /etc/nginx/modules
lrwxrwxrwx 1 root root 22 Oct 21 15:00 /etc/nginx/modules -> /usr/lib/nginx/modules
```
<!-- capture: the eight module files, and the symbolic link with its date -->

- **`grep -v -- -debug`** hides the `-debug.so` twin of each module, built for `nginx-debug`.
- **Eight files from six packages**: njs and GeoIP each have an HTTP and a stream module.
- **`/etc/nginx/modules`** is a symbolic link to `/usr/lib/nginx/modules`. The prefix of nginx.org's build is `/etc/nginx`, and `load_module` reads a relative path from the prefix, so `load_module modules/ngx_http_js_module.so;` finds `/etc/nginx/modules/ngx_http_js_module.so`, which is the file in `/usr/lib`.

Which package owns a file, and what the file needs to run:

```console runnable
$ dpkg -S /usr/lib/nginx/modules/ngx_http_image_filter_module.so
nginx-module-image-filter: /usr/lib/nginx/modules/ngx_http_image_filter_module.so

$ ldd /usr/lib/nginx/modules/ngx_http_image_filter_module.so | grep -o 'libgd[^ ]*'
libgd.so.3

$ ldd /usr/sbin/nginx | grep -c libgd
0
```
<!-- capture: the owning package, libgd.so.3 for the module, 0 for the binary -->

- **`dpkg -S path`** searches the installed packages for a file and prints `package: path`.
- **`ldd`** lists the shared libraries a program or library needs, and where the system finds each. The module needs libgd; the binary does not. Remove the package and nginx keeps running without libgd anywhere on the machine.

The six packages, the files they add, and where this course uses them:

| Package | Module files | Needs | Taught in |
| --- | --- | --- | --- |
| `nginx-module-njs` | `ngx_http_js_module.so`, `ngx_stream_js_module.so` | QuickJS, compiled in | [[njs-scripting]] |
| `nginx-module-otel` | `ngx_otel_module.so` | its OpenTelemetry exporter | [[observability]] |
| `nginx-module-acme` | `ngx_http_acme_module.so` | written in Rust on the ngx-rust bindings | [[certificates-and-acme]] |
| `nginx-module-image-filter` | `ngx_http_image_filter_module.so` | libgd | [[compression-and-response-filters]] |
| `nginx-module-xslt` | `ngx_http_xslt_filter_module.so` | libxml2 and libxslt | [[compression-and-response-filters]] |
| `nginx-module-geoip` | `ngx_http_geoip_module.so`, `ngx_stream_geoip_module.so` | the GeoIP Legacy library, and libmaxminddb for MMDB databases (1.31.7) | [[variables-and-maps]] |

nginx.org packages one more, `nginx-module-perl`, the embedded Perl module, which the lab does not install. Each package is built by [pkg-oss](https://github.com/nginx/pkg-oss) from the same nginx source as the binary, with one extra configure option: the image filter's Makefile says `--with-http_image_filter_module=dynamic`, needs `libgd-dev` to build, and prints after installing that you must add `load_module modules/ngx_http_image_filter_module.so;` to `/etc/nginx/nginx.conf` and reload. **Installed is not loaded**: nginx.org's packages never edit your `nginx.conf`.

Ubuntu's own nginx packages do it differently: each `libnginx-mod-*` package drops a file with its `load_module` line into `/etc/nginx/modules-enabled/`, which Ubuntu's `nginx.conf` includes at the top, so "Dynamic modules are automatically enabled and get reloaded by nginx on installation" ([Ubuntu's docs](https://ubuntu.com/server/docs/how-to/web-services/use-nginx-modules/)). The lab runs nginx.org's packages; [the fourth lesson](third-party-dynamic-modules) explains why the two families do not mix.

## Static or dynamic

| | Static | Dynamic |
| --- | --- | --- |
| Chosen | when nginx is built | when nginx reads its configuration |
| Lives | inside the nginx binary | in its own `.so` file |
| Turned on by | being compiled in | a `load_module` line in the main context |
| Libraries it needs | needed by the binary, always | needed only when it is installed |
| Built against | the same build, by definition | one exact nginx version and set of options; anything else is refused at load |
| Shipped as | part of the nginx package | a package of its own, or a file you built |

Whichever way it got in, a module works the same once nginx runs. The difference is all at build and load time, and the price of a dynamic module is the row "Built against": a `.so` built for nginx 1.31.8 is refused by nginx 1.31.9. The next lessons make that concrete.

## Which module is that directive in?

When `nginx -t` meets a name no loaded module claims, it says `unknown directive`. Try four in a probe file that is never loaded:

```console runnable
$ for d in 'image_filter size' 'health_check' 'more_set_headers "X-Lab: 1"' 'proxy_pas http://127.0.0.1:8081'; do printf 'server { listen 127.0.0.1:8099; location / { %s; } }\n' "$d" | sudo tee /etc/nginx/conf.d/probe.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1; done; sudo rm /etc/nginx/conf.d/probe.conf
nginx: [emerg] unknown directive "image_filter" in /etc/nginx/conf.d/probe.conf:1
nginx: [emerg] unknown directive "health_check" in /etc/nginx/conf.d/probe.conf:1
nginx: [emerg] unknown directive "more_set_headers" in /etc/nginx/conf.d/probe.conf:1
nginx: [emerg] unknown directive "proxy_pas" in /etc/nginx/conf.d/probe.conf:1
```

The loop writes a one-line server with each directive in turn into `probe.conf`, prints the first line `nginx -t` says, and removes the file at the end, so the running nginx never sees it. The message is the same four times, for four different reasons:

| Directive | Why it is unknown | What to do |
| --- | --- | --- |
| `image_filter` | Its module, `ngx_http_image_filter_module`, is installed as a `.so` but not loaded | Add its `load_module` line at the top of `nginx.conf` |
| `health_check` | It is in `ngx_http_upstream_hc_module`, which is NGINX Plus only: its page says it is "available as part of our commercial subscription" | Use the open-source way, passive checks or a script ([[health-failover-and-affinity]]) |
| `more_set_headers` | It is from headers-more, a third-party module that nginx.org does not package | Build it as a dynamic module ([the fourth lesson](third-party-dynamic-modules)) |
| `proxy_pas` | A typo for `proxy_pass` | Fix the spelling |

To find a directive's module, start at the [Alphabetical index of directives](https://nginx.org/en/docs/dirindex.html): every directive of nginx and its official modules, each linking to its module's page. A name that is in more than one module is listed once per module with the module in brackets, such as `js_engine (ngx_http_js_module)` and `js_engine (ngx_stream_js_module)`; load the one for the context you use it in. The module's page then says which kind it is, near the top:

- "This module is not built by default, it should be enabled with the `--with-...` configuration parameter": a module built on request. Check `nginx -V` for that option, then `ls /usr/lib/nginx/modules` for a `.so`.
- "This module is available as part of our commercial subscription": NGINX Plus only. No open-source build has it.
- No such note: a module built by default. It is in your binary unless `nginx -V` shows its `--without-` option.

The index does not mark commercial directives, so always read the module's page. A directive that is not in the index at all, like `more_set_headers`, is not from nginx.org: search for it with the word "nginx module", and read the project's README for how to build it.

```mistakes
- **Reading `unknown directive` as "nginx is too old".** It is usually a module not loaded, a module that is Plus only, or a typo. Look the name up first.
- **Expecting a package to load its module.** nginx.org's module packages never edit `nginx.conf`; the `load_module` line is yours to add.
- **Looking for default modules in `nginx -V`.** gzip, proxy and rewrite are built by default and appear only as `--without-` when they are missing.
- **Putting `load_module` in `conf.d`.** Files there are included inside `http`, and `load_module` is a main-context directive. The next lesson shows the error.
```

## Practice

```quiz
id: sd-dynamic-version
question: "What did nginx 1.9.11 add?"
options:
  - text: "Dynamic modules: modules built as .so files and loaded by load_module when the configuration is read"
    correct: true
  - "Third-party modules"
  - "The --with-compat option"
  - "The image filter module"
explain: "Third-party modules were always possible, compiled in with --add-module. --with-compat came in 1.11.5."
```

```quiz
id: sd-gzip-in
question: "`nginx -V` on the lab lists no option with gzip_module in it except `--with-http_gzip_static_module`. Is the gzip filter in the binary?"
options:
  - text: "Yes: it is built by default, and only a --without-http_gzip_module option would remove it"
    correct: true
  - "No: a module that is not listed is not built"
  - "Only if it is loaded with load_module"
  - "Only as gzip_static"
explain: "The configure line lists the differences from a plain build: --with for optional modules, --without for default ones removed."
```

```quiz
id: sd-dynamic-option
question: "Which configure option builds the image filter as a separate .so file?"
options:
  - text: "`--with-http_image_filter_module=dynamic`"
    correct: true
  - "`--with-http_image_filter_module`"
  - "`--add-dynamic-module=http_image_filter`"
  - "`--with-compat`"
explain: "Without =dynamic the module is compiled into the binary. --add-dynamic-module is for third-party modules, given by path."
```

```quiz
id: sd-why-separate
question: "Why does nginx.org ship the image filter in its own package instead of compiling it into nginx?"
options:
  - text: "It needs libgd and its image libraries; as a separate package only the servers that install it need them"
    correct: true
  - "It is NGINX Plus only"
  - "It is too slow to compile in"
  - "Dynamic modules run faster than static ones"
explain: "ldd shows libgd in the module and not in the binary. Once loaded, a dynamic module runs like a static one."
```

```quiz
id: sd-unknown
question: "`nginx -t` says `unknown directive \"health_check\"` on the lab. What is the cause?"
options:
  - text: "health_check is in ngx_http_upstream_hc_module, which is part of NGINX Plus and in no open-source build"
    correct: true
  - "Its module is installed but not loaded"
  - "It is a third-party module"
  - "It belongs in the stream block"
explain: "Its page says it is available as part of the commercial subscription. Open source has passive checks, and scripts or modules for active ones."
```

```quiz
id: sd-two-modules
question: "The directive index lists `js_engine` twice, once for ngx_http_js_module and once for ngx_stream_js_module. What follows?"
options:
  - text: "The http and stream versions are different modules in different .so files; load the one for the block you use it in"
    correct: true
  - "js_engine may be used only once"
  - "Either module accepts it in both blocks"
  - "One of the two is NGINX Plus only"
explain: "ngx_http_js_module.so serves http, ngx_stream_js_module.so serves stream. A stream configuration needs the stream one loaded."
```

```quiz
id: sd-after-load
question: "Which statements about a dynamic module are true? Choose all that apply."
options:
  - text: "Once loaded it takes part in request processing exactly as a static module does"
    correct: true
  - text: "It is loaded each time nginx reads its configuration: at start, at nginx -t and at a reload"
    correct: true
  - text: "It must have been built for the exact nginx version that loads it"
    correct: true
  - "Installing its package loads it on nginx.org's packages"
explain: "nginx.org's packages print the load_module line to add and leave nginx.conf alone; Ubuntu's libnginx-mod-* packages enable themselves."
```

```task
id: sd-thumbs-task
title: Make the size endpoint work
goal: |
  The setup put a 1 by 1 pixel GIF in `/home/learner/lab/img/dot.gif` and wrote `/etc/nginx/conf.d/thumbs.conf`, a server for `static.example.test` whose `/size/` location answers with a picture's size as JSON. `nginx -t` refuses it. Find the module the configuration needs, load it the lab's way (once, at the top of `nginx.conf`), test and reload, so that `http://static.example.test/size/dot.gif` answers `{ "img" : { "width": 1, "height": 1, "type": "gif" } }`. Do not change `thumbs.conf`.
hints:
  - "Run `sudo nginx -t` and read which directive it calls unknown."
  - "Look that directive up in https://nginx.org/en/docs/dirindex.html, then find its `.so` in `/usr/lib/nginx/modules`."
  - "`grep -q '^load_module modules/ngx_http_image_filter_module.so;$' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_image_filter_module.so;' /etc/nginx/nginx.conf`, then `sudo nginx -t && sudo nginx -s reload`."
setup: |
  mkdir -p /home/learner/lab/img
  echo 'R0lGODlhAQABAIAAAP///wAAACH5BAEAAAAALAAAAAABAAEAAAICRAEAOw==' | base64 -d > /home/learner/lab/img/dot.gif
  sudo tee /etc/nginx/conf.d/thumbs.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/img;

      location /size/ {
          alias /home/learner/lab/img/;
          image_filter size;
      }
  }
  EOF
checks:
  - name: The size endpoint answers the picture's size
    run: curl -sS -m 10 http://static.example.test/size/dot.gif | jq -c .img
    expect: '{"width":1,"height":1,"type":"gif"}'
    within: 30
  - name: The image filter is loaded exactly once in nginx.conf
    run: grep -c -E '^load_module +(modules|/etc/nginx/modules|/usr/lib/nginx/modules)/ngx_http_image_filter_module\.so;' /etc/nginx/nginx.conf
    expect: "1"
  - name: thumbs.conf still uses image_filter
    run: grep -c 'image_filter size;' /etc/nginx/conf.d/thumbs.conf
    expect: "1"
  - name: The configuration tests clean
    run: sudo nginx -t 2>&1 | tail -n 1
    expect: "nginx: configuration file /etc/nginx/nginx.conf test is successful"
solution: |
  sudo nginx -t
  grep -q '^load_module modules/ngx_http_image_filter_module.so;$' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_image_filter_module.so;' /etc/nginx/nginx.conf
  sudo nginx -t && sudo nginx -s reload
  i=0; until curl -sS -m 10 http://static.example.test/size/dot.gif 2>/dev/null | grep -q width || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  curl -sS -m 10 http://static.example.test/size/dot.gif
```

```task
id: sd-inventory-task
title: An inventory of the module files
goal: |
  Write `/home/learner/lab/modules.sh`, a script that prints one line for every module file in `/usr/lib/nginx/modules` except the `-debug.so` ones: the file name, a space, and the package that installed it, such as `ngx_http_image_filter_module.so nginx-module-image-filter`. It must look the packages up, not list them by hand, so it stays right when packages change.
hints:
  - "Loop over `/usr/lib/nginx/modules/*.so` and skip names ending in `-debug.so` with a `case`."
  - "`dpkg -S FILE` prints `package: FILE`; `cut -d: -f1` keeps the package."
  - "`basename FILE` or `${f##*/}` gives the file name alone."
checks:
  - name: The script prints every module file with its package
    run: |
      got=$(bash /home/learner/lab/modules.sh 2>&1 | sort)
      want=$(for f in /usr/lib/nginx/modules/*.so; do case $f in *-debug.so) continue;; esac; echo "${f##*/} $(dpkg -S $f | cut -d: -f1)"; done | sort)
      if [ "$got" = "$want" ]; then echo match; else printf 'got:\n%s\nwant:\n%s\n' "$got" "$want"; fi
    expect: "match"
  - name: The script looks packages up with dpkg
    run: grep -q -E 'dpkg(-query)? ' /home/learner/lab/modules.sh && echo looks-up || echo "modules.sh does not call dpkg"
    expect: "looks-up"
solution: |
  cat > ~/lab/modules.sh <<'EOF'
  for f in /usr/lib/nginx/modules/*.so; do
      case "$f" in
          *-debug.so) continue ;;
      esac
      pkg=$(dpkg -S "$f" | cut -d: -f1)
      echo "$(basename "$f") $pkg"
  done
  EOF
  bash ~/lab/modules.sh
```
