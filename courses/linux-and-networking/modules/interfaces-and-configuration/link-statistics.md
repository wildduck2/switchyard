---
id: link-statistics
title: "Link statistics"
summary: "Read what a card says about its link with `ethtool`: speed, duplex, driver and offloads; watch a link lose its carrier; read every interface's counters with `ip -s link`, `/sys/class/net` and `/proc/net/dev`, and a driver's own with `ethtool -S`; read the kernel's protocol counters with `nstat`; and find a datagram the kernel dropped without a word to the program that sent it."
minutes: 40
objectives:
  - Read a link's speed, duplex, state and driver with `ethtool` and `ethtool -i`, and say what a virtual card reports
  - Watch a link lose its carrier, and count how often it has
  - Read and change offloads with `ethtool -k` and `ethtool -K`, and say why a capture can show packets larger than the MTU
  - Read an interface's counters with `ip -s link`, `ip -s -s link`, `/sys/class/net/NAME/statistics` and `/proc/net/dev`, and its driver's with `ethtool -S`
  - Read the kernel's protocol counters with `nstat`, as changes and as totals
  - Find a drop that no program reported, from the counters at both ends
sources:
  - title: "ethtool(8)"
    url: https://man7.org/linux/man-pages/man8/ethtool.8.html
  - title: "ip-link(8)"
    url: https://man7.org/linux/man-pages/man8/ip-link.8.html
  - title: "nstat(8)"
    url: https://man7.org/linux/man-pages/man8/nstat.8.html
  - title: "Linux kernel: Interface statistics"
    url: https://docs.kernel.org/networking/statistics.html
  - title: "Linux kernel: Segmentation offloads"
    url: https://docs.kernel.org/networking/segmentation-offloads.html
resources:
  - title: "Monitoring and tuning the Linux networking stack: receiving data"
    url: https://blog.packagecloud.io/monitoring-tuning-linux-networking-stack-receiving-data/
    kind: article
    note: "A frame's way from a real card's ring to a socket, with the counters at each step and the `ethtool` and `sysctl` settings that change them."
  - title: "systemd.link(5)"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd.link.html
    kind: reference
    note: "The `[Link]` settings that keep speed, duplex and offloads across boots, such as `TCPSegmentationOffload=`."
---

## What ethtool says about a link

Make a veth pair, `va` in the lab machine and `vb` in a namespace `far` of its own, so that what crosses it goes through the pair:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo ip netns add far

$ sudo ip link add va type veth peer name vb netns far

$ sudo ip addr add 10.98.0.1/24 dev va

$ sudo ip link set va up

$ sudo ip -n far addr add 10.98.0.2/24 dev vb

$ sudo ip -n far link set vb up

$ ethtool va
Settings for va:
	Supported ports: [  ]
	Supported link modes:   Not reported
	Supported pause frame use: No
	Supports auto-negotiation: No
	Supported FEC modes: Not reported
	Advertised link modes:  Not reported
	Advertised pause frame use: No
	Advertised auto-negotiation: No
	Advertised FEC modes: Not reported
	Speed: 10000Mb/s
	Duplex: Full
	Auto-negotiation: off
	Port: Twisted Pair
	PHYAD: 0
	Transceiver: internal
	MDI-X: Unknown
netlink error: Operation not permitted
	Link detected: yes
```

**`ethtool`** asks a card's driver about its link. The line `netlink error: Operation not permitted`, before the last, says that one of its questions, the card's wake-on-LAN settings, needs root. The rest:

| Field | Says |
| --- | --- |
| `Supported link modes`, `Advertised link modes` | The speeds and duplexes a card can run, such as `1000baseT/Full`, and those it offers the switch |
| `Speed`, `Duplex` | What the two ends agreed on: `1000Mb/s`, `Full` |
| `Auto-negotiation` | Whether the two ends choose them together |
| `Port` | Copper (`Twisted Pair`), fibre (`FIBRE`), or a module |
| `Link detected` | Whether there is a link at all: a cable, and a live port at its other end |

A veth is software: it has no cable and nothing to negotiate, and its 10000Mb/s and `Full` are numbers it reports, not a limit; it moves packets as fast as the processor copies them. On a real card, the speed and duplex are worth reading first: a gigabit card at `100Mb/s`, or at `Half` duplex, has a bad cable or a switch port set by hand. The kernel keeps the same in `/sys`, readable by anyone:

```console runnable
$ cat /sys/class/net/va/speed /sys/class/net/va/duplex /sys/class/net/va/operstate /sys/class/net/va/carrier
10000
full
up
1

