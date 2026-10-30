---
id: multipath-routes
title: "Multipath routes"
summary: "Spread traffic over several gateways with one route: equal-cost multipath, weights, and the hash that keeps each connection on one path. Choose what the hash looks at, skip gateways that are dead, then build routes from nexthop objects and groups, and keep flows where they are when a path goes with a resilient group."
minutes: 35
objectives:
  - Add a multipath route with `nexthop`, with equal and unequal weights, and read it in `ip route`
  - Say why a connection stays on one path, and choose what the hash looks at with `fib_multipath_hash_policy`
  - Test which path a flow takes with `ip route get` and its protocol and ports
  - Keep traffic off dead paths with `ignore_routes_with_linkdown` and `fib_multipath_use_neigh`
  - Build routes from `ip nexthop` objects and groups, and change many routes by changing one nexthop
  - Say what a resilient group keeps when a path goes, and read its buckets
sources:
  - title: "ip-route(8)"
    url: https://man7.org/linux/man-pages/man8/ip-route.8.html
  - title: "ip-nexthop(8)"
    url: https://man7.org/linux/man-pages/man8/ip-nexthop.8.html
  - title: "Linux kernel: IP sysctl"
    url: https://docs.kernel.org/networking/ip-sysctl.html
  - title: "RFC 2992: Analysis of an Equal-Cost Multi-Path Algorithm"
    url: https://www.rfc-editor.org/rfc/rfc2992
resources:
  - title: "Linux kernel: Nexthop group resilient hashing"
    url: https://docs.kernel.org/networking/nexthop-group-resilient.html
    kind: guide
    note: "Buckets, the idle timer and the unbalanced timer, and what moves when a nexthop is added or removed."
---

## One route, several gateways

A route can have more than one next hop. Traffic is spread over them, and when two paths are equally good, both carry it: **equal-cost multipath**, ECMP. Routers use it whenever a routing protocol finds two paths of the same cost; a server uses it to use two uplinks at once. Build a host `mh` with three gateways, each holding the far address 203.0.113.9:

```console runnable
$ for n in mh m1 m2 m3; do sudo ip netns add $n; sudo ip -n $n link set lo up; done

$ for i in 1 2 3; do sudo ip -n mh link add eth$i type veth peer name eth0 netns m$i; done

$ for i in 1 2 3; do sudo ip -n mh addr add 192.168.$i.10/24 dev eth$i; sudo ip -n mh link set eth$i up; done

$ for i in 1 2 3; do sudo ip -n m$i addr add 192.168.$i.1/24 dev eth0; sudo ip -n m$i link set eth0 up; done

$ for i in 1 2 3; do sudo ip -n m$i addr add 203.0.113.9/32 dev lo; done
```

A multipath route lists its next hops, each after the word **`nexthop`**:

```console runnable
$ sudo ip -n mh route add default nexthop via 192.168.1.1 nexthop via 192.168.2.1

$ sudo ip -n mh route
default
	nexthop via 192.168.1.1 dev eth1 weight 1
	nexthop via 192.168.2.1 dev eth2 weight 1
192.168.1.0/24 dev eth1 proto kernel scope link src 192.168.1.10
192.168.2.0/24 dev eth2 proto kernel scope link src 192.168.2.10
192.168.3.0/24 dev eth3 proto kernel scope link src 192.168.3.10
```

Each next hop shows on a line of its own, with a **weight** of 1.

## A flow stays on its path

The kernel does not take turns between the paths packet by packet. Packets of one connection that took different paths could arrive out of order, and TCP slows down when they do. So the kernel hashes some fields of each packet, and the hash picks the path: every packet of a connection hashes the same, and takes the same path. By default the hash covers the source and destination addresses only, the **L3** policy, 0:

```console runnable
$ sudo ip netns exec mh sysctl net.ipv4.fib_multipath_hash_policy
net.ipv4.fib_multipath_hash_policy = 0

$ sudo ip -n mh route get 203.0.113.9
203.0.113.9 via 192.168.1.1 dev eth1 src 192.168.1.10 uid 0
    cache

$ for p in $(seq 1000 1015); do sudo ip -n mh route get 203.0.113.9 ipproto udp sport $p dport 53; done | grep -o 'via [0-9.]*' | sort | uniq -c
     16 via 192.168.1.1

$ for d in $(seq 1 16); do sudo ip -n mh route get 203.0.113.$d; done | grep -o 'via [0-9.]*' | sort | uniq -c
     11 via 192.168.1.1
      5 via 192.168.2.1
```

`ip route get` takes the protocol and ports a packet would have, so it shows the path of one flow. Sixteen flows from different source ports to one address all take one path, since the ports are not in the hash; sixteen destinations spread over both. A host that talks mostly to one other machine, a backup server, say, uses one path only. Policy 1, **L4**, adds the protocol and the ports:

```console runnable
$ sudo ip netns exec mh sysctl -w net.ipv4.fib_multipath_hash_policy=1
net.ipv4.fib_multipath_hash_policy = 1

$ for p in $(seq 1000 1015); do sudo ip -n mh route get 203.0.113.9 ipproto udp sport $p dport 53; done | grep -o 'via [0-9.]*' | sort | uniq -c
      9 via 192.168.1.1
      7 via 192.168.2.1
```

Each flow now hashes on its own ports. Your counts differ from these: the hash has a random seed, `fib_multipath_hash_seed` at 0, chosen for each network namespace. Policy 2 hashes the addresses inside a tunnel's packets, and policy 3 the fields listed in `fib_multipath_hash_fields`. IPv6 has its own `net.ipv6.fib_multipath_hash_policy`.

## Weights

Paths need not be equal. A **weight** gives a next hop a larger share of the hash: three to one sends about three flows out of four through the first:

```console runnable
$ sudo ip -n mh route replace default nexthop via 192.168.1.1 weight 3 nexthop via 192.168.2.1 weight 1

$ sudo ip -n mh route show default
default
	nexthop via 192.168.1.1 dev eth1 weight 3
	nexthop via 192.168.2.1 dev eth2 weight 1

$ for p in $(seq 1000 1399); do sudo ip -n mh route get 203.0.113.9 ipproto udp sport $p dport 53; done | grep -o 'via [0-9.]*' | sort | uniq -c
    308 via 192.168.1.1
     92 via 192.168.2.1
```

The split is by flows, not bytes: one large download still takes one path.

## Dead paths

A multipath route fails the way a default route does, and is helped the same way. With `ignore_routes_with_linkdown` set, a next hop whose link loses its carrier gets no flows. It must be set before the carrier goes, since the kernel shares the flows out again when a link changes, not when the setting does:

```console runnable
$ sudo ip netns exec mh sysctl -w net.ipv4.conf.all.ignore_routes_with_linkdown=1
net.ipv4.conf.all.ignore_routes_with_linkdown = 1

$ sudo ip -n m1 link set eth0 down

$ sudo ip -n mh route show default
default
	nexthop via 192.168.1.1 dev eth1 weight 3 dead linkdown
	nexthop via 192.168.2.1 dev eth2 weight 1

$ for p in $(seq 1000 1099); do sudo ip -n mh route get 203.0.113.9 ipproto udp sport $p dport 53; done | grep -o 'via [0-9.]*' | sort | uniq -c
    100 via 192.168.2.1

$ sudo ip -n m1 link set eth0 up
```

The next hop is marked `dead` as well as `linkdown`, and every flow goes to `m2`. When the carrier returns, `m1` gets its share back.

A gateway that stops answering with its link up is the other common failure. **`fib_multipath_use_neigh`** makes the kernel skip a next hop whose neighbour entry has `FAILED`. Make `m1` go silent, and let one ping find out:

```console runnable
$ sudo ip -n m1 addr del 192.168.1.1/24 dev eth0

$ sudo ip netns exec mh ping -c 4 -I eth1 192.168.1.1 | tail -n 2
4 packets transmitted, 0 received, 100% packet loss, time 3100ms
pipe 4

$ sudo ip -n mh neigh show dev eth1
192.168.1.1 FAILED

$ sudo ip netns exec mh sysctl -w net.ipv4.fib_multipath_use_neigh=1
net.ipv4.fib_multipath_use_neigh = 1

$ for p in $(seq 1000 1099); do sudo ip -n mh route get 203.0.113.9 ipproto udp sport $p dport 53; done | grep -o 'via [0-9.]*' | sort | uniq -c
    100 via 192.168.2.1
```

When `m1` answers again, the `FAILED` entry still keeps it out, until the kernel drops the entry after a while or something asks for `m1` again. Flush the entry instead of waiting:

```console runnable
$ sudo ip -n m1 addr add 192.168.1.1/24 dev eth0

$ sudo ip -n mh neigh flush dev eth1

$ sudo ip -n mh route del default
```

Neither setting helps when the failure is past the gateway: that still needs a routing protocol that tests the path.

## Nexthop objects

Routes can also share their next hops. **`ip nexthop`** makes next hops that exist on their own, with an id, and **groups** of them; a route then names one with `nhid`:

```console runnable
$ for i in 1 2 3; do sudo ip -n mh nexthop add id $i via 192.168.$i.1 dev eth$i; done

$ sudo ip -n mh nexthop add id 10 group 1/2/3

$ sudo ip -n mh route add default nhid 10

$ sudo ip -n mh route add 198.51.100.0/24 nhid 10

$ sudo ip -n mh nexthop
id 1 via 192.168.1.1 dev eth1 scope link
id 2 via 192.168.2.1 dev eth2 scope link
id 3 via 192.168.3.1 dev eth3 scope link
id 10 group 1/2/3

$ sudo ip -n mh route
default nhid 10
	nexthop via 192.168.1.1 dev eth1 weight 1
	nexthop via 192.168.2.1 dev eth2 weight 1
	nexthop via 192.168.3.1 dev eth3 weight 1
192.168.1.0/24 dev eth1 proto kernel scope link src 192.168.1.10
192.168.2.0/24 dev eth2 proto kernel scope link src 192.168.2.10
192.168.3.0/24 dev eth3 proto kernel scope link src 192.168.3.10
198.51.100.0/24 nhid 10
	nexthop via 192.168.1.1 dev eth1 weight 1
	nexthop via 192.168.2.1 dev eth2 weight 1
	nexthop via 192.168.3.1 dev eth3 weight 1
```

`group 1/2/3` lists the members; `1,3/2` would give 1 a weight of 3. A change to a nexthop changes every route that uses it, in one step. A router with thousands of routes through the same two neighbours changes two objects instead of thousands of routes, which is why FRR uses them when the kernel has them. Delete `m3`'s nexthop, and both routes lose it:

```console runnable
$ for p in $(seq 1000 1023); do sudo ip -n mh route get 203.0.113.9 ipproto udp sport $p dport 53 | grep -o 'via [0-9.]*'; done > before.txt

$ sudo ip -n mh nexthop del id 3

$ sudo ip -n mh route
default nhid 10
	nexthop via 192.168.1.1 dev eth1 weight 1
	nexthop via 192.168.2.1 dev eth2 weight 1
192.168.1.0/24 dev eth1 proto kernel scope link src 192.168.1.10
192.168.2.0/24 dev eth2 proto kernel scope link src 192.168.2.10
192.168.3.0/24 dev eth3 proto kernel scope link src 192.168.3.10
198.51.100.0/24 nhid 10
	nexthop via 192.168.1.1 dev eth1 weight 1
	nexthop via 192.168.2.1 dev eth2 weight 1

$ for p in $(seq 1000 1023); do sudo ip -n mh route get 203.0.113.9 ipproto udp sport $p dport 53 | grep -o 'via [0-9.]*'; done > after.txt

$ paste -d ' ' before.txt after.txt | sort | uniq -c
      7 via 192.168.1.1 via 192.168.1.1
      7 via 192.168.2.1 via 192.168.1.1
      6 via 192.168.2.1 via 192.168.2.1
      4 via 192.168.3.1 via 192.168.2.1
```

