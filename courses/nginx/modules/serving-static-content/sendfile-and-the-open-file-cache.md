---
id: sendfile-and-the-open-file-cache
title: sendfile and the open file cache
summary: "How the bytes of a file reach the socket, seen in nginx's debug log: with sendfile off, the worker reads the file into its buffers and writes them out; with sendfile on, the kernel copies the file to the socket and the worker never touches the bytes, and when nginx cannot use it anyway. Then the open file cache, which keeps file descriptors, sizes, times and lookup errors between requests, and its four directives, shown on a one-worker private nginx: a deleted file still served, a descriptor kept only after the second use, a new file still 404."
minutes: 40
objectives:
  - Run a private `nginx-debug` with a debug log, and find the lines that show how a file was sent
  - Tell what `sendfile on` changes from `sendfile off`, and name the cases where nginx does not use it
  - Configure `open_file_cache` with `max` and `inactive`, and say what it stores
  - Show with `/proc` that a cached descriptor stays open, and that a deleted file is served until `open_file_cache_valid` runs out
  - Set `open_file_cache_min_uses` and `open_file_cache_errors`, and predict what each changes
sources:
  - title: "nginx: sendfile"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#sendfile
  - title: "nginx: open_file_cache"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#open_file_cache
  - title: "nginx: open_file_cache_valid"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#open_file_cache_valid
  - title: "nginx: open_file_cache_min_uses"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#open_file_cache_min_uses
  - title: "nginx: open_file_cache_errors"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#open_file_cache_errors
  - title: "NGINX docs: Serving Static Content, Optimizing Performance"
    url: https://docs.nginx.com/nginx/admin-guide/web-server/serving-static-content/
  - title: "nginx: A debugging log"
    url: https://nginx.org/en/docs/debugging_log.html
  - title: "nginx source: src/core/ngx_open_file_cache.c"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_open_file_cache.c
  - title: "nginx source: src/os/unix/ngx_linux_sendfile_chain.c"
    url: https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_linux_sendfile_chain.c
resources:
  - title: "sendfile(2)"
    url: https://man7.org/linux/man-pages/man2/sendfile.2.html
    kind: reference
    note: "The system call: copying between two file descriptors inside the kernel."
---

## A private nginx with a debug log

Both subjects of this lesson happen inside a worker, where an `access_log` line cannot see them. The **debug log** can: nginx.org's packages ship a second binary, `nginx-debug`, built with `--with-debug`, whose error log at level `debug` records every step of every request. [[logging]] and [[troubleshooting]] go through that log; here it is a window. To keep its output small and the system nginx untouched, it runs as a private nginx, the way [[installing-and-running]] set one up, as the learner on 127.0.0.1:8092, with **one worker**, so every request lands in the same process.

```console runnable
$ mkdir -p ~/lab/dbg/logs ~/lab/dbg/temp ~/lab/dbg/site; head -c 1048576 /dev/urandom > ~/lab/dbg/site/big.bin; echo small > ~/lab/dbg/site/small.txt; ls -l ~/lab/dbg/site
total 1028
-rw-r--r-- 1 learner learner 1048576 Nov 16 11:10 big.bin
-rw-r--r-- 1 learner learner       6 Nov 16 11:10 small.txt
```
<!-- capture: the two files and their sizes -->

`head -c 1048576 /dev/urandom` writes one mebibyte of random bytes, a file big enough to take many steps to send.

```sh runnable
tee ~/lab/dbg/nginx.conf > /dev/null <<'EOF'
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
        listen  127.0.0.1:8092;
        root    /home/learner/lab/dbg/site;

        location /on/ {
            alias /home/learner/lab/dbg/site/;
            sendfile on;
        }

        location /off/ {
            alias /home/learner/lab/dbg/site/;
            sendfile off;
        }

        location /cached/ {
            alias /home/learner/lab/dbg/site/;
            sendfile on;
            open_file_cache max=100 inactive=60s;
            open_file_cache_valid 10s;
        }

        location /twice/ {
            alias /home/learner/lab/dbg/site/;
            open_file_cache max=100 inactive=60s;
            open_file_cache_min_uses 2;
        }

        location /neg/ {
            alias /home/learner/lab/dbg/site/;
            open_file_cache max=100 inactive=60s;
            open_file_cache_valid 10s;
            open_file_cache_errors on;
        }
    }
}
EOF
```

