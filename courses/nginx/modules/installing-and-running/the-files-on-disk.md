---
id: the-files-on-disk
title: The files on disk
summary: "Everything the nginx package put on the node, read with dpkg -L: the configuration in /etc/nginx and the modules link, the two programs, the module files, the web root, the logs the learner can read, the temporary folders the master makes, the pid file, the nginx user and the service files for systemd, init and logrotate. Find which package owns a file with dpkg -S, see which configuration files you changed with dpkg --verify, and set Ubuntu's layout beside it."
minutes: 30
objectives:
  - List a package's files with `dpkg -L`, and say what each directory nginx.org's package installs is for
  - Read the configuration files, the `modules` link and the conffiles dpkg protects on an upgrade
  - Say who owns the logs, the temporary folders and the pid file, and why the learner can read the logs
  - Read the service files the package ships for systemd, init scripts and logrotate
  - Find a file's package with `dpkg -S`, and the changed configuration files with `dpkg --verify`
  - Compare nginx.org's layout with the one Ubuntu's `nginx-common` installs
sources:
  - title: "nginx: Linux packages"
    url: https://nginx.org/en/linux_packages.html
  - title: "pkg-oss: what the nginx package installs (debian/nginx.install)"
    url: https://github.com/nginx/pkg-oss/blob/master/debian/debian/nginx.install
  - title: "pkg-oss: the directories it makes (debian/nginx.dirs)"
    url: https://github.com/nginx/pkg-oss/blob/master/debian/debian/nginx.dirs
  - title: "pkg-oss: the nginx user (debian/nginx.preinst)"
    url: https://github.com/nginx/pkg-oss/blob/master/debian/debian/nginx.preinst
  - title: "pkg-oss: the log rotation (debian/nginx.logrotate)"
    url: https://github.com/nginx/pkg-oss/blob/master/debian/debian/nginx.logrotate
  - title: "pkg-oss: the build and install rules (debian/nginx.rules.in)"
    url: https://github.com/nginx/pkg-oss/blob/master/debian/debian/nginx.rules.in
  - title: "nginx: Beginner's Guide"
    url: https://nginx.org/en/docs/beginners_guide.html
  - title: "Ubuntu packages: nginx-common's files in resolute"
    url: https://packages.ubuntu.com/resolute/amd64/nginx-common/filelist
  - title: "dpkg(1)"
    url: https://manpages.debian.org/unstable/dpkg/dpkg.1.en.html
resources:
  - title: "dpkg-query(1)"
    url: https://manpages.debian.org/unstable/dpkg/dpkg-query.1.en.html
    kind: reference
    note: "The format fields such as ${Version}, ${Conffiles} and ${Depends}, and the -W and -S options."
---

## Everything the package installed

dpkg keeps a list of every file each package put on the machine, and `dpkg -L` prints it:

```console runnable
$ dpkg -L nginx
/.
/etc
/etc/default
/etc/default/nginx
/etc/default/nginx-debug
/etc/init.d
/etc/init.d/nginx
/etc/init.d/nginx-debug
/etc/logrotate.d
/etc/logrotate.d/nginx
/etc/nginx
/etc/nginx/conf.d
/etc/nginx/conf.d/default.conf
/etc/nginx/fastcgi_params
/etc/nginx/mime.types
/etc/nginx/nginx.conf
/etc/nginx/scgi_params
/etc/nginx/uwsgi_params
/usr
/usr/lib
/usr/lib/nginx
/usr/lib/nginx/modules
/usr/lib/systemd
/usr/lib/systemd/system
/usr/lib/systemd/system/nginx-debug.service
/usr/lib/systemd/system/nginx.service
/usr/sbin
/usr/sbin/nginx
/usr/sbin/nginx-debug
/usr/share
/usr/share/doc
/usr/share/doc/nginx
/usr/share/doc/nginx/changelog.Debian.gz
/usr/share/doc/nginx/changelog.gz
/usr/share/doc/nginx/copyright
/usr/share/man
/usr/share/man/man8
/usr/share/man/man8/nginx-debug.8.gz
/usr/share/man/man8/nginx.8.gz
/usr/share/nginx
/usr/share/nginx/html
/usr/share/nginx/html/50x.html
/usr/share/nginx/html/index.html
/var
/var/cache
/var/cache/nginx
/var/log
/var/log/nginx
/etc/nginx/modules
```
<!-- capture: the full list; whether the units are under /usr/lib/systemd or /lib/systemd, whether init scripts and the nginx-debug man page are there, and where the /etc/nginx/modules link appears -->

