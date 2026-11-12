---
id: ospf
title: "OSPF"
summary: "Let routers find their routes themselves: run OSPF with FRR between four routers in two areas, read the neighbours, the link-state database and the routes it builds with `vtysh`, steer traffic with link costs, and watch it route around a broken link and a silent router."
minutes: 45
objectives:
  - Start FRR's `ospfd` for a router, and configure OSPF on its interfaces from a configuration file
  - Read the neighbours, the link-state database and the routes OSPF learns with `vtysh`
  - Tell the routes OSPF installs in the kernel from the cost it computes
  - Steer traffic with `ip ospf cost`, and say how OSPF notices a failure on the link and a silent neighbour
  - Split a network into areas, summarise an area, make it a stub area, and bring in routes from outside OSPF
  - Save a running FRR configuration with `write memory`
sources:
  - title: "RFC 2328: OSPF Version 2"
    url: https://www.rfc-editor.org/rfc/rfc2328
  - title: "FRR: OSPFv2"
    url: https://docs.frrouting.org/en/latest/ospfd.html
  - title: "FRR: Basic setup"
    url: https://docs.frrouting.org/en/latest/setup.html
  - title: "FRR: VTY shell"
    url: https://docs.frrouting.org/en/latest/vtysh.html
resources:
  - title: "FRR: Bidirectional Forwarding Detection"
    url: https://docs.frrouting.org/en/latest/bfd.html
    kind: reference
    note: "How `bfdd` notices a dead neighbour in well under a second, and how OSPF uses it."
  - title: "RFC 3101: The OSPF Not-So-Stubby Area (NSSA) Option"
    url: https://www.rfc-editor.org/rfc/rfc3101
    kind: reference
    note: "The stub area that may still bring in routes from outside OSPF."
---

## Routes nobody types

Static routes work until something changes: a link breaks, a router is added, and someone has to edit every router by hand. A **routing protocol** lets routers tell each other what they can reach, and work out their routes themselves. **OSPF**, Open Shortest Path First, is the one used inside most networks of one organisation.

OSPF is a **link-state** protocol. Each router finds its **neighbours** by sending **hello** packets on its links. It then describes its own links, each with a **cost**, in a **link-state advertisement**, an LSA, and floods it to every router. Every router keeps all the LSAs in its **link-state database**, so every router has the same map of the network, and each runs Dijkstra's shortest-path algorithm, **SPF**, over that map to find the cheapest path to every network. A large network is split into **areas**: routers keep the full map of their own area only, and area 0, the **backbone**, joins the others.

This lesson builds four routers in two areas, and two hosts:

```figure ospf-areas
The lab of the OSPF lesson: four routers in two areas, and two hosts. Area 0, the backbone, holds r1, r2 and r3 in a triangle: r1 and r2 share 10.0.12.0/24, r1 and r3 share 10.0.13.0/24, and r2 and r3 share 10.0.23.0/24. The host h1, 10.1.0.10, hangs off r1 on 10.1.0.0/24, a passive interface where r1 sends no hellos. Area 1 holds r4, linked to r3 on 10.0.34.0/24, and the host h4, 10.4.0.10, on 10.4.0.0/24, passive on r4. Each router's ID is its loopback address, 10.255.0.1 to 10.255.0.4, and every link costs 10. r3 is the area border router: eth1 and eth2 are in area 0, eth4 in area 1. Router and network LSAs stay inside their own area; r3 sends each area summary LSAs of the other's networks.
```

## The lab

Six namespaces, and their links. In each router, `ethN` is the link to `rN`, so `r1`'s `eth3` leads to `r3`:

```console runnable
$ for n in r1 r2 r3 r4 h1 h4; do sudo ip netns add $n; sudo ip -n $n link set lo up; done

$ sudo ip -n r1 link add eth2 type veth peer name eth1 netns r2; sudo ip -n r1 link add eth3 type veth peer name eth1 netns r3

$ sudo ip -n r2 link add eth3 type veth peer name eth2 netns r3; sudo ip -n r3 link add eth4 type veth peer name eth3 netns r4

$ sudo ip -n h1 link add eth0 type veth peer name eth0 netns r1; sudo ip -n h4 link add eth0 type veth peer name eth0 netns r4
```

The addresses, read from a list: `while read` takes one line at a time into three variables:

```console runnable
$ while read ns dev addr; do sudo ip -n $ns addr add $addr dev $dev; sudo ip -n $ns link set $dev up; done <<'EOF'
> r1 eth2 10.0.12.1/24
> r2 eth1 10.0.12.2/24
> r1 eth3 10.0.13.1/24
> r3 eth1 10.0.13.3/24
> r2 eth3 10.0.23.2/24
> r3 eth2 10.0.23.3/24
> r3 eth4 10.0.34.3/24
> r4 eth3 10.0.34.4/24
> r1 eth0 10.1.0.1/24
> h1 eth0 10.1.0.10/24
> r4 eth0 10.4.0.1/24
> h4 eth0 10.4.0.10/24
> EOF

$ for i in 1 2 3 4; do sudo ip -n r$i addr add 10.255.0.$i/32 dev lo; done

$ sudo ip -n h1 route add default via 10.1.0.1; sudo ip -n h4 route add default via 10.4.0.1

$ sudo ip netns exec h1 ping -c 1 -W 1 10.4.0.10
PING 10.4.0.10 (10.4.0.10) 56(84) bytes of data.
From 10.1.0.1 icmp_seq=1 Destination Net Unreachable

--- 10.4.0.10 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
```

Each router has an address of its own on `lo`, 10.255.0.N: a **loopback address** belongs to the router rather than to one link, so it stays reachable while any path to the router works, and OSPF takes it as the router's ID. The routers forward, since IPv4 forwarding in these namespaces was copied from the first one, but `r1` knows only its own networks, so it answers `h1` with Net Unreachable.

## FRR with OSPF

On a router of its own, FRR runs as the `frr` service, and `/etc/frr/daemons` says which protocol daemons it starts:

```console runnable
$ sudo grep -E '^(ospfd|bgpd)=' /etc/frr/daemons
bgpd=no
ospfd=no
```

On such a router you would set `ospfd=yes` and restart the service. Here, start the daemons in each router's namespace by hand, as in the IPv6 lesson, with `ospfd` beside `mgmtd` and `zebra`, and give `vtysh` an empty pair of files for each instance:

```console runnable
$ for i in 1 2 3 4; do sudo install -d -o frr -g frr /run/frr/r$i; for d in mgmtd zebra ospfd; do sudo ip netns exec r$i /usr/lib/frr/$d -d -N r$i --limit-fds 1024; done; done

$ for i in 1 2 3 4; do mkdir -p ~/frr/r$i; touch ~/frr/r$i/vtysh.conf ~/frr/r$i/frr.conf; done
```

FRR's configuration is a text file in the same language you type at the `vtysh` prompt, the format of `/etc/frr/frr.conf`. Write `r1`'s:

