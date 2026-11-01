---
id: vxlan-and-geneve
title: "VXLAN and Geneve"
summary: "One LAN across two machines: an overlay network that carries Ethernet frames, ARP and all, inside UDP across a network of routers. VXLAN with `ip link add type vxlan`, its network identifier and its port, a bridge on each machine that the tunnel joins, and the frame inside the datagram in a capture; the forwarding database that says which machine each address is behind, and the list of machines a broadcast goes to, filled by hand; the 50 bytes it costs, and the frames a bridge throws away without a word when nobody allowed for them; and Geneve, the newer encapsulation with room for options, decoded field by field with `tshark`."
minutes: 50
objectives:
  - Say what a layer 2 overlay network is for, and how VXLAN carries Ethernet frames across a routed network
  - Stretch a bridge across two machines with a VXLAN interface, and read the VNI and the inner frame in a capture
  - Read a VXLAN interface's forwarding database, and fill the list of machines its broadcasts go to
  - Allow for VXLAN's 50 bytes in the MTU of the machines on the overlay, and recognise the silent drop when nobody did
  - Join the same bridges with Geneve, and decode its header with `tshark`
sources:
  - title: "ip-link(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/ip-link.8.html
  - title: "bridge(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/bridge.8.html
  - title: "tshark(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/tshark.1.html
  - title: "RFC 7348: Virtual eXtensible Local Area Network (VXLAN)"
    url: https://www.rfc-editor.org/rfc/rfc7348
  - title: "RFC 8926: Geneve: Generic Network Virtualization Encapsulation"
    url: https://www.rfc-editor.org/rfc/rfc8926
resources:
  - title: "The Linux kernel: Virtual eXtensible Local Area Networking documentation"
    url: https://docs.kernel.org/networking/vxlan.html
    kind: reference
    note: "The kernel's own page on its VXLAN driver: the `ip link` and `bridge fdb` commands, and the port it uses when none is given."
  - title: "Vincent Bernat: VXLAN & Linux"
    url: https://vincent.bernat.ch/en/blog/2017-vxlan-linux
    kind: guide
    note: "Every way Linux fills a VXLAN's forwarding database: multicast, static entries, head-end replication, and BGP EVPN, each with its commands."
  - title: "Docker: Overlay network driver"
    url: https://docs.docker.com/engine/network/drivers/overlay/
    kind: reference
    note: "Docker Swarm's overlay networks, which are VXLAN on UDP 4789 between the machines, and the ports a firewall between them has to let through."
---

## A LAN across machines

The tunnels of *IP tunnels* carry IP packets between networks: each site has its own, `192.168.1.0/24` and `192.168.2.0/24`, and the machines route between them. Some networks need one LAN on many machines. A virtual machine that moves from one host to another keeps its address, and the network has to follow it; the containers of a Docker Swarm or a Kubernetes cluster sit on many hosts and on one network. Their packets need the LAN itself carried between the hosts: **Ethernet frames**, with their MAC addresses, ARP and broadcasts. A network carried inside another like this is an **overlay**, and the network that carries it is the **underlay**: here, the routed network between the two nodes.

`vpn-lab overlay` makes each machine a bridge for the overlay, with a virtual machine on it. Run it on both:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/vpn-lab overlay
```

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/vpn-lab overlay
```

On `labN` the bridge is **`br0`**, with no address of its own, and the virtual machine is the network namespace `vmN`, at `192.168.100.1N/24`, with a web server on port 80: `vm1` at `192.168.100.11` on `lab1`, `vm2` at `192.168.100.12` on `lab2`. (It makes the LAN of *IP tunnels* as well, `lan0` and `pcN`, which this lesson leaves alone.) What is on `lab1`'s bridge:

```console runnable node=1
$ ip -br link show master br0
vm1@if11         UP             4e:a8:68:a5:fd:e8 <BROADCAST,MULTICAST,UP,LOWER_UP>
```

`master br0` lists the bridge's ports: one, the cable to `vm1`. `vm1` and `vm2` are in one subnet, `192.168.100.0/24`, so `vm1` sends to `vm2` directly, with no router: it asks by ARP for `192.168.100.12`'s MAC address, and sends the frame to it. The ARP request is a broadcast on `br0`, and nothing carries it off `lab1`:

```console runnable node=1
$ sudo ip netns exec vm1 ping -c 2 -W 1 192.168.100.12
PING 192.168.100.12 (192.168.100.12) 56(84) bytes of data.

--- 192.168.100.12 ping statistics ---
2 packets transmitted, 0 received, 100% packet loss, time 1053ms

$ sudo ip netns exec vm1 ip neigh
192.168.100.12 dev eth0 INCOMPLETE
```

`INCOMPLETE` is a neighbour entry whose ARP question has no answer yet. A route would not help: there is no router to route through, as both addresses are on the one LAN. What the bridge needs is a port whose other end is the bridge on `lab2`.

## VXLAN

**VXLAN**, the Virtual eXtensible LAN of RFC 7348, is that port. It puts each Ethernet frame inside a UDP datagram, behind an 8-byte VXLAN header, and sends it to the other machine's address. The header's one field that matters is the **VNI**, the VXLAN network identifier, 24 bits: the number of the overlay network, which lets one underlay carry 16 million separate LANs, where VLAN tags give 4094. Both ends of an overlay use the same VNI. Make `lab1`'s end, `vxlan42`, with the VNI 42:

```console runnable node=1
$ sudo ip link add vxlan42 type vxlan id 42 local 10.200.1.2 remote 10.200.2.2 dev host0
vxlan: destination port not specified
Will use Linux kernel default (non-standard value)
Use 'dstport 4789' to get the IANA assigned value
Use 'dstport 0' to get default and quiet this message
```

**`type vxlan`** is the kind, **`id`** the VNI, `local` and `remote` the outer addresses, as for `ipip1`, and **`dev host0`** the interface the outer packets leave by. The interface was made, and `ip` warns about its port. IANA gave VXLAN UDP port **4789**, and Linux had VXLAN before that, on 8472, which is still the kernel's default when no port is given. An end on 8472 and an end on 4789 never hear each other. Make it again with the port said:

```console runnable node=1
$ sudo ip link del vxlan42

$ sudo ip link add vxlan42 type vxlan id 42 local 10.200.1.2 remote 10.200.2.2 dstport 4789 dev host0

$ ip -d link show vxlan42
23: vxlan42: <BROADCAST,MULTICAST> mtu 1450 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/ether 22:bc:d0:68:b7:3e brd ff:ff:ff:ff:ff:ff promiscuity 0 allmulti 0 minmtu 68 maxmtu 65535
info: Using default fan map value (35)
    vxlan id 42 remote 10.200.2.2 local 10.200.1.2 dev host0 srcport 0 0 dstport 4789 ttl auto ageing 300 addrgenmode eui64 numtxqueues 1 numrxqueues 1 gso_max_size 65536 gso_max_segs 65535 tso_max_size 524280 tso_max_segs 65535 gro_max_size 65536 gso_ipv4_max_size 65536 gro_ipv4_max_size 65536
```

Unlike `ipip1`, `vxlan42` is an Ethernet interface: `link/ether` with a MAC address of its own and `BROADCAST,MULTICAST`, as it carries frames. The details are the settings: `vxlan id 42`, the two ends, `dev host0`, and **`dstport 4789`**. **`srcport 0 0`** is the range of the outer packets' source ports, `0 0` for the kernel's own: it picks each one from a hash of the inner frame's addresses, so that each conversation inside keeps one source port, and the routers of an underlay with several paths spread different conversations over them. `ttl auto` gives the outer packet a TTL of its own, and **`ageing 300`** is how long, in seconds, the interface remembers which machine a MAC address is behind. The MTU is 1450, for a reason the section on it explains. The line in the middle, `info: Using default fan map value (35)`, is Ubuntu's: its `ip` carries a patch for the *Fan*, an overlay of Ubuntu's own built on VXLAN, which prints it on every VXLAN interface it shows. It says nothing about this one.

Put `vxlan42` in `br0`, as a port beside `vm1`'s cable, and bring it up:

```console runnable node=1
$ sudo ip link set vxlan42 master br0 up
```

`lab2`'s end is the same, with `local` and `remote` the other way round, and the same VNI and port:

```console runnable node=2
$ sudo ip link add vxlan42 type vxlan id 42 local 10.200.2.2 remote 10.200.1.2 dstport 4789 dev host0

$ sudo ip link set vxlan42 master br0 up
```

`vm1` pings `vm2` again, and asks its web server:

```console runnable node=1
$ sudo ip netns exec vm1 ping -c 2 192.168.100.12
PING 192.168.100.12 (192.168.100.12) 56(84) bytes of data.
64 bytes from 192.168.100.12: icmp_seq=1 ttl=64 time=0.302 ms
64 bytes from 192.168.100.12: icmp_seq=2 ttl=64 time=0.247 ms

--- 192.168.100.12 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1015ms
rtt min/avg/max/mdev = 0.247/0.274/0.302/0.027 ms

$ sudo ip netns exec vm1 ip neigh
192.168.100.12 dev eth0 lladdr 66:11:14:b6:5a:68 REACHABLE

$ sudo ip netns exec vm1 curl -s http://192.168.100.12/ | head -1
vm2 got GET / HTTP/1.1 from 192.168.100.11
```

`ttl=64`: no router took one off, because there was no router on the way, though the frames crossed two machines and the two nodes between. `vm1` found `vm2`'s MAC address by ARP, the way it would on a switch. Neither machine got a route: the overlay is switched, by `br0` on each end, not routed. That is the difference from a GRE tunnel: `vm1` and `vm2` are on one LAN, and a third virtual machine on either bridge would be on it too.

## Inside the UDP

Watch it on `host0`. **`udp port 4789`** keeps only VXLAN, and **`-e`** prints each frame's Ethernet header, the outer one and the inner one. Flush `vm1`'s neighbour table first, so that the capture has its ARP question too:

```console runnable node=1
$ sudo ip netns exec vm1 ip neigh flush all

$ (sudo timeout 3 tcpdump -n -e -i host0 udp port 4789 < /dev/null > vxlan.txt 2>&1 &); sleep 1; sudo ip netns exec vm1 ping -c 1 -W 1 192.168.100.12 > /dev/null; sleep 3

$ cat vxlan.txt
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on host0, link-type EN10MB (Ethernet), snapshot length 262144 bytes
11:45:21.703516 7a:54:30:46:dd:7e > 56:aa:5d:7f:50:20, ethertype IPv4 (0x0800), length 120: 10.200.2.2.37062 > 10.200.1.2.4789: VXLAN, flags [I] (0x08), vni 42
1e:d0:9c:32:50:8b > 33:33:00:00:00:02, ethertype IPv6 (0x86dd), length 70: fe80::1cd0:9cff:fe32:508b > ff02::2: ICMP6, router solicitation, length 16
11:45:21.830853 7a:54:30:46:dd:7e > 56:aa:5d:7f:50:20, ethertype IPv4 (0x0800), length 140: 10.200.2.2.34953 > 10.200.1.2.4789: VXLAN, flags [I] (0x08), vni 42
de:60:78:ff:e1:23 > 33:33:00:00:00:16, ethertype IPv6 (0x86dd), length 90: fe80::dc60:78ff:feff:e123 > ff02::16: HBH ICMP6, multicast listener report v2, 1 group record(s), length 28
11:45:22.600542 56:aa:5d:7f:50:20 > 7a:54:30:46:dd:7e, ethertype IPv4 (0x0800), length 92: 10.200.1.2.32826 > 10.200.2.2.4789: VXLAN, flags [I] (0x08), vni 42
82:ee:45:1c:3c:9c > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 192.168.100.12 tell 192.168.100.11, length 28
11:45:22.600609 7a:54:30:46:dd:7e > 56:aa:5d:7f:50:20, ethertype IPv4 (0x0800), length 92: 10.200.2.2.32826 > 10.200.1.2.4789: VXLAN, flags [I] (0x08), vni 42
66:11:14:b6:5a:68 > 82:ee:45:1c:3c:9c, ethertype ARP (0x0806), length 42: Reply 192.168.100.12 is-at 66:11:14:b6:5a:68, length 28
11:45:22.600619 56:aa:5d:7f:50:20 > 7a:54:30:46:dd:7e, ethertype IPv4 (0x0800), length 148: 10.200.1.2.58267 > 10.200.2.2.4789: VXLAN, flags [I] (0x08), vni 42
82:ee:45:1c:3c:9c > 66:11:14:b6:5a:68, ethertype IPv4 (0x0800), length 98: 192.168.100.11 > 192.168.100.12: ICMP echo request, id 497, seq 1, length 64
11:45:22.600638 7a:54:30:46:dd:7e > 56:aa:5d:7f:50:20, ethertype IPv4 (0x0800), length 148: 10.200.2.2.58267 > 10.200.1.2.4789: VXLAN, flags [I] (0x08), vni 42
66:11:14:b6:5a:68 > 82:ee:45:1c:3c:9c, ethertype IPv4 (0x0800), length 98: 192.168.100.12 > 192.168.100.11: ICMP echo reply, id 497, seq 1, length 64
11:45:22.726408 7a:54:30:46:dd:7e > 56:aa:5d:7f:50:20, ethertype IPv4 (0x0800), length 120: 10.200.2.2.34850 > 10.200.1.2.4789: VXLAN, flags [I] (0x08), vni 42
66:11:14:b6:5a:68 > 33:33:00:00:00:02, ethertype IPv6 (0x86dd), length 70: fe80::6411:14ff:feb6:5a68 > ff02::2: ICMP6, router solicitation, length 16

7 packets captured
7 packets received by filter
0 packets dropped by kernel
```

Each packet takes two lines. The first is the outer frame: the MAC addresses of the node and of `host0`, an IPv4 packet between `10.200.1.2` and port 4789 on `10.200.2.2`, and **`VXLAN, flags [I] (0x08), vni 42`**: the VXLAN header, whose `I` flag says the VNI in it is valid. The second line is the frame it carries, whole.

The ping's frames come last. First `vm1`'s ARP broadcast, to `ff:ff:ff:ff:ff:ff`, asking who has `192.168.100.12`, then `vm2`'s reply, then the ping and its reply. Before them are frames nobody asked for: IPv6's own, a *router solicitation* that asks for a router and *multicast listener reports*, to `33:33:` multicast MAC addresses. Each interface that comes up with an IPv6 link-local address sends a few in its first seconds, the bridges and the VXLAN interfaces on both machines among them, and a bridge floods multicast out every port, as it does broadcasts. The overlay carries all of it: whatever the bridge on one end floods, `vxlan42` sends to its `remote`.

The lengths are the cost. The inner ARP frame is 42 bytes and the outer frame 92: 50 more, which are the outer Ethernet header's 14, the outer IP header's 20, UDP's 8 and VXLAN's 8. The source port differs between frames: different conversations inside, different hashes. And like IP-in-IP, VXLAN encrypts nothing and checks no one: anyone who can send a UDP datagram to port 4789 on `10.200.1.2` can put a frame on `br0`. Overlays run on networks their owner controls, with the port closed to everyone else, or under IPsec, as Docker's encrypted overlay networks are.

## The forwarding database

A bridge learns which port each MAC address is behind from the frames that arrive. A VXLAN interface learns the same about machines: which underlay address each MAC address is behind, from the outer source of the datagrams that arrive. Its table is its **forwarding database**, the FDB, and **`bridge fdb show dev vxlan42`** prints it:

```console runnable node=1
$ bridge fdb show dev vxlan42
1e:d0:9c:32:50:8b master br0
66:11:14:b6:5a:68 master br0
de:60:78:ff:e1:23 master br0
22:bc:d0:68:b7:3e vlan 1 master br0 permanent
22:bc:d0:68:b7:3e master br0 permanent
00:00:00:00:00:00 dst 10.200.2.2 via host0 self permanent
de:60:78:ff:e1:23 dst 10.200.2.2 self
66:11:14:b6:5a:68 dst 10.200.2.2 self
1e:d0:9c:32:50:8b dst 10.200.2.2 self
```

