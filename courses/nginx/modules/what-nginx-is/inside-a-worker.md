---
id: inside-a-worker
title: Inside a worker
summary: "One worker, one thread, one loop: it waits in epoll for the next socket that is ready or the next timer that is due, does what it can without waiting, and goes back. Read the connection processing methods and the events block, find the worker's epoll instance in /proc and the sockets it watches, serve twenty slow downloads from a single worker while it still answers at once, close silent connections with a timer, and see what can still block a worker and how thread pools take disk reads off it."
minutes: 40
objectives:
  - "Describe a worker's loop: wait for events or the next timer, run each ready event's handler, run the expired timers"
  - Name nginx's connection processing methods, the one it uses on Linux, and the `use` directive
  - Find a worker's epoll instance in `/proc` and read the sockets it watches and how
  - Show one worker serving many slow downloads while it answers other requests at once
  - Shorten `client_header_timeout`, and show nginx closing a silent connection on time
  - Say what can still block a worker, and what `aio threads` and `thread_pool` do about disk reads
sources:
  - title: "nginx: Connection processing methods"
    url: https://nginx.org/en/docs/events.html
  - title: "nginx: Core functionality (events, use, worker_connections, thread_pool)"
    url: https://nginx.org/en/docs/ngx_core_module.html
  - title: "nginx: ngx_http_core_module (client_header_timeout, limit_rate, aio, sendfile)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html
  - title: "Thread Pools in NGINX Boost Performance 9x!"
    url: https://www.f5.com/company/blog/nginx/thread-pools-boost-performance-9x
  - title: "nginx source: ngx_event.c"
    url: https://github.com/nginx/nginx/blob/master/src/event/ngx_event.c
  - title: "nginx source: ngx_epoll_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/event/modules/ngx_epoll_module.c
  - title: "The Architecture of Open Source Applications: nginx internals"
    url: https://aosabook.org/en/v2/nginx.html
  - title: "nginx: ngx_http_perl_module, known issues"
    url: https://nginx.org/en/docs/http/ngx_http_perl_module.html
resources:
  - title: "epoll(7)"
    url: https://man7.org/linux/man-pages/man7/epoll.7.html
    kind: reference
    note: "The Linux interface every worker sits in: interest lists, edge and level triggering, EPOLLEXCLUSIVE."
  - title: "nginx: Development guide, events"
    url: https://nginx.org/en/docs/dev/development_guide.html#events
    kind: guide
    note: "How a module writes event handlers and timers for the same loop."
---

## The loop

Each worker runs one loop for as long as it lives. In nginx's source it is `ngx_process_events_and_timers()`, and one turn of it is:

1. **Find the nearest timer**: the soonest moment something is due, such as a client that must have sent its request header by then.
2. **Wait** in the kernel, in `epoll_wait()` on Linux, until a socket it watches is ready or that timer is due, whichever comes first.
3. **Run the handler of each ready event**: accept a new connection, read what a client sent, write what the socket will take. A handler does what it can without waiting and returns; whatever is left waits for the next event on that socket.
4. **Run the expired timers**: close the connection that sent nothing in time, give up on a back end that did not answer.

Owen Garrett's comparison: in a blocking server "each worker (thread or process) can handle only one active connection at a time"; in nginx "a worker never blocks on network traffic", and "the worker waits for events on the listen and connection sockets" ([Inside NGINX](https://blog.nginx.org/blog/inside-nginx-how-we-designed-for-performance-scale)). For this lesson, one worker, so there is one loop to watch:

```console runnable
$ sudo sed -i 's/^worker_processes .*/worker_processes 1;/' /etc/nginx/nginx.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ m=$(cat /run/nginx.pid); i=0; until [ "$(ps --ppid "$m" -o args= | grep -cx 'nginx: worker process')" -eq 1 ] && [ "$(ps --ppid "$m" -o args= | grep -c 'shutting down')" -eq 0 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ps -o pid,nlwp,args --ppid "$m"; grep 'event method' /var/log/nginx/error.log | tail -n 1
    PID NLWP COMMAND
   1411    1 nginx: worker process
2026/11/16 10:50:00 [notice] 1200#1200: using the "epoll" event method
```
<!-- capture: one worker with NLWP 1; the master's "using the epoll event method" line from this reload -->

