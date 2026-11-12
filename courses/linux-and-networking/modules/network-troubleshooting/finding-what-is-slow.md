---
id: finding-what-is-slow
title: "Finding what is slow"
summary: "Start from the `curl -w` times of a slow request and find the part that is slow: a hop that adds delay with `ping` and `mtr`, a link that is slow one way with `iperf3` and `-R`, loss with `ping -q` and the counters of `netstat -s` and `tc -s`, and a program that does not keep up from the queues in `ss` and `netstat`. Watch what crosses a router with `iptraf-ng` in the background."
minutes: 50
objectives:
  - Turn the `curl -w` times of a slow request into the place to look, whether the resolver, the path, the server or the transfer
  - Find the hop where the round trip grows with `ping` and `mtr`, and tell the network's round trip from a server's work with `ss -ti`
  - Measure throughput both ways with `iperf3` and `-R`, and find a shaper or a lossy queue in `tc -s qdisc`
  - Tell a slow reader from a slow network by the `Recv-Q` and `Send-Q` of `ss` and `netstat`
  - Read connections, listeners, counters, interfaces and routes with `netstat`, and name the newer command for each
  - Log what crosses an interface with `iptraf-ng -B -L`, and read its log
sources:
  - title: "curl(1): -w, --write-out"
    url: https://curl.se/docs/manpage.html#-w
  - title: "ss(8)"
    url: https://man7.org/linux/man-pages/man8/ss.8.html
  - title: "netstat(8)"
    url: https://man7.org/linux/man-pages/man8/netstat.8.html
  - title: "iperf3: invoking iperf3"
    url: https://software.es.net/iperf/invoking.html
  - title: "iptraf-ng(8)"
    url: https://manpages.ubuntu.com/manpages/noble/man8/iptraf-ng.8.html
  - title: "mtr(8)"
    url: https://manpages.ubuntu.com/manpages/noble/man8/mtr.8.html
  - title: "tc-netem(8)"
    url: https://man7.org/linux/man-pages/man8/tc-netem.8.html
  - title: "tc-tbf(8)"
    url: https://man7.org/linux/man-pages/man8/tc-tbf.8.html
resources:
  - title: "Everything curl: --write-out"
    url: https://everything.curl.dev/usingcurl/verbose/writeout.html
    kind: guide
    note: "Every variable `-w` knows, with the timings in the order a transfer reaches them."
  - title: "iperf3 FAQ"
    url: https://software.es.net/iperf/faq.html
    kind: docs
    note: "Why a test is slower than the link, what `-P`, `-w` and `-R` change, and how to read the `Retr` column."
  - title: "Brendan Gregg: The USE Method"
    url: https://www.brendangregg.com/usemethod.html
    kind: article
    note: "A checklist for any slow system: for each resource, its utilization, its saturation and its errors. The network part maps onto the counters of this lesson."
---

## Slow is a time

*It is slow* is the hardest report to work with, as nothing fails and every command works. The way in is to measure the time and split it, as *Testing services by hand* did with `curl -w`. Each part of a request is spent in a different place, and has its own tools:

| Part | Spent in | Look at |
|---|---|---|
| Name lookup | The resolver and the name servers | *Name resolution failures* |
| Connection | One round trip, the SYN and its answer: the network | `ping`, `mtr` |
| First byte | The request going out, the server's work, and the answer's first packet coming back | The server, and `ss -ti` for the round trip |
| Transfer | The bytes, at the rate the path and both ends allow | `iperf3`, `tc -s qdisc`, `ss` queues |

This lesson builds a path, slows it down a part at a time, as a fault would, and finds each with the tool for that part. *Loss and retransmission* and *Traffic shaping* made these faults with `tc`; here you are on the other side, finding them.

## The lab

A client `cl`, two routers `r1` and `r2`, and a server `srv`, in a row:

```console runnable
$ mkdir -p ~/lab/network-troubleshooting/slow; cd ~/lab/network-troubleshooting/slow
```

The server has three pages: one that answers at once, one that works for a second first, and a big one:

```sh runnable
cat > app.py <<'EOF'
# app.py ADDRESS: a web server with three pages: / answers at once, /slow
# after a second of work, and /big is five megabytes long
import sys, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

big = bytes(5 * 1024 * 1024)

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/slow":
            time.sleep(1)
        data = big if self.path == "/big" else b"hello from srv\n"
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *args):
        pass

ThreadingHTTPServer((sys.argv[1], 80), Handler).serve_forever()
EOF
```

```sh runnable
cat > lab.sh <<'EOF'
# lab.sh: builds the path cl, r1, r2 and srv, and starts app.py and an iperf3
# server on srv
for n in cl r1 r2 srv; do
  sudo ip netns add $n
  sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1 net.ipv4.icmp_ratelimit=0
  sudo ip -n $n link set lo up
done
sudo ip -n cl link add eth0 type veth peer name eth0 netns r1
sudo ip -n r1 link add eth1 type veth peer name eth0 netns r2
sudo ip -n r2 link add eth1 type veth peer name eth0 netns srv
sudo ip -n cl addr add 10.157.1.2/24 dev eth0; sudo ip -n r1 addr add 10.157.1.1/24 dev eth0
sudo ip -n r1 addr add 10.157.2.1/24 dev eth1; sudo ip -n r2 addr add 10.157.2.2/24 dev eth0
sudo ip -n r2 addr add 10.157.3.1/24 dev eth1; sudo ip -n srv addr add 10.157.3.10/24 dev eth0
for l in cl:eth0 r1:eth0 r1:eth1 r2:eth0 r2:eth1 srv:eth0; do sudo ip -n ${l%:*} link set ${l#*:} up; done
sudo ip -n cl route add default via 10.157.1.1
sudo ip -n r1 route add 10.157.3.0/24 via 10.157.2.2
sudo ip -n r2 route add 10.157.1.0/24 via 10.157.2.1
sudo ip -n srv route add default via 10.157.3.1
for r in r1 r2; do sudo ip netns exec $r sysctl -q -w net.ipv4.ip_forward=1; done
sudo setsid -f ip netns exec srv python3 app.py 10.157.3.10 < /dev/null > /dev/null 2>&1
sudo setsid -f ip netns exec srv iperf3 -s -B 10.157.3.10 < /dev/null > /dev/null 2>&1
i=0; until [ "$(sudo ip netns exec srv ss -Htln | wc -l)" -ge 2 ]; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
EOF
```

