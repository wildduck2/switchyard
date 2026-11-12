---
id: reverse-proxies-and-load-balancing
title: "Reverse proxies and load balancing"
summary: "nginx as a reverse proxy: `proxy_pass` and what it changes in a request, `proxy_params` and the `Host`, `X-Real-IP` and `X-Forwarded-For` fields that carry the client's name and address on, and `proxy_pass` with a URI; an `upstream` of several back ends, balanced round robin, by weight or by a hash, its state shared by the workers with `zone`; failures, refused, hung or all at once, with `max_fails`, `fail_timeout`, `backup`, the proxy timeouts and the requests nginx will not send twice; connections kept open to the back ends; the realip module; and HAProxy, its configuration, health checks, logs, retries, runtime API and statistics, behind nginx."
minutes: 55
objectives:
  - Put nginx in front of a back end with `proxy_pass` and `proxy_params`, say what the back end gets, and map URLs with a URI in `proxy_pass`
  - Balance several back ends with an `upstream`, round robin, weighted or hashed, with its state in a `zone`, and read which back end answered from the access log
  - Say what nginx does when a back end refuses, hangs or comes back, and set `max_fails`, `fail_timeout`, `backup` and the proxy timeouts
  - Run HAProxy with a frontend, a backend and health checks, read its log and its statistics, and take a server out and back with its runtime API
  - Pass the client's address through a chain of proxies with `X-Forwarded-For`, and recover it with the realip module, trusting only your own proxies
sources:
  - title: "nginx: Module ngx_http_proxy_module"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
  - title: "nginx: Module ngx_http_upstream_module"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
  - title: "nginx: Using nginx as HTTP load balancer"
    url: https://nginx.org/en/docs/http/load_balancing.html
  - title: "nginx: Module ngx_http_realip_module"
    url: https://nginx.org/en/docs/http/ngx_http_realip_module.html
  - title: "HAProxy 3.2: Configuration Manual"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "HAProxy 3.2: Management Guide"
    url: https://docs.haproxy.org/3.2/management.html
resources:
  - title: "HAProxy 3.2: Starter Guide"
    url: https://docs.haproxy.org/3.2/intro.html
    kind: guide
    note: "What a load balancer is for, and how HAProxy's frontends, backends, checks and logs fit together, before the reference."
  - title: "RFC 7239: Forwarded HTTP Extension"
    url: https://www.rfc-editor.org/rfc/rfc7239
    kind: reference
    note: "`Forwarded: for=192.168.10.11;proto=http`, the standard field that `X-Forwarded-For` and `X-Forwarded-Proto` came before."
  - title: "The PROXY protocol"
    url: https://www.haproxy.org/download/3.2/doc/proxy-protocol.txt
    kind: reference
    note: "The line a TCP proxy puts in front of a connection to pass on the client's address, where there is no HTTP header to add it to."
  - title: "MDN: X-Forwarded-For"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/X-Forwarded-For
    kind: reference
    note: "The field's syntax, and which of its addresses can be trusted."
---

## A proxy in front

The web servers so far answered their clients themselves. Most sites put one more server in the way: a **reverse proxy**, which takes the client's request, sends a request of its own to a **back end** behind it, and passes the answer back. The client sees one name and one address; behind them can be one back end or fifty, of any kind, in a network the client cannot reach. The proxy is where TLS ends, where the logs are kept, where requests are spread over the back ends, which is **load balancing**, and where a back end that fails is left out. Squid, in the next lesson, is the other kind: a forward proxy, which clients choose to send their requests through.

```figure reverse-proxy
```

*web-lab* gave the lab machine three back ends, web1, web2 and web3, at `10.0.80.11`, `.12` and `.13` on `srv0`. Each answers every request with the request it got: its name, the method, the path and the version, the address it came from, and each header field. From the lab machine:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/web-lab

$ sudo systemctl stop apache2; sudo systemctl start nginx

$ curl -s http://10.0.80.11/hello
web1 got GET /hello HTTP/1.1 from 10.0.80.1
Host: 10.0.80.11
User-Agent: curl/8.18.0
Accept: */*

$ sudo ip netns exec pc1 curl -s -m 2 http://10.0.80.11/hello; echo "curl exit $?"
curl exit 28
```

The lab machine reaches web1 from its address on `srv0`, `10.0.80.1`. pc1, on the LAN, has no route to `10.0.80.0/24`: after two seconds of nothing, `-m 2` gives up, and `28` is curl's code for a timeout. The back ends are reachable from the lab machine alone, as the back ends of a real site sit in a network of their own.

## nginx passes a request on

A site for the name `app.test`, whose one location sends everything to web1:

```console runnable
$ echo "192.168.10.1 app.test" | sudo tee -a /etc/hosts
192.168.10.1 app.test

$ sudo tee /etc/nginx/sites-available/app >/dev/null <<'EOF'
> server {
>     listen 80;
>     server_name app.test;
>     location / {
>         proxy_pass http://10.0.80.11;
>     }
> }
> EOF

$ sudo ln -s /etc/nginx/sites-available/app /etc/nginx/sites-enabled/; sudo nginx -t -q && sudo systemctl reload nginx; sleep 1

$ sudo ip netns exec pc1 curl -s -i http://app.test/hello
HTTP/1.1 200 OK
Server: nginx/1.28.3 (Ubuntu)
Date: Sat, 31 Oct 2026 21:29:31 GMT
Content-Type: text/plain; charset=utf-8
Content-Length: 115
Connection: keep-alive

web1 got GET /hello HTTP/1.0 from 10.0.80.1
Host: 10.0.80.11
Connection: close
User-Agent: curl/8.18.0
Accept: */*
```

The lab machine's `/etc/hosts` names `app.test` for pc1 too, as the namespaces read it. **`proxy_pass http://10.0.80.11;`** makes nginx a client of web1: for each request to this location, it opens a connection to `10.0.80.11` port 80 and sends a request of its own. pc1 got web1's answer, and the body shows what web1 got, which is not what pc1 sent:

- **`from 10.0.80.1`**: the connection came from the lab machine, as every request through the proxy will. web1 never sees pc1's address.
- **`HTTP/1.0`**: nginx speaks HTTP/1.0 to a back end unless `proxy_http_version 1.1` says otherwise, whatever the client spoke.
- **`Host: 10.0.80.11`**: the host of the `proxy_pass` URL, which nginx calls `$proxy_host`. The name pc1 asked for, `app.test`, is gone.
- **`Connection: close`**: nginx closes each connection to a back end after one request, unless told to keep them, further down.
- **`User-Agent`** and **`Accept`**: the client's own fields pass through as they were.

The answer's head is nginx's: **`Server: nginx/1.28.3 (Ubuntu)`** took the place of web1's `Server: web1`, as nginx leaves out a back end's `Server` and `Date` and sets its own. **`Content-Length: 115`** is web1's, and **`Connection: keep-alive`** is nginx's: pc1's connection to nginx stays open, whatever happens behind.

web1 logs each request as Apache's common log format has it, to the journal:

```console runnable
$ sudo journalctl -u backend@web1 -o cat | tail -n 2
10.0.80.1 - - [31/Oct/2026 21:29:27] "GET /hello HTTP/1.1" 200 -
10.0.80.1 - - [31/Oct/2026 21:29:31] "GET /hello HTTP/1.0" 200 -
```

The lab machine's own request, in HTTP/1.1, then pc1's, through nginx, in HTTP/1.0. Both come from `10.0.80.1`: web1's log cannot tell them apart, nor tell pc1 from any other client.

## The client's name and address: proxy_params

Ubuntu's nginx comes with a file of the fields a proxy should set:

```console runnable
$ cat /etc/nginx/proxy_params
proxy_set_header Host $host$is_request_port$request_port;
proxy_set_header X-Real-IP $remote_addr;
proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
proxy_set_header X-Forwarded-Proto $scheme;
```

**`proxy_set_header FIELD VALUE`** sets a field of the request nginx sends; an empty value leaves the field out.

