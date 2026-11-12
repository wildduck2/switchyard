---
id: congestion-control
title: "Congestion control"
summary: "TCP guesses how fast the path is, and the guess is made by a module you can choose. List the algorithms this kernel has, load BBR, race it against CUBIC on a link with 1% loss, read each one's state in `ss -ti`, and choose the algorithm for the machine, for one namespace, for one route and for one socket, with the list of algorithms ordinary users may pick."
minutes: 45
sandbox: { addons: [linux-vm] }
objectives:
  - Say what the congestion window is, and how loss-based algorithms such as Reno and CUBIC and model-based ones such as BBR set it
  - List the algorithms a kernel has and may load, and load one
  - Compare CUBIC and BBR on a link with delay and loss with `iperf3 -C`, and read each one's state in `ss -ti`
  - Choose the algorithm for the machine and for good with `sysctl`, for one namespace, for one route with `congctl`, and for one socket with `TCP_CONGESTION`
  - Let ordinary users choose an algorithm with `tcp_allowed_congestion_control`, and say why BBR is paired with the `fq` qdisc
sources:
  - title: "Linux kernel: IP sysctl, the TCP variables"
    url: https://docs.kernel.org/networking/ip-sysctl.html
  - title: "tcp(7)"
    url: https://man7.org/linux/man-pages/man7/tcp.7.html
  - title: "RFC 9438: CUBIC for Fast and Long-Distance Networks"
    url: https://www.rfc-editor.org/rfc/rfc9438.html
  - title: "RFC 5681: TCP Congestion Control"
    url: https://www.rfc-editor.org/rfc/rfc5681.html
  - title: "BBR: Congestion-Based Congestion Control (ACM Queue)"
    url: https://queue.acm.org/detail.cfm?id=3022184
  - title: "ip-route(8): congctl"
    url: https://man7.org/linux/man-pages/man8/ip-route.8.html
resources:
  - title: "IETF draft: BBR Congestion Control"
    url: https://datatracker.ietf.org/doc/draft-ietf-ccwg-bbr/
    kind: reference
    note: "BBR's model and its states, as the IETF is writing them down, for version 3."
  - title: "tc-fq(8)"
    url: https://man7.org/linux/man-pages/man8/tc-fq.8.html
    kind: reference
    note: "The fair queue qdisc, its pacing and its per-flow limits."
---

## How fast may I send?

*Loss and retransmission* found that TCP slows down when packets are lost, by its **congestion window**, `cwnd`: how many segments it may have sent and not yet had acknowledged. The receive window of *Windows and flow control* is what the receiver can take; the congestion window is the sender's guess at what the **network** can take, which nobody tells it. Send too little and the link sits idle; send too much and a queue somewhere fills, and drops packets, for everyone sharing it. How the guess is made is **congestion control**, and Linux lets you choose the algorithm.

Every algorithm starts the same way, with **slow start**: ten segments, and one more for every segment acknowledged, which doubles the window each round trip until something goes wrong. Then they differ:

- **Reno**, the original: add one segment each round trip, and halve the window when a loss is seen. A slow climb and a sharp fall, the **sawtooth**.
- **CUBIC**, Linux's default since 2006: after a loss, cut to 70%, and grow back along a cubic curve, fast while far below the window that last lost, slowly near it, then faster again, probing for more. It grows by time, not by round trips, so long paths aren't slower to recover. Like Reno, it takes every loss for congestion.
- **BBR**, from Google, 2016: doesn't watch for loss at all. It measures two things, the **bottleneck bandwidth**, the most it has seen delivered, and the **round-trip time** with no queue, the least it has seen, and sends at that rate with about that much in flight. A link that loses a packet in a hundred because of noise, not crowding, doesn't slow it down.
- **Delay-based** ones, such as **Vegas**, slow down when the round trip grows, a queue filling, before anything is lost. **DCTCP**, for data centres, reacts to switches marking packets with **ECN** instead of dropping them.

The algorithms are kernel modules, and loading one changes the kernel, which in a container would be the node's own, so this lesson runs in the virtual machine:

```console runnable
$ vm

$ sysctl net.ipv4.tcp_congestion_control net.ipv4.tcp_available_congestion_control net.ipv4.tcp_allowed_congestion_control
net.ipv4.tcp_congestion_control = cubic
net.ipv4.tcp_available_congestion_control = reno cubic
net.ipv4.tcp_allowed_congestion_control = reno cubic
```

- **`tcp_congestion_control`**: the default, for every new connection that doesn't ask for another.
- **`tcp_available_congestion_control`**: the algorithms loaded now. Reno is always there, and CUBIC is built into this kernel.
- **`tcp_allowed_congestion_control`**: the ones a program may choose for its own sockets without being root.

The rest are modules on the disk, loaded when somebody asks for them:

```console runnable
$ find /lib/modules/$(uname -r)/kernel/net/ipv4 -name 'tcp_*' ! -name 'tcp_diag*' -printf '%f\n' | sort
tcp_bbr.ko.zst
tcp_bic.ko.zst
tcp_cdg.ko.zst
tcp_dctcp.ko.zst
tcp_highspeed.ko.zst
tcp_htcp.ko.zst
tcp_hybla.ko.zst
tcp_illinois.ko.zst
tcp_lp.ko.zst
tcp_nv.ko.zst
tcp_scalable.ko.zst
tcp_vegas.ko.zst
tcp_veno.ko.zst
tcp_westwood.ko.zst
tcp_yeah.ko.zst

$ sudo modprobe tcp_bbr

$ sysctl net.ipv4.tcp_available_congestion_control net.ipv4.tcp_allowed_congestion_control
net.ipv4.tcp_available_congestion_control = reno cubic bbr
net.ipv4.tcp_allowed_congestion_control = reno cubic bbr
```

BBR is available now, and allowed as well: its module marks it as one any program may choose, as Reno and CUBIC are. Most of the others are for particular links: `hybla` for satellite delays, `westwood` for lossy wireless, `lp` for background transfers that give way to everything else.

## A link to race on

Two namespaces joined by a veth, as in *Loss and retransmission*, with netem on both ends, so that each direction waits 20 ms, a 40 ms round trip, and what the sender sends is limited to 50 Mbit/s, the bottleneck:

```console runnable
$ for n in sender receiver; do sudo ip netns add $n; sudo ip -n $n link set lo up; done

$ sudo ip -n sender link add eth0 type veth peer name eth0 netns receiver

$ sudo ip -n receiver addr add 10.120.0.1/24 dev eth0; sudo ip -n sender addr add 10.120.0.2/24 dev eth0

$ sudo ip -n receiver link set eth0 up; sudo ip -n sender link set eth0 up

$ sudo tc -n sender qdisc add dev eth0 root netem delay 20ms rate 50mbit

$ sudo tc -n receiver qdisc add dev eth0 root netem delay 20ms

$ sudo ip netns exec sender ping -c 2 -q 10.120.0.1 | tail -n 1
rtt min/avg/max/mdev = 41.295/64.950/88.606/23.655 ms

$ sudo ip netns exec receiver iperf3 -s -D
```

The `max` is the first ping's: before it, the sender had to find the receiver's address with ARP, a request and a reply that went through the same two delays.

`iperf3 -s -D` serves tests in the background until it's stopped. **`-C`**, on the client, chooses the congestion control for the test's connection; it's root here, through `sudo`, so it may choose any algorithm that's loaded. Both, on a clean link:

```console runnable
$ sudo ip netns exec sender iperf3 -c 10.120.0.1 -t 10 -f m -C cubic | grep -E 'sender|receiver'
[  5]   0.00-10.01  sec  59.1 MBytes  49.5 Mbits/sec    0            sender
[  5]   0.00-10.58  sec  59.1 MBytes  46.9 Mbits/sec                  receiver

$ sudo ip netns exec sender iperf3 -c 10.120.0.1 -t 10 -f m -C bbr | grep -E 'sender|receiver'
[  5]   0.00-10.01  sec  59.2 MBytes  49.6 Mbits/sec    2            sender
[  5]   0.00-10.05  sec  55.6 MBytes  46.4 Mbits/sec                  receiver
```

