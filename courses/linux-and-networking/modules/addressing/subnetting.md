---
id: subnetting
title: "Subnetting"
summary: "Split one network into smaller ones: into equal subnets by moving the prefix's line to the right, and into subnets of the sizes each part needs, the largest first. Then go the other way, summarise many routes into one, and watch a router choose the longest prefix that matches. Last, the host whose prefix is too long to reach its own router."
minutes: 45
objectives:
  - Split a network into equal subnets, and say how many there are and how many hosts each holds
  - Plan subnets of different sizes inside one network without overlap, the largest first
  - Summarise a set of networks into the fewest prefixes that cover exactly them, and no more
  - Predict which of several matching routes the kernel picks
  - Find and fix a host whose prefix is too short or too long for its network
sources:
  - title: "RFC 950: Internet Standard Subnetting Procedure"
    url: https://www.rfc-editor.org/rfc/rfc950
  - title: "RFC 4632: Classless Inter-domain Routing (CIDR)"
    url: https://www.rfc-editor.org/rfc/rfc4632
  - title: "RFC 1878: Variable Length Subnet Table For IPv4"
    url: https://www.rfc-editor.org/rfc/rfc1878
  - title: "LPI 109.1: Fundamentals of internet protocols"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#109.1_Fundamentals_of_internet_protocols
  - title: "ipcalc(1)"
    url: https://manpages.debian.org/trixie/ipcalc/ipcalc.1.en.html
  - title: "ip-route(8)"
    url: https://man7.org/linux/man-pages/man8/ip-route.8.html
  - title: "Python: ipaddress"
    url: https://docs.python.org/3/library/ipaddress.html
resources:
  - title: "RFC 4632, section 3.1: Basic concept and prefix notation"
    url: https://www.rfc-editor.org/rfc/rfc4632#section-3.1
    kind: reference
    note: "Why a prefix must start on a multiple of its own size, in the words of the RFC that made prefixes of any length."
---

## Moving the line

*IPv4 addresses* drew a line through an address: the network part on the left, the host part on the right. **Subnetting** moves the line to the right. Each bit the network part takes from the host part doubles the number of networks and halves the size of each. A /24 for four departments becomes four /26s: two bits more for the network, so 2² = 4 subnets, and six bits left for hosts, 2⁶ = 64 addresses, 62 hosts. Given a second mask, ipcalc lists the subnets:

```console runnable
$ mkdir -p ~/lab/addressing/subnetting; cd ~/lab/addressing/subnetting

$ ipcalc 10.0.0.0/24 /26
Address:   10.0.0.0             00001010.00000000.00000000. 00000000
Netmask:   255.255.255.0 = 24   11111111.11111111.11111111. 00000000
Wildcard:  0.0.0.255            00000000.00000000.00000000. 11111111
=>
Network:   10.0.0.0/24          00001010.00000000.00000000. 00000000
HostMin:   10.0.0.1             00001010.00000000.00000000. 00000001
HostMax:   10.0.0.254           00001010.00000000.00000000. 11111110
Broadcast: 10.0.0.255           00001010.00000000.00000000. 11111111
Hosts/Net: 254                   Class A, Private Internet

Subnets after transition from /24 to /26

Netmask:   255.255.255.192 = 26 11111111.11111111.11111111.11 000000
Wildcard:  0.0.0.63             00000000.00000000.00000000.00 111111

 1.
Network:   10.0.0.0/26          00001010.00000000.00000000.00 000000
HostMin:   10.0.0.1             00001010.00000000.00000000.00 000001
HostMax:   10.0.0.62            00001010.00000000.00000000.00 111110
Broadcast: 10.0.0.63            00001010.00000000.00000000.00 111111
Hosts/Net: 62                    Class A, Private Internet

 2.
Network:   10.0.0.64/26         00001010.00000000.00000000.01 000000
HostMin:   10.0.0.65            00001010.00000000.00000000.01 000001
HostMax:   10.0.0.126           00001010.00000000.00000000.01 111110
Broadcast: 10.0.0.127           00001010.00000000.00000000.01 111111
Hosts/Net: 62                    Class A, Private Internet

 3.
Network:   10.0.0.128/26        00001010.00000000.00000000.10 000000
HostMin:   10.0.0.129           00001010.00000000.00000000.10 000001
HostMax:   10.0.0.190           00001010.00000000.00000000.10 111110
Broadcast: 10.0.0.191           00001010.00000000.00000000.10 111111
Hosts/Net: 62                    Class A, Private Internet

 4.
Network:   10.0.0.192/26        00001010.00000000.00000000.11 000000
HostMin:   10.0.0.193           00001010.00000000.00000000.11 000001
HostMax:   10.0.0.254           00001010.00000000.00000000.11 111110
Broadcast: 10.0.0.255           00001010.00000000.00000000.11 111111
Hosts/Net: 62                    Class A, Private Internet


Subnets:   4
Hosts:     248
```

