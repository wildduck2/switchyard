---
id: processes-threads-and-mpms
title: "Processes, threads and MPMs"
summary: "Apache httpd hands each request to a worker, a process or a thread, and a Multi-Processing Module decides which: prefork (a process per connection), worker (a thread per connection) or event (threads, plus a listener thread that holds idle connections). See which one Ubuntu loads and why mod_php drags servers back to prefork while PHP-FPM leaves event free, read the event settings and size MaxRequestWorkers from what a worker costs in memory, then hold idle keep-alive connections open against event, prefork and nginx and watch server-status and stub_status count them. Finish with a light run of ab and hey, and what such numbers do not prove."
minutes: 40
objectives:
  - "Explain prefork, worker and event, and how each differs from nginx's event loop"
  - "Find the loaded MPM with apache2ctl -V, and switch MPMs with a2dismod and a2enmod"
  - "Read mpm_event.conf: StartServers, the spare threads, ThreadsPerChild, ThreadLimit, MaxRequestWorkers and MaxConnectionsPerChild"
  - "Read server-status?auto and its scoreboard, beside nginx's stub_status"
  - "Show that an idle keep-alive connection costs a whole process on prefork and no worker on event"
  - "Size MaxRequestWorkers from the memory a worker costs, and say why mod_php needs prefork and PHP-FPM does not"
  - "Take a light measurement with ab and hey and say what it does not show"
sources:
  - title: "Apache HTTP Server: Multi-Processing Modules"
    url: https://httpd.apache.org/docs/2.4/mpm.html
  - title: "Apache HTTP Server: event MPM"
    url: https://httpd.apache.org/docs/2.4/mod/event.html
  - title: "Apache HTTP Server: prefork MPM"
    url: https://httpd.apache.org/docs/2.4/mod/prefork.html
  - title: "Apache HTTP Server: directives common to the MPMs"
    url: https://httpd.apache.org/docs/2.4/mod/mpm_common.html
  - title: "Apache HTTP Server: performance tuning"
    url: https://httpd.apache.org/docs/2.4/misc/perf-tuning.html
  - title: "Apache HTTP Server: mod_status"
    url: https://httpd.apache.org/docs/2.4/mod/mod_status.html
  - title: "Debian's mpm_event.conf (packaging source)"
    url: https://salsa.debian.org/apache-team/apache2/-/raw/master/debian/config-dir/mods-available/mpm_event.conf
  - title: "Debian's mpm_prefork.conf (packaging source)"
    url: https://salsa.debian.org/apache-team/apache2/-/raw/master/debian/config-dir/mods-available/mpm_prefork.conf
  - title: "Debian's apache2 postinst (the MPM it enables)"
    url: https://salsa.debian.org/apache-team/apache2/-/raw/master/debian/apache2.postinst
  - title: "PHP manual: Apache 2.x on Unix systems (mod_php and the MPMs)"
    url: https://www.php.net/manual/en/install.unix.apache2.php
  - title: "Apache httpd wiki: PHP-FPM"
    url: https://cwiki.apache.org/confluence/display/HTTPD/PHP-FPM
  - title: "nginx: ngx_http_stub_status_module"
    url: https://nginx.org/en/docs/http/ngx_http_stub_status_module.html
  - title: "nginx: keepalive_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#keepalive_timeout
---

## A worker per connection

Start Apache on the lab port, as every lesson in this module does:

```sh runnable
sudo sed -i 's/^Listen 80$/Listen 8180/' /etc/apache2/ports.conf
sudo sed -i 's/<VirtualHost \*:80>/<VirtualHost *:8180>/' /etc/apache2/sites-available/000-default.conf
echo 'ServerName localhost' | sudo tee /etc/apache2/conf-available/servername.conf > /dev/null
sudo a2enconf -q servername
nlab start apache /etc/apache2/apache2.conf
```

