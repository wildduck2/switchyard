---
id: what-survives-a-reload
title: "What survives a reload"
summary: "A reload replaces every worker, so whatever a worker keeps in its own memory starts over. What survives lives in shared memory zones, and the master keeps a zone only when its name, its kind and its size are unchanged. Watch a rate limit's state outlive a reload, see a changed key refused by the reload although nginx -t passes, reset a zone on purpose by renaming or resizing it, and see why a certificate whose file kept its time and inode is not read again (ssl_object_cache_inheritable)."
minutes: 35
objectives:
  - "Sort nginx's state into what each worker holds, what shared memory zones hold, and what is read from disk on each request"
  - "State the rule for keeping a shared memory zone across a reload: same name, same kind, same size"
  - "Show a `limit_req` zone keeping its state through a reload, and starting over when renamed or resized"
  - "Read the reload-only errors for a changed zone key or cache path, and the in-file errors `nginx -t` catches"
  - "Say what survives for TLS session tickets and stub_status counters"
  - "Explain `ssl_object_cache_inheritable` and show a certificate that a reload does not read again"
sources:
  - title: "nginx: ssl_object_cache_inheritable"
    url: https://nginx.org/en/docs/ngx_core_module.html#ssl_object_cache_inheritable
  - title: "nginx: ngx_http_limit_req_module"
    url: https://nginx.org/en/docs/http/ngx_http_limit_req_module.html
  - title: "nginx: Controlling nginx"
    url: https://nginx.org/en/docs/control.html
  - title: "nginx source: src/core/ngx_cycle.c (shared memory kept or created)"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_cycle.c
  - title: "nginx source: src/http/modules/ngx_http_limit_req_module.c (the key check)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_limit_req_module.c
  - title: "nginx source: src/event/ngx_event_openssl_cache.c (inheriting certificates)"
    url: https://github.com/nginx/nginx/blob/master/src/event/ngx_event_openssl_cache.c
resources:
  - title: "nginx source: src/http/ngx_http_file_cache.c (the cache path and levels checks)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_file_cache.c
    kind: reference
    note: "The two reload-only errors a proxy cache can give."
  - title: "nginx CHANGES (1.23.2: session ticket keys in the shared cache)"
    url: https://nginx.org/en/CHANGES
    kind: reference
    note: "Search for 'automatically rotated'."
---

## Three kinds of state

Every reload replaces every worker, even one with nothing to do with the change. So the question for any piece of state is where it lives:

| Where | Examples | After a reload |
| --- | --- | --- |
| In one worker's memory | Round-robin position and failure marks (`max_fails`) of an `upstream` group; keep-alive connections to back ends; the `resolver` cache; `open_file_cache`; `ssl_session_cache builtin` | Gone with the old worker. The new workers start empty |
| In a shared memory zone | `limit_req_zone`, `limit_conn_zone`, a `proxy_cache_path` keys zone, `ssl_session_cache shared:`, stub_status counters | Kept, if the zone is kept (below) |
| On disk, read on each request | Static files, `auth_basic_user_file`, the cache's files | Nothing to reload: the next request reads the file |
| Read when the configuration is loaded | Every `.conf` file and include, `map` and `geo` include files, certificates and keys | Read again, except certificates whose files did not change (the last section) |

Write the reload script from the first lesson again, since `~/lab` starts empty here. It tests, reloads, waits for the new workers, and waits until the old ones stop accepting:

```sh runnable
mkdir -p ~/lab
tee ~/lab/reload.sh > /dev/null <<'EOF'
# reload.sh: test, reload, and wait until only new workers accept
log=/var/log/nginx/error.log
m=$(cat /run/nginx.pid) || exit 1
old=$(ps --ppid "$m" -o pid=)
sudo nginx -t -q || exit 1
n=$(wc -c < "$log")
sudo nginx -s reload || exit 1
i=0
until tail -c +$((n + 1)) "$log" | grep -q 'start worker process'; do
    i=$((i + 1))
    if [ $i -ge 40 ]; then
        tail -c +$((n + 1)) "$log" | grep -E '\[(emerg|alert|crit)\]'
        echo "not reloaded"
        exit 1
    fi
    sleep 0.25
done
accepting() {
    for p in $old; do
        case "$(ps -o args= -p "$p")" in
            *"worker process") return 0 ;;
        esac
    done
    return 1
}
i=0
while accepting && [ $i -lt 40 ]; do
    i=$((i + 1))
    sleep 0.25
done
echo "reloaded"
EOF
```

