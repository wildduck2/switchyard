---
id: socket-tuning
title: "Socket tuning"
summary: "Fill a listener's queue and watch new connections wait, read the queue in `ss -lnt` and the drops in `nstat`, and see `somaxconn` cut down what a program asks for. Turn keepalives on, read their timer, and have one find a peer that vanished. Then set a socket's buffer by hand, see the kernel double it and cap it, and measure with `iperf3 -w` why a buffer set by hand is often slower than none."
minutes: 45
objectives:
  - Tell what a program sets on its own sockets from what the kernel's settings allow, and say which wins
  - Read a listener's queue in `ss -lnt`, fill it, find the overflows with `nstat`, and raise the limit with `somaxconn`
  - Explain TCP keepalives, read their timer in `ss -o`, and set them per socket and per namespace
  - Predict what `SO_RCVBUF` gives a socket, and why setting it turns off the kernel's buffer tuning
  - Measure the effect of a socket buffer on a long path with `iperf3 -w`
sources:
  - title: "tcp(7)"
    url: https://man7.org/linux/man-pages/man7/tcp.7.html
  - title: "socket(7)"
    url: https://man7.org/linux/man-pages/man7/socket.7.html
  - title: "listen(2)"
    url: https://man7.org/linux/man-pages/man2/listen.2.html
  - title: "Linux kernel: IP sysctl"
    url: https://docs.kernel.org/networking/ip-sysctl.html
  - title: "RFC 9293: Transmission Control Protocol, keep-alives"
    url: https://www.rfc-editor.org/rfc/rfc9293.html#name-tcp-keep-alives
resources:
  - title: "iperf3"
    url: https://software.es.net/iperf/
    kind: reference
    note: "`-w`, `-P` and the other options this lesson measures with."
  - title: "Linux kernel: networking sysctls in net.core"
    url: https://docs.kernel.org/admin-guide/sysctl/net.html
    kind: reference
    note: "`somaxconn`, `rmem_max`, `wmem_max` and the other limits for every socket."
---

## Who decides

A program sets what it wants on each of its sockets with `setsockopt`, the **socket options**: how long its listen queue is, whether to send keepalives, how large its buffers are. The kernel has settings too, the sysctls, and they do two different jobs. Some are **defaults**, used when a program does not say. Others are **limits**, which cut down what a program asks for, without telling it. This lesson goes through three of each kind:

| The program sets | The kernel's default | The kernel's limit |
|---|---|---|
| the backlog, in `listen` | | `net.core.somaxconn` |
| `SO_KEEPALIVE`, `TCP_KEEPIDLE`, `TCP_KEEPINTVL`, `TCP_KEEPCNT` | `net.ipv4.tcp_keepalive_time`, `_intvl`, `_probes` | |
| `SO_RCVBUF`, `SO_SNDBUF` | `net.ipv4.tcp_rmem`, `tcp_wmem`, tuned as it goes | `net.core.rmem_max`, `wmem_max` |

Two namespaces, the usual way:

```console runnable
$ mkdir -p ~/lab/tcp-and-traffic/tuning; cd ~/lab/tcp-and-traffic/tuning

$ for n in client server; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done

$ sudo ip -n client link add eth0 address 02:00:00:00:35:02 type veth peer name eth0 address 02:00:00:00:35:01 netns server

$ sudo ip -n server addr add 10.120.0.1/24 dev eth0; sudo ip -n client addr add 10.120.0.2/24 dev eth0

$ sudo ip -n server link set eth0 up; sudo ip -n client link set eth0 up
```

## The listen queue

The kernel finishes the handshake by itself, and puts each new connection in the listener's **accept queue**, where it waits for the program to `accept` it. The **backlog** a program gives `listen` is how long that queue may be. This server listens with the backlog it is given, and then accepts nothing:

```sh runnable
cat > queue.py <<'EOF'
import socket, sys, time

server = socket.socket()
server.bind(("0.0.0.0", int(sys.argv[1])))
server.listen(int(sys.argv[2]))
time.sleep(3600)
EOF
```

