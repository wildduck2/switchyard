---
id: ip-and-icmp
title: "IP and ICMP"
summary: "Build two networks joined by a router, and follow IP across it: the fields of an IPv4 and an IPv6 header, the TTL that stops a packet going round for ever, the fragments a packet too big is cut into, and the ICMP messages a router sends back when it cannot deliver: time exceeded, unreachable, and too big. Then set IPv4 and IPv6 side by side."
minutes: 50
objectives:
  - Turn a Linux machine into a router, and say what the TTL and the hop limit count
  - Read every field of an IPv4 header in a capture, and the fields of an IPv6 one
  - Explain when a packet is cut into fragments, by whom, and how the fragments are put back together
  - Read ICMP's echo, time exceeded, destination unreachable, fragmentation needed and packet too big messages, and say which router sent each
  - Name the major differences between IPv4 and IPv6
sources:
  - title: "RFC 791: Internet Protocol"
    url: https://www.rfc-editor.org/rfc/rfc791
  - title: "RFC 792: Internet Control Message Protocol"
    url: https://www.rfc-editor.org/rfc/rfc792
  - title: "RFC 8200: Internet Protocol, Version 6 (IPv6) Specification"
    url: https://www.rfc-editor.org/rfc/rfc8200
  - title: "RFC 4443: ICMPv6 for the Internet Protocol Version 6"
    url: https://www.rfc-editor.org/rfc/rfc4443
  - title: "LPI 109.1: Fundamentals of internet protocols"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#109.1_Fundamentals_of_internet_protocols_.28weight:_4.29
  - title: "ping(8)"
    url: https://man7.org/linux/man-pages/man8/ping.8.html
  - title: "ip-sysctl: IP Sysctl"
    url: https://docs.kernel.org/networking/ip-sysctl.html
  - title: "pcap-filter(7)"
    url: https://www.tcpdump.org/manpages/pcap-filter.7.html
resources:
  - title: "IANA: ICMP type numbers"
    url: https://www.iana.org/assignments/icmp-parameters/icmp-parameters.xhtml
    kind: reference
    note: "Every ICMP type and code, with the RFC that defines it."
  - title: "IANA: ICMPv6 parameters"
    url: https://www.iana.org/assignments/icmpv6-parameters/icmpv6-parameters.xhtml
    kind: reference
    note: "The same for ICMPv6, neighbour discovery's types among them."
---

## Two networks and a router

Ethernet carries a frame across one network, as far as its switches reach. **IP**, the Internet Protocol, carries a packet across many: from network to network, through **routers**, each of which looks at the packet's destination address and sends it one network nearer. Build two networks, `10.0.1.0/24` and `10.0.2.0/24`, with a client on one, a server on the other, and a router joined to both:

```console runnable
$ mkdir -p ~/lab/how-networks-work/ip-and-icmp; cd ~/lab/how-networks-work/ip-and-icmp

$ for n in client router server; do sudo ip netns add $n; done

$ sudo ip -n client link add eth0 address 02:00:00:00:01:01 type veth peer eth0 netns router address 02:00:00:00:01:fe

$ sudo ip -n router link add eth1 address 02:00:00:00:02:fe type veth peer eth0 netns server address 02:00:00:00:02:02
```

The router has two interfaces, `eth0` on the client's network and `eth1` on the server's, and an address on each:

```console runnable
$ sudo ip -n client addr add 10.0.1.1/24 dev eth0; sudo ip -n router addr add 10.0.1.254/24 dev eth0

$ sudo ip -n router addr add 10.0.2.254/24 dev eth1; sudo ip -n server addr add 10.0.2.2/24 dev eth0

$ sudo ip -n client link set eth0 up; sudo ip -n router link set eth0 up; sudo ip -n router link set eth1 up; sudo ip -n server link set eth0 up
```

The client knows only its own network. A **default route** tells it where to send everything else: to the router, `10.0.1.254`. The server gets one the other way. *The routing table* reads routes in full:

```console runnable
$ sudo ip -n client route add default via 10.0.1.254; sudo ip -n server route add default via 10.0.2.254
```

## A host is not a router

Capture on the client's cable for the whole of the IPv4 part. **`-U`** writes each packet to the file the moment it is captured, so the file can be read while the capture runs, and `icmp` keeps ICMP, which is all `ping` sends:

