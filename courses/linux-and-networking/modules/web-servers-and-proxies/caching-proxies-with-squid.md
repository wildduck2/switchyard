---
id: caching-proxies-with-squid
title: "Caching proxies with Squid"
summary: "Squid as a forward proxy: what a client sends it and what it adds on the way, its access log, and Ubuntu's `squid.conf`; `acl` and `http_access` rules, read in order, in `conf.d`, checked with `squid -k parse` before a reload; pointing clients at it with `curl -x`, `http_proxy`, `/etc/environment` and apt; what it caches and for how long, `refresh_pattern`, `Cache-Status` and the result codes; a cache on disk with `cache_dir`; ACLs by domain, by method and combined; HTTPS through `CONNECT`; and users with `basic_ncsa_auth`, `htpasswd` and `407`."
minutes: 55
objectives:
  - Start Squid, send requests through it with `curl -x`, and read what it adds to a request and what its access log says about each one
  - Write `acl` and `http_access` rules in `/etc/squid/conf.d`, in the right order, check them with `squid -k parse` and reload Squid
  - Point clients at a proxy with `http_proxy`, `no_proxy`, `/etc/environment` and apt's `Acquire::http::Proxy`
  - Say why Squid served an answer from its cache or not, with `refresh_pattern`, `Cache-Status` and the result codes, and give it a cache on disk with `cache_dir`
  - Restrict Squid by domain, method and address, let HTTPS through with `CONNECT`, and require a user name and password with `basic_ncsa_auth`
sources:
  - title: "Squid configuration directive http_access"
    url: https://www.squid-cache.org/Doc/config/http_access/
  - title: "Squid configuration directive acl"
    url: https://www.squid-cache.org/Doc/config/acl/
  - title: "Squid configuration directive refresh_pattern"
    url: https://www.squid-cache.org/Doc/config/refresh_pattern/
  - title: "Squid configuration directive cache_dir"
    url: https://www.squid-cache.org/Doc/config/cache_dir/
  - title: "Squid configuration directive auth_param"
    url: https://www.squid-cache.org/Doc/config/auth_param/
  - title: "Squid Wiki: Squid Log Files"
    url: https://wiki.squid-cache.org/SquidFaq/SquidLogs
  - title: "RFC 9211: The Cache-Status HTTP Response Header Field"
    url: https://www.rfc-editor.org/rfc/rfc9211
resources:
  - title: "Ubuntu Server: Install a Squid server"
    url: https://documentation.ubuntu.com/server/how-to/web-services/install-a-squid-server/
    kind: guide
    note: "Ubuntu's own short guide to the package, its `squid.conf` and a first ACL."
  - title: "Squid Wiki: Access Lists"
    url: https://wiki.squid-cache.org/SquidFaq/SquidAcl
    kind: guide
    note: "How `acl` and `http_access` lines combine, with the common mistakes, and why the last rule should be a `deny all`."
  - title: "RFC 9111: HTTP Caching"
    url: https://www.rfc-editor.org/rfc/rfc9111
    kind: reference
    note: "When a stored answer is fresh, how a cache works out a heuristic lifetime, and what `no-cache`, `max-age` and `Age` mean."
  - title: "Everything curl: Proxies"
    url: https://everything.curl.dev/usingcurl/proxies/
    kind: guide
    note: "`-x`, the proxy variables and why curl reads `http_proxy` in lower case only, `--noproxy`, and tunnelling with `-p`."
---

## A forward proxy

The proxies of the last lesson worked for the server: clients sent their requests to the site's address, and never knew a proxy took them. A **forward proxy** works for the clients. They are set up to send every request to it, whatever site it is for, and it fetches the answer for them: one way out of a network, where requests can be allowed, refused and logged, and answers kept, so that the next client asking for the same thing gets it without the request leaving the network. That keeping is **caching**, and **Squid** is the cache this lesson runs, as Ubuntu packages it, with the web lab of the last lessons: pc1 and pc2 on the LAN, and web-lab's back ends behind the machine, which the clients cannot reach themselves. Three names for them go into `/etc/hosts`:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/web-lab; printf "%s\n" "10.0.80.11 www.shop.test" "10.0.80.12 ads.test" "10.0.80.13 cdn.ads.test" | sudo tee -a /etc/hosts >/dev/null

$ sudo systemctl start squid; sleep 1; ps -o user,pid,ppid,args -C squid; sudo ss -ltn "sport = :3128"
USER         PID    PPID COMMAND
root         281       1 /usr/sbin/squid --foreground -sYC
proxy        285     281 (squid-1) --kid squid-1 --foreground -sYC
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      256                *:3128            *:*
```

Squid was installed stopped and disabled, as the other servers were. It runs as a **master**, as root, and a **kid**, `squid-1`, as the user `proxy`, which does the work; it listens on **port 3128**, Squid's port, on every address. curl's **`-x`** sends a request through a proxy, here from the machine itself:

```console runnable
$ curl -s -v -o /dev/null -x http://127.0.0.1:3128 http://10.0.80.11/v 2>&1 | grep -E "^> (GET|Host)"
> GET http://10.0.80.11/v HTTP/1.1
> Host: 10.0.80.11

