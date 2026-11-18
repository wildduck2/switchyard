---
id: the-nginx-command
title: The nginx command
summary: "Every switch of the nginx binary: -h for the list, -v and -V for the version and how this build was configured, -t to test a configuration and the files it opens, -T to test and print every file it read, -q to keep a passing test quiet, -c for another configuration file, -g for directives on the command line, and a first look at -p, -e, -s and the 1.31.5 -l. See why a test needs sudo, and why -g cannot set what the file already sets."
minutes: 40
objectives:
  - List nginx's command-line switches with `-h`, and read the manual page's files and exit status
  - "Read `nginx -V`: the compiler, the TLS library and every configure argument, and what each path argument means"
  - Test a configuration with `-t`, say what it checks besides syntax, and read why it fails without sudo
  - Print every file nginx reads with `-T`, and keep a passing test silent with `-q`
  - Use `-c` with a relative or absolute file, and `-g` for directives the file does not set
  - Say what `-p`, `-e`, `-s` and `-l` are for
sources:
  - title: "nginx: Command-line parameters"
    url: https://nginx.org/en/docs/switches.html
  - title: "nginx: Beginner's Guide"
    url: https://nginx.org/en/docs/beginners_guide.html
  - title: "nginx manual page, nginx(8)"
    url: https://github.com/nginx/nginx/blob/master/docs/man/nginx.8
  - title: "nginx source: src/core/nginx.c (the switches)"
    url: https://github.com/nginx/nginx/blob/master/src/core/nginx.c
  - title: "pkg-oss: the configure arguments of nginx.org's packages (debian/Makefile)"
    url: https://github.com/nginx/pkg-oss/blob/master/debian/Makefile
  - title: "Ubuntu Server docs: How to use nginx modules"
    url: https://ubuntu.com/server/docs/how-to/web-services/use-nginx-modules/
  - title: "nginx: Building nginx from Sources"
    url: https://nginx.org/en/docs/configure.html
resources:
  - title: "nginx: CHANGES"
    url: https://nginx.org/en/CHANGES
    kind: reference
    note: "Where -T (1.9.2), -e (1.19.5) and -l (1.31.5) appear."
---

## The list

