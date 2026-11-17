---
id: third-party-dynamic-modules
title: "Dynamic modules for a packaged nginx"
summary: "Most people who need a module nginx.org does not package should build that module alone and load it into the packaged nginx. Read the signature digit by digit and see what --with-compat (1.11.5) does to it, build headers-more 0.41 with configure and make modules from the same 1.31.8 source, test it in a throwaway configuration, install it and set the Server header with it, then see how nginx.org, Debian and Ubuntu package modules, why their packages must not be mixed, and how to keep a module of your own patched."
minutes: 40
objectives:
  - "Read the module signature and say which digits --with-compat (1.11.5) sets, and which two a module build must still match"
  - "Build a third-party module against the packaged nginx with `./configure --with-compat --add-dynamic-module` and `make modules`, from the same version's source"
  - "Test a module file in a throwaway configuration before it goes near the system nginx"
  - "Install and load headers-more and set the `Server` header with `more_set_headers`, the open-source way to Plus's `server_tokens` string"
  - "Explain how nginx.org (pkg-oss), Debian and Ubuntu package modules, and why their packages must not be mixed"
  - "Keep a self-built module working and patched across nginx upgrades"
sources:
  - title: "nginx: Building nginx from Sources (--with-compat, --add-dynamic-module)"
    url: https://nginx.org/en/docs/configure.html
  - title: "nginx: CHANGES"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: src/core/ngx_module.h (NGX_MODULE_SIGNATURE)"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_module.h
  - title: "nginx source: auto/modules (what --with-compat defines)"
    url: https://github.com/nginx/nginx/blob/master/auto/modules
  - title: "headers-more-nginx-module"
    url: https://github.com/openresty/headers-more-nginx-module
  - title: "headers-more-nginx-module: config"
    url: https://github.com/openresty/headers-more-nginx-module/blob/master/config
  - title: "nginx: ngx_http_core_module, server_tokens"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#server_tokens
  - title: "F5 blog: Compiling Third-Party Dynamic Modules for NGINX and NGINX Plus"
    url: https://www.f5.com/company/blog/nginx/compiling-dynamic-modules-nginx-plus
  - title: "pkg-oss: build_module.sh"
    url: https://github.com/nginx/pkg-oss/blob/master/build_module.sh
  - title: "nginx security advisories"
    url: https://nginx.org/en/security_advisories.html
  - title: "Ubuntu Server docs: How to use nginx modules"
    url: https://ubuntu.com/server/docs/how-to/web-services/use-nginx-modules/
resources:
  - title: "pkg-oss"
    url: https://github.com/nginx/pkg-oss
    kind: tool
    note: "nginx.org's packaging sources: one Makefile.module-NAME per module package, and build_module.sh to package a third-party module the same way."
---

## Build the module, not nginx

The previous lesson built all of nginx. When the only thing missing is one module, there is a smaller job: build that module, as a dynamic module, from the source of the exact nginx version you run, and load it into the packaged nginx with `load_module`. nginx itself keeps coming from nginx.org, with its security updates; the one file you own is the module.

Two things must match for nginx to load it, as [the second lesson](loading-modules) showed: the **version number** (build from the 1.31.8 source for nginx 1.31.8, never from a newer or older one) and the **signature**. The signature is where `--with-compat` comes in.

Other servers draw this line differently. Apache httpd builds a module on its own with `apxs` and loads it with `LoadModule`, much as here. HAProxy and Caddy have no loadable modules, so a new feature means a new binary. Traefik loads plugins at start-up without any build, and Envoy's newer dynamic modules load shared libraries whose interface does not break between releases. [The next lesson](inside-a-module) compares them.

## The signature, digit by digit

