---
id: traffic-shaping
title: "Traffic shaping"
summary: "Hold a link to a rate with `tbf`, read its counters in `tc -s`, and watch a full queue slow every packet behind it until `sfq` gives each flow its own. Share a link between two kinds of traffic with `htb` classes that are guaranteed a rate and borrow up to a ceiling, sort packets into them with `u32` filters and with firewall marks, and police what arrives, to see why TCP does badly under a policer."
minutes: 50
objectives:
  - Read an interface's queueing discipline with `tc qdisc show`, and say why shaping works on what an interface sends
  - Limit an interface to a rate with `tbf`, write rates and sizes in `tc`'s units, and read the counters in `tc -s`
  - Show how a full queue delays every packet behind it, and how a queue for each flow, such as `sfq`, prevents that
  - Share a link with `htb` classes, each with a guaranteed `rate` and a `ceil` it may borrow up to, and send what no filter matches to a `default` class
  - Sort traffic into classes with `u32` filters, and with firewall marks that nftables sets and `fw` filters read
  - Police arriving traffic with an `ingress` qdisc, and explain why TCP gets less than the policed rate
sources:
  - title: "tc(8)"
    url: https://man7.org/linux/man-pages/man8/tc.8.html
  - title: "tc-tbf(8)"
    url: https://man7.org/linux/man-pages/man8/tc-tbf.8.html
  - title: "tc-htb(8)"
    url: https://man7.org/linux/man-pages/man8/tc-htb.8.html
  - title: "tc-u32(8)"
    url: https://man7.org/linux/man-pages/man8/tc-u32.8.html
  - title: "tc-police(8)"
    url: https://man7.org/linux/man-pages/man8/tc-police.8.html
resources:
  - title: "tc-sfq(8)"
    url: https://man7.org/linux/man-pages/man8/tc-sfq.8.html
    kind: reference
    note: "The flow hash, `perturb`, `limit` and `quantum`."
  - title: "tc-fw(8)"
    url: https://man7.org/linux/man-pages/man8/tc-fw.8.html
    kind: reference
    note: "Matching the firewall mark, with a mask."
  - title: "RFC 8290: The Flow Queue CoDel Packet Scheduler and Active Queue Management Algorithm"
    url: https://www.rfc-editor.org/rfc/rfc8290.html
    kind: reference
    note: "How `fq_codel` keeps queues short: its flows, its target and its interval."
  - title: "tc-cake(8)"
    url: https://man7.org/linux/man-pages/man8/tc-cake.8.html
    kind: reference
    note: "Shaping, a queue for each flow and CoDel in one qdisc."
---

## Queues

When a program sends faster than an interface can carry, packets wait in a queue, and the interface's **queueing discipline**, its **qdisc**, decides which one leaves next, and when. **`tc`**, for traffic control, shows and changes them; it comes in the iproute2 package, with `ip`. Two namespaces, the usual way:

```console runnable
$ mkdir -p ~/lab/tcp-and-traffic/tc; cd ~/lab/tcp-and-traffic/tc

$ for n in sender receiver; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done

$ sudo ip -n sender link add eth0 address 02:00:00:00:36:02 type veth peer name eth0 address 02:00:00:00:36:01 netns receiver

$ sudo ip -n receiver addr add 10.124.0.1/24 dev eth0; sudo ip -n sender addr add 10.124.0.2/24 dev eth0

$ sudo ip -n receiver link set eth0 up; sudo ip -n sender link set eth0 up

$ sudo tc -n sender qdisc show dev eth0
qdisc noqueue 0: root refcnt 2
```

`tc -n` works in a namespace, as `ip -n` does. Each interface has one qdisc at its **root**, and this one is **`noqueue`**, no queue at all: a veth hands each packet straight to its peer and is never busy, so nothing has to wait. A network card is different. It sends at the speed of its link, so Ubuntu gives it a real qdisc: `fq_codel`, or `mq` with an `fq_codel` for each of the card's hardware queues, as `net.core.default_qdisc` says. `refcnt` is the kernel's own bookkeeping.

A qdisc works on what an interface **sends**. A packet that arrives has already crossed the link, and holding it back would save nothing on it; so to limit traffic in one direction, limit it where it leaves: on the sender, or on a router's interface towards the slow link. *Policing*, at the end of this lesson, is the one thing `tc` does to arriving packets.

The receiver runs two iperf3 servers, as daemons, on iperf3's port 5201 and on 5202, and with nothing in the way the sender gets as much as the CPU can copy:

```console runnable
$ sudo ip netns exec receiver iperf3 -s -D

$ sudo ip netns exec receiver iperf3 -s -D -p 5202

$ sleep 1; sudo ip netns exec sender iperf3 -c 10.124.0.1 -t 2 -f m | grep -E 'sender|receiver'
[  5]   0.00-2.00   sec  34.2 GBytes  146768 Mbits/sec    0            sender
[  5]   0.00-2.00   sec  34.2 GBytes  146765 Mbits/sec                  receiver
```

## A token bucket

**`tbf`**, the **token bucket filter**, holds an interface to a rate. Picture a bucket that fills with tokens at the rate, one for each byte. A packet may leave only when the bucket holds tokens for all of its bytes, and it takes them out. While the line is quiet, the bucket fills, up to its size, the **burst**, so that after a pause that many bytes can leave at once. Packets that find the bucket empty wait in a queue, and **`latency`** says how long the longest wait may be: a packet that would wait longer is dropped.

```console runnable
$ sudo tc -n sender qdisc add dev eth0 root tbf rate 10mbit burst 32kbit latency 50ms

$ sudo tc -n sender qdisc show dev eth0
qdisc tbf 8022: root refcnt 5 rate 10Mbit burst 4Kb lat 50ms
```