$ ethtool -i va
driver: veth
version: 1.0
firmware-version:
expansion-rom-version:
bus-info:
supports-statistics: yes
supports-test: no
supports-eeprom-access: no
supports-register-dump: no
supports-priv-flags: no

$ sudo ethtool -s va speed 1000 duplex full autoneg off
netlink error: Operation not supported
```

**`ethtool -i`** names the driver and its version, the card's firmware and its place on the bus, `0000:03:00.0` for a PCI card; the questions to answer first when reporting a card that misbehaves. **`ethtool -s`** sets the speed and duplex, or turns auto-negotiation off, on a card that has them; a veth has none. Other kinds of interface say less:

```console runnable
$ ethtool lo
netlink error: Operation not permitted
Settings for lo:
	Link detected: yes

$ sudo ip link add dm0 type dummy

$ sudo ethtool dm0
No data available

$ sudo ip link del dm0
```

## Losing the carrier

The **carrier** is the link itself: on a cable, the signal from the other end. Take the other end of the veth down, as if the cable were pulled out:

```console runnable
$ cat /sys/class/net/va/statistics/tx_dropped
0

$ sudo ip -n far link set vb down

$ ip -br link show va
va@if11          DOWN           2e:4d:fd:22:c5:20 <NO-CARRIER,BROADCAST,MULTICAST,UP>

$ ethtool va 2>/dev/null | grep Link
	Link detected: no

$ cat /sys/class/net/va/carrier /sys/class/net/va/carrier_changes
0
3

$ sudo ip -n far link set vb up

$ ip -br link show va
va@if11          UP             2e:4d:fd:22:c5:20 <BROADCAST,MULTICAST,UP,LOWER_UP>

$ cat /sys/class/net/va/carrier_changes
4

$ cat /sys/class/net/va/statistics/tx_dropped
1
```

`va` is still `UP` in its flags, set up, and `DOWN` in its state, with `NO-CARRIER`: nothing is at the other end. *Interfaces with ip* read the two apart. **`carrier_changes`** counts each time the link went down or came up since the interface was made. Between the two reads `va`'s `tx_dropped` grew: packets it sent while `vb` could not take them, which a veth throws away and counts. On a server, a count that grows by itself is a link that **flaps**: a loose cable, a failing port or module, a switch rebooting.

## Offloads

A card can do part of the kernel's work: sum the checksums, cut a large TCP send into packets of the MTU's size, join the packets that arrive into larger ones. These are **offloads**:

```console runnable
$ ethtool -k va | grep -E '^(rx-checksumming|tx-checksumming|scatter-gather|tcp-segmentation-offload|generic-segmentation-offload|generic-receive-offload|large-receive-offload):'
rx-checksumming: on
tx-checksumming: on
scatter-gather: on
tcp-segmentation-offload: on
generic-segmentation-offload: on
generic-receive-offload: off
large-receive-offload: off [fixed]
```

| Offload | Short | Does |
| --- | --- | --- |
| `rx-checksumming`, `tx-checksumming` | `rx`, `tx` | The card checks and computes checksums |
| `scatter-gather` | `sg` | The card sends a packet kept in several pieces of memory |
| `tcp-segmentation-offload` | `tso` | The kernel hands the card a TCP send of up to 64 KB, and the card cuts it into packets |
| `generic-segmentation-offload` | `gso` | The same in software, just before the driver, for any card |
| `generic-receive-offload` | `gro` | The kernel joins arriving packets of one connection into larger ones, for fewer to handle |
| `large-receive-offload` | `lro` | The card joins them itself |

`[fixed]` is a setting the driver does not let you change. Offloads matter when you capture packets: a capture sees what the kernel sees, so with TSO or GSO on the sending machine shows TCP "packets" of tens of kilobytes on a link with an MTU of 1500, and with GRO on the receiver joins them too. *Packet capture* in the troubleshooting module turns them off for that. **`ethtool -K`** changes them, as root:

```console runnable
$ ethtool -K va tso off
netlink error: Operation not permitted