Two tables share the listing. Lines with **`master br0`** are the bridge's, about the port `vxlan42`: its own MAC address, `permanent`, and three that `br0` learned are behind this port. Lines with **`self`** are `vxlan42`'s own, and have a **`dst`**, the machine to send to. The same three are there, learned with `dst 10.200.2.2`: one is `vm2`'s, the MAC address in `vm1`'s neighbour table, and the other two came with the IPv6 frames in the capture. They are `lab2`'s own interfaces on its bridge:

```console runnable node=2
$ ip -br link show br0
br0              UP             1e:d0:9c:32:50:8b <BROADCAST,MULTICAST,UP,LOWER_UP>

$ ip -br link show vxlan42
vxlan42          UNKNOWN        de:60:78:ff:e1:23 <BROADCAST,MULTICAST,UP,LOWER_UP>
```

A frame for any of them goes to `10.200.2.2`, and each learned entry goes after `ageing`'s 300 seconds without a frame from it. **`00:00:00:00:00:00 dst 10.200.2.2`**, `permanent`, is the entry `remote` made: where a frame goes whose destination has no entry of its own, a broadcast like ARP's among them.

`remote` names one machine. An overlay on three machines needs each broadcast sent to the other two, and the FDB holds a list of them: one all-zeros entry for each, which the kernel goes down, sending a copy to each. Sending copies one by one is **head-end replication**. The other way, `group` with a multicast address in place of `remote`, needs an underlay that carries multicast, which a cloud's networks don't. Remake `vxlan42` with no `remote`, as a controller's would be:

```console runnable node=1
$ sudo ip link del vxlan42

$ sudo ip link add vxlan42 type vxlan id 42 local 10.200.1.2 dstport 4789 dev host0

$ sudo ip link set vxlan42 master br0 up

$ sudo ip netns exec vm1 ip neigh flush all

$ sudo ip netns exec vm1 ping -c 1 -W 1 192.168.100.12
PING 192.168.100.12 (192.168.100.12) 56(84) bytes of data.

--- 192.168.100.12 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms
```

With no all-zeros entry, `vxlan42` has nowhere to send `vm1`'s ARP broadcast, and drops it. **`bridge fdb append`** adds an entry to the list, where `bridge fdb add` would refuse a second one for the same address; one for `lab2`:

```console runnable node=1
$ sudo bridge fdb append 00:00:00:00:00:00 dst 10.200.2.2 dev vxlan42

$ bridge fdb show dev vxlan42 | grep dst
00:00:00:00:00:00 dst 10.200.2.2 self permanent

$ sudo ip netns exec vm1 ping -c 1 -W 1 192.168.100.12
PING 192.168.100.12 (192.168.100.12) 56(84) bytes of data.
64 bytes from 192.168.100.12: icmp_seq=1 ttl=64 time=625 ms

--- 192.168.100.12 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 624.850/624.850/624.850/0.000 ms
```

The answer took longer than the others, as `vm1` asked by ARP again first. A third machine would be one more `append` on each of the others. That is what the programs that run overlays do: Docker Swarm, Kubernetes' flannel, and BGP EVPN on a data centre's routers each tell every machine where the others are, and write the FDB, all-zeros entries and MAC addresses both, so that nothing has to be learned from a flood. `bridge fdb del 00:00:00:00:00:00 dst 10.200.2.2 dev vxlan42` takes one out.

## The MTU

`vm1`'s NIC is an Ethernet of 1500 bytes, and it sends IP packets that big. Each goes into `vxlan42` as a frame of 1514, with its Ethernet header, and comes out inside a UDP datagram that `host0`'s 1500 has to carry: 20 bytes of IP header, 8 of UDP, 8 of VXLAN and the 14-byte inner Ethernet header leave 1450 for the inner IP packet. That is `vxlan42`'s MTU of 1450. A ping of 1500 bytes with Don't Fragment set, and one of 1450:

```console runnable node=1
$ sudo ip netns exec vm1 ping -c 1 -W 1 -M do -s 1472 192.168.100.12
PING 192.168.100.12 (192.168.100.12) 1472(1500) bytes of data.

--- 192.168.100.12 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms

$ sudo ip netns exec vm1 ping -c 1 -W 1 -M do -s 1422 192.168.100.12
PING 192.168.100.12 (192.168.100.12) 1422(1450) bytes of data.
1430 bytes from 192.168.100.12: icmp_seq=1 ttl=64 time=0.106 ms

--- 192.168.100.12 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.106/0.106/0.106/0.000 ms
```

The 1500-byte one vanished, and nobody said a word. In *IP tunnels* the kernel routed the packet into `ipip1`, found it too big, and sent *fragmentation needed* back. Here `br0` switched the frame, and a bridge doesn't route: it has no address on the overlay to send an ICMP message from. A frame too big for the port it's going out of is dropped, and that is all.

TCP fares better. Send `vm2`'s web server 200000 bytes from `vm1`, with **`curl --data-binary @-`**, which sends what it reads on its input as the request's body:

```console runnable node=1
$ head -c 200000 /dev/zero | sudo ip netns exec vm1 curl -s -m 5 --data-binary @- http://192.168.100.12/ | tail -1
and a body of 200000 bytes

$ sudo ip netns exec vm1 ip route get 192.168.100.12
192.168.100.12 dev eth0 src 192.168.100.11 uid 0
    cache expires 599sec mtu 1450
```

