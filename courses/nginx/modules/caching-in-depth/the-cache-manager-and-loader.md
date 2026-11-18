---
id: the-cache-manager-and-loader
title: "The cache manager and the cache loader"
summary: "Workers only add to a cache; two other processes keep it in shape. Fill a cache past its max_size and watch the cache manager delete the least recently used files within seconds, counted in disk blocks, and watch inactive remove a fresh item nobody asks for. Read the manager's rounds in manager_files, manager_threshold and manager_sleep. Then restart nginx, get a HIT before the cache loader has read the disk, read the loader's log line, and size its loader_ parameters for a cache of a million files."
minutes: 40
objectives:
  - "Fill a cache past `max_size` and show the cache manager remove the least recently used files"
  - "Explain why a cache's size is counted in disk blocks, and how often the manager wakes"
  - "Show `inactive` removing a response that is still fresh"
  - "Read and tune `manager_files`, `manager_threshold` and `manager_sleep`, and say what the manager does when the keys zone is full"
  - "Restart nginx, get a HIT before the cache loader runs, and read the loader's log line"
  - "Size `loader_files`, `loader_threshold` and `loader_sleep` for a large cache, and name the Plus-only purger"
sources:
  - title: "nginx: proxy_cache_path"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_path
  - title: "nginx: proxy_cache_valid"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_valid
  - title: "nginx source: src/http/ngx_http_file_cache.c (the manager, the loader, the watermark, the cold cache)"
    url: https://raw.githubusercontent.com/nginx/nginx/master/src/http/ngx_http_file_cache.c
  - title: "nginx source: src/os/unix/ngx_process_cycle.c (the cache manager and loader processes)"
    url: https://raw.githubusercontent.com/nginx/nginx/master/src/os/unix/ngx_process_cycle.c
  - title: "nginx source: src/http/ngx_http_cache.h (the cache node and the shared state)"
    url: https://raw.githubusercontent.com/nginx/nginx/master/src/http/ngx_http_cache.h
---

## Who keeps a cache in shape

[[what-nginx-is]] met two processes the master starts as soon as a configuration has a `proxy_cache_path`, and [[proxy-caching]] filled a cache and read its files. This lesson watches those two processes at work.

The jobs are split three ways:

| Process | What it does to the cache |
| --- | --- |
| **Workers** | Look a key up in the keys zone, read the file on a HIT, write a new file on a MISS. They never delete anything to keep the cache small, with one exception at the end of the next sections: a keys zone with no room left |
| **Cache manager** | Runs all the time. Deletes items nobody asked for during `inactive`, and deletes the least recently used items while the cache is over `max_size` or the disk has less than `min_free` free |
| **Cache loader** | Runs once after a start. Reads what is already on disk into the keys zone, then exits |

One manager and one loader serve every cache of the configuration, however many `proxy_cache_path` lines there are.

## A cache that is too small on purpose

The back end is app1, as in [[reverse-proxy-basics]]:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

Two caches, one tiny on purpose and one that forgets quickly:

```sh runnable
sudo tee /etc/nginx/conf.d/small.conf > /dev/null <<'EOF'
proxy_cache_path /var/cache/nginx/small levels=1:2 keys_zone=small:1m
                 max_size=1m inactive=10m;
proxy_cache_path /var/cache/nginx/brief levels=1:2 keys_zone=brief:1m
                 inactive=20s;

server {
    listen 80;
    server_name example.test;

    proxy_cache_valid 200 10m;
    add_header X-Cache $upstream_cache_status;

    location / {
        proxy_cache small;
        proxy_pass http://127.0.0.1:8081;
    }

    location /brief/ {
        proxy_cache brief;
        proxy_pass http://127.0.0.1:8081/;
    }
}
EOF
```