`${l%:*}` is the part of `cl:eth0` before the colon, the namespace, and `${l#*:}` the part after it, the interface. The routers keep `icmp_ratelimit=0`, so that `mtr` gets an answer for every probe, as in *Reachability*. Last, the times of *Testing services by hand* for `curl -w`, this time in a file: **`-w @FILE`** reads the format from FILE. `curl` leaves out the file's line ends, so each line ends with `\n`:

```sh runnable
cat > times.txt <<'EOF'
lookup:     %{time_namelookup}\n
connect:    %{time_connect}\n
first byte: %{time_starttransfer}\n
total:      %{time_total}\n
EOF
```

```console runnable
$ sh lab.sh

$ sudo ip netns exec cl curl -s -o /dev/null -w @times.txt http://10.157.3.10/
lookup:     0.000054
connect:    0.000236
first byte: 0.001219
total:      0.001265
```

Each time counts from the start, so a part is the difference between two neighbours, and the whole request took about a millisecond. `lookup` is close to nothing, as there was no name to look up. The other two pages, as the times to compare with once the faults are in:

```console runnable
$ sudo ip netns exec cl curl -s -o /dev/null -w @times.txt http://10.157.3.10/slow
lookup:     0.000019
connect:    0.000100
first byte: 1.003465
total:      1.003566

$ sudo ip netns exec cl curl -s -o /dev/null -w @times.txt http://10.157.3.10/big
lookup:     0.000013
connect:    0.000147
first byte: 0.000727
total:      0.002606
```

`/slow` connects as fast as `/` and waits a second for the first byte, the server's work. `/big` takes its time after the first byte, five megabytes at the rate of the path, which is fast.

## A slow hop

Now the fault: `r2` queues every packet it sends to `srv` for 100 ms, as a congested or very long link would.

```console runnable
$ sudo tc -n r2 qdisc add dev eth1 root netem delay 100ms

$ sudo ip netns exec cl curl -s -o /dev/null -w @times.txt http://10.157.3.10/
lookup:     0.000018
connect:    0.101815
first byte: 0.204157
total:      0.204248
```

`connect` is a tenth of a second, one round trip, and `first byte` a tenth after it, the request's round trip: a delay in the network shows in every part, one round trip at a time. Which hop adds it? `ping` each one, from the near end:

```console runnable
$ for a in 10.157.1.1 10.157.2.2 10.157.3.1 10.157.3.10; do echo "$a: $(sudo ip netns exec cl ping -c 3 -i 0.2 -q $a | tail -n 1)"; done
10.157.1.1: rtt min/avg/max/mdev = 0.037/0.056/0.083/0.019 ms
10.157.2.2: rtt min/avg/max/mdev = 0.089/0.100/0.116/0.011 ms
10.157.3.1: rtt min/avg/max/mdev = 0.053/0.066/0.085/0.013 ms
10.157.3.10: rtt min/avg/max/mdev = 100.101/102.556/106.942/3.108 ms
```

`-q` prints the summary alone, and its last line is the round trip, as minimum, average, maximum and mean deviation. `r1`, `r2`, and even `r2`'s address on the link towards `srv`, `10.157.3.1`, are fast: `r2` answers for its own addresses itself, and nothing it answers waits in `eth1`'s queue. `srv` is slow. `mtr` does the same in one report:

```console runnable
$ sudo ip netns exec cl mtr -r -n -c 3 10.157.3.10
Start: 2026-10-31T08:19:15+0000
HOST: node1                       Loss%   Snt   Last   Avg  Best  Wrst StDev
  1.|-- 10.157.1.1                 0.0%     3    0.1   0.1   0.1   0.1   0.0
  2.|-- 10.157.2.2                 0.0%     3    0.1   0.1   0.1   0.1   0.0
  3.|-- 10.157.3.10                0.0%     3  102.1 102.4 100.9 104.1   1.6
```

The round trip jumps at hop 3, and every hop after a jump keeps it: the delay is between hop 2 and hop 3, on the link from `r2` to `srv`, or in `srv`. A jump at one hop that the next hops do not have is not delay on the path. It is a router slow to answer for itself, as *Reachability* showed. The queue is on `r2`, and its counters say what it holds:

```console runnable
$ for r in r1 r2; do echo "== $r"; sudo tc -n $r qdisc show | grep -v noqueue; done
== r1
== r2
qdisc netem 80a3: dev eth1 root refcnt 5 limit 1000 delay 100ms seed 16329521646551592933

$ sudo tc -n r2 -s qdisc show dev eth1
qdisc netem 80a3: root refcnt 5 limit 1000 delay 100ms seed 16329521646551592933
 Sent 1097 bytes 13 pkt (dropped 0, overlimits 0 requeues 0)
 backlog 0b 0p requeues 0
```

A veth has no queue of its own, `noqueue`, and the loop leaves those lines out: the one queue left is the fault. TCP measures the round trip too, on every acknowledgement, and `ss -ti` shows it for a connection while it is open. Ask for `/slow` in the background and read the connection during its second of work:

```console runnable
$ sudo ip netns exec cl sh -c 'curl -s -o /dev/null http://10.157.3.10/slow & sleep 0.6; ss -tin dst 10.157.3.10; wait'
State               Recv-Q               Send-Q                               Local Address:Port                                Peer Address:Port
ESTAB               0                    0                                       10.157.1.2:36224                                10.157.3.10:80
	 cubic wscale:7,7 rto:303 rtt:100.771/38.029 mss:1448 pmtu:1500 rcvmss:536 advmss:1448 cwnd:10 bytes_sent:79 bytes_acked:80 segs_out:3 segs_in:2 data_segs_out:1 send 1149537bps lastsnd:501 lastrcv:501 lastack:399 pacing_rate 2299056bps delivery_rate 113784bps delivered:2 app_limited busy:102ms rcv_space:14480 rcv_ssthresh:64088 minrtt:100.624 snd_wnd:65152 rcv_wnd:64256
```

**`rtt:`** is the smoothed round trip and its variation, in milliseconds, and **`minrtt:`** the shortest seen: about 100 ms, the delay. The kernel acknowledges each packet on its own, without waiting for the program, so a server's work does not show in `rtt`. Take the delay away, and ask again:

```console runnable
$ sudo tc -n r2 qdisc del dev eth1 root

$ sudo ip netns exec cl sh -c 'curl -s -o /dev/null http://10.157.3.10/slow & sleep 0.6; ss -tin dst 10.157.3.10; wait'
State               Recv-Q               Send-Q                               Local Address:Port                                Peer Address:Port
ESTAB               0                    0                                       10.157.1.2:36226                                10.157.3.10:80
	 cubic wscale:7,7 rto:201 rtt:0.032/0.017 mss:1448 pmtu:1500 rcvmss:536 advmss:1448 cwnd:10 bytes_sent:79 bytes_acked:80 segs_out:3 segs_in:2 data_segs_out:1 send 3620000000bps lastsnd:600 lastrcv:600 lastack:600 pacing_rate 7183875968bps delivery_rate 891076920bps delivered:2 app_limited rcv_space:14480 rcv_ssthresh:64088 minrtt:0.013 snd_wnd:65152 rcv_wnd:64256
```

A fraction of a millisecond, for a request that still takes a second: a slow first byte with a short `rtt` is the server.

## Slow one way

Next, `r1` holds what it sends to `r2` to 20 Mbit/s, as a shaper or a slow uplink would:

```console runnable
$ sudo tc -n r1 qdisc add dev eth1 root tbf rate 20mbit burst 32kb latency 50ms
```

**`iperf3`** measures throughput: a server, `iperf3 -s`, on `srv` since `lab.sh` started it, and a client that sends to it for `-t` seconds:

```console runnable
$ sudo ip netns exec cl iperf3 -c 10.157.3.10 -t 2
Connecting to host 10.157.3.10, port 5201
[  5] local 10.157.1.2 port 37040 connected to 10.157.3.10 port 5201
[ ID] Interval           Transfer     Bitrate         Retr  Cwnd
[  5]   0.00-1.00   sec  2.62 MBytes  22.0 Mbits/sec    6    124 KBytes
[  5]   1.00-2.00   sec  2.12 MBytes  17.8 Mbits/sec    0    144 KBytes
- - - - - - - - - - - - - - - - - - - - - - - - -
[ ID] Interval           Transfer     Bitrate         Retr
[  5]   0.00-2.00   sec  4.75 MBytes  19.9 Mbits/sec    6            sender
[  5]   0.00-2.06   sec  4.62 MBytes  18.8 Mbits/sec                  receiver

iperf Done.
```

A line a second, then the totals: `sender` is what the client sent, `receiver` what the server got, and `Retr` the segments TCP sent again. About 20 Mbit/s. **`-R`**, reverse, has the server send and the client receive, the other direction on the same path:

```console runnable
$ sudo ip netns exec cl iperf3 -c 10.157.3.10 -t 2 -R | grep -E 'sender|receiver'
[  5]   0.00-2.00   sec  8.98 GBytes  38.5 Gbits/sec    0            sender
[  5]   0.00-2.00   sec  8.97 GBytes  38.5 Gbits/sec                  receiver

$ sudo ip netns exec cl curl -s -o /dev/null -w @times.txt http://10.157.3.10/big
lookup:     0.000013
connect:    0.000077
first byte: 0.000428
total:      0.001280
```

Gigabits from `srv` to `cl`, and `/big`, a download, is fast. Uploads are slow and downloads are not: a test in one direction would have found no fault, or blamed the whole path. The queues on the way:

```console runnable
$ for r in r1 r2; do echo "== $r"; sudo tc -n $r qdisc show | grep -v noqueue; done
== r1
qdisc tbf 80a4: dev eth1 root refcnt 5 rate 20Mbit burst 32Kb lat 50ms
== r2

$ sudo tc -n r1 -s qdisc show dev eth1
qdisc tbf 80a4: root refcnt 5 rate 20Mbit burst 32Kb lat 50ms
 Sent 10286835 bytes 79840 pkt (dropped 1, overlimits 226012 requeues 0)
 backlog 0b 0p requeues 0
```

`tbf` at 20 Mbit on `r1`'s `eth1`, the way from `cl` to `srv`. **`overlimits`** counts the times a packet had to wait for the rate, and `dropped` the packets the queue had no room for, which TCP then sends again. A queue whose `overlimits` grows while the transfer runs is the one holding it back.

```console runnable
$ sudo tc -n r1 qdisc del dev eth1 root
```

## Loss

Last on the network, `r2` loses 5% of what it sends to `srv`:

```console runnable
$ sudo tc -n r2 qdisc add dev eth1 root netem loss 5%

$ sudo ip netns exec cl ping -c 100 -i 0.01 -q 10.157.3.10 | tail -n 2
100 packets transmitted, 93 received, 7% packet loss, time 1188ms
rtt min/avg/max/mdev = 0.010/0.042/0.111/0.024 ms
```

A hundred pings, ten milliseconds apart, and the summary's `packet loss`: around 5%, since each packet is lost by chance. Loss is what TCP's throughput suffers from most, as *Loss and retransmission* measured:

```console runnable
$ sudo ip netns exec cl iperf3 -c 10.157.3.10 -t 2 | grep -E 'sender|receiver'
[  5]   0.00-2.01   sec   146 MBytes   610 Mbits/sec  5529            sender
[  5]   0.00-2.01   sec   146 MBytes   608 Mbits/sec                  receiver

$ sudo ip netns exec cl netstat -st | grep -i retrans
    5537 segments retransmitted
    TCPLostRetransmit: 212
    5359 fast retransmits
    167 retransmits in slow start
    TCPSynRetrans: 1
```

A fraction of the gigabits, and thousands of segments in `Retr`. **`netstat -s`** prints the counters of each protocol, `-t` those of TCP, and `segments retransmitted` is the count for the whole namespace since it was made. Where the packets were lost, the interface does not say:

```console runnable
$ sudo ip netns exec r2 ip -s link show eth1
12: eth1@if11: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc netem state UP mode DEFAULT group default qlen 1000
    link/ether 96:02:e7:fc:8b:ac brd ff:ff:ff:ff:ff:ff link-netns srv
    RX:  bytes packets errors dropped  missed   mcast
    9657624049  154160      0       0       0       0
    TX:  bytes packets errors dropped carrier collsns
     163342565   86038      0       0       0       0

$ sudo tc -n r2 -s qdisc show dev eth1
qdisc netem 80a5: root refcnt 5 limit 1000 loss 5% seed 3144361574620346664
 Sent 159613109 bytes 105562 pkt (dropped 463, overlimits 0 requeues 0)
 backlog 0b 0p requeues 0
```

