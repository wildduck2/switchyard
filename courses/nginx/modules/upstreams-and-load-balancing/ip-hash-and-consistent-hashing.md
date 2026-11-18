---
id: ip-hash-and-consistent-hashing
title: "ip_hash, hash and consistent hashing"
summary: "Some requests belong on one server: a client's session, a cache's share of the URLs, a tenant's data. ip_hash sends each client network to one server, hash does the same for any key you build from variables, and hash ... consistent (ketama) keeps most keys where they were when a server joins or leaves. Send requests from several client networks on one machine, see down keep a mapping that removing a line breaks, see an empty key fall back to round robin, count how many of 100 keys move when a fourth server joins, and see why backup is refused with these methods."
minutes: 40
objectives:
  - "Pin client networks to servers with `ip_hash`, and say what it hashes: three octets of IPv4, all of IPv6"
  - "Keep the mapping with `down` while a server is out, and see what removing its line does"
  - "Balance by any key with `hash key;`, and know that an empty key falls back to round robin"
  - "Measure how many keys move when a server joins, with plain `hash` and with `hash ... consistent`"
  - "Explain ketama: 160 points per unit of weight on a circle, and why moved keys go only to the new server"
  - "Know why `backup` is refused with `hash`, `ip_hash` and `random`, and the open-source way to a standby"
sources:
  - title: "nginx: ip_hash"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#ip_hash
  - title: "nginx: hash"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#hash
  - title: "nginx: Using nginx as HTTP load balancer (session persistence)"
    url: https://nginx.org/en/docs/http/load_balancing.html
  - title: "nginx source: ngx_http_upstream_ip_hash_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_upstream_ip_hash_module.c
  - title: "nginx source: ngx_http_upstream_hash_module.c (hash and ketama)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_upstream_hash_module.c
  - title: "nginx: error_page"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#error_page
resources:
  - title: "Cache::Memcached::Fast (the ketama_points option nginx's consistent hash matches)"
    url: https://metacpan.org/pod/Cache::Memcached::Fast
    kind: reference
    note: "The Perl client whose ketama hashing nginx's `hash ... consistent` reproduces, so both agree on where a key lives."
---

## ip_hash

Round robin and the methods of the last lesson send a client's next request wherever it fits best. When a server keeps something for the client, a session in memory or a cache warmed by its earlier requests, the client should come back to the same server. The load balancing guide calls it **session persistence**, and its first answer is [`ip_hash`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#ip_hash):

| Syntax | Default | Context |
| --- | --- | --- |
| `ip_hash;` | none | `upstream` |

"Specifies that a group should use a load balancing method where requests are distributed between servers based on client IP addresses. The first three octets of the client IPv4 address, or the entire IPv6 address, are used as a hashing key. The method ensures that requests from the same client will always be passed to the same server except when this server is unavailable. In the latter case client requests will be passed to another server. Most probably, it will always be the same server as well."

All the lab's requests come from 127.0.0.1, one client. On Linux every address in 127.0.0.0/8 belongs to the machine, and curl's `--interface` sends from any of them, so one node can play clients from several networks:

```console runnable
$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083
```

```sh runnable
sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
upstream iph {
    ip_hash;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
}

server {
    listen 80;
    server_name example.test;

    location /iph/ {
        proxy_pass http://iph/;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://example.test/iph/ 2>/dev/null | grep -q app || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for n in 0 1 2 3 4 5 6; do printf '127.0.%s.x  %s\n' "$n" "$(for h in 10 20 30 40; do curl -sS -m 10 -o /dev/null -w '%header{x-app} ' --interface "127.0.$n.$h" http://example.test/iph/; done)"; done
127.0.0.x  app3 app3 app3 app3
127.0.1.x  app1 app1 app1 app1
127.0.2.x  app2 app2 app2 app2
127.0.3.x  app3 app3 app3 app3
127.0.4.x  app1 app1 app1 app1
127.0.5.x  app2 app2 app2 app2
127.0.6.x  app3 app3 app3 app3
```
<!-- capture: each line one app four times; the exact mapping is the source's arithmetic and should match this table -->