And this client opens as many connections as it is told, without waiting for any of them:

```sh runnable
cat > clients.py <<'EOF'
import socket, sys, time

held = []
for i in range(int(sys.argv[2])):
    conn = socket.socket()
    conn.setblocking(False)
    conn.connect_ex((sys.argv[1], 8080))
    held.append(conn)
time.sleep(3600)
EOF
```

Start the server with a backlog of 4, and look at it:

```console runnable
$ sudo ip netns exec server python3 queue.py 8080 4 &
[1] 217644

$ sleep 1; sudo ip netns exec server ss -lnt
State                Recv-Q               Send-Q                               Local Address:Port                               Peer Address:Port
LISTEN               0                    4                                          0.0.0.0:8080                                    0.0.0.0:*
```

On a listener, **`Send-Q`** is the backlog and **`Recv-Q`** how many connections wait in the queue now. Now eight clients:

```console runnable
$ sudo ip netns exec client python3 clients.py 10.120.0.1 8 &
[2] 217673

$ sleep 3; sudo ip netns exec server ss -lnt
State                Recv-Q               Send-Q                               Local Address:Port                               Peer Address:Port
LISTEN               5                    4                                          0.0.0.0:8080                                    0.0.0.0:*

$ sudo ip netns exec client ss -Htan | awk '{print $1}' | sort | uniq -c
      5 ESTAB
      3 SYN-SENT
```

The queue holds one more than the backlog, 5, and every one of those is established for the client, though the server's program has not seen it: the handshake is the kernel's. Then the queue was full, and the kernel dropped the next SYNs without an answer, so the other three clients are in SYN-SENT, resending them. The namespace counts each drop:

```console runnable
$ sudo ip netns exec server nstat -asz TcpExtListenOverflows TcpExtListenDrops
#kernel
TcpExtListenOverflows           12                 0.0
TcpExtListenDrops               12                 0.0
```

A SYN is counted each time it comes, so the count grows with every resend. A server whose `ListenOverflows` keeps growing is too slow to accept, or its queue is too short for its bursts; clients see slow connects, a second or more, rather than errors. A program that is too slow needs fixing; a queue that is too short needs a larger backlog, and the backlog has a ceiling:

```console runnable
$ sudo pkill -f '^python3 (queue|clients).py'; wait
[1]-  Terminated                 sudo ip netns exec server python3 queue.py 8080 4

$ sudo ip netns exec server sysctl net.core.somaxconn
net.core.somaxconn = 4096
```

**`somaxconn`** is the largest backlog the kernel allows. A program that asks for more gets `somaxconn`, without an error. Lower it, and ask for 1024:

```console runnable
$ sudo ip netns exec server sysctl -w net.core.somaxconn=64
net.core.somaxconn = 64

$ sudo ip netns exec server python3 queue.py 8080 1024 &
[1] 217776

$ sleep 1; sudo ip netns exec server ss -lnt
State                Recv-Q               Send-Q                               Local Address:Port                               Peer Address:Port
LISTEN               0                    64                                         0.0.0.0:8080                                    0.0.0.0:*

$ sudo pkill -f '^python3 queue.py'; wait
[1]+  Terminated                 sudo ip netns exec server python3 queue.py 8080 1024

$ sudo ip netns exec server sysctl -q -w net.core.somaxconn=4096
```

`Send-Q` says what the kernel gave, 64, whatever the program's configuration file says. It was 128 on kernels before 5.4, and on an old system a server set to a backlog of 1024 often has 128. A new `somaxconn` applies to sockets that call `listen` after it, so the program must be restarted. Each namespace has its own. The half-open connections, in SYN-RECV, are kept in a queue of the same length; when it fills, SYN cookies take over, as *Connection states* said, and `tcp_max_syn_backlog` limits it only when they are off.

## Keepalives