No errors and no drops on the interface: the packets were lost in the queue, before they reached the interface, and the queue counts them, `dropped`. A queue that is full drops in the same place. The interface's own `errors` and `dropped` are for what the interface could not send or receive: on real hardware, a bad cable or a card that runs out of buffers.

```console runnable
$ sudo tc -n r2 qdisc del dev eth1 root
```

## A reader that does not keep up

The network can be fast and a program slow. `curl --limit-rate` reads at most 100 KB a second, as a busy program would:

```console runnable
$ sudo ip netns exec cl sh -c 'curl -s --limit-rate 100k -o /dev/null http://10.157.3.10/big & sleep 1; ss -tn; ip netns exec srv ss -tn; kill $!'
State               Recv-Q               Send-Q                               Local Address:Port                                Peer Address:Port
ESTAB               41264                0                                       10.157.1.2:33622                                10.157.3.10:80
State               Recv-Q               Send-Q                               Local Address:Port                               Peer Address:Port
ESTAB               0                    664632                                 10.157.3.10:80                                   10.157.1.2:33622
```

Two lines, the connection seen from each end. **`Recv-Q`** on an open connection is the bytes that arrived and the program has not read yet, and **`Send-Q`** the bytes the program wrote that the other end has not acknowledged yet. `cl`'s `Recv-Q` holds data: it is there, and `curl` is slow to take it. The server can send only as much as `cl` has room for, and `srv`'s `Send-Q` fills behind it. The numbers change from one look to the next, as `curl` reads a little at a time, so look more than once. The rule:

| `Recv-Q` at the receiver | `Send-Q` at the sender | The bottleneck |
|---|---|---|
| Holds data | Holds data | The receiving program, which does not read |
| Empty | Holds data | The network: the data is on its way, or lost |
| Empty | Empty | The sending program, which has nothing to send |

## netstat

`netstat`, of the old **net-tools**, shows the same sockets as `ss`, and more. It reads `/proc/net` file by file, and is slow on a machine with many sockets, so the newer tools replaced it; it is on many machines still, and in many scripts. The slow reader again:

```console runnable
$ sudo ip netns exec cl sh -c 'curl -s --limit-rate 100k -o /dev/null http://10.157.3.10/big & sleep 1; netstat -tn; kill $!'
Active Internet connections (w/o servers)
Proto Recv-Q Send-Q Local Address           Foreign Address         State
tcp        0      0 10.157.1.2:37034        10.157.3.10:5201        TIME_WAIT
tcp    84648      0 10.157.1.2:33634        10.157.3.10:80          ESTABLISHED
tcp        0      0 10.157.1.2:37050        10.157.3.10:5201        TIME_WAIT
tcp        0      0 10.157.1.2:55852        10.157.3.10:80          TIME_WAIT
tcp        0      0 10.157.1.2:38254        10.157.3.10:5201        TIME_WAIT
```

Data in `Recv-Q` again, and `netstat` lists the closed connections in `TIME_WAIT` as well, which `ss -tn` left out. `-t` is TCP, `-n` numbers instead of names, as for `ss`. The listeners, with their programs, and the interfaces and routes:

```console runnable
$ sudo ip netns exec srv netstat -ltnp
Active Internet connections (only servers)
Proto Recv-Q Send-Q Local Address           Foreign Address         State       PID/Program name
tcp        0      0 10.157.3.10:5201        0.0.0.0:*               LISTEN      399580/iperf3
tcp        0      0 10.157.3.10:80          0.0.0.0:*               LISTEN      399575/python3

$ sudo ip netns exec cl netstat -i
Kernel Interface table
Iface             MTU    RX-OK RX-ERR RX-DRP RX-OVR    TX-OK TX-ERR TX-DRP TX-OVR Flg
eth0             1500   154225      0      0 0         86468      0      0      0 BMRU
lo              65536        0      0      0 0             0      0      0      0 LRU

$ sudo ip netns exec cl netstat -rn
Kernel IP routing table
Destination     Gateway         Genmask         Flags   MSS Window  irtt Iface
0.0.0.0         10.157.1.1      0.0.0.0         UG        0 0          0 eth0
10.157.1.0      0.0.0.0         255.255.255.0   U         0 0          0 eth0
```

`-i` is a table of the interfaces, with packets received and sent, `RX-OK` and `TX-OK`, and the errors, drops and overruns of each; `Flg` is `B` broadcast, `M` multicast, `R` running, `U` up, `L` loopback. `-rn` is the routing table, with the mask in its own column, and `UG` for a route through a gateway.

| netstat | Newer | Shows |
|---|---|---|
| `netstat -tn` | `ss -tn` | TCP connections |
| `netstat -ltnp` | `ss -ltnp` | Listening TCP sockets, with their programs |
| `netstat -an` | `ss -an` | Every socket |
| `netstat -s` | `nstat -az` | Each protocol's counters |
| `netstat -i` | `ip -s link` | Each interface's counters |
| `netstat -rn` | `ip route` | The routing table |

## iptraf-ng

`iptraf-ng` watches an interface and counts what crosses it, connection by connection. With no options it is a full-screen program with menus; **`-B`** runs it in the background instead, writing to the log that **`-L`** names. The log's name needs a path, here an absolute one, or the log goes to `/var/log/iptraf-ng`. **`-i IFACE`** is its IP traffic monitor. On `r1`, in the middle of the path:

```console runnable
$ sudo ip netns exec r1 iptraf-ng -i eth1 -B -L "$PWD/r1.log"; sleep 1

$ sudo ip netns exec cl curl -s -o /dev/null http://10.157.3.10/big; sudo ip netns exec cl iperf3 -c 10.157.3.10 -t 1 > /dev/null; sudo ip netns exec cl ping -c 2 -q 10.157.3.10 > /dev/null
```

A background `iptraf-ng` stops on the signal `USR2`, and writes the end of its log as it goes:

```console runnable
$ sudo pkill -USR2 -x iptraf-ng; while pgrep -x iptraf-ng > /dev/null; do sleep 0.2; done

$ cat r1.log
Sat Oct 31 08:19:40 2026; ******** IP traffic monitor started ********
Sat Oct 31 08:19:41 2026; TCP; eth1; 60 bytes; from 10.157.1.2:33644 to 10.157.3.10:80; first packet (SYN)
Sat Oct 31 08:19:41 2026; TCP; eth1; 60 bytes; from 10.157.3.10:80 to 10.157.1.2:33644; first packet (SYN)
Sat Oct 31 08:19:41 2026; TCP; eth1; 52 bytes; from 10.157.1.2:33644 to 10.157.3.10:80; FIN sent; 95 packets, 5026 bytes, avg flow rate     40.21 kbps
Sat Oct 31 08:19:41 2026; TCP; eth1; 52 bytes; from 10.157.3.10:80 to 10.157.1.2:33644; FIN acknowleged
Sat Oct 31 08:19:41 2026; TCP; eth1; 52 bytes; from 10.157.3.10:80 to 10.157.1.2:33644; FIN sent; 97 packets, 5248049 bytes, avg flow rate  41984.39 kbps
Sat Oct 31 08:19:41 2026; TCP; eth1; 60 bytes; from 10.157.1.2:38278 to 10.157.3.10:5201; first packet (SYN)
Sat Oct 31 08:19:41 2026; TCP; eth1; 60 bytes; from 10.157.3.10:5201 to 10.157.1.2:38278; first packet (SYN)
Sat Oct 31 08:19:41 2026; TCP; eth1; 60 bytes; from 10.157.1.2:38286 to 10.157.3.10:5201; first packet (SYN)
Sat Oct 31 08:19:41 2026; TCP; eth1; 60 bytes; from 10.157.3.10:5201 to 10.157.1.2:38286; first packet (SYN)
Sat Oct 31 08:19:42 2026; TCP; eth1; 52 bytes; from 10.157.1.2:38286 to 10.157.3.10:5201; FIN sent; 160559 packets, 7053469113 bytes, avg flow rate  56427.75 Mbps
Sat Oct 31 08:19:42 2026; TCP; eth1; 52 bytes; from 10.157.3.10:5201 to 10.157.1.2:38286; FIN acknowleged
Sat Oct 31 08:19:42 2026; TCP; eth1; 52 bytes; from 10.157.3.10:5201 to 10.157.1.2:38286; FIN sent; 86166 packets, 4480640 bytes, avg flow rate  35845.12 kbps
Sat Oct 31 08:19:42 2026; TCP; eth1; 52 bytes; from 10.157.1.2:38278 to 10.157.3.10:5201; FIN sent; 13 packets, 1181 bytes, avg flow rate      9.45 kbps
Sat Oct 31 08:19:42 2026; TCP; eth1; 52 bytes; from 10.157.1.2:38286 to 10.157.3.10:5201; FIN acknowleged
Sat Oct 31 08:19:42 2026; TCP; eth1; 52 bytes; from 10.157.3.10:5201 to 10.157.1.2:38278; FIN acknowleged
Sat Oct 31 08:19:42 2026; TCP; eth1; 52 bytes; from 10.157.3.10:5201 to 10.157.1.2:38278; FIN sent; 13 packets, 1021 bytes, avg flow rate      8.17 kbps
Sat Oct 31 08:19:42 2026; TCP; eth1; 52 bytes; from 10.157.1.2:38278 to 10.157.3.10:5201; FIN acknowleged
Sat Oct 31 08:19:42 2026; ICMP; eth1; 84 bytes; from 10.157.1.2 to 10.157.3.10; echo req
Sat Oct 31 08:19:42 2026; ICMP; eth1; 84 bytes; from 10.157.3.10 to 10.157.1.2; echo rply
Sat Oct 31 08:19:43 2026; ICMP; eth1; 84 bytes; from 10.157.1.2 to 10.157.3.10; echo req
Sat Oct 31 08:19:43 2026; ICMP; eth1; 84 bytes; from 10.157.3.10 to 10.157.1.2; echo rply
Sat Oct 31 08:19:43 2026; ******** IP traffic monitor stopped ********
```

Each TCP connection has a line for its first packet, `SYN`, in each direction, and a line when each side closes, `FIN sent`, with the packets and bytes that direction carried and their average rate. ICMP has a line per packet. The connection to port 80 carried five megabytes one way, the download; the two to 5201 are `iperf3`'s, its control connection and the test, which carried gigabytes in a second. On a router with many users, the connection with the most bytes is the one filling the link. **`-s IFACE`** counts by port instead:

```console runnable
$ sudo ip netns exec r1 iptraf-ng -s eth1 -B -L "$PWD/r1-ports.log"; sleep 1

$ sudo ip netns exec cl curl -s -o /dev/null http://10.157.3.10/big; sudo ip netns exec cl iperf3 -c 10.157.3.10 -t 1 > /dev/null

$ sudo pkill -USR2 -x iptraf-ng; while pgrep -x iptraf-ng > /dev/null; do sleep 0.2; done

$ cat r1-ports.log
Sat Oct 31 08:19:44 2026; ******** TCP/UDP service monitor started ********

*** TCP/UDP traffic log, generated Sat Oct 31 08:19:46 2026

TCP/80: 179 packets, 5252399 bytes total,  42019.19 kbps; 84 packets, 4454 bytes incoming,     35.63 kbps; 95 packets, 5247945 bytes outgoing,  41983.56 kbps


Running time: 1793305202 seconds
Sat Oct 31 08:19:46 2026; ******** TCP/UDP service monitor stopped ********
```

Port 80 alone. The service monitor counts ports below 1024, and others once they are added in its configuration, from the menus, so `iperf3`'s gigabytes on 5201 are not there. The `Running time` line is wrong in this version, counted from 1970.

## Cleaning up

```console runnable
$ for n in cl r1 r2 srv; do sudo ip netns pids $n | xargs -r sudo kill; done

$ sudo ip -all netns delete
```

## Mistakes