The [Beginner's Guide](https://nginx.org/en/docs/beginners_guide.html) starts simply: "To start nginx, run the executable file. Once nginx is started, it can be controlled by invoking the executable with the `-s` parameter." Everything else the binary does, it does through a handful of switches, which `-h` (or `-?`) lists:

```console runnable
$ nginx -h
nginx version: nginx/1.31.8
Usage: nginx [-?hvVtTq] [-s signal] [-p prefix]
             [-e filename] [-c filename] [-g directives] [-l address]

Options:
  -?,-h         : this help
  -v            : show version and exit
  -V            : show version and configure options then exit
  -t            : test configuration and exit
  -T            : test configuration, dump it and exit
  -q            : suppress non-error messages during configuration testing
  -s signal     : send signal to a master process: stop, quit, reopen, reload
  -p prefix     : set prefix path (default: /etc/nginx/)
  -e filename   : set error log file (default: /var/log/nginx/error.log)
  -c filename   : set configuration file (default: /etc/nginx/nginx.conf)
  -g directives : set global directives out of configuration file
  -l address    : set control API listen address
```
<!-- capture: the help text, in particular the -l line and the Usage line, which this build has because it is configured --with-control-api -->

The defaults in brackets are this build's: nginx.org's package configured them, and a source build with no options would say `/usr/local/nginx/` and `conf/nginx.conf` instead. [Command-line parameters](https://nginx.org/en/docs/switches.html) documents each switch, and the manual page says the same with this build's paths filled in:

```console runnable
$ man -P cat 8 nginx | sed -n '/^FILES/,/^SEE ALSO/p'
FILES
     /run/nginx.pid
             Contains the process ID of nginx.  The contents of this file are
             not sensitive, so it can be world-readable.

     /etc/nginx/nginx.conf
             The main configuration file.

     /var/log/nginx/error.log
             Error log file.

EXIT STATUS
     Exit status is 0 on success, or 1 if the command fails.

SEE ALSO
```
<!-- capture: the man page's FILES and EXIT STATUS sections as this package installs them -->

`man -P cat` prints the page without a pager, and `sed -n '/^FILES/,/^SEE ALSO/p'` keeps the lines from the `FILES` heading to `SEE ALSO`. **Exit status 0 on success, 1 on failure** holds for every switch, which is what makes `nginx -t && nginx -s reload` work in scripts.

## -v and -V

```console runnable
$ nginx -v
nginx version: nginx/1.31.8

$ nginx -V 2>&1 | head -4
nginx version: nginx/1.31.8
built by gcc 15.2.0 (Ubuntu 15.2.0-4ubuntu4)
built with OpenSSL 3.5.3 16 Sep 2025
TLS SNI support enabled
```
<!-- capture: the compiler, the OpenSSL nginx was built with, and whether a "(running with OpenSSL ...)" part follows because the node's library differs -->

Both print on **standard error**, so piping them needs `2>&1`. `-V` adds:

- **`built by gcc ...`**: the compiler and its version.
- **`built with OpenSSL ...`**: the TLS library nginx was compiled against. When the library the system loads at run time is a different version, the line ends `(running with OpenSSL ...)`; some features depend on it, such as 0-RTT in QUIC (1.29.1), which needs OpenSSL 3.5.1 or newer ([[http2-and-http3]], [[tls-in-nginx]]).
- **`TLS SNI support enabled`**: several certificates on one address work, chosen by the name the client asks for.
- **`configure arguments: ...`**, the long line, with every option the build was configured with. One per line:

```console runnable
$ nginx -V 2>&1 | tr ' ' '\n' | grep '^--' | grep -v -e '^--with-cc-opt' -e '^--with-ld-opt'
--prefix=/etc/nginx
--sbin-path=/usr/sbin/nginx
--modules-path=/usr/lib/nginx/modules
--conf-path=/etc/nginx/nginx.conf
--error-log-path=/var/log/nginx/error.log
--http-log-path=/var/log/nginx/access.log
--pid-path=/run/nginx.pid
--lock-path=/run/nginx.lock
--http-client-body-temp-path=/var/cache/nginx/client_temp
--http-proxy-temp-path=/var/cache/nginx/proxy_temp
--http-fastcgi-temp-path=/var/cache/nginx/fastcgi_temp
--http-uwsgi-temp-path=/var/cache/nginx/uwsgi_temp
--http-scgi-temp-path=/var/cache/nginx/scgi_temp
--user=nginx
--group=nginx
--with-compat
--with-control-api
--with-file-aio
--with-threads
--with-http_addition_module
--with-http_auth_request_module
--with-http_dav_module
--with-http_flv_module
--with-http_gunzip_module
--with-http_gzip_static_module
--with-http_json_module
--with-http_mp4_module
--with-http_random_index_module
--with-http_realip_module
--with-http_secure_link_module
--with-http_slice_module
--with-http_ssl_module
--with-http_stub_status_module
--with-http_sub_module
--with-http_v2_module
--with-http_v3_module
--with-mail
--with-mail_ssl_module
--with-stream
--with-stream_realip_module
--with-stream_ssl_module
--with-stream_ssl_preread_module
```
<!-- capture: the configure arguments; nginx.org's packaging Makefile on master lists these, --with-control-api and --with-http_json_module among them -->

`tr ' ' '\n'` puts each word on a line, `grep '^--'` keeps the options, and the last `grep -v` drops the compiler and linker flags, which have spaces of their own. They fall in three groups:

| Arguments | What they set |
| --- | --- |
| `--prefix=/etc/nginx` | The **prefix**: the directory relative paths in the configuration resolve against, and the default of `-p` |
| `--sbin-path`, `--modules-path` | Where `make install` puts the binary and the dynamic modules |
| `--conf-path`, `--error-log-path`, `--http-log-path`, `--pid-path`, `--lock-path` | The defaults of the configuration file, the error log, the access log, `pid` and `lock_file`, compiled in as absolute paths |
| `--http-*-temp-path` | The defaults of `client_body_temp_path` and the four other temporary folders |
| `--user=nginx --group=nginx` | Who the workers run as when nginx starts as root and the file has no `user` line |
| `--with-compat` | Dynamic modules built separately with the same options load into this binary ([[modules-and-building-from-source]]) |
| `--with-...` | The modules and features compiled in that a plain build leaves out: HTTP/2 and HTTP/3, TLS, `stream`, `mail`, thread pools, the json module (1.31.5) and the control API (1.31.5) |

The modules a plain build includes by default, such as gzip, proxy and rewrite, are not listed: [Building nginx from Sources](https://nginx.org/en/docs/configure.html) names them with `--without-...` options, and none appears here, so all are in. Ubuntu's docs give a shorter way to see the modules alone:

```console runnable
$ nginx -V 2>&1 | tr -- - '\n' | grep _module | head -5
http_addition_module 
http_auth_request_module 
http_dav_module 
http_flv_module 
http_gunzip_module 
```

`tr -- - '\n'` turns every dash into a line break (the `--` ends `tr`'s own options), so each `--with-..._module` ends up on a line of its own, with its trailing space. The dynamic modules in `/usr/lib/nginx/modules` are not in the list: they are separate builds, and only a `load_module` line brings them in.

The debug binary differs by one argument:

```console runnable
$ nginx-debug -V 2>&1 | tr ' ' '\n' | grep -x -- --with-debug
--with-debug

$ nginx -V 2>&1 | tr ' ' '\n' | grep -cx -- --with-debug
0
```

`grep -x` matches whole lines only and `-c` counts them: `--with-debug` is in the debug binary's arguments and not in the plain one's.

## -t: test the configuration

`-t` reads the configuration, checks it and exits. "nginx checks the configuration for correct syntax, and then tries to open files referred in the configuration": it is not only a syntax check.

```console runnable
$ sudo nginx -t; echo "exit $?"
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
exit 0

$ echo 'include /etc/nginx/missing.conf;' | sudo tee /etc/nginx/conf.d/probe.conf > /dev/null; sudo nginx -t; echo "exit $?"
nginx: [emerg] open() "/etc/nginx/missing.conf" failed (2: No such file or directory) in /etc/nginx/conf.d/probe.conf:1
nginx: configuration file /etc/nginx/nginx.conf test failed
exit 1

$ sudo rm /etc/nginx/conf.d/probe.conf
```

- **`syntax is ok`**, then **`test is successful`**: two stages, the parse and then everything nginx opens when it applies a configuration.
- The probe's **`include`** of a file that does not exist fails at **`[emerg]`**, with the error from `open()` and the place: `/etc/nginx/conf.d/probe.conf:1`. A pattern such as `include conf.d/*.conf;` that matches nothing is not an error; a plain name that does not exist is.
- **Exit 1** on failure, 0 on success.

`-t` does not touch the running nginx: the master goes on serving with what it loaded, whatever the files now say. The same test runs inside every reload, but [[what-nginx-is]] showed why to run it first: a failed reload says so only in the error log.

### Why the test needs sudo

The same test as the learner:

```console runnable
$ nginx -t; echo "exit $?"
nginx: [alert] could not open error log file: open() "/var/log/nginx/error.log" failed (13: Permission denied)
2026/11/16 10:00:00 [warn] 2301#2301: the "user" directive makes sense only if the master process runs with super-user privileges, ignored in /etc/nginx/nginx.conf:2
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
2026/11/16 10:00:00 [emerg] 2301#2301: open() "/run/nginx.pid" failed (13: Permission denied)
nginx: configuration file /etc/nginx/nginx.conf test failed
exit 1
```
<!-- capture: the learner's nginx -t: the alert, the warn on user (and its line number), the emerg on the pid file -->

Line by line, this is everything nginx does before it reads a single directive, and then some:

- **`[alert] could not open error log file`**: the very first thing nginx does, with any switch but `-v`, `-V` and `-h`, is to open the error log compiled into it, `/var/log/nginx/error.log`, so it has somewhere to write about the configuration before it has read it. The learner can read that file but not write it. nginx goes on, writing to the terminal instead, which is why the next lines carry the error log's own format: a time, a level, `PID#thread:`.
- **`[warn] the "user" directive makes sense only if the master process runs with super-user privileges, ignored`**: `user nginx;` is on line 2, and a process that is not root cannot become another user.
- **`syntax is ok`**: the parse succeeded.
- **`[emerg] open() "/run/nginx.pid" failed (13: Permission denied)`**: the test checks that it could create the pid file, in `/run`, which only root may write. The test stops at the first thing it cannot open.

None of this is wrong with the configuration: it is the test running as a user the configuration was not written for. The next lesson writes a configuration for exactly that user.

## -T: test and print

`-T` (1.9.2) is "same as -t, but additionally dump configuration files to standard output": every file nginx read, in the order it read them, each under a header:

```console runnable
$ sudo nginx -T 2>/dev/null | grep '^# configuration file'
# configuration file /etc/nginx/nginx.conf:
# configuration file /etc/nginx/mime.types:
# configuration file /etc/nginx/conf.d/default.conf:

$ sudo nginx -T 2>/dev/null | grep -n 'listen'
109:        listen       80;
```
<!-- capture: the line number of listen in the dump -->

The test's own messages go to standard error, which `2>/dev/null` drops, and the dump to standard output. `-T` answers "what does nginx actually read?", with every `include` expanded: on a server with dozens of files it is the one place to search them all, and [[the-configuration-language]] reads a whole dump. It prints the files' text, comments and all, not the configuration as nginx understood it: a directive set twice appears twice. A configuration that fails the test prints no dump at all, only the error. Treat the dump as secret: it shows every file nginx reads, which can include passwords in `proxy_set_header` lines and the paths to private keys.

## -q: quiet

```console runnable
$ sudo nginx -t -q; echo "exit $?"
exit 0
```

`-q` drops the messages a passing test prints and keeps the errors. A script or a monitoring check can then treat any output as a problem.

## -c: another configuration file

`-c file` reads that file instead of `/etc/nginx/nginx.conf`. A relative name resolves against the **prefix**, not against the directory you are in:

```console runnable
$ cd /tmp && sudo nginx -t -c nginx.conf; cd
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

From `/tmp`, `nginx.conf` still meant `/etc/nginx/nginx.conf`, because the prefix is `/etc/nginx/`. A file the main configuration `include`s with a relative name resolves against the directory of the main configuration file instead. With a test file elsewhere, give its absolute path, or a prefix with `-p`, which the next lesson does.

## -g: directives on the command line

`-g` sets "global configuration directives", ones in the `main` context, from the command line, as if they came first in the file:

```console runnable
$ sudo nginx -t -q -g 'worker_rlimit_nofile 4096;'; echo "exit $?"
exit 0

$ sudo nginx -t -q -g 'worker_processes 2;'; echo "exit $?"
nginx: [emerg] "worker_processes" directive is duplicate in /etc/nginx/nginx.conf:3
exit 1
```
<!-- capture: the line number of worker_processes in the stock file -->

- **`worker_rlimit_nofile 4096;`** is not in the file, so it is simply added: the test passes. The quotes keep the `;` from the shell, and each directive needs its own `;`.
- **`worker_processes 2;`** is in the file already, on line 3. nginx reads the `-g` directives first and the file after, so the file's line is the duplicate. `-g` cannot override the file; it can only add to it.

The commonest `-g` in the world is the official Docker image's command, `nginx -g 'daemon off;'`, which keeps nginx in the foreground for the container runtime and works because the image's `nginx.conf` does not set `daemon` ([[nginx-in-containers]]; this module's last lesson runs it).

## -p, -e, -s and -l

The other switches each get their own place:

- **`-p prefix`** sets "a directory that will keep server files", the base for relative paths in the configuration; the default is `/etc/nginx/` here. The next lesson builds a whole nginx under a prefix of its own.
- **`-e file`** (1.19.5) uses "an alternative error log file to store the log instead of a default file", and "The special value stderr selects the standard error file". It replaces the compiled-in log that the learner's test above could not open; the next lesson uses it.
- **`-s signal`** sends `stop`, `quit`, `reopen` or `reload` to a running master, which the lesson on signals takes apart.
- **`-l address`** (1.31.5) enables "nginx control REST API on a specified UNIX-domain socket or port". The page notes: "Since version 1.29.8 and prior to version 1.31.5, this parameter was available as part of our commercial subscription", NGINX Plus. It exists only in builds configured `--with-control-api`, as this one is; the course does not run it.

```mistakes
- **Running `nginx -t` without sudo and believing the errors.** They are about the user, not the configuration; test as the user nginx runs as.
- **Reading `nginx -v` with a pipe and getting nothing.** It prints on standard error: `nginx -v 2>&1`.
- **Expecting `-g` to override a directive in the file.** It is a duplicate; `-g` only adds what the file does not set.
- **Giving `-c` a name relative to the current directory.** It resolves against the prefix.
- **Pasting `nginx -T` output into a public issue.** It contains every file, secrets included.
- **Treating `-t` as a syntax check only.** It also opens the files the configuration names, so a missing certificate or include fails it.
```

## Practice

```quiz
id: nc-t-opens
question: "Besides the syntax, what does `nginx -t` check?"
options:
  - text: "That the files the configuration refers to can be opened"
    correct: true
  - text: "That the running nginx has loaded the same configuration"
    why: "-t never talks to the running nginx."
  - text: "That the back ends answer"
    why: "nginx does not connect to back ends when testing."
  - text: "Nothing else"
explain: "A missing include, certificate or log directory fails the test."
```

```quiz
id: nc-g-dup
question: "nginx.conf sets `worker_processes auto;`. What does `nginx -t -g 'worker_processes 2;'` print?"
options:
  - text: "An emerg: \"worker_processes\" directive is duplicate, pointing at the line in nginx.conf"
    correct: true
  - text: "It passes, and 2 workers are used"
    why: "-g cannot override the file."
  - text: "It passes, and auto is used"
  - text: "An emerg pointing at the command line"
    why: "The -g directives are read first, so the file's line is the duplicate."
explain: "-g adds main-context directives the file does not set."
```

```quiz
id: nc-v-stderr
question: "`nginx -V | grep http_v3` prints nothing, though the build has HTTP/3. Why?"
options:
  - text: "nginx -V prints on standard error, and the pipe carries only standard output"
    correct: true
  - text: "HTTP/3 is a dynamic module"
  - text: "grep needs -i"
  - text: "-V prints only the version"
    why: "That is -v; -V adds the compiler, the TLS library and the configure arguments."
explain: "Use `nginx -V 2>&1 | grep http_v3`."
```

```quiz
id: nc-prefix
question: "In this build, which of these depends on the prefix, /etc/nginx/?"
options:
  - text: "A relative path in the configuration, such as `load_module modules/x.so`"
    correct: true
  - text: "The pid file's default, /run/nginx.pid"
    why: "It was compiled in as an absolute path."
  - text: "The error log's default, /var/log/nginx/error.log"
    why: "Absolute too."
  - text: "Where `nginx -t` looks for nginx.conf when no -c is given"
    why: "--conf-path=/etc/nginx/nginx.conf is absolute: it stays there whatever the prefix."
explain: "Only relative paths resolve against the prefix; the package compiled its defaults as absolute paths."
```

```task
id: nc-pid-path
title: What the build compiled in
goal: |
  From `nginx -V`, write the configure argument that sets the pid file's default, the whole argument as `-V` prints it (`--...=...`), to `~/lab/pid-path.txt`, and the one that sets the prefix to `~/lab/prefix.txt`.
hints:
  - "`nginx -V 2>&1 | tr ' ' '\\n'` puts each argument on its own line."
  - "`grep '^--pid-path='` keeps one of them."
checks:
  - name: pid-path.txt has the pid path argument
    run: cat /home/learner/lab/pid-path.txt
    expect: --pid-path=/run/nginx.pid
  - name: prefix.txt has the prefix argument
    run: cat /home/learner/lab/prefix.txt
    expect: --prefix=/etc/nginx
solution: |
  nginx -V 2>&1 | tr ' ' '\n' | grep '^--pid-path=' > ~/lab/pid-path.txt
  nginx -V 2>&1 | tr ' ' '\n' | grep '^--prefix=' > ~/lab/prefix.txt
```

```task
id: nc-dump-files
title: Every file nginx reads
goal: |
  A file `/etc/nginx/conf.d/extra.conf` has been added. With `nginx -T`, write the path of every file nginx reads, in the order it reads them, one per line and nothing else, to `~/lab/files.txt`.
setup: |
  printf '# an extra file, read inside http\n' | sudo tee /etc/nginx/conf.d/extra.conf > /dev/null
hints:
  - "`sudo nginx -T 2>/dev/null` prints each file under a line `# configuration file PATH:`."
  - "`sed -n 's/^# configuration file \\(.*\\):$/\\1/p'` keeps the path from those lines."
checks:
  - name: files.txt lists the four files in order
    run: cat /home/learner/lab/files.txt
    expect: |
      /etc/nginx/nginx.conf
      /etc/nginx/mime.types
      /etc/nginx/conf.d/default.conf
      /etc/nginx/conf.d/extra.conf
solution: |
  sudo nginx -T 2>/dev/null | sed -n 's/^# configuration file \(.*\):$/\1/p' > ~/lab/files.txt
```