| Field | Value | What the back end learns |
| --- | --- | --- |
| `Host` | `$host`, the name the client asked for, in lower case, then `:` and the port if the client gave one: `$is_request_port` is `:` or nothing, `$request_port` the port | which site was asked for, to choose a site of its own or to write links |
| `X-Real-IP` | `$remote_addr`, the address of the client of this nginx | the client's address, one address |
| `X-Forwarded-For` | `$proxy_add_x_forwarded_for`: the `X-Forwarded-For` the client sent, if any, then `, ` and `$remote_addr` | each address the request came through, the first client first |
| `X-Forwarded-Proto` | `$scheme`, `http` or `https` | whether the client used TLS, which ends at the proxy |

None of the `X-` fields is a standard: they are a habit all proxies share. The standard field, `Forwarded: for=192.168.10.11;proto=http`, from RFC 7239, says the same in one field and is less often used. The site, with the file included:

```console runnable
$ sudo tee /etc/nginx/sites-available/app >/dev/null <<'EOF'
> server {
>     listen 80;
>     server_name app.test;
>     location / {
>         proxy_pass http://10.0.80.11;
>         include proxy_params;
>     }
> }
> EOF

$ sudo nginx -t -q && sudo systemctl reload nginx; sleep 1; sudo ip netns exec pc1 curl -s http://app.test/hello
web1 got GET /hello HTTP/1.0 from 10.0.80.1
Host: app.test
X-Real-IP: 192.168.10.11
X-Forwarded-For: 192.168.10.11
X-Forwarded-Proto: http
Connection: close
User-Agent: curl/8.18.0
Accept: */*

$ curl -s -H "Host: APP.test:80" http://192.168.10.1/ | grep Host
Host: app.test:80
```

web1 now knows the site, `app.test`, and pc1's address, `192.168.10.11`, though the connection still comes from `10.0.80.1`. A `Host` the client wrote with a port keeps it, and **`$host`** is always in lower case. The client may send an `X-Forwarded-For` of its own, and nginx adds to it:

```console runnable
$ sudo ip netns exec pc1 curl -s -H "X-Forwarded-For: 6.6.6.6" http://app.test/ | grep Forwarded-For
X-Forwarded-For: 6.6.6.6, 192.168.10.11
```

pc1 made up `6.6.6.6`, and it reached web1 as the first address of the list. Only the addresses on the right that your own proxies added can be trusted: the last one here, which nginx wrote. A back end that logs or limits by the first address can be made to log any address a client likes.

## proxy_pass with a URI

`proxy_pass http://10.0.80.11;` has no path, and nginx sends the request's URI as the client sent it. A `proxy_pass` with a path, even `/` alone, **replaces the part of the URI the location matched** with that path:

```console runnable
$ sudo tee /etc/nginx/sites-available/app >/dev/null <<'EOF'
> server {
>     listen 80;
>     server_name app.test;
>     location / {
>         proxy_pass http://10.0.80.11;
>         include proxy_params;
>     }
>     location /api/ {
>         proxy_pass http://10.0.80.11/v2/;
>     }
>     location /old {
>         proxy_pass http://10.0.80.11/;
>     }
> }
> EOF

$ sudo nginx -t -q && sudo systemctl reload nginx; sleep 1; for u in "/a%20b?x=1" "/api/users?id=7" "/api/a%20b" /apix /old/users /oldies; do printf "%-16s " "$u"; curl -s "http://app.test$u" | head -n 1 | cut -d" " -f4; done
/a%20b?x=1       /a%20b?x=1
/api/users?id=7  /v2/users?id=7
/api/a%20b       /v2/a%20b
/apix            /apix
/old/users       //users
/oldies          /ies
```

The second column is the path web1 got:

- **`location /`** with no URI in `proxy_pass` passes the request target untouched, `%20` and query included.
- **`location /api/`** with `/v2/`: `/api/` became `/v2/`, and the query came along. nginx decoded `/api/a%20b` to match it, and encoded it again to send it.
- **`/apix`** does not start with `/api/`, so `location /` took it.
- **`location /old`** with `/`: `/old` became `/`, and `/users` was left after it: **`//users`**, not `/users`. `/oldies` became `/ies`. A location and the URI of its `proxy_pass` should both end in `/`, or neither.

A location given by a regular expression has no fixed part to replace, so its `proxy_pass` cannot have a URI; a file in `conf.d` tries one:

```console runnable
$ printf "%s\n" "server {" "    listen 8090;" "    location ~ ^/re/ {" "        proxy_pass http://10.0.80.11/;" "    }" "}" | sudo tee /etc/nginx/conf.d/re.conf >/dev/null; sudo nginx -t; sudo rm /etc/nginx/conf.d/re.conf
2026/10/31 21:29:35 [emerg] 414#414: "proxy_pass" cannot have URI part in location given by regular expression, or inside named location, or inside "if" statement, or inside "limit_except" block in /etc/nginx/conf.d/re.conf:4
nginx: configuration file /etc/nginx/nginx.conf test failed
```

The test failed, so nothing was reloaded, and the file is gone again. In a regular expression location, `proxy_pass http://10.0.80.11;` without a path works, or a `rewrite ... break;` changes the URI first.

## Several back ends: upstream

An **`upstream`** block names a group of servers, in `http`, outside any `server`; `proxy_pass http://NAME;` sends to the group. A **`log_format`** with the `$upstream_` variables shows which server answered each request. The file, written again:

```console runnable
$ sudo tee /etc/nginx/sites-available/app >/dev/null <<'EOF'
> upstream web {
>     server 10.0.80.11;
>     server 10.0.80.12;
>     server 10.0.80.13;
> }
> log_format upstream "$remote_addr $status $request_uri $upstream_addr $upstream_status $upstream_response_time";
> server {
>     listen 80;
>     server_name app.test;
>     access_log /var/log/nginx/app-access.log upstream;
>     location / {
>         proxy_pass http://web;
>         include proxy_params;
>     }
> }
> EOF

$ sudo nginx -t -q && sudo systemctl reload nginx; sleep 1; for n in 1 2 3; do for i in $(seq 9); do curl -s http://app.test/ | head -n 1 | cut -d" " -f1; done | sort | uniq -c | xargs; done
5 web1 2 web2 2 web3
3 web1 3 web2 3 web3
3 web1 4 web2 2 web3
```

Three rounds of nine requests, and the first line of each answer cut to the back end's name; **`xargs`** joins `uniq -c`'s lines into one. The default method is **round robin**, each server in turn, so nine requests should give three each, and the rounds do not. Each of nginx's four workers keeps its own turn: a worker's first request goes to web1 whatever the others did, and which worker takes a connection is up to the kernel. **`zone NAME SIZE`** puts the group's state in memory all the workers share:

```console runnable
$ sudo sed -i "s/^upstream web {/upstream web {\n    zone web 64k;/" /etc/nginx/sites-available/app; head -n 3 /etc/nginx/sites-available/app
upstream web {
    zone web 64k;
    server 10.0.80.11;

$ sudo nginx -t -q && sudo systemctl reload nginx; sleep 1; for n in 1 2 3; do for i in $(seq 9); do curl -s http://app.test/ | head -n 1 | cut -d" " -f1; done | sort | uniq -c | xargs; done
3 web1 3 web2 3 web3
3 web1 3 web2 3 web3
3 web1 3 web2 3 web3

$ for i in $(seq 6); do curl -s http://app.test/ | head -n 1 | cut -d" " -f1; done | xargs
web1 web2 web3 web1 web2 web3
```

Exactly in turn. 64 KB holds the state of many servers; the failures below are kept in the zone too, so that every worker knows a server is down. **`weight=N`** gives a server N turns to the others' one:

```console runnable
$ sudo sed -i "s/    server 10.0.80.11;/    server 10.0.80.11 weight=3;/" /etc/nginx/sites-available/app; sudo nginx -t -q && sudo systemctl reload nginx; sleep 1; for i in $(seq 10); do curl -s http://app.test/ | head -n 1 | cut -d" " -f1; done | xargs
web1 web2 web1 web3 web1 web1 web2 web1 web3 web1
```

