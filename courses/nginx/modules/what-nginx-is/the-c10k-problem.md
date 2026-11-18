---
id: the-c10k-problem
title: The C10K problem
summary: "Why nginx exists: in 1999 a server that gave every connection a process or a thread of its own ran out of memory and scheduler long before ten thousand clients. Read the ways out Dan Kegel listed, the three ways Apache httpd answers (prefork, worker and event), and nginx's own: a few single-threaded workers, each holding thousands of connections. Then measure it on the node, with a thread-per-connection server and nginx holding the same 200 idle connections."
minutes: 35
objectives:
  - Say what the C10K problem is, and why a process or a thread per connection runs out first
  - Name Dan Kegel's I/O strategies, and which one nginx uses on Linux
  - Describe Apache httpd's prefork, worker and event models and what each one ties up per connection
  - Measure, on the node, the threads and memory a thread-per-connection server and nginx spend on the same idle connections
  - Say what nginx is used for today, and which part of the course covers each job
sources:
  - title: "Dan Kegel: The C10K problem"
    url: https://www.kegel.com/c10k.html
  - title: "The Architecture of Open Source Applications, volume 2: nginx (Andrew Alexeev)"
    url: https://aosabook.org/en/v2/nginx.html
  - title: "nginx.org: about nginx"
    url: https://nginx.org/en/
  - title: "nginx documentation"
    url: https://nginx.org/en/docs/
  - title: "nginx: Welcome to nginx!"
    url: https://nginx.org/en/docs/welcome_nginx_facebook.html
  - title: "Apache httpd: Multi-Processing Modules"
    url: https://httpd.apache.org/docs/2.4/mpm.html
  - title: "Apache httpd: prefork"
    url: https://httpd.apache.org/docs/2.4/mod/prefork.html
  - title: "Apache httpd: event"
    url: https://httpd.apache.org/docs/2.4/mod/event.html
  - title: "Python: http.server"
    url: https://docs.python.org/3/library/http.server.html
  - title: "nginx: client_header_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#client_header_timeout
resources:
  - title: "Inside NGINX: How We Designed for Performance & Scale"
    url: https://blog.nginx.org/blog/inside-nginx-how-we-designed-for-performance-scale
    kind: article
    note: "Owen Garrett's 2015 tour of the process model, with the blocking and non-blocking state machines side by side."
  - title: "Celebrating 20 Years of NGINX"
    url: https://blog.nginx.org/blog/celebrating-20-years-of-nginx
    kind: article
    note: "The dates, from the first line written in 2002 to the move to GitHub in 2024."
---

## Ten thousand clients at once

