---
id: invalidation-without-purge
title: "Invalidation without purge"
summary: "NGINX Plus removes cache entries over HTTP with proxy_cache_purge; the open-source nginx has no such directive and refuses it. It has files, though, and a key that names them. Delete one entry by the MD5 of its key, find every variant and every key under a prefix by the KEY line, and see how nginx copes with a file that vanished under it. Then the ways that never delete anything: a version in the key, versioned file names that reach every cache on the way, and the refresh and short lifetimes of the module before. Last, the third-party ngx_cache_purge module and what it costs to run."
minutes: 40
objectives:
  - "Read what NGINX Plus's `proxy_cache_purge` and its `fastcgi_`, `uwsgi_` and `scgi_` twins do, and see the open-source nginx refuse it"
  - "Delete one cache entry by the MD5 of its key, and explain what nginx does on the next request"
  - "Find and delete every variant of a key, or every key under a prefix, by the files' KEY lines"
  - "Invalidate a whole cache at once with a version in `proxy_cache_key`, and know what happens to the old files"
  - "Choose between deleting, refreshing, short lifetimes, version keys, versioned file names and the third-party ngx_cache_purge module"
sources:
  - title: "nginx: proxy_cache_purge (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_purge
  - title: "nginx: proxy_cache_path (the purger parameters)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_path
  - title: "nginx: fastcgi_cache_purge (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_cache_purge
  - title: "nginx: uwsgi_cache_purge (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_uwsgi_module.html#uwsgi_cache_purge
  - title: "nginx: scgi_cache_purge (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_scgi_module.html#scgi_cache_purge
  - title: "nginx source: src/http/ngx_http_file_cache.c (opening, and deleting, cache files)"
    url: https://raw.githubusercontent.com/nginx/nginx/master/src/http/ngx_http_file_cache.c
  - title: "ngx_cache_purge, the original third-party module"
    url: https://github.com/FRiCKLE/ngx_cache_purge
  - title: "ngx_cache_purge, the maintained fork"
    url: https://github.com/nginx-modules/ngx_cache_purge
  - title: "Amazon CloudFront: invalidating files, and versioned file names"
    url: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/Invalidation.html
---

## What NGINX Plus does

NGINX Plus, the commercial edition, removes entries over HTTP. The docs' example:

```nginx
map $request_method $purge_method {
    PURGE   1;
    default 0;
}

server {
    location / {
        proxy_pass http://backend;
        proxy_cache cache_zone;
        proxy_cache_key $uri;
        proxy_cache_purge $purge_method;
    }
}
```

- **`proxy_cache_purge string ...;`** (1.5.7, Plus only): when at least one of its values is not empty and not `0`, the request is a purge request, and the entry with the request's cache key is removed. A success answers **`204 No Content`**.
- **The `map`** makes `$purge_method` `1` for the made-up method `PURGE` and `0` for everything else, so `curl -X PURGE http://site/page` purges `/page` and a GET is served as usual. A real configuration also limits who may purge, with a `geo` block or `allow` and `deny`.
- **A key ending in `*`** removes every entry whose key starts with the rest. Those entries stay on disk until they expire from inactivity, a client asks for them, or the **purger** finds them: the `purger=on` parameter of `proxy_cache_path` (1.7.12, Plus only), with `purger_files`, `purger_threshold` and `purger_sleep`, a process that walks the cache in rounds like the cache manager.

`fastcgi_cache_purge`, `uwsgi_cache_purge` and `scgi_cache_purge` are the same for the other caches, also Plus only. The open-source nginx does not know the directive:

```sh runnable
sudo tee /etc/nginx/conf.d/purge.conf > /dev/null <<'EOF'
map $request_method $purge_method {
    PURGE   1;
    default 0;
}

server {
    listen 80;
    server_name api.example.test;

    location / {
        proxy_pass http://127.0.0.1:8081;
        proxy_cache_purge $purge_method;
    }
}
EOF
```

```console runnable
$ sudo nginx -t; sudo rm /etc/nginx/conf.d/purge.conf
nginx: [emerg] unknown directive "proxy_cache_purge" in /etc/nginx/conf.d/purge.conf:12
nginx: configuration file /etc/nginx/nginx.conf test failed
```
<!-- capture: unknown directive, the file and line 12, test failed -->

**`unknown directive`**: no module in this build defines it, so the test fails and nothing is reloaded. The file is removed at once. The rest of the lesson gets the same results with what the open-source nginx has: files whose names come from the key.

