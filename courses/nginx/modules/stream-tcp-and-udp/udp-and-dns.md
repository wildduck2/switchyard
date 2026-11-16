---
id: udp-and-dns
title: "UDP proxying and DNS"
summary: "UDP has no connections, so nginx makes sessions out of datagrams: a client's datagrams share one session until the expected answers arrive or proxy_timeout runs out. Proxy the lab's UDP echo servers, see a session that ends only at its timeout and one that ends at its answer with proxy_responses, rebalance with proxy_requests, learn why UDP wants reuseport, watch nginx find a dead UDP server the slow way, and put a DNS server behind nginx over UDP and TCP at once."
minutes: 40
objectives:
  - "Proxy UDP with `listen ... udp` and explain how nginx groups datagrams into sessions"
  - "End UDP sessions at the right moment with `proxy_responses` and `proxy_timeout`"
  - "Rebalance a client's datagrams with `proxy_requests`"
  - "Explain why a UDP listener wants `reuseport`"
  - "Describe how nginx notices a dead UDP back end, and what the client sees meanwhile"
  - "Proxy DNS over UDP and TCP from one server"
sources:
  - title: "nginx: Module ngx_stream_proxy_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_proxy_module.html
  - title: "nginx: Module ngx_stream_core_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_core_module.html
  - title: "nginx: Module ngx_stream_upstream_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_upstream_module.html
  - title: "nginx: CHANGES"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: ngx_stream_proxy_module.c (UDP session end)"
    url: https://github.com/nginx/nginx/blob/master/src/stream/ngx_stream_proxy_module.c
  - title: "nginx source: ngx_event_udp.c (datagrams to sessions)"
    url: https://github.com/nginx/nginx/blob/master/src/event/ngx_event_udp.c
  - title: "Pebble challtestsrv (the lab's DNS server)"
    url: https://github.com/letsencrypt/pebble/tree/main/cmd/pebble-challtestsrv
resources:
  - title: "RFC 7766: DNS Transport over TCP"
    url: https://www.rfc-editor.org/rfc/rfc7766
    kind: spec
    note: Why a DNS server must answer over TCP as well as UDP.
---

## Sessions without connections

A TCP session starts with a connection and ends when it closes. UDP has neither: a client sends a datagram, maybe gets one back, maybe sends another, and nothing says "done". nginx's stream module (UDP since 1.9.13) builds sessions anyway:

- The first datagram from a client address and port **starts a session**: nginx picks a back end, opens a UDP socket to it, and forwards the datagram. Every reply from the back end goes to the client.
- Later datagrams from the **same client address and port** go into the same session and to the same back end (since 1.15.0: "Feature: now the stream module can handle multiple incoming UDP datagrams from a client within a single session.").
- The session **ends** when it has had the answers it expected (`proxy_responses`), when it has carried a set number of the client's datagrams (`proxy_requests`), or when nothing has moved for `proxy_timeout`.

Getting that end right is most of UDP proxying. Start two UDP echo servers, which answer each datagram with their name and the datagram:

```console runnable
$ nlab udp 2
udp1..udp2 on udp://127.0.0.1:9201-9202

$ grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
```

```sh runnable
sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
stream {
    log_format session '$remote_addr:$remote_port [$time_local] $protocol $status '
                       '$bytes_sent $bytes_received $session_time "$upstream_addr"';
    access_log /var/log/nginx/udp.log session;

    upstream udp_echo {
        zone udp_echo 64k;
        server 127.0.0.1:9201;
        server 127.0.0.1:9202;
    }

    server {
        listen        127.0.0.1:8093 udp reuseport;
        proxy_pass    udp_echo;
        proxy_timeout 5s;
    }
}
EOF
```

