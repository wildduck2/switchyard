---
id: slicing-large-files
title: "Slicing large files"
summary: "A cache stores whole responses, so a player that asks for 100 bytes of a large video makes nginx fetch and store the whole file first. See it in an origin's log, pass far ranges straight through with proxy_cache_max_range_offset, then cut the file into 1 MB pieces with the slice module: $slice_range in the key and in the Range header, one 206 request per slice in the origin's log, a range in the middle answered from a single slice, and what an origin that changes the file or ignores ranges does to a sliced download."
minutes: 40
objectives:
  - "Show a 100-byte range request through a cache fetch the whole file from the origin, and explain why"
  - "Pass ranges that start far into a file straight to the origin with `proxy_cache_max_range_offset`"
  - "Cache a large file in pieces with `slice`, `$slice_range` in `proxy_cache_key` and `proxy_set_header Range $slice_range`"
  - "Read the slice requests in the origin's log, and work out which slice serves a given range"
  - "Choose a slice size, and say what an ETag change or an origin without ranges does to a sliced download"
sources:
  - title: "nginx: ngx_http_slice_module"
    url: https://nginx.org/en/docs/http/ngx_http_slice_module.html
  - title: "nginx: slice"
    url: https://nginx.org/en/docs/http/ngx_http_slice_module.html#slice
  - title: "nginx: proxy_cache_max_range_offset"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_max_range_offset
  - title: "nginx source: src/http/modules/ngx_http_slice_filter_module.c (the slice start, the subrequests and their checks)"
    url: https://raw.githubusercontent.com/nginx/nginx/master/src/http/modules/ngx_http_slice_filter_module.c
  - title: "nginx source: src/http/modules/ngx_http_proxy_module.c (the headers a caching location clears)"
    url: https://raw.githubusercontent.com/nginx/nginx/master/src/http/modules/ngx_http_proxy_module.c
  - title: "nginx source: src/http/ngx_http_upstream.c (the range check before caching)"
    url: https://raw.githubusercontent.com/nginx/nginx/master/src/http/ngx_http_upstream.c
  - title: "nginx: CHANGES (CVE-2026-60005 in 1.31.3, slice bugfixes in 1.31.5)"
    url: https://nginx.org/en/CHANGES
  - title: "Azure Front Door: caching (large file optimization in 8 MB chunks)"
    url: https://learn.microsoft.com/en-us/azure/frontdoor/front-door-caching
---

## A range through a cache

[[compression-and-response-filters]] showed clients asking for part of a file with a `Range` header, the way a video player seeks or a download manager resumes. Through a cache, a range meets a problem: the cache wants whole responses, the client wants 100 bytes.

The lab for this lesson is two servers in one configuration: an **origin** on `127.0.0.1:8092` that serves files from `~/lab/files` the way any static server does, ranges included, and an **edge** for `static.example.test` that caches in front of it. Three copies of one 5 MB file, and a small file to test that the edge is up:

```console runnable
$ mkdir -p ~/lab/files; head -c 5000000 /dev/urandom > ~/lab/files/big.bin; cp ~/lab/files/big.bin ~/lab/files/two.bin; cp ~/lab/files/big.bin ~/lab/files/three.bin; echo ok > ~/lab/files/ready.txt; ls -l ~/lab/files
total 14656
-rw-r--r-- 1 learner learner 5000000 Nov 16 12:00 big.bin
-rw-r--r-- 1 learner learner       3 Nov 16 12:00 ready.txt
-rw-r--r-- 1 learner learner 5000000 Nov 16 12:00 three.bin
-rw-r--r-- 1 learner learner 5000000 Nov 16 12:00 two.bin
```
<!-- capture: three files of 5000000 bytes and ready.txt of 3; the total and times vary -->

`head -c 5000000 /dev/urandom` takes the first 5,000,000 bytes of the kernel's random stream: a file no compression can shrink, as a video is.

