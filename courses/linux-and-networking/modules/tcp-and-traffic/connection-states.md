---
id: connection-states
title: "Connection states"
summary: "Make every TCP state happen between two namespaces and read it with `ss`: LISTEN and ESTAB, the four ways of closing, TIME-WAIT on the side that closes first, SYN-SENT and SYN-RECV when a packet never arrives, and FIN-WAIT-1 and LAST-ACK when the other side goes silent. Filter `ss` by state and port, read its timers, and find a server that leaks connections from the CLOSE-WAIT it leaves behind."
minutes: 45
objectives:
  - Make each TCP state happen, and say which packet moves a connection from one to the next
  - Filter `ss` by state, port and address, count connections by state, and read the timers `-o` shows
  - Say which side of a connection waits in TIME-WAIT, for how long, and what `tcp_fin_timeout` does and does not change
  - Tell from SYN-SENT and SYN-RECV which packet is not arriving
  - Find the program behind a pile of CLOSE-WAIT connections, and say why only that program can end them
sources:
  - title: "RFC 9293: Transmission Control Protocol, the state machine"
    url: https://www.rfc-editor.org/rfc/rfc9293.html#name-state-machine-overview
  - title: "ss(8)"
    url: https://man7.org/linux/man-pages/man8/ss.8.html
  - title: "tcp(7)"
    url: https://man7.org/linux/man-pages/man7/tcp.7.html
  - title: "Linux kernel: IP sysctl, the TCP variables"
    url: https://docs.kernel.org/networking/ip-sysctl.html
resources:
  - title: "LPIC-2 202-450, topic 205.2: Advanced network configuration"
    url: https://www.lpi.org/our-certifications/exam-201-202-objectives/
    kind: reference
    note: "The certification topic that asks for `ss` and `netstat` when a network misbehaves."
  - title: "listen(2)"
    url: https://man7.org/linux/man-pages/man2/listen.2.html
    kind: reference
    note: "The backlog a listening socket's `Send-Q` shows, and the queue that SYN-RECV connections wait in."
---

## Every connection has a state

*How networks work* listed the states `ss` shows, and watched one connection open and close. Here each state is made to happen on purpose, by a program that misbehaves or a packet that a firewall rule throws away, because each one, seen in numbers on a real server, says something about who is waiting for what:

```figure tcp-states
```

Read the picture as two paths. Down the left, the side that opens a connection, or closes it first; down the right, the side that waits for connections, or closes second. Every arrow is a packet sent or received, and a connection stuck in one box is waiting for the packet on the arrow out of it.

## Two hosts and a server that never hangs up

Make two namespaces joined by a veth pair: `client` at `10.101.0.2` and `server` at `10.101.0.1`. As in *Virtual networks*, the MAC addresses are fixed and IPv6 is off, so that nothing but what you send crosses the link:

```console runnable
$ mkdir -p ~/lab/tcp-and-traffic/states; cd ~/lab/tcp-and-traffic/states

$ for n in client server; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done

$ sudo ip -n client link add eth0 address 02:00:00:00:31:02 type veth peer name eth0 address 02:00:00:00:31:01 netns server

$ sudo ip -n server addr add 10.101.0.1/24 dev eth0; sudo ip -n client addr add 10.101.0.2/24 dev eth0

$ sudo ip -n server link set eth0 up; sudo ip -n client link set eth0 up
```

The server is a short Python program with a bug: it accepts every connection and keeps it, and never reads from it or closes it. Write it to a file:

```sh runnable
cat > hold.py <<'EOF'
import socket, sys

server = socket.create_server(("0.0.0.0", int(sys.argv[1])))
held = []
while True:
    conn, peer = server.accept()
    print("accepted", peer, flush=True)
    held.append(conn)
EOF
```

`create_server` makes a socket, binds it to the port given as the first argument, and listens; `accept` waits for the next connection and returns a new socket for it. Run it in `server`, in the background, on port 8080:

```console runnable
$ sudo ip netns exec server python3 hold.py 8080 > hold.log &
[1] 209432

$ sleep 1; sudo ip netns exec server ss -tlnp
State          Recv-Q         Send-Q                 Local Address:Port                  Peer Address:Port         Process
LISTEN         0              128                          0.0.0.0:8080                       0.0.0.0:*             users:(("python3",pid=209439,fd=3))
```

**LISTEN**. A listening socket uses the two queue columns for something else than a connection does: **`Send-Q`** is its **backlog**, how many connections may wait for the program to accept them, 128 here, Python's default; **`Recv-Q`** is how many are waiting now. *Socket tuning* fills that queue.

## Open, then half closed

Connect from `client` with `nc`. **`-d`** keeps it from reading the terminal, so that it can wait in the background:

```console runnable
$ sudo ip netns exec client nc -d 10.101.0.1 8080 &
[2] 209462

$ sleep 1; sudo ip netns exec client ss -tan; sudo ip netns exec server ss -tan
State               Recv-Q               Send-Q                               Local Address:Port                                Peer Address:Port
ESTAB               0                    0                                       10.101.0.2:47312                                 10.101.0.1:8080
State                Recv-Q               Send-Q                              Local Address:Port                               Peer Address:Port
LISTEN               0                    128                                       0.0.0.0:8080                                    0.0.0.0:*
ESTAB                0                    0                                      10.101.0.1:8080                                 10.101.0.2:47312
```