An open connection that carries nothing sends nothing. If the other side is switched off, or a NAT box between them forgets the connection, a program that only waits to read waits for ever, as the last lesson's receiver did. **Keepalives** are TCP's answer: after a connection has been idle for a while, the kernel sends an empty segment that the other side must acknowledge, and if enough of them go unanswered, it ends the connection with `ETIMEDOUT`.

They are off unless the program turns them on, with `SO_KEEPALIVE`. This client connects, turns them on, and reports how its wait for data ends. Given three numbers, it also sets the idle time, the interval between probes and how many probes, for its own socket:

```sh runnable
cat > keep.py <<'EOF'
import socket, sys, time

conn = socket.create_connection(("10.120.0.1", 9000))
conn.setsockopt(socket.SOL_SOCKET, socket.SO_KEEPALIVE, 1)
if len(sys.argv) == 4:
    conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_KEEPIDLE, int(sys.argv[1]))
    conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_KEEPINTVL, int(sys.argv[2]))
    conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_KEEPCNT, int(sys.argv[3]))
start = time.monotonic()
try:
    conn.recv(1)
    print("closed after %.1f s" % (time.monotonic() - start))
except OSError as e:
    print("after %.1f s: %s" % (time.monotonic() - start, e))
EOF
```

A server that accepts and never sends, **`-k`** keeping it listening for the next connection when one ends, and the client with keepalives on and nothing else set:

```console runnable
$ sudo ip netns exec server nc -d -k -l 10.120.0.1 9000 > /dev/null &
[1] 217852

$ sudo ip netns exec client python3 keep.py > keep.log &
[2] 217865

$ sleep 1; sudo ip netns exec client ss -tno dport = :9000
State               Recv-Q               Send-Q                               Local Address:Port                                Peer Address:Port
ESTAB               0                    0                                       10.120.0.2:49900                                 10.120.0.1:9000                timer:(keepalive,119min,0)

$ sudo pkill -f '^python3 keep.py'; wait %2
[2]+  Terminated                 sudo ip netns exec client python3 keep.py > keep.log
```

**`timer:(keepalive,119min,0)`**: the first probe in two hours, and none sent yet. The program set no times, so the namespace's defaults apply:

```console runnable
$ sudo ip netns exec client sysctl net.ipv4.tcp_keepalive_time net.ipv4.tcp_keepalive_intvl net.ipv4.tcp_keepalive_probes
net.ipv4.tcp_keepalive_time = 7200
net.ipv4.tcp_keepalive_intvl = 75
net.ipv4.tcp_keepalive_probes = 9
```

Two hours idle, then a probe every 75 seconds, and the connection ends after 9 go unanswered: a dead peer is found after 2 hours 11 minutes. That is too slow for most uses, and the defaults are older than NAT, whose boxes often forget an idle connection after a few minutes. Now the client sets its own: 5 seconds idle, then probes 2 seconds apart, 3 of them:

```console runnable
$ sudo ip netns exec client python3 keep.py 5 2 3 > keep.log &
[2] 217922

$ sleep 1; sudo ip netns exec client ss -tno dport = :9000
State               Recv-Q               Send-Q                               Local Address:Port                                Peer Address:Port
ESTAB               0                    0                                       10.120.0.2:49908                                 10.120.0.1:9000                timer:(keepalive,3.868sec,0)
```

Make the server vanish: its firewall drops everything to port 9000, so that the probes are never answered:

```console runnable
$ sudo ip netns exec server nft add table inet lab

$ sudo ip netns exec server nft add chain inet lab input '{ type filter hook input priority 0; }'

$ sudo ip netns exec server nft add rule inet lab input tcp dport 9000 drop

$ sleep 6; sudo ip netns exec client ss -tno dport = :9000
State               Recv-Q               Send-Q                               Local Address:Port                                Peer Address:Port
ESTAB               0                    0                                       10.120.0.2:49908                                 10.120.0.1:9000                timer:(keepalive,1.591sec,2)

$ wait %2; cat keep.log
[2]+  Done                       sudo ip netns exec client python3 keep.py 5 2 3 > keep.log
after 11.3 s: [Errno 110] Connection timed out
```

