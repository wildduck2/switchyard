---
id: macvlan-and-ipvlan
title: "macvlan and ipvlan"
summary: "Put containers straight on the network the host is on, without a bridge: make macvlan interfaces with their own MAC addresses, see why the host cannot reach them and give it a shim, then meet a switch port that takes one address only and make ipvlan interfaces, which share the host's, in L2 and L3 mode."
minutes: 35
objectives:
  - Make macvlan interfaces on a link, move them into namespaces, and read their mode with `ip -d link`
  - Say why a host cannot reach its own macvlan interfaces, and reach them through a shim macvlan and a host route
  - Tell `bridge`, `private`, `vepa` and `passthru` mode apart
  - Make ipvlan interfaces in L2 and L3 mode, and say what each needs from the network
  - Choose between a bridge, macvlan and ipvlan for a network that allows one MAC address per port
sources:
  - title: "ip-link(8)"
    url: https://man7.org/linux/man-pages/man8/ip-link.8.html
  - title: "Linux kernel: IPVLAN Driver HOWTO"
    url: https://docs.kernel.org/networking/ipvlan.html
  - title: "bridge(8)"
    url: https://man7.org/linux/man-pages/man8/bridge.8.html
resources:
  - title: "Docker: Macvlan network driver"
    url: https://docs.docker.com/engine/network/drivers/macvlan/
    kind: article
    note: "The same interfaces made by Docker for containers, with `-o parent=eth0`."
  - title: "Docker: IPvlan network driver"
    url: https://docs.docker.com/engine/network/drivers/ipvlan/
    kind: article
    note: "Docker's ipvlan networks, in L2 and L3 mode, and when to choose them."
---

## A container on the LAN

The bridge lessons gave each container an address on a private network behind the host. Sometimes a container should be a machine on the LAN itself, with an address from the LAN's network that every other machine reaches directly: a DHCP server, a service an old device must find by broadcast, a network appliance. One way is a bridge with the host's card in it. A lighter way is a **macvlan** interface: a child of the card that has a MAC address of its own. The card then answers to several addresses, and the kernel hands each frame to the child it is for.

The lab has a LAN, the bridge `br0` in `lan`, with two machines on it, `pc` at `10.80.0.50` and `host` at `10.80.0.10`, and two empty namespaces, `m1` and `m2`, for containers:

```console runnable
$ for n in lan host pc m1 m2; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done

$ sudo ip -n lan link add br0 type bridge; sudo ip -n lan link set br0 up

$ sudo ip -n pc link add eth0 address 02:00:00:00:00:50 type veth peer name p-pc netns lan

$ sudo ip -n host link add eth0 address 02:00:00:00:00:10 type veth peer name p-host netns lan

$ for p in p-pc p-host; do sudo ip -n lan link set $p master br0 up; done

$ sudo ip -n pc addr add 10.80.0.50/24 dev eth0; sudo ip -n pc link set eth0 up

$ sudo ip -n host addr add 10.80.0.10/24 dev eth0; sudo ip -n host link set eth0 up
```

## macvlan

Make a macvlan on `host`'s `eth0`, with a fixed MAC address so the output stays the same, and move it into `m1`:

```console runnable
$ sudo ip -n host link add mv1 link eth0 address 02:00:00:00:00:21 type macvlan mode bridge

$ sudo ip -n host link show mv1
12: mv1@eth0: <BROADCAST,MULTICAST> mtu 1500 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:00:21 brd ff:ff:ff:ff:ff:ff

$ sudo ip -n host link set mv1 netns m1; sudo ip -n m1 link show mv1
12: mv1@if11: <BROADCAST,MULTICAST> mtu 1500 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:00:21 brd ff:ff:ff:ff:ff:ff link-netns host
```

`link eth0` is the **parent**, and `mv1@eth0` says so; in `m1` it becomes `mv1@if11` with `link-netns host`, the parent's index in the namespace it is in, as with a veth pair. Without `address`, the kernel picks a random one. Make a second for `m2`, give both an address on the LAN, and `m1` reaches `pc`:

