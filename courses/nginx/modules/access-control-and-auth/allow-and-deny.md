---
id: allow-and-deny
title: "Allow and deny by address"
summary: "The access module lets a location in or keeps it out by the client's address: a list of allow and deny rules, checked top to bottom until one matches. Build a small site with a rule list per location and read the answers from three loopback addresses, see how rules inherit and how an allow with no deny lets everyone in, open a location to a UNIX socket, find where the access phase runs and why a return walks straight past a deny, and keep the rules honest behind a load balancer."
minutes: 40
objectives:
  - "Limit a location with `allow` and `deny`, and predict each answer from the first rule that matches"
  - "Write addresses and CIDR networks nginx accepts without a warning, and know the separate IPv4, IPv6 and `unix:` lists"
  - "Say how rules inherit, and why an `allow` with no `deny all` limits nobody"
  - "Place the access phase among the request phases, and see `return` answer before any rule is checked"
  - "Keep address rules honest behind a proxy by trusting only your own with `set_real_ip_from`"
  - "Read the 403 and its `access forbidden by rule` line, and know the same rules in `stream`"
sources:
  - title: "nginx: ngx_http_access_module"
    url: https://nginx.org/en/docs/http/ngx_http_access_module.html
  - title: "nginx: ngx_stream_access_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_access_module.html
  - title: "nginx: ngx_http_realip_module"
    url: https://nginx.org/en/docs/http/ngx_http_realip_module.html
  - title: "nginx development guide: HTTP phases"
    url: https://nginx.org/en/docs/dev/development_guide.html#http_phases
  - title: "nginx: CHANGES"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: src/http/modules/ngx_http_access_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_access_module.c
  - title: "nginx source: src/http/ngx_http_core_module.c (the access phase)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c
  - title: "gixy-ng: Return Bypasses Allow/Deny"
    url: https://gixy.getpagespeed.com/checks/return-bypasses-allow-deny/
  - title: "gixy-ng: Allow Without Deny"
    url: https://gixy.getpagespeed.com/checks/allow-without-deny/
resources:
  - title: "nginx: ngx_http_geo_module"
    url: https://nginx.org/en/docs/http/ngx_http_geo_module.html
    kind: reference
    note: "The module the access page recommends when the rules get many: a lookup table instead of a list."
---

## Rules by address