```console runnable
$ cat > ~/frr/r1.conf <<'EOF'
> router ospf
>  ospf router-id 10.255.0.1
> !
> interface eth2
>  ip ospf hello-interval 1
>  ip ospf dead-interval 4
>  ip ospf area 0
> !
> interface eth3
>  ip ospf hello-interval 1
>  ip ospf dead-interval 4
>  ip ospf area 0
> !
> interface eth0
>  ip ospf passive
>  ip ospf area 0
> !
> interface lo
>  ip ospf area 0
> EOF
```

- **`router ospf`** starts the OSPF process, and **`ospf router-id`** names the router. Without it FRR takes the highest loopback address, which is the same here, but a fixed ID does not change when addresses do. Two routers with one ID break OSPF.
- **`ip ospf area 0`** runs OSPF on the interface, in area 0, and advertises its network. Older configurations put `network 10.0.12.0/24 area 0` under `router ospf` instead, which does the same for every interface with an address in that range.
- **`ip ospf hello-interval 1`** sends a hello every second, and **`ip ospf dead-interval 4`** gives up on a neighbour four seconds after its last hello. The defaults are 10 and 40 seconds; short timers make this lab quick. Both ends of a link must agree on them. They come before the area line, because on Ethernet an interface waits one dead interval before it takes part, and the area line starts that wait.
- **`ip ospf passive`** advertises the network on `eth0` but sends no hellos there. Only hosts live on that link, and a passive interface keeps anyone there from joining the routing.
- **`lo`** in area 0 advertises the loopback address.
- `!` lines are comments, used as separators.

The other three routers are the same, with their own interfaces, IDs and areas; `r3`'s `eth4` and all of `r4` are in area 1:

```console runnable
$ cat > ~/frr/r2.conf <<'EOF'
> router ospf
>  ospf router-id 10.255.0.2
> !
> interface eth1
>  ip ospf hello-interval 1
>  ip ospf dead-interval 4
>  ip ospf area 0
> !
> interface eth3
>  ip ospf hello-interval 1
>  ip ospf dead-interval 4
>  ip ospf area 0
> !
> interface lo
>  ip ospf area 0
> EOF

$ cat > ~/frr/r3.conf <<'EOF'
> router ospf
>  ospf router-id 10.255.0.3
> !
> interface eth1
>  ip ospf hello-interval 1
>  ip ospf dead-interval 4
>  ip ospf area 0
> !
> interface eth2
>  ip ospf hello-interval 1
>  ip ospf dead-interval 4
>  ip ospf area 0
> !
> interface eth4
>  ip ospf hello-interval 1
>  ip ospf dead-interval 4
>  ip ospf area 1
> !
> interface lo
>  ip ospf area 0
> EOF

$ cat > ~/frr/r4.conf <<'EOF'
> router ospf
>  ospf router-id 10.255.0.4
> !
> interface eth3
>  ip ospf hello-interval 1
>  ip ospf dead-interval 4
>  ip ospf area 1
> !
> interface eth0
>  ip ospf passive
>  ip ospf area 1
> !
> interface lo
>  ip ospf area 1
> EOF
```

`vtysh -f` sends a file to the daemons, each taking the lines that are its own. Send `r1`'s, then the others' straight after, so the four routers start OSPF together:

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -f ~/frr/r1.conf
[51129|mgmtd] sending configuration
[51130|zebra] sending configuration
[51133|ospfd] sending configuration
Waiting for children to finish applying config...
[51130|zebra] done
[51129|mgmtd] done
[51133|ospfd] done

$ for r in r2 r3 r4; do sudo vtysh -N $r --config_dir ~/frr -f ~/frr/$r.conf > /dev/null; done
[51166|zebra] done
[51165|mgmtd] done
[51169|ospfd] done
[51193|zebra] done
[51192|mgmtd] done
[51196|ospfd] done
[51220|zebra] done
[51219|mgmtd] done
[51223|ospfd] done
```

Each line names a daemon by its process ID and name: `mgmtd`, `zebra` and `ospfd` were each sent the file, `vtysh` waited for them, and each says `done`. The `done` lines come on the error output, so they still show for the other three routers, whose normal output went to `/dev/null`.

Give OSPF a few seconds, by trying `h4` once a second until it answers, for 30 seconds at most, then three seconds more for the last routes to settle:

```console runnable
$ for i in $(seq 30); do sudo ip netns exec h1 ping -c 1 -W 1 10.4.0.10 > /dev/null && break; sleep 1; done; sleep 3

$ sudo ip netns exec h1 ping -c 1 10.4.0.10
PING 10.4.0.10 (10.4.0.10) 56(84) bytes of data.
64 bytes from 10.4.0.10: icmp_seq=1 ttl=61 time=0.066 ms

--- 10.4.0.10 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.066/0.066/0.066/0.000 ms
```

Nobody typed a route, and `h1` reaches `h4` three routers away: `ttl=61`.

## Neighbours

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'show ip ospf neighbor'

Neighbor ID     Pri State           Up Time         Dead Time Address         Interface                        RXmtL RqstL DBsmL
10.255.0.2        1 Full/DR         8.507s             3.501s 10.0.12.2       eth2:10.0.12.1                       2     0     0
10.255.0.3        1 Full/DR         8.472s             3.537s 10.0.13.3       eth3:10.0.13.1                       0     0     0
```

One line per neighbour:

- `Neighbor ID` is the neighbour's router ID, and `Address` its address on the shared link. `Interface` is `r1`'s own interface and address on that link.
- `Pri` is its priority in the election below, 1 by default.
- `State` is how far the two routers have got. They see each other's hellos, **2-Way**; agree who leads the exchange, **ExStart**; swap lists of the LSAs they hold, **Exchange**; ask for the ones they lack, **Loading**; and are **Full** when their databases match. Full is the state to see.
- After the slash, the neighbour's role on that link. On a link that can hold many routers, such as Ethernet, the routers elect a **designated router**, **DR**, and a **backup**, **BDR**: every router keeps a full adjacency with those two only, and the DR speaks for the link. Of the routers on the link when the election runs, the highest priority wins, then the highest router ID, so `r2` is the DR on 10.0.12.0/24 and `r3` on 10.0.13.0/24, and `r1` is the backup on both. A router that arrives later does not take over, whatever its ID: a router alone on a link when its wait ends becomes DR, and stays DR. A priority of 0 never becomes DR.
- `Up Time` is how long the neighbour has been in this state, and `Dead Time` counts down to the moment it is declared dead; each hello starts it again from 4 seconds.
- `RXmtL`, `RqstL` and `DBsmL` are LSAs waiting to be acknowledged, requested and still to describe. They stay near 0 once the databases match.

Each OSPF interface has its settings and its state:

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'show ip ospf interface eth2'
eth2 is up
  ifindex 11, MTU 1500 bytes, BW 10000 Mbit <UP,LOWER_UP,BROADCAST,RUNNING,MULTICAST>
  Internet Address 10.0.12.1/24, Broadcast 10.0.12.255, Area 0.0.0.0
  MTU mismatch detection: enabled
  Router ID 10.255.0.1, Network Type BROADCAST, Cost: 10
  Transmit Delay is 1 sec, State Backup, Priority 1
  Designated Router (ID) 10.255.0.2 Interface Address 10.0.12.2/24
  Backup Designated Router (ID) 10.255.0.1, Interface Address 10.0.12.1
  Multicast group memberships: OSPFAllRouters OSPFDesignatedRouters
  Timer intervals configured, Hello 1s, Dead 4s, Wait 4s, Retransmit 5
    Hello due in 0.265s
  Neighbor Count is 1, Adjacent neighbor count is 1
  Graceful Restart hello delay: 10s
  LSA retransmissions: 1