First the network as it was, a /24. Then **`Subnets after transition from /24 to /26`**, with the new netmask, `255.255.255.192`, whose binary marks the two bits taken, and the four subnets, each with its network, host range and broadcast address. The binary column shows what tells them apart: the two bits after the old prefix, `00`, `01`, `10` and `11`, which make the fourth byte start at 0, 64, 128 and 192. Last, **`Subnets: 4`** and **`Hosts: 248`**, four times 62: splitting cost six addresses, a network and a broadcast address for each new subnet, less the two the /24 had.

| Bits taken from a /24 | Prefix | Subnets | Addresses each | Hosts each |
|---|---|---|---|---|
| 1 | /25 | 2 | 128 | 126 |
| 2 | /26 | 4 | 64 | 62 |
| 3 | /27 | 8 | 32 | 30 |
| 4 | /28 | 16 | 16 | 14 |
| 5 | /29 | 32 | 8 | 6 |
| 6 | /30 | 64 | 4 | 2 |

Python's `ipaddress` lists them too, given the new prefix. `print(*...)` prints each item, and `sep` puts a line between them:

```console runnable
$ python3 -c 'import ipaddress; print(*ipaddress.ip_network("10.0.0.0/24").subnets(new_prefix=26), sep="\n")'
10.0.0.0/26
10.0.0.64/26
10.0.0.128/26
10.0.0.192/26
```

## Subnets of different sizes

Departments are not all one size. Splitting into subnets of different prefixes, each as small as its hosts allow, is **variable-length subnetting**, VLSM. ipcalc's **`-s`**, split, takes the number of hosts each needs, then the network to cut them from:

```console runnable
$ ipcalc -b -s 100 50 20 10.20.0.0/24
Address:   10.20.0.0
Netmask:   255.255.255.0 = 24
Wildcard:  0.0.0.255
=>
Network:   10.20.0.0/24
HostMin:   10.20.0.1
HostMax:   10.20.0.254
Broadcast: 10.20.0.255
Hosts/Net: 254                   Class A, Private Internet

1. Requested size: 100 hosts
Netmask:   255.255.255.128 = 25
Network:   10.20.0.0/25
HostMin:   10.20.0.1
HostMax:   10.20.0.126
Broadcast: 10.20.0.127
Hosts/Net: 126                   Class A, Private Internet

2. Requested size: 50 hosts
Netmask:   255.255.255.192 = 26
Network:   10.20.0.128/26
HostMin:   10.20.0.129
HostMax:   10.20.0.190
Broadcast: 10.20.0.191
Hosts/Net: 62                    Class A, Private Internet

3. Requested size: 20 hosts
Netmask:   255.255.255.224 = 27
Network:   10.20.0.192/27
HostMin:   10.20.0.193
HostMax:   10.20.0.222
Broadcast: 10.20.0.223
Hosts/Net: 30                    Class A, Private Internet

Needed size:  224 addresses.
Used network: 10.20.0.0/24
Unused:
10.20.0.224/27
```