$ sudo ethtool -K va tso off gso off

$ ethtool -k va | grep -E '^(tcp-segmentation-offload|generic-segmentation-offload):'
tcp-segmentation-offload: off
generic-segmentation-offload: off

$ sudo ethtool -K va lro on
Actual changes:
rx-lro: off [requested on]
Could not change any device features
```

A change with `-K` lasts until the interface goes away or the machine reboots. A networkd `.link` file keeps it, with `TCPSegmentationOffload=no` and the like, and NetworkManager with `ethtool.feature-tso off`.

## Every interface's counters

```console runnable
$ ip -s link show va
12: va@if11: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default qlen 1000
    link/ether 2e:4d:fd:22:c5:20 brd ff:ff:ff:ff:ff:ff link-netns far
    RX:  bytes packets errors dropped  missed   mcast
           692       8      0       0       0       0
    TX:  bytes packets errors dropped carrier collsns
           606       7      0       1       0       0

$ ping -c 3 -q 10.98.0.2
PING 10.98.0.2 (10.98.0.2) 56(84) bytes of data.

--- 10.98.0.2 ping statistics ---
3 packets transmitted, 3 received, 0% packet loss, time 2053ms
rtt min/avg/max/mdev = 0.074/0.086/0.106/0.013 ms

$ ip -s link show va
12: va@if11: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default qlen 1000
    link/ether 2e:4d:fd:22:c5:20 brd ff:ff:ff:ff:ff:ff link-netns far
    RX:  bytes packets errors dropped  missed   mcast
          1118      13      0       0       0       0
    TX:  bytes packets errors dropped carrier collsns
           942      11      0       1       0       0
```

**`ip -s link`** adds the counters since the interface was made: bytes and packets received (`RX`) and sent (`TX`), and those that went wrong. The pings and their replies are among them, with the neighbour lookups and the messages IPv6 sends when a link comes up. A counter means something when it grows, so read it twice, before and after. **`-s -s`** splits the errors:

```console runnable
$ ip -s -s link show va
12: va@if11: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default qlen 1000
    link/ether 2e:4d:fd:22:c5:20 brd ff:ff:ff:ff:ff:ff link-netns far
    RX:  bytes packets errors dropped  missed   mcast
          1118      13      0       0       0       0
    RX errors:  length    crc   frame    fifo overrun
                     0      0       0       0       0
    TX:  bytes packets errors dropped carrier collsns
          1012      12      0       1       0       0
    TX errors: aborted   fifo  window heartbt transns
                     0      0       0       0       4
```

| Counter | Grows when |
| --- | --- |
| RX `errors`, `crc`, `frame`, `length` | Frames arrive damaged or of a wrong length: a cable, a module or a port |
| RX `dropped` | The kernel threw a frame away whole: no room, a protocol nothing handles, a filter |
| RX `missed`, `fifo`, `overrun` | The card had no room left in its ring for a frame: the machine did not keep up |
| TX `carrier` | The card lost the link while sending |
| TX `collsns` | Two ends sent at once, which happens only at half duplex |
| TX `dropped` | A frame the kernel or the driver threw away before sending |
| TX `transns` | Carrier transitions, the same count as `carrier_changes` |

The kernel keeps each counter in a file of its own, the same in every interface's folder, and the old summary of all of them in `/proc/net/dev`, which `ifconfig` and `netstat -i` read:

```console runnable
$ ls /sys/class/net/va/statistics
collisions  rx_compressed  rx_errors        rx_length_errors  rx_over_errors     tx_bytes           tx_dropped      tx_heartbeat_errors
multicast   rx_crc_errors  rx_fifo_errors   rx_missed_errors  rx_packets         tx_carrier_errors  tx_errors       tx_packets
rx_bytes    rx_dropped     rx_frame_errors  rx_nohandler      tx_aborted_errors  tx_compressed      tx_fifo_errors  tx_window_errors

