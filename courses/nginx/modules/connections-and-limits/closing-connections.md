---
id: closing-connections
title: "Closing connections"
summary: "Closing a TCP connection while the client is still writing can destroy the answer the client has not read yet, so nginx closes in stages: it sends its half, then reads and drops what still comes, for lingering_timeout at a time and lingering_time in all. reset_timedout_connection does the opposite on purpose, for connections nobody will read: a reset that frees the socket at once instead of leaving it in FIN-WAIT-1. Then the 1.29.7 multipath parameter of listen, for Multipath TCP clients, and how Apache, HAProxy, Caddy, Traefik and Envoy set the limits of this module."
minutes: 45
objectives:
  - "Explain the TCP reset problem of RFC 9112 and how a staged close avoids it"
  - "Say when `lingering_close on` lingers, what `always` and `off` change, and watch a lingering connection in FIN-WAIT-2"
  - "Bound a lingering close with `lingering_time` and `lingering_timeout`, and see the access log line wait for it"
  - "Reset timed-out connections and 444s with `reset_timedout_connection`, and see what it saves"
  - "Explain Multipath TCP, check `net.mptcp.enabled`, and accept it with `listen ... multipath` (1.29.7), knowing why it sets `SO_REUSEPORT`"
  - "Compare keep-alive, timeouts, body and header limits in nginx, Apache httpd, HAProxy, Caddy, Traefik and Envoy"
sources:
  - title: "nginx: lingering_close"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#lingering_close
  - title: "nginx: lingering_time"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#lingering_time
  - title: "nginx: lingering_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#lingering_timeout
  - title: "nginx: reset_timedout_connection"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#reset_timedout_connection
  - title: "nginx: listen (the multipath parameter)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#listen
  - title: "nginx: CHANGES (multipath in 1.29.7)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: src/http/ngx_http_request.c (ngx_http_set_lingering_close, ngx_http_free_request)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.c
  - title: "nginx source: src/core/ngx_connection.c (IPPROTO_MPTCP and SO_REUSEPORT)"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_connection.c
  - title: "RFC 9112: HTTP/1.1, Tear-down"
    url: https://www.rfc-editor.org/rfc/rfc9112.html#section-9.6
  - title: "RFC 8684: TCP Extensions for Multipath Operation with Multiple Addresses"
    url: https://datatracker.ietf.org/doc/html/rfc8684
  - title: "socket(7): SO_REUSEPORT"
    url: https://man7.org/linux/man-pages/man7/socket.7.html
  - title: "ss(8): -M and the state filters"
    url: https://man7.org/linux/man-pages/man8/ss.8.html
  - title: "curl man page: --mptcp and the exit codes"
    url: https://curl.se/docs/manpage.html
  - title: "Apache httpd core: KeepAlive, Timeout, LimitRequestBody, LimitRequestFields"
    url: https://httpd.apache.org/docs/2.4/mod/core.html
  - title: "Apache httpd: mod_reqtimeout"
    url: https://httpd.apache.org/docs/2.4/mod/mod_reqtimeout.html
  - title: "Apache httpd source: server/protocol.c (the status for each limit)"
    url: https://github.com/apache/httpd/blob/2.4.x/server/protocol.c
  - title: "HAProxy 3.2 configuration manual"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "Caddy: global options (servers timeouts, max_header_size)"
    url: https://caddyserver.com/docs/caddyfile/options
  - title: "Caddy: request_body"
    url: https://caddyserver.com/docs/caddyfile/directives/request_body
  - title: "Traefik: EntryPoints"
    url: https://doc.traefik.io/traefik/reference/install-configuration/entrypoints/
  - title: "Traefik: Buffering middleware"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/buffering/
  - title: "Envoy docs source: How do I configure timeouts?"
    url: https://github.com/envoyproxy/envoy/blob/main/docs/root/faq/configuration/timeouts.rst
  - title: "Envoy API: HttpProtocolOptions (idle_timeout, max_headers_count)"
    url: https://github.com/envoyproxy/envoy/blob/main/api/envoy/config/core/v3/protocol.proto
  - title: "Envoy API: http_connection_manager.proto"
    url: https://github.com/envoyproxy/envoy/blob/main/api/envoy/extensions/filters/network/http_connection_manager/v3/http_connection_manager.proto
  - title: "Envoy API: buffer filter (max_request_bytes)"
    url: https://github.com/envoyproxy/envoy/blob/main/api/envoy/extensions/filters/http/buffer/v3/buffer.proto
---

## The reset problem

