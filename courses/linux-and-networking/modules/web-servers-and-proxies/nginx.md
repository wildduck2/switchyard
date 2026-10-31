---
id: nginx
title: "nginx"
summary: "nginx as Ubuntu packs it: a master process that reads the configuration and opens the ports, and workers that each serve thousands of connections; `/etc/nginx/nginx.conf` and the files it includes, with its directives and the `main`, `events`, `http`, `server` and `location` blocks they sit in; a site of its own in `sites-available`, turned on with a link in `sites-enabled`; `nginx -t` and `-T` before every reload, and what a broken file does to a reload and to a restart; the signals that `nginx -s` sends; and the worker settings that set how many clients it serves at once."
minutes: 45
objectives:
  - Name nginx's processes and files on Ubuntu (`/usr/sbin/nginx`, `/etc/nginx/nginx.conf`, `sites-available`, `sites-enabled`, `conf.d`), and read the directives and blocks of its configuration
  - Serve a site of its own from a `server` block in `sites-available`, turned on with a link in `sites-enabled`
  - Test a change with `nginx -t`, read the whole configuration with `nginx -T`, reload it, and say what a broken file does to a reload and to a restart
  - Control nginx with `nginx -s` and its signals, and set `worker_processes`, `worker_connections` and `server_tokens`
sources:
  - title: "nginx: Beginner's Guide"
    url: https://nginx.org/en/docs/beginners_guide.html
  - title: "nginx: Controlling nginx"
    url: https://nginx.org/en/docs/control.html
  - title: "nginx: Command-line parameters"
    url: https://nginx.org/en/docs/switches.html
  - title: "nginx: Core functionality"
    url: https://nginx.org/en/docs/ngx_core_module.html
  - title: "nginx: Module ngx_http_core_module"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html
  - title: "nginx: Module ngx_http_stub_status_module"
    url: https://nginx.org/en/docs/http/ngx_http_stub_status_module.html
resources:
  - title: "nginx: Alphabetical index of directives"
    url: https://nginx.org/en/docs/dirindex.html
    kind: reference
    note: "Every directive, each with its contexts, its default and the module it comes from."
  - title: "nginx: Configuration file measurement units"
    url: https://nginx.org/en/docs/syntax.html
    kind: reference
    note: "How sizes and times are written in nginx's files: `20k`, `1m`, `75s`, `1h`."
  - title: "nginx: Connection processing methods"
    url: https://nginx.org/en/docs/events.html
    kind: reference
    note: "`epoll` and the other ways a worker waits on many connections at once."
  - title: "nginx: Module ngx_http_log_module"
    url: https://nginx.org/en/docs/http/ngx_http_log_module.html
    kind: reference
    note: "`access_log` and `log_format`, which *nginx sites and locations* uses."
---

## nginx in the lab machine

*HTTP on the wire* and *HTTP/1.1, HTTP/2 and HTTP/3* sent requests to nginx and changed a line or two of it. This lesson reads it whole. **nginx**, said "engine x", was written by Igor Sysoev in 2002 for a Russian site with more clients than Apache could hold; it serves files, and passes requests on to other servers, as *Reverse proxies and load balancing* sets up. Apache and nginx both want port 80, so Apache stops first:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/web-lab

$ sudo systemctl stop apache2; sudo systemctl start nginx; systemctl is-active nginx
active

