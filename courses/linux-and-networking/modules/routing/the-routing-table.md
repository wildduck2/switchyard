---
id: the-routing-table
title: "The routing table"
summary: "Read every field of a route: its prefix, gateway, interface, protocol, scope, source and metric. Choose between two routes for one prefix by metric, give a prefix a route that drops, refuses or forbids, find the local table and the rules that choose a table, and read the same table with `route`, `netstat`, `routel` and for IPv6."
minutes: 40
objectives:
  - Read each field of a route in `ip route` and `ip -d route`, from the prefix and `via` to `proto`, `scope`, `src` and `metric`
  - Say which route a packet takes, by the longest prefix and then the lowest metric, and check it with `ip route get`
  - Add blackhole, unreachable and prohibit routes, and tell what each does to a packet the host sends and to one it forwards
  - Find the local table and the rules that choose a table, with `ip route show table` and `ip rule`
  - Pick the source address of a route with `src`, and list routes by protocol and scope
  - Read the table with `route -n`, `netstat -rn` and `routel`, and add and delete a route with `route`
  - Read the IPv6 table and its default metrics
sources:
  - title: "ip-route(8)"
    url: https://man7.org/linux/man-pages/man8/ip-route.8.html
  - title: "ip-rule(8)"
    url: https://man7.org/linux/man-pages/man8/ip-rule.8.html
  - title: "route(8)"
    url: https://man7.org/linux/man-pages/man8/route.8.html
  - title: "RFC 1812: Requirements for IP Version 4 Routers, 5.2.4 Route lookup"
    url: https://www.rfc-editor.org/rfc/rfc1812
  - title: "LPI 109.3: Basic network troubleshooting"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#109.3_Basic_network_troubleshooting
  - title: "LPIC-2 objective 205.2: Advanced Network Configuration"
    url: https://www.lpi.org/our-certifications/exam-201-202-objectives/
resources:
  - title: "iproute2 cheat sheet"
    url: https://baturin.org/docs/iproute2/
    kind: reference
    note: "Every `ip route` and `ip rule` form on one page, each with an example."
  - title: "Linux Advanced Routing & Traffic Control: Routing Policy Database"
    url: https://lartc.org/howto/lartc.rpdb.html
    kind: guide
    note: "The rules and the several tables behind every lookup, from the authors of iproute2's first documentation."
---

## What a route says

Every packet the kernel sends or forwards needs an answer to one question: where does it go next? The **routing table** answers it. Make a namespace to read one in, `rt`, with one interface, a dummy called `eth0` on `192.168.50.0/24`:

```console runnable
$ sudo ip netns add rt

$ sudo ip -n rt link set lo up

$ sudo ip -n rt link add eth0 type dummy

$ sudo ip -n rt addr add 192.168.50.10/24 dev eth0

$ sudo ip -n rt link set eth0 up

$ sudo ip -n rt route
192.168.50.0/24 dev eth0 proto kernel scope link src 192.168.50.10
```

The address brought one route. Read it field by field:

| Field | Here | What it says |
| --- | --- | --- |
| prefix | `192.168.50.0/24` | the destinations it covers |
| `dev` | `eth0` | the interface the packet leaves by |
| `proto` | `kernel` | who added it: the kernel, for the address |
| `scope` | `link` | its destinations are on the link, reached directly |
| `src` | `192.168.50.10` | the source address for packets this host starts |

A route with no `via` is a **connected route**: the host sends straight to the destination, after finding its MAC address with ARP. A route with `via` names a **gateway**, a router on a connected network that takes the packet on. Add two:

```console runnable
$ sudo ip -n rt route add 10.20.0.0/16 via 192.168.50.2

$ sudo ip -n rt route add default via 192.168.50.1

$ sudo ip -n rt route
default via 192.168.50.1 dev eth0
10.20.0.0/16 via 192.168.50.2 dev eth0
192.168.50.0/24 dev eth0 proto kernel scope link src 192.168.50.10
```

`ip route` leaves out the fields that have their usual value. **`ip -d route`**, for details, prints them all:

```console runnable
$ sudo ip -n rt -d route
unicast default via 192.168.50.1 dev eth0 proto boot scope global
unicast 10.20.0.0/16 via 192.168.50.2 dev eth0 proto boot scope global
unicast 192.168.50.0/24 dev eth0 proto kernel scope link src 192.168.50.10
```

