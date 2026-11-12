---
id: vlans
title: "VLANs"
summary: "Carry several networks over one link with 802.1Q tags: make VLAN interfaces with `ip link add type vlan`, see the tag in a capture and where it is taken off, then make a bridge VLAN-aware with `bridge vlan`, with access ports, a trunk and a router on a stick that routes between the VLANs."
minutes: 40
objectives:
  - Say what a VLAN separates, and read the four bytes of an 802.1Q tag
  - Make VLAN interfaces on a link with `ip link add link eth0 name eth0.10 type vlan id 10`, and read them with `ip -d link` and `/proc/net/vlan`
  - See tagged frames on the trunk and untagged ones on the VLAN interface with `tcpdump -e`
  - Make a bridge filter by VLAN, and set access and trunk ports with `bridge vlan`, reading PVID and Egress Untagged
  - Route between VLANs with a router on a stick, and write VLANs for netplan
sources:
  - title: "ip-link(8)"
    url: https://man7.org/linux/man-pages/man8/ip-link.8.html
  - title: "bridge(8)"
    url: https://man7.org/linux/man-pages/man8/bridge.8.html
  - title: "Linux kernel: Ethernet Bridging, VLAN"
    url: https://docs.kernel.org/networking/bridge.html#vlan
  - title: "Netplan: YAML configuration, VLANs"
    url: https://netplan.readthedocs.io/en/stable/netplan-yaml/#properties-for-device-type-vlans
resources:
  - title: "IEEE 802.1Q: Bridges and Bridged Networks"
    url: https://standards.ieee.org/ieee/802.1Q/10323/
    kind: reference
    note: "The standard for VLAN tags and VLAN-aware bridges."
  - title: "Red Hat: Configuring VLAN tagging"
    url: https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/configuring_and_managing_networking/configuring-vlan-tagging_configuring-and-managing-networking
    kind: article
    note: "The same VLANs with NetworkManager, nmcli and nmstate."
---

## Several networks on one cable

A switch makes one network out of its ports: a broadcast from any of them reaches all the others. A **VLAN**, a virtual LAN, splits one switch into several: ports in VLAN 10 hear only each other, ports in VLAN 20 only each other, as if they were two switches. That is how one building's switches carry the office, the guests and the phones apart, with a router between them that decides what may cross.

Between two switches, or between a switch and a router, one cable carries several VLANs at once, a **trunk**. Each frame on it carries a **tag** saying which VLAN it belongs to: four bytes put in after the source address, defined by IEEE 802.1Q. The first two, `0x8100`, take the place of the EtherType and say a tag follows; then 3 bits of priority, 1 bit that marks a frame to drop first, and 12 bits of **VLAN ID**, 1 to 4094, 0 and 4095 being reserved. A port in one VLAN only, which a host plugs into, is an **access port**, and its frames go untagged: the host never knows.

```figure vlan-trunk
```

## VLAN interfaces

Linux takes a trunk apart with **VLAN interfaces**: one per VLAN on top of the link, each receiving the frames tagged with its ID, without the tag, and tagging what it sends. Join two namespaces, `ta` and `tb`, with one cable, and give both a VLAN interface for 10 and for 20, each VLAN with its own network:

```console runnable
$ for n in ta tb; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done

$ sudo ip -n ta link add eth0 address 02:00:00:00:00:51 type veth peer name eth0 address 02:00:00:00:00:52 netns tb

$ for n in ta tb; do sudo ip -n $n link set eth0 up; for v in 10 20; do sudo ip -n $n link add link eth0 name eth0.$v type vlan id $v; sudo ip -n $n link set eth0.$v up; done; done

$ sudo ip -n ta addr add 10.49.10.1/24 dev eth0.10; sudo ip -n ta addr add 10.49.20.1/24 dev eth0.20

$ sudo ip -n tb addr add 10.49.10.2/24 dev eth0.10; sudo ip -n tb addr add 10.49.20.2/24 dev eth0.20
```

`link eth0` is the link it sits on, `name` any name you like, `eth0.10` being the custom, and `id` the VLAN. Read one:

```console runnable
$ sudo ip -n ta -br link show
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
eth0@if11        UP             02:00:00:00:00:51 <BROADCAST,MULTICAST,UP,LOWER_UP>
eth0.10@eth0     UP             02:00:00:00:00:51 <BROADCAST,MULTICAST,UP,LOWER_UP>
eth0.20@eth0     UP             02:00:00:00:00:51 <BROADCAST,MULTICAST,UP,LOWER_UP>

$ sudo ip -n ta -d link show eth0.10
12: eth0.10@eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:00:51 brd ff:ff:ff:ff:ff:ff promiscuity 0 allmulti 0 minmtu 0 maxmtu 65535
    vlan protocol 802.1Q id 10 <REORDER_HDR> addrgenmode eui64 numtxqueues 1 numrxqueues 1 gso_max_size 65536 gso_max_segs 65535 tso_max_size 524280 tso_max_segs 65535 gro_max_size 65536 gso_ipv4_max_size 65536 gro_ipv4_max_size 65536
```

The tunnel devices aside, `ta` has `eth0` and two interfaces on it, `eth0.10@eth0` and `eth0.20@eth0`, all three with the same MAC address: a VLAN interface uses its link's. The detailed line says `vlan protocol 802.1Q id 10`; `REORDER_HDR` means the kernel takes the tag off before anything reads the frame. The kernel's own list of VLAN interfaces is `/proc/net/vlan/config`:

```console runnable
$ sudo ip netns exec ta cat /proc/net/vlan/config
VLAN Dev name	 | VLAN ID
Name-Type: VLAN_NAME_TYPE_RAW_PLUS_VID_NO_PAD
eth0.10        | 10  | eth0
eth0.20        | 20  | eth0
```

## The tag on the wire

Capture on `tb`'s `eth0`, the trunk, while `ta` pings over VLAN 20, then again on `eth0.20`:

```console runnable
$ sudo ip netns exec tb tcpdump -i eth0 --immediate-mode -U -w trunk.pcap icmp or vlan 2> trunk.log &
[1] 137242

$ sudo ip netns exec ta ping -c 1 10.49.20.2 > /dev/null; sudo pkill -x tcpdump; wait %1
[1]+  Done                       sudo ip netns exec tb tcpdump -i eth0 --immediate-mode -U -w trunk.pcap icmp or vlan 2> trunk.log

$ tcpdump -r trunk.pcap -nn -t -e
reading from file trunk.pcap, link-type EN10MB (Ethernet), snapshot length 262144
02:00:00:00:00:51 > ff:ff:ff:ff:ff:ff, ethertype 802.1Q (0x8100), length 46: vlan 20, p 0, ethertype ARP (0x0806), Request who-has 10.49.20.2 tell 10.49.20.1, length 28
02:00:00:00:00:52 > 02:00:00:00:00:51, ethertype 802.1Q (0x8100), length 46: vlan 20, p 0, ethertype ARP (0x0806), Reply 10.49.20.2 is-at 02:00:00:00:00:52, length 28
02:00:00:00:00:51 > 02:00:00:00:00:52, ethertype 802.1Q (0x8100), length 102: vlan 20, p 0, ethertype IPv4 (0x0800), 10.49.20.1 > 10.49.20.2: ICMP echo request, id 6186, seq 1, length 64
02:00:00:00:00:52 > 02:00:00:00:00:51, ethertype 802.1Q (0x8100), length 102: vlan 20, p 0, ethertype IPv4 (0x0800), 10.49.20.2 > 10.49.20.1: ICMP echo reply, id 6186, seq 1, length 64
```

Each frame on the trunk says `ethertype 802.1Q (0x8100)`, then `vlan 20, p 0`, the VLAN and the priority, then the real EtherType: ARP for the first two, as `ta` asks for `tb`'s MAC address, then IPv4 for the ping. The ping's frames are 102 bytes, four more than an untagged ping's 98. The filter `icmp or vlan` takes untagged pings and every tagged frame. In a filter, `vlan` moves where tcpdump reads the rest of the header from, and `vlan 20 and icmp` misses frames; here it caught only half of them. On the VLAN interface the tag is gone:

```console runnable
$ sudo ip netns exec tb tcpdump -i eth0.20 --immediate-mode -U -w vlan20.pcap icmp 2> vlan20.log &
[1] 137283

$ sudo ip netns exec ta ping -c 1 10.49.20.2 > /dev/null; sudo pkill -x tcpdump; wait %1
[1]+  Done                       sudo ip netns exec tb tcpdump -i eth0.20 --immediate-mode -U -w vlan20.pcap icmp 2> vlan20.log

$ tcpdump -r vlan20.pcap -nn -t -e
reading from file vlan20.pcap, link-type EN10MB (Ethernet), snapshot length 262144
02:00:00:00:00:51 > 02:00:00:00:00:52, ethertype IPv4 (0x0800), length 98: 10.49.20.1 > 10.49.20.2: ICMP echo request, id 6227, seq 1, length 64
02:00:00:00:00:52 > 02:00:00:00:00:51, ethertype IPv4 (0x0800), length 98: 10.49.20.2 > 10.49.20.1: ICMP echo reply, id 6227, seq 1, length 64
```

Those four bytes are why a VLAN needs a link that takes frames of 1518 bytes, past Ethernet's 1514, which almost every card does; the VLAN interfaces keep an MTU of 1500. A tag can carry another tag, a VLAN inside a VLAN for a provider's customers: `type vlan protocol 802.1ad`, called QinQ. The interfaces are removed like any other, and `ta` and `tb` are done:

```console runnable
$ sudo ip -n ta link del eth0.20; sudo ip -n ta -br link show type vlan
eth0.10@eth0     UP             02:00:00:00:00:51 <BROADCAST,MULTICAST,UP,LOWER_UP>

$ for n in ta tb; do sudo ip netns delete $n; done
```

## A bridge that knows VLANs

A Linux bridge can be the switch itself. With `vlan_filtering 1` it keeps a VLAN list for each port, tags each frame that comes in with the VLAN of its port, and sends it only out of ports in that VLAN. Build one with three hosts and, later, a router:

```console runnable
$ for n in h1 h2 h3 sw rt; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done

$ for i in 1 2 3; do sudo ip -n h$i link add eth0 address 02:00:00:00:00:2$i type veth peer name eth$i address 02:00:00:00:02:0$i netns sw; sudo ip -n h$i link set eth0 up; done

$ sudo ip -n h1 addr add 10.50.10.11/24 dev eth0; sudo ip -n h3 addr add 10.50.10.13/24 dev eth0; sudo ip -n h2 addr add 10.50.20.12/24 dev eth0

$ sudo ip -n sw link add br0 type bridge vlan_filtering 1

$ for i in 1 2 3; do sudo ip -n sw link set eth$i master br0 up; done; sudo ip -n sw link set br0 up

$ sudo bridge -n sw vlan show
port              vlan-id
eth1              1 PVID Egress Untagged
eth2              1 PVID Egress Untagged
eth3              1 PVID Egress Untagged
br0               1 PVID Egress Untagged
```

Every port, and `br0` itself, starts in VLAN 1 with two flags; `br0` is the bridge's own port, the way to an address on the bridge. **PVID**, the port VLAN ID, is the VLAN an untagged frame that comes in on the port is put in. **Egress Untagged** means frames of that VLAN leave the port without a tag. A port with one VLAN that is both is an access port. So far all three hosts share VLAN 1, as on a bridge that does not filter. Put `h1` and `h3` in VLAN 10 and `h2` in VLAN 20; adding a PVID takes it from VLAN 1, which is then removed:

```console runnable
$ sudo bridge -n sw vlan add dev eth1 vid 10 pvid untagged; sudo bridge -n sw vlan add dev eth3 vid 10 pvid untagged

$ sudo bridge -n sw vlan add dev eth2 vid 20 pvid untagged

$ for i in 1 2 3; do sudo bridge -n sw vlan del dev eth$i vid 1; done

$ sudo bridge -n sw vlan show
port              vlan-id
eth1              10 PVID Egress Untagged
eth2              20 PVID Egress Untagged
eth3              10 PVID Egress Untagged
br0               1 PVID Egress Untagged
```

`h1` reaches `h3`, and the bridge learns each address with its VLAN:

```console runnable
$ sudo ip netns exec h1 ping -c 1 10.50.10.13 | grep received
1 packets transmitted, 1 received, 0% packet loss, time 0ms

$ sudo bridge -n sw fdb show br br0 dynamic
02:00:00:00:00:21 dev eth1 vlan 10 master br0
02:00:00:00:00:23 dev eth3 vlan 10 master br0
```