```

`BW` is the speed zebra read from the interface, 10 000 Mbit/s for a veth; `Area 0.0.0.0` is area 0, written as an address, as OSPF writes areas. `Network Type BROADCAST` is OSPF's name for a link with a DR, and `Cost: 10` what this link adds to a path. `State Backup` is `r1`'s own role on the link, and the DR and backup follow with their IDs and addresses. `Multicast group memberships`: OSPF talks to 224.0.0.5, every OSPF router, and 224.0.0.6, the DR and backup. `MTU mismatch detection` makes neighbours compare their MTUs, which must match. `Transmit Delay` is the second added to an LSA's age as it leaves. Then the timers: `Wait` is the dead interval again, the wait before an election, `Retransmit` how many seconds to wait before an LSA is sent again, and `Hello due in` the time to the next hello. `Neighbor Count` is the neighbours seen on the link and `Adjacent neighbor count` those that are Full. `Graceful Restart hello delay` is for a router that restarts without dropping its routes, and `LSA retransmissions` counts LSAs sent again on this link.

## The link-state database

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'show ip ospf database'

       OSPF Router with ID (10.255.0.1)

                Router Link States (Area 0.0.0.0)

Link ID         ADV Router      Age  Seq#       CkSum  Link count
10.255.0.1     10.255.0.1         8 0x8000000a 0x531d 4
10.255.0.2     10.255.0.2         9 0x80000008 0x2658 3
10.255.0.3     10.255.0.3         9 0x80000007 0xe7b4 3

                Net Link States (Area 0.0.0.0)

Link ID         ADV Router      Age  Seq#       CkSum
10.0.12.2      10.255.0.2         9 0x80000001 0xda44
10.0.13.3      10.255.0.3         9 0x80000001 0xcd4d
10.0.23.3      10.255.0.3         4 0x80000001 0x69a6

                Summary Link States (Area 0.0.0.0)

Link ID         ADV Router      Age  Seq#       CkSum  Route
10.0.34.0      10.255.0.3        12 0x80000001 0x69b0 10.0.34.0/24
10.4.0.0       10.255.0.3         4 0x80000001 0x1519 10.4.0.0/24
10.255.0.4     10.255.0.3         4 0x80000001 0xb87f 10.255.0.4/32
```

This is the map, the same in every router of area 0. Three kinds of LSA:

- **Router Link States**, type 1: one per router of the area, from the router itself, listing its links. `Link count` is how many: four for `r1`, its two links to routers, its LAN and its loopback.
- **Net Link States**, type 2: one per Ethernet link with a DR, from that DR, listing the routers on the link. `Link ID` is the DR's address on it.
- **Summary Link States**, type 3: networks from another area, from the router at the border, `r3`. `Route` is the network.

`ADV Router` is the router that made the LSA; `Age` its age in seconds, renewed by its maker every 30 minutes and thrown away at 60 if it is not; `Seq#` its version, higher for newer; and `CkSum` a checksum, to spot damage. One router's own LSA, in full:

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'show ip ospf database router 10.255.0.1'

       OSPF Router with ID (10.255.0.1)


                Router Link States (Area 0.0.0.0)

  LS age: 8
  Options: 0x2  : *|-|-|-|-|-|E|-
  LS Flags: 0x3
  Flags: 0x0
  LS Type: router-LSA
  Link State ID: 10.255.0.1
  Advertising Router: 10.255.0.1
  LS Seq Number: 8000000a
  Checksum: 0x531d
  Length: 72

   Number of Links: 4

    Link connected to: a Transit Network
     (Link ID) Designated Router address: 10.0.12.2
     (Link Data) Router Interface address: 10.0.12.1
      Number of TOS metrics: 0
       TOS 0 Metric: 10

    Link connected to: a Transit Network
     (Link ID) Designated Router address: 10.0.13.3
     (Link Data) Router Interface address: 10.0.13.1
      Number of TOS metrics: 0
       TOS 0 Metric: 10

    Link connected to: Stub Network
     (Link ID) Net: 10.1.0.0
     (Link Data) Network Mask: 255.255.255.0
      Number of TOS metrics: 0
       TOS 0 Metric: 10

    Link connected to: Stub Network
     (Link ID) Net: 10.255.0.1
     (Link Data) Network Mask: 255.255.255.255
      Number of TOS metrics: 0
       TOS 0 Metric: 0
```

The header repeats the database's columns, with the LSA's `Length` in bytes. `Options` shows `E`: the router's area takes external routes, which a stub area, below, does not. `Flags: 0x0` says `r1` is neither a border router nor a boundary router, both below, which set bits here; `LS Flags` is FRR's own bookkeeping. Then `r1`'s four links: two links to a **Transit Network**, a link where other routers are, whose `Link ID` is its DR's address and `Link Data` `r1`'s own; and two links to a **Stub Network**, a network no other router is on, here the LAN and the loopback, given as network and mask. `TOS 0 Metric` is each link's cost; OSPF once allowed a cost per type of service, and `Number of TOS metrics: 0` says there are none of those. Every router's SPF reads these and builds the same tree.

## The routes

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'show ip route ospf'
Codes: K - kernel route, C - connected, L - local, S - static,
       R - RIP, O - OSPF, I - IS-IS, B - BGP, E - EIGRP, N - NHRP,
       T - Table, v - VNC, V - VNC-Direct, A - Babel, F - PBR,
       f - OpenFabric, t - Table-Direct,
       > - selected route, * - FIB route, q - queued, r - rejected, b - backup
       t - trapped, o - offload failure

IPv4 unicast VRF default:
O   10.0.12.0/24 [110/10] is directly connected, eth2, weight 1, 00:00:09
O   10.0.13.0/24 [110/10] is directly connected, eth3, weight 1, 00:00:13
O>* 10.0.23.0/24 [110/20] via 10.0.12.2, eth2, weight 1, 00:00:04
  *                       via 10.0.13.3, eth3, weight 1, 00:00:04
O>* 10.0.34.0/24 [110/20] via 10.0.13.3, eth3, weight 1, 00:00:04
O   10.1.0.0/24 [110/10] is directly connected, eth0, weight 1, 00:00:13
O>* 10.4.0.0/24 [110/30] via 10.0.13.3, eth3, weight 1, 00:00:04
O   10.255.0.1/32 [110/0] is directly connected, lo, weight 1, 00:00:13
O>* 10.255.0.2/32 [110/10] via 10.0.12.2, eth2, weight 1, 00:00:04
O>* 10.255.0.3/32 [110/10] via 10.0.13.3, eth3, weight 1, 00:00:04
O>* 10.255.0.4/32 [110/20] via 10.0.13.3, eth3, weight 1, 00:00:04
```