For each request, ipcalc gives the smallest subnet that holds it: 100 hosts need a /25, 126 hosts, since a /26 holds only 62; 50 need a /26; 20 need a /27, 30 hosts. **`Needed size`**, 224 addresses, is 128 + 64 + 32. **`Used network`** is the network they were cut from, and under **`Unused`**, `10.20.0.224/27` is what is left of it for later.

ipcalc placed the largest first, and that is the rule when planning by hand. A subnet must start on a multiple of its own size: a /26, 64 addresses, may start at .0, .64, .128 or .192 and nowhere else, since its host bits must all be 0 at its start. Take the smallest first, a /27 at `10.20.0.0`, and the /26 cannot go straight after it at .32:

```console runnable
$ ipcalc -b 10.20.0.32/26 | grep Network
Network:   10.20.0.0/26
```

The network that `10.20.0.32/26` is in starts at .0, on top of the /27. The /26 has to wait for .64, and .32 to .63 is left as a hole. Largest first, each subnet ends on a boundary the next one can start on, and nothing is wasted. A plan written by hand is worth checking for overlaps; `ipaddress` does it with **`overlaps`**:

```console runnable
$ python3 -c 'import ipaddress as i; print(i.ip_network("10.20.0.0/25").overlaps(i.ip_network("10.20.0.64/26")))'
True
```

`True`: 10.20.0.64/26 is inside the /25, which runs to .127. Links between two routers, with only two hosts, take a /30, or a /31 where both ends support RFC 3021.

## Summarising routes

A router keeps a route for each network it knows. Where many networks lie the same way, one **summary route**, or aggregate, a shorter prefix that covers them all, can stand for them. Build a router with two neighbours, each on a /30 link:

```console runnable
$ sudo ip netns add r; sudo ip netns add n1; sudo ip netns add n2

$ sudo ip -n r link add eth1 type veth peer eth0 netns n1; sudo ip -n r link add eth2 type veth peer eth0 netns n2

$ sudo ip -n r addr add 10.255.0.1/30 dev eth1; sudo ip -n r addr add 10.255.1.1/30 dev eth2

$ sudo ip -n n1 addr add 10.255.0.2/30 dev eth0; sudo ip -n n2 addr add 10.255.1.2/30 dev eth0

$ for d in eth1 eth2; do sudo ip -n r link set $d up; done; for n in n1 n2; do sudo ip -n $n link set eth0 up; done
```

Four networks lie beyond `n1`, at 10.255.0.2, and a route for each:

```console runnable
$ for i in 0 1 2 3; do sudo ip -n r route add 10.1.$i.0/24 via 10.255.0.2; done

$ sudo ip -n r route
10.1.0.0/24 via 10.255.0.2 dev eth1
10.1.1.0/24 via 10.255.0.2 dev eth1
10.1.2.0/24 via 10.255.0.2 dev eth1
10.1.3.0/24 via 10.255.0.2 dev eth1
10.255.0.0/30 dev eth1 proto kernel scope link src 10.255.0.1
10.255.1.0/30 dev eth2 proto kernel scope link src 10.255.1.1
```

`10.1.0.0/24 via 10.255.0.2 dev eth1`: packets for that network go to the router at 10.255.0.2, out of `eth1`. *Routing* reads the routing table in full. The four networks are 10.1.0.x to 10.1.3.x, and their third bytes, 0 to 3, are `000000|00` to `000000|11`: all four share the first 22 bits, so one /22 is exactly them. ipcalc finds the prefixes that cover a range of addresses, given its first and last with a `-` between:

```console runnable
$ ipcalc 10.1.0.0 - 10.1.3.255
deaggregate 10.1.0.0 - 10.1.3.255
10.1.0.0/22

$ ipcalc 10.1.0.0 - 10.1.2.255
deaggregate 10.1.0.0 - 10.1.2.255
10.1.0.0/23
10.1.2.0/24
```