$ curl -s -x http://127.0.0.1:3128 http://10.0.80.11/hello
web1 got GET /hello HTTP/1.1 from 10.0.80.1
Host: 10.0.80.11
User-Agent: curl/8.18.0
Accept: */*
Via: 1.1 lab1 (squid/7.2)
X-Forwarded-For: 127.0.0.1
Cache-Control: max-age=259200
Connection: keep-alive
```

To a proxy, a client sends the whole URL in the request line, **`GET http://10.0.80.11/v`**, the **absolute form**: the proxy has to know which server to ask, and the connection, to port 3128, does not say. Squid made a connection of its own to web1, from the machine's address on that side, `10.0.80.1`, and sent the request on, with the path alone, and three fields of its own:

- **`Via: 1.1 lab1 (squid/7.2)`**: a proxy was in the way, which one, and the HTTP version it spoke.
- **`X-Forwarded-For: 127.0.0.1`**: the client's address, as nginx's `proxy_params` added it.
- **`Cache-Control: max-age=259200`**: the oldest answer Squid will take from another cache on the way, three days, from the configuration further down.

Each request is a line in **`/var/log/squid/access.log`**:

```console runnable
$ sudo tail -n 1 /var/log/squid/access.log
1793484240.090     42 127.0.0.1 TCP_MISS/200 422 GET http://10.0.80.11/hello - HIER_DIRECT/10.0.80.11 text/plain
```

| Field | Here | Meaning |
| --- | --- | --- |
| time | `1793484240.090` | when the request ended, in seconds since 1970, with milliseconds; `date -d @1793484240` reads it |
| elapsed | `42` | milliseconds Squid spent on it |
| client | `127.0.0.1` | the client's address |
| result/status | `TCP_MISS/200` | how Squid got the answer, then its HTTP status |
| bytes | `422` | sent to the client, head and body |
| method | `GET` | |
| URL | `http://10.0.80.11/hello` | without its query string, which Squid leaves out of the log |
| user | `-` | the user name, when there is one |
| hierarchy/server | `HIER_DIRECT/10.0.80.11` | where Squid sent the request: straight to the server, at this address |
| type | `text/plain` | the answer's `Content-Type` |

**`TCP_MISS`**: Squid had nothing stored for this URL and asked the server. **`HIER_DIRECT`**: it asked the server itself, not another proxy it could have been told to use.

## Who may use it

pc1 tries, and cannot reach web1 without the proxy either:

```console runnable
$ sudo ip netns exec pc1 curl -s -D - -o /dev/null -x http://192.168.10.1:3128 http://10.0.80.11/; sudo tail -n 1 /var/log/squid/access.log
HTTP/1.1 403 Forbidden
Server: squid/7.2
Mime-Version: 1.0
Date: Sat, 31 Oct 2026 22:04:00 GMT
Content-Type: text/html;charset=utf-8
Content-Length: 3047
X-Squid-Error: ERR_ACCESS_DENIED 0
Vary: Accept-Language
Content-Language: en
Cache-Status: lab1
Via: 1.1 lab1 (squid/7.2)
Connection: keep-alive

1793484240.103      0 192.168.10.11 TCP_DENIED/403 3361 GET http://10.0.80.11/ - HIER_NONE/- text/html

$ sudo ip netns exec pc1 curl -s -m 3 -o /dev/null -w "%{http_code}\n" http://10.0.80.11/; echo "exit $?"
000
exit 28
```

**`403 Forbidden`**, from Squid itself, `Server: squid/7.2`, with **`X-Squid-Error: ERR_ACCESS_DENIED`**, the name of the error page it sent; **`TCP_DENIED`** and **`HIER_NONE`** in the log, as no server was asked. Without the proxy, curl's three seconds ran out. Who may use Squid is in **`/etc/squid/squid.conf`**, nine thousand lines of which almost all are comments, the manual of every directive:

```console runnable
$ grep -c "" /etc/squid/squid.conf; grep -v -E "^\s*(#|$)" /etc/squid/squid.conf
9359
acl localnet src 0.0.0.1-0.255.255.255	# RFC 1122 "this" network (LAN)
acl localnet src 10.0.0.0/8		# RFC 1918 local private network (LAN)
acl localnet src 100.64.0.0/10		# RFC 6598 shared address space (CGN)
acl localnet src 169.254.0.0/16 	# RFC 3927 link-local (directly plugged) machines
acl localnet src 172.16.0.0/12		# RFC 1918 local private network (LAN)
acl localnet src 192.168.0.0/16		# RFC 1918 local private network (LAN)
acl localnet src fc00::/7       	# RFC 4193 local private network range
acl localnet src fe80::/10      	# RFC 4291 link-local (directly plugged) machines
acl SSL_ports port 443
acl Safe_ports port 80		# http
acl Safe_ports port 21		# ftp
acl Safe_ports port 443		# https
acl Safe_ports port 70		# gopher
acl Safe_ports port 210		# wais
acl Safe_ports port 1025-65535	# unregistered ports
acl Safe_ports port 280		# http-mgmt
acl Safe_ports port 488		# gss-http
acl Safe_ports port 591		# filemaker
acl Safe_ports port 777		# multiling http
http_access deny !Safe_ports
http_access deny CONNECT !SSL_ports
http_access allow localhost manager
http_access deny manager
http_access allow localhost
http_access deny to_localhost
http_access deny to_linklocal
include /etc/squid/conf.d/*.conf
http_access deny all
http_port 3128
coredump_dir /var/spool/squid
refresh_pattern ^ftp:		1440	20%	10080
refresh_pattern -i (/cgi-bin/|\?) 0	0%	0
refresh_pattern \/(Packages|Sources)(|\.bz2|\.gz|\.xz)$ 0 0% 0 refresh-ims
refresh_pattern \/Release(|\.gpg)$ 0 0% 0 refresh-ims
refresh_pattern \/InRelease$ 0 0% 0 refresh-ims
refresh_pattern \/(Translation-.*)(|\.bz2|\.gz|\.xz)$ 0 0% 0 refresh-ims
refresh_pattern .		0	20%	4320
```

Two directives decide who gets what:

- **`acl NAME TYPE VALUE...`** names a test. `acl localnet src 10.0.0.0/8` is true for a request whose client address, **`src`**, is in `10.0.0.0/8`. Several lines with one name add values to one list, any of which matches: `localnet` is every private range, `Safe_ports` a list of ports. Some names are built in: **`all`**, **`localhost`**, the machine's own `127.0.0.1` and `::1` as a client, **`to_localhost`** as a destination, **`CONNECT`**, the method, and **`manager`**, Squid's own pages.
- **`http_access allow|deny ACL...`** is a rule. Squid reads the rules **in order** and the first whose ACLs all match decides; a **`!`** before an ACL means it must not match. So: a port not in `Safe_ports` is refused, a `CONNECT` to anything but 443 too, the manager pages are for `localhost` alone, `localhost` may use everything else, nobody may reach the machine's own addresses or the link-local ones through the proxy, and then **`deny all`**. `localnet` is defined, but no rule uses it: Ubuntu's Squid serves no one but its own machine.

**`include /etc/squid/conf.d/*.conf`** reads the files in `conf.d`, in the order of their names, right before `deny all`: a rule there comes after the safety rules and before the end, which is where local rules go. `debian.conf`, the one there, has `logfile_rotate 0`, as logrotate rotates the logs. A file for the LAN, with a mistake in it:

```console runnable
$ printf "%s\n" "acl lan src 192.168.10.0/33" "http_access allow lan" | sudo tee /etc/squid/conf.d/lan.conf >/dev/null; sudo squid -k parse -d 0 2>&1 | grep -E "ERROR|FATAL"; echo "exit ${PIPESTATUS[0]}"
2026/10/31 22:04:03| ERROR: aclParseIpData: unknown netmask '33' in '192.168.10.0/33'
2026/10/31 22:04:03| FATAL: Bungled /etc/squid/conf.d/lan.conf line 1: acl lan src 192.168.10.0/33
exit 1
```

**`squid -k parse`** reads the configuration, says what is wrong, with the file and line, and exits `1` if it cannot be used. Under each message it says which ACL and which file it was reading, and on its own it prints each line it reads as well; **`-d 0`** keeps the messages that matter, the errors and warnings, so that a good configuration prints nothing. Squid's word for a line it cannot read is **`Bungled`**. The mask fixed:

```console runnable
$ sudo sed -i "s|/33|/24|" /etc/squid/conf.d/lan.conf; sudo squid -k parse -d 0; echo "exit $?"
exit 0

$ systemctl cat squid | grep -E "^(Type|PIDFile|Exec)"
Type=notify
PIDFile=/run/squid.pid
ExecStartPre=/usr/sbin/squid --foreground -z
ExecStart=/usr/sbin/squid --foreground -sYC
ExecReload=/bin/kill -HUP $MAINPID

$ sudo systemctl reload squid; sleep 1; sudo ip netns exec pc1 curl -s -x http://192.168.10.1:3128 http://10.0.80.11/; sudo ip netns exec pc2 curl -s -x http://192.168.10.1:3128 http://10.0.80.12/ | head -n 1; sudo tail -n 2 /var/log/squid/access.log
web1 got GET / HTTP/1.1 from 10.0.80.1
Host: 10.0.80.11
User-Agent: curl/8.18.0
Accept: */*
Via: 1.1 lab1 (squid/7.2)
X-Forwarded-For: 192.168.10.11
Cache-Control: max-age=259200
Connection: keep-alive
web2 got GET / HTTP/1.1 from 10.0.80.1
1793484244.201      1 192.168.10.11 TCP_MISS/200 421 GET http://10.0.80.11/ - HIER_DIRECT/10.0.80.11 text/plain
1793484244.213      1 192.168.10.12 TCP_MISS/200 421 GET http://10.0.80.12/ - HIER_DIRECT/10.0.80.12 text/plain
```

**`systemctl reload squid`** sends the master `SIGHUP`, which is what **`squid -k reconfigure`** sends too: Squid reads its configuration again without stopping. In `ExecStart`, **`-s`** sends Squid's messages to syslog as well, **`-C`** leaves fatal signals to end it, and **`-Y`** matters only to neighbour caches; **`-z`**, in `ExecStartPre`, creates the disk cache's directories, as a later section shows. pc1 and pc2 are in `lan` now, and web1 sees pc1's address in `X-Forwarded-For`. The `squid -k` commands:

| Command | Does |
| --- | --- |
| `squid -k parse` | reads the configuration and reports, without touching the running Squid |
| `squid -k reconfigure` | the running Squid reads its configuration again, as `systemctl reload squid` |
| `squid -k rotate` | starts new log files |
| `squid -k shutdown` | stops, after waiting `shutdown_lifetime` for clients |
| `squid -k check` | says whether a Squid is running |
| `squid -z` | creates the cache directories, then exits |

## Pointing clients at it

`curl -x` names the proxy for one command. Programs in general read it from the environment, in **`http_proxy`** for `http://` URLs and **`https_proxy`** for `https://` ones; **`no_proxy`** lists the names they reach without it:

```console runnable
$ sudo ip netns exec pc1 env http_proxy=http://192.168.10.1:3128 curl -s http://www.shop.test/ | head -n 2; sudo ip netns exec pc1 env http_proxy=http://192.168.10.1:3128 wget -q -O - http://www.shop.test/w | head -n 1
web1 got GET / HTTP/1.1 from 10.0.80.1
Host: www.shop.test
web1 got GET /w HTTP/1.1 from 10.0.80.1

$ sudo ip netns exec pc1 env HTTP_PROXY=http://192.168.10.1:3128 curl -s -m 2 http://www.shop.test/; echo "exit $?"; sudo ip netns exec pc1 env http_proxy=http://192.168.10.1:3128 no_proxy=www.shop.test curl -s -m 2 http://www.shop.test/; echo "exit $?"
exit 28
exit 28
```

curl and wget both went through Squid, and the name `www.shop.test` was Squid's to look up: a client with a proxy sends it the name and never looks it up itself. The upper-case **`HTTP_PROXY`** did nothing: curl reads that variable in lower case alone, as a web server's CGI programs get a client's `Proxy:` field as `HTTP_PROXY` and could be steered by it. With `no_proxy`, curl went straight to web1, which pc1 cannot reach. `env` set the variables for one command; for every login on a machine they go in **`/etc/environment`**, which PAM reads at each login, and apt, which does not read them when it runs from a timer, has a setting of its own:

```console runnable
$ echo "http_proxy=http://192.168.10.1:3128/" | sudo tee -a /etc/environment >/dev/null; sudo su - learner -c env | grep -i proxy; sudo sed -i "/^http_proxy=/d" /etc/environment
http_proxy=http://192.168.10.1:3128/

$ printf "Acquire::http::Proxy \"http://192.168.10.1:3128/\";\n" | sudo tee /etc/apt/apt.conf.d/80proxy >/dev/null; apt-config dump | grep -i proxy; sudo rm /etc/apt/apt.conf.d/80proxy
Acquire::http::Proxy "http://192.168.10.1:3128/";
```

A login shell had `http_proxy` from `/etc/environment`, and apt's **`Acquire::http::Proxy`** is in its configuration, which `apt-config dump` prints whole. Both were taken out again: the lab machine itself uses no proxy. Browsers have a proxy setting of their own, or a **PAC** file, a JavaScript function that picks a proxy for each URL, found by a URL or by **WPAD**, through DHCP or DNS. A proxy can also take requests no client was set up to send it: an **intercepting** proxy, with `http_port 3129 intercept` and a firewall rule that redirects port 80 to it. That works for plain HTTP; HTTPS cannot be read without breaking its encryption.

## What Squid keeps

The same URL twice, and the head of each answer:

```console runnable
$ for i in 1 2; do sudo ip netns exec pc1 curl -s -o /dev/null -D - -x http://192.168.10.1:3128 http://10.0.80.11/x | grep -i -E "^(HTTP|cache-status|date|last-modified|expires|cache-control)"; done; sudo ip netns exec pc1 curl -s -x http://192.168.10.1:3128 http://10.0.80.11/x | head -n 2; sudo tail -n 3 /var/log/squid/access.log
HTTP/1.1 200 OK
Date: Sat, 31 Oct 2026 22:04:09 GMT
Cache-Status: lab1;detail=mismatch
HTTP/1.1 200 OK
Date: Sat, 31 Oct 2026 22:04:09 GMT
Cache-Status: lab1;fwd=stale;detail=match
web1 got GET /x HTTP/1.1 from 10.0.80.1
If-Modified-Since: Sat, 31 Oct 2026 22:04:09 GMT
1793484249.364      0 192.168.10.11 TCP_MISS/200 422 GET http://10.0.80.11/x - HIER_DIRECT/10.0.80.11 text/plain
1793484249.410     40 192.168.10.11 TCP_REFRESH_MODIFIED/200 478 GET http://10.0.80.11/x - HIER_DIRECT/10.0.80.11 text/plain
1793484249.457     40 192.168.10.11 TCP_REFRESH_MODIFIED/200 478 GET http://10.0.80.11/x - HIER_DIRECT/10.0.80.11 text/plain
```

**`Cache-Status`**, RFC 9211's field, is the cache's account of each answer, cache by cache, here only `lab1`: the first time it had nothing that matched, **`detail=mismatch`**; the second it had the answer stored, **`detail=match`**, but **stale**, so it forwarded the request, **`fwd=stale`**. It asked with **`If-Modified-Since`**, the time it stored the answer, as the third request shows: a server whose page had not changed would answer `304 Not Modified`, with no body, and Squid would send its stored copy on, **`TCP_REFRESH_UNMODIFIED`**. web1 pays the field no attention and sends the whole page each time: **`TCP_REFRESH_MODIFIED`**, a new answer. web1's answers say nothing about how long they stay good: no `Cache-Control: max-age`, no `Expires`, and no `Last-Modified`, the date the page last changed, which a cache can work a lifetime out from. For an answer like that Squid has **`refresh_pattern`**, the first of whose lines matching the URL decides:

```text
refresh_pattern [-i] REGEX MIN PERCENT MAX [OPTIONS]
```

- **`MIN`**, minutes: an answer with no lifetime of its own is fresh for this long.
- **`PERCENT`**: an answer with a `Last-Modified` and no lifetime is fresh for this share of its age when it was fetched, as a file unchanged for ten days will likely stay so for one more, at `10%`.
- **`MAX`**, minutes: no answer without a lifetime is kept fresh longer, and the `max-age` Squid asks other caches for, `4320` minutes, three days, being `259200` seconds.

The last default, **`refresh_pattern . 0 20% 4320`**, matches every URL, and gives web1's answers `0`: stale at once. A line for the back ends, in `conf.d`, which comes before the defaults:

```console runnable
$ echo "refresh_pattern ^http://10\.0\.80\. 1 20% 10" | sudo tee /etc/squid/conf.d/cache.conf >/dev/null; sudo squid -k parse -d 0 && sudo systemctl reload squid; sleep 1; for i in 1 2 3; do sudo ip netns exec pc1 curl -s -o /dev/null -D - -x http://192.168.10.1:3128 http://10.0.80.11/y | grep -i -E "^(HTTP|cache-status|age)"; sleep 1; done; sudo tail -n 3 /var/log/squid/access.log; sudo journalctl -u backend@web1 -o cat | grep -c "GET /y"
HTTP/1.1 200 OK
Cache-Status: lab1;detail=mismatch
HTTP/1.1 200 OK
Age: 1
Cache-Status: lab1;hit;detail=match
HTTP/1.1 200 OK
Age: 2
Cache-Status: lab1;hit;detail=match
1793484250.521      0 192.168.10.11 TCP_MISS/200 419 GET http://10.0.80.11/y - HIER_DIRECT/10.0.80.11 text/plain
1793484251.541      0 192.168.10.11 TCP_MEM_HIT/200 428 GET http://10.0.80.11/y - HIER_NONE/- text/plain
1793484252.565      0 192.168.10.11 TCP_MEM_HIT/200 428 GET http://10.0.80.11/y - HIER_NONE/- text/plain
1
```

**`squid -k parse -d 0 && sudo systemctl reload squid`** reloads only a configuration that parses, which this lesson does from here on. An answer from web1 is fresh for a minute now: the second and third requests were **`hit`**s, **`TCP_MEM_HIT`** in the log, from Squid's memory, with **`HIER_NONE`**, as no server was asked, and **`Age`**, the seconds since the answer left web1. web1 got one request of the three. The cache is shared by every client, and a client can ask for a new answer:

```console runnable
$ sudo ip netns exec pc2 curl -s -x http://192.168.10.1:3128 http://10.0.80.11/y | head -n 1; sudo ip netns exec pc2 curl -s -o /dev/null -D - -H "Cache-Control: no-cache" -x http://192.168.10.1:3128 http://10.0.80.11/y | grep -i cache-status; sudo tail -n 2 /var/log/squid/access.log
web1 got GET /y HTTP/1.1 from 10.0.80.1
Cache-Status: lab1;detail=no-cache
1793484254.632      0 192.168.10.12 TCP_MEM_HIT/200 428 GET http://10.0.80.11/y - HIER_NONE/- text/plain
1793484254.646      1 192.168.10.12 TCP_MISS/200 416 GET http://10.0.80.11/y - HIER_DIRECT/10.0.80.11 text/plain

$ sudo ip netns exec pc1 curl -s -x http://192.168.10.1:3128 http://10.0.80.11/w3 | grep -i cache-control
Cache-Control: max-age=600
```

pc2 got pc1's stored answer, `web1 got` a request from the machine as before; with **`Cache-Control: no-cache`** it made Squid ask web1 again. And Squid now asks other caches for `max-age=600`, ten minutes, the `MAX` of the line that matched. A `POST`, and a URL with a query:

```console runnable
$ sudo ip netns exec pc1 curl -s -o /dev/null -D - -x http://192.168.10.1:3128 -d a=1 http://10.0.80.11/y | grep -i cache-status; for i in 1 2; do sudo ip netns exec pc1 curl -s -o /dev/null -D - -x http://192.168.10.1:3128 "http://10.0.80.11/y?q=1" | grep -i cache-status; done; sudo tail -n 3 /var/log/squid/access.log
Cache-Status: lab1;detail=mismatch
Cache-Status: lab1;detail=mismatch
Cache-Status: lab1;hit;detail=match
1793484254.710      0 192.168.10.11 TCP_MISS/200 508 POST http://10.0.80.11/y - HIER_DIRECT/10.0.80.11 text/plain
1793484254.757     41 192.168.10.11 TCP_MISS/200 423 GET http://10.0.80.11/y? - HIER_DIRECT/10.0.80.11 text/plain
1793484254.763      0 192.168.10.11 TCP_MEM_HIT/200 432 GET http://10.0.80.11/y? - HIER_NONE/- text/plain
```

A `POST` is sent on every time, as it may change something on the server. `/y?q=1` is a URL of its own, cached under its query, which the log leaves out, `y?`. It was cached because the new line matched it first: the default **`-i (/cgi-bin/|\?) 0 0% 0`** would have made any URL with a `?` stale at once. The result codes:

| Code | The answer came |
| --- | --- |
| `TCP_MISS` | from the server, as nothing usable was stored |
| `TCP_MEM_HIT` | from the cache in memory |
| `TCP_HIT` | from the cache on disk |
| `TCP_REFRESH_UNMODIFIED` | from the cache, after the server said it had not changed, `304` |
| `TCP_REFRESH_MODIFIED` | from the server, asked about a stale answer, with a new one |
| `TCP_DENIED` | from Squid, refusing |
| `TCP_TUNNEL` | through a tunnel, `CONNECT` |
| `..._ABORTED` | not whole: the client or the server went away first |

Squid's own pages, the **cache manager**, show its counters, at `/squid-internal-mgr/` on its port; `http_access allow localhost manager` lets the machine itself in, and `deny manager` everyone else:

```console runnable
$ curl -s http://127.0.0.1:3128/squid-internal-mgr/info | grep -E "Number of (clients|HTTP)|Storage (Mem|Swap) size"; sudo ip netns exec pc1 curl -s -o /dev/null -w "%{http_code}\n" -x http://192.168.10.1:3128 http://192.168.10.1:3128/squid-internal-mgr/info
	Number of clients accessing cache:	3
	Number of HTTP requests received:	19
	Storage Swap size:	0 KB
	Storage Mem size:	248 KB
403
```

`/squid-internal-mgr/menu` lists the other pages. **`Storage Swap size: 0 KB`**: Squid keeps nothing on disk.

## A cache on disk

Ubuntu's Squid caches in memory alone, **`cache_mem`**, 256 MB by default, and loses it all when it stops. **`cache_dir`** adds a cache on disk; the default file has one in a comment:

```console runnable
$ grep -n -E "^#? ?cache_(mem|dir) " /etc/squid/squid.conf
3693:# cache_mem 256 MB
3967:#cache_dir ufs /var/spool/squid 100 16 256
```

