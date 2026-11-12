---
id: windows-and-flow-control
title: "Windows and flow control"
summary: "Read what a handshake agrees on, the MSS, window scaling, SACK and timestamps, and see where the window scale comes from in `tcp_rmem`. Stop a reader and watch the window fill and fall to zero, the sender probe it, and the transfer start again when the reader does. Read `ss -i` and `ss -m`, and measure what a link with a long round trip loses when window scaling is off."
minutes: 45
objectives:
  - Read the options in a SYN and a SYN-ACK, and say what the MSS, the window scale, SACK and timestamps are for
  - Say how the receive window is computed from the scaled field, and where Linux takes the window scale from
  - Watch a slow reader close the window, read the zero window and the sender's persist timer, and see the window reopen
  - Read a connection's window, buffers and limits with `ss -tni` and `ss -tnm`
  - Explain the bandwidth-delay product, and measure why a link with a long round trip needs window scaling
sources:
  - title: "RFC 9293: Transmission Control Protocol, flow control and the window"
    url: https://www.rfc-editor.org/rfc/rfc9293.html
  - title: "RFC 7323: TCP Extensions for High Performance"
    url: https://www.rfc-editor.org/rfc/rfc7323.html
  - title: "RFC 2018: TCP Selective Acknowledgment Options"
    url: https://www.rfc-editor.org/rfc/rfc2018.html
  - title: "ss(8)"
    url: https://man7.org/linux/man-pages/man8/ss.8.html
  - title: "tcp(7)"
    url: https://man7.org/linux/man-pages/man7/tcp.7.html
resources:
  - title: "iperf3"
    url: https://software.es.net/iperf/
    kind: reference
    note: "The throughput tool this module measures with, and its options."
  - title: "Linux kernel: IP sysctl"
    url: https://docs.kernel.org/networking/ip-sysctl.html
    kind: reference
    note: "`tcp_rmem`, `tcp_wmem`, `tcp_window_scaling` and `tcp_moderate_rcvbuf`, which autotunes the receive buffer."
---

## How much may be in flight

A TCP receiver keeps what has arrived in a buffer until its program reads it. In every segment it sends, it says how much more that buffer has room for: the **receive window**. The sender may have that many bytes sent and not yet acknowledged, and no more. So a receiver that reads slowly slows the sender down to its own pace, and one that stops reading stops the sender: TCP's **flow control**. How fast the network itself can carry the data is a different limit, congestion control's.

## What the handshake agrees on

Make a `sender` and a `receiver`, with the usual fixed MAC addresses and no IPv6, and let ARP find the receiver now so that it stays out of the captures:

```console runnable
$ mkdir -p ~/lab/tcp-and-traffic/windows; cd ~/lab/tcp-and-traffic/windows

$ for n in sender receiver; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done

$ sudo ip -n sender link add eth0 address 02:00:00:00:32:02 type veth peer name eth0 address 02:00:00:00:32:01 netns receiver

$ sudo ip -n receiver addr add 10.102.0.1/24 dev eth0; sudo ip -n sender addr add 10.102.0.2/24 dev eth0

$ sudo ip -n receiver link set eth0 up; sudo ip -n sender link set eth0 up; sudo ip netns exec sender ping -c 1 -q 10.102.0.1 > /dev/null
```

Capture one short connection: a listener in `receiver`, and `nc -z` from `sender`, which connects and closes at once:

```console runnable
$ sudo ip netns exec receiver tcpdump -i eth0 --immediate-mode -U -w hs.pcap tcp 2> /dev/null &
[1] 221985

$ sudo ip netns exec receiver nc -d -l 10.102.0.1 9000 &
[2] 221998

$ sleep 1; sudo ip netns exec sender nc -z 10.102.0.1 9000; sleep 1
Connection to 10.102.0.1 9000 port [tcp/*] succeeded!
[2]+  Done                       sudo ip netns exec receiver nc -d -l 10.102.0.1 9000

$ sudo pkill -x tcpdump; wait %1
[1]+  Done                       sudo ip netns exec receiver tcpdump -i eth0 --immediate-mode -U -w hs.pcap tcp 2> /dev/null

$ tcpdump -r hs.pcap -nn -c 3 2> /dev/null
00:22:36.036777 IP 10.102.0.2.58066 > 10.102.0.1.9000: Flags [S], seq 2520857323, win 64240, options [mss 1460,sackOK,TS val 23356524 ecr 0,nop,wscale 7], length 0
00:22:36.036805 IP 10.102.0.1.9000 > 10.102.0.2.58066: Flags [S.], seq 507526271, ack 2520857324, win 65160, options [mss 1460,sackOK,TS val 3569778957 ecr 23356524,nop,wscale 7], length 0
00:22:36.036822 IP 10.102.0.2.58066 > 10.102.0.1.9000: Flags [.], ack 1, win 502, options [nop,nop,TS val 23356524 ecr 3569778957], length 0
```

The SYN and the SYN-ACK each carry **options**, and an option that only one side offers is not used. These four are on almost every connection:

| Option | Says | Used for |
|---|---|---|
| `mss 1460` | the largest segment this side will take | the MTU, 1500, less 20 bytes of IP header and 20 of TCP |
| `wscale 7` | multiply my window by 2⁷, 128, from now on | windows larger than the field's 16 bits can hold |
| `sackOK` | I understand selective acknowledgements | saying which blocks arrived after a gap, so that only the gap is resent |
| `TS val ... ecr ...` | timestamps, my clock and the last one I saw from you | measuring the round trip on every segment, and telling an old sequence number from a new one |

`nop` is padding, one byte, so that the options line up on four-byte words. After the handshake only the timestamps remain in each segment; the others were agreed once.

## The scaled window

The window field has 16 bits, so it cannot say more than 65535 bytes. The SYN's `win 64240` is a plain number, since scaling starts only after the handshake; from the third segment on, `win 502` is in units of 128, as `wscale 7` said: 64256 bytes. tcpdump prints the field as it is, so the multiplying is yours to do.

Linux picks its window scale from the largest receive buffer it may ever need. That limit is the third number of **`tcp_rmem`**: the smallest, the starting and the largest receive buffer of a TCP socket, in bytes. Each namespace has its own:

```console runnable
$ sudo ip netns exec receiver sysctl net.ipv4.tcp_rmem net.ipv4.tcp_wmem net.ipv4.tcp_window_scaling
net.ipv4.tcp_rmem = 4096	131072	6291456
net.ipv4.tcp_wmem = 4096	16384	4194304
net.ipv4.tcp_window_scaling = 1
```

The scale is the smallest shift that makes 6291456 fit in 16 bits: 6291456 ÷ 2⁷ is 49152. Make the receiver's largest buffer 1 MB, and watch what it offers in its next SYN-ACK. **`ss -i`** shows what each connection agreed, as `wscale:` the other side's scale, then its own:

```console runnable
$ sudo ip netns exec receiver sysctl -w net.ipv4.tcp_rmem='4096 131072 1048576'
net.ipv4.tcp_rmem = 4096 131072 1048576

$ sudo ip netns exec receiver nc -d -l 10.102.0.1 9000 &
[1] 222081

$ sleep 1; sudo ip netns exec sender nc -d 10.102.0.1 9000 &
[2] 222097

$ sleep 1; sudo ip netns exec sender ss -tni dst 10.102.0.1 | grep -o 'wscale:[0-9,]*'
wscale:5,7

$ sudo pkill -x nc; wait
[1]-  Terminated                 sudo ip netns exec receiver nc -d -l 10.102.0.1 9000

$ sudo ip netns exec receiver sysctl -q -w net.ipv4.tcp_rmem='4096 131072 6291456'
```

The receiver now offers `wscale 5`: 1048576 ÷ 2⁵ is 32768, and 2⁴ would leave 65536, one too many. The scale is fixed for the life of the connection, which is why it is chosen from the largest buffer and not the starting one: the buffer grows while the connection runs, as the next section shows, and the window must be able to grow with it.

## A reader that stops

Write a receiver that accepts one connection and then reads nothing until a file named `go` appears, and then reads everything and says how much:

```sh runnable
cat > reader.py <<'EOF'
import os, socket, time

server = socket.create_server(("0.0.0.0", 9000))
conn, peer = server.accept()
print("connected", peer, flush=True)
while not os.path.exists("go"):
    time.sleep(0.2)
total = 0
while True:
    data = conn.recv(65536)
    if not data:
        break
    total += len(data)
print("read", total, "bytes", flush=True)
EOF
```

Start it with a capture, and send it 8 MB of zeros from `sender`. **`-N`** has `nc` close its side when its input ends:

```console runnable
$ rm -f go; sudo ip netns exec receiver tcpdump -i eth0 --immediate-mode -U -w flow.pcap tcp 2> /dev/null &
[1] 222175

$ sudo ip netns exec receiver python3 reader.py > reader.log &
[2] 222189

$ sleep 1; head -c 8M /dev/zero | sudo ip netns exec sender nc -N 10.102.0.1 9000 &
[3] 222206

$ sleep 3; sudo ip netns exec receiver ss -tnmo sport = :9000; sudo ip netns exec sender ss -tnmo dport = :9000
State               Recv-Q               Send-Q                               Local Address:Port                               Peer Address:Port
ESTAB               125120               0                                       10.102.0.1:9000                                 10.102.0.2:45260
	 skmem:(r126912,rb131072,t0,tb46080,f4160,w0,o0,bl0,d4)
State               Recv-Q               Send-Q                               Local Address:Port                                Peer Address:Port
ESTAB               0                    202560                                  10.102.0.2:45260                                 10.102.0.1:9000                timer:(persist,167ms,0)
	 skmem:(r0,rb131072,t0,tb294912,f1856,w207040,o0,bl0,d0)
```

The receiver's **`Recv-Q`** holds what arrived and was not read, and its buffer is full; **`ss -m`** shows the buffer's memory as `skmem`, where **`r`** is what is in it and **`rb`** what it may hold. With nothing read, nothing grew: `rb` is still `tcp_rmem`'s starting 131072. The sender's **`Send-Q`** holds what its program wrote and the other side has not acknowledged, its own buffer, `tb`, grown towards `tcp_wmem`'s 4 MB. And its timer is **`persist`**: the receiver has said its window is zero, and the sender is probing it.

**`ss -i`** says how long that has gone on:

```console runnable
$ sudo ip netns exec sender ss -tni dport = :9000 | grep -o 'snd_wnd:[0-9]*\|rwnd_limited:[^ ]*'
rwnd_limited:3215ms(98.7%)
```

**`rwnd_limited`** is how long the sender has been held back by the receiver's window, here nearly all the time the connection has been open. **`snd_wnd`**, the window the receiver last offered, is not there at all: `ss` leaves a field out when it is 0, and that is what the window is. The capture shows the moment it ran out, and every probe since, answered with another zero. **`-S`** prints sequence numbers as they are, and `cut` ends each line at its window:

```console runnable
$ tcpdump -r flow.pcap -nn -S 'src 10.102.0.1 and tcp[14:2] = 0' 2> /dev/null | head -n 3 | cut -d, -f1-3
00:22:46.781366 IP 10.102.0.1.9000 > 10.102.0.2.45260: Flags [.], ack 2852194736, win 0
00:22:46.999348 IP 10.102.0.1.9000 > 10.102.0.2.45260: Flags [.], ack 2852194736, win 0
00:22:48.311543 IP 10.102.0.1.9000 > 10.102.0.2.45260: Flags [.], ack 2852194736, win 0
```

`tcp[14:2]` is the window field, two bytes at offset 14 of the TCP header, so this filter keeps the segments that said "stop", each acknowledging the same byte, since nothing new got in. The sender probes at its retransmission timeout, and waits longer after each probe, up to two minutes, and the connection never times out while the receiver answers: a stalled reader can hold a sender for ever. Now let the reader read:

```console runnable
$ touch go; wait %3 %2; cat reader.log
[3]+  Done                       head -c 8M /dev/zero | sudo ip netns exec sender nc -N 10.102.0.1 9000
[2]+  Done                       sudo ip netns exec receiver python3 reader.py > reader.log
connected ('10.102.0.2', 45260)
read 8388608 bytes

$ sudo pkill -x tcpdump; wait %1; tcpdump -r flow.pcap -nn 'src 10.102.0.1 and tcp[14:2] = 0' 2> /dev/null | wc -l
[1]+  Done                       sudo ip netns exec receiver tcpdump -i eth0 --immediate-mode -U -w flow.pcap tcp 2> /dev/null
4
```

The first read freed the buffer, the receiver sent a **window update**, a segment with a window again, and the rest of the 8 MB followed at once. Reading also lets Linux grow the receive buffer, which a reader that keeps up needs: **`tcp_moderate_rcvbuf`**, on by default, measures how much the program reads in each round trip and raises `rb` towards `tcp_rmem`'s largest, so that the window stays ahead of the sender.

## The bandwidth-delay product

A sender can have one window in flight, and then waits a round trip for the acknowledgements. So one connection's speed can never be more than its window divided by its round trip. To fill a link, the window must be at least the link's speed times its round trip, the **bandwidth-delay product**: 100 Mbit/s with 100 ms is 1.25 MB. Without window scaling, the window cannot pass 65535 bytes.

Give the link 100 ms of round trip with **`tc netem`**, which *Loss and retransmission* explains: 50 ms of delay each way, with room for 10000 packets in the delay queue:

```console runnable
$ for n in sender receiver; do sudo tc -n $n qdisc add dev eth0 root netem delay 50ms limit 10000; done

$ sudo ip netns exec sender ping -c 2 10.102.0.1 | tail -n 1
rtt min/avg/max/mdev = 101.132/103.632/106.133/2.500 ms
```

**iperf3** measures throughput: **`-s`** runs the server, **`-1`** for one test only, and **`-c`** the client, for **`-t`** seconds, with **`-f m`** reporting in Mbit/s:

```console runnable
$ sudo ip netns exec receiver iperf3 -s -1 > iperf.log &
[1] 222331

$ sleep 1; sudo ip netns exec sender iperf3 -c 10.102.0.1 -t 5 -f m | grep -E 'sender|receiver'
[  5]   0.00-5.00   sec  99.4 MBytes   167 Mbits/sec    0            sender
[  5]   0.00-5.10   sec  98.1 MBytes   161 Mbits/sec                  receiver
```

Now turn window scaling off on the sender. It is offered in the SYN, so with it off neither side scales, and the window stays under 64 KB:

```console runnable
$ sudo ip netns exec sender sysctl -w net.ipv4.tcp_window_scaling=0
net.ipv4.tcp_window_scaling = 0
[1]+  Done                       sudo ip netns exec receiver iperf3 -s -1 > iperf.log

$ sudo ip netns exec receiver iperf3 -s -1 > iperf.log &
[1] 222388

$ sleep 1; sudo ip netns exec sender iperf3 -c 10.102.0.1 -t 5 -f m | grep -E 'sender|receiver'
[  5]   0.00-5.00   sec  3.38 MBytes  5.66 Mbits/sec    0            sender
[  5]   0.00-5.11   sec  2.88 MBytes  4.72 Mbits/sec                  receiver
```

65535 bytes per 100 ms is 5.2 Mbit/s, on a link that just carried many times as much. That is the ceiling of a connection without window scaling, whatever the link: it is why window scaling exists, and why a firewall or an old device that strips the option from SYNs makes long-distance transfers crawl while everything nearby is fine.

## Cleaning up

```console runnable
$ sudo ip -all netns delete
[1]+  Done                       sudo ip netns exec receiver iperf3 -s -1 > iperf.log
```

## Mistakes

- **Reading tcpdump's `win` as bytes.** After the handshake it is scaled: multiply by 2 to the power of the `wscale` the *sender of that segment* offered.
- **Expecting a new `tcp_rmem` to change open connections' scale.** The scale is agreed in the handshake, once; a new largest buffer applies to connections made after it.
- **Blaming the network for a zero window.** The receiver's program is not reading. The network delivered everything the window allowed.
- **Waiting for a stalled reader to time out.** Zero-window probes are answered, so the connection lives for ever; only the program, or a timeout of its own, ends it.
- **Tuning the sender's buffer for a receiver-side limit.** `rwnd_limited` in `ss -i` says it is the receiver's window that holds the sender back; a larger `tcp_wmem` changes nothing then.
- **Measuring a long link over a short one.** A transfer that is fast in the lab and slow across an ocean is often a window too small for the longer round trip.

