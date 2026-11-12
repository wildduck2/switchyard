---
id: apache
title: "Apache"
summary: "The Apache HTTP Server as Ubuntu packs it: the `apache2` program and the `apache2ctl` that drives it, which Red Hat calls `httpd` and `apachectl`; `/etc/apache2/apache2.conf`, the `httpd.conf` of other systems, and the modules, snippets and sites that `a2enmod`, `a2enconf` and `a2ensite` turn on; several sites on one address with name-based virtual hosts, and one on an address of its own; redirects and rewrites; the access and error logs and the `LogFormat` that writes them; and what a broken file does to a reload and to a restart."
minutes: 45
objectives:
  - Name Apache's programs and files on Debian and Ubuntu (`apache2`, `apache2ctl`, `/etc/apache2/apache2.conf`) and on Red Hat (`httpd`, `apachectl`, `/etc/httpd/conf/httpd.conf`), and read what `apache2ctl -V`, `-S` and `-M` print
  - Turn modules, configuration snippets and sites on and off with `a2enmod`, `a2enconf` and `a2ensite`, and test a change with `apache2ctl configtest` before a reload
  - Serve several sites on one address with name-based virtual hosts, and a site on an address of its own with an IP-based one, and say which one answers a request
  - Redirect with `Redirect` and `RedirectMatch`, rewrite with `mod_rewrite`, and read the access and error logs and the `LogFormat` lines that write them
sources:
  - title: "Apache HTTP Server: Virtual Host documentation"
    url: https://httpd.apache.org/docs/2.4/vhosts/
  - title: "Apache HTTP Server: Name-based virtual host support"
    url: https://httpd.apache.org/docs/2.4/vhosts/name-based.html
  - title: "Apache HTTP Server: Log Files"
    url: https://httpd.apache.org/docs/2.4/logs.html
  - title: "Apache HTTP Server: apachectl"
    url: https://httpd.apache.org/docs/2.4/programs/apachectl.html
  - title: "Apache HTTP Server: mod_alias"
    url: https://httpd.apache.org/docs/2.4/mod/mod_alias.html
  - title: "Debian: apache2 README.Debian"
    url: https://salsa.debian.org/apache-team/apache2/-/raw/master/debian/apache2.README.Debian
resources:
  - title: "Apache HTTP Server: An In-Depth Discussion of Virtual Host Matching"
    url: https://httpd.apache.org/docs/2.4/vhosts/details.html
    kind: reference
    note: "How Apache picks a virtual host: the connection's address first, then the `Host` field, then the first one listed."
  - title: "Apache HTTP Server: IP-based virtual host support"
    url: https://httpd.apache.org/docs/2.4/vhosts/ip-based.html
    kind: reference
    note: "A site for each address, and when that beats a site for each name."
  - title: "Apache HTTP Server: mod_rewrite"
    url: https://httpd.apache.org/docs/2.4/mod/mod_rewrite.html
    kind: reference
    note: "`RewriteRule`, `RewriteCond` and their flags, of which this lesson uses `[L]`."
  - title: "Apache HTTP Server: mod_log_config"
    url: https://httpd.apache.org/docs/2.4/mod/mod_log_config.html
    kind: reference
    note: "Every `%` field a `LogFormat` can hold, and `CustomLog`."
  - title: "Apache HTTP Server: Configuration Files"
    url: https://httpd.apache.org/docs/2.4/configuring.html
    kind: guide
    note: "The main file, `Include`, modules and the scope of directives, as upstream lays them out in `httpd.conf`."
  - title: "ArchWiki: Apache HTTP Server"
    url: https://wiki.archlinux.org/title/Apache_HTTP_Server
    kind: guide
    note: "Apache on a distribution that keeps upstream's layout: `/etc/httpd/conf/httpd.conf` and `httpd.service`."
---

## Apache in the lab machine

*HTTP on the wire* sent requests to nginx and to the back ends. The **Apache HTTP Server** is the other web server most Linux systems run: it was the most used on the web for twenty years, and a site on a shared host is often still an Apache virtual host with an `.htaccess` file. Both are installed in the lab machine, and neither starts on its own:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/web-lab

$ systemctl is-enabled apache2 nginx
disabled
disabled
```

`web-lab` makes the networks of *HTTP on the wire*: the clients `pc1` and `pc2` on `lan0`, `192.168.10.1/24`, and the back ends on `srv0`. Apache's unit is **`apache2`**:

```console runnable
$ sudo systemctl start apache2; curl -s -I http://localhost/ | head -n 3
HTTP/1.1 200 OK
Date: Sat, 31 Oct 2026 20:22:18 GMT
Server: Apache/2.4.66 (Ubuntu)
```

`Server: Apache/2.4.66 (Ubuntu)` is Apache 2.4, the version every distribution ships; 2.2 ended in 2017, and its access rules, which *Apache access and modules* meets as `mod_access_compat`, still turn up in old files. Apache and nginx both listen on port 80, so one of them at a time:

```console runnable
$ sudo systemctl start nginx; systemctl is-active nginx
Job for nginx.service failed because the control process exited with error code.
See "systemctl status nginx.service" and "journalctl -xeu nginx.service" for details.
failed

$ sudo journalctl -u nginx -o cat | grep emerg | head -n 2
nginx: [emerg] bind() to 0.0.0.0:80 failed (98: Address already in use)
nginx: [emerg] bind() to [::]:80 failed (98: Address already in use)
```

Error `98` is `EADDRINUSE`: Apache has the port. The lessons on nginx stop Apache first.

## apache2 or httpd

Apache's program is `httpd` upstream, and most distributions keep the name. Debian and Ubuntu call it **`apache2`**:

```console runnable
$ apache2 -v; ls -l /usr/sbin/apache2 /usr/sbin/apache2ctl /usr/sbin/apachectl; type httpd
Server version: Apache/2.4.66 (Ubuntu)
Server built:   2026-10-05T17:24:54
-rwxr-xr-x 1 root root 869016 Oct  5 17:24 /usr/sbin/apache2
-rwxr-xr-x 1 root root  10073 Jan 14  2026 /usr/sbin/apache2ctl
lrwxrwxrwx 1 root root     10 Oct  5 17:24 /usr/sbin/apachectl -> apache2ctl
bash: line 1: type: httpd: not found
```

- **`/usr/sbin/apache2`** is the server itself.
- **`/usr/sbin/apache2ctl`** is a shell script that starts, stops and tests it, and **`apachectl`**, upstream's name for that script, is a link to it here. A command that works with one works with the other.
- **`httpd`** does not exist on Ubuntu.

The same server on other systems:

| | Debian, Ubuntu | Red Hat, Fedora, Rocky, Alma | Arch | Built from source |
| --- | --- | --- | --- | --- |
| Package and program | `apache2` | `httpd` | `apache`, `httpd` | `httpd` |
| Control script | `apache2ctl`, `apachectl` | `apachectl` | `apachectl` | `apachectl` |
| Main file | `/etc/apache2/apache2.conf` | `/etc/httpd/conf/httpd.conf` | `/etc/httpd/conf/httpd.conf` | `/usr/local/apache2/conf/httpd.conf` |
| More files | `mods-enabled/`, `conf-enabled/`, `sites-enabled/` | `/etc/httpd/conf.d/`, `/etc/httpd/conf.modules.d/` | `/etc/httpd/conf/extra/` | `conf/extra/` |
| Unit | `apache2.service` | `httpd.service` | `httpd.service` | none |
| Runs as | `www-data` | `apache` | `http` | `daemon` |
| Logs | `/var/log/apache2/access.log`, `error.log` | `/var/log/httpd/access_log`, `error_log` | `/var/log/httpd/` | `/usr/local/apache2/logs/` |

**`httpd.conf`** is upstream's name for the main file, and on Ubuntu `apache2.conf` is that file. The directives in it are the same everywhere; what differs is how the files are split up and named. `-V` prints how this `apache2` was built:

```console runnable
$ apache2ctl -V
Server version: Apache/2.4.66 (Ubuntu)
Server built:   2026-10-05T17:24:54
Server's Module Magic Number: 20120211:142
Server loaded:  APR 1.7.6, APR-UTIL 1.6.3, PCRE 10.46 2025-08-27
Compiled using: APR 1.7.6, APR-UTIL 1.6.3, PCRE 10.46 2025-08-27
Architecture:   64-bit
Server MPM:     event
  threaded:     yes (fixed thread count)
    forked:     yes (variable process count)