**`-t`** TCP, **`-a`** every state, **`-n`** numbers. Each side has the connection as **ESTAB**, established, with the two ends swapped, and the server has its listener as well: the connection is a socket of its own, the one `accept` returned. Now stop `nc`. Its socket closes, and the client's kernel sends a FIN:

```console runnable
$ sudo pkill -x nc; wait %2
[2]+  Terminated                 sudo ip netns exec client nc -d 10.101.0.1 8080

$ sudo ip netns exec client ss -tano; sudo ip netns exec server ss -tano
State                    Recv-Q               Send-Q                             Local Address:Port                              Peer Address:Port
FIN-WAIT-2               0                    0                                     10.101.0.2:47312                               10.101.0.1:8080               timer:(timewait,59sec,0)
State                    Recv-Q               Send-Q                             Local Address:Port                             Peer Address:Port
LISTEN                   0                    128                                      0.0.0.0:8080                                  0.0.0.0:*
CLOSE-WAIT               1                    0                                     10.101.0.1:8080                               10.101.0.2:47312
```

**`-o`** adds the timers. The server's kernel acknowledged the FIN at once, as it always does, and then the two sides wait for different things:

- The server is in **CLOSE-WAIT**: the other side has closed, and this side's program has not. The kernel cannot close a socket for a program that still holds it, and `hold.py` never will, so this socket stays until the program closes it or exits. `Recv-Q` is 1: the FIN takes a sequence number like a byte of data, and the program has not read even the end of the stream.
- The client is in **FIN-WAIT-2**: it sent its FIN, had it acknowledged, and waits for the server's. Its program is gone, so the socket is an **orphan**, and the kernel will not keep an orphan waiting for ever: it gives it **`tcp_fin_timeout`** seconds, and the timer counts them down. Linux keeps an orphaned FIN-WAIT-2 in the same small record as a TIME-WAIT connection, which is why the timer is called `timewait`.

```console runnable
$ sudo ip netns exec client sysctl net.ipv4.tcp_fin_timeout
net.ipv4.tcp_fin_timeout = 60
```

Now end the server. Its sockets close as the program exits, and the one in CLOSE-WAIT sends the server's FIN at last:

```console runnable
$ sudo pkill -f '^python3 hold.py'; wait %1
[1]+  Terminated                 sudo ip netns exec server python3 hold.py 8080 > hold.log

$ sudo ip netns exec client ss -tano; sudo ip netns exec server ss -tano
State                   Recv-Q               Send-Q                             Local Address:Port                              Peer Address:Port
TIME-WAIT               0                    0                                     10.101.0.2:47312                               10.101.0.1:8080                timer:(timewait,59sec,0)
State               Recv-Q                Send-Q                               Local Address:Port                               Peer Address:Port
```

The server sent its FIN and went to **LAST-ACK**, waiting for the acknowledgement; it came back in microseconds, and the server's side was gone before `ss` looked. The client acknowledged the FIN and went to **TIME-WAIT**, where it stays for 60 seconds. Of the four ways a socket leaves ESTAB, the side that closes first goes through FIN-WAIT-1, FIN-WAIT-2 and TIME-WAIT, and the side that closes second through CLOSE-WAIT and LAST-ACK.

## Who waits in TIME-WAIT

TIME-WAIT is for whoever closes first, and that is often the server: a web server speaking HTTP/1.0 sends its answer and closes, and so does this one, which says hello to each client and hangs up:

```sh runnable
cat > hello.py <<'EOF'
import socket

server = socket.create_server(("0.0.0.0", 8000))
while True:
    conn, peer = server.accept()
    conn.sendall(b"hello\n")
    conn.close()
EOF
```

Run it on port 8000, and connect three times. `nc -d` prints what arrives, and ends when the server closes:

```console runnable
$ sudo ip netns exec server python3 hello.py > /dev/null &
[1] 209587

$ sleep 1; for i in 1 2 3; do sudo ip netns exec client nc -d 10.101.0.1 8000; done
hello
hello
hello

$ sudo ip netns exec server ss -tano state time-wait
Recv-Q             Send-Q                         Local Address:Port                         Peer Address:Port
0                  0                                 10.101.0.1:8000                           10.101.0.2:33908             timer:(timewait,59sec,0)
0                  0                                 10.101.0.1:8000                           10.101.0.2:33898             timer:(timewait,59sec,0)
0                  0                                 10.101.0.1:8000                           10.101.0.2:33902             timer:(timewait,59sec,0)

$ sudo ip netns exec client ss -tano state time-wait
Recv-Q                   Send-Q                                     Local Address:Port                                      Peer Address:Port
0                        0                                             10.101.0.2:47312                                       10.101.0.1:8080                    timer:(timewait,55sec,0)
```

**`state time-wait`** lists one state alone, and drops the `State` column. Three TIME-WAIT connections on the server, one for each hello; the client has only the one from port 8080, still counting down. A web server that closes its connections collects one TIME-WAIT for each, and a busy one has thousands. Each costs a few hundred bytes and no program, and ends by itself.