Both fill the link. BBR's two resent segments, the `Retr` column, are from its start, when it sends nearly three times faster than it has measured, to find out how fast the path is, and overflows netem's queue. Now lose one packet in a hundred on the way, noise rather than crowding, and run them again:

```console runnable
$ sudo tc -n sender qdisc change dev eth0 root netem delay 20ms rate 50mbit loss 1%

$ sudo ip netns exec sender iperf3 -c 10.120.0.1 -t 10 -f m -C cubic | grep -E 'sender|receiver'
[  5]   0.00-10.01  sec  7.00 MBytes  5.86 Mbits/sec   48            sender
[  5]   0.00-10.06  sec  6.38 MBytes  5.32 Mbits/sec                  receiver

$ sudo ip netns exec sender iperf3 -c 10.120.0.1 -t 10 -f m -C bbr | grep -E 'sender|receiver'
[  5]   0.00-10.01  sec  58.4 MBytes  48.9 Mbits/sec  403            sender
[  5]   0.00-10.06  sec  55.5 MBytes  46.3 Mbits/sec                  receiver
```

CUBIC lost nearly nine-tenths of its speed: every loss cut its window to 70%, and at a 40 ms round trip it never grew back before the next one. BBR barely noticed, and resent eight times as many segments, because it kept sending at the rate it had measured, and the same 1% of a lot more is more. That's the trade: on a long, lossy path, a satellite link, a mobile network, a transfer across an ocean, BBR is far faster; it also takes no hint from a loss that really is congestion.

## Inside each one: ss -ti

`ss -ti` shows a connection's algorithm and its state. Start a longer BBR test in the background, from a known port, and read it halfway through:

```console runnable
$ sudo ip netns exec sender iperf3 -c 10.120.0.1 -t 8 -f m -C bbr --cport 6000 > bbr.log &
[1] 1474

$ sleep 4; sudo ip netns exec sender ss -tni sport = :6000 | grep -oE '\b(bbr|cubic) wscale|bbr:\([^)]*\)|\bcwnd:[0-9]+|pacing_rate [0-9.]+[KMG]?bps'
bbr wscale
cwnd:378
bbr:(bw:49222216bps,mrtt:40.527,pacing_gain:1,cwnd_gain:2)
pacing_rate 48729992bps

$ wait
[1]+  Done                       sudo ip netns exec sender iperf3 -c 10.120.0.1 -t 8 -f m -C bbr --cport 6000 > bbr.log
```

The first word of `ss`'s second line is the algorithm. BBR's own part is its model:

- **`bw`**: the bottleneck bandwidth, the most it's seen delivered over the last few round trips, in bits a second: the 50 Mbit/s netem allows, less the headers.
- **`mrtt`**: the least round trip it's seen, the path with no queue: netem's 40 ms.
- **`pacing_gain`**: how fast it sends against `bw`. It cycles, a round trip at 1.25 to probe for more, one at 0.75 to drain the queue that made, then six at 1; this reading caught one of the six. 2.89, in the **startup** phase, is how it finds the bandwidth at the start.
- **`cwnd_gain`**: the window is twice bandwidth × round trip, room for acknowledgements that come late.

**`pacing_rate`** is the rate it spaces packets out at: `bw` times the gain, less 1%, a margin Linux keeps so that a queue can drain, so here 49222216 × 0.99. And `cwnd`, 378 segments, is the twice bandwidth × round trip of `cwnd_gain`, with a few more for acknowledgements that come in bunches. BBR's rate is what limits it, not the window: BBR doesn't send a window's worth at once and wait, it sends one packet every so many microseconds. Every ten seconds it also drops to four packets in flight for a moment, **PROBE_RTT**, to measure the round trip with the queue empty again. The same reading for CUBIC:

```console runnable
$ sudo ip netns exec sender iperf3 -c 10.120.0.1 -t 8 -f m -C cubic --cport 6001 > cubic.log &
[1] 1517

$ sleep 4; sudo ip netns exec sender ss -tni sport = :6001 | grep -oE '\b(bbr|cubic) wscale|\bcwnd:[0-9]+|\bssthresh:[0-9]+|pacing_rate [0-9.]+[KMG]?bps'
cubic wscale
cwnd:9
ssthresh:9
pacing_rate 2965760bps

$ wait
[1]+  Done                       sudo ip netns exec sender iperf3 -c 10.120.0.1 -t 8 -f m -C cubic --cport 6001 > cubic.log
```

Nine segments in flight against BBR's 378, and `ssthresh`, where it last cut the window, the same: a loss cut it a moment before. CUBIC has a `pacing_rate` too, which Linux computes for every connection, but sends in bursts unless a qdisc paces it.

## Taking the loss away

Turn the loss off and leave the bottleneck. BBR and CUBIC differ in a way the clean race above hid: what they do to the queue in front of the bottleneck. netem's queue holds 1000 packets, which at 50 Mbit/s take a quarter of a second or more to drain; see how full each leaves it, by pinging alongside a transfer:

```console runnable
$ sudo tc -n sender qdisc change dev eth0 root netem delay 20ms rate 50mbit

$ sudo ip netns exec sender iperf3 -c 10.120.0.1 -t 10 -C cubic > /dev/null & sleep 6; sudo ip netns exec sender ping -c 3 -q 10.120.0.1 | tail -n 1; wait
[1] 1574
rtt min/avg/max/mdev = 341.346/391.011/440.558/40.503 ms
[1]+  Done                       sudo ip netns exec sender iperf3 -c 10.120.0.1 -t 10 -C cubic > /dev/null

$ sudo ip netns exec sender iperf3 -c 10.120.0.1 -t 10 -C bbr > /dev/null & sleep 6; sudo ip netns exec sender ping -c 3 -q 10.120.0.1 | tail -n 1; wait
[1] 1595
rtt min/avg/max/mdev = 41.833/42.397/42.925/0.446 ms
[1]+  Done                       sudo ip netns exec sender iperf3 -c 10.120.0.1 -t 10 -C bbr > /dev/null
```

CUBIC grows until something is lost, and with nothing lost on the way that something is the queue, full: every packet behind it, a ping, a call, a keystroke over SSH, waits a third of a second here. That's **bufferbloat**. BBR sends at the rate the bottleneck drains, and the queue stays nearly empty. *Traffic shaping* fixes the same problem from the other side, with a qdisc such as `fq_codel` that keeps queues short whatever the sender does.

BBR's model is also its weakness. Two BBR connections share a link fairly; a BBR and a CUBIC connection don't: in a short queue BBR takes most of the link, since CUBIC backs off at every loss BBR causes, and in a very long one CUBIC can fill the queue and win. Linux's BBR is the first version; Google runs a third, which reacts to loss and ECN too, and isn't in the kernel yet.

## Choosing: for the machine, a namespace, a route, a socket

Four places choose, from the widest to the narrowest. For the whole machine, the default:

```console runnable
$ sudo sysctl -w net.ipv4.tcp_congestion_control=bbr
net.ipv4.tcp_congestion_control = bbr

$ sysctl net.ipv4.tcp_allowed_congestion_control
net.ipv4.tcp_allowed_congestion_control = reno cubic bbr
```

The default is always allowed too, whatever its module says. Writing a name that isn't loaded loads its module, if it's root that writes. To keep it, the setting goes in `/etc/sysctl.d`, with the module in `/etc/modules-load.d` so it's there before the setting is read; the practice does that. Put it back:

```console runnable
$ sudo sysctl -w net.ipv4.tcp_congestion_control=cubic
net.ipv4.tcp_congestion_control = cubic
```

**For a namespace**: since Linux 4.15 the default is each network namespace's own, so one container can use BBR and the rest CUBIC:

```console runnable
$ sudo ip netns exec sender sysctl -w net.ipv4.tcp_congestion_control=bbr
net.ipv4.tcp_congestion_control = bbr

$ sysctl -n net.ipv4.tcp_congestion_control
cubic

$ sudo ip netns exec sender sh -c 'iperf3 -c 10.120.0.1 -t 2 --cport 6002 > /dev/null & sleep 1; ss -tni sport = :6002 | grep -oE "\b(bbr|cubic) wscale"; wait'
bbr wscale
```

No `-C` this time: the namespace's default chose. **For a route**: `congctl` on a route sets the algorithm for every connection that goes along it, to a far-away office, say, while the rest keep the default. `congctl lock bbr` also stops programs changing it on their sockets:

```console runnable
$ sudo ip -n sender route replace 10.120.0.0/24 dev eth0 congctl cubic

$ sudo ip -n sender route
10.120.0.0/24 dev eth0 scope link congctl cubic
```

`replace` replaced the route the address made, and kept its destination. Connections from `sender` to that network use CUBIC now, though the namespace's default is BBR.

**For one socket**: a program chooses with the socket option `TCP_CONGESTION`, which is what `iperf3 -C` does. An ordinary user may choose only an allowed algorithm. A few lines of Python, as you:

```console runnable
$ sudo sysctl -w net.ipv4.tcp_allowed_congestion_control='reno cubic'
net.ipv4.tcp_allowed_congestion_control = reno cubic

$ python3 -c 'import socket; s = socket.socket(); s.setsockopt(socket.IPPROTO_TCP, socket.TCP_CONGESTION, b"bbr"); print(s.getsockopt(socket.IPPROTO_TCP, socket.TCP_CONGESTION, 16))'
Traceback (most recent call last):
  File "<string>", line 1, in <module>
    import socket; s = socket.socket(); s.setsockopt(socket.IPPROTO_TCP, socket.TCP_CONGESTION, b"bbr"); print(s.getsockopt(socket.IPPROTO_TCP, socket.TCP_CONGESTION, 16))
                                        ~~~~~~~~~~~~^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
PermissionError: [Errno 1] Operation not permitted

$ sudo sysctl -w net.ipv4.tcp_allowed_congestion_control='reno cubic bbr'
net.ipv4.tcp_allowed_congestion_control = reno cubic bbr

$ python3 -c 'import socket; s = socket.socket(); s.setsockopt(socket.IPPROTO_TCP, socket.TCP_CONGESTION, b"bbr"); print(s.getsockopt(socket.IPPROTO_TCP, socket.TCP_CONGESTION, 16))'
b'bbr\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00'
```

Refused, then allowed; reading the option back says which algorithm the socket has, padded to the 16 bytes asked for. Root, or a program with `CAP_NET_ADMIN`, may choose any loaded algorithm, and loads one that isn't. The allowed list can only hold algorithms that are loaded: writing `bbr` into it before the module is there fails, which is the trap in keeping it across a boot.

## Pacing and fq

BBR sends at a rate, a packet at a time; something has to space the packets out. Since Linux 4.13 TCP does it itself, with a timer per connection, and the **`fq`** qdisc, the **fair queue**, does it more cheaply, holding each connection's packets until their time and sharing the link between connections. The pairing was BBR's original requirement and is still the advice:

```console runnable
$ sysctl net.core.default_qdisc
net.core.default_qdisc = fq_codel

$ sudo tc -n sender qdisc replace dev eth0 root fq

$ sudo tc -n sender qdisc show dev eth0
qdisc fq 8003: root refcnt 3 limit 10000p flow_limit 100p buckets 1024 orphan_mask 1023 bands 3 priomap 1 2 2 2 1 2 0 0 1 1 1 1 1 1 1 1 weights 589824 196608 65536 quantum 3028b initial_quantum 15140b low_rate_threshold 550Kbit refill_delay 40ms timer_slack 10us horizon 10s horizon_drop offload_horizon 0us
```