Server compiled with....
 -D APR_HAS_SENDFILE
 -D APR_HAS_MMAP
 -D APR_HAVE_IPV6 (IPv4-mapped addresses enabled)
 -D APR_USE_PROC_PTHREAD_SERIALIZE
 -D APR_USE_PTHREAD_SERIALIZE
 -D SINGLE_LISTEN_UNSERIALIZED_ACCEPT
 -D APR_HAS_OTHER_CHILD
 -D AP_HAVE_RELIABLE_PIPED_LOGS
 -D DYNAMIC_MODULE_LIMIT=256
 -D HTTPD_ROOT="/etc/apache2"
 -D SUEXEC_BIN="/usr/lib/apache2/suexec"
 -D DEFAULT_PIDLOG="/run/apache2.pid"
 -D DEFAULT_SCOREBOARD="logs/apache_runtime_status"
 -D DEFAULT_ERRORLOG="logs/error_log"
 -D AP_TYPES_CONFIG_FILE="mime.types"
 -D SERVER_CONFIG_FILE="apache2.conf"
```

- **`Server MPM: event`** is the multi-processing module, the part that decides how processes and threads take connections. `event` runs a few processes with many threads each; *Apache access and modules* sizes them, and compares `prefork`, a process for each connection.
- **`Module Magic Number`** is the version of the interface modules are built against: a module built for another number does not load.
- **`HTTPD_ROOT="/etc/apache2"`** is the **ServerRoot**, the directory relative paths in the configuration start from, and **`SERVER_CONFIG_FILE="apache2.conf"`** the file Apache reads first, in it. On Red Hat they are `/etc/httpd` and `conf/httpd.conf`.
- **`DEFAULT_ERRORLOG="logs/error_log"`** is upstream's default, used only when no `ErrorLog` line says otherwise, which on Ubuntu one does.

`-v` and `-V` work with `apache2` itself too. Most other things do not, on Debian and Ubuntu:

```console runnable
$ sudo apache2 -t
[Sat Oct 31 20:22:21.416643 2026] [core:warn] [pid 368:tid 368] AH00111: Config variable ${APACHE_RUN_DIR} is not defined
apache2: Syntax error on line 80 of /etc/apache2/apache2.conf: DefaultRuntimeDir must be a valid directory, absolute or relative to ServerRoot
```

The files use variables, such as `${APACHE_RUN_DIR}`, that `/etc/apache2/envvars` sets, and `apache2ctl` reads that file before it runs `apache2`. Run `apache2` by hand and they are not defined. On Ubuntu, test and drive the server with `apache2ctl`, or with `systemctl`.

## The processes

The unit runs `apache2ctl` too:

```console runnable
$ systemctl cat apache2 | grep -E "^(Type|Environment|Exec)"
Type=notify
Environment=APACHE_STARTED_BY_SYSTEMD=true
ExecStart=/usr/sbin/apachectl start
ExecStop=/usr/sbin/apachectl graceful-stop
ExecReload=/usr/sbin/apachectl graceful
```

- **`Type=notify`**: Apache tells systemd itself when it is ready, so `systemctl start` returns once the server answers.
- **`ExecReload`** is a **graceful** restart: Apache reads its files again, and the processes that are serving a request finish it before they go. No connection is cut.
- **`ExecStop`** is a graceful stop: requests in flight finish, for up to `GracefulShutdownTimeout`.

```console runnable
$ ps -o user,pid,ppid,nlwp,args -C apache2
USER         PID    PPID NLWP COMMAND
root         271       1    1 /usr/sbin/apache2 -k start -DFOREGROUND
www-data     287     271   27 /usr/sbin/apache2 -k start -DFOREGROUND
www-data     288     271   27 /usr/sbin/apache2 -k start -DFOREGROUND
```

- **The parent**, `271`, runs as `root`, the only one that can open port 80. It reads the configuration, opens the logs and the port, and starts and stops the children; it serves nothing itself.
- **The children**, `287` and `288`, run as **`www-data`**, the account the configuration names, so a hole in a module gives an attacker that account and not `root`. Each has **27 threads** (`NLWP`, the number of lightweight processes): 25 that serve requests, a thread that listens for new connections and hands them out, and the process's own.
- **`-k start`** is how `apache2ctl` tells the server what to do, and **`-DFOREGROUND`** keeps the parent from going into the background, as systemd wants.

## /etc/apache2

```console runnable
$ ls /etc/apache2
apache2.conf    conf-enabled  magic           mods-enabled  sites-available
conf-available  envvars       mods-available  ports.conf    sites-enabled
```

| File or directory | What it holds |
| --- | --- |
| `apache2.conf` | The main file: settings for the whole server, and the `Include` lines that pull in the rest |
| `envvars` | Shell variables `apache2ctl` sets: the account, the run and log directories |
| `ports.conf` | The `Listen` lines: the addresses and ports to take |
| `mods-available/` | A `.load` file for each module, with its `LoadModule` line, and a `.conf` with its settings |
| `mods-enabled/` | Links to the modules turned on |
| `conf-available/`, `conf-enabled/` | Snippets of settings for the whole server, and links to those turned on |
| `sites-available/`, `sites-enabled/` | A file for each site, a virtual host, and links to those turned on |
| `magic` | What `mod_mime_magic` reads to guess a file's type from its first bytes |

The main file, without its comments and empty lines:

```console runnable
$ grep -v -E "^\s*(#|$)" /etc/apache2/apache2.conf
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

Each line is a **directive**, a name and its values. Some sit inside a **section**, such as `<Directory /var/www/>`, and apply only to what the section names:

| Directive | What it does |
| --- | --- |
| `DefaultRuntimeDir`, `PidFile` | Where Apache keeps its runtime files and the parent's PID: `/run/apache2`, from `envvars` |
| `Timeout 300` | How many seconds to wait for a client that has stopped sending or taking data |
| `KeepAlive On`, `MaxKeepAliveRequests 100`, `KeepAliveTimeout 5` | Keep-alive, as *HTTP/1.1, HTTP/2 and HTTP/3* counted it: up to 100 requests on a connection, which is closed after 5 idle seconds. nginx's defaults are 1000 requests and 75 seconds |
| `User`, `Group` | The account the children run as, `www-data` |
| `HostnameLookups Off` | Log a client's address, not its name, so no request waits for a DNS lookup |
| `ErrorLog`, `LogLevel warn` | The server's error log, and the least serious message that goes in it |
| `IncludeOptional mods-enabled/*.load`, `*.conf` | The modules turned on, then their settings |
| `Include ports.conf` | The addresses and ports to listen on |
| `<Directory />` | Nothing on the disk is served: **`Require all denied`** |
| `<Directory /usr/share>`, `<Directory /var/www/>` | Except these two trees: **`Require all granted`**. `Options Indexes` lists a directory that has no `index.html`, and `FollowSymLinks` follows links |
| `AllowOverride None`, `AccessFileName .htaccess` | The file a directory may hold to change these settings, which `AllowOverride None` makes Apache ignore. *Apache access and modules* turns it on |
| `<FilesMatch "^\.ht">` | Never serve a file whose name starts with `.ht`, such as `.htaccess` or `.htpasswd` |
| `LogFormat` | Five formats for access logs, each with a name, below |
| `IncludeOptional conf-enabled/*.conf`, `sites-enabled/*.conf` | The snippets turned on, then the sites |

`Include` stops the server when no file matches; **`IncludeOptional`** does not, so an empty `sites-enabled` is no error. The variables come from `envvars`:

```console runnable
$ grep -E "^export APACHE_(RUN_USER|RUN_GROUP|LOG_DIR|PID_FILE)" /etc/apache2/envvars
export APACHE_RUN_USER=www-data
export APACHE_RUN_GROUP=www-data
export APACHE_PID_FILE=/run/apache2$SUFFIX/apache2.pid
export APACHE_LOG_DIR=/var/log/apache2$SUFFIX
```

