---
id: the-tunnel-module
title: "CONNECT and the tunnel module"
summary: "Since 1.31.0 nginx can be a forward proxy: the tunnel module answers HTTP/1.1 CONNECT requests and joins the client to the host and port it names, then copies bytes both ways, the way browsers reach HTTPS sites through a company proxy. Send HTTPS and plain HTTP through a tunnel, see what nginx can and cannot see inside it, refuse a plain-HTTP proxy request, restrict where tunnels may go with maps on $host and $request_port, pin a tunnel to a fixed group that fails over, close idle tunnels, and know the NGINX Plus-only checks on the address itself."
minutes: 45
objectives:
  - "Explain what a CONNECT request asks for, and how a forward proxy differs from a reverse proxy"
  - "Run a forward proxy with `tunnel_pass` and a `resolver`, and send HTTPS and plain HTTP through it with `curl -x` and `-p`"
  - "Read a tunnel in the access log, and say what nginx sees of the traffic inside it"
  - "Restrict tunnels to allowed hosts and ports with `map` on `$host` and `$request_port`, and know why that is required, not optional"
  - "Send every tunnel to a fixed address or `upstream` group, fail over with `tunnel_next_upstream`, and close idle tunnels with `tunnel_read_timeout`"
  - "Set `tunnel_bind`, `tunnel_buffer_size` and the other tunnel directives, and name the NGINX Plus-only `tunnel_allow_upstream`, `tunnel_bind_dynamic` and `denied`"
sources:
  - title: "nginx: ngx_http_tunnel_module"
    url: https://nginx.org/en/docs/http/ngx_http_tunnel_module.html
  - title: "nginx: CHANGES (the tunnel module, 1.31.0; tunnel socket buffers, 1.31.3)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx: configure (--without-http_tunnel_module)"
    url: https://nginx.org/en/docs/configure.html
  - title: "nginx: $request_port and $host"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#var_request_port
  - title: "nginx: map and its hostnames parameter"
    url: https://nginx.org/en/docs/http/ngx_http_map_module.html#map
  - title: "RFC 9110 section 9.3.6: CONNECT"
    url: https://www.rfc-editor.org/rfc/rfc9110#section-9.3.6
  - title: "curl man page: -x, -p and %{http_connect}"
    url: https://curl.se/docs/manpage.html
  - title: "nginx source: ngx_http_tunnel_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_tunnel_module.c
  - title: "nginx source: ngx_http_request.c (CONNECT only over HTTP/1.1, only where tunnel_pass is)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.c
  - title: "nginx source: ngx_http_parse.c (the CONNECT request line)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_parse.c
---

## Forward proxies and CONNECT

Every proxy so far in this course has been a **reverse proxy**: it stands in front of servers, and clients think it is the server. A **forward proxy** stands in front of clients: a company network, a CI runner, a container that may only reach the internet through one controlled exit. The client knows the proxy is there, and asks it to fetch things for it.