```console runnable
$ sudo ip netns exec client tcpdump -i eth0 --immediate-mode -U -w ip.pcap icmp 2> ip.log &
[1] 13558
```

A router passes on packets that are not for it; a host drops them. Which one a Linux machine is, a setting of each network namespace says: **`net.ipv4.ip_forward`** for IPv4, and `net.ipv6.conf.all.forwarding` for IPv6. **`sysctl`** reads them, inside the router:

```console runnable
$ sudo ip netns exec router sysctl net.ipv4.ip_forward net.ipv6.conf.all.forwarding
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 0
```

IPv4 forwarding is on already. A new network namespace copies its IPv4 settings from the machine's first one, the one the kernel started with, and on the machine under this lab that one forwards. IPv6's settings start from the kernel's defaults, where forwarding is off. On a machine of your own both are usually off, until something turns them on: Docker does, for its containers. **`sysctl -w`** sets a value. Turn IPv4's off, to see what a host does with a packet that is not for it:

```console runnable
$ sudo ip netns exec router sysctl -w net.ipv4.ip_forward=0
net.ipv4.ip_forward = 0

$ sudo ip netns exec client ping -c 1 -W 1 10.0.2.2
PING 10.0.2.2 (10.0.2.2) 56(84) bytes of data.

--- 10.0.2.2 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms
```

Nothing came back. The client sent the packet to the router, and the router, a host now, dropped it without a word. Turn both on:

```console runnable
$ sudo ip netns exec router sysctl -w net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1

$ sudo ip netns exec client ping -c 1 10.0.2.2
PING 10.0.2.2 (10.0.2.2) 56(84) bytes of data.
64 bytes from 10.0.2.2: icmp_seq=1 ttl=63 time=0.107 ms

--- 10.0.2.2 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.107/0.107/0.107/0.000 ms
```

It answers, with **`ttl=63`**, where a ping on one network said 64: the reply crossed a router, and the router took one off. That comes back below.

## The IPv4 header

**`-v`** has tcpdump print the IP header's fields, and **`-x`** the packet itself in hex, from the IP header on:

```console runnable
$ tcpdump -r ip.pcap -nn -v -x -c 1 'icmp[icmptype] == icmp-echo'
reading from file ip.pcap, link-type EN10MB (Ethernet), snapshot length 262144
11:53:55.938655 IP (tos 0x0, ttl 64, id 28494, offset 0, flags [DF], proto ICMP (1), length 84)
    10.0.1.1 > 10.0.2.2: ICMP echo request, id 13601, seq 1, length 64
	0x0000:  4500 0054 6f4e 4000 4001 b458 0a00 0101
	0x0010:  0a00 0202 0800 5ac8 3521 0001 5385 e46a
	0x0020:  0000 0000 6352 0e00 0000 0000 1011 1213
	0x0030:  1415 1617 1819 1a1b 1c1d 1e1f 2021 2223
	0x0040:  2425 2627 2829 2a2b 2c2d 2e2f 3031 3233
	0x0050:  3435 3637
```

`icmp[icmptype]` is the type byte of the ICMP header, `icmp-echo` names the value an echo request has, and `-c 1` stops after the first packet that matches. The first 20 bytes of the hex are the IPv4 header, field by field:

| Bytes | Here | Field | What it says |
|---|---|---|---|
| 0, high half | `4` | version | IPv4 |
| 0, low half | `5` | header length | in 4-byte words: 5 is 20 bytes, the header with no options |
| 1 | `00` | type of service | `tos 0x0`: a priority (DSCP) and congestion bits (ECN) the sender may set |
| 2–3 | `0054` | total length | `length 84`: header and payload, in bytes |
| 4–5 | `6f4e` | identification | `id 28494`: a number for the packet, shared by its fragments |
| 6–7 | `4000` | flags and fragment offset | `flags [DF]`: don't fragment; `offset 0`: the start of the payload |
| 8 | `40` | time to live | `ttl 64` |
| 9 | `01` | protocol | `proto ICMP (1)`: what the payload is |
| 10–11 | `b458` | header checksum | a sum of the header, checked and rewritten by every router |
| 12–15 | `0a00 0101` | source address | `10.0.1.1` |
| 16–19 | `0a00 0202` | destination address | `10.0.2.2` |