Three of every five to web1, spread through the five rather than three in a row: nginx's round robin is *smooth*. Other methods choose a server from the request:

| In `upstream` | Chooses | For |
| --- | --- | --- |
| nothing | each server in turn, by `weight` | back ends that are all alike |
| `least_conn;` | the server with the fewest open connections, by `weight` | requests that take very different times |
| `ip_hash;` | from the client's address: the first three bytes of an IPv4 address, all of an IPv6 one | keeping a client on one back end, which holds its session |
| `hash KEY [consistent];` | from KEY, any text with variables: `$request_uri`, `$remote_addr`, `$cookie_id` | one URL on one back end, which caches it; `consistent` moves few keys when a server comes or goes |
| `random [two least_conn];` | a server at random, or the less busy of two at random | many load balancers in front of the same back ends |

```console runnable
$ sudo sed -i "s/    server 10.0.80.11 weight=3;/    server 10.0.80.11;/; s/    zone web 64k;/    zone web 64k;\n    ip_hash;/" /etc/nginx/sites-available/app; sudo nginx -t -q && sudo systemctl reload nginx; sleep 1; for ns in pc1 pc2; do printf "%s " $ns; for i in 1 2 3; do sudo ip netns exec $ns curl -s http://app.test/ | head -n 1 | cut -d" " -f1; done | xargs; done
pc1 web2 web2 web2
pc2 web2 web2 web2
```

pc1 stays on one back end, and so does pc2, on the same one: `ip_hash` reads `192.168.10`, which the two share. Every client of one /24, or behind one company's address, lands on one server. A hash of the URI:

```console runnable
$ sudo sed -i "s/    ip_hash;/    hash \$request_uri consistent;/" /etc/nginx/sites-available/app; sudo nginx -t -q && sudo systemctl reload nginx; sleep 1; for u in /a /b /c /d /e /a /b; do printf "%s " $u; curl -s http://app.test$u | head -n 1 | cut -d" " -f1; done
/a web1
/b web3
/c web2
/d web1
/e web3
/a web1
/b web3
```

The same URL, the same back end, each time. The `\$` kept the shell from expanding `$request_uri` inside the double quotes.

## When a back end fails

The hash goes again, back to round robin. web2 stops, and six requests:

```console runnable
$ sudo sed -i "/    hash \$request_uri consistent;/d" /etc/nginx/sites-available/app; sudo nginx -t -q && sudo systemctl reload nginx; sleep 1; sudo systemctl stop backend@web2

$ for i in $(seq 6); do curl -s -o /dev/null -w "%{http_code}\n" http://app.test/; done | xargs; sudo tail -n 6 /var/log/nginx/app-access.log
200 200 200 200 200 200
192.168.10.1 200 / 10.0.80.11:80 200 0.001
192.168.10.1 200 / 10.0.80.12:80, 10.0.80.13:80 502, 200 0.000, 0.001
192.168.10.1 200 / 10.0.80.13:80 200 0.001
192.168.10.1 200 / 10.0.80.11:80 200 0.000
192.168.10.1 200 / 10.0.80.13:80 200 0.001
192.168.10.1 200 / 10.0.80.11:80 200 0.001

$ sudo grep upstream /var/log/nginx/error.log | tail -n 1
2026/10/31 21:29:48 [error] 1001#1001: *189 connect() failed (111: Connection refused) while connecting to upstream, client: 192.168.10.1, server: app.test, request: "GET / HTTP/1.1", upstream: "http://10.0.80.12:80/", host: "app.test"
```

The client saw six `200`s. The log, in the `upstream` format, shows what happened: the second request went to web2, whose address refused the connection, and nginx sent it on to web3. **`$upstream_addr`**, **`$upstream_status`** and **`$upstream_response_time`** list each server tried, comma-separated: `502` is the status nginx counts for the refusal, `200` web3's answer, and `0.000, 0.001` the seconds each took. After the failure, web2 had no turn: the next four requests went to web1 and web3. The error log has the refusal, with the server's URL.

All three stop:

```console runnable
$ for b in web1 web3; do sudo systemctl stop backend@$b; done; curl -s -i http://app.test/ | head -n 1; sudo tail -n 1 /var/log/nginx/app-access.log; sudo tail -n 1 /var/log/nginx/error.log
HTTP/1.1 502 Bad Gateway
192.168.10.1 502 / 10.0.80.13:80, 10.0.80.11:80, web 502, 502, 502 0.000, 0.000, 0.000
2026/10/31 21:29:48 [error] 999#999: *200 no live upstreams while connecting to upstream, client: 192.168.10.1, server: app.test, request: "GET / HTTP/1.1", upstream: "http://web/", host: "app.test"
```

**`502 Bad Gateway`**: the proxy had no answer to pass on. nginx tried web3 and web1, both refused, and then found no server left, which it logs as the group, `web`, and the error log as **`no live upstreams`**. web2 was not even tried. They start again:

```console runnable
$ for b in web1 web2 web3; do sudo systemctl start backend@$b; done; for i in $(seq 15); do printf "%s " $(curl -s -o /dev/null -w "%{http_code}" http://app.test/); sleep 1; done; echo
502 502 502 502 502 502 502 502 502 502 502 200 200 200 200
```

A request a second, and about ten seconds of `502` from three servers that were up again. Each `server` line has two parameters it did not write: **`max_fails=1`** and **`fail_timeout=10s`**. One failed attempt within 10 seconds, and nginx leaves the server out for 10 seconds; then it tries it with one request, and that request decides. The parameters of a `server` line:

| Parameter | Default | Meaning |
| --- | --- | --- |
| `weight=N` | `1` | N turns in round robin and `least_conn` |
| `max_fails=N` | `1` | failures within `fail_timeout` that take the server out; `0` never does |
| `fail_timeout=T` | `10s` | the time the failures are counted in, and the time the server is then left out |
| `backup` | | used only while every other server is out |
| `down` | | never used, kept in the file for later |
| `max_conns=N` | `0`, no limit | open connections at most; each worker counts its own without a `zone` |

What counts as a failure is **`proxy_next_upstream`**, by default `error timeout`: a refused or broken connection, and a timeout. A `500` from a back end is an answer, passed on as it is, unless `proxy_next_upstream` lists `http_500` too.

A back end that refuses is the easy case: the refusal comes at once. A back end that **hangs** sends nothing. `systemctl kill -s STOP` stops web1's process without ending it, as a process stuck on a lock or a disk would be. The group gets a backup, and the proxy shorter timeouts than its 60-second defaults:

```console runnable
$ sudo tee /etc/nginx/sites-available/app >/dev/null <<'EOF'
> upstream web {
>     zone web 64k;
>     server 10.0.80.11;
>     server 10.0.80.12;
>     server 10.0.80.13 backup;
> }
> log_format upstream "$remote_addr $status $request_uri $upstream_addr $upstream_status $upstream_response_time";
> server {
>     listen 80;
>     server_name app.test;
>     access_log /var/log/nginx/app-access.log upstream;
>     location / {
>         proxy_pass http://web;
>         include proxy_params;
>         proxy_connect_timeout 2s;
>         proxy_read_timeout 2s;
>     }
> }
> EOF

$ sudo nginx -t -q && sudo systemctl reload nginx; sleep 1; for i in $(seq 6); do curl -s http://app.test/ | head -n 1 | cut -d" " -f1; done | xargs
web1 web2 web1 web2 web1 web2

$ sudo systemctl kill -s STOP backend@web1; for i in 1 2 3 4; do curl -s -o /dev/null -w "%{http_code} %{time_total}\n" http://app.test/; done; sudo tail -n 4 /var/log/nginx/app-access.log; sudo tail -n 1 /var/log/nginx/error.log
200 2.009819
200 0.002086
200 0.001684
200 0.001363
192.168.10.1 200 / 10.0.80.11:80, 10.0.80.12:80 504, 200 2.008, 0.002
192.168.10.1 200 / 10.0.80.12:80 200 0.001
192.168.10.1 200 / 10.0.80.12:80 200 0.001
192.168.10.1 200 / 10.0.80.12:80 200 0.000
2026/10/31 21:30:08 [error] 1132#1132: *234 upstream timed out (110: Connection timed out) while reading response header from upstream, client: 192.168.10.1, server: app.test, request: "GET / HTTP/1.1", upstream: "http://10.0.80.11:80/", host: "app.test"
```