## A cache to invalidate

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/inv.conf > /dev/null <<'EOF'
proxy_cache_path /var/cache/nginx/inv levels=1:2 keys_zone=inv:10m inactive=1h;

server {
    listen 80;
    server_name www.example.test;

    location / {
        proxy_pass http://127.0.0.1:8081;
        proxy_cache inv;
        proxy_cache_key $scheme://$host$request_uri;
        proxy_cache_valid 200 1h;
        add_header X-Cache $upstream_cache_status;
    }
}
EOF
```

- **`proxy_cache_key $scheme://$host$request_uri;`**: a key you can write down for any URL: `http://www.example.test/news/1` for `/news/1`.
- **`proxy_cache_valid 200 1h;`**: app1's echo pages send no lifetime, so they are kept an hour. Nothing expires during the lesson: whatever leaves the cache, you removed.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ -n "$(curl -sS -m 10 -o /dev/null -w '%header{x-cache}' http://www.example.test/probe 2>/dev/null)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /news/1 /news/1 /news/2 /shop/1; do printf '%s ' "$p"; curl -sS -m 10 -o /dev/null -w '%header{x-cache}\n' "http://www.example.test$p"; done
/news/1 MISS
/news/1 HIT
/news/2 MISS
/shop/1 MISS
```
<!-- capture: MISS, HIT, MISS, MISS -->

The loop waits until `/probe` comes back with an `X-Cache` header, the sign that the new server answers. Four entries are now stored, `/probe` among them.

## Delete one entry by its key

[[proxy-caching]] found an entry's file from its key: the MD5 of the key names the file, and `levels=1:2` takes the directories from the end of the name. A small script turns that into a delete:

```sh runnable
mkdir -p ~/lab
tee ~/lab/forget > /dev/null <<'EOF'
# forget KEY: delete the cached file of one key from /var/cache/nginx/inv (levels=1:2)
h=$(printf '%s' "$1" | md5sum | cut -c1-32)
sudo rm -v "/var/cache/nginx/inv/$(echo "$h" | cut -c32)/$(echo "$h" | cut -c30-31)/$h"
EOF
```

- **`printf '%s' "$1" | md5sum | cut -c1-32`**: the MD5 of the key, with no newline after it, as 32 hex digits.
- **`cut -c32`** and **`cut -c30-31`**: the last character, the first-level directory, and the two before it, the second level.
- **`sudo rm -v`**: the files are nginx's; `-v` prints what was removed.

```console runnable
$ sh ~/lab/forget 'http://www.example.test/news/1'
removed '/var/cache/nginx/inv/3/2a/c4e1b9d0a8f7e6d5c4b3a291f0e8d2a3'

$ for p in /news/1 /news/1 /news/2; do printf '%s ' "$p"; curl -sS -m 10 -o /dev/null -w '%header{x-cache}\n' "http://www.example.test$p"; done
/news/1 MISS
/news/1 HIT
/news/2 HIT
```
<!-- capture: the removed path (its hash is the MD5 of the key; the hex above is a placeholder); then MISS, HIT for /news/1 and HIT for /news/2 -->

`/news/1` went back to app1 once and was stored again; `/news/2` was not touched. No reload, no restart.

What nginx did: the keys zone still had an entry for `/news/1`, so nginx tried to open its file, got "No such file or directory", took the entry's size off the cache's total, and treated the request as a `MISS`. The answer was then stored under the same name. Three things to know:

- **A request already reading the file finishes.** On Linux, a deleted file stays readable for whoever has it open.
- **`open_file_cache`** ([[serving-static-content]]) also caches the descriptors of cache files when it is on in the location. With it, a deleted file can keep being served until `open_file_cache_valid` passes. It is off by default.
- **Nobody asks for it again.** The entry then stays in the keys zone, marked as having a file, until `inactive` or `max_size` makes the cache manager remove it. The manager then deletes the file itself, finds it gone, and logs a `crit` line, `unlink() "/var/cache/nginx/inv/..." failed (2: No such file or directory)`. It is harmless, but it looks alarming at 3 a.m.

## Every variant, and every key under a prefix

`forget` removes one file, the one named by the key's MD5. With `Vary`, this module's second lesson showed one key stored as several files, each with the same `KEY:` line. And a site change often touches many URLs: everything under `/news/`. Both need the files found by what is inside them, the `KEY:` line that every cache file has after its binary header:

```console runnable
$ sudo grep -a -r -l -x -F 'KEY: http://www.example.test/news/2' /var/cache/nginx/inv
/var/cache/nginx/inv/e/41/58b0c6a1d27f94e3b5a8c0d1e2f3a41e
```
<!-- capture: one file (the path is a placeholder) -->

- **`grep -a`**: read the binary files as text, so the `KEY:` line is found.
- **`-r`**: through every directory under the cache.
- **`-l`**: print only the names of the files that match, and stop reading each one at its first match.
- **`-x -F`**: the whole line must be exactly this text, taken literally (`-F`, fixed string), so the dots are dots.

With `Vary`, the list has one line per variant. For a prefix, drop `-x`, and give the start of the line:

```console runnable
$ sudo grep -a -r -l -F 'KEY: http://www.example.test/news/' /var/cache/nginx/inv | sudo xargs -r rm -v
removed '/var/cache/nginx/inv/3/2a/c4e1b9d0a8f7e6d5c4b3a291f0e8d2a3'
removed '/var/cache/nginx/inv/e/41/58b0c6a1d27f94e3b5a8c0d1e2f3a41e'

