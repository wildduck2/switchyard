---
id: request-smuggling
title: "Request smuggling and how nginx parses"
summary: "Request smuggling hides a second request inside the first, in the bytes a proxy and its back end count differently. Learn the classic forms, then send nginx the requests that make them possible and read what it does with each: both length headers, two Content-Lengths, an unknown or disguised Transfer-Encoding, Transfer-Encoding in HTTP/1.0, a bare LF in a chunked body. See nginx write its own framing for the back end, control header names with ignore_invalid_headers and underscores_in_headers and see why an underscore can impersonate a trusted header, watch nginx refuse connection-specific headers in HTTP/2 since 1.31.0, and know what the back end must do to agree."
minutes: 40
objectives:
  - "Explain CL.TE, TE.CL, TE.TE and CL.CL desync, and why upstream keepalive (default since 1.29.7) raises the stakes"
  - "Send the requests nginx refuses, and read each status and `client sent` log line"
  - "Show that nginx sends the back end its own Content-Length or chunked framing, never the client's"
  - "Control header names with `ignore_invalid_headers` and `underscores_in_headers`, and explain the `HTTP_X_USER` collision"
  - "Watch nginx refuse connection-specific headers in HTTP/2 (1.31.0), and say what a back end must do to agree"
sources:
  - title: "nginx: ignore_invalid_headers"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#ignore_invalid_headers
  - title: "nginx: underscores_in_headers"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#underscores_in_headers
  - title: "nginx: proxy_request_buffering"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_request_buffering
  - title: "nginx: CHANGES (1.29.4 bare LF in chunked bodies, 1.29.7 keepalive, 1.31.0 HTTP/2 and HTTP/3 headers)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: ngx_http_request.c (header checks)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.c
  - title: "RFC 9112: HTTP/1.1, 6.3 Message Body Length"
    url: https://www.rfc-editor.org/rfc/rfc9112#section-6.3
  - title: "RFC 9113: HTTP/2, 8.2.2 Connection-Specific Header Fields"
    url: https://www.rfc-editor.org/rfc/rfc9113#section-8.2.2
  - title: "RFC 3875: CGI, 4.1.18 Protocol-Specific Meta-Variables"
    url: https://www.rfc-editor.org/rfc/rfc3875#section-4.1.18
---

## Two parsers, one stream of bytes

HTTP/1.1 sends requests one after another on a connection, and nothing marks where one ends except the request itself. A body's length comes from one of two headers ([RFC 9112](https://www.rfc-editor.org/rfc/rfc9112#section-6.3)):

- **`Content-Length: N`**: the body is the next N bytes.
- **`Transfer-Encoding: chunked`**: the body comes in chunks, each a size in hexadecimal on its own line, then the bytes, until a chunk of size `0`.

A proxy and its back end each parse the same bytes. If they ever disagree about where a request ends, the leftover bytes become the start of the *next* request the back end reads, which may be another user's. That is **request smuggling**, or desync, and the classic forms are named after which header each side believes:

- **CL.TE**: the front end goes by `Content-Length`, the back end by `Transfer-Encoding`. The front forwards a body that the back end sees ending early, at a `0` chunk; the rest waits on the connection as a request prefix.
- **TE.CL**: the reverse; the back end stops at `Content-Length` inside what the front end saw as one chunked body.
- **TE.TE**: both support chunked, but one is fooled by a disguised header, `Transfer-Encoding: xchunked`, `Transfer-Encoding : chunked` or a header folded over two lines, and falls back to `Content-Length`.
- **CL.CL**: two `Content-Length` headers with different values, each side picking another.

The prefix that waits on the connection can turn the next user's request into one to an attacker's path, steal their headers into a body the attacker can read back, or poison a cache. It needs a connection shared between users, which is exactly what upstream keepalive is. Before 1.29.7 nginx closed every back-end connection after one request unless told otherwise; since 1.29.7 every `upstream` group keeps up to 32 idle connections per worker ([[reverse-proxy-basics]]), so a desync between nginx and its back end now reaches other clients' requests.

