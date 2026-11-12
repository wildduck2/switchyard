---
id: bridges
title: "Bridges"
summary: "Build a software switch with `ip link add type bridge`, plug namespaces into it, and watch it learn where each address is with `bridge fdb`; age entries out, pin an address to a port, turn learning and flooding off per port, read the same bridge with the older `brctl`, and let the spanning tree protocol block a loop."
minutes: 45
objectives:
  - Make a bridge, attach ports to it and detach them with `ip link set master` and `nomaster`, and say which address the bridge takes
  - Read the forwarding table with `bridge fdb show`, and tell learned, local and static entries apart
  - Explain how a bridge learns, forwards and floods, and change its ageing time
  - Pin an address to a port with a static or sticky entry, and turn learning, flooding and port isolation on and off with `bridge link set`
  - Read a bridge with `brctl show`, `showmacs` and `showstp`
  - Turn on STP, watch its port states, and say why a loop without it brings a network down
sources:
  - title: "Linux kernel: Ethernet Bridging"
    url: https://docs.kernel.org/networking/bridge.html
  - title: "bridge(8)"
    url: https://man7.org/linux/man-pages/man8/bridge.8.html
  - title: "ip-link(8)"
    url: https://man7.org/linux/man-pages/man8/ip-link.8.html
  - title: "brctl(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/brctl.8.html
resources:
  - title: "IEEE 802.1D: MAC Bridges"
    url: https://standards.ieee.org/ieee/802.1D/3387/
    kind: reference
    note: "The standard for learning bridges and the spanning tree protocol."
  - title: "libvirt: Virtual Networking"
    url: https://wiki.libvirt.org/VirtualNetworking.html
    kind: article
    note: "How virtual machines are plugged into a Linux bridge, virbr0, on a desktop or a server."
---

## A switch in software

A **bridge** joins several Ethernet links into one network, the way a switch does. Each link plugged into it is a **port**. The bridge reads the source address of every frame that comes in and remembers the port it came from; when a frame is for an address it knows, it sends it out of that port alone, and when it does not know the address, or the frame is a broadcast, it **floods** it out of every other port. Linux has bridges in the kernel: they are how virtual machines join a network (`virbr0` under libvirt), and how containers do (`docker0` under Docker, `lxdbr0` under LXD).

Build one with three hosts on it. Each host is a namespace; a veth pair is its cable, with `eth0` in the host and the other end, `eth1` to `eth3`, in the namespace `sw`, where the bridge will be. Every lab in this module turns IPv6 off in its namespaces first: IPv6 sends packets on its own the moment a link comes up, and only the packets you send yourself should move. The cables get fixed addresses, so the tables below read the same on every machine:

```console runnable
$ for n in h1 h2 h3 sw; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done

$ sudo ip -n h1 link add eth0 address 02:00:00:00:00:11 type veth peer name eth1 address 02:00:00:00:01:01 netns sw

$ sudo ip -n h2 link add eth0 address 02:00:00:00:00:12 type veth peer name eth2 address 02:00:00:00:01:02 netns sw

$ sudo ip -n h3 link add eth0 address 02:00:00:00:00:13 type veth peer name eth3 address 02:00:00:00:01:03 netns sw

$ for i in 1 2 3; do sudo ip -n h$i addr add 10.40.0.1$i/24 dev eth0; sudo ip -n h$i link set eth0 up; done
```

```figure bridge-learning
```

Make the bridge, and plug the three ports into it. `master br0` makes a link a port of `br0`; a port needs to be up, and so does the bridge:

```console runnable
$ sudo ip -n sw link add br0 type bridge

$ for i in 1 2 3; do sudo ip -n sw link set eth$i master br0; sudo ip -n sw link set eth$i up; done

$ sudo ip -n sw link set br0 up

$ sudo ip -n sw link show master br0
11: eth1@if11: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue master br0 state UP mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:01:01 brd ff:ff:ff:ff:ff:ff link-netns h1
12: eth2@if11: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue master br0 state UP mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:01:02 brd ff:ff:ff:ff:ff:ff link-netns h2
13: eth3@if11: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue master br0 state UP mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:01:03 brd ff:ff:ff:ff:ff:ff link-netns h3

$ sudo ip -n sw -br link show br0
br0              UP             02:00:00:00:01:01 <BROADCAST,MULTICAST,UP,LOWER_UP>
```

