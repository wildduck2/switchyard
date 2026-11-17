---
id: loading-modules
title: "load_module and its errors"
summary: "load_module is one line with strict rules: the main context only, before the events and http blocks, a path relative to the prefix. Load a module and watch the master map it and unmap it again, learn why a replaced .so file wants a restart, and meet every check nginx makes on a module (the file, its symbols, its version number, its signature, a second copy) in a private nginx where breaking things costs nothing."
minutes: 40
objectives:
  - "Read `load_module`'s reference entry and resolve its path against the prefix, for the packaged nginx and for a private one"
  - "Put `load_module` where nginx accepts it, and recognise \"is not allowed here\" and \"is specified too late\""
  - "Explain when nginx loads and unloads a module, why a failed reload keeps the old configuration, and how to replace a `.so` file safely"
  - "Name the checks nginx makes on a module and read each error: dlopen, dlsym, the version number, the signature and a module loaded twice"
  - "Test modules in a private nginx with a configuration of a few lines"
sources:
  - title: "nginx: Core functionality, load_module"
    url: https://nginx.org/en/docs/ngx_core_module.html#load_module
  - title: "nginx source: src/core/nginx.c (ngx_load_module)"
    url: https://github.com/nginx/nginx/blob/master/src/core/nginx.c
  - title: "nginx source: src/core/ngx_module.c (ngx_add_module, ngx_count_modules)"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_module.c
  - title: "nginx source: src/core/ngx_module.h (NGX_MODULE_V1 and the signature)"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_module.h
  - title: "nginx: Development guide, Modules"
    url: https://nginx.org/en/docs/dev/development_guide.html#Modules
  - title: "Ubuntu Server docs: How to use nginx modules"
    url: https://ubuntu.com/server/docs/how-to/web-services/use-nginx-modules/
resources:
  - title: "dlopen(3)"
    url: https://man7.org/linux/man-pages/man3/dlopen.3.html
    kind: reference
    note: "The C library call that loads a shared object; nginx calls it with RTLD_NOW | RTLD_GLOBAL, and its rules on names already loaded explain the restart advice."
  - title: "proc_pid_maps(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_maps.5.html
    kind: reference
    note: "The format of /proc/PID/maps, where this lesson watches the master map and unmap a module."
---

## The directive