## The rule for shared memory zones

A zone is a named block of memory the master maps before it starts the workers, so every worker sees the same bytes. On a reload, `ngx_init_cycle()` goes through the new configuration's zones and, for each, looks for an old zone with:

- the **same name**,
- the **same kind**: declared by the same module (a `limit_req` zone is not a `limit_conn` zone),
- the **same size**.

If it finds one, the new configuration takes over that memory and its contents, and the module's own check runs (below). If it finds none, it creates an empty zone. Old zones that nothing took over are freed once the old workers are gone. Nothing is logged either way.

One kind of zone is never kept: the `zone` of an `upstream` group. The upstream module marks it as not reusable, so every reload builds it again from the configuration. It shares a group's round robin and failure marks among the workers, not across reloads.

### A rate limit outlives a reload

[`limit_req_zone`](https://nginx.org/en/docs/http/ngx_http_limit_req_module.html#limit_req_zone) and [`limit_req`](https://nginx.org/en/docs/http/ngx_http_limit_req_module.html#limit_req), which [[rate-and-connection-limits]] teaches, keep each client's last request in a zone:

| Syntax | Context |
| --- | --- |
| `limit_req_zone key zone=name:size rate=rate [sync];` | `http` |
| `limit_req zone=name [burst=number] [nodelay \| delay=number];` | `http`, `server`, `location` |

One request a minute per address, on a server that serves the stock page. It must serve a file, not `return`: `return` answers in the rewrite phase, before `limit_req` would run.

```sh runnable
sudo tee /etc/nginx/conf.d/limit.conf > /dev/null <<'EOF'
limit_req_zone $binary_remote_addr zone=perip:1m rate=1r/m;

server {
    listen 80;
    server_name example.test;
    root /usr/share/nginx/html;
    limit_req zone=perip;
}
EOF
sh ~/lab/reload.sh
```

- **`$binary_remote_addr`**: the client's address in 4 bytes (16 for IPv6), the key each entry is stored under.
- **`zone=perip:1m`**: the zone's name and size, one megabyte.
- **`rate=1r/m`**: one request a minute. With no `burst`, a second request within the minute is refused with 503, `limit_req_status`'s default.

```console runnable
$ for i in 1 2; do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/; done
200
503

$ sh ~/lab/reload.sh && curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/
reloaded
503

$ grep 'limiting requests' /var/log/nginx/error.log | tail -n 1
2026/11/17 10:20:05 [error] 1340#1340: *12 limiting requests, excess: 0.950 by zone "perip", client: 127.0.0.1, server: example.test, request: "GET / HTTP/1.1", host: "example.test"
```
<!-- capture: 200 then 503; after the reload still 503, from a new worker's PID; the excess value varies -->

The configuration did not change at all, and the reload still replaced every worker: the 503 after it came from a **new** worker (a PID the log has not shown before), which found 127.0.0.1's last request in the zone. Same name, same kind, same size: the zone and its contents were kept.

A change to `rate` or to `limit_req`'s `burst` keeps the zone too, since neither is part of the rule: the new workers apply the new rate to the old counts.

### A changed key: refused by the reload, passed by the test

Key the zone on `$remote_addr`, the address as text, instead:

```console runnable
$ sudo sed -i 's/limit_req_zone $binary_remote_addr/limit_req_zone $remote_addr/' /etc/nginx/conf.d/limit.conf; sudo nginx -t -q && echo "test passed"; sh ~/lab/reload.sh; echo "exit $?"
test passed
2026/11/17 10:21:00 [emerg] 1200#1200: limit_req "perip" uses the "$remote_addr" key while previously it used the "$binary_remote_addr" key
not reloaded
exit 1
```
<!-- capture: the test passes and the reload is refused with this emerg -->

Name, kind and size match, so the master hands the old zone to the module, and `limit_req` checks that the key is the same: entries stored under 4-byte binary addresses would never match lookups by text, so it refuses. `nginx -t` had no old zone to compare with and passed. `limit_conn` has the same check, with `limit_conn "NAME" uses the "..." key while previously it used the "..." key`.

There is no way to change a key and keep the counts, since they were counted by the old key. Give the zone a new name, and the master creates it empty:

```console runnable
$ sudo sed -i 's/perip/byaddr/' /etc/nginx/conf.d/limit.conf; sh ~/lab/reload.sh && for i in 1 2; do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/; done
reloaded
200
503
```

`sed 's/perip/byaddr/'` renames it on both lines. The first request passed: an empty zone, so every client had a fresh allowance at that moment. On a login form that is a short window in which every attacker starts over; choose when to do it.

### A new size is a new zone

```console runnable
$ sudo sed -i 's/byaddr:1m/byaddr:2m/' /etc/nginx/conf.d/limit.conf; sh ~/lab/reload.sh && curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/
reloaded
200
```

The name is the same, but the size is not, so the master created a new, empty zone and freed the old one: the 503 this client had earned is forgotten. Growing a zone that ran full therefore resets it. The key check never ran, which also makes a size change, like a new name, a way past the key error.

### Errors inside one configuration

These are about the files alone, so `nginx -t` catches them:

| Mistake | Error |
| --- | --- |
| A `limit_conn_zone` named like a `limit_req_zone` | `the shared memory zone "byaddr" is already declared for a different use` |
| The same zone given two sizes | `the size 2097152 of shared memory zone "byaddr" conflicts with already declared size 1048576` |

```console runnable
$ echo 'limit_conn_zone $binary_remote_addr zone=byaddr:2m;' | sudo tee /etc/nginx/conf.d/zz-conn.conf > /dev/null; sudo nginx -t; sudo rm /etc/nginx/conf.d/zz-conn.conf
nginx: [emerg] the shared memory zone "byaddr" is already declared for a different use in /etc/nginx/conf.d/zz-conn.conf:1
nginx: configuration file /etc/nginx/nginx.conf test failed
```

### Cache zones

A `proxy_cache_path` keys zone holds the index of what is in the cache folder ([[proxy-caching]]). A kept zone keeps that index, so nothing needs to read the folder again. The cache module adds its own reload checks, both `emerg` and both passed by `nginx -t`:

| Change, same `keys_zone` name and size | Error at the reload |
| --- | --- |
| Another folder | `cache "NAME" uses the "/new/path" cache path while previously it used the "/old/path" cache path` |
| Other `levels` | `cache "NAME" had previously different levels` |

The way past both is the same: a new zone name, and the cache starts cold.

## TLS sessions and counters

- **Session tickets.** [[tls-in-nginx]] showed that a client can resume a TLS session with a ticket encrypted by a key only the server knows. Since 1.23.2 ("TLS session tickets encryption keys are now automatically rotated when using shared memory in the `ssl_session_cache` directive"), the keys live in the `ssl_session_cache shared:` zone, so a reload keeps them and tickets issued before it still work. Without a shared cache, every reload makes new random keys, and every client's ticket stops working: no error, just a full handshake on the next connection.
- **stub_status counters** (`accepts`, `handled`, `requests`) live in shared memory the master sets up once, so they keep counting through reloads. A binary upgrade or a restart starts them at zero, which [[observability]] has to allow for when it turns them into rates.

## Certificates that are not read again

[`ssl_object_cache_inheritable`](https://nginx.org/en/docs/ngx_core_module.html#ssl_object_cache_inheritable) (1.27.4):

| Syntax | Default | Context |
| --- | --- | --- |
| `ssl_object_cache_inheritable on \| off;` | `ssl_object_cache_inheritable on;` | `main` |

"If enabled, SSL objects (SSL certificates, secret keys, trusted CA certificates, CRL lists) will be inherited across configuration reloads. SSL objects loaded from a file are inherited if the modification time and file index has not been changed since the previous configuration load." The file index is the inode. So since 1.27.4, a reload re-reads a certificate only when its file changed time or inode; a server with thousands of certificates reloads much faster. Keys given as `data:` are always inherited, `engine:` keys never, and certificates loaded through variables cannot be.

Renewals write a new file or at least a new time, so they are picked up. The trap is a tool that writes into the same file and then puts the old time back, as `cp -p` onto the live file or a configuration management tool that sets times can. Do that on purpose:

```console runnable
$ nlab cert www.example.test
/home/learner/lab/certs/www.example.test.crt and www.example.test.key for www.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```

```sh runnable
sudo tee /etc/nginx/conf.d/tls.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
    return 200 "tls\n";
}
EOF
sh ~/lab/reload.sh
```

```console runnable
$ openssl s_client -connect 127.0.0.1:443 -servername www.example.test < /dev/null 2>/dev/null | openssl x509 -noout -serial
serial=5A1FC2D407E3B9910C2B6F0E84A1D355
```
<!-- capture: the serial is random; the next blocks compare against it -->

**`openssl s_client`** connects and prints the certificate the server sent; **`openssl x509 -noout -serial`** reads it and prints only its serial number, which `nlab cert` makes random each time. Now issue a second certificate, write it into the live files in place, and put their old times back:

```console runnable
$ c=~/lab/certs; cp -p $c/www.example.test.crt $c/was.crt; cp -p $c/www.example.test.key $c/was.key; nlab cert next.example.test www.example.test
/home/learner/lab/certs/next.example.test.crt and next.example.test.key for next.example.test www.example.test, signed by the lab CA /etc/nlab/ca/ca.crt

$ c=~/lab/certs; cat $c/next.example.test.crt > $c/www.example.test.crt; cat $c/next.example.test.key > $c/www.example.test.key; touch -r $c/was.crt $c/www.example.test.crt; touch -r $c/was.key $c/www.example.test.key; stat -c '%i %Y %n' $c/was.crt $c/www.example.test.crt
1310730 1794967200 /home/learner/lab/certs/was.crt
1310722 1794967200 /home/learner/lab/certs/www.example.test.crt
```
<!-- capture: inode numbers and times vary; the two times are equal -->

- **`cp -p`** keeps a copy of each live file with its modification time, to copy the time back from.
- **`nlab cert next.example.test www.example.test`** makes a new key and a certificate for both names, named after the first.
- **`cat new > live`** writes into the existing file: same inode. **`touch -r was.crt live`** sets the live file's modification time to the copy's, the time it had before.
- **`stat -c '%i %Y %n'`** prints the inode, the modification time in seconds and the name: the live file has the time it had at the last load.

```console runnable
$ sh ~/lab/reload.sh; openssl x509 -noout -serial -in ~/lab/certs/www.example.test.crt; openssl s_client -connect 127.0.0.1:443 -servername www.example.test < /dev/null 2>/dev/null | openssl x509 -noout -serial
reloaded
serial=1C9E07A2B5D84F60E3A1C2B9D0F48E77
serial=5A1FC2D407E3B9910C2B6F0E84A1D355
```
<!-- capture: the file's serial is the new one; the served serial is still the first one -->

The file holds the new certificate; nginx serves the old one. The reload compared time and inode, found both unchanged, and kept the objects it had in memory. Give the files a new time and reload:

```console runnable
$ touch ~/lab/certs/www.example.test.crt ~/lab/certs/www.example.test.key; sh ~/lab/reload.sh; openssl s_client -connect 127.0.0.1:443 -servername www.example.test < /dev/null 2>/dev/null | openssl x509 -noout -serial
reloaded
serial=1C9E07A2B5D84F60E3A1C2B9D0F48E77
```

Touch both: each file is judged alone, and a new certificate loaded with the old, inherited key would not match. If your tooling keeps times when it writes in place, either change that, or set `ssl_object_cache_inheritable off;` in the main context, and every reload reads every certificate again, as nginx did before 1.27.4.

## And a binary upgrade

A binary upgrade (the fourth lesson) starts a new master, a fresh process with no old configuration to take zones from: every zone is new and empty, rate limits and connection counts start over, stub_status counts from zero, and session tickets issued before it no longer work. A cache's files stay on disk; the new master's cache loader reads the folder again to rebuild the index.

```mistakes
- **Changing a zone's key and testing with `nginx -t` only.** The test passes; the reload is refused with `uses the ... key while previously it used the ... key`.
- **Resizing a full zone without expecting a reset.** A new size is a new, empty zone.
- **Expecting per-worker state to survive.** Round robin, failure marks (with or without an upstream `zone`), keep-alive connections to back ends and the resolver cache all start over at every reload.
- **A `return` in a location with `limit_req`.** `return` answers before the limit is checked, so nothing is limited; serve a file or proxy instead.
- **Writing a certificate in place and keeping its time.** `ssl_object_cache_inheritable` (on by default since 1.27.4) keeps serving the old one after a reload.
- **Session tickets without a shared cache.** Every reload makes new ticket keys and silently ends every client's resumption.
```

## Practice

```quiz
id: ws-rule
question: "On a reload, when does the master keep a shared memory zone and its contents?"
options:
  - "Always, when the zone's name is the same"
  - text: "When the name, the module that declared it and the size are all the same"
    correct: true
  - "Only when the configuration did not change"
  - "Never: zones are rebuilt at every reload"
explain: "Then the module's own check runs, such as limit_req comparing keys."
```

```quiz
id: ws-resize
question: "A `limit_req_zone` ran full, and you change `zone=perip:1m` to `zone=perip:10m` and reload. What happens to the clients' counts?"
options:
  - "They are copied into the bigger zone"
  - text: "They start over: a new size makes a new, empty zone"
    correct: true
  - "The reload is refused until the old zone is emptied"
  - "Nothing; sizes are read only at start"
explain: "The master matches zones by name, kind and size; a different size is a different zone."
```

```quiz
id: ws-test-passes
question: "Why does `nginx -t` pass a changed `limit_req_zone` key that the reload refuses?"
options:
  - "Because the key is checked only when requests arrive"
  - text: "Because the test runs as a new process with no old zone to compare the key with"
    correct: true
  - "Because `-t` skips shared memory"
  - "Because the error is only a warning"
explain: "The key check runs when the master hands an old zone to the new configuration, which only happens in a reload."
```

```quiz
id: ws-cert
question: "With `ssl_object_cache_inheritable on`, which change to a certificate file does a reload pick up?"
options:
  - text: "A new file renamed into place"
    correct: true
    why: "A new inode."
  - text: "The same file written in place, with a new modification time"
    correct: true
    why: "A new time."
  - "The same file written in place, with its old modification time put back"
  - "Any change at all: nginx compares the contents"
explain: "nginx compares the modification time and the inode, not the contents."
```

```task
id: ws-key
title: Change a zone's key without a restart
goal: |
  `/etc/nginx/conf.d/task-limit.conf` limits `shop.example.test` to one request a minute per client, with a zone named `lab` keyed on `$remote_addr`. Key the limit on `$binary_remote_addr` instead, and get the change running without a restart: the master must keep its PID. Editing the key alone will be refused at the reload; find a way the master accepts. The limit must still work: one request a minute, then 503.
setup: |
  mkdir -p /home/learner/lab
  sudo rm -f /etc/nginx/conf.d/limit.conf
  sudo tee /etc/nginx/conf.d/task-limit.conf > /dev/null <<'EOF'
  limit_req_zone $remote_addr zone=lab:1m rate=1r/m;

  server {
      listen 80;
      server_name shop.example.test;
      root /usr/share/nginx/html;
      limit_req zone=lab;
  }
  EOF
  n=$(wc -c < /var/log/nginx/error.log)
  sudo nginx -t -q && sudo nginx -s reload
  i=0; until tail -c +$((n + 1)) /var/log/nginx/error.log | grep -q 'start worker process' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  wc -c < /var/log/nginx/error.log > /home/learner/lab/.mark
  cat /run/nginx.pid > /home/learner/lab/.master
hints:
  - "The key is checked only when the master hands the old zone over, which needs the same name and size."
  - "Rename the zone on both lines, for example `lab` to `lab2`, along with the key; then test and reload."
checks:
  - name: The files key the limit on $binary_remote_addr
    run: sudo nginx -T 2>/dev/null | grep -E '^\s*limit_req_zone' | grep -c 'binary_remote_addr'
    expect: "1"
  - name: The last reload since the task started was applied
    run: |
      n=$(cat /home/learner/lab/.mark)
      tail -c +$((n + 1)) /var/log/nginx/error.log | awk '/ reconfiguring$/ {r = 1; ok = 0; err = ""} r && /start worker process/ {ok = 1} r && /\[emerg\]/ {err = $0} END {if (r == 0) print "no reload since the task started"; else if (ok) print "applied"; else print "refused: " err}'
    expect: applied
    within: 30
  - name: The master is the one that was running before
    run: |
      [ "$(cat /run/nginx.pid)" = "$(cat /home/learner/lab/.master)" ] && echo same || echo "the master is now $(cat /run/nginx.pid), it was $(cat /home/learner/lab/.master): reload instead of restarting"
    expect: same
  - name: The limit works, one request then 503
    run: |
      a=$(curl -sS -m 5 -o /dev/null -w '%{http_code}' http://shop.example.test/ 2>&1)
      b=$(curl -sS -m 5 -o /dev/null -w '%{http_code}' http://shop.example.test/ 2>&1)
      echo "$a $b"
    match: '(200|503) 503'
solution: |
  sudo sed -i 's/limit_req_zone \$remote_addr zone=lab:/limit_req_zone $binary_remote_addr zone=lab2:/; s/zone=lab;/zone=lab2;/' /etc/nginx/conf.d/task-limit.conf
  sudo nginx -t && sudo nginx -s reload
```
