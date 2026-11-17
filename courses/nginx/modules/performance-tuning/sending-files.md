---
id: sending-files
title: "Sending files"
summary: "A static response is a file on its way from the disk to a socket, and nginx has a directive for nearly every step. On a private nginx-debug, bound each sendfile call with sendfile_max_chunk, see tcp_nopush cork the header and the file together, resize the read buffers with output_buffers, turn sendfile off for large files with directio, move the reads into a thread pool of your own with aio threads and watch other thread IDs appear in the log, and read the open file cache's counters; then measure the cache on the system nginx against the noise, and place postpone_output, send_lowat, read_ahead, aio_write, worker_aio_requests, subrequest_output_buffer_size and kernel TLS."
minutes: 40
objectives:
  - "Bound each `sendfile()` call with `sendfile_max_chunk` and read the calls in the debug log"
  - "Say what `tcp_nopush` and `tcp_nodelay` do and when nginx applies each"
  - "Size `output_buffers` and see it in the reads nginx makes with `sendfile off`, and know `postpone_output`, `send_lowat` and `read_ahead`"
  - "Use `directio` and `directio_alignment` for large files, and say what it costs"
  - "Define a `thread_pool`, move reads into it with `aio threads`, and see the pool's threads in `ps` and the error log; know `aio on`, `aio_write` and `worker_aio_requests`"
  - "Say when thread pools help (data larger than memory, slow disks) and when they do not (the page cache)"
  - "Read the open file cache's counters, and measure the cache against the spread between runs"
  - "Name what kernel TLS needs, and `subrequest_output_buffer_size`"
sources:
  - title: "nginx: ngx_http_core_module (sendfile_max_chunk, tcp_nopush, tcp_nodelay, output_buffers, postpone_output, send_lowat, read_ahead, directio, directio_alignment, aio, aio_write, subrequest_output_buffer_size, open_file_cache)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html
  - title: "nginx: Core functionality (thread_pool, worker_aio_requests)"
    url: https://nginx.org/en/docs/ngx_core_module.html#thread_pool
  - title: "nginx source: ngx_linux_sendfile_chain.c (sendfile and tcp_nopush debug lines)"
    url: https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_linux_sendfile_chain.c
  - title: "nginx source: ngx_files.c (thread read, pread)"
    url: https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_files.c
  - title: "nginx source: ngx_files.h (O_DIRECT, posix_fadvise)"
    url: https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_files.h
  - title: "nginx source: ngx_open_file_cache.c (the cache's debug lines)"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_open_file_cache.c
  - title: "F5 NGINX blog: Thread Pools in NGINX Boost Performance 9x!"
    url: https://www.f5.com/company/blog/nginx/thread-pools-boost-performance-9x
  - title: "F5 NGINX blog: Improving NGINX Performance with Kernel TLS and SSL_sendfile()"
    url: https://www.f5.com/company/blog/nginx/improving-nginx-performance-with-kernel-tls
---

## The way out of a file

[[serving-static-content]] compared `sendfile on` with `off` and showed the open file cache keeping descriptors. This lesson tunes each step a static response takes: open the file, read it (or hand it to `sendfile()`), and push it into the socket, while the worker keeps serving everyone else.

A private `nginx-debug` shows each step in its debug log, as in [[serving-static-content]], on port 8095 with its files under `~/lab/send`:

```console runnable
$ mkdir -p ~/lab/send/logs ~/lab/send/temp ~/lab/send/site; head -c 8388608 /dev/urandom > ~/lab/send/site/8m.bin; head -c 1048576 /dev/urandom > ~/lab/send/site/1m.bin; ls -l ~/lab/send/site
total 9216
-rw-r--r-- 1 learner learner 1048576 Nov 17 12:00 1m.bin
-rw-r--r-- 1 learner learner 8388608 Nov 17 12:00 8m.bin
```

