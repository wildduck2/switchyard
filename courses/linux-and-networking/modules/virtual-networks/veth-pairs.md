---
id: veth-pairs
title: "veth pairs"
summary: "Make a veth pair, move its ends into two network namespaces, and read what `ip link` says about a link whose other end is elsewhere; find a pair's peer by its index, watch the carrier follow the far end, then wire containers to a bridge the way Docker and Podman do, and find which host interface belongs to which container."
minutes: 35
objectives:
  - Make a veth pair, move an end into another namespace, and read `veth1@veth0`, `@if11` and `link-netns`
  - Say what the carrier of one end depends on, and read `NO-CARRIER` and `LOWERLAYERDOWN`
  - Find a pair's other end by its interface index, with `ip link`, `ethtool -S` and `/sys/class/net/*/iflink`
  - Connect containers to a bridge with veth pairs, with an address and a default route each, as a container runtime does
  - Find the host's end of a container's link
sources:
  - title: "veth(4)"
    url: https://man7.org/linux/man-pages/man4/veth.4.html
  - title: "ip-link(8)"
    url: https://man7.org/linux/man-pages/man8/ip-link.8.html
  - title: "ip-netns(8)"
    url: https://man7.org/linux/man-pages/man8/ip-netns.8.html
  - title: "Docker: Bridge network driver"
    url: https://docs.docker.com/engine/network/drivers/bridge/
resources:
  - title: "network_namespaces(7)"
    url: https://man7.org/linux/man-pages/man7/network_namespaces.7.html
    kind: reference
    note: "What a network namespace holds, and what happens to its interfaces when it goes away."
  - title: "CNI: the bridge plugin"
    url: https://www.cni.dev/plugins/current/main/bridge/
    kind: reference
    note: "The plugin Kubernetes and Podman use to do what this lesson does by hand: a bridge, and a veth pair per container."
---

## A cable with two ends

A **veth pair** is two Ethernet interfaces joined by a virtual cable: every frame sent into one end comes out of the other. Alone that is not much, but the two ends can live in different network namespaces, and then the pair is the only way between them. Every lab in this course has used them; this lesson looks at them closely. Make two namespaces, with IPv6 off as in the bridges lesson, and a pair in the first:

```console runnable
$ for n in v1 v2; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done

$ sudo ip -n v1 link add veth0 address 02:00:00:00:00:61 type veth peer name veth1 address 02:00:00:00:00:62

$ sudo ip -n v1 link show type veth
11: veth1@veth0: <BROADCAST,MULTICAST,M-DOWN> mtu 1500 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:00:62 brd ff:ff:ff:ff:ff:ff
12: veth0@veth1: <BROADCAST,MULTICAST,M-DOWN> mtu 1500 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:00:61 brd ff:ff:ff:ff:ff:ff
```

Both ends are made at once. `veth1@veth0` is `ip`'s way of saying that `veth1` is tied to `veth0`; the numbers before the names are the **interface indexes**, which each namespace counts on its own. Every new namespace on this machine has a handful of tunnel devices from the kernel numbered 2 to 10, so the first link you add is 11. `M-DOWN` means the other end is down, which is why neither has `LOWER_UP`. Move `veth1` into `v2`, and look at what is left in `v1`:

```console runnable
$ sudo ip -n v1 link set veth1 netns v2

$ sudo ip -n v1 link show veth0
12: veth0@if11: <BROADCAST,MULTICAST> mtu 1500 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:00:61 brd ff:ff:ff:ff:ff:ff link-netns v2

$ sudo ip -n v2 link show veth1
11: veth1@if12: <BROADCAST,MULTICAST> mtu 1500 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:00:62 brd ff:ff:ff:ff:ff:ff link-netns v1
```

`veth0@if11` is the same pair seen from one side: `v1` cannot name an interface of another namespace, so it gives its index, 11, and `link-netns v2` says which namespace that index is in. Moving an interface takes it out of one namespace and into another, and nothing else: its addresses do not come with it, and it arrives down.