- **Saying *the network is slow* before timing the parts.** `curl -w` says whether the time is the lookup, the handshake, the server or the transfer.
- **Measuring one direction.** `iperf3` sends from the client; `-R` measures the other way, and a link can be slow one way only.
- **Taking a jump at one hop for delay.** Delay on the path stays for every hop after it; a jump that the next hops do not have is a router slow to answer.
- **Looking for loss on the interface only.** A queue drops before the interface; `tc -s qdisc` counts those drops, and `ip -s link` does not.
- **Reading a `Recv-Q` that holds data as a slow network.** The data arrived; the program is not reading it. Look more than once, as the queues change from moment to moment.
- **Testing with `iperf3` on a link that people use.** It fills the link for as long as it runs. Keep `-t` short, or limit it with `-b`.
- **Expecting `iptraf-ng -s` to count every port.** It counts ports below 1024 unless told more.
- **Giving `iptraf-ng -L` a name without a path.** The log goes to `/var/log/iptraf-ng`, not to the current folder.

## Check yourself

```quiz
id: fs-own-address
question: "`r2`'s `eth1`, its link to `srv`, delays what it sends by 100 ms. Why is `ping 10.157.3.1`, `r2`'s own address on that link, still fast from `cl`?"
options:
  - "`netem` does not delay ICMP"
  - text: "`r2` answers for its own addresses itself, and its reply goes back out of `eth0`, so nothing crosses `eth1`'s queue"
    correct: true
  - "`ping` measures only the way out"
  - "`10.157.3.1` is answered by `srv`"
explain: "A router queues what it sends, on the interface it sends from. A ping to its address on the far link never leaves through that link, so only the hosts behind the queue are slow."
```

```quiz
id: fs-delay
question: "Every part of a request grows by about 80 ms: `connect` is 0.08 and `first byte` 0.16. What does that point to?"
options:
  - "A slow server"
  - text: "A round trip of 80 ms on the network: the handshake takes one, and the request another"
    correct: true
  - "A slow name server"
  - "A full `Recv-Q`"
explain: "A delay on the path adds itself to every exchange. `ping` and `mtr` then find the hop where it starts."
```

```quiz
id: fs-hop-jump
question: "`mtr -r` shows hop 1 at 0.2 ms, hop 2 at 0.3 ms, hop 3 at 45 ms, and hops 4 and 5 at 46 ms. Where is the delay?"
options:
  - "At hop 2"
  - text: "Between hop 2 and hop 3, or in hop 3: it starts there and stays for every hop after it"
    correct: true
  - "At hop 5, the destination"
  - "Nowhere: `mtr` exaggerates"
explain: "Delay on the path carries on to every later hop. A jump at one hop only, with the next hops fast again, is a router slow to answer for itself."
```

```quiz
id: fs-rtt
question: "During a request that takes three seconds, `ss -ti` on the client shows `rtt:0.4/0.2`. What do you know?"
options:
  - text: "The network's round trip is short, so the three seconds are spent at the other end"
    correct: true
  - "The network is slow"
  - "The connection is losing packets"
  - "The request has not been sent yet"
explain: "TCP measures `rtt` on acknowledgements, which the kernel sends without waiting for the program: a server's work does not show in it."
```

```quiz
id: fs-reverse
question: "`iperf3 -c srv` gets 9.5 Mbit/s, and `iperf3 -c srv -R` gets 940 Mbit/s. What is slow?"
options:
  - "The whole path"
  - text: "The way from the client to `srv`: uploads"
    correct: true
  - "The way from `srv` to the client: downloads"
  - "The `iperf3` server"
explain: "Without `-R` the client sends; with it, the server does. A shaper or a slow link on the way from the client holds one direction back."
```

```quiz
id: fs-qdisc-drops
question: "`ping` shows 5% loss through a router, and `ip -s link` on the router's interfaces shows no drops. Where else do you look?"
options:
  - "Nowhere: the loss is in `ping`"
  - text: "`tc -s qdisc` on the router: a queue drops before the interface, and counts its own drops"
    correct: true
  - "`netstat -rn`"
  - "The router's `Recv-Q`"
explain: "A full queue, a policer or `netem` drops a packet before the interface sends it, and the interface never counts it. `tc -s qdisc` shows `dropped` and `overlimits` for each queue."
```

```quiz
id: fs-queues
question: "During a slow download, `ss -tn` on the client shows a large `Recv-Q`, and on the server a large `Send-Q`. What is slow?"
options:
  - "The network"
  - "The server"
  - text: "The program on the client, which does not read what has arrived"
    correct: true
  - "The name lookup"
explain: "`Recv-Q` is data that arrived and was not read. The client's window fills, and the server's data waits in its `Send-Q` behind it."
```

```quiz
id: fs-iptraf-s
question: "`iptraf-ng -s eth0 -B -L \"$PWD/ports.log\"` ran during a backup on port 8873, and its log lists only TCP/22 and TCP/443. Why?"
options:
  - "The backup did not run"
  - text: "The service monitor counts ports below 1024, and others only once they are added in its configuration"
    correct: true
  - "`-B` leaves out the busiest port"
  - "The log was cut short by `USR2`"
explain: "Use `iptraf-ng -i` for every connection whatever its port, or add the port in the service monitor's configuration."
```

```command
id: fs-reverse-cmd
question: "With `iperf3`, measure the throughput from the server `10.157.3.10` to you, for 5 seconds."
accept:
  - "iperf3 -c 10.157.3.10 -t 5 -R"
  - "iperf3 -c 10.157.3.10 -R -t 5"
  - "iperf3 -R -c 10.157.3.10 -t 5"
pattern: '^(?=.* -c 10\.157\.3\.10(?: |$))(?=.* -t ?5(?: |$))(?=.* -R(?: |$))iperf3(?: (?:-c 10\.157\.3\.10|-t ?5|-R)){3}$'
explain: "`-c` names the server, `-t` the seconds, and `-R` has the server send."
```

```command
id: fs-listen-cmd
question: "With `netstat`, list the listening TCP sockets with numeric addresses and the program of each."
accept:
  - "netstat -ltnp"
  - "netstat -tlnp"
  - "netstat -lntp"
  - "sudo netstat -ltnp"
pattern: '^(?:sudo )?netstat -(?=[ltnp]{4}$)(?!.*(.).*\1)[ltnp]{4}$'
explain: "`-l` listening, `-t` TCP, `-n` numbers, `-p` the program; the same letters as `ss -ltnp`."
```

```command
id: fs-counters-cmd
question: "With `netstat`, print the TCP counters, among them the segments retransmitted."
accept:
  - "netstat -st"
  - "netstat -ts"
  - "netstat -s -t"
  - "netstat -t -s"
