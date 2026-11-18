---
id: websocket-proxying
title: "WebSocket proxying"
summary: "A WebSocket starts as an HTTP/1.1 request that asks to switch protocols, and the two headers that ask, Upgrade and Connection, are exactly the ones a proxy must not pass on. Watch labapp's /ws answer 101 directly and 426 through a plain proxy_pass, pass the switch on with proxy_set_header the way nginx's WebSocket how-to does, read the upgraded connection in the access log, and on 1.29.7 and later write the map on $http_upgrade so that ordinary requests keep their back end connection."
minutes: 40
objectives:
  - "Read a WebSocket opening handshake: `Upgrade`, `Connection`, `Sec-WebSocket-Key`, and the `101` answer with `Sec-WebSocket-Accept`"
  - "Explain why a plain `proxy_pass` turns the handshake into a 426: `Upgrade` and `Connection` are hop-by-hop, and nginx does not pass them"
  - "Pass the switch on with `proxy_set_header Upgrade $http_upgrade` and `proxy_set_header Connection upgrade`, and say what nginx does after the 101"
  - "Read a WebSocket in the access log: status 101, written when the connection ends"
  - "Write the `map` on `$http_upgrade`, and since 1.29.7 map plain requests to an empty value so an `upstream` group keeps its connections"
  - "Say why browsers reach nginx's WebSockets over HTTP/1.1 even with `http2 on`"
sources:
  - title: "nginx: WebSocket proxying"
    url: https://nginx.org/en/docs/http/websocket.html
  - title: "nginx: proxy_set_header"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_set_header
  - title: "nginx: proxy_http_version"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_http_version
  - title: "nginx: map"
    url: https://nginx.org/en/docs/http/ngx_http_map_module.html#map
  - title: "nginx: CHANGES (1.29.7 proxy defaults, 1.31.0 HTTP/2 and HTTP/3 rejects)"
    url: https://nginx.org/en/CHANGES
  - title: "RFC 6455: The WebSocket Protocol"
    url: https://www.rfc-editor.org/rfc/rfc6455
  - title: "RFC 9110 section 7.6.1: Connection"
    url: https://www.rfc-editor.org/rfc/rfc9110#section-7.6.1
  - title: "RFC 8441: Bootstrapping WebSockets with HTTP/2"
    url: https://www.rfc-editor.org/rfc/rfc8441
  - title: "MDN: Writing WebSocket servers"
    url: https://developer.mozilla.org/en-US/docs/Web/API/WebSockets_API/Writing_WebSocket_servers
  - title: "nginx source: ngx_http_proxy_module.c (the headers never passed, the 101)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_proxy_module.c
  - title: "nginx source: ngx_http_upstream.c (the upgraded connection)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c
  - title: "nginx source: ngx_http_v2.c (Upgrade refused over HTTP/2)"
    url: https://github.com/nginx/nginx/blob/master/src/http/v2/ngx_http_v2.c
---

## A connection that both sides talk on