`$SUFFIX` is empty for the one server; Debian can run several, as `apache2@NAME`, with `/etc/apache2-NAME`, and each gets its own run and log directories. The ports:

```console runnable
$ grep -v -E "^\s*(#|$)" /etc/apache2/ports.conf
Listen 80
<IfModule ssl_module>
	Listen 443
</IfModule>
<IfModule mod_gnutls.c>
	Listen 443
</IfModule>
```

**`Listen 80`** takes port 80 on every address, IPv4 and IPv6. **`<IfModule ssl_module>`** is a section that counts only when that module is loaded, so port 443 is taken once `mod_ssl` is on, as *TLS on web servers* does. `-D DUMP_INCLUDES` prints every file Apache reads, in the order it reads them:

```console runnable
$ sudo apache2ctl -t -D DUMP_INCLUDES
Included configuration files:
  (*) /etc/apache2/apache2.conf
    (146) /etc/apache2/mods-enabled/access_compat.load
    (146) /etc/apache2/mods-enabled/alias.load
    (146) /etc/apache2/mods-enabled/auth_basic.load
    (146) /etc/apache2/mods-enabled/authn_core.load
    (146) /etc/apache2/mods-enabled/authn_file.load
    (146) /etc/apache2/mods-enabled/authz_core.load
    (146) /etc/apache2/mods-enabled/authz_host.load
    (146) /etc/apache2/mods-enabled/authz_user.load
    (146) /etc/apache2/mods-enabled/autoindex.load
    (146) /etc/apache2/mods-enabled/deflate.load
    (146) /etc/apache2/mods-enabled/dir.load
    (146) /etc/apache2/mods-enabled/env.load
    (146) /etc/apache2/mods-enabled/filter.load
    (146) /etc/apache2/mods-enabled/mime.load
    (146) /etc/apache2/mods-enabled/mpm_event.load
    (146) /etc/apache2/mods-enabled/negotiation.load
    (146) /etc/apache2/mods-enabled/reqtimeout.load
    (146) /etc/apache2/mods-enabled/setenvif.load
    (146) /etc/apache2/mods-enabled/status.load
    (147) /etc/apache2/mods-enabled/alias.conf
    (147) /etc/apache2/mods-enabled/autoindex.conf
    (147) /etc/apache2/mods-enabled/deflate.conf
    (147) /etc/apache2/mods-enabled/dir.conf
    (147) /etc/apache2/mods-enabled/mime.conf
    (147) /etc/apache2/mods-enabled/mpm_event.conf
    (147) /etc/apache2/mods-enabled/negotiation.conf
    (147) /etc/apache2/mods-enabled/reqtimeout.conf
    (147) /etc/apache2/mods-enabled/setenvif.conf
    (147) /etc/apache2/mods-enabled/status.conf
    (150) /etc/apache2/ports.conf
    (222) /etc/apache2/conf-enabled/charset.conf
    (222) /etc/apache2/conf-enabled/localized-error-pages.conf
    (222) /etc/apache2/conf-enabled/other-vhosts-access-log.conf
    (222) /etc/apache2/conf-enabled/security.conf
    (222) /etc/apache2/conf-enabled/serve-cgi-bin.conf
    (225) /etc/apache2/sites-enabled/000-default.conf
AH00558: apache2: Could not reliably determine the server's fully qualified domain name, using 10.200.1.2. Set the 'ServerName' directive globally to suppress this message
```

- **`(*)`** is the file Apache started from, and the number in front of each other file is the line of `apache2.conf` that pulled it in: `146` is `IncludeOptional mods-enabled/*.load`, `147` the `*.conf` after it, `150` `ports.conf`, and `225` `sites-enabled/*.conf`. The `grep -n` in *The error log* numbers the lines of `apache2.conf` the same way.
- Within a wildcard, the files come in **alphabetical order**, which the sites below depend on.
- **`AH00558`** at the end is a warning, on standard error, which the next section explains.

## Modules

Almost everything Apache does is a **module**: serving files, logging, access rules, redirects, PHP, TLS. Ubuntu ships them all in the one package, and turns some on:

```console runnable
$ ls /etc/apache2/mods-enabled
access_compat.load  authn_file.load  autoindex.load  env.load        mpm_event.load    setenvif.conf
alias.conf          authz_core.load  deflate.conf    filter.load     negotiation.conf  setenvif.load
alias.load          authz_host.load  deflate.load    mime.conf       negotiation.load  status.conf
auth_basic.load     authz_user.load  dir.conf        mime.load       reqtimeout.conf   status.load
authn_core.load     autoindex.conf   dir.load        mpm_event.conf  reqtimeout.load
```

Each is a link into `mods-available`:

```console runnable
$ ls -l /etc/apache2/mods-enabled/status.load; cat /etc/apache2/mods-available/status.load
lrwxrwxrwx 1 root root 29 Oct 31 19:46 /etc/apache2/mods-enabled/status.load -> ../mods-available/status.load
LoadModule status_module /usr/lib/apache2/modules/mod_status.so

$ grep -v -E "^\s*(#|$)" /etc/apache2/mods-available/status.conf
<Location /server-status>
	SetHandler server-status
	Require local
</Location>
ExtendedStatus On
<IfModule mod_proxy.c>
	ProxyStatus On
</IfModule>
```

- **`status.load`** holds the **`LoadModule`** line: the module's name inside Apache, `status_module`, and the shared object it is in.
- **`status.conf`** holds its settings, and is read only when its own link is in `mods-enabled` too, which `a2enmod` makes with the other. Here they make the page **`/server-status`**, for clients on the machine itself alone, `Require local`, with **`ExtendedStatus On`** for the request each thread is serving. *Apache access and modules* reads it.

Red Hat puts the `LoadModule` lines in `/etc/httpd/conf.modules.d/*.conf`, and upstream's `httpd.conf` holds them all, with the ones not wanted commented out. **`apache2ctl -M`** lists the modules the server would load, whichever way they are turned on:

```console runnable
$ sudo apache2ctl -M
AH00558: apache2: Could not reliably determine the server's fully qualified domain name, using 10.200.1.2. Set the 'ServerName' directive globally to suppress this message
Loaded Modules:
 core_module (static)
 so_module (static)
 watchdog_module (static)
 http_module (static)
 log_config_module (static)
 logio_module (static)
 version_module (static)
 unixd_module (static)
 systemd_module (static)
 access_compat_module (shared)
 alias_module (shared)
 auth_basic_module (shared)
 authn_core_module (shared)
 authn_file_module (shared)
 authz_core_module (shared)
 authz_host_module (shared)
 authz_user_module (shared)
 autoindex_module (shared)
 deflate_module (shared)
 dir_module (shared)
 env_module (shared)
 filter_module (shared)
 mime_module (shared)
 mpm_event_module (shared)
 negotiation_module (shared)
 reqtimeout_module (shared)
 setenvif_module (shared)
 status_module (shared)
```

- **`(static)`** modules are built into `/usr/sbin/apache2` and always there: the core; **`so_module`**, which `LoadModule` belongs to; HTTP itself; **`log_config_module`**, which writes the access logs; and **`systemd_module`**, Ubuntu's, which tells systemd the server is ready, for `Type=notify`.
- **`(shared)`** ones are loaded from `.so` files by a `LoadModule` line, one for each `.load` link above, and turned on and off with **`a2enmod`** and **`a2dismod`**, which make and remove the links. The MPM is one of them, `mpm_event_module`.
- **`authz_host_module`**, **`auth_basic_module`** and **`access_compat_module`** are the access rules *Apache access and modules* uses. **`rewrite_module`** is not on; the section on redirects turns it on.

## The default site

A **virtual host** is a site: a set of names or an address, and the settings for them, such as the directory the files come from. One machine serves many. Ubuntu's one site is `000-default`:

```console runnable
$ ls /etc/apache2/sites-available /etc/apache2/sites-enabled
/etc/apache2/sites-available:
000-default.conf  default-ssl.conf

/etc/apache2/sites-enabled:
000-default.conf

$ grep -v -E "^\s*(#|$)" /etc/apache2/sites-available/000-default.conf
<VirtualHost *:80>
	ServerAdmin webmaster@localhost
	DocumentRoot /var/www/html
	ErrorLog ${APACHE_LOG_DIR}/error.log
	CustomLog ${APACHE_LOG_DIR}/access.log combined
</VirtualHost>
```

