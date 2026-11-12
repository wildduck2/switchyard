---
id: loss-and-retransmission
title: "Loss and retransmission"
summary: "Give a link delay and loss with `tc netem`, and watch TCP cope: measure what 1% loss costs with iperf3, read the round trip, the timeout and the resends in `ss -ti`, count them with `nstat`, find duplicate acknowledgements and SACK blocks in a capture, and cut the link entirely to watch the timeout double until the connection gives up after `tcp_retries2`."
minutes: 45
objectives:
  - Add delay, jitter and loss to an interface with `tc netem`, change them and take them away
  - Read a connection's round trip, variation, timeout, window and resends in `ss -ti`, and the namespace's counters with `nstat`
  - Explain how TCP finds a lost segment, from duplicate acknowledgements and SACK blocks or from a timeout, and see both in a capture
  - Say why a little loss slows a connection so much, and estimate how much
  - Watch the retransmission timeout back off on a dead link, and set how long a connection waits before it gives up
sources:
  - title: "tc-netem(8)"
    url: https://man7.org/linux/man-pages/man8/tc-netem.8.html
  - title: "RFC 6298: Computing TCP's Retransmission Timer"
    url: https://www.rfc-editor.org/rfc/rfc6298.html
  - title: "RFC 2018: TCP Selective Acknowledgment Options"
    url: https://www.rfc-editor.org/rfc/rfc2018.html
  - title: "ss(8)"
    url: https://man7.org/linux/man-pages/man8/ss.8.html
  - title: "Linux kernel: IP sysctl, the TCP variables"
    url: https://docs.kernel.org/networking/ip-sysctl.html
resources:
  - title: "tcp(7)"
    url: https://man7.org/linux/man-pages/man7/tcp.7.html
    kind: reference
    note: "`tcp_retries1`, `tcp_retries2` and `TCP_USER_TIMEOUT`, the socket option that sets the same limit for one connection."
  - title: "iperf3(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/iperf3.1.html
    kind: reference
    note: "Every option of the throughput tool, including `--cport`, `-R` and `-P`."
---

## A link that loses packets

A network loses packets: a queue in a router overflows, a wireless frame is damaged, a cable is bad. TCP promises the program every byte, in order, so it must notice which segments did not arrive and send them again. It does that well, and it pays for it in speed, far more than the share of packets lost. This lesson makes loss happen on a link it controls, and watches what TCP does.

Make a `sender` and a `receiver`, the usual way:

```console runnable
$ mkdir -p ~/lab/tcp-and-traffic/loss; cd ~/lab/tcp-and-traffic/loss

$ for n in sender receiver; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done

$ sudo ip -n sender link add eth0 address 02:00:00:00:33:02 type veth peer name eth0 address 02:00:00:00:33:01 netns receiver

$ sudo ip -n receiver addr add 10.110.0.1/24 dev eth0; sudo ip -n sender addr add 10.110.0.2/24 dev eth0

$ sudo ip -n receiver link set eth0 up; sudo ip -n sender link set eth0 up
```

## netem

Every interface sends through a **queueing discipline**, a **qdisc**, which decides what leaves when; *Traffic shaping* is all about them. One of them, **netem**, the network emulator, is made for this: it holds packets back, throws some away, duplicates or reorders them, on purpose. `tc` is the command for qdiscs, and **`-n`** runs it in a namespace, as `ip -n` does:

```console runnable
$ sudo tc -n sender qdisc show dev eth0
qdisc noqueue 0: root refcnt 2

$ sudo tc -n sender qdisc add dev eth0 root netem delay 20ms

$ sudo tc -n sender qdisc show dev eth0
qdisc netem 8025: root refcnt 5 limit 1000 delay 20ms seed 4480530789321679008

$ sudo ip netns exec sender ping -c 3 10.110.0.1 | tail -n 1
rtt min/avg/max/mdev = 21.316/28.280/42.127/9.790 ms
```