The last number in the timer counts the probes sent and not answered. Five seconds idle and three probes two seconds apart: after 11 seconds, the waiting `recv` failed with `ETIMEDOUT`, and the program knew. A program that does not set its own times gets the namespace's, and that is how keepalives are tuned for every program on a machine that turns them on, without changing any of them:

```console runnable
$ sudo ip netns exec server nft delete table inet lab

$ sudo ip netns exec client sysctl -w net.ipv4.tcp_keepalive_time=600
net.ipv4.tcp_keepalive_time = 600

$ sudo ip netns exec client python3 keep.py > keep.log &
[2] 218061

$ sleep 1; sudo ip netns exec client ss -tno dport = :9000
State               Recv-Q               Send-Q                               Local Address:Port                                Peer Address:Port
ESTAB               0                    0                                       10.120.0.2:38722                                 10.120.0.1:9000                timer:(keepalive,9min58sec,0)

$ sudo pkill -f '^python3 keep.py'; sudo pkill -x nc; wait
[2]+  Terminated                 sudo ip netns exec client python3 keep.py > keep.log
[1]+  Terminated                 sudo ip netns exec server nc -d -k -l 10.120.0.1 9000 > /dev/null
```

Many programs send keepalives of their own as data, which work through anything that passes data: SSH's `ServerAliveInterval`, a database driver's ping, HTTP/2's PING frames. They are set in the program's configuration, not here.

## Buffers set by hand

*Windows and flow control* showed `tcp_rmem` and `tcp_wmem`, and the kernel growing a socket's buffers between their middle and largest numbers as a connection needs. A program can instead set a buffer's size itself, with `SO_RCVBUF` or `SO_SNDBUF`, and three things happen that it may not expect. This one asks for a 64 KB receive buffer, and for a 1 MB one, and prints what it got:

```sh runnable
cat > bufs.py <<'EOF'
import socket

for size in (65536, 1000000):
    s = socket.socket()
    before = s.getsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, size)
    print("asked", size, "had", before, "got", s.getsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF))
EOF
```

```console runnable
$ sudo ip netns exec client python3 bufs.py
asked 65536 had 131072 got 131072
asked 1000000 had 131072 got 425984

$ sudo ip netns exec client sysctl net.core.rmem_max net.core.wmem_max
net.core.rmem_max = 212992
net.core.wmem_max = 212992
```

A new TCP socket starts with `tcp_rmem`'s middle number, 131072. Asked for 65536, the kernel gave twice that: it doubles every size it is given, to leave room for its own bookkeeping, and reports the doubled size. Asked for a million, it gave 425984, twice **`net.core.rmem_max`**: the most a program may set, whatever it asks, and again without an error. The third is that a buffer set by hand stays that size: the kernel stops tuning it for that socket.

`iperf3 -w` sets both buffers, on both ends, which shows what that costs. Give the link 100 ms of round trip, and run the server as a **daemon**, **`-D`**, in the background for good, so that it serves one test after another:

```console runnable
$ for n in client server; do sudo tc -n $n qdisc add dev eth0 root netem delay 50ms limit 10000; done

$ sudo ip netns exec server iperf3 -s -D

$ sleep 1; sudo ip netns exec client iperf3 -c 10.120.0.1 -t 4 -f m | grep -E 'sender|receiver'
[  5]   0.00-4.00   sec  87.4 MBytes   183 Mbits/sec    0            sender
[  5]   0.00-4.10   sec  87.4 MBytes   179 Mbits/sec                  receiver

$ sudo ip netns exec client iperf3 -c 10.120.0.1 -t 4 -f m -w 64K | grep -E 'sender|receiver'
[  5]   0.00-4.00   sec  3.25 MBytes  6.81 Mbits/sec    0            sender
[  5]   0.00-4.10   sec  3.12 MBytes  6.39 Mbits/sec                  receiver

$ sudo ip netns exec client iperf3 -c 10.120.0.1 -t 4 -f m -w 400K | grep -E 'sender|receiver'
[  5]   0.00-4.01   sec  8.88 MBytes  18.6 Mbits/sec    0            sender
[  5]   0.00-4.11   sec  8.75 MBytes  17.9 Mbits/sec                  receiver

$ sudo ip netns exec client iperf3 -c 10.120.0.1 -t 4 -f m -w 4M | grep -E 'sender|receiver'
iperf3: error - socket buffer size not set correctly
```