To see that VLAN 20 is really apart, give `h2` an address in `h1`'s network for a moment. Same network, same bridge, and no answer: `h1`'s ARP request is in VLAN 10 and never leaves by `eth2`:

```console runnable
$ sudo ip -n h2 addr add 10.50.10.12/24 dev eth0; sudo ip netns exec h1 ping -c 1 -W 1 10.50.10.12 | grep received; sudo ip -n h2 addr del 10.50.10.12/24 dev eth0
1 packets transmitted, 0 received, 100% packet loss, time 0ms
```

## A router on a stick

To cross from one VLAN to another, a packet needs a router, with an address in each. The router needs only one cable if it is a trunk: a **router on a stick**. Give `sw` a fourth port, `eth9`, in both VLANs, tagged, and give `rt` a VLAN interface for each, with the gateway addresses:

```console runnable
$ sudo ip -n sw link add eth9 address 02:00:00:00:02:09 type veth peer name eth0 address 02:00:00:00:00:2a netns rt

$ sudo ip -n sw link set eth9 master br0 up; sudo bridge -n sw vlan del dev eth9 vid 1

$ sudo bridge -n sw vlan add dev eth9 vid 10; sudo bridge -n sw vlan add dev eth9 vid 20

$ sudo bridge -n sw vlan show dev eth9
port              vlan-id
eth9              10
                  20

$ sudo ip -n rt link set eth0 up; for v in 10 20; do sudo ip -n rt link add link eth0 name eth0.$v type vlan id $v; sudo ip -n rt link set eth0.$v up; done

$ sudo ip -n rt addr add 10.50.10.1/24 dev eth0.10; sudo ip -n rt addr add 10.50.20.1/24 dev eth0.20; sudo ip netns exec rt sysctl -q -w net.ipv4.ip_forward=1

$ sudo ip -n h1 route add default via 10.50.10.1; sudo ip -n h2 route add default via 10.50.20.1
```

`eth9` is in VLANs 10 and 20 with neither flag: no PVID, so an untagged frame is not taken in, and no Egress Untagged, so every frame leaves tagged. That is a trunk port. Now `h1` reaches `h2`, through `rt`, one hop:

```console runnable
$ sudo ip netns exec h1 ping -c 1 10.50.20.12 | grep ttl
64 bytes from 10.50.20.12: icmp_seq=1 ttl=63 time=0.208 ms
```

On `rt`'s cable the same packet crosses twice, once in each VLAN:

```console runnable
$ sudo ip netns exec rt tcpdump -i eth0 --immediate-mode -U -w stick.pcap icmp or vlan 2> stick.log &
[1] 137794

$ sudo ip netns exec h1 ping -c 1 10.50.20.12 > /dev/null; sudo pkill -x tcpdump; wait %1
[1]+  Done                       sudo ip netns exec rt tcpdump -i eth0 --immediate-mode -U -w stick.pcap icmp or vlan 2> stick.log

$ tcpdump -r stick.pcap -nn -t -e
reading from file stick.pcap, link-type EN10MB (Ethernet), snapshot length 262144
02:00:00:00:00:21 > 02:00:00:00:00:2a, ethertype 802.1Q (0x8100), length 102: vlan 10, p 0, ethertype IPv4 (0x0800), 10.50.10.11 > 10.50.20.12: ICMP echo request, id 6739, seq 1, length 64
02:00:00:00:00:2a > 02:00:00:00:00:22, ethertype 802.1Q (0x8100), length 102: vlan 20, p 0, ethertype IPv4 (0x0800), 10.50.10.11 > 10.50.20.12: ICMP echo request, id 6739, seq 1, length 64
02:00:00:00:00:22 > 02:00:00:00:00:2a, ethertype 802.1Q (0x8100), length 102: vlan 20, p 0, ethertype IPv4 (0x0800), 10.50.20.12 > 10.50.10.11: ICMP echo reply, id 6739, seq 1, length 64
02:00:00:00:00:2a > 02:00:00:00:00:21, ethertype 802.1Q (0x8100), length 102: vlan 10, p 0, ethertype IPv4 (0x0800), 10.50.20.12 > 10.50.10.11: ICMP echo reply, id 6739, seq 1, length 64
```