```console runnable
$ sudo ip -n host link add mv2 link eth0 address 02:00:00:00:00:22 type macvlan mode bridge; sudo ip -n host link set mv2 netns m2

$ sudo ip -n m1 addr add 10.80.0.21/24 dev mv1; sudo ip -n m1 link set mv1 up

$ sudo ip -n m2 addr add 10.80.0.22/24 dev mv2; sudo ip -n m2 link set mv2 up

$ sudo ip netns exec m1 ping -c 1 10.80.0.50 | grep received
1 packets transmitted, 1 received, 0% packet loss, time 0ms

$ sudo ip -n pc neigh show 10.80.0.21 | cut -d ' ' -f 1-5
10.80.0.21 dev eth0 lladdr 02:00:00:00:00:21

$ sudo bridge -n lan fdb show br br0 dynamic
02:00:00:00:00:50 dev p-pc master br0
02:00:00:00:00:21 dev p-host master br0
```

To `pc`, `10.80.0.21` is a machine with its own MAC address, `02:00:00:00:00:21`, and the switch has learned it on `p-host`, the port `host`'s cable is in: one port, several machines behind it. The two containers reach each other too, inside the host, without their frames going out at all. The host itself is another matter:

```console runnable
$ sudo ip netns exec m1 ping -c 1 10.80.0.22 | grep received
1 packets transmitted, 1 received, 0% packet loss, time 0ms

$ sudo ip netns exec m1 ping -c 1 -W 1 10.80.0.10 | grep received
1 packets transmitted, 0 received, 100% packet loss, time 0ms

$ sudo ip -n m1 -d link show mv1 | grep -o 'macvlan mode [a-z]*'
macvlan mode bridge
```

## Modes, and the host that cannot reach its children

A macvlan child sends its frames out of the parent, or to a sibling, and never up into the parent's own stack: frames from a child to the host's address are put on the wire, and a switch does not send a frame back out of the port it came in by. So the host and its macvlans cannot talk, whatever the mode. The **mode** decides what the siblings may do:

| Mode | Children reach each other | Used for |
|------|---------------------------|----------|
| `bridge` | directly, inside the host | most containers; the default for Docker |
| `private` | never | children that must not see each other |
| `vepa` | only through the switch, which must send the frame back, "hairpin" | switches that inspect all traffic |
| `passthru` | one child only, which takes over the parent | a VM that must own the card |

`ip link add` without `mode` makes `vepa`. A child's mode changes live:

```console runnable
$ sudo ip -n m2 link set mv2 type macvlan mode private; sudo ip netns exec m1 ping -c 1 -W 1 10.80.0.22 | grep received
1 packets transmitted, 0 received, 100% packet loss, time 0ms

$ sudo ip -n m2 link set mv2 type macvlan mode bridge
```

To let the host reach its containers, give the host a macvlan of its own, a **shim**, and send the containers' addresses through it. The shim is a sibling of theirs, so `bridge` mode connects them. Its address is a `/32`, so that it takes no route for the whole LAN away from `eth0`:

```console runnable
$ sudo ip -n host link add mv0 link eth0 address 02:00:00:00:00:20 type macvlan mode bridge; sudo ip -n host link set mv0 up

$ sudo ip -n host addr add 10.80.0.20/32 dev mv0; sudo ip -n host route add 10.80.0.21/32 dev mv0

$ sudo ip netns exec host ping -c 1 10.80.0.21 | grep received
1 packets transmitted, 1 received, 0% packet loss, time 0ms

$ sudo ip -n host route
10.80.0.0/24 dev eth0 proto kernel scope link src 10.80.0.10
10.80.0.21 dev mv0 scope link
```

The host route for `10.80.0.21` wins over the LAN's `/24`, being longer, and the ping goes out of `mv0` from `10.80.0.20`. Docker makes the same interfaces with `docker network create -d macvlan --subnet 10.80.0.0/24 --gateway 10.80.0.1 -o parent=eth0 lan`, in `bridge` mode, and its containers cannot reach their host either.

## A port that takes one address

Many networks let one MAC address in through each port, and drop frames from any other. A switch port with **port security** does, to stop a cable from carrying more machines than it should; so do most clouds, whose virtual network knows the one MAC address it gave each VM, and Wi-Fi access points, which take frames only from the stations they know. A macvlan child's frames come from an address the network has never heard of. A Linux bridge does the same with a **locked** port: it takes frames only from addresses in its table for that port. Pin `host`'s address on `p-host`, lock the port, forget what it learned there, and try again:

```console runnable
$ sudo bridge -n lan fdb add 02:00:00:00:00:10 dev p-host master static

$ sudo bridge -n lan link set dev p-host locked on learning off; sudo bridge -n lan fdb flush dev br0 brport p-host dynamic

$ sudo ip netns exec host ping -c 1 10.80.0.50 | grep received
1 packets transmitted, 1 received, 0% packet loss, time 0ms

$ sudo ip netns exec m1 ping -c 1 -W 1 10.80.0.50 | grep received
1 packets transmitted, 0 received, 100% packet loss, time 0ms
```

The host still gets through; its container does not. A locked port is made for 802.1X, where a machine first proves who it is with link-local frames that pass the lock, and a program then adds its address to the table. `learning off` matters: a locked port that learns would learn addresses from those frames, and let them in.

## ipvlan

An **ipvlan** child is a macvlan's cousin with one difference: it has no MAC address of its own. Every child uses the parent's, and the kernel tells the children apart by their IP addresses. To the network, the host is one machine with several addresses, which a locked port accepts. A parent takes children of one kind only, so the macvlans go first:

```console runnable
$ sudo ip -n m1 link del mv1; sudo ip -n m2 link del mv2; sudo ip -n host link del mv0

$ sudo ip -n host link add iv1 link eth0 type ipvlan mode l2; sudo ip -n host link add iv2 link eth0 type ipvlan mode l2

$ sudo ip -n host -br link show type ipvlan
iv1@eth0         DOWN           02:00:00:00:00:10 <BROADCAST,MULTICAST>
iv2@eth0         DOWN           02:00:00:00:00:10 <BROADCAST,MULTICAST>

$ sudo ip -n host link add mvx link eth0 type macvlan
RTNETLINK answers: Device or resource busy
```

Both children have `02:00:00:00:00:10`, `eth0`'s address, and a macvlan on a parent that has ipvlans is refused as busy, as the other way round. Move them into the containers, with addresses on the LAN:

```console runnable
$ sudo ip -n host link set iv1 netns m1; sudo ip -n host link set iv2 netns m2

$ sudo ip -n m1 addr add 10.80.0.31/24 dev iv1; sudo ip -n m1 link set iv1 up

$ sudo ip -n m2 addr add 10.80.0.32/24 dev iv2; sudo ip -n m2 link set iv2 up

$ sudo ip netns exec m1 ping -c 1 10.80.0.50 | grep received; sudo ip netns exec m2 ping -c 1 10.80.0.50 | grep received
1 packets transmitted, 1 received, 0% packet loss, time 0ms
1 packets transmitted, 1 received, 0% packet loss, time 0ms

$ sudo ip -n pc neigh show 10.80.0.31 | cut -d ' ' -f 1-5; sudo ip -n pc neigh show 10.80.0.32 | cut -d ' ' -f 1-5
10.80.0.31 dev eth0 lladdr 02:00:00:00:00:10
10.80.0.32 dev eth0 lladdr 02:00:00:00:00:10
```

Through the locked port, and `pc` has both addresses at one MAC address, the host's. The children reach each other, and, as with macvlan, not their host:

```console runnable
$ sudo ip netns exec m1 ping -c 1 10.80.0.32 | grep received
1 packets transmitted, 1 received, 0% packet loss, time 0ms

$ sudo ip netns exec m1 ping -c 1 -W 1 10.80.0.10 | grep received
1 packets transmitted, 0 received, 100% packet loss, time 0ms

$ sudo ip -n m1 -d link show iv1 | grep -o 'ipvlan  *mode [a-z0-9]* [a-z]*'
ipvlan  mode l2 bridge

$ sudo ip -n m1 -br link show iv1
iv1@if11         UNKNOWN        02:00:00:00:00:10 <BROADCAST,MULTICAST,UP,LOWER_UP>
```