`master br0` on each port is how `ip link` says it belongs to the bridge. The ports have no addresses: a port is a cable into the switch, not a host. `br0` itself is also an interface of `sw`, and its MAC address is the lowest of its ports', `02:00:00:00:01:01`, unless you give it one; a new bridge with no ports has a random one, and it changes as ports come and go, which is why a bridge that a machine talks through is often given a fixed address.

`bridge link` lists the ports, each with the state the bridge keeps for it:

```console runnable
$ sudo bridge -n sw link
11: eth1: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br0 state forwarding priority 32 cost 2
12: eth2@eth1: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br0 state forwarding priority 32 cost 2
13: eth3@eth1: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br0 state forwarding priority 32 cost 2
```

`forwarding` is the state of a port that passes frames; the spanning tree protocol, further down, has others. `priority` and `cost` are its settings for that protocol. `eth2@eth1` is a slip of `bridge`'s: it reads the index of `eth2`'s peer, 11, which counts in `h2`, and names the interface with index 11 here, `eth1`. The peer is `h2`'s `eth0`, as `ip link`'s `@if11` and `link-netns h2` said.

## The forwarding table

The bridge's table of which address is behind which port is its **forwarding database**, the FDB. `bridge fdb show br br0` prints it:

```console runnable
$ sudo bridge -n sw fdb show br br0
02:00:00:00:01:01 dev eth1 vlan 1 master br0 permanent
02:00:00:00:01:01 dev eth1 master br0 permanent
33:33:00:00:00:01 dev eth1 self permanent
01:00:5e:00:00:01 dev eth1 self permanent
02:00:00:00:01:02 dev eth2 vlan 1 master br0 permanent
02:00:00:00:01:02 dev eth2 master br0 permanent
33:33:00:00:00:01 dev eth2 self permanent
01:00:5e:00:00:01 dev eth2 self permanent
02:00:00:00:01:03 dev eth3 vlan 1 master br0 permanent
02:00:00:00:01:03 dev eth3 master br0 permanent
33:33:00:00:00:01 dev eth3 self permanent
01:00:5e:00:00:01 dev eth3 self permanent
33:33:00:00:00:01 dev br0 self permanent
01:00:5e:00:00:6a dev br0 self permanent
33:33:00:00:00:6a dev br0 self permanent
01:00:5e:00:00:01 dev br0 self permanent
```

Before any host has sent anything, every entry is `permanent`. Those with `master br0` are the bridge's own: the address of each port, kept so that a frame for the bridge itself is taken in and not forwarded. Those with `self` are the addresses each link listens on itself, here the multicast group every interface joins. Now let `h1` ping `h2`, and look again, leaving the permanent entries out:

```console runnable
$ sudo ip netns exec h1 ping -c 1 10.40.0.12
PING 10.40.0.12 (10.40.0.12) 56(84) bytes of data.
64 bytes from 10.40.0.12: icmp_seq=1 ttl=64 time=0.126 ms

--- 10.40.0.12 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.126/0.126/0.126/0.000 ms

$ sudo bridge -n sw fdb show br br0 | grep -v permanent
02:00:00:00:00:11 dev eth1 master br0
02:00:00:00:00:12 dev eth2 master br0
```

Two frames taught the bridge two addresses. `h1`'s ARP request, a broadcast, came in on `eth1`: the bridge learned `02:00:00:00:00:11` there and flooded the request to `eth2` and `eth3`. `h2`'s reply came in on `eth2`, addressed to `02:00:00:00:00:11`, which the bridge now knew: it learned `02:00:00:00:00:12` on `eth2` and sent the reply out of `eth1` alone. `h3` heard the request and nothing after it. A learned entry has no flag; `dynamic` asks for these alone, and `-s` adds how many seconds ago each was last used and last updated:

```console runnable
$ sudo bridge -n sw -s fdb show br br0 dynamic
02:00:00:00:00:11 dev eth1 used 0/0 master br0
02:00:00:00:00:12 dev eth2 used 0/0 master br0
```

## Forgetting

A learned entry lasts as long as its address keeps sending. The bridge forgets an address it has not heard for its **ageing time**, 300 seconds unless it is set, so that a host moved to another port is found again. `ip -d link show` prints the bridge's settings; `ageing_time` is counted in hundredths of a second:

```console runnable
$ sudo ip -n sw -d link show br0 | grep -o 'ageing_time [0-9]*'
ageing_time 30000
```

Set it to ten seconds, and wait. Not just ten: about five seconds after a ping, `h2` checks that `h1` is still there with an ARP request of its own, sent to `h1`'s address alone, and `h1` answers, which the bridge hears from both. Sixteen seconds is enough, and the table has forgotten both hosts:

```console runnable
$ sudo ip -n sw link set br0 type bridge ageing_time 1000

$ sleep 16; sudo bridge -n sw fdb show br br0 dynamic

$ sudo ip -n sw link set br0 type bridge ageing_time 30000
```

Nothing was lost by it: the next frame for a forgotten address is flooded, and the answer teaches the bridge again. `bridge fdb flush dev br0 dynamic` forgets every learned entry at once, and `brport` limits it to one port. Without `dynamic` it also removes the static entries and the bridge's own permanent ones, and an address on the bridge stops answering:

```console runnable
$ sudo ip netns exec h1 ping -c 1 10.40.0.13 > /dev/null; sudo bridge -n sw fdb show br br0 dynamic
02:00:00:00:00:11 dev eth1 master br0
02:00:00:00:00:13 dev eth3 master br0

$ sudo bridge -n sw fdb flush dev br0 brport eth3 dynamic; sudo bridge -n sw fdb show br br0 dynamic
02:00:00:00:00:11 dev eth1 master br0
```

## Pinning an address

A learned entry follows the address: when a frame from `02:00:00:00:00:13` arrives on another port, the bridge moves the entry there. That is how a laptop moved to another socket keeps working, and how a machine that sends with someone else's address steals their traffic. A **static** entry is one you add yourself. Add one for `h3` on `eth3`; `replace` adds it, or changes an entry the bridge has already learned, where `add` would say `File exists`:

```console runnable
$ sudo bridge -n sw fdb replace 02:00:00:00:00:13 dev eth3 master static

$ sudo bridge -n sw fdb show br br0 | grep 02:00:00:00:00:13
02:00:00:00:00:13 dev eth3 vlan 1 master br0 static
02:00:00:00:00:13 dev eth3 master br0 static
```

Two lines for one entry: the bridge keeps a copy for `vlan 1` too, the VLAN every port is in by default, which it only uses once it filters by VLAN, in the VLANs lesson. A static entry is never forgotten. It is still moved, though. Let `h2` take `h3`'s address for one ping, and give its own back:

```console runnable
$ sudo ip -n h2 link set eth0 address 02:00:00:00:00:13; sudo ip netns exec h2 ping -c 1 -W 1 10.40.0.11 > /dev/null; sudo ip -n h2 link set eth0 address 02:00:00:00:00:12

$ sudo bridge -n sw fdb show br br0 | grep 02:00:00:00:00:13
02:00:00:00:00:13 dev eth2 master br0 static
02:00:00:00:00:13 dev eth3 vlan 1 master br0 static
```

The entry is on `eth2` now, and frames for `h3` go to `h2`; only the VLAN 1 copy, which the frame did not touch, is still on `eth3`. `sticky` is the flag that stops it: a sticky entry stays on its port whoever sends with its address. Pin it again, and try the same trick:

```console runnable
$ sudo bridge -n sw fdb replace 02:00:00:00:00:13 dev eth3 master static sticky

$ sudo ip -n h2 link set eth0 address 02:00:00:00:00:13; sudo ip netns exec h2 ping -c 1 -W 1 10.40.0.11 > /dev/null; sudo ip -n h2 link set eth0 address 02:00:00:00:00:12

$ sudo bridge -n sw fdb show br br0 | grep 02:00:00:00:00:13
02:00:00:00:00:13 dev eth3 vlan 1 sticky master br0 static
02:00:00:00:00:13 dev eth3 sticky master br0 static

$ sudo bridge -n sw fdb del 02:00:00:00:00:13 dev eth3 master
```

## Learning, flooding and isolation

Each port has switches of its own, which `bridge link set` changes and `bridge -d link show` prints. `learning off` stops the bridge learning from the frames that port receives; `flood off` stops it flooding frames for unknown addresses out of that port. Together with static entries they make a port that only carries the addresses you name:

```console runnable
$ sudo bridge -n sw link set dev eth2 learning off; sudo bridge -n sw fdb flush dev br0 dynamic

$ sudo ip netns exec h2 ping -c 1 -W 1 10.40.0.11 | grep received
1 packets transmitted, 1 received, 0% packet loss, time 0ms

$ sudo bridge -n sw fdb show br br0 dynamic
02:00:00:00:00:11 dev eth1 master br0

$ sudo bridge -n sw -d link show dev eth2
12: eth2@eth1: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br0 state forwarding priority 32 cost 2
    hairpin off guard off root_block off fastleave off learning off flood on mcast_flood on bcast_flood on mcast_router 1 mcast_to_unicast off neigh_suppress off neigh_vlan_suppress off vlan_tunnel off isolated off locked off mab off mcast_n_groups 0 mcast_max_groups 0

$ sudo bridge -n sw link set dev eth2 learning on
```

The ping still worked, and `h2`'s address is not in the table: every frame for it is flooded, out of every port. The detailed listing shows every switch of the port: `learning off` among them, `flood on`, and `hairpin off`, which, turned on, lets a frame go back out of the port it came in on, the one thing a bridge never does otherwise. `isolated on` makes ports that cannot talk to each other, only to ports that are not isolated, the way a hotel's network keeps rooms apart while each reaches the way out:

```console runnable
$ sudo bridge -n sw link set dev eth1 isolated on; sudo bridge -n sw link set dev eth2 isolated on

$ sudo ip netns exec h1 ping -c 1 -W 1 10.40.0.12 | grep received
1 packets transmitted, 0 received, 100% packet loss, time 0ms

$ sudo ip netns exec h1 ping -c 1 -W 1 10.40.0.13 | grep received
1 packets transmitted, 1 received, 0% packet loss, time 0ms

$ sudo bridge -n sw link set dev eth1 isolated off; sudo bridge -n sw link set dev eth2 isolated off
```

## brctl

Before `ip` and `bridge` knew about bridges, `brctl`, from the `bridge-utils` package, made them; it is still installed on many machines and in many guides. It reads the same bridges:

```console runnable
$ sudo ip netns exec sw brctl show
bridge name	bridge id		STP enabled	interfaces
br0		8000.020000000101	no		eth1
							eth2
							eth3

$ sudo ip netns exec h1 ping -c 1 10.40.0.12 > /dev/null; sudo ip netns exec sw brctl showmacs br0
port no	mac addr		is local?	ageing timer
  1	02:00:00:00:00:11	no		   0.01
  2	02:00:00:00:00:12	no		   0.01
  3	02:00:00:00:00:13	no		   0.69
  1	02:00:00:00:01:01	yes		   0.00
  1	02:00:00:00:01:01	yes		   0.00
  2	02:00:00:00:01:02	yes		   0.00
  2	02:00:00:00:01:02	yes		   0.00
  3	02:00:00:00:01:03	yes		   0.00
  3	02:00:00:00:01:03	yes		   0.00
```