**`cache_dir ufs /var/spool/squid 100 16 256`**: the type, **`ufs`**, a file for each object; the directory; **100** MB at most; and **16** directories each with **256** below them, as tens of thousands of files in one directory would be slow. Before the restart a cache directory needs, one more line: a stopping Squid waits **`shutdown_lifetime`**, 30 seconds by default, for its clients to finish, and a second is enough here:

```console runnable
$ echo "shutdown_lifetime 1 seconds" | sudo tee /etc/squid/conf.d/stop.conf >/dev/null; sudo squid -k parse -d 0 && sudo systemctl reload squid

$ echo "cache_dir ufs /var/spool/squid 100 16 256" | sudo tee /etc/squid/conf.d/disk.conf >/dev/null; sudo squid -k parse -d 0; sudo squid -z 2>&1 | grep FATAL
2026/10/31 22:04:15| FATAL: Squid is already running: Found fresh instance PID file (/run/squid.pid) with PID 281

$ sudo systemctl restart squid; sudo ls /var/spool/squid | xargs; sudo ls /var/spool/squid/00 | wc -l
00 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D 0E 0F swap.state swap.state.new
256
```

**`squid -z`** creates the directories, but not beside a Squid that is running; the unit's `ExecStartPre` runs it at every start, so the restart made them, and **`swap.state`**, Squid's index of what they hold, with **`swap.state.new`**, the copy of it Squid writes while it reads the old one at each start. An answer, a restart, and the same URL:

```console runnable
$ sudo ip netns exec pc1 curl -s -o /dev/null -D - -x http://192.168.10.1:3128 http://10.0.80.11/z | grep -i cache-status; sleep 1; sudo grep -a -o -E "http://[[:print:]]+|HTTP/1.1 200 OK|Server: web1" /var/spool/squid/00/00/00000000
Cache-Status: lab1;detail=mismatch
http://10.0.80.11/z
HTTP/1.1 200 OK
Server: web1

$ sudo systemctl restart squid; sleep 1; sudo ip netns exec pc1 curl -s -o /dev/null -D - -x http://192.168.10.1:3128 http://10.0.80.11/z | grep -i -E "cache-status|age"; sudo tail -n 1 /var/log/squid/access.log
Age: 5
Cache-Status: lab1;hit;detail=match
1793484264.614      0 192.168.10.11 TCP_HIT/200 428 GET http://10.0.80.11/z - HIER_NONE/- text/plain
```

The answer went to a file, **`00/00/00000000`**, the first, with its URL and the answer, head and body, as web1 sent it. After the restart memory was empty, and the hit came from the disk: **`TCP_HIT`**. The types of `cache_dir`:

| Type | Stores |
| --- | --- |
| `ufs` | a file an object, written by Squid itself |
| `aufs` | the same files, written by threads, so that Squid does not wait for the disk |
| `diskd` | the same files, written by helper processes |
| `rock` | every object in one database file, which several Squid workers can share |

**`maximum_object_size`**, 4 MB by default, is the largest answer the disk cache keeps; a cache meant for downloads raises it.

## More rules

A domain the LAN may not reach, in a file whose name sorts before `lan.conf`, as its rule must come before `allow lan`:

```console runnable
$ printf "%s\n" "acl ads dstdomain .ads.test" "http_access deny ads" | sudo tee /etc/squid/conf.d/00-ads.conf >/dev/null; sudo squid -k parse -d 0 && sudo systemctl reload squid; sleep 1; for u in http://www.shop.test/ http://ads.test/ http://cdn.ads.test/ http://10.0.80.12/; do printf "%-22s " $u; sudo ip netns exec pc1 curl -s -o /dev/null -w "%{http_code}\n" -x http://192.168.10.1:3128 $u; done
http://www.shop.test/  200
http://ads.test/       403
http://cdn.ads.test/   403
http://10.0.80.12/     403
```

**`dstdomain .ads.test`**, with the dot, is `ads.test` and every name below it; without it, `ads.test` alone. The fourth was refused too: for a URL with an address, `dstdomain` looks the address up, and `/etc/hosts` gave `10.0.80.12` the name `ads.test`. **`-n`** stops that:

```console runnable
$ sudo sed -i "s/dstdomain .ads.test/dstdomain -n .ads.test/" /etc/squid/conf.d/00-ads.conf; sudo squid -k parse -d 0 && sudo systemctl reload squid; sleep 1; for u in http://ads.test/ http://10.0.80.12/; do printf "%-22s " $u; sudo ip netns exec pc1 curl -s -o /dev/null -w "%{http_code}\n" -x http://192.168.10.1:3128 $u; done
http://ads.test/       403
http://10.0.80.12/     200
```

ACLs on one `http_access` line must all match: pc2 may read, and may not send forms:

```console runnable
$ printf "%s\n" "acl pc2 src 192.168.10.12" "acl post method POST" "http_access deny pc2 post" | sudo tee /etc/squid/conf.d/01-pc2.conf >/dev/null; sudo squid -k parse -d 0 && sudo systemctl reload squid; sleep 1; for n in pc1 pc2; do for m in GET POST; do printf "%s %-4s " $n $m; sudo ip netns exec $n curl -s -o /dev/null -w "%{http_code}\n" -X $m -x http://192.168.10.1:3128 http://www.shop.test/; done; done
pc1 GET  200
pc1 POST 200
pc2 GET  200
pc2 POST 403
```

So within a line the ACLs are an **and**, the values of one ACL an **or**, and the lines a list read until one matches. When none matches, Squid does the opposite of the last line, which is why the last line should be the `deny all` it is. The common types of `acl`:

| Type | Matches | Example |
| --- | --- | --- |
| `src` | the client's address | `acl lan src 192.168.10.0/24` |
| `dst` | the server's address, looked up from the URL | `acl back dst 10.0.80.0/24` |
| `dstdomain` | the server's name in the URL | `acl ads dstdomain .ads.test` |
| `dstdom_regex` | the same, by a regular expression | `acl tracker dstdom_regex -i ^track\.` |
| `url_regex`, `urlpath_regex` | the whole URL, or its path | `acl iso urlpath_regex -i \.iso$` |
| `port` | the server's port | `acl Safe_ports port 80` |
| `method` | the request's method | `acl post method POST` |
| `time` | days and hours, by the machine's clock | `acl work time MTWHF 09:00-17:00` |
| `proxy_auth` | the user name, after a login | `acl users proxy_auth REQUIRED` |
| `maxconn` | more connections than this from one address | `acl many maxconn 20` |

`src`, `dstdomain`, `port` and `method` are **fast**, answered from the request; `dst` and a `dstdomain` given an address are **slow**, as they need a lookup first.

## HTTPS through the proxy

An `https://` URL is encrypted from the client to the server, and Squid cannot read it. The client asks for a tunnel instead, **`CONNECT host:443`**, and Squid connects to that port and passes the bytes both ways. A web1 on port 443, speaking plain HTTP, shows what goes through:

```console runnable
$ sudo systemd-run -q --unit web1-tls -p NetworkNamespacePath=/run/netns/web1 /usr/bin/python3 /usr/local/lib/lab/backend web1 443; sleep 1

$ sudo ip netns exec pc1 curl -s -o /dev/null -w "%{http_connect} %{http_code}\n" -x http://192.168.10.1:3128 https://10.0.80.11/; echo "exit $?"; sudo tail -n 1 /var/log/squid/access.log
200 000
exit 35
1793484272.983      3 192.168.10.11 TCP_TUNNEL/200 535 CONNECT 10.0.80.11:443 - HIER_DIRECT/10.0.80.11 -

$ sudo ip netns exec pc1 curl -s -p -x http://192.168.10.1:3128 http://10.0.80.11:443/tunnel; sudo ip netns exec pc1 curl -s -o /dev/null -w "%{http_connect} %{http_code}\n" -p -x http://192.168.10.1:3128 http://10.0.80.11:80/; sudo tail -n 1 /var/log/squid/access.log
web1 got GET /tunnel HTTP/1.1 from 10.0.80.1
Host: 10.0.80.11:443
User-Agent: curl/8.18.0
Accept: */*
403 000
1793484273.007      0 192.168.10.11 TCP_DENIED/403 3351 CONNECT 10.0.80.11:80 - HIER_NONE/- text/html
```

**`%{http_connect}`** is the status of the answer to `CONNECT`: `200`, the tunnel was made, **`TCP_TUNNEL`** in the log, with the host and port alone, all Squid knew of the request. curl's TLS then failed, exit `35`, between curl and a web1 that speaks no TLS; Squid only carried the bytes. **`-p`** asks for a tunnel for a plain `http://` URL: what went through it was curl's own request, with no `Via` and no `X-Forwarded-For`, as Squid never saw it. To port 80 the tunnel was refused, by `http_access deny CONNECT !SSL_ports`, which keeps the proxy from carrying anything but HTTPS. Squid can read HTTPS only by ending the TLS itself with a certificate of its own the clients trust, **SSL bump**, which is a decision about the users' privacy more than about Squid.

## Users and passwords

`src` trusts an address. A login trusts a person: Squid asks the client for a user name and password, and a **helper**, a program it starts, checks them. **`basic_ncsa_auth`** checks them against a file in Apache's `htpasswd` format:

```console runnable
$ sudo htpasswd -c -b /etc/squid/passwd alice lab-pass; sudo htpasswd -b /etc/squid/passwd bob other-pass; sudo chown root:proxy /etc/squid/passwd; sudo chmod 640 /etc/squid/passwd; ls -l /etc/squid/passwd
Adding password for user alice
Adding password for user bob
-rw-r----- 1 root proxy 86 Oct 31 22:04 /etc/squid/passwd

$ printf "%s\n" "alice lab-pass" "alice wrong" "carol x" | sudo -u proxy /usr/lib/squid/basic_ncsa_auth /etc/squid/passwd
OK
ERR Wrong password
ERR No such user
```

**`htpasswd -c`** creates the file, **`-b`** takes the password from the command line, which is fine in a lab and leaves it in the shell's history anywhere else. The helper runs as `proxy`, which must be able to read the file and no one else need: `root:proxy`, `640`. A helper reads a line, the user and the password, and answers **`OK`** or **`ERR`**, which is all Squid asks of it. `lan.conf` again, with a login:

```console runnable
$ printf "%s\n" "auth_param basic program /usr/lib/squid/basic_ncsa_auth /etc/squid/passwd" "auth_param basic realm Lab proxy" "acl lan src 192.168.10.0/24" "acl users proxy_auth REQUIRED" "http_access allow lan users" | sudo tee /etc/squid/conf.d/lan.conf >/dev/null; sudo squid -k parse -d 0 && sudo systemctl reload squid; sleep 1; sudo ip netns exec pc1 curl -s -D - -o /dev/null -x http://192.168.10.1:3128 http://www.shop.test/ | grep -E "^HTTP|X-Squid|Proxy-Auth"; sudo tail -n 1 /var/log/squid/access.log
HTTP/1.1 407 Proxy Authentication Required
X-Squid-Error: ERR_CACHE_ACCESS_DENIED 0
Proxy-Authenticate: Basic realm="Lab proxy"
1793484274.109      0 192.168.10.11 TCP_DENIED/407 3441 GET http://www.shop.test/ - HIER_NONE/- text/html
```

- **`auth_param basic program`**: the helper for the **Basic** scheme, with its arguments; **`realm`**, the name a browser shows in its login box.
- **`acl users proxy_auth REQUIRED`**: true for any user who logged in with a password the helper accepted.
- **`http_access allow lan users`**: from the LAN, and logged in.

**`407 Proxy Authentication Required`** is the proxy's own `401`, with **`Proxy-Authenticate`** saying how to log in; the client answers with **`Proxy-Authorization`**:

```console runnable
$ sudo ip netns exec pc1 curl -s -U alice:lab-pass -x http://192.168.10.1:3128 http://www.shop.test/auth | grep -i -E "got|proxy|via|forwarded"; sudo ip netns exec pc1 curl -s -o /dev/null -w "%{http_code}\n" -U alice:nope -x http://192.168.10.1:3128 http://www.shop.test/; sudo ip netns exec pc1 curl -s -o /dev/null -w "%{http_code}\n" -x http://bob:other-pass@192.168.10.1:3128 http://www.shop.test/; sudo tail -n 3 /var/log/squid/access.log
web1 got GET /auth HTTP/1.1 from 10.0.80.1
Via: 1.1 lab1 (squid/7.2)
X-Forwarded-For: 192.168.10.11
407
200
1793484275.151     18 192.168.10.11 TCP_MISS/200 428 GET http://www.shop.test/auth alice HIER_DIRECT/10.0.80.11 text/plain
1793484275.161      0 192.168.10.11 TCP_DENIED/407 3441 GET http://www.shop.test/ alice HIER_NONE/- text/html
1793484275.211     41 192.168.10.11 TCP_REFRESH_MODIFIED/200 480 GET http://www.shop.test/ bob HIER_DIRECT/10.0.80.11 text/plain
```

**`-U`** is curl's proxy user, and a user and password in the proxy's URL, as `http_proxy` can carry them, work the same. The log names the user; a wrong password got another `407`. web1 got no `Proxy-Authorization`: the login is between the client and Squid, which takes the field out. Basic sends the password with every request, in base64, which anyone on the LAN can decode; a real proxy keeps its users' passwords off a plain connection, with a proxy reached over TLS, or with Kerberos, `negotiate_kerberos_auth`, which sends no password at all. The helper Squid started:

```console runnable
$ ps -o user,args -C basic_ncsa_auth
USER     COMMAND
proxy    (basic_ncsa_auth) /etc/squid/passwd
```

## Cleaning up

```console runnable
$ sudo systemctl stop web1-tls squid
```