The first range is one block, `10.1.0.0/22`. The second, three networks, is not: no single prefix covers 10.1.0.0 to 10.1.2.255 and nothing more, so it takes two, a /23 and a /24. Python's **`collapse_addresses`** joins a list of networks the same way:

```console runnable
$ python3 -c 'import ipaddress as i; print(*i.collapse_addresses(i.ip_network(n) for n in ["10.1.0.0/24", "10.1.1.0/24", "10.1.3.0/24"]))'
10.1.0.0/23 10.1.3.0/24
```

With 10.1.2.0/24 missing from the list, the summary cannot be a /22: that would claim 10.1.2.x too, and send its packets towards a network that is not there. Replace the four routes with their summary:

```console runnable
$ for i in 0 1 2 3; do sudo ip -n r route del 10.1.$i.0/24; done

$ sudo ip -n r route add 10.1.0.0/22 via 10.255.0.2
```

## The longest prefix wins

Routes may overlap, and often do on purpose. Say 10.1.2.0/24 moves behind `n2`. The summary still covers it; add a route for it alone, and a **default route**, `0.0.0.0/0`, the shortest prefix of all, which matches every address:

```console runnable
$ sudo ip -n r route add 10.1.2.0/24 via 10.255.1.2

$ sudo ip -n r route add default via 10.255.0.2

$ sudo ip -n r route
default via 10.255.0.2 dev eth1
10.1.0.0/22 via 10.255.0.2 dev eth1
10.1.2.0/24 via 10.255.1.2 dev eth2
10.255.0.0/30 dev eth1 proto kernel scope link src 10.255.0.1
10.255.1.0/30 dev eth2 proto kernel scope link src 10.255.1.1
```

Three routes now match 10.1.2.9. **`ip route show match ADDRESS`** lists every route whose prefix holds the address:

```console runnable
$ sudo ip -n r route show match 10.1.2.9
default via 10.255.0.2 dev eth1
10.1.0.0/22 via 10.255.0.2 dev eth1
10.1.2.0/24 via 10.255.1.2 dev eth2
```

The kernel takes the one with the **longest prefix**, the most specific: /24 beats /22, and /22 beats /0, the default. `ip route get` names the one it takes:

```console runnable
$ sudo ip -n r route get 10.1.2.9
10.1.2.9 via 10.255.1.2 dev eth2 src 10.255.1.1 uid 0
    cache

$ sudo ip -n r route get 10.1.3.9
10.1.3.9 via 10.255.0.2 dev eth1 src 10.255.0.1 uid 0
    cache

$ sudo ip -n r route get 192.0.2.1
192.0.2.1 via 10.255.0.2 dev eth1 src 10.255.0.1 uid 0
    cache
```

10.1.2.9 goes to `n2`, by the /24. 10.1.3.9 is outside the /24 and inside the /22, so it goes to `n1`. 192.0.2.1 matches only the default. That is how a summary and an exception live together: the summary sends the many one way, and a longer prefix pulls out the few that go another. **`ip route show root PREFIX`** lists the routes inside a prefix, the summary and what it holds:

```console runnable
$ sudo ip -n r route show root 10.1.0.0/16
10.1.0.0/22 via 10.255.0.2 dev eth1
10.1.2.0/24 via 10.255.1.2 dev eth2
```

Two routes for the same prefix do not fit in one table, and a gateway must be on a network the router is on:

```console runnable
$ sudo ip -n r route add 10.1.0.0/22 via 10.255.1.2
RTNETLINK answers: File exists

$ sudo ip -n r route add 10.2.0.0/16 via 10.9.9.9
Error: Nexthop has invalid gateway.
```

**`File exists`**: there is already a route for 10.1.0.0/22. `ip route replace` swaps it, and `ip route change` changes it in place. **`Nexthop has invalid gateway`**: 10.9.9.9 is on none of `r`'s networks, so `r` could not send it a frame.

