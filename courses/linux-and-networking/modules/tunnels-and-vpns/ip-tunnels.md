---
id: ip-tunnels
title: "IP tunnels"
summary: "Two sites whose private networks the internet between them will not carry, joined by a tunnel: a packet inside another packet, with the outer one addressed from one site's public address to the other's. IP-in-IP with `ip link add type ipip`, routes into it on both ends, and the encapsulation in a capture; the 20 bytes it costs and the MTU of 1480 it leaves, path MTU discovery's `Frag needed`, and what TCP does about it; GRE, which carries IPv6 too, its key, and the catch-all devices the kernel makes; and a tunnel that lasts, in systemd-networkd's files."
minutes: 50
objectives:
  - Say what a tunnel does with a packet, and why two sites with private networks need one to reach each other
  - Join two networks with an IP-in-IP tunnel and with a GRE tunnel, with routes into it on both ends
  - Read the outer and the inner packet of a tunnel in a capture
  - Work out a tunnel's MTU from its overhead, and see path MTU discovery tell a sender about it
  - Make a tunnel that comes back at every boot with systemd-networkd's `.netdev` and `.network` files
sources:
  - title: "ip-link(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/ip-link.8.html
  - title: "ip-tunnel(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/ip-tunnel.8.html
  - title: "systemd.netdev(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/systemd.netdev.5.html
  - title: "RFC 2003: IP Encapsulation within IP"
    url: https://www.rfc-editor.org/rfc/rfc2003
  - title: "RFC 2784: Generic Routing Encapsulation (GRE)"
    url: https://www.rfc-editor.org/rfc/rfc2784
  - title: "RFC 2890: Key and Sequence Number Extensions to GRE"
    url: https://www.rfc-editor.org/rfc/rfc2890
  - title: "RFC 1191: Path MTU Discovery"
    url: https://www.rfc-editor.org/rfc/rfc1191
resources:
  - title: "Red Hat Developer: An introduction to Linux virtual interfaces: Tunnels"
    url: https://developers.redhat.com/blog/2019/05/17/an-introduction-to-linux-virtual-interfaces-tunnels
    kind: guide
    note: "Every tunnel kind the kernel has, IP-in-IP, SIT, GRE, GRETAP, IP6TNL and the rest, each with its header drawn and the `ip link` line that makes it."
  - title: "Netplan: YAML configuration, tunnels"
    url: https://netplan.readthedocs.io/en/stable/netplan-yaml/#properties-for-device-type-tunnels
    kind: reference
    note: "The `tunnels:` section, which writes the same `.netdev` and `.network` files as this lesson's last section from YAML."
  - title: "RFC 4459: MTU and Fragmentation Issues with In-the-Network Tunneling"
    url: https://www.rfc-editor.org/rfc/rfc4459
    kind: spec
    note: "Why a tunnel's smaller MTU causes trouble, and the fixes: a lower MTU, fragmenting, and clamping TCP's segment size."
---

## Two sites

This module joins networks across another network, the way a company joins its offices across the internet. It needs tunnels in the kernel of the machine that runs your sandbox, Docker Desktop's on a Mac or Windows: IP-in-IP, GRE, VXLAN, Geneve, WireGuard and IPsec. Docker Desktop's kernel has them all. `vpn-lab`, which gets each lesson's networks ready, says so when one is missing.

The module has two machines, `lab1` on node 1 and `lab2` on node 2, at `10.200.1.2` and `10.200.2.2`, each the router of a site. `vpn-lab` gives each one a LAN. Run it on both:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/vpn-lab
```

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/vpn-lab
```

On `labN` it makes a bridge, `lan0`, with the machine at `192.168.N.1`, and on it a PC, the network namespace `pcN`, at `192.168.N.10`, which runs a web server on port 80. `lab1`'s LAN is `192.168.1.0/24`, `lab2`'s `192.168.2.0/24`. Between the two machines is the network the nodes share, `10.200.0.0/16`, which stands for the internet here. `lab1`'s routes:

```console runnable node=1
$ ip route
default via 10.200.1.1 dev host0 proto static
10.200.1.0/24 dev host0 proto kernel scope link src 10.200.1.2
unreachable 172.16.0.0/12
unreachable 192.168.0.0/16
192.168.1.0/24 dev lan0 proto kernel scope link src 192.168.1.1
```

The LAN, the network to the node, and a default route through the node, `10.200.1.1`, which takes `lab1`'s packets to `lab2`. The two `unreachable` routes are `vpn-lab`'s, and stand for what the internet does with a private address: it has no route for one, and drops the packet. A route that says **`unreachable`** sends nothing, and answers the sender with an ICMP *net unreachable*. Without them, a packet for `192.168.2.10` would follow the default route out of the node and out of the sandbox. `pc1` asks `pc2`'s web server:

```console runnable node=1
$ sudo ip netns exec pc1 curl -sS -m 5 http://192.168.2.10/
curl: (7) Failed to connect to 192.168.2.10 port 80 after 0 ms: Could not connect to server
```

`lab1` has nowhere to send it, and says so at once, `after 0 ms`: the unreachable route's ICMP message, which `curl` reports as `Could not connect to server`. The machines can reach each other, and their LANs cannot. A **tunnel** joins them: `lab1` puts each packet for `lab2`'s LAN inside a second packet, addressed from `10.200.1.2` to `10.200.2.2`, which the network between them carries. `lab2` takes the first packet out of the second and sends it on to its LAN, as if the two machines were joined by a cable. The packet inside, the **inner** packet, keeps its private addresses all the way. The **outer** packet is all the network between sees. Putting one inside the other is **encapsulation**.