The request comes in from `h1` tagged `vlan 10`, and goes back out to `h2` tagged `vlan 20`, from `rt`'s MAC address, `02:00:00:00:00:2a`; the reply does the same the other way. A frame that comes in on an access port tagged for another VLAN is dropped, which is what keeps a host from sending into a VLAN it is not in. `bridge vlan show` also takes a VLAN, and lists its ports:

```console runnable
$ sudo bridge -n sw vlan show vid 10
port              vlan-id
eth1              10 PVID Egress Untagged
eth3              10 PVID Egress Untagged
eth9              10
```

## VLANs in netplan

On a machine whose interfaces netplan configures, VLAN interfaces go under `vlans`, each with its `id` and its `link`:

```yaml
network:
  version: 2
  ethernets:
    eth0: {}
  vlans:
    eth0.10:
      id: 10
      link: eth0
      addresses: [10.50.10.1/24]
    eth0.20:
      id: 20
      link: eth0
      addresses: [10.50.20.1/24]
```

`eth0: {}` brings the trunk up with no address of its own. `netplan apply` makes them, as the netplan lesson showed; NetworkManager's way is `nmcli connection add type vlan ifname eth0.10 dev eth0 id 10`.

## Cleaning up

```console runnable
$ for n in h1 h2 h3 sw rt; do sudo ip netns delete $n; done
```

## Mistakes

- **Adding a VLAN to a port and leaving VLAN 1.** `bridge vlan add ... pvid untagged` moves the PVID, but the port stays a member of VLAN 1 until `bridge vlan del ... vid 1`.
- **A trunk port with `pvid untagged`.** The router's VLAN interfaces send tagged frames, and expect tagged ones back; untagged ones reach its bare `eth0`.
- **The same network in two VLANs.** Each VLAN is its own network, and needs its own prefix and its own gateway.
- **Addresses on the trunk link.** On a router on a stick, the addresses go on the VLAN interfaces, not on `eth0`.
- **`vlan_filtering` left at 0.** A bridge that does not filter ignores its VLAN lists, and every port is in one network.
- **Changing a VLAN interface's ID.** `ip link set eth0.20 type vlan id 30` is accepted and changes nothing. Delete it and make it again.

## Check yourself

```quiz
id: vl-tag
question: "Where does an 802.1Q tag go in an Ethernet frame, and how long is it?"
options:
  - "Before the destination address, 2 bytes"
  - text: "After the source address, 4 bytes"
    correct: true
  - "At the end, before the checksum, 4 bytes"
  - "Inside the IP header, 12 bits"
explain: "The tag's first two bytes, 0x8100, sit where the EtherType would be; the next two hold the priority, the drop bit and the 12-bit VLAN ID. The real EtherType follows."
```

```quiz
id: vl-pvid
question: "`bridge vlan show` prints `eth2  20 PVID Egress Untagged`. What does the port do with an untagged frame coming in, and with a VLAN 20 frame going out?"
options:
  - "Drops the untagged frame, and sends the VLAN 20 frame tagged"
  - "Puts the untagged frame in VLAN 1, and sends the VLAN 20 frame untagged"
  - text: "Puts the untagged frame in VLAN 20, and sends the VLAN 20 frame untagged"
    correct: true
  - "Puts the untagged frame in VLAN 20, and sends the VLAN 20 frame tagged"
explain: "PVID is the VLAN untagged frames are put in as they arrive; Egress Untagged takes the tag off as they leave. Together they make an access port in VLAN 20."
```

```quiz
id: vl-trunk-port
question: "A bridge port is in VLANs 10 and 20, with neither PVID nor Egress Untagged. What is it?"
options:
  - "A port that passes nothing until a PVID is set"
  - text: "A trunk: it takes and sends frames of both VLANs, tagged"
    correct: true
  - "An access port in VLAN 10"
  - "A port in VLAN 1 that also passes 10 and 20"
explain: "Without a PVID an untagged frame coming in has no VLAN and is dropped; without Egress Untagged every frame leaves tagged. That is what a router's or another switch's cable needs."
```