$ cat /sys/class/net/va/statistics/rx_packets
13

$ grep -E 'Inter|face|va:' /proc/net/dev
Inter-|   Receive                                                |  Transmit
 face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed
    va:    1118      13    0    0    0     0          0         0     1012      12    0    1    0     0       0          0
```

`ip -j -s link` prints the same as JSON, for scripts. A driver has counters of its own beyond these, which **`ethtool -S`** prints; a real card's run to hundreds, for each queue and each kind of error:

```console runnable
$ ethtool -S va | head -n 5
NIC statistics:
     peer_ifindex: 11
     rx_queue_0_xdp_packets: 0
     rx_queue_0_xdp_bytes: 0
     rx_queue_0_drops: 0
```

`peer_ifindex` is the index of `vb`, the other end.

## The kernel's protocol counters

Beyond the cards, the kernel counts what each protocol does: IP packets in and out, ICMP messages of each type, UDP datagrams to ports nobody listens on, TCP connections that failed. **`nstat`** prints them, as changes since you last ran it:

```console runnable
$ nstat -n

$ ping -c 3 -q 10.98.0.2 > /dev/null

$ nstat
#kernel
IpInReceives                    3                  0.0
IpInDelivers                    3                  0.0
IpOutRequests                   3                  0.0
IpOutTransmits                  3                  0.0
IcmpInMsgs                      3                  0.0
IcmpInEchoReps                  3                  0.0
IcmpOutMsgs                     3                  0.0
IcmpOutEchos                    3                  0.0
IcmpMsgInType0                  3                  0.0
IcmpMsgOutType8                 3                  0.0
Ip6InReceives                   1                  0.0
Ip6InMcastPkts                  1                  0.0
Ip6InOctets                     56                 0.0
Ip6InMcastOctets                56                 0.0
Ip6InNoECTPkts                  1                  0.0
IpExtInOctets                   252                0.0
IpExtOutOctets                  252                0.0
IpExtInNoECTPkts                3                  0.0
```

**`nstat -n`** reads the counters and keeps them, in `/tmp/.nstat.u1000` for the user 1000, without printing anything; the next `nstat` prints what changed: three echo requests out (`IcmpOutEchos`, ICMP type 8) and three replies in (`IcmpInEchoReps`, type 0). The third column is an average rate per second, which nstat computes when it runs as a daemon, with `-d`; run by hand, it stays `0.0`. Try a TCP connection to a port nobody listens on:

```console runnable
$ nstat -n

$ curl -s http://127.0.0.1:9/

$ echo $?
7

$ nstat
#kernel
IpInReceives                    2                  0.0
IpInDelivers                    2                  0.0
IpOutRequests                   2                  0.0
IpOutTransmits                  2                  0.0
TcpActiveOpens                  1                  0.0
TcpAttemptFails                 1                  0.0
TcpInSegs                       2                  0.0
TcpOutSegs                      2                  0.0
TcpOutRsts                      1                  0.0
IpExtInOctets                   100                0.0
IpExtOutOctets                  100                0.0
IpExtInNoECTPkts                2                  0.0

