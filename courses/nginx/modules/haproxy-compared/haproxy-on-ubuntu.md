---
id: haproxy-on-ubuntu
title: "HAProxy on Ubuntu"
summary: "Meet HAProxy as Ubuntu 26.04 ships it, the 3.2 long-term branch, and read its packaged configuration to see why the lab writes its own. Run it as the learner on port 8280 with nlab, compare one worker process with threads under a master against nginx's single-threaded workers, write global, defaults, frontend and backend sections with ACLs and use_backend rules next to nginx's server_name and location, test with haproxy -c, reload by signalling the master and poll, and see what the master CLI and Ubuntu's systemd unit do for the same reload."
minutes: 40
objectives:
  - "Name the HAProxy version Ubuntu 26.04 ships, the branches upstream maintains and what a long-term branch promises"
  - "Read Ubuntu's packaged haproxy.cfg line by line and say which lines need root and why the lab runs its own file"
  - "Compare HAProxy's master with one multi-threaded worker against nginx's master with single-threaded workers"
  - "Route requests with acl, use_backend and default_backend, next to nginx's server_name and location"
  - "Test a configuration with haproxy -c, reload with SIGUSR2 to the master and poll for the change, and use the master CLI"
sources:
  - title: "HAProxy 3.2 configuration manual"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "HAProxy 3.2 management guide"
    url: https://docs.haproxy.org/3.2/management.html
  - title: "HAProxy home page: branches and versions"
    url: https://www.haproxy.org/
  - title: "Ubuntu packages: haproxy in resolute (26.04)"
    url: https://packages.ubuntu.com/resolute/haproxy
  - title: "HAProxy blog: how HAProxy takes advantage of multi-core CPUs"
    url: https://www.haproxy.com/blog/how-haproxy-takes-advantage-of-multi-core-cpus
  - title: "HAProxy 3.2 source: the systemd unit"
    url: https://git.haproxy.org/?p=haproxy-3.2.git;a=blob_plain;f=admin/systemd/haproxy.service.in;hb=HEAD
  - title: "nginx: controlling nginx"
    url: https://nginx.org/en/docs/control.html
  - title: "nginx: ngx_http_upstream_module"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
---

## A load balancer, not a web server

HAProxy calls itself "The Reliable, High Performance TCP/HTTP Load Balancer", and that is the whole of its job: it takes connections and requests, decides where they go, and forwards them, in TCP mode or in HTTP mode. nginx does that job too, as the course has shown since [[reverse-proxy-basics]], but nginx started as a web server. The difference shows in what each one is missing:

| Job | nginx | HAProxy |
| --- | --- | --- |
| Serve files from disk | `root`, `try_files`, `sendfile` | No. It answers only with fixed responses loaded at start-up: error files, and `http-request return ... file`, a small file read once |
| Cache responses | `proxy_cache`: on disk, any size, keys in shared memory | A `cache` section in RAM: `total-max-size` in megabytes (at most 4095), objects up to `max-object-size`, only 200 responses, `max-age` 60 seconds unless raised |
| Talk to PHP-FPM | `fastcgi_pass` | A `fcgi-app` section and `use-fcgi-app` in a backend; the static files still need a web server |
| Balance, check and observe back ends | Passive checks in open source; active checks, a live API and per-server metrics in NGINX Plus | All of it in the open-source program |

HAProxy is open source; HAProxy Technologies sells HAProxy Enterprise on top of it, as F5 sells NGINX Plus on top of nginx. This module runs the open-source program and says where NGINX Plus has what open-source nginx lacks.

## The version in this lab

The add-on installed HAProxy from Ubuntu's own archive, with its packaged files left as they were. Ask it its version:

```console runnable
$ haproxy -v
HAProxy version 3.2.25-0ubuntu0.26.04.2 2026/10/27 - https://haproxy.org/
Status: long-term supported branch - will stop receiving fixes around Q2 2030.
Known bugs: http://www.haproxy.org/bugs/bugs-3.2.25.html
Running on: Linux 6.12.54-linuxkit #1 SMP aarch64
```
<!-- capture: the version and date of the installed package; the Running on line is the host's kernel -->