```quiz
id: vl-vid-range
question: "Which VLAN IDs can a frame carry?"
options:
  - "0 to 4095"
  - "1 to 1005"
  - text: "1 to 4094"
    correct: true
  - "1 to 65535"
explain: "The ID has 12 bits, 0 to 4095, and 0 and 4095 are reserved: 0 marks a frame tagged only for its priority."
```

```quiz
id: vl-mac
question: "`eth0.10` and `eth0.20` are VLAN interfaces on `eth0`. Which MAC address does each have?"
options:
  - "One made from the VLAN ID"
  - "A random one each"
  - text: "`eth0`'s"
    correct: true
  - "None: VLAN interfaces have no MAC address"
explain: "A VLAN interface sends through its link, with its link's address. The tag, not the address, says which VLAN a frame is in."
```

```quiz
id: vl-isolated
question: "On a VLAN-filtering bridge, `h1` is on an access port in VLAN 10 and `h2` on one in VLAN 20, both with addresses in 10.50.10.0/24. `h1` pings `h2`. What happens?"
options:
  - "It works: they are on the same bridge and the same network"
  - "It works once the bridge learns `h2`'s address"
  - text: "No answer: `h1`'s ARP request stays in VLAN 10 and never reaches `h2`"
    correct: true
  - "The bridge answers with an ICMP error"
explain: "The bridge floods a broadcast only to ports in its VLAN. To cross between VLANs, a packet needs a router with an address in each."
```

```quiz
id: vl-stick
question: "What does a router on a stick need, besides forwarding?"
options:
  - "A cable into each VLAN's access ports"
  - text: "One trunk cable, and a VLAN interface with an address for each VLAN on it"
    correct: true
  - "An address on the trunk link itself in every network"
  - "A bridge with `vlan_filtering 1`"
explain: "The trunk carries every VLAN; the VLAN interfaces take each apart, and each holds the gateway address of its network."
```

```command
id: vl-add-cmd
question: "Make a VLAN interface named `eth0.30` for VLAN 30 on `eth0`."
accept:
  - "ip link add link eth0 name eth0.30 type vlan id 30"
pattern: '^(sudo )?ip link add (link eth0 (name |dev )?eth0\.30|(name |dev )?eth0\.30 link eth0) type vlan( protocol 802\.1[qQ])? id 30$'
explain: "`link` is the link it sits on, `id` the VLAN. The name is free; `eth0.30` is the custom."
```

```command
id: vl-access-cmd
question: "Make the bridge port `eth4` an access port in VLAN 30: untagged frames in go to VLAN 30, and VLAN 30 frames leave untagged."
accept:
  - "bridge vlan add dev eth4 vid 30 pvid untagged"
pattern: '^(sudo )?bridge vlan add dev eth4 vid 30 (pvid untagged|untagged pvid)$'
explain: "`pvid` and `untagged` together make an access port. `bridge vlan del dev eth4 vid 1` then takes it out of the default VLAN."
```

## Practice