nginx's defence has two parts, and this lesson tries both: it refuses the ambiguous requests outright, and it never forwards the client's framing.

## A lab for raw requests

curl will not send a malformed request, so a few lines of Python will:

```sh runnable
mkdir -p ~/lab
cat > ~/lab/send.py <<'EOF'
import re, socket, sys

data = sys.stdin.buffer.read()
s = socket.create_connection(("127.0.0.1", 80))
s.sendall(data)
s.settimeout(1.5)
got, how = b"", "closed"
try:
    while True:
        chunk = s.recv(65536)
        if not chunk:
            break
        got += chunk
except TimeoutError:
    how = "kept open"
except ConnectionResetError:
    how = "reset"
lines = re.findall(rb"(?:^|\r\n)(HTTP/1\.[01] \d{3}[^\r\n]*)", got)
print("; ".join(l.decode() for l in lines) or "no response", "| connection", how)
EOF
```

**`python3 ~/lab/send.py`** sends its standard input to port 80 byte for byte, so each `\r\n` is written explicitly in `printf`, and a lone `\n` stays a lone LF. It then reads for up to 1.5 seconds and prints every status line it got back, and whether nginx closed the connection or kept it open for the next request.

The server proxies to one labapp through an `upstream` group, logs at `info` level, and is the default server of port 80 (the reason comes with the header names):

```console runnable
$ sudo rm /etc/nginx/conf.d/default.conf; nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/smuggle.conf > /dev/null <<'EOF'
upstream app {
    server 127.0.0.1:8081;
}

server {
    listen 80 default_server;
    http2 on;
    server_name www.example.test;
    error_log /var/log/nginx/smuggle.log info;

    location / {
        proxy_pass http://app;
    }
}
EOF
```

- **`error_log /var/log/nginx/smuggle.log info;`**: nginx logs most refused requests at `info`, below the stock `notice`, so this server lowers the level for its own log.
- **`http2 on;`** waits for the last section, where it lets plain-text HTTP/2 in on port 80.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://www.example.test/ 2>/dev/null | grep -q app1 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; printf 'GET / HTTP/1.1\r\nHost: www.example.test\r\n\r\nGET /second HTTP/1.1\r\nHost: www.example.test\r\n\r\n' | python3 ~/lab/send.py
HTTP/1.1 200 OK; HTTP/1.1 200 OK | connection kept open
```
<!-- capture: two 200 status lines from one write, and the connection kept open -->

Two requests in one write, pipelined, got two answers, and the connection stays open for a third. nginx found the boundary because a GET without a length header has no body. Smuggling is about making that boundary ambiguous.

## What nginx refuses

Six requests, each built to be read two ways:

```console runnable
$ printf 'POST / HTTP/1.1\r\nHost: www.example.test\r\nContent-Length: 6\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\nG' | python3 ~/lab/send.py
HTTP/1.1 400 Bad Request | connection closed

$ printf 'POST / HTTP/1.1\r\nHost: www.example.test\r\nContent-Length: 5\r\nContent-Length: 6\r\n\r\nhello!' | python3 ~/lab/send.py
HTTP/1.1 400 Bad Request | connection closed

$ printf 'POST / HTTP/1.1\r\nHost: www.example.test\r\nTransfer-Encoding: xchunked\r\n\r\n0\r\n\r\n' | python3 ~/lab/send.py
HTTP/1.1 501 Not Implemented | connection closed

$ printf 'POST / HTTP/1.1\r\nHost: www.example.test\r\nTransfer-Encoding : chunked\r\n\r\n0\r\n\r\n' | python3 ~/lab/send.py
HTTP/1.1 400 Bad Request | connection closed

$ printf 'POST / HTTP/1.0\r\nHost: www.example.test\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n' | python3 ~/lab/send.py
HTTP/1.1 400 Bad Request | connection closed

