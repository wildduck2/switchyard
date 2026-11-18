---
id: long-lived-connections
title: "Long-lived connections: timeouts, balancing and reloads"
summary: "A WebSocket holds two connections in nginx for as long as it lives, the client's and the back end's, and connections that live for hours meet three problems short requests never do: the read timeout closes a quiet one after 60 seconds, round robin piles them onto one server, and a reload leaves old workers holding them. Count the connections with ss, watch proxy_read_timeout close a silent WebSocket and pings keep one open, spread WebSockets with least_conn, and bound a reload with worker_shutdown_timeout."
minutes: 40
objectives:
  - "Count the two connections each WebSocket holds in nginx, and relate them to `worker_connections`"
  - "See `proxy_read_timeout` close a silent WebSocket, read its error log line, and know whose traffic resets the timer"
  - "Keep a WebSocket open with messages or pings, and choose a heartbeat and a timeout"
  - "Spread long-lived connections with `least_conn` and a `zone`, where round robin piles them up"
  - "Watch a reload leave an old worker holding a WebSocket, and bound that with `worker_shutdown_timeout`"
sources:
  - title: "nginx: WebSocket proxying"
    url: https://nginx.org/en/docs/http/websocket.html
  - title: "nginx: proxy_read_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_read_timeout
  - title: "nginx: proxy_send_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_send_timeout
  - title: "nginx: send_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#send_timeout
  - title: "nginx: worker_connections"
    url: https://nginx.org/en/docs/ngx_core_module.html#worker_connections
  - title: "nginx: worker_shutdown_timeout"
    url: https://nginx.org/en/docs/ngx_core_module.html#worker_shutdown_timeout
  - title: "nginx: least_conn"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#least_conn
  - title: "nginx: zone"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#zone
  - title: "RFC 6455: ping, pong and the 1006 code"
    url: https://www.rfc-editor.org/rfc/rfc6455
  - title: "MDN: the WebSocket interface"
    url: https://developer.mozilla.org/en-US/docs/Web/API/WebSocket
  - title: "nginx source: ngx_http_upstream.c (the timers of an upgraded connection)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c
---

## The lab

Two back ends, the client from the last lesson, and a server with three locations: one for plain requests, one for WebSockets with the default timeouts, and `/short/` with a read timeout of four seconds:

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
```

```sh runnable
mkdir -p ~/lab
cat > ~/lab/ws.py <<'EOF'
@include shared/ws.py
EOF
```

```sh runnable
sudo tee /etc/nginx/conf.d/long.conf > /dev/null <<'EOF'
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

    location /short/ {
        proxy_pass http://127.0.0.1:8081/;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_read_timeout 4s;
    }
}
EOF
```

`/short/` has a URI part, so `/short/ws` reaches app1 as `/ws` ([[reverse-proxy-basics]]).

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -q '"app1"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; timeout 10 python3 ~/lab/ws.py ws://example.test/ws ready | grep '^<-'
<- app1: ready
```

## Two connections for each WebSocket

Five WebSockets left open for ten seconds, and the connections counted while they are:

```console runnable
$ for n in 1 2 3 4 5; do (timeout 20 python3 ~/lab/ws.py ws://example.test/ws --idle 10 > /dev/null &); done; i=0; until [ "$(ss -Htn state established '( dport = :8081 )' | wc -l)" -ge 5 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo "clients to nginx: $(ss -Htn state established '( sport = :80 )' | wc -l)"; echo "nginx to app1:    $(ss -Htn state established '( dport = :8081 )' | wc -l)"
clients to nginx: 5
nginx to app1:    5
```
<!-- capture: 5 and 5 -->

- **`( ... &)`** starts each client in the background inside a subshell, so the shell prints no job numbers.
- **`ss -Htn state established`**: TCP sockets (`-t`), numbers instead of names (`-n`), no header line (`-H`), only established connections.
- **`'( sport = :80 )'`**: sockets whose own port is 80, nginx's side of each client connection. **`'( dport = :8081 )'`**: sockets talking to port 8081, nginx's side of each back end connection. On loopback both ends of a connection are on the node, and the filters pick one end each.