$ nstat -az TcpAttemptFails TcpRetransSegs UdpNoPorts UdpRcvbufErrors TcpExtListenOverflows
#kernel
TcpAttemptFails                 1                  0.0
TcpRetransSegs                  0                  0.0
UdpNoPorts                      0                  0.0
UdpRcvbufErrors                 0                  0.0
TcpExtListenOverflows           0                  0.0
```

curl's SYN went out and a reset came back, both through `lo`, so the kernel counted both sides: one connection opened (`TcpActiveOpens`) and failed (`TcpAttemptFails`), and one reset sent (`TcpOutRsts`). **`-a`** prints the totals since boot rather than the changes, **`-z`** counters that are 0 too, and names choose which. They come from `/proc/net/snmp` and `/proc/net/netstat`, which `netstat -s` also reads, and every network namespace has its own. The ones worth knowing:

| Counter | Counts |
| --- | --- |
| `IpOutDiscards`, `IpInDiscards` | IP packets the kernel threw away on the way out or in, for want of room or a refused send |
| `UdpNoPorts` | Datagrams to a port nobody listens on |
| `UdpRcvbufErrors`, `UdpSndbufErrors` | Datagrams lost because a socket's buffer was full, or a send failed below UDP |
| `TcpAttemptFails` | Connections that failed while being opened |
| `TcpRetransSegs` | TCP segments sent again: loss somewhere on the way |
| `TcpExtListenOverflows` | Connections refused because a server did not accept them fast enough |

## A drop nobody reported

Lower `vb`'s MTU to 1000, and send two datagrams of 900 and 1200 bytes with `nc -u`:

```console runnable
$ sudo ip -n far link set vb mtu 1000

$ head -c 900 /dev/zero | nc -u -w1 10.98.0.2 9

$ echo $?
0

$ cat /sys/class/net/va/statistics/tx_dropped
1

$ nstat -n

$ head -c 1200 /dev/zero | nc -u -w1 10.98.0.2 9

$ echo $?
0

$ cat /sys/class/net/va/statistics/tx_dropped
2

$ sudo ip netns exec far cat /sys/class/net/vb/statistics/rx_dropped
1

$ nstat
#kernel
IpOutRequests                   1                  0.0
IpOutDiscards                   1                  0.0
IpOutTransmits                  1                  0.0
UdpSndbufErrors                 1                  0.0
Ip6InReceives                   1                  0.0
Ip6OutRequests                  1                  0.0
Ip6InMcastPkts                  1                  0.0
Ip6OutMcastPkts                 1                  0.0
Ip6InOctets                     56                 0.0
Ip6OutOctets                    56                 0.0
Ip6InMcastOctets                56                 0.0
Ip6OutMcastOctets               56                 0.0
Ip6InNoECTPkts                  1                  0.0
Ip6OutTransmits                 1                  0.0
Icmp6OutMsgs                    1                  0.0
Icmp6OutRouterSolicits          1                  0.0
Icmp6OutType133                 1                  0.0
IpExtOutOctets                  1228               0.0
```

Both sends exited 0. The 1200 bytes made an IP packet of 1228, with UDP's 8 bytes and IP's 20, larger than `vb`'s MTU, and the veth threw it away: `va` counted one more `TX` drop, `vb` its first `RX` drop, and nstat one IP packet discarded on the way out (`IpOutDiscards`) and one UDP send that failed below UDP (`UdpSndbufErrors`). `ip netns exec far` runs `cat` in `far`, whose `/sys/class/net` shows its own interfaces. UDP has no replies and no retries, so `nc` was never told; nstat's counters are the lab machine's alone, as each namespace counts for itself. On a real network the sender's card sends the frame, and only the far end's card counts it, among its errors or drops, which is why a drop is found by reading the counters at both ends. *MTU and path MTU* comes back to what a smaller MTU on the way does.

```console runnable
$ exit
logout
```

## Cleaning up

```console runnable
$ lab stop
```

The namespace, the pair and the offloads went with the machine.

## Mistakes

- **Reading a veth's or a virtual machine's `10000Mb/s` as its speed.** Virtual cards report a number; only a real card's speed comes from its link.
- **Reading a counter once.** A counter since boot means little: read it twice, before and after, or use `nstat`'s changes.
- **Counting from nstat's first run.** With no history it prints everything since boot: run `nstat -n` first.
- **Trusting that a datagram arrived because the send succeeded.** UDP says nothing of drops: read the counters at both ends.
- **Capturing with TSO, GSO or GRO on, and blaming the network for 60 KB packets.** Turn them off with `ethtool -K` for the capture.
- **Expecting `ethtool -K` to last.** It is gone after a reboot: put it in a `.link` file or the NetworkManager profile.
- **Setting speed and duplex by hand at one end only.** The other end, still negotiating, falls back to half duplex: errors and collisions grow on both.

## Check yourself

```quiz
id: ls-speed
question: "`ethtool eth0` in a virtual machine says `Speed: 10000Mb/s`. What does that tell you?"
options:
  - text: "Little: a virtual card reports a speed; how fast it moves packets depends on the host"
    correct: true
  - "The host's network runs at 10 Gb/s"
  - "Traffic is limited to 10 Gb/s"
  - "Auto-negotiation chose 10 Gb/s with the switch"