## A prefix that does not fit

A host's prefix is its own idea of its network, and when it is wrong the routes it brings are wrong. Too short, and the host thinks addresses beyond its router are neighbours. A /24 cut into /26s, with a host on the second, `192.168.1.128/26`, behind a router at .129, and a server on the first, `192.168.1.0/26`:

```console runnable
$ sudo ip -all netns delete

$ for n in h r s; do sudo ip netns add $n; done

$ sudo ip -n h link add eth0 type veth peer eth0 netns r; sudo ip -n r link add eth1 type veth peer eth0 netns s

$ sudo ip -n r addr add 192.168.1.129/26 dev eth0; sudo ip -n r addr add 192.168.1.1/26 dev eth1; sudo ip -n s addr add 192.168.1.10/26 dev eth0

$ for n in h r s; do for d in lo eth0 eth1; do sudo ip -n $n link set $d up 2> /dev/null; done; done

$ sudo ip -n s route add default via 192.168.1.1; sudo ip netns exec r sysctl -q -w net.ipv4.ip_forward=1
```

The host gets the right address with the /24 a guess would give it, and the router as its gateway:

```console runnable
$ sudo ip -n h addr add 192.168.1.130/24 dev eth0; sudo ip -n h route add default via 192.168.1.129

$ sudo ip -n h route get 192.168.1.10
192.168.1.10 dev eth0 src 192.168.1.130 uid 0
    cache

$ sudo ip netns exec h ping -c 1 -W 5 192.168.1.10
PING 192.168.1.10 (192.168.1.10) 56(84) bytes of data.
From 192.168.1.130 icmp_seq=1 Destination Host Unreachable

--- 192.168.1.10 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
```

`192.168.1.10 dev eth0`, with no `via`: to `h`, the server is on its own network, so `h` asks for its MAC address with ARP. No one on `h`'s cable has that address to answer, and after three tries, three seconds, `h` reports **`Destination Host Unreachable`**, `From 192.168.1.130`, itself, and counts it in **`+1 errors`**. The router is right there, but `h` never asks it. The report is a message `h` sends itself, through `lo`, which is why the setup brought `lo` up: with `lo` down, the ping only times out with `100% packet loss`. The right prefix, /26:

```console runnable
$ sudo ip -n h addr del 192.168.1.130/24 dev eth0; sudo ip -n h addr add 192.168.1.130/26 dev eth0

$ sudo ip -n h route add default via 192.168.1.129

$ sudo ip -n h route get 192.168.1.10
192.168.1.10 via 192.168.1.129 dev eth0 src 192.168.1.130 uid 0
    cache

$ sudo ip netns exec h ping -c 1 -W 2 192.168.1.10
PING 192.168.1.10 (192.168.1.10) 56(84) bytes of data.
64 bytes from 192.168.1.10: icmp_seq=1 ttl=63 time=0.057 ms

--- 192.168.1.10 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.057/0.057/0.057/0.000 ms
```

Deleting the address took its routes with it: with no IPv4 address left on `eth0`, the kernel drops every route through it, the default route too, so it was added again. Now `via 192.168.1.129`, and the reply comes back with `ttl=63`, having crossed the router.

Too long a prefix fails the other way: the host thinks its neighbours are far away, and its own gateway may fall outside its network. `ip route add default via` then refuses with `Nexthop has invalid gateway`, as above, and the host has no default route at all.

## Cleaning up

```console runnable
$ sudo ip -all netns delete
```

## Mistakes

- **Starting a subnet on the wrong boundary.** A /26 starts on a multiple of 64. 10.20.0.32/26 is not a subnet of its own: its network is 10.20.0.0/26.
- **Planning the smallest subnets first.** They leave holes the larger ones cannot use. Place the largest first.
- **Summarising more than you have.** A summary claims every address in it. Covering 10.1.2.0/24 that is not there sends its packets the wrong way, or into a loop.
- **Expecting the first route listed to win.** The longest prefix wins, wherever it is in the table.
- **Giving a host too short a prefix.** It sends straight to hosts behind its router, and gets `Destination Host Unreachable` from itself.
- **Giving a host too long a prefix.** Its own gateway may fall outside its network, and the default route cannot be added.
- **Forgetting the routes that leave with an address.** Deleting an address deletes its connected route, and deleting an interface's last IPv4 address deletes every route through it.