Left alone, the kernel grew the buffers as the transfer went, towards what 100 ms needs. With 64 KB, the window is held to about what 64 KB per round trip carries, as *Windows and flow control* worked out. 400 KB is better, and still a fraction of none at all: it was cut down to `rmem_max`, and then never grew. And iperf3 checks what it got, and refuses 4 MB, since the kernel gave less. That is the usual story of a buffer set by hand: a size that was generous on the network it was chosen for, frozen, and too small for the next one. Leave buffers to the kernel unless measurements say otherwise; to let one connection have more, raise the third number of `tcp_rmem` and `tcp_wmem`, which the tuning works up to.

```console runnable
$ sudo pkill -x iperf3
```

## Where each setting lives

| Setting | Scope | What it does |
|---|---|---|
| `net.core.somaxconn` | namespace | the largest listen backlog; larger requests are cut down |
| `net.ipv4.tcp_max_syn_backlog` | namespace | the most half-open connections, when SYN cookies are off |
| `net.ipv4.tcp_keepalive_time`, `_intvl`, `_probes` | namespace | keepalive times for sockets that turn keepalives on and set none |
| `net.ipv4.tcp_rmem`, `tcp_wmem` | namespace | the smallest, starting and largest buffer the kernel tunes between |
| `net.core.rmem_max`, `wmem_max` | | the largest buffer a program may set by hand |

Each is set with `sysctl -w`, which lasts until the next boot, or in a file in `/etc/sysctl.d/` to keep, as *Kernel parameters* showed.

## Cleaning up

```console runnable
$ sudo ip -all netns delete
```

## Mistakes

- **Raising a program's backlog alone.** The kernel cuts it down to `somaxconn` without a word; check `Send-Q` in `ss -lnt` for what the listener really has.
- **Changing `somaxconn` and not restarting.** A listener keeps the backlog it had when it called `listen`.
- **Setting the keepalive sysctls and expecting all connections to use them.** They apply only to sockets whose program turned `SO_KEEPALIVE` on.
- **Reading `Recv-Q` on a listener as bytes.** On a listener it counts connections waiting to be accepted, and `Send-Q` is the backlog.
- **Setting `SO_RCVBUF` to make a connection faster.** It turns off the kernel's tuning, is capped at `rmem_max`, and is often slower than leaving it alone.
- **Believing the size a program asked for.** The kernel doubles it, or caps it, and says nothing; `getsockopt` and `ss -m` say what it is.

## Check yourself

```quiz
id: st-listen-q
question: "`ss -lnt` shows a listener with `Recv-Q 129` and `Send-Q 128`. What does that mean?"
options:
  - "129 bytes wait to be read from 128 clients"
  - "The listener has sent 128 bytes that are not acknowledged"
  - text: "The accept queue is full: 129 connections wait for the program to accept them, with a backlog of 128"
    correct: true
  - "128 clients are in SYN-RECV"
explain: "On a listener, `Send-Q` is the backlog and `Recv-Q` the connections waiting. The queue holds one more than the backlog, so this one is full, and new SYNs are being dropped."
```

```quiz
id: st-somaxconn
question: "A server's configuration says `backlog 2048`, and the machine has `net.core.somaxconn = 512`. What backlog does its listener get?"
options:
  - "2048, since the program asked for it"
  - text: "512"
    correct: true
  - "None: `listen` fails with an error"
  - "2048 for the first connections, then 512"
explain: "The kernel cuts the backlog down to `somaxconn` without an error. `ss -lnt` shows 512 in `Send-Q`."
```