nginx's workers each run one event loop: a worker waits on all its connections at once and serves whichever is ready, so one worker holds thousands of connections ([[performance-tuning]]). Apache's model is older and simpler to program against: a request is served from start to end by one **worker**, a process or a thread that does nothing else meanwhile. Module code can then block, read a file, call a database, without stalling anyone else. The question is how many workers there are and what they cost, and Apache leaves it to a pluggable part, the **Multi-Processing Module** (MPM). [Multi-Processing Modules](https://httpd.apache.org/docs/2.4/mpm.html): "one and only one MPM must be loaded into the server at any time". There are three on Unix:

| MPM | Workers | An idle keep-alive connection holds | Best for |
| --- | --- | --- | --- |
| `prefork` | Processes, one thread each | a whole process | Libraries that are not thread-safe, such as mod_php |
| `worker` | Processes, many threads each | a thread | Many connections at less memory than prefork |
| `event` | Like worker, plus a listener thread per process | nothing: the listener watches it | The default; closest to nginx |

[prefork](https://httpd.apache.org/docs/2.4/mod/prefork.html) is "a non-threaded, pre-forking web server": the parent forks children ahead of need and each serves one connection at a time. It suits sites "that need to avoid threading for compatibility with non-thread-safe libraries", and it is "the best MPM for isolating each request, so that a problem with a single request will not affect any other". **worker** runs threads inside fewer processes. [event](https://httpd.apache.org/docs/2.4/mod/event.html) uses "a dedicated listener thread for each process to handle both the Listening sockets, all sockets that are in a Keep Alive state, sockets where the handler and protocol filters have done their work and the ones where the only remaining thing to do is send the data to the client": a connection waiting for its next request, or one whose answer only needs sending, goes back to the listener, and the worker thread is free for someone else. The listener does what an nginx worker does all the time, wait on many sockets at once; the work itself still runs on a thread that blocks. The docs add the limit of that: a request proxied to a back end, or served by CGI or FastCGI, keeps its worker busy until the back end answers.

## Which one Ubuntu loads

```console runnable
$ sudo apache2ctl -V | grep -A2 'Server MPM'
Server MPM:     event
  threaded:     yes (fixed thread count)
    forked:     yes (variable process count)
$ ls /etc/apache2/mods-enabled/ | grep mpm
mpm_event.conf
mpm_event.load
```
<!-- capture: -V's three MPM lines on Ubuntu 26.04 -->

`apache2ctl -V` prints the build settings and the MPM it loaded: **`event`**, **threaded** with a fixed number of threads per process, **forked** into a variable number of processes. On Unix, the docs say, "the default will almost always be event"; Ubuntu's package enables `mpm_event` when it is installed. All three MPMs are shared modules here, so changing one is a module switch, and their `.load` files say they exclude each other: `mpm_prefork.load` begins with `# Conflicts: mpm_event mpm_worker`. Load two and Apache refuses to start, with `AH00534: httpd: Configuration error: More than one MPM loaded.`

## The event settings

```console runnable
$ grep -v '^\s*#' /etc/apache2/mods-available/mpm_event.conf | grep -v '^\s*$'
<IfModule mpm_event_module>
	StartServers			 2
	MinSpareThreads		 25
	MaxSpareThreads		 75
	ThreadLimit			 64
	ThreadsPerChild		 25
	MaxRequestWorkers	  150
	MaxConnectionsPerChild   0
</IfModule>
```

`<IfModule mpm_event_module>` applies the lines only while event is the MPM. The directives, from [the MPMs' common directives](https://httpd.apache.org/docs/2.4/mod/mpm_common.html), with upstream's defaults where Debian differs:

- **`StartServers 2`**: child processes created at start (upstream: 3).
- **`MinSpareThreads 25`**, **`MaxSpareThreads 75`**: the parent forks a child when fewer than 25 threads are idle and stops one when more than 75 are (upstream: 75 and 250). This is how Apache grows and shrinks with load; nginx's worker count is fixed by `worker_processes`.
- **`ThreadsPerChild 25`**: worker threads in each child (the same upstream). **`ThreadLimit 64`**: the ceiling on `ThreadsPerChild` for the life of the server; it sizes shared memory, so a change to it needs a full stop and start.
- **`MaxRequestWorkers 150`**: the most requests served at once, here 150 threads, so at most 6 children of 25 (upstream: 400, `ServerLimit` 16 times 25). A request beyond it waits in the kernel's listen queue. Before 2.3.13 it was called `MaxClients`, the name old guides use.
- **`MaxConnectionsPerChild 0`**: retire a child after this many connections; 0 means never. Its use is to contain memory leaks in module code. nginx has no equivalent.

For event, `MaxRequestWorkers` caps busy workers, not connections. Each process also accepts idle connections up to `ThreadsPerChild + (AsyncRequestWorkerFactor * number of idle workers)`, with **`AsyncRequestWorkerFactor`** 2 by default, so the whole server holds about three times `MaxRequestWorkers` in connections. nginx's ceiling is `worker_processes` times `worker_connections`.

## Watching it: server-status

[mod_status](https://httpd.apache.org/docs/2.4/mod/mod_status.html) is on in Ubuntu's package, at `/server-status` with `Require local`, so only this machine may ask. `?auto` gives the machine-readable form:

```console runnable
$ curl -sS -m 10 'http://localhost:8180/server-status?auto' | grep -E '^(ServerMPM|Total Accesses|BusyWorkers|IdleWorkers|Processes|Stopping|ConnsTotal|ConnsAsync)'
ServerMPM: event
Total Accesses: 3
BusyWorkers: 1
IdleWorkers: 49
Processes: 2
Stopping: 0
ConnsTotal: 1
ConnsAsyncWriting: 0
ConnsAsyncKeepAlive: 0
ConnsAsyncClosing: 0
```
<!-- capture: these lines on an idle server; IdleWorkers is 49 with 2 children of 25, the counts vary -->

- **`ServerMPM`**: the MPM in use. **`Total Accesses`**: requests served since the start.
- **`BusyWorkers`**: threads serving a request now, here 1, the one answering you. **`IdleWorkers`**: threads waiting for one. 2 children of 25 threads make 50.
- **`Processes`**, **`Stopping`**: children running, and old ones finishing after a graceful restart. These and the `Conns` lines appear only for an MPM that hands connections back, event.
- **`ConnsTotal`**: connections open. **`ConnsAsyncWriting`**, **`ConnsAsyncKeepAlive`**, **`ConnsAsyncClosing`**: those the listener holds, because their answer is only being written, they are idle between requests, or they are closing. These are the connections that cost no worker.

The full output also has a **`Scoreboard`**, one character per worker slot: `_` waiting for a connection, `R` reading a request, `W` sending a reply, `K` keep-alive (an idle connection holding the worker), `C` closing, `L` logging, `G` gracefully finishing, `.` an open slot with no worker. nginx's [stub_status](https://nginx.org/en/docs/http/ngx_http_stub_status_module.html), from [[observability]], counts connections, not workers: `Active connections`, then `Reading`, `Writing`, and `Waiting`, "The current number of idle client connections waiting for a request".

## Idle connections, on event and on nginx

Give both servers the same small file, and nginx a status page on a private port:

```sh runnable
mkdir -p ~/lab/bench
echo ok > ~/lab/bench/ok.txt
sudo tee /etc/apache2/conf-available/bench.conf > /dev/null <<'EOF'
KeepAliveTimeout 30
Alias /bench /home/learner/lab/bench
<Directory /home/learner/lab/bench>
    Require all granted
</Directory>
EOF
sudo a2enconf -q bench
sudo tee /etc/nginx/conf.d/bench.conf > /dev/null <<'EOF'
server {
    listen 127.0.0.1:8098;
    root /home/learner/lab/bench;

    location = /status {
        stub_status;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
sudo apache2ctl configtest && kill -USR1 "$(cat /var/lib/nlab/run/apache/apache2.pid)"
```

- **`KeepAliveTimeout 30`** keeps an idle connection open 30 seconds instead of `apache2.conf`'s 5, for this experiment only: the connections below must stay open while the script opens the rest. `conf-enabled` is read after `apache2.conf`, so this later line wins.
- **`Alias /bench /home/learner/lab/bench`** ([mod_alias](https://httpd.apache.org/docs/2.4/mod/mod_alias.html)) maps the URL path `/bench` to that folder, in every site since it sits outside any `<VirtualHost>`: nginx's `alias`. The `<Directory>` block grants the folder.
- nginx's server listens on `127.0.0.1:8098` only, serves the same folder, and answers `/status` with `stub_status`.
- Both are tested before they are applied: `nginx -t` then a reload, `apache2ctl configtest` then `USR1`.

A short Python script opens N keep-alive connections, makes one request on each, leaves them idle, and reads a status page while they are open. It uses `http.client`, which keeps a connection open after a full response:

```sh runnable
tee ~/lab/hold.py > /dev/null <<'EOF'
import http.client, sys, time, urllib.request

port, n, status_url = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
start = time.time()
conns = []
for i in range(n):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
    c.request("GET", "/")
    c.getresponse().read()
    conns.append(c)
print("opened %d idle keep-alive connections in %.1f s" % (n, time.time() - start))
body = urllib.request.urlopen(status_url, timeout=10).read().decode()
for line in body.splitlines():
    name = line.split(":")[0]
    if name in ("BusyWorkers", "IdleWorkers", "Processes", "ConnsAsyncKeepAlive", "Active connections"):
        print(line.strip())
    elif name == "Scoreboard":
        print("Scoreboard K:", line.count("K"))
    elif line.startswith("Reading"):
        print(line.strip())
for c in conns:
    c.close()
EOF
```

It takes the port, the number of connections and the status URL, prints how long opening them took, then the status lines that matter, the scoreboard reduced to its count of `K`. Run it against Apache's event MPM with 50 connections, then against nginx:

```console runnable
$ python3 ~/lab/hold.py 8180 50 'http://localhost:8180/server-status?auto'
opened 50 idle keep-alive connections in 0.1 s
BusyWorkers: 1
IdleWorkers: 49
Processes: 2
ConnsAsyncKeepAlive: 50
Scoreboard K: 0
$ python3 ~/lab/hold.py 80 50 'http://127.0.0.1:8098/status'
opened 50 idle keep-alive connections in 0.1 s
Active connections: 51
Reading: 0 Writing: 1 Waiting: 50
```
<!-- capture: event shows ConnsAsyncKeepAlive near 50 with BusyWorkers 1 and no K; nginx shows Waiting near 50; the times vary -->

Fifty idle clients on event: one busy worker (the status request), 49 idle, and the 50 connections in `ConnsAsyncKeepAlive`, held by the listener threads. nginx: 51 connections, 50 of them `Waiting`, one `Writing` (the status request). For idle connections, event and nginx behave alike.

## The same on prefork

Switch the MPM. `a2enmod` refuses while another MPM is on:

```console runnable
$ sudo a2enmod mpm_prefork
Considering conflict mpm_event for mpm_prefork:
ERROR: Module mpm_event is enabled - cannot proceed due to conflicts. It needs to be disabled first!
$ sudo a2dismod mpm_event
Module mpm_event disabled.
To activate the new configuration, you need to run:
  service apache2 restart
$ sudo a2enmod mpm_prefork
Considering conflict mpm_event for mpm_prefork:
Considering conflict mpm_worker for mpm_prefork:
Enabling module mpm_prefork.
To activate the new configuration, you need to run:
  service apache2 restart
$ nlab start apache /etc/apache2/apache2.conf
apache runs /etc/apache2/apache2.conf, listening on 8180
```
<!-- capture: the conflict error, then the disable and enable lines; the order of a2enmod's lines may differ -->

`a2enmod` read the `# Conflicts:` line of `mpm_prefork.load` and checked each module named there. With event off and prefork on, a graceful restart is not enough: Apache does not change its MPM during a restart, so it must stop and start, which `nlab start` does. Debian's `mpm_prefork.conf` sets `StartServers 5`, `MinSpareServers 5`, `MaxSpareServers 10`, `MaxRequestWorkers 150` and `MaxConnectionsPerChild 0`: spare **processes** now, not threads. Hold 12 connections:

```console runnable
$ python3 ~/lab/hold.py 8180 12 'http://localhost:8180/server-status?auto'
opened 12 idle keep-alive connections in 3.1 s
BusyWorkers: 13
IdleWorkers: 7
Scoreboard K: 12
$ ps -o pid,ppid,nlwp,rss,args -C apache2 | head -n 4
    PID    PPID NLWP   RSS COMMAND
   3301       1    1  9984 apache2 -f /etc/apache2/apache2.conf -DFOREGROUND
   3305    3301    1  7612 apache2 -f /etc/apache2/apache2.conf -DFOREGROUND
   3306    3301    1  7608 apache2 -f /etc/apache2/apache2.conf -DFOREGROUND
```
<!-- capture: prefork shows one K per held connection plus the status request busy, opening took seconds rather than a fraction; IdleWorkers depends on how many children the parent had forked by then; children have NLWP 1; RSS values vary -->

Every idle connection now holds a child process in state `K`, and the 12 took seconds to open: there were 5 children, so the sixth connection waited in the kernel's queue until the parent forked more, which it does once a second, one child, then two, then four, doubling while it is short. On a busy site that waiting is what users feel. There is no `Processes` or `Conns` line: prefork hands nothing back. `nlwp` is 1: one thread per process.

## What a worker costs

A child's `RSS` counts every page it has mapped, including the libraries all children share, so adding up `RSS` overcounts. Linux's **PSS**, proportional set size, splits each shared page between the processes that share it, and adds up honestly. Your Apache runs as you, so you can read its `/proc` files:

```console runnable
$ for p in $(pgrep -x apache2 | head -n 3); do printf '%s ' "$p"; grep -E '^(Rss|Pss):' /proc/$p/smaps_rollup | tr -s ' ' | tr '\n' ' '; echo; done
3301 Rss: 9984 kB Pss: 3102 kB
3305 Rss: 7612 kB Pss: 1188 kB
3306 Rss: 7608 kB Pss: 1185 kB
$ cat $(pgrep -x apache2 | sed 's|.*|/proc/&/smaps_rollup|') | awk '/^Pss:/ { s += $2 } END { print s " kB for all of Apache" }'
21304 kB for all of Apache
```
<!-- capture: Pss well below Rss for the children; all values vary -->

`pgrep -x apache2` lists the PIDs whose name is exactly `apache2`; `smaps_rollup` sums a process's memory map; the second command adds every process's `Pss`. A bare child costs a megabyte or two of its own. What fills a child is what runs inside it: with mod_php, every prefork child carries PHP and whatever the application loaded, tens of megabytes each. The [performance tuning](https://httpd.apache.org/docs/2.4/misc/perf-tuning.html) page gives the rule: "A webserver should never ever have to swap", so "control the MaxRequestWorkers setting so that your server does not spawn so many children that it starts swapping": "determine the size of your average Apache process ... and divide this into your total available memory, leaving some room for other processes". With 4 GB for Apache and children of 40 MB, that is `MaxRequestWorkers 100`, and the 101st simultaneous client waits. The prefork page says the same: small enough "to assure that there is enough physical RAM for all processes".

nginx turns the question around. Its workers are few and fixed, and memory grows with the buffers of the connections being served, not with a process per client:

```console runnable
$ ps -o pid,nlwp,rss,args -C nginx
    PID NLWP   RSS COMMAND
     88    1  2560 nginx: master process /usr/sbin/nginx -c /etc/nginx/nginx.conf
     89    1  5248 nginx: worker process
     90    1  5248 nginx: worker process
```
<!-- capture: one master and one worker per CPU the node sees; the count and RSS vary -->

## Why so many servers run prefork

Because of PHP. mod_php runs PHP inside every Apache worker, and the [PHP manual](https://www.php.net/manual/en/install.unix.apache2.php) is blunt: "Unless PHP is compiled with thread safety (`--enable-zts`), `mod_php` requires the `prefork` MPM, which significantly limits concurrency", and "Most distribution packages of `mod_php` are not built with ZTS". Installing Ubuntu's mod_php package switches Apache to prefork for you. Its advice now: "Do not use `mod_php` for new installations", and "use PHP-FPM ... with Apache httpd's `mod_proxy_fcgi` module", which gives "independent restart of PHP without restarting Apache httpd, and compatibility with Apache httpd's `event` MPM". The [Apache wiki's PHP-FPM page](https://cwiki.apache.org/confluence/display/HTTPD/PHP-FPM) shows the form, a handler that passes `.php` files to the FPM socket:

```apache
<FilesMatch "\.php$">
    SetHandler "proxy:unix:/run/php/php-fpm.sock|fcgi://localhost/"
</FilesMatch>
```

`<FilesMatch>` selects files by a regular expression on their name, and **`SetHandler "proxy:unix:SOCKET|fcgi://localhost/"`** hands them to mod_proxy_fcgi over a Unix socket (supported since 2.4.9, the wiki says). That is the same arrangement as nginx with `fastcgi_pass` to PHP-FPM in [[fastcgi-uwsgi-and-scgi]]: the web server holds connections, and a separate pool of PHP processes, sized on its own, runs the code. With it, Apache can stay on event, and the gap to nginx narrows to the configuration style.

The short `KeepAliveTimeout 5` in `apache2.conf` comes from the same history. On prefork and worker, an idle client holds a worker for as long as the timeout allows, so the default stays short; nginx's [keepalive_timeout](https://nginx.org/en/docs/http/ngx_http_core_module.html#keepalive_timeout) defaults to 75 seconds because an idle connection costs it a few hundred bytes.

## A light measurement

Put event back, then load both servers with the same small file. `ab` is Apache's own benchmarking tool, from apache2-utils:

```console runnable
$ sudo a2dismod -q mpm_prefork && sudo a2enmod -q mpm_event && nlab start apache /etc/apache2/apache2.conf
Module mpm_prefork disabled.
Enabling module mpm_event.
apache runs /etc/apache2/apache2.conf, listening on 8180
$ ab -n 2000 -c 50 -k http://127.0.0.1:8180/bench/ok.txt | grep -E '^(Complete|Failed|Keep-Alive|Requests per)'
Complete requests:      2000
Failed requests:        0
Keep-Alive requests:    2000
Requests per second:    9412.55 [#/sec] (mean)
$ ab -n 2000 -c 50 -k http://127.0.0.1:8098/ok.txt | grep -E '^(Complete|Failed|Keep-Alive|Requests per)'
Complete requests:      2000
Failed requests:        0
Keep-Alive requests:    2000
Requests per second:    14873.08 [#/sec] (mean)
```
<!-- capture: no failed requests on either; the requests per second vary from run to run and node to node -->

`-n 2000` sends 2000 requests, `-c 50` keeps 50 in flight at once, `-k` reuses connections (ab speaks HTTP/1.0 and asks for keep-alive). **`Complete requests`** and **`Failed requests`** say whether every answer came back with the expected length, **`Keep-Alive requests`** how many reused a connection, and **`Requests per second`** is the total divided by the run's time. `hey`, a Go tool, does the same with HTTP/1.1:

```console runnable
$ hey -n 2000 -c 50 http://127.0.0.1:8180/bench/ok.txt | grep -E 'Requests/sec|\[200\]'
  Requests/sec:	8761.2209
  [200]	2000 responses
$ hey -n 2000 -c 50 http://127.0.0.1:8098/ok.txt | grep -E 'Requests/sec|\[200\]'
  Requests/sec:	13044.7385
  [200]	2000 responses
```
<!-- capture: 2000 responses with status 200 on both; the rates vary -->

Read these numbers for what they are: a third of a second of work, with the load tool on the same small machine as the servers, competing with them for the same CPUs. They show that both servers answer every request and that neither is near its limit; they do not rank the servers. Where the models differ is under many slow or idle clients, which the keep-alive experiment showed directly, and in memory per client, which the PSS numbers showed. [[performance-tuning]] covered measuring honestly; [[choosing-a-web-server-or-proxy]] puts the course's measurements together.

```mistakes
- **Raising `MaxRequestWorkers` to fix slowness on prefork.** Past the memory you have, the server swaps and gets slower; size it from PSS and memory, and move PHP to PHP-FPM.
- **Changing the MPM with a graceful restart.** Apache needs a full stop and start for that.
- **Enabling a second MPM.** Disable the first; Apache refuses to start with two (`AH00534`).
- **Reading `MaxClients` advice as current.** It became `MaxRequestWorkers` in 2.3.13.
- **Judging servers from a short ab run on the same machine.** It shows errors and gross limits, not which server is faster.
```

## Practice

```quiz
id: mp-event-listener
question: "On the event MPM, what happens to a keep-alive connection while the client is idle between requests?"
options:
  - "It holds a worker thread until KeepAliveTimeout"
  - text: "The process's listener thread watches it, and no worker thread is held"
    correct: true
  - "It is closed at once"
  - "It moves to a separate process"
explain: "That is event's difference from worker: idle and write-only connections go back to the listener, which waits on many sockets as an nginx worker does."
```

```quiz
id: mp-mod-php
question: "Why do many Ubuntu servers with PHP run the prefork MPM?"
options:
  - "prefork is faster for dynamic content"
  - text: "mod_php built without thread safety (as distribution packages are) requires prefork, and installing it switches Apache to prefork"
    correct: true
  - "event cannot serve .php files"
  - "Ubuntu's default MPM is prefork"
explain: "Ubuntu's default is event. PHP-FPM through mod_proxy_fcgi lets Apache keep event."
```

```quiz
id: mp-sizing
question: "Each prefork child with mod_php uses about 40 MB of its own (PSS), and the machine can give Apache 4 GB. About what should MaxRequestWorkers be?"
options:
  - "1000, to accept more clients"
  - text: "About 100: memory divided by the size of a worker"
    correct: true
  - "150, Debian's default, whatever the memory"
  - "0, for no limit"
explain: "Apache's tuning guide: never swap; divide the memory you can give Apache by the average process size."
```

```quiz
id: mp-scoreboard
question: "In server-status on prefork, 12 idle keep-alive clients show as what?"
options:
  - "12 in ConnsAsyncKeepAlive"
  - text: "12 workers in state K on the scoreboard, each a whole process"
    correct: true
  - "12 in Waiting"
  - "Nothing; idle connections are not counted"
explain: "ConnsAsyncKeepAlive exists only on event, and Waiting is nginx's stub_status."
```

```quiz
id: mp-keepalive
question: "Why is Apache's KeepAliveTimeout 5 seconds while nginx's keepalive_timeout defaults to 75?"
options:
  - "Apache's clients are faster"
  - text: "On prefork and worker an idle connection holds a worker for the whole timeout; to nginx it costs a little memory"
    correct: true
  - "HTTP/1.1 requires 5 seconds"
  - "nginx closes idle connections at once anyway"
explain: "The short timeout dates from the thread- and process-per-connection MPMs; event and nginx make idle connections cheap."
```

```task
id: mp-worker
title: Switch to the worker MPM
goal: |
  Apache runs on port 8180 with the event MPM. Switch it to the **worker** MPM with the Debian tools, so that exactly one MPM is enabled, and restart it so that the running server uses worker. Its children must be threaded.
hints:
  - "`sudo a2dismod mpm_event`, then `sudo a2enmod mpm_worker`."
  - "A graceful restart cannot change the MPM: `nlab start apache /etc/apache2/apache2.conf`."
  - "server-status says which MPM runs: `curl -sS -m 10 'http://localhost:8180/server-status?auto' | grep ServerMPM`."
setup: |
  sudo a2dismod -q mpm_prefork mpm_worker > /dev/null 2>&1 || true
  sudo a2enmod -q mpm_event > /dev/null 2>&1 || true
  @include shared/apache-on-8180.sh
checks:
  - name: Only mpm_worker is enabled
    run: ls /etc/apache2/mods-enabled/ 2>&1 | grep '^mpm_.*\.load$' | tr '\n' ' '
    expect: mpm_worker.load
  - name: The running Apache uses worker
    run: curl -sS -m 10 'http://localhost:8180/server-status?auto' 2>&1 | grep '^ServerMPM' || echo 'no ServerMPM line'
    expect: "ServerMPM: worker"
    within: 30
  - name: Its children are threaded
    run: |
      pp=$(cat /var/lib/nlab/run/apache/apache2.pid 2>/dev/null); ps -o nlwp= --ppid "${pp:-0}" | awk -v pp="$pp" '$1 > 1 { t = 1 } END { if (t) print "threaded"; else print "no threaded child of parent [" pp "]" }'
    expect: threaded
    within: 30
solution: |
  sudo a2dismod mpm_event
  sudo a2enmod mpm_worker
  nlab start apache /etc/apache2/apache2.conf
```