## Check yourself

```quiz
id: sn-count
question: "A /22 is split into /26s. How many subnets, and how many hosts on each?"
options:
  - text: "16 subnets of 62 hosts"
    correct: true
  - "4 subnets of 254 hosts"
  - "16 subnets of 64 hosts"
  - "8 subnets of 126 hosts"
explain: "Four more bits for the network make 2⁴ = 16 subnets. Six host bits are 64 addresses, less the network and broadcast addresses."
```

```quiz
id: sn-fit
question: "Which prefix is the smallest subnet that holds 50 hosts?"
options:
  - text: "/26"
    correct: true
  - "/27"
  - "/25"
  - "/24"
explain: "A /27 holds 30 hosts and a /26 holds 62. A /25 holds 50 too, but wastes twice the addresses."
```

```quiz
id: sn-boundary
question: "Which of these is a network address, with no host bits set?"
options:
  - text: "10.20.0.192/26"
    correct: true
  - "10.20.0.32/26"
  - "10.20.0.96/26"
  - "10.20.0.160/26"
explain: "A /26 starts on a multiple of 64: .0, .64, .128 or .192."
```

```quiz
id: sn-aggregate
question: "Which single route covers exactly 172.16.8.0/24 to 172.16.15.0/24?"
options:
  - text: "172.16.8.0/21"
    correct: true
  - "172.16.8.0/22"
  - "172.16.0.0/20"
  - "172.16.8.0/20"
explain: "Eight /24s are a /21. 8 to 15 is 00001 000 to 00001 111: the first five bits of the third byte are shared, 16 + 5 = 21. 172.16.8.0/20 is no network: a /20 starts on a multiple of 16."
```

```quiz
id: sn-longest
question: "A router has `default via A`, `10.0.0.0/8 via B` and `10.5.0.0/16 via C`. Where does a packet for 10.5.6.7 go?"
options:
  - text: "To C"
    correct: true
  - "To A, the default route"
  - "To B, the first network route"
  - "To all three"
explain: "All three match. The longest prefix, /16, wins."
```

```quiz
id: sn-short
question: "A host at 192.168.1.130 has a /24, but its network is 192.168.1.128/26. What happens when it pings 192.168.1.10, on another /26 behind its router?"
options:
  - text: "It asks for 192.168.1.10 with ARP on its own cable, gets no answer, and reports the host unreachable"
    correct: true
  - "It sends the ping to its router, which forwards it"
  - "It says the network is unreachable at once"
  - "The router answers ARP for 192.168.1.10"
explain: "To the host, 192.168.1.10 is on its own /24, so it never uses its router. A Linux router does not answer ARP for other networks unless proxy ARP is turned on."
```

```command
id: sn-match-cmd
question: "List every route in the current namespace's routing table that matches the address `10.1.2.9`."
accept:
  - "ip route show match 10.1.2.9"
  - "ip route list match 10.1.2.9"
  - "ip r s match 10.1.2.9"
pattern: '^(sudo )?ip (route|r|ro) (show|list|s|ls) match 10\.1\.2\.9$'
explain: "`ip route get 10.1.2.9` names the one the kernel takes; `show match` lists every one that could."
```

## Practice