`qdisc add dev eth0 root` put it at the root, in noqueue's place. tc gave it a **handle**, the number before the colon, since the command named none: every qdisc has one, in hexadecimal, and other commands point at a qdisc by it. And tc wrote back the burst, 32 kilobits, as `4Kb`, 4 kilobytes, because its units are worth knowing exactly:

| You write | In a rate | In a size |
|---|---|---|
| `kbit`, `mbit`, `gbit` | 1000, a million, a billion bits a second | 128 bytes, 128 × 1024 bytes, … |
| `kbps`, `mbps` | kilobytes and megabytes a second: eight times the `kbit` and `mbit` | |
| `b`, `k` or `kb`, `m` or `mb` | | bytes, 1024 bytes, 1024 × 1024 bytes |

So `rate 1mbps` is 8 Mbit/s, and tc shows it as `8Mbit`. tc prints rates in bits and sizes in bytes, which makes `Kb` in its output kilobytes, not kilobits. A burst has to hold at least one full-size packet, or no full-size packet ever finds enough tokens; tc-tbf(8) explains how to size it for high rates.

Ten megabits a second is what the sender gets now:

```console runnable
$ sudo ip netns exec sender iperf3 -c 10.124.0.1 -t 3 -f m | grep -E 'sender|receiver'
[  5]   0.00-3.00   sec  3.62 MBytes  10.1 Mbits/sec    6            sender
[  5]   0.00-3.05   sec  3.38 MBytes  9.29 Mbits/sec                  receiver

$ sudo tc -n sender -s qdisc show dev eth0
qdisc tbf 8022: root refcnt 5 rate 10Mbit burst 4Kb lat 50ms
 Sent 3868558 bytes 2573 pkt (dropped 6, overlimits 5272 requeues 0)
 backlog 0b 0p requeues 0
```

The receiver's figure is the one to believe: the sender counts what it handed to the kernel, and the last of that was still in the queue when it stopped counting. What arrives is a little under 10 Mbit/s, because the rate counts every byte of every packet, headers included, and iperf3 counts only the data.

**`-s`**, for statistics, adds the qdisc's counters. **Sent** is what has left, in bytes and in packets. **dropped** is the packets the qdisc threw away, here because the queue was full: 50 ms of waiting at 10 Mbit/s is about 62 KB. TCP took the drops for congestion, as *Loss and retransmission* showed, and slowed down; iperf3's `Retr` column counted the resends. **overlimits** is how many times a packet had to wait because the bucket was empty, which is the bucket doing its job, not an error. **backlog** is what waits in the queue right now, in bytes and packets.

`tc qdisc change` changes a qdisc's settings in place, and `del` takes it away, leaving the default:

```console runnable
$ sudo tc -n sender qdisc change dev eth0 root tbf rate 2mbit burst 32kbit latency 50ms

$ sudo tc -n sender qdisc show dev eth0
qdisc tbf 8022: root refcnt 5 rate 2Mbit burst 4Kb lat 50ms

$ sudo tc -n sender qdisc del dev eth0 root

$ sudo tc -n sender qdisc show dev eth0
qdisc noqueue 0: root refcnt 2
```

`tc qdisc replace` adds a qdisc, or changes the one there, whichever is needed, which suits scripts that run more than once.

## A queue that is too long

A queue keeps a link busy, but every packet in it waits for the ones ahead. Make the queue long, 400 ms, and measure a ping with the line idle, then with a transfer filling it:

```console runnable
$ sudo tc -n sender qdisc add dev eth0 root handle 1: tbf rate 10mbit burst 32kbit latency 400ms

$ sudo ip netns exec sender ping -c 3 10.124.0.1 | tail -n 1
rtt min/avg/max/mdev = 0.041/0.061/0.092/0.022 ms

$ sudo ip netns exec sender iperf3 -c 10.124.0.1 -t 6 > /dev/null &
[1] 221105

$ sleep 2; sudo ip netns exec sender ping -c 3 10.124.0.1 | tail -n 1
rtt min/avg/max/mdev = 82.667/97.704/115.635/13.613 ms

$ wait
[1]+  Done                       sudo ip netns exec sender iperf3 -c 10.124.0.1 -t 6 > /dev/null
```

`handle 1:` names the qdisc this time, for the next command. The idle ping took hundredths of a millisecond; behind the transfer, it took close to a hundred. TCP sends until something stops it, so the transfer kept the queue full, and the ping took its place at the back. That is **bufferbloat**: a queue far longer than the link needs, which does nothing for the transfer and makes everything else slow, the SSH session, the DNS lookup and the call, whenever the link is busy.

One cure is to keep a queue for each flow. tbf has one class, `1:1`, where its queue lives, and another qdisc can go there in place of the plain queue. **`sfq`**, **stochastic fairness queueing**, sorts packets into queues by a hash of their addresses and ports, and takes from each queue in turn:

```console runnable
$ sudo tc -n sender qdisc add dev eth0 parent 1:1 handle 10: sfq perturb 10

$ sudo tc -n sender qdisc show dev eth0
qdisc tbf 1: root refcnt 5 rate 10Mbit burst 4Kb lat 400ms
qdisc sfq 10: parent 1:1 limit 127p quantum 1514b depth 127 divisor 1024 perturb 10sec

$ sudo ip netns exec sender iperf3 -c 10.124.0.1 -t 6 > /dev/null &
[1] 221183

$ sleep 2; sudo ip netns exec sender ping -c 3 10.124.0.1 | tail -n 1
rtt min/avg/max/mdev = 0.885/1.215/1.779/0.400 ms

$ wait
[1]+  Done                       sudo ip netns exec sender iperf3 -c 10.124.0.1 -t 6 > /dev/null
```