$ for p in /news/1 /news/2 /shop/1; do printf '%s ' "$p"; curl -sS -m 10 -o /dev/null -w '%header{x-cache}\n' "http://www.example.test$p"; done
/news/1 MISS
/news/2 MISS
/shop/1 HIT
```
<!-- capture: two removed lines (placeholder paths), then MISS, MISS, HIT -->

- **`xargs -r rm -v`**: run `rm -v` on the names `grep` printed; **`-r`** runs nothing when there are none.
- Without `-x`, `-F` matches the text anywhere in a line. Only the `KEY:` line starts with `KEY: `, so in practice it finds the keys; a body that happened to contain the same text would match too. `grep -a -r -l '^KEY: http://www\.example\.test/news/'` anchors the match at the start of the line, at the price of escaping the dots.

The cost: `grep` reads every file of the cache that does not match, all the way through. On a cache of a few thousand pages that is nothing; on a few hundred gigabytes it is a full read of the disk, competing with the cache it cleans. Run it rarely, or split the cache: a cache per site or per section (`proxy_cache_path` lines are cheap) lets `sudo find /var/cache/nginx/news -type f -delete` empty one part without reading anything.

## Change the key instead

Deleting files works on one server. To drop a whole cache at once, without touching the disk, change the key: every old entry then has a key no request makes, and the cache fills again from nothing. A version number in a `map` makes that a one-line change:

```sh runnable
sudo tee /etc/nginx/conf.d/inv.conf > /dev/null <<'EOF'
proxy_cache_path /var/cache/nginx/inv levels=1:2 keys_zone=inv:10m inactive=1h;

map $host $cache_version {
    default 1;
}

server {
    listen 80;
    server_name www.example.test;

    location / {
        proxy_pass http://127.0.0.1:8081;
        proxy_cache inv;
        proxy_cache_key "$scheme://$host$request_uri v$cache_version";
        proxy_cache_valid 200 1h;
        add_header X-Cache $upstream_cache_status;
        add_header X-Cache-Version $cache_version;
    }
}
EOF
```

- **`map $host $cache_version`**: one version for every host here (`default 1`); a line such as `shop.example.test 7;` would give one host its own, so that host can be flushed alone. [[variables-and-maps]] taught `map`.
- **`proxy_cache_key "... v$cache_version"`**: the version ends the key. Every key changes with it, and the prefix searches of the last section still work.
- **`add_header X-Cache-Version`**: shows which version answered, so the wait after a reload can see the new one.

The new key already differs from the old one (`v1` at the end), so this reload alone starts a fresh cache. Load two pages twice, then bump the version:

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%header{x-cache-version}' http://www.example.test/probe 2>/dev/null)" = 1 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /news/1 /shop/1 /news/1 /shop/1; do printf '%s ' "$p"; curl -sS -m 10 -o /dev/null -w '%header{x-cache} v%header{x-cache-version}\n' "http://www.example.test$p"; done
/news/1 MISS v1
/shop/1 MISS v1
/news/1 HIT v1
/shop/1 HIT v1

$ sudo sed -i 's/default 1;/default 2;/' /etc/nginx/conf.d/inv.conf && sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%header{x-cache-version}' http://www.example.test/probe 2>/dev/null)" = 2 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /news/1 /shop/1 /news/1 /shop/1; do printf '%s ' "$p"; curl -sS -m 10 -o /dev/null -w '%header{x-cache} v%header{x-cache-version}\n' "http://www.example.test$p"; done
/news/1 MISS v2
/shop/1 MISS v2
/news/1 HIT v2
/shop/1 HIT v2
```
<!-- capture: MISS MISS HIT HIT under v1, then the same under v2 -->