```task
id: sn-plan
title: A plan for four networks
goal: |
  Cut four subnets out of `172.16.4.0/24`: `sales`, with 60 hosts, `dev`, with 28, `lab`, with 12, and `link`, a link between two routers. Write the plan to `~/lab/addressing/subnetting/plan.txt`, one line per subnet: its name, a space, and its network with its prefix, as `sales 172.16.4.0/26`. Give each the smallest subnet that holds its hosts, inside the /24, with no two overlapping.
setup: |
  mkdir -p /home/learner/lab/addressing/subnetting; rm -f /home/learner/lab/addressing/subnetting/plan.txt
hints:
  - '60 hosts need a /26, 28 a /27, and 12 a /28. A link between two routers is a /30, or a /31.'
  - 'Place the largest first, each on a multiple of its size.'
  - '`ipcalc -b -s 60 28 12 2 172.16.4.0/24` makes the plan.'
checks:
  - name: plan.txt gives each subnet the smallest prefix, inside 172.16.4.0/24, with no overlaps
    run: |
      f=/home/learner/lab/addressing/subnetting/plan.txt; [ -f $f ] || { echo "no plan.txt"; exit 0; }
      python3 -I - $f <<'EOF'
      import ipaddress, sys
      want = {"sales": (26,), "dev": (27,), "lab": (28,), "link": (30, 31)}
      top = ipaddress.ip_network("172.16.4.0/24")
      seen = {}
      for line in open(sys.argv[1]):
          if not line.strip():
              continue
          parts = line.split()
          if len(parts) != 2 or parts[0] not in want or parts[0] in seen:
              sys.exit(print(f"a line that is not a new subnet's name and network: {line.strip()}"))
          try:
              net = ipaddress.ip_network(parts[1])
          except ValueError as e:
              sys.exit(print(f"{parts[0]}: {e}"))
          if net.prefixlen not in want[parts[0]]:
              sys.exit(print(f"{parts[0]}: /{net.prefixlen} is not the smallest subnet that holds it"))
          if not net.subnet_of(top):
              sys.exit(print(f"{parts[0]}: {net} is not inside {top}"))
          for other, o in seen.items():
              if net.overlaps(o):
                  sys.exit(print(f"{parts[0]} overlaps {other}"))
          seen[parts[0]] = net
      missing = [n for n in want if n not in seen]
      print(f"no line for {', '.join(missing)}" if missing else "the plan holds")
      EOF
    expect: the plan holds
solution: |
  cd ~/lab/addressing/subnetting; printf '%s\n' 'sales 172.16.4.0/26' 'dev 172.16.4.64/27' 'lab 172.16.4.96/28' 'link 172.16.4.112/30' > plan.txt
```

```task
id: sn-summary
title: One route for eight
goal: |
  The router `r` has eight routes, for `10.8.0.0/24` to `10.8.7.0/24`, all via `10.255.0.2`. Replace them with one route that covers exactly those eight networks, via the same gateway.
setup: |
  for n in r n1 n2 h s s1 srv sw; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add r; sudo ip netns add n1
  sudo ip -n r link add eth1 type veth peer eth0 netns n1
  sudo ip -n r addr add 10.255.0.1/30 dev eth1; sudo ip -n n1 addr add 10.255.0.2/30 dev eth0
  sudo ip -n r link set eth1 up; sudo ip -n n1 link set eth0 up
  for i in 0 1 2 3 4 5 6 7; do sudo ip -n r route add 10.8.$i.0/24 via 10.255.0.2; done
hints:
  - 'The third bytes run from 0, 00000 000, to 7, 00000 111.'
  - 'They share the first five bits of the third byte: 16 + 5.'
  - 'Delete the eight with `sudo ip -n r route del 10.8.N.0/24`, then `sudo ip -n r route add PREFIX via 10.255.0.2`.'
checks:
  - name: one route via 10.255.0.2
    run: |
      sudo ip -n r route show via 10.255.0.2 | awk '{print $1}' | paste -sd ' ' | grep . || echo "no route via 10.255.0.2"
    expect: 10.8.0.0/21
  - name: 10.8.5.1 goes via 10.255.0.2
    run: |
      sudo ip -n r route get 10.8.5.1 2>&1 | head -n 1 | grep -o 'via [0-9.]*' || echo "10.8.5.1 has no route"
    expect: via 10.255.0.2
  - name: 10.8.8.1, outside the eight, does not
    run: |
      sudo ip -n r route get 10.8.8.1 2>&1 | head -n 1 | grep -q 'via 10.255.0.2' && echo "10.8.8.1 goes via 10.255.0.2" || echo "10.8.8.1 does not"
    expect: 10.8.8.1 does not
solution: |
  for i in 0 1 2 3 4 5 6 7; do sudo ip -n r route del 10.8.$i.0/24; done; sudo ip -n r route add 10.8.0.0/21 via 10.255.0.2
```