`bridge id` is the bridge's priority, `8000` in hexadecimal, 32768, and its MAC address. `showmacs` numbers the ports, prints `is local?` for the bridge's own addresses, each twice, once for VLAN 1, and the `ageing timer`, seconds since the address was last heard. Its commands map to the new ones: `brctl addbr br0` is `ip link add br0 type bridge`, `brctl addif br0 eth1` is `ip link set eth1 master br0`, `brctl delif` is `nomaster`, `brctl setageing br0 30` is `ageing_time 3000`, and `brctl stp br0 on` is `stp_state 1`.

## Loops and the spanning tree

Two switches joined by two cables make a loop. A broadcast goes out of one cable and comes back over the other, is flooded again, and goes round forever, multiplying at every switch: a **broadcast storm**, which fills every link and takes every CPU on the network with it, in a second. The **spanning tree protocol**, STP, stops it: the switches send each other messages, BPDUs, elect the one with the lowest bridge ID as the **root**, and put every port that would close a loop in the `blocking` state, which passes no frames. If a cable breaks, a blocked port takes over.

A Linux bridge does not run STP unless it is told to, and a loop between two Linux bridges with STP off is a storm. Build a second bridge, `sw2`, with STP on from the moment it is made, and give `sw` STP too, with a lower priority so that it is the root. `forward_delay 400` shortens the wait in each state to 4 seconds, from 15:

```console runnable
$ sudo ip netns add sw2; sudo ip netns exec sw2 sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1

$ sudo ip -n sw2 link add br0 type bridge stp_state 1 forward_delay 400 priority 32768

$ sudo ip -n sw link set br0 type bridge stp_state 1 forward_delay 400 priority 4096

$ sudo ip -n sw2 link set br0 up
```

Now join them by two cables, and look at `sw2`'s ports at once:

```console runnable
$ sudo ip -n sw link add up1 address 02:00:00:00:01:11 type veth peer name up1 address 02:00:00:00:02:11 netns sw2

$ sudo ip -n sw link add up2 address 02:00:00:00:01:12 type veth peer name up2 address 02:00:00:00:02:12 netns sw2

$ for p in up1 up2; do sudo ip -n sw link set $p master br0 up; sudo ip -n sw2 link set $p master br0 up; done

$ sudo bridge -n sw2 link
12: up1@if15: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br0 state listening priority 32 cost 2
13: up2@if16: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br0 state listening priority 32 cost 2
```

A port that joins a bridge with STP on starts in `listening`: it sends and hears BPDUs and forwards nothing. After the forward delay it goes to `learning`, where it fills the forwarding table, and after another to `forwarding`. Wait out both, and read the ports again:

```console runnable
$ sleep 9; sudo bridge -n sw2 link
12: up1@if15: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br0 state forwarding priority 32 cost 2
13: up2@if16: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br0 state blocking priority 32 cost 2

$ sudo ip netns exec sw2 brctl showstp br0 | head -n 12
br0
 bridge id		8000.020000000211
 designated root	1000.020000000101
 root port		   1			path cost		   2
 max age		  20.00			bridge max age		  20.00
 hello time		   2.00			bridge hello time	   2.00
 forward delay		   4.00			bridge forward delay	   4.00
 ageing time		 300.00
 hello timer		   0.00			tcn timer		   0.00
 topology change timer	   0.00			gc timer		 289.90
 flags
```

`sw2`'s `up1` forwards, its way to the root; `up2` is `blocking`, and the loop is open. `showstp` prints what the bridges agreed. `sw2`'s own `bridge id` is its priority, `8000`, and its lowest port address; the `designated root` is `sw`'s, priority `1000` hexadecimal, 4096, which is why `sw` won; the `root port`, port 1, `up1`, is `sw2`'s way to it, at a `path cost` of 2. `ageing time 8.00` and the flag `TOPOLOGY_CHANGE` go together: while the network is changing, a bridge forgets addresses after the forward delay, not 300 seconds, so that frames find their new paths at once. Take `up1` down, and after the delays `up2` carries the traffic:

```console runnable
$ sudo ip -n sw2 link set up1 down; sleep 9; sudo bridge -n sw2 link
12: up1@if15: <BROADCAST,MULTICAST> mtu 1500 master br0 state disabled priority 32 cost 2
13: up2@if16: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br0 state forwarding priority 32 cost 2
```

A port whose link is down is `disabled`. Libvirt's and Docker's bridges leave STP off: each connects one machine's guests, with no second way out, and STP's wait before a port forwards would only slow every guest that starts.

## Cleaning up

```console runnable
$ for n in h1 h2 h3 sw sw2; do sudo ip netns delete $n; done
```

## Mistakes

- **A port that is down, or a bridge that is down.** The ports and `br0` each need `up`; `ip link show master br0` lists the ports with their state.
- **An address on a port.** An address on `eth1` once it is a port is not reached through the bridge. The bridge's own address goes on `br0`.
- **Two bridges joined twice with STP off.** A broadcast storm in a second. Turn STP on in both before the second cable is up.
- **`bridge fdb add` on a learned address.** `File exists`: use `replace`.
- **A static entry as security.** Learning still moves it. `sticky` keeps it.
- **`bridge fdb flush dev br0` without `dynamic`.** It takes the bridge's own permanent entries with the learned ones, and the bridge's address stops answering until the bridge is made again.
- **Reading `ageing_time` as seconds.** `ip -d link` counts hundredths: `30000` is 300 seconds. `brctl setageing` takes seconds.

## Check yourself

```quiz
id: br-flood
question: "A bridge gets a frame for an address that is in none of its forwarding entries. What does it do?"
options:
  - "Drops it"
  - "Sends it back out of the port it came in on"
  - text: "Sends it out of every port but the one it came in on"
    correct: true
  - "Holds it until the address sends a frame"
explain: "An unknown destination is flooded, like a broadcast. The answer, if one comes, teaches the bridge where the address is. Dropping would make every first frame to a quiet host fail."
```

```quiz
id: br-learn
question: "How does a bridge learn which port an address is behind?"
options:
  - "It sends an ARP request out of every port"
  - text: "From the source address of each frame that comes in, and the port it came in on"
    correct: true
  - "From the destination address of each frame it forwards"
  - "From the static entries an administrator adds"
explain: "Every frame's source address is where a host is. ARP is between hosts and maps IP addresses to MAC addresses; a bridge does not send it."
```

```quiz
id: br-ageing
question: "`ip -d link show br0` prints `ageing_time 30000`. How long does the bridge keep an address it has not heard?"
options:
  - "30000 seconds"
  - "30 seconds"
  - text: "300 seconds"
    correct: true
  - "Forever, until it is flushed"
explain: "`ip` counts the ageing time in hundredths of a second, and so does the file `/sys/class/net/br0/bridge/ageing_time`. Only `brctl setageing` takes seconds."
```

```quiz
id: br-mac
question: "A bridge with ports `02:00:00:00:01:01`, `02:00:00:00:01:02` and `02:00:00:00:01:03`, and no address set for itself. What is its MAC address?"
options:
  - text: "`02:00:00:00:01:01`, the lowest of its ports'"
    correct: true
  - "A random address made when it was created"
  - "`02:00:00:00:01:03`, the port that joined last"
  - "`00:00:00:00:00:00`: a bridge has no address of its own"
explain: "A bridge takes the lowest MAC address among its ports unless one is set. It has a random one only while it has no ports."
```

```quiz
id: br-static-sticky
question: "An entry was added with `bridge fdb replace MAC dev eth3 master static`. A frame from that MAC arrives on `eth2`. What happens to the entry?"
options:
  - "Nothing: a static entry never changes"
  - "It is deleted, and relearned on the next frame"
  - "The bridge drops the frame"
  - text: "It moves to `eth2`; only a `sticky` entry stays on its port"
    correct: true
explain: "Static means it does not age out. Learning still moves it; `sticky` is what keeps an entry on its port whoever sends with the address."
```