Every page missed once under version 2. The old files are still on disk:

```console runnable
$ sudo grep -a -r -h '^KEY: ' /var/cache/nginx/inv | sort
KEY: http://www.example.test/news/1
KEY: http://www.example.test/news/1 v1
KEY: http://www.example.test/news/1 v2
KEY: http://www.example.test/news/2
KEY: http://www.example.test/probe
KEY: http://www.example.test/probe v1
KEY: http://www.example.test/probe v2
KEY: http://www.example.test/shop/1
KEY: http://www.example.test/shop/1 v1
KEY: http://www.example.test/shop/1 v2
```
<!-- capture: keys with no version (from before the map), with v1 and with v2; /news/2 only without a version -->

**`-h`** leaves out the file names. No request will ever make the old keys again, so the files wait for `inactive` (an hour here) or for `max_size` to make the cache manager remove them, as the first lesson of this module showed. Until then they take disk space: a version bump on a full cache can double its size for a while, which is one more reason to give every cache a `max_size`.

### Versioned file names

A version in the key empties your cache, and only yours. The browser that kept `app.css` for a year, the company proxy and the CDN in front of you still serve the old copy. Changing the URL itself reaches all of them: a build step puts a version or a hash of the content in the name (`app.3f9a1c.css`), the page links to the new name, and the old file may be cached forever, since nobody asks for it again. AWS CloudFront recommends exactly that over invalidation when files change often: versioning works "even when the user has a version cached either locally or behind a corporate caching proxy", makes the logs show which version was served, and saves the invalidation charges: paths beyond the first 1,000 a month are paid for.

## Refresh, or let it expire

Two ways from [[proxy-caching]] need no deleting at all:

- **A guarded refresh.** `proxy_cache_bypass` on a header that only trusted addresses may send fetches a fresh answer and, without `proxy_no_cache`, stores it over the old one. Unlike a delete, the old copy keeps being served to everyone else until the new one is in, so there is no burst of misses.
- **Short lifetimes.** A page kept 60 seconds, or one second with microcaching, never needs invalidating; with `proxy_cache_revalidate` an expired copy costs only a `304` when it has not changed.

## The third-party ngx_cache_purge module

The module most people mean by "purge for open-source nginx" is **ngx_cache_purge**, written by FRiCKLE and Piotr Sikora between 2009 and 2014 under a two-clause BSD licence. It adds directives with the same name as Plus's but another syntax, for the proxy, FastCGI, SCGI and uwsgi caches:

```nginx
location / {
    proxy_pass http://127.0.0.1:8081;
    proxy_cache inv;
    proxy_cache_key $scheme://$host$request_uri;
    proxy_cache_purge PURGE from 127.0.0.1;
}
```

- **`proxy_cache_purge PURGE from 127.0.0.1;`**: a request with the method `PURGE` from that address removes the entry of its own key. A second form, `proxy_cache_purge zone key;` in a location of its own, purges a key built from that location's request, such as `location ~ /purge(/.*) { proxy_cache_purge inv $scheme://$host$1; }`.

The original's copyright ends in 2014; a maintained fork at `github.com/nginx-modules/ngx_cache_purge`, under the same licence, describes a version 4 that adds wildcard keys ending in `*`, a `purge_all` request that empties a zone, and answers in JSON by default.

What it costs: it is not in nginx.org's packages, so it is built from source as a dynamic module against the exact nginx version you run, with `--with-compat`, and rebuilt at every nginx upgrade, as [[modules-and-building-from-source]] shows. Ubuntu's `libnginx-mod-http-cache-purge` package fits only Ubuntu's own nginx package, not the nginx.org build the lab runs. Weigh that against a 3-line script that deletes files.