## Check yourself

```quiz
id: wf-scaled
question: "A segment from `10.1.0.5`, after the handshake, says `win 1024`. In its SYN, `10.1.0.5` offered `wscale 9`. How many bytes is the window?"
options:
  - "1024"
  - "9216"
  - text: "524288"
    correct: true
  - "1024 times the other side's scale"
explain: "Each side's window is scaled by the shift that side offered: 1024 × 2⁹ is 524288. The other side's `wscale` applies to the windows the other side sends."
```

```quiz
id: wf-mss
question: "A SYN on an Ethernet link with MTU 1500 carries `mss 1460`. Where does 1460 come from?"
options:
  - "It is a fixed TCP default"
  - text: "1500 less 20 bytes of IPv4 header and 20 of TCP header"
    correct: true
  - "1500 less 40 bytes of TCP options"
  - "The receive window divided by 44"
explain: "The MSS is the largest payload this side will take in one segment, so a whole segment fits in one IP packet on its link. TCP options, such as timestamps, then take some of it, which is why segments with timestamps carry 1448 bytes."
```

```quiz
id: wf-zero
question: "During a transfer, `ss -tnmo` on the sender shows `Send-Q 2097152` and `timer:(persist,3.2sec,0)`; on the receiver, `Recv-Q` equals its `rb`. What is happening?"
options:
  - "The network is losing segments, and the sender is resending them"
  - "The sender's buffer is too small for the link"
  - "The connection is closing, and the sender waits for the last ACK"
  - text: "The receiver's program is not reading: its buffer is full, its window is zero, and the sender is probing it"
    correct: true
explain: "`persist` is the zero-window probe timer. Loss would show the `on` retransmission timer and a `retrans` count; here everything sent arrived, and waits in the receiver's buffer for its program."
```

```quiz
id: wf-bdp
question: "A link carries 1 Gbit/s with a 40 ms round trip. What is the smallest window that lets one connection fill it?"
options:
  - "64 KB, the window field's limit"
  - text: "5 MB: 1 Gbit/s × 0.04 s"
    correct: true
  - "40 KB: one KB per millisecond"
  - "It depends only on the MSS"
explain: "The bandwidth-delay product is 10⁹ bits/s × 0.04 s = 40 Mbit, 5 MB. With a smaller window the sender waits for acknowledgements part of every round trip."
```

```quiz
id: wf-scale-where
question: "Where does Linux take the window scale it offers in a SYN from?"
options:
  - "From the link's MTU"
  - "From the other side's SYN"
  - text: "From the largest receive buffer a socket may grow to, `tcp_rmem`'s third number or `rmem_max`"
    correct: true
  - "From the buffer the socket starts with, `tcp_rmem`'s second number"
explain: "The scale is fixed at the handshake and the buffer grows later, so it must fit the largest buffer: the smallest shift that brings it under 65536."
```

```quiz
id: wf-noscale
question: "Window scaling is off on one side of a connection with a 200 ms round trip. About how fast can it go, however fast the link?"
options:
  - text: "About 2.6 Mbit/s: 64 KB per 200 ms"
    correct: true
  - "The link's speed, once slow start is over"
  - "Half the link's speed"
  - "About 26 Mbit/s: 64 KB per 20 ms"
explain: "Scaling needs both sides to offer it. Without it the window is at most 65535 bytes, and one window per round trip is 65535 × 8 ÷ 0.2 bits per second."
```

```command
id: wf-rmem-cmd
question: "Show the receive and send buffer limits of TCP sockets, `tcp_rmem` and `tcp_wmem`, with one command."
accept:
  - "sysctl net.ipv4.tcp_rmem net.ipv4.tcp_wmem"
pattern: '^(sudo )?sysctl (net\.ipv4\.tcp_rmem net\.ipv4\.tcp_wmem|net\.ipv4\.tcp_wmem net\.ipv4\.tcp_rmem)$'
explain: "Each prints three numbers: the smallest buffer, the one a socket starts with, and the largest it may grow to."
```