Five WebSockets, ten connections in nginx. [`worker_connections`](https://nginx.org/en/docs/ngx_core_module.html#worker_connections), 1024 in the stock `nginx.conf`, "Sets the maximum number of simultaneous connections that can be opened by a worker process. It should be kept in mind that this number includes all connections (e.g. connections with proxied servers, among others), not only connections with clients." Each WebSocket stays on the worker that accepted it for its whole life, so a worker with the stock setting holds at most about 500 proxied WebSockets; past that, new connections fail, and the error log says `worker_connections are not enough`. The page goes on: "the actual number of simultaneous connections cannot exceed the current limit on the maximum number of open files, which can be changed by `worker_rlimit_nofile`." Raising both for a WebSocket service is part of [[performance-tuning]]. The same arithmetic holds for every connection that waits: a server-sent event stream or a long poll, the next lesson.

## The read timeout

The how-to warns about the one timer that matters here: "By default, the connection will be closed if the proxied server does not transmit any data within 60 seconds. This timeout can be increased with the `proxy_read_timeout` directive." `/short/` has it at four seconds. One message, then silence:

```console runnable
$ timeout 20 python3 ~/lab/ws.py ws://example.test/short/ws hello --idle 10
HTTP/1.1 101 Switching Protocols
Upgrade: websocket
Connection: upgrade
Sec-WebSocket-Accept: m0rTGqgYBTzJJsQV3i6JYoW0wZc= (matches the key)
X-App: app1
-> hello
<- app1: hello
closed by the other end after 4 s, with no close frame

$ grep 'proxying upgraded' /var/log/nginx/error.log | tail -n 1; tail -n 1 /var/log/nginx/ws.log
2026/11/16 12:31:20 [error] 2210#2210: *41 upstream timed out (110: Connection timed out) while proxying upgraded connection, client: 127.0.0.1, server: example.test, request: "GET /short/ws HTTP/1.1", upstream: "http://127.0.0.1:8081/ws", host: "example.test"
101 sent=13 rt=4.004 "GET /short/ws HTTP/1.1"
```
<!-- capture: closed after 4 s; the error line "while proxying upgraded connection"; the log line 101 with rt about 4 -->

- **`closed by the other end after 4 s, with no close frame`**: nginx closed both TCP connections. It does not speak WebSocket, so it sent no close frame. A browser reports such an end with code **1006**, which RFC 6455 reserves for exactly this: "It is designated for use in applications expecting a status code to indicate that the connection was closed abnormally, e.g., without sending or receiving a Close control frame."
- **`upstream timed out (110: Connection timed out)`**: the read timer on the back end connection ran out. **`while proxying upgraded connection`** is the action [[buffering-timeouts-and-errors]] did not meet: the connection was past its 101.
- **`101 sent=13 rt=4.004`**: the log line is written at the end, as always: the status of the handshake, the one echo frame, four seconds.

Which side's silence counts? In [`ngx_http_upstream.c`](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c), the function that moves an upgraded connection's bytes sets the read timer on the back end connection again at the end of every pass, whichever side the bytes came from. So the connection is closed when **neither** side sends anything for `proxy_read_timeout`, and a message from the client resets the timer as well as one from the server. Two more timers apply only while a write is stuck: `proxy_send_timeout` when the back end does not take what nginx sends, and `send_timeout` when the client does not.

## Traffic keeps it open

Four messages three seconds apart: nine seconds in all, but never four seconds of silence:

```console runnable
$ timeout 20 python3 ~/lab/ws.py ws://example.test/short/ws one two three four --every 3 | grep -E '^(<-|closed)'
<- app1: one
<- app1: two
<- app1: three
<- app1: four
closed: 1000
```

The how-to's other answer is pings: "Alternatively, the proxied server can be configured to periodically send WebSocket ping frames to reset the timeout and check if the connection is still alive." A ping is a control frame, opcode 9, and RFC 6455 obliges the other end: "Upon receipt of a Ping frame, an endpoint MUST send a Pong frame in response". `--ping 3` makes `ws.py` ping every three seconds while it has nothing else to say:

```console runnable
$ timeout 20 python3 ~/lab/ws.py ws://example.test/short/ws hello --idle 10 --ping 3 | grep -E '^(<-|still|closed)'
<- app1: hello
still open after 10 s, 3 pings answered
closed: 1000
```
<!-- capture: still open after 10 s with 3 pings answered -->

Ten seconds with no message, still open: a ping out and a pong back every three seconds, each one resetting the four-second timer.

## Choosing a heartbeat and a timeout

In a browser the server has to be the one that pings: the [`WebSocket`](https://developer.mozilla.org/en-US/docs/Web/API/WebSocket) object has two methods, `send()` and `close()`, and no way to send a ping, though the browser answers pings on its own. Many applications send their own small "heartbeat" message instead, which works as well for nginx: any bytes reset the timer.

- **Set `proxy_read_timeout` above the heartbeat**, with room for one lost beat: a ping every 30 seconds and `proxy_read_timeout 75s;` in the WebSocket location. A timeout that fires then means a dead peer, not a quiet one.
- **Not hours "to be safe".** A phone that loses its signal sends no FIN. nginx holds its two connections until the timer fires, or until TCP keepalive notices: `proxy_socket_keepalive on;` on the back end side ([[buffering-timeouts-and-errors]]), and the `so_keepalive` parameter of `listen` on the client side.
- **Every hop has its own idle timeout**, and the shortest one wins: a load balancer or CDN in front of nginx closes quiet connections too ([[cdns-and-cloud-load-balancers]]). The heartbeat must beat them all.
- **Clients reconnect.** Whatever the timeouts, a WebSocket ends some day: a deploy, a network change, a reload. Applications that reconnect and resume, with a backoff, are the only kind that survives.

## Where the WebSockets go

A WebSocket is one request to the balancer: the server chosen for the handshake keeps the connection for its whole life. Round robin hands out requests in turn and does not care that some of them last for hours. Two groups over the same two back ends, one with the default round robin and one with [`least_conn`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#least_conn), each with a [`zone`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#zone) so that every worker shares one view of the group ([[upstreams-and-load-balancing]]):

```sh runnable
sudo tee /etc/nginx/conf.d/balance.conf > /dev/null <<'EOF'
map $http_upgrade $connection_upgrade {
    default upgrade;
    ''      '';
}

upstream rr {
    zone rr 64k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}

upstream lc {
    zone lc 64k;
    least_conn;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}

server {
    listen 80;
    server_name api.example.test;

    location = /ready {
        return 200 "ready\n";
    }

    location /rr/ {
        proxy_pass http://rr/;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection $connection_upgrade;
    }

    location /lc/ {
        proxy_pass http://lc/;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection $connection_upgrade;
    }
}
EOF
```

`location = /ready` answers from nginx itself, so waiting for the reload sends nothing through the groups. A real mix of traffic: a WebSocket opens, then a short request, four times over, through each group. `ws.py`'s `X-App` line says where each WebSocket landed:

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/ready 2>/dev/null | grep -qx ready || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for g in rr lc; do for n in 1 2 3 4; do (timeout 20 python3 ~/lab/ws.py "ws://api.example.test/$g/ws" --idle 8 > ~/lab/$g-$n.txt &); j=0; until grep -q '^X-App' ~/lab/$g-$n.txt 2>/dev/null || [ $j -ge 40 ]; do j=$((j+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null "http://api.example.test/$g/"; done; echo "$g:$(grep -h '^X-App' ~/lab/$g-*.txt | grep -o 'app[0-9]*' | sort | uniq -c | awk '{printf " %s=%s", $2, $1}')"; done
rr: app1=4
lc: app1=2 app2=2
```
<!-- capture: all four rr WebSockets on one server (app1 or app2); lc two and two -->

- **The inner loop** opens a WebSocket in the background, waits until its handshake is done (its file has the `X-App` line), then sends one plain request through the same group.
- **The last line** counts the servers in the four files: `grep -o 'app[0-9]*'` keeps the name, `uniq -c` counts, `awk` prints `name=count`.
- **`rr: app1=4`**: round robin alternated, app1, app2, app1, app2, and every WebSocket fell on app1's turns while the short requests took app2's. app1 now holds four long connections and app2 none, and every new pair of requests repeats the pattern.
- **`lc: app1=2 app2=2`**: least_conn sends each request to the server with the fewest active connections, which counts the open WebSockets: once app1 held one, the next WebSocket went to app2.

[[upstreams-and-load-balancing]] said it in general: least_conn suits long-lived connections. Without the zone, each worker would count only its own connections, and WebSockets accepted by different workers would not see each other. With several nginx instances in front of the same back ends, `random two` spreads better than each instance's own least_conn.

## Reloads leave WebSockets on old workers

A reload starts new workers and asks the old ones to finish what they are doing ([[reloads-and-upgrades]]). For a short request that is milliseconds. For a WebSocket it is however long the WebSocket lives. A conversation of six messages a second apart, with a reload after the first:

```console runnable
$ (timeout 30 python3 ~/lab/ws.py ws://example.test/ws m1 m2 m3 m4 m5 m6 --every 1 > ~/lab/reload.txt &); i=0; until grep -q '<- app1: m1' ~/lab/reload.txt 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; sudo nginx -s reload; sleep 1; ps -o args= -C nginx | grep 'shutting down'; i=0; until grep -q '^closed' ~/lab/reload.txt || [ $i -ge 60 ]; do i=$((i+1)); sleep 0.25; done; grep -E '^(<-|closed)' ~/lab/reload.txt
nginx: worker process is shutting down
<- app1: m1
<- app1: m2
<- app1: m3
<- app1: m4
<- app1: m5
<- app1: m6
closed: 1000
```
<!-- capture: one "worker process is shutting down" line a second after the reload; all six echoes -->

- **`ps -o args= -C nginx`** lists the command lines of every process named `nginx`, with no header. A second after the reload, one old worker is still there, renamed **`nginx: worker process is shutting down`**: it holds the WebSocket and will not exit until it ends.
- **All six messages came back**: the old worker kept serving the conversation with the old configuration.

That is gentle, and on a busy chat service it means old workers, each with the memory of a whole configuration, piling up through a day of reloads. [`worker_shutdown_timeout`](https://nginx.org/en/docs/ngx_core_module.html#worker_shutdown_timeout) (1.11.11), in the main context, "Configures a timeout for a graceful shutdown of worker processes. When the time expires, nginx will try to close all the connections currently open to facilitate shutdown." A worker keeps the value it was started with, so it takes one reload to start workers that have it, and the next reload uses it:

```console runnable
$ sudo sed -i '/^pid/a worker_shutdown_timeout 3s;' /etc/nginx/nginx.conf; grep -e '^pid' -e '^worker_shutdown' /etc/nginx/nginx.conf; sudo nginx -t && sudo nginx -s reload
pid        /run/nginx.pid;
worker_shutdown_timeout 3s;
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(ps -o args= -C nginx | grep -c 'shutting down')" = 0 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 0.25; done; (timeout 30 python3 ~/lab/ws.py ws://example.test/ws m1 m2 m3 m4 m5 m6 m7 m8 --every 1 > ~/lab/cut.txt &); i=0; until grep -q '<- app1: m1' ~/lab/cut.txt 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; sudo nginx -s reload; i=0; until grep -q '^closed' ~/lab/cut.txt || [ $i -ge 60 ]; do i=$((i+1)); sleep 0.25; done; grep -E '^(<-|closed)' ~/lab/cut.txt
<- app1: m1
<- app1: m2
<- app1: m3
<- app1: m4
closed by the other end, with no close frame
```
<!-- capture: three or four echoes, then the cut about 3 s after the reload -->

- **`sed -i '/^pid/a ...'`** appends a line after the `pid` line of the stock file, in the main context where the directive belongs.
- **The first loop** waits until no worker from before is left, so the WebSocket lands on a worker that has the setting.
- **Three seconds after the reload** the old worker closed its connections, and the conversation was cut without a close frame.

So `worker_shutdown_timeout` trades lingering workers for reconnecting clients: set it to minutes, not seconds, so that most conversations end on their own, and let the rest reconnect. Clients that all reconnect at the same second are a load spike of their own, which is one more reason for reconnect backoff with some randomness.

Put the stock files back:

```console runnable
$ sudo sed -i '/^worker_shutdown_timeout/d' /etc/nginx/nginx.conf; sudo rm /etc/nginx/conf.d/long.conf /etc/nginx/conf.d/balance.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

```mistakes
- **Leaving `proxy_read_timeout` at 60 seconds for an application with no heartbeat.** Every quiet WebSocket is cut after a minute, and users see reconnects for no reason.
- **Raising it to a day instead of adding a heartbeat.** Vanished clients hold two connections each for the whole day.
- **Counting only client connections against `worker_connections`.** Each proxied WebSocket uses two of a worker's connections.
- **Round robin for WebSockets.** It counts requests, not open connections; use `least_conn` with a `zone`.
- **Expecting a reload to move WebSockets to the new configuration.** They stay on the old worker until they end, or until `worker_shutdown_timeout` closes them.
- **A very short `worker_shutdown_timeout`.** Every reload then disconnects every user at once.
```

## Practice

```quiz
id: ll-two
question: "A worker has `worker_connections 1024;`. About how many proxied WebSockets can it hold?"
options:
  - "1024"
  - text: "About 512: each one uses a client connection and a back end connection"
    correct: true
  - "Unlimited: upgraded connections do not count"
  - "2048"
explain: "The limit counts all connections, including those to proxied servers, and open files cap it too."
```

```quiz
id: ll-timer
question: "With `proxy_read_timeout 30s;`, when does nginx close an open WebSocket?"
options:
  - "30 seconds after the handshake"
  - "When the client has sent nothing for 30 seconds, whatever the server sends"
  - text: "When nothing has passed in either direction for 30 seconds"
    correct: true
  - "Never: timeouts end at the 101"
explain: "The timer on the back end connection is set again after every transfer, whichever side sent."
```

```quiz
id: ll-1006
question: "nginx's read timeout ends a WebSocket. Which close code does the browser report?"
options:
  - "1000, normal closure"
  - text: "1006: the connection closed without a close frame"
    correct: true
  - "1001, going away"
  - "504"
explain: "nginx closes the TCP connections; it never sends WebSocket frames of its own."
```

```quiz
id: ll-ping
question: "Why does the server, not the browser, usually send the pings that keep a WebSocket open?"
options:
  - "Pings from browsers are blocked by nginx"
  - text: "The browser's WebSocket object has only send() and close(); it answers pings but cannot send them"
    correct: true
  - "Only servers may send control frames"
  - "Pings from clients do not reset proxy_read_timeout"
explain: "Any traffic resets the timer, so an application heartbeat message works as well."
```

```quiz
id: ll-lc
question: "WebSockets and short requests arrive in turn through a round robin group of two servers. What happens?"
options:
  - "They spread evenly, as round robin always does"
  - text: "The WebSockets can all land on one server, since round robin counts requests and ignores how long they stay"
    correct: true
  - "nginx moves WebSockets between servers to balance them"
  - "The short requests are refused"
explain: "least_conn counts open connections; with a zone, across all workers."
```

```quiz
id: ll-reload
question: "You reload nginx while 2,000 WebSockets are open. What happens to them?"
options:
  - "They move to the new workers"
  - "They are closed at once"
  - text: "They stay on the old workers, which keep running until the WebSockets end or worker_shutdown_timeout closes them"
    correct: true
  - "nginx refuses to reload"
explain: "ps shows those workers as \"worker process is shutting down\"."
```

```task
id: ll-heartbeat
title: "A timeout that fits the heartbeat"
goal: |
  The chat application on app1 sends a message to every client every 5 seconds. Write `/etc/nginx/conf.d/chat.conf` with a server for `www.example.test` on port 80 that passes WebSockets on `/ws` to app1 (`127.0.0.1:8081`), and closes a WebSocket that has been silent for 8 seconds, so that dead clients are found quickly, while a conversation with a message every 5 seconds is never cut. Reload. The setup writes `~/lab/ws.py`.
hints:
  - "`location /ws` with `proxy_pass http://127.0.0.1:8081;` and the two `proxy_set_header` lines from the last lesson."
  - "`proxy_read_timeout 8s;` in that location."
setup: |
  nlab backends 1 > /dev/null
  mkdir -p /home/learner/lab
  cat > /home/learner/lab/ws.py <<'EOF'
  @include shared/ws.py
  EOF
checks:
  - name: "A conversation with a message every 5 seconds stays open"
    run: |
      out=$(timeout 25 python3 /home/learner/lab/ws.py ws://www.example.test/ws a b c --every 5 2>&1); printf '%s\n' "$out" | grep -x 'closed: 1000' || printf '%s\n' "$out" | tail -n 1
    expect: "closed: 1000"
    within: 60
  - name: "A silent WebSocket is closed after about 8 seconds"
    run: |
      out=$(timeout 25 python3 /home/learner/lab/ws.py ws://www.example.test/ws --idle 15 2>&1); n=$(printf '%s\n' "$out" | sed -n 's/^closed by the other end after \([0-9]*\) s.*/\1/p'); if [ -n "$n" ] && [ "$n" -ge 7 ] && [ "$n" -le 10 ]; then echo "closed after about 8 s"; else printf '%s\n' "$out" | tail -n 1; fi
    expect: "closed after about 8 s"
solution: |
  sudo tee /etc/nginx/conf.d/chat.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;

      location /ws {
          proxy_pass http://127.0.0.1:8081;
          proxy_set_header Upgrade $http_upgrade;
          proxy_set_header Connection "upgrade";
          proxy_read_timeout 8s;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ll-spread
title: "Spread the WebSockets"
goal: |
  Write `/etc/nginx/conf.d/feed.conf` with an upstream group `feed` of app1 and app2 (`127.0.0.1:8081` and `127.0.0.1:8082`) that sends each new connection to the server with the fewest active connections, counted across all workers, and a server for `api.example.test` on port 80 whose `location /` passes plain requests and WebSockets to the group, with no `Connection` header on plain requests. Reload. The check opens four WebSockets with a short request after each, and expects two on each server.
hints:
  - "`least_conn;` and `zone feed 64k;` in the `upstream feed` block."
  - "The map from the last lesson: `default upgrade;` and `'' '';` on `$http_upgrade`."
setup: |
  nlab backends 2 > /dev/null
  mkdir -p /home/learner/lab
  cat > /home/learner/lab/ws.py <<'EOF'
  @include shared/ws.py
  EOF
checks:
  - name: "Plain requests reach the group"
    run: |
      curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://api.example.test/ 2>&1
    match: "app[12]"
    within: 30
  - name: "Four WebSockets, each followed by a short request, end up two and two"
    run: |
      rm -f /tmp/ll-spread-*.txt; for n in 1 2 3 4; do (timeout 20 python3 /home/learner/lab/ws.py ws://api.example.test/ws --idle 5 > /tmp/ll-spread-$n.txt 2>&1 &); j=0; until grep -q '^X-App' /tmp/ll-spread-$n.txt 2>/dev/null || [ $j -ge 40 ]; do j=$((j+1)); sleep 0.25; done; curl -sS -m 5 -o /dev/null http://api.example.test/ 2>&1; done; grep -h '^X-App' /tmp/ll-spread-*.txt | grep -o 'app[0-9]*' | sort | uniq -c | awk '{printf "%s=%s ", $2, $1}'
    expect: "app1=2 app2=2"
solution: |
  sudo tee /etc/nginx/conf.d/feed.conf > /dev/null <<'EOF'
  map $http_upgrade $feed_connection {
      default upgrade;
      ''      '';
  }

  upstream feed {
      zone feed 64k;
      least_conn;
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
  }

  server {
      listen 80;
      server_name api.example.test;

      location / {
          proxy_pass http://feed;
          proxy_set_header Upgrade $http_upgrade;
          proxy_set_header Connection $feed_connection;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