A connection ends when each side closes its half. A server that is done sends its response and closes, and the kernel sends a FIN after the last byte. That is fine when the client has nothing more to send. When the client is still writing, a body nginx refused or the next pipelined request, its data arrives at a socket that no longer exists, and the server's kernel answers it with a reset, an RST. [RFC 9112 section 9.6](https://www.rfc-editor.org/rfc/rfc9112.html#section-9.6) names the risk: the reset "might erase the client's unacknowledged input buffers before they can be read and interpreted by the client's HTTP parser", the 413 it was sent among them. The client sees "connection reset" instead of the answer.

The RFC's cure is to close in stages: "the server performs a half-close by closing only the write side", "continues to read from the connection until it receives a corresponding close by the client, or until the server is reasonably certain that its own TCP stack has received the client's acknowledgement", and only then "fully closes the connection". nginx calls this **lingering close**.

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `lingering_close off \| on \| always;` | `lingering_close on;` | `http`, `server`, `location` | 1.1.0, 1.0.6 |
| `lingering_time time;` | `lingering_time 30s;` | `http`, `server`, `location` | |
| `lingering_timeout time;` | `lingering_timeout 5s;` | `http`, `server`, `location` | |

- **`on`** "instructs nginx to wait for and process additional data from a client before fully closing a connection, but only if heuristics suggests that a client may be sending more data". In the [source](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.c), `ngx_http_finalize_connection()` lingers when the request ended while its body was still being read (a 413 for a chunked body, an error halfway through an upload), when a header was refused as too large, or when more data is already waiting on the connection.
- **`always`** "will cause nginx to unconditionally wait for and process additional client data".
- **`off`** "tells nginx to never wait for more data and close the connection immediately. This behavior breaks the protocol and should not be used under normal circumstances."
- **`lingering_time`**: "the maximum time during which nginx will process (read and ignore) additional data coming from a client. After that, the connection will be closed, even if there will be more data."
- **`lingering_timeout`**: "the maximum waiting time for more client data to arrive. If data are not received during this time, the connection is closed. Otherwise, the data are read and ignored, and nginx starts waiting for more data again."

Lingering applies only to a connection nginx is closing; one that goes on as keep-alive has no need for it. For HTTP/2, "the directive must be specified on the server level (1.19.1)".

## Watching a connection linger

A chunked upload that nginx refuses with 413 after 1 KB, while the client goes on sending. The lab:

```console runnable
$ nlab backends 1
app1 ready on 127.0.0.1:8081
```
<!-- capture: nlab's one line -->

```sh runnable
mkdir -p ~/lab/site/reset && truncate -s 64M ~/lab/site/big.bin ~/lab/site/reset/big.bin
sudo tee /etc/nginx/conf.d/closing.conf > /dev/null <<'EOF'
log_format closing '$status sent=$body_bytes_sent time=$request_time "$request"';

server {
    listen 80;
    server_name example.test;
    access_log /var/log/nginx/closing.log closing;
    client_max_body_size 1k;
    lingering_time 8s;
    lingering_timeout 2s;

    location /upload { proxy_pass http://127.0.0.1:8081; }
    location /hasty/ {
        lingering_close off;
        proxy_pass http://127.0.0.1:8081;
    }
}

server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/site;
    error_log /var/log/nginx/error.log info;
    access_log /var/log/nginx/closing.log closing;
    send_timeout 3s;

    location /reset/ { reset_timedout_connection on; }
    location = /scan { return 444; }
    location = /scan-reset {
        reset_timedout_connection on;
        return 444;
    }
}
EOF
cat > ~/lab/trickle.py <<'EOF'
import socket, sys, time

path, interval = sys.argv[1], float(sys.argv[2])
pause = float(sys.argv[3]) if len(sys.argv) > 3 else 0
s = socket.create_connection(("127.0.0.1", 80))
head = f"POST {path} HTTP/1.1\r\nHost: example.test\r\nTransfer-Encoding: chunked\r\n\r\n"
s.sendall(head.encode())
chunk = b"400\r\n" + b"a" * 1024 + b"\r\n"
start = time.monotonic()
replied = ended = False
more = 0

def say(what):
    print(f"{time.monotonic() - start:5.1f} s  {what}")

while time.monotonic() - start < 20:
    try:
        s.sendall(chunk)
    except OSError as e:
        say(f"sending failed: {e.strerror}; chunks sent after the reply: {more}")
        break
    if replied:
        more += 1
    if ended:
        time.sleep(interval)
        continue
    s.settimeout(interval)
    try:
        data = s.recv(65536)
    except TimeoutError:
        continue
    except ConnectionResetError:
        say("the server reset the connection")
        break
    if data and not replied:
        replied = True
        say("reply: " + data.split(b"\r\n", 1)[0].decode())
        if pause:
            say(f"pausing {pause:g} s")
            time.sleep(pause)
    elif not data:
        ended = True
        say("end of the reply: the server closed its half")
else:
    say("still sending")
EOF
```