A veth sends without a queue, `noqueue`, until it is given one. **`root`** puts netem in charge of everything leaving `sender`'s `eth0`, and **`limit 1000`** is how many packets it may hold; the **`seed`** starts its random choices, and differs each time. Only what `sender` sends is delayed, so a ping's request waits 20 ms and its reply none: a 20 ms round trip. **`change`** changes the qdisc in place, and **`del`** takes it away. What netem can do:

| Option | Does |
|---|---|
| `delay 20ms` | holds each packet 20 ms |
| `delay 20ms 5ms` | 20 ms, give or take 5: **jitter**, which also reorders packets |
| `loss 1%` | drops each packet with a chance of 1 in 100 |
| `duplicate 1%` | sends 1 packet in 100 twice |
| `corrupt 1%` | flips a bit in 1 packet in 100 |
| `reorder 25%` | sends 25% of packets at once, ahead of the delayed rest |
| `rate 10mbit` | sends no faster than 10 Mbit/s |

## What 1% costs

Measure the link with a 20 ms round trip and no loss first. **`iperf3 -s -1`** serves one test, and the client sends for **`-t 5`** seconds:

```console runnable
$ sudo ip netns exec receiver iperf3 -s -1 > server.log &
[1] 222683

$ sleep 1; sudo ip netns exec sender iperf3 -c 10.110.0.1 -t 5 -f m | grep -E 'sender|receiver'
[  5]   0.00-5.00   sec   459 MBytes   769 Mbits/sec    0            sender
[  5]   0.00-5.02   sec   456 MBytes   762 Mbits/sec                  receiver
```

`Retr` counts segments sent again. It can be more than 0 even here: at this speed, 20 ms of packets can be more than netem's `limit 1000` holds, and what does not fit is dropped, as a full queue in a router drops it, a loss that nobody asked for, which TCP handles the same way.

Now lose one packet in a hundred, and run it again. This time run the client in the background, from a port of your choosing with **`--cport 6000`**, so that `ss` can look at its connection while it runs:

```console runnable
$ sudo tc -n sender qdisc change dev eth0 root netem delay 20ms loss 1%
[1]+  Done                       sudo ip netns exec receiver iperf3 -s -1 > server.log

$ sudo ip netns exec receiver iperf3 -s -1 > server.log &
[1] 222739

$ sleep 1; sudo ip netns exec sender iperf3 -c 10.110.0.1 -t 5 -f m --cport 6000 > client.log &
[2] 222755

$ sleep 4; sudo ip netns exec sender ss -tni sport = :6000 | grep -oE '\b(rtt|rto|cwnd|ssthresh|retrans|lost|bytes_retrans):[^ ]*'
rto:224
rtt:23.096/1.782
cwnd:11
ssthresh:8
bytes_retrans:95568
retrans:0/66

$ wait %2 %1; cat client.log
[2]+  Done                       sudo ip netns exec sender iperf3 -c 10.110.0.1 -t 5 -f m --cport 6000 > client.log
[1]+  Done                       sudo ip netns exec receiver iperf3 -s -1 > server.log
Connecting to host 10.110.0.1, port 5201
[  5] local 10.110.0.2 port 6000 connected to 10.110.0.1 port 5201
[ ID] Interval           Transfer     Bitrate         Retr  Cwnd
[  5]   0.00-1.00   sec  4.00 MBytes  33.5 Mbits/sec   39   22.6 KBytes
[  5]   1.00-2.01   sec   640 KBytes  5.20 Mbits/sec   13   9.90 KBytes
[  5]   2.01-3.00   sec  1.00 MBytes  8.47 Mbits/sec    2   33.9 KBytes
[  5]   3.00-4.00   sec   896 KBytes  7.35 Mbits/sec   12   18.4 KBytes
[  5]   4.00-5.01   sec   640 KBytes  5.21 Mbits/sec    8   19.8 KBytes
- - - - - - - - - - - - - - - - - - - - - - - - -
[ ID] Interval           Transfer     Bitrate         Retr
[  5]   0.00-5.01   sec  7.12 MBytes  11.9 Mbits/sec   74            sender
[  5]   0.00-5.03   sec  6.50 MBytes  10.8 Mbits/sec                  receiver

iperf Done.
```