```task
id: vl-sub
title: The router's side of the trunk
goal: |
  The switch `sx` sends VLANs 30 and 40 to the router `rx` over one cable, tagged; on `rx` it is `eth0`. `x30` (`10.53.30.10`) is in VLAN 30 and `x40` (`10.53.40.10`) in VLAN 40, each with a default route through `.1` of its network. Make `rx` that `.1` in both networks, so that each host reaches its gateway.
setup: |
  for n in x30 x40 sx rx; do sudo ip netns delete $n 2>/dev/null; done
  for n in x30 x40 sx rx; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n sx link add br0 type bridge vlan_filtering 1
  sudo ip -n x30 link add eth0 type veth peer name eth1 netns sx
  sudo ip -n x40 link add eth0 type veth peer name eth2 netns sx
  sudo ip -n rx link add eth0 type veth peer name eth9 netns sx
  for p in eth1 eth2 eth9; do sudo ip -n sx link set $p master br0 up; sudo bridge -n sx vlan del dev $p vid 1; done
  sudo bridge -n sx vlan add dev eth1 vid 30 pvid untagged
  sudo bridge -n sx vlan add dev eth2 vid 40 pvid untagged
  sudo bridge -n sx vlan add dev eth9 vid 30; sudo bridge -n sx vlan add dev eth9 vid 40
  sudo ip -n sx link set br0 up
  sudo ip -n x30 addr add 10.53.30.10/24 dev eth0; sudo ip -n x30 link set eth0 up; sudo ip -n x30 route add default via 10.53.30.1
  sudo ip -n x40 addr add 10.53.40.10/24 dev eth0; sudo ip -n x40 link set eth0 up; sudo ip -n x40 route add default via 10.53.40.1
  sudo ip -n rx link set eth0 up
hints:
  - 'The frames reach `rx`''s `eth0` tagged; an address on `eth0` itself only sees untagged ones.'
  - 'A VLAN interface per VLAN: `sudo ip -n rx link add link eth0 name eth0.30 type vlan id 30`, and up.'
  - 'Then `sudo ip -n rx addr add 10.53.30.1/24 dev eth0.30`, and the same for 40.'
checks:
  - name: x30 reaches 10.53.30.1
    run: |
      sudo ip netns exec x30 ping -c 1 -w 3 10.53.30.1 > /dev/null 2>&1 && echo "10.53.30.1 answers" || echo "10.53.30.1 does not answer"
    expect: 10.53.30.1 answers
  - name: x40 reaches 10.53.40.1
    run: |
      sudo ip netns exec x40 ping -c 1 -w 3 10.53.40.1 > /dev/null 2>&1 && echo "10.53.40.1 answers" || echo "10.53.40.1 does not answer"
    expect: 10.53.40.1 answers
  - name: each gateway address is on a VLAN interface of eth0 with its VLAN
    run: |
      for a in 30 40; do d=$(sudo ip -n rx -o -4 addr show | awk -v a="10.53.$a.1/24" '$4 == a {print $2}'); sudo ip -n rx -d link show "${d:-none}" 2>/dev/null | grep -o 'vlan protocol 802.1Q id [0-9]*' || echo "10.53.$a.1 is on no VLAN interface"; done
    expect: |
      vlan protocol 802.1Q id 30
      vlan protocol 802.1Q id 40
solution: |
  for v in 30 40; do sudo ip -n rx link add link eth0 name eth0.$v type vlan id $v; sudo ip -n rx link set eth0.$v up; done
  sudo ip -n rx addr add 10.53.30.1/24 dev eth0.30
  sudo ip -n rx addr add 10.53.40.1/24 dev eth0.40
```

```task
id: vl-access
title: The wrong VLAN
goal: |
  On the VLAN-filtering bridge `br0` in `sy`, `y1` (on `eth1`) is in VLAN 10 and `y2` (on `eth2`) in VLAN 20. `y3` (`10.54.0.13`, on `eth3`) belongs with `y2` (`10.54.0.12`) in VLAN 20, but its port is still in VLAN 1 only. Make `eth3` an access port in VLAN 20, and in no other VLAN.
setup: |
  for n in y1 y2 y3 sy; do sudo ip netns delete $n 2>/dev/null; done
  for n in y1 y2 y3 sy; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n sy link add br0 type bridge vlan_filtering 1
  for i in 1 2 3; do sudo ip -n y$i link add eth0 type veth peer name eth$i netns sy; sudo ip -n y$i addr add 10.54.0.1$i/24 dev eth0; sudo ip -n y$i link set eth0 up; sudo ip -n sy link set eth$i master br0 up; done
  sudo ip -n sy link set br0 up
  sudo bridge -n sy vlan add dev eth1 vid 10 pvid untagged; sudo bridge -n sy vlan del dev eth1 vid 1
  sudo bridge -n sy vlan add dev eth2 vid 20 pvid untagged; sudo bridge -n sy vlan del dev eth2 vid 1
hints:
  - '`sudo bridge -n sy vlan show` lists each port''s VLANs; compare `eth3` with `eth2`.'
  - 'An access port has one VLAN, with both PVID and Egress Untagged: `bridge vlan add dev eth3 vid 20 pvid untagged`.'
  - 'Adding VLAN 20 leaves `eth3` in VLAN 1 too: `sudo bridge -n sy vlan del dev eth3 vid 1`.'
checks:
  - name: y3 reaches y2
    run: |
      sudo ip netns exec y3 ping -c 1 -w 3 10.54.0.12 > /dev/null 2>&1 && echo "10.54.0.12 answers" || echo "10.54.0.12 does not answer"
    expect: 10.54.0.12 answers
  - name: y3 does not reach y1, in VLAN 10
    run: |
      sudo ip netns exec y3 ping -c 1 -W 1 10.54.0.11 > /dev/null 2>&1 && echo "10.54.0.11 answers" || echo "10.54.0.11 does not answer"
    expect: 10.54.0.11 does not answer
  - name: eth3 is in VLAN 20 alone, untagged
    run: |
      sudo bridge -n sy -j vlan show dev eth3 | python3 -c 'import json,sys; d=json.load(sys.stdin); print(" ".join(str(v["vlan"]) + ":" + ",".join(v.get("flags", [])) for p in d for v in p["vlans"]))'
    expect: "20:PVID,Egress Untagged"
solution: |
  sudo bridge -n sy vlan add dev eth3 vid 20 pvid untagged
  sudo bridge -n sy vlan del dev eth3 vid 1
```