`mode l2` is the mode, and `bridge` the way children reach each other, as macvlan's modes do; `private` and `vepa` exist here too. The state is `UNKNOWN`, which for an ipvlan is normal: it reports no operational state of its own. Since every child shares one MAC address, a DHCP server that tells clients apart by their MAC address hands them all one lease; ipvlan children get their addresses from their configuration, or from a DHCP client that sends its own client ID.

## ipvlan L3

In **L3 mode**, the children do not take part in the LAN's ARP at all: they have the `NOARP` flag, and the parent routes their packets as if it were a router with the containers behind it. That stops broadcasts at the host, and lets a child's address be from any network, so long as the LAN knows to send it to the host:

```console runnable
$ sudo ip -n m1 link del iv1; sudo ip -n m2 link del iv2

$ sudo ip -n host link add iv1 link eth0 type ipvlan mode l3; sudo ip -n host link set iv1 netns m1

$ sudo ip -n m1 addr add 10.82.0.5/32 dev iv1; sudo ip -n m1 link set iv1 up; sudo ip -n m1 route add default dev iv1

$ sudo ip -n m1 -br link show iv1
iv1@if11         UNKNOWN        02:00:00:00:00:10 <BROADCAST,MULTICAST,NOARP,UP,LOWER_UP>

$ sudo ip netns exec m1 ping -c 1 -W 1 10.80.0.50 | grep received
1 packets transmitted, 0 received, 100% packet loss, time 0ms
```

The request reaches `pc`, which has no route back to `10.82.0.5`. Tell it, through the host's address:

```console runnable
$ sudo ip -n pc route add 10.82.0.5/32 via 10.80.0.10

$ sudo ip netns exec m1 ping -c 1 10.80.0.50 | grep received
1 packets transmitted, 1 received, 0% packet loss, time 0ms
```

On a real network that route goes on the LAN's router, as Docker's documentation for its ipvlan L3 networks asks, or is announced to it with BGP. `l3s` mode is the same, except that the children's traffic also passes netfilter's hooks, so connection tracking works for it.

## Cleaning up

```console runnable
$ for n in lan host pc m1 m2; do sudo ip netns delete $n; done
```

## Mistakes

- **Pinging a macvlan or ipvlan child from its own host.** It fails by design; add a shim on the host, or use a bridge.
- **macvlan behind a port that allows one MAC address.** Cloud VMs, Wi-Fi and secured switch ports drop the children's frames; use ipvlan.
- **A macvlan made without `mode`.** It is `vepa`, and its siblings reach each other only through a switch that sends frames back; `mode bridge` is almost always what is meant.
- **Mixing kinds on one parent.** A link carries macvlans or ipvlans, not both: the second kind is refused as busy.
- **ipvlan L3 without a route back.** The LAN's machines do not ARP for the children; something must route their addresses to the host.
- **Deleting a namespace and reusing the parent at once.** The kernel removes a deleted namespace's interfaces a moment later; until then, its children still hold the parent. Delete the children first.

## Check yourself

```quiz
id: mv-mac
question: "Two containers have a macvlan child and an ipvlan child of the host's `eth0`. Which MAC addresses does the LAN see for them?"
options:
  - "Both use `eth0`'s"
  - "Each has its own"
  - text: "The macvlan child has its own; the ipvlan child uses `eth0`'s"
    correct: true
  - "The ipvlan child has its own; the macvlan child uses `eth0`'s"
explain: "That is the whole difference between them. macvlan gives each child a MAC address, and the parent takes frames for all of them; ipvlan keeps one MAC address and tells the children apart by IP address."
```

```quiz
id: mv-host
question: "A container has a macvlan child of the host's `eth0`, in `bridge` mode. It reaches every machine on the LAN but not the host. Why?"
options:
  - "`bridge` mode isolates the parent; `private` would let it through"
  - "The host's firewall drops traffic from its own containers"
  - "The container needs a route to the host's address"
  - text: "A child's frames go out of the parent or to a sibling, never into the parent's own stack"
    correct: true
explain: "A frame from the child for the host goes out on the wire, and the switch does not send it back out of the port it came in by. A shim macvlan on the host is a sibling, which `bridge` mode connects."
```