## IP-in-IP

The plainest tunnel is **IP-in-IP**, in RFC 2003: an IPv4 packet inside another IPv4 packet, with nothing between the two headers. The outer header's protocol field says `4`, which means an IPv4 packet follows, as `6` means TCP and `17` UDP. `ip link add` makes the tunnel's interface, as it makes a bridge or a veth pair:

```console runnable node=1
$ sudo ip link add ipip1 type ipip local 10.200.1.2 remote 10.200.2.2

$ ip -d link show ipip1
20: ipip1@NONE: <POINTOPOINT,NOARP> mtu 1480 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/ipip 10.200.1.2 peer 10.200.2.2 promiscuity 0 allmulti 0 minmtu 0 maxmtu 0
    ipip any remote 10.200.2.2 local 10.200.1.2 ttl inherit pmtudisc addrgenmode eui64 numtxqueues 1 numrxqueues 1 gso_max_size 65536 gso_max_segs 65535 tso_max_size 65536 tso_max_segs 65535 gro_max_size 65536 gso_ipv4_max_size 65536 gro_ipv4_max_size 65536
```

**`type ipip`** is the kind, and the tunnel's two ends are its **`local`** and **`remote`** addresses: the outer packet's source and destination. `-d`, details, prints the kind's settings. `link/ipip 10.200.1.2 peer 10.200.2.2` is the interface's own address, which for a tunnel is its two ends. `ipip any` is what it carries: any of what IP-in-IP may, which is IPv4, or MPLS on a network that uses it. `@NONE` says no interface is its lower one: the outer packets go wherever the routing table sends packets for `10.200.2.2`. `ttl inherit` gives the outer packet the inner one's TTL, and `pmtudisc` is path MTU discovery, which the MTU below is about. The interface has `POINTOPOINT` and `NOARP`: it has one other end, and no addresses to look up on a link. The older command for the same is **`ip tunnel add ipip1 mode ipip local 10.200.1.2 remote 10.200.2.2`**, in `ip-tunnel(8)`; `ip tunnel show` lists tunnels in its own format.

`ip -br link` shows more tunnel interfaces than the one just made:

```console runnable node=1
$ ip -br link
lo               UNKNOWN        00:00:00:00:00:00 <LOOPBACK,UP,LOWER_UP>
tunl0@NONE       DOWN           0.0.0.0 <NOARP>
gre0@NONE        DOWN           0.0.0.0 <NOARP>
gretap0@NONE     DOWN           00:00:00:00:00:00 <BROADCAST,MULTICAST>
erspan0@NONE     DOWN           00:00:00:00:00:00 <BROADCAST,MULTICAST>
ip_vti0@NONE     DOWN           0.0.0.0 <NOARP>
ip6_vti0@NONE    DOWN           :: <NOARP>
sit0@NONE        DOWN           0.0.0.0 <NOARP>
ip6tnl0@NONE     DOWN           :: <NOARP>
ip6gre0@NONE     DOWN           :: <NOARP>
host0@if16       UP             56:aa:5d:7f:50:20 <BROADCAST,MULTICAST,UP,LOWER_UP>
lan0             UP             e2:41:5a:c9:2b:55 <BROADCAST,MULTICAST,UP,LOWER_UP>
pc1@if11         UP             e2:8a:77:95:b4:e8 <BROADCAST,MULTICAST,UP,LOWER_UP>
ipip1@NONE       DOWN           10.200.1.2 <POINTOPOINT,NOARP>
```

`tunl0`, `gre0`, `gretap0`, `erspan0`, `ip_vti0`, `ip6_vti0`, `sit0`, `ip6tnl0` and `ip6gre0` are the kernel's: each tunnel kind's code makes one in every network namespace, down and with no ends, when it is loaded. Each is the **fallback device** of its kind, which takes a packet that arrives for no tunnel configured. On the lab machine they are always there, as the node's kernel has the code built in; on an Ubuntu machine they appear when something first loads the module. Leave them alone.

A tunnel needs no address of its own to carry packets, only routes into it. An address on each end lets each machine ping the other through it, which tells a broken tunnel from a broken route. Give `ipip1` one in a `/30`, a network of two usable addresses, bring it up, and route `lab2`'s LAN into it:

```console runnable node=1
$ sudo ip addr add 172.16.0.1/30 dev ipip1

$ sudo ip link set ipip1 up

$ sudo ip route add 192.168.2.0/24 dev ipip1
```

A tunnel has two ends, and each is made on its own machine, with `local` and `remote` the other way round, the other address in the `/30`, and a route to the other LAN. On `lab2`:

```console runnable node=2
$ sudo ip link add ipip1 type ipip local 10.200.2.2 remote 10.200.1.2

$ sudo ip addr add 172.16.0.2/30 dev ipip1

$ sudo ip link set ipip1 up

$ sudo ip route add 192.168.1.0/24 dev ipip1

$ ping -c 2 172.16.0.1
PING 172.16.0.1 (172.16.0.1) 56(84) bytes of data.
64 bytes from 172.16.0.1: icmp_seq=1 ttl=64 time=0.173 ms
64 bytes from 172.16.0.1: icmp_seq=2 ttl=64 time=0.324 ms

--- 172.16.0.1 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1040ms
rtt min/avg/max/mdev = 0.173/0.248/0.324/0.075 ms
```