```sh runnable
sudo tee /etc/nginx/conf.d/slice.conf > /dev/null <<'EOF'
proxy_cache_path /var/cache/nginx/big levels=1:2 keys_zone=big:1m
                 max_size=500m inactive=1h use_temp_path=off;

log_format ranges '$status $body_bytes_sent range="$http_range" '
                  '$upstream_cache_status "$request"';

server {
    listen 127.0.0.1:8092;
    root /home/learner/lab/files;
    access_log /var/log/nginx/origin.log ranges;
}

server {
    listen 80;
    server_name static.example.test;
    access_log /var/log/nginx/edge.log ranges;

    location / {
        proxy_cache big;
        proxy_cache_valid 200 206 1h;
        add_header X-Cache $upstream_cache_status;
        proxy_pass http://127.0.0.1:8092;
    }
}
EOF
```

- **`log_format ranges`**: the status, the body bytes sent, the request's `Range` header, the cache status and the request line. Both servers log with it, each to its own file, so the origin's log shows what the edge asked for.
- **The origin**, `listen 127.0.0.1:8092`, serves `~/lab/files` with `root`, as [[serving-static-content]] did. It answers ranges with 206 and sends `Accept-Ranges: bytes`, `Last-Modified` and an `ETag`, but no `Cache-Control`. `~/lab` is readable by nginx's workers.
- **The edge** caches everything: **`proxy_cache_valid 200 206 1h`** keeps whole answers and partial ones for an hour, since the origin's answers carry no lifetime of their own.
- **`use_temp_path=off`**: large files are written in the cache directory and renamed, never copied, as [[proxy-caching]] explained.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ -n "$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' http://static.example.test/ready.txt 2>/dev/null)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -r 0-99 -o /dev/null -w '%{http_code} %{size_download} %header{x-cache}\n' http://static.example.test/big.bin; tail -n 1 /var/log/nginx/origin.log
206 100 MISS
200 5000000 range="" - "GET /big.bin HTTP/1.1"
```
<!-- capture: 206 100 MISS at the edge; the origin sent 200 with all 5000000 bytes and saw no Range -->

- The loop waits, ten seconds at most, until the edge answers `ready.txt` with an `X-Cache` header.
- **`-r 0-99`**: curl sends `Range: bytes=0-99`. **`206 100 MISS`**: the client got its 100 bytes.
- **The origin's line**: `200 5000000 range=""`. The edge did not pass the `Range` header on; it fetched the whole file. The request went out as `HTTP/1.1`, the default of `proxy_http_version` since 1.29.7 ([[reverse-proxy-basics]]).

That is how nginx's cache works: when a location caches, nginx clears `Range` and `If-Range` from the request it sends to the back end, because it wants a whole response to store. Once the whole file is in the cache, nginx cuts the range out of it itself, since the origin said `Accept-Ranges: bytes`. Every later range of `big.bin` is a HIT:

```console runnable
$ curl -sS -m 10 -r 4000000-4000099 -o /dev/null -w '%{http_code} %{size_download} %header{x-cache}\n' http://static.example.test/big.bin; tail -n 1 /var/log/nginx/origin.log
206 100 HIT
200 5000000 range="" - "GET /big.bin HTTP/1.1"
```
<!-- capture: 206 100 HIT; the origin's last line is still the first request's -->

For 5 MB on a local network, fine. For a 4 GB film it is not: a viewer who jumps to the last minute waits while the edge downloads, and skips, every byte before it. Two answers follow: let far ranges through, or cache in pieces.

## proxy_cache_max_range_offset

| Directive | Syntax | Default | Context | Since |
| --- | --- | --- | --- | --- |
| [`proxy_cache_max_range_offset`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_max_range_offset) | `proxy_cache_max_range_offset number;` | none | `http`, `server`, `location` | 1.11.6 |

It sets an offset in bytes: a range request that starts beyond it is passed to the origin as it is, `Range` header included, and its answer is not cached. Ranges that start before it still fetch and store the whole file. Its twins `fastcgi_cache_max_range_offset`, `uwsgi_cache_max_range_offset` and `scgi_cache_max_range_offset` do the same for the other protocols.

A second location, `/far/`, with an offset of 1 MB. The same file with one more block:

```sh runnable
sudo tee /etc/nginx/conf.d/slice.conf > /dev/null <<'EOF'
proxy_cache_path /var/cache/nginx/big levels=1:2 keys_zone=big:1m
                 max_size=500m inactive=1h use_temp_path=off;

