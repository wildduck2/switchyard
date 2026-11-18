---
id: server-names
title: Server names
summary: "Among the servers on an address and port, nginx picks one by the name the request asks for. A server_name can be exact, a wildcard with a star at the start or the end, a dot-prefixed shorthand, or a regular expression, and nginx searches them in that order, not in the order of the file. Build a server for each kind, predict and check who wins for a dozen names, read the errors an invalid wildcard and a second claim to a name give, and use the empty name, IP addresses, $hostname, Punycode and the primary name."
minutes: 40
objectives:
  - Give a server exact names, `*.` and `.*` wildcards, a `.name` shorthand and `~` regular expressions with `server_name`
  - Predict the server for a name from the search order, exact, longest leading wildcard, longest trailing wildcard, first regular expression, and check it with curl
  - Read `invalid server name or wildcard`, `server name ... is invalid` and `conflicting server name ... ignored`, and fix each
  - Use the empty name, `_`, an IP address, `$hostname` and a Punycode name, and say what `$server_name` holds
  - Say why exact names are the fastest, what `server_names_hash_max_size` and `server_names_hash_bucket_size` size, and when nginx skips the lookup altogether
sources:
  - title: "nginx: Server names"
    url: https://nginx.org/en/docs/http/server_names.html
  - title: "nginx: Module ngx_http_core_module (server_name)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#server_name
  - title: "nginx: Module ngx_http_core_module (server_names_hash_bucket_size)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#server_names_hash_bucket_size
  - title: "nginx: Module ngx_http_core_module (server_names_hash_max_size)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#server_names_hash_max_size
  - title: "nginx: Module ngx_http_core_module ($server_name and $host)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#var_server_name
  - title: "nginx source: ngx_http_core_server_name(), src/http/ngx_http_core_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c
resources:
  - title: "RFC 3492: Punycode"
    url: https://www.rfc-editor.org/rfc/rfc3492
    kind: spec
    note: "How a name with non-ASCII letters is written in ASCII, the form server_name needs."
  - title: "nginx: Setting up hashes"
    url: https://nginx.org/en/docs/hash.html
    kind: reference
    note: "How the server name tables are sized, which the configuration language module covered."
---

## server_name