HTTP is a request and an answer. A chat, a game, a trading screen or a collaborative editor want something else: one connection that stays open, on which either side sends a message whenever it has one. That is a **WebSocket** ([RFC 6455](https://www.rfc-editor.org/rfc/rfc6455)), and it begins life as HTTP. nginx's [WebSocket proxying](https://nginx.org/en/docs/http/websocket.html) how-to puts it in one line: "To turn a connection between a client and server from HTTP/1.1 into WebSocket, the protocol switch mechanism available in HTTP/1.1 is used."

The client sends an ordinary `GET` with four extra headers:

- **`Upgrade: websocket`**: the protocol it wants the connection to switch to.
- **`Connection: Upgrade`**: says that the `Upgrade` header is about this one connection, not about the resource.
- **`Sec-WebSocket-Key`**: 16 random bytes in base64, fresh for every connection.
- **`Sec-WebSocket-Version: 13`**: the version RFC 6455 defines, the only one in use.

A server that agrees answers **`101 Switching Protocols`** with `Upgrade: websocket`, `Connection: Upgrade` and **`Sec-WebSocket-Accept`**: the key with the fixed string `258EAFA5-E914-47DA-95CA-C5AB0DC85B11` appended, hashed with SHA-1 and encoded in base64. That proves the server read the handshake and is not an HTTP cache replaying an old answer. After the 101's blank line the same TCP connection carries **frames**, not HTTP.

Browsers do all of this inside `new WebSocket(url)`. In the lab, a small client written with Python's standard library does it in the open. Every lesson starts with an empty `~/lab`, so it is written here:

```sh runnable
mkdir -p ~/lab
cat > ~/lab/ws.py <<'EOF'
@include shared/ws.py
EOF
```

What it does, in the order it does it:

- **The handshake**: it sends the `GET` with the four headers above, prints the answer's status line and its `Upgrade`, `Connection`, `Sec-WebSocket-Accept` and `X-App` headers, and works out the accept value itself to check the server's. `--key` sets the key instead of drawing a random one.
- **Frames**: a frame starts with two bytes: the FIN bit (the last frame of a message) and the **opcode** (1 text, 2 binary, 8 close, 9 ping, 10 pong), then the mask bit and the payload length, with 2 or 8 more bytes for long payloads. RFC 6455 says "a client MUST mask all frames that it sends to the server": four random bytes follow, and the payload is XORed with them. Frames from the server are not masked. `Peer.send` and `Peer.frame` are these rules.
- **Messages**: each MESSAGE on the command line goes out as a text frame, and the reply is printed after `<-`. `--every S` waits between messages; `--idle` and `--ping` are for the next lesson.
- **The end**: a close frame with status code 1000, "normal closure", and the code the other end sends back.

A client that never gets an answer would wait forever, so every run is bounded with `timeout`.

labapp's `/ws` is a WebSocket echo: each text message comes back as `appK: message`. Directly, without nginx, with the key from RFC 6455's own example:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081

$ timeout 10 python3 ~/lab/ws.py ws://127.0.0.1:8081/ws hello --key dGhlIHNhbXBsZSBub25jZQ==
HTTP/1.1 101 Switching Protocols
Upgrade: websocket
Connection: Upgrade
Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo= (matches the key)
X-App: app1
-> hello
<- app1: hello
closed: 1000
```

- **`HTTP/1.1 101 Switching Protocols`**: labapp agreed to switch. Every byte after this answer's header is WebSocket.
- **`Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=`**: exactly the value RFC 6455 gives for the key `dGhlIHNhbXBsZSBub25jZQ==`, and the one `ws.py` computed.
- **`-> hello`** and **`<- app1: hello`**: one masked text frame out, one unmasked text frame back.
- **`closed: 1000`**: `ws.py` sent a close frame, and labapp answered with one carrying the same code before closing the connection.

## Through a plain proxy_pass

Put nginx in front, with nothing but the `proxy_pass` from [[reverse-proxy-basics]], and a log format that shows the status, the bytes sent and the time:

```sh runnable
sudo tee /etc/nginx/conf.d/ws.conf > /dev/null <<'EOF'
log_format ws '$status sent=$body_bytes_sent rt=$request_time "$request"';

server {
    listen 80;
    server_name example.test;
    access_log /var/log/nginx/ws.log ws;

    location / {
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -q '"app1"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; timeout 10 python3 ~/lab/ws.py ws://example.test/ws hello
HTTP/1.1 426 Upgrade Required
Upgrade: websocket
Connection: keep-alive
X-App: app1
{"app": "app1", "error": "/ws takes a WebSocket upgrade"}
```
<!-- capture: 426 from app1 with its JSON body; nginx's own Connection: keep-alive -->

The loop waits, a quarter second at a time and ten seconds at most, until the new workers answer for `example.test`, since a reload returns at once.

**426 Upgrade Required** is labapp's answer to a request for `/ws` that does not ask to switch: its `Upgrade: websocket` header names the protocol it wants. The client asked; labapp never heard it. labapp's echo shows what arrived when the same two headers are sent through nginx:

```console runnable
$ curl -sS -m 10 -H 'Upgrade: websocket' -H 'Connection: Upgrade' http://example.test/ | jq -c .headers
{"Host":"127.0.0.1:8081","User-Agent":"curl/8.18.0","Accept":"*/*"}
```

`jq -c .headers` prints, on one line, the request headers labapp received. No `Upgrade`, no `Connection`. Both are **hop-by-hop** headers: they describe the connection they travel on, not the request. [RFC 9110](https://www.rfc-editor.org/rfc/rfc9110#section-7.6.1) tells every intermediary what to do with them: "Intermediaries MUST parse a received Connection header field before a message is forwarded and, for each connection-option in this field, remove any header or trailer field(s) from the message with the same name as the connection-option, and then remove the Connection header field itself (or replace it with the intermediary's own control options for the forwarded message)."

nginx does that by default. In [`ngx_http_proxy_module.c`](https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_proxy_module.c) the list of headers it sets on every proxied request gives `Connection`, `Proxy-Connection`, `TE`, `Keep-Alive`, `Expect` and `Upgrade` an empty value, and a header with an empty value is not sent. The how-to says the same: "since the “Upgrade” is a hop-by-hop header, it is not passed from a client to proxied server. With forward proxying, clients may use the CONNECT method to circumvent this issue. This does not work with reverse proxying however, since clients are not aware of any proxy servers, and special processing on a proxy server is required." (CONNECT is the last two lessons of this module.)

The `Connection: keep-alive` in the 426 is nginx's own, about the connection between `ws.py` and nginx, which stays open for another request.

## Passing the switch on

The fix is to send the two headers yourself, in the location that serves WebSockets:

```sh runnable
sudo tee /etc/nginx/conf.d/ws.conf > /dev/null <<'EOF'
log_format ws '$status sent=$body_bytes_sent rt=$request_time "$request"';

server {
    listen 80;
    server_name example.test;
    access_log /var/log/nginx/ws.log ws;

    location / {
        proxy_pass http://127.0.0.1:8081;
    }

    location /ws {
        proxy_pass http://127.0.0.1:8081;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
    }
}
EOF
```

- **`proxy_set_header Upgrade $http_upgrade;`**: [`proxy_set_header`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_set_header) "allows redefining or appending fields to the request header passed to the proxied server", and `$http_upgrade` is the client's own `Upgrade` header, `websocket` here. A request without one makes it empty, and an empty value is not sent.
- **`proxy_set_header Connection "upgrade";`**: tells labapp that `Upgrade` is meant for it, as the client told nginx.
- **No `proxy_http_version`**. The upgrade mechanism exists only in HTTP/1.1, and until 1.29.7 nginx spoke HTTP/1.0 to back ends, so every copy of this recipe carries `proxy_http_version 1.1;`. The how-to now shows that line commented out: `# proxy_http_version 1.1; # before version 1.29.7`. On 1.31.8 the default is 1.1 ([[reverse-proxy-basics]]).

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until timeout 10 python3 ~/lab/ws.py ws://example.test/ws 2>/dev/null | grep -q ' 101 ' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; timeout 10 python3 ~/lab/ws.py ws://example.test/ws hello world --every 1
HTTP/1.1 101 Switching Protocols
Upgrade: websocket
Connection: upgrade
Sec-WebSocket-Accept: 3r2PCZBlvazrxgj0TTB4bGI2fXc= (matches the key)
X-App: app1
-> hello
<- app1: hello
-> world
<- app1: world
closed: 1000
```
<!-- capture: 101 through nginx with "Connection: upgrade" in lower case; the accept value differs on every run -->

The same exchange as directly, with one difference: **`Connection: upgrade`** is in lower case. nginx never passes a back end's `Connection` header; its header filter writes its own, and for a 101 it writes `Connection: upgrade`. `Upgrade`, `Sec-WebSocket-Accept` and `X-App` are labapp's, passed on as usual. The accept value changes on every run, because `ws.py` draws a new key each time.

What nginx did after the 101 is the "special mode of operation" the how-to describes: "Since version 1.3.13, nginx implements special mode of operation that allows setting up a tunnel between a client and proxied server if the proxied server returned a response with the code 101 (Switching Protocols), and the client asked for a protocol switch via the “Upgrade” header in a request." Both conditions are in the source: the proxy module marks the request as upgraded only when the status is 101 **and** the client's request had an `Upgrade` header. Then [`ngx_http_upstream.c`](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c) switches the request to an **upgraded connection**: it turns on `TCP_NODELAY` on both sockets (with `tcp_nodelay on`, the default), sets the error log's action to `proxying upgraded connection`, and from then on copies bytes in both directions through a buffer of `proxy_buffer_size` each way. No response buffering, no caching, no gzip, no HTTP parsing: nginx does not read the frames, it only moves them.

The request is logged when the connection ends:

```console runnable
$ tail -n 1 /var/log/nginx/ws.log
101 sent=30 rt=1.007 "GET /ws HTTP/1.1"
```
<!-- capture: status 101, about 1 s, sent=30 (two 13-byte frames and a 4-byte close) -->

- **`101`**: the status of the handshake, whatever happened after it.
- **`rt=1.007`**: `$request_time` is the whole session, from the `GET` to the close, one second here because of `--every 1`. A chat tab left open all day logs a request of eight hours.
- **`sent=30`**: `$body_bytes_sent` counts what nginx sent the client after the header: two frames of 13 bytes (2 bytes of frame header and `app1: hello`) and the 4-byte close frame.

## The map on $http_upgrade

`proxy_set_header Connection "upgrade";` also goes out with plain requests to that location, since it does not depend on the request. Some applications serve WebSocket and plain HTTP on the same path, and the how-to has a "more sophisticated example" for them: a [`map`](https://nginx.org/en/docs/http/ngx_http_map_module.html#map) that sends `upgrade` when the client asked and `close` when it did not:

```nginx
map $http_upgrade $connection_upgrade {
    default upgrade;
    ''      close;
}
```

That map was written when nginx sent `Connection: close` to back ends anyway. Since 1.29.7 every `upstream {}` group keeps idle connections and nginx sends no `Connection` header ([[reverse-proxy-basics]]), and `close` now throws that away: every plain request through the location tells the back end to close after answering. The same map with an empty value for plain requests keeps both. Both side by side, on an `upstream` group, since a bare address has no connection cache to lose:

```sh runnable
sudo tee /etc/nginx/conf.d/ws.conf > /dev/null <<'EOF'
map $http_upgrade $connection_upgrade {
    default upgrade;
    ''      close;
}

map $http_upgrade $connection_upgrade_keep {
    default upgrade;
    ''      '';
}

upstream app {
    server 127.0.0.1:8081;
}

server {
    listen 80;
    server_name example.test;

    location /docs/ {
        proxy_pass http://app/;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection $connection_upgrade;
    }

    location /keep/ {
        proxy_pass http://app/;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection $connection_upgrade_keep;
    }
}
EOF
```

- **`map $http_upgrade $connection_upgrade`**, at `http` level since `conf.d` is read there: the client's `Upgrade` header is the source, and `''` matches a request without one. **`default upgrade;`** covers every other value.
- **`''      '';`** in the second map: an empty result, so `proxy_set_header Connection` sends nothing for a plain request.
- **`proxy_pass http://app/;`**: the URI part `/` replaces `/docs/` or `/keep/`, so `/keep/ws` reaches labapp as `/ws`.

labapp's `client` field is the address and port of the connection it was asked on; the same port twice means the same connection. One curl with two URLs sends both requests on one connection to nginx, so both reach the same worker and its cache. `jq -r .client` prints the field of each answer, and `paste -sd ' ' -` joins the two lines into one:

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/keep/ 2>/dev/null | grep -q '"app1"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in docs keep; do printf '%-8s %s\n' "/$p/" "$(curl -sS -m 10 "http://example.test/$p/" "http://example.test/$p/" | jq -r .client | paste -sd ' ' -)"; done
/docs/   127.0.0.1:41870 127.0.0.1:41872
/keep/   127.0.0.1:41874 127.0.0.1:41874
```
<!-- capture: two ports for /docs/, the same port twice for /keep/; the numbers vary -->

```console runnable
$ for p in docs keep; do printf '%-8s %s\n' "/$p/" "$(curl -sS -m 10 "http://example.test/$p/" | jq -c '.headers.Connection')"; done
/docs/   "close"
/keep/   null

$ for p in docs keep; do timeout 10 python3 ~/lab/ws.py "ws://example.test/$p/ws" "via /$p/" | grep -E '^(<-|HTTP)'; done
HTTP/1.1 101 Switching Protocols
<- app1: via /docs/
HTTP/1.1 101 Switching Protocols
<- app1: via /keep/
```

- **`/docs/`**, the how-to's map: labapp received `Connection: close`, closed after each answer, and the second request needed a new connection.
- **`/keep/`**: no `Connection` header at all, and the second request went out on the first one's connection.
- **The WebSockets** work through both: for them both maps say `upgrade`. `grep -E '^(<-|HTTP)'` keeps the status line and the echo.

The upgraded connection itself is never reused: on a 101 the proxy module marks it not to be kept, so each WebSocket has a back end connection of its own, opened for it and closed with it.

## HTTP/2, HTTP/3 and wss://

A browser that already talks HTTP/2 to the site could carry a WebSocket on that connection, with the extended CONNECT of [RFC 8441](https://www.rfc-editor.org/rfc/rfc8441), but only after the server announces it: "Upon receipt of SETTINGS_ENABLE_CONNECT_PROTOCOL with a value of 1, a client MAY use the Extended CONNECT". nginx's HTTP/2 code knows no such setting, and since 1.31.0 "nginx rejects HTTP/2 and HTTP/3 requests with the "Connection", "Proxy-Connection", "Keep-Alive", "Transfer-Encoding", "Upgrade" header lines" ([CHANGES](https://nginx.org/en/CHANGES)): in [`ngx_http_v2.c`](https://github.com/nginx/nginx/blob/master/src/http/v2/ngx_http_v2.c) such a request gets 400 and the info line `client sent "Upgrade" header`. So browsers open each WebSocket to nginx on an HTTP/1.1 connection of its own. A `listen 443 ssl` port with `http2 on` offers `http/1.1` too in ALPN ([[http2-and-http3]]), so nothing has to change; a WebSocket location just has to be reachable over TCP, which every HTTP/3 site is anyway.

**wss://** is a WebSocket over TLS. TLS ends at nginx like any HTTPS request: the same location in a `listen 443 ssl` server, and `proxy_pass https://...` if the back end wants TLS too ([[mutual-tls-and-upstream-tls]]). Nothing about it is specific to WebSockets.

```console runnable
$ sudo rm /etc/nginx/conf.d/ws.conf; sudo nginx -s reload
```

```mistakes
- **A plain `proxy_pass` for a WebSocket.** nginx drops `Upgrade` and `Connection`; the application answers 426, 400 or a normal page, and the browser reports a failed handshake.
- **Setting `Connection "upgrade"` without `Upgrade $http_upgrade`.** The back end is told to upgrade to nothing.
- **Copying the how-to's map with `''  close` onto an upstream group on 1.29.7 or later.** Every plain request through that location closes its back end connection; map `''` to `''`.
- **Adding `proxy_set_header` lines to a WebSocket location and losing the server's.** `proxy_set_header` is inherited "if and only if there are no `proxy_set_header` directives defined on the current level": an `X-Forwarded-For` set at server level is gone in that location unless it is repeated there ([[reverse-proxy-basics]]).
- **Expecting nginx to see the messages.** After the 101 it copies bytes; it cannot log, filter or rewrite frames.
- **Leaving `proxy_http_version 1.0` from an old configuration.** The switch needs HTTP/1.1.
```

## Practice

```quiz
id: ws-hop
question: "A WebSocket through `location / { proxy_pass http://127.0.0.1:8081; }` fails, and the back end answers 426. Why?"
options:
  - "nginx does not support WebSockets without a module"
  - text: "`Upgrade` and `Connection` are hop-by-hop headers, and nginx does not pass them on unless told to"
    correct: true
  - "The back end needs HTTP/2"
  - "nginx answers 426 itself"
explain: "The back end saw a plain GET for /ws. Pass both headers with proxy_set_header."
```

```quiz
id: ws-accept
question: "What is `Sec-WebSocket-Accept` in a 101 answer?"
options:
  - "A session token the client must send back"
  - text: "The client's key with a fixed GUID appended, hashed with SHA-1 and base64-encoded, proving the server read the handshake"
    correct: true
  - "The list of subprotocols the server accepts"
  - "nginx's signature on the upgraded connection"
explain: "For the key dGhlIHNhbXBsZSBub25jZQ== it is s3pPLMBiTxaQ9kYGzzhZRbK+xOo=."
```

```quiz
id: ws-after
question: "After the back end answers 101, what does nginx do with the WebSocket frames?"
options:
  - "Buffers them as it buffers responses"
  - "Parses them and logs each message"
  - text: "Copies the bytes both ways without reading them, an upgraded connection"
    correct: true
  - "Compresses them with gzip"
explain: "Since 1.3.13: a tunnel between client and back end, once the back end said 101 and the client had asked."
```

```quiz
id: ws-log
question: "When is a WebSocket written to the access log, and with which status?"
options:
  - "At the handshake, with 200"
  - text: "When the connection ends, with 101, and `$request_time` is the whole session"
    correct: true
  - "Once per message"
  - "Never, it is not an HTTP request"
explain: "A tab left open for hours logs one request that lasted hours."
```

```quiz
id: ws-map
question: "nginx 1.31.8 proxies `location /` to an upstream group with the how-to's map, `default upgrade; '' close;`, for the `Connection` header. What happens to plain requests in that location?"
options:
  - "Nothing changes, the group keeps its connections"
  - text: "Each one tells the back end `Connection: close`, so the group's idle connections are never reused"
    correct: true
  - "They are refused with 426"
  - "They are upgraded to WebSocket"
explain: "Map '' to '' instead: an empty value sends no Connection header, which is the 1.29.7 default."
```

```quiz
id: ws-h2
question: "A browser loads a site from nginx over HTTP/2 and opens a WebSocket to it. How does the WebSocket reach nginx?"
options:
  - "As a stream on the HTTP/2 connection"
  - text: "On an HTTP/1.1 connection of its own: nginx does not announce RFC 8441's extended CONNECT"
    correct: true
  - "Over HTTP/3"
  - "It cannot; WebSockets need a server without http2 on"
explain: "Since 1.31.0 nginx even refuses HTTP/2 requests carrying Upgrade with 400."
```

```task
id: ws-chat
title: "A chat endpoint"
goal: |
  Write `/etc/nginx/conf.d/chat.conf` with a server for `www.example.test` on port 80. A WebSocket opened to `ws://www.example.test/chat` must reach app1's `/ws` (`127.0.0.1:8081`) and echo; every other request goes to app1 unchanged. Reload. The setup writes the lesson's client to `~/lab/ws.py`: `timeout 10 python3 ~/lab/ws.py ws://www.example.test/chat hi` should print `<- app1: hi`.
hints:
  - "An exact `location = /chat` with `proxy_pass http://127.0.0.1:8081/ws;` sends `/chat` to `/ws`."
  - "In it, `proxy_set_header Upgrade $http_upgrade;` and `proxy_set_header Connection \"upgrade\";`."
setup: |
  nlab backends 1 > /dev/null
  mkdir -p /home/learner/lab
  cat > /home/learner/lab/ws.py <<'EOF'
  @include shared/ws.py
  EOF
checks:
  - name: "A WebSocket to /chat echoes through app1"
    run: |
      out=$(timeout 10 python3 /home/learner/lab/ws.py ws://www.example.test/chat check-1 2>&1); printf '%s\n' "$out" | grep -x '<- app1: check-1' || printf '%s\n' "$out" | head -n 1
    expect: "<- app1: check-1"
    within: 30
  - name: "Other paths reach app1 as they are"
    run: |
      curl -sS -m 10 'http://www.example.test/menu?day=1' 2>&1 | jq -r '"\(.app) \(.path) \(.query)"' 2>&1
    expect: "app1 /menu day=1"
solution: |
  sudo tee /etc/nginx/conf.d/chat.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;

      location / {
          proxy_pass http://127.0.0.1:8081;
      }

      location = /chat {
          proxy_pass http://127.0.0.1:8081/ws;
          proxy_set_header Upgrade $http_upgrade;
          proxy_set_header Connection "upgrade";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ws-keep
title: "One location for both, connections kept"
goal: |
  Write `/etc/nginx/conf.d/live.conf` with an upstream group `live` holding app1 (`127.0.0.1:8081`), and a server for `api.example.test` on port 80 whose single `location /` passes everything to the group. WebSockets must work there (`ws://api.example.test/ws` echoes), and plain requests must reach app1 with no `Connection` header, so that the group reuses its connections. Reload.
hints:
  - "A `map $http_upgrade $live_connection` with `default upgrade;` and `'' '';`."
  - "`proxy_set_header Upgrade $http_upgrade;` and `proxy_set_header Connection $live_connection;` in `location /`, with `proxy_pass http://live;`."
setup: |
  nlab backends 1 > /dev/null
  mkdir -p /home/learner/lab
  cat > /home/learner/lab/ws.py <<'EOF'
  @include shared/ws.py
  EOF
checks:
  - name: "A WebSocket to /ws echoes"
    run: |
      out=$(timeout 10 python3 /home/learner/lab/ws.py ws://api.example.test/ws check-2 2>&1); printf '%s\n' "$out" | grep -x '<- app1: check-2' || printf '%s\n' "$out" | head -n 1
    expect: "<- app1: check-2"
    within: 30
  - name: "A plain request carries no Connection header to app1"
    run: |
      curl -sS -m 10 http://api.example.test/ 2>&1 | jq -r '.headers.Connection // "none"' 2>&1
    expect: none
  - name: "Two plain requests on one client connection use one back end connection"
    run: |
      curl -sS -m 10 http://api.example.test/ http://api.example.test/ 2>&1 | jq -r .client 2>&1 | uniq | wc -l
    expect: "1"
solution: |
  sudo tee /etc/nginx/conf.d/live.conf > /dev/null <<'EOF'
  map $http_upgrade $live_connection {
      default upgrade;
      ''      '';
  }

  upstream live {
      server 127.0.0.1:8081;
  }

  server {
      listen 80;
      server_name api.example.test;

      location / {
          proxy_pass http://live;
          proxy_set_header Upgrade $http_upgrade;
          proxy_set_header Connection $live_connection;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