web3, the backup, got nothing while web1 and web2 were up. Then the first request waited two seconds for web1, which nginx counts as **`504`**, and went to web2; the next three skipped web1. The error log says where nginx waited: **`while reading response header from upstream`**. The connection had worked. In web1's namespace, leaving out the `TIME-WAIT` lines the earlier requests left behind:

```console runnable
$ sudo ip netns exec web1 ss -tan | grep -v TIME-WAIT
State      Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN     1      5            0.0.0.0:80        0.0.0.0:*
CLOSE-WAIT 173    0         10.0.80.11:80      10.0.80.1:37762
```

A stopped process keeps its sockets, and the kernel answers for them: it finished nginx's handshake and put the connection in web1's queue, where the stopped process never took it. **`LISTEN 1 5`**: one connection waiting in the queue, of 5 at most, Python's default. **`CLOSE-WAIT 173`**: that connection, holding the 173 bytes of nginx's request, closed by nginx after two seconds and not yet by web1. So `proxy_connect_timeout` did not help here; `proxy_read_timeout` did:

| Directive | Default | Waits for |
| --- | --- | --- |
| `proxy_connect_timeout` | `60s` | the connection to the back end; a refusal ends it at once |
| `proxy_send_timeout` | `60s` | the back end to take more of the request, between two writes |
| `proxy_read_timeout` | `60s` | the back end's answer, between two reads; the whole answer may take longer |
| `proxy_next_upstream_tries` | `0`, no limit | servers tried for one request |
| `proxy_next_upstream_timeout` | `0`, no limit | time spent trying servers for one request |

With the defaults, a hung back end holds each request it gets for a minute before nginx tries another.

A `POST` is not tried twice. Once nginx has sent a request that is not idempotent, `POST`, `LOCK` or `PATCH`, it does not send it to a second server, as the first may have acted on it already; `proxy_next_upstream non_idempotent` would. nginx counts `fail_timeout` in whole seconds and wants more than ten of them, so after eleven web1 has its turn again, still stopped:

```console runnable
$ sleep 11; for i in 1 2 3 4; do curl -s -o /dev/null -w "%{http_code} %{time_total}\n" -d x=1 http://app.test/; done
200 0.001990
200 0.001375
504 2.004062
200 0.002726
```

The `POST` sent to web1 came back to the client as **`504 Gateway Timeout`**. Eleven seconds more, and web2 stops too:

```console runnable
$ sleep 11; sudo systemctl kill -s STOP backend@web2; curl -s -o /dev/null -w "%{http_code} %{time_total}\n" http://app.test/; sudo tail -n 1 /var/log/nginx/app-access.log
200 4.009640
192.168.10.1 200 / 10.0.80.12:80, 10.0.80.11:80, 10.0.80.13:80 504, 504, 200 2.001, 2.003, 0.004

$ sudo systemctl kill -s CONT backend@web1 backend@web2; sleep 11
```

Two timeouts of two seconds, then the backup, web3, answered: four seconds for a `200`. **`kill -s CONT`** lets the two run again, and eleven seconds later nginx tries them again.

## Keeping connections to the back ends

Each request through nginx opened a connection to a back end and closed it, the `Connection: close` of the first request. For many small requests, the handshakes add up. **`keepalive N`** in the `upstream` keeps up to N idle connections per worker, and they need HTTP/1.1 and no `Connection: close`:

```console runnable
$ sudo tee /etc/nginx/sites-available/app >/dev/null <<'EOF'
> upstream web {
>     zone web 64k;
>     server 10.0.80.11;
>     server 10.0.80.12;
>     server 10.0.80.13;
>     keepalive 8;
> }
> server {
>     listen 80;
>     server_name app.test;
>     location / {
>         proxy_pass http://web;
>         include proxy_params;
>         proxy_http_version 1.1;
>         proxy_set_header Connection "";
>     }
> }
> EOF

$ sudo nginx -t -q && sudo systemctl reload nginx; sleep 1; curl -s http://app.test/ | grep -i -E "got|connection"; sudo ip netns exec web1 ss -tn
web1 got GET / HTTP/1.1 from 10.0.80.1
State Recv-Q Send-Q Local Address:Port Peer Address:Port
ESTAB 0      0         10.0.80.11:80      10.0.80.1:42862
```

web1 got **`HTTP/1.1`** and no `Connection` field, and the connection is still open after the answer: the next request from the same worker uses it. **`proxy_set_header Connection "";`** takes away the `close` nginx would send; the empty value leaves the field out.

## The client's address, behind a proxy

A back end that is itself nginx can take the client's address back from the field. The **realip** module replaces `$remote_addr` with an address from a field, when the request comes from an address you trust. A server on `127.0.0.1:8081` that shows what it sees, behind a site of its own on port 80:

```console runnable
$ sudo tee /etc/nginx/sites-available/whoami >/dev/null <<'EOF'
> server {
>     listen 127.0.0.1:8081;
>     set_real_ip_from 127.0.0.1;
>     real_ip_header X-Forwarded-For;
>     location / {
>         return 200 "remote_addr=$remote_addr realip_remote_addr=$realip_remote_addr xff=$http_x_forwarded_for\n";
>     }
> }
> server {
>     listen 80;
>     server_name who.test;
>     location / {
>         proxy_pass http://127.0.0.1:8081;
>         include proxy_params;
>     }
> }
> EOF

$ sudo ln -s /etc/nginx/sites-available/whoami /etc/nginx/sites-enabled/; sudo nginx -t -q && sudo systemctl reload nginx; sleep 1; sudo ip netns exec pc1 curl -s -H "Host: who.test" http://192.168.10.1/; sudo ip netns exec pc1 curl -s -H "Host: who.test" -H "X-Forwarded-For: 6.6.6.6" http://192.168.10.1/; curl -s -H "X-Forwarded-For: 6.6.6.6" http://127.0.0.1:8081/
remote_addr=192.168.10.11 realip_remote_addr=127.0.0.1 xff=192.168.10.11
remote_addr=192.168.10.11 realip_remote_addr=127.0.0.1 xff=6.6.6.6, 192.168.10.11
remote_addr=6.6.6.6 realip_remote_addr=127.0.0.1 xff=6.6.6.6
```

- **`set_real_ip_from 127.0.0.1;`**: only a request whose connection comes from this address, or network, may change the client's address. Here that is the proxy in front.
- **`real_ip_header X-Forwarded-For;`**: the field to take it from; the last address in it, the one the proxy added.
- **`$remote_addr`** is then pc1's address, in the logs, in `allow` and `deny`, and in `limit_req`; **`$realip_remote_addr`** keeps the address of the connection.

The made-up `6.6.6.6` from pc1 did not work, as the proxy put pc1's real address after it. The third request did: it came from `127.0.0.1` with no proxy in the way, and the lab machine itself is trusted. `set_real_ip_from` should name only your proxies, and the server behind them should take connections from nothing else. With several proxies of your own in a row, each listed in `set_real_ip_from`, **`real_ip_recursive on;`** skips the trusted addresses from the right and takes the first that is not.

A proxy that passes TCP on without reading HTTP, as HAProxy does in `mode tcp` for TLS it does not end, has no field to add the address to. The **PROXY protocol** puts a line with the client's address in front of the connection's first bytes instead: `send-proxy` on HAProxy's `server` line, `listen 80 proxy_protocol;` and `$proxy_protocol_addr` in nginx. Both ends must agree, as a server that does not expect the line reads it as a broken request.

## HAProxy

**HAProxy** is a load balancer and nothing else: no files, no sites, no cache, with more ways to check, balance and count than nginx's free build has. The *linux-services* add-on installed it, stopped:

```console runnable
$ haproxy -v | head -n 1; systemctl is-active haproxy; systemctl is-enabled haproxy
HAProxy version 3.2.9-1ubuntu2.2 2026/06/19 - https://haproxy.org/
inactive
disabled

$ grep -v -E "^\s*(#|$)" /etc/haproxy/haproxy.cfg
global
	log /dev/log	local0
	log /dev/log	local1 notice
	chroot /var/lib/haproxy
	stats socket /run/haproxy/admin.sock mode 660 level admin
	stats timeout 30s
	user haproxy
	group haproxy
	daemon
	ca-base /etc/ssl/certs
	crt-base /etc/ssl/private
        ssl-default-bind-ciphers ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-CHACHA20-POLY1305:DHE-RSA-AES128-GCM-SHA256:DHE-RSA-AES256-GCM-SHA384
        ssl-default-bind-ciphersuites TLS_AES_128_GCM_SHA256:TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256
        ssl-default-bind-options ssl-min-ver TLSv1.2 no-tls-tickets
defaults
	log	global
	mode	http
	option	httplog
	option	dontlognull
        timeout connect 5000
        timeout client  50000
        timeout server  50000
	errorfile 400 /etc/haproxy/errors/400.http
	errorfile 403 /etc/haproxy/errors/403.http
	errorfile 408 /etc/haproxy/errors/408.http
	errorfile 500 /etc/haproxy/errors/500.http
	errorfile 502 /etc/haproxy/errors/502.http
	errorfile 503 /etc/haproxy/errors/503.http
	errorfile 504 /etc/haproxy/errors/504.http
```

The file is in sections, each a keyword at the start of a line and the lines under it, indented by habit:

| Section | Holds |
| --- | --- |
| `global` | the process: `log` targets, `chroot`, the `user` and `group` it runs as, the `stats socket` of the runtime API, TLS defaults |
| `defaults` | settings every later `frontend`, `backend` and `listen` starts from |
| `frontend NAME` | where clients connect, `bind`, and which backend gets their requests |
| `backend NAME` | a group of `server`s, how to balance them and how to check them |
| `listen NAME` | a frontend and a backend in one, for something small |

The two `log` lines send to the syslog socket `/dev/log`, every message with the facility `local0` and those of level `notice` and up with `local1` too. HAProxy chroots to `/var/lib/haproxy`, so that a flaw in it reaches no other files, and runs as `haproxy`. **`mode http`** makes it read HTTP, rather than pass bytes on in `mode tcp`; **`option httplog`** logs each request in full; **`option dontlognull`** leaves out connections that sent nothing. The timeouts are in milliseconds: five seconds to connect to a server, fifty seconds of silence from a client or a server. The `errorfile`s are the pages HAProxy sends when it answers itself. A frontend and a backend, at the end of the file:

```console runnable
$ sudo tee -a /etc/haproxy/haproxy.cfg >/dev/null <<'EOF'
>
> frontend app
>     bind :8000
>     default_backend web
>
> backend web
>     balance roundrobin
>     option httpchk GET /health
>     option forwardfor
>     server web1 10.0.80.11:80 check inter 1s fall 2 rise 2
>     server web2 10.0.80.12:80 check inter 1s fall 2 rise 2
>     server web3 10.0.80.13:80 check inter 1s fall 2 rise 2
> EOF

$ sudo haproxy -c -f /etc/haproxy/haproxy.cfg; echo "exit $?"; sudo haproxy -c -V -f /etc/haproxy/haproxy.cfg
exit 0
Configuration file is valid
```

- **`bind :8000`**: port 8000 of every IPv4 address; `bind :::8000 v4v6` would take IPv6 too.
- **`balance roundrobin`**: in turn, by weight; `leastconn`, `source`, `uri` and `hdr(NAME)` choose as nginx's methods do.
- **`option httpchk GET /health`**: each check is an HTTP request, and a `2xx` or `3xx` answer passes; without it, a check is a TCP connection alone.
- **`option forwardfor`**: add an `X-Forwarded-For` with the client's address.
- **`server NAME ADDRESS:PORT`**, then **`check`**: check this server, **`inter 1s`** every second, **`fall 2`** down after two failed checks, **`rise 2`** up after two that pass. Without `check`, HAProxy thinks a server is always up.

**`haproxy -c`** checks the file and prints nothing when it is right, its exit status alone saying so; **`-V`** adds `Configuration file is valid`. It starts:

```console runnable
$ sudo systemctl start haproxy; sleep 2; ps -o user,pid,ppid,nlwp,args -C haproxy
USER         PID    PPID NLWP COMMAND
root        1303       1    1 /usr/sbin/haproxy -Ws -f /etc/haproxy/haproxy.cfg -p /run/haproxy.pid -S /run/haproxy-master.sock
haproxy     1305    1303    4 /usr/sbin/haproxy -Ws -f /etc/haproxy/haproxy.cfg -p /run/haproxy.pid -S /run/haproxy-master.sock
```

A **master**, as root, and one **worker**, as `haproxy`, with four threads, one per CPU. **`-Ws`** is master-worker mode with systemd's readiness notice; a reload makes the master start a new worker and the old one finish its connections. **`-S /run/haproxy-master.sock`** is the master's own socket. Six requests, and one more to see the fields:

```console runnable
$ for i in $(seq 6); do curl -s http://127.0.0.1:8000/ | head -n 1 | cut -d" " -f1; done | xargs; curl -s http://127.0.0.1:8000/x | grep -E "^web|forwarded"
web1 web2 web3 web1 web2 web3
web1 got GET /x HTTP/1.1 from 10.0.80.1
x-forwarded-for: 127.0.0.1
```

One process, its threads sharing one turn: exactly in turn. web1 got curl's HTTP/1.1 as it was, and **`x-forwarded-for`** with the client's address, `127.0.0.1`, in lower case: HAProxy writes every field name in lower case, which HTTP allows, as the names are not case-sensitive.

## HAProxy's log and statistics

The requests are in the journal, one line each:

```console runnable
$ sudo journalctl -u haproxy -o cat | tail -n 1
127.0.0.1:58848 [31/Oct/2026:21:30:53.651] app web/web1 0/0/0/0/0 200 255 - - ---- 1/1/0/0/0 0/0 "GET /x HTTP/1.1"
```

| Field | Here | Meaning |
| --- | --- | --- |
| client | `127.0.0.1:58848` | address and port |
| accept date | `[31/Oct/2026:21:30:53.651]` | when the connection came, to the millisecond |
| frontend | `app` | |
| backend/server | `web/web1` | `<NOSRV>` when no server got it |
| timers | `0/0/0/0/0` | milliseconds: to receive the request, in the queue, to connect to the server, for the server's answer to start, and in all; `-1` for a step never reached |
| status | `200` | |
| bytes | `255` | sent to the client, head and body |
| cookies | `- -` | captured request and response cookies, none |
| termination state | `----` | how the session ended; `----` is normally, and the first two letters say who ended it and when otherwise |
| connections | `1/1/0/0/0` | open in the process, in the frontend, in the backend, on the server, and the retries |
| queues | `0/0` | requests waiting for the server, and for the backend |
| request | `"GET /x HTTP/1.1"` | the request line |

Here they reach the journal through `/dev/log`. On a server where rsyslog runs, Ubuntu's `/etc/rsyslog.d/49-haproxy.conf` also gives HAProxy a socket inside its chroot, `/var/lib/haproxy/dev/log`, and writes the lines to `/var/log/haproxy.log`. The **runtime API**, on the `stats socket` of `global`, reads and changes the running process; **`socat`** is the client, with `stdio` for its other end:

```console runnable
$ echo "show stat" | sudo socat stdio /run/haproxy/admin.sock | cut -d, -f1,2,5,8,18,19,37 | column -s, -t
# pxname  svname    scur  stot  status  weight  check_status
app       FRONTEND  0     7     OPEN
web       web1      0     3     UP      1       L7OK
web       web2      0     2     UP      1       L7OK
web       web3      0     2     UP      1       L7OK
web       BACKEND   0     7     UP      3
```