One packet in a hundred, and the transfer is many times slower. The reason is **congestion control**: TCP takes loss as the sign of a full queue somewhere on the path, and halves, or nearly, how much it sends at once each time, its **congestion window**, `cwnd`, counted in segments, with **`ssthresh`** where it last cut it. Then it grows the window again slowly, and the next loss cuts it again. On average, a connection gets about MSS ÷ RTT × 1.22 ÷ √loss: 1448 bytes ÷ 20 ms × 1.22 ÷ 0.1 is 7 Mbit/s, and CUBIC, the algorithm Linux uses, does somewhat better than that old estimate. Double the round trip and it halves again. The first second is the fast one because the window had grown before the first loss; after that it settles where the losses keep it. *Congestion control* compares the algorithms.

What `ss -i` showed, `\b` in the pattern keeping out the fields whose names end the same, `rcv_ssthresh` and `minrtt`:

- **`rtt`**: the smoothed round trip and its variation, in milliseconds, measured from the timestamps on every acknowledgement. It is more than netem's 20 ms by the time packets wait in its queue.
- **`rto`**: the **retransmission timeout**, in milliseconds: how long the sender waits for an acknowledgement before it resends without being told. It is the round trip plus four times its variation, and on Linux never less than the round trip plus 200 ms.
- **`cwnd`** and **`ssthresh`**: the congestion window, and where it was last cut.
- **`retrans`**: segments being resent now, and resent in all. iperf3's `Retr` column counts the same.
- **`bytes_retrans`**: the bytes resent. **`lost`**, segments the sender takes for lost and has not resent yet, shows only when there are some: `ss` leaves out a field that is 0.

## How a sender knows

Most losses are found without the timeout. Capture a short transfer at the receiver:

```console runnable
$ sudo ip netns exec receiver tcpdump -i eth0 --immediate-mode -U -w loss.pcap tcp 2> /dev/null &
[1] 222805

$ sudo ip netns exec receiver nc -d -l 10.110.0.1 9000 > /dev/null &
[2] 222819

$ sleep 1; head -c 2M /dev/zero | sudo ip netns exec sender nc -N 10.110.0.1 9000; sleep 1
[2]+  Done                       sudo ip netns exec receiver nc -d -l 10.110.0.1 9000 > /dev/null

$ sudo pkill -x tcpdump; wait %1
[1]+  Done                       sudo ip netns exec receiver tcpdump -i eth0 --immediate-mode -U -w loss.pcap tcp 2> /dev/null

$ tcpdump -r loss.pcap -nn 'src 10.110.0.1' 2> /dev/null | grep -m 3 'sack 1'
00:23:25.484227 IP 10.110.0.1.9000 > 10.110.0.2.33238: Flags [.], ack 62185, win 634, options [nop,nop,TS val 3858461391 ecr 2221607206,nop,nop,sack 1 {65081:69425}], length 0
00:23:25.484232 IP 10.110.0.1.9000 > 10.110.0.2.33238: Flags [.], ack 62185, win 634, options [nop,nop,TS val 3858461391 ecr 2221607206,nop,nop,sack 1 {65081:73769}], length 0
00:23:25.484237 IP 10.110.0.1.9000 > 10.110.0.2.33238: Flags [.], ack 62185, win 634, options [nop,nop,TS val 3858461391 ecr 2221607206,nop,nop,sack 1 {65081:78113}], length 0
```

An acknowledgement says "everything before this number arrived". When one segment is lost and the next ones arrive, the receiver can only repeat the same number, the start of the hole: **duplicate acknowledgements**. With **SACK**, which both sides offered in the handshake, each one also says, in braces, which block arrived after the hole, growing as more arrives. The sender sees the hole at once, resends just that segment, and goes on: **fast retransmit**, without waiting for the timeout. Wireshark's command-line `tshark` labels each of these in a capture, and **`-z expert`** counts the labels, as warnings and notes:

```console runnable
$ tshark -r loss.pcap -q -z expert 2> /dev/null | grep -E '^[WN]|retrans|Dup|Previous|MSS'
Warns (9)
           5   Sequence                TCP  Previous segment(s) not captured (common at capture start)
Notes (733)
         679   Protocol                TCP  This packet's length exceeds MSS (common with TSO or incomplete conversations)
           5   Sequence                TCP  Duplicate ACK (#1)
           4   Sequence                TCP  Duplicate ACK (#2)
           4   Sequence                TCP  Duplicate ACK (#3)
           4   Sequence                TCP  Duplicate ACK (#4)
           4   Sequence                TCP  Duplicate ACK (#5)
           3   Sequence                TCP  This frame is a (suspected) fast retransmission
           3   Sequence                TCP  This frame is a (suspected) retransmission
           3   Sequence                TCP  Duplicate ACK (#6)
           3   Sequence                TCP  Duplicate ACK (#7)
           3   Sequence                TCP  Duplicate ACK (#8)
           3   Sequence                TCP  Duplicate ACK (#9)
           3   Sequence                TCP  Duplicate ACK (#10)
           2   Sequence                TCP  Duplicate ACK (#11)
           1   Sequence                TCP  Duplicate ACK (#12)
           1   Sequence                TCP  Duplicate ACK (#13)
           1   Sequence                TCP  Duplicate ACK (#14)
           1   Sequence                TCP  Duplicate ACK (#15)
           1   Sequence                TCP  Duplicate ACK (#16)
           1   Sequence                TCP  Duplicate ACK (#17)
           1   Sequence                TCP  Duplicate ACK (#18)
```