```quiz
id: st-ka-default
question: "A program turns `SO_KEEPALIVE` on and sets nothing else. The namespace has the default keepalive settings. Its peer is switched off. When does the program find out?"
options:
  - "After 75 seconds"
  - "After about 15 minutes, when `tcp_retries2` runs out"
  - text: "After about 2 hours 11 minutes"
    correct: true
  - "Never: keepalives only keep NAT entries alive"
explain: "7200 seconds idle, then 9 probes 75 seconds apart: 7200 + 9 × 75 = 7875 seconds. `tcp_retries2` applies to data that is not acknowledged, and an idle connection has none."
```

```quiz
id: st-ka-scope
question: "`net.ipv4.tcp_keepalive_time` is set to 60 on a server. A program on it opens connections without ever setting `SO_KEEPALIVE`. What happens to its idle connections?"
options:
  - "They get a probe after 60 seconds idle"
  - "They are closed after 60 seconds idle"
  - text: "Nothing: keepalives are off for sockets that did not turn them on"
    correct: true
  - "They get a probe after 7200 seconds"
explain: "The sysctls are defaults for sockets with keepalives on. Turning them on is the program's choice, with `SO_KEEPALIVE`."
```

```quiz
id: st-rcvbuf
question: "With `net.core.rmem_max = 212992`, a program sets `SO_RCVBUF` to 4 MB on a TCP socket. What does the socket get?"
options:
  - "4 MB, and the kernel tunes it from there"
  - text: "425984 bytes, which the kernel no longer tunes"
    correct: true
  - "An error, `EINVAL`"
  - "212992 bytes, which the kernel tunes up to `tcp_rmem`'s largest"
explain: "The request is capped at `rmem_max` and doubled for the kernel's bookkeeping. A size set by hand also turns the kernel's tuning off for that socket."
```

```quiz
id: st-overflow
question: "A listener's queue is full. Its program accepts nothing for 10 seconds, and a new client tries to connect. What does the client see in those 10 seconds?"
options:
  - "A reset at once: `Connection refused`"
  - text: "Its SYNs go unanswered, so it waits in SYN-SENT and resends"
    correct: true
  - "An established connection, since the kernel answers for the program"
  - "An ICMP error"
explain: "With the queue full, the kernel drops new SYNs and counts `ListenOverflows`. The client resends, a second later and then less often, and connects once the program makes room."
```

```command
id: st-somaxconn-cmd
question: "Let listeners in the namespace `web` have a backlog of up to 8192."
accept:
  - "sudo ip netns exec web sysctl -w net.core.somaxconn=8192"
pattern: '^sudo ip netns exec web sysctl (-q )?-w (-q )?net\.core\.somaxconn=8192$'
explain: "`somaxconn` is the namespace's ceiling on backlogs. Listeners made after it, and only those, can have up to 8192."
```

```command
id: st-listen-cmd
question: "Show the TCP listeners and their queues, with numbers for addresses and ports."
accept:
  - "ss -lnt"
pattern: '^(sudo )?ss -(?=[lntp]*l)(?=[lntp]*n)(?=[lntp]*t)[lntp]{3,4}$'
explain: "`-l` listeners only, `-n` numbers, `-t` TCP. On a listener, `Recv-Q` is the connections waiting and `Send-Q` the backlog."
```

## Practice