The 60 seconds are fixed in the kernel, twice the longest time a segment is expected to live in the network, so that a late segment of the old connection cannot be taken for one of a new connection between the same two ports. No sysctl changes them; `tcp_fin_timeout`, despite its name, sets only how long an orphan waits in FIN-WAIT-2. What can be changed is whether a client may reuse a port still in TIME-WAIT for a new connection to the same place, which TCP timestamps make safe, and how many TIME-WAIT records the kernel keeps before it drops new ones:

```console runnable
$ sudo ip netns exec client sysctl net.ipv4.tcp_tw_reuse net.ipv4.tcp_max_tw_buckets
net.ipv4.tcp_tw_reuse = 2
net.ipv4.tcp_max_tw_buckets = 8192

$ sudo pkill -f '^python3 hello.py'; wait %1
[1]+  Terminated                 sudo ip netns exec server python3 hello.py > /dev/null
```

`tcp_tw_reuse` is 2: reuse for connections over the loopback interface only; 1 allows it everywhere, 0 nowhere. Each namespace has its own copy of these, and of every `net.ipv4.tcp_` setting this module changes.

## Filtering ss

`ss` takes a filter after its options. **`state`** names a state, as `ss` spells them, or a group: `connected` is every state but LISTEN and closed, `synchronized` every connected one but SYN-SENT, and `bucket` TIME-WAIT and SYN-RECV, the two the kernel keeps as small records rather than full sockets. **`exclude`** leaves one out. Addresses and ports go in an expression, in quotes because of the shell:

```console runnable
$ sudo ip netns exec client ss -tan state connected
State                   Recv-Q               Send-Q                             Local Address:Port                              Peer Address:Port
TIME-WAIT               0                    0                                     10.101.0.2:47312                               10.101.0.1:8080

$ sudo ip netns exec client ss -tan '( dport = :8080 or dport = :8000 )'
State                   Recv-Q               Send-Q                             Local Address:Port                              Peer Address:Port
TIME-WAIT               0                    0                                     10.101.0.2:47312                               10.101.0.1:8080

$ sudo ip netns exec client ss -tan dst 10.101.0.1
State                   Recv-Q               Send-Q                             Local Address:Port                              Peer Address:Port
TIME-WAIT               0                    0                                     10.101.0.2:47312                               10.101.0.1:8080
```

`sport` and `dport` are the local and the remote port, and `src` and `dst` the local and the remote address; `ge`, `le`, `gt`, `lt` and `!=` compare as well as `=`. Without `-a`, `ss -t` shows less than you might think: no listeners, and none of the `bucket` states either:

```console runnable
$ sudo ip netns exec client ss -tn
State               Recv-Q                Send-Q                               Local Address:Port                               Peer Address:Port
```

That `ss -tn` comes back empty while a TIME-WAIT connection is there is worth remembering: TIME-WAIT and SYN-RECV need `-a`, or a `state` that names them.

## A connection that never starts

A connection waits in **SYN-SENT** while the client's SYN gets no answer. Make the server's firewall throw away every SYN to port 8081, without a word. `nft` is the firewall's command, which *Firewalls* teaches: a table, a chain that sees every packet coming in, and a rule that drops TCP to port 8081:

```console runnable
$ sudo ip netns exec server nft add table inet lab

$ sudo ip netns exec server nft add chain inet lab input '{ type filter hook input priority 0; }'

$ sudo ip netns exec server nft add rule inet lab input tcp dport 8081 drop

$ sudo ip netns exec client nc -z -v -w 5 10.101.0.1 8081 2> syn.log &
[1] 209772

$ sleep 3.5; sudo ip netns exec client ss -tano state syn-sent
Recv-Q                   Send-Q                                     Local Address:Port                                      Peer Address:Port
0                        1                                             10.101.0.2:37136                                       10.101.0.1:8081                    timer:(on,411ms,3)

$ wait %1; cat syn.log
[1]+  Exit 1                     sudo ip netns exec client nc -z -v -w 5 10.101.0.1 8081 2> syn.log
nc: connect to 10.101.0.1 port 8081 (tcp) timed out: Operation now in progress
```

**`-z`** has `nc` connect and close without sending anything, **`-v`** says what happened, and **`-w 5`** gives up after five seconds. The timer `on` is the **retransmission** timer: 411 milliseconds until the SYN is sent again, and `3` resends so far. `Send-Q` 1 is the SYN, which counts like a byte, sent and not acknowledged. The kernel sends the SYN again a second after the last for the first four resends, as `tcp_syn_linear_timeouts` asks, and after that doubles the wait each time, 2, 4, 8 seconds and on. `tcp_syn_retries` sets how long it keeps trying: as long as that many resends would take with the wait doubling from one second, 127 seconds for 6, so `connect` fails after about two minutes:

```console runnable
$ sudo ip netns exec client sysctl net.ipv4.tcp_syn_retries net.ipv4.tcp_syn_linear_timeouts
net.ipv4.tcp_syn_retries = 6
net.ipv4.tcp_syn_linear_timeouts = 4
```

`nc` gave up before the kernel did. A pile of SYN-SENT on a client means the SYNs go out and nothing comes back: a host that is down, or a firewall that drops. A port that is closed answers with a reset at once, and never shows up here.

## A connection that never finishes opening