`lab2` pings `lab1`'s end of the tunnel. Now `pc1` asks `pc2` again:

```console runnable node=1
$ sudo ip netns exec pc1 curl -sS -m 5 http://192.168.2.10/
pc2 got GET / HTTP/1.1 from 192.168.1.10
Host: 192.168.2.10
User-Agent: curl/8.18.0
Accept: */*
```

`pc2` saw the request come from `192.168.1.10`, `pc1`'s own address. Nothing changed the inner packet on the way, as a NAT would: each site sees the other's machines as they are, which is what joining two networks means. Watch the outer packets on `host0`, `lab1`'s link to the node, while `pc1` pings `pc2` once: `tcpdump` in the background for three seconds, writing to a file, as in *Masquerading*. **`ip proto 4`** keeps only IP-in-IP, and `-v` prints each IP header's fields:

```console runnable node=1
$ (sudo timeout 3 tcpdump -n -v -i host0 ip proto 4 < /dev/null > ipip.txt 2>&1 &); sleep 1; sudo ip netns exec pc1 ping -c 1 -W 1 192.168.2.10 > /dev/null; sleep 3

$ cat ipip.txt
tcpdump: listening on host0, link-type EN10MB (Ethernet), snapshot length 262144 bytes
11:21:11.408861 IP (tos 0x0, ttl 63, id 38241, offset 0, flags [DF], proto IPIP (4), length 104)
    10.200.1.2 > 10.200.2.2: IP (tos 0x0, ttl 63, id 62984, offset 0, flags [DF], proto ICMP (1), length 84)
    192.168.1.10 > 192.168.2.10: ICMP echo request, id 406, seq 1, length 64
11:21:11.408955 IP (tos 0x0, ttl 61, id 18223, offset 0, flags [DF], proto IPIP (4), length 104)
    10.200.2.2 > 10.200.1.2: IP (tos 0x0, ttl 63, id 28320, offset 0, flags [none], proto ICMP (1), length 84)
    192.168.2.10 > 192.168.1.10: ICMP echo reply, id 406, seq 1, length 64

2 packets captured
2 packets received by filter
0 packets dropped by kernel
```

Each packet has two IP headers. The first line of each is the outer one: `proto IPIP (4)`, from `10.200.1.2` to `10.200.2.2` and back, `length 104`. The second line is the inner one, `pc1`'s ping to `pc2` and its reply: `proto ICMP (1)`, `length 84`. The outer packet is 20 bytes longer, the size of an IPv4 header without options. The request's outer `ttl 63` is the inner one's, `inherit`, taken after `lab1` routed it and took one off. The reply's outer packet left `lab2` with 63 too, and arrived with 61: the two nodes between routed it, and each took one off.

IP-in-IP encrypts nothing: anyone on the network between reads the inner packet as easily as `tcpdump` did, and anyone who can send a packet from `10.200.2.2`'s address with protocol 4 can put one into `lab1`'s LAN. A tunnel like this belongs on a network you trust, or under IPsec, in *IPsec*. *WireGuard* is a tunnel that encrypts.

## The tunnel's MTU

An Ethernet frame carries at most 1500 bytes of IP packet, the link's **MTU**, the maximum transmission unit. Every outer packet has to fit `host0`'s 1500, and 20 of them are the outer header, so the inner packet may have 1480. The kernel worked that out when it made the tunnel:

```console runnable node=1
$ ip link show host0 | head -1
11: host0@if16: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default qlen 1000

$ ip link show ipip1 | head -1
20: ipip1@NONE: <POINTOPOINT,NOARP,UP,LOWER_UP> mtu 1480 qdisc noqueue state UNKNOWN mode DEFAULT group default qlen 1000
```

`pc1` doesn't know about the tunnel. Its own link is a 1500-byte Ethernet, and it sends packets that big. A ping's size is its ICMP data, `-s`: with the ICMP header's 8 bytes and the IP header's 20, `-s 1452` makes a packet of 1480 bytes, and `-s 1453` one of 1481. **`-M do`** sets the packet's **Don't Fragment** bit, DF, which forbids every router on the way to cut it into pieces:

```console runnable node=1
$ sudo ip netns exec pc1 ping -c 1 -M do -s 1452 192.168.2.10
PING 192.168.2.10 (192.168.2.10) 1452(1480) bytes of data.
1460 bytes from 192.168.2.10: icmp_seq=1 ttl=62 time=0.077 ms

--- 192.168.2.10 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.077/0.077/0.077/0.000 ms

$ sudo ip netns exec pc1 ping -c 2 -M do -s 1453 192.168.2.10
PING 192.168.2.10 (192.168.2.10) 1453(1481) bytes of data.
From 192.168.1.1 icmp_seq=1 Frag needed and DF set (mtu = 1480)
ping: sendmsg: Message too long

--- 192.168.2.10 ping statistics ---
2 packets transmitted, 0 received, +2 errors, 100% packet loss, time 1024ms
```

The first one fits and crosses. The second doesn't fit `ipip1`, and `lab1`, the router, may not cut it up: it drops it and answers with an ICMP **fragmentation needed** message, which carries the MTU that would have fitted. `ping` prints it: `Frag needed and DF set (mtu = 1480)`, from `192.168.1.1`. The second ping didn't even leave: `pc1` keeps what it learned for the destination, and its kernel refused to send a packet bigger than that, `sendmsg: Message too long`, an error of `pc1`'s own. **Path MTU discovery**, in RFC 1191, is this: send with DF set, and lower the size when a router says so. `pc1`'s route to `pc2` now has the MTU in its cache:

```console runnable node=1
$ sudo ip netns exec pc1 ip route get 192.168.2.10
192.168.2.10 via 192.168.1.1 dev eth0 src 192.168.1.10 uid 0
    cache expires 597sec mtu 1480
```

`cache expires 597sec mtu 1480`: for ten minutes `pc1` sends nothing bigger to `192.168.2.10`. TCP sets DF on every segment, and lowers its segment size the same way, so a connection through the tunnel works. It stops working when something on the way drops the ICMP messages: a firewall that drops all of ICMP, often. Small packets cross, the first full-size one never does, and a connection opens and then hangs on its first big reply: the **path MTU black hole** of *MTU and path MTU*. Tunnels make them, since every tunnel is a link narrower than the Ethernets around it. A router that runs a tunnel avoids them by **clamping TCP's maximum segment size**, MSS, in the handshakes it forwards, so that the two ends never send a segment too big for the tunnel: `tcp flags syn tcp option maxseg size set rt mtu` in an nftables chain on the `forward` hook, which writes the MSS that the route's MTU allows into every SYN.

Each kind of tunnel adds its own headers, and costs its own bytes of the 1500:

| Tunnel | Adds | MTU over a 1500-byte link |
| --- | --- | --- |
| IP-in-IP | an IPv4 header, 20 bytes | 1480 |
| GRE | an IPv4 header and GRE's, 4 bytes; 4 more with a key | 1476, 1472 with a key |
| VXLAN, Geneve | IPv4, UDP and VXLAN or Geneve, 8 bytes, and the inner Ethernet header, 14 | 1450 |
| WireGuard | IPv4 or IPv6, UDP, and WireGuard's 32 bytes | 1420, which allows for IPv6 |

The next lessons come back to the last two rows.

## GRE

IP-in-IP carries one thing, IPv4. **GRE**, Generic Routing Encapsulation, in RFC 2784, puts a small header of its own between the two IP headers, and its **protocol type** names what follows, as an Ethernet header's type does: IPv4, IPv6, or a whole Ethernet frame. The outer header's protocol is `47`. Replace the IP-in-IP tunnel with a GRE one. Deleting the interface takes its address and its routes with it:

```console runnable node=1
$ sudo ip link del ipip1

$ sudo ip link add gre1 type gre local 10.200.1.2 remote 10.200.2.2 ttl 64

$ sudo ip addr add 172.16.1.1/30 dev gre1

$ sudo ip link set gre1 up

$ sudo ip route add 192.168.2.0/24 dev gre1

$ ip -d link show gre1
21: gre1@NONE: <POINTOPOINT,NOARP,UP,LOWER_UP> mtu 1476 qdisc noqueue state UNKNOWN mode DEFAULT group default qlen 1000
    link/gre 10.200.1.2 peer 10.200.2.2 promiscuity 0 allmulti 0 minmtu 0 maxmtu 0
    gre remote 10.200.2.2 local 10.200.1.2 ttl 64 addrgenmode eui64 numtxqueues 1 numrxqueues 1 gso_max_size 65536 gso_max_segs 65535 tso_max_size 65536 tso_max_segs 65535 gro_max_size 65536 gso_ipv4_max_size 65536 gro_ipv4_max_size 65536
```

`mtu 1476`: the outer IPv4 header and GRE's 4 bytes. **`ttl 64`** gives every outer packet a TTL of its own instead of the inner one's, which is what most GRE setups do; `ip-tunnel(8)` notes that a fixed TTL always comes with path MTU discovery on. The other end:

```console runnable node=2
$ sudo ip link del ipip1

$ sudo ip link add gre1 type gre local 10.200.2.2 remote 10.200.1.2 ttl 64

$ sudo ip addr add 172.16.1.2/30 dev gre1

$ sudo ip link set gre1 up

$ sudo ip route add 192.168.1.0/24 dev gre1
```

```console runnable node=1
$ (sudo timeout 3 tcpdump -n -i host0 ip proto 47 < /dev/null > gre.txt 2>&1 &); sleep 1; sudo ip netns exec pc1 ping -c 1 -W 1 192.168.2.10 > /dev/null; sleep 3

$ cat gre.txt
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on host0, link-type EN10MB (Ethernet), snapshot length 262144 bytes
11:21:20.230231 IP 10.200.1.2 > 10.200.2.2: GREv0, length 88: IP 192.168.1.10 > 192.168.2.10: ICMP echo request, id 587, seq 1, length 64
11:21:20.230478 IP 10.200.2.2 > 10.200.1.2: GREv0, length 88: IP 192.168.2.10 > 192.168.1.10: ICMP echo reply, id 587, seq 1, length 64

2 packets captured
2 packets received by filter
0 packets dropped by kernel
```

**`ip proto 47`** is GRE, and without `-v` `tcpdump` prints one line a packet: the outer addresses, `GREv0`, GRE's version 0, the length of what it carries, and then the inner packet. GRE carries IPv6 as readily. Give both ends an IPv6 address from a private range, as an IPv6 network has them, `fd00:12::/64`:

```console runnable node=2
$ sudo ip addr add fd00:12::2/64 dev gre1
```

```console runnable node=1
$ sudo ip addr add fd00:12::1/64 dev gre1

$ ping -c 2 fd00:12::2
PING fd00:12::2 (fd00:12::2) 56 data bytes
64 bytes from fd00:12::2: icmp_seq=1 ttl=64 time=1.15 ms
64 bytes from fd00:12::2: icmp_seq=2 ttl=64 time=0.274 ms

--- fd00:12::2 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1003ms
rtt min/avg/max/mdev = 0.274/0.714/1.154/0.440 ms
```