`parent 1:1` puts sfq in tbf's class. The ping is a flow of its own, so it finds its own queue empty and waits for one packet of the transfer at most: about a millisecond, the time a full-size packet takes at 10 Mbit/s. The transfer keeps its 10 Mbit/s. **`limit 127p`** is the most packets sfq holds in all, **`quantum 1514b`** how many bytes a queue may send in its turn, and **`divisor 1024`** the number of queues the hash picks from. Two flows can hash to the same queue, so **`perturb 10`** changes the hash every 10 seconds, and no two flows share one for long.

**`fq_codel`**, Ubuntu's default, does what sfq does, and adds **CoDel**: when packets in a queue have waited longer than 5 ms for 100 ms on end, it starts dropping them, which tells TCP to slow down before the queue grows long. **`cake`** puts a shaper, a queue for each flow and CoDel in one qdisc: on a real machine, `tc qdisc add dev eth0 root cake bandwidth 10mbit` does all of this section in one command. The kernel in this sandbox was built without either, and tc says so:

```console runnable
$ sudo tc -n sender qdisc del dev eth0 root

$ sudo tc -n sender qdisc add dev eth0 root fq_codel
Error: Specified qdisc kind is unknown.
```

## Sharing a link

tbf treats all traffic the same. To give different traffic different shares, use a **classful** qdisc, one that sorts packets into **classes** and gives each class its own share. **`htb`**, the **hierarchical token bucket**, arranges its classes in a tree. Each class has a **`rate`**, which it is guaranteed, and a **`ceil`**, the most it may have: above its rate it **borrows** from its parent whatever its siblings are not using, up to its ceil. Filters on the root decide which class a packet goes to, and the **`default`** class takes what no filter matches. This tree gives a 10 Mbit/s link two classes, one guaranteed 7 Mbit/s and one 3:

```figure htb-tree
```

```console runnable
$ sudo tc -n sender qdisc add dev eth0 root handle 1: htb default 20

$ sudo tc -n sender class add dev eth0 parent 1: classid 1:1 htb rate 10mbit

$ sudo tc -n sender class add dev eth0 parent 1:1 classid 1:10 htb rate 7mbit ceil 10mbit

$ sudo tc -n sender class add dev eth0 parent 1:1 classid 1:20 htb rate 3mbit ceil 10mbit

$ sudo tc -n sender qdisc add dev eth0 parent 1:20 handle 20: sfq perturb 10

$ sudo tc -n sender filter add dev eth0 parent 1: protocol ip u32 match ip dport 5201 0xffff flowid 1:10
```

The root qdisc is `1:`. Its one class, `1:1`, is the whole link, at 10 Mbit/s, and `1:10` and `1:20` are its children, with rates that add up to their parent's. A class's id is the qdisc's handle, a colon, and a number of its own, and both numbers are hexadecimal: `1:10` is class sixteen, and `default 20` means `1:20`. That does not matter as long as each class is written the same way everywhere. Each leaf class has a plain queue of its own; `1:20` gets an sfq instead, so that the flows in it take turns. The filter sends packets to port 5201 to `1:10`, and everything else falls to `1:20`.

```console runnable
$ sudo tc -n sender qdisc show dev eth0
qdisc htb 1: root refcnt 5 r2q 10 default 0x20 direct_packets_stat 0 direct_qlen 1000
qdisc sfq 20: parent 1:20 limit 127p quantum 1514b depth 127 divisor 1024 perturb 10sec

$ sudo tc -n sender class show dev eth0
class htb 1:10 parent 1:1 prio 0 rate 7Mbit ceil 10Mbit burst 1600b cburst 1600b
class htb 1:1 root rate 10Mbit ceil 10Mbit burst 1600b cburst 1600b
class htb 1:20 parent 1:1 leaf 20: prio 0 rate 3Mbit ceil 10Mbit burst 1600b cburst 1600b
```

tc shows the default as `0x20`, to make the hexadecimal plain. **`direct_packets_stat`** counts packets that skipped the classes altogether, which comes up below. A class without a ceil got one equal to its rate, and each got a **`burst`** and a **`cburst`**, how many bytes it may send at once above its rate and its ceil. `leaf 20:` says which qdisc is in the class.

Port 5202 is in `1:20`, which is guaranteed 3 Mbit/s. Alone, it borrows the rest:

```console runnable
$ sudo ip netns exec sender iperf3 -c 10.124.0.1 -p 5202 -t 3 -f m | grep -E 'sender|receiver'
[  5]   0.00-3.00   sec  3.88 MBytes  10.8 Mbits/sec    0            sender
[  5]   0.00-3.03   sec  3.25 MBytes  8.99 Mbits/sec                  receiver
```

Run both at once, port 5201 in the background, and each gets its rate, with what is spare shared between them:

```console runnable
$ sudo ip netns exec sender iperf3 -c 10.124.0.1 -p 5201 -t 5 -f m > fast.txt &
[1] 221389

$ sudo ip netns exec sender iperf3 -c 10.124.0.1 -p 5202 -t 5 -f m | grep -E 'sender|receiver'
[  5]   0.00-5.00   sec  2.50 MBytes  4.19 Mbits/sec    0            sender
[  5]   0.00-5.08   sec  1.75 MBytes  2.89 Mbits/sec                  receiver

$ wait; grep -E 'sender|receiver' fast.txt
[1]+  Done                       sudo ip netns exec sender iperf3 -c 10.124.0.1 -p 5201 -t 5 -f m > fast.txt
[  5]   0.00-5.01   sec  4.75 MBytes  7.96 Mbits/sec    0            sender
[  5]   0.00-5.24   sec  4.12 MBytes  6.60 Mbits/sec                  receiver

$ sudo tc -n sender -s class show dev eth0
class htb 1:10 parent 1:1 prio 0 rate 7Mbit ceil 10Mbit burst 1600b cburst 1600b
 Sent 4823975 bytes 3205 pkt (dropped 0, overlimits 77 requeues 0)
 backlog 0b 0p requeues 0
 lended: 97 borrowed: 1 giants: 0
 tokens: 18597 ctokens: 14332

class htb 1:1 root rate 10Mbit ceil 10Mbit burst 1600b cburst 1600b
 Sent 10945450 bytes 7281 pkt (dropped 0, overlimits 51 requeues 0)
 backlog 0b 0p requeues 0
 lended: 55 borrowed: 0 giants: 0
 tokens: -831625 ctokens: -831625

class htb 1:20 parent 1:1 leaf 20: prio 0 rate 3Mbit ceil 10Mbit burst 1600b cburst 1600b
 Sent 6121475 bytes 4076 pkt (dropped 0, overlimits 103 requeues 0)
 backlog 0b 0p requeues 0
 lended: 86 borrowed: 54 giants: 0
 tokens: -1879861 ctokens: -831625
```

Port 5201 got most of the link and port 5202 the rest, in about the proportion of their rates, 7 to 3. The class counters say how. **`lended`** counts the times a class sent on its own rate, and, in a parent, the times it lent to a child; **`borrowed`** counts the times a class sent on tokens borrowed from its parent. `1:20` borrowed often, `1:10` hardly at all, and `1:1` lent. **`tokens`** and **`ctokens`** are what a class has left of its rate and of its ceil, negative when it is in debt. The counters are kept since the qdisc was made, so the first transfer, alone in `1:20`, is in its figures too.

## Sorting traffic into classes

The filter that sent port 5201 to `1:10` is a **`u32`** filter, which compares 32-bit words of a packet with values, under masks:

```console runnable
$ sudo tc -n sender filter show dev eth0
filter parent 1: protocol ip pref 49152 u32 chain 0
filter parent 1: protocol ip pref 49152 u32 chain 0 fh 800: ht divisor 1
filter parent 1: protocol ip pref 49152 u32 chain 0 fh 800::800 order 2048 key ht 800 bkt 0 flowid 1:10 not_in_hw
  match 00001451/0000ffff at 20
```

`parent 1:` is the qdisc the filter hangs on, `protocol ip` limits it to IPv4, and **`pref`** is its priority, 49152 because the command gave none; filters with lower numbers are tried first. The first two lines are u32's own tables, and the third is the rule. `match ip dport 5201 0xffff` turned into **`match 00001451/0000ffff at 20`**: the 32-bit word 20 bytes into the packet, where the TCP header starts after a 20-byte IP header, masked with `0000ffff`, the destination port's half of the word, must be `1451`, which is 5201 in hexadecimal. `flowid 1:10`, which tc also takes as `classid`, is the class. tc-u32(8) lists the other names u32 knows: `ip src`, `ip dst`, `ip sport`, `ip protocol`, `ip tos` and more.

Ports and addresses are what u32 can see. For anything else, nftables can decide, and leave its answer on the packet as a **firewall mark**, a number that stays with the packet inside the kernel; an **`fw`** filter then sends each mark to a class. Make room for a third class, one that may never have more than 1 Mbit/s, by taking a megabit from `1:20`:

```console runnable
$ sudo tc -n sender class change dev eth0 parent 1:1 classid 1:20 htb rate 2mbit ceil 10mbit

$ sudo tc -n sender class add dev eth0 parent 1:1 classid 1:30 htb rate 1mbit ceil 1mbit

$ sudo tc -n sender filter add dev eth0 parent 1: protocol ip handle 30 fw flowid 1:30

$ sudo tc -n sender filter show dev eth0 | grep fw
filter parent 1: protocol ip pref 49151 fw chain 0
filter parent 1: protocol ip pref 49151 fw chain 0 handle 0x1e classid 1:30
```

An fw filter's **`handle`** is the mark it matches. tc read 30 as a decimal number, and shows it in hexadecimal, `0x1e`. Now mark packets to port 5202 with 30, in an nftables chain on the `output` hook, which every packet the namespace sends passes before it reaches the qdisc:

```console runnable
$ sudo ip netns exec sender nft add table inet mangle

$ sudo ip netns exec sender nft add chain inet mangle out '{ type filter hook output priority 0; }'

$ sudo ip netns exec sender nft add rule inet mangle out tcp dport 5202 meta mark set 30

$ sudo ip netns exec sender iperf3 -c 10.124.0.1 -p 5202 -t 4 -f m | grep -E 'sender|receiver'
[  5]   0.00-4.01   sec  1.00 MBytes  2.09 Mbits/sec    0            sender
[  5]   0.00-5.32   sec   512 KBytes  0.79 Mbits/sec                  receiver
```

**`meta mark set 30`** marks each packet the rule matches, and port 5202, which had nearly all 10 Mbit/s a moment ago, now gets less than 1. At a rate this low, much of what the sender counted was still queued when it stopped, which is why its figure is so far above the receiver's. Any nftables match can choose a class this way: a user, a cgroup, a set of addresses, a connection's state.

u32 and fw are not the only classifiers. **`matchall`** matches every packet, **`basic`** matches small expressions, and **`flower`** matches by named fields, `ip_proto tcp dst_port 5201`, and is the usual choice on new systems. Like fq_codel, it is missing from this sandbox's kernel:

```console runnable
$ sudo tc -n sender filter add dev eth0 parent 1: protocol ip flower ip_proto tcp dst_port 22 classid 1:10
Error: TC classifier not found.
We have an error talking to the kernel
```

Deleting the root qdisc deletes its classes and filters with it. Then build a root without a `default`, with one class at 1 Mbit/s, and measure again:

```console runnable
$ sudo tc -n sender qdisc del dev eth0 root; sudo ip netns exec sender nft delete table inet mangle

$ sudo tc -n sender qdisc add dev eth0 root handle 1: htb

$ sudo tc -n sender class add dev eth0 parent 1: classid 1:1 htb rate 1mbit

$ sudo ip netns exec sender iperf3 -c 10.124.0.1 -t 2 -f m | grep -E 'sender|receiver'
[  5]   0.00-2.00   sec  31.0 GBytes  133101 Mbits/sec    1            sender
[  5]   0.00-2.00   sec  31.0 GBytes  133098 Mbits/sec                  receiver

$ sudo tc -n sender -s qdisc show dev eth0 | head -n 1
qdisc htb 1: root refcnt 5 r2q 10 default 0 direct_packets_stat 748861 direct_qlen 1000

$ sudo tc -n sender qdisc del dev eth0 root
```

No limit at all. With no filter to match and `default 0`, which is no class, htb sends packets **direct**: past every class, unshaped, counted in `direct_packets_stat`. A tree without a default shapes only what its filters catch.

## Policing what arrives

What arrives can't be queued, but it can be dropped. The **`ingress`** qdisc, on the receiving side of an interface, is a place to hang filters on arriving packets, and a filter's **`police`** action is a token bucket with no queue: a packet that finds the bucket empty is dropped on the spot. Police the receiver's eth0 to 5 Mbit/s:

```console runnable
$ sudo tc -n receiver qdisc add dev eth0 ingress

$ sudo tc -n receiver filter add dev eth0 parent ffff: protocol ip u32 match u32 0 0 police rate 5mbit burst 64k drop flowid :1

$ sudo tc -n receiver qdisc show dev eth0
qdisc noqueue 0: root refcnt 2
qdisc ingress ffff: parent ffff:fff1 ----------------
```

The ingress qdisc's handle is always **`ffff:`**, and its filters hang on it. **`match u32 0 0`** matches every packet: any word, masked with 0, is 0. **`police rate 5mbit burst 64k drop`** lets through 5 Mbit/s, and 64 KB at once after a pause, and drops the rest. u32 needs a `flowid`, and `:1` is a placeholder, since there are no classes on the ingress side.

```console runnable
$ sudo ip netns exec sender iperf3 -c 10.124.0.1 -t 4 -f m | grep -E 'sender|receiver'
[  5]   0.00-4.00   sec  1.38 MBytes  2.88 Mbits/sec  276            sender
[  5]   0.00-4.00   sec  1.12 MBytes  2.36 Mbits/sec                  receiver

$ sudo tc -n receiver -s filter show dev eth0 ingress | tail -n 4
 police 0x1 rate 5Mbit burst 64Kb mtu 2Kb action drop overhead 0b
	ref 1 bind 1  installed 4 sec used 0 sec firstused 4 sec

 Sent 1738961 bytes 1201 pkts (dropped 73, overlimits 73)
```

The policer allowed 5 Mbit/s, and TCP got about half of it, with hundreds of segments sent again. A shaper delays the packet that is over the rate, and TCP finds a speed that fits the queue; a policer drops it, and TCP, which takes every loss for congestion, slows down hard, speeds up, and is cut again. `police 0x1` is the action's index, and the counters say how many packets the policer passed and dropped. This is what a provider's network often does to traffic above what a customer pays for, and the reason to shape your own traffic below that rate, on your side of the line.

To shape arriving traffic rather than police it, the usual trick sends it with the `mirred` action to an **ifb** device, an interface whose sending side takes what it is given, and shapes that. This sandbox's kernel has no ifb devices, so this lesson stops at policing.

## Keeping it

Everything `tc` sets is gone when the machine restarts, or the interface is deleted. To keep it, systemd-networkd can set qdiscs from an interface's `.network` file, in sections such as `[TokenBucketFilter]`, `[HierarchyTokenBucket]` and `[HierarchyTokenBucketClass]`, described in systemd.network(5); NetworkManager has the `tc.qdiscs` setting; or a unit can run the same `tc` commands when the interface comes up.

## Cleaning up

```console runnable
$ sudo pkill -x iperf3

$ sudo ip -all netns delete
```

## Mistakes

- **Shaping on the wrong side.** A root qdisc shapes what an interface sends. To limit downloads, shape on the router's interface towards the machine, or police where they arrive.
- **Writing `kbps` for kilobits.** In tc, `kbps` and `mbps` are bytes a second, eight times `kbit` and `mbit`.
- **An htb tree without a `default`.** Whatever no filter matches goes out direct, unshaped; `direct_packets_stat` counts it.
- **Children's rates that add up to more than their parent's.** The parent can't give every child its guarantee at once; keep the sum at or under the parent's rate.
- **Reading class numbers as decimal.** `1:10` is class sixteen, and `default 10` means `1:10`, not class ten. Write each class the same way everywhere and it does not matter.
- **A burst smaller than one packet.** A packet bigger than the bucket never fits, and is dropped.
- **Policing TCP and expecting the policed rate.** TCP takes the drops for congestion and gets well under it; shape, if the traffic is yours.
- **Setting a long queue to stop drops.** It slows every packet behind it, and the drops come back as soon as the queue is full; give each flow its own queue instead.