- **`<VirtualHost *:80>`**: this site is for connections to port 80 on any address. The `*:80` is an address and a port, never a name.
- **`DocumentRoot /var/www/html`**: a request for `/index.html` is answered with `/var/www/html/index.html`.
- **`ServerAdmin`**: the address Apache's own error pages show.
- **`ErrorLog`** and **`CustomLog ... combined`**: the error log, and the access log in the `combined` format.

`default-ssl.conf` is the same site on port 443, off until *TLS on web servers*. **`-S`** prints the virtual hosts Apache would make of the files:

```console runnable
$ sudo apache2ctl -S
AH00558: apache2: Could not reliably determine the server's fully qualified domain name, using 10.200.1.2. Set the 'ServerName' directive globally to suppress this message
VirtualHost configuration:
*:80                   10.200.1.2 (/etc/apache2/sites-enabled/000-default.conf:1)
ServerRoot: "/etc/apache2"
Main DocumentRoot: "/var/www/html"
Main ErrorLog: "/var/log/apache2/error.log"
Mutex default: dir="/run/apache2/" mechanism=default
Mutex watchdog-callback: using_defaults
PidFile: "/run/apache2/apache2.pid"
Define: DUMP_VHOSTS
Define: DUMP_RUN_CFG
User: name="www-data" id=33
Group: name="www-data" id=33
```

- **`*:80   10.200.1.2 (...000-default.conf:1)`**: one site on `*:80`, from line 1 of that file. It has no `ServerName`, so it took the server's name.
- **`AH00558`**: the server has no name either. Apache looked up the machine's host name, found no domain in it, and used its address. Every message Apache writes has such a number, `AH` and five digits, which is the thing to search for.
- **`Main DocumentRoot`**, **`Main ErrorLog`**: the settings outside every `<VirtualHost>`, which a site without its own uses.
- **`Define: DUMP_VHOSTS`**: `-S` is short for `-t -D DUMP_VHOSTS -D DUMP_RUN_CFG`, as `-M` is for `-t -D DUMP_MODULES`.

A **`ServerName`** outside every site names the server. Ubuntu's place for such settings is a snippet in `conf-available`, turned on with **`a2enconf`**:

```console runnable
$ echo "ServerName lab1" | sudo tee /etc/apache2/conf-available/servername.conf; sudo a2enconf servername
ServerName lab1
Enabling conf servername.
To activate the new configuration, you need to run:
  systemctl reload apache2

$ sudo apache2ctl configtest
Syntax OK
```

**`apache2ctl configtest`**, or `-t`, reads every file as a start would, and stops at the first error. It no longer says `AH00558`. The running server has not read the change yet; the next reload does.

## Name-based virtual hosts

Two sites on the lab machine's one address on `lan0`, `shop.test` and `blog.test`. Clients find them in `/etc/hosts`, which `pc1` and `pc2` read too, as their namespaces have no files of their own:

```console runnable
$ echo "192.168.10.1 shop.test www.shop.test blog.test" | sudo tee -a /etc/hosts
192.168.10.1 shop.test www.shop.test blog.test

$ sudo mkdir /var/www/shop /var/www/blog; echo "<h1>Shop</h1>" | sudo tee /var/www/shop/index.html; echo "<h1>Blog</h1>" | sudo tee /var/www/blog/index.html
<h1>Shop</h1>
<h1>Blog</h1>
```

A file in `sites-available` for each, whose name ends in `.conf`, as `sites-enabled/*.conf` reads no other:

```console runnable
$ sudo tee /etc/apache2/sites-available/shop.conf >/dev/null <<'EOF'
> <VirtualHost *:80>
>     ServerName shop.test
>     ServerAlias www.shop.test
>     DocumentRoot /var/www/shop
>     ErrorLog ${APACHE_LOG_DIR}/shop-error.log
>     CustomLog ${APACHE_LOG_DIR}/shop-access.log combined
> </VirtualHost>
> EOF

$ sudo tee /etc/apache2/sites-available/blog.conf >/dev/null <<'EOF'
> <VirtualHost *:80>
>     ServerName blog.test
>     DocumentRoot /var/www/blog
> </VirtualHost>
> EOF
```

- **`ServerName shop.test`**: the name this site answers. **`ServerAlias`** adds more, with `*` allowed, as `ServerAlias *.shop.test`.
- **`ErrorLog`** and **`CustomLog`** give the shop logs of its own. The blog has none, so its errors go to the main error log, and its requests to the log the next section finds.

**`a2ensite`** turns them on, with a link each:

```console runnable
$ sudo a2ensite shop blog
Enabling site shop.
Enabling site blog.
To activate the new configuration, you need to run:
  systemctl reload apache2

$ ls -l /etc/apache2/sites-enabled
total 0
lrwxrwxrwx 1 root root 35 Oct 31 19:46 000-default.conf -> ../sites-available/000-default.conf
lrwxrwxrwx 1 root root 28 Oct 31 20:22 blog.conf -> ../sites-available/blog.conf
lrwxrwxrwx 1 root root 28 Oct 31 20:22 shop.conf -> ../sites-available/shop.conf
```

Test, then reload:

```console runnable
$ sudo apache2ctl configtest
Syntax OK

$ sudo systemctl reload apache2
```

Each name gets its site, and a request that names no site gets the default one:

```console runnable
$ curl -s http://shop.test/; curl -s http://www.shop.test/; curl -s http://blog.test/; curl -s http://192.168.10.1/ | grep -o "<title>.*</title>"
<h1>Shop</h1>
<h1>Shop</h1>
<h1>Blog</h1>
<title>Apache2 Ubuntu Default Page: It works</title>

$ curl -s -H "Host: nothing.test" http://192.168.10.1/ | grep -o "<title>.*</title>"; curl -s -H "Host: blog.test" http://127.0.0.1/
<title>Apache2 Ubuntu Default Page: It works</title>
<h1>Blog</h1>
```

All three sites are on the same address and port: Apache tells them apart by the **`Host`** field alone, which *HTTP on the wire* sent by hand. `http://192.168.10.1/` sends `Host: 192.168.10.1`, and `nothing.test` matches no site either; both get the **default** one. `Host: blog.test` gets the blog even on `127.0.0.1`, as `*:80` is every address. `-S` shows how Apache sorted them:

```console runnable
$ sudo apache2ctl -S
VirtualHost configuration:
*:80                   is a NameVirtualHost
         default server lab1 (/etc/apache2/sites-enabled/000-default.conf:1)
         port 80 namevhost lab1 (/etc/apache2/sites-enabled/000-default.conf:1)
         port 80 namevhost blog.test (/etc/apache2/sites-enabled/blog.conf:1)
         port 80 namevhost shop.test (/etc/apache2/sites-enabled/shop.conf:1)
                 alias www.shop.test
ServerRoot: "/etc/apache2"
Main DocumentRoot: "/var/www/html"
Main ErrorLog: "/var/log/apache2/error.log"
Mutex default: dir="/run/apache2/" mechanism=default
Mutex watchdog-callback: using_defaults
PidFile: "/run/apache2/apache2.pid"
Define: DUMP_VHOSTS
Define: DUMP_RUN_CFG
User: name="www-data" id=33
Group: name="www-data" id=33
```

- **`*:80 is a NameVirtualHost`**: more than one site shares `*:80`, so Apache picks among them by name.
- **`default server lab1 (000-default.conf:1)`**: the site for a name no site has is the **first** one Apache read for that address and port. The files in `sites-enabled` are read in alphabetical order, and `000-` sorts first: that is what the number in its name is for. A site called `aaa.conf` would be read before `blog.conf`, and stay second to `000-default`.
- **`namevhost lab1`**: the default site has the server's name now, from `servername.conf`.

A client on the LAN, and the shop's log:

```console runnable
$ sudo ip netns exec pc1 curl -s http://shop.test/; sudo tail -n 1 /var/log/apache2/shop-access.log
<h1>Shop</h1>
192.168.10.11 - - [31/Oct/2026:20:22:22 +0000] "GET / HTTP/1.1" 200 240 "-" "curl/8.18.0"
```

