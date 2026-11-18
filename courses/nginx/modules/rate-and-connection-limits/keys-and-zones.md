---
id: keys-and-zones
title: "Keys, zones and several limits"
summary: "The key decides who shares a budget and the zone decides how many budgets nginx can remember. Size a zone from the bytes each state takes, see what a full zone does, exempt trusted addresses by giving them an empty key, stack a per-client and a per-server limit and read which one refused, give classes of clients their own rates without the Plus-only rate variable, keep state through a reload and read the error a changed key leaves in the log, and keep keys honest behind a proxy."
minutes: 40
objectives:
  - "Choose `$binary_remote_addr` for a per-client key, and size a zone from the bytes each state takes"
  - "Say what a full `limit_req` zone and a full `limit_conn` zone do, and why a zone is per machine"
  - "Exempt trusted addresses with an empty key built by `geo` and `map`"
  - "Apply several limits at once, read which one refused, and key a limit by server, by URI or by class of client"
  - "Keep state through a reload, and recognise the failed reload a changed key causes"
  - "Keep keys honest behind a proxy and with clients that share or rotate addresses"
sources:
  - title: "nginx: ngx_http_limit_req_module"
    url: https://nginx.org/en/docs/http/ngx_http_limit_req_module.html
  - title: "nginx: ngx_http_limit_conn_module"
    url: https://nginx.org/en/docs/http/ngx_http_limit_conn_module.html
  - title: "nginx: ngx_http_geo_module"
    url: https://nginx.org/en/docs/http/ngx_http_geo_module.html
  - title: "nginx: ngx_http_map_module"
    url: https://nginx.org/en/docs/http/ngx_http_map_module.html
  - title: "nginx: ngx_http_realip_module"
    url: https://nginx.org/en/docs/http/ngx_http_realip_module.html
  - title: "nginx: ngx_stream_zone_sync_module (NGINX Plus)"
    url: https://nginx.org/en/docs/stream/ngx_stream_zone_sync_module.html
  - title: "nginx source: src/http/modules/ngx_http_limit_req_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_limit_req_module.c
  - title: "nginx source: src/core/ngx_cycle.c (shared memory on reload)"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_cycle.c
  - title: "NGINX Community Blog: Rate Limiting with NGINX"
    url: https://blog.nginx.org/blog/rate-limiting-nginx
---

## The key decides who shares a budget

`limit_req_zone` keeps one state per distinct key value. Two requests with the same key share a budget; two with different keys never touch each other's. Choosing the key is choosing what you limit:

| Key | One budget per | Use |
| --- | --- | --- |
| `$binary_remote_addr` | client address | the usual per-client limit |
| `$server_name` | server | a ceiling for the whole site, whoever asks |
| `$binary_remote_addr$uri` | client and URL | each page its own budget per client |
| `$http_x_api_key` | API key | a limit per customer, if the header is trustworthy |
| `$limit_key` from a `map` | whatever the map decides | exemptions and classes, below |

The docs explain the first choice: "Note that instead of `$remote_addr`, the `$binary_remote_addr` variable is used here. The `$binary_remote_addr` variable's size is always 4 bytes for IPv4 addresses or 16 bytes for IPv6 addresses." `$remote_addr` is the same address as text, 7 to 15 characters for IPv4 and up to 39 for IPv6. Both name the client the same way; the binary one is shorter, fixed in size and cheaper to compare, which is why every example uses it.

## How big a zone

The state stores the key and a few numbers. For `limit_req`, "The stored state always occupies 64 bytes on 32-bit platforms and 128 bytes on 64-bit platforms. One megabyte zone can keep about 16 thousand 64-byte states or about 8 thousand 128-byte states." The node's nginx is 64-bit, so `zone=one:10m` remembers about 80,000 clients. `limit_conn` states are half that size: 64 bytes on 64-bit, about 16,000 per megabyte.

How many clients must it remember? Those seen recently. A `limit_req` state whose bucket has drained and that has been idle for a minute is deleted, a couple at a time, whenever a new key needs room. So size the zone for the distinct clients of about a minute at your busiest, with room to spare: memory is cheap next to a limit that forgets.

What happens when it is full differs between the two modules:

- **`limit_req`**: "If the zone storage is exhausted, the least recently used state is removed. If even after that a new state cannot be created, the request is terminated with an error." Removing a state forgets that client's excess, so a zone too small for a flood quietly gives the flood fresh budgets. The rare second case logs `could not allocate node in limit_req zone "one"` at `alert`, and the request gets the `limit_req_status` code.
- **`limit_conn`**: "If the zone storage is exhausted, the server will return the error to all further requests." No state is removed; every new key is refused until requests finish and free their states.

The smallest zone is eight memory pages, 32 KB on the node, as the first lesson's `is too small` showed.

## One machine at a time

A zone lives in the shared memory of one nginx instance. All its workers share it, so the limit is the same however many workers there are; a second machine behind the same load balancer has its own zone and its own count. Two machines with `rate=10r/s` let a client that is spread across both do up to 20 a second.

NGINX Plus only: the `sync` parameter of `limit_req_zone` (1.15.3) shares the zone between machines through the [zone_sync module](https://nginx.org/en/docs/stream/ngx_stream_zone_sync_module.html). In open source, the same result comes from one of three designs: limit at the single layer in front (a load balancer or CDN, as the last lesson shows), send each client to the same machine (`hash $binary_remote_addr consistent;` in [[upstreams-and-load-balancing]]), or divide the rate by the number of machines and accept that it is approximate.

## A site with exemptions and stacked limits

Requests with an empty key are not counted: "Requests with an empty key value are not accounted." That is the way to exempt someone. A `geo` block sorts addresses ([[variables-and-maps]] built them), and a `map` turns the result into the key. This is the allowlist from the NGINX blog:

```console runnable
$ mkdir -p ~/lab/site/report ~/lab/site/stacked; echo report > ~/lab/site/report/index.html; echo stacked > ~/lab/site/stacked/index.html; echo home > ~/lab/site/index.html; ls ~/lab/site
index.html  report  stacked
```

```sh runnable
sudo tee /etc/nginx/conf.d/limits.conf > /dev/null <<'EOF'
geo $limited {
    default      1;
    127.0.0.1    0;
    192.0.2.0/24 0;
}

map $limited $limit_key {
    0  "";
    1  $binary_remote_addr;
}

limit_req_zone $limit_key          zone=perip:10m rate=1r/m;
limit_req_zone $binary_remote_addr zone=pc:10m    rate=1r/m;
limit_req_zone $server_name        zone=ps:10m    rate=2r/m;

server {
    listen 80;
    server_name example.test;
    root /home/learner/lab/site;
    limit_req_status 429;

    location = /version {
        default_type text/plain;
        return 200 "v1\n";
    }

    location /report/ {
        limit_req zone=perip;
    }

    location /stacked/ {
        limit_req zone=pc;
        limit_req zone=ps burst=1 nodelay;
    }
}
EOF
```

- **`geo $limited`**: 0 for 127.0.0.1 and the office network 192.0.2.0/24, 1 for everyone else.
- **`map $limited $limit_key`**: an empty string for 0, the client's binary address for 1. A `geo` value cannot be a variable, so the map is the step that turns the flag into a key.
- **`perip`**, keyed by `$limit_key`: one request a minute per client, nothing for the exempt.
- **`pc`** and **`ps`**: a per-client zone and a per-server zone, keyed by `$server_name`, for `/stacked/`.
- **`location = /version`**: a page with no limit whose answer changes with each version of the file, so a wait loop can tell when a reload has taken effect. Its `return` is fine: nothing here needs limiting.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/version 2>/dev/null | grep -qx v1 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://example.test/version
v1
```

## Exempt by an empty key

Three requests for `/report/` from 127.0.0.1, then three from 127.0.0.2:

```console runnable
$ for ip in 127.0.0.1 127.0.0.2; do printf '%s' $ip; for i in 1 2 3; do printf ' %s' "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' --interface $ip http://example.test/report/)"; done; echo; done
127.0.0.1 200 200 200
127.0.0.2 200 429 429
```
<!-- capture: 127.0.0.1 all 200; 127.0.0.2 one 200 then 429s -->

- **`--interface ADDRESS`** makes curl connect from that address; the whole 127.0.0.0/8 network is on the loopback interface, so one machine plays several clients.
- **127.0.0.1**: its key is empty, so `limit_req` skips the zone: no state is made, nothing is counted.
- **127.0.0.2**: limited as usual.

The same pattern exempts health checkers, your own monitoring, or a partner's network. Keep the exempt list short and made of addresses you control: an exemption is a door with no limit behind it.

## Several limits at once

"There could be several `limit_req` directives." The docs' example limits each client and, at the same time, the whole server:

```nginx
limit_req_zone $binary_remote_addr zone=perip:10m rate=1r/s;
limit_req_zone $server_name zone=perserver:10m rate=10r/s;

server {
    ...
    limit_req zone=perip burst=5 nodelay;
    limit_req zone=perserver burst=10;
}
```

The per-client limit stops one client from taking everything; the per-server limit caps what the back end gets however many clients ask. `/stacked/` is the same at a size you can count: one request a minute per client, and two a minute (one plus a burst of one) for the whole server. Three new clients ask once each, then the first asks again:

```console runnable
$ for ip in 127.0.0.5 127.0.0.6 127.0.0.7 127.0.0.5; do printf '%s %s\n' $ip "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' --interface $ip http://example.test/stacked/)"; done; grep -E 'by zone "(pc|ps)"' /var/log/nginx/error.log | tail -n 2 | grep -o 'by zone "[a-z]*", client: [0-9.]*'
127.0.0.5 200
127.0.0.6 200
127.0.0.7 429
127.0.0.5 429
by zone "ps", client: 127.0.0.7
by zone "pc", client: 127.0.0.5
```
<!-- capture: 200 200 429 429; ps refused 127.0.0.7 and pc refused 127.0.0.5; run again within a minute or two and the server-wide ps zone refuses more -->

- **127.0.0.5 and .6**: each is new to `pc`, and `ps` has room for two.
- **127.0.0.7**: new to `pc`, but `ps` is full: refused **by zone "ps"**.
- **127.0.0.5 again**: refused **by zone "pc"**; it has had its one request this minute.

The source adds three rules for several limits. Every limit is checked, in the order written. A request refused by one limit is not counted by the others, so 127.0.0.7 has not spent its `pc` budget. And when more than one limit wants to hold a request, it is held for the longest of their delays. The log line names the zone that refused, which is how you tell which limit is too tight.

`ps` is shared by every client, so its count keeps what everyone did: run the block again within a minute or two and it refuses more.

## Keys by URI and by class

A key can join variables (since 1.7.6). `$binary_remote_addr$uri` gives each client a budget per page, so an hour of reading articles is not limited by a burst on one of them. Two cautions about keys built from the request: a client chooses its URI, so a key with `$uri` or `$args` in it lets a client make new budgets by asking for new URLs; keep such keys to locations whose URIs are a known, small set. And a key from a header, such as `$http_x_api_key`, is empty when the header is missing, and an empty key is not limited at all. Give the missing case a key of its own:

```nginx
map $http_x_api_key $api_limit_key {
    ""       $binary_remote_addr;
    default  $http_x_api_key;
}
```

Requests without a key are then limited by address, and requests with one by the key. Whether a client could invent keys is the application's problem to check; the limit only counts.

Different rates for different clients are where open source and NGINX Plus part. NGINX Plus only: since 1.31.3 "The rate parameter can contain variables", evaluated for each request, so one zone serves several rates. In open source the rate is fixed per zone, and the way to the same result is one zone per class, with a map that gives each zone a key only for its own class:

```nginx
map $http_x_plan $free_key {
    free     $binary_remote_addr;
    default  "";
}
map $http_x_plan $paid_key {
    paid     $binary_remote_addr;
    default  "";
}
limit_req_zone $free_key zone=free:10m rate=1r/s;
limit_req_zone $paid_key zone=paid:10m rate=10r/s;

server {
    location /api/ {
        limit_req zone=free burst=5 nodelay;
        limit_req zone=paid burst=50 nodelay;
        proxy_pass http://127.0.0.1:8081;
    }
}
```

Each request has a non-empty key in exactly one zone, so it is counted once, at its class's rate. Here the class comes from an `X-Plan` header for brevity; a real one comes from something the client cannot set, such as a header your authentication layer adds or the [[access-control-and-auth]] subrequest's answer. A request with no plan has empty keys in both zones and is not limited: add a third zone for it.

## State through a reload

A reload starts new workers with the new configuration. Shared memory zones carry over when they keep their name and size: the new workers use the same memory, so every client's state survives. 127.0.0.2 spent its `/report/` budget a moment ago. Change the version and reload:

```console runnable
$ sudo sed -i 's|"v1\\n"|"v2\\n"|' /etc/nginx/conf.d/limits.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/version 2>/dev/null | grep -qx v2 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://example.test/version; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --interface 127.0.0.2 http://example.test/report/
v2
429
```
<!-- capture: v2 and 429 -->

The new workers answer, and they still remember 127.0.0.2. A changed rate carries over the same way: the rate is configuration, the state is memory.

A changed key does not. Make `perip` count 127.0.0.1 too, by keying it by the address directly, and bump the version:

```console runnable
$ sudo sed -i -e 's|limit_req_zone $limit_key          zone=perip:10m|limit_req_zone $binary_remote_addr zone=perip:10m|' -e 's|"v2\\n"|"v3\\n"|' /etc/nginx/conf.d/limits.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until grep -q 'uses the' /var/log/nginx/error.log || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; grep 'uses the' /var/log/nginx/error.log | tail -n 1; curl -sS -m 10 http://example.test/version
2026/11/16 10:00:00 [emerg] 41#41: limit_req "perip" uses the "$binary_remote_addr" key while previously it used the "$limit_key" key
v2
```
<!-- capture: the emerg line naming both keys, and v2: the old configuration is still running -->

`nginx -t` passed and `nginx -s reload` said nothing, yet the reload failed: the master process found the zone `perip` in memory with states made by a different key, refused the whole new configuration, and kept running the old one. `/version` still says `v2`. The test cannot catch this, because `nginx -t` builds its zones from nothing and has no old ones to compare. It is the strongest reason to read the error log after every reload.

Two ways through: give the zone a new name, or a new size, so that nginx makes a new zone instead of reusing the old. Either way, every state in it starts over.

```console runnable
$ sudo sed -i 's|zone=perip:10m|zone=perip:11m|' /etc/nginx/conf.d/limits.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/version 2>/dev/null | grep -qx v3 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://example.test/version; for ip in 127.0.0.1 127.0.0.2; do printf '%s' $ip; for i in 1 2; do printf ' %s' "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' --interface $ip http://example.test/report/)"; done; echo; done
v3
127.0.0.1 200 429
127.0.0.2 200 429
```
<!-- capture: v3; both addresses one 200 then 429 -->

- **`v3`**: the reload worked this time.
- **127.0.0.1 is limited now**: its key is its address, no longer empty.
- **127.0.0.2 got a 200** although it was refused a minute ago: the 11-megabyte zone is new, and its states started empty.

Two zones of different kinds cannot share a name, either: a `limit_conn_zone` named like a `limit_req_zone` stops `nginx -t` with `the shared memory zone "perip" is already declared for a different use`. And a zone name belongs to one `limit_req_zone` line: a second line with the same name and size gives `limit_req_zone "perip" is already bound to key "$limit_key"`, and with another size, `the size ... of shared memory zone "perip" conflicts with already declared size ...`.

## Behind a proxy

`$binary_remote_addr` is the address of whoever opened the connection. Behind a load balancer or a CDN that is the balancer, every time, and a per-client limit becomes one budget for the whole internet: the first busy minute refuses everyone. The realip module, which [[reverse-proxy-basics]] taught and [[access-control-and-auth]] used, replaces the address with the client's from a header the proxy writes, for connections from the addresses in `set_real_ip_from`. It runs in the post-read phase, long before preaccess, so `$binary_remote_addr` and every key built from it see the client.

The same warning as for `allow` and `deny`, sharper: list only your own proxies in `set_real_ip_from`. With `set_real_ip_from 0.0.0.0/0`, every client writes its own address into `X-Forwarded-For`, and a client that writes a new one with each request gets a new, empty bucket each time: the limit limits nobody.

Two more ways the address misleads:

- **Many people behind one address.** An office, a school, a mobile carrier's NAT share one IPv4 address among hundreds or thousands of people. A per-address limit tight enough to stop a script also stops them. Set address limits for the worst honest crowd, and use a tighter limit keyed by account (an API key, a session) where there is one.
- **One client with many addresses.** An IPv6 client is usually given a whole /64 network, more addresses than it could ever use, and each one is a new key. nginx has no built-in variable for the /64 a client is in; an IPv6 flood is better met by a layer in front that groups addresses, or by keys that are not addresses.

```mistakes
- **`$remote_addr` copied from an old example.** It works; `$binary_remote_addr` is the documented choice, shorter and fixed in size.
- **A zone sized by guesswork.** 10m holds about 80,000 `limit_req` states; a flood from more clients than that pushes states out and their budgets with them.
- **A per-machine limit read as a site-wide one.** Each nginx counts alone; two machines double the allowance unless a layer in front limits, or NGINX Plus syncs the zone.
- **Changing a zone's key and trusting `nginx -t`.** The reload fails with `uses the ... key while previously it used the ... key`, and the old configuration keeps running. Rename or resize the zone.
- **A key from a header with no fallback.** A missing header makes the key empty, and an empty key is never limited.
- **`set_real_ip_from 0.0.0.0/0` in front of a limit.** Every request can claim a new address and a fresh bucket.
```

## Practice

```quiz
id: kz-empty
question: "What does nginx do with a request whose `limit_req_zone` key is an empty string?"
options:
  - text: "It does not count the request in that zone at all, so the limit does not apply to it"
    correct: true
  - "It counts it under one shared empty key, so all such requests share one budget"
  - "It refuses it with the `limit_req_status` code"
  - "It uses `$binary_remote_addr` instead"
explain: "\"Requests with an empty key value are not accounted.\" A map that returns an empty string for trusted addresses exempts them."
```

```quiz
id: kz-stacked
question: "A location has `limit_req zone=perip;` and `limit_req zone=perserver burst=10;`. A request passes `perip` but is refused by `perserver`. What happens to its count in `perip`?"
options:
  - text: "Nothing: a request refused by one limit is not counted by the others"
    correct: true
  - "It is counted in `perip` as a served request"
  - "It is counted in `perip` twice, once per limit"
  - "`perip` is reset for that client"
explain: "nginx accounts the request in every zone only once all of them have let it through."
```

```quiz
id: kz-reload-key
question: "You change `limit_req_zone $binary_remote_addr zone=api:10m rate=5r/s;` to key by `$http_x_api_key`, keeping the zone name and size. `nginx -t` passes and `nginx -s reload` prints nothing. What is running?"
options:
  - text: "The old configuration: the master logged `limit_req \"api\" uses the \"$http_x_api_key\" key while previously it used the \"$binary_remote_addr\" key` and refused the reload"
    correct: true
  - "The new configuration, with every state reset"
  - "The new configuration, with the old states read under the new key"
  - "Nothing: nginx stops and must be started again"
explain: "A zone with the same name and size is reused, and its key must stay the same. Rename or resize the zone to start a new one."
```

```quiz
id: kz-plus-rate
question: "Free and paid clients need different rates. Which open-source configuration works?"
options:
  - text: "Two zones with different rates, each keyed by a map that is empty for the other class, both applied in the location"
    correct: true
  - "One zone with `rate=$rate` and a map from the plan to the rate"
  - "One zone, with `limit_req_status` set per class"
  - "Two `limit_req_zone` lines with the same zone name and different rates"
explain: "A rate from a variable is NGINX Plus only (1.31.3). In open source each zone has one rate, so each class gets its own zone and an empty key in the others."
```

```quiz
id: kz-size
question: "About how many clients can a 10-megabyte `limit_req` zone remember on a 64-bit nginx?"
options:
  - text: "About 80,000: a state takes 128 bytes, about 8,000 per megabyte"
    correct: true
  - "About 160,000: a state takes 64 bytes"
  - "About 2.6 million: a state is the 4-byte address"
  - "About 10,000: a megabyte per thousand"
explain: "The docs give 128 bytes per state on 64-bit platforms and 64 on 32-bit. `limit_conn` states are 64 bytes on 64-bit."
```

```quiz
id: kz-proxy
question: "nginx runs behind a load balancer and every request comes from its address. What does a `limit_req` keyed by `$binary_remote_addr` do, with no realip configuration?"
options:
  - text: "It gives the whole site one budget, the balancer's, and refuses everyone once it is spent"
    correct: true
  - "It limits each client correctly, because the balancer forwards the client's address in the TCP connection"
  - "Nothing: limit_req ignores private addresses"
  - "It limits the balancer's health checks only"
explain: "The key is the connection's address. `set_real_ip_from` with the balancer's address and `real_ip_header` make it the client's."
```

```task
id: kz-exempt-task
title: Exempt the office and the monitoring host
goal: |
  The setup wrote `/etc/nginx/conf.d/reports.conf`, a server for `admin.example.test` that serves `/home/learner/lab/task-exempt/site`. Limit `/report/` to one request a minute per client address in a zone named `report`, refusing with 429, except for 127.0.0.1 (the monitoring host) and the office network 192.0.2.0/24, which are not limited at all. Reload when done.
hints:
  - "A `geo` block that gives 0 for the two exempt entries and 1 by default."
  - "A `map` from that value to the key: an empty string for 0, `$binary_remote_addr` for 1."
  - "`limit_req_zone` keyed by the map's variable, `zone=report:10m rate=1r/m`."
setup: |
  mkdir -p /home/learner/lab/task-exempt/site/report
  printf 'admin\n' > /home/learner/lab/task-exempt/site/index.html
  printf 'report\n' > /home/learner/lab/task-exempt/site/report/index.html
  sudo tee /etc/nginx/conf.d/reports.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      root /home/learner/lab/task-exempt/site;
  }
  EOF
  sudo nginx -s reload