The sender's netem, the pretend bottleneck, is gone, and `fq` is what a real sender's card would have. **`net.core.default_qdisc`** is what a card gets when it comes up with no qdisc chosen; Ubuntu's is `fq_codel`, which keeps queues short but doesn't pace. A machine that sends with BBR sets it to `fq`. It takes effect for cards that come up after it's set, so the usual place is `/etc/sysctl.d`, read at boot; virtual links such as veth and dummy have no queue unless they're given one. `flow_limit 100p` is the most fq holds for one connection, and `horizon 10s` how far ahead a program may schedule a packet.

## ECN

**Explicit congestion notification** lets a router say a queue is filling by marking a packet's header instead of dropping it, and the receiver echoes the mark back, so the sender slows down without losing anything:

```console runnable
$ sysctl net.ipv4.tcp_ecn
net.ipv4.tcp_ecn = 2
```

`2`, the default, accepts ECN when the other end asks for it and doesn't ask; `1` asks, on every connection; `0` never uses it. Some old middleboxes drop packets with the ECN bits set, which is why it isn't asked for by default. DCTCP, in data centres where every switch marks, depends on it.

## Cleaning up

```console runnable
$ sudo ip netns pids receiver | sudo xargs kill

$ sudo ip -all netns delete

$ exit
logout

$ vm stop
```

Deleting the namespaces takes their links, qdiscs and settings with them; `vm stop` throws away the rest, BBR's module and the sysctls included.

## Check yourself

```quiz
id: cc-window
question: "What does the congestion window limit?"
options:
  - text: "How many segments the sender may have sent and not yet had acknowledged, by its guess at what the network can take"
    correct: true
  - text: "How much the receiver can buffer"
  - text: "The size of each segment"
  - text: "How many connections a server accepts"
explain: "The receive window is the receiver's limit; the sender keeps to the smaller of the two."
```

```quiz
id: cc-cubic-loss
question: "Why does CUBIC lose most of its speed on a long path that loses 1% of packets to noise?"
options:
  - text: "It takes every loss for congestion and cuts its window, and can't grow back before the next loss"
    correct: true
  - text: "It resends every packet twice"
  - text: "It stops sending until the loss is repaired"
  - text: "It shrinks the segment size"
explain: "BBR measures delivered bandwidth and the round trip instead, and noise doesn't move either much."
```

```quiz
id: cc-bbr-model
question: "What two things does BBR measure to choose how fast to send?"
options:
  - text: "The bottleneck bandwidth, the most it's seen delivered, and the round trip with no queue, the least it's seen"
    correct: true
  - text: "The loss rate and the receive window"
  - text: "The interface speed and the MTU"
  - text: "The number of other connections and their windows"
explain: "`ss -ti` shows them as `bw` and `mrtt`."
```

```quiz
id: cc-users
question: "Root has loaded `tcp_bbr`. A program running as an ordinary user sets `TCP_CONGESTION` to `bbr` and gets \"Operation not permitted\". What's missing?"
options:
  - text: "bbr in `net.ipv4.tcp_allowed_congestion_control`"
    correct: true
  - text: "bbr as the default in `tcp_congestion_control`"
  - text: "The fq qdisc"
  - text: "Nothing: only root can ever set it"
explain: "Making it the default also allows it, which is another way to the same result."
```

```quiz
id: cc-netns
question: "`ip netns exec web sysctl -w net.ipv4.tcp_congestion_control=bbr` runs. Which connections use BBR?"
options:
  - text: "New connections made in the namespace web, unless they or their route choose another"
    correct: true
  - text: "Every new connection on the machine"
  - text: "Connections already open in web"
  - text: "None, until the machine reboots"
explain: "Since Linux 4.15 the default is per network namespace."
```

```quiz
id: cc-boot
question: "`/etc/sysctl.d/90-cc.conf` sets `net.ipv4.tcp_allowed_congestion_control = reno cubic bbr`, and after a reboot the setting hasn't taken. Why, most likely?"
options:
  - text: "tcp_bbr wasn't loaded when it was read; it needs to be in /etc/modules-load.d"
    correct: true
  - text: "sysctl.d isn't read at boot"
  - text: "The allowed list can't include the default"
  - text: "It must be set inside every namespace"
explain: "The allowed list can only name loaded algorithms; systemd loads modules-load.d before it applies sysctl.d."
```