zebra's table of the routes from OSPF, the `O` lines, after a legend of every code. `>` marks the route chosen for a network and `*` one in the kernel. `[110/20]` is the **administrative distance**, 110 for OSPF, which ranks routes from different sources (0 for a connected network, 1 for a static route, 20 for routes from another network over BGP), and the **cost**, 20, two links of 10. The networks `r1` is on are known to OSPF too, `is directly connected`, but the connected route wins, so they have no `>`. 10.0.23.0/24 costs 20 through `r2` and through `r3`, so it has two next hops: OSPF uses equal-cost paths together. `weight 1` is a next hop's share of a multipath route, and the time at the end is how long the route has been there. The kernel:

```console runnable
$ sudo ip -n r1 route
10.0.12.0/24 dev eth2 proto kernel scope link src 10.0.12.1
10.0.13.0/24 dev eth3 proto kernel scope link src 10.0.13.1
10.0.23.0/24 nhid 25 proto ospf metric 20
	nexthop via 10.0.13.3 dev eth3 weight 1
	nexthop via 10.0.12.2 dev eth2 weight 1
10.0.34.0/24 nhid 21 via 10.0.13.3 dev eth3 proto ospf metric 20
10.1.0.0/24 dev eth0 proto kernel scope link src 10.1.0.1
10.4.0.0/24 nhid 21 via 10.0.13.3 dev eth3 proto ospf metric 20
10.255.0.2 nhid 26 via 10.0.12.2 dev eth2 proto ospf metric 20
10.255.0.3 nhid 21 via 10.0.13.3 dev eth3 proto ospf metric 20
10.255.0.4 nhid 21 via 10.0.13.3 dev eth3 proto ospf metric 20
```

**`proto ospf`** marks routes zebra installed for OSPF. The **`metric 20`** on every one is not the OSPF cost: zebra installs every route it has with metric 20, and the cost lives in FRR. `nhid` is a nexthop object, as in the multipath lesson, and 10.0.23.0/24 is a multipath route. The path to `h4`:

```console runnable
$ sudo ip netns exec h1 traceroute -n -q 1 10.4.0.10
traceroute to 10.4.0.10 (10.4.0.10), 30 hops max, 60 byte packets
 1  10.1.0.1  0.050 ms
 2  10.0.13.3  0.061 ms
 3  10.0.34.4  0.034 ms
 4  10.4.0.10  0.060 ms
```

## Cost

A path costs the sum of the costs of the interfaces it leaves by. FRR works out an interface's cost by dividing a **reference bandwidth** by the interface's speed. Set the reference to 1 000 000 Mbit/s on `r1`, and its 10 000 Mbit/s links cost 100:

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'configure terminal' -c 'router ospf' -c 'auto-cost reference-bandwidth 1000000'

$ sudo vtysh -N r1 --config_dir ~/frr -c 'show ip ospf interface eth3' | grep Cost
  Router ID 10.255.0.1, Network Type BROADCAST, Cost: 100

$ sudo vtysh -N r1 --config_dir ~/frr -c 'configure terminal' -c 'router ospf' -c 'no auto-cost reference-bandwidth'
% OSPF: Reference bandwidth is changed.
        Please ensure reference bandwidth is consistent across all routers
```

Fast links all cost 1 with a reference that is too small, so networks set one larger than their fastest link, and the same on every router, as the message says. Or set a link's cost by hand. Make the direct link from `r1` to `r3` cost 100, and traffic for `h4` goes round by `r2`, cost 30:

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'configure terminal' -c 'interface eth3' -c 'ip ospf cost 100'

$ sleep 2; sudo ip -n r1 route get 10.4.0.10
10.4.0.10 via 10.0.12.2 dev eth2 src 10.0.12.1 uid 0
    cache

$ sudo ip netns exec h1 traceroute -n -q 1 10.4.0.10
traceroute to 10.4.0.10 (10.4.0.10), 30 hops max, 60 byte packets
 1  10.1.0.1  0.416 ms
 2  10.0.12.2  0.324 ms
 3  10.0.13.3  0.239 ms
 4  10.0.34.4  0.193 ms
 5  10.4.0.10  0.144 ms

$ sudo vtysh -N r1 --config_dir ~/frr -c 'configure terminal' -c 'interface eth3' -c 'no ip ospf cost'
```

A cost is set on the way out. `r3` still sends replies to `h1` straight to `r1`, at cost 10, so the two directions take different paths, which is normal and works. The third hop shows it: `r3` answered from 10.0.13.3, the address of the interface its reply left by, on the direct link, though the probe came in from `r2`.

## Failures

When a link loses its carrier, both ends know at once, and OSPF changes its routes within a moment:

```console runnable
$ sudo ip -n r3 link set eth1 down; sleep 1

$ sudo ip -n r1 route get 10.4.0.10
10.4.0.10 via 10.0.12.2 dev eth2 src 10.0.12.1 uid 0
    cache

$ sudo ip -n r3 link set eth1 up

$ for i in $(seq 30); do sudo vtysh -N r1 --config_dir ~/frr -c 'show ip ospf neighbor' | grep -q '^10.255.0.3 .*Full' && break; sleep 1; done; sleep 2
```

The last command waits until `r3` is a full neighbour of `r1` again. A router can also go quiet with its links up: its routing process hangs, or the fault is in a switch between the two. Then only the missing hellos tell. Stop `r2`'s `ospfd` with the STOP signal, which freezes a process without ending it; its process ID is in its pid file:

```console runnable
$ sudo kill -STOP $(sudo cat /run/frr/r2/ospfd.pid)

$ sleep 2; sudo vtysh -N r1 --config_dir ~/frr -c 'show ip ospf neighbor'

Neighbor ID     Pri State           Up Time         Dead Time Address         Interface                        RXmtL RqstL DBsmL
10.255.0.2        1 Full/DR         22.189s            1.835s 10.0.12.2       eth2:10.0.12.1                       1     0     0
10.255.0.3        1 Full/DR         4.494s             3.514s 10.0.13.3       eth3:10.0.13.1                       2     0     0

$ sleep 3; sudo vtysh -N r1 --config_dir ~/frr -c 'show ip ospf neighbor'

Neighbor ID     Pri State           Up Time         Dead Time Address         Interface                        RXmtL RqstL DBsmL
10.255.0.3        1 Full/DR         7.628s             3.382s 10.0.13.3       eth3:10.0.13.1                       1     0     0

$ sudo ip -n r1 route get 10.255.0.2
RTNETLINK answers: Network is unreachable
```

Two seconds in, `r2` is still Full, its `Dead Time` running down; after the dead interval it is gone, and so is every route through it. `r2`'s kernel still forwards packets, but no router may count on a router that does not speak OSPF. With the default timers this takes 40 seconds. Networks that need to notice faster run **BFD**, FRR's `bfdd`, which checks a neighbour many times a second. Let `r2` go on, with the CONT signal, and wait for it:

```console runnable
$ sudo kill -CONT $(sudo cat /run/frr/r2/ospfd.pid)

$ for i in $(seq 30); do sudo ip -n r1 route get 10.255.0.2 > /dev/null 2>&1 && sudo ip -n r4 route get 10.255.0.2 > /dev/null 2>&1 && break; sleep 1; done

$ sudo ip -n r1 route get 10.255.0.2
10.255.0.2 via 10.0.12.2 dev eth2 src 10.0.12.1 uid 0
    cache
```

