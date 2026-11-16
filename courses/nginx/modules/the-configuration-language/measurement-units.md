---
id: measurement-units
title: Sizes, times and other values
summary: "Every parameter is a string that one kind of parser reads: a size or an offset with k, m or g, a time from milliseconds to years, a number, an on/off flag, a choice from a list. See each one's rules on a live server, where expires turns a time into a max-age and client_max_body_size turns a size into a 413, test any value against nginx -t in a loop, and avoid the two classic traps: m for minutes against M for months, and a time with a space in it."
minutes: 30
objectives:
  - Write sizes with `k` and `m`, offsets also with `g`, and say why `client_max_body_size 1g` passes where `client_body_buffer_size 1g` fails
  - Write times with `ms`, `s`, `m`, `h`, `d`, `w`, `M` and `y`, combine them in order, and say which directives refuse `ms` and which refuse `M` and `y`
  - Quote a time that has a space in it, and explain what `keepalive_timeout 1h 30m;` does instead
  - Tell numbers, flags, choices and `name=value` parameters apart, and test any value with `nginx -t`
sources:
  - title: "nginx: Configuration file measurement units"
    url: https://nginx.org/en/docs/syntax.html
  - title: "nginx: Module ngx_http_headers_module (expires)"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html#expires
  - title: "nginx: Module ngx_http_core_module (client_max_body_size, keepalive_timeout)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#client_max_body_size
  - title: "nginx: Development guide (the slot functions that parse values)"
    url: https://nginx.org/en/docs/dev/development_guide.html#config_directives
  - title: "nginx source: ngx_parse_size(), ngx_parse_offset() and ngx_parse_time(), src/core/ngx_parse.c"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_parse.c
---

## Sizes and offsets