The [ngx_http_access_module](https://nginx.org/en/docs/http/ngx_http_access_module.html) "allows limiting access to certain client addresses". It has two directives, `allow` and `deny`, and one rule for reading them: "The rules are checked in sequence until the first match is found."

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `allow address \| CIDR \| unix: \| all;` | none | `http`, `server`, `location`, `limit_except` | `unix:` 1.5.1 |
| `deny address \| CIDR \| unix: \| all;` | none | `http`, `server`, `location`, `limit_except` | `unix:` 1.5.1 |

- **address**: one IPv4 or IPv6 address, `192.0.2.10` or `2001:db8::10`.
- **CIDR**: a network, an address and a prefix length, `192.0.2.0/24` or `2001:db8::/32`.
- **`unix:`**: every client that came in over a UNIX-domain socket.
- **`all`**: everyone.

The page's own example says it all at once:

```nginx
location / {
    deny  192.168.1.1;
    allow 192.168.1.0/24;
    allow 10.1.1.0/16;
    allow 2001:0db8::/32;
    deny  all;
}
```

192.168.1.1 is refused by the first line before the second could let its network in; the rest of 192.168.1.0/24 is let in by the second; anyone who reaches the last line is refused. Order is the whole meaning: swap the first two lines and 192.168.1.1 gets in.

Nothing here knows about names. `allow` takes no host name, only addresses; a name is an `invalid parameter`. And the check is cheap but linear, which is why the page adds: "In case of a lot of rules, the use of the [ngx_http_geo_module](https://nginx.org/en/docs/http/ngx_http_geo_module.html) module variables is preferable" ([[variables-and-maps]] built `geo` tables).

## A site with a rule list per location

Make a small site, one directory per area, each with a page that names it:

```console runnable
$ mkdir -p ~/lab/site/office ~/lab/site/team ~/lab/site/open ~/lab/site/socket; for d in office team open socket; do echo "$d" > ~/lab/site/$d/index.html; done; echo home > ~/lab/site/index.html; ls ~/lab/site
index.html  office  open  socket  team
```

The home directory is mode 751 and the files are readable by everyone, so nginx's workers can serve them from `~/lab`.

```sh runnable
sudo tee /etc/nginx/conf.d/acl.conf > /dev/null <<'EOF'
server {
    listen 80;
    listen unix:/run/nginx-lab.sock;
    server_name example.test;
    root /home/learner/lab/site;

    deny 127.0.0.3;

    location /office/ {
        allow 127.0.0.1;
        deny  all;
    }
    location /team/ {
        deny  127.0.0.2;
        allow 127.0.0.0/8;
        deny  all;
    }
    location /open/ {
        allow 192.0.2.0/24;
    }
    location /socket/ {
        allow unix:;
        deny  all;
    }
}
EOF
```

- **`listen unix:/run/nginx-lab.sock;`**: the server also listens on a UNIX-domain socket, as in [[servers-and-locations]]; the last location is for its clients.
- **`deny 127.0.0.3;`** at the server level: one address kept out of the whole server, or so it seems.
- **`/office/`**: one address in, everyone else out.
- **`/team/`**: one address out, then a whole network in, then everyone else out.
- **`/open/`**: a network in, and no line after it.
- **`/socket/`**: socket clients in, every network client out.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/office/ 2>/dev/null | grep -q '^office' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://example.test/office/
office
```

The loop waits, a quarter second at a time and ten seconds at most, until the new workers answer: a reload returns before they take over.

## Three clients

Every address in 127.0.0.0/8 belongs to the loopback interface, so one machine can play three clients: curl's `--interface ADDRESS` makes the connection come from that address. Ask for four paths as each of three clients:

```console runnable
$ for ip in 127.0.0.1 127.0.0.2 127.0.0.3; do printf '%s' "$ip"; for p in / /office/ /team/ /open/; do printf ' %s=%s' "$p" "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' --interface $ip http://example.test$p)"; done; echo; done
127.0.0.1 /=200 /office/=200 /team/=200 /open/=200
127.0.0.2 /=200 /office/=403 /team/=403 /open/=200
127.0.0.3 /=403 /office/=403 /team/=200 /open/=200
```
<!-- capture: the twelve status codes -->

- **`-o /dev/null`** drops the body and **`-w '%{http_code}'`** prints only the status code.
- **`/office/`**: 127.0.0.1 matches `allow 127.0.0.1`; the others fall through to `deny all`.
- **`/team/`**: 127.0.0.2 matches the first line, `deny 127.0.0.2`, and stops there although `allow 127.0.0.0/8` also covers it. 127.0.0.3 matches the second line and is let in.
- **`/` from 127.0.0.3: 403.** No location matches `/`, so the server's own rule list applies: `deny 127.0.0.3`.
- **`/team/` from 127.0.0.3: 200.** The server's `deny 127.0.0.3` did not reach this location. The page states the inheritance rule: these directives "are inherited from the previous configuration level if and only if there are no `allow` and `deny` directives defined on the current level." `/team/` has its own list, so the server's list is gone there, not added to.
- **`/open/` from everyone: 200.** Its whole list is `allow 192.0.2.0/24;`. None of the three matches it, and a client that matches no rule is let through: the module only refuses on a `deny` that matches. An `allow` without a `deny all` after it limits nobody. The server's `deny 127.0.0.3` would have caught one client, but `/open/` has a list of its own, so that rule is gone too.

Two habits follow. End every list with `deny all;` (or `allow all;`, if the list is a few exceptions to an open door), so that no client falls off the end. And when a location needs one more rule than its server, copy the server's rules into it: a location's list replaces the server's, it does not extend it. `gixy`, the configuration checker in the lab that [[hardening-nginx]] runs, has a check for the first mistake, [allow without deny](https://gixy.getpagespeed.com/checks/allow-without-deny/): "Otherwise, there's basically no access limitation."

## The 403 and the log

```console runnable
$ curl -sS -m 10 -i --interface 127.0.0.2 http://example.test/office/
HTTP/1.1 403 Forbidden
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 10:00:00 GMT
Content-Type: text/html
Content-Length: 153
Connection: keep-alive

<html>
<head><title>403 Forbidden</title></head>
<body>
<center><h1>403 Forbidden</h1></center>
<hr><center>nginx/1.31.8</center>
</body>
</html>

$ tail -n 1 /var/log/nginx/error.log
2026/11/16 10:00:00 [error] 2412#2412: *31 access forbidden by rule, client: 127.0.0.2, server: example.test, request: "GET /office/ HTTP/1.1", host: "example.test"
```
<!-- capture: the 403 headers and page, and the error log line -->

- **`-i`** prints the response headers before the body.
- **`403 Forbidden`** with nginx's built-in error page, the same for every refused client. Nothing tells the client which rule matched. [[serving-static-content]] showed how `error_page 403` replaces the page.
- **The error log line**, at level `error`: the time, the worker's PID and thread, the connection number `*31`, then **`access forbidden by rule`** and the context: `client` (the address the rule checked), `server` (the `server_name`), the request line and the `Host`. It is the only place the refusal is explained, so a learner who sees an unexpected 403 reads this file first.

The access log records the request too, with status 403, like any other.

## Networks, warnings and errors

A CIDR network is an address with its low bits zero. Write a host address with a prefix and nginx warns, then masks the low bits away. Change `127.0.0.0/8` in `/team/` to `127.0.0.1/8`:

```console runnable
$ sudo sed -i 's|127.0.0.0/8|127.0.0.1/8|' /etc/nginx/conf.d/acl.conf; sudo nginx -t
nginx: [warn] low address bits of 127.0.0.1/8 are meaningless in /etc/nginx/conf.d/acl.conf:15
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ sudo sed -i 's|127.0.0.1/8|127.0.0.0/33|' /etc/nginx/conf.d/acl.conf; sudo nginx -t
nginx: [emerg] invalid parameter "127.0.0.0/33" in /etc/nginx/conf.d/acl.conf:15
nginx: configuration file /etc/nginx/nginx.conf test failed

$ sudo sed -i 's|127.0.0.0/33|127.0.0.0/8|' /etc/nginx/conf.d/acl.conf; sudo nginx -t
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: the warning and the error, with line 15 -->

- **`[warn] low address bits of 127.0.0.1/8 are meaningless`**: the test passes and the rule works as 127.0.0.0/8. The warning is there because a typo like `10.1.1.0/16` (the access page's own example has one) usually means someone thought they wrote a narrower network than they did.
- **`[emerg] invalid parameter "127.0.0.0/33"`**: an IPv4 prefix stops at 32, so nginx refuses the file, and `test failed`. A host name, or `127.0.0.300`, gives the same error.
- **The last `sed`** puts the line back. No reload was sent, so the running nginx never saw the two broken versions.

## IPv6, and the three lists

nginx keeps three rule lists per level: one for IPv4 clients, one for IPv6 clients and one for UNIX-socket clients. Each rule goes into the list of its own kind of address, and `all` goes into all three. A client is checked only against the list of its kind. Two consequences, from the module's source:

- **A location with only IPv6 rules does not limit IPv4 clients.** `allow 2001:db8::/32; deny ::/0;` refuses every IPv6 client outside that network and lets every IPv4 client in, as their list is empty. `deny all` closes all three lists at once, which is another reason to end with it.
- **An IPv4 client that reaches nginx over an IPv6 socket**, as `::ffff:192.0.2.10` on a `listen [::]:80 ipv6only=off;` socket, is checked against the IPv4 rules.

The lab's node has no IPv6 clients to try this with, and nothing in this module needs one.

## UNIX-socket clients

A client on a UNIX socket has no address: `$remote_addr` is `unix:`. Only `unix:` and `all` rules can match it:

```console runnable
$ curl -sS -m 10 --unix-socket /run/nginx-lab.sock http://example.test/socket/; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/socket/; tail -n 2 /var/log/nginx/access.log
socket
403
unix: - - [16/Nov/2026:10:01:00 +0000] "GET /socket/ HTTP/1.1" 200 7 "-" "curl/8.18.0" "-"
127.0.0.1 - - [16/Nov/2026:10:01:00 +0000] "GET /socket/ HTTP/1.1" 403 153 "-" "curl/8.18.0" "-"
```
<!-- capture: socket, 403, and the two access log lines starting with unix: and 127.0.0.1 -->

- **`--unix-socket PATH`** connects to the socket instead of the address the URL's name resolves to; the URL still gives the path and the `Host`.
- **`socket`**: the socket client matched `allow unix:`. Over TCP the same path is refused by `deny all`.
- **The access log's first field** is `$remote_addr`: `unix:` for the socket client.

A socket-only door is a good fit for something local, such as a status page that a monitoring agent on the same machine reads.

## Where the rules run

nginx handles a request in phases, and the [development guide](https://nginx.org/en/docs/dev/development_guide.html#http_phases) lists them in order. The ones that matter here:

1. **post-read**: the realip module replaces the client address, "before any other module is invoked".
2. **server rewrite**: the rewrite module's directives in the `server` block (`return`, `rewrite`, `set`, `if`).
3. **find config**: the location is chosen.
4. **rewrite**: the rewrite module's directives in the location.
5. **preaccess**: `limit_req` and `limit_conn` ([[rate-and-connection-limits]]).
6. **access**: "Phase where it is verified that the client is authorized to make the request", where `allow`, `deny`, `auth_basic` and `auth_request` run.
7. **post-access**, **precontent** (`try_files`, `mirror`), **content** (files, `proxy_pass`), **log**.

`return` belongs to the rewrite module, and it answers in the rewrite phase. A request that meets a `return` gets its answer there, before the access phase is reached. So this location is open to everyone:

```sh runnable
sudo tee /etc/nginx/conf.d/trap.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/site;
    default_type text/plain;

    location /trap/ {
        deny all;
        return 200 "the deny never ran\n";
    }

    location /fixed/ {
        allow 127.0.0.1;
        deny  all;
        try_files /nothing-here @fixed;
    }
    location @fixed {
        return 200 "past the access phase\n";
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://static.example.test/trap/ 2>/dev/null | grep -q 'never' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --interface 127.0.0.2 http://static.example.test/trap/; curl -sS -m 10 http://static.example.test/fixed/; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --interface 127.0.0.2 http://static.example.test/fixed/
the deny never ran
past the access phase
403
```
<!-- capture: the trap answers everyone, /fixed/ answers 127.0.0.1 and refuses 127.0.0.2 -->

- **`/trap/`**: `deny all` is in the configuration, `nginx -t` is happy, and every client gets the 200. gixy flags it as [return bypasses allow/deny](https://gixy.getpagespeed.com/checks/return-bypasses-allow-deny/): "return short-circuits request processing and is evaluated before allow/deny in the same context".
- **`/fixed/`** keeps the rules and gives up the `return`. `try_files` runs in the precontent phase, after access; it looks for `/nothing-here` under the root, finds nothing, and passes the request to the named location `@fixed`, whose `return` answers. Only a client that got through the rules gets that far.

The same holds for anything else in the rewrite phase: `rewrite ... redirect`, and `if` blocks with a `return` inside. And a location that serves files or proxies with `proxy_pass` has no such trap: both answer in the content phase, after the rules.

```console runnable
$ sudo rm /etc/nginx/conf.d/trap.conf; sudo nginx -s reload
```

## Behind a proxy

The rules check `$remote_addr`, the address of whoever opened the connection. Behind a load balancer or a CDN that is the balancer, every time. [[reverse-proxy-basics]] taught the realip module, which replaces the address with the one the proxy wrote in a header, for connections from the addresses listed in `set_real_ip_from` only. It runs before the access phase, so the rules then check the client:

```sh runnable
sudo tee /etc/nginx/conf.d/behind-lb.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name api.example.test;
    root /home/learner/lab/site;

    set_real_ip_from 127.0.0.1;
    real_ip_header   X-Forwarded-For;

    location /office/ {
        allow 192.0.2.0/24;
        deny  all;
    }
}
EOF
```

- **`set_real_ip_from 127.0.0.1;`**: the balancer, here played by curl from 127.0.0.1, is trusted to name the client.
- **`real_ip_header X-Forwarded-For;`**: the header it names the client in.
- **`allow 192.0.2.0/24;`**: the office network, as the balancer reports it.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -H 'X-Forwarded-For: 192.0.2.10' http://api.example.test/office/ 2>/dev/null | grep -q '^office' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -H 'X-Forwarded-For: 192.0.2.10' http://api.example.test/office/
office

$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://api.example.test/office/
403

$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --interface 127.0.0.2 -H 'X-Forwarded-For: 192.0.2.10' http://api.example.test/office/
403
```
<!-- capture: office, 403, 403 -->

- **`office`**: the balancer says the client is 192.0.2.10, and the rule lets the office in.
- **403 with no header**: the balancer itself is not in the office.
- **403 from 127.0.0.2**: a client that connects directly is not trusted, so its header is ignored and the rule checks 127.0.0.2.

Now trust everyone, a line that turns up in answers to "my allow rules stopped working behind the load balancer":

```console runnable
$ sudo sed -i 's|set_real_ip_from 127.0.0.1;|set_real_ip_from 0.0.0.0/0;|' /etc/nginx/conf.d/behind-lb.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 --interface 127.0.0.2 -H 'X-Forwarded-For: 192.0.2.10' http://api.example.test/office/ 2>/dev/null | grep -q '^office' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --interface 127.0.0.2 -H 'X-Forwarded-For: 192.0.2.10' http://api.example.test/office/
office

$ sudo sed -i 's|set_real_ip_from 0.0.0.0/0;|set_real_ip_from 127.0.0.1;|' /etc/nginx/conf.d/behind-lb.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: office for the direct client while everyone is trusted -->

The direct client typed one header and walked into the office. With `set_real_ip_from 0.0.0.0/0` every client chooses its own address, and every `allow` and `deny` after it checks the choice. `set_real_ip_from` lists only the proxies you run and the ranges your provider publishes. If a rule must also check the hop itself, the original address stays in `$realip_remote_addr`, which a `geo $realip_remote_addr $var { ... }` table can look up; `allow` and `deny` always check the replaced one.

## The same rules in stream

The [ngx_stream_access_module](https://nginx.org/en/docs/stream/ngx_stream_access_module.html) (1.9.2) brings `allow` and `deny` to TCP and UDP proxying, with the same syntax, the same first-match rule and the same `unix:`, in the `stream` and `server` contexts:

```nginx
stream {
    server {
        listen 5432;
        allow 192.0.2.0/24;
        deny  all;
        proxy_pass 127.0.0.1:15432;
    }
}
```

There is no HTTP to answer in, so a refused client gets no 403: nginx closes the connection, and the error log says `access forbidden by rule` as before. [[stream-tcp-and-udp]] builds `stream` servers.

```mistakes
- **An `allow` with no `deny all` after it.** A client that matches no rule is let in, so the list limits nobody.
- **A location rule meant to add to the server's.** A location with any `allow` or `deny` of its own drops the server's list entirely; repeat the rules you still need.
- **`allow` and `deny` beside a `return`.** `return` answers in the rewrite phase, before any rule runs. Serve the content from a file, a back end or a named location reached by `try_files`.
- **The specific rule after the general one.** `allow 192.0.2.0/24; deny 192.0.2.66;` lets 192.0.2.66 in: the first match wins.
- **Only IPv6 rules in a location that also takes IPv4 clients.** Each kind of client is checked against its own list; finish with `deny all`.
- **`set_real_ip_from 0.0.0.0/0`, or a whole cloud's range.** Every client then picks the address the rules check.
- **Writing a host name in `allow`.** It takes addresses and networks only.
```

## Practice

```quiz
id: ad-first-match
question: "A location has `allow 192.0.2.0/24; deny 192.0.2.66; deny all;`. What does a client at 192.0.2.66 get?"
options:
  - text: "The page: `allow 192.0.2.0/24` matches first, and the check stops there"
    correct: true
  - "403: the more specific rule wins"
  - "403: any matching deny wins over any allow"
  - "It depends on the worker that takes the connection"
explain: "Rules are checked in order until the first match. Put `deny 192.0.2.66;` before the network to refuse it."
```

```quiz
id: ad-no-deny
question: "A location's only rule is `allow 192.0.2.0/24;`. Who is refused?"
options:
  - "Everyone outside 192.0.2.0/24"
  - text: "Nobody: a client that matches no rule is let through"
    correct: true
  - "Nobody inside 192.0.2.0/24, and the rest get 401"
  - "`nginx -t` refuses a list without `deny`"
explain: "The module only refuses on a matching `deny`. Finish the list with `deny all;`."
```

```quiz
id: ad-inherit
question: "The server has `deny 198.51.100.7;`. A location in it has `allow 192.0.2.0/24; deny all;`. What does 198.51.100.7 get for a path in that location, and why?"
options:
  - "403 from the server's rule, which is checked first"
  - text: "403 from the location's `deny all`; the server's list is not used in that location at all"
    correct: true
  - "The page: the location's list replaces the server's, and 198.51.100.7 is not in it"
  - "403 twice: one from each level"
explain: "Rules are inherited only by a level that has none of its own. Here the answer is still 403, but from the location's last line."
```

```quiz
id: ad-return
question: "Why does `location /admin/ { deny all; return 200 \"ok\"; }` answer `ok` to everyone?"
options:
  - "`deny all` only covers IPv6 without a CIDR"
  - text: "`return` runs in the rewrite phase, which comes before the access phase"
    correct: true
  - "`return` has a higher priority than `deny` by design of the access module"
  - "The location needs `satisfy all`"
explain: "The request is answered before the access phase starts. Serve the answer in the content phase, or from a named location after `try_files`."
```

```quiz
id: ad-unix
question: "Which rules can match a client that connected over `listen unix:/run/nginx-lab.sock;`? Choose all that apply."
options:
  - text: "`allow unix:;`"
    correct: true
  - text: "`deny all;`"
    correct: true
  - "`allow 127.0.0.1;`"
  - "`allow 0.0.0.0/0;`"
explain: "A UNIX-socket client has no address; only `unix:` and `all` rules apply to it."
```

```quiz
id: ad-realip
question: "nginx sits behind a balancer at 192.0.2.5 that writes `X-Forwarded-For`. What should `set_real_ip_from` list?"
options:
  - text: "192.0.2.5, the balancer, and nothing a client could connect from directly"
    correct: true
  - "0.0.0.0/0, so every request gets its real address"
  - "The office networks that `allow` lets in"
  - "Nothing: `allow` reads X-Forwarded-For by itself"
explain: "A trusted address can claim to be anyone, and every rule believes the claim."
```

```task
id: ad-office-task
title: An office area behind the balancer
goal: |
  The setup wrote `/etc/nginx/conf.d/intranet.conf`, a server for `www.example.test` that serves `/home/learner/lab/task-acl/site`. Its clients come through a load balancer that connects from 127.0.0.1 and names the client in `X-Forwarded-For`. Make `/staff/` open only to clients in 192.0.2.0/24 and to the one address 198.51.100.7: not to the balancer itself, not to anyone else, and not to a client that connects directly from another address with a header of its own. The rest of the site stays open to everyone. Reload when done.
hints:
  - "The realip module's two directives make the rules see the client the balancer names."
  - "Trust 127.0.0.1 only."
  - "A `location /staff/` with two `allow` lines and a `deny all`."
setup: |
  mkdir -p /home/learner/lab/task-acl/site/staff
  printf 'home\n' > /home/learner/lab/task-acl/site/index.html
  printf 'staff\n' > /home/learner/lab/task-acl/site/staff/index.html
  sudo tee /etc/nginx/conf.d/intranet.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/task-acl/site;
  }
  EOF
  sudo nginx -s reload
checks:
  - name: A client in 192.0.2.0/24 reaches /staff/
    run: |
      curl -sS -m 10 -H 'X-Forwarded-For: 192.0.2.44' http://www.example.test/staff/ 2>&1
    expect: "staff"
    within: 30
  - name: 198.51.100.7 reaches /staff/
    run: |
      curl -sS -m 10 -H 'X-Forwarded-For: 198.51.100.7' http://www.example.test/staff/ 2>&1
    expect: "staff"
  - name: 198.51.100.8 is refused
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}' -H 'X-Forwarded-For: 198.51.100.8' http://www.example.test/staff/ 2>&1
    expect: "403"
  - name: The balancer itself is refused
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test/staff/ 2>&1
    expect: "403"
  - name: A direct client with a forged header is refused
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}' --interface 127.0.0.2 -H 'X-Forwarded-For: 192.0.2.44' http://www.example.test/staff/ 2>&1
    expect: "403"
  - name: The home page stays open to a direct client
    run: curl -sS -m 10 --interface 127.0.0.2 http://www.example.test/ 2>&1
    expect: "home"
solution: |
  sudo tee /etc/nginx/conf.d/intranet.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/task-acl/site;

      set_real_ip_from 127.0.0.1;
      real_ip_header   X-Forwarded-For;

      location /staff/ {
          allow 192.0.2.0/24;
          allow 198.51.100.7;
          deny  all;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ad-return-task
title: Close the hole a return left
goal: |
  The setup wrote `/etc/nginx/conf.d/metrics.conf`: a server for `shop.example.test` whose `/metrics/` location is meant for 127.0.0.1 alone, but answers `metrics ok` to everyone. Keep the answer, `metrics ok`, for 127.0.0.1, and make every other client get 403. Reload when done.
hints:
  - "Ask as another client: `curl -sS -m 10 --interface 127.0.0.2 http://shop.example.test/metrics/`."
  - "`return` answers before the access phase. Move it to a named location that `try_files` passes to."
setup: |
  sudo tee /etc/nginx/conf.d/metrics.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      default_type text/plain;

      location /metrics/ {
          allow 127.0.0.1;
          deny  all;
          return 200 "metrics ok\n";
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: 127.0.0.1 still gets the answer
    run: curl -sS -m 10 http://shop.example.test/metrics/ 2>&1
    expect: "metrics ok"
    within: 30
  - name: 127.0.0.2 gets 403
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' --interface 127.0.0.2 http://shop.example.test/metrics/ 2>&1
    expect: "403"
    within: 30
  - name: The configuration is valid
    run: sudo nginx -t 2>&1 | tail -n 1
    expect: "nginx: configuration file /etc/nginx/nginx.conf test is successful"
solution: |
  sudo tee /etc/nginx/conf.d/metrics.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      default_type text/plain;

      location /metrics/ {
          allow 127.0.0.1;
          deny  all;
          try_files /nothing-here @metrics;
      }
      location @metrics {
          return 200 "metrics ok\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