explain: "Only a real card's speed and duplex come from its link and the far end."
```

```quiz
id: ls-nocarrier
question: "`ip -br link show eth1` prints `eth1  DOWN  ... <NO-CARRIER,BROADCAST,MULTICAST,UP>`. What is wrong?"
options:
  - text: "The interface is set up, and there is no link: no cable, or nothing live at its other end"
    correct: true
  - "Someone ran `ip link set eth1 down`"
  - "eth1 has no address"
  - "The driver failed to load"
explain: "`UP` in the flags is the setting; `DOWN` with `NO-CARRIER` is the link. `ethtool eth1` says `Link detected: no`."
```

```quiz
id: ls-tso
question: "A capture on a web server shows TCP packets of 30,000 bytes on a link with an MTU of 1500. Why?"
options:
  - text: "TSO or GSO is on: the capture sees the kernel's large sends before the card or GSO cuts them into packets"
    correct: true
  - "The link's MTU is wrong"
  - "The packets are fragmented"
  - "The switch joins packets together"
explain: "`sudo ethtool -K eth0 tso off gso off` for the capture shows packets of the MTU's size."
```

```quiz
id: ls-errors
question: "On a real server, `ip -s -s link show eth0` shows the `crc` count growing by the hour. Where do you look?"
options:
  - text: "At the physical link: the cable, the module, the switch port, and the speed and duplex the two ends agreed on"
    correct: true
  - "At the firewall rules"
  - "At the routing table"
  - "At the applications on the server"
explain: "Damaged frames come from the wire, not from software."
```

```quiz
id: ls-nstat
question: "You run `nstat -n`, then a test, then `nstat`. What does the second command print?"
options:
  - text: "The counters that changed since `nstat -n`, by how much"
    correct: true
  - "Every counter since boot"
  - "The counters per second, averaged over the test"
  - "Nothing, as `-n` turned it off"
explain: "`-n` kept the values without printing; `nstat -a` prints totals since boot."
```

```quiz
id: ls-drop
question: "A program sends UDP datagrams, `nc -u` exits 0, and the receiver gets nothing. What tells you where they went?"
options:
  - text: "The counters at both ends: `ip -s link` for each interface on the way, and `nstat` for the IP and UDP drops"
    correct: true
  - "nc's exit status"
  - "The sender's log"
  - "Nothing: UDP drops leave no trace"
explain: "UDP tells the sender nothing; the kernel still counts what it threw away."
```

```command
id: ls-stats-cmd
question: "Show `eth0`'s counters with its errors split by kind."
accept:
  - "ip -s -s link show eth0"
  - "ip -s -s link show dev eth0"
  - "ip -stats -stats link show eth0"
pattern: '^ip -s(tats)? -s(tats)? (link|l)( show)?( dev)? eth0$'
explain: "One `-s` adds the counters; two split the errors."
```

```command
id: ls-offload-cmd
question: "Turn off TCP segmentation offload and generic receive offload on `eth0`."
accept:
  - "sudo ethtool -K eth0 tso off gro off"
  - "sudo ethtool -K eth0 gro off tso off"
  - "ethtool -K eth0 tso off gro off"