log_format ranges '$status $body_bytes_sent range="$http_range" '
                  '$upstream_cache_status "$request"';

server {
    listen 127.0.0.1:8092;
    root /home/learner/lab/files;
    access_log /var/log/nginx/origin.log ranges;
}

server {
    listen 80;
    server_name static.example.test;
    access_log /var/log/nginx/edge.log ranges;

    location / {
        proxy_cache big;
        proxy_cache_valid 200 206 1h;
        add_header X-Cache $upstream_cache_status;
        proxy_pass http://127.0.0.1:8092;
    }

    location /far/ {
        proxy_cache big;
        proxy_cache_valid 200 206 1h;
        proxy_cache_max_range_offset 1048576;
        add_header X-Cache $upstream_cache_status;
        proxy_pass http://127.0.0.1:8092/;
    }
}
EOF
```

**`proxy_pass http://127.0.0.1:8092/;`** with a URI: `/far/two.bin` reaches the origin as `/two.bin`, as [[reverse-proxy-basics]] showed.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ -n "$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' http://static.example.test/far/ready.txt 2>/dev/null)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -r 4000000-4000099 -o /dev/null -w '%{http_code} %{size_download} %header{x-cache}\n' http://static.example.test/far/two.bin; tail -n 1 /var/log/nginx/origin.log; sudo grep -a -r -l -F 'two.bin' /var/cache/nginx/big | wc -l
206 100 MISS
206 100 range="bytes=4000000-4000099" - "GET /two.bin HTTP/1.1"
0
```
<!-- capture: 206 100 MISS (the status may be empty instead of MISS); the origin got the Range and sent 206 with 100 bytes; no cache file mentions two.bin -->

- **The origin's line**: `206 100 range="bytes=4000000-4000099"`. The range went through, and the origin sent 100 bytes, not 5 MB.
- **`0`**: no cache file holds `two.bin`. The next viewer who seeks there asks the origin again.

The offset trades origin traffic for speed: the start of each file, where most viewers are, is cached whole, and a seek far into a file that is not cached yet costs the origin a small request each time. A file already in the cache is still served from it. The other answer caches every part.

## The slice module

The [slice module](https://nginx.org/en/docs/http/ngx_http_slice_module.html) (1.9.8) "is a filter that splits a request into subrequests, each returning a certain range of response", for "more effective caching of big responses". It is not built by default; nginx.org's packages have it, as [[installing-and-running]] listed:

```console runnable
$ nginx -V 2>&1 | tr ' ' '\n' | grep slice
--with-http_slice_module
```

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`slice`](https://nginx.org/en/docs/http/ngx_http_slice_module.html#slice) | `slice size;` | `slice 0;` | `http`, `server`, `location` |

`slice` "sets the size of the slice. The zero value disables splitting responses into slices." With a size, nginx asks the origin for one slice at a time, `bytes=0-1048575`, then `bytes=1048576-2097151` and so on, each a separate subrequest with its own cache entry, and sends the pieces to the client as one response. The variable **`$slice_range`** holds the current slice's range "in HTTP byte range format, for example, `bytes=0-1048575`". Two lines make it work, both from the docs:

- **`proxy_set_header Range $slice_range;`**: the origin must be asked for that slice, and a caching location clears `Range` otherwise.
- **`$slice_range` in `proxy_cache_key`**: each slice is its own entry; without it, every slice would land in the same entry. The answers are 206, so `proxy_cache_valid` must allow 206.

The same file again, with a third location, `/sliced/`:

```sh runnable
sudo tee /etc/nginx/conf.d/slice.conf > /dev/null <<'EOF'
proxy_cache_path /var/cache/nginx/big levels=1:2 keys_zone=big:1m
                 max_size=500m inactive=1h use_temp_path=off;