It arrived whole, and `vm1` has learned an MTU of 1450 for `vm2`, `cache ... mtu 1450`, as a *fragmentation needed* teaches it. The message came from `vxlan42`. Linux sends TCP's data down its stack in packets of many segments at once, cut to size at the last moment, which is **segmentation offload**, and a bridge lets such a packet through, as it can't tell yet how big its pieces will be. `vxlan42` can: it knows the route its datagrams take, and since Linux 5.9 a VXLAN or Geneve interface in a bridge answers a packet too big for that route with a *fragmentation needed* of its own, sent as if from the packet's destination, `192.168.100.12`. A VXLAN interface made without `dev` does the same for every frame: not knowing which link its datagrams leave by, it takes an MTU of 1500, so the bridge passes it everything, and it answers what is too big.

What gets no answer is a full-size frame that isn't an offloaded packet, at a VXLAN port whose MTU is right, as `vxlan42`'s 1450 is: a ping, as above, a UDP datagram, the packets of a virtual machine whose NIC hands them over already cut to size. A VXLAN end that is a switch, not Linux, answers nothing at all. An overlay nobody allowed for works for some programs and loses others' packets, with no error in any log.

The machines on an overlay need an MTU that fits, 1450 here: Docker gives the containers on its overlay networks 1450, and flannel its pods the same. The other cure is an underlay with a bigger MTU, as data centres run with frames of 9000 bytes, so that the overlay keeps a full 1500. Give `vm1` and `vm2` 1450:

```console runnable node=1
$ sudo ip -n vm1 link set eth0 mtu 1450
```

```console runnable node=2
$ sudo ip -n vm2 link set eth0 mtu 1450
```

```console runnable node=1
$ sudo ip netns exec vm1 ping -c 1 -W 1 -M do -s 1472 192.168.100.12
PING 192.168.100.12 (192.168.100.12) 1472(1500) bytes of data.
ping: sendmsg: Message too long

--- 192.168.100.12 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
```

Now `vm1`'s own kernel refuses the packet before it leaves: **`sendmsg: Message too long`** is the error a program gets when it sends a packet with Don't Fragment set that is bigger than the MTU it has for the destination, its interface's or one path MTU discovery taught it, and `ping` counts it in `+1 errors`. Something said a word this time, to the program that sent it. A TCP connection from `vm1` offers an MSS of 1410, 1450 less 40 bytes of headers, and `vm2` sends segments that fit. Each machine on the overlay needs it: `vm2`'s own 1500 would have its big packets thrown away on the way back.

## Geneve

**Geneve**, Generic Network Virtualization Encapsulation, RFC 8926, is the encapsulation that came after VXLAN, and does the same: a frame in a UDP datagram, on port **6081**, behind a header with a 24-bit VNI. Its header adds two things. A **protocol type** says what is inside, so that it can carry other than Ethernet, and **options**, fields of any length after the header, carry what a network's software wants to send with each frame: OVN, the network virtualization of Open vSwitch that OpenStack and OpenShift run on, puts the frame's logical ports in one. Swap `vxlan42` for a Geneve interface, `gnv42`, on both machines:

```console runnable node=1
$ sudo ip link del vxlan42

$ sudo ip link add gnv42 type geneve id 42 remote 10.200.2.2

$ ip -d link show gnv42
25: gnv42: <BROADCAST,MULTICAST> mtu 1450 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/ether 82:87:42:71:2f:43 brd ff:ff:ff:ff:ff:ff promiscuity 0 allmulti 0 minmtu 68 maxmtu 65485
    geneve id 42 remote 10.200.2.2 ttl auto dstport 6081 noudpcsum udp6zerocsumrx addrgenmode eui64 numtxqueues 1 numrxqueues 1 gso_max_size 65536 gso_max_segs 65535 tso_max_size 65536 tso_max_segs 65535 gro_max_size 65536 gso_ipv4_max_size 65536 gro_ipv4_max_size 65536

$ sudo ip link set gnv42 master br0 up
```

**`type geneve`** takes no `local`: the outer source is whatever address the route to the remote gives, `10.200.1.2`. Its port is IANA's, `dstport 6081`, with no warning, and it has no FDB of remotes: one interface, one `remote`. **`noudpcsum`** sends the outer UDP datagrams with no checksum, which UDP over IPv4 allows, as the inner frame has its own. The MTU is 1450 again: the kernel looked up the route to `10.200.2.2`, found `host0`'s 1500, and took off 50, as Geneve's header without options is 8 bytes, as VXLAN's is. Each option added to it costs more.

```console runnable node=2
$ sudo ip link del vxlan42

$ sudo ip link add gnv42 type geneve id 42 remote 10.200.1.2

$ sudo ip link set gnv42 master br0 up
```

Capture a ping on port 6081, to a file this time, **`-w geneve.pcap`**, and read the file back with `tcpdump -r`. The IPv6 frames of the interfaces that just came up are in it too; a filter that starts with **`geneve`** makes the rest of it match the frame inside, so that **`geneve and icmp`** keeps the ping:

```console runnable node=1
$ (sudo timeout 3 tcpdump -n -i host0 -w geneve.pcap udp port 6081 < /dev/null > /dev/null 2>&1 &); sleep 1; sudo ip netns exec vm1 ping -c 1 -W 1 192.168.100.12 > /dev/null; sleep 3

$ tcpdump -n -r geneve.pcap geneve and icmp
reading from file geneve.pcap, link-type EN10MB (Ethernet), snapshot length 262144
11:45:34.252943 IP 10.200.1.2.59194 > 10.200.2.2.6081: Geneve, Flags [none], vni 0x2a: IP 192.168.100.11 > 192.168.100.12: ICMP echo request, id 797, seq 1, length 64
11:45:34.253116 IP 10.200.2.2.59194 > 10.200.1.2.6081: Geneve, Flags [none], vni 0x2a: IP 192.168.100.12 > 192.168.100.11: ICMP echo reply, id 797, seq 1, length 64
```