The other side of the handshake is **SYN-RECV**: the server got a SYN and sent its SYN-ACK, and waits for the client's ACK. Start a server on port 8082, and this time make the *client's* firewall drop everything that comes from that port, so that the SYN-ACK never arrives:

```console runnable
$ sudo ip netns exec server python3 hold.py 8082 > hold2.log &
[1] 209833

$ sudo ip netns exec client nft add table inet lab

$ sudo ip netns exec client nft add chain inet lab input '{ type filter hook input priority 0; }'

$ sudo ip netns exec client nft add rule inet lab input tcp sport 8082 drop

$ sleep 1; sudo ip netns exec client nc -z -w 3 10.101.0.1 8082 &
[2] 209889

$ sleep 2; sudo ip netns exec server ss -tano state syn-recv
Recv-Q                   Send-Q                                     Local Address:Port                                     Peer Address:Port
0                        0                                             10.101.0.1:8082                                       10.101.0.2:34386                    timer:(on,1.861sec,3)

$ sudo ip netns exec client ss -tano state syn-sent
Recv-Q                   Send-Q                                     Local Address:Port                                      Peer Address:Port
0                        1                                             10.101.0.2:34386                                       10.101.0.1:8082                    timer:(on,693ms,2)

$ wait %2; cat hold2.log
[2]+  Exit 1                     sudo ip netns exec client nc -z -w 3 10.101.0.1 8082
```

Each side has resent its part: the client its SYN, the server its SYN-ACK, both when its own timer ran out and again each time a resent SYN arrived, up to `tcp_synack_retries` times, 5. A SYN-RECV connection is not yet a socket a program can take: it waits in the listener's queue, and `hold.py` has accepted nothing, as its empty log says. Many SYN-RECV connections from many addresses on a server is the mark of a **SYN flood**, SYNs sent with made-up source addresses to fill that queue. When it is full, `tcp_syncookies`, on by default, has the kernel answer without keeping any record at all, and rebuild the connection from the client's ACK if one comes.

## When the other side goes silent

The last two states need a connection that is open when the packets stop. Empty the client's chain, so that the handshake works, connect, and then put the rule back:

```console runnable
$ sudo ip netns exec client nft flush chain inet lab input

$ sudo ip netns exec client nc -d 10.101.0.1 8082 &
[2] 209958

$ sleep 1; sudo ip netns exec client nft add rule inet lab input tcp sport 8082 drop
```

Now stop the client's `nc`. Its FIN goes out, and the server's acknowledgement never arrives:

```console runnable
$ sudo pkill -x nc; wait %2
[2]+  Terminated                 sudo ip netns exec client nc -d 10.101.0.1 8082

$ sleep 1; sudo ip netns exec client ss -tano state fin-wait-1
Recv-Q                   Send-Q                                     Local Address:Port                                      Peer Address:Port
0                        1                                             10.101.0.2:34396                                       10.101.0.1:8082                    timer:(on,468ms,2)

$ sudo ip netns exec server ss -tano state close-wait
Recv-Q                   Send-Q                                     Local Address:Port                                     Peer Address:Port
1                        0                                             10.101.0.1:8082                                       10.101.0.2:34396
```

**FIN-WAIT-1**: the FIN was sent, `Send-Q` 1, and is not acknowledged, so it is resent on the retransmission timer. The server did get it, and sits in CLOSE-WAIT as before. Now stop the server too:

```console runnable
$ sudo pkill -f '^python3 hold.py'; wait %1
[1]+  Terminated                 sudo ip netns exec server python3 hold.py 8082 > hold2.log

$ sleep 1; sudo ip netns exec server ss -tano state last-ack
Recv-Q                   Send-Q                                     Local Address:Port                                     Peer Address:Port
1                        1                                             10.101.0.1:8082                                       10.101.0.2:34396                    timer:(on,471ms,2)
```

**LAST-ACK**: the server sent its FIN, after the client's, and waits for an acknowledgement that the client's firewall makes sure it never gets; `Recv-Q` still holds the client's FIN, which `hold.py` never read. Both sides resend until `tcp_orphan_retries` gives up, and then forget the connection. Take the rule away, and the next resend gets through:

```console runnable
$ sudo ip netns exec client nft flush chain inet lab input

$ sleep 4; sudo ip netns exec client ss -tano dport = :8082
State                   Recv-Q               Send-Q                             Local Address:Port                              Peer Address:Port
TIME-WAIT               0                    0                                     10.101.0.2:34396                               10.101.0.1:8082                timer:(timewait,56sec,0)

$ sudo ip netns exec server ss -tano state last-ack
Recv-Q                   Send-Q                                     Local Address:Port                                      Peer Address:Port
```

The client heard the server's FIN, acknowledged it and went to TIME-WAIT; the server heard the acknowledgement and closed. Every state has now been seen. The timers `ss -o` shows are four:

| Timer | Means |
|---|---|
| `on` | retransmission: something sent is not acknowledged; the last number counts the resends |
| `keepalive` | an idle connection's next keepalive probe, which *Socket tuning* sets |
| `timewait` | a TIME-WAIT connection, or an orphan in FIN-WAIT-2, ending when it runs out |
| `persist` | a zero-window probe, sent while the receiver's buffer is full, which *Windows and flow control* makes happen |