```quiz
id: cc-bloat
question: "A CUBIC upload fills a link with a deep queue, and pings in the meantime take 270 ms instead of 40. What is this called, and what keeps the queue short?"
options:
  - text: "Bufferbloat; an algorithm like BBR that doesn't fill the queue, or a qdisc like fq_codel at the bottleneck"
    correct: true
  - text: "Packet loss; a bigger queue"
  - text: "Head-of-line blocking; more connections"
  - text: "Slow start; a larger initial window"
explain: "A loss-based algorithm grows until something is lost, and with nothing else lost that's the queue, full."
```

```quiz
id: cc-route
question: "What does `ip route replace 10.9.0.0/16 via 10.0.0.1 congctl lock bbr` do?"
options:
  - text: "Connections along that route use BBR, and programs can't change it on their sockets"
    correct: true
  - text: "Only root's connections use BBR"
  - text: "It loads tcp_bbr and makes it the default"
  - text: "It limits the route's bandwidth"
explain: "Without `lock`, the route chooses and a program may still choose another."
```

```quiz
id: cc-fq
question: "Why is BBR usually paired with `net.core.default_qdisc = fq`?"
options:
  - text: "BBR sends at a rate, and fq spaces each connection's packets out to it, cheaply"
    correct: true
  - text: "BBR doesn't work at all without fq"
  - text: "fq drops packets so BBR can measure loss"
  - text: "fq turns on ECN"
explain: "Since 4.13 TCP can pace by itself, but fq does it more cheaply and shares the link between flows."
```

## The commands

| Command | What it does |
| --- | --- |
| `sysctl net.ipv4.tcp_congestion_control` | The default algorithm, per namespace |
| `sysctl net.ipv4.tcp_available_congestion_control` | The algorithms loaded |
| `sysctl net.ipv4.tcp_allowed_congestion_control` | The ones ordinary users may choose |
| `modprobe tcp_bbr`, `/etc/modules-load.d/` | Loads an algorithm, now or at boot |
| `iperf3 -c HOST -C bbr` | A test with a chosen algorithm |
| `ss -ti` | A connection's algorithm and state: `cwnd`, `ssthresh`, `bbr:(bw,mrtt,...)`, `pacing_rate` |
| `ip route ... congctl [lock] ALG` | The algorithm for connections along a route |
| `setsockopt(TCP_CONGESTION)` | The algorithm for one socket |
| `sysctl net.core.default_qdisc`, `tc qdisc replace dev D root fq` | The qdisc new interfaces get, and fq on one |
| `sysctl net.ipv4.tcp_ecn` | Whether TCP asks for, or accepts, ECN |

```mistakes
- **Taking a loss for congestion on a lossy link.** CUBIC does; on noisy, long paths BBR is far faster.
- **Allowing an algorithm that isn't loaded.** The write fails, and at boot it fails quietly unless the module is in `modules-load.d`.
- **Thinking loading a module allows it.** Root's choice; users need the allowed list.
- **Setting the default and expecting open connections to change.** The algorithm is chosen when a connection starts.
- **Changing `default_qdisc` and expecting interfaces that are up to change.** It applies to qdiscs made after it; replace the qdisc, or set it at boot.
- **Switching a shared link to BBR and calling it free.** It shares badly with CUBIC, and resends more.
```

## Practice

Run these in the virtual machine. Each setup stops it first, so that the first check boots it. Make the change in a `vm` shell with `sudo`, or from the node with `vm run`, which runs a command as root in the machine.