```command
id: wf-ssm-cmd
question: "Show the TCP connections, with numbers for addresses and ports, with each one's socket memory, the `skmem` line."
accept:
  - "ss -tnm"
pattern: '^(sudo )?ss -(?=[tnma]*t)(?=[tnma]*n)(?=[tnma]*m)[tnma]{3,4}$'
explain: "`-m` adds `skmem`: `r` and `rb` are what the receive buffer holds and may hold, `t` and `tb` the same for sending."
```

## Practice

```task
id: wf-scaling
title: The slow line
goal: |
  Transfers from the namespace `ws` to the server `wr`, `10.106.0.1`, cross a link with a 100 ms round trip, and none of them goes faster than about 5 Mbit/s, though the link carries hundreds. Something on `ws` keeps TCP's window under 64 KB. Find it and fix it, so that new connections from `ws` to `wr` use window scaling.
setup: |
  for n in ws wr; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in ws wr; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n ws link add eth0 type veth peer name eth0 netns wr
  sudo ip -n wr addr add 10.106.0.1/24 dev eth0; sudo ip -n ws addr add 10.106.0.2/24 dev eth0
  sudo ip -n wr link set eth0 up; sudo ip -n ws link set eth0 up
  for n in ws wr; do sudo tc -n $n qdisc add dev eth0 root netem delay 50ms limit 10000; done
  sudo ip netns exec ws sysctl -q -w net.ipv4.tcp_window_scaling=0
  sudo setsid -f ip netns exec wr python3 -c 'import socket; s = socket.create_server(("0.0.0.0", 9000)); h = [s.accept()[0] for _ in iter(int, 1)]' < /dev/null > /dev/null 2>&1
hints:
  - 'The window field holds 65535 at most; larger windows need the `wscale` option in the handshake.'
  - '`sudo ip netns exec ws sysctl net.ipv4.tcp_window_scaling` says whether `ws` offers it.'
  - '`sudo ip netns exec ws sysctl -w net.ipv4.tcp_window_scaling=1`.'
checks:
  - name: ws offers window scaling
    run: |
      sudo ip netns exec ws sysctl -n net.ipv4.tcp_window_scaling 2>&1
    expect: "1"
  - name: a new connection from ws to wr is scaled
    run: |
      sudo ip netns pids ws | xargs -r sudo kill -9
      i=0; while sudo ip netns exec ws ss -Htn state established dst 10.106.0.1 | grep -q .; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
      sudo setsid -f ip netns exec ws timeout 5 python3 -c 'import socket, time; c = socket.create_connection(("10.106.0.1", 9000), timeout=3); time.sleep(4)' < /dev/null > /dev/null 2>&1
      i=0; until sudo ip netns exec ws ss -Htn state established dst 10.106.0.1 | grep -q .; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
      sudo ip netns exec ws ss -tni state established dst 10.106.0.1 | grep -q 'wscale:' && echo "scaled" || echo "not scaled"
    expect: scaled
solution: |
  sudo ip netns exec ws sysctl -w net.ipv4.tcp_window_scaling=1
```