For HTTPS, a proxy cannot fetch anything: the client wants TLS with the real site, end to end. So it asks for a **tunnel** instead, with the CONNECT method of [RFC 9110](https://www.rfc-editor.org/rfc/rfc9110#section-9.3.6): "The CONNECT method requests that the recipient establish a tunnel to the destination origin server identified by the request target and, if successful, thereafter restrict its behavior to blind forwarding of data, in both directions, until the tunnel is closed." The request target is only a host and a port, `CONNECT server.example.com:443 HTTP/1.1`, and "Any 2xx (Successful) response indicates that the sender (and all inbound proxies) will switch to tunnel mode immediately after the response header section".

nginx 1.31.0 (May 2026) added this: "Feature: the ngx_http_tunnel_module; support for authenticating to proxies in the "auth_basic", "satisfy", and "auth_delay" directives." ([CHANGES](https://nginx.org/en/CHANGES)). The [module page](https://nginx.org/en/docs/http/ngx_http_tunnel_module.html): "The ngx_http_tunnel_module (1.31.0) handles HTTP/1.1 CONNECT requests and establishes an end-to-end virtual connection." It is **mainline only**: stable 1.30 does not have it, nor does Ubuntu's 1.28. It is built by default, and [`configure`](https://nginx.org/en/docs/configure.html) has `--without-http_tunnel_module` to leave it out. Proxy authentication is the next lesson.

The one directive that switches it on:

| Syntax | Default | Context |
| --- | --- | --- |
| `tunnel_pass [address];` | none | `server`, `location`, `if` in `location` |

[`tunnel_pass`](https://nginx.org/en/docs/http/ngx_http_tunnel_module.html#tunnel_pass) "Enables handling of CONNECT requests and sets the address of a backend server. By default, the address is `$host:$request_port` and is taken from the client request. In most cases, `tunnel_pass` does not require configuring any arguments."

The source adds the rules around it. In [`ngx_http_request.c`](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.c), a CONNECT is accepted only over HTTP/1.1 and only by a server that has `tunnel_pass` somewhere: anywhere else nginx answers 405 and logs `client sent CONNECT method` at `info`; over HTTP/2 always. A CONNECT with a body gets 400. In [`ngx_http_parse.c`](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_parse.c), the target must be a host and a port, and the request's URI becomes `/`, so a CONNECT goes through `location /` like any request for the root. In [`ngx_http_tunnel_module.c`](https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_tunnel_module.c), any other method that reaches `tunnel_pass` gets 405, and once the connection to the target is made nginx answers `200 OK` and switches to the same upgraded mode a WebSocket gets after its 101.

## The lab

`tunnel_pass` with no address has variables in it, `$host:$request_port`, so the name is resolved per request, and nginx's resolver never reads `/etc/hosts`: it needs the lab DNS, which answers 127.0.0.1 for every name ([[reverse-proxy-basics]]). Something to tunnel to: app1, and an HTTPS server of nginx's own for `www.example.test`, with a certificate from the lab CA ([[tls-in-nginx]] explains the TLS lines).

```console runnable
$ nlab dns
challtestsrv: DNS on 127.0.0.1:8053 answers 127.0.0.1 for every name, its API on http://127.0.0.1:8055

$ nlab backends 1
app1 on http://127.0.0.1:8081

$ nlab cert www.example.test
/home/learner/lab/certs/www.example.test.crt and www.example.test.key for www.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```

```sh runnable
sudo tee /etc/nginx/conf.d/proxy.conf > /dev/null <<'EOF'
log_format tunnel '$remote_addr "$request" $status sent=$bytes_sent rt=$request_time upstream=$upstream_addr';

map $request_port $tunnel_port_ok {
    443     1;
    8081    1;
    default 0;
}

map $host $tunnel_host_ok {
    hostnames;
    .example.test  1;
    default        0;
}

# the forward proxy
server {
    listen 127.0.0.1:3128;
    resolver 127.0.0.1:8053 ipv6=off;
    access_log /var/log/nginx/proxy.log tunnel;

    if ($tunnel_port_ok = 0) {
        return 403;
    }
    if ($tunnel_host_ok = 0) {
        return 403;
    }

    tunnel_bind 127.0.0.2;
    tunnel_pass;
}

# somewhere to tunnel to
server {
    listen 443 ssl;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;

    location / {
        return 200 "www.example.test over TLS\n";
    }
}
EOF
```

- **`listen 127.0.0.1:3128;`**: 3128 is the port forward proxies traditionally use, the default of Squid. Only on the loopback address: a proxy must never listen where strangers can reach it.
- **`resolver 127.0.0.1:8053 ipv6=off;`**: the lab DNS, IPv4 only.
- **`map $request_port $tunnel_port_ok`**: [`$request_port`](https://nginx.org/en/docs/http/ngx_http_core_module.html#var_request_port) (1.29.3) is the port from the request line, or from `Host`. For a CONNECT, the port the client asked for. Two are allowed: 443 and labapp's 8081.
- **`map $host $tunnel_host_ok`** with **`hostnames`**: the [`map`](https://nginx.org/en/docs/http/ngx_http_map_module.html#map) page: "`.example.com 1;`" matches `example.com` and every name under it. For a CONNECT, `$host` is the host from the request line.
- **The two `if` blocks** at server level run before anything else and refuse what the maps do not allow, the pattern of the module page's own example (which answers 502; 403 says what happened).
- **`tunnel_bind 127.0.0.2;`**: [`tunnel_bind`](https://nginx.org/en/docs/http/ngx_http_tunnel_module.html#tunnel_bind) "Makes outgoing connections to a backend server originate from the specified local IP address with an optional port. Parameter value can contain variables." On Linux every address in 127.0.0.0/8 is the node's, so this shows up in what labapp sees below. `off` cancels an inherited one.
- **`tunnel_pass;`** at server level, with no `location` in the server, applies to every request.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

## HTTPS through the tunnel

curl's [`-x`](https://curl.se/docs/manpage.html) sets the proxy. For an `https://` URL curl always tunnels:

```console runnable
$ i=0; until curl -sS -m 10 -x http://127.0.0.1:3128 https://www.example.test/ 2>/dev/null | grep -q 'over TLS' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -x http://127.0.0.1:3128 https://www.example.test/
www.example.test over TLS

$ curl -sS -m 10 -v -x http://127.0.0.1:3128 https://www.example.test/ 2>&1 | grep -E '^(\* Establish|> CONNECT|> Host|< HTTP|< Connection|\* CONNECT)'
* Establish HTTP proxy tunnel to www.example.test:443
> CONNECT www.example.test:443 HTTP/1.1
> Host: www.example.test:443
< HTTP/1.1 200 OK
< Connection: close
* CONNECT phase completed
* CONNECT tunnel established, response 200

$ tail -n 1 /var/log/nginx/proxy.log
127.0.0.1 "CONNECT www.example.test:443 HTTP/1.1" 200 sent=3217 rt=0.011 upstream=127.0.0.1:443
```
<!-- capture: the CONNECT lines of curl -v (curl's own wording may differ); 200 OK with Connection: close; the log line; sent varies -->

- **`-v`** makes curl print what it does (`*`), sends (`>`) and receives (`<`); the `grep -E` keeps the lines about the proxy.
- **`> CONNECT www.example.test:443 HTTP/1.1`**: curl asked for a tunnel to the name and port of the URL, with a `Host` header that says the same.
- **`< HTTP/1.1 200 OK`**: nginx resolved `www.example.test` through the lab DNS, connected to 127.0.0.1:443, and answered at once. **`Connection: close`**: the connection will not carry another HTTP request; from here on it carries the tunnel until one side closes it.
- **After that**, curl started TLS through the tunnel with the server on 443, checked its certificate for `www.example.test` against the lab CA, and sent its `GET`. nginx the proxy saw none of it.
- **The log line** has the CONNECT request line, the 200, **`sent=3217`** (`$bytes_sent`: the 200's header plus everything passed back to the client, here mostly the TLS handshake), the whole tunnel's time, and **`upstream=127.0.0.1:443`**, where the name resolved to.

## Inside the tunnel

curl's [`-p`](https://curl.se/docs/manpage.html) (`--proxytunnel`) "makes curl tunnel the traffic through the proxy" for other URLs too. Plain HTTP to app1, through a tunnel:

```console runnable
$ curl -sS -m 10 -p -x http://127.0.0.1:3128 http://www.example.test:8081/hello | jq -c '{path, client, headers}'
{"path":"/hello","client":"127.0.0.2:46018","headers":{"Host":"www.example.test:8081","User-Agent":"curl/8.18.0","Accept":"*/*"}}
```
<!-- capture: client 127.0.0.2 with some port; only curl's three headers -->

- **`"client":"127.0.0.2:..."`**: `tunnel_bind` chose the source address of nginx's connection to app1.
- **The headers are curl's own**, as curl wrote them: `Host: www.example.test:8081`, no `X-Forwarded-For`, no `X-Real-IP`, nothing nginx added. A tunnel is not a reverse proxy: nginx copies bytes and cannot add headers to a request it never parses, and inside TLS it could not even read them.

Without `-p`, curl does what an HTTP proxy client does for a plain `http://` URL: it sends the whole URL in an ordinary request line, `GET http://www.example.test:8081/hello HTTP/1.1`, and expects the proxy to fetch it:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -x http://127.0.0.1:3128 http://www.example.test:8081/hello; tail -n 1 /var/log/nginx/proxy.log
405
127.0.0.1 "GET http://www.example.test:8081/hello HTTP/1.1" 405 sent=323 rt=0.000 upstream=-
```
<!-- capture: 405 and its log line -->

**405 Not Allowed**: the tunnel module handles CONNECT and nothing else. A proxy for plain `http://` URLs would need `proxy_pass` with `$host` and a resolver, a pattern nginx documents nowhere; clients that can tunnel, as curl with `-p`, as browsers do for HTTPS, use CONNECT for everything instead.

## Who may go where

The two maps did their work above without being seen. Now a port and a host they do not allow; **`%{http_connect}`** is "The numerical code that was found in the last response (from a proxy) to a curl CONNECT request":

```console runnable
$ for t in https://www.example.test:8443/ https://elsewhere.test/ https://127.0.0.1:8081/; do curl -sS -m 10 -o /dev/null -w "$t connect=%{http_connect} exit=%{exitcode}\n" -x http://127.0.0.1:3128 "$t" 2>/dev/null; done
https://www.example.test:8443/ connect=403 exit=56
https://elsewhere.test/ connect=403 exit=56
https://127.0.0.1:8081/ connect=403 exit=56
```
<!-- capture: three 403s, each with curl's exit code 56 -->

curl's exit code 56 is "Failure in receiving network data", and its message (hidden here with `2>/dev/null`) says `CONNECT tunnel failed, response 403`.

- **Port 8443**: not in the port map.
- **`elsewhere.test`**: not under `.example.test`. The lab DNS would have resolved it; nginx never asked.
- **`127.0.0.1:8081`**: the port is allowed, but `$host` is `127.0.0.1`, which is no name under `example.test`. Without the host map, this one would have reached app1.

These maps are not a nicety. RFC 9110: "There are significant risks in establishing a tunnel to arbitrary servers, particularly when the destination is a well-known or reserved TCP port that is not intended for Web traffic. For example, a CONNECT to "example.com:25" would suggest that the proxy connect to the reserved port for SMTP traffic; if allowed, that could trick the proxy into relaying spam email. Proxies that support CONNECT SHOULD restrict its use to a limited set of known ports or a configurable list of safe request targets." A bare `tunnel_pass;` lets anyone who reaches the port connect to anything nginx can reach: services on the proxy's own loopback, the internal network behind it, a cloud's instance metadata address. That is an **open proxy**.

Names are only half the check. A name under an allowed domain can still resolve to an internal address, through a DNS record someone else controls or one that changes between two lookups. NGINX Plus checks the address itself: [`tunnel_allow_upstream`](https://nginx.org/en/docs/http/ngx_http_tunnel_module.html#tunnel_allow_upstream) "Defines conditions under which access to the backend server is allowed or denied ... The conditions are evaluated each time before a connection to a backend server is established", with a `geo` on the Plus variable `$upstream_last_addr`. In open source: allow-list names and ports as above, resolve through a DNS server you control, listen only where your own clients are, and block what must not be reached with the network's firewall, below nginx.

## A fixed destination

`tunnel_pass` with an address sends every tunnel there, whatever the client named: "The address can be specified as a domain name or IP address, and a port ... or as a UNIX-domain socket path ... In addition, an address can be specified as a server group." Useful for an SSH server reached through an HTTP proxy, or any TCP service published behind one HTTP port. The lab's TCP echo servers stand in for the service, behind a group whose first server is down:

```console runnable
$ nlab tcp
tcp1..tcp3 on tcp://127.0.0.1:9101-9103
```

```sh runnable
sudo tee /etc/nginx/conf.d/tunnel-fixed.conf > /dev/null <<'EOF'
upstream echoes {
    zone echoes 64k;
    server 127.0.0.1:9109;   # nothing listens here
    server 127.0.0.1:9102;
}

server {
    listen 127.0.0.1:8095;
    access_log /var/log/nginx/proxy.log tunnel;

    tunnel_pass echoes;
    tunnel_read_timeout 5s;
}
EOF
cat > ~/lab/connect.py <<'EOF'
@include shared/connect.py
EOF
```

- **The file name**: `conf.d/*.conf` is read in alphabetical order, and `access_log ... tunnel` needs the `tunnel` format defined first, in `proxy.conf`, so this file's name sorts after it.
- **`zone echoes 64k;`**: the group's state, including which server failed, is shared by all workers ([[upstreams-and-load-balancing]]).
- **`tunnel_pass echoes;`**: every CONNECT to this server goes to the group, so no resolver and no maps are needed: the target in the request no longer matters.
- **`tunnel_read_timeout 5s;`**: [`tunnel_read_timeout`](https://nginx.org/en/docs/http/ngx_http_tunnel_module.html#tunnel_read_timeout) "Sets the timeout between two successive read or write operations on client or backend server connections. If no data is transmitted within this time, the connection is closed." 60 seconds by default.
- **`connect.py`** sends a CONNECT by hand and prints the proxy's whole answer, then sends lines through the tunnel and prints what comes back; `--idle` waits to see whether the proxy closes the tunnel.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until timeout 10 python3 ~/lab/connect.py 127.0.0.1:8095 x:1 2>/dev/null | grep -q '^HTTP/1.1 200' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; timeout 20 python3 ~/lab/connect.py 127.0.0.1:8095 anything.example.test:1 hello --idle 10
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 12:55:00 GMT
Connection: close
-> hello
<- tcp2: hello
closed by the proxy after 5 s

$ grep 'connect() failed' /var/log/nginx/error.log | tail -n 1; tail -n 1 /var/log/nginx/proxy.log
2026/11/16 12:54:58 [error] 2455#2455: *71 connect() failed (111: Connection refused) while connecting to upstream, client: 127.0.0.1, server: , request: "CONNECT x:1 HTTP/1.1", upstream: "127.0.0.1:9109", host: "x"
127.0.0.1 "CONNECT anything.example.test:1 HTTP/1.1" 200 sent=93 rt=5.004 upstream=127.0.0.1:9102
```
<!-- capture: the 200 answer's four lines; tcp2's echo; closed after 5 s; the refused connect to 9109 from the first try; the log line names 9102 -->

- **The whole 200 answer** is a status line and three headers, no body: once the connection to the target is made, nginx has nothing more to say.
- **`<- tcp2: hello`**: the line went through the tunnel to tcp2, which echoes each line with its name in front. Any TCP protocol works inside; nginx copies bytes.
- **`closed by the proxy after 5 s`**: five seconds of silence, and `tunnel_read_timeout` ended the tunnel.
- **`connect() failed (111: Connection refused)`**, from the readiness loop's first try: 9109 refused, and [`tunnel_next_upstream`](https://nginx.org/en/docs/http/ngx_http_tunnel_module.html#tunnel_next_upstream), `error timeout` by default, passed the tunnel to the next server. That failure marked 9109 down for `fail_timeout`, so the next tunnel went straight to 9102 (`upstream=127.0.0.1:9102`), as [[health-failover-and-affinity]] described for requests. `server: ` is empty: this server has no `server_name`.

The module page adds the limit every retry has: "passing a request to the next server is only possible if nothing has been sent to a client yet". For a tunnel that means before the 200: once the tunnel is open, a failure ends it.

## The other directives

Every tunnel directive except `tunnel_pass` works in `http`, `server` and `location`:

| Directive | Default | What it does |
| --- | --- | --- |
| `tunnel_connect_timeout time;` | `60s` | "Defines a timeout for establishing a connection with a backend server. It should be noted that this timeout cannot usually exceed 75 seconds." |
| `tunnel_read_timeout time;` | `60s` | The idle timeout of an open tunnel, either side's traffic counts |
| `tunnel_send_timeout time;` | `60s` | "Sets a timeout for transmitting a request to the backend server. The timeout is set only between two successive write operations" |
| `tunnel_next_upstream error \| timeout \| denied \| off ...;` | `error timeout` | When to try the next server; `denied` is NGINX Plus only |
| `tunnel_next_upstream_tries number;` | `0` | "Limits the number of possible tries for passing a request to the next server"; 0 is no limit |
| `tunnel_next_upstream_timeout time;` | `0` | "Limits the time during which a request can be passed to the next server"; 0 is no limit |
| `tunnel_buffer_size size;` | `16k` | "Sets the size of the buffer used for reading data from the backend server. Also sets the size of the buffer used for reading data from the client." |
| `tunnel_bind address \| off;` | none | The source address of connections to the target, variables allowed |
| `tunnel_socket_keepalive on \| off;` | `off` | `SO_KEEPALIVE` on connections to the target, so the system notices a peer that vanished |
| `tunnel_socket_rcvbuf size;` | none | `SO_RCVBUF` on connections to the target (1.31.3); 0 cancels an inherited value |
| `tunnel_socket_sndbuf size;` | none | `SO_SNDBUF` on connections to the target (1.31.3); 0 cancels an inherited value |
| `tunnel_send_lowat size;` | `0` | Fewer, larger sends with `NOTE_LOWAT` or `SO_SNDLOWAT`; "This directive is ignored on Linux, Solaris, and Windows." |

They mirror the `proxy_` directives of [[buffering-timeouts-and-errors]] one for one, which is no accident: a tunnel is an upstream connection in nginx's code, like any other.

## NGINX Plus only

| Plus-only | What it does | The open-source way |
| --- | --- | --- |
| `tunnel_allow_upstream string ...;` | Allows a connection only "If all string parameters are not empty and not equal to “0”", evaluated before each connection, typically from a `geo` on `$upstream_last_addr` | `map`s on `$host` and `$request_port` before `tunnel_pass`, a resolver you control, and a firewall for the addresses |
| `tunnel_bind_dynamic on \| off;` | "makes the `tunnel_bind` operation at each connection attempt", so a retry to another server can bind anew, for example by its address | `tunnel_bind` with variables, worked out once per request |
| `tunnel_next_upstream denied` | Tries the next server when `tunnel_allow_upstream` refused one ("the server denied the connection") | none needed without `tunnel_allow_upstream` |

```console runnable
$ sudo rm /etc/nginx/conf.d/proxy.conf /etc/nginx/conf.d/tunnel-fixed.conf; sudo nginx -s reload
```

```mistakes
- **A bare `tunnel_pass;` on a reachable port.** An open proxy to everything nginx can reach; allow-list hosts and ports, and listen only where your clients are.
- **Allow-listing names and calling it done.** A name can resolve to an internal address; control the DNS and firewall the rest.
- **Forgetting the `resolver`.** The default address is `$host:$request_port`, resolved per request, and nginx's resolver never reads `/etc/hosts`.
- **Expecting X-Forwarded-For or access to the traffic.** A tunnel carries bytes nginx does not parse, and TLS ones it cannot read.
- **Pointing plain `http://` proxy clients at it.** They send `GET http://...`, and the tunnel module answers 405; clients must use CONNECT (`curl -p`).
- **Expecting it on stable 1.30 or Ubuntu's 1.28.** The module is mainline only, since 1.31.0.
- **Expecting CONNECT over HTTP/2.** nginx takes CONNECT only over HTTP/1.1.
```

## Practice

```quiz
id: tn-what
question: "What does a client ask for with `CONNECT shop.example.test:443 HTTP/1.1`?"
options:
  - "The page at https://shop.example.test/"
  - text: "A tunnel to shop.example.test port 443, through which it will speak TLS itself"
    correct: true
  - "A WebSocket"
  - "A cached copy of the site"
explain: "After a 2xx the proxy forwards bytes blindly in both directions."
```

```quiz
id: tn-default
question: "Where does `tunnel_pass;` with no argument connect?"
options:
  - "To the server's upstream group"
  - text: "To `$host:$request_port`, the host and port the client named, resolved through `resolver`"
    correct: true
  - "To 127.0.0.1:443"
  - "Nowhere until an address is given"
explain: "It has variables in it, so names are resolved per request, and /etc/hosts is not read."
```

```quiz
id: tn-see
question: "A browser fetches https://bank.example/ through an nginx tunnel. What can nginx log about it?"
options:
  - "The URL path and the response status of the page"
  - text: "The CONNECT line with the host and port, the 200, the bytes and the time; not the requests inside"
    correct: true
  - "Everything, after decrypting it"
  - "Nothing at all"
explain: "TLS runs end to end inside the tunnel."
```

```quiz
id: tn-405
question: "curl sends `GET http://www.example.test:8081/ HTTP/1.1` to a server with `tunnel_pass`. What happens?"
options:
  - "nginx fetches the page"
  - text: "405: the tunnel module handles only CONNECT"
    correct: true
  - "nginx opens a tunnel anyway"
  - "400: absolute URIs are refused"
explain: "curl -p makes curl use CONNECT for http:// URLs too."
```

```quiz
id: tn-open
question: "Why must a CONNECT proxy restrict targets, by the RFC's own advice?"
options:
  - "To save bandwidth"
  - text: "Otherwise anyone who reaches it can connect to any host and port it can reach, such as internal services or a mail port"
    correct: true
  - "Because CONNECT is slow"
  - "Because nginx caches tunnels"
explain: "RFC 9110: proxies that support CONNECT SHOULD restrict it to known ports or safe targets."
```

```quiz
id: tn-plus
question: "Which tunnel features need NGINX Plus?"
options:
  - text: "`tunnel_allow_upstream`"
    correct: true
  - text: "`tunnel_bind_dynamic`"
    correct: true
  - text: "The `denied` parameter of `tunnel_next_upstream`"
    correct: true
  - "`tunnel_read_timeout`"
  - "`tunnel_bind`"
explain: "Open source restricts targets with maps before tunnel_pass, a controlled resolver and a firewall."
```

```task
id: tn-egress
title: "An egress proxy for HTTPS"
goal: |
  Write `/etc/nginx/conf.d/egress.conf` with a forward proxy on `127.0.0.1:3128` that tunnels CONNECT requests to names under `example.test` (the name itself and every name below it), on port 443 only, resolving names with the lab DNS on `127.0.0.1:8053`. Anything else is refused with 403. Reload. The setup started the lab DNS and an HTTPS server for `shop.example.test`.
hints:
  - "Two `map`s, on `$host` (with `hostnames` and `.example.test 1;`) and on `$request_port` (`443 1;`), each with `default 0;`."
  - "In the server: `resolver 127.0.0.1:8053 ipv6=off;`, two `if (...) { return 403; }` and `tunnel_pass;`."
setup: |
  nlab dns > /dev/null
  nlab cert shop.example.test > /dev/null
  sudo tee /etc/nginx/conf.d/shop-tls.conf > /dev/null <<'EOF'
  server {
      listen 443 ssl;
      server_name shop.example.test;
      ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;

      location / {
          return 200 "the shop over TLS\n";
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: "https://shop.example.test/ works through the proxy"
    run: |
      curl -sS -m 10 -x http://127.0.0.1:3128 https://shop.example.test/ 2>&1
    expect: "the shop over TLS"
    within: 30
  - name: "Another port is refused with 403"
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_connect}' -x http://127.0.0.1:3128 https://shop.example.test:8081/ 2>/dev/null
    expect: "403"
  - name: "A name outside example.test is refused with 403"
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_connect}' -x http://127.0.0.1:3128 https://shop.example.org/ 2>/dev/null
    expect: "403"
solution: |
  sudo tee /etc/nginx/conf.d/egress.conf > /dev/null <<'EOF'
  map $host $egress_host_ok {
      hostnames;
      .example.test  1;
      default        0;
  }

  map $request_port $egress_port_ok {
      443     1;
      default 0;
  }

  server {
      listen 127.0.0.1:3128;
      resolver 127.0.0.1:8053 ipv6=off;

      if ($egress_host_ok = 0) {
          return 403;
      }
      if ($egress_port_ok = 0) {
          return 403;
      }

      tunnel_pass;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: tn-fixed
title: "A tunnel to one service"
goal: |
  Write `/etc/nginx/conf.d/echo-tunnel.conf` with a server on `127.0.0.1:8096` that sends every CONNECT, whatever host and port it names, to the TCP echo server tcp3 on `127.0.0.1:9103`, and closes a tunnel that has been silent for 4 seconds. Reload. The setup started the echo servers and wrote `~/lab/connect.py`: `timeout 10 python3 ~/lab/connect.py 127.0.0.1:8096 any:1 hi` should print `<- tcp3: hi`.
hints:
  - "`tunnel_pass 127.0.0.1:9103;` with an address needs no resolver."
  - "`tunnel_read_timeout 4s;`"
setup: |
  nlab tcp > /dev/null
  mkdir -p /home/learner/lab
  cat > /home/learner/lab/connect.py <<'EOF'
  @include shared/connect.py
  EOF
checks:
  - name: "A tunnel naming any target reaches tcp3"
    run: |
      out=$(timeout 10 python3 /home/learner/lab/connect.py 127.0.0.1:8096 nowhere.example.test:25 check-3 2>&1); printf '%s\n' "$out" | grep -x '<- tcp3: check-3' || printf '%s\n' "$out" | head -n 1
    expect: "<- tcp3: check-3"
    within: 30
  - name: "A silent tunnel is closed after about 4 seconds"
    run: |
      out=$(timeout 20 python3 /home/learner/lab/connect.py 127.0.0.1:8096 any:1 --idle 12 2>&1); n=$(printf '%s\n' "$out" | sed -n 's/^closed by the proxy after \([0-9]*\) s$/\1/p'); if [ -n "$n" ] && [ "$n" -ge 3 ] && [ "$n" -le 6 ]; then echo "closed after about 4 s"; else printf '%s\n' "$out" | tail -n 1; fi
    expect: "closed after about 4 s"
solution: |
  sudo tee /etc/nginx/conf.d/echo-tunnel.conf > /dev/null <<'EOF'
  server {
      listen 127.0.0.1:8096;

      tunnel_pass 127.0.0.1:9103;
      tunnel_read_timeout 4s;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
