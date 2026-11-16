---
id: how-stream-works
title: "How nginx handles TCP and UDP"
summary: "The stream module carries the bytes of any TCP or UDP protocol, with no requests, no locations and no idea what the bytes mean. Find it in nginx -V, give it a stream block beside http, proxy a port to the lab's echo server and log the session, follow a session through its seven phases, see that return in stream runs after allow and deny (the opposite of http), and read every listen parameter and core directive."
minutes: 40
objectives:
  - "Find the stream and mail modules in `nginx -V` and say when a build needs `load_module` for them"
  - "Put a `stream` block in the main context and proxy a TCP port to a back end"
  - "Read a session log line and the two connections a proxied session makes"
  - "Name the seven phases of a stream session and the modules that act in each"
  - "Explain why `return` in stream runs after `allow` and `deny`, unlike `return` in http"
  - "Read the parameters of the stream `listen` directive and the core directives of `stream` and `server`"
sources:
  - title: "nginx: TCP and UDP load balancing, how nginx processes a TCP/UDP session"
    url: https://nginx.org/en/docs/stream/stream_processing.html
  - title: "nginx: Module ngx_stream_core_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_core_module.html
  - title: "nginx: Module ngx_stream_proxy_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_proxy_module.html
  - title: "nginx: Module ngx_stream_return_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_return_module.html
  - title: "nginx: CHANGES"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: ngx_stream_core_module.c (the phase handlers)"
    url: https://github.com/nginx/nginx/blob/master/src/stream/ngx_stream_core_module.c
resources:
  - title: "nginx: Building nginx from Sources (--with-stream, --with-mail)"
    url: https://nginx.org/en/docs/configure.html
    kind: reference
    note: Every configure option, including the =dynamic forms of stream and mail.
---

## Bytes, not requests