## Check yourself

```quiz
id: ts-egress
question: "To slow a machine's downloads, someone adds `tbf rate 5mbit burst 32kbit latency 50ms` as the root qdisc of the machine's own eth0. What happens to the downloads?"
options:
  - "They are limited to 5 Mbit/s"
  - text: "Almost nothing: a root qdisc queues what eth0 sends, which for a download is little more than its ACKs"
    correct: true
  - "They stop: tbf drops whatever is above the rate"
  - "They are limited to 5 MB/s, since `mbit` means megabytes"
explain: "A qdisc at the root works on packets the interface sends. A download's data arrives on eth0 and has already crossed the link; to limit it, shape on the sending side, or police it as it arrives with an `ingress` qdisc."
```

```quiz
id: ts-kbps
question: "`tc qdisc add dev eth0 root tbf rate 100kbps burst 10k latency 50ms`. What rate does eth0 get?"
options:
  - "100 kilobits a second"
  - "100 megabits a second"
  - "10 kilobytes a second, the burst"
  - text: "800 kilobits a second"
    correct: true
explain: "In tc, `kbps` is kilobytes a second, eight times `kbit`. tc shows the rate as `800Kbit`."
```

```quiz
id: ts-htb-borrow
question: "An htb class `1:1` has `rate 10mbit`. Its children are `1:10` with `rate 6mbit ceil 10mbit` and `1:20` with `rate 4mbit ceil 4mbit`. Only `1:10` has traffic. About how fast does it send?"
options:
  - "6 Mbit/s, its rate"
  - text: "10 Mbit/s: it borrows what `1:20` is not using, up to its ceil"
    correct: true
  - "4 Mbit/s, the smallest ceil"
  - "16 Mbit/s, its rate and its ceil together"
explain: "A class's rate is guaranteed, and above it the class borrows from its parent whatever its siblings leave, up to its ceil. `1:20` could not borrow, since its ceil equals its rate."
```

```quiz
id: ts-default
question: "An htb root is added with no `default`, with classes, and filters for ports 22 and 443 only. What happens to traffic to port 80?"
options:
  - "It is dropped, since no class takes it"
  - "It goes to the first class that was added"
  - text: "It goes out direct, unshaped, counted in `direct_packets_stat`"
    correct: true
  - "It waits until a filter matches it"
explain: "Without a default, htb sends what no filter matches past all its classes. Add `default` with a class's number to shape it."
```

```quiz
id: ts-police-tcp
question: "An ingress policer allows 5 Mbit/s, and a TCP upload through it gets about 2.5. Why?"
options:
  - text: "The policer drops what is over the rate, and TCP slows down hard at every loss"
    correct: true
  - "The policer counts the ACKs going the other way too"
  - "`mbit` in tc means half a million bits"
  - "TCP and IP headers are half of each packet"
explain: "A policer has no queue to delay packets in, so it drops them. TCP takes each loss for congestion and cuts its sending, then grows it again, and the average stays well under the rate. A shaper delays instead, and TCP settles close to the rate."
```

```quiz
id: ts-overlimits
question: "`tc -s qdisc show` for a tbf says `dropped 0, overlimits 5267`. What happened?"
options:
  - "5267 packets were dropped"
  - "5267 packets went out above the rate"
  - "5267 bytes are waiting in the queue"
  - text: "Packets often had to wait for tokens, and none were thrown away"
    correct: true
explain: "`overlimits` counts the times a packet found the bucket empty and waited: the shaper at work. `dropped` counts what was thrown away, and `backlog` what waits now."
```

```quiz
id: ts-bloat
question: "A link shaped with `tbf rate 10mbit burst 32kbit latency 400ms` is full with a download, and pings across it take 90 ms instead of a tenth of one. Which change brings the pings down without lowering the rate?"
options:
  - "A larger `burst`, so packets leave sooner"
  - text: "An `sfq` in tbf's class, so that the ping has a queue of its own"
    correct: true
  - "A larger `latency`, so that fewer packets are dropped"
  - "The same tbf on the receiving side"
explain: "The pings wait behind the download in one long queue. A queue for each flow, from `sfq`, `fq_codel` or `cake`, lets the ping go after at most one of the download's packets."
```

```command
id: ts-tbf-cmd
question: "Limit what eth0 sends to 1 Mbit/s, with a burst of 10 KB and at most 70 ms of queue."
accept:
  - "sudo tc qdisc add dev eth0 root tbf rate 1mbit burst 10kb latency 70ms"
pattern: '^sudo tc qdisc (add|replace) dev eth0 root tbf(?=.* rate 1mbit( |$))(?=.* burst (10kb?|10240)( |$))(?=.* latency 70ms( |$))( (rate 1mbit|burst (10kb?|10240)|latency 70ms)){3}$'
explain: "`tbf` at the root shapes everything eth0 sends. `rate` is in bits a second, `burst` in bytes, and `latency` the longest a packet may wait before it is dropped."
```

```command
id: ts-show-cmd
question: "Show eth0's qdiscs, with their counters."
accept:
  - "tc -s qdisc show dev eth0"
pattern: '^(sudo )?tc -s(tats|tatistics)? qdisc (show|list|ls) dev eth0$'
explain: "`-s` adds what each qdisc has sent, dropped and held back, and what is waiting in its queue."
```

```command
id: ts-class-cmd
question: "Under the htb class `1:1` on eth0, add a class `1:30` that is guaranteed 2 Mbit/s and may borrow up to 8."
accept:
  - "sudo tc class add dev eth0 parent 1:1 classid 1:30 htb rate 2mbit ceil 8mbit"
pattern: '^sudo tc class (add|replace) dev eth0 (parent 1:1 classid 1:30|classid 1:30 parent 1:1) htb (rate 2mbit ceil 8mbit|ceil 8mbit rate 2mbit)$'
explain: "`rate` is what the class is guaranteed, and `ceil` the most it may have when it borrows from its parent."
```