The top half is the private configuration of [[installing-and-running]]: a pid file, logs and the five temporary folders under the prefix, `~/lab/dbg`. The one change is **`error_log logs/error.log debug;`**, the lowest level, which only a binary built with debugging honours. The server has five URLs for the same folder, one per setting this lesson tries; nothing in this `http` block sets `sendfile`, so it has its compiled-in default, `off`, wherever a location does not set it.

```console runnable
$ nginx-debug -p ~/lab/dbg -c nginx.conf -e logs/error.log; i=0; until curl -sS -m 10 -o /dev/null http://127.0.0.1:8092/small.txt 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ps -o pid,ppid,args -u learner | grep '[n]ginx'
   2401       1 nginx: master process nginx-debug -p /home/learner/lab/dbg -c nginx.conf -e logs/error.log
   2402    2401 nginx: worker process
```
<!-- capture: the private master and its one worker -->

`nginx-debug` takes the same switches as `nginx`: **`-p`** the prefix, **`-c`** the configuration file under it, **`-e`** the error log for the moments before the configuration is read. It returns once the master is running in the background; the loop waits until the port answers, and `ps -u learner` lists the learner's processes, where `grep '[n]ginx'` finds nginx's and not the `grep` itself.

## sendfile

| Syntax | Default | Context |
| --- | --- | --- |
| `sendfile on \| off;` | `sendfile off;` | `http`, `server`, `location`, `if in location` |

[sendfile](https://nginx.org/en/docs/http/ngx_http_core_module.html#sendfile) "Enables or disables the use of sendfile()". The compiled-in default is `off`, and the stock `nginx.conf` of the system nginx turns it on for all of `http`, on its line 24. The admin guide's description: "By default, NGINX handles file transmission itself and copies the file into the buffer before sending it. Enabling the sendfile directive eliminates the step of copying the data into the buffer and enables direct copying data from one file descriptor to another."

The same file, both ways, with the debug log emptied before each:

```console runnable
$ : > ~/lab/dbg/logs/error.log; curl -sS -m 10 -o /dev/null -w '%{size_download} bytes\n' http://127.0.0.1:8092/off/big.bin; grep -c '\*[0-9]* read: ' ~/lab/dbg/logs/error.log; grep -m 2 -o '\*[0-9]* read: .*' ~/lab/dbg/logs/error.log; grep -c '\*[0-9]* sendfile: @' ~/lab/dbg/logs/error.log
1048576 bytes
32
*2 read: 7, 00005A1F3C9E2010, 32768, 0
*2 read: 7, 00005A1F3C9EA020, 32768, 32768
0
```
<!-- capture: 32 reads of 32768 bytes, their fd and offsets, and no sendfile line -->

**`: > file`** empties a file in place; nginx keeps writing to the same open file, from its new end. **`grep -c`** counts the matching lines and **`grep -m 2 -o`** prints the first two matches only. In `'\*[0-9]* read: '`, `\*[0-9]*` is the connection's number, `*2` here (the waiting loop's request was `*1`), so the pattern matches nginx's read lines and nothing else.

With **`sendfile off`** the worker made **32 reads**, each of **32768** bytes: `read: 7, 00005A1F3C9E2010, 32768, 0` is the file's descriptor (7), the address of the worker's buffer, the number of bytes asked for, and the offset in the file. 32 times 32 KiB is the whole mebibyte, every byte copied from the kernel's page cache into the worker's memory, then written to the socket, copied into the kernel again. The buffers' number and size are `output_buffers`, two of 32 KiB by default ([[performance-tuning]]).

```console runnable
$ : > ~/lab/dbg/logs/error.log; curl -sS -m 10 -o /dev/null -w '%{size_download} bytes\n' http://127.0.0.1:8092/on/big.bin; grep -c '\*[0-9]* read: ' ~/lab/dbg/logs/error.log; grep -o '\*[0-9]* sendfile: @.*' ~/lab/dbg/logs/error.log
1048576 bytes
0
*3 sendfile: @0 1048576
```
<!-- capture: no reads, and the sendfile calls with their offsets and sizes (one or a few, depending on the socket buffer) -->