Each line is a path before and after, and how many of the 24 flows made that move. The flows on `m3` had to move. Some flows on `m2` moved too, to `m1`, though `m2` was fine: an ordinary group divides the hash into ranges, one per next hop, and with one fewer next hop every range shifts. For a TCP connection through a load balancer or a firewall that keeps state, moving is breaking.

## Resilient groups

A **resilient** group divides the hash into a fixed number of **buckets** instead, each assigned to a next hop. When a next hop goes, only its buckets get a new one; every other flow stays where it was:

```console runnable
$ sudo ip -n mh nexthop add id 3 via 192.168.3.1 dev eth3

$ sudo ip -n mh nexthop add id 20 group 1/2/3 type resilient buckets 12

$ sudo ip -n mh nexthop bucket show id 20
id 20 index 0 idle_time 0.14 nhid 3
id 20 index 1 idle_time 0.14 nhid 3
id 20 index 2 idle_time 0.14 nhid 3
id 20 index 3 idle_time 0.14 nhid 3
id 20 index 4 idle_time 0.14 nhid 2
id 20 index 5 idle_time 0.14 nhid 2
id 20 index 6 idle_time 0.14 nhid 2
id 20 index 7 idle_time 0.14 nhid 2
id 20 index 8 idle_time 0.14 nhid 1
id 20 index 9 idle_time 0.14 nhid 1
id 20 index 10 idle_time 0.14 nhid 1
id 20 index 11 idle_time 0.14 nhid 1

$ sudo ip -n mh route replace default nhid 20

$ for p in $(seq 1000 1023); do sudo ip -n mh route get 203.0.113.9 ipproto udp sport $p dport 53 | grep -o 'via [0-9.]*'; done > before.txt

$ sudo ip -n mh nexthop del id 3

$ for p in $(seq 1000 1023); do sudo ip -n mh route get 203.0.113.9 ipproto udp sport $p dport 53 | grep -o 'via [0-9.]*'; done > after.txt

$ paste -d ' ' before.txt after.txt | sort | uniq -c
      7 via 192.168.1.1 via 192.168.1.1
      8 via 192.168.2.1 via 192.168.2.1
      5 via 192.168.3.1 via 192.168.1.1
      4 via 192.168.3.1 via 192.168.2.1

$ sudo ip -n mh nexthop bucket show id 20
id 20 index 0 idle_time 0.27 nhid 2
id 20 index 1 idle_time 0.24 nhid 2
id 20 index 2 idle_time 0.22 nhid 1
id 20 index 3 idle_time 0.26 nhid 1
id 20 index 4 idle_time 0.22 nhid 2
id 20 index 5 idle_time 0.24 nhid 2
id 20 index 6 idle_time 0.21 nhid 2
id 20 index 7 idle_time 0.25 nhid 2
id 20 index 8 idle_time 0.22 nhid 1
id 20 index 9 idle_time 0.25 nhid 1
id 20 index 10 idle_time 0.23 nhid 1
id 20 index 11 idle_time 0.28 nhid 1
```

Only the flows of `m3` moved. Its four buckets went to `m1` and `m2`, two each, and the rest did not change. When a next hop is added, the group takes buckets from the others only once they have been idle for `idle_timer` seconds, 120 by default, so busy flows are not moved either.

## Cleaning up

```console runnable
$ for n in mh m1 m2 m3; do sudo ip netns delete $n; done; rm -f before.txt after.txt
```

## Mistakes