## Areas

Every router runs SPF over the whole database of its area, and floods every change in it. Areas keep that work small: a router at the border of two areas, an **area border router**, an **ABR**, holds both databases, and passes only summaries from one to the other.

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'show ip ospf border-routers'
============ OSPF router routing table =============
R    10.255.0.3            [10] area: 0.0.0.0, ABR
                           via 10.0.13.3, eth3
```

`r1` knows one border router, `r3`, at cost 10. Area 1's database, from `r4`:

```console runnable
$ sudo vtysh -N r4 --config_dir ~/frr -c 'show ip ospf database'

       OSPF Router with ID (10.255.0.4)

                Router Link States (Area 0.0.0.1)

Link ID         ADV Router      Age  Seq#       CkSum  Link count
10.255.0.3     10.255.0.3        32 0x80000005 0x5477 1
10.255.0.4     10.255.0.4        32 0x80000005 0x4e35 3

                Net Link States (Area 0.0.0.1)

Link ID         ADV Router      Age  Seq#       CkSum
10.0.34.4      10.255.0.4        32 0x80000001 0xf709

                Summary Link States (Area 0.0.0.1)

Link ID         ADV Router      Age  Seq#       CkSum  Route
10.0.12.0      10.255.0.3        28 0x80000001 0xc065 10.0.12.0/24
10.0.13.0      10.255.0.3        19 0x80000002 0x4fde 10.0.13.0/24
10.0.23.0      10.255.0.3        36 0x80000001 0xe242 10.0.23.0/24
10.1.0.0       10.255.0.3        10 0x80000006 0x2ffc 10.1.0.0/24
10.255.0.1     10.255.0.3        10 0x80000004 0xd067 10.255.0.1/32
10.255.0.2     10.255.0.3         1 0x80000003 0xc86f 10.255.0.2/32
10.255.0.3     10.255.0.3        36 0x80000001 0x5ee4 10.255.0.3/32
```

Router LSAs of `r3` and `r4` only, and area 0's networks as summaries from `r3`: `r4` cannot see the triangle, and a link flapping inside it changes a few summaries here, not `r4`'s map. Every area must touch area 0, and traffic between two other areas passes through it.

An ABR can also send one summary for many networks. **`area 1 range`** on `r3` sends 10.4.0.0/16 for every network of area 1 inside it:

```console runnable
$ sudo vtysh -N r3 --config_dir ~/frr -c 'configure terminal' -c 'router ospf' -c 'area 1 range 10.4.0.0/16'

$ for i in $(seq 30); do sudo ip -n r1 route | grep -q 10.4.0.0/16 && break; sleep 1; done

$ sudo ip -n r1 route | grep 10.4
10.4.0.0/16 nhid 21 via 10.0.13.3 dev eth3 proto ospf metric 20

$ sudo ip -n r3 route | grep 10.4
10.4.0.0/24 nhid 27 via 10.0.34.4 dev eth4 proto ospf metric 20
blackhole 10.4.0.0/16 proto ospf metric 20

$ sudo vtysh -N r3 --config_dir ~/frr -c 'configure terminal' -c 'router ospf' -c 'no area 1 range 10.4.0.0/16'
```

`r1` has the /16 in place of the /24. `r3` added a **blackhole** route for the /16: it still has the /24, the longer prefix, for the network that exists, and a packet for any other address in the range is dropped at `r3` instead of being sent back towards area 0 and round in a loop.

An area with one way out needs no details of the world beyond it. A **stub area** takes no routes from outside OSPF, and its ABR sends a default route into it instead; with **`no-summary`** on the ABR, it takes no summaries either, and the default route is all it gets. Every router of the area must agree that it is a stub:

```console runnable
$ sudo vtysh -N r3 --config_dir ~/frr -c 'configure terminal' -c 'router ospf' -c 'area 1 stub no-summary'

$ sudo vtysh -N r4 --config_dir ~/frr -c 'configure terminal' -c 'router ospf' -c 'area 1 stub'

$ for i in $(seq 30); do sudo ip -n r4 route | grep -q 10.1.0.0 || break; sleep 1; done; sleep 2

$ sudo ip -n r4 route
default nhid 15 via 10.0.34.3 dev eth3 proto ospf metric 20
10.0.34.0/24 dev eth3 proto kernel scope link src 10.0.34.4
10.4.0.0/24 dev eth0 proto kernel scope link src 10.4.0.1

$ sudo ip netns exec h4 ping -c 1 10.1.0.10
PING 10.1.0.10 (10.1.0.10) 56(84) bytes of data.
64 bytes from 10.1.0.10: icmp_seq=1 ttl=61 time=0.081 ms

--- 10.1.0.10 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.081/0.081/0.081/0.000 ms
```

`r4`'s table holds its own networks and a default route through `r3`, and `h4` still reaches `h1`. Turn the area back into a normal one, on both routers, and wait for the summaries:

```console runnable
$ sudo vtysh -N r3 --config_dir ~/frr -c 'configure terminal' -c 'router ospf' -c 'no area 1 stub no-summary' -c 'no area 1 stub'

$ sudo vtysh -N r4 --config_dir ~/frr -c 'configure terminal' -c 'router ospf' -c 'no area 1 stub'

$ for i in $(seq 30); do sudo ip -n r4 route | grep -q 10.1.0.0 && break; sleep 1; done
```

## Routes from outside OSPF

Routes OSPF did not learn itself, static routes, connected networks without OSPF, routes from BGP, come in as **external** routes, type 5 LSAs, flooded to every area but the stub ones. A router that brings them in is an **autonomous system boundary router**, an **ASBR**. The commonest is a default route, from the router that leads to the internet. `default-information originate` sends one if the router has a default route itself, and with `always` even if it has not:

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'configure terminal' -c 'router ospf' -c 'default-information originate always'

$ for i in $(seq 30); do sudo ip -n r4 route show default | grep -q ospf && break; sleep 1; done

$ sudo ip -n r4 route show default
default nhid 15 via 10.0.34.3 dev eth3 proto ospf metric 20

$ sudo vtysh -N r4 --config_dir ~/frr -c 'show ip ospf database external'

       OSPF Router with ID (10.255.0.4)

                AS External Link States

  LS age: 3
  Options: 0x2  : *|-|-|-|-|-|E|-
  LS Flags: 0x6
  LS Type: AS-external-LSA
  Link State ID: 0.0.0.0 (External Network Number)
  Advertising Router: 10.255.0.1
  LS Seq Number: 80000001
  Checksum: 0x8c3a
  Length: 36

  Network Mask: /0
        Metric Type: 2 (Larger than any link state path)
        TOS: 0
        Metric: 1
        Forward Address: 0.0.0.0
        External Route Tag: 0
```

`AS-external-LSA` from `r1`, for 0.0.0.0/0. `Metric Type: 2`, an **E2** route, keeps its cost, `Metric: 1`, the same everywhere, whatever the path inside the network costs; type 1 adds the inside cost. `Forward Address: 0.0.0.0` sends traffic to the router that made the LSA, and `External Route Tag` is a number routers may set and filter by. **`redistribute`** brings in other routes. Give `r4` a network without OSPF on a **dummy** interface, a device that only holds addresses, and bring in its connected networks:

```console runnable
$ sudo ip -n r4 link add d0 type dummy; sudo ip -n r4 addr add 172.16.4.1/24 dev d0; sudo ip -n r4 link set d0 up

$ sudo vtysh -N r4 --config_dir ~/frr -c 'configure terminal' -c 'router ospf' -c 'redistribute connected'

$ for i in $(seq 30); do sudo ip -n r1 route | grep -q 172.16.4.0 && break; sleep 1; done

$ sudo vtysh -N r1 --config_dir ~/frr -c 'show ip ospf route' | sed -n '/external/,$p'
============ OSPF external routing table ===========
N E2 172.16.4.0/24         [20/20] tag: 0
                           via 10.0.13.3, eth3

$ sudo vtysh -N r1 --config_dir ~/frr -c 'show ip ospf border-routers'
============ OSPF router routing table =============
R    10.255.0.3            [10] area: 0.0.0.0, ABR
                           via 10.0.13.3, eth3
R    10.255.0.4         IA [20] area: 0.0.0.0, ASBR
                           via 10.0.13.3, eth3
```

`N E2 172.16.4.0/24 [20/20]`: an E2 route whose external cost is 20, the default for redistributed routes, and whose path to the ASBR costs 20, used only to choose between two ASBRs. `r4` is now an `ASBR`, `IA`, in another area. `redistribute connected` brings in all of `r4`'s connected networks; the ones OSPF already has stay internal routes, which beat external ones. Networks usually filter what they redistribute with a `route-map`, as the BGP lesson does.

## Saving the configuration

Everything typed at `vtysh` lives in the daemons, and is gone when they stop. **`write memory`** saves the running configuration, the one `show running-config` prints, in one file, `frr.conf`, in the configuration directory, `/etc/frr` on a router and `~/frr/r1` here:

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'write memory'
Note: this version of vtysh never writes vtysh.conf

Warning: attempting direct configuration write without watchfrr.
File permissions and ownership may be incorrect, or write may fail.

Building Configuration...
Integrated configuration saved to /home/learner/frr/r1/frr.conf
[OK]

$ sudo cat ~/frr/r1/frr.conf
frr version 10.5.1
frr defaults traditional
hostname node1
!
interface eth0
 ip ospf area 0
 ip ospf passive
exit
!
interface eth2
 ip ospf area 0
 ip ospf dead-interval 4
 ip ospf hello-interval 1
exit
!
interface eth3
 ip ospf area 0
 ip ospf dead-interval 4
 ip ospf hello-interval 1
exit
!
interface lo
 ip ospf area 0
exit
!
router ospf
 ospf router-id 10.255.0.1
 default-information originate always
exit
!
```

Two notes first: `vtysh.conf`, `vtysh`'s own settings, is never written; and on a router the `frr` service's supervisor, `watchfrr`, does the writing, while here `vtysh` writes the file itself, owned by the user `frr`, so reading it takes `sudo`. The file it replaced is kept beside it as `frr.conf.sav`. Then the file: the FRR version that wrote it; `frr defaults traditional`, the set of defaults it assumes, the other being `datacenter`, with shorter timers; the machine's `hostname`, which every namespace shares; and what you configured, in the order FRR keeps it, the area line first, each section closed by `exit`. On a router, `frr.conf` is read when the service starts, and `sudo systemctl reload frr` applies a changed file to the running daemons.

## Cleaning up

```console runnable
$ for n in r1 r2 r3 r4 h1 h4; do sudo ip netns pids $n | xargs -r sudo kill; done

$ for n in r1 r2 r3 r4 h1 h4; do sudo ip netns delete $n; done; sudo rm -rf /run/frr/r1 /run/frr/r2 /run/frr/r3 /run/frr/r4; rm -rf ~/frr
```

## Mistakes

- **Timers that differ.** Routers with different hello or dead intervals on a link ignore each other's hellos, and never become neighbours. `show ip ospf interface` on both ends shows the timers.
- **Different areas on the two ends of a link.** The same: no neighbour. To move an interface to another area, remove the old area first: FRR says `Must remove previous area config before changing ospf area`.
- **Different MTUs.** The neighbours see each other, and stay in `ExStart` or `Exchange`, because each refuses the other's database description. Make the MTUs match.
- **A network with no area.** OSPF advertises only the networks of interfaces it runs on. Put a LAN's interface in an area, and make it passive.
- **Two routers with one router ID.** The second router's LSAs replace the first's. Set `ospf router-id` on every router.
- **Reading the kernel's `metric 20` as the OSPF cost.** zebra installs every route with metric 20; the cost is in `show ip route ospf`.
- **A stub on one end only.** Routers that disagree about a stub area do not become neighbours.
- **Changes that vanish at the next restart.** Save them with `write memory`, or put them in `frr.conf`.

## Check yourself

```quiz
id: ospf-flood
question: "What does an OSPF router send to every other router of its area?"
options:
  - text: "A description of its own links and their costs, from which each router computes its own routes"
    correct: true
  - "Its whole routing table, every 30 seconds"
  - "The routes it has chosen, with their next hops"
  - "Nothing; it talks to its neighbours only"
explain: "OSPF is link-state: routers flood LSAs describing their links, every router holds the same database, and each runs SPF over it."
```

```quiz
id: ospf-dr
question: "`show ip ospf neighbor` on `r1` shows `10.255.0.2  1 Full/DR`. What does it say?"
options:
  - text: "`r1` and `r2` have matching databases, and `r2` is the designated router of the link they share"
    correct: true
  - "`r2` is the default route of `r1`"
  - "`r2` is `r1`'s only neighbour"
  - "`r2` is the router that leads the whole area"
explain: "Full is the end of the database exchange. DR is a role on one link: the designated router, elected by priority, then router ID."
```

```quiz
id: ospf-dead
question: "A neighbour's `ospfd` hangs, and its links stay up. When does OSPF route around it?"
options:
  - text: "When the dead interval passes without a hello from it, 40 seconds by default"
    correct: true
  - "At once, as with a link that goes down"
  - "Never, while its links are up"
  - "When its LSAs are 60 minutes old"
explain: "Carrier loss is noticed at once; a silent neighbour only by its missing hellos. BFD notices faster."
```

```quiz
id: ospf-kernel-metric
question: "Every route `ip route` shows with `proto ospf` has `metric 20`. Why?"
options:
  - text: "zebra installs every route with metric 20; the OSPF cost is kept in FRR"
    correct: true
  - "Every path in the network costs 20"
  - "20 is OSPF's administrative distance"
  - "The kernel adds 20 to each OSPF cost"
explain: "`show ip route ospf` shows `[110/cost]`: the distance and the real cost."
```

```quiz
id: ospf-abr
question: "What does an area border router send from area 0 into area 1?"
options:
  - text: "Summary LSAs of area 0's networks, without its router and network LSAs"
    correct: true
  - "Every LSA of area 0, unchanged"
  - "Nothing; areas do not share routes"
  - "Only a default route, always"