[Configuration file measurement units](https://nginx.org/en/docs/syntax.html): "Sizes can be specified in bytes, kilobytes, or megabytes using the following suffixes: k and K for kilobytes, m and M for megabytes. For example, "1024", "8k", "1m". Offsets can be also specified in gigabytes using the g or G suffixes."

The multiples are binary: `ngx_parse_size()` multiplies by 1024 for `k` and 1024 x 1024 for `m`. No other suffix is accepted, and no fraction: `10mb`, `1.5m` and `1KB` are all errors.

Size or offset is the directive's business, not yours, and the docs' Syntax row says *size* for both. The [Development guide](https://nginx.org/en/docs/dev/development_guide.html#config_directives) names the parsers behind them: `ngx_conf_set_size_slot` "converts a size to a `size_t` value expressed in bytes", `ngx_conf_set_off_slot` "converts an offset to an `off_t` value". Offsets are the values that can be large, file and body lengths: `client_max_body_size`, `directio`, and the `max_size=` of a cache path. Buffers are sizes.

A loop tries values against `nginx -t`, one directive per file, at `http` level:

```console runnable
$ mkdir -p ~/lab; tee ~/lab/probe > /dev/null <<'EOF'
> d=$1; shift
> for v in "$@"; do
>     printf '%s %s;\n' "$d" "$v" | sudo tee /etc/nginx/conf.d/probe.conf > /dev/null
>     printf '%-30s ' "$d $v"
>     sudo nginx -t 2>&1 | head -n 1 | sed 's/^nginx: //; s/ in \/etc.*//'
> done
> sudo rm -f /etc/nginx/conf.d/probe.conf
> EOF

$ sh ~/lab/probe client_body_buffer_size 16384 16k 1m 1g 10mb 1.5m
client_body_buffer_size 16384  the configuration file /etc/nginx/nginx.conf syntax is ok
client_body_buffer_size 16k    the configuration file /etc/nginx/nginx.conf syntax is ok
client_body_buffer_size 1m     the configuration file /etc/nginx/nginx.conf syntax is ok
client_body_buffer_size 1g     [emerg] "client_body_buffer_size" directive invalid value
client_body_buffer_size 10mb   [emerg] "client_body_buffer_size" directive invalid value
client_body_buffer_size 1.5m   [emerg] "client_body_buffer_size" directive invalid value

$ sh ~/lab/probe client_max_body_size 1g 2G 0
client_max_body_size 1g        the configuration file /etc/nginx/nginx.conf syntax is ok
client_max_body_size 2G        the configuration file /etc/nginx/nginx.conf syntax is ok
client_max_body_size 0         the configuration file /etc/nginx/nginx.conf syntax is ok
```
<!-- capture: the verdict for each value; printf pads the first column to 30 characters -->

- **`~/lab/probe DIRECTIVE VALUE...`** is a small script: for each value it writes `DIRECTIVE VALUE;` to a scratch file in `conf.d`, runs `nginx -t`, and prints the first line of the verdict without the `nginx: ` in front and the file name after. It removes the scratch file at the end, so nothing is left to reload.
- **`"client_body_buffer_size" directive invalid value`** is the form every value parser uses: the directive's name, then what was wrong with it.
- **`client_max_body_size 0`** is valid and means "do not check" ([`client_max_body_size`](https://nginx.org/en/docs/http/ngx_http_core_module.html#client_max_body_size)).

### A size you can measure

`client_max_body_size` sets the largest request body nginx accepts; a larger one gets `413 Request Entity Too Large` ([[connections-and-limits]] covers the rest). It shows what `1k` is, to the byte:

```console runnable
$ sudo tee /etc/nginx/conf.d/units.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name static.example.test;
>     default_type text/plain;
>
>     location = /upload {
>         client_max_body_size 1k;
>         return 200 "accepted\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -X POST http://static.example.test/upload 2>/dev/null | grep -qx accepted || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for n in 1024 1025; do printf '%s bytes: ' "$n"; head -c "$n" /dev/zero | curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --data-binary @- http://static.example.test/upload; done
1024 bytes: 200
1025 bytes: 413
```
<!-- capture: 1024 bytes pass and 1025 get 413 -->

- **`location = /upload`** matches that one path exactly.
- **`head -c N /dev/zero`** makes N zero bytes; **`--data-binary @-`** sends standard input as the body of a POST, unchanged; **`-w '%{http_code}\n'`** prints only the status.
- `1k` is 1024: a body of 1024 bytes is not larger, so it passes, and one more byte is refused. nginx checked the `Content-Length` header before reading a byte of the body, and wrote `client intended to send too large body: 1025 bytes` to the error log.

## Times

From the same page:

| Suffix | Unit |
| --- | --- |
| `ms` | milliseconds |
| `s` | seconds (the default) |
| `m` | minutes |
| `h` | hours |
| `d` | days |
| `w` | weeks |
| `M` | months, 30 days |
| `y` | years, 365 days |

"Multiple units can be combined in a single value by specifying them in the order from the most to the least significant, and optionally separated by whitespace. For example, "1h 30m" specifies the same time as "90m" or "5400s". A value without a suffix means seconds. It is recommended to always specify a suffix. Certain time intervals can be specified only with a seconds resolution."

The parser, `ngx_parse_time()`, adds three rules the page leaves out:

- The suffixes are case-sensitive: `m` is a minute and `M` a month, and `1H` or `30S` are errors.
- The order is enforced: `1h30m` passes, `30m1h` is refused, and so is a unit used twice.
- Times kept in **milliseconds**, the timeouts, refuse `M` and `y`; times kept in **seconds**, such as `expires` or a cache's validity, refuse `ms`. The docs' "only with a seconds resolution" is the second kind.

`send_timeout` is a millisecond time, `open_file_cache_valid` a seconds one:

```console runnable
$ sh ~/lab/probe send_timeout 30 30s 500ms 1h30m '"1h 30m"' 30m1h 1.5s 2w 1M
send_timeout 30                the configuration file /etc/nginx/nginx.conf syntax is ok
send_timeout 30s               the configuration file /etc/nginx/nginx.conf syntax is ok
send_timeout 500ms             the configuration file /etc/nginx/nginx.conf syntax is ok
send_timeout 1h30m             the configuration file /etc/nginx/nginx.conf syntax is ok
send_timeout "1h 30m"          the configuration file /etc/nginx/nginx.conf syntax is ok
send_timeout 30m1h             [emerg] "send_timeout" directive invalid value
send_timeout 1.5s              [emerg] "send_timeout" directive invalid value
send_timeout 2w                the configuration file /etc/nginx/nginx.conf syntax is ok
send_timeout 1M                [emerg] "send_timeout" directive invalid value

$ sh ~/lab/probe open_file_cache_valid 60 500ms 1M 1y
open_file_cache_valid 60       the configuration file /etc/nginx/nginx.conf syntax is ok
open_file_cache_valid 500ms    [emerg] "open_file_cache_valid" directive invalid value
open_file_cache_valid 1M       the configuration file /etc/nginx/nginx.conf syntax is ok
open_file_cache_valid 1y       the configuration file /etc/nginx/nginx.conf syntax is ok
```
<!-- capture: the verdicts; ~/lab/probe was written in the sizes block -->

`'"1h 30m"'`: the outer single quotes are the shell's, the double quotes go into the file. Without them nginx would see two parameters.

### A time you can measure

[`expires`](https://nginx.org/en/docs/http/ngx_http_headers_module.html#expires) turns a time into the `Cache-Control: max-age=` header, in seconds, so it shows what each spelling means ([[serving-static-content]] uses it for real):

```console runnable
$ sudo tee /etc/nginx/conf.d/units.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name static.example.test;
>     default_type text/plain;
>
>     location = /a { expires 90;       return 200 "a\n"; }
>     location = /b { expires 90m;      return 200 "b\n"; }
>     location = /c { expires 1h30m;    return 200 "c\n"; }
>     location = /d { expires "1h 30m"; return 200 "d\n"; }
>     location = /e { expires 1M;       return 200 "e\n"; }
>     location = /f { expires 1y;       return 200 "f\n"; }
>     location = /k { keepalive_timeout 1h 30m; return 200 "k\n"; }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://static.example.test/a 2>/dev/null | grep -qx a || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in a b c d e f; do printf '/%s  ' "$p"; curl -sS -m 10 -D - -o /dev/null "http://static.example.test/$p" | tr -d '\r' | grep -i '^cache-control'; done
/a  Cache-Control: max-age=90
/b  Cache-Control: max-age=5400
/c  Cache-Control: max-age=5400
/d  Cache-Control: max-age=5400
/e  Cache-Control: max-age=2592000
/f  Cache-Control: max-age=31536000
```
<!-- capture: the max-age of each -->

- **`expires 90`** is 90 seconds: a bare number is seconds. **`90m`**, **`1h30m`** and **`"1h 30m"`** are the same 5400.
- **`1M`** is 30 days, 2,592,000 seconds, and **`1y`** 365 days. Write `1m` where you meant a month and the cache lasts a minute.
- `expires` also sends an `Expires` date, now plus the time; `grep` keeps only `Cache-Control`.

The last location is the trap. [`keepalive_timeout`](https://nginx.org/en/docs/http/ngx_http_core_module.html#keepalive_timeout) takes `timeout [header_timeout]`, so without quotes `1h 30m` is two parameters, and `nginx -t` accepted them:

```console runnable
$ curl -sS -m 10 -D - -o /dev/null http://static.example.test/k | tr -d '\r' | grep -i -e '^connection' -e '^keep-alive'
Connection: keep-alive
Keep-Alive: timeout=1800
```
<!-- capture: the Keep-Alive header with the 30 minutes in seconds -->

`Connection: keep-alive` says the connection stays open, and it does, for an hour: the first parameter. The second, 30 minutes, went into a `Keep-Alive: timeout=1800` header that nobody asked for, telling the client the wrong number. For a directive that takes one time, the same mistake is at least an error: `send_timeout 1h 30m;` is `invalid number of arguments`. Write `90m` and there is nothing to quote.

## Other kinds of value

| Kind | Examples | Rules |
| --- | --- | --- |
| Number | `worker_connections 1024`, `types_hash_max_size 2048` | Digits only: `1k` is `invalid number` |
| Flag | `sendfile on`, `absolute_redirect off` | `on` or `off`, in any case; anything else is `it must be "on" or "off"` |
| Choice | `add_header_inherit on \| off \| merge` | One word from the docs' list |
| Several values | `large_client_header_buffers 4 8k` | A number and a size: 4 buffers of 8k |
| `name=value` | `listen 80 backlog=1024 rcvbuf=64k`, `proxy_cache_path ... keys_zone=one:10m inactive=60m max_size=1g` | Each parameter carries its own kind: a number, sizes, a time, an offset |
| Path | `root /usr/share/nginx/html` | A relative path starts from `/etc/nginx` here: the main file's directory for `include` and the certificate files, nginx's `--prefix` for most others, which the nginx.org package also sets to `/etc/nginx` |
| Text with variables | `return 200 "$host\n"` | Only where the docs say "can contain variables" ([[variables-and-maps]]) |

A last check of the rule for numbers, then clean up:

```console runnable
$ sh ~/lab/probe types_hash_max_size 2048 2k; sudo rm /etc/nginx/conf.d/units.conf; sudo nginx -s reload
types_hash_max_size 2048       the configuration file /etc/nginx/nginx.conf syntax is ok
types_hash_max_size 2k         [emerg] "types_hash_max_size" directive invalid number
```
<!-- capture: the number directive refuses a size suffix -->

```mistakes
- **`m` for a month.** `expires 1m` is 60 seconds; a month is `1M`, or `30d`.
- **A space in an unquoted time.** `keepalive_timeout 1h 30m;` is two parameters; quote it or write `90m`.
- **Units out of order or with fractions.** `30m1h` and `1.5s` are refused; write `90m` and `1500ms`.
- **`ms` where seconds are kept.** `expires 500ms` and `open_file_cache_valid 500ms` are refused.
- **`g` on a buffer size.** Only offsets, such as `client_max_body_size`, take gigabytes.
- **A bare number for a time.** It means seconds; the docs recommend always writing the suffix.
```

## Practice

```quiz
id: mu-k
question: "client_max_body_size 1k; and a POST of exactly 1024 bytes. What does nginx answer?"
options:
  - text: "It accepts it"
    correct: true
    why: "1k is 1024 bytes, and the limit is the largest size accepted."
  - "413, as the limit is 1000 bytes"
  - "413, as the limit is exclusive"
  - "400"
explain: "k is 1024, and 1025 bytes would get 413."
```

```quiz
id: mu-month
question: "Which value of expires caches for about a month?"
options:
  - "`expires 1m;`"
  - text: "`expires 1M;`"
    correct: true
  - "`expires 1mo;`"
  - "`expires 0.03y;`"
explain: "m is minutes, M is months of 30 days; there is no mo, and no fractions."
```

```quiz
id: mu-space
question: "What does `keepalive_timeout 1h 30m;` do?"
options:
  - "Sets a 90-minute timeout"
  - "Fails nginx -t"
  - text: "Keeps idle connections an hour and sends Keep-Alive: timeout=1800"
    correct: true
  - "Keeps idle connections 30 minutes"
explain: "Unquoted, the space makes a second parameter, the header timeout."
```

```quiz
id: mu-offset
question: "Why is `client_max_body_size 2g;` valid when `client_body_buffer_size 2g;` is not?"
options:
  - text: "client_max_body_size is read as an offset, which may use g; the buffer size is a size, which may not"
    correct: true
  - "Buffers cannot be over 1m"
  - "g is only valid in the http block"
  - "client_body_buffer_size takes kilobytes only"
explain: "The docs: offsets can also be specified in gigabytes."
```

```quiz
id: mu-ms
question: "Which value does nginx refuse?"
options:
  - "`send_timeout 500ms;`"
  - text: "`expires 500ms;`"
    correct: true
  - "`send_timeout 2w;`"
  - "`expires 2w;`"
explain: "expires is kept in seconds and refuses ms; the timeouts are kept in milliseconds and refuse M and y."
```

```task
id: mu-day-and-a-half
title: A day and a half
goal: |
  Write a server for `static.example.test` in `/etc/nginx/conf.d/static.conf` whose `location /assets/` answers status 200 with `asset` and caches for one day and twelve hours, written with units, so that its response carries `Cache-Control: max-age=129600`. Reload.
setup: sudo rm -f /etc/nginx/conf.d/units.conf /etc/nginx/conf.d/probe.conf
hints:
  - "`expires` with `d` and `h`, in that order."
  - "`location /assets/ { expires 1d12h; return 200 \"asset\\n\"; }`"
checks:
  - name: /assets/ caches for 129600 seconds
    run: curl -sS -m 10 -D - -o /dev/null http://static.example.test/assets/logo.png 2>&1 | tr -d '\r' | grep -i '^cache-control' || echo "no Cache-Control header"
    expect: "Cache-Control: max-age=129600"
    within: 30
  - name: It answers asset
    run: curl -sS -m 10 http://static.example.test/assets/logo.png 2>&1 | head -c 200
    expect: asset
  - name: The expires value is written with units
    run: sudo grep -o -E 'expires\s+[^;]+' /etc/nginx/conf.d/static.conf 2>&1 | head -n 1
    match: 'expires\s+"?(1d ?12h|36h|2160m)"?'
solution: |
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      location /assets/ {
          expires 1d12h;
          return 200 "asset\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: mu-64k
title: Exactly 64 kilobytes
goal: |
  Write a server for `api.example.test` in `/etc/nginx/conf.d/api.conf` whose `location = /upload` answers `ok` to a POST of up to 64 kilobytes, 65,536 bytes, and refuses one byte more with 413. Use a unit, not a bare number of bytes. Reload.
setup: sudo rm -f /etc/nginx/conf.d/units.conf /etc/nginx/conf.d/probe.conf
hints:
  - "`client_max_body_size` inside the location, with a `k`."
checks:
  - name: 65536 bytes are accepted
    run: head -c 65536 /dev/zero | curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --data-binary @- http://api.example.test/upload 2>&1
    expect: "200"
    within: 30
  - name: 65537 bytes get 413
    run: head -c 65537 /dev/zero | curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --data-binary @- http://api.example.test/upload 2>&1
    expect: "413"
  - name: The limit is written with a unit
    run: sudo grep -o -E 'client_max_body_size\s+[^;]+;' /etc/nginx/conf.d/api.conf 2>&1 | head -n 1
    match: 'client_max_body_size\s+64[kK];'
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;
      location = /upload {
          client_max_body_size 64k;
          return 200 "ok\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