Everything so far in this course has been HTTP: requests with a method, a URI and headers, matched to a `location`, answered with a status. Plenty of traffic is not HTTP. A database client speaks PostgreSQL's or MySQL's own protocol, a mail client speaks IMAP, a game speaks something its authors made up, DNS goes over UDP, and a TLS connection carries anything at all inside. The **stream module** proxies those. It accepts a TCP connection, or a flow of UDP datagrams, connects to a back end, and copies bytes in both directions until one side is done. It does not parse what it carries, so it has no requests, no URIs, no headers and no `location` blocks: everything in a stream `server` applies to the whole **session**, which is one client connection (or one client's datagrams) from start to end.

The module arrived in 1.9.0 for TCP; UDP followed in 1.9.13 ("Feature: UDP support in the stream module.", CHANGES). It has its own copies of many http modules: upstream groups and balancing, access rules, connection limits, `map`, `geo`, `split_clients`, `set`, logging, realip, TLS. This module goes through them, plus the one piece of nginx that does speak the protocols it proxies, the **mail proxy**, in [the last lesson](limits-logs-and-mail).

## Is it in your nginx?

Stream and mail are not part of a default build from source: `./configure` leaves them out unless asked. nginx.org's packages ask:

```console runnable
$ nginx -V 2>&1 | tr ' ' '\n' | grep -E '^--with-(stream|mail)'
--with-mail
--with-mail_ssl_module
--with-stream
--with-stream_realip_module
--with-stream_ssl_module
--with-stream_ssl_preread_module
```

`nginx -V` prints the configure arguments on one long line on stderr; `2>&1` sends them into the pipe, `tr` puts each on a line and `grep -E` keeps the six that matter here:

| Argument | What it builds in |
| --- | --- |
| `--with-stream` | The `stream` block and its default modules: core, proxy, upstream (with hash, least_conn, random and zone), access, limit_conn, log, map, geo, split_clients, set, return and pass |
| `--with-stream_realip_module` | `set_real_ip_from` for clients behind the PROXY protocol ([lesson 5](proxy-protocol-tls-and-pass)) |
| `--with-stream_ssl_module` | TLS termination in stream: `listen ... ssl`, `ssl_certificate` and the rest |
| `--with-stream_ssl_preread_module` | `ssl_preread`, which reads the TLS ClientHello without decrypting anything ([lesson 4](ssl-preread-and-sni-routing)) |
| `--with-mail` | The `mail` block: IMAP, POP3 and SMTP proxying |
| `--with-mail_ssl_module` | TLS and STARTTLS in the mail proxy |

None of them says `=dynamic`, so all are compiled into `/usr/sbin/nginx` itself and need no `load_module` line. A build made with `--with-stream=dynamic` instead (some distributions do this) ships the module as `ngx_stream_module.so`, and its `nginx.conf` must start with `load_module modules/ngx_stream_module.so;` before any `stream` block parses; [[modules-and-building-from-source]] covers the difference. The lab does have stream modules that are dynamic: the ones from separate packages.

```console runnable
$ ls /usr/lib/nginx/modules/ | grep stream
ngx_stream_geoip_module-debug.so
ngx_stream_geoip_module.so
ngx_stream_js_module-debug.so
ngx_stream_js_module.so
```
<!-- capture: the stream .so files the njs and geoip packages install; the -debug copies match nginx-debug -->

`ngx_stream_js_module.so` is njs for stream, installed but not loaded; a configuration that uses `js_access`, `js_preread` or `js_filter` in stream starts with `load_module modules/ngx_stream_js_module.so;`, and [[njs-scripting]] does exactly that. The `-debug` copies are for `nginx-debug`, the binary built with the debug log.

## A stream block

`stream` is a block of the **main** context, beside `http`, never inside it. The stock `nginx.conf` ends with the `http` block, and its `include /etc/nginx/conf.d/*.conf;` is inside that block, so a file in `conf.d` cannot hold a `stream` block. As in [[variables-and-maps]], this module keeps the stream configuration in `/etc/nginx/stream.conf` and includes it at the end of `nginx.conf`, outside `http`:

```console runnable
$ grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null; tail -n 3 /etc/nginx/nginx.conf
    include /etc/nginx/conf.d/*.conf;
}
include /etc/nginx/stream.conf;
```
<!-- capture: the last lines of nginx.conf, the include after the http block's brace -->

`grep -q` looks for the exact line and `||` adds it only when it is missing, so running it twice adds one line. `tail -n 3` shows it after the `http` block's closing brace. The reset between lessons puts `nginx.conf` back, so every lesson in this module starts with this command.

The lab's TCP echo servers are the back ends. Each sends back every line it receives with its own name in front:

```console runnable
$ nlab tcp
tcp1..tcp3 on tcp://127.0.0.1:9101-9103
```

Now the stream configuration: one server on port 8092 that passes every connection to `tcp1`, and a log of the sessions.

```sh runnable
sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
stream {
    log_format session '$remote_addr:$remote_port [$time_local] $protocol $status '
                       '$bytes_sent $bytes_received $session_time "$upstream_addr"';
    access_log /var/log/nginx/stream.log session;

    server {
        listen     127.0.0.1:8092;
        proxy_pass 127.0.0.1:9101;
    }
}
EOF
```

- **`stream { }`** holds everything for TCP and UDP. The http block's directives (`location`, `root`, `add_header`) do not exist here.
- **`log_format`** and **`access_log`** come from the stream log module ([[logging]] taught them). Stream has no default log at all and no `combined` format: without these two lines, sessions are not logged anywhere. The variables are stream ones: `$protocol` is `TCP` or `UDP`, `$status` the outcome of the session, `$bytes_sent` and `$bytes_received` the bytes to and from the client, `$session_time` its length in seconds with milliseconds, and `$upstream_addr` the back end it reached.
- **`server { }`** in stream has no `server_name` by default: until 1.25.5, the address and port alone chose the server.
- **`listen 127.0.0.1:8092;`** listens on TCP on that address and port. A bare port, `listen 8092;`, listens on every address.
- **`proxy_pass 127.0.0.1:9101;`** connects to that address for every session and copies bytes both ways. In stream it takes an address, `host:port` or `unix:/path`, or the name of an upstream group, and never a URL: `proxy_pass http://...` fails `nginx -t`.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until ss -Hltn 'sport = :8092' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; printf 'hello\nworld\n' | nc -q 1 -w 5 127.0.0.1 8092
tcp1: hello
tcp1: world
```

- The loop waits, at most ten seconds, until something listens on 8092: `ss -Hltn` lists listening TCP sockets (`-l`, `-t`) with numeric ports (`-n`) and no header (`-H`), and the filter `sport = :8092` keeps the one on that port. The master opens it while it reloads, a moment after `nginx -s reload` returns.
- **`nc`** is netcat: it connects to 127.0.0.1 port 8092, sends what it reads on its input, and prints what comes back. `-q 1` makes it wait one second after the end of its input before it closes, which gives the answer time to arrive, and `-w 5` gives up on a connection that is idle for five seconds.
- `tcp1: hello` and `tcp1: world`: each line went through nginx to `tcp1` and came back with its name in front.

Two TCP connections carried that conversation, and each end saw only its own:

```console runnable
$ tail -n 1 /var/log/nginx/stream.log; tail -n 3 /var/lib/nlab/log/tcp1.log
127.0.0.1:41896 [16/Nov/2026:10:12:03 +0000] TCP 200 24 12 1.004 "127.0.0.1:9101"
tcp1 listening on tcp://127.0.0.1:9101
tcp1 connection from 127.0.0.1:52110
tcp1 closed 127.0.0.1:52110
```
<!-- capture: the client port and the port nginx used towards tcp1 differ; 24 bytes out and 12 in; about one second -->

- **nginx's line**: the client connected from port 41896; `TCP 200` is a session that ended normally; 24 bytes went back to the client (`tcp1: hello` and `tcp1: world`, 12 each with their newlines) and 12 came from it (`hello` and `world` with theirs); it lasted about one second, the time `nc` waited; the back end was `127.0.0.1:9101`.
- **`tcp1`'s log** (the lab keeps each nlab service's log in `/var/lib/nlab/log/`): its client was `127.0.0.1:52110`, a port nginx picked for its own connection to the back end. The echo server never learns the real client's address or port. That is true of every TCP proxy, and [lesson 5](proxy-protocol-tls-and-pass) fixes it with the PROXY protocol.

## The seven phases of a session

A stream session goes through fixed phases, in this order, as [How nginx processes a TCP/UDP session](https://nginx.org/en/docs/stream/stream_processing.html) lists them:

| Phase | What happens | Who acts there |
| --- | --- | --- |
| **Post-accept** | The first phase after the connection is accepted | realip: `set_real_ip_from` replaces the client address with the one in a PROXY protocol header |
| **Pre-access** | A preliminary check | limit_conn (`limit_conn`), set (`set`) |
| **Access** | Who may connect, before any data is processed | access (`allow`, `deny`); njs `js_access` |
| **SSL** | TLS termination | ssl (`listen ... ssl`, `ssl_certificate`) |
| **Preread** | Reads the first bytes into the preread buffer so a module can look at them before anything is done with them | ssl_preread (`ssl_preread on`); njs `js_preread` |
| **Content** | "Mandatory phase where data is actually processed, usually proxied to upstream servers, or a specified value is returned to a client" | proxy (`proxy_pass`), return (`return`), pass (`pass`); njs `js_filter` |
| **Log** | Records the result of the session | log (`access_log`) |

Compared with the eleven phases of an http request ([[rewrites-and-redirects]] walked through them), there is no rewrite phase and no location matching, because there is nothing to rewrite or match: no URI. A server has one content handler, chosen by which of `proxy_pass`, `return` or `pass` it contains. Since 1.27.1 ("Change: now the stream module handler is not mandatory.") `nginx -t` accepts a server with none of them; a session that reaches the content phase of such a server is closed with status 500, as the source's content phase handler shows.

### return runs after allow and deny

In http, `return` belongs to the rewrite phase, which comes **before** the access phase, so a location with `deny all;` and `return 200 ...;` answers everyone ([[access-control-and-auth]] showed it). The stream [`return`](https://nginx.org/en/docs/stream/ngx_stream_return_module.html) module (1.11.2) is a content handler: it sends its value "to the client and then" closes the connection, in the content phase, **after** the access phase. So in stream, `allow` and `deny` protect a `return` the way you would expect. A second server tries it:

```sh runnable
sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
stream {
    log_format session '$remote_addr:$remote_port [$time_local] $protocol $status '
                       '$bytes_sent $bytes_received $session_time "$upstream_addr"';
    access_log /var/log/nginx/stream.log session;

    server {
        listen     127.0.0.1:8092;
        proxy_pass 127.0.0.1:9101;
    }

    server {
        listen 127.0.0.1:8093;
        allow  127.0.0.2;
        deny   all;
        return "staff only, and you are $remote_addr\n";
    }
}
EOF
```

- **`allow 127.0.0.2; deny all;`** let in only clients from 127.0.0.2, first match wins, as in http. The whole 127.0.0.0/8 network belongs to the loopback interface on Linux, so the machine can be a client from 127.0.0.2 as well as from 127.0.0.1.
- **`return "staff only, and you are $remote_addr\n";`** sends the text, with variables expanded and `\n` as a newline, and closes. The value is the only parameter: there is no status code, because there is no HTTP to put one in.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until ss -Hltn 'sport = :8093' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; nc -q 1 -w 5 127.0.0.1 8093 < /dev/null | wc -c; nc -s 127.0.0.2 -q 1 -w 5 127.0.0.1 8093 < /dev/null
0
staff only, and you are 127.0.0.2
```

- `nginx -t -q` tests quietly: it prints only errors, and its exit status still decides whether `&&` reloads.
- `< /dev/null` gives `nc` an empty input, so it sends nothing and only reads.
- The first client, from 127.0.0.1, got **0** bytes (`wc -c` counts them): the access phase refused it and nginx closed the connection. There is no 403 page in stream; a refused client just sees the connection close.
- **`-s 127.0.0.2`** makes `nc` use that source address, which the rules allow, and the content phase ran `return`.

```console runnable
$ grep 'forbidden' /var/log/nginx/error.log | tail -n 1; tail -n 2 /var/log/nginx/stream.log
2026/11/16 10:14:20 [error] 2210#2210: *12 access forbidden by rule while initializing session, client: 127.0.0.1, server: 127.0.0.1:8093
127.0.0.1:52344 [16/Nov/2026:10:14:20 +0000] TCP 403 0 0 0.000 "-"
127.0.0.2:40688 [16/Nov/2026:10:14:20 +0000] TCP 200 34 0 0.000 "-"
```
<!-- capture: the error line's client and server fields, the 403 then the 200 with 34 bytes -->

- The error line has the stream context at its end: `while initializing session` is what nginx was doing (post-accept, pre-access and access all run under that name), `client:` the address, `server:` the address and port it connected to. `*12` is the connection number.
- `TCP 403` is the refused session: in stream, `$status` borrows HTTP's numbers, 200 for a session that ended normally, 400 for client data nginx could not parse, 403 for access refused, 500 for an internal error, 502 when no back end could be reached and 503 when a limit refused it.
- `"-"` is how the log writes an empty variable: neither session went to a back end.

`set` (pre-access) and `limit_conn` (pre-access) also run before `allow` and `deny`; realip runs before all of them, so the rules see the address from a PROXY protocol header when one is trusted.

## listen in stream

The stream [`listen`](https://nginx.org/en/docs/stream/ngx_stream_core_module.html#listen) directive, in `server`:

`listen address:port [default_server] [ssl] [udp] [proxy_protocol] [setfib=number] [fastopen=number] [backlog=number] [rcvbuf=size] [sndbuf=size] [accept_filter=filter] [deferred] [bind] [ipv6only=on|off] [reuseport] [multipath] [so_keepalive=on|off|[keepidle]:[keepintvl]:[keepcnt]];`

| Part | Meaning | Since |
| --- | --- | --- |
| `address:port` | An IPv4 address, `[IPv6]`, or `*`/a bare port for every address; also `unix:/path` | |
| port range, `listen 127.0.0.1:12345-12399;` | One server on every port of the range | 1.15.10 |
| `default_server` | The server for this address and port when no `server_name` matches | 1.25.5 |
| `ssl` | TLS on these connections, with the stream ssl module's certificates ([lesson 5](proxy-protocol-tls-and-pass)) | |
| `udp` | A UDP socket instead of TCP ([lesson 3](udp-and-dns)) | 1.9.13 |
| `proxy_protocol` | Every connection must start with a PROXY protocol header (version 2 too since 1.13.11) | 1.11.4 |
| `reuseport` | A socket per worker; the kernel spreads connections, and keeps each UDP client on one worker | 1.9.1 |
| `backlog=` | The queue of accepted connections not yet taken by a worker: 511 on Linux | 1.9.2 |
| `rcvbuf=`, `sndbuf=` | The socket's receive and send buffer sizes | 1.11.13 |
| `fastopen=` | TCP Fast Open with that queue length | 1.21.0 |
| `deferred` | Linux's `TCP_DEFER_ACCEPT`: wake a worker only when data arrives; `accept_filter=` (FreeBSD, NetBSD) and `setfib=` (FreeBSD) are the BSD counterparts | 1.25.5 |
| `bind` | A separate `bind()` for this address even when a wildcard listen covers the port | |
| `ipv6only=` | Whether an IPv6 wildcard socket also takes IPv4 | |
| `multipath` | Multipath TCP (MPTCP) | 1.29.7 |
| `so_keepalive=` | TCP keepalive probes on client connections | |

A server may have several `listen` lines, TCP and UDP together (`listen 53; listen 53 udp;`). The docs add: "Before version 1.25.5, different servers must listen on different address:port pairs." Since 1.25.5 several servers may share one, told apart by `server_name` ([lesson 4](ssl-preread-and-sni-routing)).

## The core directives

The rest of the [core module](https://nginx.org/en/docs/stream/ngx_stream_core_module.html), each in the lesson that uses it:

| Directive | Default | Context | What it sets | Since |
| --- | --- | --- | --- | --- |
| `stream { ... }` | | main | The stream configuration | 1.9.0 |
| `server { ... }` | | stream | One virtual server | |
| `server_name name ...;` | `""` | server | Names matched against TLS SNI ([lesson 4](ssl-preread-and-sni-routing)) | 1.25.5 |
| `server_names_hash_bucket_size`, `server_names_hash_max_size` | 32, 64 or 128; 512 | stream | The names' hash table ([lesson 4](ssl-preread-and-sni-routing)) | 1.25.5 |
| `preread_buffer_size size;` | `16k` | stream, server | How much the preread phase reads ([lesson 4](ssl-preread-and-sni-routing)) | 1.11.5 |
| `preread_timeout time;` | `30s` | stream, server | How long it waits for that data | 1.11.5 |
| `proxy_protocol_timeout time;` | `30s` | stream, server | How long to wait for a whole PROXY header ([lesson 5](proxy-protocol-tls-and-pass)) | 1.11.4 |
| `resolver address ...;`, `resolver_timeout time;` | none; `30s` | stream, server | The DNS server for names nginx resolves while running ([lesson 2](tcp-proxying-and-balancing)) | 1.11.3 |
| `tcp_nodelay on \| off;` | `on` | stream, server | `TCP_NODELAY` on the client's and the back end's connections, so small writes go out at once | 1.9.4 |
| `variables_hash_bucket_size size;`, `variables_hash_max_size size;` | `64`; `1024` | stream | The variables' hash table | 1.11.2 |

`tcp_nodelay on` is right for a proxy: nginx writes what it read as soon as it read it, and Nagle's algorithm would hold small pieces back waiting for an acknowledgement. The variables hash sizes matter only if `nginx -t` asks for bigger ones, as the http twins do.

```mistakes
- **A `stream` block in `conf.d/`.** That directory is included inside `http`, and `nginx -t` says `"stream" directive is not allowed here`. Put it in the main context, in `nginx.conf` or a file included at its top level.
- **A URL in a stream `proxy_pass`.** Stream takes `host:port`, `unix:` or a group name; there is no scheme, because there is no HTTP.
- **Looking for `location` in stream.** There are no requests to match; everything in a `server` applies to the whole session.
- **Expecting sessions in a log without saying so.** Stream has no default log and no `combined` format: define a `log_format` and an `access_log`.
- **Expecting `return` to skip `deny`, as in http.** In stream `return` is the content phase and runs after the access rules.
- **Reading the client's address in the back end's log.** The back end sees nginx's own connection, from nginx's own port.
```

## Practice

```quiz
id: sw-where
question: "Where can a `stream { }` block go in the lab's nginx?"
options:
  - text: "In the main context: in `nginx.conf` or in a file included outside the `http` block"
    correct: true
  - text: "In a file in `/etc/nginx/conf.d/`"
    why: "That directory is included inside `http`."
  - text: "Inside `http { }`, beside the servers"
    why: "stream is a sibling of http, not a child."
  - "Only in a private nginx started with `-p`"
explain: "The lab appends `include /etc/nginx/stream.conf;` after the http block's closing brace."
```

```quiz
id: sw-load-module
question: "`nginx -V` lists `--with-stream` with no `=dynamic`. What must `nginx.conf` contain before a `stream` block?"
options:
  - "`load_module modules/ngx_stream_module.so;`"
  - text: "Nothing: the module is compiled into the binary"
    correct: true
  - "`include modules-enabled/*.conf;`"
  - "`stream on;` in the main context"
explain: "Only a build with `--with-stream=dynamic` needs `load_module` for it; njs for stream is dynamic in the lab and does need it."
```

```quiz
id: sw-two-connections
question: "A client at 192.0.2.10 connects to a stream server that proxies to a database at 192.0.2.20. Which address does the database see as its client?"
options:
  - "192.0.2.10, because stream is transparent"
  - text: "nginx's own address, from a port nginx chose"
    correct: true
  - "192.0.2.10, but only for UDP"
  - "No address: proxied connections are anonymous"
explain: "There are two TCP connections; the back end sees nginx. The PROXY protocol or proxy_bind transparent carry the client's address."
```

```quiz
id: sw-return-phase
question: "A stream server has `deny all;` and `return \"hello\\n\";`. What does a client get?"
options:
  - text: "Nothing: the access phase closes the connection before the content phase runs `return`"
    correct: true
  - text: "`hello`, because `return` runs before the access rules"
    why: "That is http, where return belongs to the rewrite phase."
  - "A 403 page"
  - "`nginx -t` refuses the combination"
explain: "In stream, return is a content handler, and content comes after access."
```

```quiz
id: sw-phases
question: "Which phase comes first in a stream session?"
options:
  - "Access"
  - "Preread"
  - text: "Post-accept, where realip replaces the client address"
    correct: true
  - "SSL"
explain: "Post-accept, pre-access, access, SSL, preread, content, log."
```

```quiz
id: sw-status
question: "A stream log line says `TCP 403 0 0 0.000 \"-\"`. What happened?"
options:
  - "The back end answered with a 403 page"
  - text: "An `allow`/`deny` rule refused the client and nginx closed the connection"
    correct: true
  - "The back end could not be reached"
  - "A connection limit refused the client"
explain: "502 is an unreachable back end and 503 a limit; stream borrows HTTP's numbers but sends nothing."
```

```quiz
id: sw-listen-shared
question: "Before which version did every stream server need its own address and port?"
options:
  - "1.9.13"
  - "1.15.10"
  - text: "1.25.5, which added server_name and virtual servers to stream"
    correct: true
  - "1.31.0"
explain: "1.25.5 also added default_server, deferred, accept_filter and setfib to the stream listen."
```

```task
id: sw-first-proxy
title: A logged TCP proxy
goal: |
  `/etc/nginx/nginx.conf` includes `/etc/nginx/stream.conf`, and the echo servers run (the setup makes sure of both). Write `/etc/nginx/stream.conf` with a `stream` block that:

  - defines a log format named `lab` that is exactly `'$protocol $status "$upstream_addr"'`, and logs every session with it to `/var/log/nginx/stream-lab.log`;
  - has one server that listens on 127.0.0.1:8094 and passes every connection to `tcp2`, 127.0.0.1:9102.

  Test and reload.
setup: |
  nlab tcp > /dev/null
  grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
  [ -f /etc/nginx/stream.conf ] || printf 'stream {\n}\n' | sudo tee /etc/nginx/stream.conf > /dev/null
  sudo nginx -t -q && sudo nginx -s reload
hints:
  - "`log_format lab '$protocol $status \"$upstream_addr\"';` and `access_log /var/log/nginx/stream-lab.log lab;` go directly in `stream { }`."
  - "The server needs `listen 127.0.0.1:8094;` and `proxy_pass 127.0.0.1:9102;`. Test it with `printf 'ping\\n' | nc -q 1 -w 5 127.0.0.1 8094`."
checks:
  - name: 8094 reaches tcp2
    run: printf 'ping\n' | nc -q 1 -w 5 127.0.0.1 8094 2>&1 | head -n 1
    expect: "tcp2: ping"
    within: 30
  - name: the session is logged in the lab format
    run: |
      printf 'ping\n' | nc -q 1 -w 5 127.0.0.1 8094 > /dev/null 2>&1
      i=0; until tail -n 1 /var/log/nginx/stream-lab.log 2>/dev/null | grep -q '^TCP 200 "127.0.0.1:9102"$' || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done
      tail -n 1 /var/log/nginx/stream-lab.log 2>&1
    expect: 'TCP 200 "127.0.0.1:9102"'
solution: |
  sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
  stream {
      log_format lab '$protocol $status "$upstream_addr"';
      access_log /var/log/nginx/stream-lab.log lab;

      server {
          listen     127.0.0.1:8094;
          proxy_pass 127.0.0.1:9102;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: sw-staff-only
title: A greeting only some clients get
goal: |
  Add a second server to `/etc/nginx/stream.conf` (keep what is there) that listens on 127.0.0.1:8095 and answers `hello from stream`, then a newline, to clients from 127.0.0.3, and closes. Every other client gets the connection closed with nothing sent. Reload.
setup: |
  nlab tcp > /dev/null
  grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
  [ -f /etc/nginx/stream.conf ] || printf 'stream {\n}\n' | sudo tee /etc/nginx/stream.conf > /dev/null
  sudo nginx -t -q && sudo nginx -s reload
hints:
  - "`allow 127.0.0.3; deny all;` and `return \"hello from stream\\n\";` in one server: in stream the rules run before `return`."
  - "Try it with `nc -s 127.0.0.3 -q 1 -w 5 127.0.0.1 8095 < /dev/null`."
checks:
  - name: 127.0.0.3 gets the greeting
    run: nc -s 127.0.0.3 -q 1 -w 5 127.0.0.1 8095 < /dev/null 2>&1 | head -n 1
    expect: "hello from stream"
    within: 30
  - name: 127.0.0.1 gets nothing
    run: |
      echo "bytes: $(nc -q 1 -w 5 127.0.0.1 8095 < /dev/null 2>/dev/null | wc -c | tr -d ' ')"
    expect: "bytes: 0"
  - name: 127.0.0.4 gets nothing
    run: |
      echo "bytes: $(nc -s 127.0.0.4 -q 1 -w 5 127.0.0.1 8095 < /dev/null 2>/dev/null | wc -c | tr -d ' ')"
    expect: "bytes: 0"
solution: |
  sudo sed -i '$d' /etc/nginx/stream.conf
  sudo tee -a /etc/nginx/stream.conf > /dev/null <<'EOF'

      server {
          listen 127.0.0.1:8095;
          allow  127.0.0.3;
          deny   all;
          return "hello from stream\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