| Way | What it removes | What it costs | Reaches other caches |
| --- | --- | --- | --- |
| Delete by the key's MD5 | One file | Nothing | No |
| `grep` the `KEY:` lines | Every variant, any prefix | A read of the whole cache | No |
| A version in the key | The whole cache, or one host's | A full refill; old files until `inactive` | No |
| Versioned file names | Nothing: new URLs | A build step | Yes: browsers, proxies, CDNs |
| Guarded `proxy_cache_bypass` | Replaces one entry in place | One back-end request | No |
| Short lifetimes, revalidation | Nothing: entries age out | Back-end traffic | Only as far as the lifetime |
| Plus `proxy_cache_purge` | One key, or a prefix with `*` | An NGINX Plus subscription | No |
| ngx_cache_purge | One key; the fork, prefixes and whole zones | Building a module at every upgrade | No |

```console runnable
$ sudo rm /etc/nginx/conf.d/inv.conf; sudo nginx -s reload; rm -f ~/lab/forget
```

```mistakes
- **Copying a `proxy_cache_purge` example into open-source nginx.** It is Plus only: `unknown directive`.
- **Hashing the key with `echo`.** `echo` adds a newline, and the MD5 of the key plus a newline names no file.
- **Hashing a different key than nginx uses.** The default key is `$scheme$proxy_host$request_uri`, with the back end's address, not the site's name; write the key down in `proxy_cache_key` before scripting deletes.
- **Deleting one file of a key that has `Vary` variants.** The others stay; find them all by the `KEY:` line.
- **Running a prefix `grep` over a huge cache at the busiest hour.** It reads every file.
- **Bumping a version in the key on a cache without `max_size`.** The old files stay until `inactive` and the disk can fill.
- **Expecting a server-side purge to reach browsers and CDNs.** Only new URLs do that.
```

## Practice

```quiz
id: inv-oss
question: "You add `proxy_cache_purge $purge_method;` to an open-source nginx 1.31.8. What does `nginx -t` say?"
options:
  - "Nothing: the directive is ignored"
  - text: "unknown directive \"proxy_cache_purge\", and the test fails"
    correct: true
  - "It works, but without wildcards"
  - "A warning that it needs a purger"
explain: "proxy_cache_purge, like its fastcgi_, uwsgi_ and scgi_ twins, is NGINX Plus only."
```

```quiz
id: inv-path
question: "With `proxy_cache_key $scheme://$host$request_uri;` and `levels=1:2`, which command gives the MD5 that names the file of `/a`?"
options:
  - "`echo 'http://www.example.test/a' | md5sum`"
  - text: "`printf '%s' 'http://www.example.test/a' | md5sum`"
    correct: true
  - "`printf '%s' '/a' | md5sum`"
  - "`printf '%s' 'KEY: http://www.example.test/a' | md5sum`"
explain: "The key exactly as nginx builds it, with no newline after it; echo would add one."
```

```quiz
id: inv-gone
question: "You delete an entry's file by hand. What does the next request for that URL get?"
options:
  - "A 500 error until nginx is reloaded"
  - "The deleted copy, from the keys zone"
  - text: "A MISS: nginx finds the file missing, fetches a fresh answer and stores it again"
    correct: true
  - "A 404"
explain: "The keys zone only holds the key and some numbers; the answer itself lived in the file."
```

```quiz
id: inv-variants
question: "A page is cached with `Vary: Accept-Language` in three languages. How do you remove all three?"
options:
  - "Delete the file named by the MD5 of the key"
  - text: "Find every file whose `KEY:` line is the key, with grep -a -r -l -x -F, and delete them"
    correct: true
  - "Reload nginx"
  - "Send a PURGE request"
explain: "The variants share the KEY line but have different file names."
```

```quiz
id: inv-version
question: "After you change the version in `proxy_cache_key`, what happens to the files stored under the old keys?"
options:
  - "nginx deletes them at the reload"
  - "They are served until they expire"
  - text: "No request matches them; they stay on disk until inactive or max_size makes the cache manager remove them"
    correct: true
  - "The cache loader renames them"
explain: "A version bump costs disk space for a while; give the cache a max_size."
```

```quiz
id: inv-reach
question: "Which way of invalidating also reaches browsers, company proxies and CDNs?"
options:
  - "Deleting the file by its key"
  - "A version in proxy_cache_key"
  - text: "A new URL: a version or content hash in the file name"
    correct: true
  - "proxy_cache_purge"
explain: "The other ways change only your own cache; a new name is a new object for every cache."
```

```task
id: in-forget
title: "Forget one key"
goal: |
  The setup starts app1 and writes `/etc/nginx/conf.d/news.conf`: a cache in `/var/cache/nginx/news` (levels `1:2`) in front of app1 for `api.example.test`, with `proxy_cache_key $scheme://$host$request_uri;` and an `X-Cache` header.

  Write `~/lab/forget`, a script run as `sh ~/lab/forget KEY` that deletes the cache file of that key from `/var/cache/nginx/news`, so that the next request for the URL is a `MISS` and every other entry stays.