Each route has a **type**, `unicast` for an ordinary one. A route added by `ip route add` has `proto boot`, which `ip route` does not print; `scope global` means its destinations are beyond a gateway; and `metric 0` is its cost, which matters only beside another route for the same prefix.

## Which route a packet takes

For each packet, the kernel takes the route whose prefix matches the destination with the most bits, the **longest prefix**, as *Subnetting* showed. Add a /24 inside the /16 and ask **`ip route get`**, which makes the same lookup and prints the answer:

```console runnable
$ sudo ip -n rt route add 10.20.30.0/24 via 192.168.50.3

$ sudo ip -n rt route get 10.20.30.40
10.20.30.40 via 192.168.50.3 dev eth0 src 192.168.50.10 uid 0
    cache

$ sudo ip -n rt route get 10.20.1.1
10.20.1.1 via 192.168.50.2 dev eth0 src 192.168.50.10 uid 0
    cache

$ sudo ip -n rt route get 203.0.113.9
203.0.113.9 via 192.168.50.1 dev eth0 src 192.168.50.10 uid 0
    cache

$ sudo ip -n rt route get 192.168.50.77
192.168.50.77 dev eth0 src 192.168.50.10 uid 0
    cache
```

10.20.30.40 matches the default, the /16 and the /24, and takes the /24 to 192.168.50.3. 10.20.1.1 is outside the /24 and takes the /16. 203.0.113.9 matches only the default. 192.168.50.77 is on the connected network: no `via`, so it goes straight to that host. `uid 0` is the user the lookup was made for, and `cache` is where the kernel would keep what it learns about this destination, such as a path MTU.

Two routes for the same prefix fit in one table when their **metrics** differ: the prefix and the metric together name a route. The lower metric wins:

```console runnable
$ sudo ip -n rt route add 10.40.0.0/16 via 192.168.50.4 metric 100

$ sudo ip -n rt route add 10.40.0.0/16 via 192.168.50.5 metric 50

$ sudo ip -n rt route show 10.40.0.0/16
10.40.0.0/16 via 192.168.50.5 dev eth0 metric 50
10.40.0.0/16 via 192.168.50.4 dev eth0 metric 100

$ sudo ip -n rt route get 10.40.1.1
10.40.1.1 via 192.168.50.5 dev eth0 src 192.168.50.10 uid 0
    cache
```

The route with metric 50 carries the traffic, and the one with 100 waits. Delete the better one, naming it by its metric, and the other takes over:

```console runnable
$ sudo ip -n rt route del 10.40.0.0/16 metric 50

$ sudo ip -n rt route get 10.40.1.1
10.40.1.1 via 192.168.50.4 dev eth0 src 192.168.50.10 uid 0
    cache
```

That is how a host keeps a second way out: two default routes, the backup with the higher metric, and *Gateways and default routes* makes one. A metric never beats a longer prefix. A /24 with a metric of 1000 still wins over the /16 for the addresses it holds:

```console runnable
$ sudo ip -n rt route add 10.40.9.0/24 via 192.168.50.6 metric 1000

$ sudo ip -n rt route get 10.40.9.9
10.40.9.9 via 192.168.50.6 dev eth0 src 192.168.50.10 uid 0
    cache
```

The order is fixed: the longest prefix first, then, among routes for that prefix, the lowest metric.

```figure route-lookup
A lookup for the destination 10.40.9.9 through the namespace rt's tables. First the rules, in order of their numbers: rule 0 looks in the local table, which holds the host's own addresses; 10.40.9.9 is not one of them, so the lookup goes on. Rule 32766 looks in the main table, where three routes hold 10.40.9.9: the default, /0; 10.40.0.0/16 via 192.168.50.4 with metric 100; and 10.40.9.0/24 via 192.168.50.6 with metric 1000. The longest prefix, the /24, wins, and only if two routes had the same prefix would their metrics decide. The route's type, unicast, sends the packet out of eth0 to the gateway 192.168.50.6. A route of type blackhole would drop it, unreachable would refuse it with No route to host, and prohibit with Permission denied.
```

## Routes that go nowhere

A route can end the journey instead of naming a next hop. Its type says how:

```console runnable
$ sudo ip -n rt route add blackhole 10.66.0.0/16

$ sudo ip -n rt route add unreachable 10.67.0.0/16

$ sudo ip -n rt route add prohibit 10.68.0.0/16

$ sudo ip -n rt route get 10.66.0.1
RTNETLINK answers: Invalid argument

$ sudo ip -n rt route get 10.67.0.1
RTNETLINK answers: No route to host

$ sudo ip -n rt route get 10.68.0.1
RTNETLINK answers: Permission denied
```

Each one fails a program on this host with its own error, as `ping` shows:

```console runnable
$ sudo ip netns exec rt ping -c 1 10.66.0.1
ping: connect: Invalid argument

$ sudo ip netns exec rt ping -c 1 10.67.0.1
ping: connect: No route to host

$ sudo ip netns exec rt ping -c 1 10.68.0.1
ping: Do you want to ping broadcast? Then -b. If not, check your local firewall rules
```

A **blackhole** route gives `Invalid argument`, `EINVAL`; an **unreachable** one, `No route to host`, `EHOSTUNREACH`; a **prohibit** one, `Permission denied`, `EACCES`, which `ping` takes for its most usual cause, a broadcast address without `-b`, and says so. Ping is wrong there: the route forbade it.

The difference that matters is to the packets a router forwards for others. Put a client behind `rt`, in a namespace `cl` joined by a veth pair:

```console runnable
$ sudo ip netns add cl

$ sudo ip -n cl link add eth0 type veth peer name eth1 netns rt

$ sudo ip -n cl addr add 192.168.60.20/24 dev eth0

$ sudo ip -n cl link set eth0 up

$ sudo ip -n rt addr add 192.168.60.1/24 dev eth1

$ sudo ip -n rt link set eth1 up

$ sudo ip -n cl route add default via 192.168.60.1
```

`rt` forwards, as every namespace here does from the start, and *Routing between networks* is about that switch. The client pings into each of the three prefixes:

```console runnable
$ sudo ip netns exec cl ping -c 1 -W 1 10.66.0.1
PING 10.66.0.1 (10.66.0.1) 56(84) bytes of data.

--- 10.66.0.1 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms

$ sudo ip netns exec cl ping -c 1 -W 1 10.67.0.1
PING 10.67.0.1 (10.67.0.1) 56(84) bytes of data.
From 192.168.60.1 icmp_seq=1 Destination Host Unreachable

--- 10.67.0.1 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms

$ sudo ip netns exec cl ping -c 1 -W 1 10.68.0.1
PING 10.68.0.1 (10.68.0.1) 56(84) bytes of data.
From 192.168.60.1 icmp_seq=1 Packet filtered

--- 10.68.0.1 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
```

The **blackhole** dropped the packet without a word, and the client waited out its second for nothing. **Unreachable** sent back an ICMP Destination Unreachable, code 1, host unreachable, which `ping` prints as `Destination Host Unreachable`; **prohibit** sent code 13, communication administratively prohibited, printed as `Packet filtered`. Both answer at once, from `rt`'s address on the client's side.

Blackholes have a use beyond dropping attacks. A router that tells others it holds `10.20.0.0/16` keeps a blackhole for the whole of it: a packet for a part of it that no longer exists then dies there, instead of following the default route back out and looping until its TTL runs out. The longer routes for the parts in use win over the blackhole, by their prefixes.

## Tables, and the rules that choose them

`ip route` shows one table, **`main`**. The kernel has more, and the host's own addresses are in another, **`local`**:

```console runnable
$ sudo ip -n rt route show table local
local 127.0.0.0/8 dev lo proto kernel scope host src 127.0.0.1
local 127.0.0.1 dev lo proto kernel scope host src 127.0.0.1
broadcast 127.255.255.255 dev lo proto kernel scope link src 127.0.0.1
local 192.168.50.10 dev eth0 proto kernel scope host src 192.168.50.10
broadcast 192.168.50.255 dev eth0 proto kernel scope link src 192.168.50.10
local 192.168.60.1 dev eth1 proto kernel scope host src 192.168.60.1
broadcast 192.168.60.255 dev eth1 proto kernel scope link src 192.168.60.1
```

`local` routes are this host's addresses, at `scope host`: a packet to one goes to the host itself, over `lo`. `broadcast` routes are the networks' broadcast addresses. The kernel writes this table for each address added, and nobody else needs to. Which table a lookup reads is the **rules**' choice:

```console runnable
$ sudo ip -n rt rule
0:	from all lookup local
32766:	from all lookup main
32767:	from all lookup default
```

The kernel reads the rules in the order of their numbers, and stops at the first table that has a matching route. Rule 0 reads `local`, so a host's own addresses always come first; rule 32766 reads `main`, where every route so far was added; and 32767 reads `default`, which is empty. That is why `ip route get` of the host's own address answers from `local`:

```console runnable
$ sudo ip -n rt route get 192.168.50.10
local 192.168.50.10 dev lo src 192.168.50.10 uid 0
    cache <local>
```

Tables have numbers, from 1 up to 4294967295, and some have names, in **`/usr/share/iproute2/rt_tables`**:

```console runnable
$ cat /usr/share/iproute2/rt_tables
#
# reserved values
#
255	local
254	main
253	default
0	unspec
#
# local
#
#1	inr.ruhep
```

On a machine of your own, a file such as `/etc/iproute2/rt_tables.d/uplink.conf` with a line like `100 uplink` names another. **`ip route show table all`** lists every table, each route with `table NAME` after it unless it is in `main`. *Policy routing* adds tables and rules of its own.

## Protocols, scopes and sources

`proto` says what put the route there, by a number with a name. The names are in `/usr/share/iproute2/rt_protos`:

```console runnable
$ grep -v '^#' /usr/share/iproute2/rt_protos
0	unspec
1	redirect
2	kernel
3	boot
4	static
8	gated
9	ra
10	mrt
11	zebra
12	bird
13	dnrouted
14	xorp
15	ntk
16	dhcp
18	keepalived
42	babel
84	ovn
99	openr
186	bgp
187	isis
188	ospf
189	rip
192	eigrp
```

`kernel` is the kernel's own, for each address. `boot` is a route added by hand, the default for `ip route add`; `static` one that a configuration added, such as a static route networkd or NetworkManager set; `dhcp` and `ra` came from a DHCP server and from a router advertisement; and `zebra`, `bgp`, `ospf` are a routing daemon's, which *OSPF* will show. A protocol can be given, and selected by:

```console runnable
$ sudo ip -n rt route add 10.50.0.0/16 via 192.168.50.7 proto static

$ sudo ip -n rt route show proto static
10.50.0.0/16 via 192.168.50.7 dev eth0

$ sudo ip -n rt route show proto kernel
192.168.50.0/24 dev eth0 scope link src 192.168.50.10
192.168.60.0/24 dev eth1 scope link src 192.168.60.1
```

Selecting by protocol is how a script finds its own routes, and `ip route flush proto static` would delete every one of that kind at once. **Scope** is how far a route's destinations are: `host` on this host, `link` on a connected network, and `global` beyond a gateway:

```console runnable
$ sudo ip -n rt route show scope link
192.168.50.0/24 dev eth0 proto kernel src 192.168.50.10
192.168.60.0/24 dev eth1 proto kernel src 192.168.60.1
```

**`src`** is the **preferred source**: the address the kernel writes as the source of packets this host starts on that route. With two addresses on one network, a route can choose between them:

```console runnable
$ sudo ip -n rt addr add 192.168.50.11/24 dev eth0

$ sudo ip -n rt route add 10.70.0.0/16 via 192.168.50.1 src 192.168.50.11

$ sudo ip -n rt route get 10.70.0.1
10.70.0.1 via 192.168.50.1 dev eth0 src 192.168.50.11 uid 0
    cache

$ sudo ip -n rt route add 10.71.0.0/16 via 192.168.50.1 src 192.168.50.99
Error: Invalid prefsrc address.
```

Packets to 10.70.0.0/16 now leave from .11. The source must be one of the host's own addresses, which 192.168.50.99 is not. A program that binds its socket to an address chooses for itself, and `src` only fills in for one that did not.

## The same table, by older tools

Scripts and older documents read the table with **`route`**, from net-tools, which *ifupdown and net-tools* met:

```console runnable
$ sudo ip netns exec rt route -n
Kernel IP routing table
Destination     Gateway         Genmask         Flags Metric Ref    Use Iface
0.0.0.0         192.168.50.1    0.0.0.0         UG    0      0        0 eth0
10.20.0.0       192.168.50.2    255.255.0.0     UG    0      0        0 eth0
10.20.30.0      192.168.50.3    255.255.255.0   UG    0      0        0 eth0
10.40.0.0       192.168.50.4    255.255.0.0     UG    100    0        0 eth0
10.40.9.0       192.168.50.6    255.255.255.0   UG    1000   0        0 eth0
10.50.0.0       192.168.50.7    255.255.0.0     UG    0      0        0 eth0
10.66.0.0       0.0.0.0         255.255.0.0     U     0      0        0 *
10.67.0.0       -               255.255.0.0     !     0      -        0 -
10.68.0.0       -               255.255.0.0     !     0      -        0 -
10.70.0.0       192.168.50.1    255.255.0.0     UG    0      0        0 eth0
192.168.50.0    0.0.0.0         255.255.255.0   U     0      0        0 eth0
192.168.60.0    0.0.0.0         255.255.255.0   U     0      0        0 eth1
```

`route` prints `main` alone, with the mask spelled out under `Genmask` and a route's kind in `Flags`: **`U`** up, **`G`** through a gateway, **`H`** to one host, and **`!`** a rejecting route, unreachable or prohibit, which it cannot tell apart. The blackhole shows as an ordinary route to the interface `*`. `Ref` and `Use` are always 0 on Linux. `-n` prints addresses as numbers, without looking each up by name. **`netstat -rn`** prints the same table. `route` adds and deletes too, with words where `ip` has a prefix:

```console runnable
$ sudo ip netns exec rt route add -net 10.90.0.0 netmask 255.255.0.0 gw 192.168.50.8

$ sudo ip -n rt route show 10.90.0.0/16
10.90.0.0/16 via 192.168.50.8 dev eth0

$ sudo ip netns exec rt route del -net 10.90.0.0 netmask 255.255.0.0
```

**`routel`**, from iproute2, lists `main` and `local` in columns, each route on one line:

```console runnable
$ sudo ip netns exec rt routel
Dst             Gateway         Prefsrc         Protocol Scope   Dev              Table
default         192.168.50.1                                     eth0
10.20.0.0/16    192.168.50.2                                     eth0
10.20.30.0/24   192.168.50.3                                     eth0
10.40.0.0/16    192.168.50.4                                     eth0
10.40.9.0/24    192.168.50.6                                     eth0
10.50.0.0/16    192.168.50.7                    static           eth0
10.66.0.0/16
10.67.0.0/16
10.68.0.0/16
10.70.0.0/16    192.168.50.1    192.168.50.11                    eth0
192.168.50.0/24                 192.168.50.10   kernel   link    eth0
192.168.60.0/24                 192.168.60.1    kernel   link    eth1
127.0.0.0/8                     127.0.0.1       kernel   host    lo               local
127.0.0.1                       127.0.0.1       kernel   host    lo               local
127.255.255.255                 127.0.0.1       kernel   link    lo               local
192.168.50.10                   192.168.50.10   kernel   host    eth0             local
192.168.50.11                   192.168.50.10   kernel   host    eth0             local
192.168.50.255                  192.168.50.10   kernel   link    eth0             local
192.168.60.1                    192.168.60.1    kernel   host    eth1             local
192.168.60.255                  192.168.60.1    kernel   link    eth1             local
```

It is a short Python program over `ip -j route`, for reading, and adds nothing `ip route show table all` does not have.

## The IPv6 table

IPv6 has a table of its own, in the same layout. Give `eth0` an IPv6 address and a route:

```console runnable
$ sudo ip -n rt addr add 2001:db8:50::10/64 dev eth0 nodad

$ sudo ip -n rt -6 route add 2001:db8:99::/48 via 2001:db8:50::1

$ sudo ip -n rt -6 route
2001:db8:50::/64 dev eth0 proto kernel metric 256 pref medium
2001:db8:99::/48 via 2001:db8:50::1 dev eth0 metric 1024 pref medium
fe80::/64 dev eth0 proto kernel metric 256 pref medium
fe80::/64 dev eth1 proto kernel metric 256 pref medium
```

IPv6 routes always show a metric: **256** for the kernel's own and **1024** for one added without one. Every interface has a route for `fe80::/64`, its link-local network. `pref medium` is a router's preference, which router advertisements carry and *IPv6 routing* reads. The lookup works as IPv4's, by the longest prefix and then the metric:

```console runnable
$ sudo ip -n rt -6 route get 2001:db8:99:1::5
2001:db8:99:1::5 from :: via 2001:db8:50::1 dev eth0 src 2001:db8:50::10 metric 1024 pref medium
```

## Cleaning up

Deleting a namespace deletes its tables, rules and interfaces with it:

```console runnable
$ sudo ip netns delete rt; sudo ip netns delete cl
```

## Mistakes

- **Taking the first route listed, or the lowest metric, as the winner.** The longest prefix wins first; metrics only choose between routes for the same prefix.
- **Reading `ip route` as the whole table.** It is `main`. The host's own addresses are in `local`, and policy routing adds more: `ip route show table all`, and `ip rule` for the order.
- **A blackhole where an error was wanted.** It drops in silence, and a client waits for its timeout. `unreachable` answers at once.
- **Believing `ping`'s broadcast message.** `Do you want to ping broadcast?` is ping's guess for `Permission denied`; a prohibit route or a firewall gives the same error.
- **A `src` that is not the host's.** `Invalid prefsrc address`: the source must be one of its own addresses.
- **Trusting `route -n` for every kind of route.** It shows `main` only, a rejecting route as `!` and a blackhole as an ordinary one.

## Check yourself

```quiz
id: rt-lookup-order
question: "The table has `10.0.0.0/8 via A metric 0`, `10.5.0.0/16 via B metric 500` and `default via C`. Where does a packet for 10.5.6.7 go?"
options:
  - text: "To B: the /16 is the longest prefix that matches, whatever its metric"
    correct: true
  - "To A: its metric is the lowest"
  - "To C: the default route is tried first"
  - "To A and B in turn"
explain: "The longest prefix decides first. Metrics compare routes for one prefix only."
```

```quiz
id: rt-two-metrics
question: "`10.40.0.0/16 via 192.168.50.4 metric 100` and `10.40.0.0/16 via 192.168.50.5 metric 50` are both in `main`. Which carries the traffic?"
options:
  - text: "The route via .5, with the lower metric"
    correct: true
  - "The route via .4, added first"
  - "Both, in turn"
  - "Neither: two routes for one prefix is an error"
explain: "Routes for one prefix with different metrics may live together; the lowest metric is used, and the other waits."
```

```quiz
id: rt-proto
question: "`ip -d route` shows `proto boot` for a route. What does it mean?"
options:
  - text: "It was added by hand, with `ip route add` and no `proto`"
    correct: true
  - "It was added while the machine was booting"
  - "The kernel added it for an address"
  - "A DHCP server sent it"
explain: "`boot` is `ip route add`'s default protocol. The kernel's own are `proto kernel`, a DHCP client's `proto dhcp`."
```

```quiz
id: rt-forwarded-types
question: "A router forwards a client's packet into a prefix. Which route type makes the client wait until its own timeout?"
options:
  - text: "`blackhole`"
    correct: true
  - "`unreachable`"
  - "`prohibit`"
  - "`unicast` via a working gateway"
explain: "A blackhole drops without an ICMP message. Unreachable and prohibit both answer with a Destination Unreachable, codes 1 and 13."
```

```quiz
id: rt-local-table
question: "`ip route` shows no route for the host's own address, 192.168.50.10. How does a packet to it get delivered?"
options:
  - text: "Rule 0 reads the `local` table first, which has a `local` route for it"
    correct: true
  - "By the connected route for 192.168.50.0/24"
  - "By ARP for its own MAC address"
  - "It is not delivered until a route is added"
explain: "The kernel writes a `local` route for every address into the `local` table, and the rule with priority 0 reads it before `main`."
```

```quiz
id: rt-scope
question: "Which scope does a connected route, such as `192.168.50.0/24 dev eth0 proto kernel`, have?"
options:
  - text: "`link`: its destinations are on the attached network"
    correct: true
  - "`host`: they are on this host"
  - "`global`: they are anywhere"
  - "`site`: they are in this site"
explain: "`host` is for the host's own addresses, `link` for a connected network, and `global` for destinations beyond a gateway."
```

```quiz
id: rt-route-flags
question: "`route -n` shows a line with the flags `UG`. What kind of route is it?"
options:
  - text: "An active route through a gateway"
    correct: true
  - "A route to a single host"
  - "A rejecting route"
  - "A connected route"
explain: "`U` is up and `G` gateway. A connected route has `U` alone, a host route `H`, and a rejecting route `!`."
```