## A server that leaks

Back to the bug. Start `hold.py` on 8080 again, and have five clients connect and hang up at once, which is all `nc -z` does:

```console runnable
$ sudo ip netns exec server python3 hold.py 8080 > hold.log &
[1] 210111

$ sleep 1; for i in 1 2 3 4 5; do sudo ip netns exec client nc -z 10.101.0.1 8080; done
Connection to 10.101.0.1 8080 port [tcp/http-alt] succeeded!
Connection to 10.101.0.1 8080 port [tcp/http-alt] succeeded!
Connection to 10.101.0.1 8080 port [tcp/http-alt] succeeded!
Connection to 10.101.0.1 8080 port [tcp/http-alt] succeeded!
Connection to 10.101.0.1 8080 port [tcp/http-alt] succeeded!

$ sudo ip netns exec server ss -Htan | awk '{print $1}' | sort | uniq -c
      5 CLOSE-WAIT
      1 LISTEN
      3 TIME-WAIT
```

**`-H`** leaves out the header line, so that what follows counts connections and not titles. Five clients that hung up, and five connections their server has not closed; the TIME-WAIT lines are `hello.py`'s, if a minute has not yet passed since them. CLOSE-WAIT is never the network's doing or the other side's: it is a program on *this* machine that has not called `close`. **`-p`** names it:

```console runnable
$ sudo ip netns exec server ss -tanp state close-wait
Recv-Q           Send-Q                     Local Address:Port                      Peer Address:Port            Process
1                0                             10.101.0.1:8080                        10.101.0.2:49270            users:(("python3",pid=210118,fd=8))
1                0                             10.101.0.1:8080                        10.101.0.2:49242            users:(("python3",pid=210118,fd=4))
1                0                             10.101.0.1:8080                        10.101.0.2:49252            users:(("python3",pid=210118,fd=5))
1                0                             10.101.0.1:8080                        10.101.0.2:49260            users:(("python3",pid=210118,fd=7))
1                0                             10.101.0.1:8080                        10.101.0.2:49258            users:(("python3",pid=210118,fd=6))

$ ps -o pid,args -p "$(pgrep -f '^python3 hold.py')"
    PID COMMAND
 210118 python3 hold.py 8080

$ sudo ls -l /proc/$(pgrep -f '^python3 hold.py')/fd | grep -c socket
6
```

`python3` is all `ss` knows of the name, and many programs are `python3`; the PID and `ps` say which. Each connection is an open file descriptor, `fd=4` to `fd=8`, beside the listener's 3, and `/proc/PID/fd` lists them. That is how a leak like this ends: the program reaches its limit of open files, 1024 by default, and every new `accept` fails with `Too many open files`.

`ss -K` asks the kernel to close sockets that match a filter, which would end these from outside. It needs a kernel built with `CONFIG_INET_DIAG_DESTROY`, and this one is not:

```console runnable
$ zcat /proc/config.gz | grep DIAG_DESTROY
# CONFIG_INET_DIAG_DESTROY is not set

$ sudo ip netns exec server ss -K -tan state close-wait; sudo ip netns exec server ss -Htan state close-wait | wc -l
Recv-Q                   Send-Q                                     Local Address:Port                                      Peer Address:Port
5
```

It says nothing, exits 0 and closes nothing. Where it works, it is still only first aid: the fix is in the program, which must close each connection once the other side has. Stopping or restarting the program closes all of them now:

```console runnable
$ sudo pkill -f '^python3 hold.py'; wait %1
[1]+  Terminated                 sudo ip netns exec server python3 hold.py 8080 > hold.log

$ sudo ip netns exec server ss -Htan state close-wait | wc -l
0
```

## ss -s and netstat

**`ss -s`** sums up. Read it with care in a namespace: the first number on its `TCP:` line counts the TCP sockets of the whole kernel, every namespace's, and `closed` is worked out from it, so a namespace whose table below says 0 can show dozens there. `timewait` is this namespace's own:

```console runnable
$ sudo ip netns exec client ss -s
Total: 0
TCP:   96 (estab 0, closed 96, orphaned 0, timewait 7)

Transport Total     IP        IPv6
RAW	  0         0         0
UDP	  0         0         0
TCP	  0         0         0
INET	  0         0         0
FRAG	  0         0         0
```

**`netstat`**, from the older net-tools package, prints the same connections, with the states in capitals and underscores, `TIME_WAIT` where `ss` says `TIME-WAIT`. It is slower on a server with many connections, and the `ss` options are mostly the same letters. The client's TIME-WAIT connections are the ones `ss -s` counted, five of them the `nc -z` clients, which closed first:

```console runnable
$ sudo ip netns exec client netstat -tan
Active Internet connections (servers and established)
Proto Recv-Q Send-Q Local Address           Foreign Address         State
tcp        0      0 10.101.0.2:47312        10.101.0.1:8080         TIME_WAIT
tcp        0      0 10.101.0.2:49242        10.101.0.1:8080         TIME_WAIT
tcp        0      0 10.101.0.2:34396        10.101.0.1:8082         TIME_WAIT
tcp        0      0 10.101.0.2:49252        10.101.0.1:8080         TIME_WAIT
tcp        0      0 10.101.0.2:49258        10.101.0.1:8080         TIME_WAIT
tcp        0      0 10.101.0.2:49270        10.101.0.1:8080         TIME_WAIT
tcp        0      0 10.101.0.2:49260        10.101.0.1:8080         TIME_WAIT
```