```mistakes
- **Reloading Squid on a configuration it cannot read.** A Squid that reloads a bad file stops altogether, and every client loses its proxy. `sudo squid -k parse -d 0 && sudo systemctl reload squid`.
- **A rule after the `allow` that lets the same clients in.** The first `http_access` that matches decides: a `deny ads` in `zz-ads.conf` comes after `lan.conf`'s `allow lan`, and the LAN still reaches `ads.test`. Put the refusals first, in files whose names sort first.
- **A rule after `deny all`.** A line added at the end of `squid.conf` comes after `include` and `deny all`, and is never reached. Local rules go in `/etc/squid/conf.d/`.
- **`HTTP_PROXY` in capitals.** curl, and other programs, read `http_proxy` in lower case alone. Set `http_proxy` and `https_proxy`, and `no_proxy` for the names to reach without the proxy.
- **Waiting for hits from a server that says nothing.** An answer with no `max-age`, no `Expires` and no `Last-Modified` gets `refresh_pattern`'s `MIN`, `0` in the default line, and is asked for again each time. Fix the server's headers, or give its URLs a `refresh_pattern` of their own, before the defaults.
- **`squid -z` beside a running Squid.** It exits with `Squid is already running`. Restart Squid instead: the unit runs `squid -z` before it starts.
- **A password file the helper cannot read.** `basic_ncsa_auth` runs as `proxy`; with the file `root`'s and `600`, every login fails. `chown root:proxy` and `chmod 640`.
- **`dstdomain` for a URL with an address.** Squid looks the address up and matches the name it gets, so `http://10.0.80.12/` was refused as `ads.test`. `dstdomain -n` matches the URL as written.
```

```quiz
id: squid-rule-order
question: "`/etc/squid/conf.d/lan.conf` has `acl lan src 192.168.10.0/24` and `http_access allow lan`; `zz-ads.conf` has `acl ads dstdomain .ads.test` and `http_access deny ads`. pc1, at `192.168.10.11`, asks for `http://ads.test/`. What does it get?"
options:
  - text: "The page: `allow lan` comes first, and the first rule that matches decides"
    correct: true
  - "A `403`: a `deny` always wins over an `allow`"
  - "A `403`: `deny all` ends the file"
  - "A `407`"
explain: "Squid reads `http_access` lines in order, the `conf.d` files in the order of their names, and the first whose ACLs all match decides. `lan.conf` sorts before `zz-ads.conf`; the deny has to come first, in a file such as `00-ads.conf`."
```

```quiz
id: squid-last-rule
question: "No `http_access` line matches a request. What does Squid do?"
options:
  - text: "The opposite of the last line: allow if it was a `deny`, deny if it was an `allow`"
    correct: true
  - "Always deny it"
  - "Always allow it"
  - "Ask the client to log in"
explain: "That is why the last line should be the `http_access deny all` Ubuntu's file ends with: then nothing is left to chance."
```

```quiz
id: squid-refresh-min
question: "A server sends no `Cache-Control`, no `Expires` and no `Last-Modified`, and its URLs match only `refresh_pattern . 0 20% 4320`. Two clients ask for the same URL, a second apart. What does the second get?"
options:
  - text: "An answer the server sent again: Squid's stored answer was stale at once, `TCP_REFRESH_MODIFIED`"
    correct: true
  - "The stored answer, `TCP_MEM_HIT`"
  - "The stored answer for three days, `4320` minutes"
  - "A `504`"
explain: "With no lifetime and no date to work one out from, the answer gets `MIN`, `0` minutes. `MAX` caps the lifetime Squid works out; it is not the lifetime."
```

```quiz
id: squid-hit-codes
question: "After `systemctl restart squid`, a URL fetched before the restart comes back with `Cache-Status: lab1;hit`. Which result code does the access log show?"
options:
  - text: "`TCP_HIT`: from the cache on disk, as the memory cache did not survive the restart"
    correct: true
  - "`TCP_MEM_HIT`"
  - "`TCP_MISS`"
  - "`TCP_REFRESH_UNMODIFIED`"
explain: "`cache_mem` holds objects in Squid's memory, gone when it stops; a `cache_dir` keeps them in files, with `swap.state` as their index. A hit from memory is `TCP_MEM_HIT`."
```

```quiz
id: squid-407
question: "A client gets `407 Proxy Authentication Required` from Squid. What does it mean?"
options:
  - text: "Squid wants a user name and password, in `Proxy-Authorization`; its `Proxy-Authenticate` field says how"
    correct: true
  - "The server behind Squid wants a login"
  - "The client's address is not allowed"
  - "The password file is missing"
explain: "`407` is a proxy's `401`. An address that is not allowed gets a `403`, `ERR_ACCESS_DENIED`; a request a `proxy_auth` ACL is waiting on gets a `407`, `ERR_CACHE_ACCESS_DENIED`."
```

```quiz
id: squid-connect
question: "A client fetches `https://www.shop.test/cart` through Squid, with no SSL bump. What does Squid's access log show of it?"
options:
  - text: "`CONNECT www.shop.test:443`, and `TCP_TUNNEL`: the host and port, and nothing of the path"
    correct: true
  - "`GET https://www.shop.test/cart`"
  - "Nothing: HTTPS does not go through a proxy"
  - "`TCP_MISS` and the path, as Squid caches it"
explain: "The client asks for a tunnel, and everything after it is TLS between the client and the server. Squid passes the bytes on, and cannot read or cache them."
```

```quiz
id: squid-env
question: "`HTTP_PROXY=http://192.168.10.1:3128 curl http://www.shop.test/` goes straight to the server, past the proxy. Why?"
options:
  - text: "curl reads `http_proxy` in lower case alone, as `HTTP_PROXY` can be set by a client's `Proxy:` field in a CGI program"
    correct: true
  - "curl needs `-x` every time"
  - "`www.shop.test` is in `no_proxy` by default"
  - "The variable must be exported with `export`"
explain: "A CGI program gets each request field as an `HTTP_` variable, so `HTTP_PROXY` could come from any client. `http_proxy`, `https_proxy` and `no_proxy` in lower case are what curl, wget and most programs read."
```

```quiz
id: squid-reload-bad
question: "`/etc/squid/conf.d/lan.conf` has a line Squid cannot read, and you run `systemctl reload squid`. What happens?"
options:
  - text: "Squid stops, with `FATAL: Bungled` in its log, and the clients have no proxy"
    correct: true
  - "Squid keeps the old configuration and logs an error"
  - "`systemctl reload` refuses, as the file is wrong"
  - "Squid skips the line and reads the rest"
explain: "A reload makes the running Squid read its configuration, and a fatal error in it ends Squid. `squid -k parse -d 0` first, and reload only when it says nothing."
```

```task
id: squid-pc1-only
title: One client, not the other
goal: |
  In the lab machine, web-lab's back ends answer at `10.0.80.11`, `.12` and `.13`, and Squid runs with Ubuntu's own configuration, which lets the machine alone use it. Let pc1, at `192.168.10.11`, use Squid on port 3128; pc2, at `192.168.10.12`, still gets a `403`. Leave Squid running.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; systemctl start squid'