$ printf 'POST / HTTP/1.1\r\nHost: www.example.test\r\nTransfer-Encoding: chunked\r\n\r\n5\nhello\r\n0\r\n\r\n' | python3 ~/lab/send.py
HTTP/1.1 400 Bad Request | connection closed

$ grep -o 'client sent [^,]*' /var/log/nginx/smuggle.log
client sent "Content-Length" and "Transfer-Encoding" headers at the same time while reading client request headers
client sent duplicate header line: "Content-Length: 6"
client sent unknown "Transfer-Encoding": "xchunked" while reading client request headers
client sent invalid header line: "Transfer-Encoding\x20..." while reading client request headers
client sent HTTP/1.0 request with "Transfer-Encoding" header while reading client request headers
client sent invalid chunked body
```
<!-- capture: five 400s and one 501, every connection closed; the six log lines in the same order, the fourth ending at \x20 and the sixth with no "while" part -->

Each one, and the form of smuggling it stops:

1. **`Content-Length` and `Transfer-Encoding` together: 400.** The CL.TE and TE.CL request itself, the textbook `0\r\n\r\nG` that leaves a `G` for the next request. RFC 9112 says such a message "ought to be handled as an error"; nginx has refused it since 1.21.1, before reading the body.
2. **Two `Content-Length` lines: 400.** CL.CL. The log names the second value and, after the comma that `grep` stopped at, the first. Two `Transfer-Encoding` lines are refused the same way.
3. **`Transfer-Encoding: xchunked`: 501.** nginx accepts exactly one coding, `chunked`. Anything else, including lists such as `gzip, chunked`, is a coding it does not implement, and it says so rather than guess.
4. **`Transfer-Encoding : chunked`, a space before the colon: 400.** A header name with a space in it, the TE.TE disguise. The log prints the name up to the bad byte, then that byte in hexadecimal, `\x20`, a space. Since 1.21.1 nginx refuses spaces and control characters in header names outright, and a header folded onto a second line, which starts with a space, fails the same way.
5. **`Transfer-Encoding` in HTTP/1.0: 400.** HTTP/1.0 has no chunked encoding, so a peer that speaks only 1.0 would read the body another way.
6. **A bare LF after the chunk size: 400.** Since 1.29.4, "a single LF used as a line terminator in a chunked request or response body is considered an error": parsers that accept a lone LF and parsers that do not would split the chunks differently. The body is read after the headers, once the request is in a location, so this line has no `while` part, and it is logged at `error`, where the stock log would keep it too; the other five are at `info`.

Other proxies choose differently for the first case. [HAProxy](https://docs.haproxy.org/3.2/configuration.html) accepts a request with both headers, drops the `Content-Length` and goes by the chunks, then closes the connection after the response unless the global keyword `h1-do-not-close-on-insecure-transfer-encoding` is set; either way the next hop never sees both.

After every one, `connection closed`: nginx turns keep-alive off after a request it refused, since it can no longer trust where the next request would start. [[connections-and-limits]] sent the first of them, next to a `Content-Length` that is not a number, as examples of malformed requests; here they are the smuggler's toolkit.

## nginx writes its own framing

The second half of the defence: nginx never passes the client's `Content-Length` or `Transfer-Encoding` to the back end. Both are in the proxy module's list of headers it sets itself ([[reverse-proxy-basics]]), so the back end gets nginx's framing of the body nginx read. Send the same five bytes plain, then chunked:

```console runnable
$ curl -sS -m 10 --data-binary hello http://www.example.test/ | jq -c '.headers | {"Content-Length", "Transfer-Encoding"}'; curl -sS -m 10 -H 'Transfer-Encoding: chunked' --data-binary hello http://www.example.test/ | jq -c '.headers | {"Content-Length", "Transfer-Encoding"}'
{"Content-Length":"5","Transfer-Encoding":null}
{"Content-Length":"5","Transfer-Encoding":null}
```
<!-- capture: Content-Length 5 and no Transfer-Encoding at app1 both times -->

- **`--data-binary hello`** POSTs five bytes with `Content-Length: 5`; **`-H 'Transfer-Encoding: chunked'`** makes curl send them chunked instead, with no `Content-Length`.
- **`jq '.headers | {"Content-Length", "Transfer-Encoding"}'`** picks the two headers labapp received, `null` for one it did not.
- **The chunked request reached app1 with `Content-Length: 5`.** With [`proxy_request_buffering`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_request_buffering) on, the default, nginx reads the whole body first, then sends it with a length it counted itself.
- **With `proxy_request_buffering off`** and a body still arriving, nginx passes it on as it comes and cannot know the length, so it writes its own chunks, which needs HTTP/1.1 to the back end, the default since 1.29.7. [[buffering-timeouts-and-errors]] streamed a chunked upload that way; a body that has fully arrived by the time the proxy asks for it, such as these five bytes, is sent with a length even then.

Either way the back end parses framing nginx wrote, from a body nginx parsed, so the client's tricks stop at nginx. What remains is that the back end must read nginx's well-formed requests the way nginx wrote them, which the last section returns to.

## Header names: ignore_invalid_headers and underscores_in_headers

| Syntax | Default | Context |
| --- | --- | --- |
| `ignore_invalid_headers on \| off;` | `on` | `http`, `server` |
| `underscores_in_headers on \| off;` | `off` | `http`, `server` |

[`ignore_invalid_headers`](https://nginx.org/en/docs/http/ngx_http_core_module.html#ignore_invalid_headers) "Controls whether header fields with invalid names should be ignored. Valid names are composed of English letters, digits, hyphens, and possibly underscores". [`underscores_in_headers`](https://nginx.org/en/docs/http/ngx_http_core_module.html#underscores_in_headers) decides that "possibly": with it off, "request header fields whose names contain underscores are marked as invalid and become subject to the ignore_invalid_headers directive". Both pages add: "If the directive is specified on the server level, the value from the default server can be used." nginx checks each header name as it reads it, with the settings of the server it has chosen so far: the default server's until the `Host` line has been read, the named server's after it. A header sent before `Host` is judged by the default server's rule, so set these two in `http`, or in the default server as well. This lesson's server is the default one, so its settings apply either way.

Send one name of each kind:

```console runnable
$ curl -sS -m 10 -H 'X-User: alice' -H 'X_User: admin' -H 'X.Trace: 1' http://www.example.test/ | jq -c .headers; grep -o 'client sent invalid header line: "[^"]*"' /var/log/nginx/smuggle.log | tail -n 2
{"Host":"app","User-Agent":"curl/8.18.0","Accept":"*/*","X-User":"alice"}
client sent invalid header line: "X_User: admin"
client sent invalid header line: "X.Trace: 1"
```
<!-- capture: only X-User among the three reached app1; two info lines name the dropped headers -->

- **`X-User`** is valid and passed on, and **`Host: app`** is nginx's own, the name of the `upstream` group.
- **`X_User`** and **`X.Trace`** were dropped, each with an `info` line. The underscore is invalid because `underscores_in_headers` is off; the dot is never valid.

Why underscores are off by default: CGI ([RFC 3875](https://www.rfc-editor.org/rfc/rfc3875#section-4.1.18)) and everything modelled on it, FastCGI and PHP's `$_SERVER`, WSGI, Rack, turn a header name into a variable by upper-casing it and replacing `-` with `_`. `X-User` and `X_User` both become `HTTP_X_USER`. If nginx sets `X-User` after authenticating someone, a client that sends `X_User: admin` offers the application a second value for the same variable, and which one wins depends on the server. Turn underscores on and see both arrive:

```console runnable
$ sudo sed -i 's/^    server_name www.example.test;/&\n    underscores_in_headers on;/' /etc/nginx/conf.d/smuggle.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -H 'X_User: admin' http://www.example.test/ 2>/dev/null | grep -q X_User || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -H 'X-User: alice' -H 'X_User: admin' -H 'X.Trace: 1' http://www.example.test/ | jq -c .headers
{"Host":"app","User-Agent":"curl/8.18.0","Accept":"*/*","X-User":"alice","X_User":"admin"}
```
<!-- capture: X_User now reaches app1 next to X-User; X.Trace is still dropped -->

Both names now reach the back end. nginx's own `fastcgi_param` names come out the same way, `HTTP_X_USER` for each, so a PHP application behind nginx gets the collision directly. Envoy has the same switch, `headers_with_underscores_action`, and its [edge guide](https://www.envoyproxy.io/docs/envoy/latest/configuration/best_practices/edge) sets it to `REJECT_REQUEST` "to protect upstream services that treat '_' and '-' as interchangeable". Leave `underscores_in_headers` off unless a client you must support sends such names, and then rename them at nginx (`proxy_set_header X-Api-Key $http_api_key;` with the original removed) rather than passing them through.

`ignore_invalid_headers off` goes further and passes every name nginx can parse, dots included. Besides handing the back end names it may not expect, it has had its own bug: CVE-2026-42055, a heap overflow when proxying to an HTTP/2 or gRPC back end with `ignore_invalid_headers off` and large buffers, affected 1.13.10 to 1.31.1 and was fixed in 1.31.2 and 1.30.3. Put the defaults back:

```console runnable
$ sudo sed -i '/underscores_in_headers on;/d' /etc/nginx/conf.d/smuggle.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