```task
id: st-queue
title: A queue too short
goal: |
  The service `api.py` in the namespace `qs` listens on port 8080 and asks for a backlog of 1024, but in bursts its clients wait seconds to connect. Make its listener really have a backlog of 1024. `~/lab/tcp-and-traffic/tuning/api.sh` restarts the service.
setup: |
  d=/home/learner/lab/tcp-and-traffic/tuning; mkdir -p $d
  for n in qs qc; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in qs qc; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n qc link add eth0 type veth peer name eth0 netns qs
  sudo ip -n qs addr add 10.121.0.1/24 dev eth0; sudo ip -n qc addr add 10.121.0.2/24 dev eth0
  sudo ip -n qs link set eth0 up; sudo ip -n qc link set eth0 up
  sudo ip netns exec qs sysctl -q -w net.core.somaxconn=32
  printf '%s\n' 'import socket, time' '' 'server = socket.socket()' 'server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)' 'server.bind(("0.0.0.0", 8080))' 'server.listen(1024)' 'while True:' '    conn, peer = server.accept()' '    time.sleep(0.5)' '    conn.close()' > $d/api.py
  printf '%s\n' '#!/bin/sh' '# stops the service in qs, and starts it again' 'sudo ip netns pids qs | xargs -r sudo kill -9' 'sudo setsid -f ip netns exec qs python3 /home/learner/lab/tcp-and-traffic/tuning/api.py < /dev/null > /dev/null 2>&1' 'i=0; until sudo ip netns exec qs ss -Hltn "sport = :8080" | grep -q LISTEN; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done' > $d/api.sh
  chmod 755 $d/api.sh; sh $d/api.sh
hints:
  - '`sudo ip netns exec qs ss -lnt` shows the backlog the listener has, in `Send-Q`.'
  - 'The kernel cuts every backlog down to `net.core.somaxconn`, which each namespace has its own copy of.'
  - 'A listener keeps the backlog it got when it called `listen`: raise `somaxconn` in `qs`, then run `api.sh`.'
checks:
  - name: qs allows a backlog of 1024
    run: |
      v=$(sudo ip netns exec qs sysctl -n net.core.somaxconn 2>&1); [ "$v" -ge 1024 ] 2>/dev/null && echo allows || echo "somaxconn is $v"
    expect: allows
  - name: the listener on 8080 has a backlog of 1024
    run: |
      q=$(sudo ip netns exec qs ss -Hltn 'sport = :8080' | awk '{print $3}')
      echo "backlog ${q:-none}"
    expect: "backlog 1024"
solution: |
  sudo ip netns exec qs sysctl -w net.core.somaxconn=4096
  sh ~/lab/tcp-and-traffic/tuning/api.sh
```

```task
id: st-keepalive
title: Two hours is too long
goal: |
  A monitoring agent in the namespace `kc` keeps connections open to its servers, with keepalives turned on, and notices a dead server only after two hours. Without changing the agent, make every connection in `kc` that has keepalives on send its first probe after 60 seconds idle, then a probe every 10 seconds, and give up after 5 that go unanswered. Leave the namespace `ks` as it is.
setup: |
  for n in kc ks; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in kc ks; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n kc link add eth0 type veth peer name eth0 netns ks
  sudo ip -n ks addr add 10.122.0.1/24 dev eth0; sudo ip -n kc addr add 10.122.0.2/24 dev eth0
  sudo ip -n ks link set eth0 up; sudo ip -n kc link set eth0 up
hints:
  - 'The program turns keepalives on and sets no times, so the namespace''s defaults apply.'
  - 'They are `net.ipv4.tcp_keepalive_time`, `tcp_keepalive_intvl` and `tcp_keepalive_probes`.'
  - 'Set the three in `kc` with `sudo ip netns exec kc sysctl -w`.'
checks:
  - name: kc's keepalive settings are 60, 10 and 5, and ks's are the defaults
    run: |
      k=$(sudo ip netns exec kc sysctl -n net.ipv4.tcp_keepalive_time net.ipv4.tcp_keepalive_intvl net.ipv4.tcp_keepalive_probes | tr '\n' ' ')
      s=$(sudo ip netns exec ks sysctl -n net.ipv4.tcp_keepalive_time 2>&1)
      echo "kc: ${k}ks: $s"
    expect: "kc: 60 10 5 ks: 7200"
  - name: a new connection from kc with keepalives on probes within a minute
    run: |
      for n in kc ks; do sudo ip netns pids $n | xargs -r sudo kill -9; done
      i=0; while sudo ip netns exec kc ss -Htn state established 'dport = :9500' | grep -q .; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
      sudo setsid -f ip netns exec ks timeout 20 nc -d -l 10.122.0.1 9500 < /dev/null > /dev/null 2>&1
      i=0; until sudo ip netns exec ks ss -Htln 'sport = :9500' | grep -q LISTEN; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
      sudo setsid -f ip netns exec kc timeout 15 python3 -c 'import socket, time; c = socket.create_connection(("10.122.0.1", 9500)); c.setsockopt(socket.SOL_SOCKET, socket.SO_KEEPALIVE, 1); time.sleep(12)' < /dev/null > /dev/null 2>&1
      i=0; until sudo ip netns exec kc ss -Htno state established 'dport = :9500' | grep -q keepalive; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
      t=$(sudo ip netns exec kc ss -Htno state established 'dport = :9500' | grep -o 'timer:(keepalive,[^,]*')
      case "$t" in "") echo "no keepalive timer";; *min*) echo "first probe in $t";; *) echo "within a minute";; esac
    expect: "within a minute"
solution: |
  sudo ip netns exec kc sysctl -w net.ipv4.tcp_keepalive_time=60 net.ipv4.tcp_keepalive_intvl=10 net.ipv4.tcp_keepalive_probes=5
```