log_format ranges '$status $body_bytes_sent range="$http_range" '
                  '$upstream_cache_status "$request"';

server {
    listen 127.0.0.1:8092;
    root /home/learner/lab/files;
    access_log /var/log/nginx/origin.log ranges;
}

server {
    listen 80;
    server_name static.example.test;
    access_log /var/log/nginx/edge.log ranges;

    location / {
        proxy_cache big;
        proxy_cache_valid 200 206 1h;
        add_header X-Cache $upstream_cache_status;
        proxy_pass http://127.0.0.1:8092;
    }

    location /far/ {
        proxy_cache big;
        proxy_cache_valid 200 206 1h;
        proxy_cache_max_range_offset 1048576;
        add_header X-Cache $upstream_cache_status;
        proxy_pass http://127.0.0.1:8092/;
    }

    location /sliced/ {
        slice 1m;
        proxy_cache big;
        proxy_cache_key $uri$is_args$args$slice_range;
        proxy_set_header Range $slice_range;
        proxy_cache_valid 200 206 1h;
        add_header X-Cache $upstream_cache_status;
        proxy_pass http://127.0.0.1:8092/;
    }
}
EOF
```

- **`slice 1m;`**: pieces of 1,048,576 bytes.
- **`proxy_cache_key $uri$is_args$args$slice_range;`**: the docs' key, the path, the query string if any, and the slice. `KEY: /sliced/big.binbytes=0-1048575` will be the first piece's line.
- **`proxy_set_header Range $slice_range;`** and **`proxy_cache_valid 200 206 1h;`** as above. No `proxy_cache_max_range_offset` here: with slices, a range costs a slice or two, and there is nothing to skip.

Download the whole file, compare it, and read both logs:

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ -n "$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' http://static.example.test/sliced/ready.txt 2>/dev/null)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 30 -o ~/lab/got.bin -w '%{http_code} %{size_download} %header{x-cache}\n' http://static.example.test/sliced/big.bin; cmp ~/lab/files/big.bin ~/lab/got.bin && echo identical; tail -n 5 /var/log/nginx/origin.log; tail -n 1 /var/log/nginx/edge.log
200 5000000 MISS
identical
206 1048576 range="bytes=0-1048575" - "GET /big.bin HTTP/1.1"
206 1048576 range="bytes=1048576-2097151" - "GET /big.bin HTTP/1.1"
206 1048576 range="bytes=2097152-3145727" - "GET /big.bin HTTP/1.1"
206 1048576 range="bytes=3145728-4194303" - "GET /big.bin HTTP/1.1"
206 805696 range="bytes=4194304-5242879" - "GET /big.bin HTTP/1.1"
200 5000000 range="" MISS "GET /sliced/big.bin HTTP/1.1"
```
<!-- capture: 200 5000000 MISS; identical; five 206 lines with those ranges and sizes; one edge line with 200 5000000 -->

- **`-o ~/lab/got.bin`** saves the body; **`cmp`** compares two files byte by byte and prints nothing when they are equal, so `identical` shows they are.
- **The client got one `200` of 5,000,000 bytes**. It asked for no range, so the slice module glued the pieces into one ordinary response.
- **The origin got five requests**, each `206` for 1 MB, the last for the 805,696 bytes left (5,000,000 - 4 x 1,048,576). The last range asks past the end of the file, and the origin answers what there is.
- **The edge logged one line**: the subrequests that fetched slices two to five are not logged (`log_subrequest` is off by default), and the cache status is the first slice's.