[`load_module`](https://nginx.org/en/docs/ngx_core_module.html#load_module) is in the core module's page:

| | |
| --- | --- |
| Syntax | `load_module file;` |
| Default | none |
| Context | `main` |
| Since | 1.9.11 |

"Loads a dynamic module." The page's example is `load_module modules/ngx_mail_module.so;`, the mail module built `=dynamic`. One file per line, and the file is a path:

- **A relative path is relative to the prefix**, the directory `-p` sets or `--prefix` compiled in ([[installing-and-running]] drew the table). nginx.org's prefix is `/etc/nginx/`, so `modules/ngx_http_xslt_filter_module.so` is `/etc/nginx/modules/ngx_http_xslt_filter_module.so`, and `/etc/nginx/modules` links to `/usr/lib/nginx/modules`.
- **An absolute path** is used as it is: `load_module /usr/lib/nginx/modules/ngx_http_xslt_filter_module.so;` loads the same file.
- **In a private nginx** started with `-p ~/lab/site`, the same relative line means `~/lab/site/modules/ngx_http_xslt_filter_module.so`. Use the absolute path there, or give the private nginx a `modules` folder of its own, as this lesson does below.

## Where it may go

`load_module` is a main-context directive. Two ways to put it in the wrong place, both tried on the system nginx and undone at once:

```console runnable
$ echo 'load_module modules/ngx_http_xslt_filter_module.so;' | sudo tee /etc/nginx/conf.d/00-load.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1; sudo rm /etc/nginx/conf.d/00-load.conf
nginx: [emerg] "load_module" directive is not allowed here in /etc/nginx/conf.d/00-load.conf:1

$ echo 'load_module modules/ngx_http_xslt_filter_module.so;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1
nginx: [emerg] "load_module" directive is specified too late in /etc/nginx/nginx.conf:33

$ sudo sed -i '/^load_module modules\/ngx_http_xslt_filter_module.so;$/d' /etc/nginx/nginx.conf; sudo nginx -t 2>&1 | tail -n 1
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: the two errors, and the line number of the appended line (33 if the stock nginx.conf has 32 lines) -->

- **"is not allowed here"**: the files in `conf.d` are included at line 31 of `nginx.conf`, inside `http { }`, so a directive in them is read in the `http` context. nginx knows `load_module`, but it is only allowed in `main`.
- **"is specified too late"**: `tee -a` appended the line after the closing `}` of `http`, so it is in the main context, but after the `events` and `http` blocks. When nginx reads such a block, it counts the modules of that type and gives each its number (`ngx_count_modules` in [ngx_module.c](https://github.com/nginx/nginx/blob/master/src/core/ngx_module.c)), and from then on the list of modules is fixed for this configuration. [ngx_load_module](https://github.com/nginx/nginx/blob/master/src/core/nginx.c) refuses any module after that.
- **`sed -i '/^...$/d'`** deletes every line that is exactly that directive, wherever it is, which puts `nginx.conf` back.

So the rule in practice: `load_module` lines go at the top of `nginx.conf`, before `events`. An `include` in the main context before `events` works as well, because an included file is read where the `include` is. That is how Ubuntu's packages do it: Ubuntu's `nginx.conf` includes `/etc/nginx/modules-enabled/*.conf` near its top, and each `libnginx-mod-*` package puts a link to its one-line file there. nginx.org's `nginx.conf` has no such include, so the lab inserts the line itself:

```console runnable
$ grep -q '^load_module modules/ngx_http_xslt_filter_module.so;$' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_xslt_filter_module.so;' /etc/nginx/nginx.conf; head -n 3 /etc/nginx/nginx.conf
load_module modules/ngx_http_xslt_filter_module.so;

user  nginx;

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

- **`grep -q '^...$' file ||`**: the `sed` runs only if the exact line is not there yet, so running the command twice does not add a second copy (which would be an error, below).
- **`sed -i '1i TEXT'`** inserts TEXT before line 1, in place. The stock file's first line is empty, then `user nginx;`.

## When a module is loaded, and unloaded

nginx loads modules while it reads the configuration: at start, at `nginx -t` (which loads and checks them, then exits), and at every reload, in the master. The workers are forked from the master and inherit what it loaded. You can see the master's copy in `/proc/PID/maps`, the list of files mapped into a process's memory:

```console runnable
$ sudo grep -o '/usr/lib/nginx/modules/[a-z_]*\.so' /proc/$(cat /run/nginx.pid)/maps | sort -u
/usr/lib/nginx/modules/ngx_http_xslt_filter_module.so
```
<!-- capture: the master maps the xslt module after the reload; the path is the real one, not /etc/nginx/modules -->

- **`/run/nginx.pid`** holds the master's process ID, and `$(cat ...)` puts it in the path.
- **`sudo`**: the master runs as root, so only root may read its maps.
- **The path is `/usr/lib/...`**, not `/etc/nginx/modules/...`: the kernel records the file, and shows its real path.

Now take the line out and reload:

```console runnable
$ sudo sed -i '1{/^load_module modules\/ngx_http_xslt_filter_module.so;$/d}' /etc/nginx/nginx.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; while sudo grep -q xslt_filter /proc/$(cat /run/nginx.pid)/maps && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; sudo grep -c xslt_filter /proc/$(cat /run/nginx.pid)/maps
0
```
<!-- capture: 0, the module is unmapped once the reload has finished -->

`sed '1{/.../d}'` deletes line 1 only if it is that line. The loop waits, at most ten seconds, while the master still maps the file, since `nginx -s reload` only sends a signal and returns. Then `grep -c` counts the lines left: none. On a reload the master reads the new configuration into a new set of structures (a new *cycle*, in nginx's source), loading every module it names, then frees the old cycle, which closes the modules only the old one used. Three things follow:

- **A configuration that fails to load changes nothing.** If the new configuration names a module that will not load, the master logs the error and keeps running the old configuration, with the old modules. Test with `nginx -t` first anyway: the error is easier to read there than in the error log.
- **Old workers keep their copy.** Workers of the old configuration finish their requests with the code they were forked with ([[reloads-and-upgrades]]).
- **A replaced `.so` file may not be picked up by a reload.** The C library's `dlopen()` returns a library that is already loaded under the same name instead of opening the file again, and while the master reads the new configuration, the old cycle still has the module loaded. After you replace a module's file with a new build, stop and start nginx (or do a binary upgrade, [[reloads-and-upgrades]]) to be sure the new code runs.

How to replace the file matters too. A running process has the old file mapped into memory. Writing over it in place, with `cp new.so /usr/lib/nginx/modules/x.so`, changes the pages a running master and its workers are executing, and they can crash. Write the new file beside it and rename it over the old one, which is what `dpkg` does: the running processes keep the old file, which disappears when the last of them closes it.

```sh
sudo cp objs/ngx_http_x_module.so /usr/lib/nginx/modules/.ngx_http_x_module.so.new
sudo mv /usr/lib/nginx/modules/.ngx_http_x_module.so.new /usr/lib/nginx/modules/ngx_http_x_module.so
```

## The checks nginx makes

Loading a module is two functions in nginx's source. [ngx_load_module](https://github.com/nginx/nginx/blob/master/src/core/nginx.c) opens the file and finds its lists, and [ngx_add_module](https://github.com/nginx/nginx/blob/master/src/core/ngx_module.c) checks each module in it before adding it. In order:

| Check | Fails when | The error |
| --- | --- | --- |
| Not too late | the line comes after `events`, `http`, `stream` or `mail` | `"load_module" directive is specified too late` |
| `dlopen()` the file | it does not exist, is not readable, is not a shared object for this machine, or needs a library that is missing | `dlopen() "PATH" failed (REASON)` |
| Find `ngx_modules` and `ngx_module_names` in it | it is a shared object, but not an nginx module | `dlsym() "FILE", "ngx_modules" failed (REASON)` |
| Room for one more | more than 128 dynamic modules at once (`NGX_MAX_DYNAMIC_MODULES`) | `too many modules loaded` |
| The version number | it was built for another nginx version | `module "PATH" version N instead of M` |
| The signature | it was built for the same version with options that change shared structures | `module "PATH" is not binary compatible` |
| A unique name | a module of that name is already loaded | `module "NAME" is already loaded` |

`dlopen` and `dlsym` are the C library's functions for loading a shared object and finding a name in it; nginx calls `dlopen` with `RTLD_NOW | RTLD_GLOBAL`, so every symbol the module needs must resolve at once. The two lists it looks for are what configure generates for every build, static or dynamic: `ngx_modules`, the modules, and `ngx_module_names`, their names ([the next lesson](building-from-source) shows them in a build tree).

**The version number** is `nginx_version` from `src/core/nginx.h`: the major version times a million, plus the minor times a thousand, plus the patch, so 1.31.8 is `1031008`. Every module records the number of the source it was compiled with, in the first fields of its `ngx_module_t` structure, filled in by the macro `NGX_MODULE_V1` ([the last lesson](inside-a-module) writes one). A module built from the 1.31.7 source says 1031007, and 1.31.8 refuses it, even when nothing it uses changed.

**The signature** is a string compiled into nginx and into every module: three sizes (a pointer, `sig_atomic_t` and `time_t`, in bytes), then one digit, 0 or 1, for each build feature that changes the layout of structures modules share with nginx: threads, file AIO, QUIC, SSL, PCRE, gzip, realip, DAV, the cache, upstream zones, and a few more. grep can show it:

```console runnable
$ grep -aoE '[0-9],[0-9],[0-9],[01]{30,}' /usr/sbin/nginx /usr/lib/nginx/modules/ngx_http_xslt_filter_module.so
/usr/sbin/nginx:8,4,8,0011111111010111011111111111111111
/usr/lib/nginx/modules/ngx_http_xslt_filter_module.so:8,4,8,0011111111010111011111111111111111
```
<!-- capture: the signature string, identical in the binary and the module -->

`-E` takes the pattern as an extended regular expression: three digits with commas, then at least thirty 0s and 1s. With two files, grep puts each file's name before its match. The strings are equal, so the module's idea of every shared structure is the binary's. [The fourth lesson](third-party-dynamic-modules) reads the digits, and how `--with-compat` keeps them equal.

## Every error, in a private nginx

Breaking modules on the system nginx is a bad idea, so do it in a private one, as in [[installing-and-running]]. It needs no `http` block to test loading, so no temporary folders, and it is never started: `nginx -t` loads the modules and checks them. A folder, a `modules` folder of its own with a copy of the image filter, and a shell function that writes a four-line configuration and tests it:

```sh runnable
mkdir -p ~/lab/mods/logs ~/lab/mods/modules
cp /usr/lib/nginx/modules/ngx_http_image_filter_module.so ~/lab/mods/modules/
try() {
    printf '%s\npid logs/nginx.pid;\nerror_log logs/error.log notice;\nevents {\n}\n' "$*" > ~/lab/mods/nginx.conf
    nginx -p ~/lab/mods -c nginx.conf -e logs/error.log -t 2>&1 | head -n 1
}
```

- **`try LINE`** writes LINE as the first line of `~/lab/mods/nginx.conf`, then `pid` and `error_log` under the prefix and an empty `events` block, the least a configuration needs. Then it tests the file as the learner and prints the first line nginx says.
- **`-p ~/lab/mods`** makes `~/lab/mods/` the prefix, so `modules/X.so` means `~/lab/mods/modules/X.so`. **`-e logs/error.log`** keeps nginx from trying the system error log first.

A module that loads, a file that is not there, and a library that is not a module:

```console runnable
$ try 'load_module modules/ngx_http_image_filter_module.so;'
nginx: the configuration file /home/learner/lab/mods/nginx.conf syntax is ok

$ try 'load_module modules/ngx_http_nothere_module.so;'
nginx: [emerg] dlopen() "/home/learner/lab/mods/modules/ngx_http_nothere_module.so" failed (/home/learner/lab/mods/modules/ngx_http_nothere_module.so: cannot open shared object file: No such file or directory) in /home/learner/lab/mods/nginx.conf:1

$ try "load_module $(ldd /usr/sbin/nginx | grep -o '/[^ ]*/libz\.so\.[0-9]*');"
nginx: [emerg] dlsym() "/lib/x86_64-linux-gnu/libz.so.1", "ngx_modules" failed (/lib/x86_64-linux-gnu/libz.so.1: undefined symbol: ngx_modules) in /home/learner/lab/mods/nginx.conf:1
```
<!-- capture: the three results; the libz path (x86_64 or aarch64, /lib or /usr/lib) is the node's -->

- **The first** loaded the copy in `~/lab/mods/modules`: the relative path was resolved against `-p`.
- **The second**: `dlopen()` names the full path it tried, and the C library's reason in brackets. The same message with `wrong ELF class` or `cannot open shared object file` for a library the module needs (as `libgd.so.3: cannot open...`) means the module was built for another machine, or its package's dependencies are missing.
- **The third** loads zlib, which is a shared library but has no `ngx_modules` list. `$(ldd ... | grep -o ...)` finds the path of the zlib nginx itself uses, so the command works on any architecture.

A module loaded twice, even from two different files:

```console runnable
$ try 'load_module modules/ngx_http_image_filter_module.so; load_module /usr/lib/nginx/modules/ngx_http_image_filter_module.so;'
nginx: [emerg] module "ngx_http_image_filter_module" is already loaded in /home/learner/lab/mods/nginx.conf:1
```

The check is by the module's name, not the file's, so two copies of a module cannot both be loaded. The two directives sit on one line here; line 1 is where the second one is.

Now the two checks that matter most, version and signature, need modules built for something else. Without a compiler, a few lines of Python can fake one: copy the module and change the version number in its `ngx_module_t`, or one digit of its signature string. This is only for seeing the errors; never load a patched module for real.

```sh runnable
tee ~/lab/mods/patch.py > /dev/null <<'EOF'
# patch.py FILE version|signature: change one of the two marks nginx checks
import re, struct, sys

