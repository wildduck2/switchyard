---
id: client-timeouts
title: "Client timeouts, 408 and 499"
summary: "A client can stall nginx at every step: by saying nothing, by never finishing its headers, by stopping halfway through a body, or by not reading the answer. client_header_timeout, client_body_timeout and send_timeout end each case, and the logs show which one it was: a 408 that nginx writes down but never sends, a 200 with too few bytes, a 400 for a body cut short. When the client is the one who gives up first, nginx logs its own code, 499."
minutes: 40
objectives:
  - "Say which timeout guards each step of a request, and whether it counts the whole step or the gap between two reads or writes"
  - "Close silent and slow clients with `client_header_timeout`, and see why trickling headers does not keep a connection"
  - "Stop a stalled upload with `client_body_timeout`, and see that a trickled body is not stopped"
  - "Read a 408 in the access log and know the client was sent nothing"
  - "Find a client that stopped reading as a short 200 and a `send_timeout` line, and see its socket left in FIN-WAIT-1"
  - "Produce a 499 and a 400 for a body cut short, and read both in the access and error logs"
sources:
  - title: "nginx: client_header_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#client_header_timeout
  - title: "nginx: client_body_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#client_body_timeout
  - title: "nginx: send_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#send_timeout
  - title: "nginx: embedded variables ($request_time, $body_bytes_sent)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#var_request_time
  - title: "nginx source: src/http/ngx_http_request.c (client timed out, close with 408)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.c
  - title: "nginx source: src/http/ngx_http_request_body.c (the body timeout and a body cut short)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request_body.c
  - title: "nginx source: src/http/ngx_http_request.h (the status codes, 499)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.h
  - title: "ss(8): states and timers"
    url: https://man7.org/linux/man-pages/man8/ss.8.html
  - title: "curl man page: --max-time and the exit codes"
    url: https://curl.se/docs/manpage.html
  - title: "Apache httpd: mod_reqtimeout"
    url: https://httpd.apache.org/docs/2.4/mod/mod_reqtimeout.html
  - title: "HAProxy 3.2 configuration manual (timeout http-request)"
    url: https://www.haproxy.org/download/3.2/doc/configuration.txt
---

## Where a client can stall nginx