## Access logs

The line is the **`combined`** format, which `apache2.conf` defines as `%h %l %u %t \"%r\" %>s %O \"%{Referer}i\" \"%{User-Agent}i\"`:

| Field | In the line | What it is |
| --- | --- | --- |
| `%h` | `192.168.10.11` | The client's address: `pc1` |
| `%l` | `-` | The client's identity from an `identd`, which nobody runs |
| `%u` | `-` | The user, when the request logged in with a password, as *Apache access and modules* sets up |
| `%t` | `[31/Oct/2026:20:22:22 +0000]` | When the request came |
| `"%r"` | `"GET / HTTP/1.1"` | The request line |
| `%>s` | `200` | The status code of the answer; the `>` means the final one, after internal redirects |
| `%O` | `240` | The bytes sent, header included: the 14 bytes of `<h1>Shop</h1>` and 226 of header |
| `"%{Referer}i"` | `"-"` | The `Referer` field of the request, the page that linked here; `-` for none |
| `"%{User-Agent}i"` | `"curl/8.18.0"` | The `User-Agent` field |

`%{NAME}i` is any field of the request, and `%{NAME}o` any field of the answer. nginx's default format, which *HTTP on the wire* read, is the same line. **`common`** is the first seven fields alone, and **`vhost_combined`** puts `%v:%p`, the site's name and port, in front. The default site logs to `access.log`:

```console runnable
$ sudo tail -n 3 /var/log/apache2/access.log
::1 - - [31/Oct/2026:20:22:18 +0000] "HEAD / HTTP/1.1" 200 255 "-" "curl/8.18.0"
192.168.10.1 - - [31/Oct/2026:20:22:22 +0000] "GET / HTTP/1.1" 200 10927 "-" "curl/8.18.0"
192.168.10.1 - - [31/Oct/2026:20:22:22 +0000] "GET / HTTP/1.1" 200 10927 "-" "curl/8.18.0"
```

The `HEAD` from the start, from `::1`, and the two requests that named no site. The blog's requests are in neither file:

```console runnable
$ grep -v -E "^\s*(#|$)" /etc/apache2/conf-enabled/other-vhosts-access-log.conf; sudo tail -n 2 /var/log/apache2/other_vhosts_access.log
CustomLog ${APACHE_LOG_DIR}/other_vhosts_access.log vhost_combined
blog.test:80 192.168.10.1 - - [31/Oct/2026:20:22:22 +0000] "GET / HTTP/1.1" 200 240 "-" "curl/8.18.0"
blog.test:80 127.0.0.1 - - [31/Oct/2026:20:22:22 +0000] "GET / HTTP/1.1" 200 240 "-" "curl/8.18.0"
```

A site with no `CustomLog` of its own logs to **`other_vhosts_access.log`**, in `vhost_combined`, so one file holds several sites' requests and says whose each is. A site's own `CustomLog` replaces it, as the shop's does.

## IP-based virtual hosts

A site can have an address of its own instead of a name: an intranet on a second address on `lan0`, `192.168.10.2`:

```console runnable
$ sudo ip addr add 192.168.10.2/24 dev lan0; sudo mkdir /var/www/intranet; echo "<h1>Intranet</h1>" | sudo tee /var/www/intranet/index.html
<h1>Intranet</h1>

$ sudo tee /etc/apache2/sites-available/intranet.conf >/dev/null <<'EOF'
> <VirtualHost 192.168.10.2:80>
>     ServerName intranet.test
>     DocumentRoot /var/www/intranet
> </VirtualHost>
> EOF

$ sudo a2ensite intranet && sudo apache2ctl configtest && sudo systemctl reload apache2
Enabling site intranet.
To activate the new configuration, you need to run:
  systemctl reload apache2
Syntax OK
```

**`<VirtualHost 192.168.10.2:80>`** names an address. `Listen 80` already takes port 80 on every address, the new one too, so nothing else changes:

```console runnable
$ curl -s http://192.168.10.2/; curl -s -H "Host: shop.test" http://192.168.10.2/; curl -s -H "Host: intranet.test" http://192.168.10.1/ | grep -o "<title>.*</title>"
<h1>Intranet</h1>
<h1>Intranet</h1>
<title>Apache2 Ubuntu Default Page: It works</title>
```

- **`http://192.168.10.2/`** gets the intranet.
- **`Host: shop.test` on `192.168.10.2`** gets the intranet too. Apache picks a site in two steps: first by the address the connection came to, then by name among the sites for that address. A site for `192.168.10.2:80` is more specific than `*:80`, so for connections to that address the `*:80` sites are not even looked at.
- **`Host: intranet.test` on `192.168.10.1`** gets the default page. The intranet's `ServerName` is only its name; it serves no other address.

```console runnable
$ sudo apache2ctl -S | head -n 3
VirtualHost configuration:
192.168.10.2:80        intranet.test (/etc/apache2/sites-enabled/intranet.conf:1)
*:80                   is a NameVirtualHost
```

The intranet is alone on its address, so it is that address's default. A second `<VirtualHost 192.168.10.2:80>` would share it by name, as the `*:80` sites do. Before HTTP/1.1 made `Host` part of every request, an IP-based site was the only way to have a second site on one machine; today it is for a site that must answer whatever name it is reached by, or only on one network, as the intranet is on the LAN. From `pc2`:

```console runnable
$ sudo ip netns exec pc2 curl -s http://192.168.10.2/
<h1>Intranet</h1>
```

## Redirects and rewrites

A shop moves its pages, and the old addresses must keep working. **`mod_alias`**, which is on, sends redirects; **`mod_rewrite`**, which is not, rewrites addresses inside the server. A new `shop.conf`:

```console runnable
$ sudo tee /etc/apache2/sites-available/shop.conf >/dev/null <<'EOF'
> <VirtualHost *:80>
>     ServerName shop.test
>     ServerAlias www.shop.test
>     DocumentRoot /var/www/shop
>     ErrorLog ${APACHE_LOG_DIR}/shop-error.log
>     CustomLog ${APACHE_LOG_DIR}/shop-access.log combined
>     Redirect permanent /old-catalog http://shop.test/catalog
>     RedirectMatch 301 ^/item/([0-9]+)$ http://shop.test/products/$1.html
>     Redirect gone /discontinued
>     RewriteEngine On
>     RewriteRule ^/p/([a-z]+)$ /products/$1.html [L]
> </VirtualHost>
> EOF

$ sudo apache2ctl configtest; echo "exit $?"
AH00526: Syntax error on line 10 of /etc/apache2/sites-enabled/shop.conf:
Invalid command 'RewriteEngine', perhaps misspelled or defined by a module not included in the server configuration
exit 1
```

**`AH00526`**: a directive Apache does not know. Each directive belongs to a module, and `RewriteEngine` to `mod_rewrite`, which is not loaded. The file is still `sites-enabled/shop.conf`, through the link. Turn the module on:

```console runnable
$ sudo a2enmod rewrite; sudo apache2ctl configtest && sudo systemctl restart apache2
Enabling module rewrite.
To activate the new configuration, you need to run:
  systemctl restart apache2
Syntax OK
```

`a2enmod` asks for a **restart**, where `a2ensite` asked for a reload: a graceful restart loads new modules too, but a restart is what Debian's scripts say for a module, so its state starts clean. The redirects:

```console runnable
$ curl -s -I http://shop.test/old-catalog/shoes | grep -E "^(HTTP|Location)"; curl -s -I http://shop.test/item/42 | grep -E "^(HTTP|Location)"; curl -s -I http://shop.test/discontinued | head -n 1
HTTP/1.1 301 Moved Permanently
Location: http://shop.test/catalog/shoes
HTTP/1.1 301 Moved Permanently
Location: http://shop.test/products/42.html
HTTP/1.1 410 Gone
```

- **`Redirect permanent /old-catalog http://shop.test/catalog`** matches a **prefix**: `/old-catalog/shoes` goes to `/catalog/shoes`, with the rest of the path carried over. The status is a word or a number: `permanent` is `301`, `temp`, the default, `302`, `seeother` `303`, and **`gone`** `410`, which takes no target.
- **`RedirectMatch 301 ^/item/([0-9]+)$ ...$1.html`** matches a **regular expression** against the path, and `$1` is what the first parentheses matched. `/item/42` goes to `/products/42.html`; `/item/red` matches nothing and is a `404`.
- **`Redirect gone /discontinued`** tells clients, and search engines, the page is gone for good, where a `404` says only that it is not here.