```quiz
id: br-stp-block
question: "Two bridges with STP on are joined by two cables. What does STP do with them?"
options:
  - "Shares the traffic between both cables"
  - text: "Leaves one cable forwarding and puts the other's port on the far bridge into `blocking`"
    correct: true
  - "Takes both cables down until one is removed"
  - "Nothing: STP only acts when a cable breaks"
explain: "STP opens every loop by blocking a port, and unblocks it when the path through the other cable breaks. Sharing the traffic over both is what a bond does."
```

```quiz
id: br-stp-root
question: "Which bridge does STP elect as root?"
options:
  - "The one with the most ports"
  - "The first one started"
  - "The one with the lowest port cost"
  - text: "The one with the lowest bridge ID: priority first, then MAC address"
    correct: true
explain: "The bridge ID is the priority followed by the MAC address, and the lowest wins. Setting `priority` lower is how an administrator chooses the root."
```

```command
id: br-addport-cmd
question: "Make `eth4` a port of the bridge `br0` with `ip`."
accept:
  - "ip link set eth4 master br0"
pattern: '^(sudo )?ip link set (dev )?eth4 master br0( up)?$'
explain: "`master` attaches a link to a bridge or a bond; `nomaster` detaches it. `brctl addif br0 eth4` is the older way."
```

```command
id: br-fdb-cmd
question: "Print the learned entries of `br0`'s forwarding table, and no others."
accept:
  - "bridge fdb show br br0 dynamic"
pattern: '^(sudo )?bridge (-s )?fdb (show|list|sh|ls) br br0 dynamic$'
explain: "`dynamic` keeps the learned entries; without it the permanent and static ones are listed too."
```

## Practice

```task
id: br-build
title: Plug them in
goal: |
  The hosts `ba` (`10.41.0.11`), `bb` (`10.41.0.12`) and `bc` (`10.41.0.13`) each have a cable into the namespace `bs`, where it is `eth1`, `eth2` or `eth3`. Nothing joins the cables. Build a bridge named `br0` in `bs`, so that all three hosts reach each other.
setup: |
  for n in ba bb bc bs; do sudo ip netns delete $n 2>/dev/null; done
  for n in ba bb bc bs; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  i=1; for h in ba bb bc; do sudo ip -n $h link add eth0 type veth peer name eth$i netns bs; sudo ip -n $h addr add 10.41.0.1$i/24 dev eth0; sudo ip -n $h link set eth0 up; i=$((i+1)); done
hints:
  - '`sudo ip -n bs link add br0 type bridge` makes it.'
  - 'Each cable becomes a port with `sudo ip -n bs link set eth1 master br0`, and every port and the bridge need to be up.'
  - '`for i in 1 2 3; do sudo ip -n bs link set eth$i master br0 up; done; sudo ip -n bs link set br0 up`.'
checks:
  - name: ba reaches bb and bc
    run: |
      for a in 10.41.0.12 10.41.0.13; do sudo ip netns exec ba ping -c 1 -w 3 $a > /dev/null 2>&1 && echo "$a answers" || echo "$a does not answer"; done
    expect: |
      10.41.0.12 answers
      10.41.0.13 answers
  - name: bb reaches bc
    run: |
      sudo ip netns exec bb ping -c 1 -w 3 10.41.0.13 > /dev/null 2>&1 && echo "10.41.0.13 answers" || echo "10.41.0.13 does not answer"
    expect: 10.41.0.13 answers
  - name: the three cables are ports of br0
    run: |
      sudo ip -n bs -o link show master br0 2>/dev/null | awk -F': ' '{print $2}' | cut -d@ -f1 | sort | tr '\n' ' '; echo
    expect: "eth1 eth2 eth3 "
solution: |
  sudo ip -n bs link add br0 type bridge
  for i in 1 2 3; do sudo ip -n bs link set eth$i master br0 up; done
  sudo ip -n bs link set br0 up
```