## The carrier follows the far end

Bring one end up and read both, `-br` printing a line each:

```console runnable
$ sudo ip -n v1 link set veth0 up

$ sudo ip -n v1 -br link show veth0
veth0@if11       LOWERLAYERDOWN 02:00:00:00:00:61 <NO-CARRIER,BROADCAST,MULTICAST,UP>

$ sudo ip -n v2 -br link show veth1
veth1@if12       DOWN           02:00:00:00:00:62 <BROADCAST,MULTICAST>
```

`veth0` is up and has no carrier, `NO-CARRIER`, and its state is `LOWERLAYERDOWN`: the layer under it, the cable's far end, is down. A veth end has a carrier exactly when its peer is up, as a network card has one when the switch at the other end of its cable is on. Bring the other end up, give both an address, and they talk:

```console runnable
$ sudo ip -n v2 link set veth1 up

$ sudo ip -n v1 addr add 10.60.0.1/24 dev veth0; sudo ip -n v2 addr add 10.60.0.2/24 dev veth1

$ sudo ip -n v1 -br link show veth0
veth0@if11       UP             02:00:00:00:00:61 <BROADCAST,MULTICAST,UP,LOWER_UP>

$ sudo ip netns exec v1 ping -c 1 10.60.0.2
PING 10.60.0.2 (10.60.0.2) 56(84) bytes of data.
64 bytes from 10.60.0.2: icmp_seq=1 ttl=64 time=0.087 ms

--- 10.60.0.2 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.087/0.087/0.087/0.000 ms
```

## Finding the other end

A namespace sees only the index of the far end. Three places give it:

```console runnable
$ sudo ip netns exec v2 cat /sys/class/net/veth1/iflink
12

$ sudo ip netns exec v2 ethtool -S veth1
NIC statistics:
     peer_ifindex: 12
     rx_queue_0_xdp_packets: 0
     rx_queue_0_xdp_bytes: 0
     rx_queue_0_drops: 0
     rx_queue_0_xdp_redirect: 0
     rx_queue_0_xdp_drops: 0
     rx_queue_0_xdp_tx: 0
     rx_queue_0_xdp_tx_errors: 0
     tx_queue_0_xdp_xmit: 0
     tx_queue_0_xdp_xmit_errors: 0
     rx_pp_alloc_fast: 0
     rx_pp_alloc_slow: 0
     rx_pp_alloc_slow_ho: 0
     rx_pp_alloc_empty: 0
     rx_pp_alloc_refill: 0
     rx_pp_alloc_waive: 0
     rx_pp_recycle_cached: 0
     rx_pp_recycle_cache_full: 0
     rx_pp_recycle_ring: 0
     rx_pp_recycle_ring_full: 0
     rx_pp_recycle_released_ref: 0

$ sudo ip netns exec v1 ethtool -i veth0 | head -n 1
driver: veth
```

`iflink` holds the index of the interface a link sits on, and for a veth end that is its peer, `veth0`'s 12. `ethtool -S` prints the driver's counters, and the veth driver starts them with `peer_ifindex`; `ethtool -i` names the driver, `veth`. `ethtool` also reports a speed, 10000 Mb/s, which is a number the driver makes up: a veth pair goes as fast as the CPU can copy.

The pair lives and dies together. Delete one end, and the other goes with it, in whatever namespace it is:

```console runnable
$ sudo ip -n v1 link del veth0

$ sudo ip -n v2 link show veth1
Device "veth1" does not exist.
```

Deleting a namespace deletes the interfaces in it, and so the far ends of their pairs too. A pair can also be made with each end straight in its namespace, which is how the labs in this course do it:

```console runnable
$ sudo ip -n v1 link add eth0 address 02:00:00:00:00:61 type veth peer name eth0 address 02:00:00:00:00:62 netns v2

$ sudo ip -n v1 -br link show eth0; sudo ip -n v2 -br link show eth0
eth0@if11        DOWN           02:00:00:00:00:61 <BROADCAST,MULTICAST>
eth0@if13        DOWN           02:00:00:00:00:62 <BROADCAST,MULTICAST>
```

