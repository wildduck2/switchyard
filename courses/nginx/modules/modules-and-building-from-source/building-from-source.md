---
id: building-from-source
title: "Building nginx from source"
summary: "A source build gives you any module and any option, and makes you the packager from then on. Decide when that is worth it, download nginx 1.31.8 and verify its PGP signature, install the compiler and libraries and read what configure says without them, read ./configure --help beside configure.html, then configure, make and make install into a private prefix and run the result on its own port, beside the packaged nginx and without touching it."
minutes: 45
objectives:
  - "Say when a source build is worth owning, and what it costs after the first build"
  - "Download a release and its signature from nginx.org and verify it with the developers' PGP keys"
  - "Install the build dependencies (a C compiler, PCRE2, zlib, OpenSSL) and read configure's error for each one that is missing"
  - "Read `./configure --help` and configure.html: paths, `--with-` and `--without-`, `=dynamic`, `--add-module`, the compiler and library options"
  - "Configure, `make` and `make install` into a private prefix, read the configuration summary and `objs/`, and run the build on a private port"
  - "Never install over the packaged nginx, and check with `dpkg -V` that you did not; know the Windows build and sys_errlist pages"
sources:
  - title: "nginx: Building nginx from Sources"
    url: https://nginx.org/en/docs/configure.html
  - title: "nginx: download"
    url: https://nginx.org/en/download.html
  - title: "nginx: PGP public keys"
    url: https://nginx.org/en/pgp_keys.html
  - title: "nginx: sys_errlist' is deprecated; use 'strerror' or 'strerror_r' instead"
    url: https://nginx.org/en/docs/sys_errlist.html
  - title: "nginx: Building nginx on the Win32 platform with Visual C"
    url: https://nginx.org/en/docs/howto_build_on_win32.html
  - title: "nginx: nginx for Windows"
    url: https://nginx.org/en/docs/windows.html
  - title: "nginx source: auto/summary (the configuration summary)"
    url: https://github.com/nginx/nginx/blob/master/auto/summary
  - title: "nginx source: auto/lib/pcre/conf (finding PCRE2)"
    url: https://github.com/nginx/nginx/blob/master/auto/lib/pcre/conf
  - title: "nginx source: auto/lib/openssl/conf (finding OpenSSL)"
    url: https://github.com/nginx/nginx/blob/master/auto/lib/openssl/conf
  - title: "nginx source: auto/lib/zlib/conf (finding zlib)"
    url: https://github.com/nginx/nginx/blob/master/auto/lib/zlib/conf
resources:
  - title: "nginx on GitHub"
    url: https://github.com/nginx/nginx
    kind: reference
    note: "The source, with a tag for every release; configure and the auto/ scripts are worth reading when an option does something unexpected."
  - title: "nginx security advisories"
    url: https://nginx.org/en/security_advisories.html
    kind: reference
    note: "Every vulnerability with the versions it affects and the fixed versions: the page a source build makes you watch."
---

## Why build at all

The lab's nginx came from nginx.org's packages, built by nginx.org with the options in `nginx -V`. A source build means running that build yourself. Reasons people do:

- **A module no package carries, compiled in**: a third-party module added with `--add-module`, or a feature that must be in the binary.
- **Different options**: modules removed with `--without-...` for a smaller binary, a different prefix or paths, `--with-debug`, compiler flags for a particular CPU.
- **A different library**: `--with-openssl=path` builds OpenSSL (or another TLS library with the same interface) from its source into nginx, when the system's version lacks something you need.
- **A platform without packages**, or testing a patch before it is released.