**`show stat`** prints a CSV line for each frontend, server and backend, the first line naming its many columns; `cut` keeps seven of them: the proxy and server, **`scur`** sessions open now, **`stot`** sessions in all, **`status`**, **`weight`** and **`check_status`**. **`L7OK`** is a check that got an HTTP answer it liked; **`L4OK`** a TCP connection that worked, with no `httpchk`; **`L4CON`** a connection that failed. The checks are requests too:

```console runnable
$ sudo journalctl -u backend@web1 -o cat | grep health | tail -n 2
10.0.80.1 - - [31/Oct/2026 21:30:52] "GET /health HTTP/1.0" 200 -
10.0.80.1 - - [31/Oct/2026 21:30:53] "GET /health HTTP/1.0" 200 -
```

One a second, each server, for as long as HAProxy runs. web2 stops, and six requests at once:

```console runnable
$ sudo systemctl stop backend@web2; for i in $(seq 6); do curl -s -o /dev/null -w "%{http_code} %{time_total}\n" http://127.0.0.1:8000/; done
503 3.010871
200 0.001472
200 0.001514
200 0.001175
200 0.001087
200 0.004553

$ sudo journalctl -u haproxy -o cat | grep -e " 503 " -e "is DOWN"
[WARNING]  (1305) : Server web/web2 is DOWN, reason: Layer4 connection problem, info: "Connection refused", check duration: 0ms. 2 active and 0 backup servers left. 0 sessions active, 0 requeued, 0 remaining in queue.
Server web/web2 is DOWN, reason: Layer4 connection problem, info: "Connection refused", check duration: 0ms. 2 active and 0 backup servers left. 0 sessions active, 0 requeued, 0 remaining in queue.
Server web/web2 is DOWN, reason: Layer4 connection problem, info: "Connection refused", check duration: 0ms. 2 active and 0 backup servers left. 0 sessions active, 0 requeued, 0 remaining in queue.
127.0.0.1:58858 [31/Oct/2026:21:30:53.677] app web/web2 0/0/-1/-1/3010 503 216 - - SC-- 1/1/0/0/3 0/0 "GET / HTTP/1.1"
```

The requests came before two checks had failed, so web2 still had its turn, and its request waited three seconds for a **`503 Service Unavailable`**. A request's line is written when it ends, so the checks' DOWN can come before it. Its log line says why: no time to connect or to answer, **`-1/-1`**; termination state **`SC`**, the **S**erver side ended it, at the **C**onnection step; and **`3`** retries. HAProxy tries the same server again after a refused connection, three times by default, a second apart, and then gives up. Then web2 was **DOWN**, for a **Layer4** reason, the connection, and the rest went to web1 and web3. The DOWN message is there three times: once from HAProxy's standard error, which systemd keeps, and once for each `log` line, `local0` and `local1`, as it is of level `notice` and up.

**`option redispatch`** lets a retry go to another server, by default the last, and **`retries`** sets how many. In the backend, after `balance`:

```console runnable
$ sudo sed -i "s/^    balance roundrobin$/    balance roundrobin\n    retries 2\n    option redispatch/" /etc/haproxy/haproxy.cfg; sudo systemctl start backend@web2; sudo haproxy -c -f /etc/haproxy/haproxy.cfg && sudo systemctl reload haproxy

$ sleep 3; sudo systemctl stop backend@web2; for i in $(seq 6); do curl -s -o /dev/null -w "%{http_code} %{time_total}\n" http://127.0.0.1:8000/; done; sudo journalctl -u haproxy -o cat | grep "/+1" | tail -n 1
200 0.000942
200 0.000701
200 0.000515
200 0.000481
200 0.000375
200 0.000338
127.0.0.1:36016 [31/Oct/2026:21:31:00.874] app web/web3 0/0/0/0/0 200 254 - - ---- 1/1/0/0/+1 0/0 "GET / HTTP/1.1"
```

**`systemctl reload haproxy`** runs `haproxy -c` first, then has the master start a new worker. The request web2 refused went to web3 at once: a `200`, with no wait, and **`+1`**, one retry, the **`+`** saying it went to another server. With `option redispatch`, round robin and more than one server up, HAProxy does not wait the second or try web2 again: any server will do, so the first retry goes to another one. With every server down:

```console runnable
$ sudo systemctl stop backend@web1 backend@web3; sleep 3; curl -s -i http://127.0.0.1:8000/; sudo journalctl -u haproxy -o cat | tail -n 2
HTTP/1.0 503 Service Unavailable
cache-control: no-cache
content-type: text/html

<html><body><h1>503 Service Unavailable</h1>
No server is available to handle this request.
</body></html>

backend web has no server available!
127.0.0.1:36024 [31/Oct/2026:21:31:03.897] app web/<NOSRV> 0/-1/-1/-1/0 503 216 - - SC-- 1/1/0/0/0 0/0 "GET / HTTP/1.1"
```

The page is `/etc/haproxy/errors/503.http`, sent as it is in the file, HTTP/1.0 head included. **`backend web has no server available!`** is an alert of its own, and the request's line has **`web/<NOSRV>`**: no server to send it to, so no connection, `-1`, and no retries. The runtime API also changes servers, for as long as the process runs; a restart reads the file again:

```console runnable
$ sudo systemctl start backend@web1 backend@web2 backend@web3; sleep 3; echo "disable server web/web3" | sudo socat stdio /run/haproxy/admin.sock >/dev/null; for i in $(seq 4); do curl -s http://127.0.0.1:8000/ | head -n 1 | cut -d" " -f1; done | xargs; echo "show stat" | sudo socat stdio /run/haproxy/admin.sock | cut -d, -f2,18 | grep web
web2 web1 web2 web1
web1,UP
web2,UP
web3,MAINT

$ echo "enable server web/web3" | sudo socat stdio /run/haproxy/admin.sock >/dev/null; echo "show servers state web" | sudo socat stdio /run/haproxy/admin.sock | grep "^[0-9]* web " | cut -d" " -f4,5,6
web1 10.0.80.11 2
web2 10.0.80.12 2
web3 10.0.80.13 2
```

`disable` and `enable` answer with an empty line, which `>/dev/null` hides. **`show servers state`** prints a line of numbers for each server, after a line naming its columns; `cut` keeps the server's name, its address, and **`srv_op_state`**, `2` for running.

| Command | Does |
| --- | --- |
| `show stat`, `show info` | the counters of each proxy and server; the process's version, threads, uptime and totals |
| `show servers state [BACKEND]` | each server's state in numbers: `srv_op_state` `2` running, `0` stopped |
| `disable server B/S`, `enable server B/S` | **`MAINT`**: no requests and no checks; and back |
| `set server B/S state drain` | no new clients, but those it has stay; for a server about to go |
| `set server B/S weight N` | its share |
| `help` | every command this level of socket allows |

A page of the same counters, in a `listen` section of its own:

```console runnable
$ printf "%s\n" "" "listen stats" "    bind 127.0.0.1:8404" "    stats enable" "    stats uri /stats" | sudo tee -a /etc/haproxy/haproxy.cfg >/dev/null; sudo systemctl reload haproxy; sleep 1; curl -s "http://127.0.0.1:8404/stats;csv" | cut -d, -f1,2,18
# pxname,svname,status
app,FRONTEND,OPEN
web,web1,UP
web,web2,UP
web,web3,UP
web,BACKEND,UP
stats,FRONTEND,OPEN
stats,BACKEND,UP
```

`/stats` is an HTML page with a row for each server, for a browser; **`;csv`** gives the CSV of `show stat`. On `127.0.0.1` it is the lab machine's alone; on a public address it would want `stats auth USER:PASSWORD`.

## nginx in front of HAProxy

The figure's chain: nginx takes `app.test` on port 80, and HAProxy balances behind it:

```console runnable
$ sudo tee /etc/nginx/sites-available/app >/dev/null <<'EOF'
> server {
>     listen 80;
>     server_name app.test;
>     location / {
>         proxy_pass http://127.0.0.1:8000;
>         include proxy_params;
>     }
> }
> EOF

$ sudo nginx -t -q && sudo systemctl reload nginx; sleep 1; sudo ip netns exec pc1 curl -s http://app.test/chain; sudo journalctl -u haproxy -o cat | tail -n 1
web1 got GET /chain HTTP/1.0 from 10.0.80.1
host: app.test
x-real-ip: 192.168.10.11
x-forwarded-for: 192.168.10.11
x-forwarded-proto: http
user-agent: curl/8.18.0
accept: */*
x-forwarded-for: 127.0.0.1
connection: keep-alive
127.0.0.1:39570 [31/Oct/2026:21:31:10.160] app web/web1 0/0/0/1/1 200 356 - - ---- 1/1/0/0/0 0/0 "GET /chain HTTP/1.0"
```

The server got nginx's fields, in HAProxy's lower case, and two **`x-forwarded-for`**: nginx's, with pc1's address, and HAProxy's, with nginx's. HAProxy adds a field rather than adding to the one there; HTTP reads two fields of one name as one list, `192.168.10.11, 127.0.0.1`, pc1 first. HAProxy kept nginx's HTTP/1.0 and replaced its `Connection: close` with **`keep-alive`**, as it keeps its connections to the servers open. HAProxy's own log has nginx as its client, `127.0.0.1`. `option forwardfor if-none` would add nothing when the field is there already, which suits a HAProxy that only nginx reaches.

## Cleaning up

```console runnable
$ sudo systemctl stop haproxy nginx
```

```mistakes
- **A location and its `proxy_pass` URI that disagree on the last slash.** `location /old` with `proxy_pass http://10.0.80.11/;` sends `/old/users` as `//users`, and `/oldies` as `/ies`. End both in `/`, or give neither a URI.
- **`proxy_pass` without `proxy_params`.** The back end gets `Host: 10.0.80.11` and the proxy's address alone, writes links to the wrong name and logs one client for all. `include proxy_params;`, or the `proxy_set_header` lines in it.
- **Trusting the first address of `X-Forwarded-For`.** The client writes it, as pc1 wrote `6.6.6.6`. Only the addresses your own proxies added, on the right, are true; `set_real_ip_from` names those proxies and nothing else.
- **An `upstream` without `zone`.** Each worker keeps its own turn and its own count of failures: weights come out uneven, and a dead server is found out once per worker.
- **Expecting a back end to get requests the moment it is back.** After a failure, nginx leaves a server out for `fail_timeout`, 10 seconds by default, and answers `502` all that time if every server failed.
- **The 60-second proxy timeouts against a hung back end.** A stopped process's kernel still completes the handshake, so only `proxy_read_timeout` ends the wait; with the default, each request it gets waits a minute before nginx tries another.
- **HAProxy `server` lines without `check`.** HAProxy never learns that a server is down: each request it sends there costs three retries, three seconds and a `503`. Add `check`, and `option redispatch`.
- **`proxy_pass http://localhost:8000` when HAProxy listens on IPv4 alone.** `localhost` is `127.0.0.1` and `::1`; nginx tries both in turn, and the error log fills with `connect() failed` for `[::1]:8000`. Write `127.0.0.1`.
```

```quiz
id: proxy-pass-uri
question: "`location /api/ { proxy_pass http://web/v2/; }`. A client asks for `/api/users?id=7`. What does the back end get?"
options:
  - text: "`/v2/users?id=7`"
    correct: true
  - "`/v2/api/users?id=7`"
  - "`/api/users?id=7`"
  - "`/v2/users`, without the query"
explain: "A URI in `proxy_pass` replaces the part the location matched, `/api/`, with `/v2/`; the rest of the path and the query follow. Without a URI, the back end would get `/api/users?id=7` as sent."
```

```quiz
id: proxy-default-fields
question: "A location has `proxy_pass http://10.0.80.11;` and nothing else. pc1, `192.168.10.11`, asks for `http://app.test/`. What does the back end get?"
options:
  - text: "`Host: 10.0.80.11`, in HTTP/1.0, with `Connection: close`, from the proxy's address"
    correct: true
  - "`Host: app.test`, in HTTP/1.1, from `192.168.10.11`"
  - "`Host: app.test` and `X-Forwarded-For: 192.168.10.11`, from the proxy's address"
  - "The request exactly as pc1 sent it"
explain: "nginx opens its own connection and writes its own request: `Host` is `$proxy_host`, the version 1.0 and the connection closed after it. The client's name and address reach the back end only through `proxy_set_header`, which `proxy_params` sets."
```

```quiz
id: proxy-xff-trust
question: "A back end behind one nginx, with `proxy_params`, gets `X-Forwarded-For: 6.6.6.6, 192.168.10.11`. Which address is the client's?"
options:
  - text: "`192.168.10.11`, the one nginx added"
    correct: true
  - "`6.6.6.6`, the first, as the first client is always first"
  - "Both: the client came through a proxy at `6.6.6.6`"
  - "Neither: the back end can only trust the connection's address"
explain: "nginx adds the address of its own client to whatever the client sent. The client wrote `6.6.6.6`, and anything left of the addresses your own proxies added is the client's word alone."
```

```quiz
id: proxy-zone
question: "An `upstream` of three equal servers, nginx with four workers. Nine requests give `5 web1 2 web2 2 web3`. Why?"
options:
  - text: "Each worker keeps its own turn, as the group has no `zone`"
    correct: true
  - "Round robin sends to the fastest server more often"
  - "web2 and web3 failed some requests"
  - "nginx counts the first server twice"
explain: "Without `zone`, each worker has its own copy of the group's state, and each worker's first request goes to web1. `zone web 64k;` puts the state in shared memory, and the nine come out three each."
```

```quiz
id: proxy-ip-hash
question: "With `ip_hash;`, pc1 at `192.168.10.11` and pc2 at `192.168.10.12` always reach the same back end. Why?"
options:
  - text: "`ip_hash` uses only the first three bytes of an IPv4 address, which the two share"
    correct: true
  - "`ip_hash` sends every client to the first server"
  - "The two clients share one connection to nginx"
  - "nginx sees the namespaces' common gateway, not their addresses"
explain: "`ip_hash` hashes `192.168.10`, so a whole /24 lands on one server. `hash $remote_addr;` uses the whole address."
```

```quiz
id: proxy-fail-timeout
question: "Every back end of a group stopped, and started again. nginx answers `502` for about ten more seconds. Why?"
options:
  - text: "Each failed server is left out for `fail_timeout`, 10 seconds by default"
    correct: true
  - "nginx checks each back end every ten seconds"
  - "The back ends take ten seconds to start"
  - "nginx keeps the `502` in a cache"
explain: "With the defaults, `max_fails=1` and `fail_timeout=10s`, one failure leaves a server out for ten seconds. nginx's free build has no health checks of its own: it learns from the requests it sends."
```

```quiz
id: proxy-hung-backend
question: "A back end's process is stopped with SIGSTOP. What does nginx get when it sends a request there?"
options:
  - text: "A connection that works, and no answer, until `proxy_read_timeout`"
    correct: true
  - "A refused connection, at once"
  - "A timeout on connecting, after `proxy_connect_timeout`"
  - "A `503` from the kernel"
explain: "The kernel completes the handshake for the listening socket and queues the connection, whether the process runs or not. nginx waits for the answer, 60 seconds by default, counts a `504`, and tries the next server if the request may be sent twice."
```

```quiz
id: proxy-haproxy-503
question: "HAProxy has `check` on its servers but no `option redispatch`. A server dies, and a request is sent to it before its checks fail. What does the client get?"
options:
  - text: "A `503`, after three retries to the same server, about three seconds"
    correct: true
  - "A `200` from another server, at once"
  - "A `502` at once"
  - "Nothing until the checks mark the server down"