With **`sendfile on`**, **no reads**: `sendfile: @0 1048576` is one call asking the kernel to send 1,048,576 bytes from offset 0 of the file straight to the socket. The bytes go from the page cache to the network without passing through the worker. When the socket's buffer takes less than that at once, nginx logs another `sendfile: @N` from where it stopped, when the socket is ready again. Each call sends at most `sendfile_max_chunk`, 2 MiB by default since 1.21.4: "Without the limit, one fast connection may seize the worker process entirely."

Two directives work with it, both in [[performance-tuning]]: **`tcp_nopush on`** (the stock file leaves it commented out), which "allows sending the response header and the beginning of a file in one packet", and `aio`, which moves the disk reads that can block a worker into a thread pool.

### When nginx does not use sendfile

`sendfile on` is a permission, not a promise. nginx sends the bytes itself, through its buffers, whenever something has to see or change them:

| Case | Why | Where |
| --- | --- | --- |
| A filter that changes the body: gzip compressing on the fly, `sub_filter`, SSI, charset conversion | They need the bytes in memory | [[compression-and-response-filters]] |
| HTTPS | The bytes must be encrypted first, unless the kernel does it: kernel TLS, with `SSL_sendfile()` since 1.21.4 and OpenSSL 3.0 | [[tls-in-nginx]], [[performance-tuning]] |
| `directio` for files above a size | Direct I/O bypasses the page cache that sendfile reads from | [[performance-tuning]] |
| A response made in memory, such as `empty_gif` or `return` | There is no file | This module, [[rewrites-and-redirects]] |

So on a plain HTTP site of static files, `sendfile on` is the right choice and nginx.org's own configuration makes it.

## The open file cache

Every request for a static file costs the worker system calls before any byte moves: `open()` the file, `fstat()` it for its size, time and type, and `close()` it at the end; `try_files` and `index` add a check for each name they try. The open file cache keeps the answers.

| Directive | Default | What it sets |
| --- | --- | --- |
| `open_file_cache off;` or `open_file_cache max=N [inactive=time];` | `off` | The cache: at most `N` entries, the least recently used dropped first when it is full; an entry unused for `inactive` (default 60 s) dropped |
| `open_file_cache_valid time;` | `60s` | How long an entry is trusted before nginx checks the file again |
| `open_file_cache_min_uses number;` | `1` | How many uses within `inactive` before a file's descriptor stays open |
| `open_file_cache_errors on \| off;` | `off` | Whether lookup errors, such as "file not found", are cached too |