```task
id: sn-mask
title: Too long a prefix
goal: |
  The host `h` is on the network `10.4.0.0/25`, with the router `r` at `10.4.0.1` and another host, `s1`, at `10.4.0.20`. Behind `r` is a server at `10.9.0.9`. `h`'s address, `10.4.0.70`, was given too long a prefix, and `h` reaches none of them. Give it the network's prefix, and the default route via `r`, so that `h` reaches `s1` and the server. `h`'s `eth0` keeps one IPv4 address.
setup: |
  for n in r n1 n2 h s s1 srv sw; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in h r s1 srv sw; do sudo ip netns add $n; done
  sudo ip -n sw link add br0 type bridge; sudo ip -n sw link set br0 up
  for n in h r s1; do sudo ip -n sw link add to-$n type veth peer eth0 netns $n; sudo ip -n sw link set to-$n master br0; sudo ip -n sw link set to-$n up; done
  sudo ip -n r link add eth1 type veth peer eth0 netns srv
  sudo ip -n h addr add 10.4.0.70/27 dev eth0; sudo ip -n r addr add 10.4.0.1/25 dev eth0; sudo ip -n s1 addr add 10.4.0.20/25 dev eth0
  sudo ip -n r addr add 10.9.0.1/24 dev eth1; sudo ip -n srv addr add 10.9.0.9/24 dev eth0
  for n in h r s1 srv; do sudo ip -n $n link set lo up; for d in eth0 eth1; do sudo ip -n $n link set $d up 2>/dev/null; done; done
  sudo ip -n s1 route add default via 10.4.0.1; sudo ip -n srv route add default via 10.9.0.1
  sudo ip netns exec r sysctl -q -w net.ipv4.ip_forward=1
hints:
  - '`sudo ip -n h addr` shows the prefix it has. A /27 from 10.4.0.64 holds neither 10.4.0.1 nor 10.4.0.20.'
  - 'Delete the address and add it again with /25. Then the gateway is on the same network as `h`, and the default route can be added.'
  - '`sudo ip -n h route add default via 10.4.0.1`.'
checks:
  - name: h's eth0 has one IPv4 address, with the network's prefix
    run: |
      sudo ip -n h -4 -o addr show dev eth0 | awk '{print $4}' | paste -sd ' ' | grep . || echo "no address"
    expect: 10.4.0.70/25
  - name: h reaches s1, on its own network
    run: |
      sudo ip netns exec h ping -c 1 -w 5 10.4.0.20 > /dev/null 2>&1 && echo "10.4.0.20 answers" || echo "10.4.0.20 does not answer"
    expect: 10.4.0.20 answers
  - name: h reaches the server through r
    run: |
      sudo ip netns exec h ping -c 1 -w 5 10.9.0.9 > /dev/null 2>&1 && echo "10.9.0.9 answers" || echo "10.9.0.9 does not answer"
    expect: 10.9.0.9 answers
  - name: h sends to the server by its default route, via r
    run: |
      sudo ip -n h route show default | grep -o 'via [0-9.]*' || echo "no default route"
    expect: via 10.4.0.1
solution: |
  sudo ip -n h addr del 10.4.0.70/27 dev eth0; sudo ip -n h addr add 10.4.0.70/25 dev eth0; sudo ip -n h route add default via 10.4.0.1
```
