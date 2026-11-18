---
id: hashes
title: Hash tables and their sizes
summary: "nginx keeps server names, variables, MIME types, map values and a few header lists in hash tables it sizes itself at every start and reload, within two limits per table: a maximum number of buckets and a bucket size. Read how it sizes them, cause and fix the error a name too long for a bucket gives and the warning too many names give, and know every pair of hash directives and when to touch one."
minutes: 30
objectives:
  - Explain what nginx keeps in hash tables, and what the max size and the bucket size of a table limit
  - Fix `could not build server_names_hash, you should increase server_names_hash_bucket_size` for a long server name
  - Read the `could not build optimal ...` warning, say why it does not stop nginx, and remove it the way the docs advise
  - Name the hash directive pairs, `server_names_hash_*`, `variables_hash_*`, `types_hash_*`, `map_hash_*`, `proxy_headers_hash_*` and `referer_hash_*`, with their contexts and defaults
sources:
  - title: "nginx: Setting up hashes"
    url: https://nginx.org/en/docs/hash.html
  - title: "nginx: Server names (Optimization)"
    url: https://nginx.org/en/docs/http/server_names.html#optimization
  - title: "nginx: Module ngx_http_core_module (the hash directives)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#variables_hash_max_size
  - title: "nginx: Module ngx_http_map_module (map_hash_*)"
    url: https://nginx.org/en/docs/http/ngx_http_map_module.html#map_hash_max_size
  - title: "nginx: Module ngx_http_proxy_module (proxy_headers_hash_*)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_headers_hash_max_size
  - title: "nginx: Module ngx_http_referer_module (referer_hash_*)"
    url: https://nginx.org/en/docs/http/ngx_http_referer_module.html#referer_hash_max_size
  - title: "nginx: Module ngx_stream_core_module (the stream hashes)"
    url: https://nginx.org/en/docs/stream/ngx_stream_core_module.html#server_names_hash_max_size
  - title: "nginx source: ngx_hash_init(), src/core/ngx_hash.c"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_hash.c
---

## Why hashes, and how nginx sizes them