```task
id: cc-default
title: BBR for the whole machine
goal: |
  Make BBR the congestion control of the virtual machine, with `fq` as the qdisc new interfaces get, for good: both from files in `/etc/sysctl.d`, with BBR's module loaded at boot.

  The check reboots it, and reads the connection the check itself makes.
setup: |
  vm stop
  vm run 'rm -f /etc/sysctl.d/90-bbr.conf /etc/modules-load.d/bbr.conf'
hints:
  - '`net.ipv4.tcp_congestion_control` and `net.core.default_qdisc`.'
  - 'A line `tcp_bbr` in a file in `/etc/modules-load.d`.'
checks:
  - name: after a reboot, BBR and fq are the defaults, and an SSH connection uses BBR
    run: |
      vm reboot && vm run 'sysctl -n net.ipv4.tcp_congestion_control net.core.default_qdisc; ss -tniH state established "( sport = :22 )" | grep -oE "\b(bbr|cubic|reno)\b" | sort -u'
    expect: |
      bbr
      fq
      bbr
    timeout: 300
solution: |
  vm run "echo tcp_bbr > /etc/modules-load.d/bbr.conf && printf '%s\n' 'net.core.default_qdisc = fq' 'net.ipv4.tcp_congestion_control = bbr' > /etc/sysctl.d/90-bbr.conf && sysctl --system > /dev/null"
```

```task
id: cc-allowed
title: Let users choose BBR
goal: |
  In the virtual machine, `/usr/local/bin/cc-try` is a small program that asks for BBR on a socket and prints what it got. Run as an ordinary user, it fails. Let ordinary users choose BBR, for good, while the machine's default stays CUBIC.

  The check reboots it, and runs `cc-try` as learner.
setup: |
  vm stop
  vm run "rm -f /etc/sysctl.d/90-cc.conf /etc/modules-load.d/bbr.conf; printf '%s\n' '#!/usr/bin/python3' 'import socket' 's = socket.socket()' 's.setsockopt(socket.IPPROTO_TCP, socket.TCP_CONGESTION, b\"bbr\")' 'print(s.getsockopt(socket.IPPROTO_TCP, socket.TCP_CONGESTION, 16).decode().strip(chr(0)))' > /usr/local/bin/cc-try && chmod 755 /usr/local/bin/cc-try"
hints:
  - 'Run `cc-try` as learner first, and read the error.'
  - '`net.ipv4.tcp_allowed_congestion_control`, in a file in `/etc/sysctl.d`.'
  - 'The allowed list can only name a loaded algorithm, and `sysctl.d` is read at boot after `/etc/modules-load.d`.'
checks:
  - name: after a reboot, learner gets BBR, and the default is still CUBIC
    run: |
      vm reboot && vm run 'su learner -c cc-try 2>&1 | tail -n 1; sysctl -n net.ipv4.tcp_congestion_control'
    expect: |
      bbr
      cubic
    timeout: 300
solution: |
  vm run 'su learner -c cc-try'
  vm run "echo tcp_bbr > /etc/modules-load.d/bbr.conf && modprobe tcp_bbr && echo 'net.ipv4.tcp_allowed_congestion_control = reno cubic bbr' > /etc/sysctl.d/90-cc.conf && sysctl -p /etc/sysctl.d/90-cc.conf"
```

```task
id: cc-namespace
title: One namespace on BBR
goal: |
  In the virtual machine, the network namespace `wan` holds a service that sends across an ocean. Make new connections made in `wan` use BBR, while the rest of the machine stays on CUBIC.
setup: |
  vm stop
  vm run 'ip netns add wan && ip -n wan link set lo up'
hints:
  - 'The default algorithm is each namespace''s own.'
  - '`ip netns exec wan sysctl -w ...`'
checks:
  - name: wan uses BBR, the machine CUBIC
    run: |
      vm run 'ip netns exec wan sysctl -n net.ipv4.tcp_congestion_control; sysctl -n net.ipv4.tcp_congestion_control'
    expect: |
      bbr
      cubic
    timeout: 300
  - name: a connection made in wan uses BBR
    run: |
      vm run 'ip netns exec wan python3 -c "import socket; s = socket.socket(); print(s.getsockopt(socket.IPPROTO_TCP, socket.TCP_CONGESTION, 16).decode().strip(chr(0)))"'
    expect: bbr
    timeout: 300
solution: |
  vm run 'ip netns exec wan sysctl -w net.ipv4.tcp_congestion_control=bbr'
```