```task
id: vl-trunk
title: Only half a trunk
goal: |
  The router `rz` routes between VLAN 10 (`10.55.10.0/24`, gateway `10.55.10.1` on `eth0.10`) and VLAN 20 (`10.55.20.0/24`, gateway `10.55.20.1` on `eth0.20`), over one cable into the port `eth9` of the bridge `br0` in `sz`. `z1` in VLAN 10 reaches its gateway; `z2` (`10.55.20.12`) in VLAN 20 does not. Fix the switch, so that `z2` reaches its gateway and `z1`.
setup: |
  for n in z1 z2 sz rz; do sudo ip netns delete $n 2>/dev/null; done
  for n in z1 z2 sz rz; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n sz link add br0 type bridge vlan_filtering 1
  sudo ip -n z1 link add eth0 type veth peer name eth1 netns sz
  sudo ip -n z2 link add eth0 type veth peer name eth2 netns sz
  sudo ip -n rz link add eth0 type veth peer name eth9 netns sz
  for p in eth1 eth2 eth9; do sudo ip -n sz link set $p master br0 up; sudo bridge -n sz vlan del dev $p vid 1; done
  sudo bridge -n sz vlan add dev eth1 vid 10 pvid untagged
  sudo bridge -n sz vlan add dev eth2 vid 20 pvid untagged
  sudo bridge -n sz vlan add dev eth9 vid 10
  sudo ip -n sz link set br0 up
  sudo ip -n rz link set eth0 up
  for v in 10 20; do sudo ip -n rz link add link eth0 name eth0.$v type vlan id $v; sudo ip -n rz link set eth0.$v up; sudo ip -n rz addr add 10.55.$v.1/24 dev eth0.$v; done
  sudo ip netns exec rz sysctl -q -w net.ipv4.ip_forward=1
  sudo ip -n z1 addr add 10.55.10.11/24 dev eth0; sudo ip -n z1 link set eth0 up; sudo ip -n z1 route add default via 10.55.10.1
  sudo ip -n z2 addr add 10.55.20.12/24 dev eth0; sudo ip -n z2 link set eth0 up; sudo ip -n z2 route add default via 10.55.20.1
hints:
  - '`sudo bridge -n sz vlan show` lists the VLANs each port carries. Which VLAN is missing from `eth9`?'
  - '`rz` sends and expects VLAN 20 tagged: the trunk port needs VLAN 20 without `pvid` or `untagged`.'
  - '`sudo bridge -n sz vlan add dev eth9 vid 20`.'
checks:
  - name: z2 reaches 10.55.20.1
    run: |
      sudo ip netns exec z2 ping -c 1 -w 3 10.55.20.1 > /dev/null 2>&1 && echo "10.55.20.1 answers" || echo "10.55.20.1 does not answer"
    expect: 10.55.20.1 answers
  - name: z2 reaches z1 through rz
    run: |
      sudo ip netns exec z2 ping -c 1 -w 3 10.55.10.11 2>&1 | grep -m 1 -o 'ttl=[0-9]*' || echo "no reply"
    expect: ttl=63
  - name: z1 still reaches its gateway
    run: |
      sudo ip netns exec z1 ping -c 1 -w 3 10.55.10.1 > /dev/null 2>&1 && echo "10.55.10.1 answers" || echo "10.55.10.1 does not answer"
    expect: 10.55.10.1 answers
solution: |
  sudo bridge -n sz vlan add dev eth9 vid 20
```