[`server_name`](https://nginx.org/en/docs/http/ngx_http_core_module.html#server_name) lists the names a server answers to. Its context is `server`, it takes any number of names, and its default is `server_name "";`, the empty name. [Server names](https://nginx.org/en/docs/http/server_names.html) is the guide to it. A name is one of:

| Kind | Written | Matches |
| --- | --- | --- |
| Exact | `example.test` | that name only |
| Leading wildcard | `*.example.test` | any name ending in `.example.test`, at any depth, but not `example.test` itself |
| Trailing wildcard | `shop.*` | any name starting with `shop.` |
| Dot shorthand | `.shop.test` | `shop.test` and every name under it; it is a leading wildcard that also covers the bare name |
| Regular expression | `~^api\.` | any name the PCRE expression after the `~` matches |

Names are compared without regard to case: nginx lowercases the exact and wildcard names in the configuration, and the name in each request. The star of a wildcard stands for whole labels, so it may only be the first or the last part, next to a dot.

## A server for each kind

One file with a server of each kind, each written on one line, which nginx reads as well as several, and each answering with its own `server_name`:

```console runnable
$ sudo tee /etc/nginx/conf.d/names.conf > /dev/null <<'EOF'
> server { listen 80 default_server; server_name _; default_type text/plain; return 200 "default server\n"; }
> server { listen 80; server_name example.test www.example.test; default_type text/plain; return 200 "exact (server_name=$server_name)\n"; }
> server { listen 80; server_name *.example.test; default_type text/plain; return 200 "*.example.test\n"; }
> server { listen 80; server_name *.preview.example.test; default_type text/plain; return 200 "*.preview.example.test\n"; }
> server { listen 80; server_name shop.*; default_type text/plain; return 200 "shop.*\n"; }
> server { listen 80; server_name .shop.test; default_type text/plain; return 200 ".shop.test\n"; }
> server { listen 80; server_name ~^api\.; default_type text/plain; return 200 "regex ^api\n"; }
> server { listen 80; server_name ~\.other\.test$; default_type text/plain; return 200 "regex other.test\n"; }
> server { listen 80; server_name ~^(?<branch>[a-z0-9-]+)\.preview\.test$; default_type text/plain; return 200 "regex preview (branch=$branch)\n"; }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://127.0.0.1/ 2>/dev/null | grep -qx 'default server' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for h in example.test www.example.test api.example.test a.b.example.test shop.example.test pr-7.preview.example.test shop.other.test shop.test www.shop.test api.other.test www.other.test feat-x.preview.test nosuch.test 127.0.0.1; do printf '%-26s ' $h; curl -sS -m 10 --resolve $h:80:127.0.0.1 http://$h/; done
example.test               exact (server_name=example.test)
www.example.test           exact (server_name=example.test)
api.example.test           *.example.test
a.b.example.test           *.example.test
shop.example.test          *.example.test
pr-7.preview.example.test  *.preview.example.test
shop.other.test            shop.*
shop.test                  .shop.test
www.shop.test              .shop.test
api.other.test             regex ^api
www.other.test             regex other.test
feat-x.preview.test        regex preview (branch=feat-x)
nosuch.test                default server
127.0.0.1                  default server
```
<!-- capture: every line of the table; the text below explains each winner -->

`listen 80 default_server` on the first server makes it the default for port 80, over the stock server, which still answers for `localhost`. The texts of the regular-expression servers leave out the expressions' `$` and `\`: in a `return` text, a `$` starts a variable. The table, line by line, is the search order at work.

## The order nginx searches

For the servers on the connection's address and port, nginx tries, and stops at the first that matches:

1. **The exact name.**
2. **The longest wildcard name that starts with a star**, `*.example.test` or a dot shorthand.
3. **The longest wildcard name that ends with a star**, `shop.*`.
4. **The first regular expression that matches, in the order of the configuration.**

So, from the table:

- **`www.example.test`** is an exact name of the second server, and `$server_name` there is `example.test`: it holds the server's **primary name**, the first one on its `server_name` line, not the name asked for.
- **`api.example.test`** matches `*.example.test` and `~^api\.`. The wildcard wins: every wildcard is tried before any regular expression, wherever they are in the file.
- **`a.b.example.test`**: a leading wildcard covers any number of labels.
- **`shop.example.test`** matches `*.example.test` and `shop.*`. A leading wildcard comes before a trailing one.
- **`pr-7.preview.example.test`** matches both leading wildcards, and the longer one, `*.preview.example.test`, wins.
- **`shop.test`** and **`www.shop.test`**: `.shop.test` covers both. It counts as a leading wildcard, so it beats `shop.*` for `shop.test` too.
- **`api.other.test`** matches both `~^api\.` and `~\.other\.test$`; of regular expressions, the first in the file wins. **`www.other.test`** matches only the second.
- **`feat-x.preview.test`**: a regular expression with a named capture, whose value the server uses. [[the-configuration-language]] covered captures in `server_name`, and why braces in one need quotes.
- **`nosuch.test`** and **`127.0.0.1`**: nothing matched, so the default server answered.

Only the order of the regular expressions comes from the file. Exact names and wildcards win by kind and length, wherever they are written.

## Names nginx refuses

A star in the middle, or a star not next to a dot:

```console runnable
$ printf 'server { listen 80; server_name www.*.example.test; }\n' | sudo tee /etc/nginx/conf.d/bad.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1
nginx: [emerg] invalid server name or wildcard "www.*.example.test" on 0.0.0.0:80

$ printf 'server { listen 80; server_name *example.test; }\n' | sudo tee /etc/nginx/conf.d/bad.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1
nginx: [emerg] server name "*example.test" is invalid in /etc/nginx/conf.d/bad.conf:1

$ sudo rm /etc/nginx/conf.d/bad.conf
```
<!-- capture: the two messages; the first has no file and line, the second has -->

- **`server name "*example.test" is invalid`** comes from the parser as it reads the line, so it has a file and line: a star must be followed by a dot.
- **`invalid server name or wildcard ... on 0.0.0.0:80`** comes later, while nginx builds the name tables of each address and port, so it names the address instead of a line. `www.*.example.test` has its star in the middle, which no table can hold. To match it, use a regular expression, `~^www\.[^.]+\.example\.test$`.

## Two servers, one name

A name may belong to one server per address and port. A second claim is not an error:

```console runnable
$ printf 'server { listen 80; server_name example.test dup.example.test; default_type text/plain; return 200 "the second server\\n"; }\n' | sudo tee /etc/nginx/conf.d/zz-dup.conf > /dev/null; sudo nginx -t
nginx: [warn] conflicting server name "example.test" on 0.0.0.0:80, ignored
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ sudo nginx -s reload; i=0; until curl -sS -m 10 --resolve dup.example.test:80:127.0.0.1 http://dup.example.test/ 2>/dev/null | grep -q second || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for h in dup.example.test example.test; do printf '%-18s ' $h; curl -sS -m 10 --resolve $h:80:127.0.0.1 http://$h/; done
nginx: [warn] conflicting server name "example.test" on 0.0.0.0:80, ignored
dup.example.test   the second server
example.test       exact (server_name=example.test)

$ sudo rm /etc/nginx/conf.d/zz-dup.conf; sudo nginx -s reload
```
<!-- capture: the warning from the test and again from nginx -s reload, which reads the configuration too; dup.example.test reaches the new server and example.test stays with the first -->

`[warn]`, so the test passes and the reload goes ahead, and the second claim is **ignored**: `zz-dup.conf` is read last, and `example.test` stays with the server that had it first. The new server is live, as its other name, `dup.example.test`, shows, and the loop waits for that. `nginx -s reload` printed the warning again, since it reads the whole configuration before it signals the master, and the master logs it in `error.log` as well. Still, it is easy to miss; nothing else tells you that a server you just wrote never answers for that name. The same name in servers on different ports, or different addresses, is no conflict at all: each address and port has its own tables.

## Names that are not host names

- **The empty name, `""`**, is the default `server_name`, so a server with no `server_name` line has it. It matches a request that carries no name, an HTTP/1.0 request with no `Host` header. The next lesson sends one.
- **`_`** is nothing special. The guide calls it one of many invalid names that never meet a real one, and `--` or `!@#` would do as well. What makes a catch-all server catch everything is `default_server` on its `listen`, never its name; `_` only documents the intent. In the same way, the old name `*` never meant "all names" and is deprecated.
- **An IP address** is a name when a client asks for the address itself, `http://192.0.2.10/`: the `Host` header then holds the address, so `server_name 192.0.2.10;` matches it.
- **`$hostname`** as a parameter is replaced by the machine's host name when the configuration loads.
- **Internationalized names** go in Punycode, the ASCII form the browser sends: `bücher.example.test` is `xn--bcher-kva.example.test` on the `server_name` line.

The machine's own name, and an address used as a name:

```console runnable
$ sudo tee /etc/nginx/conf.d/misc.conf > /dev/null <<'EOF'
> server { listen 80; server_name $hostname; default_type text/plain; return 200 "the machine's own name: $server_name\n"; }
> server { listen 80; server_name 127.0.0.1; default_type text/plain; return 200 "asked for by address\n"; }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://127.0.0.1/ 2>/dev/null | grep -q 'by address' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; hostname; curl -sS -m 10 -H "Host: $(hostname)" http://127.0.0.1/; curl -sS -m 10 http://127.0.0.1/; curl -sS -m 10 http://127.0.0.2/
node1
the machine's own name: node1
asked for by address
default server

$ sudo rm /etc/nginx/conf.d/misc.conf; sudo nginx -s reload
```
<!-- capture: the node's host name, which the text below does not depend on -->

- **`$hostname`** became the node's name, and `$server_name` shows the server's primary name as it was loaded. **`-H "Host: $(hostname)"`** sends that name; the shell fills in `$(hostname)` first.
- **`http://127.0.0.1/`** sends `Host: 127.0.0.1`, which is now an exact name. **`127.0.0.2`** is not, so it got the default server of `*:80`.

## Why exact names are fastest

For each address and port, nginx keeps the exact names, the leading wildcards and the trailing wildcards in three hash tables, built when the configuration loads and searched in that order. Regular expressions are a list tried one by one. So:

- An exact name costs one hash lookup. A wildcard lookup goes label by label, so it is slower. A regular expression is run in turn against every name that reaches the list, and nothing scales worse. The guide's advice is to prefer exact names, and it even prefers `example.test www.example.test *.example.test` to `.example.test`, since the shorthand is stored as a wildcard.
- When a server is alone on an address and port, nginx tests no names at all and builds no tables for it, unless its name is a regular expression with captures, which has to run to set them. The 127.0.0.2 server of the last lesson was that case.
- The tables are sized by [`server_names_hash_max_size`](https://nginx.org/en/docs/http/ngx_http_core_module.html#server_names_hash_max_size), 512 by default, and [`server_names_hash_bucket_size`](https://nginx.org/en/docs/http/ngx_http_core_module.html#server_names_hash_bucket_size), the CPU's cache line, 32, 64 or 128 bytes; both go in `http`. [[the-configuration-language]] showed the error a long name gives and the warning a thousand names give, and how to fix each.

```console runnable
$ sudo rm /etc/nginx/conf.d/names.conf; sudo nginx -s reload
```

```mistakes
- **Expecting the first server in the file to win.** Exact names, then the longest leading wildcard, then the longest trailing one, then regular expressions in file order. Only the regular expressions go by order.
- **Writing a regular expression for a name a wildcard already covers.** `~^api\.` never sees `api.example.test` while `*.example.test` is there.
- **Expecting `*.example.test` to match `example.test`.** It does not; list both, or use `.example.test`.
- **Putting a star in the middle.** `www.*.example.test` is refused; use a regular expression.
- **Missing the `conflicting server name` warning.** The second server never gets the name, and the test still says successful.
- **Thinking `server_name _;` makes a catch-all.** `default_server` does; `_` is just a name nothing uses.
```

## Practice

```quiz
id: sn-order
question: "Servers on port 80 have the names *.example.test, shop.* and ~^shop\\. . Which answers shop.example.test?"
options:
  - text: "*.example.test, because a leading wildcard is tried before a trailing one and before any regular expression"
    correct: true
  - "shop.*, because it is more specific"
  - "~^shop\\., because regular expressions are tried first"
  - "Whichever is first in the file"
explain: "Exact, longest leading wildcard, longest trailing wildcard, first regular expression."
```

```quiz
id: sn-longest
question: "*.example.test and *.preview.example.test are on two servers. Which gets pr-1.preview.example.test?"
options:
  - "The one first in the file"
  - text: "*.preview.example.test, the longest matching leading wildcard"
    correct: true
  - "*.example.test, the shortest"
  - "Neither: a name may match one wildcard only"
explain: "Among wildcards of the same kind, the longest match wins."
```

```quiz
id: sn-regex-order
question: "Two servers have ~^api\\. and ~\\.other\\.test$, in that order. Which answers api.other.test?"
options:
  - text: "The ~^api\\. server, the first regular expression in the configuration that matches"
    correct: true
  - "The ~\\.other\\.test$ server, the longer expression"
  - "The default server, as two expressions match"
  - "nginx warns about a conflict"
explain: "Regular expressions are the one kind of name tried in file order."
```

```quiz
id: sn-primary
question: "A server has server_name example.test www.example.test;. A request asks for www.example.test. What is $server_name?"
options:
  - "www.example.test"
  - text: "example.test, the server's primary name, the first on its line"
    correct: true
  - "Empty"
  - "The value of the Host header"
explain: "$host has the name asked for; $server_name the server's first name."
```

```quiz
id: sn-conflict-quiz
question: "nginx -t warns: conflicting server name \"example.test\" on 0.0.0.0:80, ignored. What happens after a reload?"
options:
  - "The reload is refused"
  - text: "The reload goes ahead, and the name stays with the server that claimed it first"
    correct: true
  - "The last server to claim the name gets it"
  - "Requests for the name alternate between the two servers"
explain: "It is a warning; the second claim is ignored."
```

```task
id: sn-sites
title: One file of names
goal: |
  Write `/etc/nginx/conf.d/sites.conf` with servers on port 80 so that:

  - `example.test` and `www.example.test` answer `main`;
  - every other name under `example.test`, at any depth, answers `sub`;
  - a name `pr-NUMBER.preview.test`, where NUMBER is one or more digits, answers `preview NUMBER`, so `pr-42.preview.test` answers `preview 42`;
  - every other name, and a request to the bare address, answers `unknown`.

  Then reload. (The setup removes the lesson's `names.conf`, which claims some of the same names.)
setup: |
  sudo rm -f /etc/nginx/conf.d/names.conf /etc/nginx/conf.d/bad.conf /etc/nginx/conf.d/zz-dup.conf /etc/nginx/conf.d/misc.conf /etc/nginx/conf.d/a-shop.conf /etc/nginx/conf.d/shop.conf
  sudo nginx -t && sudo nginx -s reload
hints:
  - "Four servers: a `default_server`, an exact pair, a leading wildcard, and a regular expression with a named capture."
  - "`server_name ~^pr-(?<pr>[0-9]+)\\.preview\\.test$;` and `return 200 \"preview $pr\\n\";`"
checks:
  - name: example.test and www.example.test answer main
    run: for h in example.test www.example.test; do curl -sS -m 10 --resolve $h:80:127.0.0.1 http://$h/ 2>&1 | head -n 1; done
    expect: |
      main
      main
    within: 30
  - name: Other names under example.test answer sub
    run: for h in api.example.test a.b.example.test; do curl -sS -m 10 --resolve $h:80:127.0.0.1 http://$h/ 2>&1 | head -n 1; done
    expect: |
      sub
      sub
  - name: pr-42.preview.test answers preview 42
    run: curl -sS -m 10 --resolve pr-42.preview.test:80:127.0.0.1 http://pr-42.preview.test/ 2>&1 | head -n 1
    expect: preview 42
  - name: Everything else answers unknown
    run: for h in pr-x.preview.test other.test 127.0.0.1; do curl -sS -m 10 --resolve $h:80:127.0.0.1 http://$h/ 2>&1 | head -n 1; done
    expect: |
      unknown
      unknown
      unknown
solution: |
  sudo tee /etc/nginx/conf.d/sites.conf > /dev/null <<'EOF'
  server {
      listen 80 default_server;
      server_name _;
      default_type text/plain;
      return 200 "unknown\n";
  }
  server {
      listen 80;
      server_name example.test www.example.test;
      default_type text/plain;
      return 200 "main\n";
  }
  server {
      listen 80;
      server_name *.example.test;
      default_type text/plain;
      return 200 "sub\n";
  }
  server {
      listen 80;
      server_name ~^pr-(?<pr>[0-9]+)\.preview\.test$;
      default_type text/plain;
      return 200 "preview $pr\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: sn-conflict
title: The shop that never answers
goal: |
  The setup writes two files. `a-shop.conf` is an old server for `shop.example.test` and `old.shop.example.test` that answers `old shop`; `shop.conf` is the new server for `shop.example.test` that answers `new shop`. Every test warns, and the new server never gets its name. Make `shop.example.test` answer `new shop` and `old.shop.example.test` keep answering `old shop`, so that `nginx -t` gives no warning, and reload. Do not change `shop.conf`.
setup: |
  sudo rm -f /etc/nginx/conf.d/names.conf /etc/nginx/conf.d/sites.conf /etc/nginx/conf.d/bad.conf /etc/nginx/conf.d/zz-dup.conf /etc/nginx/conf.d/misc.conf
  sudo tee /etc/nginx/conf.d/a-shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test old.shop.example.test;
      default_type text/plain;
      return 200 "old shop\n";
  }
  EOF
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      default_type text/plain;
      return 200 "new shop\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
hints:
  - "`sudo nginx -t` names the name and the address."
  - "The first server to claim a name keeps it. Take `shop.example.test` off the old server's line."
checks:
  - name: nginx -t gives no warning
    run: sudo nginx -t 2>&1 | grep -c -e '\[warn\]' -e '\[emerg\]' || true
    expect: "0"
  - name: shop.example.test answers new shop
    run: curl -sS -m 10 http://shop.example.test/ 2>&1 | head -n 1
    expect: new shop
    within: 30
  - name: old.shop.example.test answers old shop
    run: curl -sS -m 10 --resolve old.shop.example.test:80:127.0.0.1 http://old.shop.example.test/ 2>&1 | head -n 1
    expect: old shop
  - name: shop.conf is as the setup wrote it
    run: grep -c -e 'server_name shop.example.test;' -e 'return 200 "new shop' /etc/nginx/conf.d/shop.conf
    expect: "2"
solution: |
  sudo sed -i 's/server_name shop.example.test old.shop.example.test;/server_name old.shop.example.test;/' /etc/nginx/conf.d/a-shop.conf
  sudo nginx -t && sudo nginx -s reload
```