Five entries in the cache, one per slice:

```console runnable
$ sudo grep -a -r -h '^KEY: /sliced/big.bin' /var/cache/nginx/big | sort
KEY: /sliced/big.binbytes=0-1048575
KEY: /sliced/big.binbytes=1048576-2097151
KEY: /sliced/big.binbytes=2097152-3145727
KEY: /sliced/big.binbytes=3145728-4194303
KEY: /sliced/big.binbytes=4194304-5242879
```
<!-- capture: the five KEY lines -->

The key has no separator between the path and the range, as in the docs; add one, such as `$uri$is_args$args|$slice_range`, if you prefer readable keys. The whole file stored through `/`, under `KEY: http://127.0.0.1:8092/big.bin`, is another key: the two locations do not share entries.

### A range from one slice

A range in the middle of a file that is not cached yet:

```console runnable
$ curl -sS -m 10 -r 3000000-3000099 -o /dev/null -w '%{http_code} %{size_download} %header{x-cache}\n' http://static.example.test/sliced/three.bin; tail -n 1 /var/log/nginx/origin.log
206 100 MISS
206 1048576 range="bytes=2097152-3145727" - "GET /three.bin HTTP/1.1"
```
<!-- capture: 206 100 MISS; one origin request for bytes=2097152-3145727 -->

The range starts at byte 3,000,000. In nginx's source the first slice is the start rounded down to a multiple of the slice size: 3,000,000 / 1,048,576 is 2 and a bit, so the slice starts at 2 x 1,048,576 = 2,097,152 and ends at 3,145,727. That one slice holds the whole range, so the edge asked the origin for 1 MB, stored it, and cut 100 bytes out of it. The other four slices of `three.bin` will be fetched when someone asks for them.

And the whole of `big.bin` again:

```console runnable
$ a=$(wc -l < /var/log/nginx/origin.log); curl -sS -m 30 -o /dev/null -w '%{http_code} %{size_download} %header{x-cache}\n' http://static.example.test/sliced/big.bin; b=$(wc -l < /var/log/nginx/origin.log); echo "origin requests: $((b - a))"
200 5000000 HIT
origin requests: 0
```
<!-- capture: 200 5000000 HIT; 0 origin requests -->

**`wc -l <`** counts the origin log's lines before and after: no new line, every slice came from the cache.

## Choosing a size, and what breaks

**The slice size** is a trade. The docs warn that "a too low value may result in excessive memory usage and opening a large number of files": every slice is a subrequest and a cache file. A large slice fetches more than a seek needs, the problem of the first section in smaller form. One to a few megabytes suits video; the Azure Front Door CDN fetches large files from the origin in 8 MB chunks the same way, and its docs require the origin to answer those range requests with 206 and a `Content-Range`.

**The origin must support ranges.** In nginx's source, an answer that is not 206 to the main request switches slicing off and passes that answer through, so an origin that ignores `Range` sends the whole file, which is stored under the first slice's key. An answer that is not 206 to a later slice's subrequest is an error, `unexpected status code ... in slice response`, and the download breaks. labapp's `/bytes/N` ignores `Range`: slice nothing that comes from it.

**The file must not change under the slices.** Every slice carries the file's `ETag`. nginx compares each slice's ETag with the first one's, and a mismatch is an error, `etag mismatch in slice response`, which ends the response midway. That is what happens when the origin's file is replaced while old slices are still cached and new ones are fetched: the client gets a broken download. Publish a changed file under a new name, or remove all its slices at once (the fifth lesson finds them by their `KEY` lines). The same checks catch a `Content-Range` nginx cannot read (`invalid range in slice response`) or one without the full length (`no complete length in slice response`).

**Keep nginx current.** 1.31.3 fixed CVE-2026-60005, an uninitialized memory read with unnamed regex captures and `slice` or background cache updates, as [[proxy-caching]] noted, and 1.31.5 brought more slice bugfixes. The lab runs 1.31.8.