`vni 0x2a` is 42 in hexadecimal, and `Flags [none]` says no flag is set. Reading a file needs no `sudo`. **`tshark`**, Wireshark's command line, decodes every field of every header. **`-Y`** takes a display filter, Wireshark's own language for which packets to show, where `icmp.type == 8` is an echo request; **`-O geneve`** prints Geneve's header in full and each other header as one line:

```console runnable node=1
$ tshark -r geneve.pcap -Y "icmp.type == 8" -O geneve
Frame 4: Packet, 148 bytes on wire (1184 bits), 148 bytes captured (1184 bits)
Ethernet II, Src: 56:aa:5d:7f:50:20 (56:aa:5d:7f:50:20), Dst: 7a:54:30:46:dd:7e (7a:54:30:46:dd:7e)
Internet Protocol Version 4, Src: 10.200.1.2, Dst: 10.200.2.2
User Datagram Protocol, Src Port: 59194, Dst Port: 6081
Generic Network Virtualization Encapsulation, VNI: 0x00002a
    Version: 0
    Length: 0 bytes
    Flags: 0x00
        0... .... = Operations, Administration and Management Frame: False
        .0.. .... = Critical Options Present: False
        ..00 0000 = Reserved: False
    Protocol Type: Transparent Ethernet bridging (0x6558)
    Virtual Network Identifier (VNI): 0x00002a (42)
Ethernet II, Src: 82:ee:45:1c:3c:9c (82:ee:45:1c:3c:9c), Dst: 66:11:14:b6:5a:68 (66:11:14:b6:5a:68)
Internet Protocol Version 4, Src: 192.168.100.11, Dst: 192.168.100.12
Internet Control Message Protocol
```

The Geneve header, field by field: `Version: 0`; **`Length: 0 bytes`**, the length of the options, none here; the flags, one of which marks a frame that carries a network's own management messages rather than traffic, and one that says an option is **critical**, one a receiver that doesn't understand it has to drop the frame for; **`Protocol Type: Transparent Ethernet bridging (0x6558)`**, an Ethernet frame inside; and the VNI. Then the inner frame, `vm1` to `vm2`, as VXLAN carried it. The frame is 148 bytes on the wire, VXLAN's ping was the same: with no options, the two cost the same 50 bytes, and the choice between them is the software at each end. Linux, Open vSwitch and most switches speak both.

```mistakes
- **Leaving out `dstport`.** The kernel's default is 8472, older than IANA's 4789. An end on each never exchange a frame, and nothing reports it; say `dstport 4789` on every end.
- **Different VNIs on the two ends.** A datagram whose VNI no interface on the machine has is thrown away. Both ends of an overlay use the same `id`.
- **Forgetting the MTU.** A bridge drops a frame too big for the VXLAN port with no ICMP message. Linux's TCP may get by on the VXLAN interface's own *fragmentation needed*; full-size pings, UDP and NICs without offload lose their packets. Give the machines on the overlay 1450, or the underlay a bigger MTU.
- **Routing into the overlay.** VXLAN joins bridges: each end goes into a bridge with `master`, and the machines on it are in one subnet, with no routes between them.
- **A new machine with no flood entry.** Without `remote` every machine needs an all-zeros entry for every other; one missing, and broadcasts, ARP's among them, never reach it.
- **Closing the port between the machines.** VXLAN is UDP 4789, Geneve UDP 6081: a firewall on the underlay that drops them darkens the overlay.
- **Trusting an overlay.** VXLAN and Geneve encrypt nothing and check no one: anyone who can reach the port can put a frame on the LAN.
```

```quiz
id: vg-why
question: "Two virtual machines on different hosts have to be on one subnet, `192.168.100.0/24`, and find each other by ARP. Why does a GRE tunnel between the hosts not do it, and VXLAN does?"
options:
  - text: "GRE as `ip link add type gre` carries IP packets between routed networks; VXLAN carries Ethernet frames, broadcasts among them, between bridges"
    correct: true
  - "GRE can't carry private addresses; VXLAN can"
  - "GRE has a smaller MTU than VXLAN"
  - "VXLAN encrypts the frames, and ARP needs that"
explain: "ARP is an Ethernet broadcast, and a routed tunnel carries IP packets: no frames, no broadcasts. VXLAN carries whole frames, so the bridges on the two hosts act as one switch, and the machines on them as one LAN."
```

```quiz
id: vg-vni
question: "What is a VXLAN interface's `id 42`?"
options:
  - text: "The VNI, a 24-bit number in every VXLAN header that says which overlay network the frame belongs to"
    correct: true
  - "The UDP port the datagrams go to"
  - "The VLAN tag put on the inner frame"
  - "The interface's index in `ip link`"
explain: "The VNI separates overlays on one underlay, as a VLAN tag separates LANs on one switch, with 24 bits instead of 12. Both ends of an overlay use the same one, and `tcpdump` prints it as `vni 42`."
```

```quiz
id: vg-port
question: "`lab1`'s VXLAN interface was made with `dstport 4789`, and `lab2`'s with no `dstport`. What happens?"
options:
  - text: "`lab2` sends to UDP 8472, the kernel's old default, and listens there; the two never exchange a frame, with no error"
    correct: true
  - "`lab2` uses 4789 too, IANA's port, as the default"
  - "The kernel refuses to make `lab2`'s interface without a port"
  - "The two agree on a port when the first frame arrives"
explain: "Linux had VXLAN before IANA gave it 4789, and kept 8472 as its default; `ip` warns when no port is given. Ends on different ports each send to a port nobody listens on."
```