[Setting up hashes](https://nginx.org/en/docs/hash.html): "To quickly process static sets of data such as server names, map directive's values, MIME types, names of request header strings, nginx uses hash tables. During the start and each re-configuration nginx selects the minimum possible sizes of hash tables such that the bucket size that stores keys with identical hash values does not exceed the configured parameter (hash bucket size). The size of a table is expressed in buckets. The adjustment is continued until the table size exceeds the hash max size parameter."

So each table has two limits, set by a pair of directives:

- **The max size**, in buckets: how large nginx may make the table while it looks for a size where every bucket fits.
- **The bucket size**, in bytes: how much one bucket may hold. It is rounded up to a multiple of the CPU's cache line, 64 bytes on the lab's machine, so that "the number of memory accesses during the key search will be two in the worst case — first to compute the bucket address, and second during the key search inside the bucket."

The search, in `ngx_hash_init()`, starts at a size guessed from the number of keys and tries each size up to the max. At each, it puts every key in bucket `hash % size` and checks that no bucket is over its size. The first size that works is the table. Each key takes 8 bytes, plus its length and 2 more rounded up to a multiple of 8, and each bucket ends in an 8-byte marker. At the usual 64 bytes, a bucket holds one name of up to 46 characters, or three short ones.

Two things can go wrong, and they are different:

| Problem | What nginx says | Level |
| --- | --- | --- |
| One key is larger than a whole bucket | `could not build server_names_hash, you should increase server_names_hash_bucket_size: 64` | `[emerg]`: nginx does not start or reload |
| No size up to the max fits every key | `could not build optimal server_names_hash, you should increase either server_names_hash_max_size: 512 or server_names_hash_bucket_size: 64; ignoring server_names_hash_bucket_size` | `[warn]`: nginx builds the table at the max size, with larger buckets, and runs |

## A name too long for a bucket

A 55-character server name:

```console runnable
$ sudo tee /etc/nginx/conf.d/long.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name a-very-long-host-name-for-one-small-bucket.example.test;
>     return 200 "long\n";
> }
> EOF

$ sudo nginx -t
nginx: [emerg] could not build server_names_hash, you should increase server_names_hash_bucket_size: 64
nginx: configuration file /etc/nginx/nginx.conf test failed
```
<!-- capture: the bucket size in the message is the machine's cache line, 64 on x86-64 and arm64 -->

The message has no file and line: it is not about one line but about the table built from all of them. Names on port 80 come from every server listening there, the stock `localhost` included. The fix, from [Server names](https://nginx.org/en/docs/http/server_names.html#optimization): "the directive value should be increased to the next power of two". The directive belongs in `http`, and a `conf.d` file is in `http`:

```console runnable
$ sudo sed -i '1i server_names_hash_bucket_size 128;' /etc/nginx/conf.d/long.conf; head -n 2 /etc/nginx/conf.d/long.conf
server_names_hash_bucket_size 128;
server {

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -H 'Host: a-very-long-host-name-for-one-small-bucket.example.test' http://127.0.0.1/ 2>/dev/null | grep -qx long || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -H 'Host: a-very-long-host-name-for-one-small-bucket.example.test' http://127.0.0.1/
long
```
<!-- capture: the server answers for the long name -->

- **`sed -i '1i TEXT'`** inserts a line before line 1 of the file.
- **`server_names_hash_bucket_size 128;`**: a 128-byte bucket holds a name of up to 110 characters.
- **`curl -H 'Host: ...' http://127.0.0.1/`** connects to the local nginx and sends that name, as the name does not resolve.

Two files may not both set it: a second `server_names_hash_bucket_size` in `http` is `is duplicate`, so it belongs in one place, ideally `nginx.conf`.

```console runnable
$ sudo rm /etc/nginx/conf.d/long.conf; sudo nginx -s reload
```

## Too many names

A thousand names, `site1.example.test` to `site1000.example.test`, in one server:

```console runnable
$ { printf 'server {\n    listen 80;\n    server_name\n'; printf '        site%d.example.test\n' $(seq 1000); printf '        ;\n    return 200 "one of many\\n";\n}\n'; } | sudo tee /etc/nginx/conf.d/many.conf > /dev/null; sed -n '1,5p;1004,1006p' /etc/nginx/conf.d/many.conf
server {
    listen 80;
    server_name
        site1.example.test
        site2.example.test
        ;
    return 200 "one of many\n";
}

$ sudo nginx -t
nginx: [warn] could not build optimal server_names_hash, you should increase either server_names_hash_max_size: 512 or server_names_hash_bucket_size: 64; ignoring server_names_hash_bucket_size
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: the warning comes before "syntax is ok" -->

- **`printf '        site%d.example.test\n' $(seq 1000)`**: `printf` repeats its format for each argument, so 1000 lines, one name each. The names are parameters of one `server_name`, which ends at the `;`. **`sed -n '1,5p;1004,1006p'`** prints the first five lines and the last three.
- **`[warn]`**, not `[emerg]`: the test passes. A 64-byte bucket holds one of these names of 18 to 21 characters, and 1000 names cannot fit in 512 buckets one each. So nginx stopped at 512 and built the table anyway, "ignoring server_names_hash_bucket_size": the buckets got as large as they had to, and a lookup may now read several cache lines. It works; it is slower than it could be, and the warning comes back at every reload.

The docs' advice: "first try to set server_names_hash_max_size to a number close to the number of server names. Only if this does not help, or if nginx's start time is unacceptably long, try to increase server_names_hash_bucket_size."

```console runnable
$ sudo sed -i '1i server_names_hash_max_size 1024;' /etc/nginx/conf.d/many.conf; sudo nginx -t 2>&1 | head -n 1
nginx: [warn] could not build optimal server_names_hash, you should increase either server_names_hash_max_size: 1024 or server_names_hash_bucket_size: 64; ignoring server_names_hash_bucket_size

$ sudo sed -i '1i server_names_hash_bucket_size 128;' /etc/nginx/conf.d/many.conf; sudo nginx -t
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: with 1024 buckets of 64 bytes the warning stays; with 128-byte buckets it goes; if the first already passes, the paragraph below must change -->

With one name per bucket, 1024 buckets would need 1000 names with no two in the same bucket, and there were collisions. A 128-byte bucket holds three of these names, and a table of some hundreds of buckets fits them all. Here the max size alone was not enough, and the bucket size was.

```console runnable
$ sudo rm /etc/nginx/conf.d/many.conf
```

When does this matter for real? A server with hundreds of names, a hosting setup with a server per customer, or long names such as generated preview hosts. Most configurations never see either message.

## The other hashes

The same two limits exist for every table nginx builds:

| Table | Directives | Defaults (max, bucket) | Context |
| --- | --- | --- | --- |
| Server names | `server_names_hash_max_size`, `server_names_hash_bucket_size` | 512, the cache line (32, 64 or 128) | `http`; `stream` since 1.25.5 |
| Variables | [`variables_hash_max_size`](https://nginx.org/en/docs/http/ngx_http_core_module.html#variables_hash_max_size), [`variables_hash_bucket_size`](https://nginx.org/en/docs/http/ngx_http_core_module.html#variables_hash_bucket_size) | 1024 (512 before 1.5.13), 64 | `http`; `stream` since 1.11.2 |
| MIME types | `types_hash_max_size`, `types_hash_bucket_size` | 1024, 64 | `http`, `server`, `location` |
| `map` values | `map_hash_max_size`, `map_hash_bucket_size` | 2048, the cache line | `http`; also in `stream` |
| Proxy headers | `proxy_headers_hash_max_size`, `proxy_headers_hash_bucket_size` | 512, 64 | `http`, `server`, `location` |
| Valid referers | `referer_hash_max_size`, `referer_hash_bucket_size` | 2048, 64 | `server`, `location` (1.0.5) |

- **Variables**: every variable a module defines, `$host`, `$uri`, `$request_time` and many more, is looked up by name in this table. Directives compile their variables to numbers when the configuration loads, so the table is used then, and at run time only by code that asks for a variable by name, such as SSI or njs. Few configurations ever change it.
- **MIME types**: the extensions of `mime.types`, about 110 of them, looked up to give a file, or a `return`, its `Content-Type` from the extension in the path. Ubuntu's own package sets `types_hash_max_size 2048;` in its `nginx.conf`, as the Linux course's nginx lesson showed; nginx.org's needs no such line.
- **`map` values**: each `map` block's source strings ([[variables-and-maps]]).
- **Proxy headers**: the header names of `proxy_set_header` and `proxy_hide_header` ([[reverse-proxy-basics]]).

Squeeze the variables table to see the same warning from another table:

```console runnable
$ printf 'variables_hash_max_size 16;\n' | sudo tee /etc/nginx/conf.d/vars.conf > /dev/null; sudo nginx -t; sudo rm /etc/nginx/conf.d/vars.conf
nginx: [warn] could not build optimal variables_hash, you should increase either variables_hash_max_size: 16 or variables_hash_bucket_size: 64; ignoring variables_hash_bucket_size
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: the variables hash warning with 16 buckets -->

Sixteen buckets of at most three variables cannot hold them all. The name in the message, `variables_hash`, says which pair of directives to change.

```mistakes
- **Raising the bucket size first.** The docs say to raise the max size first, to about the number of keys, and the bucket size only if that does not help.
- **Ignoring the warning because the test passed.** nginx runs, with a slower table, and says so at every reload.
- **Setting a hash directive in two `conf.d` files.** It is set once per `http`; the second is `is duplicate`.
- **Expecting a bucket size like 100 to stay 100.** It is rounded up to a multiple of the cache line, 128.
- **Looking for a line number in a hash error.** The error is about a whole table; look for the longest name or the largest list.
```

## Practice

```quiz
id: ha-two
question: "What do the two directives of a hash pair limit?"
options:
  - text: "The max size limits the table's number of buckets; the bucket size limits the bytes one bucket may hold"
    correct: true
  - "The max size limits the number of keys; the bucket size limits their length"
  - "Both limit memory in kilobytes"
  - "The max size is for exact names, the bucket size for wildcards"
explain: "nginx searches for the smallest table, up to the max, whose buckets all fit."
```

```quiz
id: ha-level
question: "nginx -t prints: could not build optimal server_names_hash, you should increase either server_names_hash_max_size: 512 or server_names_hash_bucket_size: 64. What happens on a reload?"
options:
  - "The reload is refused"
  - text: "It goes ahead: nginx builds the table at the max size with larger buckets, and warns"
    correct: true
  - "nginx drops the names that do not fit"
  - "nginx stops"
explain: "It is a [warn]; the [emerg] is when one name is larger than a bucket."
```

```quiz
id: ha-first
question: "The docs' advice for the could not build optimal warning with many server names?"
options:
  - "Double the bucket size"
  - text: "Set the max size to about the number of names first; only then raise the bucket size"
    correct: true
  - "Use wildcard names"
  - "Split the names over several servers"
explain: "From Server names, Optimization."
```

```quiz
id: ha-where
question: "Where does server_names_hash_bucket_size go?"
options:
  - "In each server block"
  - text: "Once, in the http block"
    correct: true
  - "In the events block"
  - "In the main context"
explain: "Its context is http (and stream, for the stream module's own table)."
```

```task
id: ha-preview
title: A long preview name
goal: |
  `/etc/nginx/conf.d/preview.conf` holds a server for a long generated preview host name, and `nginx -t` fails on it. Make nginx accept it by changing the hash setting in the `http` context, without shortening or removing the name, and reload. A request with that name in `Host` must answer `preview`. (The setup removes the next task's `tenants.conf`, so each task starts from its own file.)
setup: |
  sudo rm -f /etc/nginx/conf.d/tenants.conf /etc/nginx/conf.d/long.conf /etc/nginx/conf.d/many.conf /etc/nginx/conf.d/vars.conf
  sudo tee /etc/nginx/conf.d/preview.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name pr-4821-feature-checkout-redesign-and-tax-fixes.preview.example.test;
      return 200 "preview\n";
  }
  EOF
hints:
  - "`sudo nginx -t` names the directive to change."
  - "`server_names_hash_bucket_size 128;` at the top of the file, or in `nginx.conf`'s `http` block."
checks:
  - name: The configuration tests clean
    run: sudo nginx -t 2>&1 | tail -n 1
    expect: "nginx: configuration file /etc/nginx/nginx.conf test is successful"
  - name: The long name answers preview
    run: "curl -sS -m 10 -H 'Host: pr-4821-feature-checkout-redesign-and-tax-fixes.preview.example.test' http://127.0.0.1/ 2>&1 | head -c 200"
    expect: preview
    within: 30
  - name: The name is still there, in full
    run: sudo nginx -qT 2>&1 | grep -c 'server_name pr-4821-feature-checkout-redesign-and-tax-fixes.preview.example.test;'
    expect: "1"
solution: |
  sudo sed -i '1i server_names_hash_bucket_size 128;' /etc/nginx/conf.d/preview.conf
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ha-quiet
title: No more warnings
goal: |
  `/etc/nginx/conf.d/tenants.conf` gives one server a thousand customer names, and every test and reload warns that nginx `could not build optimal server_names_hash`. Change the hash settings, in the `http` context, until `nginx -t` gives no warning at all, keeping every name, and reload. (The setup removes the last task's `preview.conf`.)
setup: |
  sudo rm -f /etc/nginx/conf.d/preview.conf /etc/nginx/conf.d/long.conf /etc/nginx/conf.d/many.conf /etc/nginx/conf.d/vars.conf
  { printf 'server {\n    listen 80;\n    server_name\n'; printf '        tenant%d.example.test\n' $(seq 1000); printf '        ;\n    return 200 "tenant\\n";\n}\n'; } | sudo tee /etc/nginx/conf.d/tenants.conf > /dev/null
hints:
  - "Follow the docs: `server_names_hash_max_size` to about the number of names first, then `server_names_hash_bucket_size` if the warning stays."
  - "Each `sudo nginx -t` shows whether the warning is gone."
checks:
  - name: nginx -t gives no warning
    run: sudo nginx -t 2>&1 | grep -c -e '\[warn\]' -e '\[emerg\]' || true
    expect: "0"
  - name: The test passes
    run: sudo nginx -t 2>&1 | tail -n 1
    expect: "nginx: configuration file /etc/nginx/nginx.conf test is successful"
  - name: All thousand names are there
    run: sudo grep -c -E '^\s*tenant[0-9]+\.example\.test$' /etc/nginx/conf.d/tenants.conf
    expect: "1000"
  - name: A tenant answers
    run: "curl -sS -m 10 -H 'Host: tenant777.example.test' http://127.0.0.1/ 2>&1 | head -c 200"
    expect: tenant
    within: 30
solution: |
  sudo sed -i '1i server_names_hash_max_size 2048;' /etc/nginx/conf.d/tenants.conf
  sudo sed -i '1i server_names_hash_bucket_size 128;' /etc/nginx/conf.d/tenants.conf
  sudo nginx -t && sudo nginx -s reload
```