- **`listen 127.0.0.1:8093 udp reuseport;`**: `udp` makes it a UDP socket. Without it the same line is TCP. `reuseport` comes up below.
- **`proxy_pass udp_echo;`** works as for TCP. The group's servers are UDP because the session is: one group can serve a TCP and a UDP listener.
- **`proxy_timeout 5s;`**: how long a session may be idle. The default, 10 minutes, is far too long for most UDP services, as this shows.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until ss -Hlun 'sport = :8093' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; n=$(wc -l < /var/log/nginx/udp.log); printf 'ping\n' | nc -u -q 1 -w 2 127.0.0.1 8093; echo "new log lines: $(( $(wc -l < /var/log/nginx/udp.log) - n ))"
udp1: ping
new log lines: 0
```
<!-- capture: the answer, and no log line yet -->

- `ss -Hlun` lists bound UDP sockets (`-u`); a UDP socket has no listening state, but `-l` shows the unconnected ones a server reads from.
- `n=$(wc -l < /var/log/nginx/udp.log)` counts the log's lines first (nginx created the file at the reload).
- **`nc -u`** sends its input as one datagram and prints what comes back. `-q 1` quits a second after the input ends, and `-w 2` bounds the wait.
- `udp1: ping` came back, and yet **no log line**: the session is still open. nginx cannot know that the client is done and that `udp1` will send nothing more, so it waits.

```console runnable
$ i=0; until [ "$(wc -l < /var/log/nginx/udp.log)" -gt "$n" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; tail -n 1 /var/log/nginx/udp.log
127.0.0.1:47118 [16/Nov/2026:10:40:06 +0000] UDP 200 11 5 5.003 "127.0.0.1:9201"
```
<!-- capture: UDP 200 with 11 and 5 bytes, and a session time of about 5 s -->

The line came after **5 seconds**, the `proxy_timeout`. `UDP 200` is a good session: a UDP session that times out after receiving everything it was told to expect is a normal end, logged at `info` as `udp timed out` (the stock `error_log` level, `notice`, hides it). 11 bytes went to the client (`udp1: ping` and a newline) and 5 came from it.

Each idle session holds a socket to the back end, a slot in `worker_connections`, and an entry in the worker's table of sessions. For a DNS server answering thousands of queries a second, ten minutes of idle sessions would exhaust every limit there is.

### proxy_responses ends the session at the answer

[`proxy_responses`](https://nginx.org/en/docs/stream/ngx_stream_proxy_module.html#proxy_responses) "Sets the number of datagrams expected from the proxied server in response to a client datagram if the UDP protocol is used. The number serves as a hint for session termination. By default, the number of datagrams is not limited." With `proxy_responses 1`, a session that has carried one client datagram ends as soon as one answer has gone back:

```console runnable
$ sudo sed -i 's/^        proxy_timeout 5s;$/        proxy_timeout 5s;\n        proxy_responses 1;/' /etc/nginx/stream.conf; sudo nginx -t -q && sudo nginx -s reload; sleep 1; n=$(wc -l < /var/log/nginx/udp.log); printf 'ping\n' | nc -u -q 1 -w 2 127.0.0.1 8093; i=0; until [ "$(wc -l < /var/log/nginx/udp.log)" -gt "$n" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; tail -n 1 /var/log/nginx/udp.log
udp2: ping
127.0.0.1:52260 [16/Nov/2026:10:40:31 +0000] UDP 200 11 5 0.001 "127.0.0.1:9202"
```
<!-- capture: the session time is a millisecond or so; which echo server answered depends on the rotation -->

The session lasted a millisecond: nginx logged it (`udp done` at `info`) and freed everything the moment the answer went out. The count is per client datagram: "expected responses" is `proxy_responses` times the datagrams the session has carried. `proxy_responses 0` expects no answer at all, which suits one-way protocols such as syslog over UDP or StatsD metrics: each datagram is forwarded and its session ends at once. ("However, if a response is received and the session is still not finished, the response will be handled.")

If the expected answer does not come, the session lasts until `proxy_timeout` and then ends with **502**, `upstream timed out` in the error log, and the server counted as failed: that is how nginx finds a dead UDP server, below.

### One client, many datagrams

`nc` sends one datagram per run, each from a new source port, so every run is a new session. A real client, a game or a VoIP phone, sends many datagrams from one socket. A small script does that:

```sh runnable
mkdir -p ~/lab && tee ~/lab/udp-client.py > /dev/null <<'EOF'
import socket, sys

port, count = int(sys.argv[1]), int(sys.argv[2])
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.settimeout(2)
for i in range(1, count + 1):
    s.sendto(f"msg {i}\n".encode(), ("127.0.0.1", port))
    try:
        print(s.recv(2048).decode(), end="")
    except socket.timeout:
        print(f"msg {i}: no answer within 2 s")
EOF
```

It sends `msg 1` to `msg N` from one socket, one at a time, waiting up to two seconds for each answer. With `proxy_responses 1`, each answered datagram closes its session, so the next one starts a new session and the round robin moves on:

```console runnable
$ python3 ~/lab/udp-client.py 8093 4
udp1: msg 1
udp2: msg 2
udp1: msg 3
udp2: msg 4
```
<!-- capture: the four datagrams alternate between the two servers; the first may be udp2 -->

Without `proxy_responses`, the first datagram's session stays open and the client's later datagrams join it, so all four go to one server. That is what a protocol with state on the server needs (a game server must see every packet of its player), and the wrong thing for independent queries. [`proxy_requests`](https://nginx.org/en/docs/stream/ngx_stream_proxy_module.html#proxy_requests) (1.15.7) sits between the two: it "Sets the number of client datagrams at which binding between a client and existing UDP stream session is dropped. After receiving the specified number of datagrams, next datagram from the same client starts a new session." `proxy_requests 2;` without `proxy_responses` would send datagrams 1 and 2 to one server, 3 and 4 to the next. "The session terminates when all client datagrams are transmitted to a proxied server and the expected number of responses is received, or when it reaches a timeout."

| Directive | Default | Session ends |
| --- | --- | --- |
| `proxy_timeout` | `10m` | After that long with no datagram either way |
| `proxy_responses N` | not limited | Once N answers per client datagram have gone back |
| `proxy_requests N` | `0`, no limit | The client's binding to the session is dropped after N datagrams; the session ends when their answers are in, or at the timeout |

### Why UDP wants reuseport

A TCP listener hands each new connection to one worker, and the connection stays there. A UDP socket has no connections: every datagram is read by whichever worker is awake. nginx ties a client's datagrams to its session with a table kept **in each worker**, so without `reuseport` a client's second datagram can be read by another worker that has never heard of the session and starts a new one. [`reuseport`](https://nginx.org/en/docs/stream/ngx_stream_core_module.html#listen) gives each worker its own socket on the same port, "allowing a kernel to distribute incoming connections between worker processes", and the kernel picks the socket from a hash of the client's address and port, so one client's datagrams always reach the same worker. The `listen` page says it plainly: "In order to handle packets from the same address and port in the same session, the reuseport parameter should also be specified."

Socket parameters such as `reuseport` "can be specified in any listen directive, but only once for a given address:port pair", and `reuseport` works on Linux 3.9+, DragonFly BSD and FreeBSD 12+.

## A dead UDP server

TCP has a connect step that fails at once when a server is gone. UDP has none: nginx sends the datagram and waits. Stop `udp2`:

```console runnable
$ nlab udp 1
udp1 on udp://127.0.0.1:9201

$ for i in 1 2 3 4; do printf "msg $i\n" | nc -u -q 1 -w 2 127.0.0.1 8093; done
udp1: msg 1
udp1: msg 3
```
<!-- capture: two of four answered, by udp1; which ones depends on the rotation -->

`nlab udp 1` keeps one server and stops the rest. Two of the four datagrams got no answer: the round robin still sent every other session to 9202. The kernel answered each of those with an ICMP "port unreachable", which nginx sees as an error on its socket, and the session then waits out its `proxy_timeout` hoping for the expected answer:

```console runnable
$ i=0; until grep -q ' UDP 502 ' /var/log/nginx/udp.log || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; grep -E 'refused|timed out' /var/log/nginx/error.log | tail -n 2; grep ' UDP 502 ' /var/log/nginx/udp.log | tail -n 1
2026/11/16 10:42:10 [error] 2412#2412: *77 recv() failed (111: Connection refused) while proxying and reading from upstream, udp client: 127.0.0.1, server: 127.0.0.1:8093, upstream: "127.0.0.1:9202", bytes from/to client:6/0, bytes from/to upstream:0/6
2026/11/16 10:42:15 [error] 2412#2412: *77 upstream timed out (110: Connection timed out) while proxying connection, udp client: 127.0.0.1, server: 127.0.0.1:8093, upstream: "127.0.0.1:9202", bytes from/to client:6/0, bytes from/to upstream:0/6
127.0.0.1:38211 [16/Nov/2026:10:42:15 +0000] UDP 502 0 6 5.002 "127.0.0.1:9202"
```
<!-- capture: the recv() refused line, then the timeout five seconds later, then the 502 session -->

- **`recv() failed (111: Connection refused) while proxying and reading from upstream`**: the ICMP error, read back as `ECONNREFUSED` on nginx's socket to 9202. The error context says **`udp client:`**, so you can tell UDP sessions from TCP ones in the error log.
- **`upstream timed out`** five seconds later: the session expected one answer and got none, so it ends with **502**, and nginx counts a failure against `127.0.0.1:9202`. With `max_fails=1`, the server is out for `fail_timeout`, and the next sessions go to `udp1` only.
- **`UDP 502 0 6 5.002`**: nothing went back to the client, 6 bytes came from it, and it took the full timeout.

There is no retry: nginx does not resend the datagram to another server, so that client's datagram is lost and the client's own retry (a DNS resolver asks again after a second or so) is what recovers. Two lessons follow. Set `proxy_responses` for request-and-answer protocols, or a dead server never counts as failed, because a session that expects nothing cannot miss anything. And keep `proxy_timeout` short, since it is also how long it takes to notice. NGINX Plus adds active UDP health checks (`health_check udp` with a `match` block of `send` and `expect`); the open-source ways are the passive check above, a short timeout, and `down` plus a reload.

Bring `udp2` back with `nlab udp 2`.

## DNS behind nginx

DNS is the classic UDP service, and it also runs over TCP on the same port: for answers too big for a datagram, for zone transfers, and for clients that prefer it (RFC 7766 requires servers to support both). One stream server can listen on both. The lab's DNS server, `nlab dns`, answers `127.0.0.1` for every name on port 8053, over UDP and TCP:

```console runnable
$ nlab dns
challtestsrv: DNS on 127.0.0.1:8053 answers 127.0.0.1 for every name, its API on http://127.0.0.1:8055
```

```sh runnable
sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
stream {
    log_format session '$remote_addr:$remote_port [$time_local] $protocol $status '
                       '$bytes_sent $bytes_received $session_time "$upstream_addr"';
    access_log /var/log/nginx/udp.log session;

    upstream dns {
        zone dns 64k;
        server 127.0.0.1:8053;
    }

    server {
        listen          127.0.0.1:8094 udp reuseport;
        listen          127.0.0.1:8094;
        proxy_pass      dns;
        proxy_responses 1;
        proxy_timeout   5s;
    }
}
EOF
```

- Two `listen` lines: UDP and TCP on the same address and port, which are separate sockets to the kernel. Each session goes to the back end over its own protocol: UDP queries over UDP, TCP over TCP.
- **`proxy_responses 1;`**: one answer per query, so each UDP session ends at its answer. It means nothing for the TCP listener, where the client's close ends the session.
- **`proxy_timeout 5s;`** is the time to give up on an answer (and on an idle TCP client).

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until ss -Hltn 'sport = :8094' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; dig @127.0.0.1 -p 8094 +short shop.example.test; dig @127.0.0.1 -p 8094 +tcp +short api.example.test; tail -n 2 /var/log/nginx/udp.log
127.0.0.1
127.0.0.1
127.0.0.1:45512 [16/Nov/2026:10:45:02 +0000] UDP 200 85 46 0.001 "127.0.0.1:8053"
127.0.0.1:37145 [16/Nov/2026:10:45:02 +0000] TCP 200 82 43 0.003 "127.0.0.1:8053"
```
<!-- capture: both answers, the UDP and the TCP session lines; the byte counts depend on dig's options and the names -->

- **`dig @127.0.0.1 -p 8094`** asks the server at that address and port; `+short` prints only the answer, `+tcp` asks over TCP.
- Both came back `127.0.0.1` through nginx.
- The log shows a `UDP` and a `TCP` session, each one ending in milliseconds: the UDP one at its one answer, the TCP one when `dig` closed. The byte counts are the sizes of the DNS messages, which vary with the name asked and dig's options; over TCP each message also carries a 2-byte length in front.

In production you would list two or more resolvers in the group with a short `proxy_timeout`, so that a dead one is marked failed quickly, and let clients' retries cover the queries lost meanwhile. nginx does not cache DNS answers, look inside them or balance per query on TCP: it moves bytes. For a DNS-aware load balancer with caching and per-query health checks, use a DNS proxy such as dnsdist instead.

### QUIC and other UDP protocols

The stream UDP proxy carries any UDP protocol, including QUIC (HTTP/3) to a back end that terminates it. It cannot route QUIC by name: `ssl_preread` ([next lesson](ssl-preread-and-sni-routing)) parses TLS records over TCP, and a QUIC Initial packet is not one. Game protocols, syslog, StatsD and RADIUS work the same way as the echo servers did: choose `proxy_responses` for the protocol's shape and a `proxy_timeout` near its natural silence.

```mistakes
- **A UDP listener with no `proxy_responses` for a request-and-answer protocol.** Every session lives for `proxy_timeout` (10 minutes by default), and a dead back end is never counted as failed.
- **`proxy_timeout` left at 10 minutes.** Idle UDP sessions pile up and use sockets and connection slots.
- **UDP without `reuseport` and with multi-datagram sessions.** A client's datagrams can land in different workers and so in different sessions, to different back ends.
- **Expecting nginx to resend a lost datagram.** UDP failures are the client's to retry.
- **Forgetting the `udp` parameter.** `listen 53;` is TCP; DNS needs `listen 53 udp;` too.
- **Testing a UDP port with `ss -lt`.** Use `ss -lu`; a TCP listing never shows it.
```

## Practice

```quiz
id: ud-session
question: "Without `proxy_responses` or `proxy_requests`, when does a UDP session in nginx end?"
options:
  - text: "When nothing has moved for `proxy_timeout`"
    correct: true
  - "As soon as the back end answers"
  - "After the client's first datagram has been forwarded"
  - "When the client closes the connection"
explain: "By default the number of answers is not limited, so only the idle timeout can end it; UDP clients do not close anything."
```

```quiz
id: ud-responses
question: "A UDP service answers each query with one datagram. Which line makes each session end at its answer?"
options:
  - "`proxy_requests 1;`"
  - text: "`proxy_responses 1;`"
    correct: true
  - "`proxy_timeout 0;`"
  - "`proxy_half_close on;`"
explain: "proxy_responses is the number of datagrams expected from the back end per client datagram."
```

```quiz
id: ud-zero
question: "What does `proxy_responses 0;` suit?"
options:
  - text: "One-way protocols such as syslog over UDP or StatsD, where no answer is expected"
    correct: true
  - "DNS, where one answer is expected"
  - "A game server that streams many datagrams back"
  - "Turning UDP proxying off"
explain: "Each datagram's session ends once it is forwarded."
```

```quiz
id: ud-reuseport
question: "Why do UDP listeners whose sessions carry several datagrams want `reuseport`?"
options:
  - text: "Each worker gets its own socket and the kernel sends one client's datagrams to the same worker, which holds the session"
    correct: true
  - "Without it nginx cannot bind a UDP port"
  - "It lets TCP and UDP share the port"
  - "It turns on UDP retries"
explain: "The table that ties a client to its session lives in each worker."
```

```quiz
id: ud-dead
question: "One server of a UDP group is down. A session with `proxy_responses 1` is sent to it. What happens?"
options:
  - "nginx resends the datagram to the next server at once"
  - text: "The client gets no answer; after `proxy_timeout` the session ends with 502 and the server is counted as failed"
    correct: true
  - "nginx answers the client with an ICMP error"
  - "The session ends with 200 because UDP cannot fail"
explain: "UDP has no connect step to fail, and nginx has no next upstream for a datagram already sent."
```

```quiz
id: ud-dns-two
question: "How does one stream server proxy DNS over both UDP and TCP on port 53?"
options:
  - "`listen 53 udp tcp;`"
  - text: "Two lines, `listen 53 udp;` and `listen 53;`"
    correct: true
  - "Two servers, because one server cannot mix protocols"
  - "`listen 53;` covers both"
explain: "A listen without udp is TCP; a server may hold both."
```

```task
id: ud-dns
title: A DNS proxy over UDP and TCP
goal: |
  The lab's DNS server runs on 127.0.0.1:8053 (the setup starts it). Write `/etc/nginx/stream.conf` with a stream server on 127.0.0.1:8096 that proxies DNS to it over both UDP and TCP. UDP sessions must end as soon as their one answer is back, and any session should give up after 3 seconds of silence. Use `reuseport` on the UDP listener. Reload.
setup: |
  nlab dns > /dev/null
  grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
  [ -f /etc/nginx/stream.conf ] || printf 'stream {\n}\n' | sudo tee /etc/nginx/stream.conf > /dev/null
  sudo nginx -t -q && sudo nginx -s reload
hints:
  - "`listen 127.0.0.1:8096 udp reuseport;` and `listen 127.0.0.1:8096;` in one server, with `proxy_pass 127.0.0.1:8053;`."
  - "`proxy_responses 1;` and `proxy_timeout 3s;`. Test with `dig @127.0.0.1 -p 8096 +short www.example.test`, and again with `+tcp`."
checks:
  - name: a UDP query through 8096 is answered
    run: dig @127.0.0.1 -p 8096 +short +tries=1 +time=2 www.example.test 2>&1 | head -n 1
    expect: "127.0.0.1"
    within: 30
  - name: a TCP query through 8096 is answered
    run: dig @127.0.0.1 -p 8096 +tcp +short +tries=1 +time=2 shop.example.test 2>&1 | head -n 1
    expect: "127.0.0.1"
  - name: the UDP listener uses reuseport
    run: sudo nginx -T 2>/dev/null | grep -Eq '^\s*listen\s+127\.0\.0\.1:8096\s+udp\s+reuseport;' && echo yes || echo "no 'listen 127.0.0.1:8096 udp reuseport;'"
    expect: "yes"
  - name: UDP sessions end at one answer and time out after 3 s
    run: |
      a=$(sudo nginx -T 2>/dev/null | grep -Ec '^\s*proxy_responses\s+1;')
      b=$(sudo nginx -T 2>/dev/null | grep -Ec '^\s*proxy_timeout\s+3s;')
      echo "proxy_responses 1: $a, proxy_timeout 3s: $b"
    match: "^proxy_responses 1: [1-9][0-9]*, proxy_timeout 3s: [1-9][0-9]*$"
solution: |
  sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
  stream {
      server {
          listen          127.0.0.1:8096 udp reuseport;
          listen          127.0.0.1:8096;
          proxy_pass      127.0.0.1:8053;
          proxy_responses 1;
          proxy_timeout   3s;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