```sh runnable
tee ~/lab/send/nginx.conf > /dev/null <<'EOF'
thread_pool  disk threads=4;
worker_processes  1;
pid        logs/nginx.pid;
error_log  logs/error.log debug;

events {
    worker_connections  64;
}

http {
    include       /etc/nginx/mime.types;
    default_type  application/octet-stream;
    access_log    logs/access.log;

    client_body_temp_path  temp/client_body;
    proxy_temp_path        temp/proxy;
    fastcgi_temp_path      temp/fastcgi;
    uwsgi_temp_path        temp/uwsgi;
    scgi_temp_path         temp/scgi;

    server {
        listen    127.0.0.1:8095;
        root      /home/learner/lab/send/site;
        sendfile  on;

        location /chunk512/ {
            alias /home/learner/lab/send/site/;
            sendfile_max_chunk 512k;
        }

        location /nopush/ {
            alias /home/learner/lab/send/site/;
            tcp_nopush on;
        }

        location /buffers/ {
            alias /home/learner/lab/send/site/;
            sendfile off;
            output_buffers 1 128k;
        }

        location /direct/ {
            alias /home/learner/lab/send/site/;
            directio 4m;
        }

        location /threads/ {
            alias /home/learner/lab/send/site/;
            sendfile off;
            aio threads=disk;
        }

        location /cache/ {
            alias /home/learner/lab/send/site/;
            open_file_cache max=100 inactive=60s;
            open_file_cache_errors on;
        }
    }
}
EOF
```

- **`thread_pool disk threads=4;`**, in the main context: a pool of four threads named `disk`, used below.
- **`error_log logs/error.log debug`**: the debug level, which only `nginx-debug` honours.
- **`sendfile on`** for the whole server; each location changes one thing.