IPv6 inside IPv4 needs its own kind of tunnel without GRE, **`sit`**, and IPv4 inside IPv6 another, **`ip6tnl`**; GRE's header carries either.

GRE's header has room for a **key**, in RFC 2890: 4 bytes that both ends set to the same number. A packet with another key, or none, belongs to another tunnel, so two machines can run several tunnels between the same two addresses, each with its key. Set one on `lab1`'s end only:

```console runnable node=1
$ sudo ip link set gre1 type gre local 10.200.1.2 remote 10.200.2.2 ttl 64 key 42

$ ip link show gre1 | head -1
21: gre1@NONE: <POINTOPOINT,NOARP,UP,LOWER_UP> mtu 1472 qdisc noqueue state UNKNOWN mode DEFAULT group default qlen 1000

$ ping -c 2 -W 1 172.16.1.2
PING 172.16.1.2 (172.16.1.2) 56(84) bytes of data.

--- 172.16.1.2 ping statistics ---
2 packets transmitted, 0 received, 100% packet loss, time 1063ms
```

`ip link set ... type gre` changes the tunnel, and wants all of its settings again: a setting left out goes back to its default. The MTU went down to 1472 for the key's 4 bytes. The pings got no answer: `lab2`'s end has no key, and takes packets that have none. What arrives with key 42 belongs to no tunnel of `lab2`'s, and is dropped. With the same key on both ends, it works:

```console runnable node=2
$ sudo ip link set gre1 type gre local 10.200.2.2 remote 10.200.1.2 ttl 64 key 42
```

```console runnable node=1
$ ping -c 2 -W 1 172.16.1.2
PING 172.16.1.2 (172.16.1.2) 56(84) bytes of data.
64 bytes from 172.16.1.2: icmp_seq=1 ttl=64 time=0.070 ms
64 bytes from 172.16.1.2: icmp_seq=2 ttl=64 time=0.117 ms

--- 172.16.1.2 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1059ms
rtt min/avg/max/mdev = 0.070/0.093/0.117/0.023 ms
```

`ikey` and `okey` set a different key each way, which few setups need. A key is no password: it travels in the clear, and only tells tunnels apart. **`gretap`** is GRE carrying Ethernet frames: an interface you can put into a bridge, which joins two LANs into one at layer 2. *VXLAN and Geneve* does that with a tunnel made for it.

## A tunnel that lasts

Everything above is gone at the next boot, as every change `ip` makes is. Ubuntu keeps its network configuration in netplan's YAML, whose `tunnels:` section describes a tunnel, and netplan writes systemd-networkd's files from it, as *Netplan* showed. Writing networkd's files yourself does the same, and on the lab machine is what lasts. Two files make a tunnel: a **`.netdev`** that makes the interface, and a **`.network`** that configures it. Delete `lab1`'s tunnel first, so that networkd makes it:

```console runnable node=1
$ sudo ip link del gre1

$ printf '%s\n' '[NetDev]' 'Name=gre1' 'Kind=gre' '' '[Tunnel]' 'Local=10.200.1.2' 'Remote=10.200.2.2' 'TTL=64' 'Key=42' 'Independent=yes' | sudo tee /etc/systemd/network/30-gre1.netdev
[NetDev]
Name=gre1
Kind=gre

[Tunnel]
Local=10.200.1.2
Remote=10.200.2.2
TTL=64
Key=42
Independent=yes

$ printf '%s\n' '[Match]' 'Name=gre1' '' '[Network]' 'Address=172.16.1.1/30' '' '[Route]' 'Destination=192.168.2.0/24' | sudo tee /etc/systemd/network/30-gre1.network
[Match]
Name=gre1

[Network]
Address=172.16.1.1/30

[Route]
Destination=192.168.2.0/24
```

`[NetDev]` names the interface and its kind, and `[Tunnel]` holds its settings, with the names `ip link` has. **`Independent=yes`** makes the tunnel on its own. Without it networkd makes a tunnel only for the interface whose `.network` names it with `Tunnel=gre1`, its lower interface, and comes up with it. The `.network` file matches the interface by name, and gives it its address, and a **`[Route]`** with no `Gateway=` sends the destination into the interface. `networkctl reload` reads the files again, and makes what is new:

```console runnable node=1
$ sudo networkctl reload

$ networkctl list --no-pager
IDX LINK     TYPE     OPERATIONAL SETUP
  1 lo       loopback carrier     unmanaged
  2 tunl0    tunnel   off         unmanaged
  3 gre0     ipgre    off         unmanaged
  4 gretap0  ether    off         unmanaged
  5 erspan0  ether    off         unmanaged
  6 ip_vti0  tunnel   off         unmanaged
  7 ip6_vti0 tunnel6  off         unmanaged
  8 sit0     sit      off         unmanaged
  9 ip6tnl0  tunnel6  off         unmanaged
 10 ip6gre0  ip6gre   off         unmanaged
 11 host0    ether    routable    configured
 18 lan0     bridge   routable    unmanaged
 19 pc1      ether    enslaved    unmanaged
 22 gre1     ipgre    routable    configured

14 links listed.

$ ip -br addr show gre1
gre1@NONE        UNKNOWN        172.16.1.1/30

$ ip route show 192.168.2.0/24
192.168.2.0/24 dev gre1 proto static scope link

$ ping -c 2 -W 1 172.16.1.2
PING 172.16.1.2 (172.16.1.2) 56(84) bytes of data.
64 bytes from 172.16.1.2: icmp_seq=1 ttl=64 time=0.086 ms
64 bytes from 172.16.1.2: icmp_seq=2 ttl=64 time=0.165 ms

--- 172.16.1.2 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1038ms
rtt min/avg/max/mdev = 0.086/0.125/0.165/0.039 ms
```

