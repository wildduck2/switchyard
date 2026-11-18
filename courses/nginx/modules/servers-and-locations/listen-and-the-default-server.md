---
id: listen-and-the-default-server
title: listen and the default server
summary: "A server block is a set of addresses and ports from its listen lines plus a set of names. Write listen with an address, a port, both or a UNIX socket, read the sockets nginx really opens with ss, and see why every address and port has a default server: the first one in the configuration unless default_server says otherwise, which makes the alphabetical order of conf.d files decide what unknown names get. Then route by the address a client connected to, and read the errors two defaults or two sets of socket options give."
minutes: 40
objectives:
  - Write `listen` with an address, a port, both, an IPv6 address or a UNIX socket, and say what a server with no `listen` gets
  - Read the listening sockets nginx opened with `ss`, and explain why a wildcard address collapses the others on its port into one socket
  - Say which server is the default for an address and port, fix one chosen by file order with `default_server`, and read `a duplicate default server`
  - Choose a server by the local address a client connected to, and say why servers on `*:80` stop answering on an address that has a server of its own
  - Set socket options once per address and port, and read `duplicate listen options`
sources:
  - title: "nginx: How nginx processes a request"
    url: https://nginx.org/en/docs/http/request_processing.html
  - title: "nginx: Module ngx_http_core_module (listen)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#listen
  - title: "nginx: Module ngx_http_core_module (server)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#server
  - title: "nginx: CHANGES (multipath in 1.29.7, the http2 parameter deprecated in 1.25.1)"
    url: https://nginx.org/en/CHANGES
resources:
  - title: "ss(8)"
    url: https://man7.org/linux/man-pages/man8/ss.8.html
    kind: reference
    note: "The socket statistics tool the lesson reads listening sockets with."
  - title: "socket(7): SO_REUSEADDR and SO_REUSEPORT"
    url: https://man7.org/linux/man-pages/man7/socket.7.html
    kind: reference
    note: "The socket options behind several listen parameters."
---

## A server is addresses and names

The Linux course's nginx lesson set up a few sites on Ubuntu's package. This module goes underneath: the exact rules nginx follows to pick a `server` block for a request, and then a `location` inside it.