```task
id: wf-bigger
title: Room for a long fat pipe
goal: |
  The namespace `wb` receives backups over a 10 Gbit/s link with a long round trip, and needs TCP receive buffers that may grow to 16 MB, 16777216 bytes. Keep its smallest and starting receive buffers as they are, 4096 and 131072, and raise the largest to 16 MB, in `wb` only.
setup: |
  for n in wb wc; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in wb wc; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n wc link add eth0 type veth peer name eth0 netns wb
  sudo ip -n wb addr add 10.107.0.1/24 dev eth0; sudo ip -n wc addr add 10.107.0.2/24 dev eth0
  sudo ip -n wb link set eth0 up; sudo ip -n wc link set eth0 up
  sudo setsid -f ip netns exec wb python3 -c 'import socket; s = socket.create_server(("0.0.0.0", 9000)); h = [s.accept()[0] for _ in iter(int, 1)]' < /dev/null > /dev/null 2>&1
hints:
  - 'The receive buffer limits are `net.ipv4.tcp_rmem`: smallest, starting, largest.'
  - 'Set all three at once, in quotes: `sysctl -w net.ipv4.tcp_rmem=''4096 131072 16777216''`, in `wb`.'
  - 'A larger largest buffer also means a larger window scale in `wb`''s SYN-ACKs.'
checks:
  - name: tcp_rmem in wb is 4096 131072 16777216
    run: |
      sudo ip netns exec wb sysctl -n net.ipv4.tcp_rmem 2>&1 | tr -s '\t ' ' '
    expect: 4096 131072 16777216
  - name: wb now offers a window scale of 9
    run: |
      sudo ip netns pids wc | xargs -r sudo kill -9
      i=0; while sudo ip netns exec wc ss -Htn state established dst 10.107.0.1 | grep -q .; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
      sudo setsid -f ip netns exec wc timeout 4 python3 -c 'import socket, time; c = socket.create_connection(("10.107.0.1", 9000), timeout=3); time.sleep(3)' < /dev/null > /dev/null 2>&1
      i=0; until sudo ip netns exec wc ss -Htn state established dst 10.107.0.1 | grep -q .; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
      sudo ip netns exec wc ss -tni state established dst 10.107.0.1 | grep -o 'wscale:[0-9]*' | tail -n 1
    expect: "wscale:9"
solution: |
  sudo ip netns exec wb sysctl -w net.ipv4.tcp_rmem='4096 131072 16777216'
```

```task
id: wf-stalled
title: Which reader stopped
goal: |
  The namespace `zs` runs two receivers, on ports 7001 and 7002, and `zc` sends to both without a pause. One of the two receivers has stopped reading, and its sender is stuck. Find which port it is from the connections' windows and buffers, and write the port to `~/lab/tcp-and-traffic/windows/stalled.txt`.
setup: |
  mkdir -p /home/learner/lab/tcp-and-traffic/windows; rm -f /home/learner/lab/tcp-and-traffic/windows/stalled.txt
  for n in zs zc; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in zs zc; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n zc link add eth0 type veth peer name eth0 netns zs
  sudo ip -n zs addr add 10.108.0.1/24 dev eth0; sudo ip -n zc addr add 10.108.0.2/24 dev eth0
  sudo ip -n zs link set eth0 up; sudo ip -n zc link set eth0 up
  sudo setsid -f ip netns exec zs timeout 3600 socat -u TCP-LISTEN:7001,reuseaddr /dev/null < /dev/null > /dev/null 2>&1
  sudo setsid -f ip netns exec zs timeout 3600 python3 -c 'import socket, time; s = socket.create_server(("0.0.0.0", 7002)); c = s.accept()[0]; time.sleep(3600)' < /dev/null > /dev/null 2>&1
  i=0; until [ "$(sudo ip netns exec zs ss -Htln | wc -l)" -ge 2 ]; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
  for p in 7001 7002; do sudo setsid -f ip netns exec zc timeout 3600 sh -c "cat /dev/zero | nc -N 10.108.0.1 $p" < /dev/null > /dev/null 2>&1; done
  i=0; until sudo ip netns exec zc ss -Htno dport = :7002 | grep -q persist; do i=$((i + 1)); [ $i -gt 100 ] && break; sleep 0.1; done
hints:
  - 'A receiver that does not read keeps a full `Recv-Q`, and its sender a full `Send-Q`.'
  - '`sudo ip netns exec zc ss -tnmo` shows each connection''s queues, and the timer of the one whose window is zero.'
  - 'The sender of a zero window has the `persist` timer; the port is the peer''s.'
checks:
  - name: stalled.txt has the port of the receiver that stopped
    run: |
      cat /home/learner/lab/tcp-and-traffic/windows/stalled.txt 2>/dev/null || echo "no stalled.txt"
    expect: "7002"
solution: |
  sudo ip netns exec zc ss -Htno | grep persist | awk '{print $5}' | cut -d: -f2 > ~/lab/tcp-and-traffic/windows/stalled.txt
```