pattern: '^netstat (?:-st|-ts|-s -t|-t -s)$'
explain: "`-s` prints each protocol's counters, and `-t` keeps TCP's."
```

```command
id: fs-iptraf-cmd
question: "Start `iptraf-ng`'s IP traffic monitor on `eth1` in the background, logging to `/home/learner/r1.log`."
accept:
  - "iptraf-ng -i eth1 -B -L /home/learner/r1.log"
  - "sudo iptraf-ng -i eth1 -B -L /home/learner/r1.log"
  - "iptraf-ng -B -i eth1 -L /home/learner/r1.log"
pattern: '^(?=.* -i eth1(?: |$))(?=.* -B(?: |$))(?=.* -L /home/learner/r1\.log(?: |$))(?:sudo )?iptraf-ng(?: (?:-i eth1|-B|-L /home/learner/r1\.log)){3}$'
explain: "`-i` the interface, `-B` the background, `-L` the log, with its full path; `kill -USR2` stops it."
```

## Practice

```task
id: fs-hop
title: The slow hop
goal: |
  Every connection from `hp-cl` to the server `10.158.4.10`, three routers away, is slow, though nothing fails. One of the routers, `hp-r1`, `hp-r2` and `hp-r3`, holds the packets in a queue. Find the hop where the round trip grows, and take away the queue that slows it, leaving the routers' other queues as they are.