Two interfaces with the same name are fine: each namespace has its names to itself, and its own count. `v1` does not reuse an index, so its new `eth0` is 13, after the 11 and 12 it has given out; `v2`'s is 11. `ip link set ... netns` also takes a process ID in place of a namespace name, and moves the link into that process's network namespace: that is how a runtime reaches a container that `ip netns list` does not show.

## Wiring containers like a runtime

Docker, Podman and Kubernetes' bridge plugin connect a container the same way: a bridge on the host with the network's gateway address, and for each container a veth pair with one end in the container, named `eth0`, and the other end on the host as a port of the bridge. Build it, with a namespace `rh` standing for the host's own:

```console runnable
$ for n in rh c1 c2; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done

$ sudo ip -n rh link add cbr0 type bridge; sudo ip -n rh addr add 10.88.0.1/16 dev cbr0; sudo ip -n rh link set cbr0 up

$ for i in 1 2; do sudo ip -n rh link add veth-c$i address 02:00:00:00:08:0$i type veth peer name eth0 address 02:00:00:00:00:8$i netns c$i; sudo ip -n rh link set veth-c$i master cbr0 up; done

$ for i in 1 2; do sudo ip -n c$i addr add 10.88.0.1$i/16 dev eth0; sudo ip -n c$i link set eth0 up; sudo ip -n c$i route add default via 10.88.0.1; done
```

Each container now has one interface besides `lo`, an address on the bridge's network, and a default route through the bridge's address:

```console runnable
$ sudo ip -n c1 -br addr show eth0; sudo ip -n c1 route
eth0@if12        UP             10.88.0.11/16
default via 10.88.0.1 dev eth0
10.88.0.0/16 dev eth0 proto kernel scope link src 10.88.0.11

$ sudo ip netns exec c1 ping -c 1 10.88.0.12
PING 10.88.0.12 (10.88.0.12) 56(84) bytes of data.
64 bytes from 10.88.0.12: icmp_seq=1 ttl=64 time=0.079 ms

--- 10.88.0.12 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.079/0.079/0.079/0.000 ms

$ sudo ip netns exec c1 ping -c 1 10.88.0.1
PING 10.88.0.1 (10.88.0.1) 56(84) bytes of data.
64 bytes from 10.88.0.1: icmp_seq=1 ttl=64 time=0.102 ms

--- 10.88.0.1 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.102/0.102/0.102/0.000 ms
```

`c1` reaches `c2` through the bridge, and the host at the bridge's address. A real runtime goes one step further: it turns forwarding on in the host, and masquerades the containers' addresses behind the host's own, so that they reach the world through it; that is the NAT lesson's subject. Docker's bridge is `docker0`, `172.17.0.1/16`, and Podman's `podman0`, `10.88.0.1/16`, the network this lab borrowed.

## Which interface is whose

A runtime names the host's ends with random suffixes, `veth3a9f1c2` and the like, so on a host with forty containers the names say nothing about which container each belongs to. The index does. Inside a container, `eth0@if13` names its peer's index on the host; on the host, the interface with that index is the one:

```console runnable
$ sudo ip -n c2 link show eth0
11: eth0@if13: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:00:82 brd ff:ff:ff:ff:ff:ff link-netns rh

$ sudo ip -n rh -o link show | awk -F': ' '$1 == 13 {print $2}'
veth-c2@if11
```

With Docker, the same question is `docker exec web cat /sys/class/net/eth0/iflink`, which prints the index, and `ip -o link | grep '^13:'` on the host, which prints the line. The way back, from the host's end to the container, is `link-netns` or `link-netnsid` in the host's `ip link show`, the namespace the peer is in:

```console runnable
$ sudo ip -n rh link show master cbr0
12: veth-c1@if11: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue master cbr0 state UP mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:08:01 brd ff:ff:ff:ff:ff:ff link-netns c1
13: veth-c2@if11: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue master cbr0 state UP mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:08:02 brd ff:ff:ff:ff:ff:ff link-netns c2
```

## Cleaning up

```console runnable
$ for n in v1 v2 rh c1 c2; do sudo ip netns delete $n; done
```

## Mistakes

- **One end up.** The other end is `NO-CARRIER` and `LOWERLAYERDOWN` until its own side is up too.
- **Moving an end and expecting its address to follow.** A link arrives in a new namespace down and with no addresses.
- **Two MTUs on one pair.** Each end has its own; set both, or large frames from one side are dropped by the other.
- **Looking for a container's host interface by name.** The runtime's names are random. Follow the index: `@ifN` inside, index `N` outside.
- **Deleting the host's end to free a container.** The container's `eth0` goes with it.

## Check yourself

```quiz
id: veth-at-if
question: "`ip link show` in a namespace prints `11: eth0@if14: ... link-netns host`. What is `if14`?"
options:
  - "The 14th veth pair on the machine"
  - text: "The index of `eth0`'s peer, in the namespace `host`"
    correct: true
  - "The index of `eth0` in the namespace `host`"
  - "The VLAN `eth0` is in"
explain: "A namespace cannot name another's interfaces, so it gives the peer's index, and `link-netns` says where that index counts. `eth0`'s own index here is 11."
```

```quiz
id: veth-nocarrier
question: "One end of a veth pair is up and shows `NO-CARRIER` and `state LOWERLAYERDOWN`. Why?"
options:
  - "It has no address"
  - text: "Its peer is down"
    correct: true
  - "It is not a port of a bridge"
  - "The namespace has no default route"
explain: "A veth end has a carrier when its peer is up, as a card has one when the far end of its cable is live. Addresses and routes are a layer above."
```

```quiz
id: veth-delete
question: "On the host, `ip link del veth3a9f1c2` deletes the host's end of a container's pair. What happens to the container's `eth0`?"
options:
  - "Nothing: it waits for a new peer"
  - "It goes down and keeps its address"
  - text: "It is deleted too"
    correct: true
  - "It moves to the host's namespace"
explain: "The two ends of a pair exist together: deleting either deletes both."
```

```quiz
id: veth-move
question: "`ip link set veth1 netns v2` moves an interface with the address 10.60.0.2/24 and state UP. How does it arrive in `v2`?"
options:
  - "Up, with its address"
  - "Up, with no address"
  - text: "Down, with no address"
    correct: true
  - "Down, with its address"
explain: "Moving an interface resets it: it arrives down, and the addresses stay behind and are removed."
```

```quiz
id: veth-runtime
question: "How does a container runtime's bridge network give a container its way out?"
options:
  - text: "A veth pair whose host end is a port of the bridge, and a default route through the bridge's address"
    correct: true
  - "A macvlan link on the host's network card"
  - "A second address on the host's `eth0`"
  - "A route on the host to the container's namespace"
explain: "The container's `eth0` is one end of a pair; the other end is a port of `docker0` or `cni0`, and the bridge's address is the container's gateway. macvlan is the other driver, for containers that need addresses on the host's own network."
```

```quiz
id: veth-iflink
question: "Inside a container, `cat /sys/class/net/eth0/iflink` prints 27. What does that tell you?"
options:
  - "The container has 27 interfaces"
  - "`eth0`'s own index is 27"
  - "`eth0` is in VLAN 27"
  - text: "Its peer is the host's interface with index 27"
    correct: true
explain: "For a veth end, `iflink` is the peer's index. `ip -o link | grep '^27:'` on the host names it."
```

```command
id: veth-add-cmd
question: "Make a veth pair, `veth0` and `veth1`, in the current namespace."
accept:
  - "ip link add veth0 type veth peer name veth1"
pattern: '^(sudo )?ip link add (name |dev )?veth0 type veth peer (name )?veth1$'
explain: "Both ends are made at once; `peer name` names the second. Either end can then be moved with `ip link set ... netns`."
```

