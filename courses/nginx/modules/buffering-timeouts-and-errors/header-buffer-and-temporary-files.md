---
id: header-buffer-and-temporary-files
title: "The header buffer and temporary files"
summary: "A response header must fit in one buffer, proxy_buffer_size, or nginx refuses the response with 502; raise it, and nginx -t enforces rules that tie it to the other buffers. A body that does not fit in memory goes to a temporary file, which a worker deletes the moment it opens it and keeps open until the client has the response. Make a header too big and fix it, meet the busy-buffers rule, find a temporary file that is not in its folder, move the files with proxy_temp_path, and cap them or switch them off with proxy_max_temp_file_size."
minutes: 35
objectives:
  - "Produce the 502 of a response header bigger than `proxy_buffer_size`, read its error log line, and fix it"
  - "Satisfy the rules `nginx -t` enforces between `proxy_buffer_size`, `proxy_buffers`, `proxy_busy_buffers_size` and the temporary file sizes"
  - "Know that since 1.31.3 `proxy_buffer_size` also limits the headers and trailers of HTTP/2 back ends"
  - "Find a temporary file that a worker holds open after deleting it, and explain why `du` cannot see it"
  - "Place temporary files with `proxy_temp_path` and its levels"
  - "Cap temporary files or switch them off with `proxy_max_temp_file_size`, and see the back end held instead"
  - "Set `proxy_temp_file_write_size`, and know which responses no limit applies to"
sources:
  - title: "nginx: proxy_buffer_size"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_buffer_size
  - title: "nginx: proxy_temp_path"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_temp_path
  - title: "nginx: proxy_max_temp_file_size"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_max_temp_file_size
  - title: "nginx: proxy_temp_file_write_size"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_temp_file_write_size
  - title: "nginx source: src/http/modules/ngx_http_proxy_module.c (the buffer size rules, the temporary path levels)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_proxy_module.c
  - title: "nginx source: src/http/ngx_http_upstream.c (upstream sent too big header)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c
  - title: "nginx source: src/os/unix/ngx_files.c (temporary files are unlinked when opened)"
    url: https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_files.c
  - title: "nginx: CHANGES (HTTP/2 headers limited by proxy_buffer_size, 1.31.3)"
    url: https://nginx.org/en/CHANGES
  - title: "proc_pid_fd(5): /proc/pid/fd"
    url: https://man7.org/linux/man-pages/man5/proc_pid_fd.5.html
---

## The header must fit

[`proxy_buffer_size`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_buffer_size) "sets the size of the buffer used for reading the first part of the response received from the proxied server. This part usually contains a small response header; if it exceeds the buffer size, the response is considered invalid. By default, the buffer size is equal to one memory page."

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_buffer_size size;` | `proxy_buffer_size 4k\|8k;` | `http`, `server`, `location` |

Headers grow in real applications: a dozen `Set-Cookie` lines, a long `Content-Security-Policy`, a session token in a header, debug headers a framework adds. labapp's `/headers?NAME=VALUE` sets any header, so a big one is easy to make.

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/temp.conf > /dev/null <<'EOF'
log_format tmp '$status $body_bytes_sent rt=$request_time urt=$upstream_response_time "$request"';

server {
    listen 80;
    server_name example.test;
    access_log /var/log/nginx/tmp.log tmp;

    location / {
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/bytes/5 2>/dev/null | grep -qx abcde || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; getconf PAGESIZE; for n in 3000 5000; do curl -sS -m 10 -o /dev/null -w "$n-byte header: %{http_code}\n" "http://example.test/headers?X-Big=$(head -c $n /dev/zero | tr '\0' a)"; done; tail -n 1 /var/log/nginx/error.log | sed -E 's/a{20,}/a.../g'
4096
3000-byte header: 200
5000-byte header: 502
2026/11/16 12:30:11 [error] 2301#2301: *5 upstream sent too big header while reading response header from upstream, client: 127.0.0.1, server: example.test, request: "GET /headers?X-Big=a... HTTP/1.1", upstream: "http://127.0.0.1:8081/headers?X-Big=a...", host: "example.test"
```
<!-- capture: a 4096-byte page; 200 for the 3000-byte header and 502 for the 5000-byte one; the error line "upstream sent too big header while reading response header from upstream" -->