pattern: '^(sudo )?ethtool (-K|--features|--offload) eth0 (tso off gro off|gro off tso off)$'
explain: "`ethtool -k eth0` reads them back; the change lasts until a reboot."
```

## Practice

```task
id: ls-offloads
title: Offloads for a capture
goal: |
  In the lab machine, the veth `cap0` is going to be captured on. Turn TCP segmentation offload and generic segmentation offload off on it, and generic receive offload on.
setup: |
  lab stop
  lab run 'ip link add cap0 type veth peer name cap1; ip link set cap0 up; ip link set cap1 up'
hints:
  - '`ethtool -k cap0` reads them; `tcp-segmentation-offload` is `tso` to `-K`.'
  - '`sudo ethtool -K cap0 tso off gso off gro on`'
checks:
  - name: TSO and GSO are off and GRO on
    run: |
      lab run 'ethtool -k cap0 | grep -E "^(tcp-segmentation-offload|generic-segmentation-offload|generic-receive-offload):"'
    expect: |
      tcp-segmentation-offload: off
      generic-segmentation-offload: off
      generic-receive-offload: on
solution: |
  lab run 'ethtool -K cap0 tso off gso off gro on'
  lab run 'ethtool -k cap0 | grep offload'
```

```task
id: ls-silent
title: Where the datagrams go
goal: |
  In the lab machine, datagrams of 1200 bytes sent to `10.99.0.2` through `link0` never arrive, and `head -c 1200 /dev/zero | nc -u -w1 10.99.0.2 9` exits 0. `link1`, the other end, is in the namespace `side`. Find out from the counters what throws them away, and fix it so they arrive, with both ends of the link at an MTU of 1500.
setup: |
  lab stop
  lab run 'ip netns add side; ip link add link0 type veth peer name link1 netns side; ip addr add 10.99.0.1/24 dev link0; ip link set link0 up; ip -n side addr add 10.99.0.2/24 dev link1; ip -n side link set link1 mtu 1000 up'
hints:
  - '`ip -s link show link0` before and after a send: which counter grows?'
  - '`sudo ip -n side -s link show link1` reads the other end, with its MTU.'
checks:
  - name: link0 and link1 have an MTU of 1500
    run: lab run 'cat /sys/class/net/link0/mtu; ip netns exec side cat /sys/class/net/link1/mtu'
    expect: |
      1500
      1500
  - name: a datagram of 1200 bytes is not dropped
    run: |
      lab run 'd=$(cat /sys/class/net/link0/statistics/tx_dropped); head -c 1200 /dev/zero | nc -u -w1 10.99.0.2 9; e=$(cat /sys/class/net/link0/statistics/tx_dropped); echo "dropped $((e - d))"'
    expect: dropped 0
solution: |
  lab run 'ip -s link show link0'
  lab run 'ip -n side -s link show link1'
  lab run 'ip -n side link set link1 mtu 1500'
```

```task
id: ls-carrier
title: A link with nothing at the other end
goal: |
  In the lab machine, `uplink0` is set up, and its state is `DOWN`. Its other end is `uplink1`, in the namespace `peer`. Make the link come up without changing `uplink0`.
setup: |
  lab stop
  lab run 'ip netns add peer; ip link add uplink0 type veth peer name uplink1 netns peer; ip link set uplink0 up'
hints:
  - '`ip -br link show uplink0` shows its flags and its state; `ethtool uplink0` whether a link is detected.'
  - '`sudo ip -n peer link show uplink1` reads the other end.'
checks:
  - name: uplink0 has a carrier and is up
    run: |
      lab run 'i=0; until [ "$(cat /sys/class/net/uplink0/operstate)" = up ] || [ $i -ge 20 ]; do sleep 0.25; i=$((i+1)); done; cat /sys/class/net/uplink0/carrier /sys/class/net/uplink0/operstate'
    expect: |
      1
      up
  - name: uplink1 is up in peer
    run: lab run 'ip -n peer -br link show uplink1 | awk "{ print \$1, \$2 }"'
    match: 'uplink1@\S+ UP'
solution: |
  lab run 'ip -br link show uplink0'
  lab run 'ip -n peer link set uplink1 up'
```