checks:
  - name: A new client gets one 200, then 429s
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      for i in 1 2 3; do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --interface $ip http://admin.example.test/report/ 2>&1; done | sort | uniq -c | awk '{print $2"x"$1}' | tr '\n' ' '
    expect: "200x1 429x2"
    within: 30
  - name: 127.0.0.1 is never limited
    run: |
      for i in 1 2 3 4 5 6 7 8; do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --interface 127.0.0.1 http://admin.example.test/report/ 2>&1; done | sort | uniq -c | awk '{print $2"x"$1}' | tr '\n' ' '
    expect: "200x8"
  - name: The office network is in the exemption
    run: sudo nginx -T 2>/dev/null | grep -c '^ *192\.0\.2\.0/24 '
    expect: "1"
  - name: Refusals name the zone report
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      for i in 1 2; do curl -sS -m 10 -o /dev/null --interface $ip http://admin.example.test/report/; done
      grep -c "by zone \"report\", client: $ip," /var/log/nginx/error.log
    expect: "1"
solution: |
  sudo tee /etc/nginx/conf.d/reports.conf > /dev/null <<'EOF'
  geo $report_limited {
      default      1;
      127.0.0.1    0;
      192.0.2.0/24 0;
  }

  map $report_limited $report_key {
      0  "";
      1  $binary_remote_addr;
  }

  limit_req_zone $report_key zone=report:10m rate=1r/m;

  server {
      listen 80;
      server_name admin.example.test;
      root /home/learner/lab/task-exempt/site;

      location /report/ {
          limit_req zone=report;
          limit_req_status 429;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: kz-key-task
title: A budget per page
goal: |
  The setup wrote `/etc/nginx/conf.d/docs.conf`: a server for `static.example.test` whose `/docs/` pages, `a.html` and `b.html`, share one budget per client, one request a minute, in a zone named `pages`. Readers complain that reading `a.html` stops them from opening `b.html`. Give each client one request a minute per page instead, still refusing with 429, and make sure the running nginx really uses the new limit.
hints:
  - "A key can join two variables: the client's address and the URI."
  - "After the reload, read the last lines of `/var/log/nginx/error.log`."
  - "A zone keeps its key across reloads. A zone with a new name, or a new size, starts fresh with any key."
setup: |
  mkdir -p /home/learner/lab/task-pages/site/docs
  printf 'page a\n' > /home/learner/lab/task-pages/site/docs/a.html
  printf 'page b\n' > /home/learner/lab/task-pages/site/docs/b.html
  sudo tee /etc/nginx/conf.d/docs.conf > /dev/null <<'EOF'
  limit_req_zone $binary_remote_addr zone=pages:10m rate=1r/m;

  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/task-pages/site;
      limit_req_status 429;

      location /docs/ {
          limit_req zone=pages;
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: "A new client gets a.html, then b.html, then a 429 for a.html again"
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      for p in a b a; do curl -sS -m 10 -o /dev/null -w '%{http_code} ' --interface $ip http://static.example.test/docs/$p.html 2>&1; done
    expect: "200 200 429"
    within: 30
  - name: The page is served
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      curl -sS -m 10 --interface $ip http://static.example.test/docs/b.html 2>&1
    expect: "page b"
solution: |
  sudo tee /etc/nginx/conf.d/docs.conf > /dev/null <<'EOF'
  limit_req_zone $binary_remote_addr$uri zone=pages_per_uri:10m rate=1r/m;

  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/task-pages/site;
      limit_req_status 429;

      location /docs/ {
          limit_req zone=pages_per_uri;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