- **`--interface 127.0.$n.$h`** makes curl send from that address: four clients in each of seven networks.
- **Four clients of a network, one server**: only the first three octets count, so 127.0.1.10 and 127.0.1.40 are the same key. Clients of one provider often move between addresses of a /24, and keep their server.
- **127.0.0.x, every request in this course so far, lands on app3.** With one client, ip_hash sends everything to one server, which is the trap of the next paragraph.

The arithmetic, in [`ngx_http_upstream_ip_hash_module.c`](https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_upstream_ip_hash_module.c): the hash starts at 89, and for each of the three octets becomes `(hash * 113 + octet) % 6271`; the server is the hash modulo the group's total weight, walked server by server with their weights. For 127.0.1.x that is `4041 % 3 = 0`, the first server. If that server is unavailable, the loop goes on from the hash it reached, at most 20 times, and then falls back to round robin.

**Where ip_hash goes wrong**: behind a load balancer, a CDN or a company's NAT, thousands of clients arrive from a few addresses, and one server gets them all. `ip_hash` hashes the address nginx has for the connection, which the realip module replaces with the client's own when it trusts the proxy in front ([[reverse-proxy-basics]]); without that, choose your own key with `hash`, below. "IPv6 addresses are supported starting from versions 1.3.2 and 1.2.2", and weights since 1.3.1 and 1.2.2. A group with fewer than two servers uses round robin.

## down keeps the mapping

"If one of the servers needs to be temporarily removed, it should be marked with the `down` parameter in order to preserve the current hashing of client IP addresses." Three groups side by side: all three servers, app2 marked `down`, and app2's line removed:

```sh runnable
sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
upstream iph {
    ip_hash;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
}

upstream iphd {
    ip_hash;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082 down;
    server 127.0.0.1:8083;
}

upstream iphr {
    ip_hash;
    server 127.0.0.1:8081;
    server 127.0.0.1:8083;
}

server {
    listen 80;
    server_name example.test;

    location /iph/ {
        proxy_pass http://iph/;
    }
    location /iphd/ {
        proxy_pass http://iphd/;
    }
    location /iphr/ {
        proxy_pass http://iphr/;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://example.test/iphr/ 2>/dev/null | grep -q app || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; printf '%-11s %-10s %-10s %s\n' network 'all three' 'app2 down' 'app2 removed'; for n in 1 2 3 4 5 6; do printf '%-11s' "127.0.$n.x"; for p in iph iphd iphr; do printf ' %-10s' "$(curl -sS -m 10 -o /dev/null -w '%header{x-app}' --interface "127.0.$n.10" "http://example.test/$p/")"; done; echo; done
network     all three  app2 down  app2 removed
127.0.1.x   app1       app1       app3
127.0.2.x   app2       app1       app1
127.0.3.x   app3       app3       app3
127.0.4.x   app1       app1       app1
127.0.5.x   app2       app1       app3
127.0.6.x   app3       app3       app1
```
<!-- capture: with app2 down only the app2 rows change; with app2 removed, rows of app1 and app3 change too -->

- **`app2 down`**: the networks that had app2 moved, as they must; every other network kept its server. `down` keeps app2's place in the arithmetic, and the loop simply goes on past it.
- **`app2 removed`**: the total weight is now 2, the modulo changed, and 127.0.1.x and 127.0.6.x moved although their servers were fine. Their sessions and warm caches are gone.

## hash: any key