`gre1` is `configured`, by networkd, beside `host0`; the interfaces `vpn-lab` made are `unmanaged`, networkd's word for an interface no `.network` file matches. The route says `proto static`, a route from a program's configuration, and the tunnel works with the key `lab2` has. At the next boot networkd makes it again. A `.netdev` is read only when the interface is made: after changing one, delete the interface with `networkctl delete gre1` and reload, or reboot.

```mistakes
- **Making one end.** A tunnel is two interfaces, one on each machine, with `local` and `remote` swapped. Until the other end exists, packets go out and nothing takes them in.
- **A route on one side only.** `lab1` sends `lab2`'s LAN into the tunnel, and `lab2` sends its replies to `192.168.1.0/24` out its default route. Each end needs a route to the other's networks.
- **Taking a tunnel's MTU for its link's.** The outer headers come out of the link's 1500: 1480 for IP-in-IP, 1476 for GRE, less with a key. A tunnel given 1500 sends packets the link can't carry whole.
- **Dropping all of ICMP.** Path MTU discovery needs *fragmentation needed* to reach the sender; without it, connections through a tunnel hang on their first full-size packet. Clamp TCP's MSS on the router, and let ICMP through.
- **Opening a port for GRE or IP-in-IP.** They are IP protocols, 47 and 4, with no ports: a firewall between the ends lets through `ip protocol gre` or `ip protocol ipip`, or the tunnel stays dark.
- **A key on one end.** GRE ends whose keys differ throw each other's packets away, with no error anywhere.
- **Trusting a plain tunnel.** IP-in-IP and GRE encrypt nothing and check no one. Across the internet they go under IPsec, or a VPN takes their place.
```

```quiz
id: it-why
question: "`lab1` and `lab2` reach each other at `10.200.1.2` and `10.200.2.2`. Why can `pc1`, at `192.168.1.10`, not reach `pc2` at `192.168.2.10` until a tunnel joins the machines?"
options:
  - text: "The network between carries only the machines' own addresses; a packet addressed to a private network has no route across it"
    correct: true
  - "`pc1` and `pc2` are in network namespaces, which can't send packets to other machines"
  - "`lab1` doesn't forward packets until a tunnel turns forwarding on"
  - "`pc2`'s web server listens only on its own LAN"
explain: "The internet has no route for a private address, and the lab's `unreachable` routes stand for that. A tunnel carries the private packet inside one addressed from `10.200.1.2` to `10.200.2.2`, which the network between does carry."
```

```quiz
id: it-outer
question: "`pc1`, at `192.168.1.10`, pings `pc2` at `192.168.2.10` through the IP-in-IP tunnel between `10.200.1.2` and `10.200.2.2`. What does a machine on the network between the two see?"
options:
  - text: "A packet from `10.200.1.2` to `10.200.2.2` with protocol 4, and inside it the ping from `192.168.1.10` to `192.168.2.10`"
    correct: true
  - "A packet from `192.168.1.10` to `192.168.2.10` with protocol 4"
  - "A packet from `10.200.1.2` to `10.200.2.2` with protocol 4, whose contents are encrypted"
  - "A UDP packet from `10.200.1.2` to port 4 on `10.200.2.2`"
explain: "The outer header carries the tunnel's ends and protocol 4, IPv4 inside; the inner packet follows unchanged and unencrypted, which is why `tcpdump -v` printed both headers."
```

```quiz
id: it-mtu
question: "A GRE tunnel with a key runs over a link with an MTU of 1500. What is the biggest packet the tunnel carries whole?"
options:
  - text: "1472 bytes"
    correct: true
  - "1480 bytes"
  - "1476 bytes"
  - "1500 bytes"
explain: "The outer IPv4 header takes 20 bytes, GRE's header 4, and the key 4 more: 1500 − 28 = 1472. Without the key it is 1476, and IP-in-IP's is 1480."
```

```quiz
id: it-frag
question: "`pc1` sends a 1481-byte packet with the Don't Fragment bit set, and the router's tunnel has an MTU of 1480. What happens?"
options:
  - text: "The router drops it and sends `pc1` an ICMP *fragmentation needed* message with the MTU 1480, and `pc1` sends smaller packets to that destination from then on"
    correct: true
  - "The router cuts it into two fragments, and `pc2` puts them together again"
  - "The router sends it whole, and the network between drops it"
  - "The router truncates it to 1480 bytes"
explain: "DF forbids fragmenting, so the router drops it and says what would fit; `pc1` caches the MTU in its route to the destination. That is path MTU discovery."
```

```quiz
id: it-hang
question: "Through a new tunnel, SSH logins work and pings work, but a web page that sends a big reply starts loading and never finishes. What is the likely cause?"
options:
  - text: "Something on the way drops ICMP, so the server never learns the tunnel's smaller MTU, and its full-size segments vanish"
    correct: true
  - "The tunnel has no route back for big packets"
  - "The tunnel's key differs at the two ends"
  - "TCP doesn't work through IP-in-IP or GRE"
explain: "Small packets fit and cross. The first full-size segment doesn't, and the *fragmentation needed* that would tell the server so is dropped. Clamping the MSS on the router, or letting ICMP through, fixes it."
```

