---
id: bgp
title: "BGP"
summary: "Route between networks that belong to different owners: peer three autonomous systems with FRR's `bgpd`, announce their networks, read the sessions and the BGP table with `vtysh`, choose between paths with local preference and AS-path prepending, watch a session fail and recover, and filter what each side accepts and sends."
minutes: 45
objectives:
  - Say what an autonomous system is, and how BGP differs from OSPF
  - Start FRR's `bgpd`, peer routers in different autonomous systems, and announce networks with `network`
  - Give every external session a policy, and say why routes stay at `(Policy)` without one
  - Read the sessions, the BGP table and the paths of one network with `vtysh`, and the routes BGP installs in the kernel
  - Choose the path out with local preference, and ask other networks to avoid a path with AS-path prepending
  - Filter what a neighbour sends with a prefix-list, and what you send with an AS-path access list
  - Say how BGP notices a broken link and a silent neighbour, and why a session refuses to come up
sources:
  - title: "RFC 4271: A Border Gateway Protocol 4 (BGP-4)"
    url: https://www.rfc-editor.org/rfc/rfc4271
  - title: "RFC 8212: Default External BGP (EBGP) Route Propagation Behavior without Policies"
    url: https://www.rfc-editor.org/rfc/rfc8212
  - title: "FRR: BGP"
    url: https://docs.frrouting.org/en/latest/bgp.html
  - title: "FRR: Route maps"
    url: https://docs.frrouting.org/en/latest/routemap.html
resources:
  - title: "FRR: Filtering"
    url: https://docs.frrouting.org/en/latest/filter.html
    kind: reference
    note: "Prefix-lists and access lists, with `ge` and `le`."
  - title: "RFC 6996: Autonomous System (AS) Reservation for Private Use"
    url: https://www.rfc-editor.org/rfc/rfc6996
    kind: reference
    note: "The AS numbers a lab or a private network may use, 64512 to 65534 and a range of four-byte ones."
  - title: "RFC 7454: BGP Operations and Security"
    url: https://www.rfc-editor.org/rfc/rfc7454
    kind: reference
    note: "What operators filter on their sessions, and why."
---

## Between networks

OSPF finds routes inside one network, run by one organisation that trusts all its routers. The internet is tens of thousands of such networks, each with its own owner and its own rules. Each one is an **autonomous system**, an AS, known by its **AS number**, and **BGP**, the Border Gateway Protocol, is what they exchange routes with.

BGP is not OSPF on a larger scale:

- A BGP router talks only to the **neighbours**, or **peers**, written in its configuration, over a TCP connection to port 179. It discovers nobody.
- It does not flood a map of links. Each router tells its neighbours which networks, **prefixes**, it can reach, and for each one the **AS path**: the list of ASes the route passed through. BGP is a **path-vector** protocol.
- It picks a path by **policy** rather than by cost: which neighbour pays you, which one you pay, which one you trust. Every network decides what it accepts and what it passes on.
- A session between two ASes is **external BGP**, eBGP; a session between two routers of one AS is **internal BGP**, iBGP.

AS numbers are given out by the regional internet registries. 64512 to 65534 are for private use, like the 10.0.0.0/8 addresses, so the lab uses those: `r1` is AS 65001, `r2` AS 65002 and `r3` AS 65003, three networks of three owners, each linked to the other two. `h1` hangs off `r1` on 10.1.0.0/24, `h3` off `r3` on 10.3.0.0/24, and `r2`'s network, 10.2.0.0/24, is a dummy interface.

## The lab

The same triangle as in the OSPF lesson: in each router, `ethN` is the link to `rN`:

```console runnable
$ for n in r1 r2 r3 h1 h3; do sudo ip netns add $n; sudo ip -n $n link set lo up; done

$ sudo ip -n r1 link add eth2 type veth peer name eth1 netns r2; sudo ip -n r1 link add eth3 type veth peer name eth1 netns r3

$ sudo ip -n r2 link add eth3 type veth peer name eth2 netns r3; sudo ip -n r2 link add lan0 type dummy

$ sudo ip -n h1 link add eth0 type veth peer name eth0 netns r1; sudo ip -n h3 link add eth0 type veth peer name eth0 netns r3

$ while read ns dev addr; do sudo ip -n $ns addr add $addr dev $dev; sudo ip -n $ns link set $dev up; done <<'EOF'
> r1 eth2 10.0.12.1/24
> r2 eth1 10.0.12.2/24
> r1 eth3 10.0.13.1/24
> r3 eth1 10.0.13.3/24
> r2 eth3 10.0.23.2/24
> r3 eth2 10.0.23.3/24
> r1 eth0 10.1.0.1/24
> h1 eth0 10.1.0.10/24
> r2 lan0 10.2.0.1/24
> r3 eth0 10.3.0.1/24
> h3 eth0 10.3.0.10/24
> EOF

$ sudo ip -n h1 route add default via 10.1.0.1; sudo ip -n h3 route add default via 10.3.0.1
```

A **dummy** interface holds addresses and is always up, with nothing behind it: it stands for a network `r2` would announce.

Start FRR in each router, with `bgpd` this time, and give `vtysh` its empty files:

```console runnable
$ for i in 1 2 3; do sudo install -d -o frr -g frr /run/frr/r$i; for d in mgmtd zebra bgpd; do sudo ip netns exec r$i /usr/lib/frr/$d -d -N r$i --limit-fds 1024; done; done

$ for i in 1 2 3; do mkdir -p ~/frr/r$i; touch ~/frr/r$i/vtysh.conf ~/frr/r$i/frr.conf; done
```

## Peering

`r1`'s configuration:

```console runnable
$ cat > ~/frr/r1.conf <<'EOF'
> router bgp 65001
>  bgp router-id 10.0.12.1
>  neighbor 10.0.12.2 remote-as 65002
>  neighbor 10.0.13.3 remote-as 65003
>  address-family ipv4 unicast
>   network 10.1.0.0/24
> EOF
```

- **`router bgp 65001`** starts BGP, in AS 65001. A router is in one AS.
- **`bgp router-id`** names the router, as in OSPF. Without it, FRR takes the highest address.
- **`neighbor 10.0.12.2 remote-as 65002`** is a session: the neighbour's address, and the AS it must be in. An AS other than your own makes it eBGP. The two ends each name the other.
- **`address-family ipv4 unicast`** opens the settings for IPv4 routes. BGP carries other kinds too, IPv6 among them, each in its own address family, over the same sessions.
- **`network 10.1.0.0/24`** announces a prefix. BGP announces nothing by itself, not even the router's own networks.

`r2` and `r3` are the same, and each also has a **route-map**, `ALL`, applied to each neighbour in both directions, `in` for what it accepts and `out` for what it sends. A route-map is a list of entries, each `permit` or `deny`, that may match some routes and change them; `ALL` has one entry, `permit 10`, that matches every route and changes nothing:

```console runnable
$ cat > ~/frr/r2.conf <<'EOF'
> route-map ALL permit 10
> !
> router bgp 65002
>  bgp router-id 10.0.12.2
>  neighbor 10.0.12.1 remote-as 65001
>  neighbor 10.0.23.3 remote-as 65003
>  address-family ipv4 unicast
>   network 10.2.0.0/24
>   neighbor 10.0.12.1 route-map ALL in
>   neighbor 10.0.12.1 route-map ALL out
>   neighbor 10.0.23.3 route-map ALL in
>   neighbor 10.0.23.3 route-map ALL out
> EOF

$ cat > ~/frr/r3.conf <<'EOF'
> route-map ALL permit 10
> !
> router bgp 65003
>  bgp router-id 10.0.13.3
>  neighbor 10.0.13.1 remote-as 65001
>  neighbor 10.0.23.2 remote-as 65002
>  address-family ipv4 unicast
>   network 10.3.0.0/24
>   neighbor 10.0.13.1 route-map ALL in
>   neighbor 10.0.13.1 route-map ALL out
>   neighbor 10.0.23.2 route-map ALL in
>   neighbor 10.0.23.2 route-map ALL out
> EOF
```