- **Expecting one host's traffic to spread.** With the default policy the hash is the two addresses, so traffic between two machines takes one path. Policy 1 hashes the ports too.
- **Expecting packets to alternate.** Each flow stays on one path; the split is by flows.
- **Setting `ignore_routes_with_linkdown` after the carrier is gone.** The kernel shares the flows out when a link changes. Set it first.
- **Forgetting that a dead gateway still gets flows.** A next hop with a working link and no answer keeps its share, unless `fib_multipath_use_neigh` is on.
- **An ordinary group in front of stateful machines.** Removing one next hop moves flows on the others too. A resilient group moves only the flows of the one removed.

## Check yourself

```quiz
id: mp-flow
question: "Why does the kernel send all packets of one TCP connection along the same path of a multipath route?"
options:
  - text: "So they arrive in order; it picks the path from a hash of fields that are the same in every packet of the connection"
    correct: true
  - "Because only the first path is used until it fails"
  - "Because TCP chooses the path itself"
  - "It does not: packets take turns between the paths"
explain: "Packets on different paths can overtake each other, and TCP slows down when they arrive out of order. The hash keeps a flow on one path."
```

```quiz
id: mp-policy
question: "With `fib_multipath_hash_policy` at 0, a host opens fifty connections to one server over a two-way multipath route. How many paths do they use?"
options:
  - text: "One: the hash covers only the two addresses, which are the same for all fifty"
    correct: true
  - "Two, about twenty-five each"
  - "Fifty, one per connection"
  - "It depends on the weights"
explain: "Policy 0 hashes source and destination addresses. Policy 1 adds the protocol and ports, and spreads the connections."
```

```quiz
id: mp-weight-share
question: "`default nexthop via A weight 3 nexthop via B weight 1`. What goes through A?"
options:
  - text: "About three flows in four"
    correct: true
  - "Three packets, then one through B"
  - "Three quarters of the bytes"
  - "Everything until A fails"
explain: "Weights divide the hash space, so they divide flows. One large flow still takes one path, whatever its size."
```

```quiz
id: mp-use-neigh
question: "A next hop's gateway stops answering ARP, and its link stays up. What makes the kernel stop sending flows to it?"
options:
  - text: "`fib_multipath_use_neigh` set to 1, once its neighbour entry has `FAILED`"
    correct: true
  - "`ignore_routes_with_linkdown` set to 1"
  - "Nothing; the kernel does it by default"
  - "A weight of 0"
explain: "`ignore_routes_with_linkdown` reacts to the carrier. A silent gateway with a link up is found by its neighbour entry, with `fib_multipath_use_neigh`."
```

```quiz
id: mp-nexthop
question: "Five hundred routes use the nexthop group 10. A gateway in it changes its address. What is the least you change?"
options:
  - text: "The one nexthop object in the group, with `ip nexthop replace`"
    correct: true
  - "All five hundred routes"
  - "Group 10, and then each route"
  - "Nothing; nexthops follow the gateway's address"
explain: "Routes that name a nexthop or group by id use whatever it holds now."
```

```quiz
id: mp-resilient
question: "A group of three next hops loses one. Which flows move in a resilient group?"
options:
  - text: "Only those that were on the next hop that went"
    correct: true
  - "Some flows on the other two as well"
  - "All flows, to be shared out again"
  - "None until `idle_timer` runs out"
explain: "Each bucket of the removed next hop gets a new one at once; the others keep theirs. An ordinary group shifts its hash ranges, and moves flows on the survivors too."
```

```command
id: mp-ecmp-cmd
question: "Add a default route that spreads traffic over 192.168.1.1 and 192.168.2.1 equally."
accept:
  - "ip route add default nexthop via 192.168.1.1 nexthop via 192.168.2.1"
pattern: '^(sudo )?ip (-4 )?r(oute|o|)? (add|a|replace) default nexthop via 192\.168\.1\.1( dev \S+)?( weight 1)? nexthop via 192\.168\.2\.1( dev \S+)?( weight 1)?$'
explain: "Each `nexthop` starts one next hop; without `weight` each gets 1."
```