```quiz
id: vg-mtu
question: "`host0`'s MTU is 1500. Why is `vxlan42`'s 1450?"
options:
  - text: "The outer IP header's 20 bytes, UDP's 8, VXLAN's 8 and the inner frame's 14-byte Ethernet header come out of the 1500, and 1450 is left for the inner IP packet"
    correct: true
  - "VXLAN's header is 50 bytes"
  - "The kernel keeps 50 bytes free for IPsec"
  - "1450 is VXLAN's fixed MTU, whatever the link's"
explain: "An interface's MTU counts the IP packet, not its Ethernet header. The inner frame's header travels inside the datagram, so it counts against `host0`'s 1500, with the outer IP, UDP and VXLAN headers."
```

```quiz
id: vg-silent
question: "`vm1`, with an MTU of 1500, pings `vm2` with a 1500-byte packet, Don't Fragment set, through `br0` and `vxlan42`, whose MTU is 1450. What happens?"
options:
  - text: "The bridge drops the frame, too big for `vxlan42`, and nobody sends `vm1` any ICMP message"
    correct: true
  - "`br0` sends `vm1` a *fragmentation needed* with an MTU of 1450"
  - "`vxlan42` fragments the outer datagram, and it arrives in two pieces"
  - "`vm1`'s kernel refuses to send it, with `Message too long`"
explain: "A bridge switches frames and doesn't route, so it has nothing to send an ICMP message from, and the ping never reaches `vxlan42`. Only TCP's offloaded packets, which the bridge lets past, get an answer, from `vxlan42`; `Message too long` comes once `vm1` knows the MTU of 1450."
```

```quiz
id: vg-fdb
question: "`bridge fdb show dev vxlan42` prints `00:00:00:00:00:00 dst 10.200.2.2 self permanent`. What does the entry do?"
options:
  - text: "It sends every frame whose destination has no entry of its own, broadcasts included, to `10.200.2.2`"
    correct: true
  - "It drops frames from the MAC address `00:00:00:00:00:00`"
  - "It says `10.200.2.2` has no MAC address yet"
  - "It sends every frame to `10.200.2.2`, learned entries or not"
explain: "The all-zeros entry is the default destination, made by `remote` or by `bridge fdb append`. Frames for a learned MAC address go to that entry's `dst`; the rest, and every broadcast, go to each all-zeros `dst`."
```

```quiz
id: vg-flood
question: "An overlay has four machines and no multicast. How does each one's VXLAN interface get a broadcast to the other three?"
options:
  - text: "Three all-zeros FDB entries, one for each other machine, made with `bridge fdb append`; the kernel sends a copy to each"
    correct: true
  - "`remote` with the three addresses, separated by commas"
  - "It sends the broadcast to the underlay's broadcast address"
  - "Each machine learns the others' addresses from the frames that arrive, and needs no entries"
explain: "That is head-end replication: the sending machine copies the frame once per remote. `remote` takes one address, and learning needs a frame to arrive first, which a machine nobody can reach never sends."
```

```quiz
id: vg-geneve
question: "What does Geneve's header have that VXLAN's doesn't?"
options:
  - text: "A protocol type for what it carries, and room for options of any length after the header"
    correct: true
  - "A 32-bit VNI"
  - "Encryption of the inner frame"
  - "A field for the outer packet's source address, as it has no `local`"
explain: "Both have a 24-bit VNI and neither encrypts. Geneve's protocol type, `0x6558` for an Ethernet frame, and its options are what OVN and others carry their own information in; without options both cost 50 bytes."
```

```task
id: vx-join
title: An overlay to the second site
goal: |
  This task runs on `lab1` alone, with the second site in it: `vpn-lab far overlay` has made `lab1`'s bridge `br0`, with `vm1` on it at `192.168.100.11`, and the second site's router, `gw2`, on the bridge `wan0` at `203.0.113.2`, with `lab1` at `203.0.113.1`. `gw2` has a `br0` of its own, with `vm2` on it at `192.168.100.12`, and its end of a VXLAN overlay in it: `vxlan42`, VNI 42, from `203.0.113.2` to `203.0.113.1`, on port 4789.

  Make `lab1`'s end: a VXLAN interface named `vxlan42`, VNI 42, from `203.0.113.1` to `203.0.113.2`, on IANA's port, in `br0` and up, so that `vm1` reaches `vm2`'s web server.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/vpn-lab far overlay && ip -n gw2 link add vxlan42 type vxlan id 42 local 203.0.113.2 remote 203.0.113.1 dstport 4789 && ip -n gw2 link set vxlan42 master br0 up'
hints:
  - '`ip link add vxlan42 type vxlan id VNI local ADDRESS remote ADDRESS dstport PORT`.'
  - '`ip link set vxlan42 master br0 up` makes it a port of the bridge.'
  - '`sudo ip netns exec vm1 curl -s http://192.168.100.12/` tests it; `bridge fdb show dev vxlan42` shows where it sends.'
checks:
  - name: vm1 reaches vm2's web server, from its own address
    run: |
      lab run 'ip netns exec vm1 curl -s -m 5 http://192.168.100.12/ | head -1'
    expect: "vm2 got GET / HTTP/1.1 from 192.168.100.11"
  - name: vxlan42 is VNI 42, to 203.0.113.2, on port 4789
    run: |
      lab run 'ip -d link show vxlan42 | grep -o -e "vxlan id [0-9]* remote [0-9.]*" -e "dstport [0-9]*"'
    expect: |
      vxlan id 42 remote 203.0.113.2
      dstport 4789
  - name: vxlan42 is a port of br0
    run: |
      lab run 'ip -br link show master br0 | grep -c "^vxlan42 "'
    expect: "1"