path, what = sys.argv[1], sys.argv[2]
data = bytearray(open(path, 'rb').read())

if what == 'version':
    # ngx_module_t starts with ctx_index and index (both -1), name (NULL),
    # spare0 and spare1 (0), then version, here 1031008; 8 bytes each,
    # little-endian on amd64 and arm64
    mark = re.compile(rb'\xff{16}\x00{24}' + struct.pack('<Q', 1031008))
    hits = [m.start() for m in mark.finditer(data)]
    for start in hits:
        data[start + 40:start + 48] = struct.pack('<Q', 1031007)
else:
    # the signature: "8,4,8," then one digit per feature; flip the first digit
    mark = re.compile(rb'[0-9],[0-9],[0-9],[01]{30,}\x00')
    hits = [m.start() for m in mark.finditer(data)]
    for start in hits:
        digit = start + 6
        data[digit] = ord('1') if data[digit] == ord('0') else ord('0')

open(path, 'wb').write(data)
print(what, 'patched in', len(hits), 'place(s)')
EOF
```

The script reads the file into a `bytearray`, finds the pattern with a regular expression over bytes, changes the bytes, and writes the file back. `struct.pack('<Q', N)` is N as eight little-endian bytes, the way an `ngx_uint_t` is stored on both of the lab's possible architectures. It prints how many places it changed, which must be 1.

```console runnable
$ cd ~/lab/mods/modules; cp ngx_http_image_filter_module.so old.so; cp ngx_http_image_filter_module.so other.so; python3 -I ../patch.py old.so version; python3 -I ../patch.py other.so signature; cd
version patched in 1 place(s)
signature patched in 1 place(s)