The capture is at the receiver, so a segment lost on the way is a gap: **Previous segment(s) not captured**. **Duplicate ACK (#n)** is the receiver's nth repeat of one acknowledgement. A segment sent again after duplicate acknowledgements is a **fast retransmission**, and one sent again otherwise a **retransmission**; tshark guesses which from the timing, as its "suspected" says. The many **exceeds MSS** notes are not a fault: the receiving kernel merges the segments of a flow before tcpdump sees them, **GRO**, so a capture on the receiving host shows packets larger than the MSS.

`nstat` reads the namespace's own counters, the ones `/proc/net/snmp` and `/proc/net/netstat` keep. **`-a`** prints them since the namespace was made, **`-s`** leaves `nstat`'s history file alone, and **`-z`** shows zeros as well:

```console runnable
$ sudo ip netns exec sender nstat -asz TcpOutSegs TcpRetransSegs TcpExtTCPSackRecovery TcpExtTCPTimeouts TcpExtTCPLossProbes
#kernel
TcpOutSegs                      338608             0.0
TcpRetransSegs                  82                 0.0
TcpExtTCPSackRecovery           29                 0.0
TcpExtTCPTimeouts               0                  0.0
TcpExtTCPLossProbes             0                  0.0
```

`TcpRetransSegs` counts every segment sent again, `TcpExtTCPSackRecovery` each time SACK found a hole, and `TcpExtTCPTimeouts` each time the timer ran out instead, which is the slow way. `TcpExtTCPLossProbes` counts **tail loss probes**: when the last segments of a burst may have been lost, and so nothing after them can make duplicate acknowledgements, Linux resends the last one early, after about two round trips, rather than wait for the timeout.

## When nothing gets through

The timeout is what is left when no acknowledgement comes at all. Start a long transfer, and then lose everything:

```console runnable
$ sudo ip netns exec receiver nc -d -l 10.110.0.1 9000 > /dev/null &
[1] 222905

$ sleep 1; head -c 400M /dev/zero | sudo ip netns exec sender nc -N 10.110.0.1 9000 &
[2] 222922

$ sleep 1; sudo tc -n sender qdisc change dev eth0 root netem delay 20ms loss 100%

$ for i in 1 2 3; do sleep 2; sudo ip netns exec sender ss -tnio dport = :9000 | grep -oE 'timer:\([^)]*\)|backoff:[0-9]+|rto:[0-9.]+' | tr '\n' ' '; echo; done
timer:(on,1.275sec,3) rto:1776 backoff:3
timer:(on,2.831sec,4) rto:3552 backoff:4
timer:(on,814ms,4) rto:3552 backoff:4
```

Each time the timer runs out, the sender resends the first unacknowledged segment and doubles the timeout: **exponential backoff**, so that a path that is down is not flooded. **`backoff`** is how many times it has doubled. Give the link back, and at the next resend the transfer picks up:

```console runnable
$ sudo tc -n sender qdisc change dev eth0 root netem delay 20ms

$ wait %2 %1
[2]+  Done                       head -c 400M /dev/zero | sudo ip netns exec sender nc -N 10.110.0.1 9000
[1]   Done                       sudo ip netns exec receiver nc -d -l 10.110.0.1 9000 > /dev/null
```

It waited out the last timeout first, so a short outage costs up to the timeout it reached, which is why a connection seems to hang for a while after the network is back.

## How long before it gives up

A connection that is never acknowledged is given up after **`tcp_retries2`** resends, 15 by default. The kernel turns that into a time, as if the timeout started at 200 ms and doubled each time up to two minutes: about 15 minutes. That long, a program writing to a peer that vanished sees nothing wrong. A program can set its own limit with the socket option `TCP_USER_TIMEOUT`; a whole namespace can lower `tcp_retries2`. Make `sender` give up after 4:

```console runnable
$ sudo ip netns exec sender sysctl net.ipv4.tcp_retries1 net.ipv4.tcp_retries2
net.ipv4.tcp_retries1 = 3
net.ipv4.tcp_retries2 = 15

$ sudo ip netns exec sender sysctl -w net.ipv4.tcp_retries2=4
net.ipv4.tcp_retries2 = 4
```

`tcp_retries1`, 3, is when TCP starts to suspect the route and asks IP to check its neighbour again; it does not end anything. Now a sender that reports how its writes end:

```sh runnable
cat > push.py <<'EOF'
import socket, time

conn = socket.create_connection(("10.110.0.1", 9000))
start = time.monotonic()
try:
    while True:
        conn.sendall(b"x" * 65536)
except OSError as e:
    print("after %.0f s: %s" % (time.monotonic() - start, e))
EOF
```

```console runnable
$ sudo ip netns exec receiver nc -d -l 10.110.0.1 9000 > /dev/null &
[1] 223070

$ sleep 1; sudo ip netns exec sender python3 push.py > push.log &
[2] 223086

$ sleep 1; sudo tc -n sender qdisc change dev eth0 root netem delay 20ms loss 100%

$ wait %2; cat push.log
[2]+  Done                       sudo ip netns exec sender python3 push.py > push.log
after 8 s: [Errno 110] Connection timed out
```

As with `tcp_syn_retries`, the kernel turns 4 into a time: the timeout doubling four times from 200 ms, 0.2 + 0.4 + 0.8 + 1.6 + 3.2, 6.2 seconds from the first resend. It gives up at the first timeout after that, about seven seconds after the link went silent, and `push.py`, which counts from when it connected, a second before, saw its write fail with `ETIMEDOUT`. The comparison is with the real timeouts, which are never quite 200 ms: here the first is about 222 ms, as `rto:1776` above, three doublings of it, showed, and the four doublings after the first resend end 6.7 seconds after it. On a link with no delay at all each is 201 ms, the same four come to 6.03 seconds, just short of 6.2, and TCP waits for a sixth timeout, giving up after about 13. The receiver never heard that the connection ended:

```console runnable
$ sudo ip netns exec receiver ss -tn
State               Recv-Q               Send-Q                               Local Address:Port                               Peer Address:Port
ESTAB               0                    0                                       10.110.0.1:9000                                 10.110.0.2:35416

$ sudo pkill -x nc; wait
[1]+  Terminated                 sudo ip netns exec receiver nc -d -l 10.110.0.1 9000 > /dev/null
```

A side that only reads sends nothing, so it never finds out; that is what keepalives, in *Socket tuning*, are for.

## Cleaning up

```console runnable
$ sudo ip -all netns delete
```

## Mistakes

- **Reading the loss rate as the slowdown.** 1% of packets lost costs far more than 1% of speed, because every loss halves the congestion window.
- **Testing loss on one direction and expecting it on both.** netem works on what *leaves* an interface. To lose replies too, put it on the other end as well.
- **Taking `retrans` for `lost`.** `ss -i`'s `retrans:0/176` is 176 resends in all, 0 waiting now; a connection with many resends behind it may be fine now.
- **Waiting for a dead peer to be noticed by a reader.** A side that only receives sends nothing to time out; it waits for ever, unless keepalives are on.
- **Forgetting the qdisc.** A netem left on an interface keeps slowing it down; `tc qdisc show` says what is there, and `tc qdisc del dev eth0 root` takes it away.
- **Expecting a link that comes back to be used at once.** The sender resends only when its timer runs out, which on a long outage may be minutes later.

## Check yourself

```quiz
id: lr-netem-dir
question: "`sudo tc qdisc add dev eth0 root netem delay 50ms` runs on host A. Host B pings A. What round trip does B see?"
options:
  - "100 ms: 50 each way"
  - text: "50 ms: A's replies leave through eth0 and wait; B's requests do not"
    correct: true
  - "0 ms more: netem only delays what A starts"
  - "50 ms, but only for TCP"
explain: "A root qdisc handles what leaves the interface, whatever it is. B's requests arrive at A unhindered; A's replies go out through netem."
```

```quiz
id: lr-dupack
question: "A receiver sends four acknowledgements in a row, each `ack 50001`, with SACK blocks `{51449:52897}`, `{51449:54345}`, `{51449:55793}`, `{51449:57241}`. What does the sender do?"
options:
  - "Waits for the retransmission timeout, then resends everything from 50001"
  - text: "Resends the segment from 50001 to 51448 at once, and goes on with new data"
    correct: true
  - "Resends everything from 50001 to 57241"
  - "Nothing: the receiver has all it needs"
explain: "The repeated `ack 50001` says the hole starts there, and the SACK blocks say everything from 51449 arrived. Fast retransmit resends only the hole, without waiting for the timer."
```

```quiz
id: lr-rto
question: "`ss -ti` shows `rtt:0.05/0.02 rto:201` for a connection on a local link. Why is the timeout 4000 times the round trip?"
options:
  - "The round trip was measured wrong"
  - text: "Linux never lets the timeout fall below 200 ms more than the round trip"
    correct: true
  - "The connection has backed off after a loss"
  - "201 is in microseconds"
explain: "A timeout too close to the round trip would resend segments that are only late. Linux's floor, `TCP_RTO_MIN`, is 200 ms; a backed-off timer would also show `backoff:`."
```

```quiz
id: lr-backoff
question: "A link goes down for 30 seconds in the middle of a transfer, and then comes back. Why does the transfer not resume the moment the link is back?"
options:
  - "TCP must make a new connection after an outage"
  - "The receiver's window is zero until it hears from the sender"
  - text: "The sender resends only when its doubled timeout runs out, which may be many seconds after the link returns"
    correct: true
  - "ARP must time out first"
explain: "Exponential backoff spaces the resends further and further apart, 0.2, 0.4, 0.8 seconds and so on. Nothing tells the sender the link is back; it learns at its next resend."
```

```quiz
id: lr-retries2
question: "A program writes to a peer whose host has lost power. With the defaults, how long before its write fails?"
options:
  - "About two minutes, `tcp_syn_retries`"
  - "60 seconds, the TIME-WAIT time"
  - text: "About 15 minutes, `tcp_retries2`, 15 resends with the timeout doubling"
    correct: true
  - "Never: TCP waits for ever"
explain: "`tcp_retries2` counts resends of unacknowledged data. Lowering it, or setting `TCP_USER_TIMEOUT` on the socket, makes a dead peer show up sooner."
```

```quiz
id: lr-cost
question: "A connection with a 50 ms round trip loses 1 packet in 100. Which change helps its speed most?"
options:
  - "A larger send buffer"
  - "Turning off SACK"
  - "A larger `tcp_retries2`"
  - text: "Fixing the loss, or a shorter round trip: speed under loss goes as MSS ÷ RTT ÷ √loss"
    correct: true
explain: "With loss, the congestion window is cut again and again, and buffers far larger than it change nothing. Turning off SACK makes recovery slower, not faster."
```

```command
id: lr-netem-cmd
question: "Add 100 ms of delay and 2% loss to everything leaving `eth0`, as its root qdisc."
accept:
  - "tc qdisc add dev eth0 root netem delay 100ms loss 2%"
pattern: '^(sudo )?tc qdisc (add|replace) dev eth0 root netem (delay 100ms loss 2%|loss 2% delay 100ms)$'
explain: "`add` fails if a root qdisc is there already; `replace` adds or changes, and `change` only changes. `tc qdisc del dev eth0 root` takes it away."
```

```command
id: lr-nstat-cmd
question: "Print the total of TCP segments sent again since the counters started, without touching nstat's history file."
accept:
  - "nstat -as TcpRetransSegs"
pattern: '^(sudo )?nstat -(?=[asz]*a)(?=[asz]*s)[asz]{2,3} TcpRetransSegs$'
explain: "`-a` gives absolute values rather than the change since the last run, and `-s` leaves the history alone. Without `-a`, nstat prints what changed since it last ran."
```

## Practice

```task
id: lr-satellite
title: A satellite link
goal: |
  Make the namespace `sat` behave like the far end of a satellite link: everything it sends through `eth0` must be held back 300 ms, and lose 2% of its packets. Its peer, `gnd`, is at `10.111.0.1`.
setup: |
  for n in sat gnd; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in sat gnd; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n sat link add eth0 type veth peer name eth0 netns gnd
  sudo ip -n gnd addr add 10.111.0.1/24 dev eth0; sudo ip -n sat addr add 10.111.0.2/24 dev eth0
  sudo ip -n gnd link set eth0 up; sudo ip -n sat link set eth0 up
hints:
  - '`tc` with `-n sat` works in the namespace; netem goes on as the root qdisc of `eth0`.'
  - 'netem takes `delay` and `loss` together.'
  - '`sudo tc -n sat qdisc add dev eth0 root netem delay 300ms loss 2%`.'
checks:
  - name: eth0 in sat delays 300 ms and loses 2%
    run: |
      sudo tc -n sat qdisc show dev eth0 2>&1 | grep -o 'netem.*' | grep -oE 'delay [0-9.]+[mu]?s|loss [0-9.]+%' | tr '\n' ' ' | sed 's/ $//'; echo
    expect: delay 300ms loss 2%
  - name: a ping from sat takes 300 ms or more
    run: |
      r=$(sudo ip netns exec sat ping -c 3 -i 0.3 -w 4 10.111.0.1 2>/dev/null | grep -o 'time=[0-9.]*' | cut -d= -f2 | sort -n | head -n 1)
      [ -n "$r" ] && [ "${r%.*}" -ge 300 ] && echo "300 ms or more" || echo "fastest reply: ${r:-none}"
    expect: 300 ms or more
solution: |
  sudo tc -n sat qdisc add dev eth0 root netem delay 300ms loss 2%
```

```task
id: lr-giveup
title: Give up sooner
goal: |
  The service in the namespace `gq` writes to clients that sometimes lose power, and its writes hang for a quarter of an hour before they fail. Make TCP in `gq`, and only in `gq`, give up on a connection after 3 unacknowledged resends.
setup: |
  for n in gq gc; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in gq gc; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n gq link add eth0 type veth peer name eth0 netns gc
  sudo ip -n gc addr add 10.112.0.1/24 dev eth0; sudo ip -n gq addr add 10.112.0.2/24 dev eth0
  sudo ip -n gc link set eth0 up; sudo ip -n gq link set eth0 up
hints:
  - 'How many times unacknowledged data is resent before the connection is given up is `net.ipv4.tcp_retries2`.'
  - 'Each namespace has its own; set it with `sudo ip netns exec gq sysctl -w`.'
  - '`sudo ip netns exec gq sysctl -w net.ipv4.tcp_retries2=3`.'
checks:
  - name: tcp_retries2 in gq is 3
    run: |
      sudo ip netns exec gq sysctl -n net.ipv4.tcp_retries2 2>&1
    expect: "3"
  - name: a write to a client that vanishes fails within 10 seconds, and gc keeps 15
    run: |
      sudo ip netns pids gc 2>/dev/null | xargs -r sudo kill -9; sudo tc -n gq qdisc del dev eth0 root 2>/dev/null
      sudo setsid -f ip netns exec gc timeout 20 nc -d -l 10.112.0.1 9100 < /dev/null > /dev/null 2>&1
      i=0; until sudo ip netns exec gc ss -Htln 'sport = :9100' | grep -q LISTEN; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
      ( sleep 1; sudo tc -n gq qdisc add dev eth0 root netem loss 100% ) &
      r=$(sudo ip netns exec gq timeout 14 python3 -c 'import socket, time
      c = socket.create_connection(("10.112.0.1", 9100), timeout=3); c.settimeout(None); t = time.monotonic()
      try:
          while True: c.sendall(b"x" * 65536)
      except OSError as e: print("gave up" if time.monotonic() - t < 10 else "too slow")' 2>&1 | tail -n 1)
      wait; sudo tc -n gq qdisc del dev eth0 root 2>/dev/null
      echo "${r:-still writing}, gc: $(sudo ip netns exec gc sysctl -n net.ipv4.tcp_retries2)"
    expect: "gave up, gc: 15"
solution: |
  sudo ip netns exec gq sysctl -w net.ipv4.tcp_retries2=3
```

```task
id: lr-count
title: Count the resends
goal: |
  A transfer has just run from the namespace `cq` over a link that loses packets. Write the number of TCP segments `cq` has sent again, in all since the namespace was made, to `~/lab/tcp-and-traffic/loss/resent.txt`, as a plain number.
setup: |
  mkdir -p /home/learner/lab/tcp-and-traffic/loss; rm -f /home/learner/lab/tcp-and-traffic/loss/resent.txt
  for n in cq cr; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in cq cr; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n cq link add eth0 type veth peer name eth0 netns cr
  sudo ip -n cr addr add 10.113.0.1/24 dev eth0; sudo ip -n cq addr add 10.113.0.2/24 dev eth0
  sudo ip -n cr link set eth0 up; sudo ip -n cq link set eth0 up
  sudo tc -n cq qdisc add dev eth0 root netem delay 5ms loss 3%
  sudo setsid -f ip netns exec cr timeout 30 nc -d -l 10.113.0.1 9200 < /dev/null > /dev/null 2>&1
  i=0; until sudo ip netns exec cr ss -Htln 'sport = :9200' | grep -q LISTEN; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
  head -c 3M /dev/zero | sudo ip netns exec cq timeout 20 nc -N 10.113.0.1 9200
  sudo tc -n cq qdisc del dev eth0 root
hints:
  - 'The kernel counts segments sent again in `TcpRetransSegs`, and each namespace has its own counters.'
  - '`nstat -a` prints totals since the counters started; `-s` leaves its history file alone.'
  - '`sudo ip netns exec cq nstat -as TcpRetransSegs` prints the name and the number; keep the number.'
checks:
  - name: resent.txt has cq's TcpRetransSegs
    run: |
      n=$(sudo ip netns exec cq nstat -asz TcpRetransSegs 2>/dev/null | awk '$1 == "TcpRetransSegs" {print $2}')
      f=$(cat /home/learner/lab/tcp-and-traffic/loss/resent.txt 2>/dev/null | tr -d ' \n')
      [ -n "$f" ] && [ "$f" = "$n" ] && [ "$n" -gt 0 ] && echo "matches TcpRetransSegs" || echo "resent.txt has '${f:-nothing}'"
    expect: matches TcpRetransSegs
solution: |
  sudo ip netns exec cq nstat -asz TcpRetransSegs | awk '$1 == "TcpRetransSegs" {print $2}' > ~/lab/tcp-and-traffic/loss/resent.txt
```