- **`/var/cache/nginx/small`** with **`max_size=1m`**: at most 1 MB on disk, far too small for real use, so that five responses of 300,000 bytes overflow it.
- **`/var/cache/nginx/brief`** with **`inactive=20s`**: items nobody asks for during 20 seconds are removed, fresh or not. It has no `max_size`.
- **`proxy_cache_valid 200 10m;`** at server level: app1's `/bytes/N` sends no `Cache-Control`, so this line is what lets nginx keep its answers, for 10 minutes. [[proxy-caching]] reads the rules. Both locations inherit it, and the `add_header` line too.
- **`location /brief/`** with **`proxy_pass http://127.0.0.1:8081/;`**: the URI in `proxy_pass` replaces the matched prefix, so `/brief/bytes/1000` reaches app1 as `/bytes/1000`, as [[reverse-proxy-basics]] showed.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ -n "$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' http://example.test/health 2>/dev/null)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ps -o args= -C nginx | grep cache
nginx: cache manager process
nginx: cache loader process
```
<!-- capture: one manager and one loader for the two caches; old workers may still show for a moment -->

The loop waits, ten seconds at most, until `example.test` answers with an `X-Cache` header, that is until the new workers serve it. `ps -o args= -C nginx` prints the command line of every process named `nginx` with no header, and `grep cache` keeps the two cache processes: **one manager and one loader for both caches**.

## Over max_size

Five different responses of 300,000 bytes each:

```console runnable
$ for n in 1 2 3 4 5; do curl -sS -m 10 -o /dev/null -w "$n %header{x-cache} %{size_download}\n" "http://example.test/bytes/300000?n=$n"; done; sudo find /var/cache/nginx/small -type f | wc -l
1 MISS 300000
2 MISS 300000
3 MISS 300000
4 MISS 300000
5 MISS 300000
5
```
<!-- capture: five MISSes of 300000 bytes; usually 5 files, fewer if the manager woke during the loop -->

- **`?n=$n`**: app1 ignores the query string, but it is part of the key, so each request is a different item.
- **`%{size_download}`**: the number of body bytes curl received.
- **`5`**: five files, about 1.5 MB, half again the `max_size`. The workers stored all five without a look at the size: keeping it is not their job.

Now wait for the manager, at most 30 seconds:

```console runnable
$ i=0; until [ "$(sudo find /var/cache/nginx/small -type f | wc -l)" -le 3 ] || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done; echo "after ${i}s"; sudo grep -a -r -h '^KEY: ' /var/cache/nginx/small | sort
after 6s
KEY: http://127.0.0.1:8081/bytes/300000?n=3
KEY: http://127.0.0.1:8081/bytes/300000?n=4
KEY: http://127.0.0.1:8081/bytes/300000?n=5
```
<!-- capture: the wait is under 10 s; the three keys left are n=3, n=4 and n=5 -->

- **`find ... | wc -l`** counts the files, and the loop stops once there are three or fewer.
- **`grep -a -r -h '^KEY: '`**: `-r` reads every file under the directory, `-a` treats the binary files as text, and `-h` prints the matching lines without the file names. Every cache file has its `KEY:` line, as [[proxy-caching]] showed.
- **n=1 and n=2 are gone**: they were the **least recently used**, the two nobody had asked for the longest. The manager deleted from the oldest end until the cache was under `max_size`, and stopped.
- **after a few seconds**: the manager is not told when a worker stores a file. It wakes on a timer, and in nginx's source that timer never runs longer than 10 seconds, so a cache over its size is trimmed within about 10 seconds.

Why three files and not four? Four would be 1,200,000 bytes of bodies, over 1 MB already. But nginx does not count bodies, it counts the disk space each file takes:

```console runnable
$ f=$(sudo find /var/cache/nginx/small -type f | head -n 1); sudo stat -c '%s bytes, %b blocks of %B bytes' "$f"; stat -f -c 'block size %S' /var/cache/nginx
300626 bytes, 592 blocks of 512 bytes
block size 4096
```
<!-- capture: the file is a little over 300000 bytes (header, KEY line and the response's own header lines); its blocks times 512 is a multiple of 4096 -->

- **`stat -c FORMAT`**: `%s` is the file's length, `%b` the number of blocks it occupies and `%B` the size of those blocks, 512. **`stat -f`** reports on the file system instead of the file, and `%S` is its block size.
- A file of 300,626 bytes occupies 592 blocks of 512 bytes, 303,104 bytes: 74 blocks of the file system's 4,096. The cache counts every file this way, in whole file system blocks, which is the space it really takes. Three files take 909,312 bytes, under the 1,048,576 of `max_size=1m`; four would take 1,212,416.

A cache of many small files therefore takes more room than its bodies suggest: a 200-byte response still takes a whole 4,096-byte block.

## inactive at work

`/brief/` keeps a response 10 minutes by `proxy_cache_valid`, but forgets it after 20 seconds without a request:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%header{x-cache}\n' http://example.test/brief/bytes/1000; curl -sS -m 10 -o /dev/null -w '%header{x-cache}\n' http://example.test/brief/bytes/1000; i=0; until [ -z "$(sudo find /var/cache/nginx/brief -type f)" ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; echo "gone after ${i}s"; curl -sS -m 10 -o /dev/null -w '%header{x-cache}\n' http://example.test/brief/bytes/1000
MISS
HIT
gone after 24s
MISS
```
<!-- capture: MISS, HIT, the file gone 20 to 30 s after the HIT, then MISS -->