```quiz
id: rt-v6-metric
question: "`ip -6 route add 2001:db8:99::/48 via 2001:db8:50::1` adds a route with no metric given. Which does it get?"
options:
  - text: "1024"
    correct: true
  - "0"
  - "256"
  - "100"
explain: "IPv6 routes added without a metric get 1024; the kernel's own, for its addresses, get 256. IPv4 routes default to 0."
```

```command
id: rt-get-cmd
question: "Ask the kernel which route a packet to 203.0.113.9 would take."
accept:
  - "ip route get 203.0.113.9"
pattern: '^(sudo )?ip (r|ro|rou|rout|route) (get|g) 203\.0\.113\.9$'
explain: "`ip route get` makes the same lookup the kernel makes for a packet, and prints the route, the interface and the source address."
```

```command
id: rt-local-cmd
question: "Show the routes in the `local` table."
accept:
  - "ip route show table local"
pattern: '^(sudo )?ip (r|ro|rou|rout|route) (show |list |ls )?(table|tab) local$'
explain: "`ip route` alone shows `main`; `table local` holds the host's own and broadcast addresses."
```

```command
id: rt-blackhole-cmd
question: "Add a route that silently drops every packet for 10.66.0.0/16."
accept:
  - "ip route add blackhole 10.66.0.0/16"
pattern: '^(sudo )?ip (r|ro|rou|rout|route) (add|a) blackhole 10\.66\.0\.0/16$'
explain: "A `blackhole` route drops without an answer; `unreachable` and `prohibit` would answer with ICMP."
```

## Practice

```task
id: rt-routes
title: Two ways out
goal: |
  The namespace `edge` has `eth0` with `192.168.70.10/24` and no other routes. Give it a default route through `192.168.70.1`, and send `10.30.0.0/16` through `192.168.70.3`.
setup: |
  sudo ip netns delete edge 2>/dev/null
  sudo ip netns add edge
  sudo ip -n edge link set lo up
  sudo ip -n edge link add eth0 type dummy
  sudo ip -n edge addr add 192.168.70.10/24 dev eth0
  sudo ip -n edge link set eth0 up
hints:
  - '`sudo ip -n edge route add default via 192.168.70.1`.'
  - '`sudo ip -n edge route add 10.30.0.0/16 via 192.168.70.3`.'
  - '`sudo ip -n edge route get 10.30.5.5` shows which gateway a packet takes.'
checks:
  - name: 10.30.5.5 goes through 192.168.70.3
    run: |
      sudo ip -n edge route get 10.30.5.5 2>&1 | head -1 | grep -o 'via [0-9.]*' || echo "no gateway for 10.30.5.5"
    expect: via 192.168.70.3
  - name: 203.0.113.9 goes through 192.168.70.1
    run: |
      sudo ip -n edge route get 203.0.113.9 2>&1 | head -1 | grep -o 'via [0-9.]*' || echo "no gateway for 203.0.113.9"
    expect: via 192.168.70.1
  - name: 192.168.70.20 is reached directly
    run: |
      sudo ip -n edge route get 192.168.70.20 2>&1 | head -1 | grep -q via && echo "192.168.70.20 goes through a gateway" || echo "192.168.70.20 is reached directly"
    expect: 192.168.70.20 is reached directly
solution: |
  sudo ip -n edge route add default via 192.168.70.1; sudo ip -n edge route add 10.30.0.0/16 via 192.168.70.3
```