**`RewriteRule`** changes the address inside the server, and the client never knows:

```console runnable
$ sudo mkdir /var/www/shop/products; echo "<h1>Red shoes</h1>" | sudo tee /var/www/shop/products/shoes.html; curl -s -i http://shop.test/p/shoes | grep -E "^(HTTP|Location|Content-Length)|<h1>"
<h1>Red shoes</h1>
HTTP/1.1 200 OK
Content-Length: 19
<h1>Red shoes</h1>
```

`/p/shoes` was answered with `/products/shoes.html`: a `200` and no `Location`. In a `<VirtualHost>`, the pattern is matched against the path with its leading `/`; **`[L]`**, last, stops at this rule. With **`[R=301]`** among its flags, the rule would send a redirect instead, as `RedirectMatch` does. `mod_rewrite` can also test the request first with `RewriteCond`, such as the `Host` or the client's address, and is what most frameworks' "pretty URLs" use; for a plain redirect, `Redirect` and `RedirectMatch` are simpler to read.

## The error log

The shop has an error log of its own. A file Apache cannot read:

```console runnable
$ sudo chmod 600 /var/www/shop/products/shoes.html; curl -s -I http://shop.test/products/shoes.html | head -n 1; sudo tail -n 1 /var/log/apache2/shop-error.log
HTTP/1.1 403 Forbidden
[Sat Oct 31 20:22:25.130939 2026] [core:error] [pid 719:tid 750] (13)Permission denied: [client 192.168.10.1:34906] AH00132: file permissions deny server access: /var/www/shop/products/shoes.html
```

`chmod 600` leaves the file to `root`, and the children run as `www-data`. The client gets `403 Forbidden`, and the log says why:

| Field | What it is |
| --- | --- |
| `[Sat Oct 31 20:22:25.130939 2026]` | When, to the microsecond |
| `[core:error]` | The module that wrote it, and the **level**: `emerg`, `alert`, `crit`, `error`, `warn`, `notice`, `info`, `debug`, then `trace1` to `trace8` |
| `[pid 719:tid 750]` | The child and the thread |
| `(13)Permission denied` | The system's error: `errno` 13, `EACCES` |
| `[client 192.168.10.1:34906]` | The client's address and port |
| `AH00132: file permissions deny server access: ...` | The message, with its number |

A page that does not exist:

```console runnable
$ curl -s -o /dev/null -w "%{http_code}\n" http://shop.test/missing.html; sudo tail -n 1 /var/log/apache2/shop-error.log; sudo tail -n 1 /var/log/apache2/shop-access.log
404
[Sat Oct 31 20:22:25.130939 2026] [core:error] [pid 719:tid 750] (13)Permission denied: [client 192.168.10.1:34906] AH00132: file permissions deny server access: /var/www/shop/products/shoes.html
192.168.10.1 - - [31/Oct/2026:20:22:25 +0000] "GET /missing.html HTTP/1.1" 404 472 "-" "curl/8.18.0"
```

The error log's last line is still the `403`. Apache logs a missing file at `info`, below **`LogLevel warn`**, so a `404` is only in the access log. `LogLevel info`, or `LogLevel info core:info` for one module, puts them in; `debug` and `trace` are for finding a fault, not for every day. The lines that set all this, in `apache2.conf`:

```console runnable
$ grep -n -E "^(LogFormat|LogLevel|ErrorLog)" /etc/apache2/apache2.conf
134:ErrorLog ${APACHE_LOG_DIR}/error.log
143:LogLevel warn
212:LogFormat "%v:%p %h %l %u %t \"%r\" %>s %O \"%{Referer}i\" \"%{User-Agent}i\"" vhost_combined
213:LogFormat "%h %l %u %t \"%r\" %>s %O \"%{Referer}i\" \"%{User-Agent}i\"" combined
214:LogFormat "%h %l %u %t \"%r\" %>s %O" common
215:LogFormat "%{Referer}i -> %U" referer
216:LogFormat "%{User-agent}i" agent
```

A site can use any of the names in its `CustomLog`, or a format of its own written in place, such as `CustomLog ${APACHE_LOG_DIR}/times.log "%h %>s %D"`, where **`%D`** is how long the request took, in microseconds. logrotate turns the logs over each week, by `/etc/logrotate.d/apache2`, and reloads Apache so it opens the new files.

## A broken file

A typing mistake in `shop.conf`, and a test:

```console runnable
$ sudo sed -i "s/ServerAlias/ServerAlais/" /etc/apache2/sites-available/shop.conf; sudo apache2ctl configtest; echo "exit $?"
AH00526: Syntax error on line 3 of /etc/apache2/sites-enabled/shop.conf:
Invalid command 'ServerAlais', perhaps misspelled or defined by a module not included in the server configuration
exit 1
```

A reload anyway:

```console runnable
$ sudo systemctl reload apache2; echo "exit $?"; systemctl is-active apache2; curl -s http://shop.test/
Job for apache2.service failed.
See "systemctl status apache2.service" and "journalctl -xeu apache2.service" for details.
exit 1
active
<h1>Shop</h1>

$ sudo journalctl -u apache2 -o cat | tail -n 6
Started apache2.service - The Apache HTTP Server.
Reloading apache2.service - The Apache HTTP Server...
AH00526: Syntax error on line 3 of /etc/apache2/sites-enabled/shop.conf:
Invalid command 'ServerAlais', perhaps misspelled or defined by a module not included in the server configuration
apache2.service: Control process exited, code=exited, status=1/FAILURE
Reload failed for apache2.service - The Apache HTTP Server.
```

The reload failed, and the server is still `active`, serving the shop as before. **`apachectl graceful`**, the unit's `ExecReload`, tests the files first and does not signal the server when they are broken, so the old configuration keeps running. A restart is another thing:

```console runnable
$ sudo systemctl restart apache2; systemctl is-active apache2; curl -s -o /dev/null -w "%{http_code}\n" http://shop.test/
Job for apache2.service failed because the control process exited with error code.
See "systemctl status apache2.service" and "journalctl -xeu apache2.service" for details.
failed
000
```

**`systemctl restart`** stops the server, which works, then starts it, which fails on the same line: every site on the machine is down, and curl's `000` is no answer at all. That is why the habit is `configtest`, then `reload`. Fix the line and start it:

```console runnable
$ sudo sed -i "s/ServerAlais/ServerAlias/" /etc/apache2/sites-available/shop.conf; sudo apache2ctl configtest && sudo systemctl start apache2; sudo tail -n 2 /var/log/apache2/error.log
Syntax OK
[Sat Oct 31 20:22:28.507512 2026] [mpm_event:notice] [pid 874:tid 874] AH00489: Apache/2.4.66 (Ubuntu) configured -- resuming normal operations
[Sat Oct 31 20:22:28.507548 2026] [core:notice] [pid 874:tid 874] AH00094: Command line: '/usr/sbin/apache2 -D FOREGROUND'
```

`AH00489 ... resuming normal operations` is the line every start and reload writes to the main error log. **`apache2ctl`**'s commands, which work with `apachectl` too:

| Command | What it does |
| --- | --- |
| `apache2ctl configtest`, `-t` | Read the files and say `Syntax OK` or the first error |
| `apache2ctl -S` | `-t`, then the virtual hosts and the run settings |
| `apache2ctl -M` | `-t`, then the modules |
| `apache2ctl -V`, `-v` | How the server was built; its version |
| `apache2ctl start`, `stop` | Start; stop, cutting connections |
| `apache2ctl restart` | Test, then stop the children at once and read the files again |
| `apache2ctl graceful` | Test, then read the files again and let requests in flight finish |
| `apache2ctl graceful-stop` | Stop once requests in flight finish |
| `apache2ctl status`, `fullstatus` | Print `/server-status` with a text browser, which the lab machine does not have |

When systemd started the server, as here, Ubuntu's `apache2ctl start`, `stop`, `restart` and `graceful` hand over to `systemctl`, and say `Invoking 'systemctl reload apache2'.`