The ICMP message starts at byte 20: type `08`, echo request, code `00`, its own checksum `5ac8`, and `3521` and `0001`, the `id 13601` and `seq 1` tcpdump printed. The rest is ping's 56 bytes of data, which start with the time the request was sent. A header longer than 20 bytes would carry **options** after the addresses, which almost nothing sends today.

## Time to live

Routes can be wrong, and two routers that each think the other is the way can pass a packet back and forth. The **TTL**, time to live, ends that: every router takes one off before it sends a packet on, and a router that brings it to 0 drops the packet and tells the sender, with an ICMP **time exceeded** message. Linux starts at 64. **`ping -t`** sets it, and a TTL of 1 dies at the first router:

```console runnable
$ sudo ip netns exec client ping -c 1 -t 1 10.0.2.2
PING 10.0.2.2 (10.0.2.2) 56(84) bytes of data.
From 10.0.1.254 icmp_seq=1 Time to live exceeded

--- 10.0.2.2 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms

$ tcpdump -r ip.pcap -nn -v 'icmp[icmptype] == icmp-timxceed'
reading from file ip.pcap, link-type EN10MB (Ethernet), snapshot length 262144
11:53:57.570288 IP (tos 0xc0, ttl 64, id 1018, offset 0, flags [none], proto ICMP (1), length 112)
    10.0.1.254 > 10.0.1.1: ICMP time exceeded in-transit, length 92
	IP (tos 0x0, ttl 1, id 29427, offset 0, flags [DF], proto ICMP (1), length 84)
    10.0.1.1 > 10.0.2.2: ICMP echo request, id 13653, seq 1, length 64
```

The message is from the router, `10.0.1.254`, and inside it is the packet that died: an ICMP error carries the IP header of the packet that caused it and the start of its payload, so the sender can tell which of its packets it is about. `ttl 1` there is the TTL the packet arrived with. Sending packets with a TTL of 1, 2, 3 and so on, and noting who answers each, is how `traceroute` finds every router on a path, which *Reachability* uses.

## Unreachable

A router that has no route to a packet's destination drops it, and sends back **destination unreachable**. This router knows only its two networks:

```console runnable
$ sudo ip netns exec client ping -c 1 -W 1 10.0.9.9
PING 10.0.9.9 (10.0.9.9) 56(84) bytes of data.
From 10.0.1.254 icmp_seq=1 Destination Net Unreachable

--- 10.0.9.9 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
```

A destination on a network it does reach, but which no host answers, is unreachable too. The router asks for its MAC address with ARP, three times a second apart, and gives up:

```console runnable
$ sudo ip netns exec client ping -c 1 -W 5 10.0.2.9
PING 10.0.2.9 (10.0.2.9) 56(84) bytes of data.
From 10.0.1.254 icmp_seq=1 Destination Host Unreachable

--- 10.0.2.9 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
```

A destination unreachable message has a **code** that says why. Net unreachable is code 0 and host unreachable code 1. Code 3, port unreachable, comes from the destination itself, as *Layers and encapsulation* saw, when a UDP datagram arrives for a port nothing listens on. Code 4 is the next section's.

## Fragments

Every link has an MTU, the largest packet it carries: 1500 bytes on Ethernet, as *Ethernet and switching* found. A bigger packet is cut into **fragments**, each a packet of its own with a copy of the header. Send the router 2000 bytes of data:

```console runnable
$ sudo ip netns exec client ping -c 1 -s 2000 10.0.1.254
PING 10.0.1.254 (10.0.1.254) 2000(2028) bytes of data.
2008 bytes from 10.0.1.254: icmp_seq=1 ttl=64 time=0.079 ms

--- 10.0.1.254 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.079/0.079/0.079/0.000 ms

$ tcpdump -r ip.pcap -nn -v dst 10.0.1.254
reading from file ip.pcap, link-type EN10MB (Ethernet), snapshot length 262144
11:54:01.304154 IP (tos 0x0, ttl 64, id 64997, offset 0, flags [+], proto ICMP (1), length 1500)
    10.0.1.1 > 10.0.1.254: ICMP echo request, id 13710, seq 1, length 1480
11:54:01.304203 IP (tos 0x0, ttl 64, id 64997, offset 1480, flags [none], proto ICMP (1), length 548)
    10.0.1.1 > 10.0.1.254: ip-proto-1
```

The 2008 bytes of ICMP, 8 of header and 2000 of data, went as two packets with the same `id`:

- The first, `length 1500`, carries the first 1480 bytes of the payload, `offset 0`. **`flags [+]`** is the **more fragments** flag: there is more after it.
- The second, `length 548`, carries the other 528, `offset 1480`: where its bytes go in the whole. Without `+`, it is the last. tcpdump can only call it `ip-proto-1`, protocol 1, since the ICMP header is in the first.

The receiver, and only the receiver, puts them back together, by `id`, by offset, and by the last one's missing `+`. Offsets are counted in 8 bytes, so every fragment but the last carries a multiple of 8. Lose one fragment and the whole packet is lost.

A router can fragment a packet too, when the next link's MTU is smaller, unless the packet says **DF**, don't fragment, as the pings above did. Then the router drops it, and sends back ICMP **fragmentation needed**, code 4 of destination unreachable, with the MTU that would fit. Give the server's network an MTU of 1400, on both of its ends: of two ends that disagree, the one with the smaller MTU drops the bigger frames the other sends.

```console runnable
$ sudo ip -n router link set eth1 mtu 1400; sudo ip -n server link set eth0 mtu 1400
```

**`-M do`** sets DF and forbids fragmenting even at the sender:

```console runnable
$ sudo ip netns exec client ping -c 1 -M do -s 1450 10.0.2.2
PING 10.0.2.2 (10.0.2.2) 1450(1478) bytes of data.
From 10.0.1.254 icmp_seq=1 Frag needed and DF set (mtu = 1400)

--- 10.0.2.2 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
```

The client keeps what it was told. **`ip route get`** shows the route a packet to an address would take, and now an MTU learned for it:

```console runnable
$ sudo ip -n client route get 10.0.2.2
10.0.2.2 via 10.0.1.254 dev eth0 src 10.0.1.1 uid 0
    cache expires 599sec mtu 1400
```

`cache expires` is how long it keeps it, ten minutes. A ping without `-M do` sets DF too, but lets the sender fragment, so the same ping now goes as two fragments that fit, cut by the client:

```console runnable
$ sudo ip netns exec client ping -c 1 -s 1450 10.0.2.2
PING 10.0.2.2 (10.0.2.2) 1450(1478) bytes of data.
1458 bytes from 10.0.2.2: icmp_seq=1 ttl=63 time=0.111 ms

--- 10.0.2.2 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.111/0.111/0.111/0.000 ms

$ sudo pkill -x tcpdump; wait %1
[1]+  Done                       sudo ip netns exec client tcpdump -i eth0 --immediate-mode -U -w ip.pcap icmp 2> ip.log
```

Finding the smallest MTU on a path this way is **path MTU discovery**, and *MTU and path MTU* follows it to where it breaks.

## IPv6

**IPv6** does the same job with addresses of 128 bits, written as eight groups of four hex digits, with one run of zero groups shortened to `::`. Give every interface an IPv6 address too, on the networks `fd00:1::/64` and `fd00:2::/64`, and the hosts a default route. Before IPv6 uses a new address it checks for a second or so that no one else on the network has it; **`nodad`** skips the check, so the addresses work at once:

```console runnable
$ sudo ip -n client addr add fd00:1::1/64 dev eth0 nodad; sudo ip -n router addr add fd00:1::fe/64 dev eth0 nodad

$ sudo ip -n router addr add fd00:2::fe/64 dev eth1 nodad; sudo ip -n server addr add fd00:2::2/64 dev eth0 nodad

$ sudo ip -n client route add default via fd00:1::fe; sudo ip -n server route add default via fd00:2::fe
```

Capture again, with `icmp6`, and leave out the router solicitations every host sends to `ff02::2` now and then:

```console runnable
$ sudo ip netns exec client tcpdump -i eth0 --immediate-mode -U -w ip6.pcap 'icmp6 and not dst ff02::2' 2> ip6.log &
[1] 13853

$ sudo ip netns exec client ping -c 1 fd00:2::2
PING fd00:2::2 (fd00:2::2) 56 data bytes
64 bytes from fd00:2::2: icmp_seq=1 ttl=63 time=0.095 ms

--- fd00:2::2 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.095/0.095/0.095/0.000 ms

$ sudo ip netns exec client ping -c 1 -t 1 fd00:2::2
PING fd00:2::2 (fd00:2::2) 56 data bytes
From fd00:1::fe icmp_seq=1 Time exceeded: Hop limit

--- fd00:2::2 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms

$ sudo ip netns exec client ping -c 1 -s 1450 fd00:2::2
PING fd00:2::2 (fd00:2::2) 1450 data bytes
From fd00:1::fe icmp_seq=1 Packet too big: mtu=1400

--- fd00:2::2 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms

$ sudo pkill -x tcpdump; wait %1
[1]+  Done                       sudo ip netns exec client tcpdump -i eth0 --immediate-mode -U -w ip6.pcap 'icmp6 and not dst ff02::2' 2> ip6.log
```