## Cleaning up

```console runnable
$ sudo ip -all netns delete
```

## Mistakes

- **Treating TIME-WAIT as a leak.** It is the side that closed first waiting out old segments, and it ends by itself after 60 seconds. A server that closes first has thousands, and that is normal.
- **Lowering `tcp_fin_timeout` to shorten TIME-WAIT.** It sets only how long an orphaned FIN-WAIT-2 waits; TIME-WAIT is 60 seconds whatever it says.
- **Looking at the network for CLOSE-WAIT.** The other side has closed and this side's program has not. The fix is in the program; restarting it only empties the pile.
- **Reading SYN-SENT as a busy server.** Nothing answered at all: a host that is down or a firewall that drops. A closed port answers with a reset at once.
- **Using `ss -tn` to look for TIME-WAIT or SYN-RECV.** Without `-a`, `ss -t` hides them and the listeners; add `-a`, or name the state.
- **Running `ss -p` without `sudo`.** The `Process` column stays empty for other users' sockets.

## Check yourself

```quiz
id: cs-closewait
question: "A server shows 300 connections in CLOSE-WAIT on its port 8080, and more every hour. Where is the fault?"
options:
  - "The network loses the clients' last ACKs"
  - "The clients never close their side"
  - text: "The program on port 8080 does not close connections after the clients have closed theirs"
    correct: true
  - "The server's TIME-WAIT lasts too long; lower `tcp_fin_timeout`"
explain: "CLOSE-WAIT means the other side's FIN arrived and was acknowledged, so the network and the clients did their part. Only the local program can end it, by calling `close`; no timer does."
```

```quiz
id: cs-timewait-side
question: "An HTTP/1.0 server sends each answer and closes the connection; the client reads to the end and closes too. Where do the TIME-WAIT connections pile up?"
options:
  - "On the client, because it opened the connection"
  - text: "On the server, because it closed first"
    correct: true
  - "On both, one each per connection"
  - "Nowhere: TIME-WAIT only follows a connection that failed"
explain: "TIME-WAIT is for whichever side sends the first FIN, whoever opened the connection. The client, closing second, goes through CLOSE-WAIT and LAST-ACK and keeps nothing."
```

```quiz
id: cs-fin-timeout
question: "What does `net.ipv4.tcp_fin_timeout` set?"
options:
  - "How long a connection stays in TIME-WAIT"
  - "How long a program may stay in CLOSE-WAIT before the kernel closes its socket"
  - "How long a FIN is resent before the connection is given up"
  - text: "How long an orphaned connection waits in FIN-WAIT-2 for the other side's FIN"
    correct: true
explain: "It applies to a connection whose program has already closed it and gone. TIME-WAIT is fixed at 60 seconds, and nothing ends a CLOSE-WAIT but the program that holds it."
```

```quiz
id: cs-synsent
question: "On a client, `ss -tano state syn-sent` shows a connection to `10.0.5.9:5432` with `timer:(on,7.4sec,3)`. What is happening?"
options:
  - text: "No SYN-ACK has come back: the SYN has been resent three times, and will be again in 7.4 seconds"
    correct: true
  - "The server refused the connection, and the client tries three more times"
  - "The connection is open and has lost three segments"
  - "The server's listen queue is full, and it answers every three seconds"
explain: "SYN-SENT lasts only until a SYN-ACK or a reset arrives. A closed port answers with a reset at once, so the connection would not be here: a down host or a dropping firewall is."
```

```quiz
id: cs-synrecv
question: "A server has 120 connections in SYN-RECV on port 443, each from a different address, and none of them ever becomes ESTAB. What is the likely cause?"
options:
  - "The program on port 443 is too slow to accept them"
  - "The server's own firewall drops the clients' SYNs"
  - text: "SYNs with made-up source addresses: the SYN-ACKs go to hosts that never sent anything"
    correct: true
  - "The clients are in TIME-WAIT from an earlier connection"
explain: "SYN-RECV waits for the handshake's last ACK. A program slow to accept leaves connections ESTAB in the queue, not SYN-RECV, and SYNs that are dropped never make a SYN-RECV at all. It is a SYN flood, and `tcp_syncookies` keeps the server answering real clients through it."
```

```quiz
id: cs-recvq
question: "`ss -tan` shows `CLOSE-WAIT 1 0 10.1.0.1:8080 10.1.0.7:51200`. What is the 1 in `Recv-Q`?"
options:
  - "One byte of data the client sent before closing"
  - text: "The client's FIN, which takes a sequence number, and which the program has not read"
    correct: true
  - "The one retransmission the server has made"
  - "The number of connections waiting in the listener's queue"
explain: "A FIN is counted like a byte. A program that reads to the end of the stream consumes it, and its `recv` returns nothing, which is its signal to close; a 1 here means it has not even read that far."
```