$ nginx -v; dpkg-query -W -f '${Package} ${Version}\n' nginx nginx-common
nginx version: nginx/1.28.3 (Ubuntu)
nginx 1.28.3-2ubuntu1.11
nginx-common 1.28.3-2ubuntu1.11
```

- **`nginx -v`** prints the version: 1.28 is a **stable** branch, with even numbers, which gets fixes only; the **mainline** branch, with odd numbers, gets the new features first.
- **`nginx`** is the program, **`nginx-common`** the files around it: `/etc/nginx`, the unit, the log rotation. Debian and Ubuntu put more modules in packages of their own, named `libnginx-mod-...`, and in `nginx-extras`.

Red Hat, Rocky and Fedora package it as `nginx` too, with the same `/etc/nginx/nginx.conf`, but no `sites-available`: sites go in `/etc/nginx/conf.d/*.conf`, and the workers run as `nginx`, not `www-data`. The packages from nginx.org are laid out the same way.

## The master and its workers

```console runnable
$ ps -o user,pid,ppid,nlwp,args -C nginx; nproc; cat /run/nginx.pid
USER         PID    PPID NLWP COMMAND
root         277       1    1 nginx: master process /usr/sbin/nginx -g daemon on; master_process on;
www-data     278     277    1 nginx: worker process
www-data     279     277    1 nginx: worker process
www-data     280     277    1 nginx: worker process
www-data     281     277    1 nginx: worker process
4
277
```

- The **master process**, as `root`, reads the configuration, opens the ports and the log files, starts the workers and watches them. It serves no request.
- The **worker processes**, as `www-data`, serve every request. There are four because there are four CPUs here, `nproc`; the lab machine may have another number.
- **`NLWP 1`**: each has one thread. Where Apache's `event` MPM gives each request in flight a thread of its own, an nginx worker serves thousands of connections in one thread: it asks the kernel, through **`epoll`**, which of its connections can be read or written, does what it can on each without waiting, and asks again. A slow client costs a few hundred bytes of memory, not a thread.
- **`/run/nginx.pid`** holds the master's PID, for the commands that send it signals.

The unit that starts it:

```console runnable
$ systemctl cat nginx | grep -E "^(Exec|Type|PIDFile|TimeoutStopSec|KillMode)"
Type=forking
PIDFile=/run/nginx.pid
ExecStartPre=/usr/sbin/nginx -t -q -g 'daemon on; master_process on;'
ExecStart=/usr/sbin/nginx -g 'daemon on; master_process on;'
ExecReload=/usr/sbin/nginx -g 'daemon on; master_process on;' -s reload
ExecStop=-/sbin/start-stop-daemon --quiet --stop --retry QUIT/5 --pidfile /run/nginx.pid
TimeoutStopSec=5
KillMode=mixed
```

| Line | What it does |
| --- | --- |
| `-g 'daemon on; master_process on;'` | Directives given on the command line, as if they were at the top of `nginx.conf`: go into the background, and run a master with workers |
| `Type=forking`, `PIDFile` | nginx forks into the background, so systemd waits for that and takes the master's PID from the file |
| `ExecStartPre=... -t -q` | Test the configuration first, and do not start if it is broken |
| `ExecReload=... -s reload` | `systemctl reload` sends the master the signal to read its files again |
| `ExecStop=... --retry QUIT/5` | `SIGQUIT`, a graceful stop, and if the master is still there after 5 seconds, `SIGTERM`, then `SIGKILL` |

## /etc/nginx

```console runnable
$ ls /etc/nginx; ls -l /etc/nginx/sites-enabled
conf.d        fastcgi_params  koi-win     modules-available  nginx.conf    scgi_params      sites-enabled  uwsgi_params
fastcgi.conf  koi-utf         mime.types  modules-enabled    proxy_params  sites-available  snippets       win-utf
total 0
lrwxrwxrwx 1 root root 34 Oct 31 19:46 default -> /etc/nginx/sites-available/default
```

| File or directory | What it holds |
| --- | --- |
| `nginx.conf` | The main file, the one nginx reads; it includes the others |
| `sites-available`, `sites-enabled` | A file for each site, and a link to each one that is turned on, as Apache's are on Ubuntu. nginx has no `a2ensite`: `ln -s` turns a site on, `rm` of the link turns it off |
| `conf.d` | Snippets read inside the `http` block, for every site; empty here |
| `modules-available`, `modules-enabled` | The `load_module` lines of dynamic modules, from the `libnginx-mod-...` packages; empty here |
| `mime.types` | The table of file extensions and the `Content-Type` each gets |
| `snippets` | Pieces a site includes: `fastcgi-php.conf` for PHP-FPM, and `snakeoil.conf` for a test certificate |
| `fastcgi_params`, `fastcgi.conf`, `proxy_params`, `scgi_params`, `uwsgi_params` | The variables or fields passed to an application server, for each protocol nginx speaks to one |
| `koi-utf`, `koi-win`, `win-utf` | Tables to convert Cyrillic character sets, from nginx's first years |

The main file, without its comments:

```console runnable
$ grep -v -E "^\s*(#|$)" /etc/nginx/nginx.conf
user www-data;
worker_processes auto;
worker_cpu_affinity auto;
pid /run/nginx.pid;
error_log /var/log/nginx/error.log;
include /etc/nginx/modules-enabled/*.conf;
events {
	worker_connections 768;
}
http {
	sendfile on;
	tcp_nopush on;
	types_hash_max_size 2048;
	server_tokens build; # Recommended practice is to turn this off
	include /etc/nginx/mime.types;
	default_type application/octet-stream;
	ssl_protocols TLSv1.2 TLSv1.3; # Dropping SSLv3 (POODLE), TLS 1.0, 1.1
	ssl_prefer_server_ciphers off; # Don't force server cipher order.
	access_log /var/log/nginx/access.log;
	gzip on;
	include /etc/nginx/conf.d/*.conf;
	include /etc/nginx/sites-enabled/*;
}
```

The file is made of **directives**. A simple one is a name, its arguments separated by spaces, and a **`;`**: `worker_processes auto;`. A **block** directive has a `{ }` in place of the `;`, with more directives inside: `events { ... }` and `http { ... }`. A block is a **context**, and each directive may sit only in the contexts its documentation names:

| Context | Inside | What goes in it |
| --- | --- | --- |
| `main` | Nothing: the top of `nginx.conf` | The whole server: `user`, `worker_processes`, `pid`, `error_log`, `load_module` |
| `events` | `main` | How the workers take connections: `worker_connections` |
| `http` | `main` | Everything about HTTP: types, logs, compression, and the `server` blocks |
| `server` | `http` | One site: `listen`, `server_name`, `root` |
| `location` | `server`, or another `location` | A set of URLs in a site, and what to do with them |
| `stream`, `mail` | `main` | Proxying TCP and UDP, and mail; Ubuntu's file has a `mail` block in comments |

A directive set in an outer block holds in the blocks inside it, unless one of them sets it again: `access_log` in `http` is the log of every site that has none of its own. **`include`** reads other files in its place, as if they were written there, so the files of `sites-enabled` are inside `http`, and hold `server` blocks. What the others set:

| Directive | What it sets |
| --- | --- |
| `user www-data` | The account the workers run as |
| `worker_processes auto` | A worker for each CPU |
| `worker_cpu_affinity auto` | Each worker kept on a CPU of its own, so it keeps that CPU's cache |
| `pid /run/nginx.pid` | Where the master writes its PID |
| `error_log /var/log/nginx/error.log` | The error log, at its default level, `error`: problems, not notices |
| `worker_connections 768` | The connections each worker may hold at once, clients and back ends together |
| `sendfile on` | The kernel copies a file to the socket itself, without nginx reading it in |
| `tcp_nopush on` | With `sendfile`, the header and the start of the file go out in full packets |
| `types_hash_max_size 2048` | The size of the table `mime.types` is kept in |
| `server_tokens build` | The version, and the name of the build, in the `Server` field and on error pages: `nginx/1.28.3 (Ubuntu)` |
| `include mime.types`, `default_type application/octet-stream` | The types by extension, and the type of a file with none of them: bytes, which a browser saves instead of showing |
| `ssl_protocols`, `ssl_prefer_server_ciphers` | The TLS versions served, for *TLS on web servers* |
| `access_log /var/log/nginx/access.log` | A line for each request, in the `combined` format |
| `gzip on` | Compression, for `text/html` alone, as *HTTP on the wire* saw |

## nginx -t and nginx -T

**`nginx -t`** reads the configuration, checks it, and says whether nginx would start with it, without touching the server that runs:

```console runnable
$ nginx -t; echo "exit $?"
2026/10/31 20:50:11 [warn] 295#295: the "user" directive makes sense only if the master process runs with super-user privileges, ignored in /etc/nginx/nginx.conf:1
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
2026/10/31 20:50:11 [emerg] 295#295: open() "/run/nginx.pid" failed (13: Permission denied)
nginx: configuration file /etc/nginx/nginx.conf test failed
exit 1

$ sudo nginx -t; echo "exit $?"
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
exit 0
```

The test opens the files the server would, so as `learner` it fails on `/run/nginx.pid`, which only `root` may write, after the syntax passed. With `sudo`, both lines pass and the exit status is 0. A message from nginx is the time, the level in brackets, the PID and the thread, `295#295`, the same number in a process of one thread, and the text, with the file and line it is about. **`-q`** prints only the errors, for scripts.

**`nginx -T`** does the test, then prints every file it read, each after a `# configuration file` line:

```console runnable
$ sudo nginx -T 2>/dev/null | grep "^# configuration file"
# configuration file /etc/nginx/nginx.conf:
# configuration file /etc/nginx/mime.types:
# configuration file /etc/nginx/sites-enabled/default:
```

The files the `include` lines pulled in, in the order nginx read them: `modules-enabled` and `conf.d` are empty, so they add nothing. `nginx -T` is the configuration nginx would run with, in one piece, to read or to `grep`, and it prints nothing on its standard output if the test fails.

## The default site

```console runnable
$ grep -v -E "^\s*(#|$)" /etc/nginx/sites-available/default
server {
	listen 80 default_server;
	listen [::]:80 default_server;
	root /var/www/html;
	index index.html index.htm index.nginx-debian.html;
	server_name _;
	location / {
		try_files $uri $uri/ =404;
	}
}
```

| Directive | What it sets |
| --- | --- |
| `listen 80 default_server`, `listen [::]:80 default_server` | Port 80 on every IPv4 and every IPv6 address, and this site for requests no other site claims |
| `root /var/www/html` | The directory a URL's path is looked up in: `/docs/a.html` is `/var/www/html/docs/a.html` |
| `index index.html index.htm index.nginx-debian.html` | The file to serve for a directory, the first of these that exists. Apache's package left an `index.html` in `/var/www/html`, so it is Apache's page that nginx serves |
| `server_name _` | A name no client sends, which matches nothing: the site is found as the default, not by name |
| `location / { try_files $uri $uri/ =404; }` | For every path, the file, then the directory, then `404` |

*nginx sites and locations* reads `server_name`, `location` and `try_files` in full.

## A site of its own

A site for `shop.test`, which `pc1` and `pc2` find in `/etc/hosts`, as their namespaces have no files of their own:

```console runnable
$ sudo mkdir -p /var/www/shop; echo "<h1>Shop</h1>" | sudo tee /var/www/shop/index.html; echo "192.168.10.1 shop.test" | sudo tee -a /etc/hosts
<h1>Shop</h1>
192.168.10.1 shop.test

$ sudo tee /etc/nginx/sites-available/shop >/dev/null <<'EOF'
> server {
>     listen 80;
>     listen [::]:80;
>     server_name shop.test;
>     root /var/www/shop;
>     index index.html;
> }
> EOF

$ sudo ln -s /etc/nginx/sites-available/shop /etc/nginx/sites-enabled/; ls -l /etc/nginx/sites-enabled
total 0
lrwxrwxrwx 1 root root 34 Oct 31 19:46 default -> /etc/nginx/sites-available/default
lrwxrwxrwx 1 root root 31 Oct 31 20:50 shop -> /etc/nginx/sites-available/shop
```

The file in `sites-available` is the site; the link in `sites-enabled` is what `include /etc/nginx/sites-enabled/*` reads. With the link's name left out, `ln -s` names it after the file. Test, then reload, and see what the reload does to the processes:

```console runnable
$ ps -o pid,args -C nginx | grep -v PID; sudo nginx -t && sudo systemctl reload nginx; sleep 1; ps -o pid,args -C nginx | grep -v PID
    277 nginx: master process /usr/sbin/nginx -g daemon on; master_process on;
    278 nginx: worker process
    279 nginx: worker process
    280 nginx: worker process
    281 nginx: worker process
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
    277 nginx: master process /usr/sbin/nginx -g daemon on; master_process on;
    337 nginx: worker process
    338 nginx: worker process
    339 nginx: worker process
    340 nginx: worker process
```

**`&&`** runs the reload only if the test passed. The master is the same process, with the same PID; the workers are new. On a reload the master reads the files again, opens any new ports and logs, starts workers with the new configuration, and tells the old ones to finish. No connection is refused on the way, as the listening sockets stay open in the master the whole time. `sleep 1` gives it the time: `systemctl reload` returns once the signal is sent, not once the new workers run.

```console runnable
$ curl -s http://shop.test/; sudo ip netns exec pc1 curl -s http://shop.test/; curl -s http://localhost/ | grep -o "<title>[^<]*"
<h1>Shop</h1>
<h1>Shop</h1>
<title>Apache2 Ubuntu Default Page: It works

$ sudo tail -n 3 /var/log/nginx/access.log
192.168.10.1 - - [31/Oct/2026:20:50:13 +0000] "GET / HTTP/1.1" 200 14 "-" "curl/8.18.0"
192.168.10.11 - - [31/Oct/2026:20:50:13 +0000] "GET / HTTP/1.1" 200 14 "-" "curl/8.18.0"
::1 - - [31/Oct/2026:20:50:13 +0000] "GET / HTTP/1.1" 200 10672 "-" "curl/8.18.0"
```

`shop.test` gets the new site, from the lab machine and from `pc1`; `localhost` matches no `server_name`, and gets the default site, with Apache's page. The site has no `access_log` of its own, so its requests go in `access.log` with every other site's, from `192.168.10.1`, the machine's own address on `lan0`, and from `pc1`, `192.168.10.11`.

## A reload does not cut a download

A file of 100,000 bytes, sent at 20 KB a second, takes about four seconds, as the first second's share goes at once; a reload in the middle of it shows what the old workers do. The same site gets a status page, from **`stub_status`**, for the machine alone, and a log of its own:

```console runnable
$ head -c 100000 /dev/zero | sudo tee /var/www/shop/big.bin >/dev/null

$ sudo tee /etc/nginx/sites-available/shop >/dev/null <<'EOF'
> server {
>     listen 80;
>     listen [::]:80;
>     server_name shop.test;
>     root /var/www/shop;
>     index index.html;
>     access_log /var/log/nginx/shop-access.log;
>     location /big.bin {
>         limit_rate 20k;
>     }
>     location = /status {
>         stub_status;
>         allow 127.0.0.1;
>         allow ::1;
>         allow 192.168.10.1;
>         deny all;
>     }
> }
> EOF

$ sudo nginx -t -q && sudo systemctl reload nginx
```

- **`access_log`** in the `server` block replaces the one from `http`, for this site.
- **`location /big.bin`**, **`limit_rate 20k`**: the URLs that start with `/big.bin` are sent at 20 KB a second to each connection.
- **`location = /status`**, **`stub_status`**: that one URL answers with nginx's counters. **`allow`** and **`deny`**, read in order, let in the machine's own addresses and refuse the rest, as Apache's `Require ip` did.

`-q` leaves only the errors, so a test that passes prints nothing. The download, in the background, with a reload a second into it:

```console runnable
$ (curl -s -o /dev/null -w "%{http_code} %{size_download} %{time_total}\n" http://shop.test/big.bin & sleep 1; sudo systemctl reload nginx; sleep 1; ps -o pid,args -C nginx | grep -v PID; curl -s http://shop.test/status; wait; ps -o pid,args -C nginx | grep -v PID)
    277 nginx: master process /usr/sbin/nginx -g daemon on; master_process on;
    377 nginx: worker process is shutting down
    389 nginx: worker process
    390 nginx: worker process
    391 nginx: worker process
    392 nginx: worker process
Active connections: 2
server accepts handled requests
 5 5 5
Reading: 0 Writing: 2 Waiting: 0
200 100000 4.043347
    277 nginx: master process /usr/sbin/nginx -g daemon on; master_process on;
    389 nginx: worker process
    390 nginx: worker process
    391 nginx: worker process
    392 nginx: worker process
```

- **`worker process is shutting down`**: the old worker that holds the download takes no new connection, and finishes the one it has. The other three old workers had nothing to finish, and are gone.
- The download got its **`200`** and all **100000** bytes, in about four seconds.
- After it, the old worker is gone, and the four new ones are left.
- **`stub_status`**: **`Active connections`**, open now, the download and this one; **`accepts`**, **`handled`** and **`requests`**, counted since nginx started, across reloads; **`Reading`** a request, **`Writing`** an answer, and **`Waiting`**, idle with keep-alive.

```console runnable
$ sudo ip netns exec pc1 curl -s -i http://shop.test/status | head -n 1; curl -s -o /dev/null -w "%{http_code}\n" http://shop.test/nothing.html
HTTP/1.1 403 Forbidden
404

$ sudo tail -n 2 /var/log/nginx/shop-access.log; sudo tail -n 2 /var/log/nginx/error.log
192.168.10.11 - - [31/Oct/2026:20:50:19 +0000] "GET /status HTTP/1.1" 403 162 "-" "curl/8.18.0"
192.168.10.1 - - [31/Oct/2026:20:50:19 +0000] "GET /nothing.html HTTP/1.1" 404 162 "-" "curl/8.18.0"
2026/10/31 20:50:19 [error] 389#389: *6 access forbidden by rule, client: 192.168.10.11, server: shop.test, request: "GET /status HTTP/1.1", host: "shop.test"
2026/10/31 20:50:19 [error] 391#391: *7 open() "/var/www/shop/nothing.html" failed (2: No such file or directory), client: 192.168.10.1, server: shop.test, request: "GET /nothing.html HTTP/1.1", host: "shop.test"
```

The requests now go to `shop-access.log`. The error log has a line for the `403`, **`access forbidden by rule`**, and for the `404`, the **`open()`** of a file that is not there, each with the worker's PID, the connection's number after `*`, the client, the site and the request. Where Apache logs a missing file only at `LogLevel info`, nginx logs it at `error`; `log_not_found off` turns that off, for a site where it is noise.

## When the file is wrong

A `;` taken off the end of the `root` line:

```console runnable
$ sudo sed -i "s|root /var/www/shop;|root /var/www/shop|" /etc/nginx/sites-available/shop; sudo nginx -t; echo "exit $?"
2026/10/31 20:50:20 [emerg] 420#420: invalid number of arguments in "root" directive in /etc/nginx/sites-enabled/shop:6
nginx: configuration file /etc/nginx/nginx.conf test failed
exit 1
```

**`[emerg]`** is the level of a configuration nginx cannot run with. Without its `;`, `root` runs on into the next line, and takes `/var/www/shop`, `index` and `index.html` as its arguments, where it takes one: **`invalid number of arguments`**. The file is named by the path nginx read it from, the link in `sites-enabled`, with the line the directive ended on. A reload of it:

```console runnable
$ sudo systemctl reload nginx; echo "exit $?"; systemctl is-active nginx; curl -s http://shop.test/
Job for nginx.service failed.
See "systemctl status nginx.service" and "journalctl -xeu nginx.service" for details.
exit 1
active
<h1>Shop</h1>

$ sudo journalctl -u nginx -o cat | tail -n 4
Reloading nginx.service - A high performance web server and a reverse proxy server...
2026/10/31 20:50:20 [emerg] 425#425: invalid number of arguments in "root" directive in /etc/nginx/sites-enabled/shop:6
nginx.service: Control process exited, code=exited, status=1/FAILURE
Reload failed for nginx.service - A high performance web server and a reverse proxy server.
```

The reload failed, and nginx is still **`active`**, serving the configuration it had. `nginx -s reload`, which `ExecReload` runs, reads the files first, to find the PID file, and stops at the error without sending the signal; its message went to the journal, not to `error.log`. A `SIGHUP` sent to the master by hand gets past that check, and the master reads the files itself:

```console runnable
$ sudo kill -HUP $(cat /run/nginx.pid); sleep 1; sudo tail -n 1 /var/log/nginx/error.log; curl -s http://shop.test/
2026/10/31 20:50:21 [emerg] 277#277: invalid number of arguments in "root" directive in /etc/nginx/sites-enabled/shop:6
<h1>Shop</h1>
```

The master writes the error to its own log, and keeps the old workers. Either way, a broken file never replaces a working configuration on a reload. A restart is another matter:

```console runnable
$ sudo systemctl restart nginx; systemctl is-active nginx; curl -s -o /dev/null -w "%{http_code}\n" http://shop.test/
Job for nginx.service failed because the control process exited with error code.
See "systemctl status nginx.service" and "journalctl -xeu nginx.service" for details.
failed
000
```

`restart` stops nginx, then `ExecStartPre`'s test fails, and nothing starts: **`000`** is curl finding no server at all, for every site. The fix, then a start:

```console runnable
$ sudo sed -i "s|root /var/www/shop$|root /var/www/shop;|" /etc/nginx/sites-available/shop; sudo nginx -t -q && sudo systemctl start nginx; curl -s http://shop.test/
<h1>Shop</h1>
```

Three more mistakes, in a file of `conf.d`, which is read inside `http`; each is taken out again after the test:

```console runnable
$ echo "gzip_level 5;" | sudo tee /etc/nginx/conf.d/lab.conf; sudo nginx -t; sudo rm /etc/nginx/conf.d/lab.conf
gzip_level 5;
2026/10/31 20:50:23 [emerg] 483#483: unknown directive "gzip_level" in /etc/nginx/conf.d/lab.conf:1
nginx: configuration file /etc/nginx/nginx.conf test failed

$ echo "worker_processes 2;" | sudo tee /etc/nginx/conf.d/lab.conf; sudo nginx -t; sudo rm /etc/nginx/conf.d/lab.conf
worker_processes 2;
2026/10/31 20:50:23 [emerg] 493#493: "worker_processes" directive is not allowed here in /etc/nginx/conf.d/lab.conf:1
nginx: configuration file /etc/nginx/nginx.conf test failed

$ echo "server_tokens off;" | sudo tee /etc/nginx/conf.d/lab.conf; sudo nginx -t; sudo rm /etc/nginx/conf.d/lab.conf
server_tokens off;
2026/10/31 20:50:23 [emerg] 503#503: "server_tokens" directive is duplicate in /etc/nginx/conf.d/lab.conf:1
nginx: configuration file /etc/nginx/nginx.conf test failed
```

| Message | What it means |
| --- | --- |
| `unknown directive "gzip_level"` | No module has a directive of that name: a typo, here for `gzip_comp_level`, or a module that is not loaded |
| `"worker_processes" directive is not allowed here` | The directive exists, but not in this context: `worker_processes` is for `main`, and `conf.d` is read inside `http` |
| `"server_tokens" directive is duplicate` | Set twice in the same block: `nginx.conf` sets it already. Change the line where it is |
| `invalid number of arguments` | Too many or too few, most often a `;` left out |

`nginx -t` stops at the first error it finds, so a file with three mistakes takes three tests.

## Signals

**`nginx -s`** sends the master a signal, from the PID in `/run/nginx.pid`:

| Command | Signal | What the master does |
| --- | --- | --- |
| `nginx -s reload` | `SIGHUP` | Reads the configuration again, starts new workers, and lets the old ones finish |
| `nginx -s quit` | `SIGQUIT` | Stops gracefully: the workers finish the requests in flight, then exit |
| `nginx -s stop` | `SIGTERM` | Stops at once, cutting the connections |
| `nginx -s reopen` | `SIGUSR1` | Opens the log files again, for log rotation |
| (none) | `SIGUSR2`, `SIGWINCH` | Starts a new binary next to the old one, and stops the old one's workers: an upgrade of nginx with no connection refused |

```console runnable
$ sudo nginx -s quit; sleep 1; systemctl is-active nginx; sudo systemctl start nginx; systemctl is-active nginx
2026/10/31 20:50:23 [notice] 509#509: signal process started
inactive
active
```

The **signal process** is the `nginx -s` just run, which sends the signal and exits. systemd sees the master go, and the unit is `inactive`. Behind systemd, it works, but `systemctl stop` and `reload` are the ways that keep systemd's view right. `reopen` is what log rotation uses:

```console runnable
$ cat /etc/logrotate.d/nginx
/var/log/nginx/*.log {
	daily
	missingok
	rotate 14
	compress
	delaycompress
	notifempty
	create 0640 www-data adm
	sharedscripts
	prerotate
		if [ -d /etc/logrotate.d/httpd-prerotate ]; then \
			run-parts /etc/logrotate.d/httpd-prerotate; \
		fi \
	endscript
	postrotate
		invoke-rc.d nginx rotate >/dev/null 2>&1
	endscript
}
```

Every day, `logrotate` renames each log, keeps 14, and compresses all but the newest old one; then **`invoke-rc.d nginx rotate`** sends `SIGUSR1`. Until then, nginx writes to the renamed file, through the descriptor it opened: a file's name is not what a process writes to. *Log rotation* set up the same `postrotate` for a log of its own.

## Workers and connections

Each worker holds at most `worker_connections` connections at once, so nginx serves at most `worker_processes` × `worker_connections` of them: 4 × 768 = 3,072 here. A connection to a back end counts too, so a proxy serves half that many clients. Limits small enough to hit, one worker of 16:

```console runnable
$ sudo sed -i -e "s/^worker_processes auto;/worker_processes 1;/" -e "s/worker_connections 768;/worker_connections 16;/" /etc/nginx/nginx.conf; sudo nginx -t -q && sudo systemctl reload nginx; sleep 1; ps -o pid,args -C nginx | grep -v PID
    520 nginx: master process /usr/sbin/nginx -g daemon on; master_process on;
    540 nginx: worker process
```

Twenty slow downloads at once, each printing its status code, counted:

```console runnable
$ (for i in $(seq 20); do curl -s -o /dev/null -w "%{http_code}\n" http://shop.test/big.bin & done; wait) | sort | uniq -c
      7 000
     13 200

$ sudo grep alert /var/log/nginx/error.log | tail -n 1
2026/10/31 20:50:26 [alert] 540#540: 16 worker_connections are not enough
```

- **`200`** for the downloads that got a connection; **`000`** for those nginx closed as soon as it took them, with no answer: the client sees the connection cut.
- **`[alert] 16 worker_connections are not enough`**: the line to look for when clients are cut off under load. The two listening sockets, one for IPv4 and one for IPv6, use connections too.

Unlike Apache's `MaxRequestWorkers`, nginx does not make the extra clients wait: it cuts them off. Each connection is also a file descriptor, and a process may open only so many:

```console runnable
$ w=$(pgrep -u www-data nginx | head -n 1); sudo grep "open files" /proc/$w/limits
Max open files            1024                 524288               files
```

A worker may open 1,024 files: its soft limit, which it may raise itself up to the hard limit, 524,288. A proxy holds two descriptors for each client, and a file it sends a third, so `worker_connections` past a few hundred needs **`worker_rlimit_nofile`** in `main`, which sets the workers' limit. *Resource limits* set these limits for a shell and a unit. The settings put back:

```console runnable
$ sudo sed -i -e "s/^worker_processes 1;/worker_processes auto;/" -e "s/worker_connections 16;/worker_connections 768;/" /etc/nginx/nginx.conf; sudo nginx -t -q && sudo systemctl reload nginx
```

## Modules and the version

nginx's modules are built into the program, chosen when it is compiled. **`nginx -V`** prints how it was:

```console runnable
$ nginx -V 2>&1 | tr " " "\n" | grep -E "^--(build|conf-path|error-log-path|http-log-path|pid-path|modules-path)"
--conf-path=/etc/nginx/nginx.conf
--http-log-path=/var/log/nginx/access.log
--error-log-path=stderr
--pid-path=/run/nginx.pid
--modules-path=/usr/lib/nginx/modules
--build=Ubuntu

$ nginx -V 2>&1 | tr " " "\n" | grep -c "^--with"; nginx -V 2>&1 | tr " " "\n" | grep -E "^--with-http_(stub_status|realip|ssl|v2|v3|sub)_module"
33
--with-http_ssl_module
--with-http_stub_status_module
--with-http_realip_module
--with-http_v2_module
--with-http_v3_module
--with-http_sub_module
```

- The **paths** are the defaults for what `nginx.conf` does not set, and **`--build=Ubuntu`** the build's name, which `server_tokens build` adds to the version. **`--error-log-path=stderr`**: until it has read `error_log`, nginx writes its errors to its standard error, which is why a failed test or reload lands in the terminal or the journal.
- **33 `--with`** options added modules, among them `stub_status`, used above, `realip`, which *Reverse proxies and load balancing* needs, and HTTP/2 and HTTP/3. A module that is not built in cannot be turned on by a line in a file.
- **`--modules-path`**: where **dynamic modules** go, each loaded by a `load_module` line from `modules-enabled`. None is installed here: the `libnginx-mod-...` packages put them there.

`server_tokens` is the version nginx announces, set once, in `nginx.conf`:

```console runnable
$ sudo sed -i "s/server_tokens build;/server_tokens off;/" /etc/nginx/nginx.conf; sudo nginx -t -q && sudo systemctl reload nginx; sleep 1; curl -s -I http://localhost/ | grep Server; curl -s http://localhost/nothing | grep center
Server: nginx
<center><h1>404 Not Found</h1></center>
<hr><center>nginx</center>
```

**`server_tokens off`** leaves the name and drops the version, in the `Server` field and at the foot of the error pages. A scanner that looks for servers with a known hole no longer finds the version; the hole is still there, so it is no substitute for updates.

## A second nginx

nginx is a program like any other, which reads the file `-c` names. A configuration of its own, with the least it needs, run next to the first:

```console runnable
$ sudo tee /tmp/mini.conf >/dev/null <<'EOF'
> pid /tmp/mini.pid;
> events {}
> http {
>     server {
>         listen 8081;
>         return 200 "hello from a second nginx\n";
>     }
> }
> EOF

$ sudo nginx -t -c /tmp/mini.conf && sudo nginx -c /tmp/mini.conf; sleep 1; curl -s http://localhost:8081/; ps -o user,pid,ppid,args -C nginx
nginx: the configuration file /tmp/mini.conf syntax is ok
nginx: configuration file /tmp/mini.conf test is successful
hello from a second nginx
USER         PID    PPID COMMAND
root         520       1 nginx: master process /usr/sbin/nginx -g daemon on; master_process on;
www-data     640     520 nginx: worker process
www-data     641     520 nginx: worker process
www-data     642     520 nginx: worker process
www-data     643     520 nginx: worker process
root         661       1 nginx: master process nginx -c /tmp/mini.conf
nobody       662     661 nginx: worker process

$ sudo nginx -c /tmp/mini.conf -s quit; sleep 1; ps -o pid,args -C nginx | grep master
2026/10/31 20:50:34 [notice] 668#668: signal process started
    520 nginx: master process /usr/sbin/nginx -g daemon on; master_process on;
```

- **`events {}`** must be there, even empty; the rest takes its defaults.
- **`pid /tmp/mini.pid`**: the second master must not write the first one's `/run/nginx.pid`, or `systemctl reload` would signal the wrong master, and it would delete the file when it stops.
- **`return 200 "..."`** answers every request with that text, and no file: *nginx sites and locations* uses it to see which `location` answers.
- With no `user` line and no `worker_processes`, it runs one worker, as **`nobody`**: the compiled defaults.
- **`-s quit`** with **`-c`** reads that file's `pid` line, and signals the second master.

## Cleaning up

```console runnable
$ sudo systemctl stop nginx
```

```mistakes
- **Restarting after a change that was not tested.** `systemctl restart` stops nginx, then `ExecStartPre`'s test fails and nothing starts: every site is down. `sudo nginx -t`, then `systemctl reload`, which leaves the old configuration running when the new one is broken.
- **Reading `error.log` for why a reload failed.** A failed `systemctl reload` never reaches the master; its message is in `journalctl -u nginx`, or in the terminal of `nginx -t`.
- **Running `nginx -t` without `sudo`.** It fails on `/run/nginx.pid` and warns about `user`, whatever the files say. The test needs the rights the server has.
- **Writing a site in `sites-available` and nothing more.** nginx reads `sites-enabled`; without the link, the site does not exist, and its requests go to the default site.
- **A directive in the wrong block.** `worker_processes` in a `server` or a `conf.d` file is `not allowed here`. The directive index names each one's contexts.
- **Setting `server_tokens` again in `conf.d`.** `nginx.conf` sets it already, and a second line in the same block is `duplicate`. Change the line in `nginx.conf`.
- **Sizing `worker_connections` for clients alone.** A proxied request holds a connection to the client and one to the back end; a proxy needs twice the connections, and `worker_rlimit_nofile` to match.
- **Stopping nginx with `nginx -s stop` on a server systemd runs.** `stop` cuts every connection, and systemd learns of it afterwards. `systemctl stop` sends `SIGQUIT` and lets the requests in flight finish.
```

```quiz
id: nginx-master
question: "Which nginx process opens port 80 and reads `nginx.conf`?"
options:
  - text: "The master, as `root`"
    correct: true
  - "Each worker, as `www-data`, for itself"
  - "systemd, which hands the port to the workers"
  - "The first worker to start"
explain: "The master opens the ports and the logs and reads the configuration, as `root`; the workers, as `www-data`, are started with the sockets already open, and serve the requests."
```

```quiz
id: nginx-reload-download
question: "A client is halfway through a long download when nginx is reloaded with a good configuration. What happens to the download?"
options:
  - text: "It finishes: its old worker is `shutting down`, takes no new connection, and exits after it"
    correct: true
  - "It is cut, and the client must start again"
  - "It moves to a new worker, which sends the rest"
  - "The reload waits until the download ends"
explain: "The master starts new workers with the new configuration and tells the old ones to finish what they hold. The reload is done at once; the old worker lives as long as its last connection."
```

```quiz
id: nginx-broken-reload
question: "A site's file is missing a `;`. `sudo systemctl reload nginx` prints `Job for nginx.service failed`. What are the clients served now?"
options:
  - text: "The configuration nginx had before, as the reload never applied the broken one"
    correct: true
  - "Nothing: nginx is down until the file is fixed"
  - "Every site but the broken one"
  - "The new configuration, without the broken line"
explain: "A reload replaces the configuration only with one that passed the test. nginx stays `active` with the old one; it is a restart that would take it down."
```

```quiz
id: nginx-context
question: "`echo \"worker_processes 2;\" | sudo tee /etc/nginx/conf.d/workers.conf`, then `sudo nginx -t`. What does the test say?"
options:
  - text: "`\"worker_processes\" directive is not allowed here`, as `conf.d` is read inside `http`"
    correct: true
  - "`unknown directive \"worker_processes\"`"
  - "`syntax is ok`, and nginx starts two workers on the next reload"
  - "`\"worker_processes\" directive is duplicate`, as `nginx.conf` sets it"
explain: "`worker_processes` is a `main` directive. `include /etc/nginx/conf.d/*.conf` sits inside `http`, so the line is in the wrong context, which nginx checks before it would find the second `worker_processes`."
```

```quiz
id: nginx-sites-enabled
question: "`/etc/nginx/sites-available/blog` has a `server` block for `blog.test`, `nginx -t` passes, and nginx was reloaded, but `blog.test` gets the default site. Why?"
options:
  - text: "There is no link to it in `sites-enabled`, which is what `nginx.conf` includes"
    correct: true
  - "nginx needs a restart to read a new site"
  - "The file needs the `.conf` extension"
  - "`blog.test` must be in the default site's `server_name` too"
explain: "`include /etc/nginx/sites-enabled/*` reads the links, not `sites-available`. `sudo ln -s /etc/nginx/sites-available/blog /etc/nginx/sites-enabled/`, then a reload."
```

```quiz
id: nginx-capacity
question: "nginx runs 4 workers with `worker_connections 768`, as a reverse proxy, each request going to a back end. About how many clients can it serve at once?"
options:
  - text: "About 1,536"
    correct: true
  - "768"
  - "3,072"
  - "As many as the kernel's backlog of 511 lets in"
explain: "4 × 768 is 3,072 connections, and each proxied client holds two: its own and the one to the back end."
```

```quiz
id: nginx-signals
question: "Which signal does `logrotate`'s `invoke-rc.d nginx rotate` have sent to nginx's master, and why?"
options:
  - text: "`SIGUSR1`, so it opens its log files again, by name"
    correct: true
  - "`SIGHUP`, so it reloads its configuration"
  - "`SIGQUIT`, so it stops while the log is renamed"
  - "`SIGTERM`, so systemd restarts it with new files"
explain: "A renamed file keeps the descriptor nginx writes to. `SIGUSR1`, which `nginx -s reopen` sends too, makes it open `/var/log/nginx/access.log` again, the new file."
```

```quiz
id: nginx-tokens
question: "With `server_tokens off;` in `nginx.conf`, what does a `curl -I` show in the `Server` field?"
options:
  - text: "`Server: nginx`"
    correct: true
  - "No `Server` field"
  - "`Server: nginx/1.28.3`"
  - "`Server: nginx/1.28.3 (Ubuntu)`"
explain: "`off` drops the version and keeps the name. `build`, Ubuntu's setting, shows the version and the name of the build."
```

```task
id: nginx-site
title: A site of its own
goal: |
  In the lab machine, `web-lab` is running, nginx serves its default site, and `/etc/hosts` points `blog.test` at `192.168.10.1`. Serve `/var/www/blog` for `blog.test`, from a file `/etc/nginx/sites-available/blog` that you turn on with a link in `sites-enabled`. Every other name must still get the default site.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; mkdir -p /var/www/blog; echo "<h1>Blog</h1>" > /var/www/blog/index.html; grep -q blog.test /etc/hosts || echo "192.168.10.1 blog.test" >> /etc/hosts; systemctl start nginx'
hints:
  - 'A `server` block with `listen 80;`, `server_name blog.test;` and `root /var/www/blog;`. `sudo tee` with a here-document writes it without an editor.'
  - '`sudo ln -s /etc/nginx/sites-available/blog /etc/nginx/sites-enabled/` turns it on.'
  - '`sudo nginx -t && sudo systemctl reload nginx`, then `curl http://blog.test/` should print `<h1>Blog</h1>`.'
checks:
  - name: pc1 gets the blog for blog.test
    run: |
      lab run 'for i in $(seq 20); do a=$(ip netns exec pc1 curl -s -m 1 http://blog.test/); [ "$a" = "<h1>Blog</h1>" ] && break; sleep 0.5; done; echo "$a"'
    expect: "<h1>Blog</h1>"
  - name: sites-enabled/blog is a link to sites-available/blog
    run: |
      lab run 'test -L /etc/nginx/sites-enabled/blog && readlink -f /etc/nginx/sites-enabled/blog'
    expect: /etc/nginx/sites-available/blog
  - name: other names still get the default site
    run: |
      lab run 'curl -s -H "Host: other.test" http://192.168.10.1/ | grep -o "<title>[^<]*"'
    expect: "<title>Apache2 Ubuntu Default Page: It works"
solution: |
  lab run 'printf "%s\n" "server {" "    listen 80;" "    server_name blog.test;" "    root /var/www/blog;" "}" > /etc/nginx/sites-available/blog; ln -s /etc/nginx/sites-available/blog /etc/nginx/sites-enabled/; nginx -t -q && systemctl reload nginx'
```

```task
id: nginx-broken
title: A broken site
goal: |
  In the lab machine, nginx runs, and someone has written `/etc/nginx/sites-available/wiki`, for `wiki.test`, and linked it in `sites-enabled`, but did not test it: `sudo nginx -t` fails, and nginx still serves the configuration it had. Fix the file so the test passes, and reload: `pc1` must get `/var/www/wiki` for `wiki.test`, on port 80 alone.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; mkdir -p /var/www/wiki; echo "<h1>Wiki</h1>" > /var/www/wiki/index.html; grep -q wiki.test /etc/hosts || echo "192.168.10.1 wiki.test" >> /etc/hosts; systemctl start nginx; printf "%s\n" "server {" "    listen 80" "    server_name wiki.test;" "    root /var/www/wiki;" "    location / {" "        index index.html;" "        listen 8080;" "    }" "}" > /etc/nginx/sites-available/wiki; ln -sf /etc/nginx/sites-available/wiki /etc/nginx/sites-enabled/wiki'
hints:
  - '`sudo nginx -t` names the file and the line of the first mistake. Fix it, and test again: it stops at the first one.'
  - '`cat -A` shows where each line ends. A directive ends with `;`, and a `location` block may not hold every directive a `server` block may.'
  - 'Fix the lines with `sudo sed -i`, or write the file again with `sudo tee`. Reload, do not restart: until the file is fixed, a restart takes nginx down.'
checks:
  - name: the configuration passes nginx -t
    run: |
      lab run 'nginx -t -q 2>&1; echo "exit $?"'
    expect: exit 0
  - name: pc1 gets the wiki for wiki.test
    run: |
      lab run 'for i in $(seq 20); do a=$(ip netns exec pc1 curl -s -m 1 http://wiki.test/); [ "$a" = "<h1>Wiki</h1>" ] && break; sleep 0.5; done; echo "$a"'
    expect: "<h1>Wiki</h1>"
  - name: nothing listens on port 8080
    run: |
      lab run 'ss -Hltn "sport = :8080" | wc -l'
    expect: "0"
solution: |
  lab run 'sed -i -e "s/^    listen 80$/    listen 80;/" -e "/listen 8080;/d" /etc/nginx/sites-available/wiki; nginx -t -q && systemctl reload nginx'
```

```task
id: nginx-workers
title: Workers and the version
goal: |
  In the lab machine, nginx runs with Ubuntu's `nginx.conf`. Change it so nginx runs two workers, each holding up to 1024 connections, and names no version in its `Server` field or on its error pages. Apply it with a reload.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; systemctl start nginx'
hints:
  - '`worker_processes` is at the top of `/etc/nginx/nginx.conf`, `worker_connections` in its `events` block, and `server_tokens` in its `http` block. Change those lines; a second one elsewhere is a `duplicate`.'
  - '`sudo sed -i -e "s/^worker_processes auto;/worker_processes 2;/" ...` changes a line in place; `-e` can be given several times.'
  - '`sudo nginx -t && sudo systemctl reload nginx`, then `ps -o args -C nginx` and `curl -I http://localhost/`.'
checks:
  - name: nginx runs two workers
    run: |
      lab run 'for i in $(seq 20); do n=$(ps -o args= -C nginx | grep -c "worker process$"); [ "$n" = 2 ] && break; sleep 0.5; done; echo "$n"'
    expect: "2"
  - name: each worker holds up to 1024 connections
    run: |
      lab run 'nginx -T 2>/dev/null | grep -E "^\s*worker_connections" | awk "{print \$1, \$2}"'
    expect: "worker_connections 1024;"
  - name: the Server field names no version
    run: |
      lab run 'for i in $(seq 20); do s=$(curl -s -I http://localhost/ | grep -i "^server:" | tr -d "\r"); [ "$s" = "Server: nginx" ] && break; sleep 0.5; done; echo "$s"'
    expect: "Server: nginx"
solution: |
  lab run 'sed -i -e "s/^worker_processes auto;/worker_processes 2;/" -e "s/worker_connections 768;/worker_connections 1024;/" -e "s/server_tokens build;/server_tokens off;/" /etc/nginx/nginx.conf; nginx -t -q && systemctl reload nginx'
```