hints:
  - "The file name is the MD5 of the key: `printf '%s' \"$1\" | md5sum | cut -c1-32`."
  - "With `levels=1:2`, the file is `/var/cache/nginx/news/LAST/TWO_BEFORE/HASH`: `cut -c32` and `cut -c30-31`."
  - "The files are nginx's, so remove them with `sudo rm`."
setup: |
  nlab backends 1 > /dev/null
  mkdir -p /home/learner/lab
  sudo tee /etc/nginx/conf.d/news.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/news levels=1:2 keys_zone=news:10m inactive=1h;

  server {
      listen 80;
      server_name api.example.test;

      location / {
          proxy_pass http://127.0.0.1:8081;
          proxy_cache news;
          proxy_cache_key $scheme://$host$request_uri;
          proxy_cache_valid 200 1h;
          add_header X-Cache $upstream_cache_status;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
checks:
  - name: "The script exists"
    run: |
      test -s /home/learner/lab/forget && echo "forget is there" || echo "no ~/lab/forget yet"
    expect: "forget is there"
  - name: "One key is forgotten, the other stays"
    run: |
      s() { curl -sS -m 10 -o /dev/null -w '%header{x-cache}' "$1"; }
      t=$(date +%s%N); a="http://api.example.test/news/a?t=$t"; b="http://api.example.test/news/b?t=$t"
      s "$a" > /dev/null; s "$b" > /dev/null; r1=$(s "$a")
      sh /home/learner/lab/forget "$a" > /dev/null 2>&1
      r2=$(s "$a"); r3=$(s "$b")
      echo "before ${r1:-nothing}, after forget ${r2:-nothing}, other ${r3:-nothing}"
    expect: "before HIT, after forget MISS, other HIT"
    within: 30
solution: |
  mkdir -p ~/lab
  tee ~/lab/forget > /dev/null <<'EOF'
  h=$(printf '%s' "$1" | md5sum | cut -c1-32)
  sudo rm -v "/var/cache/nginx/news/$(echo "$h" | cut -c32)/$(echo "$h" | cut -c30-31)/$h"
  EOF
```

```task
id: in-prefix
title: "Forget a whole section"
goal: |
  Using the same cache as the previous task (its setup runs again), write `~/lab/forget-prefix`, run as `sh ~/lab/forget-prefix PREFIX`, which deletes from `/var/cache/nginx/news` every entry whose key starts with `PREFIX`, all its variants included, and nothing else.
hints:
  - "Every cache file has a line `KEY: ` followed by its key."
  - "`sudo grep -a -r -l -F \"KEY: $1\" /var/cache/nginx/news` lists the files; pipe them to `sudo xargs -r rm`."
setup: |
  nlab backends 1 > /dev/null
  mkdir -p /home/learner/lab
  sudo tee /etc/nginx/conf.d/news.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/news levels=1:2 keys_zone=news:10m inactive=1h;

  server {
      listen 80;
      server_name api.example.test;

      location / {
          proxy_pass http://127.0.0.1:8081;
          proxy_cache news;
          proxy_cache_key $scheme://$host$request_uri;
          proxy_cache_valid 200 1h;
          add_header X-Cache $upstream_cache_status;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
checks:
  - name: "Everything under /blog/ is forgotten, /shop/ stays"
    run: |
      s() { curl -sS -m 10 -o /dev/null -w '%header{x-cache}' "$1"; }
      t=$(date +%s%N); u=http://api.example.test
      for p in "blog/1?t=$t" "blog/2?t=$t" "shop/1?t=$t"; do s "$u/$p" > /dev/null; s "$u/$p" > /dev/null; done
      sh /home/learner/lab/forget-prefix "$u/blog/" > /dev/null 2>&1
      echo "blog $(s "$u/blog/1?t=$t") $(s "$u/blog/2?t=$t"), shop $(s "$u/shop/1?t=$t")"
    expect: "blog MISS MISS, shop HIT"
    within: 30
solution: |
  mkdir -p ~/lab
  tee ~/lab/forget-prefix > /dev/null <<'EOF'
  sudo grep -a -r -l -F "KEY: $1" /var/cache/nginx/news | sudo xargs -r rm -v
  EOF
```