```quiz
id: cs-lastack
question: "Which side of a connection goes through LAST-ACK?"
options:
  - "The side that sent the first FIN"
  - "The side that opened the connection"
  - text: "The side that closed second, while it waits for the acknowledgement of its own FIN"
    correct: true
  - "Either side, while it waits out the 60 seconds after closing"
explain: "The side that closes second goes ESTAB, CLOSE-WAIT, LAST-ACK, closed. The first to close goes FIN-WAIT-1, FIN-WAIT-2, TIME-WAIT."
```

```command
id: cs-cw-cmd
question: "List the TCP connections in CLOSE-WAIT, with addresses and ports as numbers and the program holding each one."
accept:
  - "ss -tnp state close-wait"
  - "sudo ss -tnp state close-wait"
  - "ss -tanp state close-wait"
pattern: '^(sudo )?ss -(?=[tanp]*t)(?=[tanp]*n)(?=[tanp]*p)[tanp]{3,4} state close-wait$'
explain: "`state close-wait` picks the state, `-p` names the process, and `-n` keeps the numbers. With `sudo`, sockets of other users get their program too."
```

```command
id: cs-tw-count
question: "Print how many TCP connections are in TIME-WAIT, as one number."
accept:
  - "ss -Htn state time-wait | wc -l"
  - "ss -Htan state time-wait | wc -l"
pattern: '^(sudo )?ss -(?=[Htan]*H)(?=[Htan]*t)[Htan]{2,4} state time-wait \| wc -l$'
explain: "`-H` drops the header, so `wc -l` counts connections alone. Naming the state shows TIME-WAIT even without `-a`."
```

## Practice

```task
id: cs-leak
title: The leak
goal: |
  The namespace `lk` runs two Python servers, on ports 8080 and 8081, and clients in `lc` use both. One of them never closes a connection, and its CLOSE-WAIT connections keep piling up. Write the port of the server that leaks to `~/lab/tcp-and-traffic/states/leak.txt`, then stop that server, and only that one: the other must keep running.
setup: |
  mkdir -p /home/learner/lab/tcp-and-traffic/states; rm -f /home/learner/lab/tcp-and-traffic/states/leak.txt
  for n in lk lc; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in lk lc; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n lc link add eth0 type veth peer name eth0 netns lk
  sudo ip -n lk addr add 10.103.0.1/24 dev eth0; sudo ip -n lc addr add 10.103.0.2/24 dev eth0
  sudo ip -n lk link set eth0 up; sudo ip -n lc link set eth0 up
  mkdir -p /home/learner/lab/tcp-and-traffic/servers
  printf '%s\n' 'import socket' 's = socket.create_server(("0.0.0.0", 8080))' 'conns = []' 'while True:' '    c, a = s.accept()' '    conns.append(c)' > /home/learner/lab/tcp-and-traffic/servers/orders.py
  printf '%s\n' 'import socket' 's = socket.create_server(("0.0.0.0", 8081))' 'while True:' '    c, a = s.accept()' '    c.recv(1024)' '    c.close()' > /home/learner/lab/tcp-and-traffic/servers/stock.py
  sudo setsid -f ip netns exec lk python3 /home/learner/lab/tcp-and-traffic/servers/orders.py < /dev/null > /dev/null 2>&1
  sudo setsid -f ip netns exec lk python3 /home/learner/lab/tcp-and-traffic/servers/stock.py < /dev/null > /dev/null 2>&1
  i=0; until [ "$(sudo ip netns exec lk ss -Htln | wc -l)" -ge 2 ]; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
  for i in 1 2 3 4 5 6; do sudo ip netns exec lc nc -z 10.103.0.1 8080; sudo ip netns exec lc nc -z 10.103.0.1 8081; done
hints:
  - '`sudo ip netns exec lk ss -tanp state close-wait` lists the connections a program has not closed, with the program.'
  - 'Both are `python3`: `ps -o pid,args -p PID` says which file each PID runs.'
  - '`sudo kill PID` stops it.'
checks:
  - name: leak.txt names the port that leaks
    run: |
      cat /home/learner/lab/tcp-and-traffic/states/leak.txt 2>/dev/null || echo "no leak.txt"
    expect: "8080"
  - name: the CLOSE-WAIT pile is gone, and 8081 still answers
    run: |
      i=0; until [ "$(sudo ip netns exec lk ss -Htan state close-wait | wc -l)" = 0 ]; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
      n=$(sudo ip netns exec lk ss -Htan state close-wait | wc -l)
      sudo ip netns exec lc nc -z -w 2 10.103.0.1 8081 && a=answers || a="does not answer"
      echo "close-wait: $n, 8081 $a"
    expect: "close-wait: 0, 8081 answers"
solution: |
  echo 8080 > ~/lab/tcp-and-traffic/states/leak.txt
  sudo kill $(sudo ip netns exec lk ss -Htanp state close-wait | grep -o 'pid=[0-9]*' | sort -u | cut -d= -f2)
```