The same three stories: through the router, `ttl=63`; a hop limit of 1, time exceeded; and too big for the server's network, which an IPv6 router never fragments. It sends ICMPv6 **packet too big**, whatever the packet asked, and only the sender may cut it up. Read the capture:

```console runnable
$ tcpdump -r ip6.pcap -nn -v -c 4
reading from file ip6.pcap, link-type EN10MB (Ethernet), snapshot length 262144
11:54:02.958409 IP6 (hlim 255, next-header ICMPv6 (58), payload length 32) fd00:1::1 > ff02::1:ff00:fe: [icmp6 sum ok] ICMP6, neighbor solicitation, length 32, who has fd00:1::fe
	  source link-address option (1), length 8 (1): 02:00:00:00:01:01
11:54:02.958440 IP6 (hlim 255, next-header ICMPv6 (58), payload length 32) fd00:1::fe > fd00:1::1: [icmp6 sum ok] ICMP6, neighbor advertisement, length 32, tgt is fd00:1::fe, Flags [router, solicited, override]
	  destination link-address option (2), length 8 (1): 02:00:00:00:01:fe
11:54:02.958445 IP6 (flowlabel 0xc4ef8, hlim 64, next-header ICMPv6 (58), payload length 64) fd00:1::1 > fd00:2::2: [icmp6 sum ok] ICMP6, echo request, id 13869, seq 1
11:54:02.958487 IP6 (flowlabel 0xf176b, hlim 63, next-header ICMPv6 (58), payload length 64) fd00:2::2 > fd00:1::1: [icmp6 sum ok] ICMP6, echo reply, id 13869, seq 1
```

There was no ARP. IPv6 finds a neighbour's MAC address with ICMPv6 instead: a **neighbor solicitation**, "who has `fd00:1::fe`", sent to a multicast group only that address's owner joins, and a **neighbor advertisement** back, which *ARP and neighbor discovery* takes apart. The header fields tcpdump names:

| Field | Here | What it says |
|---|---|---|
| version | 6 | IPv6, in the first 4 bits, as in IPv4 |
| traffic class | 0 | IPv4's type of service; tcpdump shows it as `class` when it is not 0 |
| flow label | `flowlabel 0xc4ef8` | a number the sender gives the packets of one conversation, so that routers can keep them on one path |
| payload length | `payload length 64` | the bytes after the header; the header is always 40 |
| next header | `next-header ICMPv6 (58)` | what follows: IPv4's protocol field |
| hop limit | `hlim 64` | IPv4's TTL, renamed for what it counts |
| source, destination | `fd00:1::1 > fd00:2::2` | 16 bytes each |

No checksum, no identification, no flags or fragment offset, no options. Whatever IPv6 needs beyond the 40 bytes goes in **extension headers**, chained by their next-header fields: fragments get one of their own, sent only by a sender.

## IPv4 and IPv6 side by side

| | IPv4 | IPv6 |
|---|---|---|
| Address | 32 bits, `10.0.1.1` | 128 bits, `fd00:1::1` |
| Header | 20 to 60 bytes, with options | 40 bytes, with extension headers after it |
| Header checksum | yes, rewritten at every router | none: the link and the transport check |
| Fragmented by | the sender, and routers unless DF | the sender only; routers send packet too big |
| Counts its routers in | TTL | hop limit |
| Finds a neighbour's MAC address with | ARP | ICMPv6 neighbour discovery |
| Broadcast | yes, to every host on a network | none: multicast to groups instead |
| An address of its own on every link | only when nothing else is set, `169.254.x.x` | always, `fe80::`, made from the MAC address or at random |
| Configures itself | with DHCP | with router advertisements (SLAAC), or DHCPv6 |
| ICMP | reports errors; IPv4 works without it, if badly | ICMPv6, which IPv6 cannot work without: neighbour discovery runs on it |