- **`example.test`** allows 1 KB of body, lingers at most 8 seconds in all and 2 seconds without data; under `/hasty/` it does not linger.
- **`static.example.test`** is for `reset_timedout_connection`, below.
- **`trickle.py PATH INTERVAL [PAUSE]`** sends a chunked POST, one 1 KB chunk every `INTERVAL` seconds (`400` is 1024 in hexadecimal, a chunk's size line). It reports the first line of the reply, the end of the reply, and the moment a send fails, which is when the server's socket is gone for good; with `PAUSE`, it stops sending for that long right after the reply.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' -X POST -d x http://example.test/upload 2>/dev/null | grep -q 200 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; n=$(grep -c 'too large chunked body' /var/log/nginx/error.log); python3 ~/lab/trickle.py /upload 0.5 & i=0; until [ "$(grep -c 'too large chunked body' /var/log/nginx/error.log)" -gt "$n" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ss -tn state fin-wait-2 '( sport = :80 )'; wait; tail -n 1 /var/log/nginx/closing.log
[1] 1901
  0.5 s  reply: HTTP/1.1 413 Request Entity Too Large
  0.5 s  end of the reply: the server closed its half
Recv-Q Send-Q Local Address:Port  Peer Address:Port
0      0          127.0.0.1:80       127.0.0.1:52418
  9.0 s  sending failed: Connection reset by peer; chunks sent after the reply: 17
[1]+  Done                    python3 ~/lab/trickle.py /upload 0.5
413 sent=183 time=8.507 "POST /upload HTTP/1.1"
```
<!-- capture: the 413 after the second chunk, the half-close at once, a FIN-WAIT-2 socket on port 80, sends failing about 8 s after the 413, and the access line's time of about 8.5 s -->

- **`reply: 413`** came after the second chunk: the first used up the 1 KB, and the second's size line crossed it.
- **`end of the reply: the server closed its half`**, at the same moment: nginx sent the 413 and then `shutdown()` on its write side, a FIN. The client could read the whole answer, and saw its end.
- **`state fin-wait-2`**: nginx's end of the connection, with its FIN sent and acknowledged, still open for reading. That is the lingering connection: nginx read the chunks as they came, 17 of them, and dropped them.
- **`sending failed`**, about 8.5 seconds after the 413: `lingering_time` ran out, nginx closed the socket for good, and the next chunk got a reset, which the send after it reported. The client kept sending every half second, so `lingering_timeout` never expired.
- **`time=8.507` in the access log**, and the line was written only at the end: nginx keeps the request until the lingering ends, then logs it. A `$request_time` far above the work done, on a 413 or a 400, is lingering, not slowness.

The `until` loop's signal is a new `client intended to send too large chunked body` line, the `[error]` line from the bodies lesson; **`n=$(grep -c ...)`** counted the old ones first.

### Silence, and no lingering at all

The same, but the client stops for 3 seconds after the reply, longer than `lingering_timeout`; then the location that does not linger:

```console runnable
$ python3 ~/lab/trickle.py /upload 0.5 3; python3 ~/lab/trickle.py /hasty/upload 0.5
  0.5 s  reply: HTTP/1.1 413 Request Entity Too Large
  0.5 s  pausing 3 s
  3.5 s  end of the reply: the server closed its half
  3.5 s  sending failed: Connection reset by peer; chunks sent after the reply: 1
  0.5 s  reply: HTTP/1.1 413 Request Entity Too Large
  0.5 s  sending failed: Connection reset by peer; chunks sent after the reply: 0
```
<!-- capture: after a 3 s pause the lingering connection is gone (2 s of silence closed it), so the second send after the pause fails; /hasty/ fails on the first send after the reply; the exact lines (reset on a read or a failed send) may vary -->

- **The pause**: after 2 silent seconds, `lingering_timeout` closed the connection. The first chunk after the pause went to a socket that no longer existed, nginx's kernel answered it with a reset, and the client's send after it failed. The end of the reply, the FIN from 0.5 seconds, was only read after the pause.
- **`/hasty/`**, with `lingering_close off`: nginx closed right after the 413, with the rest of the second chunk still unread in its socket. A close with unread data is a reset at once, sent right behind the 413, and the client's very next send failed.

Here the 413 survived both times: on Linux's loopback the reply had already been read when the reset arrived. On a real network the order is not guaranteed, and a reset that arrives while the 413 is still in flight or unread loses it, the RFC's problem. Keep the default `on`; consider `always` only for clients known to send data after their request; lower `lingering_time` where many refused uploads would otherwise hold connections for 30 seconds each. A lingering connection is marked reusable, so a worker short of connections closes it before others.

## reset_timedout_connection

The send-timeout case of the second lesson left nginx's socket in FIN-WAIT-1: closed by nginx, still holding megabytes the client would not read. [`reset_timedout_connection`](https://nginx.org/en/docs/http/ngx_http_core_module.html#reset_timedout_connection) does the opposite of lingering, on purpose:

| Syntax | Default | Context |
| --- | --- | --- |
| `reset_timedout_connection on \| off;` | `reset_timedout_connection off;` | `http`, `server`, `location` |

It "enables or disables resetting timed out connections and connections closed with the non-standard code 444 (1.15.2). The reset is performed as follows. Before closing a socket, the SO_LINGER option is set on it with a timeout value of 0. When the socket is closed, TCP RST is sent to the client, and all memory occupied by this socket is released. This helps avoid keeping an already closed socket with filled buffers in a FIN_WAIT1 state for a long time." And: "It should be noted that timed out keep-alive connections are closed normally." An idle keep-alive connection has nothing in its buffers.

The client that reads nothing, against `/reset/`, where the option is on:

```sh runnable
cat > ~/lab/raw.py <<'EOF'
import socket, sys, time

port, wait = int(sys.argv[1]), float(sys.argv[2])
pause = float(sys.argv[3]) if len(sys.argv) > 3 else 0
data = sys.stdin.buffer.read().replace(b"\n", b"\r\n")
s = socket.create_connection(("127.0.0.1", port))
s.sendall(data)
start = time.monotonic()
time.sleep(pause)
s.settimeout(wait)
got, how = b"", "the server closed the connection"
try:
    while True:
        chunk = s.recv(65536)
        if not chunk:
            break
        got += chunk
except TimeoutError:
    how = "the connection is still open"
except ConnectionResetError:
    how = "the server reset the connection"
first = got.split(b"\r\n", 1)[0].decode() if got else "nothing"
print(f"{time.monotonic() - start:.1f} s: {how}; {len(got)} bytes back, first line: {first}")
EOF
```

```console runnable
$ n=$(grep -c 'while sending response' /var/log/nginx/error.log); printf 'GET /reset/big.bin HTTP/1.1\nHost: static.example.test\n\n' | python3 ~/lab/raw.py 80 10 6 & i=0; until [ "$(grep -c 'while sending response' /var/log/nginx/error.log)" -gt "$n" ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 0.25; done; ss -tno state fin-wait-1 '( sport = :80 )'; wait; tail -n 1 /var/log/nginx/closing.log
[1] 1950
Recv-Q Send-Q Local Address:Port  Peer Address:Port
6.0 s: the server reset the connection; 3670272 bytes back, first line: HTTP/1.1 200 OK
[1]+  Done                    printf 'GET /reset/big.bin HTTP/1.1\nHost: static.example.test\n\n' | python3 ~/lab/raw.py 80 10 6
200 sent=6291456 time=3.004 "GET /reset/big.bin HTTP/1.1"
```
<!-- capture: no FIN-WAIT-1 socket; the client reads what its own buffer held, less than the access log's figure, then the reset; byte counts vary -->

- **No FIN-WAIT-1 socket**: after `send_timeout`'s 3 seconds, nginx set `SO_LINGER` to 0 and closed, and the kernel sent an RST and freed the socket with its buffer. Compare the second lesson, where 2.5 MB sat in FIN-WAIT-1.
- **The client** read what had reached its own buffer before the reset, then got `ConnectionResetError`: fewer bytes than the access log's `sent`, since what was still in nginx's socket was thrown away.
- **The access log** is the same as without the option: 200, the bytes nginx wrote, the time it gave up.

And the 444, without and with the option:

```console runnable
$ curl -sS -m 10 http://static.example.test/scan; echo "exit $?"; curl -sS -m 10 http://static.example.test/scan-reset; echo "exit $?"
curl: (52) Empty reply from server
exit 52
curl: (56) Recv failure: Connection reset by peer
exit 56
```
<!-- capture: 52 for the plain 444, 56 for the reset one -->

- **`(52) Empty reply from server`**: a plain 444 closes with a FIN, as [[rewrites-and-redirects]] showed.
- **`(56) Recv failure: Connection reset by peer`**: with the option, an RST. Exit 56 is curl's "Failure in receiving network data". A side effect: a socket reset by its owner skips TIME-WAIT, the minute a normal closer's end of a connection waits, so a flood of scanners answered with 444 leaves nothing behind.

Turn the option on where clients that stop reading are common, such as large downloads to mobile clients, or wherever 444 answers scanners. It costs nothing a legitimate client would notice, since only connections that already failed are reset.

## Multipath TCP: listen ... multipath

A TCP connection is tied to one pair of addresses, so a phone that moves from Wi-Fi to mobile data loses its connections. **Multipath TCP** ([RFC 8684](https://datatracker.ietf.org/doc/html/rfc8684)) lets one connection run over several paths at once, as subflows, each a TCP connection of its own, and survive the loss of one. Both ends must support it; a client that offers it to a server that does not, or the other way round, falls back to plain TCP. Linux has it since 5.6, on a socket created with the protocol `IPPROTO_MPTCP`, and Apple's systems use it for some of their own services.

nginx 1.29.7 added the `multipath` parameter of [`listen`](https://nginx.org/en/docs/http/ngx_http_core_module.html#listen): it "configures the Multipath TCP protocol (`IPPROTO_MPTCP`) for the listening socket. This currently works only on Linux 5.6+." It goes with a warning: "Adding or removing this parameter will also enable the `SO_REUSEPORT` socket option, which may have its security implications." The [source](https://github.com/nginx/nginx/blob/master/src/core/ngx_connection.c) explains why: "to allow transition between different socket protocols (e.g. IPPROTO_MPTCP), SO_REUSEPORT is set on both old and new sockets". A reload that switches the protocol must bind a new socket to the address while the old one is still open, and only `SO_REUSEPORT` allows that. The implication, from [socket(7)](https://man7.org/linux/man-pages/man7/socket.7.html): any other process of the same user may then bind the same port and receive a share of its connections. Like every socket option, it can be written on one `listen` line per address and port.

First, whether the node's kernel has MPTCP at all; the node shares the kernel of the machine that runs it:

```console runnable
$ uname -r; sysctl net.mptcp.enabled
6.12.54-linuxkit
net.mptcp.enabled = 1
```
<!-- capture: the kernel version, then 1 if MPTCP is there; a kernel without it prints "sysctl: cannot stat /proc/sys/net/mptcp/enabled: No such file or directory", and the rest of this section is then reading only -->

- **`net.mptcp.enabled = 1`**: the kernel can create MPTCP sockets in this network namespace. `0` means it is switched off here; a missing file means the kernel was built without it.
- **Without MPTCP**, `nginx -t` refuses `multipath` with an `[emerg]` such as `socket() 0.0.0.0:8099 failed (93: Protocol not supported)`, since it creates its listening sockets to test them, and the rest of this section is reading only.

A server on its own port, so port 80 keeps its plain socket:

```console runnable
$ sudo tee /etc/nginx/conf.d/multipath.conf > /dev/null <<'EOF'
> server {
>     listen 8099 multipath;
>     default_type text/plain;
>     return 200 "multipath server\n";
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://127.0.0.1:8099/ >/dev/null 2>&1 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ss -Mln; curl -sS -m 10 --mptcp http://127.0.0.1:8099/; curl -sS -m 10 http://127.0.0.1:8099/
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      511          0.0.0.0:8099      0.0.0.0:*
multipath server
multipath server
```
<!-- capture: one MPTCP listening socket on 8099; both curls answered -->

- **`ss -Mln`**: MPTCP sockets (`-M`), listening (`-l`), numeric: the one on 8099. Port 80 is not in the list.
- **`curl --mptcp`** (curl 8.9.0) asks for an MPTCP connection; plain `curl` uses TCP, and the MPTCP socket took it too, by the fallback.

Which kind each connection is shows in `ss -i` on nginx's end, where an MPTCP subflow carries `tcp-ulp-mptcp`:

```console runnable
$ for p in IPPROTO_MPTCP IPPROTO_TCP; do python3 -c "import socket, subprocess; s = socket.socket(socket.AF_INET, socket.SOCK_STREAM, socket.$p); s.connect(('127.0.0.1', 8099)); out = subprocess.run(['ss', '-tniH', 'state', 'established', '( sport = :8099 )'], capture_output=True, text=True).stdout; print('$p client:', 'an MPTCP subflow' if 'tcp-ulp-mptcp' in out else 'plain TCP')"; done
IPPROTO_MPTCP client: an MPTCP subflow
IPPROTO_TCP client: plain TCP
```
<!-- capture: MPTCP for the first client and plain TCP for the second -->

- **`socket.socket(..., socket.IPPROTO_MPTCP)`** is how a Linux program asks for MPTCP; the second client asks for TCP.
- **`ss -tniH`**: TCP sockets, numeric, with internal TCP information (`-i`), no header line (`-H`).

On the lab's one loopback path, MPTCP has nothing to add; on a server with several addresses, the kernel's path manager (`ip mptcp endpoint`) announces them to clients so they can open subflows to each. nginx itself only accepts: the paths are the kernel's business, and nginx sees one connection. A load balancer in front that does not speak MPTCP turns every connection back into TCP, so the parameter belongs on the machine clients reach directly.

```console runnable
$ sudo rm /etc/nginx/conf.d/closing.conf /etc/nginx/conf.d/multipath.conf; sudo nginx -s reload
```

## How others do it

Every server in front of applications sets the same limits, with its own names and defaults:

| | Idle keep-alive | Request header timeout | Body and response timeouts | Body size limit | Header limits, and the code |
| --- | --- | --- | --- | --- | --- |
| **nginx** | `keepalive_timeout 75s` (65 in the stock file), `keepalive_requests 1000` | `client_header_timeout 60s`, the whole header; closes without an answer | `client_body_timeout`, `send_timeout`, 60s between two reads or writes | `client_max_body_size 1m`, 413 | `large_client_header_buffers 4 8k`, `max_headers 1000`; 414, and 400 (494 inside) |
| **Apache httpd** | `KeepAlive On`, `KeepAliveTimeout 5`, `MaxKeepAliveRequests 100` | `RequestReadTimeout header=20-40,MinRate=500`; sends 408 | `body=20,MinRate=500`; `Timeout 60` for I/O | `LimitRequestBody`, 1 GiB since 2.4.54 (unlimited before), 413 | `LimitRequestLine 8190` (414), `LimitRequestFieldSize 8190`, `LimitRequestFields 100` (400) |
| **HAProxy** | `timeout http-keep-alive`, else `http-request`, else `client` | `timeout http-request`, the whole header; sends 408 | `timeout client`, inactivity, infinite if unset; `option http-buffer-request` puts the body under `http-request` | no directive: `http-request deny deny_status 413 if { req.hdr_val(content-length) gt ... }` | `tune.bufsize 16384` less `tune.maxrewrite`, `tune.http.maxhdr 101`; 400 |
| **Caddy** | `servers { timeouts { idle 5m } }` | `read_header 1m` | `read_body`, `write`: no timeout by default | `request_body { max_size ... }`, 413 | `max_header_size 16KiB`, 431 |
| **Traefik** | `transport.respondingTimeouts.idleTimeout 180s`; `keepAliveMaxRequests`, `keepAliveMaxTime` off | `readTimeout 60s`, for reading the request | `writeTimeout 0s`, none | the Buffering middleware's `maxRequestBodyBytes`, 413; unlimited by default | `http.maxHeaderBytes`, 1 MiB |
| **Envoy** | `common_http_protocol_options.idle_timeout 1h`; no request limit | `request_headers_timeout`, off by default | `stream_idle_timeout 5m`; `request_timeout` off; a route's `timeout 15s` | the buffer filter's `max_request_bytes`, 413 | `max_request_headers_kb 60`, `max_headers_count 100`; 431 |

Sources: Apache's [core](https://httpd.apache.org/docs/2.4/mod/core.html) and [mod_reqtimeout](https://httpd.apache.org/docs/2.4/mod/mod_reqtimeout.html) pages, and its [protocol.c](https://github.com/apache/httpd/blob/2.4.x/server/protocol.c) for the status codes; HAProxy's [configuration manual](https://docs.haproxy.org/3.2/configuration.html); Caddy's [global options](https://caddyserver.com/docs/caddyfile/options) and [request_body](https://caddyserver.com/docs/caddyfile/directives/request_body); Traefik's [EntryPoints](https://doc.traefik.io/traefik/reference/install-configuration/entrypoints/) and [Buffering](https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/buffering/) pages; Envoy's [timeouts FAQ](https://github.com/envoyproxy/envoy/blob/main/docs/root/faq/configuration/timeouts.rst), [protocol.proto](https://github.com/envoyproxy/envoy/blob/main/api/envoy/config/core/v3/protocol.proto), [http_connection_manager.proto](https://github.com/envoyproxy/envoy/blob/main/api/envoy/extensions/filters/network/http_connection_manager/v3/http_connection_manager.proto) and [buffer.proto](https://github.com/envoyproxy/envoy/blob/main/api/envoy/extensions/filters/http/buffer/v3/buffer.proto).

What stands out:

- **Who answers a slow client.** Apache and HAProxy send a 408; nginx closes and writes the 408 only in its log.
- **Trickled bodies.** Apache's `MinRate` is the only built-in minimum rate here: a body that arrives at a byte a second runs out of time. nginx, HAProxy's `timeout client` and Caddy's `read_body` count time, not bytes, and rely on connection limits per client.
- **Body limits.** nginx and Apache have a default (1 MB and 1 GiB); HAProxy, Caddy, Traefik and Envoy accept any size until you set one, HAProxy with a rule rather than a directive.
- **Header errors.** Caddy and Envoy send the standard 431; nginx, Apache and HAProxy send 400, and nginx's `error_page 494` can send 431. Traefik's 1 MiB header limit is the most generous; Envoy's 60 KiB and Caddy's 16 KiB are larger than nginx's 8 KB per line.
- **Idle connections.** Apache keeps them 5 seconds, nginx 65 to 75, Traefik 3 minutes, Caddy 5, Envoy an hour. A load balancer in front must keep its own idle timeout shorter than the server behind it, or it will send requests into connections the server is closing, the race the first lesson showed.

When you would pick each, for this job:

- **nginx**: one place for every limit per location, defaults that suit a web front, and keep-alive controls as fine as `keepalive_min_timeout`.
- **Apache httpd**: when `.htaccess` or its modules are already in use, and for `mod_reqtimeout`'s minimum rate against slow clients.
- **HAProxy**: when limits should be rules, combined with ACLs and stick tables per client, and the edge should answer 408 itself.
- **Caddy**: for standard answers, 431 and 413, with automatic HTTPS and little configuration.
- **Traefik**: when the limits belong to routes that come from Docker or Kubernetes labels, as middlewares.
- **Envoy**: for per-route timeouts and stream-aware idle timeouts in a service mesh, configured over xDS.

A CDN or a cloud load balancer in front has idle timeouts and body limits of its own, and the lowest limit on the path wins: an upload that nginx allows can be refused before it reaches nginx. [[cdns-and-cloud-load-balancers]] lists them, and Part 8 runs Apache, HAProxy, Caddy, Traefik and Envoy beside nginx.

```mistakes
- **`lingering_close off` to free connections faster.** It brings back the reset problem; lower `lingering_time` instead.
- **Reading a long `$request_time` on a 413 as a slow request.** The access log line waits for the lingering close.
- **Expecting `reset_timedout_connection` to reset idle keep-alive connections.** Those are closed normally; only timed-out requests and 444s are reset.
- **Adding `multipath` without checking the kernel.** `nginx -t` fails where MPTCP is missing; check `net.mptcp.enabled` first.
- **Forgetting that `multipath` turns on `SO_REUSEPORT`.** Other processes of the same user can then share the port.
- **A load balancer with a longer idle timeout than nginx.** It reuses connections nginx has just closed; keep the one in front shorter.
```

## Practice

```quiz
id: cl-why
question: "Why does nginx linger before closing a connection whose upload it refused?"
options:
  - "To finish reading the body for the access log"
  - text: "So the client's further data does not meet a closed socket, whose reset could destroy the 413 before the client reads it"
    correct: true
  - "To give the back end time to answer"
  - "Because TCP requires a 30-second wait"
explain: "RFC 9112's tear-down: half-close, read and drop, then close."
```

```quiz
id: cl-on
question: "With `lingering_close on;`, when does nginx linger?"
options:
  - "On every connection it closes"
  - text: "When heuristics say the client may still be sending, such as a request that ended while its body was being read"
    correct: true
  - "Only for HTTP/2"
  - "Never, unless lingering_time is set"
explain: "`always` lingers on every close; `on` only when more data is likely."
```

```quiz
id: cl-times
question: "`lingering_time 30s; lingering_timeout 5s;` and a client that sends a chunk every 2 seconds after a 413. When does nginx close?"
options:
  - "After 5 seconds"
  - text: "After about 30 seconds: data keeps coming within 5 seconds, so only lingering_time ends it"
    correct: true
  - "At once"
  - "Never, while data keeps coming"
explain: "lingering_timeout is the wait for more data; lingering_time is the limit in all."
```

```quiz
id: cl-reset
question: "What does `reset_timedout_connection on;` do to a connection that `send_timeout` ends?"
options:
  - "It sends a 408 first"
  - text: "It closes with SO_LINGER 0, so the kernel sends an RST and frees the socket and its buffers at once"
    correct: true
  - "It keeps the socket in FIN-WAIT-1 for a minute"
  - "It retries the send"
explain: "Without it, the closed socket can sit in FIN-WAIT-1 with full buffers."
```

```quiz
id: cl-444
question: "With `reset_timedout_connection on;`, what does curl print for a location with `return 444;`?"
options:
  - "(52) Empty reply from server"
  - text: "(56) Recv failure: Connection reset by peer"
    correct: true
  - "HTTP/1.1 444"
  - "(28) Operation timed out"
explain: "Since 1.15.2 the option resets 444 connections too."
```

```quiz
id: cl-mptcp
question: "Why does adding `multipath` to a `listen` line turn on `SO_REUSEPORT`?"
options:
  - "MPTCP requires one socket per worker"
  - text: "So that a reload can bind the new MPTCP socket while the old TCP socket on the same address is still open"
    correct: true
  - "To spread subflows across workers"
  - "It does not; reuseport must be written"
explain: "The source sets it on both the old and the new socket to allow the transition between protocols."
```

```quiz
id: cl-431-others
question: "Which of these send 431 for request headers that are too large, out of the box?"
options:
  - text: "Caddy"
    correct: true
  - text: "Envoy"
    correct: true
  - "nginx"
  - "HAProxy"
explain: "nginx and HAProxy answer 400, Apache too; nginx can send 431 with error_page 494."
```

```task
id: cl-linger
title: Shorter lingering for refused uploads
goal: |
  Write `/etc/nginx/conf.d/linger.conf` with a server on port 8098 (no other server uses it) whose `/upload` passes to app1 (`proxy_pass http://127.0.0.1:8081;`) and accepts bodies up to 1 kilobyte. After refusing a body, nginx should go on reading and dropping what the client sends for 3 seconds at most in all, and stop after 1 second without data. Reload.
hints:
  - "`client_max_body_size 1k;`"
  - "`lingering_time 3s;` and `lingering_timeout 1s;`, in the server or the location."
setup: |
  nlab backends 1
checks:
  - name: A small upload reaches app1
    run: curl -sS -m 10 --data-binary 'hi' http://127.0.0.1:8098/upload 2>&1
    expect: '{"bytes": 2}'
    within: 30
  - name: The lingering times are set
    run: sudo grep -o -E 'lingering_(time|timeout)\s+[^;]+;' /etc/nginx/conf.d/linger.conf 2>&1 | tr -s ' ' | sort
    match: 'lingering_time 3s?;\nlingering_timeout 1s?;'
  - name: A client that keeps sending after the 413 is cut off within 6 s
    run: |
      python3 -c '
      import socket, time
      s = socket.create_connection(("127.0.0.1", 8098), timeout=10)
      s.sendall(b"POST /upload HTTP/1.1\r\nHost: linger.test\r\nTransfer-Encoding: chunked\r\n\r\n")
      chunk = b"400\r\n" + b"a" * 1024 + b"\r\n"
      start, t413, reply, ended, result = time.monotonic(), None, b"", False, "still open after 15 s"
      while time.monotonic() - start < 15:
          try:
              s.sendall(chunk)
              if ended:
                  time.sleep(0.3)
                  continue
              s.settimeout(0.3)
              d = s.recv(65536)
          except TimeoutError:
              continue
          except OSError:
              ok = b" 413 " in reply and t413 is not None and time.monotonic() - t413 < 6
              result = "cut off within 6 s of the 413" if ok else "closed, reply %r" % reply[:30]
              break
          if d and t413 is None:
              t413 = time.monotonic()
          ended = ended or not d
          reply += d
      print(result)
      ' 2>&1
    expect: cut off within 6 s of the 413
solution: |
  sudo tee /etc/nginx/conf.d/linger.conf > /dev/null <<'EOF'
  server {
      listen 8098;
      client_max_body_size 1k;
      lingering_time 3s;
      lingering_timeout 1s;

      location /upload { proxy_pass http://127.0.0.1:8081; }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: cl-reset-dead
title: Reset dead downloads and scanners
goal: |
  `~/lab/files/big.bin` is a 64 MB file. Write `/etc/nginx/conf.d/dead.conf` with a server on port 8092 (no other server uses it) that serves `/home/learner/lab/files`, ends a download whose client takes nothing for 3 seconds with a TCP reset rather than a plain close, and answers `/scan` with no response at all, also with a reset. Reload.
hints:
  - "`send_timeout 3s;` ends the download; `reset_timedout_connection on;` makes it a reset."
  - "`location = /scan { return 444; }`: the option resets 444s too."
setup: |
  mkdir -p /home/learner/lab/files && truncate -s 64M /home/learner/lab/files/big.bin
checks:
  - name: The file is served
    run: curl -sS -m 10 -I -o /dev/null -w '%{http_code} %header{content-length}' http://127.0.0.1:8092/big.bin 2>&1
    expect: 200 67108864
    within: 30
  - name: A client that reads nothing is reset, not left in FIN-WAIT-1
    run: |
      python3 -c '
      import socket, subprocess, time
      s = socket.create_connection(("127.0.0.1", 8092), timeout=10)
      port = s.getsockname()[1]
      s.sendall(b"GET /big.bin HTTP/1.1\r\nHost: dead.test\r\n\r\n")
      def ss(state):
          f = f"( sport = :8092 and dport = :{port} )"
          return subprocess.run(["ss", "-tnH", "state", state, f], capture_output=True, text=True).stdout.strip()
      result = "still sending after 15 s"
      for _ in range(60):
          if not ss("established"):
              result = "left in FIN-WAIT-1" if ss("fin-wait-1") else "reset"
              break
          time.sleep(0.25)
      print(result)
      ' 2>&1
    expect: reset
  - name: /scan is reset (curl exit 56)
    run: curl -s -m 10 -o /dev/null http://127.0.0.1:8092/scan; echo $?
    expect: "56"
solution: |
  sudo tee /etc/nginx/conf.d/dead.conf > /dev/null <<'EOF'
  server {
      listen 8092;
      root /home/learner/lab/files;
      send_timeout 3s;
      reset_timedout_connection on;

      location = /scan { return 444; }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