Send the three files, and wait until `r1` lists two sessions in the state `(Policy)`, for 30 seconds at most. `grep -c` counts the matching lines, and `grep -qx 2` succeeds when the count is exactly 2:

```console runnable
$ for r in r1 r2 r3; do sudo vtysh -N $r --config_dir ~/frr -f ~/frr/$r.conf > /dev/null; done
[61301|mgmtd] done
[61302|zebra] done
[61308|bgpd] done
[61329|zebra] done
[61328|mgmtd] done
[61335|bgpd] done
[61355|mgmtd] done
[61356|zebra] done
[61362|bgpd] done

$ for i in $(seq 30); do sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp summary' | grep -c '(Policy)' | grep -qx 2 && break; sleep 1; done

$ sudo ip netns exec r1 ss -tln | grep ':179 '
LISTEN 0      4096         0.0.0.0:179       0.0.0.0:*
LISTEN 0      4096            [::]:179          [::]:*
```

The `done` lines show, as in the OSPF lesson. `bgpd` now listens on port 179, for IPv4 and IPv6, since a `router bgp` exists. The sessions:

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp summary'

IPv4 Unicast Summary:
BGP router identifier 10.0.12.1, local AS number 65001 VRF default vrf-id 0
BGP table version 1
RIB entries 1, using 128 bytes of memory
Peers 2, using 47 KiB of memory

Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.12.2       4      65002         2         3        0    0    0 00:00:00     (Policy) (Policy) N/A
10.0.13.3       4      65003         2         3        0    0    0 00:00:00     (Policy) (Policy) N/A

Total number of neighbors 2
```

The header names this router, its AS, and the memory BGP uses. One row per neighbour:

- `V` is the BGP version, 4, and `AS` the neighbour's AS.
- `MsgRcvd` and `MsgSent` count BGP messages. `TblVer` is the version of the table last sent to it, and `InQ` and `OutQ` are messages waiting.
- `Up/Down` is how long the session has been in its state.
- `State/PfxRcd` is the state of a session that is not up, or, for one that is, the number of prefixes accepted from it. `PfxSnt` is the number sent, and `Desc` a description you may give a neighbour.

Both sessions are up, and `r1` neither accepts nor sends anything: **`(Policy)`**. **RFC 8212** says that an eBGP session with no policy carries no routes, so that a router with a forgotten filter does not pass the whole internet on to its neighbours; FRR follows it with `bgp ebgp-requires-policy`, on by default. `r2` sees the other side:

```console runnable
$ sudo vtysh -N r2 --config_dir ~/frr -c 'show bgp summary' | grep -A3 '^Neighbor'
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.12.1       4      65001         2         2        0    0    0 00:00:00            0        0 N/A
10.0.23.3       4      65003         2         3        0    0    0 00:00:00            0        0 N/A
```

`r2` accepts from `r1` and has nothing from it: zero prefixes. Give `r1` the same policy. A second file sent with `-f` adds to what is running:

```console runnable
$ cat > ~/frr/r1-policy.conf <<'EOF'
> route-map ALL permit 10
> !
> router bgp 65001
>  address-family ipv4 unicast
>   neighbor 10.0.12.2 route-map ALL in
>   neighbor 10.0.12.2 route-map ALL out
>   neighbor 10.0.13.3 route-map ALL in
>   neighbor 10.0.13.3 route-map ALL out
> EOF

$ sudo vtysh -N r1 --config_dir ~/frr -f ~/frr/r1-policy.conf > /dev/null
[61510|zebra] done
[61509|mgmtd] done
[61516|bgpd] done

$ for i in $(seq 30); do sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp ipv4 unicast' | grep -q '5 total paths' && break; sleep 1; done

$ sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp summary' | grep -A3 '^Neighbor'
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.12.2       4      65002        14        13        3    0    0 00:00:05            2        3 N/A
10.0.13.3       4      65003        15        13        3    0    0 00:00:05            2        3 N/A
```

Each neighbour sent two prefixes and `r1` sent three to each, as the next part shows.

A session's details:

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp neighbors 10.0.12.2' | head -n 10
BGP neighbor is 10.0.12.2, remote AS 65002, local AS 65001, external link
  Local Role: undefined
  Remote Role: undefined
Hostname: node1
  BGP version 4, remote router ID 10.0.12.2, local router ID 10.0.12.1
  BGP state = Established, up for 00:00:05
  Last read 00:00:01, Last write 00:00:00
  Hold time is 180 seconds, keepalive interval is 60 seconds
  Configured hold time is 180 seconds, keepalive interval is 60 seconds
  Configured tcp-mss is 0, synced tcp-mss is 1448

$ sudo ip netns exec r1 ss -tn
State               Recv-Q               Send-Q                               Local Address:Port                               Peer Address:Port
ESTAB               0                    0                                        10.0.13.1:179                                   10.0.13.3:48922
ESTAB               0                    0                                        10.0.12.1:179                                   10.0.12.2:35432
```

- `external link`: an eBGP session. `BGP version 4` and the two router IDs come from the OPEN messages. `Local Role` and `Remote Role` are RFC 9234 roles, provider, customer and peer, that a router may declare to catch leaks; nobody set one.
- `Hostname` is the neighbour's host name, which FRR sends; every namespace here shares the machine's.
- `BGP state = Established`: the session is up. Before that it goes through `Idle`, `Connect` or `Active` while it opens the TCP connection, `OpenSent` and `OpenConfirm` while the two routers exchange **OPEN** messages with their AS, ID, timers and capabilities.
- `Last read` and `Last write` are how long ago a message came and went.
- The **hold time**, 180 seconds, and the **keepalive interval**, 60: each router sends a KEEPALIVE message every 60 seconds when it has nothing else to send, and drops the session when it has heard nothing for 180.
- The **TCP MSS** is the largest segment the connection carries.

`ss` shows the sessions themselves: one TCP connection per neighbour, from a high port on the side that opened it to port 179 on the other. Here `r2` and `r3` opened both, so `r1`'s end is port 179.

## The BGP table

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp ipv4 unicast'
BGP table version is 3, local router ID is 10.0.12.1, vrf id 0
Default local pref 100, local AS 65001
Status codes:  s suppressed, d damped, h history, u unsorted, * valid, > best, = multipath,
               i internal, r RIB-failure, S Stale, R Removed
Nexthop codes: @NNN nexthop's vrf id, < announce-nh-self
Origin codes:  i - IGP, e - EGP, ? - incomplete
RPKI validation codes: V valid, I invalid, N Not found

     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.1.0.0/24      0.0.0.0                  0         32768 i
 *>  10.2.0.0/24      10.0.12.2                0             0 65002 i
 *                    10.0.13.3                              0 65003 65002 i
 *>  10.3.0.0/24      10.0.13.3                0             0 65003 i
 *                    10.0.12.2                              0 65002 65003 i