setup: |
  for n in hp-cl hp-r1 hp-r2 hp-r3 hp-srv; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in hp-cl hp-r1 hp-r2 hp-r3 hp-srv; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1 net.ipv4.icmp_ratelimit=0; sudo ip -n $n link set lo up; done
  sudo ip -n hp-cl link add eth0 type veth peer name eth0 netns hp-r1
  sudo ip -n hp-r1 link add eth1 type veth peer name eth0 netns hp-r2
  sudo ip -n hp-r2 link add eth1 type veth peer name eth0 netns hp-r3
  sudo ip -n hp-r3 link add eth1 type veth peer name eth0 netns hp-srv
  sudo ip -n hp-cl addr add 10.158.1.2/24 dev eth0; sudo ip -n hp-r1 addr add 10.158.1.1/24 dev eth0
  sudo ip -n hp-r1 addr add 10.158.2.1/24 dev eth1; sudo ip -n hp-r2 addr add 10.158.2.2/24 dev eth0
  sudo ip -n hp-r2 addr add 10.158.3.1/24 dev eth1; sudo ip -n hp-r3 addr add 10.158.3.2/24 dev eth0
  sudo ip -n hp-r3 addr add 10.158.4.1/24 dev eth1; sudo ip -n hp-srv addr add 10.158.4.10/24 dev eth0
  for l in hp-cl:eth0 hp-r1:eth0 hp-r1:eth1 hp-r2:eth0 hp-r2:eth1 hp-r3:eth0 hp-r3:eth1 hp-srv:eth0; do sudo ip -n ${l%:*} link set ${l#*:} up; done
  sudo ip -n hp-cl route add default via 10.158.1.1
  sudo ip -n hp-r1 route add default via 10.158.2.2
  sudo ip -n hp-r2 route add 10.158.1.0/24 via 10.158.2.1; sudo ip -n hp-r2 route add 10.158.4.0/24 via 10.158.3.2
  sudo ip -n hp-r3 route add default via 10.158.3.1
  sudo ip -n hp-srv route add default via 10.158.4.1
  for r in hp-r1 hp-r2 hp-r3; do sudo ip netns exec $r sysctl -q -w net.ipv4.ip_forward=1; done
  sudo tc -n hp-r1 qdisc add dev eth1 root sfq
  sudo tc -n hp-r2 qdisc add dev eth0 root netem delay 150ms
  sudo tc -n hp-r3 qdisc add dev eth1 root pfifo limit 1000
hints:
  - '`sudo ip netns exec hp-cl mtr -r -n -c 3 10.158.4.10` shows the round trip to each hop: find the first hop that is slow.'
  - 'A router queues what it sends, on the interface it sends from. `sudo tc -n hp-r2 qdisc show` lists the queues of `hp-r2`, the second hop; the replies from it go out through its `eth0`.'
  - '`sudo tc -n hp-r2 qdisc del dev eth0 root` takes the `netem` queue away.'
checks:
  - name: the server answers in under 20 ms, and the queues on hp-r1 and hp-r3 are still there
    run: |
      r=$(sudo ip netns exec hp-cl ping -c 3 -i 0.2 -q 10.158.4.10 | awk -F / '/^rtt/ {print ($5 < 20 ? "fast" : "slow")}')
      a=$(sudo tc -n hp-r1 qdisc show dev eth1 | awk 'NR == 1 {print $2}'); b=$(sudo tc -n hp-r3 qdisc show dev eth1 | awk 'NR == 1 {print $2}')
      echo "${r:-unreachable}; hp-r1 $a; hp-r3 $b"
    expect: "fast; hp-r1 sfq; hp-r3 pfifo"
solution: |
  sudo ip netns exec hp-cl mtr -r -n -c 3 10.158.4.10
  sudo tc -n hp-r2 qdisc show
  sudo tc -n hp-r2 qdisc del dev eth0 root
```

```task
id: fs-upload
title: Slow uploads
goal: |
  Users of `up-cl` say that sending files to the server `10.158.13.10` is slow, and that fetching them is fine. An `iperf3` server runs on it. Measure both directions, find the queue that holds the slow one back on the routers `up-r1` and `up-r2`, and take it away, leaving the other queues as they are.
setup: |
  for n in up-cl up-r1 up-r2 up-srv; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in up-cl up-r1 up-r2 up-srv; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n up-cl link add eth0 type veth peer name eth0 netns up-r1
  sudo ip -n up-r1 link add eth1 type veth peer name eth0 netns up-r2
  sudo ip -n up-r2 link add eth1 type veth peer name eth0 netns up-srv
  sudo ip -n up-cl addr add 10.158.11.2/24 dev eth0; sudo ip -n up-r1 addr add 10.158.11.1/24 dev eth0
  sudo ip -n up-r1 addr add 10.158.12.1/24 dev eth1; sudo ip -n up-r2 addr add 10.158.12.2/24 dev eth0
  sudo ip -n up-r2 addr add 10.158.13.1/24 dev eth1; sudo ip -n up-srv addr add 10.158.13.10/24 dev eth0
  for l in up-cl:eth0 up-r1:eth0 up-r1:eth1 up-r2:eth0 up-r2:eth1 up-srv:eth0; do sudo ip -n ${l%:*} link set ${l#*:} up; done
  sudo ip -n up-cl route add default via 10.158.11.1
  sudo ip -n up-r1 route add 10.158.13.0/24 via 10.158.12.2
  sudo ip -n up-r2 route add 10.158.11.0/24 via 10.158.12.1
  sudo ip -n up-srv route add default via 10.158.13.1
  for r in up-r1 up-r2; do sudo ip netns exec $r sysctl -q -w net.ipv4.ip_forward=1; done
  sudo tc -n up-r1 qdisc add dev eth0 root sfq
  sudo tc -n up-r1 qdisc add dev eth1 root pfifo limit 1000
  sudo tc -n up-r2 qdisc add dev eth1 root tbf rate 10mbit burst 32kb latency 50ms
  sudo setsid -f ip netns exec up-srv iperf3 -s -B 10.158.13.10 < /dev/null > /dev/null 2>&1
  i=0; until sudo ip netns exec up-srv ss -Hltn | grep -q 5201; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
hints:
  - '`sudo ip netns exec up-cl iperf3 -c 10.158.13.10 -t 2` measures an upload, and with `-R` a download.'
  - 'The upload goes out of `up-r1` through `eth1` and out of `up-r2` through `eth1`. `sudo tc -n up-r2 -s qdisc show dev eth1` shows that queue, its rate and its `overlimits`.'
  - '`sudo tc -n up-r2 qdisc del dev eth1 root` takes the `tbf` queue away.'
checks:
  - name: uploads and downloads both run faster than 200 Mbit/s, and up-r1's queues are still there
    run: |
      m() { sudo ip netns exec up-cl timeout -s KILL 15 iperf3 -c 10.158.13.10 -t 1 -f m "$@" | awk '/receiver/ {for (i = 1; i < NF; i++) if ($(i + 1) == "Mbits/sec") print ($i > 200 ? "fast" : "slow")}'; }
      u=$(m); d=$(m -R)
      a=$(sudo tc -n up-r1 qdisc show dev eth0 | awk 'NR == 1 {print $2}'); b=$(sudo tc -n up-r1 qdisc show dev eth1 | awk 'NR == 1 {print $2}')
      echo "upload ${u:-failed}, download ${d:-failed}; up-r1 $a $b"
    expect: "upload fast, download fast; up-r1 sfq pfifo"
solution: |
  sudo ip netns exec up-cl iperf3 -c 10.158.13.10 -t 2
  sudo ip netns exec up-cl iperf3 -c 10.158.13.10 -t 2 -R
  for r in up-r1 up-r2; do sudo tc -n $r qdisc show | grep -v noqueue; done
  sudo tc -n up-r2 qdisc del dev eth1 root
```

```task
id: fs-server
title: The network or the server
goal: |
  Four web servers answer on `10.158.21.10`, `.11`, `.12` and `.13`, on the same network as the client `sv-cl`. One is slow because the program is slow, and one because the way to it is. Find which is which, and write it to `~/lab/network-troubleshooting/tasks/server/report.txt`, as two lines: `server ADDRESS` for the slow program, then `network ADDRESS` for the slow way.
setup: |
  for n in sv-cl sv-sw sv-a sv-b; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  D=/home/learner/lab/network-troubleshooting/tasks/server; mkdir -p $D; cd $D || exit 1; rm -f report.txt
  for n in sv-cl sv-sw sv-a sv-b; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n sv-sw link add br0 type bridge; sudo ip -n sv-sw link set br0 up
  for h in cl a b; do sudo ip -n sv-sw link add p-$h type veth peer name eth0 netns sv-$h; sudo ip -n sv-sw link set p-$h master br0 up; sudo ip -n sv-$h link set eth0 up; done
  sudo ip -n sv-cl addr add 10.158.21.2/24 dev eth0
  for a in 10 11 13; do sudo ip -n sv-a addr add 10.158.21.$a/24 dev eth0; done
  sudo ip -n sv-b addr add 10.158.21.12/24 dev eth0
  sudo tc -n sv-sw qdisc add dev p-b root netem delay 300ms
  cat > page.py <<'EOF'
  import sys, time
  from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
  class Handler(BaseHTTPRequestHandler):
      def do_GET(self):
          time.sleep(float(sys.argv[2]))
          data = b"ok\n"
          self.send_response(200)
          self.send_header("Content-Length", str(len(data)))
          self.end_headers()
          self.wfile.write(data)
      def log_message(self, *args):
          pass
  ThreadingHTTPServer((sys.argv[1], 80), Handler).serve_forever()
  EOF
  for s in a:10:0 a:11:1 a:13:0 b:12:0; do h=${s%%:*}; r=${s#*:}; sudo setsid -f ip netns exec sv-$h python3 page.py 10.158.21.${r%:*} ${r#*:} < /dev/null > /dev/null 2>&1; done
  i=0; until [ "$(sudo ip netns exec sv-a ss -Htln | wc -l)" -ge 3 ] && sudo ip netns exec sv-b ss -Htln | grep -q .; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
  rm -f page.py
hints:
  - '`sudo ip netns exec sv-cl curl -s -o /dev/null -w ''%{time_connect} %{time_starttransfer}\n'' http://10.158.21.10/` prints when the connection was made and when the first byte came.'
  - 'A slow way shows in the handshake, `time_connect`, as the program has no part in it. A slow program shows after it, in `time_starttransfer`, with a fast handshake.'
  - '`printf ''server 10.158.21.X\nnetwork 10.158.21.Y\n'' > ~/lab/network-troubleshooting/tasks/server/report.txt`, with the two addresses you found.'
checks:
  - name: report.txt names the slow program and the slow way
    run: |
      cat /home/learner/lab/network-troubleshooting/tasks/server/report.txt 2>/dev/null | paste -sd , -
    expect: "server 10.158.21.11,network 10.158.21.12"
solution: |
  for a in 10 11 12 13; do sudo ip netns exec sv-cl curl -s -o /dev/null -w "$a %{time_connect} %{time_starttransfer}\n" http://10.158.21.$a/; done
  printf 'server 10.158.21.11\nnetwork 10.158.21.12\n' > ~/lab/network-troubleshooting/tasks/server/report.txt
```