**Slices with locks.** A popular new file draws many requests for the same slices at once; `proxy_cache_lock` from [[proxy-caching]] works per key, so per slice, and lets one request fetch each.

```console runnable
$ sudo rm /etc/nginx/conf.d/slice.conf ~/lab/got.bin; sudo nginx -s reload
```

```mistakes
- **Caching large files whole.** A 100-byte range fetches and stores the whole file first; slice them, or let far ranges through with `proxy_cache_max_range_offset`.
- **`slice` without `proxy_set_header Range $slice_range`.** The cache clears `Range`, every subrequest gets the whole file, and the module fails with `unexpected status code`.
- **`slice` without `$slice_range` in the key.** All slices share one entry, and the pieces come back wrong.
- **`proxy_cache_valid 200` only.** Slices are 206 answers; without 206 in the list and without a lifetime from the origin, nothing is stored.
- **Replacing a file in place behind a sliced cache.** Old and new slices have different ETags, and downloads break with `etag mismatch`; publish under a new name or remove every slice.
- **A tiny slice size.** Thousands of subrequests and files per large download.
```

## Practice

```quiz
id: sl-why-whole
question: "A location caches with `proxy_cache` and no `slice`. A client asks for bytes 0-99 of a 2 GB file nobody has asked for. What does the origin see?"
options:
  - "A request for bytes 0-99"
  - text: "A request for the whole file, without a Range header"
    correct: true
  - "A request for the first megabyte"
  - "Nothing: nginx answers 416"
explain: "A caching location clears Range and If-Range to store whole responses, then cuts the range from the stored file."
```

```quiz
id: sl-offset
question: "With `proxy_cache_max_range_offset 1048576;`, a client asks for `bytes=5000000-5000099` of a file that is not cached. What happens?"
options:
  - text: "The range is passed to the origin and the answer is not cached"
    correct: true
  - "nginx fetches and caches the whole file"
  - "nginx answers 416"
  - "nginx fetches the first 1 MB"
explain: "Ranges that start beyond the offset go straight through, uncached."
```

```quiz
id: sl-which-slice
question: "With `slice 1m;`, a client asks for `bytes=2500000-2500099`. Which range does nginx ask the origin for?"
options:
  - "bytes=2500000-2500099"
  - text: "bytes=2097152-3145727"
    correct: true
  - "bytes=0-1048575"
  - "bytes=2500000-3548575"
explain: "The start is rounded down to a multiple of 1,048,576: 2 x 1,048,576 = 2,097,152, and the slice is 1 MB long."
```

```quiz
id: sl-lines
question: "Which lines does the slice module need besides `slice` and `proxy_cache`?"
options:
  - text: "`proxy_set_header Range $slice_range;`"
    correct: true
  - text: "`$slice_range` in `proxy_cache_key`"
    correct: true
  - text: "206 in `proxy_cache_valid`, unless the origin sends a lifetime"
    correct: true
  - "`proxy_force_ranges on;`"
explain: "The origin must be asked for each slice, each slice needs its own key, and slices are 206 answers."
```

```quiz
id: sl-etag
question: "A sliced video is replaced at the origin while some of its slices are cached. What can a client see?"
options:
  - "The new video, at once"
  - "The old video, complete"
  - text: "A download that breaks, with `etag mismatch in slice response` in the error log"
    correct: true
  - "A 304 Not Modified"
explain: "Old cached slices and newly fetched ones carry different ETags, and nginx stops the response."
```