explain: "Router and network LSAs stay in their area. The ABR advertises the networks behind it as type 3 summaries; in a stub area with `no-summary`, a default route only."
```

```quiz
id: ospf-passive
question: "What does `ip ospf passive` on a LAN interface do?"
options:
  - text: "Advertises the LAN's network, and sends no hellos on it"
    correct: true
  - "Stops advertising the LAN"
  - "Listens for routes on the LAN without sending any"
  - "Makes the router the DR of the LAN"
explain: "The network is in the router's LSA as a stub network; no router can become a neighbour there."
```

```quiz
id: ospf-exstart
question: "Two routers stay in `ExStart` or `Exchange` and never reach Full. What is the likeliest cause?"
options:
  - text: "Their interfaces have different MTUs"
    correct: true
  - "Their hello intervals differ"
  - "They are in different areas"
  - "One of them is passive"
explain: "With different timers or areas they never get past the hellos. Different MTUs stop them in the database exchange."
```

```command
id: ospf-neighbor-cmd
question: "Show the OSPF neighbours of the FRR instance `r1`, with `vtysh`."
accept:
  - "sudo vtysh -N r1 -c 'show ip ospf neighbor'"
pattern: '^(sudo )?vtysh -N r1 (--config_dir \S+ )?-c (''show ip ospf neighbor''|"show ip ospf neighbor")$'
explain: "`-N` names the instance, and `-c` runs one command."
```

```command
id: ospf-cost-cmd
question: "At `vtysh`'s prompt, inside `interface eth3`, what line makes the interface cost 50 to OSPF?"
accept:
  - "ip ospf cost 50"
pattern: '^ip ospf cost 50$'
explain: "A path costs the sum of the costs of the interfaces it leaves by."
```

## Practice

```task
id: ospf-timers
title: Two routers that ignore each other
goal: |
  `o1` and `o2` share 10.61.0.0/24, both run OSPF in area 0 on it, and are not neighbours. Make them neighbours, so `o1` learns `o2`'s loopback address, 10.255.6.2, through OSPF. Keep `o1`'s settings as they are.
setup: |
  for n in o1 o2; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill; done
  for n in o1 o2; do for i in $(seq 1 50); do [ -z "$(sudo ip netns pids $n 2>/dev/null)" ] && break; sleep 0.1; done; sudo ip netns delete $n 2>/dev/null; done
  sudo rm -rf /run/frr/o1 /run/frr/o2
  for n in o1 o2; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n o1 link add eth1 type veth peer name eth1 netns o2
  sudo ip -n o1 addr add 10.61.0.1/24 dev eth1; sudo ip -n o1 link set eth1 up
  sudo ip -n o2 addr add 10.61.0.2/24 dev eth1; sudo ip -n o2 link set eth1 up
  sudo ip -n o1 addr add 10.255.6.1/32 dev lo; sudo ip -n o2 addr add 10.255.6.2/32 dev lo
  for n in o1 o2; do sudo install -d -o frr -g frr /run/frr/$n; for d in mgmtd zebra ospfd; do sudo ip netns exec $n /usr/lib/frr/$d -d -N $n --limit-fds 1024; done; done
  sudo vtysh -N o1 -c 'configure terminal' -c 'router ospf' -c 'ospf router-id 10.255.6.1' -c 'interface eth1' -c 'ip ospf hello-interval 1' -c 'ip ospf dead-interval 4' -c 'ip ospf area 0' -c 'interface lo' -c 'ip ospf area 0' > /dev/null 2>&1
  sudo vtysh -N o2 -c 'configure terminal' -c 'router ospf' -c 'ospf router-id 10.255.6.2' -c 'interface eth1' -c 'ip ospf area 0' -c 'interface lo' -c 'ip ospf area 0' > /dev/null 2>&1
hints:
  - 'Compare the two ends: `sudo vtysh -N o1 -c ''show ip ospf interface eth1''` and the same for `o2`.'
  - 'Look at the `Timer intervals` line. Both ends must agree on the hello and dead intervals. `o2` came up with the default ones, so its `eth1` waits 40 seconds from the start of the task before it takes part.'
  - '`sudo vtysh -N o2 -c ''configure terminal'' -c ''interface eth1'' -c ''ip ospf hello-interval 1'' -c ''ip ospf dead-interval 4''`.'
checks:
  - name: o1 and o2 are full neighbours
    # o2's eth1 took part with the default dead interval, so it waits 40 s from the setup before an
    # election, and a solution typed sooner goes Full only then: the check waits that long
    run: |
      end=$(($(date +%s) + 50))
      while [ "$(date +%s)" -lt $end ]; do sudo vtysh -N o1 -c 'show ip ospf neighbor' 2>/dev/null | grep -q '^10.255.6.2 .*Full' && break; sleep 0.5; done
      sudo vtysh -N o1 -c 'show ip ospf neighbor' 2>/dev/null | grep -q '^10.255.6.2 .*Full' && echo "10.255.6.2 is a full neighbour" || echo "10.255.6.2 is not a full neighbour"
    expect: 10.255.6.2 is a full neighbour
    timeout: 60
  - name: o1 learns 10.255.6.2 through OSPF
    run: |
      for i in $(seq 1 60); do sudo ip -n o1 route show 10.255.6.2 | grep -q 'proto ospf' && break; sleep 0.5; done
      sudo ip -n o1 route show 10.255.6.2 | grep -o 'via 10.61.0.2 dev eth1 proto ospf' || echo "no OSPF route to 10.255.6.2"
    expect: via 10.61.0.2 dev eth1 proto ospf
  - name: o1 keeps its timers
    run: |
      sudo vtysh -N o1 -c 'show ip ospf interface eth1' 2>/dev/null | grep -o 'Hello 1s, Dead 4s' || echo "o1's timers changed"
    expect: Hello 1s, Dead 4s
solution: |
  sudo vtysh -N o2 -c 'configure terminal' -c 'interface eth1' -c 'ip ospf hello-interval 1' -c 'ip ospf dead-interval 4'
```

```task
id: ospf-passive-lan
title: The LAN nobody hears of
goal: |
  `p1` and `p2` are OSPF neighbours in area 0. `p2` also has a LAN, 10.62.9.0/24 on its `eth0`, with a host `ph` at 10.62.9.10, and `p1` has no route to it. Make OSPF on `p2` advertise the LAN in area 0, without sending hellos on it.