```command
id: veth-move-cmd
question: "Move the interface `veth1` into the network namespace `v2`."
accept:
  - "ip link set veth1 netns v2"
pattern: '^(sudo )?ip link set (dev )?veth1 netns v2$'
explain: "`netns` takes a namespace name, or a process ID to move it into that process's namespace."
```

## Practice

```task
id: veth-join
title: Nothing between them
goal: |
  The namespaces `va` and `vb` have nothing but `lo`. Connect them with a veth pair, give `va`'s end `10.72.0.1/24` and `vb`'s `10.72.0.2/24`, so that they reach each other.
setup: |
  for n in va vb; do sudo ip netns delete $n 2>/dev/null; done
  for n in va vb; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
hints:
  - '`sudo ip -n va link add eth0 type veth peer name eth0 netns vb` makes the pair with an end in each.'
  - 'Each end needs its address and needs to be up, on its own side: `sudo ip -n vb addr add 10.72.0.2/24 dev eth0`.'
  - 'Then `sudo ip -n va addr add 10.72.0.1/24 dev eth0; sudo ip -n va link set eth0 up; sudo ip -n vb link set eth0 up`.'
checks:
  - name: va reaches vb
    run: |
      sudo ip netns exec va ping -c 1 -w 3 10.72.0.2 > /dev/null 2>&1 && echo "10.72.0.2 answers" || echo "10.72.0.2 does not answer"
    expect: 10.72.0.2 answers
  - name: the way is a veth pair from va to vb
    run: |
      d=$(sudo ip -n va -o route get 10.72.0.2 2>/dev/null | grep -o 'dev [^ ]*' | cut -d' ' -f2)
      sudo ip -n va -d link show "$d" 2>/dev/null | grep -q 'link-netns vb' && sudo ip -n va -d link show "$d" | grep -qw veth && echo "a veth pair into vb" || echo "no veth pair into vb"
    expect: a veth pair into vb
solution: |
  sudo ip -n va link add eth0 type veth peer name eth0 netns vb
  sudo ip -n va addr add 10.72.0.1/24 dev eth0
  sudo ip -n vb addr add 10.72.0.2/24 dev eth0
  sudo ip -n va link set eth0 up
  sudo ip -n vb link set eth0 up
```

```task
id: veth-plug
title: One more container
goal: |
  In the namespace `rk`, standing for a host, the bridge `cbr0` (`10.89.0.1/16`) connects the containers `k1` (`10.89.0.11`) and `k2` (`10.89.0.12`), each with a veth pair whose host end is a port of `cbr0`. The container `k3` has just been made, and has nothing but `lo`. Connect it the same way, with `eth0` inside, the address `10.89.0.13/16` and a default route through the bridge.
setup: |
  for n in rk k1 k2 k3; do sudo ip netns delete $n 2>/dev/null; done
  for n in rk k1 k2 k3; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n rk link add cbr0 type bridge; sudo ip -n rk addr add 10.89.0.1/16 dev cbr0; sudo ip -n rk link set cbr0 up
  for i in 1 2; do sudo ip -n rk link add veth-k$i type veth peer name eth0 netns k$i; sudo ip -n rk link set veth-k$i master cbr0 up; sudo ip -n k$i addr add 10.89.0.1$i/16 dev eth0; sudo ip -n k$i link set eth0 up; sudo ip -n k$i route add default via 10.89.0.1; done
hints:
  - 'Make the pair from the host''s side: `sudo ip -n rk link add veth-k3 type veth peer name eth0 netns k3`.'
  - 'The host end becomes a port: `sudo ip -n rk link set veth-k3 master cbr0 up`.'
  - 'In `k3`: the address on `eth0`, `eth0` up, and `sudo ip -n k3 route add default via 10.89.0.1`.'
checks:
  - name: k3 reaches k1 and the bridge
    run: |
      for a in 10.89.0.11 10.89.0.1; do sudo ip netns exec k3 ping -c 1 -w 3 $a > /dev/null 2>&1 && echo "$a answers" || echo "$a does not answer"; done
    expect: |
      10.89.0.11 answers
      10.89.0.1 answers
  - name: k3 goes out through the bridge's address
    run: |
      sudo ip -n k3 route show default 2>/dev/null | grep -o 'via [0-9.]*' || echo "no default route"
    expect: via 10.89.0.1
  - name: the host end of k3's eth0 is a port of cbr0
    run: |
      i=$(sudo ip netns exec k3 cat /sys/class/net/eth0/iflink 2>/dev/null)
      sudo ip -n rk -o link show 2>/dev/null | awk -F': ' -v i="$i" '$1 == i' | grep -q 'master cbr0' && echo "a port of cbr0" || echo "not a port of cbr0"
    expect: a port of cbr0
solution: |
  sudo ip -n rk link add veth-k3 type veth peer name eth0 netns k3
  sudo ip -n rk link set veth-k3 master cbr0 up
  sudo ip -n k3 addr add 10.89.0.13/16 dev eth0
  sudo ip -n k3 link set eth0 up
  sudo ip -n k3 route add default via 10.89.0.1
```