The signature is `NGX_MODULE_SIGNATURE` in [src/core/ngx_module.h](https://github.com/nginx/nginx/blob/master/src/core/ngx_module.h): three sizes and then 34 digits, built by the preprocessor from what configure found and what you asked for. On the lab's nginx it was `8,4,8,0011111111010111011111111111111111`. The digits fall in five groups:

| Digits | What they record | How a module build matches them |
| --- | --- | --- |
| 13 platform digits | Features configure detects in the system: kqueue, eventfd, epoll, TCP keepalive tunables, IPv6, accept filters, `SO_SETFIB`, TCP Fast Open, Unix sockets, variadic macros, `openat`, atomic operations, POSIX semaphores | Build on the same OS release and architecture as the package: the lab's Ubuntu 26.04 |
| 7 fixed digits | Features that used to be optional and no longer are; always the same | Nothing to do |
| 11 feature digits | File AIO, sendfile's `NODISKIO`, QUIC, threads, SSL, gzip, `X-Forwarded-For`, realip, the headers module, DAV, upstream zones | `--with-compat` sets all eleven to 1 |
| PCRE and the cache | Whether nginx uses PCRE, and whether the proxy cache is built | A module build must agree: let configure find PCRE2 (`libpcre2-dev`), and do not pass `--without-http-cache` |
| The last digit | `--with-compat` itself | 1 in both |

Each of the eleven feature digits stands for fields in structures nginx shares with modules, such as `ngx_http_request_t` and `ngx_connection_t`, that exist only when the feature is built. A module compiled without threads would see a shorter structure than an nginx with threads, and read the wrong memory. **`--with-compat`** (since 1.11.5, "enables dynamic modules compatibility") keeps every one of those fields in every build: in the source, the field is there `#if (NGX_THREADS || NGX_COMPAT)`, and [auto/modules](https://github.com/nginx/nginx/blob/master/auto/modules) defines the gzip, realip, DAV and other flags whenever compat is on. Two builds with `--with-compat` therefore lay out shared structures the same way, whatever modules each one built.

nginx.org builds its packages with it:

```console runnable
$ nginx -V 2>&1 | grep -o -- '--with-compat'
--with-compat
```

So a module built with nothing but `./configure --with-compat --add-dynamic-module=PATH`, on Ubuntu 26.04 with PCRE2 installed, carries the packaged nginx's signature. Copying all of `nginx -V`'s configure arguments works too, but needs every library the package was built with and gains nothing.

## headers-more, a third-party module

[headers-more](https://github.com/openresty/headers-more-nginx-module) is OpenResty's module for setting and clearing any request or response header, including the ones nginx's own `add_header` cannot change, such as `Server`. It is a good first third-party module: small, maintained, and not packaged by nginx.org. Version 0.41 is the current one. Its directives:

| Directive | Syntax | Context | Runs in |
| --- | --- | --- | --- |
| `more_set_headers` | `more_set_headers [-t TYPES]... [-s STATUSES]... [-a] 'Name: value'...` | http, server, location, `if` in location | the response header filter |
| `more_clear_headers` | `more_clear_headers [-t TYPES]... [-s STATUSES]... 'Name'...` | the same | the response header filter |
| `more_set_input_headers` | `more_set_input_headers [-r] [-t TYPES]... 'Name: value'...` | the same | the end of the rewrite phase |
| `more_clear_input_headers` | `more_clear_input_headers [-t TYPES]... 'Name'...` | the same | the end of the rewrite phase |

- **`-s STATUSES`** limits a response directive to those status codes (`-s '404 500'`), **`-t TYPES`** to those content types. Without them it applies to every response.
- **`-a`** appends a value instead of replacing the header.
- **`-r`** sets a request header only if the request already has it.

Everything below needs the internet; the optional task at the end does it all. Each lesson starts with an empty `~/lab`, so first the build tools and the verified nginx 1.31.8 source again, exactly as in [the previous lesson](building-from-source), which explains each line:

```sh runnable
sudo apt-get update -q
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -q build-essential libpcre2-dev zlib1g-dev libssl-dev gnupg
mkdir -p ~/lab/src ~/lab/gnupg && chmod 700 ~/lab/gnupg && cd ~/lab/src
curl -fsS -m 120 -O https://nginx.org/download/nginx-1.31.8.tar.gz -O https://nginx.org/download/nginx-1.31.8.tar.gz.asc
curl -fsS -m 60 https://nginx.org/keys/arut.key https://nginx.org/keys/pluknet.key https://nginx.org/keys/sb.key https://nginx.org/keys/thresh.key | gpg --homedir ~/lab/gnupg --import
gpg --homedir ~/lab/gnupg --verify nginx-1.31.8.tar.gz.asc nginx-1.31.8.tar.gz && tar xzf nginx-1.31.8.tar.gz
```

The module comes from its GitHub release tag:

```console runnable
$ cd ~/lab/src && curl -fsSL -m 120 -o headers-more-0.41.tar.gz https://github.com/openresty/headers-more-nginx-module/archive/refs/tags/v0.41.tar.gz && tar xzf headers-more-0.41.tar.gz && ls headers-more-nginx-module-0.41
README.markdown  config  src  t  util  valgrind.suppress
```
<!-- capture: the files at the top of the v0.41 tarball -->

- **`-L`** follows the redirect: GitHub answers an archive URL with a redirect to its download server.
- **`-o headers-more-0.41.tar.gz`** names the file; the URL's own name would be `v0.41.tar.gz`.
- **The folder** is `headers-more-nginx-module-0.41`, the repository's name and the tag without its `v`.

GitHub's archives carry no signature like nginx's tarballs. Many teams record the archive's SHA-256 once and check it in their build script with `sha256sum -c`, so a download that changed fails the build.

The module's **`config`** file is the shell fragment configure reads from the folder you give it. It names the module, `ngx_http_headers_more_filter_module`, lists its four C files under `src/` and its headers, and, because configure set `ngx_module_link` (to `DYNAMIC` for `--add-dynamic-module`), declares itself an `HTTP_AUX_FILTER` module and hands over to nginx's `auto/module`. Without `ngx_module_link`, it falls back to the old way of appending to configure's lists, so it still builds on nginx versions before 1.9.11. [The next lesson](inside-a-module) writes a `config` file of its own.

## configure, and make modules

From the nginx source, configure with compatibility and the module, and nothing else:

```console runnable
$ cd ~/lab/src/nginx-1.31.8 && ./configure --with-compat --add-dynamic-module=../headers-more-nginx-module-0.41 > ../module-configure.log && grep -A 2 '^configuring additional dynamic modules' ../module-configure.log
configuring additional dynamic modules
adding module in ../headers-more-nginx-module-0.41
 + ngx_http_headers_more_filter_module was configured
```
<!-- capture: configure's lines about the added module -->

- **`--with-compat`** gives the module the signature of every compat build, as above.
- **`--add-dynamic-module=../headers-more-nginx-module-0.41`** runs that folder's `config` and adds the module to the build as a `.so`. The path may be relative to the nginx source.
- **No `--prefix` and no paths**: a module does not care where nginx keeps its files. Nor `--with-http_ssl_module` and the rest: compat already gives the module the fields those modules add.

**`make modules`** builds the dynamic modules and nothing else, so it takes seconds, not minutes:

```console runnable
$ make -j"$(nproc)" modules > ../modules.log 2>&1; tail -n 1 ../modules.log; ls objs/*.so
make[1]: Leaving directory '/home/learner/lab/src/nginx-1.31.8'
objs/ngx_http_headers_more_filter_module.so
```
<!-- capture: the last line of make's output and the module file -->

It compiles the module's four files, plus a small `objs/ngx_http_headers_more_filter_module_modules.c` configure generated with the module's own `ngx_modules` and `ngx_module_names` lists, and links them into a shared object. nginx compiles everything with warnings as errors (`-Werror`), the module too: if a newer compiler warns about the module's code, the build stops. Read the warning, try the module's latest release, and only as a last resort add `--with-cc-opt=-Wno-error` to configure.

The module's signature matches the packaged binary's:

```console runnable
$ grep -aoE '[0-9],[0-9],[0-9],[01]{30,}' /usr/sbin/nginx objs/ngx_http_headers_more_filter_module.so
/usr/sbin/nginx:8,4,8,0011111111010111011111111111111111
objs/ngx_http_headers_more_filter_module.so:8,4,8,0011111111010111011111111111111111
```
<!-- capture: the same signature in both files -->

## Test before it goes near the system nginx

A module file can be tried without touching `/etc/nginx`: write a throwaway configuration that loads it, in a throwaway folder, and let the packaged binary test it as the learner.

```console runnable
$ d=$(mktemp -d); printf 'load_module %s;\npid %s/nginx.pid;\nerror_log stderr;\nevents {\n}\n' "$PWD/objs/ngx_http_headers_more_filter_module.so" "$d" > "$d/nginx.conf"; nginx -t -p "$d" -c nginx.conf -e stderr; rm -rf "$d"
nginx: the configuration file /tmp/tmp.Xk3h8a2QyL/nginx.conf syntax is ok
nginx: configuration file /tmp/tmp.Xk3h8a2QyL/nginx.conf test is successful
```
<!-- capture: the two lines (the folder's name is random) -->

- **`mktemp -d`** makes a new empty folder under `/tmp` and prints its name, kept in `d`.
- **The `printf`** writes four lines: `load_module` with the module's absolute path (`$PWD/...`, since a relative one would be looked for under the throwaway prefix), a `pid` file and `error_log stderr`, then an empty `events` block.
- **`nginx -t -p "$d" -c nginx.conf -e stderr`** tests that file with that folder as the prefix, and sends the error log to the terminal (`-e stderr`) instead of the system log the learner cannot write.
- **`rm -rf "$d"`** removes the folder.

The test runs every check of [the second lesson](loading-modules): the file, its lists, the version and the signature. A module that passes here loads into the system nginx too, as long as it is the same binary.

## Install it and use it

Copy it next to the packaged modules under a temporary name, rename it into place, load it at the top of `nginx.conf`, and give a server the directive:

```sh runnable
sudo install -m 644 objs/ngx_http_headers_more_filter_module.so /usr/lib/nginx/modules/.ngx_http_headers_more_filter_module.so.new
sudo mv /usr/lib/nginx/modules/.ngx_http_headers_more_filter_module.so.new /usr/lib/nginx/modules/ngx_http_headers_more_filter_module.so
grep -q '^load_module modules/ngx_http_headers_more_filter_module.so;$' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_headers_more_filter_module.so;' /etc/nginx/nginx.conf
sudo tee /etc/nginx/conf.d/more.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test;

    more_set_headers 'Server: lab';

    location / {
        return 200 "hello\n";
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

- **`install -m 644 FILE DEST`** copies the file and sets its mode in one step: readable by all, writable by root. The `.so.new` name and the `mv` make the switch a rename, as [the second lesson](loading-modules) explained; a module already loaded wants a restart rather than a reload.
- **`load_module modules/...`** at line 1, guarded by `grep -q` so a second run adds nothing.
- **`more_set_headers 'Server: lab';`** in the server: every response from it gets `Server: lab` instead of `Server: nginx/1.31.8`, whatever its status or type.
- **`return 200 "hello\n";`** answers every request with a short body.

The reload returns at once, so wait for the new workers:

```console runnable
$ i=0; until curl -sS -m 10 -I http://example.test/ 2>/dev/null | grep -q '^Server: lab' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -I http://example.test/
HTTP/1.1 200 OK
Server: lab
Date: Tue, 17 Nov 2026 10:00:00 GMT
Content-Type: application/octet-stream
Content-Length: 6
Connection: keep-alive
```
<!-- capture: the headers, with Server: lab -->

- **The `until` loop** asks up to 40 times, a quarter of a second apart, until the answer carries the new header; `-I` sends a `HEAD` request and prints only the headers.
- **`Server: lab`**: the module replaced the header nginx's header filter writes.
- **`Content-Type: application/octet-stream`**: the `default_type` of the stock `nginx.conf`, since `return` sets no type. **`Content-Length: 6`** is `hello` and the newline.

Without the module, nginx can only shorten that header. [`server_tokens`](https://nginx.org/en/docs/http/ngx_http_core_module.html#server_tokens) `off` sends `Server: nginx` with no version, and `build` adds the build name (1.11.10). A string of your own (`server_tokens "lab";`, since 1.9.13) is NGINX Plus only; headers-more is the open-source way to the same result. Neither changes nginx's built-in error pages, whose body still ends in `nginx` (with the version unless `server_tokens off`): a custom `error_page` replaces those.

To take the module out again: remove `more.conf`, delete the `load_module` line with `sudo sed -i '1{/^load_module modules\/ngx_http_headers_more_filter_module.so;$/d}' /etc/nginx/nginx.conf`, test and reload. The `.so` file can stay; the lab's reset removes it.

## How the module packages are made

nginx.org's own module packages (`nginx-module-njs`, `nginx-module-image-filter` and the rest, met in [[installing-and-running]]) are built by [pkg-oss](https://github.com/nginx/pkg-oss), nginx.org's packaging sources. Each has a `Makefile.module-NAME`, and each package depends on exactly one nginx package (`nginx (= 1.31.8-1~resolute)`), so apt can only upgrade them together. pkg-oss also has [build_module.sh](https://github.com/nginx/pkg-oss/blob/master/build_module.sh), which takes a module's source (a URL or a folder) and builds a package named `nginx-module-NICKNAME` the same way: `-n` sets the nickname, `-v` the nginx version to build against (the current mainline by default), `-o` the output folder. It installs the build dependencies itself with `sudo` unless `-s` is given. A team that runs a third-party module on many servers is better off with such a package, in its own repository, than with a `.so` copied by hand.

**Debian and Ubuntu** package nginx their own way. Ubuntu 26.04's own nginx is 1.28.3, and its modules are separate packages named `libnginx-mod-*`, such as `libnginx-mod-http-headers-more-filter`. Each installs its `.so` into `/usr/lib/nginx/modules` and a one-line `load_module` file that `/etc/nginx/modules-enabled/` links to; Ubuntu's `nginx.conf` includes that folder on its first lines, so installing the package is enough to load it ([Ubuntu's docs](https://ubuntu.com/server/docs/how-to/web-services/use-nginx-modules/)). Instead of an exact version, each module package depends on a virtual package named after the ABI, `nginx-abi-1.28.3-1`, which only Ubuntu's nginx package provides.

```note Never mix the two
nginx.org's `nginx` and Ubuntu's `nginx` are two packages with the same name: one replaces the other. Ubuntu's `libnginx-mod-*` packages want `nginx-abi-1.28.3-1`, which nginx.org's nginx does not provide, so apt refuses them; forced in with `dpkg`, their 1.28.3 modules fail with "version 1028003 instead of 1031008". nginx.org's `nginx-module-*` packages want `nginx (= 1.31.8-1~resolute)`, which Ubuntu's nginx is not. Pick one source for nginx and take every module from the same source, or build it yourself against that nginx.
```

## Keeping a module of your own working

A self-built module is now yours to keep:

- **Every nginx upgrade needs a rebuild.** nginx 1.31.9 refuses a module built from the 1.31.8 source, at its next start. Build the module from the new version's source first, test it in a throwaway configuration with the new binary, then upgrade nginx and swap the module together, and restart. Holding the package (`apt-mark hold nginx`, which the lab already does) keeps apt from upgrading nginx before the module is ready.
- **Watch two sources of fixes**: nginx's [security advisories](https://nginx.org/en/security_advisories.html), which mean a new nginx and therefore a rebuild, and the module's own releases.
- **Read CHANGES for compatibility fixes.** Binary compatibility is code too: 1.31.4 fixed "binary compatibility with third-party modules using script codes; the bug had appeared in 1.31.3." A third-party module that misbehaves after an upgrade may be that kind of bug, not yours.
- **Automate it.** The build is four commands; put them in CI for each nginx release, or package the module with `build_module.sh`, so a security release is not the day you learn to build it again.

```mistakes
- **Building the module from the newest source.** It must be the same version as the nginx that loads it, 1.31.8 here, or nginx refuses it.
- **Leaving out `--with-compat`.** Without it, the module's signature depends on which modules this build has, and nginx says "not binary compatible".
- **Building without PCRE2 or without the cache.** `--with-compat` does not cover those two digits; let configure find `libpcre2-dev` and keep the cache.
- **`make` instead of `make modules`.** It works, but builds a whole nginx you do not need.
- **`make install` for a module.** It builds a whole nginx and installs it into `/usr/local/nginx`, the default prefix; copy the one `.so` instead.
- **Installing Ubuntu's `libnginx-mod-*` next to nginx.org's nginx.** Different builds, different versions, and apt refuses the dependency.
```

## Practice

```quiz
id: tp-compat
question: "What does `--with-compat` (1.11.5) do?"
options:
  - text: "Keeps every optional field in the structures nginx shares with modules, and sets those signature digits to 1, so builds with different modules stay binary compatible"
    correct: true
  - "Lets nginx load modules built for any nginx version"
  - "Builds every module nginx has as a dynamic module"
  - "Turns off the signature check"
explain: "The version number must still match exactly; compat only makes the layout of shared structures the same."
```

```quiz
id: tp-pcre
question: "A module built from the 1.31.8 source with `./configure --with-compat --without-http_rewrite_module --add-dynamic-module=../mod` is refused by the packaged nginx as \"not binary compatible\". Why?"
options:
  - text: "Without the rewrite module the build used no PCRE, so its PCRE digit is 0 where the packaged nginx has 1"
    correct: true
  - "The rewrite module must be loaded before any third-party module"
  - "--with-compat cannot be combined with --without- options"
  - "The version number differs"
explain: "PCRE and the cache are the two digits compat does not set. Keep them as the package has them."
```

```quiz
id: tp-same-version
question: "The packaged nginx is 1.31.8. Which source do you configure a module against?"
options:
  - text: "nginx 1.31.8's"
    correct: true
  - "The newest mainline release"
  - "The newest stable release"
  - "Any 1.31.x release"
explain: "nginx compares the module's version number with its own: version 1031009 instead of 1031008 is an error."
```

```quiz
id: tp-make-modules
question: "What does `make modules` do after `./configure --with-compat --add-dynamic-module=../mod`?"
options:
  - text: "Builds only the dynamic modules, as .so files in objs/, without building or installing nginx"
    correct: true
  - "Builds nginx and the modules, and installs the modules into /usr/lib/nginx/modules"
  - "Downloads the modules the configuration needs"
  - "Loads the new modules into the running nginx"
explain: "Installing and loading are yours: copy the .so, add load_module, test, and restart or reload."
```

```quiz
id: tp-server-header
question: "Which ways does open-source nginx 1.31.8 have to change the `Server` response header? Choose all that apply."
options:
  - text: "`server_tokens off;`, which drops the version and sends `Server: nginx`"
    correct: true
  - text: "headers-more's `more_set_headers 'Server: NAME';`"
    correct: true
  - "`server_tokens \"NAME\";`"
  - "`add_header Server NAME;`"
explain: "A string in server_tokens is NGINX Plus only. add_header adds a second header and cannot replace Server."
```

```quiz
id: tp-mixing
question: "Why does apt refuse Ubuntu's `libnginx-mod-http-headers-more-filter` on a server running nginx.org's nginx?"
options:
  - text: "It depends on nginx-abi-1.28.3-1, a virtual package only Ubuntu's own nginx provides"
    correct: true
  - "nginx.org's nginx has no modules folder"
  - "headers-more cannot be a dynamic module"
  - "Ubuntu's modules are for another architecture"
explain: "And forced in, its module built for 1.28.3 would fail nginx 1.31.8's version check."
```

```quiz
id: tp-upgrade
question: "A security release, nginx 1.31.9, is out. You run a headers-more you built for 1.31.8. In what order do you work?"
options:
  - text: "Build headers-more from the 1.31.9 source, test it with the new binary, then upgrade nginx, replace the module and restart"
    correct: true
  - "Upgrade nginx, reload, and rebuild the module if nginx complains"
  - "Upgrade nginx; the module keeps working because it was built with --with-compat"
  - "Stay on 1.31.8, since the module is built for it"
explain: "Upgrading first leaves a module that nginx 1.31.9 refuses at its next start. Staying on 1.31.8 leaves the vulnerability."
```

```task
id: tp-preflight-task
title: A pre-flight check for module files
goal: |
  Write `/home/learner/lab/try-module.sh`, a script that tells you whether the packaged nginx would load a module file, without touching `/etc/nginx`. The checks run it with bash as `bash /home/learner/lab/try-module.sh FILE`. It must:

  - write a throwaway configuration that loads FILE, in a new folder of its own, and test it with the packaged nginx as the learner;
  - print exactly one line: `loads` if the test succeeds, otherwise the first line nginx printed that contains `[emerg]`;
  - accept FILE as an absolute path or relative to the current folder;
  - remove its folder before it ends.

  The setup put three files in `/home/learner/lab/candidates`: `good.so`, a packaged module; `old.so`, a module built for another version; and `other.so`, a module built with other options.
hints:
  - "The lesson's one-liner is most of it: `mktemp -d`, a `printf` of four lines, `nginx -t -p DIR -c nginx.conf -e stderr`."
  - "A relative FILE must become absolute before it goes into `load_module`, or nginx looks for it under the throwaway prefix: `case $1 in /*) f=$1 ;; *) f=$PWD/$1 ;; esac`."
  - "`if out=$(nginx -t ... 2>&1); then echo loads; else printf '%s\\n' \"$out\" | grep -m 1 emerg; fi` keeps nginx's lines and prints the one you want."
setup: |
  @include shared/candidates.sh
checks:
  - name: A packaged module loads
    run: bash /home/learner/lab/try-module.sh /home/learner/lab/candidates/good.so 2>&1
    expect: "loads"
  - name: A module for another version is refused
    run: bash /home/learner/lab/try-module.sh /home/learner/lab/candidates/old.so 2>&1
    match: 'nginx: \[emerg\] module "/home/learner/lab/candidates/old\.so" version 1031007 instead of 1031008 in .*'
  - name: A module built with other options is refused
    run: bash /home/learner/lab/try-module.sh /home/learner/lab/candidates/other.so 2>&1
    match: 'nginx: \[emerg\] module "/home/learner/lab/candidates/other\.so" is not binary compatible in .*'
  - name: A missing file is refused
    run: bash /home/learner/lab/try-module.sh /home/learner/lab/candidates/gone.so 2>&1
    match: 'nginx: \[emerg\] dlopen\(\) "/home/learner/lab/candidates/gone\.so" failed .*'
  - name: A relative path works
    run: cd /home/learner/lab/candidates && bash /home/learner/lab/try-module.sh good.so 2>&1
    expect: "loads"
  - name: It leaves the system configuration alone
    run: |
      n=$(grep -c candidates /etc/nginx/nginx.conf); t=$(sudo nginx -t 2>&1 | tail -n 1); echo "$n $t"
    expect: "0 nginx: configuration file /etc/nginx/nginx.conf test is successful"
solution: |
  cat > ~/lab/try-module.sh <<'EOF'
  # try-module.sh FILE: would the packaged nginx load FILE? Prints "loads" or nginx's error
  case $1 in
      /*) f=$1 ;;
      *) f=$PWD/$1 ;;
  esac
  d=$(mktemp -d)
  printf 'load_module %s;\npid %s/nginx.pid;\nerror_log stderr;\nevents {\n}\n' "$f" "$d" > "$d/nginx.conf"
  if out=$(nginx -t -p "$d" -c nginx.conf -e stderr 2>&1); then
      echo loads
  else
      printf '%s\n' "$out" | grep -m 1 emerg
  fi
  rm -rf "$d"
  EOF
  for m in good old other gone; do bash ~/lab/try-module.sh ~/lab/candidates/$m.so; done
```

```task
id: tp-headers-more-task
title: Build headers-more for the packaged nginx
optional: true
goal: |
  Needs the internet; the setup installs the compiler and libraries, which takes a few minutes. Build headers-more 0.41 as a dynamic module against the packaged nginx 1.31.8, from nginx's verified 1.31.8 source, with `--with-compat` and `make modules`. Install it as `/usr/lib/nginx/modules/ngx_http_headers_more_filter_module.so`, load it once at the top of `nginx.conf`, and write `/etc/nginx/conf.d/more.conf`: a server for `example.test` on port 80 that answers every request with `hello` and sends `Server: lab`. Test and reload.
hints:
  - "nginx's source: the last lesson's download, `gpg --verify` and `tar xzf`. The module: `curl -fsSL -o headers-more-0.41.tar.gz https://github.com/openresty/headers-more-nginx-module/archive/refs/tags/v0.41.tar.gz`."
  - "`./configure --with-compat --add-dynamic-module=../headers-more-nginx-module-0.41`, then `make modules`; the file is `objs/ngx_http_headers_more_filter_module.so`."
  - "Install it with `sudo install -m 644` under a temporary name and `sudo mv` it into place, then the guarded `sed -i '1i load_module ...'`."
setup: |
  sudo apt-get update -q > /dev/null
  sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -q build-essential libpcre2-dev zlib1g-dev libssl-dev gnupg > /dev/null
checks:
  - name: The module is installed
    run: ls /usr/lib/nginx/modules/ngx_http_headers_more_filter_module.so
    expect: "/usr/lib/nginx/modules/ngx_http_headers_more_filter_module.so"
  - name: Its signature is the packaged nginx's
    run: |
      a=$(grep -aoE '[0-9],[0-9],[0-9],[01]{30,}' /usr/sbin/nginx | head -n 1); b=$(grep -aoE '[0-9],[0-9],[0-9],[01]{30,}' /usr/lib/nginx/modules/ngx_http_headers_more_filter_module.so | head -n 1); if [ -n "$a" ] && [ "$a" = "$b" ]; then echo same; else echo "nginx $a module $b"; fi
    expect: "same"
  - name: It is loaded once, from nginx.conf
    run: grep -c -E '^load_module +(modules|/etc/nginx/modules|/usr/lib/nginx/modules)/ngx_http_headers_more_filter_module\.so;' /etc/nginx/nginx.conf
    expect: "1"
  - name: example.test sends Server lab
    run: curl -sS -m 10 -I http://example.test/ | tr -d '\r' | grep -i '^server:'
    expect: "Server: lab"
    within: 30
  - name: The body is hello
    run: curl -sS -m 10 http://example.test/
    expect: "hello"
  - name: The configuration tests clean
    run: sudo nginx -t 2>&1 | tail -n 1
    expect: "nginx: configuration file /etc/nginx/nginx.conf test is successful"
solution: |
  mkdir -p ~/lab/src ~/lab/gnupg && chmod 700 ~/lab/gnupg && cd ~/lab/src
  curl -fsS -m 120 -O https://nginx.org/download/nginx-1.31.8.tar.gz -O https://nginx.org/download/nginx-1.31.8.tar.gz.asc
  curl -fsS -m 60 https://nginx.org/keys/arut.key https://nginx.org/keys/pluknet.key https://nginx.org/keys/sb.key https://nginx.org/keys/thresh.key | gpg --homedir ~/lab/gnupg --import
  gpg --homedir ~/lab/gnupg --verify nginx-1.31.8.tar.gz.asc nginx-1.31.8.tar.gz && tar xzf nginx-1.31.8.tar.gz
  curl -fsSL -m 120 -o headers-more-0.41.tar.gz https://github.com/openresty/headers-more-nginx-module/archive/refs/tags/v0.41.tar.gz && tar xzf headers-more-0.41.tar.gz
  cd ~/lab/src/nginx-1.31.8
  ./configure --with-compat --add-dynamic-module=../headers-more-nginx-module-0.41 > ../module-configure.log && make -j"$(nproc)" modules > ../modules.log 2>&1
  sudo install -m 644 objs/ngx_http_headers_more_filter_module.so /usr/lib/nginx/modules/.ngx_http_headers_more_filter_module.so.new
  sudo mv /usr/lib/nginx/modules/.ngx_http_headers_more_filter_module.so.new /usr/lib/nginx/modules/ngx_http_headers_more_filter_module.so
  cd
  grep -q '^load_module modules/ngx_http_headers_more_filter_module.so;$' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_headers_more_filter_module.so;' /etc/nginx/nginx.conf
  sudo tee /etc/nginx/conf.d/more.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name example.test;

      more_set_headers 'Server: lab';

      location / {
          return 200 "hello\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
  i=0; until curl -sS -m 10 -I http://example.test/ 2>/dev/null | grep -q '^Server: lab' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  curl -sS -m 10 -I http://example.test/
```