[`hash`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#hash) (1.7.2) generalizes ip_hash to a key you choose:

| Syntax | Default | Context |
| --- | --- | --- |
| `hash key [consistent];` | none | `upstream` |

"Specifies a load balancing method for a server group where the client-server mapping is based on the hashed key value. The key can contain text, variables, and their combinations." Common keys:

| Key | Same server for | Use |
| --- | --- | --- |
| `$request_uri` | every request for one URL | a tier of caches: each URL cached once, on its own server |
| `$arg_user`, `$cookie_session` | one user or session | sessions held in a server's memory |
| `$http_x_tenant` | one tenant | data sharded by tenant |
| `$remote_addr` | one client address, all four octets | what ip_hash does, without the /24 |
| `$scheme$host$request_uri` | one full URL across several sites | caches behind many server names |

```sh runnable
sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
upstream hu {
    hash $arg_user;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
}

server {
    listen 80;
    server_name example.test;

    location /hu/ {
        proxy_pass http://hu/;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://example.test/hu/ 2>/dev/null | grep -q app || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for u in alice bob carol dave; do printf '%-6s %s\n' "$u" "$(curl -sS -m 10 -o /dev/null -w '%header{x-app} ' "http://example.test/hu/[1-4]?user=$u")"; done; printf '%-6s %s\n' none "$(curl -sS -m 10 -o /dev/null -w '%header{x-app} ' 'http://example.test/hu/[1-6]')"
alice  app2 app2 app2 app2
bob    app1 app1 app1 app1
carol  app3 app3 app3 app3
dave   app2 app2 app2 app2
none   app1 app2 app3 app1 app2 app3
```
<!-- capture: each user one app four times (which app depends on the hash); the line with no user a rotation -->

- **`$arg_user`** is the query argument `user` ([[variables-and-maps]]). Each user went to one server, every time.
- **No user, no key**: in [the source](https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_upstream_hash_module.c), an empty key means round robin. Requests without the argument are spread, not piled on one server; a missing cookie does the same.

Plain `hash` takes the CRC32 of the key, keeps 15 bits of it, and takes it modulo the total weight, walking the servers by their weights, as ip_hash does. If that server is unavailable, it hashes again with a counter in front of the key, up to 20 times, then uses round robin. "The method is compatible with the Cache::Memcached Perl library": Perl clients that use that library and nginx agree on which memcached holds a key ([[fastcgi-uwsgi-and-scgi]] has `memcached_pass`).

## How many keys move

The docs add: "Note that adding or removing a server from the group may result in remapping most of the keys to different servers." A cache tier that grows from three servers to four would then start nearly cold. With `consistent`, "the ketama consistent hashing method will be used instead. The method ensures that only a few keys will be remapped to different servers when a server is added to or removed from the group. This helps to achieve a higher cache hit ratio for caching servers." Measure both, with a fourth app:

```console runnable
$ nlab backends 4
app1..app4 on http://127.0.0.1:8081-8084
```

```sh runnable
sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
upstream h3 {
    hash $arg_user;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
}
upstream h4 {
    hash $arg_user;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
    server 127.0.0.1:8084;
}

upstream c3 {
    hash $arg_user consistent;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
}
upstream c4 {
    hash $arg_user consistent;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
    server 127.0.0.1:8084;
}

server {
    listen 80;
    server_name example.test;

    location /h3/ {
        proxy_pass http://h3/;
    }
    location /h4/ {
        proxy_pass http://h4/;
    }
    location /c3/ {
        proxy_pass http://c3/;
    }
    location /c4/ {
        proxy_pass http://c4/;
    }
}
EOF
```

Each pair is the same group before and after a fourth server joins. For a hundred users, where each of the four groups sends them:

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%header{x-app}' 'http://example.test/c4/?user=x' 2>/dev/null | grep -q app || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for k in $(seq 1 100); do for p in h3 h4 c3 c4; do printf '%s ' "$(curl -sS -m 10 -o /dev/null -w '%header{x-app}' "http://example.test/$p/?user=u$k")"; done; echo; done > ~/lab/moves.txt; head -n 3 ~/lab/moves.txt
app2 app4 app3 app3
app1 app1 app1 app4
app3 app2 app2 app2

$ awk '$1 != $2 { m++; if ($2 != "app4") b++ } $3 != $4 { cm++; if ($4 != "app4") cb++ } END { printf "hash:            %d of 100 keys moved, %d of them between app1, app2 and app3\nhash consistent: %d of 100 keys moved, %d of them between app1, app2 and app3\n", m, b, cm, cb }' ~/lab/moves.txt
hash:            74 of 100 keys moved, 49 of them between app1, app2 and app3
hash consistent: 24 of 100 keys moved, 0 of them between app1, app2 and app3
```
<!-- capture: plain hash moves about three quarters of the keys, two thirds of those between the old servers; consistent about a quarter, and none between the old servers -->

Each line of `moves.txt` is one user: its server in `h3`, `h4`, `c3` and `c4`. The `awk` counts lines whose first two fields differ (moved under plain hash) and how many of those did not move to app4, and the same for the last two fields.

- **Plain hash**: about three keys in four moved, and most of them from one old server to another, which helps no one: two thirds of the cache misses come from keys that did not need to move. The reason is the modulo: a key's server is its hash modulo 3, then modulo 4, and those agree for only a quarter of the hash values.
- **Consistent**: about one key in four moved, the share the new server should take, and every one of them moved to app4.

How **ketama** does it, in the source: every server gets 160 points for each unit of its weight on a circle of 32-bit numbers. Each point is a CRC32 of the server's address as written in the configuration, its host, a zero byte and its port, chained with the previous point. A key's CRC32 lands somewhere on the circle, and the first point after it decides the server. A new server adds its points, and the only keys that change are those that now find one of its points first: they move to the new server and nowhere else. A server removed, or `down`, gives its keys to the next points along the circle, spread over the others. "The method is compatible with the Cache::Memcached::Fast Perl library with the `ketama_points` parameter set to 160."

Two consequences of hashing the address as written. Two nginx instances with the same `server` lines agree on every key, so you can run several. And the same server written as a name on one and as an IP address on the other gives different points: they disagree.

Weights work in both: plain hash uses them in the modulo, consistent gives a server of weight 2 twice the points.

## Failures, and no backup

When a key's server is unavailable, plain hash hashes again and consistent hashing moves along the circle to the next point, so the key lands on another server, the same one each time, until its own server is back. Since these methods already decide where a key goes next, there is no room for a backup:

```console runnable
$ printf 'upstream hb {\n    hash $arg_user;\n    server 127.0.0.1:8081;\n    server 127.0.0.1:8082 backup;\n}\n' | sudo tee /etc/nginx/conf.d/hb.conf > /dev/null; sudo nginx -t; sudo rm /etc/nginx/conf.d/hb.conf
nginx: [emerg] balancing method does not support parameter "backup" in /etc/nginx/conf.d/hb.conf:4
nginx: configuration file /etc/nginx/nginx.conf test failed
```
<!-- capture: balancing method does not support parameter "backup", line 4 -->

`ip_hash` and `random` refuse it the same way. nginx checks each `server` line's parameters against the method declared before it, one more reason to write the method first. For a standby behind a hashed group, catch the error nginx answers when the whole group is unavailable and send the request elsewhere with [`error_page`](https://nginx.org/en/docs/http/ngx_http_core_module.html#error_page) ([[buffering-timeouts-and-errors]]):

```nginx
location / {
    proxy_pass http://cache_tier;
    error_page 502 504 = @standby;
}
location @standby {
    proxy_pass http://standby_group;
}
```

## Which affinity

| | Key | Survives a server change | Spreads clients behind one proxy | Cost |
| --- | --- | --- | --- | --- |
| `ip_hash` | first three octets of IPv4, or all of IPv6 | with `down`, yes; with a removed line, no | no, unless realip restores the client | nothing to configure |
| `hash $remote_addr consistent` | the full address | mostly: only the changed server's share moves | no, the same | none |
| `hash $cookie_session consistent` | a cookie the application sets | mostly | yes | the first request, without the cookie, goes round robin |
| `sticky cookie` (1.29.6) | a cookie nginx sets, naming the server | exactly, while the server is up | yes | a cookie per client; [[health-failover-and-affinity]] |

Hashing needs no shared state, so these groups work the same with or without a `zone`.

```console runnable
$ sudo rm /etc/nginx/conf.d/lb.conf; sudo nginx -s reload
```

```mistakes
- **`ip_hash` behind a CDN or load balancer without realip.** Every client looks like the proxy, and one server takes everything.
- **Removing a server's line for maintenance.** Most keys move; mark it `down`.
- **Plain `hash` for a cache tier that grows.** Most keys move to another cache when a server joins; add `consistent`.
- **A key that is often empty.** Those requests go round robin, which is fine, unless you expected them pinned.
- **`backup` in a hashed group.** Refused; use `error_page` to a named location instead.
- **The same servers written by name on one nginx and by address on another.** Their consistent hashes disagree.
```

## Practice

```quiz
id: hh-octets
question: "Under `ip_hash`, which of these clients are certain to reach the same server as 198.51.100.7? Choose all that apply."
options:
  - text: "198.51.100.200"
    correct: true
  - text: "198.51.100.8"
    correct: true
  - "198.51.101.7"
  - "203.0.113.7"
explain: "Only the first three octets of an IPv4 address are hashed."
```

```quiz
id: hh-down
question: "An `ip_hash` group of four servers: one must go out for a day. What keeps the other clients where they are?"
options:
  - "Deleting its server line"
  - text: "Marking it `down`"
    correct: true
  - "Setting its weight to 0"
  - "Making it a backup"
explain: "down keeps the server's place in the hashing; a removed line changes the total weight, and most clients move."
```

```quiz
id: hh-empty
question: "`hash $cookie_cart;` and a request arrives with no `cart` cookie. Where does it go?"
options:
  - "Always to the first server"
  - text: "To a server chosen by round robin"
    correct: true
  - "Nowhere: 502"
  - "To the server of the empty string's hash"
explain: "With an empty key, the hash module falls back to round robin."
```

```quiz
id: hh-moved
question: "A `hash $request_uri consistent;` group of three caches gets a fourth. Which keys move?"
options:
  - "About three quarters of them, between all four"
  - text: "About a quarter, and all of them to the new server"
    correct: true
  - "None until a reload"
  - "All of them"
explain: "A new server's points take only the keys just before them on the circle."
```

```quiz
id: hh-ketama
question: "How many points does a server with `weight=2` get on the ketama circle?"
options:
  - "2"
  - "160"
  - text: "320"
    correct: true
  - "As many as the group's servers"
explain: "160 points per unit of weight, the same as Cache::Memcached::Fast with ketama_points 160."
```

```quiz
id: hh-backup
question: "Why does nginx refuse `server ... backup;` in a `hash` group?"
options:
  - "A bug in older versions"
  - text: "The hash methods decide where a key goes when its server fails, so a backup has no place; nginx says the balancing method does not support it"
    correct: true
  - "backup needs a zone"
  - "Only the first server may be a backup"
explain: "ip_hash and random refuse it too; error_page to a named location gives a standby."
```

```task
id: hh-ip-hash
title: Clients that stay put
goal: |
  `app1`, `app2` and `app3` run on 127.0.0.1:8081 to 8083. The application keeps sessions in memory, and its users' addresses wander within their provider's /24. Write `/etc/nginx/conf.d/www.conf`: a group named `www` of the three, in which every client of one /24 network reaches the same app, and a server for `www.example.test` on port 80 passing to it. Reload. The checks send from 127.0.N.H with `curl --interface`.
setup: |
  nlab backends 3 > /dev/null
  sudo rm -f /etc/nginx/conf.d/www.conf /etc/nginx/conf.d/lb.conf
  sudo nginx -s reload
hints:
  - "`ip_hash;` hashes the first three octets of the client's IPv4 address."
checks:
  - name: each of six /24 networks sticks to one app
    run: |
      for n in 1 2 3 4 5 6; do a=$(for h in 50 100 150 200; do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' --interface "127.0.$n.$h" http://www.example.test/ 2>&1; done | sort -u | paste -sd, -); echo "127.0.$n.0/24 $a"; done | awk '$2 ~ /^app[1-3]$/ { ok++; next } { bad = bad "; " $0 } END { if (ok == 6) print "every network stuck to one app"; else print "not sticky" bad }'
    expect: every network stuck to one app
    within: 30
  - name: the networks are spread over more than one app
    run: |
      n=$(for n in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' --interface "127.0.$n.50" http://www.example.test/ 2>&1; done | grep -E '^app[1-3]$' | sort -u | wc -l); if [ "$n" -ge 2 ]; then echo "spread over 2 or more apps"; else echo "all networks on $n app"; fi
    expect: spread over 2 or more apps
solution: |
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  upstream www {
      ip_hash;
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
      server 127.0.0.1:8083;
  }

  server {
      listen 80;
      server_name www.example.test;

      location / {
          proxy_pass http://www;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: hh-consistent
title: A cache tier that grows
goal: |
  `app1` to `app4` run on 127.0.0.1:8081 to 8084, four caches. Write `/etc/nginx/conf.d/cache.conf` for `static.example.test` on port 80 with two groups that pick the server by the query argument `key`, so that growing the tier from three caches to four moves as few keys as possible:

  - `tier3`: app1, app2 and app3;
  - `tier4`: app1, app2, app3 and app4;
  - `/three/` passes to `tier3` and `/four/` to `tier4`, the prefix stripped (`proxy_pass http://tier3/;`).

  Reload. The check asks where 60 keys land in each group.
setup: |
  nlab backends 4 > /dev/null
  sudo rm -f /etc/nginx/conf.d/cache.conf /etc/nginx/conf.d/lb.conf
  sudo nginx -s reload
hints:
  - "`hash $arg_key consistent;` in both groups."
  - "Write the three common servers the same way in both: the points come from the address as written."
checks:
  - name: a key always lands on the same cache
    run: |
      for k in a b c d e; do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' "http://static.example.test/three/[1-3]?key=$k" 2>&1 | grep -E '^app[1-4]$' | sort -u | wc -l; done | sort -u | paste -sd' ' -
    expect: "1"
    within: 30
  - name: the fourth cache takes keys, and keys move only to it
    run: |
      for k in $(seq 1 60); do printf '%s %s\n' "$(curl -sS -m 10 -o /dev/null -w '%header{x-app}' "http://static.example.test/three/?key=k$k" 2>&1)" "$(curl -sS -m 10 -o /dev/null -w '%header{x-app}' "http://static.example.test/four/?key=k$k" 2>&1)"; done | awk '$1 !~ /^app[1-3]$/ || $2 !~ /^app[1-4]$/ { bad++; next } $1 != $2 && $2 != "app4" { wrong++ } $1 != $2 && $2 == "app4" { moved++ } END { if (bad) print bad " requests got no cache"; else if (wrong) print wrong " keys moved between app1, app2 and app3"; else if (moved) print "keys moved only to app4"; else print "no key moved to app4" }'
    expect: keys moved only to app4
solution: |
  sudo tee /etc/nginx/conf.d/cache.conf > /dev/null <<'EOF'
  upstream tier3 {
      hash $arg_key consistent;
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
      server 127.0.0.1:8083;
  }
  upstream tier4 {
      hash $arg_key consistent;
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
      server 127.0.0.1:8083;
      server 127.0.0.1:8084;
  }

  server {
      listen 80;
      server_name static.example.test;

      location /three/ {
          proxy_pass http://tier3/;
      }
      location /four/ {
          proxy_pass http://tier4/;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