```quiz
id: it-gre-carries
question: "Which of these can a GRE tunnel carry that an IP-in-IP tunnel can't?"
options:
  - text: "IPv6 packets, and with `gretap` whole Ethernet frames"
    correct: true
  - "TCP connections"
  - "Packets from private addresses"
  - "Encrypted packets"
explain: "IP-in-IP carries IPv4 only. GRE's header has a protocol type, so it carries IPv4, IPv6 or, as `gretap`, Ethernet frames; neither encrypts."
```

```quiz
id: it-fallback
question: "`ip -br link` on a machine with no tunnels configured lists `tunl0@NONE` and `gre0@NONE`, both down. What are they?"
options:
  - text: "The fallback devices the IP-in-IP and GRE code makes in every network namespace, which take packets that arrive for no configured tunnel"
    correct: true
  - "Tunnels left over from an earlier boot"
  - "The tunnels' lower interfaces, which `ip link add` needs"
  - "Interfaces the machine's default route uses"
explain: "Each tunnel kind's code makes one when it is loaded; on the lab machine the code is built into the kernel, so they are always there. They are best left alone."
```

```quiz
id: it-key
question: "Two GRE tunnels run between the same two addresses. How does each end know which tunnel an arriving packet belongs to?"
options:
  - text: "By the key in the GRE header, which each tunnel's two ends set to the same number"
    correct: true
  - "By the outer packet's source port"
  - "By the inner packet's destination address"
  - "It can't: only one tunnel may run between two addresses"
explain: "The key, RFC 2890's extension, tells tunnels apart. It travels in the clear, so it is no password. GRE has no ports."
```

```task
id: it-gre
title: A GRE tunnel to the second site
goal: |
  This task runs on `lab1` alone, with the second site in it: `vpn-lab far` has made a bridge, `wan0`, with `lab1` at `203.0.113.1`, and on it `gw2`, the second site's router, at `203.0.113.2`, a network namespace with `pc2` behind it at `192.168.2.10`. `gw2`'s end of a GRE tunnel is ready: `gre1`, from `203.0.113.2` to `203.0.113.1`, at `172.16.1.2/30`, with a route to `192.168.1.0/24` into it.

  Make `lab1`'s end: a GRE tunnel named `gre1` from `203.0.113.1` to `203.0.113.2`, at `172.16.1.1/30`, with a route to `192.168.2.0/24` into it, so that `pc1` reaches `pc2`'s web server.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/vpn-lab far && ip -n gw2 link add gre1 type gre local 203.0.113.2 remote 203.0.113.1 ttl 64 && ip -n gw2 addr add 172.16.1.2/30 dev gre1 && ip -n gw2 link set gre1 up && ip -n gw2 route add 192.168.1.0/24 dev gre1'
hints:
  - '`ip link add gre1 type gre local ADDRESS remote ADDRESS`, then an address on it and `ip link set gre1 up`.'
  - 'The route: `ip route add 192.168.2.0/24 dev gre1`.'
  - '`sudo ip netns exec pc1 curl -s http://192.168.2.10/` tests it.'
checks:
  - name: pc1 reaches pc2's web server, from its own address
    run: |
      lab run 'ip netns exec pc1 curl -s -m 5 http://192.168.2.10/ | head -1'
    expect: "pc2 got GET / HTTP/1.1 from 192.168.1.10"
  - name: gre1 is a GRE tunnel from 203.0.113.1 to 203.0.113.2
    run: |
      lab run 'ip -d link show gre1 | grep -o "gre remote [0-9.]* local [0-9.]*"'
    expect: "gre remote 203.0.113.2 local 203.0.113.1"
  - name: gw2's end answers at 172.16.1.2 through the tunnel
    run: |
      lab run 'ping -c 1 -W 2 172.16.1.2 >/dev/null && ip route get 172.16.1.2 | grep -o "dev gre1"'
    expect: "dev gre1"
solution: |
  lab
  sudo ip link add gre1 type gre local 203.0.113.1 remote 203.0.113.2 ttl 64
  sudo ip addr add 172.16.1.1/30 dev gre1
  sudo ip link set gre1 up
  sudo ip route add 192.168.2.0/24 dev gre1
```

```task
id: it-mss
title: Downloads that hang
goal: |
  This task runs on `lab1` alone, with the second site, `gw2` and `pc2` behind it, made by `vpn-lab far`, and a GRE tunnel, `gre1`, between `lab1` at `172.16.1.1` and `gw2` at `172.16.1.2`, with a TTL of 64 and so path MTU discovery on, routing the two LANs into it. `pc2` serves a 200000-byte file at `http://192.168.2.10:8080/big.bin`, and drops every ICMP message that reaches it, as some servers' firewalls do.

  `pc1` connects and the download hangs: `pc2`'s full-size segments are too big for `gw2`'s end of the tunnel, and the *fragmentation needed* that `gw2` sends back never arrives. Leave `pc2`'s firewall as it is, and make `lab1` clamp the MSS of the TCP connections it forwards to the route's MTU, so that `pc1` gets the whole file.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/vpn-lab far && ip -n gw2 link add gre1 type gre local 203.0.113.2 remote 203.0.113.1 ttl 64 && ip -n gw2 addr add 172.16.1.2/30 dev gre1 && ip -n gw2 link set gre1 up && ip -n gw2 route add 192.168.1.0/24 dev gre1 && ip link add gre1 type gre local 203.0.113.1 remote 203.0.113.2 ttl 64 && ip addr add 172.16.1.1/30 dev gre1 && ip link set gre1 up && ip route add 192.168.2.0/24 dev gre1'
  lab run 'mkdir -p /run/vpn-big && head -c 200000 /dev/zero > /run/vpn-big/big.bin && systemd-run -q --unit=vpn-big -p NetworkNamespacePath=/run/netns/pc2 /usr/bin/python3 -m http.server 8080 --bind 192.168.2.10 --directory /run/vpn-big && for i in $(seq 100); do ip netns exec pc2 ss -Hltn "sport = :8080" | grep -q . && break; sleep 0.1; done'
  lab run 'ip netns exec pc2 nft add table inet guard && ip netns exec pc2 nft add chain inet guard input "{ type filter hook input priority filter; }" && ip netns exec pc2 nft add rule inet guard input meta l4proto icmp drop'