*IPv4 addresses* and *IPv6 addresses* read both kinds, and *Dual stack* how a host with both chooses between them.

## ICMP's messages

| Message | ICMP type, code | ICMPv6 type | Sent by | When |
|---|---|---|---|---|
| Echo request, echo reply | 8 and 0 | 128 and 129 | any host | `ping` |
| Destination unreachable | 3 | 1 | a router, or the destination | no route (code 0), no host (1), no one on the port (3) |
| Fragmentation needed, packet too big | 3, code 4 | 2 | a router | the next link's MTU is smaller |
| Time exceeded | 11 | 3 | a router | the TTL or hop limit reached 0 |
| Neighbour solicitation and advertisement | | 135 and 136 | any host | IPv6's ARP |

A firewall that drops all ICMP breaks more than ping: without fragmentation needed and packet too big, a path with a small MTU swallows every big packet in silence.

## Cleaning up

```console runnable
$ sudo ip -all netns delete
```

## Mistakes

- **Forgetting forwarding on a router.** A Linux machine with two networks does not pass packets between them until `net.ipv4.ip_forward` is 1, and IPv6 has a setting of its own. Without it, packets vanish with no ICMP to say so.
- **Taking a new namespace's forwarding for granted, either way.** Its IPv4 settings are copied from the machine's first namespace, and its IPv6 ones are the kernel's defaults. Read them with `sysctl` before you rely on them.
- **Reading `ttl=63` as a fault.** It is how many routers the reply crossed: 64 less the TTL it arrived with, if the sender started at 64. Windows starts at 128, and many routers at 255.
- **Setting a smaller MTU on one end of a link.** Both ends must agree. The end with the bigger MTU sends frames the other drops on arrival, with no ICMP back.
- **Expecting a router to fragment IPv6.** It never does: it sends packet too big, and the sender must send smaller packets.
- **Blocking all ICMP.** Time exceeded and unreachable messages are how hosts learn what went wrong, and fragmentation needed and packet too big are how they find a path's MTU.

## Check yourself

```quiz
id: ii-ttl
question: "A ping reply shows `ttl=61`. The server sent it with a TTL of 64. How many routers did the reply cross?"
options:
  - text: "3"
    correct: true
  - "61"
  - "64"
  - "4"
explain: "Each router takes one off: 64 less 61. The routers on the way there may differ from those on the way back."
```

```quiz
id: ii-df
question: "A router must send a 1478-byte IPv4 packet with DF set onto a link whose MTU is 1400. What does it do?"
options:
  - text: "Drops it, and sends the sender ICMP fragmentation needed with the MTU 1400"
    correct: true
  - "Cuts it into two fragments and sends them"
  - "Sends it anyway; the next router cuts it"
  - "Drops it silently"
explain: "DF forbids fragmenting. The ICMP message tells the sender what would fit, and the sender keeps that MTU for the destination."
```

```quiz
id: ii-frag
question: "A capture shows two packets with `id 512`: one with `offset 0, flags [+]` and `length 1500`, and one with `offset 1480, flags [none]` and `length 120`. How many bytes of payload did the original packet carry?"
options:
  - text: "1580: 1480 in the first and 100 in the second"
    correct: true
  - "1620"
  - "1600"
  - "1500"
explain: "Each fragment has its own 20-byte header. The second starts at offset 1480 and carries 120 less 20 bytes, so the payload ends at 1580."
```

```quiz
id: ii-v6-frag
question: "Who may fragment an IPv6 packet?"
options:
  - text: "Only the host that sends it"
    correct: true
  - "Any router whose next link is too small"
  - "Only the last router before the destination"
  - "Nobody: IPv6 has no fragments"
explain: "IPv6 routers send packet too big. A sender that must send a bigger packet than the path takes uses a fragment extension header."
```

```quiz
id: ii-diff
question: "Which of these is true of IPv6 and not of IPv4?"
options:
  - text: "Every interface has a link-local address, starting `fe80::`"
    correct: true
  - "Packets carry a header checksum"
  - "Hosts find each other's MAC addresses with ARP"
  - "Packets can be sent to every host on a network with a broadcast address"
explain: "IPv6 drops the header checksum, ARP and broadcast. Link-local addresses are always there, and neighbour discovery runs over them."
```