explain: "HAProxy retries the server it chose, `retries 3` by default, a second apart, and then answers `503` with the termination state `SC`. `option redispatch` lets a retry go to another server, with round robin the first, at once."
```

```task
id: proxy-weights
title: Three of every five
goal: |
  In the lab machine, nginx runs with Ubuntu's default site, web-lab's back ends answer at `10.0.80.11`, `.12` and `.13`, and `/etc/hosts` points `app.test` at `192.168.10.1`. Serve `app.test` on port 80 from the three back ends: web1 gets three requests of every five and web2 and web3 one each, counted for all of nginx's workers together, and each back end gets the client's address in `X-Forwarded-For`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; grep -q app.test /etc/hosts || echo "192.168.10.1 app.test" >> /etc/hosts; systemctl start nginx'
hints:
  - '`upstream web { zone web 64k; server 10.0.80.11 weight=3; server 10.0.80.12; server 10.0.80.13; }`, in the site''s file, outside `server`.'
  - 'Without `zone`, each of the four workers keeps its own turn, and ten requests come out uneven.'
  - '`location / { proxy_pass http://web; include proxy_params; }` in a `server` with `server_name app.test;`, then `sudo nginx -t && sudo systemctl reload nginx`.'
checks:
  - name: pc1 reaches a back end through app.test, with its address in X-Forwarded-For
    run: |
      lab run 'for i in $(seq 20); do a=$(ip netns exec pc1 curl -s -m 1 http://app.test/ | grep -i "^x-forwarded-for:" | tr A-Z a-z); [ -n "$a" ] && break; sleep 0.5; done; echo "$a"'
    expect: "x-forwarded-for: 192.168.10.11"
  - name: the group keeps its state in a zone, shared by the workers
    run: |
      lab run 'nginx -T 2>/dev/null | grep -o -E "^\s*zone\s" | head -n 1 | xargs'
    expect: zone
  - name: ten requests give web1 six and web2 and web3 two each
    run: |
      lab run 'for i in $(seq 10); do curl -s -m 2 http://app.test/ | head -n 1 | cut -d" " -f1; done | sort | uniq -c | xargs'
    expect: "6 web1 2 web2 2 web3"
solution: |
  lab run 'printf "%s\n" "upstream web {" "    zone web 64k;" "    server 10.0.80.11 weight=3;" "    server 10.0.80.12;" "    server 10.0.80.13;" "}" "server {" "    listen 80;" "    server_name app.test;" "    location / {" "        proxy_pass http://web;" "        include proxy_params;" "    }" "}" > /etc/nginx/sites-available/app; ln -sf /etc/nginx/sites-available/app /etc/nginx/sites-enabled/app; nginx -t -q && systemctl reload nginx'
```

```task
id: haproxy-health
title: A server that is down gets nothing
goal: |
  In the lab machine, web-lab's back ends answer at `10.0.80.11` and `.13`; web2, at `.12`, is down. HAProxy has Ubuntu's own `/etc/haproxy/haproxy.cfg` and is stopped. Make HAProxy listen on port 8000 and balance the three, round robin, as servers named `web1`, `web2` and `web3`, checking each with `GET /health` every second, so that requests go to web1 and web3 alone. Leave HAProxy running.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; systemctl stop backend@web2'
hints:
  - 'Add a `frontend` with `bind :8000` and `default_backend web`, and a `backend web` with `balance roundrobin` and `option httpchk GET /health`, to the end of `/etc/haproxy/haproxy.cfg`, with `sudo tee -a`.'
  - '`server web1 10.0.80.11:80 check inter 1s`, and the same for web2 and web3: without `check`, HAProxy never learns that web2 is down.'
  - '`sudo haproxy -c -V -f /etc/haproxy/haproxy.cfg`, then `sudo systemctl start haproxy`; `echo "show stat" | sudo socat stdio /run/haproxy/admin.sock` shows each server''s state.'
checks:
  - name: HAProxy has web2 DOWN, and web1 and web3 UP
    run: |
      lab run 'for i in $(seq 30); do s=$(echo "show stat" | socat stdio /run/haproxy/admin.sock 2>/dev/null | cut -d, -f2,18 | grep "^web[123]," | xargs); [ "$s" = "web1,UP web2,DOWN web3,UP" ] && break; sleep 0.5; done; echo "$s"'
    expect: "web1,UP web2,DOWN web3,UP"
  - name: six requests on port 8000 reach web1 and web3, three each
    run: |
      lab run 'for i in $(seq 6); do curl -s -m 5 http://127.0.0.1:8000/ | head -n 1 | cut -d" " -f1; done | sort | uniq -c | xargs'
    expect: "3 web1 3 web3"
  - name: the checks ask the back ends for /health
    run: |
      lab run 'journalctl -u backend@web1 -o cat | grep -q "\"GET /health HTTP" && echo "web1 got GET /health"'
    expect: web1 got GET /health
solution: |
  lab run 'printf "%s\n" "" "frontend app" "    bind :8000" "    default_backend web" "" "backend web" "    balance roundrobin" "    option httpchk GET /health" "    server web1 10.0.80.11:80 check inter 1s" "    server web2 10.0.80.12:80 check inter 1s" "    server web3 10.0.80.13:80 check inter 1s" >> /etc/haproxy/haproxy.cfg; haproxy -c -q -f /etc/haproxy/haproxy.cfg && systemctl start haproxy'
```

```task
id: proxy-chain
title: Two proxies and the client's address
goal: |
  In the lab machine, HAProxy listens on port 8000 and balances web-lab's three back ends, with `option forwardfor`; nginx runs with Ubuntu's default site; `/etc/hosts` points `app.test` at `192.168.10.1`. Make nginx answer `app.test` on port 80 by passing each request to HAProxy, so that a back end gets `app.test` in `Host` and two `X-Forwarded-For` fields: the client's address, from nginx, then nginx's, from HAProxy.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; grep -q app.test /etc/hosts || echo "192.168.10.1 app.test" >> /etc/hosts; printf "%s\n" "" "frontend app" "    bind :8000" "    default_backend web" "" "backend web" "    balance roundrobin" "    option httpchk GET /health" "    option forwardfor" "    server web1 10.0.80.11:80 check inter 1s" "    server web2 10.0.80.12:80 check inter 1s" "    server web3 10.0.80.13:80 check inter 1s" >> /etc/haproxy/haproxy.cfg; systemctl start haproxy nginx'
hints:
  - '`location / { proxy_pass http://127.0.0.1:8000; include proxy_params; }` in a `server` with `server_name app.test;`.'
  - '`proxy_params` sets `Host` to the name the client asked for, and starts `X-Forwarded-For` with the client''s address; HAProxy''s `option forwardfor` adds a field of its own.'
  - 'Write `127.0.0.1`, not `localhost`: HAProxy listens on IPv4 alone, and nginx would try `::1` as well.'
checks:
  - name: pc1 reaches a back end through app.test
    run: |
      lab run 'for i in $(seq 20); do a=$(ip netns exec pc1 curl -s -m 1 http://app.test/ | head -n 1 | cut -d" " -f2-4); [ "$a" = "got GET /" ] && break; sleep 0.5; done; echo "$a"'
    expect: got GET /
  - name: the back end gets app.test in Host
    run: |
      lab run 'ip netns exec pc1 curl -s -m 2 http://app.test/ | grep -i "^host:" | tr A-Z a-z'
    expect: "host: app.test"
  - name: the back end gets pc1's address from nginx, then nginx's from HAProxy
    run: |
      lab run 'ip netns exec pc1 curl -s -m 2 http://app.test/ | grep -i "^x-forwarded-for:" | tr A-Z a-z | xargs'
    expect: "x-forwarded-for: 192.168.10.11 x-forwarded-for: 127.0.0.1"
solution: |
  lab run 'printf "%s\n" "server {" "    listen 80;" "    server_name app.test;" "    location / {" "        proxy_pass http://127.0.0.1:8000;" "        include proxy_params;" "    }" "}" > /etc/nginx/sites-available/app; ln -sf /etc/nginx/sites-available/app /etc/nginx/sites-enabled/app; nginx -t -q && systemctl reload nginx'
```