```command
id: mp-get-cmd
question: "Ask which path a TCP flow from port 40000 to 203.0.113.9 port 443 would take."
accept:
  - "ip route get 203.0.113.9 ipproto tcp sport 40000 dport 443"
pattern: '^(sudo )?ip (-4 )?r(oute|o|)? g(et)? (to )?203\.0\.113\.9( ipproto tcp| sport 40000| dport 443){3}$'
explain: "`ip route get` hashes the fields it is given, as the kernel would for such a packet."
```

## Practice

```task
id: mp-ecmp
title: Both uplinks at once
goal: |
  The host `ec` has two uplinks, to `ea` (`192.168.91.1`) and `eb` (`192.168.92.1`), and its default route uses only `ea`. Make the default route spread traffic over both gateways equally.
setup: |
  for n in ec ea eb; do sudo ip netns delete $n 2>/dev/null; done
  for n in ec ea eb; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n ec link add eth0 type veth peer name eth0 netns ea
  sudo ip -n ec link add eth1 type veth peer name eth0 netns eb
  sudo ip -n ec addr add 192.168.91.10/24 dev eth0; sudo ip -n ec link set eth0 up
  sudo ip -n ec addr add 192.168.92.10/24 dev eth1; sudo ip -n ec link set eth1 up
  sudo ip -n ea addr add 192.168.91.1/24 dev eth0; sudo ip -n ea link set eth0 up
  sudo ip -n eb addr add 192.168.92.1/24 dev eth0; sudo ip -n eb link set eth0 up
  for g in ea eb; do sudo ip -n $g addr add 203.0.113.0/24 dev lo; done
  sudo ip -n ec route add default via 192.168.91.1
hints:
  - 'A route with more than one next hop lists each after `nexthop`.'
  - '`ip route replace` swaps the default route for the new one in one step.'
  - '`sudo ip -n ec route replace default nexthop via 192.168.91.1 nexthop via 192.168.92.1`.'
checks:
  - name: the default route goes through both gateways
    run: |
      sudo ip -n ec route show default | grep -o 'via [0-9.]*' | sort | tr '\n' ' ' | sed 's/ $//'
    expect: via 192.168.91.1 via 192.168.92.1
  - name: destinations spread over both
    run: |
      for d in $(seq 1 40); do sudo ip -n ec route get 203.0.113.$d; done | grep -o 'via [0-9.]*' | sort -u | wc -l | tr -d ' '
    expect: "2"
  - name: the two have equal weights
    run: |
      sudo ip -n ec route show default | grep -o 'weight [0-9]*' | sort -u | wc -l | tr -d ' '
    expect: "1"
  - name: ec reaches 203.0.113.9
    run: |
      sudo ip netns exec ec ping -c 1 -w 5 203.0.113.9 > /dev/null 2>&1 && echo "203.0.113.9 answers" || echo "203.0.113.9 does not answer"
    expect: 203.0.113.9 answers
solution: |
  sudo ip -n ec route replace default nexthop via 192.168.91.1 nexthop via 192.168.92.1
```