## Practice

```task
id: ts-limit
title: Backups that fill the line
goal: |
  The namespace `up` sends backups to `down`, at `10.125.0.1`, and while they run nothing else gets through. Limit everything `up` sends on its eth0 to 2 Mbit/s.
setup: |
  for n in up down; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in up down; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n up link add eth0 type veth peer name eth0 netns down
  sudo ip -n down addr add 10.125.0.1/24 dev eth0; sudo ip -n up addr add 10.125.0.2/24 dev eth0
  sudo ip -n down link set eth0 up; sudo ip -n up link set eth0 up
hints:
  - 'A root qdisc shapes what an interface sends, so the limit goes on `up`''s eth0.'
  - '`tbf` holds an interface to one rate, with a `burst` and a `latency`.'
  - '`sudo tc -n up qdisc add dev eth0 root tbf rate 2mbit burst 32kbit latency 50ms`'
checks:
  - name: up's eth0 has a qdisc that shapes it
    run: |
      q=$(sudo tc -n up qdisc show dev eth0 | awk '$4 == "root" {print $2}')
      case "$q" in noqueue|"") echo "up's eth0 has no qdisc";; *) echo "up shapes its eth0 with $q";; esac
    match: "up shapes its eth0 with [a-z_]+"
  - name: a transfer from up arrives at about 2 Mbit/s
    run: |
      sudo ip netns pids up | xargs -r sudo kill -9
      sudo setsid -f ip netns exec up timeout 15 sh -c 'head -c 500000 /dev/zero | nc -N -l 10.125.0.2 9700' < /dev/null > /dev/null 2>&1
      i=0; until sudo ip netns exec up ss -Htln 'sport = :9700' | grep -q LISTEN; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
      sudo ip netns exec down timeout 12 python3 - <<'EOF'
      import socket, time
      c = socket.create_connection(("10.125.0.2", 9700), timeout=10)
      n = len(c.recv(65536))
      t = time.monotonic()
      while True:
          d = c.recv(65536)
          if not d:
              break
          n += len(d)
      rate = n * 8 / max(time.monotonic() - t, 1e-6) / 1e6
      print("about 2 Mbit/s" if 1.6 <= rate <= 2.4 else "%.1f Mbit/s" % rate)
      EOF
    expect: "about 2 Mbit/s"
solution: |
  sudo tc -n up qdisc add dev eth0 root tbf rate 2mbit burst 32kbit latency 50ms
```

```task
id: ts-share
title: Keep SSH usable
goal: |
  Traffic from the namespace `gw` to `lan`, at `10.126.0.1`, leaves on gw's eth0, which must carry no more than 5 Mbit/s. Share it with htb: SSH, traffic to port 22, is guaranteed 1 Mbit/s, everything else is guaranteed 4, and either may use all 5 Mbit/s while the other is quiet.
setup: |
  for n in gw lan; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in gw lan; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n gw link add eth0 type veth peer name eth0 netns lan
  sudo ip -n lan addr add 10.126.0.1/24 dev eth0; sudo ip -n gw addr add 10.126.0.2/24 dev eth0
  sudo ip -n lan link set eth0 up; sudo ip -n gw link set eth0 up
hints:
  - 'An htb root with a `default`, one class for the whole 5 Mbit/s, and two classes under it, each with a `rate` and a `ceil`.'
  - 'A `u32` filter on the root, `match ip dport 22 0xffff`, sends SSH to its class; `default` takes the rest.'
  - '`tc qdisc add ... root handle 1: htb default 20`, `tc class add ... parent 1: classid 1:1 htb rate 5mbit`, then `1:10` and `1:20` under `1:1`.'
checks:
  - name: SSH's class is guaranteed 1 Mbit/s and may borrow up to 5
    run: |
      sudo ip netns exec gw python3 - 22 <<'EOF'
      import json, socket, subprocess, sys, time
      port = int(sys.argv[1])
      def leaves():
          out = subprocess.run(["tc", "-j", "-s", "class", "show", "dev", "eth0"], capture_output=True, text=True).stdout
          classes = json.loads(out or "[]")
          parents = {c.get("parent") for c in classes}
          return {c["handle"]: c for c in classes if c["handle"] not in parents}
      subprocess.run(["ping", "-c", "1", "-W", "1", "10.126.0.1"], capture_output=True)
      before = leaves()
      for i in range(20):
          s = socket.socket()
          s.setblocking(False)
          try:
              s.connect(("10.126.0.1", port))
          except OSError:
              pass
          s.close()
      time.sleep(0.3)
      after = leaves()
      grew = [h for h in after if after[h]["stats"]["packets"] - before.get(h, after[h])["stats"]["packets"] >= 20]
      name = "port 22" if port == 22 else "other"
      if len(grew) != 1:
          print("%s: in no class of its own" % name)
      else:
          c = after[grew[0]]
          print("%s: rate %gMbit ceil %gMbit" % (name, c["rate"] * 8 / 1e6, c["ceil"] * 8 / 1e6))
      EOF
    expect: "port 22: rate 1Mbit ceil 5Mbit"
  - name: other traffic is guaranteed 4 Mbit/s and may borrow up to 5
    run: |
      sudo ip netns exec gw python3 - 8080 <<'EOF'
      import json, socket, subprocess, sys, time
      port = int(sys.argv[1])
      def leaves():
          out = subprocess.run(["tc", "-j", "-s", "class", "show", "dev", "eth0"], capture_output=True, text=True).stdout
          classes = json.loads(out or "[]")
          parents = {c.get("parent") for c in classes}
          return {c["handle"]: c for c in classes if c["handle"] not in parents}
      subprocess.run(["ping", "-c", "1", "-W", "1", "10.126.0.1"], capture_output=True)
      before = leaves()
      for i in range(20):
          s = socket.socket()
          s.setblocking(False)
          try:
              s.connect(("10.126.0.1", port))
          except OSError:
              pass
          s.close()
      time.sleep(0.3)
      after = leaves()
      grew = [h for h in after if after[h]["stats"]["packets"] - before.get(h, after[h])["stats"]["packets"] >= 20]
      name = "port 22" if port == 22 else "other"
      if len(grew) != 1:
          print("%s: in no class of its own" % name)
      else:
          c = after[grew[0]]
          print("%s: rate %gMbit ceil %gMbit" % (name, c["rate"] * 8 / 1e6, c["ceil"] * 8 / 1e6))
      EOF
    expect: "other: rate 4Mbit ceil 5Mbit"
  - name: a transfer alone gets about 5 Mbit/s
    run: |
      sudo ip netns pids gw | xargs -r sudo kill -9
      sudo setsid -f ip netns exec gw timeout 15 sh -c 'head -c 1000000 /dev/zero | nc -N -l 10.126.0.2 9800' < /dev/null > /dev/null 2>&1
      i=0; until sudo ip netns exec gw ss -Htln 'sport = :9800' | grep -q LISTEN; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
      sudo ip netns exec lan timeout 12 python3 - <<'EOF'
      import socket, time
      c = socket.create_connection(("10.126.0.2", 9800), timeout=10)
      n = len(c.recv(65536))
      t = time.monotonic()
      while True:
          d = c.recv(65536)
          if not d:
              break
          n += len(d)
      rate = n * 8 / max(time.monotonic() - t, 1e-6) / 1e6
      print("about 5 Mbit/s" if 4.2 <= rate <= 5.6 else "%.1f Mbit/s" % rate)
      EOF
    expect: "about 5 Mbit/s"
solution: |
  sudo tc -n gw qdisc add dev eth0 root handle 1: htb default 20
  sudo tc -n gw class add dev eth0 parent 1: classid 1:1 htb rate 5mbit
  sudo tc -n gw class add dev eth0 parent 1:1 classid 1:10 htb rate 1mbit ceil 5mbit
  sudo tc -n gw class add dev eth0 parent 1:1 classid 1:20 htb rate 4mbit ceil 5mbit
  sudo tc -n gw filter add dev eth0 parent 1: protocol ip u32 match ip dport 22 0xffff flowid 1:10
```