In 1999 Dan Kegel put up a page called [The C10K problem](https://www.kegel.com/c10k.html). It opens: "It's time for web servers to handle ten thousand clients simultaneously, don't you think? After all, the web is a big place now."

The number is **connections open at the same time**, not requests per second. Most of those connections are doing nothing at any moment: a browser between two requests on a keep-alive connection, a phone on a slow link taking ten seconds to download a page, a client still sending its request. A server that is fast at answering can still fall over if it cannot afford to *wait* on ten thousand clients at once.

The usual server of the time gave each connection a process or a thread of its own. That code reads the request with a blocking `read()`: the kernel puts it to sleep until bytes arrive, and while it sleeps it holds its stack, its memory and a slot the scheduler has to manage. A thousand slow clients means a thousand sleeping threads. Kegel's page lists the ways a server can be built, its **I/O strategies**:

| Kegel's strategy | What it means |
| --- | --- |
| Serve one client with each server thread, and use blocking I/O | A thread (or process) per connection; simple to write, and the cost grows with every connection |
| Serve many clients with each thread, and use nonblocking I/O and level-triggered readiness notification | One thread asks the kernel which of its sockets are ready (`select`, `poll`), and is told again each time it asks |
| Serve many clients with each thread, and use nonblocking I/O and readiness change notification | The same, but the kernel reports a socket only when its state changes: edge-triggered `epoll` on Linux, `kqueue` on the BSDs |
| Serve many clients with each server thread, and use asynchronous I/O | Start an operation and be told when it has finished |
| Build the server code into the kernel | Skip the switch between kernel and program altogether |

Of the one-thread-per-client way, Kegel writes that it "has the disadvantage of using a whole stack frame for each client, which costs memory", and that "many OS's also have trouble handling more than a few hundred threads". nginx on Linux is the third row for its connections: the lesson *Inside a worker*, later in this module, reads its edge-triggered `epoll` registrations off a running worker.

## Apache httpd's answer: processes and threads

Apache httpd, the server most sites ran then, chooses its model with a **Multi-Processing Module** (MPM), which is "responsible for binding to network ports on the machine, accepting requests, and dispatching children to handle the requests". One MPM is loaded at a time ([MPMs](https://httpd.apache.org/docs/2.4/mpm.html)):

| MPM | How it serves connections | What one connection ties up |
| --- | --- | --- |
| **prefork** | "A single control process is responsible for launching child processes", each serving one connection at a time; spare children wait ready ([prefork](https://httpd.apache.org/docs/2.4/mod/prefork.html)) | A whole process. Sites "which need to serve more than 256 simultaneous requests may need to increase `MaxRequestWorkers`" |
| **worker** | Child processes, each with a fixed number of threads, one connection per thread | A thread, for as long as the connection lasts, idle keep-alive included |
| **event** | worker's threads, plus "a dedicated listener thread for each process" that holds idle keep-alive sockets and hands a socket back to a thread when a request arrives ([event](https://httpd.apache.org/docs/2.4/mod/event.html)) | A thread while a request is being processed; nothing while the connection is idle |

The event MPM is Apache's move towards nginx's design, and the docs say where it stops: for "FCGI/CGI/proxied content", "the MPM can't predict the end of the response and a worker thread has to finish its work before returning the control to the listener". A slow client downloading a proxied page still holds a thread. On a modern Unix, `event` is the default "almost always".

The [nginx chapter](https://aosabook.org/en/v2/nginx.html) of *The Architecture of Open Source Applications*, written in 2012 by Andrew Alexeev, one of nginx's first developers, puts the cost of the old model in numbers: "a typical web server based on Apache commonly allocates more than 1 MB of additional memory per connection", so a thousand clients downloading 100 KB each need about a gigabyte.

## nginx's answer: a few workers, each with a loop

Igor Sysoev began nginx in 2002 to solve the C10K problem, and released it on 4 October 2004 under the 2-clause BSD licence ([Celebrating 20 years of NGINX](https://blog.nginx.org/blog/celebrating-20-years-of-nginx)). Alexeev describes its design as a "modular, event-driven, asynchronous, single-threaded, non-blocking architecture":

- **A few worker processes**, usually one per CPU core, each with a single thread. "nginx doesn't spawn a process or thread for every connection."
- **One loop in each worker.** The worker asks the kernel which of its sockets can be read or written, does what can be done on each one without waiting, and asks again. A connection that is waiting costs a small structure in the worker's memory, not a thread or a process.
- **Nothing waits.** "The key principle is to be as non-blocking as possible." A worker that read a socket with a blocking call would stop serving every other connection it holds.

nginx.org's own figure: "10,000 inactive HTTP keep-alive connections take about 2.5M memory" ([nginx.org](https://nginx.org/en/)), and the AOSA chapter says "on an idle keepalive connection, nginx spends just 550 bytes of memory".

## Measure it on the node

Python ships a small web server, `python3 -m http.server`, which runs `ThreadingHTTPServer`: it "uses threads to handle requests", one per connection, with blocking reads. It stands in for the thread-per-connection model. Against it, nginx as the node runs it. Both get the same 200 idle connections from a short script that opens them and holds them open.

First the script, `~/lab/hold.py`: it opens `COUNT` connections to a port, holds them for `SECONDS`, and every `EVERY` seconds, if given, opens a fresh set and closes the old one:

```console runnable
$ mkdir -p ~/lab; tee ~/lab/hold.py > /dev/null <<'EOF'
> import socket, sys, time
>
> port, count, seconds = int(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3])
> every = int(sys.argv[4]) if len(sys.argv) > 4 else seconds
> end = time.time() + seconds
> conns = []
> while time.time() < end:
>     fresh = [socket.create_connection(("127.0.0.1", port)) for _ in range(count)]
>     for c in conns:
>         c.close()
>     conns = fresh
>     print(f"{count} connections open to port {port}", flush=True)
>     time.sleep(max(0, min(every, end - time.time())))
> EOF
```

- **`tee ~/lab/hold.py > /dev/null <<'EOF'`** writes the lines up to `EOF` into the file; the quotes around `'EOF'` keep the shell from expanding anything in them, and `> /dev/null` stops `tee` from printing them back.
- **`socket.create_connection(("127.0.0.1", port))`** opens one TCP connection and sends nothing on it: to the server it is a client that has connected and not yet sent its request.
- **`EVERY`** is there for nginx, which closes a connection that sends no complete request header within [`client_header_timeout`](https://nginx.org/en/docs/http/ngx_http_core_module.html#client_header_timeout), 60 seconds by default ("the request is terminated with the 408 (Request Time-out) error"). Opening a fresh set every 30 seconds keeps 200 open. Python's server has no such timer.

Start Python's server on port 8099, for two minutes at most, and look at it with nothing connected:

```console runnable
$ (timeout 120 python3 -m http.server 8099 --bind 127.0.0.1 --directory ~/lab > ~/lab/threaded.log 2>&1 &)

$ i=0; until curl -sS -m 10 -o /dev/null http://127.0.0.1:8099/ 2>/dev/null || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.5; done; ps -o pid,nlwp,vsz,rss,args -p "$(pgrep -f '^python3 -m http.server 8099')"
    PID NLWP    VSZ   RSS COMMAND
   1544    1  27324 19840 python3 -m http.server 8099 --bind 127.0.0.1 --directory /home/learner/lab
```
<!-- capture: NLWP is 1 with nothing connected; the PID, VSZ and RSS are whatever the node shows -->

- **`( ... &)`** starts the server in the background in a subshell, so the shell prints no job number; **`timeout 120`** ends it after two minutes whatever happens. `--bind 127.0.0.1` keeps it on the loopback address, and `--directory ~/lab` is the folder it serves.
- The **`until`** loop asks for `/` every half second, at most 20 times, until the server answers: it starts in a fraction of a second, but a check never assumes so.
- **`pgrep -f '^python3 -m http.server 8099'`** finds the server by its full command line; the `^` leaves out the `timeout` process, whose command line starts with `timeout`.
- **`ps -o pid,nlwp,vsz,rss,args -p PID`** shows the one process `-p` names, with these columns: the process ID, **NLWP**, its number of threads (light-weight processes), **VSZ**, the virtual memory it has mapped, in KiB, **RSS**, the memory actually in RAM, in KiB, and the command line. One thread: the one that waits for connections.

nginx's workers, before any connection:

```console runnable
$ ps -o pid,nlwp,vsz,rss,args --ppid "$(cat /run/nginx.pid)"
    PID NLWP    VSZ   RSS COMMAND
   1201    1  12844  3480 nginx: worker process
   1202    1  12844  3480 nginx: worker process
```
<!-- capture: as many workers as the node has CPUs (worker_processes auto), each with NLWP 1 -->

`/run/nginx.pid` holds the PID of nginx's master process, and **`--ppid`** lists its children: the workers, which the next lesson takes apart. There is one per CPU; this node has two.

Now 200 idle connections to each server, held for two minutes:

```console runnable
$ (python3 ~/lab/hold.py 8099 200 120 > ~/lab/hold-8099.log 2>&1 &); (python3 ~/lab/hold.py 80 200 120 30 > ~/lab/hold-80.log 2>&1 &)

$ i=0; until [ "$(ss -Htn state established '( sport = :8099 )' | wc -l)" -ge 200 ] && [ "$(ss -Htn state established '( sport = :80 )' | wc -l)" -ge 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.5; done; cat ~/lab/hold-8099.log ~/lab/hold-80.log
200 connections open to port 8099
200 connections open to port 80
```

- **`ss -Htn state established '( sport = :8099 )'`** lists the TCP sockets, `-t`, with numeric addresses, `-n`, and no header line, `-H`, that are established and whose **source port** is 8099: the server's end of each connection. `wc -l` counts them. The loop waits until both servers hold 200, for 20 seconds at most.
- The two logs are the script's own line: its connections are open.

Python's server now:

```console runnable
$ ps -o pid,nlwp,vsz,rss,args -p "$(pgrep -f '^python3 -m http.server 8099')"
    PID NLWP     VSZ   RSS COMMAND
   1544  201 1672124 25600 python3 -m http.server 8099 --bind 127.0.0.1 --directory /home/learner/lab
```
<!-- capture: NLWP is 201 or a little more (one per connection, plus the main thread); VSZ has grown by about 8 MiB per thread and RSS by a few MiB -->

**201 threads**: one for each connection, each blocked in a read that will return when its client sends a request, plus the main thread. Each thread has its own stack, and the **VSZ** grew by about 8 MiB for each one, the default stack of a new thread, which follows `ulimit -s` (8192 KiB unless changed). Only the pages a thread touches count in **RSS**, which grew by a few MiB. The kernel's scheduler now has 201 threads to manage for this one program, all of them asleep.

nginx now:

```console runnable
$ ps -o pid,nlwp,vsz,rss,args --ppid "$(cat /run/nginx.pid)"
    PID NLWP    VSZ   RSS COMMAND
   1201    1  12844  3600 nginx: worker process
   1202    1  12844  3560 nginx: worker process

$ sudo ss -Htnp state established '( sport = :80 )' | grep -o 'pid=[0-9]*' | sort | uniq -c
    117 pid=1201
     83 pid=1202
```
<!-- capture: still NLWP 1 for each worker, VSZ unchanged, RSS up by tens to a few hundred KiB; the split between the workers varies and adds up to 200 -->

- The same workers, **one thread each**, the same **VSZ**: nginx made room for its connections when the worker started (`worker_connections`, 1024 per worker here). The **RSS** grew by a little, the small structures of 200 connections.
- **`ss -p`** adds the process that holds each socket, `users:(("nginx",pid=1201,fd=12))`, and needs `sudo` to see another user's processes. **`grep -o 'pid=[0-9]*'`** keeps the PID, and **`sort | uniq -c`** counts the connections per worker. The kernel handed each new connection to one of the workers waiting on port 80, so the split varies; both hold a hundred or so in their one thread.

The two servers hold the same 200 idle clients: one with 201 threads, the other with no thread more than it had.

Stop the script and the Python server; their connections close with them:

```console runnable
$ pkill -f '[h]old.py'; pkill -f '^python3 -m [h]ttp.server 8099'; i=0; while [ "$(ss -Htn state established '( sport = :8099 or sport = :80 )' | wc -l)" -gt 0 ] && [ $i -lt 20 ]; do i=$((i+1)); sleep 0.25; done; ss -Htn state established '( sport = :8099 or sport = :80 )' | wc -l
0
```

`pkill -f` signals every process whose command line matches. The brackets in `[h]old.py` match the text `hold.py` but not themselves, so a `pkill` run from a script never matches the script's own command line.

### The idle client as an attack

Python's server would keep those 200 threads for as long as the clients liked: a client that connects and sends nothing costs it a thread for ever. That is the **Slowloris** attack, and a few hundred connections from one laptop are enough to fill a thread-per-connection server. nginx closes such a connection after `client_header_timeout`, which is why `hold.py` had to reopen its connections to port 80 every 30 seconds. A timer costs nginx nothing while it waits; [[connections-and-limits]] sets these timeouts, and [[rate-and-connection-limits]] limits how many connections one client may open.

## What nginx is today

nginx.org describes it as "an HTTP web server, reverse proxy, content cache, load balancer, TCP/UDP proxy server, and mail proxy server" ([nginx.org](https://nginx.org/en/)). The same event loop serves every one of those jobs, and the course takes them in turn:

| Job | Where the course covers it |
| --- | --- |
| Web server: files from disk | [[serving-static-content]], [[servers-and-locations]] |
| Reverse proxy in front of applications | [[reverse-proxy-basics]], [[fastcgi-uwsgi-and-scgi]], [[grpc-and-http2-backends]] |
| Load balancer | [[upstreams-and-load-balancing]], [[health-failover-and-affinity]] |
| Content cache | [[proxy-caching]], [[caching-in-depth]] |
| TLS terminator | [[tls-in-nginx]], [[certificates-and-acme]] |
| TCP/UDP proxy and mail proxy | [[stream-tcp-and-udp]] |

The lab runs nginx 1.31.8, the current mainline release, from nginx.org's own packages, and serves the page every fresh nginx serves:

```console runnable
$ nginx -v; curl -sS -m 10 http://localhost/ | grep -o '<title>.*</title>'
nginx version: nginx/1.31.8
<title>Welcome to nginx!</title>
```

- **`nginx -v`** prints the version, to standard error.
- **`curl -sS -m 10 http://localhost/`** asks the default server for `/`: `-s` hides the progress meter, `-S` still shows errors, `-m 10` gives up after 10 seconds. **`grep -o`** keeps the page's title.

"Welcome to nginx!" is `/usr/share/nginx/html/index.html`, the test page of a server nobody has configured yet. So many servers show it that nginx.org has a page for people who see it when they meant to open Facebook or their bank: [Welcome to nginx!](https://nginx.org/en/docs/welcome_nginx_facebook.html) explains that the page belongs to whatever server answered, not to nginx's makers, and that seeing it in place of a well-known site points to the DNS settings, the router, the `hosts` file or malware on the visitor's side.

The course is built on nginx's own documentation, [nginx.org/en/docs](https://nginx.org/en/docs/): an Introduction of guides (installing, the Beginner's Guide, controlling nginx, how nginx processes a request, load balancing, HTTPS, njs), How-To pages, the Development guide, and the Modules reference, a page for every core, HTTP, mail and stream module with the syntax, default, context and version of each directive. Every directive this course teaches is checked against its page there.

If you took the Linux course, its *Web servers and proxies* module served a first site with Ubuntu's nginx 1.28; this course starts from nginx.org's packages and goes underneath: the next three lessons take the processes, the reload and a worker's loop apart.

```mistakes
- **Reading C10K as a request rate.** It is about connections held open at the same time, most of them idle or slow.
- **Thinking a faster CPU fixes a thread-per-connection server.** It runs out of memory and scheduler time while its threads sleep.
- **Assuming Apache's event MPM frees the thread for every slow client.** Proxied and filtered responses still hold a worker thread until they are sent.
- **Counting idle connections as free on any server.** They cost nginx little, but each one still holds a file descriptor and a slot in `worker_connections`.
```

## Practice

```quiz
id: c10k-what
question: What does the "10K" in the C10K problem count?
options:
  - Requests per second
  - text: Connections open at the same time
    correct: true
    why: Most of them idle or slow at any moment, which is what a thread-per-connection server cannot afford.
  - Bytes per connection
  - Virtual hosts on one server
explain: Kegel's page asks for "ten thousand clients simultaneously".
```

```quiz
id: c10k-threads
question: Python's threaded server holds 200 idle connections. Why does its VSZ grow by about 1.6 GB while its RSS grows by a few MiB?
options:
  - It caches the files it serves
  - text: Each of its 200 new threads reserves a stack of about 8 MiB, of which it touches only a few pages
    correct: true
  - The connections' buffers are 8 MiB each
  - VSZ counts the other processes too
explain: VSZ is the address space mapped; RSS is what is in RAM.
```

```quiz
id: c10k-event
question: Which work still holds a thread in Apache httpd's event MPM?
options:
  - An idle keep-alive connection
  - text: Sending a proxied response to a slow client
    correct: true
    why: The MPM "can't predict the end of the response", so a worker thread finishes the job.
  - Accepting a new connection
  - Nothing; event works as nginx does
explain: Idle keep-alive sockets go to the listener thread; proxied and filtered responses do not.
```

```quiz
id: c10k-kegel
question: Which of Kegel's strategies does nginx use on Linux?
options:
  - One client per thread, with blocking I/O
  - text: Many clients per thread, with nonblocking I/O and readiness change notification (edge-triggered epoll)
    correct: true
  - Many clients per thread, with asynchronous I/O for every socket
  - Server code in the kernel
explain: A few single-threaded workers, each asking epoll which of its sockets changed state.
```

```task
id: c10k-hold
title: Two servers, the same 200 clients
goal: |
  Run Python's threaded server on `127.0.0.1:8099` for two minutes (`timeout 120`), then hold 200 idle connections to it and 200 to nginx on port 80 with `~/lab/hold.py`, the nginx ones reopened every 30 seconds. Check while they are open: the Python server has a thread for each connection, nginx holds 200 connections and its workers still have one thread each.
setup: |
  mkdir -p /home/learner/lab
  cat > /home/learner/lab/hold.py <<'EOF'
  import socket, sys, time

  port, count, seconds = int(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3])
  every = int(sys.argv[4]) if len(sys.argv) > 4 else seconds
  end = time.time() + seconds
  conns = []
  while time.time() < end:
      fresh = [socket.create_connection(("127.0.0.1", port)) for _ in range(count)]
      for c in conns:
          c.close()
      conns = fresh
      print(f"{count} connections open to port {port}", flush=True)
      time.sleep(max(0, min(every, end - time.time())))
  EOF
hints:
  - "`(timeout 120 python3 -m http.server 8099 --bind 127.0.0.1 --directory ~/lab > ~/lab/threaded.log 2>&1 &)`, and wait until `curl -sS -m 10 http://127.0.0.1:8099/` answers."
  - "`python3 ~/lab/hold.py 8099 200 120` and `python3 ~/lab/hold.py 80 200 120 30`, each in the background."
  - "The script stops after two minutes: if a check fails late, start the servers and the script again."
checks:
  - name: The Python server has a thread per connection
    run: |
      p=$(pgrep -f '^python3 -m [h]ttp.server 8099' | head -n 1)
      n=$(ps -o nlwp= -p "${p:-0}" 2>/dev/null | tr -d ' ')
      [ "${n:-0}" -ge 200 ] && echo "200 or more threads" || echo "the server on 8099 has ${n:-no} threads"
    expect: 200 or more threads
    within: 30
  - name: nginx holds 200 connections
    run: |
      n=$(ss -Htn state established '( sport = :80 )' | wc -l)
      [ "$n" -ge 200 ] && echo "200 or more" || echo "nginx holds $n connections"
    expect: 200 or more
    within: 30
  - name: Each nginx worker still has one thread
    run: ps --ppid "$(cat /run/nginx.pid)" -o nlwp= | tr -d ' ' | sort -u
    expect: "1"
solution: |
  (timeout 120 python3 -m http.server 8099 --bind 127.0.0.1 --directory ~/lab > ~/lab/threaded.log 2>&1 &)
  i=0; until curl -sS -m 10 -o /dev/null http://127.0.0.1:8099/ 2>/dev/null || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.5; done
  (python3 ~/lab/hold.py 8099 200 120 > ~/lab/hold-8099.log 2>&1 &)
  (python3 ~/lab/hold.py 80 200 120 30 > ~/lab/hold-80.log 2>&1 &)
```