hints:
  - '`sudo ip netns exec pc1 curl -s -m 8 http://192.168.2.10:8080/big.bin | wc -c` counts what arrives: the first segments, and nothing after them.'
  - 'A table and a chain on the `forward` hook: `sudo nft add table inet clamp`, then `sudo nft add chain inet clamp forward ''{ type filter hook forward priority filter; }''`.'
  - 'The rule rewrites the MSS option in the handshake: `tcp flags syn tcp option maxseg size set rt mtu`.'
checks:
  - name: pc1 gets all 200000 bytes of big.bin
    run: |
      lab run 'ip netns exec pc1 curl -s -m 8 http://192.168.2.10:8080/big.bin | wc -c'
    expect: "200000"
  - name: pc2 still drops ICMP
    run: |
      lab run 'ip netns exec pc2 nft list chain inet guard input | grep -c "icmp drop"'
    expect: "1"
  - name: lab1 clamps the MSS to the route's MTU
    run: |
      lab run 'nft list ruleset | grep -c "maxseg size set rt mtu"'
    match: "^[1-9]"
solution: |
  lab
  sudo nft add table inet clamp
  sudo nft add chain inet clamp forward '{ type filter hook forward priority filter; }'
  sudo nft add rule inet clamp forward tcp flags syn tcp option maxseg size set rt mtu
```

```task
id: it-lasting
title: A tunnel that comes back
goal: |
  This task runs on `lab1` alone, with the second site, `gw2` and `pc2` behind it, made by `vpn-lab far`, and `gw2`'s end of a GRE tunnel ready: `gre1` from `203.0.113.2` to `203.0.113.1`, with a TTL of 64 and the key `7`, at `172.16.1.2/30`, routing `192.168.1.0/24` into it.

  Make `lab1`'s end with systemd-networkd, so that it comes back at every boot: `gre1` from `203.0.113.1` to `203.0.113.2`, TTL 64, key 7, independent of any other interface, at `172.16.1.1/30`, with `192.168.2.0/24` routed into it. The checks reboot `lab1`, make the second site again, and ask `pc2` from `pc1`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/vpn-lab far && ip -n gw2 link add gre1 type gre local 203.0.113.2 remote 203.0.113.1 ttl 64 key 7 && ip -n gw2 addr add 172.16.1.2/30 dev gre1 && ip -n gw2 link set gre1 up && ip -n gw2 route add 192.168.1.0/24 dev gre1'
hints:
  - 'Two files in `/etc/systemd/network`: a `.netdev` with `[NetDev]` and `[Tunnel]`, and a `.network` with `[Match]`, `[Network]` and `[Route]`.'
  - '`[Tunnel]` takes `Local=`, `Remote=`, `TTL=`, `Key=` and `Independent=yes`.'
  - '`sudo networkctl reload` makes it now; `networkctl list` should say `configured`.'
checks:
  - name: after a reboot, pc1 reaches pc2 through gre1
    timeout: 180
    run: |
      lab run 'systemctl reboot' >/dev/null 2>&1; lab run '/usr/local/lib/lab/vpn-lab far >/dev/null 2>&1; ip -n gw2 link add gre1 type gre local 203.0.113.2 remote 203.0.113.1 ttl 64 key 7 && ip -n gw2 addr add 172.16.1.2/30 dev gre1 && ip -n gw2 link set gre1 up && ip -n gw2 route add 192.168.1.0/24 dev gre1; ip netns exec pc1 curl -s -m 5 http://192.168.2.10/ | head -1'
    expect: "pc2 got GET / HTTP/1.1 from 192.168.1.10"
  - name: networkd made gre1, with the key 7
    run: |
      lab run 'networkctl list --no-legend gre1 | awk "{print \$5}"; ip -d link show gre1 | grep -o "key 0.0.0.7" | head -1'
    expect: |
      configured
      key 0.0.0.7
solution: |
  lab
  printf '%s\n' '[NetDev]' 'Name=gre1' 'Kind=gre' '' '[Tunnel]' 'Local=203.0.113.1' 'Remote=203.0.113.2' 'TTL=64' 'Key=7' 'Independent=yes' | sudo tee /etc/systemd/network/30-gre1.netdev
  printf '%s\n' '[Match]' 'Name=gre1' '' '[Network]' 'Address=172.16.1.1/30' '' '[Route]' 'Destination=192.168.2.0/24' | sudo tee /etc/systemd/network/30-gre1.network
  sudo networkctl reload
```