```quiz
id: ii-unreach
question: "`ping 10.0.9.9` prints `From 10.0.1.254 icmp_seq=1 Destination Net Unreachable`. What does that say?"
options:
  - text: "The router at 10.0.1.254 has no route to 10.0.9.9"
    correct: true
  - "10.0.9.9 is up but refuses pings"
  - "The client has no route to 10.0.9.9"
  - "10.0.9.9 is on the network but did not answer ARP"
explain: "The message is from the router that gave up, and net unreachable means no route. Host unreachable would mean it had a route and no host answered."
```

```command
id: ii-forward-cmd
question: "Turn on IPv4 forwarding in the network namespace you are in, with `sysctl`."
accept:
  - "sysctl -w net.ipv4.ip_forward=1"
  - "sudo sysctl -w net.ipv4.ip_forward=1"
pattern: '^(sudo )?sysctl (-w )?net\.ipv4\.ip_forward=1$'
explain: "`net.ipv4.ip_forward` is per network namespace. IPv6 has its own, `net.ipv6.conf.all.forwarding`."
```

## Practice

```task
id: ii-forward
title: Make it a router
goal: |
  The namespaces `client` and `server` are on two networks, joined by the namespace `router`. Their addresses and routes are set, for IPv4 and for IPv6, but `client` reaches neither `10.0.2.2` nor `fd00:2::2`. Make `router` pass packets between them, for both.
setup: |
  for n in client router server; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in client router server; do sudo ip netns add $n; done
  sudo ip -n client link add eth0 type veth peer eth0 netns router
  sudo ip -n router link add eth1 type veth peer eth0 netns server
  sudo ip -n client addr add 10.0.1.1/24 dev eth0; sudo ip -n client addr add fd00:1::1/64 dev eth0 nodad
  sudo ip -n router addr add 10.0.1.254/24 dev eth0; sudo ip -n router addr add fd00:1::fe/64 dev eth0 nodad
  sudo ip -n router addr add 10.0.2.254/24 dev eth1; sudo ip -n router addr add fd00:2::fe/64 dev eth1 nodad
  sudo ip -n server addr add 10.0.2.2/24 dev eth0; sudo ip -n server addr add fd00:2::2/64 dev eth0 nodad
  sudo ip -n client link set eth0 up; sudo ip -n router link set eth0 up; sudo ip -n router link set eth1 up; sudo ip -n server link set eth0 up
  sudo ip -n client route add default via 10.0.1.254; sudo ip -n client route add default via fd00:1::fe
  sudo ip -n server route add default via 10.0.2.254; sudo ip -n server route add default via fd00:2::fe
  sudo ip netns exec router sysctl -q -w net.ipv4.ip_forward=0 net.ipv6.conf.all.forwarding=0
hints:
  - 'A Linux machine forwards packets only when a setting of its network namespace says so.'
  - 'IPv4 and IPv6 have one each: `net.ipv4.ip_forward` and `net.ipv6.conf.all.forwarding`.'
  - '`sudo ip netns exec router sysctl -w NAME=1` sets one in `router`.'
checks:
  - name: client reaches 10.0.2.2
    run: |
      sudo ip netns exec client ping -c 1 -W 2 10.0.2.2 > /dev/null 2>&1 && echo "10.0.2.2 answers" || echo "10.0.2.2 does not answer"
    expect: 10.0.2.2 answers
  - name: client reaches fd00:2::2
    run: |
      sudo ip netns exec client ping -c 1 -W 2 fd00:2::2 > /dev/null 2>&1 && echo "fd00:2::2 answers" || echo "fd00:2::2 does not answer"
    expect: fd00:2::2 answers
  - name: the server's reply crossed one router
    run: |
      sudo ip netns exec client ping -c 1 -W 2 10.0.2.2 2>/dev/null | grep -o 'ttl=[0-9]*' || echo "no reply"
    expect: ttl=63
solution: |
  sudo ip netns exec router sysctl -w net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1
```