## HTTP/2 and HTTP/3: connection-specific headers

HTTP/2 and HTTP/3 frame every body themselves, so a length header means nothing in them. [RFC 9113](https://www.rfc-editor.org/rfc/rfc9113#section-8.2.2) goes further: "An endpoint MUST NOT generate an HTTP/2 message containing connection-specific header fields", and a message that has them "MUST be treated as malformed". The danger is the downgrade: a front end that takes HTTP/2 from clients and copies a `transfer-encoding: chunked` into the HTTP/1.1 request for its back end has created a TE desync the client wrote. nginx's proxy module has long replaced those headers with its own for the back end, and since 1.31.0 nginx refuses such a request outright: "now nginx rejects HTTP/2 and HTTP/3 requests with the "Connection", "Proxy-Connection", "Keep-Alive", "Transfer-Encoding", "Upgrade" header lines, and "TE" with any value other than "trailers"."

curl strips those headers from its own HTTP/2 requests, so the test needs another small client. `h2raw.py` speaks plain-text HTTP/2 to port 80 (the `http2 on;` in the default server enables it) and sends one GET with any extra headers given as `name=value`:

```sh runnable
cat > ~/lab/h2raw.py <<'EOF'
import socket, struct, sys

def frame(kind, flags, stream, payload=b""):
    return struct.pack(">I", len(payload))[1:] + bytes([kind, flags]) + struct.pack(">I", stream) + payload

def field(name, value):
    n, v = name.encode(), value.encode()
    return b"\x00" + bytes([len(n)]) + n + bytes([len(v)]) + v

fields = [(":method", "GET"), (":scheme", "http"), (":path", "/"), (":authority", "www.example.test")]
fields += [tuple(a.split("=", 1)) for a in sys.argv[1:]]
s = socket.create_connection(("127.0.0.1", 80))
s.sendall(b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n" + frame(4, 0, 0) + frame(1, 5, 1, b"".join(field(n, v) for n, v in fields)))
s.settimeout(1.5)
data = b""
try:
    while True:
        chunk = s.recv(65536)
        if not chunk:
            break
        data += chunk
except (TimeoutError, ConnectionResetError):
    pass
codes = ["NO_ERROR", "PROTOCOL_ERROR", "INTERNAL_ERROR", "FLOW_CONTROL_ERROR", "SETTINGS_TIMEOUT", "STREAM_CLOSED",
         "FRAME_SIZE_ERROR", "REFUSED_STREAM", "CANCEL", "COMPRESSION_ERROR", "CONNECT_ERROR", "ENHANCE_YOUR_CALM",
         "INADEQUATE_SECURITY", "HTTP_1_1_REQUIRED"]
indexed = {0x88: "200", 0x89: "204", 0x8a: "206", 0x8b: "304", 0x8c: "400", 0x8d: "404", 0x8e: "500"}
out = []
while len(data) >= 9:
    size, kind = int.from_bytes(data[:3], "big"), data[3]
    stream = int.from_bytes(data[5:9], "big") & 0x7FFFFFFF
    payload, data = data[9:9 + size], data[9 + size:]
    if kind == 1 and stream == 1:
        i = 0
        while i < len(payload) and 0x20 <= payload[i] < 0x3F:
            i += 1
        b = payload[i]
        out.append("status " + (indexed.get(b) or payload[i + 2:i + 5].decode()))
    elif kind == 3:
        out.append("RST_STREAM " + codes[int.from_bytes(payload[:4], "big")])
    elif kind == 7:
        out.append("GOAWAY " + codes[int.from_bytes(payload[4:8], "big")])
print(", ".join(out) or "no answer")
EOF
```

- **`frame()`** builds an HTTP/2 frame: a 3-byte length, a type (4 SETTINGS, 1 HEADERS), flags (5 is END_STREAM plus END_HEADERS) and a stream number.
- **`field()`** encodes one header in HPACK's simplest form, a literal name and value without compression.
- **The connection** opens with HTTP/2's fixed preface `PRI * HTTP/2.0`, an empty SETTINGS frame, and the request on stream 1.
- **What it prints**: `status N` when nginx answered stream 1 with a response, `RST_STREAM CODE` when it reset the stream instead, `GOAWAY CODE` when it closed the whole connection. The status decoding covers nginx's way of sending `:status`, not HPACK in general.

```console runnable
$ for h in te=trailers te=gzip connection=keep-alive proxy-connection=keep-alive transfer-encoding=chunked upgrade=websocket; do printf '%-30s %s\n' "$h" "$(python3 ~/lab/h2raw.py $h)"; done
te=trailers                    status 200
te=gzip                        status 400
connection=keep-alive          status 400
proxy-connection=keep-alive    status 400
transfer-encoding=chunked      status 400
upgrade=websocket              status 400

$ grep -o 'client sent [^,]*' /var/log/nginx/smuggle.log | tail -n 5
client sent invalid "TE" header while reading client request headers
client sent "Connection" header while reading client request headers
client sent "Proxy-Connection" header while reading client request headers
client sent "Transfer-Encoding" header while reading client request headers
client sent "Upgrade" header while reading client request headers
```
<!-- capture: 200 for te=trailers and 400 for the other five, with no RST_STREAM or GOAWAY; the five log lines in that order -->

- **`printf '%-30s %s\n'`** prints the header left-aligned in 30 columns, then what `h2raw.py` reported.
- **`te: trailers`** is the one value HTTP/2 allows, and gRPC needs it, so the request was served.
- **The other five** got a `400` on their stream, before any back end saw them, each with its own `info` line. The connection itself stays usable: only that request is refused, not the client's other streams.

The same rule covers HTTP/3, from the same 1.31.0 release; the node's curl cannot speak HTTP/3, so it is not shown here. With HTTP/2 to back ends (`proxy_http_version 2`, since 1.29.4) the framing question returns on nginx's side: CVE-2026-42926, request injection to an HTTP/2 back end through `proxy_set_body`, affected 1.29.4 to 1.30.0 and was fixed in 1.31.0.

## The back end must agree

nginx refuses the ambiguous requests and re-frames the rest, so a back end that parses HTTP/1.1 correctly cannot be desynchronized through it. The words "parses correctly" carry the weight:

- **Keep back ends strict.** An application server should refuse what nginx refuses: both length headers, unknown codings, spaces in names, bare LFs. Most current ones do; old embedded servers and hand-written parsers often do not.
- **Let only nginx reach them.** A back end that also takes requests directly, or from a second proxy with other rules, has two front ends to agree with.
- **Know where connections are shared.** Since 1.29.7 every `upstream` group keeps idle connections, `keepalive 32 local` per worker. For a back end you cannot trust to parse strictly, `keepalive 0;` in its group, or `proxy_set_header Connection close;`, gives every request its own connection again, so a desync cannot reach another client's request. That costs a connection per request, and is a stopgap until the back end is fixed.
- **Watch the response side.** Framing goes both ways: a back end's response read wrongly by nginx desyncs the connection in the other direction. CVE-2026-1642, plain-text injected into responses from an SSL back end, was fixed in 1.29.5; 1.29.4 also made a bare LF in a chunked *response* an error.
- **Test the pair, not each half.** Tools such as PortSwigger's HTTP Request Smuggler send the probes above and many more through the real front end to the real back end.

```mistakes
- **Turning on `underscores_in_headers` to make one client work.** Every client can then send `X_User` beside your trusted `X-User`; rename the one header at nginx instead.
- **`ignore_invalid_headers off` as a fix for a missing header.** It passes every odd name to the back end, and has had a heap overflow of its own (CVE-2026-42055).
- **Setting either directive only in a server that is not the default.** Header lines that come before `Host` are judged by the default server's values; set them in `http`, or in the default server too.
- **Assuming nginx's checks protect a back end that is reachable another way.** They only cover requests that pass through nginx.
- **Forgetting that keepalive is now on.** Since 1.29.7 a lenient back end shares connections between clients; use `keepalive 0` for one you cannot fix yet.
```

## Practice

```quiz
id: rs-cl-te
question: "A front end reads a request's body by `Content-Length: 6`, and the back end by `Transfer-Encoding: chunked`. The body is `0\\r\\n\\r\\nG`. What does the back end do with the `G`?"
options:
  - "Discards it as garbage"
  - text: "Keeps it as the start of the next request on the connection"
    correct: true
  - "Treats it as part of the first request's body"
  - "Sends it back to the client"
explain: "That is CL.TE: the back end's chunked parser ends at the 0 chunk, so the G is left on the connection for whatever comes next."
```

```quiz
id: rs-refused
question: "Which of these does nginx refuse? Choose all that apply."
options:
  - text: "A request with both `Content-Length` and `Transfer-Encoding: chunked`"
    correct: true
  - text: "Two `Content-Length` headers"
    correct: true
  - text: "`Transfer-Encoding: chunked` in an HTTP/1.0 request"
    correct: true
  - "A GET followed by a second GET in the same packet"
explain: "Pipelined requests with clear boundaries are normal HTTP/1.1. The other three can be read two ways and get 400."
```

```quiz
id: rs-501
question: "What does nginx answer to `Transfer-Encoding: gzip, chunked`?"
options:
  - "200: it decodes both"
  - "400 Bad Request"
  - text: "501 Not Implemented: chunked is the only coding it accepts"
    correct: true
  - "It ignores the header and reads by Content-Length"
explain: "Any value other than exactly `chunked` is a coding nginx does not implement, so it refuses with 501 instead of guessing."
```

```quiz
id: rs-reframe
question: "A client sends a chunked body to a location with the default `proxy_request_buffering on`. What does the back end receive?"
options:
  - "The client's chunks, as they were sent"
  - text: "The whole body with a `Content-Length` nginx counted"
    correct: true
  - "No body: nginx refuses chunked requests"
  - "The body with both headers, so the back end can choose"
explain: "nginx reads and buffers the body, then sends it with its own length. With buffering off it re-chunks it itself."
```

```quiz
id: rs-underscore
question: "Why is `underscores_in_headers` off by default?"
options:
  - "Underscores are not allowed by any HTTP RFC"
  - text: "CGI-style back ends map `X-User` and `X_User` to the same `HTTP_X_USER`, so a client could shadow a header nginx sets"
    correct: true
  - "nginx's hash tables cannot store underscores"
  - "It makes header parsing slower"
explain: "The name mapping upper-cases and turns `-` into `_`, so the two names collide in the application."
```

```quiz
id: rs-default-server
question: "`underscores_in_headers on;` is set only in the server for `api.example.test`, which is not the default server of port 80. A client sends `X_Key: 1` as its first header line, before `Host: api.example.test`. What happens to `X_Key`?"
options:
  - "It passes: the request is for api.example.test, so that server's setting applies"
  - text: "It is dropped: until the `Host` line is read, the default server's settings apply"
    correct: true
  - "nginx refuses the request with 400"
  - "nginx refuses the configuration"
explain: "nginx checks each header name as it reads it, with the server chosen so far. Before `Host`, that is the default server, whose `underscores_in_headers` is off, and `ignore_invalid_headers on` drops the line."
```

```quiz
id: rs-h2
question: "Since 1.31.0, which HTTP/2 request headers make nginx refuse the request? Choose all that apply."
options:
  - text: "`transfer-encoding: chunked`"
    correct: true
  - text: "`connection: keep-alive`"
    correct: true
  - "`te: trailers`"
  - text: "`te: gzip`"
    correct: true
explain: "Connection, Proxy-Connection, Keep-Alive, Transfer-Encoding and Upgrade are refused, and TE with any value other than trailers."
```

```task
id: rs-headers-task
title: Stop clients shadowing a trusted header
goal: |
  The setup wrote `/etc/nginx/conf.d/trust.conf`: the default server of port 80, `api.example.test`, proxies to app1 and sets `X-User: alice` after (pretend) authentication. It also has `underscores_in_headers on;` and `ignore_invalid_headers off;`, so a client's `X_User: admin` and `X.Trace: 1` reach app1 next to nginx's `X-User`.

  Make app1 receive nginx's `X-User: alice` and neither of the client's two headers, and make nginx log each header line it drops to `/var/log/nginx/headers.log`. Test and reload.
hints:
  - "Remove both directives, or set them to their defaults: `underscores_in_headers off;` and `ignore_invalid_headers on;`."
  - "Dropped header lines are logged at `info`: `error_log /var/log/nginx/headers.log info;` in the server."
setup: |
  nlab backends 1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/smuggle.conf
  sudo tee /etc/nginx/conf.d/trust.conf > /dev/null <<'EOF'
  server {
      listen 80 default_server;
      server_name api.example.test;
      underscores_in_headers on;
      ignore_invalid_headers off;

      location / {
          proxy_pass http://127.0.0.1:8081;
          proxy_set_header X-User alice;
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: app1 gets nginx's X-User and neither client header
    run: |
      curl -sS -m 10 -H 'X_User: admin' -H 'X.Trace: 1' http://api.example.test/ 2>&1 | jq -c '.headers | [.["X-User"], has("X_User"), has("X.Trace")]' 2>&1
    expect: '["alice",false,false]'
    within: 30
  - name: nginx logs the dropped header line
    run: |
      curl -sS -m 10 -o /dev/null -H 'X_Check: 1' http://api.example.test/ 2>&1; grep -q 'client sent invalid header line: "X_Check: 1"' /var/log/nginx/headers.log 2>/dev/null && echo "logged" || echo "no X_Check line in /var/log/nginx/headers.log"
    expect: "logged"
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/trust.conf > /dev/null <<'EOF'
  server {
      listen 80 default_server;
      server_name api.example.test;
      error_log /var/log/nginx/headers.log info;

      location / {
          proxy_pass http://127.0.0.1:8081;
          proxy_set_header X-User alice;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