- **MISS, HIT**: stored, then served from the cache.
- **gone after about 20 to 30 seconds**: the HIT was its last use, so its `inactive` deadline was 20 seconds after it; the manager deleted it at its next wake after that. The response was still fresh for nine more minutes: `inactive` does not care.
- **MISS** again: the next request had to ask app1.

Each key in the zone has a deadline, the time of its last use plus `inactive`, and the manager keeps the keys in order of last use. At each wake it deletes from the old end every key past its deadline, then trims for `max_size`.

## The manager's rounds

The manager must not stall the disk the workers are reading. It works in rounds:

| Parameter (since 1.11.5) | Default | Meaning |
| --- | --- | --- |
| **`manager_files=number`** | 100 | Delete at most this many files in one round |
| **`manager_threshold=time`** | 200ms | End a round once it has worked this long |
| **`manager_sleep=time`** | 50ms | Pause between two rounds |

With the defaults the manager deletes at most 100 files, then rests 50 ms, so it cannot delete much more than 2,000 files a second. When nothing is over its limit, it sleeps until the next key's deadline, never longer than 10 seconds.

Two ways to tune it:

- **A cache that fills fast with small files** (thumbnails, API answers) can outrun 2,000 deletions a second and overshoot `max_size` by a lot. `manager_files=1000 manager_threshold=500ms` lets each round do more.
- **A cache on a slow or shared disk** suffers from bursts of deletions. `manager_files=20 manager_sleep=200ms` spreads them out, and the cache may stay over `max_size` a little longer.

```nginx
proxy_cache_path /var/cache/nginx/thumbs levels=1:2 keys_zone=thumbs:50m
                 max_size=10g manager_files=1000 manager_threshold=500ms manager_sleep=50ms;
```

### When the keys zone is full

`max_size` and `min_free` are about disk space; the **keys zone** has its own limit, about 8,000 keys per megabyte. When a worker needs a new key and the zone has no room, it does not wait for the manager: it deletes the least recently used item itself, at once, and tries again. In nginx's source it also sets a **watermark** at seven eighths of the number of keys at that moment, and from then on the manager keeps the number of keys below it, so the zone keeps some room free. If even that fails, the worker logs `could not allocate node` at `alert`, as [[proxy-caching]] said. A zone that fills means `max_size` is never the limit that acts: size `keys_zone` for the number of items, and let `max_size` limit the disk.

## A restart, and the cache loader

A reload keeps the keys zone in shared memory. A **restart** (stop, then start) loses it: the new master creates an empty zone, while the files are still on disk. Stop and start nginx:

```console runnable
$ sudo nginx -s quit; i=0; while [ -e /run/nginx.pid ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; sudo nginx; i=0; until curl -s -m 2 -o /dev/null http://example.test/health || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ps -o args= -C nginx | grep cache; curl -sS -m 10 -o /dev/null -w '%header{x-cache}\n' 'http://example.test/bytes/300000?n=5'
nginx: cache manager process
nginx: cache loader process
HIT
```
<!-- capture: the loader is still there (it waits a minute); n=5 is a HIT although the zone is new -->

- **`sudo nginx -s quit`** stops the master gracefully, and the loop waits, ten seconds at most, until it has removed its pid file, the way [[installing-and-running]] stopped a private nginx. **`sudo nginx`** starts a new master, as the lab's start-up did; the second loop waits until it answers.
- **`cache loader process`**: the new loader, which waits a minute before it starts reading.
- **HIT**: the zone is empty, yet n=5 came from the cache. A new zone is marked **cold**, and in nginx's source a worker that finds no key in a cold zone does not give up: it looks for the file on disk itself, checks its `KEY` line and its lifetime, and serves it. So a restart costs no MISSes for files that are still fresh.

A minute after the start, the loader reads the rest:

```console runnable
$ i=0; while ps -C nginx -o args= | grep -q 'cache loader' && [ $i -lt 90 ]; do i=$((i+1)); sleep 1; done; grep -E 'http file cache|cache loader process' /var/log/nginx/error.log | tail -n 3
2026/11/16 10:41:02 [notice] 2104#2104: http file cache: /var/cache/nginx/small 0.867M, bsize: 4096
2026/11/16 10:41:02 [notice] 2104#2104: http file cache: /var/cache/nginx/brief 0.000M, bsize: 4096
2026/11/16 10:41:02 [notice] 2010#2010: cache loader process 2104 exited with code 0
```
<!-- capture: one "http file cache" line per cache, small at 0.867M (3 x 74 blocks of 4096), brief at 0.000M, then the loader's exit with code 0 -->