hints:
  - 'A file in `/etc/squid/conf.d/`, which `squid.conf` includes before its `http_access deny all`.'
  - '`acl pc1 src 192.168.10.11`, then `http_access allow pc1`.'
  - '`sudo squid -k parse -d 0 && sudo systemctl reload squid`; `sudo ip netns exec pc1 curl -x http://192.168.10.1:3128 http://10.0.80.11/` tries it.'
checks:
  - name: pc1 reaches web1 through Squid
    run: |
      lab run 'for i in $(seq 30); do a=$(ip netns exec pc1 curl -s -m 2 -x http://192.168.10.1:3128 http://10.0.80.11/ | head -n 1 | cut -d" " -f1-3); [ "$a" = "web1 got GET" ] && break; sleep 0.5; done; echo "$a"'
    expect: web1 got GET
  - name: pc2 gets a 403 from Squid
    run: |
      lab run 'ip netns exec pc2 curl -s -m 2 -o /dev/null -w "%{http_code}\n" -x http://192.168.10.1:3128 http://10.0.80.11/'
    expect: "403"
  - name: Squid runs, with a configuration that parses
    run: |
      lab run 'systemctl is-active squid; squid -k parse -d 0 2>&1 | grep -c -E "ERROR|FATAL"'
    expect: |
      active
      0
solution: |
  lab run 'printf "%s\n" "acl pc1 src 192.168.10.11" "http_access allow pc1" > /etc/squid/conf.d/pc1.conf; squid -k parse -d 0 && systemctl reload squid'
```

```task
id: squid-block-domain
title: No ads on the LAN
goal: |
  In the lab machine, web-lab's back ends answer at `10.0.80.11`, `.12` and `.13`, `/etc/hosts` names them `www.shop.test`, `ads.test` and `cdn.ads.test`, and Squid lets the LAN in with `/etc/squid/conf.d/lan.conf`. Refuse `ads.test` and every name below it, to every client, with a `403`; `www.shop.test` still goes through. Leave Squid running.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; printf "%s\n" "10.0.80.11 www.shop.test" "10.0.80.12 ads.test" "10.0.80.13 cdn.ads.test" >> /etc/hosts; printf "%s\n" "acl lan src 192.168.10.0/24" "http_access allow lan" > /etc/squid/conf.d/lan.conf; systemctl start squid'
hints:
  - '`acl ads dstdomain .ads.test`: with the leading dot, the name and every name below it.'
  - 'The first `http_access` line that matches decides, and `conf.d` is read in the order of the files'' names: the `deny` must come before `lan.conf`''s `allow lan`.'
  - 'A file such as `/etc/squid/conf.d/00-ads.conf`, with `http_access deny ads`; then `sudo squid -k parse -d 0 && sudo systemctl reload squid`.'
checks:
  - name: pc1 gets a 403 for ads.test
    run: |
      lab run 'for i in $(seq 30); do s=$(ip netns exec pc1 curl -s -m 2 -o /dev/null -w "%{http_code}" -x http://192.168.10.1:3128 http://ads.test/); [ "$s" = 403 ] && break; sleep 0.5; done; echo "$s"'
    expect: "403"
  - name: pc2 gets a 403 for cdn.ads.test
    run: |
      lab run 'ip netns exec pc2 curl -s -m 2 -o /dev/null -w "%{http_code}\n" -x http://192.168.10.1:3128 http://cdn.ads.test/'
    expect: "403"
  - name: pc1 still reaches www.shop.test
    run: |
      lab run 'ip netns exec pc1 curl -s -m 2 -x http://192.168.10.1:3128 http://www.shop.test/ | head -n 1 | cut -d" " -f1-3'
    expect: web1 got GET
solution: |
  lab run 'printf "%s\n" "acl ads dstdomain .ads.test" "http_access deny ads" > /etc/squid/conf.d/00-ads.conf; squid -k parse -d 0 && systemctl reload squid'
```

```task
id: squid-login
title: A proxy that asks who you are
goal: |
  In the lab machine, web-lab's back ends answer at `10.0.80.11`, `.12` and `.13`, and Squid lets the LAN in with `/etc/squid/conf.d/lan.conf`. Make the LAN log in: a client from `192.168.10.0/24` gets a `407` without a user name and password, and goes through as the user `carol` with the password `lab-pass-3`, checked by `basic_ncsa_auth` against `/etc/squid/passwd`, which its helper, running as `proxy`, can read. Squid's access log names the user. Leave Squid running.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; printf "%s\n" "acl lan src 192.168.10.0/24" "http_access allow lan" > /etc/squid/conf.d/lan.conf; systemctl start squid'
hints:
  - '`sudo htpasswd -c -b /etc/squid/passwd carol lab-pass-3`, then `sudo chown root:proxy /etc/squid/passwd` and `sudo chmod 640 /etc/squid/passwd`.'
  - '`auth_param basic program /usr/lib/squid/basic_ncsa_auth /etc/squid/passwd` before the ACL that needs it: `acl users proxy_auth REQUIRED`.'
  - '`http_access allow lan users`, in `lan.conf` instead of `allow lan`; then `sudo squid -k parse -d 0 && sudo systemctl reload squid`, and `curl -U carol:lab-pass-3 -x http://192.168.10.1:3128` from pc1.'
checks:
  - name: pc1 without a password gets a 407
    run: |
      lab run 'for i in $(seq 30); do s=$(ip netns exec pc1 curl -s -m 2 -o /dev/null -w "%{http_code}" -x http://192.168.10.1:3128 http://10.0.80.11/); [ "$s" = 407 ] && break; sleep 0.5; done; echo "$s"'
    expect: "407"
  - name: pc1 with a wrong password gets a 407
    run: |
      lab run 'ip netns exec pc1 curl -s -m 2 -o /dev/null -w "%{http_code}\n" -U carol:wrong -x http://192.168.10.1:3128 http://10.0.80.11/'
    expect: "407"
  - name: pc1 as carol reaches web1
    run: |
      lab run 'ip netns exec pc1 curl -s -m 2 -U carol:lab-pass-3 -x http://192.168.10.1:3128 http://10.0.80.11/ | head -n 1 | cut -d" " -f1-3'
    expect: web1 got GET
  - name: the access log names carol
    run: |
      lab run 'ip netns exec pc1 curl -s -m 2 -o /dev/null -U carol:lab-pass-3 -x http://192.168.10.1:3128 http://10.0.80.11/logged; for i in $(seq 20); do u=$(grep " http://10.0.80.11/logged " /var/log/squid/access.log | tail -n 1 | tr -s " " | cut -d" " -f8); [ -n "$u" ] && break; sleep 0.5; done; echo "$u"'
    expect: carol
solution: |
  lab run 'htpasswd -c -b /etc/squid/passwd carol lab-pass-3; chown root:proxy /etc/squid/passwd; chmod 640 /etc/squid/passwd; printf "%s\n" "auth_param basic program /usr/lib/squid/basic_ncsa_auth /etc/squid/passwd" "auth_param basic realm Lab proxy" "acl lan src 192.168.10.0/24" "acl users proxy_auth REQUIRED" "http_access allow lan users" > /etc/squid/conf.d/lan.conf; squid -k parse -d 0 && systemctl reload squid'
```