```task
id: ii-frag3
title: Three fragments
goal: |
  The namespaces `client` and `router` share a cable, at `10.0.1.1` and `10.0.1.254`, with an MTU of 1500. Capture, on `client`'s `eth0`, one ping from `client` to `10.0.1.254` whose echo request is cut into exactly three fragments, and write the capture to `~/lab/how-networks-work/ip-and-icmp/frag.pcap`.
setup: |
  mkdir -p /home/learner/lab/how-networks-work/ip-and-icmp; rm -f /home/learner/lab/how-networks-work/ip-and-icmp/frag.pcap
  for n in client router server; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add client; sudo ip netns add router
  sudo ip -n client link add eth0 type veth peer eth0 netns router
  sudo ip -n client addr add 10.0.1.1/24 dev eth0; sudo ip -n router addr add 10.0.1.254/24 dev eth0
  sudo ip -n client link set eth0 up; sudo ip -n router link set eth0 up
hints:
  - 'Each fragment but the last carries 1480 bytes of the payload, and the payload is the 8-byte ICMP header and the data `ping -s` sets.'
  - 'Three fragments hold more than 2960 bytes of payload and at most 4440.'
  - 'Start `sudo ip netns exec client tcpdump -i eth0 --immediate-mode -w frag.pcap icmp &`, ping, then `sudo pkill -x tcpdump`.'
checks:
  - name: frag.pcap holds one echo request, in three fragments
    run: |
      tshark -r /home/learner/lab/how-networks-work/ip-and-icmp/frag.pcap -Y 'ip.src == 10.0.1.1 && (ip.flags.mf == 1 || ip.frag_offset > 0)' -T fields -e ip.id 2>/dev/null | sort | uniq -c | awk '{print $1 " fragments"}' | grep . || echo "no fragments from 10.0.1.1"
    expect: 3 fragments
solution: |
  sudo ip netns exec client tcpdump -i eth0 --immediate-mode -w ~/lab/how-networks-work/ip-and-icmp/frag.pcap icmp 2> /dev/null & sleep 1; sudo ip netns exec client ping -c 1 -s 3500 10.0.1.254; sudo pkill -x tcpdump; wait $!
```

```task
id: ii-second
title: The second router
goal: |
  `client` reaches `server`, at `10.3.0.3`, through two routers. Find the address the second router answers from when a packet dies there, and write it to `~/lab/how-networks-work/ip-and-icmp/second.txt`.
setup: |
  mkdir -p /home/learner/lab/how-networks-work/ip-and-icmp; rm -f /home/learner/lab/how-networks-work/ip-and-icmp/second.txt
  for n in client r1 r2 server router; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in client r1 r2 server; do sudo ip netns add $n; done
  sudo ip -n client link add eth0 type veth peer eth0 netns r1
  sudo ip -n r1 link add eth1 type veth peer eth0 netns r2
  sudo ip -n r2 link add eth1 type veth peer eth0 netns server
  sudo ip -n client addr add 10.1.0.1/24 dev eth0; sudo ip -n r1 addr add 10.1.0.254/24 dev eth0; sudo ip -n r1 addr add 10.2.0.1/24 dev eth1
  sudo ip -n r2 addr add 10.2.0.2/24 dev eth0; sudo ip -n r2 addr add 10.3.0.254/24 dev eth1; sudo ip -n server addr add 10.3.0.3/24 dev eth0
  for n in client r1 r2 server; do for d in eth0 eth1; do sudo ip -n $n link set $d up 2>/dev/null; done; done
  sudo ip -n client route add default via 10.1.0.254; sudo ip -n server route add default via 10.3.0.254
  sudo ip -n r1 route add 10.3.0.0/24 via 10.2.0.2; sudo ip -n r2 route add 10.1.0.0/24 via 10.2.0.1
  for n in r1 r2; do sudo ip netns exec $n sysctl -q -w net.ipv4.ip_forward=1; done
hints:
  - 'Each router takes one off the TTL, and the one that brings it to 0 answers with time exceeded.'
  - '`ping -t N` sets the TTL a ping starts with.'
  - '`sudo ip netns exec client ping -c 1 -t 2 10.3.0.3` names who answers.'
checks:
  - name: second.txt has the second router's address
    run: |
      cat /home/learner/lab/how-networks-work/ip-and-icmp/second.txt 2>/dev/null || echo "no second.txt"
    expect: 10.2.0.2
solution: |
  sudo ip netns exec client ping -c 1 -t 2 10.3.0.3 | grep -o 'From [0-9.]*' | cut -d' ' -f2 > ~/lab/how-networks-work/ip-and-icmp/second.txt
```