$ try 'load_module modules/old.so;'
nginx: [emerg] module "/home/learner/lab/mods/modules/old.so" version 1031007 instead of 1031008 in /home/learner/lab/mods/nginx.conf:1

$ try 'load_module modules/other.so;'
nginx: [emerg] module "/home/learner/lab/mods/modules/other.so" is not binary compatible in /home/learner/lab/mods/nginx.conf:1
```
<!-- capture: one place patched each time, and the two errors -->

- **`python3 -I`** runs the script isolated from the environment and the current folder, a good habit when a script reads files.
- **"version 1031007 instead of 1031008"**: the module says it was built from the 1.31.7 source; this nginx is 1.31.8. The fix is always to rebuild the module from the source of the nginx that loads it.
- **"is not binary compatible"**: the version is right, the signature is not. The module was built with options that change shared structures, typically without `--with-compat` or without PCRE. Rebuild it the way [the fourth lesson](third-party-dynamic-modules) shows.

nginx stops at the first error, so a configuration with several broken `load_module` lines shows them one at a time.

```mistakes
- **Appending `load_module` with `tee -a` or `>>`.** The end of `nginx.conf` is after `http`, which is too late. Insert at line 1.
- **Putting `load_module` in a `conf.d` file.** `conf.d` is included inside `http`; the line is not allowed there.
- **Adding the same line twice.** A second copy is "already loaded". Guard the `sed` with `grep -q ... ||`.
- **A relative `load_module` path in a private nginx.** It resolves against `-p`, not `/etc/nginx`. Use the absolute path, or give the private prefix its own `modules` folder.
- **Overwriting a loaded `.so` in place.** Copy beside it and `mv` over it, then restart rather than reload.
- **Upgrading nginx and not the modules you built.** The next start or reload refuses them with "version ... instead of ...".
```

## Practice

```quiz
id: lm-context
question: "Where does nginx accept a `load_module` line?"
options:
  - text: "In the main context, before the events and http blocks: in practice at the top of nginx.conf, or in a file included there"
    correct: true
  - "Anywhere in the main context"
  - "In the http block, before any server"
  - "In any context, as long as it comes before the directives it enables"
