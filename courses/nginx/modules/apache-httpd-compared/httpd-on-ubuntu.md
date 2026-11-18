---
id: httpd-on-ubuntu
title: "Apache httpd on Ubuntu"
summary: "Apache httpd is the web server nginx was written to outdo, and it still runs about a fifth of the web. Meet it as Ubuntu 26.04 installs it: version 2.4.66 against upstream's 2.4.71, Debian's /etc/apache2 with its -available and -enabled folders, the envvars file that apache2 cannot start without, and a2enmod, a2ensite and a2enconf to switch parts on. Run the packaged configuration on the lab port 8180 beside nginx, inspect it with apache2ctl, and compare a graceful restart and Apache's signals with an nginx reload."
minutes: 35
objectives:
  - "Name the Apache httpd version Ubuntu 26.04 ships and the newest upstream release"
  - "Read Debian's /etc/apache2 layout and the main lines of apache2.conf, with their nginx equivalents"
  - "Explain why apache2 needs envvars, and run the packaged configuration on port 8180 with nlab"
  - "Switch modules, sites and confs with a2enmod, a2ensite and a2enconf, and their dis- twins"
  - "Inspect a configuration with apache2ctl configtest, -S, -M and -V"
  - "Make a graceful restart with USR1, poll for the result, and compare Apache's signals with nginx's"
sources:
  - title: "Apache HTTP Server: download (latest release)"
    url: https://httpd.apache.org/download.cgi
  - title: "Ubuntu packages: apache2 in resolute (26.04)"
    url: https://packages.ubuntu.com/resolute/apache2
  - title: "Debian's apache2.conf (packaging source)"
    url: https://salsa.debian.org/apache-team/apache2/-/raw/master/debian/config-dir/apache2.conf.in
  - title: "Debian's envvars (packaging source)"
    url: https://salsa.debian.org/apache-team/apache2/-/raw/master/debian/config-dir/envvars
  - title: "Debian's ports.conf (packaging source)"
    url: https://salsa.debian.org/apache-team/apache2/-/raw/master/debian/config-dir/ports.conf
  - title: "Debian's security.conf (packaging source)"
    url: https://salsa.debian.org/apache-team/apache2/-/raw/master/debian/config-dir/conf-available/security.conf
  - title: "Debian's a2enmod script"
    url: https://salsa.debian.org/apache-team/apache2/-/raw/master/debian/a2enmod
  - title: "Debian's apache2ctl script"
    url: https://salsa.debian.org/apache-team/apache2/-/raw/master/debian/apache2ctl
  - title: "Ubuntu manual: a2enmod(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/en/man8/a2enmod.8.html
  - title: "Apache HTTP Server: Stopping and Restarting"
    url: https://httpd.apache.org/docs/2.4/stopping.html
  - title: "Apache HTTP Server: core features (ServerName, ServerTokens, KeepAliveTimeout)"
    url: https://httpd.apache.org/docs/2.4/mod/core.html
  - title: "Apache HTTP Server: mod_log_config"
    url: https://httpd.apache.org/docs/2.4/mod/mod_log_config.html
  - title: "nginx: Controlling nginx"
    url: https://nginx.org/en/docs/control.html
---

## The other web server

**Apache httpd**, the Apache HTTP Server, is the web server of the Apache Software Foundation, under the Apache License 2.0. It is the server [[what-nginx-is]] described nginx being written to outdo: when nginx appeared in 2004, Apache was the web's most common server, and it gave each connection a process or a thread of its own. It still serves about a fifth of the web's sites, behind nginx and Cloudflare, and it is still the server that shared hosting, many distributions' defaults and a great deal of old documentation assume. You will meet it in front of applications you inherit, and you will be asked whether to replace it. This module runs it beside nginx, on the same node, and builds the same jobs on both.