[`server`](https://nginx.org/en/docs/http/ngx_http_core_module.html#server) opens a virtual server in the `http` context. The docs make a point of it: nginx has no separate kinds of virtual host, IP-based and name-based. A server is just the addresses and ports its `listen` lines accept connections on, and the names its `server_name` line lists. [How nginx processes a request](https://nginx.org/en/docs/http/request_processing.html) then works in that order: first the address and port the connection arrived on, then the name the request asks for, among the servers on that address and port only. This lesson is the first half.

The stock configuration has one server:

```console runnable
$ grep -n -E '^\s*(listen|server_name)' /etc/nginx/conf.d/default.conf
2:    listen       80;
3:    server_name  localhost;

$ ss -ltn 'sport = :80'
State  Recv-Q Send-Q Local Address:Port Peer Address:Port Process
LISTEN 0      511          0.0.0.0:80        0.0.0.0:*
```
<!-- capture: the two lines of default.conf and the one listening socket on port 80 -->

- **`grep -n -E '^\s*(listen|server_name)'`** prints the lines that start, after spaces, with either directive, with their line numbers. Comment lines start with `#` and are left out.
- **`ss -ltn 'sport = :80'`**: listening (`-l`) TCP (`-t`) sockets, with numbers instead of names (`-n`), whose source port is 80. Without `-p` it needs no `sudo`.
- **`0.0.0.0:80`**: port 80 on every IPv4 address of the machine. That is what `listen 80;` means: a port alone is the wildcard address, written `*:80` in the docs.
- **`Send-Q 511`**: on a listening socket, ss shows the backlog here, the queue of connections the kernel has accepted and nginx has not yet taken. 511 is `listen`'s default on Linux. `Recv-Q 0`: none are waiting now.

## The forms of listen

[`listen`](https://nginx.org/en/docs/http/ngx_http_core_module.html#listen) takes an address and a port, either one alone, or a UNIX socket path, then optional parameters. Its context is `server`, and a server may have as many `listen` lines as it needs.

| Line | Accepts connections on |
| --- | --- |
| `listen 80;` | port 80, every IPv4 address (`*:80`) |
| `listen 127.0.0.1;` | an address alone: port 80 on it |
| `listen 127.0.0.2:8093;` | that address and port |
| `listen example.test:8093;` | a host name, looked up once when the configuration loads (here in `/etc/hosts`) |
| `listen [::]:80;` | port 80, every IPv6 address; IPv6 addresses go in brackets |
| `listen [::1]:8093;` | the IPv6 loopback address |
| `listen unix:/run/nginx-lab.sock;` | a UNIX-domain socket, a file on disk |
| no `listen` at all | `*:80` when nginx runs as root, `*:8000` otherwise |

The `[::]` socket accepts IPv6 only: the `ipv6only` parameter is `on` by default (since 1.3.4), so a server that should answer on both families has two lines, `listen 80;` and `listen [::]:80;`. The lab's names resolve to 127.0.0.1 only, so this module stays on IPv4.

A server without `listen` is common in examples and easy to miss:

```console runnable
$ sudo tee /etc/nginx/conf.d/nolisten.conf > /dev/null <<'EOF'
> server {
>     server_name example.test;
>     default_type text/plain;
>     return 200 "no listen line: server_addr=$server_addr server_port=$server_port\n";
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -q '^no listen' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://example.test/
no listen line: server_addr=127.0.0.1 server_port=80

$ sudo rm /etc/nginx/conf.d/nolisten.conf; sudo nginx -s reload
```
<!-- capture: the server with no listen answers on port 80 -->

- **`return 200 "..."`** at server level answers every request to the server with that text; it is the simplest way to see which server answered, and [[rewrites-and-redirects]] covers it properly. `default_type text/plain;` labels the text, as [[serving-static-content]] showed.
- **`$server_addr`** and **`$server_port`** are the address and port of the server end of the connection.
- The master runs as root, so the server got `*:80`. The private nginx of [[installing-and-running]] runs as the learner and could not bind port 80, so there the same block would listen on 8000.

## The default server of an address and port

Each address and port that some `listen` names has a **default server**: the one whose `listen` line for it has the `default_server` parameter, or, when none has, the first server in the configuration that listens there. It answers every request on that address and port whose name no server there claims, and requests that carry no name at all. A second site on port 80:

```console runnable
$ sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name api.example.test;
>     default_type text/plain;
>     return 200 "api server\n";
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -qx 'api server' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for h in api.example.test localhost 127.0.0.1 shop.example.test; do printf '%-18s ' $h; curl -sS -m 10 --resolve $h:80:127.0.0.1 http://$h/ | grep -o -m 1 -e 'api server' -e '<title>[^<]*'; done
api.example.test   api server
localhost          <title>Welcome to nginx!
127.0.0.1          api server
shop.example.test  api server
```
<!-- capture: the four answers; 127.0.0.1 and shop.example.test get the api server -->

- **`--resolve $h:80:127.0.0.1`** makes curl connect to 127.0.0.1 for that name on port 80 without asking DNS or `/etc/hosts`, and still send the name in the `Host` header. It works for any name, listed in `/etc/hosts` or not.
- **`grep -o -m 1 -e 'api server' -e '<title>[^<]*'`** prints the first piece that matches either pattern: the API's text, or the `<title>` of the stock welcome page.
- **`localhost`** is the stock server's own name, so the stock server answered.
- **`127.0.0.1`** and **`shop.example.test`** match no name on port 80, so the default server answered, and it is the new API server.

Why the API? `include /etc/nginx/conf.d/*.conf` reads the files in alphabetical order, as [[the-configuration-language]] showed, and `api.conf` sorts before `default.conf`:

```console runnable
$ sudo nginx -T 2>/dev/null | grep -E '^# configuration file|^\s*(listen|server_name)'
# configuration file /etc/nginx/nginx.conf:
# configuration file /etc/nginx/mime.types:
# configuration file /etc/nginx/conf.d/api.conf:
    listen 80;
    server_name api.example.test;
# configuration file /etc/nginx/conf.d/default.conf:
    listen       80;
    server_name  localhost;
```
<!-- capture: api.conf comes before default.conf in the dump -->

The first server on `0.0.0.0:80` is now the API's, so adding a site changed what every unknown name sees. On a real host that means an IP scan, a misspelt name or an old DNS record pointing at the machine all land on whichever site's file sorts first. Say which server is the default instead of leaving it to file names:

```console runnable
$ sudo sed -i -E 's/^(\s*listen\s+80);/\1 default_server;/' /etc/nginx/conf.d/default.conf; grep -n -E '^\s*listen' /etc/nginx/conf.d/default.conf
2:    listen       80 default_server;

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://127.0.0.1/ 2>/dev/null | grep -q '<title>Welcome' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for h in api.example.test localhost 127.0.0.1 shop.example.test; do printf '%-18s ' $h; curl -sS -m 10 --resolve $h:80:127.0.0.1 http://$h/ | grep -o -m 1 -e 'api server' -e '<title>[^<]*'; done
api.example.test   api server
localhost          <title>Welcome to nginx!
127.0.0.1          <title>Welcome to nginx!
shop.example.test  <title>Welcome to nginx!
```
<!-- capture: with default_server the stock server takes the unknown names back -->

- **`sed -i -E 's/^(\s*listen\s+80);/\1 default_server;/'`** rewrites the line in place: `(\s*listen\s+80)` captures the line up to the `80`, whatever spaces it has, and `\1 default_server;` puts it back with the parameter before the semicolon.
- **`default_server`** belongs to the `listen` line, so it is the default for that address and port, not for the server as a whole. A server with `listen 80 default_server;` and `listen 8093;` is the default on port 80 and an ordinary server on 8093. Before 0.8.21 the parameter was spelled `default`.

Two servers cannot both claim it:

```console runnable
$ sudo sed -i 's/listen 80;/listen 80 default_server;/' /etc/nginx/conf.d/api.conf; sudo nginx -t
nginx: [emerg] a duplicate default server for 0.0.0.0:80 in /etc/nginx/conf.d/default.conf:2
nginx: configuration file /etc/nginx/nginx.conf test failed

$ sudo sed -i 's/listen 80 default_server;/listen 80;/' /etc/nginx/conf.d/api.conf; sudo nginx -t 2>&1 | tail -n 1
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: the error names the second default in file order, default.conf line 2 -->

The message names the address and port, `0.0.0.0:80`, and the second claim nginx read, here `default.conf` line 2, since `api.conf` was read first. The running nginx was never touched: a failed test changes nothing.

## Socket options belong to the address and port

Most of `listen`'s parameters are options of the listening socket, and there is one socket per address and port, shared by every server on it. So they may be written on any one of those servers' `listen` lines, but only once. `backlog=` sets the queue length ss showed as 511:

```console runnable
$ sudo sed -i 's/listen 80;/listen 80 backlog=1024;/' /etc/nginx/conf.d/api.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until ss -ltn 'sport = :80' | grep -q ' 1024 ' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ss -ltn 'sport = :80'
State  Recv-Q Send-Q Local Address:Port Peer Address:Port Process
LISTEN 0      1024         0.0.0.0:80        0.0.0.0:*

$ sudo sed -i -E 's/^(\s*listen\s+80 default_server);/\1 backlog=2048;/' /etc/nginx/conf.d/default.conf; sudo nginx -t 2>&1 | head -n 1
nginx: [emerg] duplicate listen options for 0.0.0.0:80 in /etc/nginx/conf.d/default.conf:2

$ sudo sed -i 's/ backlog=2048//' /etc/nginx/conf.d/default.conf; sudo sed -i 's/ backlog=1024//' /etc/nginx/conf.d/api.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: Send-Q becomes 1024 after the reload (the kernel caps it at net.core.somaxconn, 4096 on current kernels), then the duplicate options error -->

- The option written in `api.conf` changed the socket that the stock server, the default, uses too: the reload called `listen()` again on the same socket with the new length, and the kernel shows it at once.
- Writing a second set in `default.conf` is refused with **`duplicate listen options for 0.0.0.0:80`**, even though the two lines are in different servers.

The parameters, and where the course takes each up:

| Parameter | What it does | Where |
| --- | --- | --- |
| `default_server` | the default server for this address and port | this lesson |
| `ssl` | connections on this port speak TLS | [[tls-in-nginx]] |
| `http2` | HTTP/2 on this port; deprecated since 1.25.1 in favour of the `http2 on;` directive | [[http2-and-http3]] |
| `quic` | QUIC, for HTTP/3, on a UDP socket (1.25.0) | [[http2-and-http3]] |
| `proxy_protocol` | connections start with a PROXY protocol header from a load balancer in front | [[stream-tcp-and-udp]] |
| `backlog=` | the length of the accept queue; 511 on Linux, -1 on FreeBSD and macOS | this lesson, [[performance-tuning]] |
| `rcvbuf=`, `sndbuf=` | the socket's receive and send buffer sizes | [[performance-tuning]] |
| `deferred` | Linux's `TCP_DEFER_ACCEPT`: wake nginx only once the client has sent data | [[performance-tuning]] |
| `fastopen=` | TCP Fast Open, with the queue length for handshakes not yet done | [[performance-tuning]] |
| `reuseport` | a listening socket per worker, `SO_REUSEPORT`, the kernel spreading connections | [[performance-tuning]] |
| `so_keepalive=` | TCP keepalive probes on accepted connections | [[connections-and-limits]] |
| `multipath` | Multipath TCP, Linux 5.6 and later (1.29.7) | [[connections-and-limits]] |
| `ipv6only=` | whether a `[::]` socket also takes IPv4; `on` by default, set once at start | this lesson |
| `bind` | a `bind()` of its own for this address and port (next section) | this lesson |
| `setfib=`, `accept_filter=` | FreeBSD's routing table and accept filters; nothing on Linux | named only |

## Choosing by local address

A machine with several addresses can give each its own sites. The whole of 127.0.0.0/8 is the loopback on Linux, so 127.0.0.2 is a second address the node already has:

```console runnable
$ sudo tee /etc/nginx/conf.d/two.conf > /dev/null <<'EOF'
> server {
>     listen 127.0.0.2:80;
>     default_type text/plain;
>     return 200 "the 127.0.0.2 server: server_addr=$server_addr host=$host\n";
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://127.0.0.2/ 2>/dev/null | grep -q '127.0.0.2 server' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.2/; curl -sS -m 10 --resolve api.example.test:80:127.0.0.2 http://api.example.test/; curl -sS -m 10 http://api.example.test/
the 127.0.0.2 server: server_addr=127.0.0.2 host=127.0.0.2
the 127.0.0.2 server: server_addr=127.0.0.2 host=api.example.test
api server

$ ss -ltn 'sport = :80'
State  Recv-Q Send-Q Local Address:Port Peer Address:Port Process
LISTEN 0      511          0.0.0.0:80        0.0.0.0:*
```
<!-- capture: the 127.0.0.2 server answers for api.example.test too; still one socket on port 80 -->

- **A connection to 127.0.0.2 gets the new server, even for `api.example.test`.** nginx looks for a name only among the servers that listen on the address and port the connection came in on. On `127.0.0.2:80` that is one server, so it answers everything, whatever the name. The API server listens on `*:80`, and it does not count for an address that has servers of its own. This is the trap of adding one explicit address to one server: every `*:80` site stops answering on that address.
- **`$host`** is the name the request asked for; the next lesson but one takes it apart.
- **Still one socket.** When some server listens on the wildcard `*:80`, nginx binds only `*:80` and, for each connection, asks the kernel which local address it reached (`getsockname()`, one system call per connection). That is how `$server_addr` came out as 127.0.0.2.

The **`bind`** parameter asks for a separate `bind()` of that address and port instead. The socket-option parameters, `backlog`, `rcvbuf`, `sndbuf`, `deferred`, `fastopen`, `reuseport`, `so_keepalive`, `ipv6only`, `multipath`, `setfib` and `accept_filter`, force one too, since an option needs a socket of its own to live on.

On a port with no wildcard, every address gets its own socket anyway:

```console runnable
$ sudo tee /etc/nginx/conf.d/port8093.conf > /dev/null <<'EOF'
> server {
>     listen 127.0.0.2:8093;
>     default_type text/plain;
>     return 200 "8093 on 127.0.0.2\n";
> }
> server {
>     listen 127.0.0.3:8093;
>     default_type text/plain;
>     return 200 "8093 on 127.0.0.3\n";
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://127.0.0.3:8093/ 2>/dev/null | grep -q '127.0.0.3' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ss -ltn 'sport = :8093'; curl -sS -m 10 http://127.0.0.2:8093/; curl -sS -m 10 http://127.0.0.3:8093/; curl -sS -m 10 http://127.0.0.1:8093/
State  Recv-Q Send-Q Local Address:Port Peer Address:Port Process
LISTEN 0      511        127.0.0.2:8093      0.0.0.0:*
LISTEN 0      511        127.0.0.3:8093      0.0.0.0:*
8093 on 127.0.0.2
8093 on 127.0.0.3
curl: (7) Failed to connect to 127.0.0.1 port 8093 after 0 ms: Could not connect to server
```
<!-- capture: two sockets on 8093, and a refused connection on 127.0.0.1:8093 -->

Two sockets, one per address, and 127.0.0.1:8093 has none: the kernel refuses the connection before nginx sees it, which is curl's error 7.

```console runnable
$ sudo rm /etc/nginx/conf.d/two.conf /etc/nginx/conf.d/port8093.conf; sudo nginx -s reload
```

## A UNIX socket

A UNIX-domain socket is a file. nginx listens on one when something on the same machine talks to it, another proxy in front of it, say, and no TCP port should be open:

```console runnable
$ sudo tee /etc/nginx/conf.d/unix.conf > /dev/null <<'EOF'
> server {
>     listen unix:/run/nginx-lab.sock;
>     default_type text/plain;
>     return 200 "over a UNIX socket\n";
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ -S /run/nginx-lab.sock ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ls -l /run/nginx-lab.sock; curl -sS -m 10 --unix-socket /run/nginx-lab.sock http://example.test/
srw-rw-rw- 1 root root 0 Nov 16 12:00 /run/nginx-lab.sock
over a UNIX socket

$ sudo rm /etc/nginx/conf.d/unix.conf; sudo nginx -s reload
```
<!-- capture: the socket file's mode and owner, and the answer -->

- **`[ -S file ]`** is true when the file exists and is a socket; the loop waits for the new master to create it.
- **`srw-rw-rw-`**: `s` for a socket. The master created it as root and opened it to every user, so the learner can connect without `sudo`; connecting to a UNIX socket needs write permission on it.
- **`curl --unix-socket PATH`** connects to the socket instead of resolving the host; the URL still gives the path and the `Host` header.
- When the reload drops the socket from the configuration, the master closes it and deletes the file.

```mistakes
- **Leaving the default server to the order of conf.d files.** A new site whose file sorts first becomes the default for every unknown name. Put `default_server` on the server that should get them.
- **Thinking default_server belongs to a server.** It belongs to one address and port; a server can be the default on one port and not on another.
- **Adding `listen 192.0.2.10:80;` to one server.** Connections to that address now see only the servers that name it; the `*:80` servers stop answering there.
- **Writing backlog, reuseport or other socket options in two servers on the same port.** One socket, one set: `duplicate listen options`.
- **Expecting `listen 80;` to cover IPv6.** It is IPv4 only; add `listen [::]:80;`.
- **Forgetting that a server with no listen still listens.** It gets `*:80` as root, or `*:8000` when nginx runs as an ordinary user.
```

## Practice

```quiz
id: ld-default
question: "Two servers listen on port 80, none with default_server: the one in api.conf and the stock one in default.conf, both in conf.d. Which answers a request for an unknown name?"
options:
  - "The stock server, because its file is called default.conf"
  - text: "The api.conf server, because conf.d files are read in alphabetical order and the first server on the address and port is the default"
    correct: true
  - "Neither: nginx refuses the request with 404"
  - "The one whose server_name is shortest"
explain: "Without default_server, the first server in the configuration that listens on the address and port is its default."
```

```quiz
id: ld-per-port
question: "A server has listen 80 default_server; and listen 8093;. What is it?"
options:
  - "The default server on both ports"
  - text: "The default server on port 80, and an ordinary server on 8093"
    correct: true
  - "An error: default_server must be on every listen line"
  - "The default server on 8093 only"
explain: "default_server is a property of one address and port."
```

```quiz
id: ld-addr
question: "Server A has listen 80; and server_name shop.example.test;. Server B has listen 192.0.2.10:80; and no name. A client connects to 192.0.2.10 port 80 and asks for shop.example.test. Who answers?"
options:
  - "A, because its name matches"
  - text: "B, because only servers listening on 192.0.2.10:80 count for that connection"
    correct: true
  - "Neither; the request gets 400"
  - "Whichever is first in the configuration"
explain: "nginx picks the address and port first, then a name among the servers on it. B is alone there."
```

```quiz
id: ld-nolisten
question: "A server block has no listen line, and nginx runs as root. Where does it listen?"
options:
  - "Nowhere; the server is ignored"
  - text: "On *:80"
    correct: true
  - "On *:8000"
  - "On the first port another server uses"
explain: "*:80 with superuser privileges, *:8000 otherwise."
```

```quiz
id: ld-socket
question: "Servers on listen 80; and on listen 127.0.0.2:80; are both configured. How many sockets does nginx open on port 80?"
options:
  - text: "One, on 0.0.0.0:80; nginx finds the local address of each connection with getsockname()"
    correct: true
  - "Two, one per address"
  - "Two, one per server"
  - "None until a request arrives"
explain: "With a wildcard on the port, nginx binds only the wildcard, unless bind or a socket option asks for a socket of its own."
```

```task
id: ld-take-back
title: Take the default back
goal: |
  The setup writes `/etc/nginx/conf.d/admin.conf`, a server for `admin.example.test` on port 80 that answers `admin`, and leaves the stock server without `default_server`. Since `admin.conf` sorts before `default.conf`, every request for an unknown name, and every request to the bare address, now gets `admin`. Make the stock server in `default.conf` the default for port 80 again, without removing or renaming `admin.conf`, and reload. `admin.example.test` must still answer `admin`.
setup: |
  sudo rm -f /etc/nginx/conf.d/api.conf /etc/nginx/conf.d/two.conf /etc/nginx/conf.d/port8093.conf /etc/nginx/conf.d/unix.conf /etc/nginx/conf.d/nolisten.conf /etc/nginx/conf.d/status.conf
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      default_type text/plain;
      return 200 "admin\n";
  }
  EOF
  sudo sed -i -E 's/^(\s*listen\s+80)[^;]*;/\1;/' /etc/nginx/conf.d/default.conf
  sudo nginx -t && sudo nginx -s reload
hints:
  - "`curl -sS -m 10 http://127.0.0.1/` shows who the default is now."
  - "`default_server` goes on the `listen` line of the server that should be the default."
checks:
  - name: An unknown name gets the welcome page
    run: "r=$(curl -sS -m 10 --resolve nosuch.example.test:80:127.0.0.1 http://nosuch.example.test/ 2>&1); printf '%s\\n' \"$r\" | grep -o -m 1 '<title>[^<]*' || printf '%s\\n' \"$r\" | head -n 1"
    expect: "<title>Welcome to nginx!"
    within: 30
  - name: The bare address gets it too
    run: "r=$(curl -sS -m 10 http://127.0.0.1/ 2>&1); printf '%s\\n' \"$r\" | grep -o -m 1 '<title>[^<]*' || printf '%s\\n' \"$r\" | head -n 1"
    expect: "<title>Welcome to nginx!"
  - name: admin.example.test still answers admin
    run: curl -sS -m 10 http://admin.example.test/ 2>&1 | head -c 200
    expect: admin
  - name: admin.conf is still there
    run: ls /etc/nginx/conf.d/admin.conf 2>&1
    expect: /etc/nginx/conf.d/admin.conf
solution: |
  sudo sed -i -E 's/^(\s*listen\s+80);/\1 default_server;/' /etc/nginx/conf.d/default.conf
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ld-own-address
title: An address of its own
goal: |
  Write `/etc/nginx/conf.d/status.conf` with a server that answers `status` to every request on 127.0.0.2 port 80, whatever name it asks for, and reload. Requests to 127.0.0.1 must not reach it. (The setup removes the last task's `admin.conf`, so the stock server is alone on `*:80`.)
setup: |
  sudo rm -f /etc/nginx/conf.d/status.conf /etc/nginx/conf.d/admin.conf /etc/nginx/conf.d/api.conf /etc/nginx/conf.d/two.conf /etc/nginx/conf.d/port8093.conf /etc/nginx/conf.d/unix.conf /etc/nginx/conf.d/nolisten.conf
  sudo nginx -t && sudo nginx -s reload
hints:
  - "`listen 127.0.0.2:80;` and `return 200 \"status\\n\";`"
  - "A server alone on an address and port answers every name there."
checks:
  - name: 127.0.0.2 answers status
    run: curl -sS -m 10 http://127.0.0.2/ 2>&1 | head -c 200
    expect: status
    within: 30
  - name: Any name on 127.0.0.2 answers status
    run: curl -sS -m 10 --resolve shop.example.test:80:127.0.0.2 http://shop.example.test/ 2>&1 | head -c 200
    expect: status
  - name: 127.0.0.1 does not answer status
    run: curl -sS -m 10 http://127.0.0.1/ 2>&1 | grep -c -x status
    expect: "0"
  - name: The welcome page still answers on 127.0.0.1
    run: "r=$(curl -sS -m 10 http://127.0.0.1/ 2>&1); printf '%s\\n' \"$r\" | grep -o -m 1 '<title>[^<]*' || printf '%s\\n' \"$r\" | head -n 1"
    expect: "<title>Welcome to nginx!"
solution: |
  sudo tee /etc/nginx/conf.d/status.conf > /dev/null <<'EOF'
  server {
      listen 127.0.0.2:80;
      default_type text/plain;
      return 200 "status\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