explain: "After the first events, http, stream or mail block the module list is fixed: \"specified too late\"."
```

```quiz
id: lm-confd
question: "A file `/etc/nginx/conf.d/00-modules.conf` holds `load_module modules/ngx_http_js_module.so;`. What does `nginx -t` say on the lab?"
options:
  - text: "\"load_module\" directive is not allowed here, because conf.d files are included inside http"
    correct: true
  - "It loads the module, since 00- sorts first"
  - "\"load_module\" directive is specified too late"
  - "unknown directive \"load_module\""
explain: "The name 00- only orders the files inside http. The context is what matters."
```

```quiz
id: lm-prefix
question: "A private nginx runs with `-p /home/learner/lab/site -c nginx.conf`, whose first line is `load_module modules/ngx_http_xslt_filter_module.so;`. Which file does it load?"
options:
  - text: "/home/learner/lab/site/modules/ngx_http_xslt_filter_module.so"
    correct: true
  - "/etc/nginx/modules/ngx_http_xslt_filter_module.so"
  - "/usr/lib/nginx/modules/ngx_http_xslt_filter_module.so, the compiled-in --modules-path"
  - "The file in the folder nginx was started from"
explain: "A relative load_module path is resolved against the prefix, which -p changed."
```

```quiz
id: lm-version-error
question: "After `apt` upgraded nginx to 1.31.9, `nginx -t` says `module \"/etc/nginx/modules/ngx_http_headers_more_filter_module.so\" version 1031008 instead of 1031009`. What is the fix?"
options:
  - text: "Rebuild headers-more from the 1.31.9 source with --with-compat and install the new .so"
    correct: true
  - "Change the version number in the .so file"
  - "Move the load_module line above user"
  - "Load it with an absolute path"