```quiz
id: mv-private
question: "Two macvlan children of one parent cannot reach each other, but both reach the LAN. Which mode are they most likely in?"
options:
  - text: "`private`"
    correct: true
  - "`bridge`"
  - "`passthru`"
  - "`source`"
explain: "`private` keeps siblings apart even if the switch would hairpin their frames. `bridge` connects them inside the host; `vepa`, the default without `mode`, connects them only through a hairpinning switch."
```

```quiz
id: iv-when
question: "Containers on a cloud VM need addresses on the VM's network. The cloud drops frames from MAC addresses it did not assign. What works?"
options:
  - "macvlan in `bridge` mode"
  - "macvlan in `passthru` mode"
  - text: "ipvlan, whose children all use the VM's MAC address"
    correct: true
  - "A bridge with the VM's card in it"
explain: "Anything that sends frames from new MAC addresses, macvlan or a bridge with the containers' veth ends, is dropped. ipvlan's children send from the one address the cloud knows."
```

```quiz
id: iv-l3
question: "A container has an ipvlan child in L3 mode with the address `10.82.0.5`. Its pings to `10.80.0.50` on the LAN get no reply. What is most likely missing?"
options:
  - "An ARP entry for `10.82.0.5` on the LAN"
  - text: "A route on the LAN that sends `10.82.0.5` to the host"
    correct: true
  - "`bridge` mode on the child"
  - "The parent's `NOARP` flag"
explain: "In L3 mode the parent routes for its children, and nobody ARPs for them. The reply needs a route to `10.82.0.5` via the host, on the machine or its router."
```

```quiz
id: mv-busy
question: "`ip link add mvx link eth0 type macvlan` answers `RTNETLINK answers: Device or resource busy`. What is the likeliest reason?"
options:
  - "`eth0` is down"
  - "Another macvlan already has that name"
  - text: "`eth0` already has ipvlan children"
    correct: true
  - "`eth0` is a bridge port"
explain: "A link carries children of one kind. Remove the ipvlans first, or, if a namespace holding them was just deleted, give the kernel a moment to remove its interfaces."
```

```command
id: mv-add-cmd
question: "Make a macvlan named `mv1` on `eth0`, whose siblings reach each other inside the host."
accept:
  - "ip link add mv1 link eth0 type macvlan mode bridge"
pattern: '^(sudo )?ip link add ((name |dev )?mv1 link eth0|link eth0 (name |dev )?mv1)( address [0-9a-fA-F:]+)? type macvlan mode bridge$'
explain: "`link` is the parent, and `mode bridge` lets children of one parent talk directly. Without `mode`, it is `vepa`."
```

```command
id: iv-add-cmd
question: "Make an ipvlan named `iv1` on `eth0`, in L2 mode."
accept:
  - "ip link add iv1 link eth0 type ipvlan mode l2"
pattern: '^(sudo )?ip link add ((name |dev )?iv1 link eth0|link eth0 (name |dev )?iv1) type ipvlan mode l2( bridge)?$'
explain: "L2 is ipvlan's default mode; `mode l3` routes instead. Every ipvlan child has its parent's MAC address."
```

## Practice