Two version numbers matter. Upstream, the [download page](https://httpd.apache.org/download.cgi) says "2.4.71 is the latest available version 2026-11-11". Ubuntu 26.04 ships [apache2 2.4.66](https://packages.ubuntu.com/resolute/apache2), package version `2.4.66-2ubuntu2.7`: Ubuntu keeps the upstream number it released with and backports security fixes into it, the `-2ubuntu2.7` part counting its own revisions. That is how Ubuntu treats its own nginx package too; this course's nginx comes from nginx.org instead, and its Apache stays exactly as Ubuntu installs it.

```console runnable
$ apache2 -v
Server version: Apache/2.4.66 (Ubuntu)
Server built:   2026-10-30T09:12:44
```
<!-- capture: the version line says 2.4.66 (Ubuntu); the build date is whatever the package has -->

`apache2 -v` prints the version and when the binary was built, and nothing else; it reads no configuration. The program is `httpd` upstream; Debian and Ubuntu rename it `apache2`, and the docs' `httpd` and `apachectl` are `apache2` and `apache2ctl` here.

## Debian's layout

```console runnable
$ ls /etc/apache2
apache2.conf  conf-available  conf-enabled  envvars  magic  mods-available  mods-enabled  ports.conf  sites-available  sites-enabled
```

Upstream Apache has one `httpd.conf`. Debian splits it, and Ubuntu inherits the split:

| Path | What it holds | The nginx.org package's nearest |
| --- | --- | --- |
| `apache2.conf` | The main file: global settings, then `Include` lines for everything else | `/etc/nginx/nginx.conf` |
| `ports.conf` | The `Listen` lines, the ports Apache opens | `listen` inside each `server` |
| `envvars` | Shell variables the main file uses: run user, PID file, log folder | nothing; nginx's paths are compiled in or written in the file |
| `mods-available/`, `mods-enabled/` | One `.load` file (the `LoadModule` line) and often a `.conf` (its settings) per module | `load_module` lines at the top of `nginx.conf` |
| `conf-available/`, `conf-enabled/` | Snippets of global configuration | files in `conf.d/` outside a `server` |
| `sites-available/`, `sites-enabled/` | One file per site, a `<VirtualHost>` each | `conf.d/*.conf`, a `server` each |
| `magic` | Data for `mod_mime_magic`, which guesses a type from a file's first bytes | nothing |

The `-available` folders hold every file the package or you wrote; the `-enabled` folders hold symbolic links to the ones in use, and only the `-enabled` ones are read. Turning a site off removes the link and keeps the file. Debian's own nginx package uses the same sites-available and sites-enabled pair, which is why Ubuntu's nginx has it and nginx.org's does not.

Read the main file without its comments:

```console runnable
$ grep -v '^\s*#' /etc/apache2/apache2.conf | grep -v '^\s*$'
Mutex file:${APACHE_LOCK_DIR} default
DefaultRuntimeDir ${APACHE_RUN_DIR}
PidFile ${APACHE_PID_FILE}
Timeout 300
KeepAlive On
MaxKeepAliveRequests 100
KeepAliveTimeout 5
User ${APACHE_RUN_USER}
Group ${APACHE_RUN_GROUP}
HostnameLookups Off
ErrorLog ${APACHE_LOG_DIR}/error.log
LogLevel warn
IncludeOptional mods-enabled/*.load
IncludeOptional mods-enabled/*.conf
Include ports.conf
<Directory />
	Options FollowSymLinks
	AllowOverride None
	Require all denied
</Directory>
<Directory /usr/share>
	AllowOverride None
	Require all granted
</Directory>
<Directory /var/www/>
	Options Indexes FollowSymLinks
	AllowOverride None
	Require all granted
</Directory>
AccessFileName .htaccess
<FilesMatch "^\.ht">
	Require all denied
</FilesMatch>
LogFormat "%v:%p %h %l %u %t \"%r\" %>s %O \"%{Referer}i\" \"%{User-Agent}i\"" vhost_combined
LogFormat "%h %l %u %t \"%r\" %>s %O \"%{Referer}i\" \"%{User-Agent}i\"" combined
LogFormat "%h %l %u %t \"%r\" %>s %O" common
LogFormat "%{Referer}i -> %U" referer
LogFormat "%{User-agent}i" agent
IncludeOptional conf-enabled/*.conf
IncludeOptional sites-enabled/*.conf
```
<!-- capture: the non-comment lines of Ubuntu 26.04's apache2.conf -->

Line by line, with nginx beside each:

- **`Mutex file:${APACHE_LOCK_DIR} default`** puts the lock files Apache's processes share in the lock folder. **`DefaultRuntimeDir`** is where Apache keeps run-time files such as shared memory segments; **`PidFile`** is the file it writes its parent's process ID to, nginx's `pid`.
- **`Timeout 300`**: how long Apache waits for a client or a back end to send or receive, 300 seconds here and 60 by default upstream. nginx splits the same wait into `client_header_timeout`, `client_body_timeout`, `send_timeout` and the `proxy_*_timeout` family, 60 seconds each.
- **`KeepAlive On`**, **`MaxKeepAliveRequests 100`**, **`KeepAliveTimeout 5`**: keep a client's connection open between requests, for at most 100 requests and 5 idle seconds. nginx's twins are `keepalive_requests` (1000) and `keepalive_timeout` (75 seconds by default, 65 in the stock `nginx.conf`). Why Apache's is so short is the next lesson's subject.
- **`User`** and **`Group`**: the account the children switch to when the parent starts as root, nginx's `user`.
- **`HostnameLookups Off`**: do not look up each client's name in DNS for the logs. nginx never does.
- **`ErrorLog`** and **`LogLevel warn`**: nginx's `error_log` with its level.
- **`IncludeOptional`** and **`Include`**: read other files here. `IncludeOptional` does not fail when the pattern matches nothing; nginx's `include` with a wildcard behaves like it.
- **`<Directory />`** with **`Require all denied`**: refuse every file on the disk, then **`<Directory /usr/share>`** and **`<Directory /var/www/>`** grant those trees back. Apache's access rules attach to folders on the disk; nginx has no such thing, only `location` blocks that match the URI. **`Options`** turns features on for the folder: `FollowSymLinks` follows symbolic links, `Indexes` lists a folder that has no index file (nginx's `autoindex on`). **`AllowOverride None`** ignores `.htaccess` files there (this module's fourth lesson).
- **`AccessFileName .htaccess`**: the name of those per-folder files, and **`<FilesMatch "^\.ht">`** refuses to serve any file whose name starts with `.ht`, so `.htaccess` and `.htpasswd` never leave the server. Stock nginx has no such rule; [[rewrites-and-redirects]] added one.
- **`LogFormat`** names a log line format, nginx's `log_format`. `combined` is the same format as nginx's `combined`, and `vhost_combined` puts the site's name and port first (`%v:%p`).

The main file ends by reading `conf-enabled` and then `sites-enabled`, so the order of files is: modules, ports, global snippets, sites. `ports.conf` is short:

```console runnable
$ grep -v '^\s*#' /etc/apache2/ports.conf | grep -v '^\s*$'
Listen 80
<IfModule ssl_module>
	Listen 443
</IfModule>
<IfModule mod_gnutls.c>
	Listen 443
</IfModule>
```

**`Listen 80`** opens port 80 on every address. **`<IfModule ssl_module>`** keeps the lines inside only when that module is loaded, so port 443 opens once TLS is switched on. Apache opens ports in one place and lets sites claim them; nginx opens a port wherever a `server` says `listen`.

## envvars, and why apache2 alone fails

The `${APACHE_RUN_DIR}` style values above are variables, filled in from the environment when Apache reads the file. The main file's own comment says it: the server is meant to be started "with /etc/init.d/apache2 or apache2ctl. Calling /usr/bin/apache2 directly will not work with the default configuration." Try it:

```console runnable
$ apache2 -t
[Wed Nov 18 10:00:01.418226 2026] [core:warn] [pid 2101] AH00111: Config variable ${APACHE_LOCK_DIR} is not defined
AH00526: Syntax error on line 74 of /etc/apache2/apache2.conf:
Invalid Mutex directory in argument file:${APACHE_LOCK_DIR}
```
<!-- capture: the first undefined variable Apache warns about and the directive it stops at; the line number and the time vary -->

`-t` is Apache's `nginx -t`: read the configuration, report, start nothing. It warns that the variable is undefined (`AH00111`; every Apache message has such a number, easy to search for) and then fails at the first directive that cannot work with the unfilled text, here the `Mutex` line's folder. The values come from `/etc/apache2/envvars`, a shell file:

```console runnable
$ grep '^export' /etc/apache2/envvars
export APACHE_RUN_USER=www-data
export APACHE_RUN_GROUP=www-data
export APACHE_PID_FILE=/run/apache2$SUFFIX/apache2.pid
export APACHE_RUN_DIR=/run/apache2$SUFFIX
export APACHE_LOCK_DIR=/run/lock/apache2$SUFFIX
export APACHE_LOG_DIR=/var/log/apache2$SUFFIX
export LANG=C.UTF-8
export LANG
```

`$SUFFIX` is empty for the one `/etc/apache2`; it is how Debian runs several Apache instances from `/etc/apache2-NAME`. **`apache2ctl`**, Debian's control script, reads `envvars` before it calls `apache2`, and so does the init script. A packaged server starts as root, opens port 80, and its children switch to `www-data`.

The lab runs Apache differently. `nlab start apache CONFIG` starts it as you, the learner, with its own values for the same variables: the run user and group `learner`, the PID file `/var/lib/nlab/run/apache/apache2.pid`, run and lock folders under `/var/lib/nlab/run/apache`, and logs in `/var/lib/nlab/log/apache`. An Apache started by an ordinary user keeps running as that user and ignores `User`, and it cannot open a port below 1024, which is why every Apache in this module listens on **8180**. nginx keeps 80 and 443.

## On the lab port

Every lesson in this module starts from Ubuntu's stock `/etc/apache2` and no Apache running. These five lines move the packaged configuration to port 8180 and start it; each lesson begins with them:

```sh runnable
sudo sed -i 's/^Listen 80$/Listen 8180/' /etc/apache2/ports.conf
sudo sed -i 's/<VirtualHost \*:80>/<VirtualHost *:8180>/' /etc/apache2/sites-available/000-default.conf
echo 'ServerName localhost' | sudo tee /etc/apache2/conf-available/servername.conf > /dev/null
sudo a2enconf -q servername
nlab start apache /etc/apache2/apache2.conf
```

- The first `sed` changes `Listen 80` to `Listen 8180` in `ports.conf`.
- The second moves the default site, `000-default.conf`, from `<VirtualHost *:80>` to `<VirtualHost *:8180>`. A site's address has to match a port Apache listens on, or the site never answers.
- The third writes a one-line snippet, `ServerName localhost`, into `conf-available`. Without a global **`ServerName`**, Apache guesses the machine's name and warns "Could not reliably determine the server's fully qualified domain name" (`AH00558`) at every start.
- `a2enconf -q servername` links the snippet into `conf-enabled`.
- `nlab start apache /etc/apache2/apache2.conf` starts Apache with that file and Debian's variables pointed at the lab's folders, waits until it listens on 8180, and prints one line.

```text
Enabling conf servername.
apache runs /etc/apache2/apache2.conf, listening on 8180
```
<!-- capture: a2enconf's line and nlab's line -->

nginx answers on 80 and Apache on 8180, both for `localhost`:

```console runnable
$ curl -sS -m 10 -o /dev/null -D - http://localhost:8180/
HTTP/1.1 200 OK
Date: Wed, 18 Nov 2026 10:02:11 GMT
Server: Apache/2.4.66 (Ubuntu)
Last-Modified: Wed, 18 Nov 2026 08:41:07 GMT
ETag: "29af-6441b2c0a1f00"
Accept-Ranges: bytes
Content-Length: 10671
Vary: Accept-Encoding
Content-Type: text/html

$ curl -sS -m 10 -o /dev/null -D - http://localhost/ | grep -i '^server'
Server: nginx/1.31.8
```
<!-- capture: Apache's Server header is "Apache/2.4.66 (Ubuntu)"; the ETag, length and dates vary -->

`-o /dev/null -D -` throws the body away and prints the headers. Apache's page is Ubuntu's "It works" page from `/var/www/html`; its headers are the ones nginx sends for a static file, with names you know: **`Last-Modified`** and **`ETag`** for revalidation, **`Accept-Ranges: bytes`** because it can send parts of the file, **`Vary: Accept-Encoding`** because `mod_deflate` could compress it. The **`Server`** header shows the product, the version and the operating system: Ubuntu's `conf-available/security.conf` sets `ServerTokens OS`, and also `ServerSignature On`, which adds a line with the same details to the error pages Apache writes itself. `ServerTokens Prod` cuts the header to `Apache`, as nginx's `server_tokens off` cuts it to `nginx`; upstream's default is `Full`, which adds module names too.

Apache runs as you, a parent and its children:

```console runnable
$ ps -o user,pid,ppid,nlwp,args -C apache2
USER         PID    PPID NLWP COMMAND
learner     2210       1    1 apache2 -f /etc/apache2/apache2.conf -DFOREGROUND
learner     2214    2210   27 apache2 -f /etc/apache2/apache2.conf -DFOREGROUND
learner     2215    2210   27 apache2 -f /etc/apache2/apache2.conf -DFOREGROUND
```
<!-- capture: one parent with PPID 1 and children of it, all as learner; the number of children and the NLWP thread counts vary -->

`-C apache2` selects processes by that command name; `nlwp` is the number of threads in each. **`-f`** names the configuration file and **`-DFOREGROUND`** keeps the parent in the foreground instead of detaching, so nlab can watch it, the way the lab's nginx runs. The parent reads the configuration and manages the children; the children serve, with many threads each. The next lesson is about those threads.

## a2enmod and friends

Six commands manage the links:

| To switch on | To switch off | Links from `X-available/NAME` into |
| --- | --- | --- |
| `a2enmod NAME` | `a2dismod NAME` | `mods-enabled`, both `NAME.load` and `NAME.conf` |
| `a2ensite NAME` | `a2dissite NAME` | `sites-enabled`, `NAME.conf` |
| `a2enconf NAME` | `a2disconf NAME` | `conf-enabled`, `NAME.conf` |

```console runnable
$ sudo a2enmod headers
Enabling module headers.
To activate the new configuration, you need to run:
  service apache2 restart
$ ls -l /etc/apache2/mods-enabled/headers.load
lrwxrwxrwx 1 root root 30 Nov 18 10:03 /etc/apache2/mods-enabled/headers.load -> ../mods-available/headers.load
$ cat /etc/apache2/mods-available/headers.load
LoadModule headers_module /usr/lib/apache2/modules/mod_headers.so
```
<!-- capture: a2enmod's three lines; in a node without systemd the hint says "service apache2 restart" -->

`a2enmod headers` made one link, and the module's `.load` file is one **`LoadModule`** line: the module's name inside the code, and the shared library to load. Nothing changed in the running server: Apache, like nginx, reads its files only when it starts or restarts. Hence the hint, which names `systemctl` on a machine run by systemd and `service` otherwise. For modules it says `restart`; for sites and confs, `reload`.

```warning Not in this lab
Do not run `service apache2 ...` or `sudo apache2ctl start`, `restart` or `graceful` here. They read `envvars`, look for the packaged PID file in `/run/apache2`, find no server, and start a second Apache as root beside nlab's. In the lab, `nlab start apache /etc/apache2/apache2.conf` is a full restart (it stops the running one first), and the graceful restart below is a signal you send yourself.
```

The scripts are small and predictable: enabling something already enabled is not an error ("Module headers already enabled"), `-q` hides the informational lines (the "Enabling" line stays), and the exit status is 0 on success. They also follow a module's dependencies and conflicts, which the fifth lesson reads.

## apache2ctl, to inspect

`apache2ctl` reads `envvars` and passes most options to `apache2`, so it is how you ask the packaged configuration questions. Run it with `sudo`: it creates its run folders first.

```console runnable
$ sudo apache2ctl configtest
Syntax OK
$ sudo apache2ctl -S
VirtualHost configuration:
*:8180                 localhost (/etc/apache2/sites-enabled/000-default.conf:1)
ServerRoot: "/etc/apache2"
Main DocumentRoot: "/var/www/html"
Main ErrorLog: "/var/log/apache2/error.log"
Mutex default: dir="/run/lock/apache2/" mechanism=fcntl
Mutex mpm-accept: using_defaults
Mutex watchdog-callback: using_defaults
PidFile: "/run/apache2/apache2.pid"
Define: DUMP_VHOSTS
Define: DUMP_RUN_CFG
User: name="www-data" id=33
Group: name="www-data" id=33
```
<!-- capture: Syntax OK, then -S's sections; the Mutex lines and their order vary -->

- **`configtest`** is `apache2 -t`: "Syntax OK", or the file and line of the first error. It is `nginx -t`.
- **`-S`** prints the parsed sites and the run settings. `*:8180` is the address and port, and `localhost` the one site there, with the file and line it starts on. **`ServerRoot`** is the folder relative paths start from; **`Main DocumentRoot`** and **`Main ErrorLog`** belong to the main server, outside any `<VirtualHost>`. The **`Mutex`** lines are the locks Apache's processes share. **`PidFile`**, **`User`** and **`Group`** come from `envvars`, so they describe the packaged server, not nlab's, which writes its PID file in `/var/lib/nlab/run/apache` and runs as you. **`Define`** lists variables set for this run: `-S` itself sets `DUMP_VHOSTS` and `DUMP_RUN_CFG`.
- **`-M`** lists the loaded modules, and **`-V`** the build settings (the version, the MPM, the compiled-in paths), as `nginx -V` does. The next lessons use both.

nginx's nearest to `-S` is `nginx -T`, which prints the whole configuration; Apache has no single command for that.

## A graceful restart

Apache's restarts, from [Stopping and Restarting](https://httpd.apache.org/docs/2.4/stopping.html), beside nginx's signals from [Controlling nginx](https://nginx.org/en/docs/control.html):

| Signal | Apache httpd | nginx |
| --- | --- | --- |
| `TERM` | Stop now; children are killed | Fast shutdown |
| `QUIT` | not used | Graceful shutdown |
| `HUP` | Restart now: children are killed, the configuration is read again | Reload: read the configuration, start new workers, let the old ones finish |
| `USR1` | **Graceful restart**: read the configuration, children finish their requests and exit | Reopen the log files |
| `USR2` | not used | Upgrade the executable |
| `WINCH` | Graceful stop | Graceful shutdown of the workers |

The same letters mean different things. nginx's reload is `HUP`; Apache's equivalent is `USR1`, and `HUP` to Apache is the rough restart that cuts connections. The docs describe the graceful one: the parent tells "the children to exit after their current request", "re-reads its configuration files and re-opens its log files", and starts a new generation of children as the old ones leave. The listening sockets stay open, so no connection is refused. And as with nginx, the old configuration keeps serving until the new one is read, so you check before you signal: `apachectl graceful` "first" runs a syntax check, and "the server will refuse to restart" when it fails. A raw signal skips that check, and a parent that then cannot read its new configuration exits instead of serving on with the old one, so in the lab you run both halves yourself:

```sh
sudo apache2ctl configtest && kill -USR1 "$(cat /var/lib/nlab/run/apache/apache2.pid)"
```

`apache2ctl configtest` checks the files with Debian's variables; `&&` sends the signal only if it passed; `kill -USR1` sends it to the PID in nlab's PID file, without `sudo`, because the server is yours.

Give `example.test` a site of its own. The `<Directory>` block grants the folder, since `apache2.conf` refuses the whole disk; the third lesson explains the rest.

```sh runnable
mkdir -p ~/lab/hello
echo 'Hello from Apache' > ~/lab/hello/index.html
sudo tee /etc/apache2/sites-available/hello.conf > /dev/null <<'EOF'
<VirtualHost *:8180>
    ServerName example.test
    DocumentRoot /home/learner/lab/hello
    <Directory /home/learner/lab/hello>
        Require all granted
    </Directory>
</VirtualHost>
EOF
sudo a2ensite -q hello
```

Then test, signal, and poll, as you poll after an nginx reload: the signal returns at once and the new children take over a moment later.

```console runnable
$ sudo apache2ctl configtest && kill -USR1 "$(cat /var/lib/nlab/run/apache/apache2.pid)"
Syntax OK
$ i=0; until curl -sS -m 10 http://example.test:8180/ 2>/dev/null | grep -q Hello || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://example.test:8180/
Hello from Apache
$ tail -n 2 /var/lib/nlab/log/apache/error.log
[Wed Nov 18 10:05:00.118842 2026] [mpm_event:notice] [pid 2210:tid 2210] AH00493: SIGUSR1 received.  Doing graceful restart
[Wed Nov 18 10:05:00.131757 2026] [mpm_event:notice] [pid 2210:tid 2210] AH00489: Apache/2.4.66 (Ubuntu) configured -- resuming normal operations
```
<!-- capture: the two notice lines after the graceful restart; times and PIDs vary -->

The loop asks up to 40 times, a quarter second apart, until the new site answers. The error log's lines carry the time, the module and level in brackets (`mpm_event:notice`), the process and thread, the message number and the text: the parent received `SIGUSR1` and is "resuming normal operations" with the new configuration. The parent's PID is the same as before; `ps` would show new children.

The request went to the access log. A site with no `CustomLog` of its own writes to the file Ubuntu's `other-vhosts-access-log` conf names, in the `vhost_combined` format:

```console runnable
$ tail -n 1 /var/lib/nlab/log/apache/other_vhosts_access.log
example.test:8180 127.0.0.1 - - [18/Nov/2026:10:05:00 +0000] "GET / HTTP/1.1" 200 263 "-" "curl/8.18.0"
```
<!-- capture: the vhost_combined line for the request; the byte count, time and curl version vary -->

`%v:%p` is the site and port, `%h` the client, `%l` and `%u` the identity and user (both `-`), `%t` the time, `%r` the request line, `%>s` the final status, `%O` the bytes sent including headers ([mod_log_config](https://httpd.apache.org/docs/2.4/mod/mod_log_config.html)), then the `Referer` and `User-Agent`. nginx's `combined` has the same fields with `$remote_addr`, `$request`, `$status`, `$body_bytes_sent`, which counts the body only.

```mistakes
- **Running `apache2` directly with the packaged configuration.** It needs the variables from `envvars`; use `apache2ctl` to inspect, and in the lab `nlab start apache`.
- **Writing a site into `sites-available` and expecting it to answer.** Only `sites-enabled` is read: `a2ensite NAME`, then a restart.
- **Sending `HUP` for a reload.** To Apache that is the restart that cuts connections; the graceful one is `USR1`, after `configtest`.
- **Checking right after the signal.** The new children take over a moment later; poll with a bound, as after `nginx -s reload`.
- **Following the "service apache2 restart" hint in the lab.** It starts a second Apache as root; use nlab or the signal.
```

## Practice

```quiz
id: hu-versions
question: "Which Apache httpd does Ubuntu 26.04 ship, against the newest upstream release?"
options:
  - "2.4.71, the same as upstream"
  - text: "2.4.66, with Ubuntu's security fixes backported, while upstream is at 2.4.71"
    correct: true
  - "2.6.0, a new branch"
  - "2.2, the long-term branch"
explain: "Ubuntu keeps the version it released with (package 2.4.66-2ubuntu2.7) and backports fixes; upstream's latest is 2.4.71 of 2026-11-11."
```

```quiz
id: hu-envvars
question: "Why does `apache2 -t` fail with the packaged configuration when run on its own?"
options:
  - "apache2 must always run as root"
  - text: "apache2.conf uses variables such as ${APACHE_RUN_DIR} that /etc/apache2/envvars sets, and apache2ctl reads that file first"
    correct: true
  - "The -t option needs a file name"
  - "The modules are not installed"
explain: "Run alone, apache2 warns AH00111 for each undefined variable and stops at the first directive that needs a real path."
```

```quiz
id: hu-enabled
question: "You wrote `/etc/apache2/sites-available/shop.conf`. What else must happen before Apache serves it?"
options:
  - "Nothing; Apache reads sites-available"
  - text: "a2ensite shop links it into sites-enabled, and the server is restarted or gracefully restarted"
    correct: true
  - "a2enmod shop"
  - "The file must be renamed 000-shop.conf"
explain: "apache2.conf reads only sites-enabled/*.conf, and a running server reads files only when it (re)starts."
```

```quiz
id: hu-signals
question: "Which signal is Apache's equivalent of `nginx -s reload`?"
options:
  - "HUP, as for nginx"
  - text: "USR1, the graceful restart"
    correct: true
  - "USR2"
  - "QUIT"
explain: "HUP restarts Apache at once, killing the children; USR1 lets them finish their requests while a new generation starts. To nginx, USR1 means reopen the logs."
```

```quiz
id: hu-server-header
question: "Ubuntu's Apache answers with `Server: Apache/2.4.66 (Ubuntu)`. Which setting produces that, and which cuts it to `Apache`?"
options:
  - text: "ServerTokens OS in security.conf; ServerTokens Prod cuts it"
    correct: true
  - "ServerSignature On; ServerSignature Off cuts it"
  - "server_tokens on; server_tokens off cuts it"
  - "ServerName; removing it cuts it"
explain: "ServerSignature adds the footer on Apache's own error pages; the header is ServerTokens. nginx's server_tokens off is the twin of ServerTokens Prod."
```

```task
id: hu-static-site
title: A second site on Apache
goal: |
  Apache is running on port 8180 with Ubuntu's configuration. Give it a site for `static.example.test` whose files live in `/home/learner/lab/static`, with an `index.html` that says exactly `Static files, served by Apache`. Write it as `/etc/apache2/sites-available/static.conf`, enable it with the Debian tool, and make Apache use it with a graceful restart. The default site must still answer for `localhost`.
hints:
  - "A `<VirtualHost *:8180>` with `ServerName static.example.test` and `DocumentRoot /home/learner/lab/static`, plus a `<Directory /home/learner/lab/static>` with `Require all granted`."
  - "`sudo a2ensite static`, then `sudo apache2ctl configtest && kill -USR1 \"$(cat /var/lib/nlab/run/apache/apache2.pid)\"`."
setup: |
  @include shared/apache-on-8180.sh
checks:
  - name: The site is enabled with a2ensite
    run: test -L /etc/apache2/sites-enabled/static.conf && echo enabled || ls /etc/apache2/sites-enabled/ 2>&1
    expect: enabled
  - name: Apache serves the page for static.example.test
    run: curl -sS -m 10 http://static.example.test:8180/ 2>&1 | head -c 200
    expect: Static files, served by Apache
    within: 30
  - name: The default site still answers for localhost
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://localhost:8180/ 2>&1
    expect: "200"
solution: |
  mkdir -p ~/lab/static
  echo 'Static files, served by Apache' > ~/lab/static/index.html
  sudo tee /etc/apache2/sites-available/static.conf > /dev/null <<'EOF'
  <VirtualHost *:8180>
      ServerName static.example.test
      DocumentRoot /home/learner/lab/static
      <Directory /home/learner/lab/static>
          Require all granted
      </Directory>
  </VirtualHost>
  EOF
  sudo a2ensite static
  sudo apache2ctl configtest && kill -USR1 "$(cat /var/lib/nlab/run/apache/apache2.pid)"
```