Displayed 3 routes and 5 total paths
```

The header gives the table's version, which goes up with every change, the router ID, and the defaults: local preference 100 and the local AS. Then the keys to the codes: the **origin codes**, and the **RPKI validation codes**, the result of checking a route's origin AS against signed records of who may announce a prefix, which this lab does not use. The BGP table holds every path BGP knows, not only the best ones. The first column is the status: `*` a valid path, `>` the best one, the only one BGP passes to zebra and to its neighbours. Then:

- `Network`, the prefix, written once for all its paths.
- `Next Hop`: where to send traffic for it. `0.0.0.0` means this router announces it. An eBGP neighbour gives its own address on the link.
- `Metric` is the **MED**, the multi-exit discriminator, a hint from a neighbour AS about which of its links to use; it reaches the next AS only, so the paths through two ASes have none.
- `LocPrf` is the **local preference**, set inside an AS, 100 when empty.
- `Weight` is FRR's own preference for a path on this router only, never sent; 32768 for the routes it announces itself.
- `Path` is the AS path, nearest AS first, and the last letter the **origin**: `i` for a route from a `network` line.

Each network has two paths: 10.3.0.0/24 straight from `r3`, `65003`, and through `r2`, `65002 65003`. One network's paths in full:

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp ipv4 unicast 10.3.0.0/24'
BGP routing table entry for 10.3.0.0/24, version 3
Paths: (2 available, best #1, table default)
  Advertised to peers:
  10.0.12.2 10.0.13.3
  65003
    10.0.13.3 from 10.0.13.3 (10.0.13.3)
      Origin IGP, metric 0, valid, external, best (AS Path)
      Last update: Fri Oct 30 20:45:40 2026
  65002 65003
    10.0.12.2 from 10.0.12.2 (10.0.12.2)
      Origin IGP, valid, external
      Last update: Fri Oct 30 20:45:40 2026
```

`best #1` and, after the first path, `best (AS Path)`: it won because its AS path is shorter. `Advertised to peers` says who `r1` passed the best path to. Each path shows its AS path, its next hop, `from` the neighbour and that neighbour's router ID, then its attributes, and when it last changed.

BGP chooses the best path by comparing attributes in a fixed order, and the first one that differs decides:

1. The highest weight.
2. The highest local preference.
3. A path this router announces itself.
4. The shortest AS path.
5. The lowest origin: `i` before `e` before `?`.
6. The lowest MED, between paths from the same neighbour AS.
7. eBGP before iBGP.
8. The nearest next hop, by the IGP's cost.
9. The oldest path, then the lowest router ID.

Nothing differs here before the AS path. A router never accepts a path whose AS path holds its own AS: that is how BGP avoids loops. `r1` announced 10.3.0.0/24 to `r3` as well, with the path `65001 65003`, and `r3` dropped it:

```console runnable
$ sudo vtysh -N r3 --config_dir ~/frr -c 'show bgp neighbors 10.0.13.1' | grep -E 'Inbound filtered|AS-PATH loop'
    Inbound filtered: 0
    AS-PATH loop: 2
```

`AS-PATH loop` counts the updates from `r1` that `r3` refused for that reason, and `Inbound filtered` those its policy refused, none. zebra gets only the best paths:

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'show ip route bgp' | grep '^B'
B>* 10.2.0.0/24 [20/0] via 10.0.12.2, eth2, weight 1, 00:00:02
B>* 10.3.0.0/24 [20/0] via 10.0.13.3, eth3, weight 1, 00:00:02

$ sudo ip -n r1 route
10.0.12.0/24 dev eth2 proto kernel scope link src 10.0.12.1
10.0.13.0/24 dev eth3 proto kernel scope link src 10.0.13.1
10.1.0.0/24 dev eth0 proto kernel scope link src 10.1.0.1
10.2.0.0/24 nhid 15 via 10.0.12.2 dev eth2 proto bgp metric 20
10.3.0.0/24 nhid 16 via 10.0.13.3 dev eth3 proto bgp metric 20

$ sudo ip netns exec h1 traceroute -n -q 1 10.3.0.10
traceroute to 10.3.0.10 (10.3.0.10), 30 hops max, 60 byte packets
 1  10.1.0.1  0.138 ms
 2  10.0.13.3  0.036 ms
 3  10.3.0.10  0.061 ms
```

`B>*`: from BGP, selected, and in the kernel. `[20/0]` is the distance of eBGP routes, 20, lower than OSPF's 110, and the MED. In the kernel, `proto bgp` and, as for OSPF, `metric 20`. `h1` reaches `h3` through `r1` and `r3` only.

## Announcing a network

`network` announces a prefix only while the router has a route to it, so that nobody sends it traffic it cannot deliver. FRR calls that the **import check**. Announce a network `r1` does not have:

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'configure terminal' -c 'router bgp 65001' -c 'address-family ipv4 unicast' -c 'network 10.9.0.0/24'

$ sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp ipv4 unicast 10.9.0.0/24'
BGP routing table entry for 10.9.0.0/24, version 0
Paths: (1 available, no best path)
  Not advertised to any peer
  Local
    0.0.0.0 (inaccessible, import-check enabled) from 0.0.0.0 (10.0.12.1)
      Origin IGP, metric 0, weight 32768, invalid, sourced, local
      Last update: Fri Oct 30 20:45:42 2026
    Characteristics:
      BGPID: 10.0.12.1

$ sudo vtysh -N r1 --config_dir ~/frr -c 'configure terminal' -c 'router bgp 65001' -c 'address-family ipv4 unicast' -c 'no network 10.9.0.0/24'
```

The path is in the table, `inaccessible` and `invalid`, with `no best path`, and `Not advertised to any peer`. A network that holds many smaller ones is announced with a route to it that drops traffic, `ip route add blackhole 10.0.0.0/16`, or with `aggregate-address` in BGP itself. Routes from elsewhere, connected networks or OSPF's, come in with `redistribute`, as in OSPF, with the origin `?`.

## Choosing a path

You decide where your own traffic leaves, and the attribute for that is local preference: the highest wins, before the AS path is even looked at. Say `r1` pays less for traffic through `r2`. A route-map that sets local preference 200, applied to what `r1` accepts from `r2`:

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'configure terminal' -c 'route-map FROM-R2 permit 10' -c 'set local-preference 200' -c 'exit' -c 'router bgp 65001' -c 'address-family ipv4 unicast' -c 'neighbor 10.0.12.2 route-map FROM-R2 in'

$ sleep 1; sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp ipv4 unicast' | grep -A6 'Network'
     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.1.0.0/24      0.0.0.0                  0         32768 i
 *>  10.2.0.0/24      10.0.12.2                0    200      0 65002 i
 *                    10.0.13.3                              0 65003 65002 i
 *>  10.3.0.0/24      10.0.12.2                     200      0 65002 65003 i
 *                    10.0.13.3                0             0 65003 i

$ sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp ipv4 unicast 10.3.0.0/24' | grep best
Paths: (2 available, best #1, table default)
      Origin IGP, localpref 200, valid, external, best (Local Pref)

$ sudo ip netns exec h1 traceroute -n -q 1 10.3.0.10
traceroute to 10.3.0.10 (10.3.0.10), 30 hops max, 60 byte packets
 1  10.1.0.1  0.062 ms
 2  10.0.12.2  0.072 ms
 3  10.0.13.3  0.030 ms
 4  10.3.0.10  0.032 ms
```

Every path from `r2` now has `LocPrf 200`, and wins, though the path to 10.3.0.0/24 through `r2` is longer: `best (Local Pref)`. The third hop is `r3` answering from 10.0.13.3: its replies to `h1` still take its direct link to `r1`, as with the OSPF cost, since only `r1` changed its choice. A changed policy applies to the routes already received: FRR asks the neighbour to send them again, with a **route refresh**. On routers that cannot, `clear bgp 10.0.12.2 soft in` does it by hand. Local preference is passed to the other routers of your own AS over iBGP, and never to another AS. Put `r1` back:

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'configure terminal' -c 'router bgp 65001' -c 'address-family ipv4 unicast' -c 'neighbor 10.0.12.2 route-map ALL in'
```

How traffic comes back to you is the other networks' decision. You can only ask, and the usual way is to make a path look longer: **AS-path prepending** repeats your own AS in what you send on one session. Make `r3` look far away from `r1` on their direct link:

```console runnable
$ sudo vtysh -N r3 --config_dir ~/frr -c 'configure terminal' -c 'route-map TO-R1 permit 10' -c 'set as-path prepend 65003 65003' -c 'exit' -c 'router bgp 65003' -c 'address-family ipv4 unicast' -c 'neighbor 10.0.13.1 route-map TO-R1 out'

$ sleep 1; sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp ipv4 unicast' | grep -A6 'Network'
     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.1.0.0/24      0.0.0.0                  0         32768 i
 *>  10.2.0.0/24      10.0.12.2                0             0 65002 i
 *                    10.0.13.3                              0 65003 65003 65003 65002 i
 *>  10.3.0.0/24      10.0.12.2                              0 65002 65003 i
 *                    10.0.13.3                0             0 65003 65003 65003 i

$ sudo ip netns exec h1 traceroute -n -q 1 10.3.0.10
traceroute to 10.3.0.10 (10.3.0.10), 30 hops max, 60 byte packets
 1  10.1.0.1  0.199 ms
 2  10.0.12.2  0.162 ms
 3  10.0.13.3  0.131 ms
 4  10.3.0.10  0.113 ms
```

The direct path is now `65003 65003 65003`, three ASes long, and the path through `r2` wins. The route-map prepends to everything `r3` sends `r1`, so `r2`'s network through `r3` grew too. `r3` itself still reaches `r1` directly, so its replies come from 10.0.13.3 again. `r1` could still overrule the prepending with local preference, which comes first. Put `r3` back:

```console runnable
$ sudo vtysh -N r3 --config_dir ~/frr -c 'configure terminal' -c 'router bgp 65003' -c 'address-family ipv4 unicast' -c 'neighbor 10.0.13.1 route-map ALL out'

$ for i in $(seq 30); do sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp ipv4 unicast 10.3.0.0/24' | grep -q 'best (AS Path)' && sudo ip -n r1 route show 10.3.0.0/24 | grep -q 10.0.13.3 && break; sleep 1; done
```

## Failures

Break the link between `r1` and `r3`:

```console runnable
$ sudo ip -n r1 link set eth3 down; sleep 1

$ sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp summary' | grep -A3 '^Neighbor'
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.12.2       4      65002        29        40        9    0    0 00:00:12            2        3 N/A
10.0.13.3       4      65003        21        18        0    0    0 00:00:01       Active        0 N/A

$ sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp ipv4 unicast' | grep -A5 'Network'
     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.1.0.0/24      0.0.0.0                  0         32768 i
 *>  10.2.0.0/24      10.0.12.2                0             0 65002 i
 *>  10.3.0.0/24      10.0.12.2                              0 65002 65003 i

Displayed 3 routes and 3 total paths

$ sudo ip netns exec h1 ping -c 1 10.3.0.10
PING 10.3.0.10 (10.3.0.10) 56(84) bytes of data.
64 bytes from 10.3.0.10: icmp_seq=1 ttl=61 time=0.102 ms

--- 10.3.0.10 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.102/0.102/0.102/0.000 ms
```

The session dropped at once, and `r1` waits for it to open again: `Active`. For a neighbour on a directly connected link, FRR drops the session when the link goes down, with `fast-external-failover`, on by default. Its paths went with it, and the path through `r2` is now the best: `ttl=61`, one router more. Bring the link back:

```console runnable
$ sudo ip -n r1 link set eth3 up

$ for i in $(seq 30); do sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp ipv4 unicast' | grep -q '5 total paths' && break; sleep 1; done

$ sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp summary' | grep -A3 '^Neighbor'
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.12.2       4      65002        29        44       10    0    0 00:00:14            2        3 N/A
10.0.13.3       4      65003        29        27       10    0    0 00:00:01            2        3 N/A
```

A neighbour whose `bgpd` hangs while its links stay up is found only by the hold time: 180 seconds of silence. Lower it on `r1` for its session with `r2`, to 9 seconds with a keepalive every 3:

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'configure terminal' -c 'router bgp 65001' -c 'neighbor 10.0.12.2 timers 3 9'

$ sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp neighbors 10.0.12.2' | grep -i 'hold time'
  Hold time is 180 seconds, keepalive interval is 60 seconds
  Configured hold time is 9 seconds, keepalive interval is 3 seconds
```

The configured time is 9 seconds and the session still runs with 180: the two routers agreed on the timers in their OPEN messages, so the new ones take effect when the session starts again. **`clear bgp`** restarts it:

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'clear bgp 10.0.12.2'

$ for i in $(seq 30); do sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp neighbors 10.0.12.2' | grep -q 'BGP state = Established' && break; sleep 1; done

$ sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp neighbors 10.0.12.2' | grep -i 'hold time'
  Hold time is 9 seconds, keepalive interval is 3 seconds
  Configured hold time is 9 seconds, keepalive interval is 3 seconds

$ sudo vtysh -N r2 --config_dir ~/frr -c 'show bgp neighbors 10.0.12.1' | grep -i 'hold time'
  Hold time is 9 seconds, keepalive interval is 3 seconds
  Configured hold time is 180 seconds, keepalive interval is 60 seconds
```

Both ends use the smaller of the two hold times they offered, 9 seconds, though only `r1`'s was changed, and `r2` sends a keepalive every 3 seconds, a third of it. Now stop `r2`'s `bgpd`, as the OSPF lesson did with `ospfd`, and wait ten seconds:

```console runnable
$ sudo kill -STOP $(sudo cat /run/frr/r2/bgpd.pid); sleep 10

$ sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp neighbors 10.0.12.2' | grep 'Last reset'
  Last reset 00:00:02,  Notification sent (Hold Timer Expired)

$ sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp ipv4 unicast' | grep -A5 'Network'
     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.1.0.0/24      0.0.0.0                  0         32768 i
 *>  10.2.0.0/24      10.0.13.3                              0 65003 65002 i
 *>  10.3.0.0/24      10.0.13.3                0             0 65003 i

Displayed 3 routes and 3 total paths
```

`r1` heard nothing for 9 seconds, sent a **NOTIFICATION** message, `Hold Timer Expired`, and dropped the session and its paths: 10.2.0.0/24 is now reached through `r3`. A NOTIFICATION is BGP's way to close a session, always with the reason. Let `r2` go on, and wait for the session:

```console runnable
$ sudo kill -CONT $(sudo cat /run/frr/r2/bgpd.pid)

$ for i in $(seq 60); do sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp ipv4 unicast' | grep -q '5 total paths' && break; sleep 1; done

$ sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp summary' | grep -A3 '^Neighbor'
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.12.2       4      65002        42        65       12    0    0 00:00:01            2        3 N/A
10.0.13.3       4      65003        29        29       12    0    0 00:00:17            2        3 N/A
```

BGP's timers are long because a session carries a lot: a full internet table is about a million prefixes, and dropping a session means sending all of them again. A network that must notice faster runs BFD beside it, as with OSPF.

## Sessions that do not come up

A neighbour configured in the wrong AS. Make `r2` expect `r1` in AS 65009:

```console runnable
$ sudo vtysh -N r2 --config_dir ~/frr -c 'configure terminal' -c 'router bgp 65002' -c 'neighbor 10.0.12.1 remote-as 65009'

$ sleep 2; sudo vtysh -N r2 --config_dir ~/frr -c 'show bgp neighbors 10.0.12.1' | grep -E 'BGP state|Last reset'
  BGP state = Idle
  Last reset 00:00:02,  Notification sent (OPEN Message Error/Bad Peer AS)
```

Changing the neighbour's AS restarted the session. `r1`'s OPEN said AS 65001, `r2` expected 65009, so `r2` sent a NOTIFICATION, `OPEN Message Error/Bad Peer AS`, and closed the connection. Both sides wait and try again, and fail the same way each time. The fix is on the end that is wrong:

```console runnable
$ sudo vtysh -N r2 --config_dir ~/frr -c 'configure terminal' -c 'router bgp 65002' -c 'neighbor 10.0.12.1 remote-as 65001'

$ for i in $(seq 60); do sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp ipv4 unicast' | grep -q '5 total paths' && break; sleep 1; done
```

Sessions between networks are often protected with a password, `neighbor ADDRESS password`, which signs every TCP segment with an MD5 digest, RFC 2385, so that nobody can inject segments into the session. The kernel does the signing, and this machine's kernel was built without it:

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'configure terminal' -c 'router bgp 65001' -c 'neighbor 10.0.13.3 password secret'
% Error while applying TCP-Sig to session(s)

$ sudo vtysh -N r1 --config_dir ~/frr -c 'show running-config' | grep password
 neighbor 10.0.13.3 password secret

$ sleep 2; for i in $(seq 30); do sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp ipv4 unicast' | grep -q '5 total paths' && break; sleep 1; done

$ sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp summary' | grep -A3 '^Neighbor'
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.12.2       4      65002        53        77       16    0    0 00:00:05            2        3 N/A
10.0.13.3       4      65003        36        41       16    0    0 00:00:02            2        3 N/A
```

FRR says it could not set the signature, `TCP-Sig`, keeps the password in its configuration, and restarts the session, which comes back up with no signature at all, as `r3` has no password. On a kernel with TCP MD5, a session where only one end has the password never comes up. Take it out:

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'configure terminal' -c 'router bgp 65001' -c 'no neighbor 10.0.13.3 password'
```

Two more reasons a session stays down: a neighbour that is not on a shared link, such as a loopback address, since eBGP packets are sent with a TTL of 1 unless `neighbor ADDRESS ebgp-multihop` raises it; and a filter on port 179 between the two.

## Filtering

`ALL` accepts whatever a neighbour sends. Real sessions accept what was agreed: a customer's own prefixes, for example. A **prefix-list** is a list of prefixes, each `permit` or `deny`; a route-map entry matches the routes the prefix-list permits. Accept only 10.3.0.0/24 from `r3`. **`soft-reconfiguration inbound`** makes `r1` keep a copy of everything `r3` sends, filtered or not, to look at:

```console runnable
$ cat > ~/frr/r1-filter.conf <<'EOF'
> ip prefix-list FROM-R3 seq 5 permit 10.3.0.0/24
> !
> route-map R3-IN permit 10
>  match ip address prefix-list FROM-R3
> !
> router bgp 65001
>  address-family ipv4 unicast
>   neighbor 10.0.13.3 soft-reconfiguration inbound
>   neighbor 10.0.13.3 route-map R3-IN in
> EOF

$ sudo vtysh -N r1 --config_dir ~/frr -f ~/frr/r1-filter.conf > /dev/null
[62499|zebra] done
[62498|mgmtd] done
[62505|bgpd] done

$ for i in $(seq 30); do sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp ipv4 unicast' | grep -q '4 total paths' && break; sleep 1; done

$ sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp ipv4 unicast neighbors 10.0.13.3 received-routes' | grep -A6 'Network'
     Network          Next Hop            Metric LocPrf Weight Path
 *> 10.1.0.0/24      10.0.13.3                              0 65003 65001 i
 *> 10.2.0.0/24      10.0.13.3                              0 65003 65002 i
 *> 10.3.0.0/24      10.0.13.3                0             0 65003 i

Total number of prefixes 3 (2 filtered)

$ sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp ipv4 unicast neighbors 10.0.13.3 filtered-routes' | grep -A6 'Network'
     Network          Next Hop            Metric LocPrf Weight Path
 *> 10.1.0.0/24      10.0.13.3                              0 65003 65001 i
 *> 10.2.0.0/24      10.0.13.3                              0 65003 65002 i

Total number of prefixes 2

$ sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp ipv4 unicast neighbors 10.0.13.3 routes' | grep -A6 'Network'
     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.3.0.0/24      10.0.13.3                0             0 65003 i

Displayed 1 routes and 4 total paths
```

`received-routes` is what `r3` sent, three prefixes; `filtered-routes` the two the route-map refused; `routes` the one accepted. A route-map ends with an invisible `deny`: a route that matches no entry is refused, so `R3-IN` refuses all but 10.3.0.0/24. A prefix-list matches the exact prefix unless it says more: `permit 10.0.0.0/8 le 24` matches 10.0.0.0/8 and every prefix inside it up to /24 long, and `ge` sets a shortest length the same way. A prefix-list too ends with an invisible `deny`.

What you send matters as much. `r2` is a customer of `r1` and of `r3`, and passes each the other's routes, so they may send traffic for each other through `r2`, which it pays for: a **route leak**, the cause of many internet outages. `r2` should send only its own prefixes. An **AS-path access list** matches routes by their AS path, a regular expression: `^$`, an empty path, is a route from this AS itself:

```console runnable
$ cat > ~/frr/r2-own.conf <<'EOF'
> bgp as-path access-list OWN seq 5 permit ^$
> !
> route-map OWN-ONLY permit 10
>  match as-path OWN
> !
> router bgp 65002
>  address-family ipv4 unicast
>   neighbor 10.0.12.1 route-map OWN-ONLY out
>   neighbor 10.0.23.3 route-map OWN-ONLY out
> EOF

$ sudo vtysh -N r2 --config_dir ~/frr -f ~/frr/r2-own.conf > /dev/null
[62623|zebra] done
[62622|mgmtd] done
[62629|bgpd] done

$ for i in $(seq 30); do sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp ipv4 unicast' | grep -q '3 total paths' && break; sleep 1; done

$ sudo vtysh -N r2 --config_dir ~/frr -c 'show bgp ipv4 unicast neighbors 10.0.12.1 advertised-routes' | grep -A4 'Network'
     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.2.0.0/24      0.0.0.0                  0         32768 i

Total number of prefixes 1

$ sudo vtysh -N r1 --config_dir ~/frr -c 'show bgp ipv4 unicast' | grep -A5 'Network'
     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.1.0.0/24      0.0.0.0                  0         32768 i
 *>  10.2.0.0/24      10.0.12.2                0             0 65002 i
 *>  10.3.0.0/24      10.0.13.3                0             0 65003 i

Displayed 3 routes and 3 total paths
```

`r2` advertises one prefix, its own, and `r1` has one path to each network. If the link between `r1` and `r3` breaks now, they cannot reach each other: `r2` no longer carries their traffic, which is what it wanted.

## The configuration

```console runnable
$ sudo vtysh -N r1 --config_dir ~/frr -c 'show running-config'
Building configuration...

Current configuration:
!
frr version 10.5.1
frr defaults traditional
hostname node1
!
ip prefix-list FROM-R3 seq 5 permit 10.3.0.0/24
!
route-map ALL permit 10
exit
!
route-map FROM-R2 permit 10
 set local-preference 200
exit
!
route-map R3-IN permit 10
 match ip address prefix-list FROM-R3
exit
!
router bgp 65001
 bgp router-id 10.0.12.1
 neighbor 10.0.12.2 remote-as 65002
 neighbor 10.0.12.2 timers 3 9
 neighbor 10.0.13.3 remote-as 65003
 !
 address-family ipv4 unicast
  network 10.1.0.0/24
  neighbor 10.0.12.2 route-map ALL in
  neighbor 10.0.12.2 route-map ALL out
  neighbor 10.0.13.3 soft-reconfiguration inbound
  neighbor 10.0.13.3 route-map R3-IN in
  neighbor 10.0.13.3 route-map ALL out
 exit-address-family
exit
!
end
```

`Building configuration...` and `Current configuration:` come before every running configuration. Everything sent to `r1`, from its three files and at the prompt, is there, in FRR's order: the prefix-list and the route-maps first, each closed by `exit`, then `router bgp`, with the session settings above the address family and the routes and policies inside it, closed by `exit-address-family`. `FROM-R2` is still there, though no session uses it: a route-map stays until `no route-map FROM-R2` removes it. The password is gone, and the timers stay. `write memory` saves it all, as in the OSPF lesson.

## Cleaning up

```console runnable
$ for n in r1 r2 r3 h1 h3; do sudo ip netns pids $n | xargs -r sudo kill; done

$ for n in r1 r2 r3 h1 h3; do sudo ip netns delete $n; done; sudo rm -rf /run/frr/r1 /run/frr/r2 /run/frr/r3; rm -rf ~/frr
```

## Mistakes

- **An eBGP session with no policy.** It comes up and carries nothing, `(Policy)` in `show bgp summary`. Give it a route-map in each direction. `no bgp ebgp-requires-policy` turns the rule off, and with it the protection.
- **A `network` line for a prefix the router has no route to.** Nothing is announced. Add the route, a blackhole for a summary, or fix the mask: `network` matches the exact prefix.
- **The wrong `remote-as`.** The session fails with `Bad Peer AS`, again and again.
- **Timers changed on a running session.** They apply when the session restarts: `clear bgp ADDRESS`.
- **A password on a kernel without TCP MD5.** FRR keeps it in the configuration and the session runs unsigned. `show bgp neighbors` and the error at the prompt say so.
- **Peering with a loopback address over eBGP.** The packets leave with a TTL of 1. Add `ebgp-multihop`, and a route to the address.
- **A route-map with no matching entry.** Its invisible last `deny` refuses everything else, so a filter for one prefix refuses the rest.
- **Passing one provider's routes to another.** A route leak. Send your own prefixes, and your customers'.

## Check yourself

```quiz
id: bgp-as
question: "What is an autonomous system?"
options:
  - text: "A network under one administration, with its own routing policy and an AS number"
    correct: true
  - "A router that runs BGP"
  - "A group of OSPF areas"
  - "A network that needs no default route"
explain: "BGP exchanges routes between autonomous systems; inside one, an IGP such as OSPF finds the paths."
```

```quiz
id: bgp-vs-ospf
question: "How does a BGP router find its neighbours?"
options:
  - text: "It doesn't: each neighbour's address and AS are in its configuration, and it opens a TCP connection to port 179"
    correct: true
  - "It sends hellos on every interface, as OSPF does"
  - "It listens for broadcasts on port 179"
  - "It asks the registry that gave out its AS number"
explain: "BGP sessions are configured on both ends, and run over TCP."
```

```quiz
id: bgp-policy-state
question: "`show bgp summary` shows a session to an eBGP neighbour as `(Policy) (Policy)`. What is wrong?"
options:
  - text: "Nothing is broken: the session is up, and no route-map is applied to it, so it carries no routes"
    correct: true
  - "The neighbour refused the connection"
  - "The two routers are in the same AS"
  - "The neighbour has a password and this router does not"
explain: "RFC 8212: an eBGP session without a policy accepts and sends nothing. FRR's `bgp ebgp-requires-policy` enforces it."
```

```quiz
id: bgp-best
question: "A router has two paths to one prefix: one with AS path `65002 65003` and local preference 200, one with AS path `65003` and local preference 100. Which is best?"
options:
  - text: "The path through `65002 65003`, since local preference is compared before the AS path"
    correct: true
  - "The path through `65003`, since its AS path is shorter"
  - "Both, as an equal-cost multipath"
  - "Whichever arrived first"
explain: "Weight, then local preference, then the AS path length. Local preference is how a network chooses where its traffic leaves."
```

```quiz
id: bgp-prepend
question: "Why would a network prepend its own AS number several times to what it sends on one session?"
options:
  - text: "To make that path look longer, so other networks prefer another way to reach it"
    correct: true
  - "To make its routes win on that session"
  - "To stop the neighbour from passing the routes on"
  - "To protect the session from forged segments"
explain: "The AS path length is how other ASes choose, after their own local preference. Prepending asks; it cannot force."
```

```quiz
id: bgp-loop
question: "How does BGP keep a route from going round in a loop between ASes?"
options:
  - text: "A router refuses a path whose AS path already contains its own AS"
    correct: true
  - "Every path has a TTL that runs out"
  - "The routers run SPF over the AS graph"
  - "Each AS accepts a prefix only once a day"
explain: "The AS path records every AS a route passed through. `show bgp neighbors` counts the refusals as `AS-PATH loop`."
```

```quiz
id: bgp-hold
question: "A neighbour's `bgpd` hangs, and the link stays up. With FRR's default timers, when does the session drop?"
options:
  - text: "When nothing has been heard from it for the hold time, 180 seconds"
    correct: true
  - "At once"
  - "After 60 seconds, the keepalive interval"
  - "Never, while the TCP connection is open"
explain: "A broken directly connected link drops the session at once. A silent neighbour is found by the hold timer, and the router sends `Hold Timer Expired`."
```

```quiz
id: bgp-leak
question: "A network connected to two providers passes each provider's routes to the other. What is that called?"
options:
  - text: "A route leak: the providers may send each other's traffic through it"
    correct: true
  - "Multihoming"
  - "Route reflection"
  - "AS-path prepending"
explain: "A customer should send only its own prefixes and its customers'. An AS-path list such as `^$` matches the network's own routes."
```

```command
id: bgp-summary-cmd
question: "Show the BGP sessions of the FRR instance `r1`, with `vtysh`."
accept:
  - "sudo vtysh -N r1 -c 'show bgp summary'"
pattern: '^(sudo )?vtysh -N r1 (--config_dir \S+ )?-c (''show (bgp|ip bgp|bgp ipv4 unicast|bgp ipv4) summary''|"show (bgp|ip bgp|bgp ipv4 unicast|bgp ipv4) summary")$'
explain: "One row per neighbour, with the state, or the number of prefixes received."
```

```command
id: bgp-neighbor-cmd
question: "At `vtysh`'s prompt, inside `router bgp 65001`, what line makes 192.0.2.1 a neighbour in AS 64500?"
accept:
  - "neighbor 192.0.2.1 remote-as 64500"
pattern: '^neighbor 192\.0\.2\.1 remote-as 64500$'
explain: "The neighbour's address and the AS it must be in. An AS other than your own makes it eBGP."
```

## Practice

```task
id: bgp-no-routes
title: A session that carries nothing
goal: |
  `b1`, in AS 65101, and `b2`, in AS 65102, share 10.81.0.0/24, and their BGP session is up. `b2` announces 10.81.2.0/24 and `b1` announces 10.81.1.0/24, and neither learns the other's. `b2`'s side is right. Make `b1` accept and send routes on the session with a route-map, so each learns the other's network through BGP. Keep `bgp ebgp-requires-policy` on.
setup: |
  for n in b1 b2; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill; done
  for n in b1 b2; do for i in $(seq 1 50); do [ -z "$(sudo ip netns pids $n 2>/dev/null)" ] && break; sleep 0.1; done; sudo ip netns delete $n 2>/dev/null; done
  sudo rm -rf /run/frr/b1 /run/frr/b2
  for n in b1 b2; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n b1 link add eth2 type veth peer name eth1 netns b2
  sudo ip -n b1 addr add 10.81.0.1/24 dev eth2; sudo ip -n b1 link set eth2 up
  sudo ip -n b2 addr add 10.81.0.2/24 dev eth1; sudo ip -n b2 link set eth1 up
  sudo ip -n b1 link add lan0 type dummy; sudo ip -n b1 addr add 10.81.1.1/24 dev lan0; sudo ip -n b1 link set lan0 up
  sudo ip -n b2 link add lan0 type dummy; sudo ip -n b2 addr add 10.81.2.1/24 dev lan0; sudo ip -n b2 link set lan0 up
  for n in b1 b2; do sudo install -d -o frr -g frr /run/frr/$n; for d in mgmtd zebra bgpd; do sudo ip netns exec $n /usr/lib/frr/$d -d -N $n --limit-fds 1024; done; done
  sudo vtysh -N b1 -c 'configure terminal' -c 'router bgp 65101' -c 'bgp router-id 10.81.0.1' -c 'neighbor 10.81.0.2 remote-as 65102' -c 'address-family ipv4 unicast' -c 'network 10.81.1.0/24' > /dev/null 2>&1
  sudo vtysh -N b2 -c 'configure terminal' -c 'route-map ALL permit 10' -c 'exit' -c 'router bgp 65102' -c 'bgp router-id 10.81.0.2' -c 'neighbor 10.81.0.1 remote-as 65101' -c 'address-family ipv4 unicast' -c 'network 10.81.2.0/24' -c 'neighbor 10.81.0.1 route-map ALL in' -c 'neighbor 10.81.0.1 route-map ALL out' > /dev/null 2>&1
hints:
  - '`sudo vtysh -N b1 -c ''show bgp summary''` shows `(Policy)`: an eBGP session with no route-map carries nothing.'
  - 'Make a route-map that permits everything, `route-map ALL permit 10`, and apply it to the neighbour `in` and `out`, inside `address-family ipv4 unicast`.'
  - '`sudo vtysh -N b1 -c ''configure terminal'' -c ''route-map ALL permit 10'' -c ''exit'' -c ''router bgp 65101'' -c ''address-family ipv4 unicast'' -c ''neighbor 10.81.0.2 route-map ALL in'' -c ''neighbor 10.81.0.2 route-map ALL out''`.'
checks:
  - name: b1 learns 10.81.2.0/24 through BGP
    run: |
      for i in $(seq 1 60); do sudo ip -n b1 route show 10.81.2.0/24 | grep -q 'proto bgp' && break; sleep 0.5; done
      sudo ip -n b1 route show 10.81.2.0/24 | grep -o 'via 10.81.0.2 dev eth2 proto bgp' || echo "no BGP route to 10.81.2.0/24 on b1"
    expect: via 10.81.0.2 dev eth2 proto bgp
  - name: b2 learns 10.81.1.0/24 through BGP
    run: |
      for i in $(seq 1 60); do sudo ip -n b2 route show 10.81.1.0/24 | grep -q 'proto bgp' && break; sleep 0.5; done
      sudo ip -n b2 route show 10.81.1.0/24 | grep -o 'via 10.81.0.1 dev eth1 proto bgp' || echo "no BGP route to 10.81.1.0/24 on b2"
    expect: via 10.81.0.1 dev eth1 proto bgp
  - name: b1 still requires a policy on eBGP sessions
    run: |
      sudo vtysh -N b1 -c 'show running-config' 2>/dev/null | grep -q 'no bgp ebgp-requires-policy' && echo "ebgp-requires-policy is off" || echo "ebgp-requires-policy is on"
    expect: ebgp-requires-policy is on
solution: |
  sudo vtysh -N b1 -c 'configure terminal' -c 'route-map ALL permit 10' -c 'exit' -c 'router bgp 65101' -c 'address-family ipv4 unicast' -c 'neighbor 10.81.0.2 route-map ALL in' -c 'neighbor 10.81.0.2 route-map ALL out'
```

```task
id: bgp-way-out
title: The cheaper way out
goal: |
  `b1`, in AS 65201, has two neighbours: `b3`, in AS 65203, straight across 10.82.13.0/24, and `b2`, in AS 65202, at 10.82.12.2, which also peers with `b3`. `b1` reaches `b3`'s network, 10.82.3.0/24, over the direct link, the shorter AS path. Traffic through `b2` costs less. Make `b1` send it through `b2` by giving the routes it accepts from `b2` a higher local preference, and keep both sessions up.
setup: |
  for n in b1 b2 b3; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill; done
  for n in b1 b2 b3; do for i in $(seq 1 50); do [ -z "$(sudo ip netns pids $n 2>/dev/null)" ] && break; sleep 0.1; done; sudo ip netns delete $n 2>/dev/null; done
  sudo rm -rf /run/frr/b1 /run/frr/b2 /run/frr/b3
  for n in b1 b2 b3; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n b1 link add eth2 type veth peer name eth1 netns b2
  sudo ip -n b1 link add eth3 type veth peer name eth1 netns b3
  sudo ip -n b2 link add eth3 type veth peer name eth2 netns b3
  for a in b1:eth2:10.82.12.1 b2:eth1:10.82.12.2 b1:eth3:10.82.13.1 b3:eth1:10.82.13.3 b2:eth3:10.82.23.2 b3:eth2:10.82.23.3; do
    n=${a%%:*}; r=${a#*:}; d=${r%%:*}; ip=${r#*:}
    sudo ip -n $n addr add $ip/24 dev $d; sudo ip -n $n link set $d up
  done
  sudo ip -n b3 link add lan0 type dummy; sudo ip -n b3 addr add 10.82.3.1/24 dev lan0; sudo ip -n b3 link set lan0 up
  for n in b1 b2 b3; do sudo install -d -o frr -g frr /run/frr/$n; for d in mgmtd zebra bgpd; do sudo ip netns exec $n /usr/lib/frr/$d -d -N $n --limit-fds 1024; done; done
  for p in "b1 65201 10.82.12.2 65202 10.82.13.3 65203" "b2 65202 10.82.12.1 65201 10.82.23.3 65203" "b3 65203 10.82.13.1 65201 10.82.23.2 65202"; do
    set -- $p
    sudo vtysh -N $1 -c 'configure terminal' -c 'route-map ALL permit 10' -c 'exit' -c "router bgp $2" -c "neighbor $3 remote-as $4" -c "neighbor $5 remote-as $6" -c 'address-family ipv4 unicast' -c "neighbor $3 route-map ALL in" -c "neighbor $3 route-map ALL out" -c "neighbor $5 route-map ALL in" -c "neighbor $5 route-map ALL out" > /dev/null 2>&1
  done
  sudo vtysh -N b3 -c 'configure terminal' -c 'router bgp 65203' -c 'address-family ipv4 unicast' -c 'network 10.82.3.0/24' > /dev/null 2>&1
hints:
  - '`sudo vtysh -N b1 -c ''show bgp ipv4 unicast 10.82.3.0/24''` shows both paths, and why the direct one is best.'
  - 'Local preference is compared before the AS path. Set it in a route-map, and apply that route-map to what `b1` accepts from 10.82.12.2.'
  - '`sudo vtysh -N b1 -c ''configure terminal'' -c ''route-map FROM-B2 permit 10'' -c ''set local-preference 200'' -c ''exit'' -c ''router bgp 65201'' -c ''address-family ipv4 unicast'' -c ''neighbor 10.82.12.2 route-map FROM-B2 in''`.'
checks:
  - name: b1 sends traffic for 10.82.3.0/24 through b2
    run: |
      for i in $(seq 1 60); do sudo ip -n b1 route show 10.82.3.0/24 | grep -q 'via 10.82.12.2 .*proto bgp' && break; sleep 0.5; done
      sudo ip -n b1 route show 10.82.3.0/24 | grep -o 'via 10.82.12.2 dev eth2 proto bgp' || echo "10.82.3.0/24 is not routed through 10.82.12.2 by BGP"
    expect: via 10.82.12.2 dev eth2 proto bgp
  - name: local preference chose the path
    run: |
      for i in $(seq 1 60); do sudo vtysh -N b1 -c 'show bgp ipv4 unicast 10.82.3.0/24' 2>/dev/null | grep -q 'best (Local Pref)' && break; sleep 0.5; done
      sudo vtysh -N b1 -c 'show bgp ipv4 unicast 10.82.3.0/24' 2>/dev/null | grep -o 'best (Local Pref)' || echo "the best path was not chosen by local preference"
    expect: best (Local Pref)
  - name: both sessions of b1 are up
    run: |
      for i in $(seq 1 60); do [ "$(sudo vtysh -N b1 -c 'show bgp summary' 2>/dev/null | grep -c -E '^10\.82\.1[23]\.[23] .* [0-9]+ +[0-9]+ N/A$')" = 2 ] && break; sleep 0.5; done
      echo "$(sudo vtysh -N b1 -c 'show bgp summary' 2>/dev/null | grep -c -E '^10\.82\.1[23]\.[23] .* [0-9]+ +[0-9]+ N/A$') sessions up"
    expect: 2 sessions up
solution: |
  sudo vtysh -N b1 -c 'configure terminal' -c 'route-map FROM-B2 permit 10' -c 'set local-preference 200' -c 'exit' -c 'router bgp 65201' -c 'address-family ipv4 unicast' -c 'neighbor 10.82.12.2 route-map FROM-B2 in'
```

```task
id: bgp-accept-one
title: Only what was agreed
goal: |
  `b1`, in AS 65301, peers with its customer `b2`, in AS 65302, at 10.83.0.2. The customer was given 10.83.1.0/24, and announces 10.83.2.0/24 as well, which `b1` accepts. Make `b1` accept only 10.83.1.0/24 from `b2`, with a prefix-list, and keep the session up.
setup: |
  for n in b1 b2; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill; done
  for n in b1 b2; do for i in $(seq 1 50); do [ -z "$(sudo ip netns pids $n 2>/dev/null)" ] && break; sleep 0.1; done; sudo ip netns delete $n 2>/dev/null; done
  sudo rm -rf /run/frr/b1 /run/frr/b2
  for n in b1 b2; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n b1 link add eth2 type veth peer name eth1 netns b2
  sudo ip -n b1 addr add 10.83.0.1/24 dev eth2; sudo ip -n b1 link set eth2 up
  sudo ip -n b2 addr add 10.83.0.2/24 dev eth1; sudo ip -n b2 link set eth1 up
  sudo ip -n b2 link add lan0 type dummy; sudo ip -n b2 addr add 10.83.1.1/24 dev lan0; sudo ip -n b2 addr add 10.83.2.1/24 dev lan0; sudo ip -n b2 link set lan0 up
  for n in b1 b2; do sudo install -d -o frr -g frr /run/frr/$n; for d in mgmtd zebra bgpd; do sudo ip netns exec $n /usr/lib/frr/$d -d -N $n --limit-fds 1024; done; done
  sudo vtysh -N b1 -c 'configure terminal' -c 'route-map ALL permit 10' -c 'exit' -c 'router bgp 65301' -c 'bgp router-id 10.83.0.1' -c 'neighbor 10.83.0.2 remote-as 65302' -c 'address-family ipv4 unicast' -c 'neighbor 10.83.0.2 route-map ALL in' -c 'neighbor 10.83.0.2 route-map ALL out' > /dev/null 2>&1
  sudo vtysh -N b2 -c 'configure terminal' -c 'route-map ALL permit 10' -c 'exit' -c 'router bgp 65302' -c 'bgp router-id 10.83.0.2' -c 'neighbor 10.83.0.1 remote-as 65301' -c 'address-family ipv4 unicast' -c 'network 10.83.1.0/24' -c 'network 10.83.2.0/24' -c 'neighbor 10.83.0.1 route-map ALL in' -c 'neighbor 10.83.0.1 route-map ALL out' > /dev/null 2>&1
hints:
  - '`sudo vtysh -N b1 -c ''show bgp ipv4 unicast''` shows both prefixes from `b2`.'
  - 'Write a prefix-list that permits 10.83.1.0/24, a route-map entry that matches it, and apply the route-map to what `b1` accepts from 10.83.0.2. A route-map refuses whatever matches no entry.'
  - '`sudo vtysh -N b1 -c ''configure terminal'' -c ''ip prefix-list FROM-B2 seq 5 permit 10.83.1.0/24'' -c ''route-map B2-IN permit 10'' -c ''match ip address prefix-list FROM-B2'' -c ''exit'' -c ''router bgp 65301'' -c ''address-family ipv4 unicast'' -c ''neighbor 10.83.0.2 route-map B2-IN in''`.'
checks:
  - name: b1 accepts 10.83.1.0/24 from b2
    run: |
      for i in $(seq 1 60); do sudo ip -n b1 route show 10.83.1.0/24 | grep -q 'proto bgp' && break; sleep 0.5; done
      sudo ip -n b1 route show 10.83.1.0/24 | grep -o 'via 10.83.0.2 dev eth2 proto bgp' || echo "no BGP route to 10.83.1.0/24 on b1"
    expect: via 10.83.0.2 dev eth2 proto bgp
  - name: b1 refuses 10.83.2.0/24
    run: |
      for i in $(seq 1 60); do sudo ip -n b1 route show 10.83.2.0/24 | grep -q . || break; sleep 0.5; done
      sudo ip -n b1 route show 10.83.2.0/24 | grep -q . && echo "b1 has a route to 10.83.2.0/24" || echo "b1 has no route to 10.83.2.0/24"
    expect: b1 has no route to 10.83.2.0/24
  - name: the session is up, with one prefix received
    run: |
      for i in $(seq 1 60); do sudo vtysh -N b1 -c 'show bgp summary' 2>/dev/null | grep -q -E '^10\.83\.0\.2 .* 1 +[0-9]+ N/A$' && break; sleep 0.5; done
      sudo vtysh -N b1 -c 'show bgp summary' 2>/dev/null | grep -q -E '^10\.83\.0\.2 .* 1 +[0-9]+ N/A$' && echo "up, 1 prefix received" || echo "the session is down, or does not carry exactly one prefix"
    expect: up, 1 prefix received
solution: |
  sudo vtysh -N b1 -c 'configure terminal' -c 'ip prefix-list FROM-B2 seq 5 permit 10.83.1.0/24' -c 'route-map B2-IN permit 10' -c 'match ip address prefix-list FROM-B2' -c 'exit' -c 'router bgp 65301' -c 'address-family ipv4 unicast' -c 'neighbor 10.83.0.2 route-map B2-IN in'
```