```task
id: sl-video
title: "Slice a video"
goal: |
  The setup starts an origin on `127.0.0.1:8093` that serves `~/lab/media`, with `movie.bin` (3,500,000 bytes), and logs each request's status, size and `Range` header in `/var/log/nginx/media-origin.log`.

  Write `/etc/nginx/conf.d/video.conf`: a cache in `/var/cache/nginx/video` (levels `1:2`, keys zone `video` of 1 MB, `use_temp_path=off`) and a server for `static.example.test` on port 80 that passes every request to the origin through that cache, in slices of 512 KB, keeps 200 and 206 answers for an hour, and adds an `X-Cache` header with the cache status. Reload nginx.
hints:
  - "`slice 512k;` in the location."
  - "`proxy_cache_key $uri$is_args$args$slice_range;`, `proxy_set_header Range $slice_range;` and `proxy_cache_valid 200 206 1h;`, then `proxy_pass http://127.0.0.1:8093;`."
setup: |
  sudo rm -f /etc/nginx/conf.d/slice.conf
  mkdir -p /home/learner/lab/media
  [ "$(stat -c %s /home/learner/lab/media/movie.bin 2>/dev/null)" = 3500000 ] || python3 -c 'import sys; sys.stdout.buffer.write(bytes(i % 251 for i in range(3500000)))' > /home/learner/lab/media/movie.bin
  sudo tee /etc/nginx/conf.d/media-origin.conf > /dev/null <<'EOF'
  log_format mediarange '$status $body_bytes_sent range="$http_range" "$request"';

  server {
      listen 127.0.0.1:8093;
      root /home/learner/lab/media;
      access_log /var/log/nginx/media-origin.log mediarange;
  }
  EOF
  sudo nginx -s reload
checks:
  - name: "A full download is identical to the file"
    run: |
      t=$(mktemp)
      curl -sS -m 20 -o "$t" "http://static.example.test/movie.bin?full=$(date +%s%N)"
      if cmp -s "$t" /home/learner/lab/media/movie.bin; then echo identical; else echo "differs: $(stat -c %s "$t") bytes received"; fi
      rm -f "$t"
    expect: identical
    within: 30
  - name: "The origin is asked for 512 KB slices"
    run: |
      t=$(date +%s%N)
      curl -sS -m 20 -o /dev/null "http://static.example.test/movie.bin?s=$t"
      grep -F "\"GET /movie.bin?s=$t " /var/log/nginx/media-origin.log | sed 's/^\([0-9]*\) \([0-9]*\) range="\([^"]*\)".*/\1 \2 \3/'
    expect: |
      206 524288 bytes=0-524287
      206 524288 bytes=524288-1048575
      206 524288 bytes=1048576-1572863
      206 524288 bytes=1572864-2097151
      206 524288 bytes=2097152-2621439
      206 524288 bytes=2621440-3145727
      206 354272 bytes=3145728-3670015
    within: 30
  - name: "A range in the middle is answered right, from one slice"
    run: |
      t=$(date +%s%N); a=$(mktemp); b=$(mktemp)
      curl -sS -m 10 -r 2000000-2000099 -o "$a" "http://static.example.test/movie.bin?r=$t"
      tail -c +2000001 /home/learner/lab/media/movie.bin | head -c 100 > "$b"
      if cmp -s "$a" "$b"; then echo "bytes right"; else echo "bytes differ ($(stat -c %s "$a") received)"; fi
      grep -F "\"GET /movie.bin?r=$t " /var/log/nginx/media-origin.log | sed 's/^\([0-9]*\) \([0-9]*\) range="\([^"]*\)".*/\1 \2 \3/'
      rm -f "$a" "$b"
    expect: |
      bytes right
      206 524288 bytes=1572864-2097151
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/video.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/video levels=1:2 keys_zone=video:1m use_temp_path=off;

  server {
      listen 80;
      server_name static.example.test;

      location / {
          slice 512k;
          proxy_cache video;
          proxy_cache_key $uri$is_args$args$slice_range;
          proxy_set_header Range $slice_range;
          proxy_cache_valid 200 206 1h;
          add_header X-Cache $upstream_cache_status;
          proxy_pass http://127.0.0.1:8093;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
