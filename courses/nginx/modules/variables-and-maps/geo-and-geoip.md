---
id: geo-and-geoip
title: geo, and GeoIP databases
summary: "geo maps a client's address to a value: networks in CIDR notation or as ranges, the most specific match winning, entries from files with include, delete and volatile. Test it from other loopback addresses, trust a proxy's X-Forwarded-For with proxy and proxy_recursive, look up any address held in a variable, and borrow a geo block for a literal dollar sign. Then the GeoIP module, which reads MaxMind's country, city and organisation databases, in MMDB format since 1.31.7: how to load it, its directives and variables, and why the lab has no database to give it."
minutes: 40
objectives:
  - Map client addresses to values with `geo` in CIDR notation and with `ranges`, and predict the most specific match
  - Test address-based configuration from other loopback addresses with `curl --interface`
  - Take the address from `X-Forwarded-For` for trusted proxies with `proxy` and `proxy_recursive`, and from any variable
  - Use `default`, `include` (with wildcards since 1.29.8), `delete` and `volatile` (1.29.3), and read the duplicate-network warning
  - Load the GeoIP module, name its directives and variables, and say what MMDB support (1.31.7) changed
sources:
  - title: "nginx: Module ngx_http_geo_module"
    url: https://nginx.org/en/docs/http/ngx_http_geo_module.html
  - title: "nginx: Module ngx_http_geoip_module"
    url: https://nginx.org/en/docs/http/ngx_http_geoip_module.html
  - title: "nginx: Module ngx_stream_geoip_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_geoip_module.html
  - title: "nginx CHANGES (1.29.3 volatile, 1.29.8 include wildcards, 1.31.7 MMDB)"
    url: https://nginx.org/en/CHANGES
  - title: "MaxMind: GeoLite free geolocation data"
    url: https://dev.maxmind.com/geoip/geolite2-free-geolocation-data
resources:
  - title: "RFC 5737: IPv4 address blocks reserved for documentation"
    url: https://www.rfc-editor.org/rfc/rfc5737
    kind: spec
    note: "192.0.2.0/24, 198.51.100.0/24 and 203.0.113.0/24, the networks this lesson's examples use."
  - title: "libmaxminddb"
    url: https://github.com/maxmind/libmaxminddb
    kind: tool
    note: "The C library nginx 1.31.7 and later use to read MMDB databases."
---

## The directive