- **`http file cache: /var/cache/nginx/small 0.867M, bsize: 4096`**: the loader walked the directory, added every file's key to the zone, and logged the cache's size, in MB of whole blocks of `bsize` bytes: 3 x 74 x 4,096 bytes is 0.867 MB. The n=5 HIT had already added its own key; the loader adds only what is missing.
- **`brief 0.000M`**: that cache's file was gone already.
- **`exited with code 0`**: the loader's work is done; the zone is no longer cold, and a key missing from it now means a MISS without a look at the disk.

The loader takes the key from each file's name, the MD5 that [[proxy-caching]] computed, and gives every item it loads a fresh `inactive` deadline from the moment it loads it. Until it has finished, the manager does not know the files it has not reached: their space is not counted, so a cache can be over `max_size` for as long as the loading takes.

A reload starts a loader too, but the zone it finds is not cold, so it exits after its minute without reading anything and logs no `http file cache` line. Keep nothing but cache files in a cache directory: the loader and the manager treat everything in it as theirs.

### Sizing the loader

| Parameter | Default | Meaning |
| --- | --- | --- |
| **`loader_files=number`** | 100 | Load at most this many files in one round |
| **`loader_threshold=time`** | 200ms | End a round once it has worked this long |
| **`loader_sleep=time`** | 50ms | Pause between two rounds |

With the defaults, a cache of a million files takes at least 10,000 rounds and 10,000 pauses of 50 ms: more than 500 seconds of pauses alone, over eight minutes, during which `max_size` holds only for the files already loaded. Bigger rounds load faster and load the disk harder at start:

```nginx
proxy_cache_path /var/cache/nginx/video levels=1:2 keys_zone=video:200m
                 max_size=500g loader_files=1000 loader_threshold=500ms loader_sleep=20ms;
```

NGINX Plus adds a third process, the **cache purger** (`purger=on`), which [[proxy-caching]] named: it walks the cache like the loader and deletes the entries a wildcard `proxy_cache_purge` matched. Its `purger_files`, `purger_threshold` and `purger_sleep` work like the manager's. The open-source ways to the same result are this module's fifth lesson.

```console runnable
$ sudo rm /etc/nginx/conf.d/small.conf; sudo nginx -s reload
```

```mistakes
- **Expecting `max_size` to hold at every moment.** Workers store first; the manager trims within about 10 seconds, at most around 2,000 files a second with the defaults.
- **Counting a cache by its bodies.** Every file takes whole disk blocks; many small responses take far more room than their bytes.
- **Taking `inactive` for a lifetime.** A fresh item nobody asks for during `inactive` is deleted anyway.
- **A keys zone too small for the number of items.** The workers then evict on every store, whatever `max_size` says.
- **Restarting nginx to clear the cache.** The files survive, and a cold zone serves them as HITs. Removing entries is the fifth lesson's job.
- **Keeping other files in a cache directory.** The loader and the manager treat the directory as theirs.
```

## Practice

```quiz
id: cm-wake
question: "Five responses push a cache over its `max_size`. When are files removed?"
options:
  - "At once, by the worker that stored the fifth response"
  - text: "Within about 10 seconds, when the cache manager next wakes"
    correct: true
  - "When the cache loader next runs"
  - "At the next reload"
explain: "Workers store without looking at the size; the manager wakes at least every 10 seconds and deletes the least recently used files until the cache is under max_size."
```

```quiz
id: cm-lru
question: "Which items does the cache manager delete when the cache is over `max_size`?"
options:
  - "The largest files first"
  - "The items closest to the end of their lifetime"
  - text: "The least recently used items, until the cache is under max_size"
    correct: true
  - "A random sample"
explain: "The zone keeps its keys in order of last use, and the manager deletes from the oldest end."
```

```quiz
id: cm-blocks
question: "On a file system with 4,096-byte blocks, how much of `max_size` does a cached response of 200 bytes use?"
options:
  - "200 bytes"
  - "200 bytes plus its header"
  - text: "One whole block, 4,096 bytes"
    correct: true
  - "Nothing until the loader counts it"
explain: "nginx counts each file by the disk space it occupies, in whole blocks of the file system."
```