All four go in `http`, `server` and `location`. [open_file_cache](https://nginx.org/en/docs/http/ngx_http_core_module.html#open_file_cache) "Configures a cache that can store: open file descriptors, their sizes and modification times; information on existence of directories; file lookup errors, such as file not found, no read permission, and so on." Each worker has its own; that is why this nginx has one.

### A descriptor that stays open

```console runnable
$ w=$(pgrep -P "$(cat ~/lab/dbg/logs/nginx.pid)"); for u in /on/big.bin /cached/big.bin; do curl -sS -m 10 -o /dev/null http://127.0.0.1:8092$u; echo "after $u: $(readlink /proc/$w/fd/* | grep dbg/site || echo nothing open)"; done
after /on/big.bin: nothing open
after /cached/big.bin: /home/learner/lab/dbg/site/big.bin
```
<!-- capture: no descriptor after the uncached request, the file's descriptor after the cached one -->

**`pgrep -P`** finds the children of the master whose PID the pid file holds: the one worker. **`/proc/$w/fd/`** has one entry per descriptor the worker holds open, and **`readlink`** prints what each points to; the worker is the learner's, so no `sudo` is needed. After the request through `/on/`, the worker had closed the file. After the one through `/cached/`, it still holds it: the next request for that file needs no `open()` and no `fstat()`.

### A deleted file, still served

```console runnable
$ echo 'version one' > ~/lab/dbg/site/page.txt; curl -sS -m 10 http://127.0.0.1:8092/cached/page.txt; rm ~/lab/dbg/site/page.txt; curl -sS -m 10 -w '%{http_code}\n' http://127.0.0.1:8092/cached/page.txt; readlink /proc/$w/fd/* | grep page; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8092/on/page.txt
version one
version one
200
/home/learner/lab/dbg/site/page.txt (deleted)
404
```
<!-- capture: the deleted file served with 200 through /cached/, its descriptor marked (deleted), and 404 through /on/ -->

The file is gone, and `/cached/` still serves it, with 200. The worker's descriptor keeps the file's data alive on disk, and `readlink` shows it as **`(deleted)`**: a name no longer in any folder, bytes still on the disk, and their space not freed until the descriptor closes. `/on/`, without the cache, looked and found nothing. "Sets a time after which open_file_cache elements should be validated": for up to `open_file_cache_valid`, 10 seconds here, nginx does not look at the disk at all.

```console runnable
$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://127.0.0.1:8092/cached/page.txt)" = 404 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 0.5; done; echo "404 after about $((i / 2)) s"; readlink /proc/$w/fd/* | grep -c page
404 after about 9 s
0
```
<!-- capture: a 404 within about 10 s, and the descriptor closed -->

Once the entry was older than 10 seconds, the next request checked the file, found it gone, closed the descriptor and answered 404. The same window applies to a file **replaced** by a new one under the same name, as a deploy does with `mv`: until the entry is checked, the old version is served. And it applies per worker, so on a server with several, different workers can answer with different versions for a few seconds. Keep `open_file_cache_valid` short where files change, or reload nginx after a deploy, which starts new workers with empty caches.

### open_file_cache_min_uses

```console runnable
$ for n in 1 2 3; do curl -sS -m 10 -o /dev/null http://127.0.0.1:8092/twice/small.txt; echo "after request $n: $(readlink /proc/$w/fd/* | grep -c small.txt) open"; done
after request 1: 0 open
after request 2: 1 open
after request 3: 1 open
```
<!-- capture: no descriptor after the first request, one after the second -->

[open_file_cache_min_uses](https://nginx.org/en/docs/http/ngx_http_core_module.html#open_file_cache_min_uses) "Sets the minimum number of file accesses during the period configured by the inactive parameter of the open_file_cache directive, required for a file descriptor to remain open in the cache." With `2`, the first request remembered the file but closed its descriptor; the second kept it open. A site with many files each asked for once, such as a large archive, keeps descriptors only for the ones that come back.

`inactive` works the other way: an entry not used for that long is dropped, and its descriptor closed. nginx drops such entries as it goes, one or two at the end of each request that used the cache, so on an idle server they can stay a little longer than `inactive`.

### open_file_cache_errors

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8092/neg/late.txt; echo 'here now' > ~/lab/dbg/site/late.txt; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8092/neg/late.txt; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8092/on/late.txt; i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://127.0.0.1:8092/neg/late.txt)" = 200 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 0.5; done; echo "200 after about $((i / 2)) s"
404
404
200
200 after about 9 s
```
<!-- capture: 404 twice through /neg/ while /on/ already sees the file, then 200 within about 10 s -->

With **`open_file_cache_errors on`**, the first 404 was cached as well: the file was created, `/on/` served it at once, and `/neg/` went on answering 404 from the cache until the entry was 10 seconds old. Caching errors saves the system calls for files that are asked for and never there, such as `favicon.ico` on a site without one, or the names `try_files` tries before its fallback; the price is that a new file appears late.

The docs' example is a reasonable start for a busy static site, beside a reload after each deploy:

```nginx
open_file_cache          max=1000 inactive=20s;
open_file_cache_valid    30s;
open_file_cache_min_uses 2;
open_file_cache_errors   on;
```

The cache pays most where the same files are asked for many times a second and the system calls show up in a profile; [[performance-tuning]] measures it. `disable_symlinks`, which [[hardening-nginx]] uses, is stored with each entry, so the two work together.

### Stop the private nginx

```console runnable
$ nginx-debug -p ~/lab/dbg -c nginx.conf -e logs/error.log -s quit; i=0; while [ -e ~/lab/dbg/logs/nginx.pid ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; ps -u learner -o args | grep -c '[n]ginx'
0
```

`-s quit` with the same `-p`, `-c` and `-e` finds the private master by its own pid file and asks it to finish its requests and exit; the master removes the pid file as it goes, which the loop waits for.

```mistakes
- **Assuming `sendfile on` is used for every file.** Body filters, HTTPS without kernel TLS and `directio` make nginx copy the bytes itself.
- **Turning on `open_file_cache` on a site whose files change in place.** A deleted or replaced file is served from the old descriptor until `open_file_cache_valid` passes, worker by worker; keep it short, or reload after a deploy.
- **Deleting big files from a busy cached site and expecting the space back.** Cached descriptors hold it until they close; look for `(deleted)` in `/proc/PID/fd`.
- **Caching errors where files are added often.** A new file stays 404 for up to `open_file_cache_valid`.
- **Reading one worker's behaviour as nginx's.** Each worker has its own cache, so answers can differ between workers until their entries expire.
```

## Practice

```quiz
id: sf-path
question: "With `sendfile on`, how do the bytes of a plain HTTP response for a static file reach the socket?"
options:
  - The worker reads them into its output buffers and writes them
  - text: The worker asks the kernel to copy them from the file to the socket, and never holds them itself
    correct: true
  - The master process sends them
  - A thread pool reads them first
explain: "The debug log shows sendfile: @0 1048576 and no read lines."
```

```quiz
id: sf-not-used
question: "`sendfile on` is set. In which cases does nginx still copy the file's bytes through its own buffers? Choose all that apply."
options:
  - text: gzip compresses the response on the fly
    correct: true
  - text: The site is served over HTTPS without kernel TLS
    correct: true
  - A plain HTTP request for a JPEG
  - text: directio applies to the file
    correct: true
explain: "Anything that must see or change the bytes, or that bypasses the page cache, rules sendfile out."
```

```quiz
id: sf-deleted
question: "With `open_file_cache max=100; open_file_cache_valid 60s;`, a file a worker has just served is deleted. What does the next request for it get from that worker?"
options:
  - A 404 straight away
  - text: The old file with 200, until the entry is older than 60 seconds
    correct: true
  - A 500
  - The file, for ever, until nginx is restarted
explain: "Within open_file_cache_valid nginx trusts the cached descriptor and does not look at the disk."
```

```quiz
id: sf-min-uses
question: "`open_file_cache_min_uses 3;` is set. After how many requests for a file within `inactive` does the worker keep its descriptor open?"
options:
  - After the first
  - text: After the third
    correct: true
  - After the fourth
  - Never
explain: "The descriptor is closed after each use until the file has been used min_uses times."
```

```quiz
id: sf-errors
question: "With `open_file_cache_errors on` and `open_file_cache_valid 30s`, a request gets 404 and a second later the file is created. What happens?"
options:
  - The next request gets the file
  - text: Requests to that worker go on getting 404 until the cached error is 30 seconds old
    correct: true
  - nginx reloads itself
  - The file is cached as a 404 for ever
explain: "A cached error is trusted for open_file_cache_valid, like any entry."
```

```task
id: sf-cache-on
title: Cache the descriptors
goal: |
  Give the system nginx an open file cache for all its servers, in `/etc/nginx/conf.d/file-cache.conf`: at most 1000 entries dropped after 20 seconds unused, checked every 30 seconds, a descriptor kept open from a file's second use, and lookup errors cached. Then `static.example.test`, which serves `/home/learner/lab/site`, must hold `hello.txt` open in a worker once it has been asked for a few times.
setup: |
  mkdir -p /home/learner/lab/site
  echo hello > /home/learner/lab/site/hello.txt
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/site;
  }
  EOF
  sudo nginx -t 2>/dev/null && sudo nginx -s reload
hints:
  - "A file in `conf.d` is in the `http` context, so every server inherits what it sets."
  - "`open_file_cache max=1000 inactive=20s;`, `open_file_cache_valid 30s;`, `open_file_cache_min_uses 2;`, `open_file_cache_errors on;`"
checks:
  - name: The running configuration has the four settings
    run: sudo nginx -T 2>/dev/null | grep -E '^\s*open_file_cache' | tr -s ' \t' '  ' | sed 's/^ //' | LC_ALL=C sort
    match: 'open_file_cache (max=1000 inactive=20s|inactive=20s max=1000);\nopen_file_cache_errors on;\nopen_file_cache_min_uses 2;\nopen_file_cache_valid 30s;'
  - name: A worker holds hello.txt open after ten requests
    run: |
      for i in 1 2 3 4 5 6 7 8 9 10; do curl -sS -m 10 -o /dev/null http://static.example.test/hello.txt; done
      n=$(for w in $(pgrep -P "$(cat /run/nginx.pid)"); do sudo sh -c "readlink /proc/$w/fd/*" 2>/dev/null; done | grep -c '/home/learner/lab/site/hello.txt$')
      [ "$n" -ge 1 ] && echo "held open" || echo "no worker holds hello.txt open: is the cache on, and was nginx reloaded?"
    expect: held open
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/file-cache.conf > /dev/null <<'EOF'
  open_file_cache          max=1000 inactive=20s;
  open_file_cache_valid    30s;
  open_file_cache_min_uses 2;
  open_file_cache_errors   on;
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: sf-probe
title: Make the probe use sendfile
goal: |
  `~/lab/probe` holds a private nginx's prefix: `nginx.conf` (port 8093, one worker, a debug log in `logs/error.log`) and `site/big.bin`, 256 KiB. Its configuration has `sendfile off;`. Change it to `sendfile on;`, start it with `nginx-debug` as the learner, fetch `/big.bin` once, and stop it again with `-s quit`. The debug log must show that the file went out by `sendfile()`, and no private nginx may be left running.
setup: |
  p=/home/learner/lab/probe
  if [ -s $p/logs/nginx.pid ]; then /usr/sbin/nginx-debug -p $p -c nginx.conf -e logs/error.log -s quit 2>/dev/null; i=0; while [ -e $p/logs/nginx.pid ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; fi
  mkdir -p $p/logs $p/temp $p/site
  head -c 262144 /dev/zero > $p/site/big.bin
  : > $p/logs/error.log
  rm -f $p/logs/nginx.pid
  cat > $p/nginx.conf <<'EOF'
  worker_processes  1;
  pid        logs/nginx.pid;
  error_log  logs/error.log debug;

  events {
      worker_connections  64;
  }

  http {
      default_type  application/octet-stream;
      access_log    logs/access.log;
      sendfile      off;

      client_body_temp_path  temp/client_body;
      proxy_temp_path        temp/proxy;
      fastcgi_temp_path      temp/fastcgi;
      uwsgi_temp_path        temp/uwsgi;
      scgi_temp_path         temp/scgi;

      server {
          listen  127.0.0.1:8093;
          root    /home/learner/lab/probe/site;
      }
  }
  EOF
hints:
  - "`sed -i 's/sendfile      off;/sendfile      on;/' ~/lab/probe/nginx.conf`"
  - "`nginx-debug -p ~/lab/probe -c nginx.conf -e logs/error.log` starts it; the same with `-s quit` stops it."
  - "Wait for the port before fetching: `until curl -sS -m 10 -o /dev/null http://127.0.0.1:8093/big.bin; do sleep 0.25; done`, with a bound."
checks:
  - name: The configuration turns sendfile on
    run: grep -E '^\s*sendfile\s' /home/learner/lab/probe/nginx.conf | tr -s ' ' | sed 's/^ //'
    expect: sendfile on;
  - name: The debug log shows big.bin sent by sendfile()
    run: |
      grep -q '\*[0-9]* sendfile: @0 ' /home/learner/lab/probe/logs/error.log && echo "sent by sendfile" || echo "no sendfile line in logs/error.log: was /big.bin fetched with sendfile on?"
    expect: sent by sendfile
  - name: The private nginx is stopped
    run: curl -sS -m 10 -o /dev/null http://127.0.0.1:8093/ 2>/dev/null && echo "something still answers on 8093" || echo stopped
    expect: stopped
    within: 20
solution: |
  sed -i 's/sendfile      off;/sendfile      on;/' ~/lab/probe/nginx.conf
  nginx-debug -p ~/lab/probe -c nginx.conf -e logs/error.log
  i=0; until curl -sS -m 10 -o /dev/null http://127.0.0.1:8093/big.bin 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  nginx-debug -p ~/lab/probe -c nginx.conf -e logs/error.log -s quit
  i=0; while [ -e ~/lab/probe/logs/nginx.pid ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done
```