solution: |
  lab
  sudo ip link add vxlan42 type vxlan id 42 local 203.0.113.1 remote 203.0.113.2 dstport 4789
  sudo ip link set vxlan42 master br0 up
```

```task
id: vx-mtu
title: Big frames that vanish
goal: |
  This task runs on `lab1` alone, with `vpn-lab far overlay`'s second site in it, and the VXLAN overlay up between `lab1`'s `br0` and `gw2`'s, each end made with `dev`, so with an MTU of 1450: `vm1` at `192.168.100.11` reaches `vm2` at `192.168.100.12`. `vm2` serves a 200000-byte file at `http://192.168.100.12:8080/big.bin`, and its NIC has segmentation offload turned off, so that its packets reach the bridge already cut to size, at 1500 bytes. A download from `vm1` hangs: `gw2`'s bridge drops each full-size frame, too big for `gw2`'s `vxlan42`, without a word.

  Give `vm1`'s NIC, `eth0`, the MTU the overlay carries, so that `vm1` gets the whole file. Leave `vm2` alone.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/vpn-lab far overlay && ip -n gw2 link add vxlan42 type vxlan id 42 local 203.0.113.2 remote 203.0.113.1 dstport 4789 dev eth0 && ip -n gw2 link set vxlan42 master br0 up && ip link add vxlan42 type vxlan id 42 local 203.0.113.1 remote 203.0.113.2 dstport 4789 dev wan0 && ip link set vxlan42 master br0 up && ip netns exec vm2 ethtool -K eth0 tso off gso off sg off'
  lab run 'mkdir -p /run/vpn-big && head -c 200000 /dev/zero > /run/vpn-big/big.bin && systemd-run -q --unit=vpn-big -p NetworkNamespacePath=/run/netns/vm2 /usr/bin/python3 -m http.server 8080 --bind 192.168.100.12 --directory /run/vpn-big && for i in $(seq 100); do ip netns exec vm2 ss -Hltn "sport = :8080" | grep -q . && break; sleep 0.1; done'
hints:
  - '`sudo ip netns exec vm1 curl -s -m 8 http://192.168.100.12:8080/big.bin | wc -c` counts what arrives.'
  - 'VXLAN takes 50 bytes of the 1500: `ip link show vxlan42` says what is left.'
  - '`sudo ip -n vm1 link set eth0 mtu N` sets the MTU inside `vm1`. A smaller MTU makes `vm1` offer a smaller MSS, and `vm2` sends segments that fit.'
checks:
  - name: vm1 gets all 200000 bytes of big.bin
    run: |
      lab run 'ip netns exec vm1 curl -s -m 8 http://192.168.100.12:8080/big.bin | wc -c'
    expect: "200000"
  - name: vm1's eth0 has the MTU of 1450
    run: |
      lab run 'ip -n vm1 link show eth0 | grep -o "mtu [0-9]*"'
    expect: "mtu 1450"
  - name: vm2's MTU is still 1500
    run: |
      lab run 'ip -n vm2 link show eth0 | grep -o "mtu [0-9]*"'
    expect: "mtu 1500"
solution: |
  lab
  sudo ip -n vm1 link set eth0 mtu 1450
```

```task
id: gnv-join
title: The same overlay over Geneve
goal: |
  This task runs on `lab1` alone, with `vpn-lab far overlay`'s second site in it: `vm1` at `192.168.100.11` on `lab1`'s `br0`, and `vm2` at `192.168.100.12` on `gw2`'s, with `gw2` at `203.0.113.2` and `lab1` at `203.0.113.1`. `gw2`'s end of the overlay is Geneve: `gnv42`, VNI 42, to `203.0.113.1`, in its `br0`.

  Make `lab1`'s end: a Geneve interface named `gnv42`, VNI 42, to `203.0.113.2`, in `br0` and up, so that `vm1` reaches `vm2`'s web server.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/vpn-lab far overlay && ip -n gw2 link add gnv42 type geneve id 42 remote 203.0.113.1 && ip -n gw2 link set gnv42 master br0 up'
hints:
  - '`ip link add gnv42 type geneve id VNI remote ADDRESS`: Geneve takes no `local`, and its port is 6081 without being told.'
  - 'It goes in the bridge as VXLAN does: `ip link set gnv42 master br0 up`.'
  - '`sudo ip netns exec vm1 curl -s http://192.168.100.12/` tests it.'
checks:
  - name: vm1 reaches vm2's web server, from its own address
    run: |
      lab run 'ip netns exec vm1 curl -s -m 5 http://192.168.100.12/ | head -1'
    expect: "vm2 got GET / HTTP/1.1 from 192.168.100.11"
  - name: gnv42 is Geneve, VNI 42, to 203.0.113.2
    run: |
      lab run 'ip -d link show gnv42 | grep -o "geneve id [0-9]* remote [0-9.]*"'
    expect: "geneve id 42 remote 203.0.113.2"
  - name: gnv42 is a port of br0
    run: |
      lab run 'ip -br link show master br0 | grep -c "^gnv42 "'
    expect: "1"
solution: |
  lab
  sudo ip link add gnv42 type geneve id 42 remote 203.0.113.2
  sudo ip link set gnv42 master br0 up
```