A request goes through four steps on its connection, and a client can stop at any of them: before sending anything, in the middle of the headers, in the middle of a body, or by not reading the response. Each step has a timer. Three directives of [ngx_http_core_module](https://nginx.org/en/docs/http/ngx_http_core_module.html#client_header_timeout) set them:

| Syntax | Default | Context |
| --- | --- | --- |
| `client_header_timeout time;` | `client_header_timeout 60s;` | `http`, `server` |
| `client_body_timeout time;` | `client_body_timeout 60s;` | `http`, `server`, `location` |
| `send_timeout time;` | `send_timeout 60s;` | `http`, `server`, `location` |

The wording of the docs is precise, and it matters:

- **`client_header_timeout`**: "If a client does not transmit the entire header within this time, the request is terminated with the 408 (Request Time-out) error." The entire header, in one stretch.
- **`client_body_timeout`**: "The timeout is set only for a period between two successive read operations, not for the transmission of the whole request body." A gap, reset by every read.
- **`send_timeout`**: "The timeout is set only between two successive write operations, not for the transmission of the whole response. If the client does not receive anything within this time, the connection is closed." A gap again.

[[what-nginx-is]] closed a silent connection with `client_header_timeout`; this lesson runs every case, and reads each in both logs. The idle wait between two requests of a keep-alive connection is `keepalive_timeout`, from the previous lesson.

## The lab

A back end for the two locations that need one, a 64 MB file for downloads, and a server that is the default for port 80, so every request that reaches port 80 lands in it, broken ones included:

```console runnable
$ nlab backends 1
app1 ready on 127.0.0.1:8081
```
<!-- capture: nlab's one line -->

```sh runnable
mkdir -p ~/lab/site && echo ok > ~/lab/site/ok.txt && truncate -s 64M ~/lab/site/big.bin
sudo rm /etc/nginx/conf.d/default.conf
sudo tee /etc/nginx/conf.d/timeouts.conf > /dev/null <<'EOF'
log_format limits '$status sent=$body_bytes_sent time=$request_time "$request"';

server {
    listen 80 default_server;
    server_name example.test;
    root /home/learner/lab/site;
    default_type text/plain;
    error_log /var/log/nginx/error.log info;
    access_log /var/log/nginx/limits.log limits;

    client_header_timeout 5s;
    client_body_timeout 5s;
    send_timeout 5s;

    location / { }
    location /upload { proxy_pass http://127.0.0.1:8081; }
    location /slow { proxy_pass http://127.0.0.1:8081; }
}
EOF
```

- **`truncate -s 64M`** makes a 64 MB file without writing it: a sparse file of zeros that takes no disk space.
- **`log_format limits`** is a short access log format for this lesson, at `http` level since a `conf.d` file is read there ([[logging]]): the status, **`$body_bytes_sent`** ("number of bytes sent to a client, not counting the response header"), **`$request_time`** ("time elapsed since the first bytes were read from the client") and the request line.
- **`error_log ... info`** shows what happens to client connections; the stock `notice` hides it.
- **The three timeouts at 5 seconds**, so each case takes seconds rather than a minute.
- **`proxy_pass http://127.0.0.1:8081;`** hands the request to app1. [[reverse-proxy-basics]] takes it apart; here it only gives an upload somewhere to go, since nginx reads a request body only for a handler that wants it, and gives `/slow` a back end that takes its time.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/ok.txt 2>/dev/null | grep -qx ok || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --data-binary 'hello' http://example.test/upload; tail -n 1 /var/log/nginx/limits.log
{"bytes": 5}
200 sent=12 time=0.004 "POST /upload HTTP/1.1"
```
<!-- capture: app1 counted 5 bytes; the access log line with 200 and 12 bytes; the time varies -->

`--data-binary 'hello'` POSTs five bytes, app1 counted them, and the access log has the first line in the new format.

Two small clients do what curl cannot: send part of a request and stop. **`raw.py`** sends what it reads on standard input, with each `\n` turned into `\r\n`, then either closes at once, or waits for the server and reports what came back and how the connection ended; a third argument makes it sit for that many seconds before reading anything. **`drip.py`** sends the request line (or, for `body`, all the headers) at once and the rest one byte at a time:

```sh runnable
cat > ~/lab/raw.py <<'EOF'
import socket, sys, time

port, wait = int(sys.argv[1]), float(sys.argv[2])
pause = float(sys.argv[3]) if len(sys.argv) > 3 else 0
data = sys.stdin.buffer.read().replace(b"\n", b"\r\n")
s = socket.create_connection(("127.0.0.1", port))
s.sendall(data)
start = time.monotonic()
if wait == 0:
    s.close()
    print(f"sent {len(data)} bytes, then closed the connection")
    sys.exit()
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
cat > ~/lab/drip.py <<'EOF'
import socket, sys, time

mode, interval = sys.argv[1], float(sys.argv[2])
data = sys.stdin.buffer.read().replace(b"\n", b"\r\n")
mark = b"\r\n\r\n" if mode == "body" else b"\r\n"
first = data.index(mark) + len(mark)
s = socket.create_connection(("127.0.0.1", 80))
s.sendall(data[:first])
start, sent, end = time.monotonic(), first, "the request is still going"
s.settimeout(interval)
while time.monotonic() - start < 12:
    try:
        if s.recv(4096) == b"":
            end = "the server closed the connection"
            break
    except TimeoutError:
        pass
    except ConnectionResetError:
        end = "the server reset the connection"
        break
    if sent == len(data):
        end = "the whole request was sent"
        break
    s.sendall(data[sent:sent + 1])
    sent += 1
print(f"{time.monotonic() - start:.1f} s: {end}, {sent - first} bytes dripped")
EOF
```

- **`python3 ~/lab/raw.py PORT WAIT [PAUSE]`**: `WAIT` 0 closes right after sending; otherwise the client waits up to `WAIT` seconds for each piece of the answer. Its report gives the time since the request was sent, how the connection ended, the bytes received and their first line.
- **`python3 ~/lab/drip.py header|body INTERVAL`**: one byte every `INTERVAL` seconds, for 12 seconds at most, stopping early if the server closes the connection.

## Saying nothing

A client that connects and sends nothing:

```console runnable
$ python3 ~/lab/raw.py 80 20 < /dev/null; tail -n 1 /var/log/nginx/error.log; tail -n 1 /var/log/nginx/limits.log
5.0 s: the server closed the connection; 0 bytes back, first line: nothing
2026/11/16 12:01:05 [info] 1402#1402: *6 client timed out (110: Connection timed out) while waiting for request, client: 127.0.0.1, server: 0.0.0.0:80
200 sent=12 time=0.004 "POST /upload HTTP/1.1"
```
<!-- capture: closed after 5 s; the error log line names "while waiting for request"; the access log's last line is still the upload -->

- **`< /dev/null`** gives the client nothing to send.
- **`client timed out (110: Connection timed out)`**: the timer ran out; `110` is Linux's `ETIMEDOUT`.
- **`while waiting for request`** is what nginx was doing: it had not received a byte. **`server: 0.0.0.0:80`** is the listening address, since no request exists yet to name a server.
- **No access log line.** There was no request to log; the last line is still the upload.

The timer is `client_header_timeout`, started when nginx accepted the connection. It runs on when the first bytes arrive, so a new connection has `client_header_timeout` in all to deliver its whole request line and headers. On a keep-alive connection, the wait for the next request is `keepalive_timeout`, and the header clock starts with its first byte.

## Headers that never end

The request line and a `Host`, but no blank line to end the headers:

```console runnable
$ printf 'GET /stall HTTP/1.1\nHost: example.test\n' | python3 ~/lab/raw.py 80 20; tail -n 1 /var/log/nginx/error.log; tail -n 1 /var/log/nginx/limits.log
5.0 s: the server closed the connection; 0 bytes back, first line: nothing
2026/11/16 12:01:20 [info] 1402#1402: *7 client timed out (110: Connection timed out) while reading client request headers, client: 127.0.0.1, server: example.test, request: "GET /stall HTTP/1.1", host: "example.test"
408 sent=0 time=5.001 "GET /stall HTTP/1.1"
```
<!-- capture: closed after 5 s with nothing sent back; the error line "while reading client request headers"; the access log has 408 and 0 bytes -->

- **`while reading client request headers`**, and this time **`server: example.test`**, **`request:`** and **`host:`**: the request line and the `Host` header had arrived, so the request had chosen its server.
- **`408 sent=0`** in the access log: nginx records the request as 408, Request Time-out.
- **The client got nothing**: 0 bytes, then the end of the connection.

## A 408 is logged, not sent

The docs say the request "is terminated with the 408 (Request Time-out) error", and the access log agrees, but no 408 went on the wire. In the [source](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.c), a header timeout calls `ngx_http_close_request(r, NGX_HTTP_REQUEST_TIME_OUT)`: close, not answer. The code is passed along only so the access log has a status to write. A client that stalls is not expected to read an answer, and writing one would cost more work for a connection that is being dropped.

Other servers answer: Apache httpd's `mod_reqtimeout` says "a `408 REQUEST TIME OUT` error is sent" ([mod_reqtimeout](https://httpd.apache.org/docs/2.4/mod/mod_reqtimeout.html)), and HAProxy's `timeout http-request` says "an HTTP 408 response is sent to the client" ([configuration](https://www.haproxy.org/download/3.2/doc/configuration.txt)). With nginx, a client sees a closed connection, and the 408 exists only in nginx's own log.

## Dripping headers

A slow-headers attack, the kind a tool called Slowloris made famous, holds connections open by sending a little more of the header now and then, so the server never gives up. Here a byte a second, after the request line:

```console runnable
$ printf 'GET /drip HTTP/1.1\nHost: example.test\nX-Slow: 1\n\n' | python3 ~/lab/drip.py header 1; tail -n 1 /var/log/nginx/limits.log
5.0 s: the server closed the connection, 4 bytes dripped
408 sent=0 time=5.002 "GET /drip HTTP/1.1"
```
<!-- capture: closed at about 5 s although bytes kept arriving; 408 in the access log -->

The connection was closed at 5 seconds, although a byte had arrived every second: `client_header_timeout` covers the whole header, so the drip bought nothing. Each connection that tries it costs nginx at most one `client_header_timeout`.

**Which server's value counts.** `client_header_timeout` is valid in `http` and `server`, but its timer starts when the connection is accepted, before any `Host` is read, so the value that counts is the one of the default server for the address and port, the server this lab made `default_server` (or, on HTTPS, the server SNI chose). A different value in a name-based server does not shorten it. Set it at `http` level or in the default server.

## A body that stops

The headers announce 100 bytes of body, and 10 arrive:

```console runnable
$ printf 'POST /upload HTTP/1.1\nHost: example.test\nContent-Length: 100\n\n0123456789' | python3 ~/lab/raw.py 80 20; tail -n 1 /var/log/nginx/limits.log; grep -c 'request body' /var/log/nginx/error.log
5.0 s: the server closed the connection; 0 bytes back, first line: nothing
408 sent=0 time=5.004 "POST /upload HTTP/1.1"
0
```
<!-- capture: closed after 5 s; 408 in the access log; the text says nginx writes no error line for a body timeout, so the count is 0 -->

- **`Content-Length: 100`** promises 100 bytes; `0123456789` is 10.
- **`408 sent=0`**: `client_body_timeout` ran out 5 seconds after the last read, and nginx closed the connection, again without an answer. The request never reached app1: with the default request buffering, nginx reads the whole body before it connects to the back end ([[buffering-timeouts-and-errors]]).
- **`grep -c 'request body'`** counts error log lines that mention the request body: **0**. In nginx's source, the body timeout finalizes the request with 408 and writes no error log line of its own; only the access log shows it.

Now the same body, one byte a second:

```console runnable
$ printf 'POST /upload HTTP/1.1\nHost: example.test\nContent-Length: 100\n\n%0100d' 0 | python3 ~/lab/drip.py body 1; i=0; until tail -n 1 /var/log/nginx/limits.log | grep -q '^400' || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; tail -n 1 /var/log/nginx/limits.log
12.0 s: the request is still going, 11 bytes dripped
400 sent=0 time=12.002 "POST /upload HTTP/1.1"
```
<!-- capture: the drip is still going at 12 s; when the script exits, nginx logs 400 -->

- **`%0100d`** with the argument `0` prints a 0 padded to 100 digits: a 100-byte body.
- **Still going at 12 seconds**, more than twice the 5-second timeout: every byte reset the timer, as the docs say. At a byte a second, this upload would hold its connection for 100 seconds, and a 1 MB one for 12 days.
- **`400`**: the script gave up at 12 seconds and closed the connection, which is the next case.

nginx has no minimum rate for a body: Apache's `RequestReadTimeout` has `MinRate=500` by default, which extends the timeout by a second for every 500 bytes received, so a trickle runs out of time. In nginx, the defences are the number of connections one client may hold, `limit_conn` in [[rate-and-connection-limits]], and a `client_max_body_size` that keeps bodies small, in the next lesson.

## A body cut short

The same 10 bytes, then the client closes the connection:

```console runnable
$ n=$(wc -l < /var/log/nginx/limits.log); printf 'POST /upload HTTP/1.1\nHost: example.test\nContent-Length: 100\n\n0123456789' | python3 ~/lab/raw.py 80 0; i=0; until [ "$(wc -l < /var/log/nginx/limits.log)" -gt "$n" ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; grep prematurely /var/log/nginx/error.log | tail -n 1; tail -n 1 /var/log/nginx/limits.log
sent 76 bytes, then closed the connection
2026/11/16 12:02:31 [info] 1402#1402: *11 client prematurely closed connection while reading client request body, client: 127.0.0.1, server: example.test, request: "POST /upload HTTP/1.1", host: "example.test"
400 sent=0 time=0.001 "POST /upload HTTP/1.1"
```
<!-- capture: the "prematurely closed" line while reading the body, and 400 in the access log -->

- **`n=$(wc -l < ...)`** counts the access log's lines first, and the loop waits for one more: the last line is already a 400, the drip's.
- **`client prematurely closed connection while reading client request body`**: nginx read the end of the connection where it expected 90 more bytes.
- **`400`**: the source returns `NGX_HTTP_BAD_REQUEST` for a body that ends early. Nothing could be sent, since the client is gone; like the 408s, the code is for the log.

An upload that a user cancels, a mobile client that loses its network, or a proxy in front that gives up, all show up this way: a 400 with `sent=0` and this `info` line. Read the error log before blaming the request.

## A client that stops reading

The last timer is for the answer. The client asks for the 64 MB file and then sits for 8 seconds without reading a byte. Meanwhile the loop waits for nginx's verdict in the error log, and `ss` shows nginx's end of the connection:

```console runnable
$ n=$(grep -c 'while sending response' /var/log/nginx/error.log); printf 'GET /big.bin HTTP/1.1\nHost: example.test\n\n' | python3 ~/lab/raw.py 80 10 8 & i=0; until [ "$(grep -c 'while sending response' /var/log/nginx/error.log)" -gt "$n" ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 0.25; done; ss -tno state fin-wait-1 '( sport = :80 )'; wait; tail -n 1 /var/log/nginx/limits.log; grep 'while sending response' /var/log/nginx/error.log | tail -n 1
[1] 1520
Recv-Q Send-Q  Local Address:Port  Peer Address:Port
0      2621440     127.0.0.1:80       127.0.0.1:49866 timer:(persist,1.6sec,0)
8.0 s: the server closed the connection; 6291707 bytes back, first line: HTTP/1.1 200 OK
[1]+  Done                    printf 'GET /big.bin HTTP/1.1\nHost: example.test\n\n' | python3 ~/lab/raw.py 80 10 8
200 sent=6291456 time=5.006 "GET /big.bin HTTP/1.1"
2026/11/16 12:02:50 [info] 1402#1402: *12 client timed out (110: Connection timed out) while sending response to client, client: 127.0.0.1, server: example.test, request: "GET /big.bin HTTP/1.1", host: "example.test"
```
<!-- capture: a FIN-WAIT-1 socket with a large Send-Q and a persist timer; the client receives exactly the header plus the bytes the access log reports; the byte counts vary with the kernel's buffers -->

- **`&`** runs the client in the background, and **`wait`** waits for it at the end; **`[1] 1520`** and **`[1]+ Done`** are bash's job messages.
- **`n=$(grep -c ...)`** counts the error log's `while sending response` lines first, and **the `until` loop** waits, fifteen seconds at most, for one more: the line nginx writes when `send_timeout` runs out. It came 5 seconds after the last write that the socket would take.
- **`state fin-wait-1`**: nginx had closed its end, and the kernel was holding it in **FIN-WAIT-1**: a socket whose owner has closed it, that still has data to send before its FIN. **`Send-Q 2621440`**: 2.5 MB that nginx had written and the kernel could not deliver, because the client's receive window was full. **`timer:(persist,...)`** is the "zero window probe timer": the kernel probes the client from time to time to see whether its window has opened.
- **The access log**: status **200**, since the status line went out long before, and **`sent=6291456`**, 6 MB of a 64 MB file. A 200 with fewer bytes than the file is how a stalled download looks in an access log. `time=5.006`: nginx logged it when it gave up, 5 seconds after the last progress.
- **The client**, when it finally read, got the header and exactly those 6 MB: the part already in its own buffer, then what the kernel's orphaned socket still held, then the end of the connection.

A client that reads slowly on purpose, a slow-read attack, is this case stretched out: it takes a few bytes now and then, just often enough to keep `send_timeout` from expiring, and holds the response in nginx's buffers. The orphaned socket is the price of a plain close: until the client reads or the kernel's probes give up, it keeps its buffer, here 2.5 MB of memory for a client that may be gone. `reset_timedout_connection`, in the last lesson of this module, drops such sockets at once.

## The client gives up first: 499

The client can time out too. `/slow?s=5` makes app1 wait 5 seconds before it answers, and curl gives it one:

```console runnable
$ curl -sS -m 1 'http://example.test/slow?s=5'; echo "curl exit $?"; i=0; until tail -n 1 /var/log/nginx/limits.log | grep -q '^499' || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; tail -n 1 /var/log/nginx/limits.log; grep prematurely /var/log/nginx/error.log | tail -n 1
curl: (28) Operation timed out after 1002 milliseconds with 0 bytes received
curl exit 28
499 sent=0 time=1.002 "GET /slow?s=5 HTTP/1.1"
2026/11/16 12:03:02 [info] 1402#1402: *14 epoll_wait() reported that client prematurely closed connection, so upstream connection is closed too while reading response header from upstream, client: 127.0.0.1, server: example.test, request: "GET /slow?s=5 HTTP/1.1", upstream: "http://127.0.0.1:8081/slow?s=5", host: "example.test"
```
<!-- capture: curl's exit 28; the access log's 499 after about 1 s; the epoll_wait line naming the upstream -->

- **`-m 1`** is curl's `--max-time`: one second for the whole transfer. **Exit code 28** is "Operation timeout".
- **`499`**: nginx's own code. The [header file](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.h) explains it: "HTTP does not define the code for the case when a client closed the connection while we are processing its request so we introduce own code to log such situation when a client has closed the connection before we even try to send the HTTP header to it". It never goes on the wire; nobody is left to send it to.
- **`epoll_wait() reported that client prematurely closed connection, so upstream connection is closed too`**: while it waited for app1, nginx watched the client's socket too; the kernel's event, `EPOLLRDHUP`, said the client had hung up, so nginx dropped the request to app1 as well. **`while reading response header from upstream`** says where it was; **`upstream:`** names the back end.

A 499 means the client stopped waiting, not that nginx did anything wrong, but many 499s on one location usually mean a back end slower than its clients' patience. nginx can be told to let the back end finish anyway, `proxy_ignore_client_abort on;`, which [[buffering-timeouts-and-errors]] covers with the proxy's own timeouts. 499 also turns up wherever nginx is still working on an answer when the client leaves, such as a request held back by `limit_req` in [[rate-and-connection-limits]].

## The timers, side by side

| Step | Directive | What it counts | On expiry | Access log | Error log, at `info` |
| --- | --- | --- | --- | --- | --- |
| A new connection, before the first byte | `client_header_timeout` | from the accept | close | nothing | `client timed out ... while waiting for request` |
| The request line and headers | `client_header_timeout` | the whole header | close, nothing sent | 408, 0 bytes | `client timed out ... while reading client request headers` |
| The body, for a handler that reads it | `client_body_timeout` | the gap between two reads | close, nothing sent | 408, 0 bytes | none |
| The body ends early | none | | close | 400, 0 bytes | `client prematurely closed connection while reading client request body` |
| The response | `send_timeout` | the gap between two writes | close | the status already sent, short bytes | `client timed out ... while sending response to client` |
| Between requests, keep-alive | `keepalive_timeout` | the idle gap | close | nothing | none |
| The client leaves first | none | | stop the work | 499 | `client prematurely closed connection` |

```console runnable
$ sudo rm /etc/nginx/conf.d/timeouts.conf; sudo nginx -s reload
```

The reset puts `default.conf` back; the tasks below do not need it.

```mistakes
- **Expecting clients to receive a 408.** nginx closes the connection and writes 408 only in its access log.
- **Setting `client_header_timeout` in a name-based server.** The timer starts before the name is known, with the default server's value.
- **Trusting `client_body_timeout` against slow uploads.** It counts the gap between reads; a byte every few seconds never trips it. Limit connections per client and body sizes.
- **Reading a short 200 as a server bug.** A 200 with fewer bytes than the file and a `while sending response to client` line is a client that stopped reading.
- **Treating 499 as nginx's error.** The client left first; look at how long the back end took.
- **Looking for timeouts in the error log at the stock level.** They are written at `info`, below the stock `notice`.
```

## Practice

```quiz
id: to-408
question: "A client sends half its headers and stops. With `client_header_timeout 10s;`, what does the client receive after 10 seconds?"
options:
  - "A 408 Request Time-out page"
  - "A 400 Bad Request page"
  - text: "Nothing: nginx closes the connection, and the 408 is only in the access log"
    correct: true
  - "A 504 Gateway Timeout"
explain: "nginx closes timed-out requests without an answer; the code is for the log."
```

```quiz
id: to-drip
question: "A client sends one header byte every 2 seconds, and the default server has `client_header_timeout 15s;`. When does nginx close the connection?"
options:
  - "Never: every byte resets the timer"
  - text: "About 15 seconds after the connection was accepted"
    correct: true
  - "After 15 seconds without a byte"
  - "After 60 seconds, the default"
explain: "client_header_timeout covers the whole header; the body and send timeouts are the ones that count gaps."
```

```quiz
id: to-body-gap
question: "`client_body_timeout 10s;` and a client uploading 1 MB at one byte every 5 seconds. What happens?"
options:
  - text: "The upload keeps going; every byte resets the 10-second timer"
    correct: true
  - "nginx closes it after 10 seconds with 408"
  - "nginx answers 413"
  - "nginx closes it after 60 seconds"
explain: "The body timeout is for a gap between two reads. Limits on connections per client and on body size are the defence."
```

```quiz
id: to-send
question: "The access log has `200` for a 500 MB file, with 4 MB sent, and the error log says `client timed out ... while sending response to client`. What happened?"
options:
  - "The file was truncated on disk"
  - text: "The client stopped reading, and send_timeout closed the connection"
    correct: true
  - "The client's request timed out before the answer started"
  - "nginx ran out of memory"
explain: "The status went out first; the bytes stopped when the client stopped taking them."
```

```quiz
id: to-499
question: "What does a 499 in the access log mean?"
options:
  - "nginx refused the request"
  - "The back end answered 499"
  - text: "The client closed the connection before nginx sent the response header"
    correct: true
  - "The request header was too large"
explain: "It is nginx's own code, written only to the log; no client ever receives it."
```

```quiz
id: to-default-server
question: "Port 80 has a default server with `client_header_timeout 60s;` and `api.example.test` with `client_header_timeout 5s;`. A client opens a connection, sends `GET / HTTP/1.1` and `Host: api.example.test`, and stops. When is it closed?"
options:
  - "After 5 seconds, the value of the server it asked for"
  - text: "After 60 seconds, the default server's value, since the timer started before the name was read"
    correct: true
  - "After 65 seconds"
  - "Never"
explain: "The header timer starts when the connection is accepted, with the default server's configuration."
```

```task
id: to-guard
title: Guard an upload port
goal: |
  Write `/etc/nginx/conf.d/guard.conf` with a server on port 8094 (no other server uses it) that:

  - passes `/upload` to app1 with `proxy_pass http://127.0.0.1:8081;`;
  - closes a connection whose request headers are not complete within 4 seconds;
  - closes a connection whose request body stops for 4 seconds;
  - writes its access log to `/var/log/nginx/guard.log` in the stock `main` format.

  Reload.
hints:
  - "`client_header_timeout 4s;` and `client_body_timeout 4s;` in the server. It is the only server on 8094, so it is the default for that port."
  - "`access_log /var/log/nginx/guard.log main;`"
setup: |
  nlab backends 1
checks:
  - name: An upload reaches app1
    run: curl -sS -m 10 --data-binary 'hello' http://127.0.0.1:8094/upload 2>&1
    expect: '{"bytes": 5}'
    within: 30
  - name: Unfinished headers are closed within 10 s and logged as 408
    run: |
      python3 -c '
      import socket, time
      s = socket.create_connection(("127.0.0.1", 8094), timeout=20)
      s.sendall(b"GET /x HTTP/1.1\r\nHost: guard.test\r\n")
      t = time.monotonic()
      try:
          d = s.recv(100)
      except OSError:
          d = b"(no answer and still open)"
      e = time.monotonic() - t
      print("closed" if d == b"" and e < 10 else "not closed in time: %.0f s %r" % (e, d))
      ' 2>&1; tail -n 1 /var/log/nginx/guard.log 2>&1 | cut -d'"' -f3 | awk '{print $1}'
    expect: |
      closed
      408
  - name: A stalled body is closed within 10 s
    run: |
      python3 -c '
      import socket, time
      s = socket.create_connection(("127.0.0.1", 8094), timeout=20)
      s.sendall(b"POST /upload HTTP/1.1\r\nHost: guard.test\r\nContent-Length: 100\r\n\r\n0123456789")
      t = time.monotonic()
      try:
          d = s.recv(100)
      except OSError:
          d = b"(no answer and still open)"
      e = time.monotonic() - t
      print("closed" if d == b"" and e < 10 else "not closed in time: %.0f s %r" % (e, d))
      ' 2>&1
    expect: closed
solution: |
  sudo tee /etc/nginx/conf.d/guard.conf > /dev/null <<'EOF'
  server {
      listen 8094;
      access_log /var/log/nginx/guard.log main;
      client_header_timeout 4s;
      client_body_timeout 4s;

      location /upload { proxy_pass http://127.0.0.1:8081; }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: to-drop
title: Drop clients that stop reading
goal: |
  `~/lab/files/big.bin` is a 64 MB file. Write `/etc/nginx/conf.d/files.conf` with a server for `static.example.test` on port 80 that serves `/home/learner/lab/files`, and closes a connection whose client has taken nothing of the response for 3 seconds. Reload.
hints:
  - "`root /home/learner/lab/files;` serves `/big.bin` from that folder."
  - "The timeout between two writes to the client is `send_timeout`."
setup: |
  mkdir -p /home/learner/lab/files && truncate -s 64M /home/learner/lab/files/big.bin
checks:
  - name: The file is served
    run: curl -sS -m 10 -I -o /dev/null -w '%{http_code} %header{content-length}' http://static.example.test/big.bin 2>&1
    expect: 200 67108864
    within: 30
  - name: A client that reads nothing is dropped within 15 s
    run: |
      python3 -c '
      import socket, subprocess, time
      s = socket.create_connection(("127.0.0.1", 80), timeout=10)
      port = s.getsockname()[1]
      s.sendall(b"GET /big.bin HTTP/1.1\r\nHost: static.example.test\r\n\r\n")
      state = "still sending after 15 s"
      for _ in range(60):
          out = subprocess.run(["ss", "-tnH", "state", "established", f"( sport = :80 and dport = :{port} )"], capture_output=True, text=True).stdout
          if not out.strip():
              state = "dropped"
              break
          time.sleep(0.25)
      print(state)
      ' 2>&1
    expect: dropped
solution: |
  sudo tee /etc/nginx/conf.d/files.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/files;
      send_timeout 3s;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