Directories are listed as well as files, so a path such as `/usr/share/nginx` appears on its own before what is in it. [pkg-oss](https://github.com/nginx/pkg-oss), the repository nginx.org builds its packages from, says where each came from: `debian/nginx.install` copies the configuration files, the two pages and the two programs, `debian/nginx.dirs` makes the empty directories, and the build rules add the `default.conf`, the changelog, the `modules` link, the init scripts, the systemd units and the logrotate file.

| Path | What it is |
| --- | --- |
| `/etc/nginx/` | The configuration: `nginx.conf`, the `conf.d/` it includes, and the files it and fastcgi, scgi and uwsgi proxying include |
| `/etc/nginx/modules` | A link to `/usr/lib/nginx/modules` |
| `/usr/sbin/nginx`, `/usr/sbin/nginx-debug` | The server, and the same build with debug logging compiled in |
| `/usr/lib/nginx/modules/` | Dynamic modules; empty in this package, filled by the `nginx-module-*` packages |
| `/usr/share/nginx/html/` | The default site's two pages |
| `/var/log/nginx/`, `/var/cache/nginx/` | The logs, and the temporary files and caches; empty in the package |
| `/etc/init.d/`, `/usr/lib/systemd/system/`, `/etc/default/` | How a service manager would start it, the last lesson's subject |
| `/etc/logrotate.d/nginx` | How logrotate rotates the logs |
| `/usr/share/doc/nginx/`, `/usr/share/man/man8/` | The changelog, the licence and the manual page `nginx(8)` |

The [Beginner's Guide](https://nginx.org/en/docs/beginners_guide.html) says "By default, the configuration file is named `nginx.conf` and placed in the directory `/usr/local/nginx/conf`, `/etc/nginx`, or `/usr/local/etc/nginx`": the first is a source build's default, the second a Linux package's, the third FreeBSD's.

## The configuration

```console runnable
$ ls -l /etc/nginx /etc/nginx/conf.d
/etc/nginx:
total 24
drwxr-xr-x 2 root root 4096 Nov 16 09:00 conf.d
-rw-r--r-- 1 root root 1007 Oct 21 15:00 fastcgi_params
-rw-r--r-- 1 root root 5349 Oct 21 15:00 mime.types
lrwxrwxrwx 1 root root   22 Oct 21 15:00 modules -> /usr/lib/nginx/modules
-rw-r--r-- 1 root root  644 Oct 21 15:00 nginx.conf
-rw-r--r-- 1 root root  636 Oct 21 15:00 scgi_params
-rw-r--r-- 1 root root  664 Oct 21 15:00 uwsgi_params

/etc/nginx/conf.d:
total 4
-rw-r--r-- 1 root root 1093 Oct 21 15:00 default.conf
```
<!-- capture: the listing; the dates and sizes are the package's -->

- Everything belongs to **root** and is readable by everyone (`-rw-r--r--`): the learner reads the configuration without sudo, and changes it with `sudo tee`.
- **`nginx.conf`** is the file nginx reads first; [[the-configuration-language]] reads it line by line. It includes `mime.types`, which maps file extensions to `Content-Type`s, and `conf.d/*.conf`, where `default.conf` is the default site.
- **`fastcgi_params`, `scgi_params` and `uwsgi_params`** are lists of the request values to pass to an application server; nothing includes them until a lesson in [[fastcgi-uwsgi-and-scgi]] does.
- **`modules -> /usr/lib/nginx/modules`** is there for `load_module`, whose relative paths resolve against nginx's prefix, `/etc/nginx`: `load_module modules/ngx_http_js_module.so;` reads `/etc/nginx/modules/ngx_http_js_module.so`, which the link turns into `/usr/lib/nginx/modules/ngx_http_js_module.so`.

### Conffiles

dpkg treats the files under `/etc` as **conffiles**: files the administrator is expected to edit, which an upgrade must not overwrite silently. It records each one's checksum as shipped:

```console runnable
$ dpkg-query -W -f='${Conffiles}\n' nginx | awk 'NF {print $1}'
/etc/default/nginx
/etc/default/nginx-debug
/etc/init.d/nginx
/etc/init.d/nginx-debug
/etc/logrotate.d/nginx
/etc/nginx/conf.d/default.conf
/etc/nginx/fastcgi_params
/etc/nginx/mime.types
/etc/nginx/nginx.conf
/etc/nginx/scgi_params
/etc/nginx/uwsgi_params
```
<!-- capture: the list of conffiles -->

`${Conffiles}` prints one line per conffile, a path and the MD5 checksum it shipped with; `awk 'NF {print $1}'` keeps the path of every line that is not empty.

On an upgrade, dpkg compares three versions of each: the one shipped before, the one on disk, and the new one. If you changed a file and the new package changed it too, dpkg stops and asks which to keep (`Configuration file '/etc/nginx/nginx.conf' ... Modified (by you or by a script) since installation`), which hangs an unattended upgrade unless it runs with `-o Dpkg::Options::=--force-confold` (keep yours) or `--force-confnew` (take theirs). The usual way round it is to leave the packaged `nginx.conf` alone and put your own files in `conf.d/`, which the package does not ship. Only `default.conf` is there, and a server that replaces the default site removes it.

## The programs and the modules

```console runnable
$ ls -l /usr/sbin/nginx /usr/sbin/nginx-debug
-rwxr-xr-x 1 root root 1626352 Oct 21 15:00 /usr/sbin/nginx
-rwxr-xr-x 1 root root 1677440 Oct 21 15:00 /usr/sbin/nginx-debug

$ dpkg -L nginx-module-njs | grep '\.so$'
/usr/lib/nginx/modules/ngx_http_js_module-debug.so
/usr/lib/nginx/modules/ngx_http_js_module.so
/usr/lib/nginx/modules/ngx_stream_js_module-debug.so
/usr/lib/nginx/modules/ngx_stream_js_module.so
```
<!-- capture: the two binaries' sizes, and the module files the njs package installs -->

`nginx-debug` is the same source built once more `--with-debug`, so its `error_log ... debug` prints every step a worker takes, which the plain binary cannot ([[troubleshooting]]). Each module package ships two of each module, one for each binary: `nginx` loads `ngx_http_js_module.so`, `nginx-debug` the `-debug.so`. Both binaries read the same `/etc/nginx/nginx.conf`; a server switches to the debug build by stopping one and starting the other, as root, and back.

## Content, logs, temporary files, the pid file

```console runnable
$ ls -l /usr/share/nginx/html
total 8
-rw-r--r-- 1 root root 497 Oct 21 15:00 50x.html
-rw-r--r-- 1 root root 615 Oct 21 15:00 index.html

$ ls -ld /var/log/nginx; ls -l /var/log/nginx
drwxr-xr-x 2 root root 4096 Nov 16 09:00 /var/log/nginx
total 8
-rw-r----- 1 nginx adm   0 Nov 16 09:00 access.log
-rw-r----- 1 nginx adm 312 Nov 16 09:00 error.log

$ id -nG
learner sudo docker adm

$ sudo ls -l /var/cache/nginx
total 20
drwx------ 2 nginx root 4096 Nov 16 09:00 client_temp
drwx------ 2 nginx root 4096 Nov 16 09:00 fastcgi_temp
drwx------ 2 nginx root 4096 Nov 16 09:00 proxy_temp
drwx------ 2 nginx root 4096 Nov 16 09:00 scgi_temp
drwx------ 2 nginx root 4096 Nov 16 09:00 uwsgi_temp

$ ls -l /run/nginx.pid; cat /run/nginx.pid
-rw-r--r-- 1 root root 5 Nov 16 09:00 /run/nginx.pid
1200
```
<!-- capture: the owners and modes of /var/log/nginx and its logs, the learner's groups, the owners of the five temporary folders, the pid file's mode and the master's PID -->

- **`id -nG`** prints the learner's groups by name: `adm` is among them.
- **The two pages** are the "Welcome to nginx!" page and the one `default.conf` serves for a 500, 502, 503 or 504.
- **The logs** are `-rw-r-----`, owner `nginx`, group `adm`: the package's postinst creates them with mode 640 and that owner, its logrotate file recreates them the same way (`create 640 nginx adm`), and so does the lab's reset between lessons. Ubuntu's group `adm` exists for reading logs, and the learner is in it, which is why `tail /var/log/nginx/error.log` works without sudo and writing to it does not.
- **The five `*_temp` folders** are not in the package. The master made them when it started, mode 700, and gave them to `nginx`, the user its workers run as: a worker writes a request body too big for memory to `client_temp`, and a response too big for its buffers to `proxy_temp`, `fastcgi_temp` and so on. Nobody else may read them, the learner included, hence `sudo`.
- **`/run/nginx.pid`** holds one number, the master's PID, and a newline (5 bytes: four digits and `\n`). It is not in the package either: the master writes it when it starts and removes it when it exits. The lesson on signals, later in this module, follows it from start to exit.

## The nginx user

```console runnable
$ getent passwd nginx
nginx:x:999:999:nginx user:/nonexistent:/usr/sbin/nologin

$ ps -o user=,args= -C nginx
root     nginx: master process /usr/sbin/nginx
nginx    nginx: worker process
nginx    nginx: worker process
```
<!-- capture: the nginx user's line (the uid and gid vary with what was installed before) and the master's command line as the lab started it -->

The seven fields of the `passwd` line are the name, `x` (the password is elsewhere, and there is none), the user and group numbers, a comment, the home directory and the login shell. The package's preinst makes it, with `useradd --system --gid nginx --no-create-home --home /nonexistent --comment "nginx user" --shell /usr/sbin/nologin nginx`: a system account (a low uid), no home, no shell, so nobody can log in as it. The master runs as root, to open port 80 and read the private keys, and the workers run as `nginx`, which `user nginx;` at the top of `nginx.conf` sets; without the line they would run as the `--user` the build names, `nginx` too ([[hardening-nginx]]).

## The service files

The package also brings what three service managers need. On this node none of them runs nginx; read them for what they would do:

```console runnable
$ cat /etc/logrotate.d/nginx
/var/log/nginx/*.log {
        daily
        missingok
        rotate 52
        compress
        delaycompress
        notifempty
        create 640 nginx adm
        sharedscripts
        postrotate
                if [ -f /run/nginx.pid ]; then
                        kill -USR1 `cat /run/nginx.pid`
                fi
        endscript
}
```

- **`daily`**, **`rotate 52`**: rename the logs once a day and keep 52 old ones. **`compress`** and **`delaycompress`**: gzip them, but leave the newest old one uncompressed until the next day. **`missingok`** and **`notifempty`**: no error for a missing log, and no rotation for an empty one.
- **`create 640 nginx adm`**: make the new, empty log with that mode and owner.
- **`postrotate ... kill -USR1 `cat /run/nginx.pid` ... endscript`**, once for all the logs (`sharedscripts`): send the master `SIGUSR1`, which makes it reopen its log files by name, so it writes to the new ones. Until then it would go on writing to the renamed file, which it still holds open. The lesson on signals does this by hand.

The systemd units in `/usr/lib/systemd/system/` and the init scripts in `/etc/init.d/` are the subject of this module's last lesson. `/etc/default/nginx` is where both read extra command-line options from, and is empty but for comments.

## Which package, and what changed

The other way round: `dpkg -S` finds the package that installed a file.

```console runnable
$ dpkg -S /usr/sbin/nginx-debug /usr/lib/nginx/modules/ngx_http_js_module.so /etc/nginx/mime.types
nginx: /usr/sbin/nginx-debug
nginx-module-njs: /usr/lib/nginx/modules/ngx_http_js_module.so
nginx: /etc/nginx/mime.types

$ dpkg -S /run/nginx.pid
dpkg-query: no path found matching pattern /run/nginx.pid
```

A file no package owns, such as the pid file, the logs or anything a lesson writes into `conf.d/`, has no answer. `dpkg --verify` compares a package's files with the checksums it shipped and prints only the ones that differ:

```console runnable
$ dpkg --verify nginx; echo "exit $?"
exit 0

$ echo '# a local change' | sudo tee -a /etc/nginx/mime.types > /dev/null; dpkg --verify nginx
??5?????? c /etc/nginx/mime.types

$ sudo sed -i '/^# a local change$/d' /etc/nginx/mime.types; dpkg --verify nginx; echo "exit $?"
exit 0
```
<!-- capture: that verify prints nothing on the lab's install (the add-on changes no packaged file), then the one line -->

- Nothing printed and exit 0: every file is as the package shipped it.
- **`??5?????? c /etc/nginx/mime.types`**: nine columns of checks, of which dpkg implements one, the third, **`5`** for an MD5 checksum that does not match; `?` means a check not done. **`c`** marks a conffile. `tee -a` appended a comment, which nginx would ignore and dpkg noticed.
- `sed -i '/^# a local change$/d'` deletes that line again, and the file matches once more.

This is the quickest way to answer "what did someone change on this server?" for the packaged files. It knows nothing about the files no package owns, which is everything in `conf.d/` but `default.conf`.

## Ubuntu's layout

Ubuntu splits the same things across `nginx` (the binary) and [nginx-common](https://packages.ubuntu.com/resolute/amd64/nginx-common/filelist) (everything else), and its file list differs in ways worth knowing when you meet one:

| On a Ubuntu package | Instead of, on nginx.org's |
| --- | --- |
| `/etc/nginx/sites-available/default`, linked from `sites-enabled/` | `/etc/nginx/conf.d/default.conf` |
| `/etc/nginx/snippets/fastcgi-php.conf`, `snakeoil.conf`, `proxy_params`, `fastcgi.conf` | nothing: you write your own |
| `/etc/nginx/modules-enabled/*.conf`, one per installed `libnginx-mod-*` | a `load_module` line in `nginx.conf` |
| `/etc/nginx/koi-utf`, `koi-win`, `win-utf` | nothing ([[compression-and-response-filters]] covers charset maps) |
| `/var/www/html/`, owned by root, served by `www-data` | `/usr/share/nginx/html/`, served by `nginx` |
| `/var/lib/nginx/body`, `proxy` and the rest | `/var/cache/nginx/*_temp` |
| `/etc/ufw/applications.d/nginx`, the vim syntax files | nothing |
| one `nginx` binary, built `--with-debug` | `nginx` and `nginx-debug` |

```mistakes
- **Editing the packaged nginx.conf for every change.** The next upgrade that changes it stops to ask; keep your changes in `conf.d/`.
- **Expecting `dpkg --verify` to cover your own files.** It knows only what packages shipped.
- **Writing to a log as the learner.** The logs are readable through `adm`, not writable; nginx writes them.
- **Deleting a log to empty it.** nginx still holds the deleted file open and goes on writing into it; truncate it with `: > file`, or rotate and send `USR1`.
- **Looking for /var/www/html on nginx.org's package.** It serves `/usr/share/nginx/html`.
```

## Practice

```quiz
id: fd-modules-link
question: "`load_module modules/ngx_http_js_module.so;` is in /etc/nginx/nginx.conf. Which file does nginx open?"
options:
  - text: "/etc/nginx/modules/ngx_http_js_module.so, which the link turns into /usr/lib/nginx/modules/ngx_http_js_module.so"
    correct: true
  - text: "modules/ngx_http_js_module.so in the current directory"
    why: "Relative paths resolve against nginx's prefix, not the shell's directory."
  - text: "/usr/share/nginx/modules/ngx_http_js_module.so"
    why: "That is where Ubuntu's package keeps its module configuration."
  - text: "It searches every directory in LD_LIBRARY_PATH"
explain: "The prefix is /etc/nginx, and the package links /etc/nginx/modules to /usr/lib/nginx/modules."
```

```quiz
id: fd-temp
question: "Who made /var/cache/nginx/client_temp, and who may read it?"
options:
  - text: "The master, when it started; only the nginx user"
    correct: true
  - text: "The package; everyone"
    why: "dpkg -L lists /var/cache/nginx but none of the *_temp folders."
  - text: "The first worker; root only"
  - text: "logrotate; the adm group"
explain: "Mode 700, owner nginx: the workers write request bodies there."
```

```quiz
id: fd-verify
question: "`dpkg --verify nginx` prints `??5?????? c /etc/nginx/nginx.conf`. What does it mean?"
options:
  - text: "nginx.conf is a conffile whose checksum differs from the one the package shipped"
    correct: true
  - text: "nginx.conf has a syntax error"
    why: "dpkg knows nothing about nginx's syntax; `nginx -t` does."
  - text: "nginx.conf is missing"
  - text: "nginx.conf has the wrong owner"
    why: "dpkg's verify checks only the MD5 checksum; the ? columns are checks it does not do."
explain: "The 5 column is the checksum, and c marks a conffile."
```

```task
id: fd-who-owns
title: Which package
goal: |
  Write the name of the package that installed `/usr/lib/nginx/modules/ngx_stream_js_module.so` to `~/lab/owner.txt`, the name alone, and the target of the link `/etc/nginx/modules` to `~/lab/link.txt`.
hints:
  - "`dpkg -S FILE` prints `package: FILE`; `cut -d: -f1` keeps the name."
  - "`readlink` prints where a link points."
checks:
  - name: owner.txt names the njs package
    run: cat /home/learner/lab/owner.txt
    expect: nginx-module-njs
  - name: link.txt has the link's target
    run: cat /home/learner/lab/link.txt
    expect: /usr/lib/nginx/modules
solution: |
  dpkg -S /usr/lib/nginx/modules/ngx_stream_js_module.so | cut -d: -f1 > ~/lab/owner.txt
  readlink /etc/nginx/modules > ~/lab/link.txt
```

```task
id: fd-what-changed
title: What changed
goal: |
  Someone changed one of the files the `nginx` package installed. Find it with dpkg, and write its path, the path alone, to `~/lab/changed.txt`. Change nothing yourself.
setup: |
  grep -qx '# tuned by hand' /etc/nginx/uwsgi_params || echo '# tuned by hand' | sudo tee -a /etc/nginx/uwsgi_params > /dev/null
hints:
  - "`dpkg --verify nginx` prints one line per file that differs from the package."
  - "The path is the last field: `awk '{print $NF}'`."
checks:
  - name: changed.txt names the changed file
    run: grep -x /etc/nginx/uwsgi_params /home/learner/lab/changed.txt || cat /home/learner/lab/changed.txt
    expect: /etc/nginx/uwsgi_params
solution: |
  dpkg --verify nginx | awk '{print $NF}' > ~/lab/changed.txt
```