```task
id: rt-prefer
title: The other gateway first
goal: |
  The namespace `edge2` has two routes for `10.80.0.0/16`: through `192.168.71.4` with metric 100, and through `192.168.71.5` with metric 200. Traffic goes through .4. Make it go through .5, and keep a route through .4 for when .5's route is gone.
setup: |
  sudo ip netns delete edge2 2>/dev/null
  sudo ip netns add edge2
  sudo ip -n edge2 link set lo up
  sudo ip -n edge2 link add eth0 type dummy
  sudo ip -n edge2 addr add 192.168.71.10/24 dev eth0
  sudo ip -n edge2 link set eth0 up
  sudo ip -n edge2 route add 10.80.0.0/16 via 192.168.71.4 metric 100
  sudo ip -n edge2 route add 10.80.0.0/16 via 192.168.71.5 metric 200
hints:
  - 'The lower metric wins. Either the route via .5 gets a metric below 100, or the route via .4 one above 200.'
  - 'A route is named by its prefix and metric: `sudo ip -n edge2 route del 10.80.0.0/16 metric 200` deletes the one via .5.'
  - 'Then add it again with `metric 50`.'
checks:
  - name: 10.80.1.1 goes through 192.168.71.5
    run: |
      sudo ip -n edge2 route get 10.80.1.1 2>&1 | head -1 | grep -o 'via [0-9.]*' || echo "no gateway for 10.80.1.1"
    expect: via 192.168.71.5
  - name: a route through .4 remains for 10.80.0.0/16
    run: |
      sudo ip -n edge2 route show 10.80.0.0/16 | grep -q 'via 192.168.71.4 ' && echo "a route through .4 remains" || echo "no route through .4"
    expect: a route through .4 remains
  - name: without the route through .5, traffic goes through .4
    run: |
      m=$(sudo ip -n edge2 -j route show 10.80.0.0/16 | jq -r '.[] | select(.gateway == "192.168.71.5") | .metric // 0' | head -1)
      [ -n "$m" ] || { echo "no route through .5"; exit 0; }
      sudo ip -n edge2 route del 10.80.0.0/16 via 192.168.71.5 metric "$m"
      sudo ip -n edge2 route get 10.80.1.1 2>&1 | head -1 | grep -o 'via [0-9.]*' || echo "no gateway for 10.80.1.1"
      sudo ip -n edge2 route add 10.80.0.0/16 via 192.168.71.5 metric "$m"
    expect: via 192.168.71.4
solution: |
  sudo ip -n edge2 route del 10.80.0.0/16 via 192.168.71.5 metric 200; sudo ip -n edge2 route add 10.80.0.0/16 via 192.168.71.5 metric 50
```

```task
id: rt-refuse
title: Say no at once
goal: |
  The client `cl2` sends everything to the router `gw2`, whose default route is a blackhole. A program on `cl2` that sends to `203.0.113.0/24` waits for its timeout. Make `gw2` answer packets for `203.0.113.0/24` at once with Destination Host Unreachable, and leave every other destination dropped as before.
setup: |
  for n in cl2 gw2; do sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add cl2; sudo ip netns add gw2
  sudo ip -n cl2 link set lo up; sudo ip -n gw2 link set lo up
  sudo ip -n cl2 link add eth0 type veth peer name eth0 netns gw2
  sudo ip -n cl2 addr add 192.168.80.20/24 dev eth0; sudo ip -n cl2 link set eth0 up
  sudo ip -n gw2 addr add 192.168.80.1/24 dev eth0; sudo ip -n gw2 link set eth0 up
  sudo ip netns exec gw2 sysctl -qw net.ipv4.ip_forward=1
  sudo ip -n cl2 route add default via 192.168.80.1
  sudo ip -n gw2 route add blackhole default
hints:
  - 'An `unreachable` route answers with ICMP host unreachable; a `blackhole` stays silent.'
  - 'The route goes in `gw2`, the router, and its /24 is longer than the default''s /0.'
  - '`sudo ip netns exec cl2 ping -c 1 -W 1 203.0.113.5` shows the answer.'
checks:
  - name: cl2 hears Destination Host Unreachable for 203.0.113.5
    run: |
      sudo ip netns exec cl2 ping -c 1 -W 2 203.0.113.5 2>&1 | grep -o 'From 192.168.80.1 icmp_seq=1 Destination Host Unreachable' || echo "no answer for 203.0.113.5"
    expect: From 192.168.80.1 icmp_seq=1 Destination Host Unreachable
  - name: 198.51.100.5 is still dropped without an answer
    run: |
      sudo ip netns exec cl2 ping -c 1 -W 2 198.51.100.5 2>&1 | grep -q 'From ' && echo "gw2 answers for 198.51.100.5" || echo "198.51.100.5 is dropped"
    expect: 198.51.100.5 is dropped
  - name: gw2 keeps its blackhole default
    run: |
      sudo ip -n gw2 route show default
    expect: blackhole default
solution: |
  sudo ip -n gw2 route add unreachable 203.0.113.0/24
```