setup: |
  for n in p1 p2 ph; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill; done
  for n in p1 p2 ph; do for i in $(seq 1 50); do [ -z "$(sudo ip netns pids $n 2>/dev/null)" ] && break; sleep 0.1; done; sudo ip netns delete $n 2>/dev/null; done
  sudo rm -rf /run/frr/p1 /run/frr/p2
  for n in p1 p2 ph; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n p1 link add eth2 type veth peer name eth1 netns p2
  sudo ip -n ph link add eth0 type veth peer name eth0 netns p2
  sudo ip -n p1 addr add 10.62.0.1/24 dev eth2; sudo ip -n p1 link set eth2 up
  sudo ip -n p2 addr add 10.62.0.2/24 dev eth1; sudo ip -n p2 link set eth1 up
  sudo ip -n p2 addr add 10.62.9.1/24 dev eth0; sudo ip -n p2 link set eth0 up
  sudo ip -n ph addr add 10.62.9.10/24 dev eth0; sudo ip -n ph link set eth0 up; sudo ip -n ph route add default via 10.62.9.1
  for n in p1 p2; do sudo install -d -o frr -g frr /run/frr/$n; for d in mgmtd zebra ospfd; do sudo ip netns exec $n /usr/lib/frr/$d -d -N $n --limit-fds 1024; done; done
  sudo vtysh -N p1 -c 'configure terminal' -c 'router ospf' -c 'ospf router-id 10.255.6.11' -c 'interface eth2' -c 'ip ospf hello-interval 1' -c 'ip ospf dead-interval 4' -c 'ip ospf area 0' > /dev/null 2>&1
  sudo vtysh -N p2 -c 'configure terminal' -c 'router ospf' -c 'ospf router-id 10.255.6.12' -c 'interface eth1' -c 'ip ospf hello-interval 1' -c 'ip ospf dead-interval 4' -c 'ip ospf area 0' > /dev/null 2>&1
hints:
  - 'OSPF advertises the networks of the interfaces it runs on. On `p2`, `eth0` has no area.'
  - 'An interface that only hosts are on is made passive: advertised, but no hellos.'
  - '`sudo vtysh -N p2 -c ''configure terminal'' -c ''interface eth0'' -c ''ip ospf passive'' -c ''ip ospf area 0''`.'
checks:
  - name: p1 has an OSPF route to 10.62.9.0/24
    run: |
      for i in $(seq 1 60); do sudo ip -n p1 route show 10.62.9.0/24 | grep -q 'proto ospf' && break; sleep 0.5; done
      sudo ip -n p1 route show 10.62.9.0/24 | grep -o 'via 10.62.0.2 dev eth2 proto ospf' || echo "no OSPF route to 10.62.9.0/24"
    expect: via 10.62.0.2 dev eth2 proto ospf
  - name: p1 reaches ph
    run: |
      for i in $(seq 1 60); do sudo ip -n p1 route show 10.62.9.0/24 | grep -q 'proto ospf' && break; sleep 0.5; done
      sudo ip netns exec p1 ping -c 1 -w 5 10.62.9.10 > /dev/null 2>&1 && echo "10.62.9.10 answers" || echo "10.62.9.10 does not answer"
    expect: 10.62.9.10 answers
  - name: p2 sends no hellos on eth0
    run: |
      sudo vtysh -N p2 -c 'show ip ospf interface eth0' 2>/dev/null | grep -o 'No Hellos (Passive interface)' || echo "eth0 is not a passive OSPF interface"
    expect: No Hellos (Passive interface)
solution: |
  sudo vtysh -N p2 -c 'configure terminal' -c 'interface eth0' -c 'ip ospf passive' -c 'ip ospf area 0'
```

```task
id: ospf-detour
title: The long way round
goal: |
  `c1`, `c2` and `c3` form a triangle in OSPF area 0, and `c1` sends traffic for `c3`'s loopback address, 10.255.7.3, straight to `c3`. The direct link is to be kept for when the other path fails. Make `c1` send that traffic through `c2`, 10.71.12.2, with OSPF, and keep the direct link up and in OSPF.
setup: |
  for n in c1 c2 c3; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill; done
  for n in c1 c2 c3; do for i in $(seq 1 50); do [ -z "$(sudo ip netns pids $n 2>/dev/null)" ] && break; sleep 0.1; done; sudo ip netns delete $n 2>/dev/null; done
  sudo rm -rf /run/frr/c1 /run/frr/c2 /run/frr/c3
  for n in c1 c2 c3; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n c1 link add eth2 type veth peer name eth1 netns c2
  sudo ip -n c1 link add eth3 type veth peer name eth1 netns c3
  sudo ip -n c2 link add eth3 type veth peer name eth2 netns c3
  for a in c1:eth2:10.71.12.1 c2:eth1:10.71.12.2 c1:eth3:10.71.13.1 c3:eth1:10.71.13.3 c2:eth3:10.71.23.2 c3:eth2:10.71.23.3; do
    n=${a%%:*}; r=${a#*:}; d=${r%%:*}; ip=${r#*:}
    sudo ip -n $n addr add $ip/24 dev $d; sudo ip -n $n link set $d up
  done
  for i in 1 2 3; do sudo ip -n c$i addr add 10.255.7.$i/32 dev lo; done
  for i in 1 2 3; do
    n=c$i
    sudo install -d -o frr -g frr /run/frr/$n
    for d in mgmtd zebra ospfd; do sudo ip netns exec $n /usr/lib/frr/$d -d -N $n --limit-fds 1024; done
    for d in $(sudo ip -n $n -o link show | awk -F': ' '{print $2}' | cut -d@ -f1 | grep '^eth'); do
      sudo vtysh -N $n -c 'configure terminal' -c "interface $d" -c 'ip ospf hello-interval 1' -c 'ip ospf dead-interval 4' -c 'ip ospf area 0' > /dev/null 2>&1
    done
    sudo vtysh -N $n -c 'configure terminal' -c 'router ospf' -c "ospf router-id 10.255.7.$i" -c 'interface lo' -c 'ip ospf area 0' > /dev/null 2>&1
  done
hints:
  - 'OSPF picks the path with the lowest total cost. Through `c2` costs 20, straight costs 10.'
  - 'Raise the cost of `c1`''s direct link to `c3`, its `eth3`, above 20.'
  - '`sudo vtysh -N c1 -c ''configure terminal'' -c ''interface eth3'' -c ''ip ospf cost 100''`.'
checks:
  - name: c1 sends traffic for 10.255.7.3 through c2, by OSPF
    run: |
      for i in $(seq 1 60); do sudo ip -n c1 route show 10.255.7.3 | grep -q 'via 10.71.12.2 .*proto ospf' && break; sleep 0.5; done
      sudo ip -n c1 route show 10.255.7.3 | grep -o 'via 10.71.12.2 dev eth2 proto ospf' || echo "10.255.7.3 is not routed through 10.71.12.2 by OSPF"
    expect: via 10.71.12.2 dev eth2 proto ospf
  - name: c1 and c3 are still full neighbours over the direct link
    run: |
      for i in $(seq 1 60); do sudo vtysh -N c1 -c 'show ip ospf neighbor' 2>/dev/null | grep -q '^10.255.7.3 .*Full.*eth3' && break; sleep 0.5; done
      sudo vtysh -N c1 -c 'show ip ospf neighbor' 2>/dev/null | grep -q '^10.255.7.3 .*Full.*eth3' && echo "10.255.7.3 is a full neighbour on eth3" || echo "10.255.7.3 is not a full neighbour on eth3"
    expect: 10.255.7.3 is a full neighbour on eth3
  - name: c1 reaches 10.255.7.3
    run: |
      sudo ip netns exec c1 ping -c 1 -w 5 10.255.7.3 > /dev/null 2>&1 && echo "10.255.7.3 answers" || echo "10.255.7.3 does not answer"
    expect: 10.255.7.3 answers
solution: |
  sudo vtysh -N c1 -c 'configure terminal' -c 'interface eth3' -c 'ip ospf cost 100'
```