```quiz
id: cm-cold
question: "nginx was restarted ten seconds ago, and the cache loader has not started reading. A client asks for a URL whose fresh response is on disk. What does it get?"
options:
  - "A MISS: the keys zone is empty"
  - "A 503 until the loader is done"
  - text: "A HIT: in a cold zone the worker looks for the file on disk itself"
    correct: true
  - "A STALE response"
explain: "A new zone is cold until the loader finishes, and a lookup that finds no key in a cold zone checks the disk."
```

```quiz
id: cm-loader-math
question: "A cache holds 2 million files and keeps the default `loader_files` and `loader_sleep`. At least how long does the loader spend just pausing between rounds?"
options:
  - "About 2 seconds"
  - "About 100 seconds"
  - text: "About 1,000 seconds, nearly 17 minutes"
    correct: true
  - "No time: it loads in one pass"
explain: "100 files a round makes 20,000 rounds, and 20,000 pauses of 50 ms are 1,000 seconds."
```

```quiz
id: cm-plus
question: "Which cache process exists only in NGINX Plus?"
options:
  - "The cache manager"
  - "The cache loader"
  - text: "The cache purger"
    correct: true
  - "The cache updater"
explain: "purger=on and its purger_ parameters go with Plus's proxy_cache_purge; the manager and loader are open source."
```

```task
id: cm-media
title: "A cache with tuned processes"
goal: |
  Write `/etc/nginx/conf.d/media.conf` with:

  - a cache in `/var/cache/nginx/media` with `levels=1:2`, a keys zone named `media` of 2 MB, at most 1 MB on disk, items removed after one hour without a request, a cache manager that deletes at most 20 files a round and pauses 100 ms between rounds, and a cache loader that loads 500 files a round for at most 300 ms;
  - a server for `static.example.test` on port 80 that passes every request to app1 (`127.0.0.1:8081`) through that cache, keeps 200 responses for one hour, and adds an `X-Cache` header with the cache status.

  Reload nginx. The checks fill the cache past 1 MB and wait for the manager to trim it.
hints:
  - "All the cache settings are parameters of one `proxy_cache_path` line: `max_size=1m inactive=1h manager_files=20 manager_sleep=100ms loader_files=500 loader_threshold=300ms`."
  - "In the location: `proxy_cache media;`, `proxy_cache_valid 200 1h;`, `add_header X-Cache $upstream_cache_status;` and `proxy_pass http://127.0.0.1:8081;`."
setup: |
  nlab backends 1 > /dev/null
checks:
  - name: "The cache has the parameters asked for"
    run: |
      sudo nginx -T 2>/dev/null | tr '\n\t' '  ' | grep -o 'proxy_cache_path  */var/cache/nginx/media[^;]*' | tr ' ' '\n' | grep -x -e 'levels=1:2' -e 'keys_zone=media:2m' -e 'max_size=1m' -e 'inactive=1h' -e 'manager_files=20' -e 'manager_sleep=100ms' -e 'loader_files=500' -e 'loader_threshold=300ms' | sort
    expect: |
      inactive=1h
      keys_zone=media:2m
      levels=1:2
      loader_files=500
      loader_threshold=300ms
      manager_files=20
      manager_sleep=100ms
      max_size=1m
  - name: "A second request is a HIT (then the check stores six 300 kB responses)"
    run: |
      u="http://static.example.test/bytes/300000?t=$(date +%s%N)"
      curl -sS -m 10 -o /dev/null "$u"; s=$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' "$u")
      for n in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null "$u&n=$n"; done
      echo "second request: $s"
    expect: "second request: HIT"
    within: 30
  - name: "The cache manager brings the cache back under 1 MB"
    run: |
      sudo find /var/cache/nginx/media -type f -printf '%b\n' 2>/dev/null | awk '{ n++; b += $1 * 512 } END { if (n > 0 && b <= 1048576) print "trimmed under 1 MB"; else print n + 0 " files, " b + 0 " bytes on disk" }'
    expect: "trimmed under 1 MB"
    within: 45
solution: |
  sudo tee /etc/nginx/conf.d/media.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/media levels=1:2 keys_zone=media:2m
                   max_size=1m inactive=1h manager_files=20 manager_sleep=100ms
                   loader_files=500 loader_threshold=300ms;

  server {
      listen 80;
      server_name static.example.test;

      location / {
          proxy_cache media;
          proxy_cache_valid 200 1h;
          add_header X-Cache $upstream_cache_status;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