```task
id: mp-weight
title: A faster link
goal: |
  The host `wt` spreads its default route equally over `wa` (`192.168.93.1`) and `wb` (`192.168.94.1`). The link to `wa` is three times as fast. Make the default route send three flows through `wa` for every one through `wb`.
setup: |
  for n in wt wa wb; do sudo ip netns delete $n 2>/dev/null; done
  for n in wt wa wb; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n wt link add eth0 type veth peer name eth0 netns wa
  sudo ip -n wt link add eth1 type veth peer name eth0 netns wb
  sudo ip -n wt addr add 192.168.93.10/24 dev eth0; sudo ip -n wt link set eth0 up
  sudo ip -n wt addr add 192.168.94.10/24 dev eth1; sudo ip -n wt link set eth1 up
  sudo ip -n wa addr add 192.168.93.1/24 dev eth0; sudo ip -n wa link set eth0 up
  sudo ip -n wb addr add 192.168.94.1/24 dev eth0; sudo ip -n wb link set eth0 up
  for g in wa wb; do sudo ip -n $g addr add 203.0.113.9/32 dev lo; done
  sudo ip -n wt route add default nexthop via 192.168.93.1 nexthop via 192.168.94.1
hints:
  - 'Each `nexthop` takes a `weight`.'
  - 'Three to one: `weight 3` for `wa`, `weight 1` for `wb`.'
  - '`sudo ip -n wt route replace default nexthop via 192.168.93.1 weight 3 nexthop via 192.168.94.1 weight 1`.'
checks:
  - name: wa has three times wb's weight
    run: |
      sudo ip -n wt route show default | awk '/via/ {for (i = 1; i < NF; i++) {if ($i == "via") g = $(i+1); if ($i == "weight") w[g] = $(i+1)}} END {a = w["192.168.93.1"]; b = w["192.168.94.1"]; print (a != "" && b != "" && a == 3 * b) ? "three to one" : "not three to one"}'
    expect: three to one
  - name: wt reaches 203.0.113.9
    run: |
      sudo ip netns exec wt ping -c 1 -w 5 203.0.113.9 > /dev/null 2>&1 && echo "203.0.113.9 answers" || echo "203.0.113.9 does not answer"
    expect: 203.0.113.9 answers
solution: |
  sudo ip -n wt route replace default nexthop via 192.168.93.1 weight 3 nexthop via 192.168.94.1 weight 1
```

```task
id: mp-hash
title: One server, many connections
goal: |
  The host `bs` sends backups to one server, 203.0.113.9, over a multipath default route through `ba` and `bb`. Every connection takes the same path, and the other link sits idle. Make the kernel spread connections to one address over both paths.
setup: |
  for n in bs ba bb; do sudo ip netns delete $n 2>/dev/null; done
  for n in bs ba bb; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n bs link add eth0 type veth peer name eth0 netns ba
  sudo ip -n bs link add eth1 type veth peer name eth0 netns bb
  sudo ip -n bs addr add 192.168.95.10/24 dev eth0; sudo ip -n bs link set eth0 up
  sudo ip -n bs addr add 192.168.96.10/24 dev eth1; sudo ip -n bs link set eth1 up
  sudo ip -n ba addr add 192.168.95.1/24 dev eth0; sudo ip -n ba link set eth0 up
  sudo ip -n bb addr add 192.168.96.1/24 dev eth0; sudo ip -n bb link set eth0 up
  sudo ip -n bs route add default nexthop via 192.168.95.1 nexthop via 192.168.96.1
  sudo ip netns exec bs sysctl -qw net.ipv4.fib_multipath_hash_policy=0
hints:
  - '`for p in $(seq 1000 1015); do sudo ip -n bs route get 203.0.113.9 ipproto tcp sport $p dport 22; done` shows one path for every flow.'
  - 'The hash covers only the two addresses. A policy that adds the ports gives each connection its own hash.'
  - '`sudo ip netns exec bs sysctl -w net.ipv4.fib_multipath_hash_policy=1`.'
checks:
  - name: connections to 203.0.113.9 use both paths
    run: |
      for p in $(seq 1000 1039); do sudo ip -n bs route get 203.0.113.9 ipproto tcp sport $p dport 22; done | grep -o 'via [0-9.]*' | sort -u | wc -l | tr -d ' '
    expect: "2"
  - name: the default route still has both gateways
    run: |
      sudo ip -n bs route show default | grep -o 'via [0-9.]*' | sort | tr '\n' ' ' | sed 's/ $//'
    expect: via 192.168.95.1 via 192.168.96.1
solution: |
  sudo ip netns exec bs sysctl -w net.ipv4.fib_multipath_hash_policy=1
```