```task
id: mv-child
title: A container with its own address
goal: |
  The host `mh` is on a LAN, the bridge in `ml`, with `eth0` at `10.84.0.10`; the machine `mp` is on it at `10.84.0.50`. Put the container `app` on the LAN at `10.84.0.30/24`, with a MAC address of its own, on a macvlan of `mh`'s `eth0` whose siblings reach each other inside the host.
setup: |
  for n in ml mh mp app; do sudo ip netns delete $n 2>/dev/null; done
  for n in ml mh mp app; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n ml link add br0 type bridge; sudo ip -n ml link set br0 up
  sudo ip -n mp link add eth0 type veth peer name p-mp netns ml
  sudo ip -n mh link add eth0 type veth peer name p-mh netns ml
  for p in p-mp p-mh; do sudo ip -n ml link set $p master br0 up; done
  sudo ip -n mp addr add 10.84.0.50/24 dev eth0; sudo ip -n mp link set eth0 up
  sudo ip -n mh addr add 10.84.0.10/24 dev eth0; sudo ip -n mh link set eth0 up
hints:
  - 'The macvlan is made where its parent is, in `mh`: `sudo ip -n mh link add mv0 link eth0 type macvlan mode bridge`.'
  - 'Then `sudo ip -n mh link set mv0 netns app`, and the address and `up` in `app`.'
  - 'Without `mode bridge`, the child is in `vepa` mode.'
checks:
  - name: app reaches mp
    run: |
      sudo ip netns exec app ping -c 1 -w 3 10.84.0.50 > /dev/null 2>&1 && echo "10.84.0.50 answers" || echo "10.84.0.50 does not answer"
    expect: 10.84.0.50 answers
  - name: mp reaches app at a MAC address that is not mh's
    run: |
      sudo ip netns exec mp ping -c 1 -w 3 10.84.0.30 > /dev/null 2>&1 || { echo "10.84.0.30 does not answer"; exit 0; }
      m=$(sudo ip -n mp neigh show 10.84.0.30 | awk '{print $5}'); h=$(sudo ip netns exec mh cat /sys/class/net/eth0/address)
      [ -n "$m" ] && [ "$m" != "$h" ] && echo "10.84.0.30 has its own MAC address" || echo "10.84.0.30 is at mh's MAC address"
    expect: 10.84.0.30 has its own MAC address
  - name: app's address is on a macvlan in bridge mode
    run: |
      d=$(sudo ip -n app -o -4 addr show | awk '$4 == "10.84.0.30/24" {print $2}')
      sudo ip -n app -d link show "${d:-none}" 2>/dev/null | grep -o 'macvlan mode [a-z]*' || echo "10.84.0.30/24 is not on a macvlan"
    expect: macvlan mode bridge
solution: |
  sudo ip -n mh link add mv0 link eth0 type macvlan mode bridge
  sudo ip -n mh link set mv0 netns app
  sudo ip -n app addr add 10.84.0.30/24 dev mv0
  sudo ip -n app link set mv0 up
```

```task
id: mv-shim
title: The host cannot see its container
goal: |
  The container `va` is on the LAN at `10.85.0.21`, on a macvlan of the host `vh`'s `eth0`; `vp`, at `10.85.0.50`, reaches it, but `vh` itself does not. Make `vh` reach `10.85.0.21`, without moving `vh`'s own address, `10.85.0.10/24`, off `eth0`.
setup: |
  for n in vl vh vp va; do sudo ip netns delete $n 2>/dev/null; done
  for n in vl vh vp va; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n vl link add br0 type bridge; sudo ip -n vl link set br0 up
  sudo ip -n vp link add eth0 type veth peer name p-vp netns vl
  sudo ip -n vh link add eth0 type veth peer name p-vh netns vl
  for p in p-vp p-vh; do sudo ip -n vl link set $p master br0 up; done
  sudo ip -n vp addr add 10.85.0.50/24 dev eth0; sudo ip -n vp link set eth0 up
  sudo ip -n vh addr add 10.85.0.10/24 dev eth0; sudo ip -n vh link set eth0 up
  sudo ip -n vh link add mv1 link eth0 type macvlan mode bridge; sudo ip -n vh link set mv1 netns va
  sudo ip -n va addr add 10.85.0.21/24 dev mv1; sudo ip -n va link set mv1 up
hints:
  - 'A macvlan child never talks to its parent''s own stack, but it does talk to a sibling in `bridge` mode.'
  - 'Give `vh` a macvlan of its own on `eth0`, in `bridge` mode, up, with a spare address as a `/32`, such as `10.85.0.20/32`.'
  - 'Then a host route: `sudo ip -n vh route add 10.85.0.21/32 dev mv0`.'
checks:
  - name: vh reaches 10.85.0.21
    run: |
      sudo ip netns exec vh ping -c 1 -w 3 10.85.0.21 > /dev/null 2>&1 && echo "10.85.0.21 answers" || echo "10.85.0.21 does not answer"
    expect: 10.85.0.21 answers
  - name: vh's own address is still on eth0, and vp still reaches it
    run: |
      sudo ip -n vh -o -4 addr show dev eth0 | awk '{print $4}'
      sudo ip netns exec vp ping -c 1 -w 3 10.85.0.10 > /dev/null 2>&1 && echo "10.85.0.10 answers" || echo "10.85.0.10 does not answer"
    expect: |
      10.85.0.10/24
      10.85.0.10 answers
  - name: the way to 10.85.0.21 is a macvlan of vh
    run: |
      d=$(sudo ip -n vh route get 10.85.0.21 | grep -o 'dev [^ ]*' | cut -d ' ' -f 2)
      sudo ip -n vh -d link show "${d:-none}" 2>/dev/null | grep -q 'macvlan mode' && echo "through a macvlan" || echo "through ${d:-nothing}"
    expect: through a macvlan
solution: |
  sudo ip -n vh link add mv0 link eth0 type macvlan mode bridge
  sudo ip -n vh link set mv0 up
  sudo ip -n vh addr add 10.85.0.20/32 dev mv0
  sudo ip -n vh route add 10.85.0.21/32 dev mv0
```