## Turning things off

**`a2dissite`** removes a site's link, and the file stays in `sites-available` for later:

```console runnable
$ sudo a2dissite blog && sudo systemctl reload apache2
Site blog disabled.
To activate the new configuration, you need to run:
  systemctl reload apache2

$ curl -s http://blog.test/ | grep -o "<title>.*</title>"; ls /etc/apache2/sites-enabled
<title>Apache2 Ubuntu Default Page: It works</title>
000-default.conf  intranet.conf  shop.conf
```

`blog.test` still points at the lab machine, and now matches no site: the default one answers. **`a2dismod`** and **`a2disconf`** do the same for modules and snippets, and `a2enmod` refuses a module that conflicts with one that is on:

```console runnable
$ cat /etc/apache2/mods-available/mpm_event.load; sudo a2enmod mpm_prefork; echo "exit $?"
# Conflicts: mpm_worker mpm_prefork
LoadModule mpm_event_module /usr/lib/apache2/modules/mod_mpm_event.so
ERROR: Module mpm_event is enabled - cannot proceed due to conflicts. It needs to be disabled first!
Considering conflict mpm_event for mpm_prefork:
Considering conflict mpm_worker for mpm_prefork:
exit 1
```

The `# Conflicts:` comment is for `a2enmod`, not for Apache: the server runs one MPM at a time, and the script will not turn on a second. *Apache access and modules* switches them. The four pairs of scripts:

| Turn on | Turn off | Links in | To |
| --- | --- | --- | --- |
| `a2enmod NAME` | `a2dismod NAME` | `mods-enabled/` | `mods-available/NAME.load`, `NAME.conf` |
| `a2enconf NAME` | `a2disconf NAME` | `conf-enabled/` | `conf-available/NAME.conf` |
| `a2ensite NAME` | `a2dissite NAME` | `sites-enabled/` | `sites-available/NAME.conf` |
| `a2query -m`, `-s`, `-c` | | | List the modules, sites or snippets that are on |

Each is a link and nothing more: `sudo ln -s ../sites-available/blog.conf /etc/apache2/sites-enabled/` does what `a2ensite blog` does. Red Hat has no such scripts and no `-available` directories: a file in `/etc/httpd/conf.d/` whose name ends in `.conf` is on, and renaming it is how to turn it off.

## Cleaning up

```console runnable
$ sudo systemctl stop apache2
```

The sites and the address stay until the lab machine stops; the next lesson starts from the same machine and needs Apache stopped as it is now.

```mistakes
- **Running `apache2` by hand on Debian or Ubuntu.** It fails with `AH00111: Config variable ${APACHE_RUN_DIR} is not defined`, as the variables come from `/etc/apache2/envvars`, which `apache2ctl` reads. Use `apache2ctl -t`, `-S` and `-M`, or `systemctl`.
- **Restarting after a change that was not tested.** `systemctl restart` stops the server, then fails to start it again: every site is down. `apache2ctl configtest`, then `systemctl reload`, which leaves the old configuration running when the new one is broken.
- **Writing a name in `<VirtualHost>`.** `<VirtualHost shop.test:80>` is looked up once, at start, and makes an IP-based site for that address. The address and port go in `<VirtualHost *:80>`; the name goes in `ServerName`.
- **Naming a site's file without `.conf`.** `apache2.conf` reads `sites-enabled/*.conf`, and `a2ensite news` looks for `sites-available/news.conf`. A file called `news` is neither.
- **Expecting a name to reach a site on another address.** Apache picks by address first: for connections to `192.168.10.2`, only the sites for that address count, whatever the `Host` field says.
- **Editing the file in `sites-enabled`.** It is a link to the file in `sites-available`, so an editor that writes a new file in its place breaks the link, and `a2dissite` no longer removes what it should. Edit the file in `sites-available`.
- **Looking for a `404` in the error log.** At `LogLevel warn`, a missing file is not logged there; the access log has every request, with its status.
- **Starting nginx while Apache runs.** Both want port 80: `bind() to 0.0.0.0:80 failed (98: Address already in use)`. Stop one, or give one another `Listen` port.
```

```quiz
id: apache-names
question: "On a Rocky Linux server, which file holds what `/etc/apache2/apache2.conf` holds on Ubuntu?"
options:
  - text: "`/etc/httpd/conf/httpd.conf`"
    correct: true
  - "`/etc/apache2/httpd.conf`"
  - "`/etc/httpd/conf.d/apache2.conf`"
  - "`/usr/local/apache2/conf/httpd.conf`"
explain: "Red Hat and its rebuilds keep upstream's names: the program and package are `httpd`, the main file `httpd.conf` under `/etc/httpd/conf`, with more files in `conf.d` and `conf.modules.d`. `/usr/local/apache2` is a build from source."
```

```quiz
id: apache-default-vhost
question: "`000-default.conf`, `blog.conf` and `shop.conf` are all `<VirtualHost *:80>`. A request comes with `Host: nothing.test`. Which site answers it?"
options:
  - text: "`000-default.conf`'s: the first one read for `*:80`"
    correct: true
  - "None: Apache answers `400 Bad Request`"
  - "`shop.conf`'s, as the last one read"
  - "Any of them, at random"
explain: "When no `ServerName` or `ServerAlias` matches, the first site for that address and port answers, which `apache2ctl -S` shows as `default server`. The files are read in alphabetical order, so `000-` comes first."
```

```quiz
id: apache-ip-first
question: "`intranet.conf` is `<VirtualHost 192.168.10.2:80>`, and `shop.conf` is `<VirtualHost *:80>` with `ServerName shop.test`. `curl -H \"Host: shop.test\" http://192.168.10.2/` gets which site?"
options:
  - text: "The intranet: a site for that address takes its connections, and the `*:80` sites are not looked at"
    correct: true
  - "The shop, as the name matches"
  - "The default site, as neither matches both"
  - "None: `400`, as the name and the address disagree"
explain: "Apache picks by the connection's address first, and only then by name among the sites for that address. `192.168.10.2:80` is more specific than `*:80`, so only the intranet counts there."
```

```quiz
id: apache-a2ensite
question: "`sudo a2ensite shop` says `Enabling site shop.` What has it done?"
options:
  - text: "Made the link `sites-enabled/shop.conf` to `../sites-available/shop.conf`; the server serves the site after a reload"
    correct: true
  - "Copied `shop.conf` into `sites-enabled` and reloaded Apache"
  - "Added an `Include` line to `apache2.conf`"
  - "Started a second Apache for the site"
explain: "The `a2en*` and `a2dis*` scripts make and remove links, and say what to run next. Until a reload, the running server has not read the file."
```

```quiz
id: apache-broken-reload
question: "`shop.conf` has a typing mistake that `apache2ctl configtest` reports, and someone runs `systemctl reload apache2` anyway. What happens?"
options:
  - text: "The reload fails, and the server keeps serving with the configuration it had"
    correct: true
  - "The server stops, and every site is down"
  - "The server loads every site but the shop"
  - "The reload works, and the line is ignored"
explain: "`apachectl graceful` tests the files before it signals the server. It is `systemctl restart` that takes the server down: the stop works, and the start fails on the same line."
```

```quiz
id: apache-redirect-prefix
question: "A site has `Redirect permanent /old-catalog http://shop.test/catalog`. What does `GET /old-catalog/shoes` get?"
options:
  - text: "`301`, with `Location: http://shop.test/catalog/shoes`"
    correct: true
  - "`301`, with `Location: http://shop.test/catalog`"
  - "`302`, with `Location: http://shop.test/catalog/shoes`"
  - "`404`, as the path is not exactly `/old-catalog`"
explain: "`Redirect` matches a prefix and carries the rest of the path over. `permanent` is `301`; a `Redirect` without a status is `302`. `RedirectMatch` is the one that matches a regular expression."
```

```quiz
id: apache-rewrite-internal
question: "A site has `RewriteRule ^/p/([a-z]+)$ /products/$1.html [L]`. What does a client that asks for `/p/shoes` get?"
options:
  - text: "`200` and the contents of `/products/shoes.html`, with no `Location`"
    correct: true
  - "`301`, with `Location: /products/shoes.html`"
  - "`404`, as `/p/shoes` is not a file"
  - "`500`, as `[L]` needs `[R]`"
explain: "Without `[R]`, a rewrite happens inside the server: the client sees its own address answered. `[R=301]` would make it a redirect."
```

```quiz
id: apache-log-fields
question: "`192.168.10.11 - - [31/Oct/2026:20:10:09 +0000] \"GET / HTTP/1.1\" 200 240 \"-\" \"curl/8.18.0\"` is a line in the `combined` format. What is `240`?"
options:
  - text: "The bytes Apache sent, header included: `%O`"
    correct: true
  - "The bytes of the page alone"
  - "How long the request took, in microseconds"
  - "The client's port"
explain: "`combined` is `%h %l %u %t \"%r\" %>s %O`, then the `Referer` and `User-Agent` fields. `%O` counts what went out on the wire; `%b` would be the body alone, and `%D` the time."
```

```task
id: apache-name-vhost
title: A site by name
goal: |
  In the lab machine, `web-lab` is running, Apache serves its default site, and `/etc/hosts` points `news.test` and `www.news.test` at `192.168.10.1`. Serve `/var/www/news` as a site of its own for both names, in a file in `sites-available` that you turn on. Every other name must still get the default site.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; mkdir -p /var/www/news; echo "<h1>News</h1>" > /var/www/news/index.html; grep -q news.test /etc/hosts || echo "192.168.10.1 news.test www.news.test" >> /etc/hosts; systemctl start apache2'
hints:
  - 'A `<VirtualHost *:80>` with `ServerName news.test`, `ServerAlias www.news.test` and `DocumentRoot /var/www/news`.'
  - 'Write it as `/etc/apache2/sites-available/news.conf`: `sudo tee` with a here-document does it without an editor.'
  - '`sudo a2ensite news`, `sudo apache2ctl configtest`, then `sudo systemctl reload apache2`. `curl http://www.news.test/` should print `<h1>News</h1>`.'
checks:
  - name: pc1 gets the news site for news.test and www.news.test
    run: |
      lab run 'for i in $(seq 20); do a=$(ip netns exec pc1 curl -s http://news.test/); b=$(ip netns exec pc1 curl -s http://www.news.test/); [ "$a $b" = "<h1>News</h1> <h1>News</h1>" ] && break; sleep 0.5; done; echo "$a $b"'
    expect: "<h1>News</h1> <h1>News</h1>"
  - name: news.test is a name-based site from sites-enabled, with www.news.test as its alias
    run: |
      lab run 'apache2ctl -S 2>/dev/null | grep -A1 "namevhost news.test (/etc/apache2/sites-enabled/" | tail -n 1 | sed "s/^ *//"'
    expect: alias www.news.test
  - name: other names still get the default site
    run: |
      lab run 'curl -s -H "Host: other.test" http://192.168.10.1/ | grep -o "<title>[^<]*"'
    expect: "<title>Apache2 Ubuntu Default Page: It works"