- **`getconf PAGESIZE`**: 4096-byte pages, so the buffer is 4 KB.
- **`$(head -c $n /dev/zero | tr '\0' a)`** makes a string of `n` letters `a`; labapp sends it back as an `X-Big` header. With labapp's other headers, `Server`, `Date`, `X-App`, `Content-Type` and `Content-Length`, the whole header was about 3,150 bytes the first time and 5,150 the second.
- **`502`**: nginx read 4 KB, found no end of the header, and gave up. The client got nginx's own `502 Bad Gateway` page; app1's answer was thrown away.
- **`upstream sent too big header`**, at `error`. In the [source](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c), the buffer filled with the header incomplete, and nginx moves on with `NGX_HTTP_UPSTREAM_FT_INVALID_HEADER`, the case `proxy_next_upstream invalid_header` names in the last lesson of this module.
- **`sed -E 's/a{20,}/a.../g'`** shortens the runs of `a` so the line is readable.

The request itself had a 5,000-character query string; nginx accepted it because a request line can use the 8 KB `large_client_header_buffers` ([[connections-and-limits]]). The two limits are separate: one for what clients send, one for what back ends answer.

## Raising it, and the rule that stops you

Give a location 16 KB for headers:

```sh runnable
sudo tee /etc/nginx/conf.d/temp.conf > /dev/null <<'EOF'
log_format tmp '$status $body_bytes_sent rt=$request_time urt=$upstream_response_time "$request"';

server {
    listen 80;
    server_name example.test;
    access_log /var/log/nginx/tmp.log tmp;

    location / {
        proxy_pass http://127.0.0.1:8081;
    }

    location /roomy/ {
        proxy_buffer_size 16k;
        proxy_pass http://127.0.0.1:8081/;
    }
}
EOF
```

```console runnable
$ sudo nginx -t
nginx: [emerg] "proxy_busy_buffers_size" must be less than the size of all "proxy_buffers" minus one buffer in /etc/nginx/nginx.conf:32
nginx: configuration file /etc/nginx/nginx.conf test failed
```
<!-- capture: the busy-buffers emerg line; the file and line are where the http block ends, line 32 of the stock nginx.conf -->

A line about a directive nobody wrote. When `proxy_busy_buffers_size` is not set, nginx makes it twice the larger of `proxy_buffer_size` and one of `proxy_buffers`: now 2 x 16 KB = 32 KB. The busy buffers must leave at least one of the `proxy_buffers` free for reading, so they may be at most 7 x 4 KB = 28 KB. 32 is more than 28. The check runs when the location's settings are merged, after the whole `http` block is read, so the line number points at the end of that block in `nginx.conf`, not at the location.

Either give the busy buffers a size that fits, or make the response buffers as large as the header buffer:

```sh runnable
sudo sed -i 's/proxy_buffer_size 16k;/proxy_buffer_size 16k;\n        proxy_busy_buffers_size 16k;/' /etc/nginx/conf.d/temp.conf
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/roomy/bytes/5 2>/dev/null | grep -qx abcde || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' "http://example.test/roomy/headers?X-Big=$(head -c 5000 /dev/zero | tr '\0' a)"
200
```
<!-- capture: 200 through /roomy/ -->

- **`sed -i 's/.../...\n        .../'`** adds `proxy_busy_buffers_size 16k;` on a new line after `proxy_buffer_size 16k;`; GNU sed turns `\n` in the replacement into a newline.
- **`proxy_busy_buffers_size 16k`**: at least the larger buffer (16 KB) and at most 28 KB, so both rules hold.
- The other way, `proxy_buffers 8 16k;`, also passes, and gives each response 144 KB of memory instead of 48 KB. Only the header needed the room here.