```task
id: iv-port-security
title: One address per port
goal: |
  The switch port of the host `kh` (`10.86.0.10`) is locked to `kh`'s own MAC address. The container `kw` was given `10.86.0.40/24` on a macvlan of `kh`'s `eth0`, and nothing reaches it. Leave the switch as it is, and put `kw` on the LAN at `10.86.0.40/24` in a way the switch accepts, so that `kw` and `kp` (`10.86.0.50`) reach each other.
setup: |
  for n in kl kh kp kw; do sudo ip netns delete $n 2>/dev/null; done
  for n in kl kh kp kw; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n kl link add br0 type bridge; sudo ip -n kl link set br0 up
  sudo ip -n kp link add eth0 type veth peer name p-kp netns kl
  sudo ip -n kh link add eth0 type veth peer name p-kh netns kl
  for p in p-kp p-kh; do sudo ip -n kl link set $p master br0 up; done
  sudo ip -n kp addr add 10.86.0.50/24 dev eth0; sudo ip -n kp link set eth0 up
  sudo ip -n kh addr add 10.86.0.10/24 dev eth0; sudo ip -n kh link set eth0 up
  sudo bridge -n kl fdb add "$(sudo ip netns exec kh cat /sys/class/net/eth0/address)" dev p-kh master static
  sudo bridge -n kl link set dev p-kh locked on learning off
  sudo ip -n kh link add mv0 link eth0 type macvlan mode bridge; sudo ip -n kh link set mv0 netns kw
  sudo ip -n kw addr add 10.86.0.40/24 dev mv0; sudo ip -n kw link set mv0 up
hints:
  - 'The switch drops frames from any MAC address but `kh`''s. Which kind of child sends with its parent''s MAC address?'
  - '`eth0` cannot have an ipvlan while the macvlan exists: `sudo ip -n kw link del mv0` first.'
  - '`sudo ip -n kh link add iv0 link eth0 type ipvlan mode l2`, move it into `kw`, and give it the address.'
checks:
  - name: kw reaches kp
    run: |
      sudo ip netns exec kw ping -c 1 -w 3 10.86.0.50 > /dev/null 2>&1 && echo "10.86.0.50 answers" || echo "10.86.0.50 does not answer"
    expect: 10.86.0.50 answers
  - name: kp reaches kw, at kh's MAC address
    run: |
      sudo ip netns exec kp ping -c 1 -w 3 10.86.0.40 > /dev/null 2>&1 || { echo "10.86.0.40 does not answer"; exit 0; }
      m=$(sudo ip -n kp neigh show 10.86.0.40 | awk '{print $5}'); h=$(sudo ip netns exec kh cat /sys/class/net/eth0/address)
      [ "$m" = "$h" ] && echo "10.86.0.40 answers at kh's MAC address" || echo "10.86.0.40 answers at ${m:-no MAC address}"
    expect: 10.86.0.40 answers at kh's MAC address
  - name: the switch port is still locked
    run: |
      sudo bridge -n kl -d link show dev p-kh | grep -o 'learning [a-z]*\|locked [a-z]*' | sort
    expect: |
      learning off
      locked on
solution: |
  sudo ip -n kw link del mv0
  sudo ip -n kh link add iv0 link eth0 type ipvlan mode l2
  sudo ip -n kh link set iv0 netns kw
  sudo ip -n kw addr add 10.86.0.40/24 dev iv0
  sudo ip -n kw link set iv0 up
```