solution: |
  lab run 'printf "%s\n" "<VirtualHost *:80>" "    ServerName news.test" "    ServerAlias www.news.test" "    DocumentRoot /var/www/news" "</VirtualHost>" > /etc/apache2/sites-available/news.conf; a2ensite news; systemctl reload apache2'
```

```task
id: apache-ip-vhost
title: A site by address
goal: |
  In the lab machine, `web-lab` is running and Apache serves its default site on every address. Give the lab machine a second address on `lan0`, `192.168.10.3/24`, and serve `/var/www/intranet` on that address as an IP-based site: whatever name a client sends there, it gets the intranet, and `192.168.10.1` never serves it.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; mkdir -p /var/www/intranet; echo "<h1>Intranet</h1>" > /var/www/intranet/index.html; systemctl start apache2'
hints:
  - '`sudo ip addr add 192.168.10.3/24 dev lan0` adds the address. `Listen 80` already takes port 80 on it.'
  - 'An IP-based site names its address: `<VirtualHost 192.168.10.3:80>`, with `DocumentRoot /var/www/intranet`.'
  - 'Put it in `/etc/apache2/sites-available/intranet.conf`, `sudo a2ensite intranet` and reload. `sudo apache2ctl -S` lists `192.168.10.3:80` on a line of its own.'
checks:
  - name: pc1 gets the intranet at 192.168.10.3, whatever name it sends
    run: |
      lab run 'for i in $(seq 10); do a=$(ip netns exec pc1 curl -s -m 1 http://192.168.10.3/); b=$(ip netns exec pc1 curl -s -m 1 -H "Host: shop.test" http://192.168.10.3/); [ "$a $b" = "<h1>Intranet</h1> <h1>Intranet</h1>" ] && break; sleep 0.5; done; echo "$a $b"'
    expect: "<h1>Intranet</h1> <h1>Intranet</h1>"
  - name: Apache has a site for 192.168.10.3:80
    run: |
      lab run 'apache2ctl -S 2>/dev/null | grep -oE "^192\.168\.10\.3:80"'
    expect: "192.168.10.3:80"
  - name: 192.168.10.1 still serves the default site, even for the name 192.168.10.3
    run: |
      lab run 'curl -s -H "Host: 192.168.10.3" http://192.168.10.1/ | grep -o "<title>[^<]*"'
    expect: "<title>Apache2 Ubuntu Default Page: It works"
solution: |
  lab run 'ip addr add 192.168.10.3/24 dev lan0; printf "%s\n" "<VirtualHost 192.168.10.3:80>" "    DocumentRoot /var/www/intranet" "</VirtualHost>" > /etc/apache2/sites-available/intranet.conf; a2ensite intranet; systemctl reload apache2'
```

```task
id: apache-redirect-log
title: A redirect and a log of its own
goal: |
  In the lab machine, Apache serves `shop.test` from `/etc/apache2/sites-available/shop.conf`, and logs its requests to `other_vhosts_access.log` with any other site's. Make every path under `/sale` redirect permanently to the same path under `http://shop.test/offers`, so `/sale/shoes` goes to `http://shop.test/offers/shoes`, and give the site an access log of its own, `/var/log/apache2/shop-access.log`, in the `combined` format.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; mkdir -p /var/www/shop; echo "<h1>Shop</h1>" > /var/www/shop/index.html; grep -q shop.test /etc/hosts || echo "192.168.10.1 shop.test" >> /etc/hosts; printf "%s\n" "<VirtualHost *:80>" "    ServerName shop.test" "    DocumentRoot /var/www/shop" "</VirtualHost>" > /etc/apache2/sites-available/shop.conf; a2ensite -q shop; systemctl start apache2'
hints:
  - '`Redirect permanent /sale http://shop.test/offers` matches the prefix and carries the rest of the path over.'
  - '`CustomLog ${APACHE_LOG_DIR}/shop-access.log combined`, inside the `<VirtualHost>`.'
  - 'Test with `sudo apache2ctl configtest`, reload, then `curl -I http://shop.test/sale/shoes`.'
checks:
  - name: /sale/shoes redirects permanently to http://shop.test/offers/shoes
    run: |
      lab run 'for i in $(seq 20); do r=$(curl -s -o /dev/null -w "%{http_code} %{redirect_url}" http://shop.test/sale/shoes); [ "$r" = "301 http://shop.test/offers/shoes" ] && break; sleep 0.5; done; echo "$r"'
    expect: "301 http://shop.test/offers/shoes"
  - name: shop.test logs to shop-access.log in the combined format
    run: |
      lab run 'curl -s -o /dev/null -A lab-check http://shop.test/; grep -cE "^192\.168\.10\.1 - - \[[^]]+\] \"GET / HTTP/1\.1\" 200 [0-9]+ \"-\" \"lab-check\"$" /var/log/apache2/shop-access.log' | sed 's/^[1-9][0-9]*$/logged/'
    expect: logged
solution: |
  lab run 'printf "%s\n" "<VirtualHost *:80>" "    ServerName shop.test" "    DocumentRoot /var/www/shop" "    CustomLog /var/log/apache2/shop-access.log combined" "    Redirect permanent /sale http://shop.test/offers" "</VirtualHost>" > /etc/apache2/sites-available/shop.conf; systemctl reload apache2'
```