The four rules, all checked by `nginx -t` with these messages ([ngx_http_proxy_module.c](https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_proxy_module.c)). "Largest" is the larger of `proxy_buffer_size` and one of `proxy_buffers`:

| Rule | Default when unset | Message |
| --- | --- | --- |
| at least 2 `proxy_buffers` | 8 | `there must be at least 2 "proxy_buffers"` |
| `proxy_busy_buffers_size` at least the largest, and at most all `proxy_buffers` less one | twice the largest | `"proxy_busy_buffers_size" must be equal to or greater than the maximum of the value of "proxy_buffer_size" and one of the "proxy_buffers"`, or the `must be less than the size of all "proxy_buffers" minus one buffer` line above |
| `proxy_temp_file_write_size` at least the largest | twice the largest | `"proxy_temp_file_write_size" must be equal to or greater than the maximum of ...` |
| `proxy_max_temp_file_size` 0, or at least the largest | 1024m | `"proxy_max_temp_file_size" must be equal to zero to disable temporary files usage or must be equal to or greater than ...` |

How big should the header buffer be? As big as the largest header your application really sends, with room to spare: 8k or 16k covers most. Each response in flight pays for it, and a back end whose headers keep growing is worth a look before the buffer grows with them.

### HTTP/2 back ends

Since 1.31.3, "the size of headers and trailers in HTTP/2 responses in the ngx_http_proxy_v2_module and ngx_http_grpc_module is now limited with "proxy_buffer_size" and "grpc_buffer_size" directives" ([CHANGES](https://nginx.org/en/CHANGES)). With `proxy_http_version 2` ([[grpc-and-http2-backends]]) the same directive guards the headers and the trailers; before 1.31.3 it guarded neither.

## Temporary files

When the buffers are full and the client is slow, nginx writes the rest of the response to a temporary file. The previous lesson saw it in a `[warn]` line. Where it goes:

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_temp_path path [level1 [level2 [level3]]];` | `proxy_temp_path proxy_temp;` | `http`, `server`, `location` |
| `proxy_max_temp_file_size size;` | `proxy_max_temp_file_size 1024m;` | `http`, `server`, `location` |
| `proxy_temp_file_write_size size;` | `proxy_temp_file_write_size 8k\|16k;` | `http`, `server`, `location` |

[`proxy_temp_path`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_temp_path) "defines a directory for storing temporary files with data received from proxied servers. Up to three-level subdirectory hierarchy can be used underneath the specified directory." Its default, `proxy_temp`, is relative to nginx's prefix, which nginx.org's packages replace when they build nginx:

```console runnable
$ nginx -V 2>&1 | tr ' ' '\n' | grep proxy-temp; sudo ls -ld /var/cache/nginx/proxy_temp
--http-proxy-temp-path=/var/cache/nginx/proxy_temp
drwx------ 2 nginx root 4096 Nov 16 12:00 /var/cache/nginx/proxy_temp
```
<!-- capture: the compiled path; the folder is the nginx user's, mode 700; its date varies -->

The compiled-in path comes with two levels, `1 2`, in the [source](https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_proxy_module.c): a file numbered `0000000001` lands in `1/00/`, the last digit as the first folder and the two before it as the second. Levels spread many files over many folders; they do not change how much is written. The folder belongs to the `nginx` user with mode 700, so only workers and root can look in it.

A location with its own path, one level of two characters, and a write size of 64 KB:

```sh runnable
sudo tee -a /etc/nginx/conf.d/temp.conf > /dev/null <<'EOF'

server {
    listen 80;
    server_name www.example.test;
    access_log /var/log/nginx/tmp.log tmp;

    location / {
        proxy_temp_path /var/cache/nginx/spool 2;
        proxy_temp_file_write_size 64k;
        proxy_pass http://127.0.0.1:8081;
    }

    location /capped/ {
        proxy_max_temp_file_size 8m;
        proxy_pass http://127.0.0.1:8081/;
    }

    location /nodisk/ {
        proxy_max_temp_file_size 0;
        proxy_pass http://127.0.0.1:8081/;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ sudo ls -ld /var/cache/nginx/spool
drwx------ 2 nginx root 4096 Nov 16 12:33 /var/cache/nginx/spool
```
<!-- capture: nginx made the folder at the reload, the nginx user's, mode 700 -->

- **`tee -a`** appends a second server, for `www.example.test`, to the same file.
- **`/var/cache/nginx/spool`** did not exist; nginx created it when it read the new configuration, as root, and gave it to the workers' user. A path whose parent folder is missing cannot be created, and nginx refuses the configuration.
- **`proxy_temp_file_write_size 64k`** "limits the size of data written to a temporary file at a time": nginx collects up to 64 KB of buffers before each write, instead of the default two buffers, 8 KB. Fewer, larger writes; the rule above wants it at least the largest buffer.

## The file that is not there

Download 32 MB slowly through `www.example.test`, and look for the temporary file while it runs:

```console runnable
$ i=0; until curl -sS -m 10 http://www.example.test/bytes/5 2>/dev/null | grep -qx abcde || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 30 --limit-rate 4M -o /dev/null http://www.example.test/bytes/33554432 & i=0; until sudo find /proc/[0-9]*/fd -lname '/var/cache/nginx/spool/*' 2>/dev/null | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; sudo find /proc/[0-9]*/fd -lname '/var/cache/nginx/spool/*' -printf '%p -> %l\n' 2>/dev/null; echo "files in spool: $(sudo find /var/cache/nginx/spool -type f | wc -l)"; ps -o pid,user,cmd -p "$(sudo find /proc/[0-9]*/fd -lname '/var/cache/nginx/spool/*' 2>/dev/null | head -n 1 | cut -d/ -f3)"; wait
[1] 2388
/proc/2361/fd/14 -> /var/cache/nginx/spool/01/0000000001 (deleted)
files in spool: 0
    PID USER     CMD
   2361 nginx    nginx: worker process
[1]+  Done                    curl -sS -m 30 --limit-rate 4M -o /dev/null http://www.example.test/bytes/33554432
```
<!-- capture: one open file under spool/NN/ marked (deleted), held by an nginx worker; no files in the folder; the numbers vary -->

- **`/proc/[0-9]*/fd`** holds one symbolic link per open file of each process ([proc_pid_fd(5)](https://man7.org/linux/man-pages/man5/proc_pid_fd.5.html)); **`find -lname`** matches the link's target, and `-printf '%p -> %l'` prints the link and the target.
- **`spool/01/0000000001`**: one level of two characters, the last two digits of the number. The numbers count up from 1 from the moment the master started, in memory all workers share; a reload does not reset them.
- **`(deleted)`**: the file has no name any more. nginx opens a temporary file and removes its name at once, unless the file is meant to stay, as a cache file is (`ngx_open_tempfile()` in [ngx_files.c](https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_files.c)). The worker writes and reads it through its descriptor, and when the descriptor is closed the space is freed. A crash leaves nothing to clean up.
- **`files in spool: 0`**: so `ls` and `du` show an empty folder while the file takes 28 MB. A disk that `df` says is full while `du` finds nothing is often this: workers holding temporary files for slow clients.
- **`ps`** names the process: an nginx worker, running as `nginx`.

## Capping and forbidding the file

[`proxy_max_temp_file_size`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_max_temp_file_size): "When buffering of responses from the proxied server is enabled, and the whole response does not fit into the buffers set by the `proxy_buffer_size` and `proxy_buffers` directives, a part of the response can be saved to a temporary file. This directive sets the maximum size of the temporary file. ... The zero value disables buffering of responses to temporary files."

What happens at the limit is not an error. nginx stops reading from the back end until the client has taken enough to free a buffer, and goes on at the client's pace. The same slow download, through the three locations:

```console runnable
$ for p in / /capped/ /nodisk/; do curl -sS -m 30 --limit-rate 8M -o /dev/null "http://www.example.test${p}bytes/33554432"; done; tail -n 3 /var/log/nginx/tmp.log; grep -c 'server: www.example.test, request: "GET /bytes/33554432' /var/log/nginx/error.log; grep -c 'GET /capped/' /var/log/nginx/error.log; grep -c 'GET /nodisk/' /var/log/nginx/error.log
200 33554432 rt=4.012 urt=0.139 "GET /bytes/33554432 HTTP/1.1"
200 33554432 rt=4.013 urt=2.247 "GET /capped/bytes/33554432 HTTP/1.1"
200 33554432 rt=4.011 urt=3.303 "GET /nodisk/bytes/33554432 HTTP/1.1"
2
1
0
```
<!-- capture: urt small for /, in between for /capped/, near rt for /nodisk/; two temporary-file lines for / (this run and the find run), one for /capped/, none for /nodisk/; the times vary -->

- **`/`**: app1 was free after 0.14 seconds; nginx wrote about 26 MB to the file. The `2` counts this run's warning and the one from the `find` run before.
- **`/capped/`**: the file stopped at about 8 MB, so nginx held about 14 MB in all (file, buffers and the kernel's socket buffers), and app1 was held until the client had taken the rest: about 2.2 seconds.
- **`/nodisk/`**: no file at all, and app1 was held for almost the whole download, as if buffering were off, but the 36 KB of buffers are still used.

So `proxy_max_temp_file_size 0` is for responses you would rather stream than write: large media files from a back end on the same machine, where holding the back end costs little and the disk writes cost more. The cap is a middle way: small and medium responses still free the back end, and one huge download cannot fill the disk. The default, 1 GB per response, is generous.

"This restriction does not apply to responses that will be cached or stored on disk": a response going into `proxy_cache` ([[proxy-caching]]) or written by `proxy_store` is written whole, whatever its size.

```console runnable
$ sudo rm /etc/nginx/conf.d/temp.conf; sudo nginx -s reload
```

```mistakes
- **Raising `proxy_buffer_size` alone past twice a buffer.** `nginx -t` refuses it because of the computed busy-buffers size; set `proxy_busy_buffers_size` or raise `proxy_buffers` too.
- **Looking for the error at the line `nginx -t` names.** Buffer rules are checked after the `http` block is read; the line is the end of that block.
- **Blaming the application for a 502 with `upstream sent too big header`.** The application answered; its header did not fit the buffer.
- **Hunting for temporary files with `ls` or `du`.** They are deleted at once and live as open descriptors; look in `/proc/PID/fd`.
- **Setting `proxy_max_temp_file_size 0` on a busy application.** Every slow client then holds a back end worker again.
- **Expecting the cap to apply to cached responses.** Cached and stored responses are written whole.
```

## Practice

```quiz
id: hb-502
question: "A back end's answer has an 11 KB header and nginx answers 502. The error log says `upstream sent too big header`. What fixes it?"
options:
  - "`large_client_header_buffers 4 16k;`"
  - text: "`proxy_buffer_size 16k;`, with `proxy_busy_buffers_size` or `proxy_buffers` raised so `nginx -t` accepts it"
    correct: true
  - "`proxy_buffering off;`"
  - "`client_header_buffer_size 16k;`"
explain: "large_client_header_buffers is for request headers from clients; responses from back ends use proxy_buffer_size."
```

```quiz
id: hb-busy
question: "With the defaults `proxy_buffers 8 4k;`, why does `proxy_buffer_size 16k;` alone fail `nginx -t`?"
options:
  - "16k is more than one page"
  - text: "The computed busy-buffers size becomes 32k, more than seven 4k buffers (28k)"
    correct: true
  - "proxy_buffer_size must equal one of the proxy_buffers"
  - "It needs proxy_buffering off"
explain: "Unset, proxy_busy_buffers_size is twice the larger of the two buffer sizes."
```

```quiz
id: hb-deleted
question: "`df` says the disk is full and `du /var/cache/nginx` finds almost nothing. What may hold the space?"
options:
  - "The nginx cache index"
  - text: "Temporary files that workers opened and removed at once, still open for slow clients"
    correct: true
  - "The access log"
  - "A filesystem error"
explain: "They appear in /proc/PID/fd as (deleted)."
```

```quiz
id: hb-levels
question: "With `proxy_temp_path /data/tmp 1 2;`, where does temporary file 0000000357 go?"
options:
  - "/data/tmp/0/00/0000000357"
  - text: "/data/tmp/7/35/0000000357"
    correct: true
  - "/data/tmp/3/57/0000000357"
  - "/data/tmp/0000000357"
explain: "Levels take characters from the end of the name: the last one, then the two before it."
```

```quiz
id: hb-zero
question: "A location has `proxy_max_temp_file_size 0;`. A 500 MB response goes to a slow client. What happens?"
options:
  - "nginx answers 502"
  - "nginx buffers it all in memory"
  - text: "nginx fills its memory buffers, then reads from the back end only as the client takes data"
    correct: true
  - "nginx ignores the directive"
explain: "The back end is held for the length of the download, as without buffering."
```

```task
id: hb-headers
title: Room for big headers
goal: |
  Write `/etc/nginx/conf.d/shop.conf` with a server for `shop.example.test` on port 80 that passes every request to app1 (`127.0.0.1:8081`) and accepts response headers of about 6,000 bytes. `sudo nginx -t` must pass. Reload.
hints:
  - "One page, 4 KB, is too small; `proxy_buffer_size 8k;` holds 6,000 bytes."
  - "Above 8k, `proxy_busy_buffers_size` must fit too: see the rule this lesson met."
setup: |
  nlab backends 1
checks:
  - name: A 6000-byte header gets through
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' "http://shop.example.test/headers?X-Big=$(head -c 6000 /dev/zero | tr '\0' a)" 2>&1
    expect: "200"
    within: 30
  - name: The configuration passes nginx -t
    run: sudo nginx -t 2>&1 | tail -n 1
    expect: "nginx: configuration file /etc/nginx/nginx.conf test is successful"
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;

      location / {
          proxy_buffer_size 8k;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: hb-media
title: Keep downloads off the disk
goal: |
  Write `/etc/nginx/conf.d/media.conf` with a server for `static.example.test` on port 80. Requests under `/media/` go to app1 (`127.0.0.1:8081`) with `/media/` removed, so `/media/bytes/N` reaches app1 as `/bytes/N`, and their responses are never written to a temporary file. Reload.
hints:
  - "`location /media/ { proxy_pass http://127.0.0.1:8081/; }` removes the prefix."
  - "`proxy_max_temp_file_size 0;` forbids the file and keeps buffering in memory."
setup: |
  nlab backends 1
checks:
  - name: A slow 32 MB download arrives whole, with no temporary file
    run: |
      n=$(grep -c 'buffered to a temporary file' /var/log/nginx/error.log); s=$(curl -sS -m 30 --limit-rate 16M -o /dev/null -w '%{http_code} %{size_download}' http://static.example.test/media/bytes/33554432 2>&1); m=$(grep -c 'buffered to a temporary file' /var/log/nginx/error.log); if [ "$s" != "200 33554432" ]; then echo "got $s"; elif [ "$m" -eq "$n" ]; then echo "no temporary file"; else echo "a temporary file was used"; fi
    expect: no temporary file
    within: 60
solution: |
  sudo tee /etc/nginx/conf.d/media.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;

      location /media/ {
          proxy_max_temp_file_size 0;
          proxy_pass http://127.0.0.1:8081/;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