```task
id: st-buffers
title: Somebody tuned it
goal: |
  Transfers from the namespace `bs` to `br` cross a path with a 100 ms round trip, and crawl. Someone tuned the TCP buffers of both namespaces "to save memory". Find the settings they changed, and put each back to what a new namespace has, so that the kernel can grow the buffers as far as a long path needs.
setup: |
  for n in bs br; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in bs br; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n bs link add eth0 type veth peer name eth0 netns br
  sudo ip -n br addr add 10.123.0.1/24 dev eth0; sudo ip -n bs addr add 10.123.0.2/24 dev eth0
  sudo ip -n br link set eth0 up; sudo ip -n bs link set eth0 up
  for n in bs br; do sudo tc -n $n qdisc add dev eth0 root netem delay 50ms limit 10000; done
  sudo ip netns exec bs sysctl -q -w net.ipv4.tcp_wmem='4096 16384 65536'
  sudo ip netns exec br sysctl -q -w net.ipv4.tcp_rmem='4096 65536 65536'
hints:
  - 'Compare `sysctl net.ipv4.tcp_rmem net.ipv4.tcp_wmem` in each namespace with a new namespace''s, or with *Windows and flow control*.'
  - 'The sender''s send buffer and the receiver''s receive buffer both limit a transfer.'
  - 'The defaults are `4096 131072 6291456` for `tcp_rmem` and `4096 16384 4194304` for `tcp_wmem`.'
checks:
  - name: bs's send buffer may grow to 4 MB
    run: |
      sudo ip netns exec bs sysctl -n net.ipv4.tcp_wmem | awk '{print ($3 >= 4194304) ? "grows" : "largest " $3}'
    expect: grows
  - name: br offers a window scale of 7 on a new connection
    run: |
      for n in bs br; do sudo ip netns pids $n | xargs -r sudo kill -9; done
      i=0; while sudo ip netns exec bs ss -Htn state established 'dport = :9600' | grep -q .; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
      sudo setsid -f ip netns exec br timeout 10 nc -d -l 10.123.0.1 9600 < /dev/null > /dev/null 2>&1
      i=0; until sudo ip netns exec br ss -Htln 'sport = :9600' | grep -q LISTEN; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
      sudo setsid -f ip netns exec bs timeout 5 nc -d 10.123.0.1 9600 < /dev/null > /dev/null 2>&1
      i=0; until sudo ip netns exec bs ss -Htn state established 'dport = :9600' | grep -q .; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
      w=$(sudo ip netns exec bs ss -Htni state established 'dport = :9600' | grep -o 'wscale:[0-9]*' | cut -d: -f2)
      echo "br's window scale: ${w:-none}"
    expect: "br's window scale: 7"
solution: |
  sudo ip netns exec bs sysctl -w net.ipv4.tcp_wmem='4096 16384 4194304'
  sudo ip netns exec br sysctl -w net.ipv4.tcp_rmem='4096 131072 6291456'
```