```console runnable
$ nginx-debug -p ~/lab/send -c nginx.conf -e logs/error.log; i=0; until curl -sS -m 10 -o /dev/null http://127.0.0.1:8095/1m.bin 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ps -o pid,nlwp,args -u learner | grep '[n]ginx'
   3001    1 nginx: master process nginx-debug -p /home/learner/lab/send -c nginx.conf -e logs/error.log
   3002    5 nginx: worker process
```
<!-- capture: the master with 1 thread and the worker with 5 (its loop plus the pool's four) -->

**`NLWP`** is the number of threads. The worker has five: its own, which runs the event loop, and the `disk` pool's four, which nginx starts with every worker whether or not a request uses them.

## sendfile_max_chunk

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`sendfile_max_chunk`](https://nginx.org/en/docs/http/ngx_http_core_module.html#sendfile_max_chunk) | `sendfile_max_chunk size;` | `sendfile_max_chunk 2m;` | `http`, `server`, `location` |

"Limits the amount of data that can be transferred in a single `sendfile()` call. Without the limit, one fast connection may seize the worker process entirely." Before 1.21.4 there was no limit by default. Each call is logged as `sendfile: @OFFSET SIZE`, the size asked for:

```console runnable
$ for u in /8m.bin /chunk512/8m.bin; do : > ~/lab/send/logs/error.log; curl -sS -m 10 -o /dev/null -w "$u %{size_download} bytes, " http://127.0.0.1:8095$u; grep -o 'sendfile: @[0-9]* [0-9]*$' ~/lab/send/logs/error.log | awk '{n++; if ($3 > max) max = $3} END {print n " calls, largest " max}'; done
/8m.bin 8388608 bytes, 9 calls, largest 2097152
/chunk512/8m.bin 8388608 bytes, 21 calls, largest 524288
```
<!-- capture: the largest request is 2097152 by default and 524288 with 512k; the number of calls depends on the socket buffer -->

- **`: > file`** empties the log in place before each request.
- The **`grep -o`** pattern keeps the request lines (`sendfile: @0 2097152`) and not the result lines (`sendfile: 2097152 of 2097152 @0`), and **`awk`** counts them and keeps the largest size.

On loopback a call often sends less than it asks for, since the socket buffer fills, and nginx calls again when the socket is writable. What the limit guarantees is that no single call sends more than the chunk, so that between calls the worker can serve its other connections. A lower value is fairer to those and costs more system calls; the default suits most servers.

## tcp_nopush and tcp_nodelay

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`tcp_nopush`](https://nginx.org/en/docs/http/ngx_http_core_module.html#tcp_nopush) | `tcp_nopush on \| off;` | `tcp_nopush off;` | `http`, `server`, `location` |
| [`tcp_nodelay`](https://nginx.org/en/docs/http/ngx_http_core_module.html#tcp_nodelay) | `tcp_nodelay on \| off;` | `tcp_nodelay on;` | `http`, `server`, `location` |

`tcp_nopush` "Enables or disables the use of the `TCP_NOPUSH` socket option on FreeBSD or the `TCP_CORK` socket option on Linux. The options are enabled only when sendfile is used. Enabling the option allows sending the response header and the beginning of a file in one packet, on Linux and FreeBSD 4.*; sending a file in full packets." A corked socket holds partial packets until they are full or the cork is removed. Without it, the response header, written first, can leave as a small packet of its own.

```console runnable
$ for u in /1m.bin /nopush/1m.bin; do : > ~/lab/send/logs/error.log; curl -sS -m 10 -o /dev/null http://127.0.0.1:8095$u; echo "$u: $(grep -c '\*[0-9]* tcp_nopush$' ~/lab/send/logs/error.log) tcp_nopush"; done
/1m.bin: 0 tcp_nopush
/nopush/1m.bin: 1 tcp_nopush
```
<!-- capture: 0 lines without the directive, 1 with it -->

`ngx_linux_sendfile_chain()` sets the cork, and logs `tcp_nopush`, when a response has a header to send and a file to follow; when the response is done and the connection goes into keep-alive, nginx removes it, so the last partial packet goes out at once.

`tcp_nodelay` is the opposite option, `TCP_NODELAY`, which turns off Nagle's algorithm so that small writes leave without waiting for earlier ones to be acknowledged. "The option is enabled when a connection is transitioned into the keep-alive state. Additionally, it is enabled on SSL connections, for unbuffered proxying, and for WebSocket proxying." It is on by default, and on Linux the two work together: cork while the header and file go out, then nodelay for the rest. Both are cheap; `sendfile on; tcp_nopush on;` is the usual pair for static files, and turning `tcp_nodelay` off is almost never right.

## output_buffers, postpone_output, send_lowat, read_ahead

When nginx cannot use `sendfile`, it reads the file into its own buffers and writes them to the socket ([[serving-static-content]] counted 32 reads of 32 KiB for a mebibyte):

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`output_buffers`](https://nginx.org/en/docs/http/ngx_http_core_module.html#output_buffers) | `output_buffers number size;` | `output_buffers 2 32k;` | `http`, `server`, `location` |
| [`postpone_output`](https://nginx.org/en/docs/http/ngx_http_core_module.html#postpone_output) | `postpone_output size;` | `postpone_output 1460;` | `http`, `server`, `location` |
| [`send_lowat`](https://nginx.org/en/docs/http/ngx_http_core_module.html#send_lowat) | `send_lowat size;` | `send_lowat 0;` | `http`, `server`, `location` |
| [`read_ahead`](https://nginx.org/en/docs/http/ngx_http_core_module.html#read_ahead) | `read_ahead size;` | `read_ahead 0;` | `http`, `server`, `location` |

`output_buffers` "Sets the number and size of the buffers used for reading a response from a disk." Before 1.9.5 the default was `1 32k`. One buffer of 128 KiB:

```console runnable
$ : > ~/lab/send/logs/error.log; curl -sS -m 10 -o /dev/null http://127.0.0.1:8095/buffers/1m.bin; grep -o '\*[0-9]* read: [0-9]*, [0-9A-F]*, [0-9]*' ~/lab/send/logs/error.log | awk '{print $NF}' | sort | uniq -c
      8 131072
```
<!-- capture: 8 reads of 131072 bytes -->

- The `read:` lines give the descriptor, the buffer's address and the size asked for (and then the offset, cut here); **`awk '{print $NF}'`** keeps the size.

Eight reads instead of thirty-two. Larger buffers mean fewer system calls per response and more memory per response in progress: with 10,000 responses being read at once, `2 32k` is up to 640 MB. Where `sendfile` works, these buffers are not used at all; they matter for gzip on the fly, SSI, HTTPS without kernel TLS, and `directio`.

The other three are smaller levers:

- `postpone_output`: "If possible, the transmission of client data will be postponed until nginx has at least size bytes of data to send. The zero value disables postponing data transmission." 1,460 bytes is one Ethernet packet's payload; nginx collects small pieces of output, such as the parts of an SSI page, into fuller packets.
- `send_lowat`: asks the kernel to report a socket writable only when that much space is free, through kqueue's `NOTE_LOWAT` or `SO_SNDLOWAT`. "This directive is ignored on Linux, Solaris, and Windows."
- `read_ahead`: "Sets the amount of pre-reading for the kernel when working with file. On Linux, the `posix_fadvise(0, 0, 0, POSIX_FADV_SEQUENTIAL)` system call is used, and so the size parameter is ignored." Any non-zero value tells Linux the file will be read in order, so it reads ahead more.

## directio

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`directio`](https://nginx.org/en/docs/http/ngx_http_core_module.html#directio) | `directio size \| off;` | `directio off;` | `http`, `server`, `location` |
| [`directio_alignment`](https://nginx.org/en/docs/http/ngx_http_core_module.html#directio_alignment) | `directio_alignment size;` | `directio_alignment 512;` | `http`, `server`, `location` |

`directio` "Enables the use of the `O_DIRECT` flag (FreeBSD, Linux), the `F_NOCACHE` flag (macOS), or the `directio()` function (Solaris), when reading files that are larger than or equal to the specified size. The directive automatically disables (0.7.15) the use of sendfile for a given request." Direct I/O reads from the disk into nginx's buffer without going through the page cache. `directio_alignment`: "In most cases, a 512-byte alignment is enough. However, when using XFS under Linux, it needs to be increased to 4K."

```console runnable
$ for f in 1m.bin 8m.bin; do : > ~/lab/send/logs/error.log; curl -sS -m 10 -o /dev/null http://127.0.0.1:8095/direct/$f; echo "$f: $(grep -c '\*[0-9]* sendfile: @' ~/lab/send/logs/error.log) sendfile, $(grep -c '\*[0-9]* read: ' ~/lab/send/logs/error.log) read, $(grep -c 'O_DIRECT' ~/lab/send/logs/error.log) O_DIRECT errors"; done
1m.bin: 1 sendfile, 0 read, 0 O_DIRECT errors
8m.bin: 0 sendfile, 256 read, 0 O_DIRECT errors
```
<!-- capture: the small file with sendfile and no reads, the large one with reads of 32 KiB and no sendfile; if the file system refuses O_DIRECT, nginx logs fcntl(O_DIRECT) ... failed and sends the large file with sendfile, and the text must say so -->

Under 4 MiB, `sendfile` as before. At 8 MiB, no `sendfile` and 256 reads of 32 KiB, `output_buffers`' default. nginx turns `O_DIRECT` on with `fcntl()`; a file system that refuses it gets an `alert`, `fcntl(O_DIRECT) "..." failed`, and the request goes on without it.

Why bypass the page cache? A server whose large files are each read once, video for example, would push its small, popular files out of memory with them; direct I/O keeps the big ones out. The price is that every read of a large file goes to the disk, and the worker waits for it, unless the reads are asynchronous, which is the next section.

## Thread pools and aio

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`thread_pool`](https://nginx.org/en/docs/ngx_core_module.html#thread_pool) | `thread_pool name threads=number [max_queue=number];` | `thread_pool default threads=32 max_queue=65536;` | `main` |
| [`aio`](https://nginx.org/en/docs/http/ngx_http_core_module.html#aio) | `aio on \| off \| threads[=pool];` | `aio off;` | `http`, `server`, `location` |
| [`aio_write`](https://nginx.org/en/docs/http/ngx_http_core_module.html#aio_write) | `aio_write on \| off;` | `aio_write off;` | `http`, `server`, `location` |
| [`worker_aio_requests`](https://nginx.org/en/docs/ngx_core_module.html#worker_aio_requests) | `worker_aio_requests number;` | `worker_aio_requests 32;` | `events` |

A worker that reads a file not in the page cache waits for the disk, and while it waits, none of its other connections move. `thread_pool` (1.7.11) "Defines the name and parameters of a thread pool used for multi-threaded reading and sending of files without blocking worker processes." **`threads=`** is the number of threads; when all are busy, a task waits in a queue of up to **`max_queue`** tasks, and "When the queue overflows, the task is completed with an error." The `default` pool exists only when something uses it: [[what-nginx-is]] saw `aio threads` start 32 threads in every worker.

`aio` "Enables or disables the use of asynchronous file I/O (AIO) on FreeBSD and Linux". **`aio threads=disk`** (1.7.11) hands reads to the named pool; a bare **`aio threads`** uses `default`. The pool's name can come from a variable, as in the docs' `aio threads=pool$disk;`, to pick a pool per request, for example one per disk. "Multi-threaded sending of files is only supported on Linux." The older **`aio on`** uses Linux's native asynchronous I/O, which "can be used starting from kernel version 2.6.22. Also, it is necessary to enable directio, or otherwise reading will be blocking"; `worker_aio_requests` (1.1.4) is its limit, the "maximum number of outstanding asynchronous I/O operations for a single worker process" with epoll. `aio_write` (1.9.13): "If aio is enabled, specifies whether it is used for writing files. Currently, this only works when using aio threads and is limited to writing temporary files with data received from proxied servers."

```console runnable
$ : > ~/lab/send/logs/error.log; curl -sS -m 10 -o /dev/null -w '%{size_download} bytes\n' http://127.0.0.1:8095/threads/1m.bin; grep -m 3 -E 'thread read|pread: ' ~/lab/send/logs/error.log | sed 's/^.*\[debug\] //'; grep -oE '\[debug\] [0-9]+#[0-9]+: (\*[0-9]+ )?(thread read|pread)' ~/lab/send/logs/error.log | awk '{print $2}' | sort | uniq -c
1048576 bytes
3002#3002: *7 thread read: 8, 000055D0A64F2030, 32768, 0
3002#3004: thread read handler
3002#3004: pread: 32768 (err: 0) of 32768 @0
     64 3002#3002:
     22 3002#3003:
     20 3002#3004:
     22 3002#3005:
```
<!-- capture: the worker's lines with equal PID and TID, the pool's with other TIDs; the counts and how they spread over the pool's threads vary -->

- **`3002#3002: *7 thread read: 8, ..., 32768, 0`**: the worker, its PID and thread ID equal, asks for 32,768 bytes at offset 0 of descriptor 8, and goes back to its event loop.
- **`3002#3004: thread read handler`** and **`pread: 32768 (err: 0) of 32768 @0`**: one of the pool's threads, a different thread ID, does the `pread()` and reports how much it read. When it finishes, the worker's loop picks up the result and sends it. This is the case [[logging]] meant when it said the two numbers differ.
- The count gives the lines per thread: the worker's own, and the pool's, spread over its threads by whichever was free.

With `sendfile on` and `aio threads`, nginx on Linux can run the `sendfile()` calls themselves in the pool; the debug log then says `linux sendfile thread`. With `aio threads`, `sendfile on` and `directio` together, files at or above the `directio` size are read with direct I/O in the pool and smaller ones go out with `sendfile`, which is what the task below sets up.

### When they help

nginx's announcement of thread pools measured nine times the throughput (vendor numbers): 4 MB files, 256 GB of them on hard disks, on a machine with 48 GB of memory, so most requests missed the page cache ([Thread Pools in NGINX Boost Performance 9x!](https://www.f5.com/company/blog/nginx/thread-pools-boost-performance-9x)). The same post: when the data fits in memory, "NGINX already works in the most optimal way without using thread pools"; each hand-off to a thread is a little extra work for nothing.

On this node every file you create is in the page cache, and emptying it is a kernel setting this course does not touch, so a benchmark here can only show the cost, not the gain. Measure on the real machine with the real data: if the files in use are larger than its memory, or the disks are slow or remote, and the workers spend time in disk waits, give large files `aio threads` and often `directio` together. Otherwise leave `sendfile` alone.

## The open file cache's counters

[[serving-static-content]] showed `open_file_cache` keeping descriptors. The debug log counts its use:

```console runnable
$ : > ~/lab/send/logs/error.log; for i in 1 2 3; do curl -sS -m 10 -o /dev/null http://127.0.0.1:8095/cache/1m.bin; done; for i in 1 2; do curl -sS -m 10 -o /dev/null -w '%{http_code} ' http://127.0.0.1:8095/cache/none.bin; done; echo; grep -o 'cached open file: .*' ~/lab/send/logs/error.log
404 404
cached open file: /home/learner/lab/send/site/1m.bin, fd:8, c:0, e:0, u:2
cached open file: /home/learner/lab/send/site/1m.bin, fd:8, c:0, e:0, u:3
cached open file: /home/learner/lab/send/site/none.bin, fd:-1, c:0, e:2, u:2
```
<!-- capture: no line for the first request of each file, then u counting up; e:2 and fd:-1 for the missing file; fd and c may differ -->

`cached open file` is logged when a lookup finds a valid entry (`ngx_open_cached_file()` in `ngx_open_file_cache.c`): the file's name, **`fd`**, the descriptor it keeps (-1 for a cached error), **`c`**, the requests using the entry right now, **`e`**, the cached error number (2 is `ENOENT`, "No such file or directory", kept because of `open_file_cache_errors on`), and **`u`**, the uses so far. The first request of each file is the miss that created the entry. Other lines in the same file tell the rest of an entry's life: `retest open file` when `open_file_cache_valid` has passed and nginx checks the file again, `expire cached open file` and `close cached open file` when it is dropped for `inactive` or to make room.

```console runnable
$ nginx-debug -p ~/lab/send -c nginx.conf -e logs/error.log -s quit; i=0; while [ -e ~/lab/send/logs/nginx.pid ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; ps -u learner -o args | grep -c '[n]ginx'
0
```

### Is it worth it here?

The system nginx, without debugging, one worker, and the same small file with and without the cache:

```console runnable
$ sudo sed -i 's/^worker_processes .*/worker_processes 1;/' /etc/nginx/nginx.conf; mkdir -p ~/lab/site; printf '%01023d\n' 0 > ~/lab/site/1k.txt; wc -c < ~/lab/site/1k.txt
1024
```

```sh runnable
sudo tee /etc/nginx/conf.d/files.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    access_log off;

    location /plain/ {
        alias /home/learner/lab/site/;
    }

    location /cached/ {
        alias /home/learner/lab/site/;
        open_file_cache max=1000 inactive=60s;
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/cached/1k.txt)" = 200 ] && [ "$(ps --ppid "$(cat /run/nginx.pid)" -o args= | grep -c 'worker process')" -eq 1 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for run in 1 2 3; do for u in plain cached; do printf '%-7s' $u; h2load --h1 -n 40000 -c 10 http://static.example.test/$u/1k.txt | grep '^finished'; done; done
plain  finished in 2.61s, 15325.67 req/s, 18.15MB/s
cached finished in 2.44s, 16393.44 req/s, 19.41MB/s
plain  finished in 2.70s, 14814.81 req/s, 17.54MB/s
cached finished in 2.52s, 15873.02 req/s, 18.79MB/s
plain  finished in 2.58s, 15503.88 req/s, 18.36MB/s
cached finished in 2.66s, 15037.59 req/s, 18.50MB/s
```
<!-- capture: three pairs of rates; the cached runs may be a little faster, or not, and the text must not depend on which -->

- The loop alternates the two, three times, so that a slow moment of the node does not land on one side only.

Compare the two sets of rates as the first lesson did. The cache saves an `open()`, an `fstat()` and a `close()` per request. For a 1 KiB file in the page cache those are a modest share of a request's work, beside parsing, the response header and the socket, so the difference, if any shows, is a few per cent and may be inside the spread. That is an honest result: on this node, for this file, the cache does not show a clear gain. It pays where the profile of a busy server shows time in those calls, or where `try_files` makes several lookups per request.

## Kernel TLS and subrequests

`sendfile` cannot send a file over HTTPS when nginx has to encrypt the bytes itself. Kernel TLS (kTLS) moves the encryption into the kernel, so that `SSL_sendfile()` can send from the page cache again. What it needs, from nginx's [kTLS post](https://www.f5.com/company/blog/nginx/improving-nginx-performance-with-kernel-tls): nginx 1.21.4 or later, OpenSSL 3.0 or later built with kTLS support, a Linux kernel with the `tls` module loaded (4.17 or later, 5.2 or later recommended), and `ssl_conf_command Options KTLS;` in the server ([[tls-in-nginx]]). The debug log then shows `BIO_get_ktls_send(): 1` and `SSL_sendfile:` lines. The post measured gains from 8 to 29 per cent in its tests (vendor numbers). Loading a kernel module is a change to the kernel, so this course only names it.

[`subrequest_output_buffer_size`](https://nginx.org/en/docs/http/ngx_http_core_module.html#subrequest_output_buffer_size) (1.13.10, default `4k|8k`, one memory page) "Sets the size of the buffer used for storing the response body of a subrequest." "This directive is applicable only for subrequests with response bodies saved into memory. For example, such subrequests are created by SSI." njs's `r.subrequest()` is another ([[njs-scripting]]). A body larger than the buffer fails the subrequest, so raise it to the largest body you expect there.

```mistakes
- **Turning on `aio threads` everywhere.** When the data fits in the page cache the hand-off costs a little and gains nothing; it pays when reads go to the disk.
- **Expecting a benchmark on a warm machine to show thread pools working.** Every file is cached; measure where the data set is larger than memory.
- **`directio` on small files.** Every read goes to the disk and `sendfile` is off; set the size so that only the large files use it.
- **`tcp_nopush` without `sendfile`.** It is used only when nginx sends with `sendfile`.
- **Turning `tcp_nodelay` off.** Small writes then wait for acknowledgements; it is on by default for good reasons.
- **Large `output_buffers` on a busy server.** They are per response; multiply by the responses in progress.
- **Setting `send_lowat` on Linux.** It is ignored there.
- **Claiming the open file cache made things faster from one run each.** Alternate, repeat, and compare with the spread.
```

## Practice

```quiz
id: sf-chunk
question: What does `sendfile_max_chunk 512k;` change?
options:
  - text: No single sendfile() call sends more than 512 KiB, so the worker can serve other connections between calls
    correct: true
  - Files larger than 512 KiB are not sent with sendfile
  - The socket buffer becomes 512 KiB
  - Responses are split into 512 KiB HTTP chunks
explain: The default has been 2m since 1.21.4; before that one call could send a whole file.
```

```quiz
id: sf-nopush
question: What does `tcp_nopush on;` do on Linux?
options:
  - text: While nginx sends with sendfile, it sets TCP_CORK so the header and the start of the file go out in full packets
    correct: true
  - It disables Nagle's algorithm for every connection
  - It stops nginx from pushing HTTP/2 resources
  - It delays every response by 200 ms
explain: It is used only with sendfile, and the cork is removed when the response ends.
```

```quiz
id: sf-directio
question: "With `directio 4m;`, how is an 8 MiB file sent?"
options:
  - text: Read with O_DIRECT into nginx's output buffers and written to the socket, without sendfile
    correct: true
  - With sendfile, bypassing the page cache
  - In 4 MiB chunks with sendfile
  - From the open file cache
explain: directio disables sendfile for files at or above the size; the reads skip the page cache.
```

```quiz
id: sf-pool
question: When do thread pools (`aio threads`) give the largest gain?
options:
  - text: When the files in use are larger than memory and reads go to slow disks
    correct: true
  - When every file fits in the page cache
  - For small files served with sendfile
  - For proxied responses kept in memory
explain: The blog post's ninefold gain came from 256 GB of files on hard disks with 48 GB of memory; with cached data, nginx is already optimal without them.
```

```quiz
id: sf-tid
question: "Error log lines read `3002#3002: *7 thread read: ...` and `3002#3004: pread: ...`. What does 3004 mean?"
options:
  - text: The thread ID of a thread in the worker's thread pool, which did the read
    correct: true
  - The PID of a second worker
  - The connection number
  - The file descriptor
explain: In pid#tid, the two are equal for the worker's own thread and differ for a pool thread.
```

```quiz
id: sf-cache-e
question: "The debug log shows `cached open file: /srv/x, fd:-1, c:0, e:2, u:5`. What is cached?"
options:
  - text: That the file does not exist (error 2, ENOENT), found five times, thanks to open_file_cache_errors on
    correct: true
  - An open descriptor for /srv/x used five times
  - Two copies of the file
  - A file of five bytes
explain: fd -1 means no descriptor; e is the cached error number.
```

```task
id: sf-media-pool
title: A media location with a pool of its own
goal: |
  The setup put a 6,000,000-byte file at `/home/learner/lab/task-media/media/big.bin`. Make the system nginx serve `http://static.example.test/media/` from `/home/learner/lab/task-media/media/` with:

  - a thread pool named `media` of 4 threads, used for the reads in `/media/` (`aio`);
  - `sendfile` on, `tcp_nopush` on, and no more than 512 KiB per `sendfile()` call;
  - direct I/O for files of 4 MiB and more.

  Put the server in `/etc/nginx/conf.d/media.conf`. Test and reload.
hints:
  - "The pool goes in the main context of nginx.conf: `sudo sed -i '1i thread_pool media threads=4;' /etc/nginx/nginx.conf`"
  - "In the location: `sendfile on; tcp_nopush on; sendfile_max_chunk 512k; directio 4m; aio threads=media;`"
  - "`root /home/learner/lab/task-media;` in the server makes `/media/big.bin` the file `/home/learner/lab/task-media/media/big.bin`."
  - "Each worker then has 5 threads: `ps -o pid,nlwp,args --ppid $(cat /run/nginx.pid)`"
setup: |
  mkdir -p /home/learner/lab/task-media/media
  [ "$(wc -c < /home/learner/lab/task-media/media/big.bin 2>/dev/null)" = 6000000 ] || head -c 6000000 /dev/urandom > /home/learner/lab/task-media/media/big.bin
  sudo rm -f /etc/nginx/conf.d/media.conf /etc/nginx/conf.d/files.conf
  sudo sed -i '/^thread_pool /d' /etc/nginx/nginx.conf
  sudo nginx -t -q && sudo nginx -s reload
checks:
  - name: Every worker runs its loop and the pool's 4 threads
    run: |
      m=$(cat /run/nginx.pid)
      t() { ps --ppid $m -o nlwp= | tr -d ' ' | sort -u | paste -sd ' '; }
      i=0; until { [ "$(ps --ppid $m -o args= | grep -c 'shutting down')" -eq 0 ] && [ "$(t)" = 5 ]; } || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
      echo "threads per worker: $(t)"
    expect: "threads per worker: 5"
    within: 40
  - name: The configuration has the pool and the location's settings
    run: |
      sudo nginx -T 2>/dev/null | awk '{$1=$1}1' | grep -E '^(thread_pool|aio|directio|sendfile_max_chunk|tcp_nopush) ' | sort -u | paste -sd ' '
    expect: "aio threads=media; directio 4m; sendfile_max_chunk 512k; tcp_nopush on; thread_pool media threads=4;"
  - name: The large file is served whole
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code} %{size_download}' http://static.example.test/media/big.bin 2>&1
    expect: "200 6000000"
solution: |
  sudo sed -i '1i thread_pool media threads=4;' /etc/nginx/nginx.conf
  sudo tee /etc/nginx/conf.d/media.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/task-media;

      location /media/ {
          sendfile on;
          tcp_nopush on;
          sendfile_max_chunk 512k;
          directio 4m;
          aio threads=media;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