```task
id: cs-orphans
title: Shorter goodbyes
goal: |
  The proxy in the namespace `px` hands connections back and forth with a server that is slow to close its side, and its orphaned FIN-WAIT-2 connections each linger a full minute. Make orphaned connections in `px` wait at most 20 seconds for the other side's FIN, without changing any other namespace.
setup: |
  for n in px pb; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in px pb; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n px link add eth0 type veth peer name eth0 netns pb
  sudo ip -n pb addr add 10.104.0.1/24 dev eth0; sudo ip -n px addr add 10.104.0.2/24 dev eth0
  sudo ip -n pb link set eth0 up; sudo ip -n px link set eth0 up
  sudo setsid -f ip netns exec pb python3 -c 'import socket; s = socket.create_server(("0.0.0.0", 9000)); h = [s.accept()[0] for _ in iter(int, 1)]' < /dev/null > /dev/null 2>&1
hints:
  - 'An orphan waits in FIN-WAIT-2 for `net.ipv4.tcp_fin_timeout` seconds.'
  - 'Each namespace has its own copy: set it with `sudo ip netns exec px sysctl -w`.'
  - '`sudo ip netns exec px sysctl -w net.ipv4.tcp_fin_timeout=20`.'
checks:
  - name: tcp_fin_timeout in px is 20 seconds or less
    run: |
      v=$(sudo ip netns exec px sysctl -n net.ipv4.tcp_fin_timeout 2>&1)
      [ "$v" -gt 0 ] 2>/dev/null && [ "$v" -le 20 ] && echo "20 seconds or less" || echo "tcp_fin_timeout is $v"
    expect: 20 seconds or less
  - name: a new orphan in px waits 20 seconds or less
    run: |
      p=$(sudo ip netns exec px python3 -c 'import socket; c = socket.create_connection(("10.104.0.1", 9000), timeout=3); print(c.getsockname()[1]); c.close()' 2>/dev/null)
      [ -n "$p" ] || { echo "no connection to 10.104.0.1:9000"; exit 0; }
      t=$(sudo ip netns exec px ss -Htano state fin-wait-2 "( sport = :$p )" | grep -o 'timewait,[0-9]*' | cut -d, -f2)
      [ -n "$t" ] && [ "$t" -le 20 ] && echo "waits 20 seconds or less" || echo "waits ${t:-?} seconds"
    expect: waits 20 seconds or less
  - name: the other namespace keeps its own setting
    run: |
      echo "pb: $(sudo ip netns exec pb sysctl -n net.ipv4.tcp_fin_timeout), px changed: $([ "$(sudo ip netns exec px sysctl -n net.ipv4.tcp_fin_timeout)" != 60 ] && echo yes || echo no)"
    expect: "pb: 60, px changed: yes"
solution: |
  sudo ip netns exec px sysctl -w net.ipv4.tcp_fin_timeout=20
```

```task
id: cs-half-open
title: The client that never finishes
goal: |
  Three clients, `10.105.0.11`, `10.105.0.12` and `10.105.0.13`, connect to port 443 of the server in the namespace `hs`. One of them never completes a handshake: the server answers its every SYN, and never hears back. Find it from the server's side, and write its address to `~/lab/tcp-and-traffic/states/half.txt`.
setup: |
  mkdir -p /home/learner/lab/tcp-and-traffic/states; rm -f /home/learner/lab/tcp-and-traffic/states/half.txt
  for n in hs h1 h2 h3; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in hs h1 h2 h3; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n hs link add br0 type bridge; sudo ip -n hs addr add 10.105.0.1/24 dev br0; sudo ip -n hs link set br0 up
  for i in 1 2 3; do sudo ip -n h$i link add eth0 type veth peer name p$i netns hs; sudo ip -n hs link set p$i master br0 up; sudo ip -n h$i addr add 10.105.0.1$i/24 dev eth0; sudo ip -n h$i link set eth0 up; done
  sudo setsid -f ip netns exec hs python3 -c 'import socket; s = socket.create_server(("0.0.0.0", 443)); h = [s.accept()[0] for _ in iter(int, 1)]' < /dev/null > /dev/null 2>&1
  i=0; until sudo ip netns exec hs ss -Htln 'sport = :443' | grep -q LISTEN; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
  sudo ip netns exec h2 nft add table inet lab; sudo ip netns exec h2 nft add chain inet lab input '{ type filter hook input priority 0; }'; sudo ip netns exec h2 nft add rule inet lab input tcp sport 443 drop
  for i in 1 3; do sudo setsid -f ip netns exec h$i nc -d 10.105.0.1 443 < /dev/null > /dev/null 2>&1; done
  sudo setsid -f ip netns exec h2 timeout 3600 sh -c 'while :; do nc -z -w 2 10.105.0.1 443; done' < /dev/null > /dev/null 2>&1
  i=0; until sudo ip netns exec hs ss -Htan state syn-recv | grep -q .; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
hints:
  - 'A server that sent its SYN-ACK and waits for the last ACK has the connection in `SYN-RECV`.'
  - '`sudo ip netns exec hs ss -tan state syn-recv` lists them, with the peer''s address.'
  - 'The address is the peer''s, before the port: `ss -Htan state syn-recv | awk ''{print $4}''`.'
checks:
  - name: half.txt has the client that never answers
    run: |
      cat /home/learner/lab/tcp-and-traffic/states/half.txt 2>/dev/null || echo "no half.txt"
    expect: "10.105.0.12"
solution: |
  sudo ip netns exec hs ss -Htan state syn-recv | awk '{print $4}' | cut -d: -f1 | sort -u > ~/lab/tcp-and-traffic/states/half.txt
```