[`geo`](https://nginx.org/en/docs/http/ngx_http_geo_module.html#geo) is a map whose keys are networks:

| | |
| --- | --- |
| Syntax | `geo [$address] $variable { ... }` |
| Default | none |
| Context | `http` (and `stream`, in its own module) |

It "describes the dependency of values of the specified variable on the client IP address. By default, the address is taken from the `$remote_addr` variable, but it can also be taken from another variable (0.7.27)". Each line is a network and a value. Networks are written "either as prefixes in CIDR notation (including individual addresses) or as ranges (0.7.23)", IPv6 prefixes too since 1.3.10. The values are plain strings: a geo block does not expand variables in them. Like a map, a geo block costs nothing until a request asks for its variable.

When networks overlap, "a value of the most specific match is used": a single address beats the /24 it is in, which beats the /8 around that.

## Coming from somewhere else

Every request in the lab comes from 127.0.0.1. But Linux puts the whole of 127.0.0.0/8 on the loopback interface, so a client may use any of those addresses as its own, and curl's `--interface` picks one:

```console runnable
$ sudo tee /etc/nginx/conf.d/geo.conf > /dev/null <<'EOF'
> geo $network {
>     default        internet;
>     127.0.0.0/8    loopback;
>     127.0.0.2      office;
>     127.0.0.16/28  vpn;
>     ::1            loopback6;
> }
>
> server {
>     listen 80;
>     server_name example.test;
>     default_type text/plain;
>
>     location / {
>         return 200 "from $remote_addr: $network\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -q '^from' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for a in 127.0.0.1 127.0.0.2 127.0.0.20 127.0.0.40; do curl -sS -m 10 --interface $a http://example.test/; done
from 127.0.0.1: loopback
from 127.0.0.2: office
from 127.0.0.20: vpn
from 127.0.0.40: loopback
```
<!-- capture: each source address and its network; 127.0.0.20 falls in 127.0.0.16/28 -->

- **`--interface 127.0.0.2`** binds curl's side of the connection to that address, so it becomes `$remote_addr`.
- **`127.0.0.2`** is in `127.0.0.0/8` and is itself an entry, a /32: the more specific one wins, `office`.
- **`127.0.0.16/28`** is the sixteen addresses 127.0.0.16 to 127.0.0.31, so `127.0.0.20` is `vpn`, while `127.0.0.40` falls back to the /8.
- **`::1`** is an IPv6 entry; this server listens on IPv4 only, so it never matches here.
- **`default`** is "a value set to the variable if the client address does not match any of the specified addresses". In CIDR notation, `0.0.0.0/0` and `::/0` say the same; without either, the value is empty.

## Behind a proxy: proxy and proxy_recursive

When nginx sits behind a load balancer or a CDN, `$remote_addr` is the proxy, and the client's address is in `X-Forwarded-For`, a list each proxy appends to. geo can read it, for the addresses you trust:

- **`proxy`** "defines trusted addresses (0.8.7, 0.7.63). When a request comes from a trusted address, an address from the "X-Forwarded-For" request header field will be used instead. In contrast to the regular addresses, trusted addresses are checked sequentially."
- **`proxy_recursive`** (1.3.0) chooses which one: without it, "the last address sent in "X-Forwarded-For" will be used"; with it, "the last non-trusted address".

```console runnable
$ sudo tee /etc/nginx/conf.d/proxy.conf > /dev/null <<'EOF'
> geo $client_net {
>     default          internet;
>     proxy            127.0.0.1;
>     127.0.0.0/8      loopback;
>     192.0.2.0/24     partner;
>     198.51.100.0/24  office;
> }
> geo $client_net_r {
>     default          internet;
>     proxy            127.0.0.1;
>     proxy            203.0.113.0/24;
>     proxy_recursive;
>     127.0.0.0/8      loopback;
>     192.0.2.0/24     partner;
>     198.51.100.0/24  office;
> }
>
> server {
>     listen 80;
>     server_name www.example.test;
>     default_type text/plain;
>
>     location / {
>         return 200 "remote_addr=$remote_addr net=$client_net recursive=$client_net_r\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://www.example.test/ 2>/dev/null | grep -q '^remote_addr' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://www.example.test/; curl -sS -m 10 -H 'X-Forwarded-For: 192.0.2.10' http://www.example.test/; curl -sS -m 10 --interface 127.0.0.2 -H 'X-Forwarded-For: 192.0.2.10' http://www.example.test/; curl -sS -m 10 -H 'X-Forwarded-For: 192.0.2.10, 203.0.113.5' http://www.example.test/
remote_addr=127.0.0.1 net=loopback recursive=loopback
remote_addr=127.0.0.1 net=partner recursive=partner
remote_addr=127.0.0.2 net=loopback recursive=loopback
remote_addr=127.0.0.1 net=internet recursive=partner
```
<!-- capture: the trusted proxy's header is used, the untrusted 127.0.0.2's is ignored, and only proxy_recursive walks past 203.0.113.5 -->

1. **No header** from the trusted 127.0.0.1: there is nothing to use instead, so its own address decides: `loopback`.
2. **`X-Forwarded-For: 192.0.2.10`** from 127.0.0.1: trusted, so geo looks up 192.0.2.10: `partner`.
3. **The same header from 127.0.0.2**, which is not a `proxy`: the header is ignored, as it must be, since any client can send one: `loopback`.
4. **`192.0.2.10, 203.0.113.5`**: the client went through a second proxy at 203.0.113.5. `$client_net` takes the last address, 203.0.113.5, which is in no network: `internet`. `$client_net_r` trusts 203.0.113.0/24 too and has `proxy_recursive`, so it walks left past the trusted address to 192.0.2.10: `partner`.

`$remote_addr` stayed the connection's own address throughout: geo's `proxy` changes only which address this geo block looks up. To change the client address for everything, logs and `allow` included, nginx has the realip module ([[reverse-proxy-basics]]), and with it `$remote_addr` is already the client and geo needs no `proxy`.

## Any address, from files

The address can come from any variable, and the networks from files. With `include`, a team can keep its list in a folder of its own, and since 1.29.8 "the "include" directive inside the "geo" block supports wildcards". `delete` "deletes the specified network", usually one an included file brought in:

```console runnable
$ sudo mkdir -p /etc/nginx/geo.d; printf '192.0.2.0/24     partner;\n198.51.100.0/24  partner;\n' | sudo tee /etc/nginx/geo.d/partners.conf > /dev/null; printf '203.0.113.0/24   blocked;\n' | sudo tee /etc/nginx/geo.d/blocked.conf > /dev/null

$ sudo tee /etc/nginx/conf.d/lookup.conf > /dev/null <<'EOF'
> geo $arg_ip $kind {
>     default      unknown;
>     include      /etc/nginx/geo.d/*.conf;
>     delete       198.51.100.0/24;
>     192.0.2.66   partner-vip;
> }
> geo $arg_ip $band {
>     ranges;
>     default                        none;
>     192.0.2.0-192.0.2.127          low;
>     192.0.2.128-192.0.2.255        high;
>     198.51.100.0-203.0.113.255     docs;
> }
> geo $dollar {
>     default "$";
> }
>
> server {
>     listen 80;
>     server_name static.example.test;
>     default_type text/plain;
>
>     location / {
>         return 200 "$arg_ip: kind=$kind band=$band\n";
>     }
>     location /price {
>         return 200 "price: ${dollar}5\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 'http://static.example.test/?ip=192.0.2.5' 2>/dev/null | grep -q 'kind=' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for ip in 192.0.2.5 192.0.2.66 192.0.2.200 198.51.100.7 203.0.113.9 not-an-address; do curl -sS -m 10 "http://static.example.test/?ip=$ip"; done; curl -sS -m 10 http://static.example.test/price
192.0.2.5: kind=partner band=low
192.0.2.66: kind=partner-vip band=low
192.0.2.200: kind=partner band=high
198.51.100.7: kind=unknown band=docs
203.0.113.9: kind=blocked band=docs
not-an-address: kind=unknown band=none
price: $5
```
<!-- capture: the wildcard include loads both files, delete removes 198.51.100.0/24, an invalid address gets the defaults, and the dollar sign is literal -->

- **`geo $arg_ip $kind`** looks up the query argument `ip` instead of the client. "If the value of a variable does not represent a valid IP address then the "255.255.255.255" address is used", which matched nothing, so `not-an-address` got both defaults.
- **`include /etc/nginx/geo.d/*.conf;`** read both files: lines in the block's own syntax, `network value;`.
- **`delete 198.51.100.0/24;`** removed that network after the include had added it, so `198.51.100.7` is `unknown`. It deletes an entry that exists; it does not cut a hole in a larger one.
- **`192.0.2.66 partner-vip;`**, a single address inside the included 192.0.2.0/24, is more specific.
- **`ranges`** "indicates that addresses are specified as ranges. This parameter should be the first. To speed up loading of a geo base, addresses should be put in ascending order." A range is `first-last` and need not line up with a CIDR boundary, as `198.51.100.0-203.0.113.255` shows. In this mode every line is a range.
- **`geo $dollar { default "$"; }`** is an old trick. nginx has no escape for `$` in a string that takes variables, but a geo value is never expanded, so `${dollar}` gives a literal dollar sign anywhere.

Two lines for the same network are allowed, with a warning, and the later one wins:

```console runnable
$ printf 'geo $dup {\n    192.0.2.1  first;\n    192.0.2.1  second;\n}\n' | sudo tee /etc/nginx/conf.d/dup.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1; sudo rm /etc/nginx/conf.d/dup.conf
nginx: [warn] duplicate network "192.0.2.1", value: "second", old value: "first" in /etc/nginx/conf.d/dup.conf:3
```
<!-- capture: the duplicate-network warning naming both values -->

### volatile

A geo variable is cacheable, like a map's: worked out once per request. `volatile` "indicates that the variable is not cacheable (1.29.3)". It matters only when the address the geo reads can change during the request, as with `geo $arg_ip` after a `set $args`; the client's own `$remote_addr` does not change.

## What geo is used for

Address lists decide access ([[access-control-and-auth]] has `allow` and `deny` for the simple case), choose content, and key limits. A common pattern leaves trusted networks out of a rate limit: `limit_req_zone` does not count requests whose key is empty ([[rate-and-connection-limits]]):

```nginx
geo $limited {
    default         1;
    192.0.2.0/24    0;
}
map $limited $limit_key {
    0  "";
    1  $binary_remote_addr;
}
limit_req_zone $limit_key zone=per_ip:10m rate=10r/s;
```

`$binary_remote_addr` is the address in 4 or 16 bytes, which keeps the zone small.

Behind a CDN, the CDN has usually done the country lookup already: Cloudflare adds `CF-IPCountry` to every request it passes to the origin, and CloudFront can add `CloudFront-Viewer-Country`. nginx reads them as `$http_cf_ipcountry` and `$http_cloudfront_viewer_country`, in a `map` like any header, as long as a geo or `allow` list makes sure the request did come through the CDN.

## The GeoIP module

For countries and cities, nginx has [`ngx_http_geoip_module`](https://nginx.org/en/docs/http/ngx_http_geoip_module.html), which "creates variables with values depending on the client IP address, using the precompiled MaxMind databases". Since 1.31.7 "the ngx_http_geoip_module and ngx_stream_geoip_module now support databases in the MaxMind DB (MMDB) format", read with the libmaxminddb library; the older DAT format still works, with the GeoIP Legacy C library. "This module is not built by default", and nginx.org's packages ship it as a dynamic module in the package `nginx-module-geoip`, installed in the lab and not loaded.

| Directive | Context | What it does |
| --- | --- | --- |
| `geoip_country file;` | `http` | Country database: `$geoip_country_code` (`US`), `$geoip_country_code3` (`USA`), `$geoip_country_name` |
| `geoip_city file;` | `http` | City database: `$geoip_city_continent_code`, `$geoip_city_country_code`, `$geoip_city_country_code3`, `$geoip_city_country_name`, `$geoip_region`, `$geoip_region_name`, `$geoip_city`, `$geoip_postal_code`, `$geoip_latitude`, `$geoip_longitude`, and the deprecated `$geoip_area_code` and `$geoip_dma_code` |
| `geoip_org file;` (1.0.3) | `http` | Organisation or ASN database: `$geoip_org` |
| `geoip_proxy address \| CIDR;` (1.3.0) | `http` | Trusted addresses: for requests from them, the address in `X-Forwarded-For` is looked up |
| `geoip_proxy_recursive on \| off;` (1.3.0) | `http` | Default `off`: the last address in `X-Forwarded-For`; `on`: the last non-trusted one |

[`geoip_country`](https://nginx.org/en/docs/http/ngx_http_geoip_module.html#geoip_country), [`geoip_city`](https://nginx.org/en/docs/http/ngx_http_geoip_module.html#geoip_city) and [`geoip_org`](https://nginx.org/en/docs/http/ngx_http_geoip_module.html#geoip_org) take a database file; [`geoip_proxy`](https://nginx.org/en/docs/http/ngx_http_geoip_module.html#geoip_proxy) and [`geoip_proxy_recursive`](https://nginx.org/en/docs/http/ngx_http_geoip_module.html#geoip_proxy_recursive) work as geo's `proxy` and `proxy_recursive` do. On IPv6, the page notes that a DAT database with IPv6 support looks IPv4 addresses up as IPv4-mapped IPv6 addresses, while an MMDB database looks IPv4-mapped IPv6 addresses up as IPv4. The stream module has [`ngx_stream_geoip_module`](https://nginx.org/en/docs/stream/ngx_stream_geoip_module.html), with the same `geoip_country`, `geoip_city` and `geoip_org` in the `stream` context and no proxy directives, since a TCP connection carries no `X-Forwarded-For`.

The lab has **no database** to give it. MaxMind's free GeoLite databases come as `.mmdb` files, but downloading them takes a MaxMind account and a license key, and their licence "requires all GeoLite users to keep their data up-to-date". So here the module is loaded only to see what nginx says. A directive of a module that is not loaded is unknown:

```console runnable
$ printf 'geoip_country /usr/share/GeoIP/GeoLite2-Country.mmdb;\n' | sudo tee /etc/nginx/conf.d/geoip.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1
nginx: [emerg] unknown directive "geoip_country" in /etc/nginx/conf.d/geoip.conf:1

$ sudo sed -i '1i load_module modules/ngx_http_geoip_module.so;' /etc/nginx/nginx.conf; head -n 3 /etc/nginx/nginx.conf; sudo nginx -t 2>&1 | head -n 1
load_module modules/ngx_http_geoip_module.so;

user  nginx;
nginx: [emerg] MMDB_open("/usr/share/GeoIP/GeoLite2-Country.mmdb") failed (No such file or directory) in /etc/nginx/conf.d/geoip.conf:1
```
<!-- capture: the second error, the module's own message for a missing database file; its exact wording is the module's -->

- **`load_module modules/ngx_http_geoip_module.so;`** must be in the main context, so the `sed` puts it on line 1 of `nginx.conf`, above the stock file's empty first line and `user`. `modules/` is relative to the prefix, `/etc/nginx`, where nginx.org's packages link `modules` to `/usr/lib/nginx/modules`.
- With the module loaded, `geoip_country` is known, and nginx opens the database **when it loads the configuration**, so a missing or unreadable file fails `nginx -t` at once rather than at the first request.

With a database in place, the country is a variable like any other, usually fed to a map:

```nginx
geoip_country  /usr/share/GeoIP/GeoLite2-Country.mmdb;
geoip_proxy    192.0.2.0/24;

map $geoip_country_code $eu_visitor {
    default  0;
    DE       1;
    FR       1;
    NL       1;
}
```

Remove the experiment, so the rest of the lesson's tasks start from a configuration that loads:

```console runnable
$ sudo rm /etc/nginx/conf.d/geoip.conf; sudo sed -i '1{/^load_module modules\/ngx_http_geoip_module.so;$/d}' /etc/nginx/nginx.conf; sudo rm -f /etc/nginx/conf.d/geo.conf /etc/nginx/conf.d/proxy.conf /etc/nginx/conf.d/lookup.conf; sudo rm -rf /etc/nginx/geo.d; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

The `sed` deletes line 1 only if it is that `load_module` line.

```mistakes
- **Trusting `X-Forwarded-For` from anyone.** Any client can send it; list only your proxies with `proxy`.
- **Forgetting `proxy_recursive` behind two proxies.** Without it, the last address, your own second proxy, is what geo looks up.
- **Expecting variables in geo values.** They are plain strings, which is exactly why `$dollar` works.
- **Using `delete` to cut a hole.** It removes an entry that exists; to give part of a network another value, add the smaller network with its own value.
- **Copying a GeoIP config without a database, or with a stale one.** nginx refuses to start without the file, and an old database places addresses wrongly.
```

## Practice

```quiz
id: gg-specific
question: "A geo block has `10.0.0.0/8 a;`, `10.1.0.0/16 b;` and `10.1.2.3 c;`. What does 10.1.2.4 get?"
options:
  - "`a`"
  - text: "`b`"
    correct: true
  - "`c`"
  - "The default"
explain: "The most specific network that contains the address wins: the /16."
```

```quiz
id: gg-proxy
question: "geo has `proxy 127.0.0.1;`. A request comes from 127.0.0.5 with `X-Forwarded-For: 192.0.2.7`. Which address does geo look up?"
options:
  - "192.0.2.7"
  - text: "127.0.0.5"
    correct: true
  - "127.0.0.1"
  - "255.255.255.255"
explain: "Only requests from a trusted address have their X-Forwarded-For used."
```

```quiz
id: gg-recursive
question: "From a trusted proxy, `X-Forwarded-For: 198.51.100.9, 203.0.113.1` arrives, and 203.0.113.0/24 is also a `proxy`. With `proxy_recursive`, which address is looked up?"
options:
  - "203.0.113.1"
  - text: "198.51.100.9"
    correct: true
  - "The proxy's own address"
  - "Both"
explain: "The last address that is not trusted."
```

```quiz
id: gg-invalid
question: "`geo $arg_ip $net { ... }` and the request has `?ip=hello`. What happens?"
options:
  - "nginx answers 400"
  - "The variable is not found"
  - text: "The address 255.255.255.255 is looked up, which usually gives the default"
    correct: true
  - "The client's address is used"
explain: "From the geo module's page."
```

```quiz
id: gg-mmdb
question: "What did nginx 1.31.7 add to the GeoIP module?"
options:
  - "Free databases"
  - text: "Support for MaxMind DB (MMDB) databases, read with libmaxminddb"
    correct: true
  - "Built-in country lists"
  - "Loading without load_module"
explain: "DAT databases still work with the GeoIP Legacy C library."
```

```task
id: gg-zones
title: Zones by address
goal: |
  Write `/etc/nginx/conf.d/zones.conf` with a `geo` block and a server for `admin.example.test` whose `/` answers `zone=ZONE`. ZONE is `boss` for 127.0.0.9, `staff` for the rest of 127.0.0.8/29, `lab` for the rest of 127.0.0.0/8, and `outside` for any other address. Reload, and try it with `curl --interface`.
hints:
  - "The most specific network wins, so the three entries can overlap."
  - "`curl -sS -m 10 --interface 127.0.0.9 http://admin.example.test/`"
checks:
  - name: 127.0.0.9 is boss
    run: curl -sS -m 10 --interface 127.0.0.9 http://admin.example.test/ 2>&1 | head -c 200
    expect: zone=boss
    within: 30
  - name: 127.0.0.8 and 127.0.0.15 are staff
    run: for a in 127.0.0.8 127.0.0.15; do curl -sS -m 10 --interface $a http://admin.example.test/ 2>&1 | head -c 200; done
    expect: |
      zone=staff
      zone=staff
  - name: 127.0.0.1 and 127.0.0.16 are lab
    run: for a in 127.0.0.1 127.0.0.16; do curl -sS -m 10 --interface $a http://admin.example.test/ 2>&1 | head -c 200; done
    expect: |
      zone=lab
      zone=lab
  - name: The block has a default of outside
    run: |
      sudo nginx -T 2>/dev/null | grep -c -E '^\s*(default|0\.0\.0\.0/0)\s+outside;' || true
    match: '[1-9][0-9]*'
solution: |
  sudo tee /etc/nginx/conf.d/zones.conf > /dev/null <<'EOF'
  geo $zone {
      default        outside;
      127.0.0.0/8    lab;
      127.0.0.8/29   staff;
      127.0.0.9      boss;
  }

  server {
      listen 80;
      server_name admin.example.test;
      default_type text/plain;

      location / {
          return 200 "zone=$zone\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: gg-partner
title: Partners behind the proxy
goal: |
  The load balancer in front of `shop.example.test` is 127.0.0.1 and adds `X-Forwarded-For`. Write `/etc/nginx/conf.d/partner.conf` with a `geo` block that takes the client's address from that header only when the request comes from 127.0.0.1, gives `partner` for 192.0.2.0/24 and `public` otherwise, and a server for `shop.example.test` whose `/` answers `net=VALUE`. Reload.
hints:
  - "`proxy 127.0.0.1;` inside the geo block."
  - "127.0.0.0/8 needs no entry of its own: it is `public` too."
checks:
  - name: Through the proxy, 192.0.2.44 is a partner
    run: "curl -sS -m 10 -H 'X-Forwarded-For: 192.0.2.44' http://shop.example.test/ 2>&1 | head -c 200"
    expect: net=partner
    within: 30
  - name: Through the proxy, 198.51.100.1 is public
    run: "curl -sS -m 10 -H 'X-Forwarded-For: 198.51.100.1' http://shop.example.test/ 2>&1 | head -c 200"
    expect: net=public
  - name: The same header from 127.0.0.3 is ignored
    run: "curl -sS -m 10 --interface 127.0.0.3 -H 'X-Forwarded-For: 192.0.2.44' http://shop.example.test/ 2>&1 | head -c 200"
    expect: net=public
solution: |
  sudo tee /etc/nginx/conf.d/partner.conf > /dev/null <<'EOF'
  geo $net {
      default        public;
      proxy          127.0.0.1;
      192.0.2.0/24   partner;
  }

  server {
      listen 80;
      server_name shop.example.test;
      default_type text/plain;

      location / {
          return 200 "net=$net\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