```task
id: veth-which
title: Which one is it
goal: |
  In the namespace `rw`, standing for a host, the bridge `wbr0` (`10.90.0.1/16`) connects three containers, `w1`, `w2` and `w3`, through veth pairs whose host ends have names a runtime made up. `w2` cannot reach its gateway; `w1` and `w3` can. Find `w2`'s host end and fix it there, without changing anything inside `w2`.
setup: |
  for n in rw w1 w2 w3; do sudo ip netns delete $n 2>/dev/null; done
  for n in rw w1 w2 w3; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n rw link add wbr0 type bridge; sudo ip -n rw addr add 10.90.0.1/16 dev wbr0; sudo ip -n rw link set wbr0 up
  sudo ip -n rw link add veth9c4e6a2 type veth peer name eth0 netns w3
  sudo ip -n rw link add veth5f1a2c3 type veth peer name eth0 netns w1
  sudo ip -n rw link add veth0b7d9e1 type veth peer name eth0 netns w2
  for v in veth9c4e6a2 veth5f1a2c3 veth0b7d9e1; do sudo ip -n rw link set $v master wbr0 up; done
  for i in 1 2 3; do sudo ip -n w$i addr add 10.90.0.1$i/16 dev eth0; sudo ip -n w$i link set eth0 up; sudo ip -n w$i route add default via 10.90.0.1; done
  sudo ip -n rw link set veth0b7d9e1 nomaster
hints:
  - '`sudo ip -n w2 link show eth0` prints `eth0@ifN`: `N` is the index of its peer in `rw`.'
  - '`sudo ip -n rw -o link show` lists `rw`''s interfaces by index; compare that one with the others: what do they have that it does not?'
  - 'It is not a port of the bridge: `sudo ip -n rw link set veth0b7d9e1 master wbr0`.'
checks:
  - name: w2 reaches its gateway
    run: |
      sudo ip netns exec w2 ping -c 1 -w 3 10.90.0.1 > /dev/null 2>&1 && echo "10.90.0.1 answers" || echo "10.90.0.1 does not answer"
    expect: 10.90.0.1 answers
  - name: w1 and w3 still reach it
    run: |
      for n in w1 w3; do sudo ip netns exec $n ping -c 1 -w 3 10.90.0.1 > /dev/null 2>&1 && echo "$n answers" || echo "$n does not answer"; done
    expect: |
      w1 answers
      w3 answers
  - name: w2 still has its address
    run: |
      sudo ip -n w2 -br -4 addr show eth0 2>/dev/null | awk '{print $3}'
    expect: 10.90.0.12/16
solution: |
  sudo ip -n rw link set veth0b7d9e1 master wbr0
```