```task
id: ts-police
title: Hold the line at the door
goal: |
  The namespace `edge` receives from `wan`, at `10.127.0.2`, and `wan` is not yours to change. Drop whatever IPv4 traffic arrives on edge's eth0 above 3 Mbit/s.
setup: |
  for n in edge wan; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in edge wan; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n edge link add eth0 type veth peer name eth0 netns wan
  sudo ip -n edge addr add 10.127.0.1/24 dev eth0; sudo ip -n wan addr add 10.127.0.2/24 dev eth0
  sudo ip -n edge link set eth0 up; sudo ip -n wan link set eth0 up
hints:
  - 'Arriving traffic can only be policed, on an `ingress` qdisc.'
  - 'A filter on `parent ffff:` that matches every packet, `u32 match u32 0 0`, with a `police` action that drops what is over the rate.'
  - '`... filter add dev eth0 parent ffff: protocol ip u32 match u32 0 0 police rate 3mbit burst 64k drop flowid :1`'
checks:
  - name: edge's eth0 polices arriving traffic at 3 Mbit/s, and wan is unchanged
    run: |
      r=$(sudo tc -n edge filter show dev eth0 ingress 2>/dev/null | grep -oE 'police 0x[0-9a-f]+ rate [^ ]+' | awk '{print $4}' | head -n 1)
      w=$(sudo tc -n wan qdisc show dev eth0 | awk '{print $2}' | tr '\n' ' ')
      echo "edge polices at ${r:-nothing}, wan has ${w}"
    expect: "edge polices at 3Mbit, wan has noqueue "
  - name: a transfer from wan arrives at no more than 3 Mbit/s
    run: |
      sudo ip netns pids wan | xargs -r sudo kill -9
      sudo setsid -f ip netns exec wan timeout 20 sh -c 'head -c 1000000 /dev/zero | nc -N -l 10.127.0.2 9900' < /dev/null > /dev/null 2>&1
      i=0; until sudo ip netns exec wan ss -Htln 'sport = :9900' | grep -q LISTEN; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
      sudo ip netns exec edge timeout 18 python3 - <<'EOF'
      import socket, time
      c = socket.create_connection(("10.127.0.2", 9900), timeout=15)
      n = len(c.recv(65536))
      t = time.monotonic()
      while True:
          d = c.recv(65536)
          if not d:
              break
          n += len(d)
      rate = n * 8 / max(time.monotonic() - t, 1e-6) / 1e6
      print("at most 3 Mbit/s" if n == 1000000 and rate <= 3.2 else "%d bytes at %.1f Mbit/s" % (n, rate))
      EOF
    expect: "at most 3 Mbit/s"
solution: |
  sudo tc -n edge qdisc add dev eth0 ingress
  sudo tc -n edge filter add dev eth0 parent ffff: protocol ip u32 match u32 0 0 police rate 3mbit burst 64k drop flowid :1
```