## Connection processing methods

The master logged the **connection processing method** the new workers use. [nginx.org](https://nginx.org/en/docs/events.html) lists them, each the way a platform lets one thread wait on many sockets:

| Method | Where |
| --- | --- |
| `select`, `poll` | Standard on every platform; built only where nothing better exists. They hand the kernel the whole list of sockets on every call, which costs more the more sockets there are |
| `kqueue` | FreeBSD 4.1+, OpenBSD 2.9+, NetBSD 2.0 and macOS |
| `epoll` | Linux 2.6+; nginx 1.11.3 added `EPOLLRDHUP` (Linux 2.6.17) and `EPOLLEXCLUSIVE` (Linux 4.5) |
| `/dev/poll` | Solaris 7 11/99+, HP-UX 11.22+ (eventport), IRIX 6.5.15+ and Tru64 UNIX 5.1A+ |
| `eventport` | Solaris 10+, which the page advises against "due to known issues", recommending `/dev/poll` |

"On platforms that support several methods nginx will normally select the most efficient method automatically." The [`use`](https://nginx.org/en/docs/ngx_core_module.html#use) directive names one, and "there is normally no need to specify it explicitly". It lives in the **`events`** block, the context "in which the directives that affect connection processing are specified", with `worker_connections`:

```nginx
events {
    use epoll;
    worker_connections 1024;
}
```

`epoll` keeps the list of watched sockets in the kernel, the **interest list**, so a worker registers a socket once and each wait returns only the sockets that are ready, whether it watches ten or ten thousand.

## The worker's epoll, in /proc

The epoll instance is a file descriptor of the worker like any other:

```console runnable
$ w=$(pgrep -n -P "$(cat /run/nginx.pid)" -f 'worker process'); sudo ls -l /proc/$w/fd
total 0
lrwx------ 1 nginx nginx 64 Nov 16 10:50 0 -> /dev/null
lrwx------ 1 nginx nginx 64 Nov 16 10:50 1 -> /dev/null
l-wx------ 1 nginx nginx 64 Nov 16 10:50 2 -> /var/log/nginx/error.log
l-wx------ 1 nginx nginx 64 Nov 16 10:50 4 -> /var/log/nginx/error.log
l-wx------ 1 nginx nginx 64 Nov 16 10:50 5 -> /var/log/nginx/access.log
lrwx------ 1 nginx nginx 64 Nov 16 10:50 6 -> socket:[30214]
lrwx------ 1 nginx nginx 64 Nov 16 10:50 8 -> socket:[41022]
lrwx------ 1 nginx nginx 64 Nov 16 10:50 9 -> anon_inode:[eventpoll]
lrwx------ 1 nginx nginx 64 Nov 16 10:50 10 -> anon_inode:[eventfd]
lrwx------ 1 nginx nginx 64 Nov 16 10:50 11 -> anon_inode:[eventfd]
```
<!-- capture: the fd numbers and the number of sockets differ; the text below must name what is there: /dev/null, the logs, the listening socket, the channel, one eventpoll, the eventfds -->

`/proc/PID/fd` has one link per open file descriptor, and only root (or the owner) may read another process's. From the top:

- **0 and 1, `/dev/null`**: a daemon has no terminal; **2 and 4, `error.log`**: standard error goes to the error log, and so does nginx's own handle on it; **5, `access.log`**. The master opened all three files, and the worker inherited them.
- **`socket:[30214]`**, fd 6: the listening socket on port 80, the same fd number `ss` showed in the last lesson. **`socket:[41022]`**: the worker's end of its **channel** to the master.
- **`anon_inode:[eventpoll]`**: the **epoll instance**, a kernel object with no file behind it.
- **`anon_inode:[eventfd]`**: kernel counters other code can poke to wake the loop: one for finished thread-pool tasks, one for finished asynchronous file reads.

Linux shows an epoll instance's interest list in `/proc/PID/fdinfo/FD`:

```console runnable
$ ep=$(sudo find /proc/$w/fd -lname 'anon_inode:\[eventpoll\]' -printf '%f\n'); echo "epoll is fd $ep"; sudo grep tfd /proc/$w/fdinfo/$ep
epoll is fd 9
tfd:        6 events:     2001 data:     7f3a1c7c4010  pos:0 ino:75f6 sdev:9
tfd:        8 events:     2001 data:     7f3a1c7c40e8  pos:0 ino:a01e sdev:9
tfd:       10 events: 80000001 data:     55d0e2a1a2c0  pos:0 ino:1067 sdev:f
tfd:       11 events: 80000001 data:     55d0e2a1a3e0  pos:0 ino:1067 sdev:f
```
<!-- capture: four entries with no client connected (listening socket, channel, two eventfds) and these event masks; with worker_processes above 1 the listening socket shows 10000001 instead -->

- **`find /proc/$w/fd -lname 'anon_inode:\[eventpoll\]' -printf '%f\n'`** finds the link that points at the epoll instance and prints its name, the fd number.
- Each **`tfd`** line is one file descriptor the worker waits on: the **target fd**, then **`events`**, the bit mask of what it waits for, in hex; **`data`**, the pointer nginx stored with it, its own structure for that connection, which epoll hands back when the socket is ready; and **`pos`**, **`ino`**, **`sdev`**, the file's position, inode and device.
- **fd 6, the listening socket, `2001`**: `1` is `EPOLLIN`, readable, which for a listening socket means a connection waits to be accepted; `2000` is `EPOLLRDHUP`, the other side closed. With more than one worker nginx registers it as `10000001` instead, `EPOLLEXCLUSIVE` with `EPOLLIN`, so the kernel wakes one waiting worker for a new connection rather than all of them.
- **fd 8, the channel, `2001`**: a message from the master, such as "shut down gracefully".
- **fds 10 and 11, the eventfds, `80000001`**: `EPOLLIN` with **`80000000`, `EPOLLET`**, edge-triggered.

Open three connections and send nothing. Bash can open a TCP connection itself, `exec 3<>/dev/tcp/HOST/PORT`, and keeps it as its own file descriptor 3:

```console runnable
$ n0=$(sudo grep -c tfd /proc/$w/fdinfo/$ep); exec 3<>/dev/tcp/127.0.0.1/80 4<>/dev/tcp/127.0.0.1/80 5<>/dev/tcp/127.0.0.1/80; i=0; until [ "$(sudo grep -c tfd /proc/$w/fdinfo/$ep)" -ge $((n0+3)) ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.1; done; sudo grep tfd /proc/$w/fdinfo/$ep
tfd:        6 events:     2001 data:     7f3a1c7c4010  pos:0 ino:75f6 sdev:9
tfd:        8 events:     2001 data:     7f3a1c7c40e8  pos:0 ino:a01e sdev:9
tfd:        3 events: 80002001 data:     7f3a1c7c41c0  pos:0 ino:b112 sdev:9
tfd:        7 events: 80002001 data:     7f3a1c7c4298  pos:0 ino:b113 sdev:9
tfd:       12 events: 80002001 data:     7f3a1c7c4370  pos:0 ino:b114 sdev:9
tfd:       10 events: 80000001 data:     55d0e2a1a2c0  pos:0 ino:1067 sdev:f
tfd:       11 events: 80000001 data:     55d0e2a1a3e0  pos:0 ino:1067 sdev:f

$ exec 3>&- 4>&- 5>&-
```
<!-- capture: three new tfd lines with mask 80002001; their fd numbers and the order of the lines vary -->

The loop waits, two seconds at most, until the worker has accepted the three. Three new lines, one per connection, each **`80002001`**: `EPOLLET | EPOLLRDHUP | EPOLLIN`. The worker accepted each connection, made its socket non-blocking, and registered it **edge-triggered**: epoll reports it once when it becomes readable, and the worker reads until the kernel says there is nothing more (`EAGAIN`). That is Kegel's "readiness change notification". A connection waiting for its request is these few lines in the kernel and a small structure in the worker; no thread waits on it. **`exec 3>&- ...`** closes the shell's three connections.

## One worker, twenty slow clients

A slow client is the case that ties up a thread elsewhere. [`limit_rate`](https://nginx.org/en/docs/http/ngx_http_core_module.html#limit_rate) makes every client slow: it "limits the rate of response transmission to a client", in bytes per second, per request. A server for `static.example.test` whose `/slow/` sends 16 KB a second:

```console runnable
$ sudo mkdir -p /usr/share/nginx/html/slow; sudo head -c 65536 /dev/urandom | sudo tee /usr/share/nginx/html/slow/64k.bin > /dev/null

$ sudo tee /etc/nginx/conf.d/slow.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name static.example.test;
>     root /usr/share/nginx/html;
>
>     location /slow/ {
>         limit_rate 16k;
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

- **`server { ... }`**: a virtual server; **`listen 80`**, the port; **`server_name static.example.test`**, the `Host` it answers, a name the lab maps to 127.0.0.1. [[servers-and-locations]] covers how nginx picks the server.
- **`root /usr/share/nginx/html`**: a URL's path is looked up under this directory, so `/slow/64k.bin` is `/usr/share/nginx/html/slow/64k.bin` ([[serving-static-content]]).
- **`location /slow/ { limit_rate 16k; }`**: for paths that start with `/slow/`, send at 16 KB a second; `16k` is 16 x 1024 bytes.

Twenty downloads at once, and in the middle of them, one request for the front page:

```console runnable
$ mkdir -p ~/lab; for i in $(seq 1 20); do curl -sS -m 30 -o /dev/null -w '%{http_code} %{size_download} %{time_total}\n' http://static.example.test/slow/64k.bin > ~/lab/dl-$i.txt & done; i=0; until [ "$(ss -Htn state established '( dport = :80 )' | wc -l)" -ge 20 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.1; done; curl -sS -m 10 -o /dev/null -w 'front page: %{http_code} in %{time_total} s\n' http://static.example.test/; wait; sort ~/lab/dl-*.txt | uniq -c | head -n 3; rm ~/lab/dl-*.txt
front page: 200 in 0.000912 s
      1 200 65536 3.004118
      1 200 65536 3.004309
      1 200 65536 3.004476
```
<!-- capture: the front page answers in about a millisecond; every download is 200 with 65536 bytes in about 3 s (the first second's 16 KB go at once) -->

- The `for` loop starts 20 `curl`s in the background, `&`, each writing its status, size and time with **`-w`** into a file in `~/lab`.
- The **`until`** loop waits until 20 connections to port 80 are established (`dport`, the destination port: the clients' end), four seconds at most. Then one more `curl` asks for `/`.
- **`wait`** waits for the 20 downloads, and `sort | uniq -c | head -n 3` shows three of their lines.

The front page came back in **about a millisecond**, from the same single-threaded worker that was holding twenty downloads, and the twenty all finished together, each in about **3 seconds**: 64 KB at 16 KB a second, less the first second's share that goes at once. One worker, one thread, twenty-one clients, nobody waiting for anyone else. The worker wrote what each socket would take, and moved on to the next ready socket or the next timer: `limit_rate` itself is a timer saying when a connection may be written again.

## Timers: closing a silent connection

Timers are the other half of the loop. A connection that never sends its request is closed when [`client_header_timeout`](https://nginx.org/en/docs/http/ngx_http_core_module.html#client_header_timeout) runs out:

| Syntax | Default | Context |
| --- | --- | --- |
| `client_header_timeout time;` | `client_header_timeout 60s;` | `http`, `server` |

A file in `conf.d` is read inside the `http` block, so one line there sets it for every server:

```console runnable
$ echo 'client_header_timeout 5s;' | sudo tee /etc/nginx/conf.d/timeouts.conf; sudo nginx -t && sudo nginx -s reload
client_header_timeout 5s;
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(ps --ppid "$(cat /run/nginx.pid)" -o args= | grep -c 'shutting down')" -eq 0 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; SECONDS=0; exec 3<>/dev/tcp/127.0.0.1/80; timeout 15 cat <&3; echo "closed after $SECONDS s"; exec 3<&-
closed after 5 s
```
<!-- capture: 5 or 6 seconds -->

- The **`until`** loop first waits for the old worker to be gone, so the connection reaches a new one.
- **`SECONDS`** is a bash variable that counts seconds from when it was set to 0.
- **`timeout 15 cat <&3`** reads the connection until it ends, 15 seconds at most. nginx closed it after **5 seconds**, so `cat` saw the end of the file. The worker logs `client timed out` for it at the `info` level, below the `notice` the stock `error_log` keeps.

nginx holds a set of timers per worker, sorted by when they are due; the loop's wait in `epoll_wait()` ends at the soonest, so a worker with ten thousand timers still wakes only when one is due. [[connections-and-limits]] sets the other timeouts, `keepalive_timeout` and `client_body_timeout` among them.

## What can still block a worker

"The key principle is to be as non-blocking as possible", and the AOSA chapter names the exception: "the only situation where nginx can still block is when there's not enough disk storage performance". Anything a handler does that waits stops the whole worker, and every connection it holds:

| What blocks | Why | What nginx does about it |
| --- | --- | --- |
| Reading a file that is not in the page cache | A disk read has no "ready" event: `read()` simply waits for the disk | [`aio threads`](https://nginx.org/en/docs/http/ngx_http_core_module.html#aio) (1.7.11): "files can be read and sent using multi-threading, without blocking a worker process" |
| CPU work: TLS handshakes, gzip at a high level, a big regular expression | The worker is busy, not waiting, but nothing else runs meanwhile | More workers, up to the CPUs; [[compression-and-response-filters]] and [[tls-in-nginx]] weigh the costs |
| A module that blocks | Third-party or embedded code that calls a blocking function | The embedded Perl module's docs say it plainly: while it performs "a long-running operation, such as resolving a domain name, connecting to another server, or querying a database, other requests assigned to the current worker process will not be processed". njs's network calls, `ngx.fetch()` and subrequests, are asynchronous by design ([[njs-scripting]]) |

[`sendfile`](https://nginx.org/en/docs/http/ngx_http_core_module.html#sendfile), on in the stock `nginx.conf`, lets the kernel copy a file to the socket without nginx reading it, but a page that is not in memory still has to come off the disk first. **Thread pools** take that wait off the worker: the worker "puts a task in the pool's queue, from which it can be taken and processed by any free thread", and an eventfd, one of the two in the worker's interest list, wakes the loop when the task is done ([Thread Pools in NGINX](https://www.f5.com/company/blog/nginx/thread-pools-boost-performance-9x)).

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`thread_pool`](https://nginx.org/en/docs/ngx_core_module.html#thread_pool) | `thread_pool name threads=number [max_queue=number];` | `thread_pool default threads=32 max_queue=65536;` | `main` |
| [`aio`](https://nginx.org/en/docs/http/ngx_http_core_module.html#aio) | `aio on \| off \| threads[=pool];` | `aio off;` | `http`, `server`, `location` |

```nginx
location /video/ {
    sendfile on;
    aio      threads;
}
```

With `aio threads`, a worker has its one loop thread plus the pool's threads, so `NLWP` rises to 33. The blog post that introduced them is clear about when not to: if the files fit in the page cache, "NGINX already works in the most optimal way without using thread pools". [[performance-tuning]] measures both.

```mistakes
- **Setting `use` to fix performance.** nginx already picks the best method; `use epoll` on Linux changes nothing.
- **Reading a single worker's `NLWP` as a fault.** One thread is the design; 33 means a thread pool is in use.
- **Expecting a slow client to cost a thread.** It costs a timer and a few bytes; a slow disk is what blocks.
- **Turning on `aio threads` everywhere.** It helps only when reads miss the page cache.
```

## Practice

```quiz
id: iw-wait
question: What does a worker do while it has nothing to do?
options:
  - It polls every socket in turn
  - text: It waits in epoll_wait until a watched socket is ready or its nearest timer is due
    correct: true
  - It sleeps for a fixed tick, then checks
  - It waits on the master's channel only
explain: One wait covers every connection and every timer of that worker.
```

```quiz
id: iw-mask
question: A worker's epoll interest list shows a socket with events 80002001. How is it registered?
options:
  - text: Edge-triggered (EPOLLET), for reading (EPOLLIN) and the peer closing (EPOLLRDHUP)
    correct: true
  - Level-triggered, for writing only
  - Exclusive, so one worker of many wakes
  - It is a timer
explain: 80000000 is EPOLLET, 2000 EPOLLRDHUP, 1 EPOLLIN; client connections are registered this way.
```

```quiz
id: iw-block
question: Which of these can block an nginx worker?
options:
  - text: Reading a file that is not in the page cache
    correct: true
  - A client that downloads at 1 KB a second
  - text: A third-party module that calls a blocking function
    correct: true
  - Ten thousand idle keep-alive connections
explain: Network waits are events; a disk read or blocking code stops the whole loop.
```

```task
id: iw-slow-clients
title: Slow clients, one worker
goal: |
  Run nginx with a single worker. Give it a server for `static.example.test` with root `/usr/share/nginx/html`, where everything under `/slow/` is sent at 16 KB a second, and put a file of exactly 65536 bytes at `/usr/share/nginx/html/slow/64k.bin`. The check downloads it eight times at once and, during the downloads, asks for the front page.
hints:
  - "`sudo sed -i 's/^worker_processes .*/worker_processes 1;/' /etc/nginx/nginx.conf`"
  - "`location /slow/ { limit_rate 16k; }` inside the server block, in a file under `/etc/nginx/conf.d/`."
  - "`sudo head -c 65536 /dev/urandom | sudo tee /usr/share/nginx/html/slow/64k.bin > /dev/null`"
checks:
  - name: One worker runs
    run: |
      m=$(cat /run/nginx.pid)
      echo "$(ps --ppid "$m" -o args= | grep -cx 'nginx: worker process') worker, $(ps --ppid "$m" -o args= | grep -c 'shutting down') shutting down"
    expect: 1 worker, 0 shutting down
    within: 30
  - name: Eight slow downloads, and the front page answers during them
    run: |
      d=$(mktemp -d)
      for i in 1 2 3 4 5 6 7 8; do
        curl -sS -m 20 -o /dev/null -w '%{http_code} %{size_download}\n' http://static.example.test/slow/64k.bin > "$d/$i" 2>&1 &
      done
      i=0; until [ "$(ss -Htn state established '( dport = :80 )' | wc -l)" -ge 8 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.1; done
      front=$(curl -sS -m 2 -o /dev/null -w '%{http_code}' http://static.example.test/ 2>&1)
      wait
      echo "front page during the downloads: $front"
      cat "$d"/* | sort | uniq -c | sed 's/^ *//'
      rm -rf "$d"
    expect: |
      front page during the downloads: 200
      8 200 65536
  - name: The downloads are rate-limited
    run: |
      t=$(curl -sS -m 20 -o /dev/null -w '%{time_total}' http://static.example.test/slow/64k.bin)
      awk -v t="$t" 'BEGIN { if (t >= 2) print "limited"; else print "took " t " s: is limit_rate set on /slow/?" }'
    expect: limited
solution: |
  sudo sed -i 's/^worker_processes .*/worker_processes 1;/' /etc/nginx/nginx.conf
  sudo mkdir -p /usr/share/nginx/html/slow
  sudo head -c 65536 /dev/urandom | sudo tee /usr/share/nginx/html/slow/64k.bin > /dev/null
  sudo tee /etc/nginx/conf.d/slow.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /usr/share/nginx/html;

      location /slow/ {
          limit_rate 16k;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: iw-header-timeout
title: Close silent clients sooner
goal: |
  Make nginx close a connection that has sent no complete request header within 4 seconds, for every server, from a file in `/etc/nginx/conf.d/`. The check opens a connection, sends nothing, and waits for nginx to close it.
hints:
  - "`client_header_timeout 4s;` in a file of its own: files in conf.d are read inside the http block."
  - "Test and reload, as always."
checks:
  - name: The configuration sets client_header_timeout to 4s
    run: sudo nginx -T 2>/dev/null | grep -E '^\s*client_header_timeout' | tr -s ' '
    match: '\s*client_header_timeout 4s?;'
  - name: nginx closes a silent connection within 10 seconds
    run: |
      python3 -c '
      import socket, time
      s = socket.create_connection(("127.0.0.1", 80))
      s.settimeout(20)
      t = time.time()
      try:
          d = s.recv(1)
      except (socket.timeout, OSError):
          d = None
      e = time.time() - t
      print("closed within 10 s" if d == b"" and e < 10 else "still open after %d s" % e)
      '
    expect: closed within 10 s
    within: 60
solution: |
  echo 'client_header_timeout 4s;' | sudo tee /etc/nginx/conf.d/timeouts.conf
  sudo nginx -t && sudo nginx -s reload
```