```task
id: br-sticky
title: Not your address
goal: |
  On the bridge `br0` in `ps`, the server `pv` (`10.42.0.13`, `02:00:00:00:00:43`) is on the port `eth3`. Another host, `px`, on `eth2`, sometimes sends with the server's MAC address, and the bridge then sends the server's traffic to `px`. Pin the server's address to `eth3` so that no other port can take it, while every port still learns the addresses of its own hosts.
setup: |
  for n in pa px pv ps; do sudo ip netns delete $n 2>/dev/null; done
  for n in pa px pv ps; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n pa link add eth0 address 02:00:00:00:00:41 type veth peer name eth1 netns ps
  sudo ip -n px link add eth0 address 02:00:00:00:00:42 type veth peer name eth2 netns ps
  sudo ip -n pv link add eth0 address 02:00:00:00:00:43 type veth peer name eth3 netns ps
  i=1; for h in pa px pv; do sudo ip -n $h addr add 10.42.0.1$i/24 dev eth0; sudo ip -n $h link set eth0 up; i=$((i+1)); done
  sudo ip -n ps link add br0 type bridge
  for i in 1 2 3; do sudo ip -n ps link set eth$i master br0 up; done
  sudo ip -n ps link set br0 up
hints:
  - 'A learned entry moves to whichever port last sent with the address; so does a `static` one.'
  - '`sticky` keeps an entry on its port. Add it with `bridge fdb replace`, which also changes an entry already learned.'
  - '`sudo bridge -n ps fdb replace 02:00:00:00:00:43 dev eth3 master static sticky`.'
checks:
  - name: the server's address stays on eth3 when px sends with it
    run: |
      sudo ip -n px link set eth0 address 02:00:00:00:00:43
      sudo ip netns exec px ping -c 1 -W 1 10.42.0.11 > /dev/null 2>&1
      sudo ip -n px link set eth0 address 02:00:00:00:00:42
      sudo bridge -n ps fdb show br br0 | grep -v vlan | awk '$1 == "02:00:00:00:00:43" {print "on", $3}'
    expect: on eth3
  - name: pa reaches the server
    run: |
      sudo ip netns exec pa ping -c 1 -w 3 10.42.0.13 > /dev/null 2>&1 && echo "10.42.0.13 answers" || echo "10.42.0.13 does not answer"
    expect: 10.42.0.13 answers
  - name: eth2 still learns px's own address
    run: |
      sudo bridge -n ps fdb del 02:00:00:00:00:42 dev eth2 master 2>/dev/null
      sudo ip netns exec px ping -c 1 -w 3 10.42.0.11 > /dev/null 2>&1
      sudo bridge -n ps fdb show br br0 dynamic | grep -v vlan | awk '$1 == "02:00:00:00:00:42" {print "learned on", $3}'
    expect: learned on eth2
solution: |
  sudo bridge -n ps fdb replace 02:00:00:00:00:43 dev eth3 master static sticky
```

```task
id: br-forget
title: Forget sooner
goal: |
  The bridge `br0` in `as` connects machines that are moved between ports all day, and it keeps sending their traffic to the old port for minutes. Make it forget an address it has not heard for 30 seconds.
setup: |
  sudo ip netns delete as 2>/dev/null
  sudo ip netns add as
  sudo ip -n as link add br0 type bridge
  sudo ip -n as link set br0 up
hints:
  - 'How long a bridge keeps an address it has not heard is its ageing time.'
  - '`ip -d link show br0` prints `ageing_time` in hundredths of a second.'
  - '`sudo ip -n as link set br0 type bridge ageing_time 3000`, or `sudo ip netns exec as brctl setageing br0 30`.'
checks:
  - name: the ageing time is 30 seconds
    run: |
      sudo ip -n as -d link show br0 | grep -o 'ageing_time [0-9]*' || echo "no bridge br0"
    expect: ageing_time 3000
solution: |
  sudo ip -n as link set br0 type bridge ageing_time 3000
```