explain: "A dynamic module is tied to the exact version it was built from. Rebuild it at every nginx upgrade, before the upgrade if you can."
```

```quiz
id: lm-signature
question: "A module built from the 1.31.8 source fails on the lab's 1.31.8 with `is not binary compatible`. What does that mean?"
options:
  - text: "Its signature differs: it was built with options that change shared structures, for example without --with-compat"
    correct: true
  - "It was built for another nginx version"
  - "It is a third-party module, which nginx.org's packages refuse"
  - "It needs a library that is not installed"
explain: "The version check passed; the signature check did not. A missing library would be a dlopen() error."
```

```quiz
id: lm-reload-fails
question: "nginx is running. You add a `load_module` line for a module that is not binary compatible and run `nginx -s reload` without testing. What happens?"
options:
  - text: "The master logs the error and keeps serving with the old configuration and its modules"
    correct: true
  - "nginx stops"
  - "The other modules load and that one is skipped"
  - "The workers crash at the next request"
explain: "A configuration that fails to load changes nothing. A fresh start with it would fail, though, so fix it before the next restart."
```

```quiz
id: lm-replace
question: "You rebuilt a dynamic module that nginx has loaded. Which way of putting the new file in place is safe? Choose all that apply."
options:
  - text: "Copy it to a temporary name in the same folder, then mv it over the old name"
    correct: true
  - text: "Install it with the package manager, which renames the new file into place"
    correct: true
  - "cp it straight over the loaded file"
  - "Truncate the old file, then append the new one"
explain: "A rename leaves the running processes the old file; writing in place changes code they are running. Then restart nginx so the new code is loaded."
```

```task
id: lm-placement-task
title: Put the load_module lines right
goal: |
  The setup wrote `/etc/nginx/conf.d/media.conf`, a server for `static.example.test` with an image size endpoint at `/size/` (the image filter) and an XSLT page at `/xml/` (the XSLT module), and loaded both modules in the wrong places: the image filter twice, once at the top of `nginx.conf` and once after the `http` block, and the XSLT module in `/etc/nginx/conf.d/00-modules.conf`. `nginx -t` fails. Fix the module loading, so each module is loaded exactly once, from `nginx.conf`, and nothing in `conf.d` loads a module. Do not change `media.conf`. Test and reload, so that `http://static.example.test/xml/page.xml` answers `hello lab` and `http://static.example.test/size/dot.gif` answers the GIF's size.