- **`3.2.25`** is the upstream release: branch 3.2, its 25th fix release. **`-0ubuntu0.26.04.2`** is Ubuntu's packaging: `0ubuntu0` marks a package that took a new upstream release into a stable Ubuntu release, here as an update to 26.04, the second build of it. 26.04 shipped with 3.2.9 in its release pocket; the security pocket moved it to 3.2.25 ([Ubuntu packages](https://packages.ubuntu.com/resolute/haproxy)).
- **`Status: long-term supported branch`**: HAProxy releases a new branch about every six months. Even-numbered branches (3.0, 3.2, 3.4) are long-term supported for five years; odd ones (3.1, 3.3) are maintained for a shorter time ([haproxy.org](https://www.haproxy.org/)). When this course was written, upstream's newest were 3.4.7 (long-term, released in 2026), 3.3.17 and 3.2.26.
- **`Known bugs`** points to the list of bugs fixed after this release, which is how HAProxy tells you what an update would bring.
- **`Running on`** is the kernel HAProxy runs on, which in this lab is the host's.

Compare nginx in this lab: it comes from nginx.org's mainline packages, the newest branch, because the course teaches the newest features. HAProxy here is the one most servers run: the distribution's long-term branch with its security fixes. Two lines from `haproxy -vv`, the long version, say what this build can do:

```console runnable
$ haproxy -vv | grep -E 'multi-threading|Prometheus exporter'
Built with multi-threading support (MAX_TGROUPS=32, MAX_THREADS=1024, default=2).
Built with the Prometheus exporter as a service
```
<!-- capture: default= is the number of CPUs the node sees, which varies by host; MAX_TGROUPS and MAX_THREADS are build limits -->

- **`default=2`** is the number of threads HAProxy starts when the configuration does not say: one per CPU the process may run on. Like nginx's `worker_processes auto`, it counts the host's CPUs in this lab, so the lab's configuration sets the number itself. `MAX_THREADS` and `MAX_TGROUPS` are the most threads and thread groups this build can run.
- **The Prometheus exporter** is compiled in: Ubuntu builds with `USE_PROMEX=1`. Upstream it is a build option, off unless the packager turns it on; the fifth lesson uses it.

The rest of `-vv` lists the libraries the build uses: OpenSSL for TLS, PCRE2 for regular expressions, and Lua for scripts, the job njs does for nginx.

## The packaged configuration

Ubuntu installs a configuration that starts nothing:

```console runnable
$ cat /etc/haproxy/haproxy.cfg
global
	log /dev/log	local0
	log /dev/log	local1 notice
	chroot /var/lib/haproxy
	stats socket /run/haproxy/admin.sock mode 660 level admin
	stats timeout 30s
	user haproxy
	group haproxy
	daemon

	# Default SSL material locations
	ca-base /etc/ssl/certs
	crt-base /etc/ssl/private

	# See: https://ssl-config.mozilla.org/#server=haproxy&server-version=2.0.3&config=intermediate
        ssl-default-bind-ciphers ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-CHACHA20-POLY1305:DHE-RSA-AES128-GCM-SHA256:DHE-RSA-AES256-GCM-SHA384
        ssl-default-bind-ciphersuites TLS_AES_128_GCM_SHA256:TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256
        ssl-default-bind-options ssl-min-ver TLSv1.2 no-tls-tickets

defaults
	log	global
	mode	http
	option	httplog
	option	dontlognull
        timeout connect 5000
        timeout client  50000
        timeout server  50000
	errorfile 400 /etc/haproxy/errors/400.http
	errorfile 403 /etc/haproxy/errors/403.http
	errorfile 408 /etc/haproxy/errors/408.http
	errorfile 500 /etc/haproxy/errors/500.http
	errorfile 502 /etc/haproxy/errors/502.http
	errorfile 503 /etc/haproxy/errors/503.http
	errorfile 504 /etc/haproxy/errors/504.http
```

Two sections, and no place for traffic yet. The **`global`** section holds process-wide settings, as nginx's main context does:

- **`log /dev/log local0`** sends logs to the system's syslog socket with the facility `local0`; the second `log` line sends a second copy, only messages at `notice` and above, under `local1`. HAProxy has no log files of its own: it logs to syslog, to a ring buffer, or to standard output. Ubuntu adds an rsyslog rule that writes them to `/var/log/haproxy.log`.
- **`chroot /var/lib/haproxy`** locks the process into an empty folder after start-up, so a compromised process sees no files. The rsyslog rule creates a second log socket inside it, `/var/lib/haproxy/dev/log`.
- **`stats socket /run/haproxy/admin.sock mode 660 level admin`** opens the runtime API on a Unix socket, readable and writable by owner and group, with full rights (`level admin`); **`stats timeout 30s`** closes an idle connection to it after 30 seconds. The fifth lesson uses it.
- **`user haproxy`** and **`group haproxy`**: started as root, HAProxy binds its ports and opens its files, then drops to this user. nginx does the same with `user nginx;` for its workers only, while its master stays root.
- **`daemon`** forks into the background. Ubuntu's systemd unit starts HAProxy with `-Ws`, which keeps it in the foreground, as systemd wants, whatever the file says.
- **`ca-base`** and **`crt-base`** are the folders that relative CA and certificate file names in `bind` lines are looked up in; the three **`ssl-default-bind-*`** lines are the default TLS 1.2 ciphers, the TLS 1.3 cipher suites, and options (TLS 1.2 at least, no session tickets) for every `bind ... ssl` line, the job of nginx's `ssl_ciphers` and `ssl_protocols`.

The **`defaults`** section sets values for every proxy section after it:

- **`log global`** makes each proxy use the `global` section's log targets.
- **`mode http`** makes proxies parse HTTP; `mode tcp` would forward bytes, like nginx's `stream` module.
- **`option httplog`** writes a detailed line per request; **`option dontlognull`** skips connections that sent nothing, such as port probes.
- **`timeout connect 5000`**, **`timeout client 50000`**, **`timeout server 50000`**: numbers without a unit are milliseconds, so 5 s to connect to a server and 50 s of inactivity on either side. nginx's nearest equivalents are `proxy_connect_timeout` (60 s), `client_body_timeout` and `send_timeout`, and `proxy_read_timeout` (60 s).
- **`errorfile 503 /etc/haproxy/errors/503.http`**: the complete HTTP response, headers included, that HAProxy sends when it generates that status itself; nginx's `error_page` points to a page and builds the headers.

Check it as the learner. `-c` only checks the files, and `-f` names one:

```console runnable
$ haproxy -c -f /etc/haproxy/haproxy.cfg; echo "exit $?"
Configuration file has no error but will not start (no listener) => exit(2).
exit 2
```

The file is valid but has no `frontend` or `listen` section, so nothing would listen. This lab cannot run it as it is anyway: `chroot`, `user` and `group` need root, `/run/haproxy` belongs to root, and nothing listens on `/dev/log` in the node, which has no syslog daemon. nlab runs HAProxy as the learner, in the foreground, with `haproxy -W -f FILE`, so a lab configuration leaves out `chroot`, `user`, `group` and `daemon`, puts its stats socket under `~/lab`, and logs to standard output, which nlab writes to `/var/lib/nlab/log/haproxy.log`.

## A configuration for the lab

Start two back ends, then write a configuration in `~/lab/hap`. It is the learner's file, so no `sudo`:

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
```

```sh runnable
mkdir -p ~/lab/hap
cat > ~/lab/hap/haproxy.cfg <<'EOF'
global
    nbthread 2
    stats socket /home/learner/lab/hap/admin.sock mode 600 level admin
    stats timeout 2m
    log stdout format raw local0

defaults
    mode http
    log global
    option httplog
    option dontlognull
    timeout connect 5s
    timeout client 30s
    timeout server 30s

frontend web
    bind :8280
    acl host_api req.hdr(host),host_only -m str api.example.test
    use_backend be_api if host_api
    use_backend be_api if { path_beg /v2/ }
    default_backend be_app

backend be_app
    server app1 127.0.0.1:8081

backend be_api
    server app2 127.0.0.1:8082
EOF
```

In `global`:

- **`nbthread 2`** starts two threads, whatever the host has; the next section looks at them.
- **`stats socket ... mode 600 level admin`** puts the runtime API in the learner's own folder, private to them.
- **`log stdout format raw local0`** writes logs to standard output; `format raw` writes only the message, with no syslog header (no date, host or tag), since nothing reads it as syslog.

`defaults` is the packaged one with units: `5s` and `30s` read better than milliseconds. Then the two kinds of proxy section that carry traffic:

- **`frontend web`** is the listening side. **`bind :8280`** listens on port 8280 on every address, as `listen 8280;` does in nginx.
- **`acl host_api req.hdr(host),host_only -m str api.example.test`** names a test. An ACL is a *sample fetch*, here `req.hdr(host)`, the request's Host header, piped through *converters*, here `host_only`, which drops a port and lowercases the name, then compared with a *match method*, `-m str`, an exact string. The client sends `Host: api.example.test:8280`, so without `host_only` the test would fail; nginx's `server_name` ignores the port for you.
- **`use_backend be_api if host_api`** sends the request to `be_api` when the ACL is true. **`use_backend be_api if { path_beg /v2/ }`** does the same with an anonymous ACL in braces, true when the path begins with `/v2/`.
- **`default_backend be_app`** takes everything no rule matched.
- **`backend be_app`** and **`backend be_api`** hold the servers. **`server app1 127.0.0.1:8081`** is one server, named `app1` in logs and statistics, as `server 127.0.0.1:8081;` is in an nginx `upstream` block, which has no names.

The same routing in nginx would be two `server` blocks and a `location`:

```nginx
upstream be_app { server 127.0.0.1:8081; }
upstream be_api { server 127.0.0.1:8082; }

server {
    listen 80;
    server_name example.test;
    location /      { proxy_pass http://be_app; }
    location /v2/   { proxy_pass http://be_api; }
}
server {
    listen 80;
    server_name api.example.test;
    location / { proxy_pass http://be_api; }
}
```

The models differ. nginx picks **one** server block by address, port and name, then **one** location by its own rules (exact match, then the longest prefix, then regular expressions in order), and that location's directives decide. HAProxy runs the frontend's **`use_backend` rules in the order written**, and the first true one wins; any fetch can take part, the Host header, the path, a cookie, the client's address, the TLS SNI, and conditions combine with `||`, `!` and implicit AND, where nginx needs `map` or `if` for anything but names and paths. A frontend, a backend and the `listen` section, which is a frontend and a backend in one, are all *proxies* in HAProxy's manual.

Start it:

```console runnable
$ nlab start haproxy ~/lab/hap/haproxy.cfg
haproxy runs /home/learner/lab/hap/haproxy.cfg, listening on 8280
$ for u in http://example.test:8280/ http://api.example.test:8280/ http://example.test:8280/v2/users; do curl -sS -m 10 -o /dev/null -w "$u %{http_code} %header{x-app}\n" "$u"; done
http://example.test:8280/ 200 app1
http://api.example.test:8280/ 200 app2
http://example.test:8280/v2/users 200 app2
```

`nlab start` returns once HAProxy listens on 8280 and prints every port it listens on. `-w` prints the status and, with `%header{x-app}`, the value of the response header `X-App`, which labapp sets to its name. curl matches the name in any case, which matters here: look at the headers HAProxy returns.

```console runnable
$ curl -sS -m 10 -o /dev/null -D - http://example.test:8280/
HTTP/1.1 200 OK
x-app: app1
content-type: application/json
content-length: 341
server: labapp
date: Wed, 18 Nov 2026 10:02:11 GMT

```
<!-- capture: every header name is in lower case; content-length varies with the request -->

labapp sent `X-App`, `Content-Type` and `Server`; HAProxy forwarded them in lower case. It parses HTTP/1 into an internal, version-neutral form and writes header names in lower case, the form HTTP/2 and HTTP/3 require, in both directions: the back end sees `host` and `user-agent` too. HTTP says names are case-insensitive, so a correct client does not care; for an old one that does, HAProxy has `h1-case-adjust` in `global` and `option h1-case-adjust-bogus-client` and `-server` to restore chosen spellings. nginx passes header names as the back end wrote them.

## Processes and threads

```console runnable
$ ps -o pid,ppid,nlwp,args -C haproxy
    PID    PPID NLWP COMMAND
   4120       1    1 haproxy -W -f /home/learner/lab/hap/haproxy.cfg
   4122    4120    2 haproxy -W -f /home/learner/lab/hap/haproxy.cfg
$ cat /var/lib/nlab/run/haproxy.pid
4120
```
<!-- capture: two processes, the second a child of the first; NLWP 1 for the master and 2 for the worker -->

`NLWP` is the number of threads in each process. **`-W`** is master-worker mode: the first process, the **master**, read the configuration, started the second, the **worker**, and now only watches it and waits for signals. The worker carries all the traffic, on two threads, as `nbthread 2` asked. nlab's pid file holds the master's PID.

nginx has a master too, but its workers are processes, each with one thread:

```console runnable
$ ps -o pid,ppid,nlwp,args -C nginx | head -n 3
    PID    PPID NLWP COMMAND
     52       1    1 nginx: master process /usr/sbin/nginx -c /etc/nginx/nginx.conf
     53      52    1 nginx: worker process
```
<!-- capture: the master and the first worker, one thread each; the number of workers depends on the host's CPUs -->

Both run an event loop per thread of work, each loop handling thousands of connections without blocking, so the scaling is alike. The differences are in what is shared. nginx's workers share nothing unless a `zone` puts it in shared memory: limits, upstream state and caches each need one, and without one each worker counts on its own, as [[upstreams-and-load-balancing]] showed. HAProxy's threads live in one process, so a stick table, a server's connection count, its health and a queue are one set of numbers for all threads, with nothing to declare. HAProxy's own account of the change from processes to threads is in [its blog](https://www.haproxy.com/blog/how-haproxy-takes-advantage-of-multi-core-cpus).

Placing threads on CPUs is configurable on both. nginx has `worker_cpu_affinity`; HAProxy has **`cpu-map`**, which binds threads to CPU sets (`cpu-map 1/all 0-1` binds every thread of group 1 to CPUs 0 and 1), **`thread-groups`**, which splits threads into groups, for machines with many cores, and since 3.2 **`cpu-policy`**, which picks a layout from the machine's CPU topology when `cpu-map` is not used. The lab leaves all of them alone.

## Testing and reloading

Break the configuration: a typo in a backend name.

```console runnable
$ sed -i 's/use_backend be_api if host_api/use_backend be_apl if host_api/' ~/lab/hap/haproxy.cfg
$ haproxy -c -f ~/lab/hap/haproxy.cfg; echo "exit $?"
[NOTICE]   (4211) : haproxy version is 3.2.25-0ubuntu0.26.04.2
[NOTICE]   (4211) : path to executable is /usr/sbin/haproxy
[ALERT]    (4211) : config : Proxy 'web': unable to find required use_backend: 'be_apl'.
[ALERT]    (4211) : config : Fatal errors found in configuration.
exit 1
```
<!-- capture: the ALERT lines name the proxy and the missing backend, and the exit status is 1 -->

Every message starts with its level and the PID of the process that printed it. Before its first warning or alert at start-up, HAProxy prints its version and its path, which helps when several builds are installed. **`ALERT`** is an error, and the second alert says the configuration was refused. Put it back and check again:

```console runnable
$ sed -i 's/use_backend be_apl if host_api/use_backend be_api if host_api/' ~/lab/hap/haproxy.cfg
$ haproxy -c -f ~/lab/hap/haproxy.cfg; echo "exit $?"
exit 0
$ haproxy -c -V -f ~/lab/hap/haproxy.cfg
Configuration file is valid
```

`-c` prints nothing when the file is valid; scripts use its exit status, and `-V`, verbose, adds the message. `nginx -t` always reports "syntax is ok" and "test is successful". Both check the whole configuration without stopping the running server.

Now a change: send `/v2/` to `be_app` instead. Test it, then **reload** by sending `SIGUSR2` to the master:

```console runnable
$ sed -i 's/use_backend be_api if { path_beg \/v2\/ }/use_backend be_app if { path_beg \/v2\/ }/' ~/lab/hap/haproxy.cfg
$ haproxy -c -f ~/lab/hap/haproxy.cfg && kill -USR2 "$(cat /var/lib/nlab/run/haproxy.pid)"
$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://example.test:8280/v2/users 2>/dev/null)" = app1 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-app}\n' http://example.test:8280/v2/users
200 app1
```

`kill -USR2` returns at once, as `nginx -s reload` does, and the new worker takes over a moment later, so the third line polls, up to ten seconds, for the new answer. `&&` sends the signal only if the check passed. The master wrote what happened to its log:

```console runnable
$ grep -E 'Reloading|Initializing|Loading|Former worker' /var/lib/nlab/log/haproxy.log
[NOTICE]   (4120) : Initializing new worker (4122)
[NOTICE]   (4120) : Loading success.
[NOTICE]   (4120) : Reloading HAProxy
[NOTICE]   (4120) : Initializing new worker (4140)
[NOTICE]   (4120) : Loading success.
[WARNING]  (4120) : Former worker (4122) exited with code 0 (Exit)
```
<!-- capture: the master's PID stays the same across the reload; the worker's changes -->

The first two lines are the start: the master started worker 4122, which reported it was ready, and the master logged **`Loading success.`** Then the reload: on `SIGUSR2` the master **runs the HAProxy program again** in its own process, keeping its PID, reads the `global` section, and starts a new worker; the new worker reads the whole configuration and takes the listening sockets from the old one, so no connection is refused in between. The old worker stops accepting, finishes the requests it holds, and exits; **`Former worker (4122) exited with code 0`** is that exit, a warning only because a worker left. `hard-stop-after` in `global` bounds how long an old worker may linger, the job of nginx's `worker_shutdown_timeout`.

If the new configuration fails, the new worker exits, the master logs `Failed to load worker (N) exited with code 1 (Exit)`, and the old worker keeps serving, as nginx's master keeps its old workers when a reload fails. Both reloads are hitless for HTTP. What differs is the program: a HAProxy reload executes the binary on disk again, so installing a new version and reloading upgrades it, where nginx needs the `USR2`, `WINCH`, `QUIT` sequence of [[reloads-and-upgrades]] to replace its binary. And what a reload loses differs only in detail: both start with fresh server states, and HAProxy loses its stick tables and every change made through the runtime API unless it is told to keep them, as the fourth and fifth lessons show.

Polling for a changed answer works when you know what the answer will be. A general way to know a reload has finished is the master's log: wait until it holds one more `Loading success.` or `Failed to load worker` line than before. The rest of the module does that with a small script, so write it now:

```sh runnable
cat > ~/lab/hap/reload <<'EOF'
#!/bin/sh
# Check ~/lab/hap/haproxy.cfg, reload nlab's HAProxy, and wait until the master reports the result
log=/var/lib/nlab/log/haproxy.log
n=$(grep -cE 'Loading success|Failed to load worker' "$log")
haproxy -c -f /home/learner/lab/hap/haproxy.cfg || exit 1
kill -USR2 "$(cat /var/lib/nlab/run/haproxy.pid)"
i=0
until [ "$(grep -cE 'Loading success|Failed to load worker' "$log")" -gt "$n" ] || [ $i -ge 40 ]; do
    i=$((i+1)); sleep 0.25
done
grep -E 'Loading success|Failed to load worker' "$log" | tail -n 1
EOF
chmod +x ~/lab/hap/reload
```

`grep -c` counts the matching lines before the reload; `haproxy -c` stops the script with status 1 if the file is wrong, after printing why; the loop waits up to ten seconds for a new result line, and the last line prints it:

```console runnable
$ ~/lab/hap/reload
[NOTICE]   (4120) : Loading success.
```
<!-- capture: the master's PID, the same as in the pid file -->

## The master CLI and systemd

The master also has a command line of its own, the **master CLI**, which nlab does not open: it is turned on with `-S` when HAProxy starts. Run a second copy by hand to see it. Stop nlab's, then start HAProxy in the background with `-D`, a master CLI socket with `-S` and a pid file with `-p`:

```console runnable
$ nlab stop haproxy
stopped: haproxy
$ haproxy -W -D -S /home/learner/lab/hap/master.sock -p /home/learner/lab/hap/haproxy.pid -f /home/learner/lab/hap/haproxy.cfg
$ echo 'show proc' | nc -U ~/lab/hap/master.sock
#<PID>          <type>          <reloads>       <uptime>        <version>
4301            master          0 [failed: 0]   0d00h00m01s     3.2.25-0ubuntu0.26.04.2
# workers
4303            worker          0               0d00h00m01s     3.2.25-0ubuntu0.26.04.2
```
<!-- capture: one master and one worker, no reloads yet -->

`nc -U` connects to a Unix socket; the command goes in on standard input, and in this non-interactive mode HAProxy answers one line of commands and closes the connection. **`show proc`** lists the master and its workers with how many reloads each has lived through and the version each runs. Now reload through it:

```console runnable
$ echo 'reload' | nc -U ~/lab/hap/master.sock
Success=1
--
[NOTICE]   (4301) : Initializing new worker (4310)
[NOTICE]   (4301) : Loading success.
$ echo 'show proc' | nc -U ~/lab/hap/master.sock | sed -n '2p'
4301            master          1 [failed: 0]   0d00h00m03s     3.2.25-0ubuntu0.26.04.2
```
<!-- capture: Success=1, then the start-up messages of the new worker; the master's reload count is now 1 -->

The difference from a signal: **`reload`** waits until the new worker has loaded and answers with the result, **`Success=1`** or `Success=0`, followed after `--` by the messages the load produced. A deploy script learns there whether the reload worked, as nginx's control API (since 1.31.5) answers a `PATCH` with its result. The master CLI can also pass a command to a worker: `@1 show info` runs `show info` in the current worker, `@!4310` in the worker with that PID. Stop this copy and go back to nlab's:

```console runnable
$ m=$(cat ~/lab/hap/haproxy.pid); kill "$m"
$ i=0; while kill -0 "$m" 2>/dev/null && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done
$ nlab start haproxy ~/lab/hap/haproxy.cfg
haproxy runs /home/learner/lab/hap/haproxy.cfg, listening on 8280
```

`SIGTERM` to the master stops its workers at once and then the master; `SIGUSR1` would stop them gracefully, letting requests finish. `kill -0` sends no signal and only tells whether the process still exists, so the second line waits, up to ten seconds, until the master is gone.

On a server with systemd, Ubuntu's unit does all this for you. Its key lines are upstream's ([the unit](https://git.haproxy.org/?p=haproxy-3.2.git;a=blob_plain;f=admin/systemd/haproxy.service.in;hb=HEAD)):

```console runnable
$ grep -E '^(Environment=|ExecStart|ExecReload|Type)' /usr/lib/systemd/system/haproxy.service
Environment="CONFIG=/etc/haproxy/haproxy.cfg" "PIDFILE=/run/haproxy.pid" "EXTRAOPTS=-S /run/haproxy-master.sock"
ExecStart=/usr/sbin/haproxy -Ws -f $CONFIG -p $PIDFILE $EXTRAOPTS
ExecReload=/usr/sbin/haproxy -Ws -f $CONFIG -c $EXTRAOPTS
ExecReload=/bin/kill -USR2 $MAINPID
Type=notify
```
<!-- capture: the unit's paths may differ; the -Ws, -c and -USR2 parts are the point -->

- **`-Ws`** is master-worker mode with systemd's notify protocol: the master tells systemd when the worker is ready (`Type=notify`), so `systemctl start` returns when HAProxy really serves.
- **`-S /run/haproxy-master.sock`** opens the master CLI on every server, so `echo reload | socat stdio /run/haproxy-master.sock` works there too.
- **`ExecReload`** runs two commands in order: the check with `-c`, and only if it passes, `kill -USR2` to the master. `systemctl reload haproxy` is therefore the same check-then-signal you just typed, and like it, returns before the new worker serves.

The lab has no systemd, so nlab plays its part.

```mistakes
- **Running the packaged haproxy.cfg as the learner.** `chroot`, `user`, `group` and `/run/haproxy` need root, and it has no frontend; the lab writes its own file.
- **Putting `daemon` in a lab configuration.** HAProxy forks away from nlab, which then loses it; nlab keeps it in the foreground.
- **Matching `hdr(host)` against a bare name.** The client sends the port too, `api.example.test:8280`; use `req.hdr(host),host_only` or `hdr_dom(host)`.
- **Expecting `haproxy -c` to say OK.** It prints nothing on success; test its exit status, or add `-V`.
- **Checking the change right after `kill -USR2`.** The new worker takes a moment; poll with a bound, as after `nginx -s reload`.
- **Expecting header names as the back end wrote them.** HAProxy sends them in lower case both ways.
```

## Practice

```quiz
id: ho-branch
question: "Ubuntu 26.04 ships HAProxy 3.2. What does that branch promise?"
options:
  - "The newest features, replaced by 3.3 within six months"
  - text: "Long-term support: fixes for about five years, until around Q2 2030"
    correct: true
  - "Support only as long as Ubuntu 26.04 is supported"
  - "Security fixes only from HAProxy Enterprise"
explain: "Even-numbered branches are long-term supported; haproxy -v prints the end of support on its Status line."
```

```quiz
id: ho-threads
question: "With `nbthread 2` and `-W`, what does `ps` show for HAProxy?"
options:
  - "Two worker processes of one thread each, like nginx"
  - text: "A master process with one thread and one worker process with two threads"
    correct: true
  - "One process with three threads"
  - "Two masters, one per thread"
explain: "The worker's threads share its memory, so stick tables and server state need no zone, unlike nginx's worker processes."
```

```quiz
id: ho-acl-port
question: "A frontend has `acl api hdr(host) -m str api.example.test` and the client asks for `http://api.example.test:8280/`. Why is the ACL false?"
options:
  - "ACLs are case-sensitive"
  - text: "The Host header is `api.example.test:8280`, port included; `req.hdr(host),host_only` removes it"
    correct: true
  - "hdr() reads response headers"
  - "-m str needs a regular expression"
explain: "nginx's server_name ignores the port; in HAProxy you remove it with a converter, or match with hdr_dom(host)."
```

```quiz
id: ho-rules
question: "A frontend has two rules, `use_backend a if { path_beg /api/ }` then `use_backend b if { path_beg /api/v2/ }`. Where does `/api/v2/x` go?"
options:
  - "To b, the longer prefix, as in nginx"
  - text: "To a: use_backend rules run in order and the first true one wins"
    correct: true
  - "To both"
  - "To default_backend"
explain: "nginx picks the longest matching prefix location; HAProxy evaluates rules in the order written, so put the specific rule first."
```

```quiz
id: ho-reload
question: "What does `kill -USR2` to the HAProxy master do?"
options:
  - "It stops the worker gracefully and exits"
  - text: "The master runs the program again with the configuration on disk, starts a new worker that takes over the listening sockets, and lets the old worker finish its requests"
    correct: true
  - "It reopens the log files"
  - "It upgrades only the worker's binary and keeps the master's"
explain: "Because the program is executed again, a reload after a package update also upgrades HAProxy; nginx needs USR2, WINCH and QUIT for that."
```

```task
id: ho-route
title: Route by name and path on HAProxy
goal: |
  The setup started `app1` and `app2` on 127.0.0.1:8081 and 8082 and made the folder `~/lab/hap`.

  Write `/home/learner/lab/hap/haproxy.cfg` and run it with `nlab start haproxy ~/lab/hap/haproxy.cfg`, so that on port 8280:

  - requests for `api.example.test` go to `app2`;
  - requests for any other name go to `app1`, except paths that begin with `/admin/`, which go to `app2`;
  - HAProxy runs exactly **2** threads, and has a runtime API socket at `/home/learner/lab/hap/admin.sock` with level `admin`.

  Keep the lab's rules: no `chroot`, `user`, `group` or `daemon`, and logs to `stdout`.
hints:
  - "Start from the lesson's file: `global` with `nbthread 2`, `stats socket ... level admin` and `log stdout format raw local0`; `defaults` with `mode http` and the three timeouts."
  - "`acl host_api req.hdr(host),host_only -m str api.example.test`, then `use_backend be_api if host_api` and `use_backend be_api if { path_beg /admin/ }`, and `default_backend be_app`."
  - "Check with `haproxy -c -f ~/lab/hap/haproxy.cfg`; if HAProxy already runs, `kill -USR2 \"$(cat /var/lib/nlab/run/haproxy.pid)\"` reloads it."
setup: |
  nlab backends 2 > /dev/null
  mkdir -p /home/learner/lab/hap
checks:
  - name: The configuration is valid
    run: |
      haproxy -c -f /home/learner/lab/hap/haproxy.cfg > /dev/null 2>&1 && echo valid || haproxy -c -f /home/learner/lab/hap/haproxy.cfg 2>&1 | tail -n 3
    expect: valid
  - name: api.example.test goes to app2, example.test to app1
    run: |
      for u in http://api.example.test:8280/ http://example.test:8280/ http://www.example.test:8280/x; do curl -sS -m 10 -o /dev/null -w '%header{x-app} ' "$u" 2>&1; done
    expect: app2 app1 app1
    within: 30
  - name: /admin/ goes to app2 on any name
    run: |
      for u in http://example.test:8280/admin/users http://www.example.test:8280/admin/; do curl -sS -m 10 -o /dev/null -w '%header{x-app} ' "$u" 2>&1; done
    expect: app2 app2
    within: 30
  - name: The worker runs 2 threads and the admin socket answers
    run: |
      echo 'show info' | nc -w 5 -U /home/learner/lab/hap/admin.sock 2>&1 | sed -n 's/^Nbthread: //p'
    expect: "2"
    within: 30
solution: |
  mkdir -p ~/lab/hap
  cat > ~/lab/hap/haproxy.cfg <<'EOF'
  global
      nbthread 2
      stats socket /home/learner/lab/hap/admin.sock mode 600 level admin
      stats timeout 2m
      log stdout format raw local0

  defaults
      mode http
      log global
      option httplog
      option dontlognull
      timeout connect 5s
      timeout client 30s
      timeout server 30s

  frontend web
      bind :8280
      acl host_api req.hdr(host),host_only -m str api.example.test
      use_backend be_api if host_api
      use_backend be_api if { path_beg /admin/ }
      default_backend be_app

  backend be_app
      server app1 127.0.0.1:8081

  backend be_api
      server app2 127.0.0.1:8082
  EOF
  haproxy -c -f ~/lab/hap/haproxy.cfg && nlab start haproxy ~/lab/hap/haproxy.cfg
```