What it costs is everything the package did for you: you must watch the [security advisories](https://nginx.org/en/security_advisories.html) and rebuild, retest and redeploy for each one; `apt upgrade` will never touch your build; there is no start script, log rotation or `nginx` user unless you make them. For one missing module, there is a cheaper way: build only that module, as a dynamic module, against the packaged nginx ([the next lesson](third-party-dynamic-modules)). It needs the same tools and the same source, so this lesson is the first half of that one too.

Everything below that downloads or compiles needs the internet and packages the lab does not have; the optional task at the end does it all. Reading along without running it is fine.

## The source and its signature

[nginx.org's download page](https://nginx.org/en/download.html) has three lines: the mainline version (1.31.8, this course's), the stable version (1.30.6) and the legacy one (1.28). Each offers the source as `nginx-1.31.8.tar.gz`, a `pgp` link to its signature, `nginx-1.31.8.tar.gz.asc`, and a Windows build as a zip. The source is also on [GitHub](https://github.com/nginx/nginx), where each release has a tag (`release-1.31.8`). The tarball is what to build from: it is the release, signed.

The signature proves the tarball is the one a developer released. The [PGP keys page](https://nginx.org/en/pgp_keys.html) lists the keys of four nginx developers (Roman Arutyunyan, Sergey Kandaurov, Sergey Budnevitch and Konstantin Pavlov, at `https://nginx.org/keys/arut.key`, `pluknet.key`, `sb.key` and `thresh.key`) and the nginx signing key, which is "used for signing packages and repositories", the key apt already trusts for nginx.org's repository, saved in the lab as `/etc/apt/keyrings/nginx.asc`. A release is signed by one of the developers.

First the tools, for the whole lesson: the compiler, the three libraries' development files, and GnuPG to check signatures.

```sh runnable
sudo apt-get update -q
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -q build-essential libpcre2-dev zlib1g-dev libssl-dev gnupg
```

- **`apt-get update`** refreshes the package lists; **`-q`** makes apt print less, and **`-y`** answers yes to its question before installing.
- **`build-essential`** is Ubuntu's set of tools to compile C: `gcc`, `make`, the C library's headers and a few more.
- **`libpcre2-dev`, `zlib1g-dev`, `libssl-dev`** are the headers and link files of PCRE2, zlib and OpenSSL. The libraries themselves are already installed, since the packaged nginx uses them; building against them needs the `-dev` packages.
- **`gnupg`** is `gpg`, to verify the signature.
- **`env DEBIAN_FRONTEND=noninteractive`** makes sure no package stops to ask a question.

Now the tarball, its signature, and the developers' keys:

```sh runnable
mkdir -p ~/lab/src ~/lab/gnupg && chmod 700 ~/lab/gnupg && cd ~/lab/src
curl -fsS -m 120 -O https://nginx.org/download/nginx-1.31.8.tar.gz -O https://nginx.org/download/nginx-1.31.8.tar.gz.asc
curl -fsS -m 60 https://nginx.org/keys/arut.key https://nginx.org/keys/pluknet.key https://nginx.org/keys/sb.key https://nginx.org/keys/thresh.key | gpg --homedir ~/lab/gnupg --import
```

- **`~/lab/gnupg`** is a keyring for this lesson alone, so nothing is added to your own. `gpg` wants its folder readable only by you, hence `chmod 700`.
- **`curl -fsS -m 120 -O URL -O URL`**: `-O` saves each download under its own name; `-f` fails on an HTTP error instead of saving the error page; `-m` bounds the time.
- **The four `.key` files** are joined into one stream and imported into the keyring.

```console runnable
$ gpg --homedir ~/lab/gnupg --verify nginx-1.31.8.tar.gz.asc nginx-1.31.8.tar.gz
gpg: Signature made Tue 21 Oct 2026 14:05:13 UTC
gpg:                using RSA key …
gpg: Good signature from "…" [unknown]
gpg: WARNING: This key is not certified with a trusted signature!
gpg:          There is no indication that the signature belongs to the owner.
Primary key fingerprint: …
```
<!-- capture: the date, which developer's key signed 1.31.8, its type and fingerprint -->

- **`--verify SIGNATURE FILE`** checks FILE against the detached signature.
- **`Good signature from "..."`** is the line that matters: the file is exactly what the key's owner signed. A changed byte gives `BAD signature` and an exit status of 1.
- **`[unknown]` and the WARNING** are about trust, not the signature: you imported the keys yourself and never told gpg you trust them. You fetched the keys from the same site as the tarball, so the check proves less than it could. Comparing the key's fingerprint with one published somewhere else (a key server, a developer's GitHub profile) closes that gap.

Unpack it and look inside:

```console runnable
$ tar xzf nginx-1.31.8.tar.gz && cd nginx-1.31.8 && ls
CHANGES  CHANGES.ru  LICENSE  README.md  auto  conf  configure  contrib  html  man  src
```
<!-- capture: the top-level files of the 1.31.8 tarball -->

| Entry | What it is |
| --- | --- |
| `configure` | The script you run; a short shell script that runs the pieces in `auto/` |
| `auto/` | configure's scripts: options, compiler tests, one folder per library under `auto/lib`, the module lists |
| `src/` | The C source: `core`, `event`, `http`, `stream`, `mail`, `os` (`unix` and `win32`), `misc` |
| `conf/` | The default configuration files `make install` copies: `nginx.conf`, `mime.types`, `fastcgi_params` and the rest |
| `html/` | The default `index.html` and `50x.html` |
| `man/` | The manual page, `nginx.8` |
| `contrib/` | Extras: Vim syntax files and a few scripts |
| `CHANGES` | Every release's changes; `CHANGES.ru` in Russian |

## The dependencies, and configure without them

configure looks for each library a module needs and stops if one is missing, with a message that names the way out. These are the messages in `auto/lib`, for the three libraries a typical build uses:

| Missing | Needed by | configure stops with |
| --- | --- | --- |
| A C compiler | everything | `./configure: error: C compiler cc is not found` |
| PCRE2 (`libpcre2-dev`) | the rewrite module, regular expressions in `location`, `server_name` and `map` | `./configure: error: the HTTP rewrite module requires the PCRE library.` |
| zlib (`zlib1g-dev`) | the gzip module | `./configure: error: the HTTP gzip module requires the zlib library.` |
| OpenSSL (`libssl-dev`) | `--with-http_ssl_module`, HTTP/3, the mail and stream SSL modules | `./configure: error: SSL modules require the OpenSSL library.` |

Each message goes on with the three ways out, for PCRE: "You can either disable the module by using --without-http_rewrite_module option, or install the PCRE library into the system, or build the PCRE library statically from the source with nginx by using --with-pcre=<path> option." Install the `-dev` package, remove the module, or point configure at the library's source to build it into nginx. Since 1.21.5 nginx uses PCRE2 by default; `--without-pcre2` falls back to the old PCRE library.

## ./configure --help and configure.html

configure prints every option it knows with `--help`, one line each. A few of them:

```console runnable
$ ./configure --help | grep -e '--prefix=' -e '--modules-path' -e '--build=' -e 'image_filter' -e 'add-' -e 'compat' -e '--with-debug'
  --prefix=PATH                      set installation prefix
  --modules-path=PATH                set modules path
  --build=NAME                       set build name
  --with-http_image_filter_module    enable ngx_http_image_filter_module
  --with-http_image_filter_module=dynamic
                                     enable dynamic ngx_http_image_filter_module
  --add-module=PATH                  enable external module
  --add-dynamic-module=PATH          enable dynamic external module
  --with-compat                      dynamic modules compatibility
  --with-debug                       enable debug logging
```
<!-- capture: the help lines; their exact wording and spacing are configure's -->

The help is a list. The page [Building nginx from Sources](https://nginx.org/en/docs/configure.html) explains each option, and is the one to read. Its groups:

| Group | Options | Notes |
| --- | --- | --- |
| Paths | `--prefix=path` (default `/usr/local/nginx`), `--sbin-path`, `--modules-path`, `--conf-path`, `--error-log-path`, `--pid-path`, `--lock-path`, `--http-log-path`, `--http-client-body-temp-path` and the other temporary folders | The prefix "will also be used for all relative paths set by configure ... and in the nginx.conf configuration file". Each other path defaults to a place under it, such as `prefix/sbin/nginx` and `prefix/conf/nginx.conf` |
| Who and what | `--user` (default `nobody`), `--group`, `--build=name` | `--build` names the build: `nginx -v` and `server_tokens build` show it |
| Event methods and features | `--with-select_module`, `--with-poll_module`, `--with-threads`, `--with-file-aio`, `--with-control-api` | Thread pools, asynchronous file I/O; the control API (1.31.5) is mainline only |
| HTTP modules | `--with-http_..._module`, `--without-http_..._module`, `--without-http`, `--without-http-cache` | As [the first lesson](static-and-dynamic-modules) sorted them; `=dynamic` for the ones that allow it |
| Other servers | `--with-mail`, `--with-stream` and their modules, each `=dynamic` too | |
| Your modules | `--add-module=path`, `--add-dynamic-module=path`, `--with-compat` | "enables an external module", "enables an external dynamic module", "enables dynamic modules compatibility" |
| Compiler | `--with-cc=path`, `--with-cpp`, `--with-cc-opt=parameters`, `--with-ld-opt=parameters`, `--with-cpu-opt=cpu` | Extra flags; nginx.org's packages pass the distribution's hardening flags here |
| Libraries | `--without-pcre`, `--with-pcre=path`, `--with-pcre-jit`, `--without-pcre2`, `--with-zlib=path`, `--with-openssl=path`, `--with-openssl-opt`, `--with-libatomic` | A `=path` is the library's **source**, built into nginx statically |
| Debugging | `--with-debug` | "enables the debugging log", which is how `nginx-debug` is built |

Two options on the page are for working on nginx itself: `--with-cpp_test_module` builds a test module, and `--with-google_perftools_module` profiles the workers with Google Performance Tools and is "intended for nginx developers".

## Configure a build

A build that lives entirely in `~/lab/nginx`, with TLS, HTTP/2, stub_status and realip, thread pools, without the uwsgi and scgi modules, and named `lab`:

```sh runnable
cd ~/lab/src/nginx-1.31.8
./configure --prefix=/home/learner/lab/nginx \
    --with-http_ssl_module --with-http_v2_module \
    --with-http_stub_status_module --with-http_realip_module \
    --with-threads \
    --without-http_uwsgi_module --without-http_scgi_module \
    --build=lab > ../configure.log
```

- **`--prefix=/home/learner/lab/nginx`**: every path is under it, so the build installs and runs as the learner, with no `sudo` and nothing outside `~/lab`. It is written out, because configure does not expand `~`.
- **`--with-...`** adds four modules a plain build leaves out and the thread pools; **`--without-...`** removes two it would include.
- **`--build=lab`** names the build.
- **`> ../configure.log`** keeps the long list of checks out of the terminal.

configure tests the compiler and the system for dozens of features, then writes a summary:

```console runnable
$ sed -n '/^Configuration summary/,$p' ../configure.log
Configuration summary
  + using threads
  + using system PCRE2 library
  + using system OpenSSL library
  + using system zlib library

  nginx path prefix: "/home/learner/lab/nginx"
  nginx binary file: "/home/learner/lab/nginx/sbin/nginx"
  nginx modules path: "/home/learner/lab/nginx/modules"
  nginx configuration prefix: "/home/learner/lab/nginx/conf"
  nginx configuration file: "/home/learner/lab/nginx/conf/nginx.conf"
  nginx pid file: "/home/learner/lab/nginx/logs/nginx.pid"
  nginx error log file: "/home/learner/lab/nginx/logs/error.log"
  nginx http access log file: "/home/learner/lab/nginx/logs/access.log"
  nginx http client request body temporary files: "client_body_temp"
  nginx http proxy temporary files: "proxy_temp"
  nginx http fastcgi temporary files: "fastcgi_temp"
```
<!-- capture: the summary; no uwsgi or scgi temporary file lines, since those modules are out -->

`sed -n '/^Configuration summary/,$p'` prints from that line to the end of the file. The summary ([auto/summary](https://github.com/nginx/nginx/blob/master/auto/summary)) says which libraries it found (`system` means the installed one, not a source build) and every path the binary will have compiled in. The temporary folders are relative, so they are under the prefix. The uwsgi and scgi folders are missing, because those modules are not built.

configure wrote its results into `objs/`:

```console runnable
$ ls objs
Makefile  autoconf.err  ngx_auto_config.h  ngx_auto_headers.h  ngx_modules.c  src

$ grep -c '^    &ngx_' objs/ngx_modules.c; grep -A 3 '^char \*ngx_module_names' objs/ngx_modules.c
48
char *ngx_module_names[] = {
    "ngx_core_module",
    "ngx_errlog_module",
    "ngx_conf_module",
```
<!-- capture: the files in objs, the number of static modules, and the first names -->

- **`Makefile`**: the build, with a rule for every source file.
- **`autoconf.err`**: every test configure compiled, and why each failed; the file to read when configure says a library is missing that you know is installed.
- **`ngx_auto_config.h`**: the results as C `#define`s, such as `NGX_HAVE_EPOLL`, `NGX_THREADS` and `NGX_COMPAT`. Modules compiled against this tree see them.
- **`ngx_modules.c`**: the list of every static module, generated from the options. `ngx_modules[]` points at each module's structure and `ngx_module_names[]` holds the names. They are the two lists `dlsym` looked for in [the second lesson](loading-modules) in a dynamic module, which has its own small `ngx_modules.c`.

## make, and make install

```console runnable
$ make -j"$(nproc)" > ../make.log 2>&1; tail -n 1 ../make.log; ls -l objs/nginx
make[1]: Leaving directory '/home/learner/lab/src/nginx-1.31.8'
-rwxr-xr-x 1 learner learner 6203944 Nov 17 10:00 objs/nginx
```
<!-- capture: the last line of make's output, and the binary's size (larger than the packaged one, which is stripped) -->

- **`make`** reads `Makefile` and compiles every file under `src/`, then links them into `objs/nginx`. **`-j"$(nproc)"`** runs one compiler per CPU the node reports.
- nginx compiles with warnings as errors (`-Werror`), so a warning stops the build. A clean build of a release on a supported compiler has none; a third-party module may (the next lesson).
- If a build on an old glibc prints warnings that `sys_errlist` and `sys_nerr` are deprecated, the page [sys_errlist](https://nginx.org/en/docs/sys_errlist.html) explains them: nginx used these lists in signal handlers because `strerror()` and `strerror_r()` "are not async-signal safe", so the warnings were expected and harmless. A build on Ubuntu 26.04 does not print them.

The new binary describes itself:

```console runnable
$ objs/nginx -V 2>&1 | head -n 2; objs/nginx -V 2>&1 | tail -n 1
nginx version: nginx/1.31.8 (lab)
built by gcc 15.2.0 (Ubuntu 15.2.0-4ubuntu4)
configure arguments: --prefix=/home/learner/lab/nginx --with-http_ssl_module --with-http_v2_module --with-http_stub_status_module --with-http_realip_module --with-threads --without-http_uwsgi_module --without-http_scgi_module --build=lab
```
<!-- capture: the version line with the build name, the compiler, and the configure arguments -->

`(lab)` is the build name. **`make install`** copies the binary, the configuration files and the HTML into the prefix, creating the folders:

```console runnable
$ make install > ../install.log; ls ~/lab/nginx ~/lab/nginx/sbin
/home/learner/lab/nginx:
conf  html  logs  sbin

/home/learner/lab/nginx/sbin:
nginx
```

`conf/` has `nginx.conf` and the rest, each with a `.default` copy that `make install` refreshes and never `nginx.conf` itself, once it exists. No `modules/`: this build has no dynamic module.
<!-- capture: the folders make install creates under the prefix -->

```warning Never install over the packaged nginx
A source build with `--prefix=/etc/nginx --sbin-path=/usr/sbin/nginx` and `sudo make install` writes over files that `dpkg` owns. The package database no longer matches the disk, the module packages may refuse to load ("not binary compatible"), and the next `apt upgrade` silently puts the packaged binary back. Build into a prefix of your own, as here, or into `/usr/local/nginx`, the default, never into a package's paths.
```

`dpkg -V` checks a package's files against the checksums it shipped, and prints a line for each file that differs:

```console runnable
$ dpkg -V nginx | grep -c /usr/sbin/; nginx -v
0
nginx version: nginx/1.31.8
```

`0`: neither `/usr/sbin/nginx` nor `nginx-debug` changed. `nginx -v` still runs the packaged binary, the first on the `PATH`; the build answers only to its full path.

## Run it beside the packaged nginx

The default `conf/nginx.conf` from the source tree listens on port 80, which the system nginx has, and which a learner may not open anyway. Move it to a private port and test it:

```console runnable
$ sed -i 's/^\( *listen  *\)80;/\1127.0.0.1:8093;/' ~/lab/nginx/conf/nginx.conf; grep -n 'listen' ~/lab/nginx/conf/nginx.conf | head -n 1
36:        listen       127.0.0.1:8093;

$ ~/lab/nginx/sbin/nginx -t
nginx: the configuration file /home/learner/lab/nginx/conf/nginx.conf syntax is ok
nginx: configuration file /home/learner/lab/nginx/conf/nginx.conf test is successful
```
<!-- capture: the line number of the first listen in the default nginx.conf -->

- **The `sed`** keeps the spaces before the port (`\1`) and replaces `80;` with `127.0.0.1:8093;`, only on a line that is just a `listen ... 80;`, not the commented examples.
- **No `-p`, `-c` or `-e`**: every path compiled into this binary is under `~/lab/nginx`, writable by the learner. The private instances of [[installing-and-running]] needed those switches because they ran the packaged binary, whose compiled-in paths belong to root. They still work here, to run the same binary on another tree.
- **No `user` warning**: the default file's `#user  nobody;` is a comment.

Start it, ask it, stop it:

```console runnable
$ ~/lab/nginx/sbin/nginx; curl -sS -m 10 -I http://127.0.0.1:8093/ | head -n 2; ps -o user=,args= -C nginx | grep '^learner'
HTTP/1.1 200 OK
Server: nginx/1.31.8
learner  nginx: master process /home/learner/lab/nginx/sbin/nginx
learner  nginx: worker process

$ ~/lab/nginx/sbin/nginx -s quit
```
<!-- capture: the headers, and the learner's master and worker in ps (the default nginx.conf has worker_processes 1) -->

- **`Server: nginx/1.31.8`** without `(lab)`: `server_tokens` is `on` by default, which sends the version; `server_tokens build;` would add the build name.
- **`ps -o user=,args= -C nginx`** lists the processes named `nginx` with their owner and command line, and `grep '^learner'` keeps the learner's. The system's master is root's and its workers are `nginx`'s.
- **`-s quit`** reads the pid file compiled into this binary, `~/lab/nginx/logs/nginx.pid`, so it signals the private master and never the system one.

## Other platforms

The same `configure` builds nginx on the BSDs, macOS, Solaris and other Unix systems. Windows is different: [Building nginx on the Win32 platform with Visual C](https://nginx.org/en/docs/howto_build_on_win32.html) needs Microsoft Visual C (Visual Studio "8, 10, 17 are known to work"), MSYS or MSYS2, Perl (to build OpenSSL) and the sources of PCRE, zlib and OpenSSL, runs `auto/configure` with `--with-cc=cl` and a long list of paths, and builds with `nmake`. The lab is Linux, and nginx.org's download page has ready Windows builds anyway. [nginx for Windows](https://nginx.org/en/docs/windows.html) calls itself a beta: only one worker "actually does any work", only `select()` and `poll()` are used, UDP and QUIC are not supported, and the XSLT, image filter, GeoIP and Perl modules are missing. It is for development, not production.

```mistakes
- **Building without checking the signature.** `gpg --verify` takes a second; a tampered tarball compiles just as well.
- **Running configure without the `-dev` packages.** It stops with the library's name; install `libpcre2-dev`, `zlib1g-dev` or `libssl-dev`, or remove the module that needs it.
- **Writing `~` in `--prefix`.** Neither the shell nor configure expands `~` after `--prefix=`; write `/home/learner/...` or `$HOME/...`.
- **`sudo make install` with package paths.** It overwrites the packaged nginx behind dpkg's back.
- **Forgetting the build after it works.** Every nginx security release means a rebuild; a source build nobody rebuilds is the oldest nginx in the company.
```

## Practice

```quiz
id: bs-why-not
question: "You need one third-party module that nginx.org does not package, on servers that run nginx.org's nginx. What is usually the better choice?"
options:
  - text: "Build only that module as a dynamic module against the packaged nginx, and keep installing nginx from packages"
    correct: true
  - "Build the whole of nginx from source with --add-module"
  - "Copy the module's .so from a Debian package"
  - "Switch to the Ubuntu archive's nginx"
explain: "A full source build makes you the packager of every security release; a dynamic module is one file to rebuild at each upgrade."
```

```quiz
id: bs-signature
question: "`gpg --verify` says `Good signature` and then `WARNING: This key is not certified with a trusted signature!`. What does it mean?"
options:
  - text: "The tarball matches what the key's owner signed; gpg only notes that you never marked the key as trusted"
    correct: true
  - "The signature is bad"
  - "The tarball was changed after signing"
  - "The key has expired"
explain: "A bad signature says BAD and exits 1. To trust the key itself, compare its fingerprint with one published elsewhere."
```

```quiz
id: bs-pcre
question: "configure stops with `the HTTP rewrite module requires the PCRE library.` Which fixes work? Choose all that apply."
options:
  - text: "Install libpcre2-dev"
    correct: true
  - text: "Pass --with-pcre=path to PCRE2's source, to build it into nginx"
    correct: true
  - text: "Pass --without-http_rewrite_module, if you need neither rewrite nor regular expressions"
    correct: true
  - "Pass --with-pcre-jit"
explain: "These are the three ways out the message itself names. --with-pcre-jit only adds JIT to a PCRE that is found."
```

```quiz
id: bs-prefix
question: "A build was configured with `--prefix=/home/learner/lab/nginx` and nothing else about paths. Where does `~/lab/nginx/sbin/nginx` read its configuration and write its pid without -c or -p?"
options:
  - text: "/home/learner/lab/nginx/conf/nginx.conf and /home/learner/lab/nginx/logs/nginx.pid"
    correct: true
  - "/etc/nginx/nginx.conf and /run/nginx.pid"
  - "./nginx.conf and ./nginx.pid in the current folder"
  - "/usr/local/nginx/conf/nginx.conf"
explain: "Every default path is under the prefix unless an option sets it, as the configuration summary lists."
```

```quiz
id: bs-objs
question: "Which file in `objs/` lists the static modules of a build?"
options:
  - text: "ngx_modules.c"
    correct: true
  - "Makefile"
  - "autoconf.err"
  - "ngx_auto_headers.h"
explain: "It holds ngx_modules[] and ngx_module_names[]; a dynamic module carries the same two lists."
```

```quiz
id: bs-install-over
question: "Why must a source build never be installed over `/usr/sbin/nginx`? Choose all that apply."
options:
  - text: "dpkg owns the file, so the next upgrade puts the packaged binary back"
    correct: true
  - text: "The module packages, built for nginx.org's binary, may refuse to load into yours"
    correct: true
  - text: "dpkg -V nginx then reports the file as changed, and nobody knows which build is running"
    correct: true
  - "nginx refuses to start from /usr/sbin unless it was installed by a package"
explain: "Keep your build in its own prefix and run it by its full path."
```

```task
id: bs-configure-task
title: A configure line for an edge proxy
goal: |
  Write `/home/learner/lab/configure.sh`, a script that, run from the top of an nginx source tree, runs `./configure` (relative to the folder it is run from; no `cd`) for this build:

  - installed under `/opt/edge`, with the configuration file at `/etc/edge/nginx.conf`
  - workers running as user `edge` and group `edge`
  - the SSL, HTTP/2, stub_status and realip modules, and thread pools
  - the stream module as a dynamic module, and dynamic module compatibility
  - without the uwsgi, scgi, gRPC and memcached modules
  - the build name `edge1`

  The checks run your script with a stand-in `./configure` that prints the arguments it gets, so no source tree or compiler is needed.
hints:
  - "configure.html names every option: `--prefix=`, `--conf-path=`, `--user=`, `--group=`, `--build=`."
  - "A module built by default is removed with `--without-http_..._module`; the gRPC one is `--without-http_grpc_module`."
  - "Stream as a dynamic module is `--with-stream=dynamic`; compatibility is `--with-compat`."
  - "Break the long line with a backslash at the end of each line."
checks:
  - name: The script runs ./configure
    run: |
      @include shared/configure-stub.sh
      args /home/learner/lab/configure.sh | grep -q -- '^--' && echo runs || echo "no arguments reached ./configure"
    expect: "runs"
  - name: The paths
    run: |
      @include shared/configure-stub.sh
      args /home/learner/lab/configure.sh | grep -x -e '--prefix=/opt/edge' -e '--conf-path=/etc/edge/nginx.conf' | LC_ALL=C sort
    expect: |
      --conf-path=/etc/edge/nginx.conf
      --prefix=/opt/edge
  - name: The user and group
    run: |
      @include shared/configure-stub.sh
      args /home/learner/lab/configure.sh | grep -x -e '--user=edge' -e '--group=edge' | LC_ALL=C sort
    expect: |
      --group=edge
      --user=edge
  - name: The modules and threads it adds
    run: |
      @include shared/configure-stub.sh
      args /home/learner/lab/configure.sh | grep -x -e '--with-http_ssl_module' -e '--with-http_v2_module' -e '--with-http_stub_status_module' -e '--with-http_realip_module' -e '--with-threads' | LC_ALL=C sort
    expect: |
      --with-http_realip_module
      --with-http_ssl_module
      --with-http_stub_status_module
      --with-http_v2_module
      --with-threads
  - name: Stream as a dynamic module, and compatibility
    run: |
      @include shared/configure-stub.sh
      args /home/learner/lab/configure.sh | grep -x -e '--with-stream=dynamic' -e '--with-compat' | LC_ALL=C sort
    expect: |
      --with-compat
      --with-stream=dynamic
  - name: The four modules it removes
    run: |
      @include shared/configure-stub.sh
      args /home/learner/lab/configure.sh | grep -x -e '--without-http_uwsgi_module' -e '--without-http_scgi_module' -e '--without-http_grpc_module' -e '--without-http_memcached_module' | LC_ALL=C sort
    expect: |
      --without-http_grpc_module
      --without-http_memcached_module
      --without-http_scgi_module
      --without-http_uwsgi_module
  - name: The build name
    run: |
      @include shared/configure-stub.sh
      args /home/learner/lab/configure.sh | grep -x -e '--build=edge1'
    expect: "--build=edge1"
solution: |
  cat > ~/lab/configure.sh <<'EOF'
  ./configure --prefix=/opt/edge \
      --conf-path=/etc/edge/nginx.conf \
      --user=edge --group=edge \
      --with-http_ssl_module --with-http_v2_module \
      --with-http_stub_status_module --with-http_realip_module \
      --with-threads \
      --with-stream=dynamic --with-compat \
      --without-http_uwsgi_module --without-http_scgi_module \
      --without-http_grpc_module --without-http_memcached_module \
      --build=edge1
  EOF
  cat ~/lab/configure.sh
```

```task
id: bs-build-task
title: Build and run your own nginx
optional: true
goal: |
  Needs the internet; the setup installs the compiler and libraries, which takes a few minutes. Download nginx 1.31.8 and its signature from nginx.org, verify it with the developers' keys, and build it with `--prefix=/home/learner/lab/nginx` and the SSL, HTTP/2 and stub_status modules. Install it into that prefix (never over the packaged nginx), give it a configuration that listens on `127.0.0.1:8093` and answers `/status` with `stub_status`, and start it as the learner.
hints:
  - "The lesson's commands, in order: download with `curl -fsS -O`, import the four keys, `gpg --verify`, `tar xzf`, `./configure ...`, `make`, `make install`."
  - "The configuration needs only `events {}` and an `http` block with one server: `listen 127.0.0.1:8093;` and `location = /status { stub_status; }`. Every other path defaults to the prefix."
  - "Start it with `~/lab/nginx/sbin/nginx`, after `~/lab/nginx/sbin/nginx -t`."
setup: |
  sudo apt-get update -q > /dev/null
  sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -q build-essential libpcre2-dev zlib1g-dev libssl-dev gnupg > /dev/null
checks:
  - name: The build's prefix is ~/lab/nginx
    run: /home/learner/lab/nginx/sbin/nginx -V 2>&1 | grep -o -- '--prefix=[^ ]*'
    expect: "--prefix=/home/learner/lab/nginx"
  - name: It is nginx 1.31.8
    run: /home/learner/lab/nginx/sbin/nginx -v 2>&1
    match: 'nginx version: nginx/1\.31\.8( \(.*\))?'
  - name: The running master is your build, as the learner
    run: |
      p=$(cat /home/learner/lab/nginx/logs/nginx.pid 2>/dev/null); if [ -n "$p" ]; then echo "$(ps -o user= -p $p | tr -d ' ') $(readlink /proc/$p/exe)"; else echo "no pid file in ~/lab/nginx/logs"; fi
    expect: "learner /home/learner/lab/nginx/sbin/nginx"
    within: 20
  - name: /status answers on 8093
    run: curl -sS -m 10 http://127.0.0.1:8093/status | head -n 1
    match: 'Active connections: [0-9]+'
  - name: The packaged nginx is untouched
    run: dpkg -V nginx | grep -c /usr/sbin/
    expect: "0"
solution: |
  mkdir -p ~/lab/src ~/lab/gnupg && chmod 700 ~/lab/gnupg && cd ~/lab/src
  curl -fsS -m 120 -O https://nginx.org/download/nginx-1.31.8.tar.gz -O https://nginx.org/download/nginx-1.31.8.tar.gz.asc
  curl -fsS -m 60 https://nginx.org/keys/arut.key https://nginx.org/keys/pluknet.key https://nginx.org/keys/sb.key https://nginx.org/keys/thresh.key | gpg --homedir ~/lab/gnupg --import
  gpg --homedir ~/lab/gnupg --verify nginx-1.31.8.tar.gz.asc nginx-1.31.8.tar.gz && tar xzf nginx-1.31.8.tar.gz
  cd ~/lab/src/nginx-1.31.8
  ./configure --prefix=/home/learner/lab/nginx --with-http_ssl_module --with-http_v2_module --with-http_stub_status_module > ../configure.log && make -j"$(nproc)" > ../make.log 2>&1 && make install > ../install.log
  tee ~/lab/nginx/conf/nginx.conf > /dev/null <<'EOF'
  worker_processes  1;

  events {
      worker_connections  64;
  }

  http {
      include       mime.types;
      default_type  application/octet-stream;

      server {
          listen  127.0.0.1:8093;
          root    html;

          location = /status {
              stub_status;
          }
      }
  }
  EOF
  ~/lab/nginx/sbin/nginx -t && ~/lab/nginx/sbin/nginx
  cd
  curl -sS -m 10 http://127.0.0.1:8093/status
```