hints:
  - "`sudo nginx -t` shows one error at a time. Fix it and run it again."
  - "Remove `/etc/nginx/conf.d/00-modules.conf` and insert its line at line 1 of `nginx.conf` with `sed -i '1i ...'`."
  - "`sudo sed -i '2,${/^load_module modules\\/ngx_http_image_filter_module.so;$/d;}' /etc/nginx/nginx.conf` deletes the image filter line everywhere after line 1. Run it before you insert a new line 1."
setup: |
  mkdir -p /home/learner/lab/img /home/learner/lab/xml
  echo 'R0lGODlhAQABAIAAAP///wAAACH5BAEAAAAALAAAAAABAAEAAAICRAEAOw==' | base64 -d > /home/learner/lab/img/dot.gif
  printf '<page><name>lab</name></page>\n' > /home/learner/lab/xml/page.xml
  cat > /home/learner/lab/xml/page.xslt <<'EOF'
  <xsl:stylesheet version="1.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform">
  <xsl:output method="text"/>
  <xsl:template match="/">hello <xsl:value-of select="/page/name"/></xsl:template>
  </xsl:stylesheet>
  EOF
  sudo tee /etc/nginx/conf.d/media.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;

      location /size/ {
          alias /home/learner/lab/img/;
          image_filter size;
      }

      location /xml/ {
          alias /home/learner/lab/xml/;
          xslt_stylesheet /home/learner/lab/xml/page.xslt;
      }
  }
  EOF
  echo 'load_module modules/ngx_http_xslt_filter_module.so;' | sudo tee /etc/nginx/conf.d/00-modules.conf > /dev/null
  sudo sed -i '/^load_module modules\/ngx_http_xslt_filter_module.so;$/d; /^load_module modules\/ngx_http_image_filter_module.so;$/d' /etc/nginx/nginx.conf
  sudo sed -i '1i load_module modules/ngx_http_image_filter_module.so;' /etc/nginx/nginx.conf
  echo 'load_module modules/ngx_http_image_filter_module.so;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
checks:
  - name: The XSLT page is transformed
    run: curl -sS -m 10 http://static.example.test/xml/page.xml
    expect: "hello lab"
    within: 30
  - name: The size endpoint answers
    run: curl -sS -m 10 http://static.example.test/size/dot.gif | jq -c .img
    expect: '{"width":1,"height":1,"type":"gif"}'
  - name: The configuration tests clean
    run: sudo nginx -t 2>&1 | tail -n 1
    expect: "nginx: configuration file /etc/nginx/nginx.conf test is successful"
  - name: Each module is loaded once in nginx.conf
    run: |
      a=$(grep -c -E '^load_module .*ngx_http_image_filter_module\.so;' /etc/nginx/nginx.conf); b=$(grep -c -E '^load_module .*ngx_http_xslt_filter_module\.so;' /etc/nginx/nginx.conf); echo "image_filter $a xslt $b"
    expect: "image_filter 1 xslt 1"
  - name: Nothing in conf.d loads a module
    run: grep -l load_module /etc/nginx/conf.d/*.conf 2>/dev/null | wc -l
    expect: "0"
  - name: media.conf is unchanged
    run: grep -c -e 'image_filter size;' -e 'xslt_stylesheet /home/learner/lab/xml/page.xslt;' /etc/nginx/conf.d/media.conf
    expect: "2"
solution: |
  sudo nginx -t
  sudo rm /etc/nginx/conf.d/00-modules.conf
  sudo sed -i '2,${/^load_module modules\/ngx_http_image_filter_module.so;$/d;}' /etc/nginx/nginx.conf
  grep -q '^load_module modules/ngx_http_xslt_filter_module.so;$' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_xslt_filter_module.so;' /etc/nginx/nginx.conf
  head -n 3 /etc/nginx/nginx.conf
  sudo nginx -t && sudo nginx -s reload
  i=0; until [ "$(curl -sS -m 10 http://static.example.test/xml/page.xml 2>/dev/null)" = "hello lab" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  curl -sS -m 10 http://static.example.test/xml/page.xml; echo
```
