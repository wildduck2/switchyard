---
id: policy-routing
title: "Policy routing"
summary: "Route by more than the destination: give a server with two providers a second routing table, and rules that send each reply out the way its request came in. Then choose a table by firewall mark, protocol and port, or user, refuse with a rule, let a lookup fall through to the next rule, and name tables and keep rules across boots."
minutes: 40
objectives:
  - Read the rule list with `ip rule`, and say in which order the kernel tries rules and tables
  - Route by source address with a table of its own and an `ip rule from`
  - Give a table every route a lookup in it needs, the network's own route as well as the gateway
  - Choose a table by firewall mark, protocol and port, or user, and test each with `ip route get`
  - Refuse traffic with a rule, and use a lookup that falls through to the next rule
  - Name a table, and keep tables and rules in netplan or networkd
sources:
  - title: "ip-rule(8)"
    url: https://man7.org/linux/man-pages/man8/ip-rule.8.html
  - title: "ip-route(8)"
    url: https://man7.org/linux/man-pages/man8/ip-route.8.html
  - title: "Linux kernel: IP sysctl"
    url: https://docs.kernel.org/networking/ip-sysctl.html
  - title: "Netplan: YAML configuration, routing policy"
    url: https://netplan.readthedocs.io/en/stable/netplan-yaml/
  - title: "systemd.network(5)"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd.network.html
  - title: "LPI 205.2: Advanced Network Configuration"
    url: https://wiki.lpi.org/wiki/LPIC-2_Objectives_V4.5#205.2_Advanced_Network_Configuration_.28weight:_4.29
resources:
  - title: "RFC 2827 (BCP 38): Network Ingress Filtering"
    url: https://www.rfc-editor.org/rfc/rfc2827
    kind: reference
    note: "Why providers drop packets whose source is not one of their own addresses."
  - title: "wg-quick(8)"
    url: https://man7.org/linux/man-pages/man8/wg-quick.8.html
    kind: reference
    note: "A real user of `suppress_prefixlength`: the VPN takes every route except the ones the main table already knows."
---

## Two providers, one way out

A server with two providers has an address from each, and a problem: it has one default route. Build it. `srv` has 192.168.1.10 from `isp1` and 192.168.2.10 from `isp2`; both providers reach `net`, which stands for the rest of the internet and holds the address 198.51.100.20. Like real providers, `isp1` and `isp2` drop packets whose source is not one of their own customers', with strict reverse path filtering:

```console runnable
$ for n in srv isp1 isp2 net; do sudo ip netns add $n; sudo ip -n $n link set lo up; done

$ sudo ip -n srv link add eth0 type veth peer name eth0 netns isp1

$ sudo ip -n srv link add eth1 type veth peer name eth0 netns isp2

$ sudo ip -n isp1 link add eth1 type veth peer name eth1 netns net

$ sudo ip -n isp2 link add eth1 type veth peer name eth2 netns net

$ sudo ip -n srv addr add 192.168.1.10/24 dev eth0; sudo ip -n srv link set eth0 up

$ sudo ip -n srv addr add 192.168.2.10/24 dev eth1; sudo ip -n srv link set eth1 up

$ sudo ip -n isp1 addr add 192.168.1.1/24 dev eth0; sudo ip -n isp1 link set eth0 up

$ sudo ip -n isp2 addr add 192.168.2.1/24 dev eth0; sudo ip -n isp2 link set eth0 up

$ sudo ip -n isp1 addr add 10.0.1.1/30 dev eth1; sudo ip -n isp1 link set eth1 up

$ sudo ip -n isp2 addr add 10.0.2.1/30 dev eth1; sudo ip -n isp2 link set eth1 up

$ sudo ip -n net addr add 10.0.1.2/30 dev eth1; sudo ip -n net link set eth1 up

$ sudo ip -n net addr add 10.0.2.2/30 dev eth2; sudo ip -n net link set eth2 up

$ sudo ip -n net addr add 198.51.100.20/32 dev lo

$ sudo ip -n net route add 192.168.1.0/24 via 10.0.1.1; sudo ip -n net route add 192.168.2.0/24 via 10.0.2.1

$ sudo ip -n isp1 route add default via 10.0.1.2; sudo ip -n isp2 route add default via 10.0.2.2

$ for n in isp1 isp2; do sudo ip netns exec $n sysctl -qw net.ipv4.ip_forward=1 net.ipv4.conf.all.rp_filter=1; done

$ sudo ip -n srv route add default via 192.168.1.1
```

From its first address, `srv` reaches the internet. From its second, and to its second, nothing works:

```console runnable
$ sudo ip netns exec srv ping -c 1 198.51.100.20
PING 198.51.100.20 (198.51.100.20) 56(84) bytes of data.
64 bytes from 198.51.100.20: icmp_seq=1 ttl=63 time=0.156 ms

--- 198.51.100.20 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.156/0.156/0.156/0.000 ms

$ sudo ip netns exec srv ping -c 1 -W 1 -I 192.168.2.10 198.51.100.20
PING 198.51.100.20 (198.51.100.20) from 192.168.2.10 : 56(84) bytes of data.

--- 198.51.100.20 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms

$ sudo ip netns exec net ping -c 1 -W 1 192.168.2.10
PING 192.168.2.10 (192.168.2.10) 56(84) bytes of data.

--- 192.168.2.10 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms

$ sudo ip -n srv route get 198.51.100.20 from 192.168.2.10
198.51.100.20 from 192.168.2.10 via 192.168.1.1 dev eth0 uid 0
    cache
```

The kernel chose the route by destination alone: everything leaves by the default route, through `isp1`, whatever its source. `isp1` sees a packet from 192.168.2.10, an address of `isp2`'s, and drops it. The ping from `net` fails the same way: the request came in through `isp2`, and the reply, from 192.168.2.10, went out through `isp1`. `ip route get ... from` asks the kernel which route a packet with that source would take.

## Rules and tables

The kernel has more than one routing table, and a list of **rules** that says which tables to look in, and when. **`ip rule`** prints the list:

```console runnable
$ sudo ip -n srv rule
0:	from all lookup local
32766:	from all lookup main
32767:	from all lookup default
```

The number is the rule's **priority**, and rules are tried from the lowest up. Each says which packets it is for, `from all` here, and what to do, `lookup` a table. The `local` table comes first, so the machine's own addresses always win; then `main`, the table `ip route` shows; then `default`, empty unless something fills it. When a table has a route for the packet, the search stops there.

**Policy routing** adds tables and rules that look at more than the destination. Give the second address a table of its own, numbered 102, with a default route through `isp2`, and a rule that sends packets from 192.168.2.10 to it:

```console runnable
$ sudo ip -n srv route add default via 192.168.2.1 table 102

$ sudo ip -n srv route show table 102
default via 192.168.2.1 dev eth1

$ sudo ip -n srv rule add from 192.168.2.10 table 102

$ sudo ip -n srv rule
0:	from all lookup local
32765:	from 192.168.2.10 lookup 102
32766:	from all lookup main
32767:	from all lookup default

$ sudo ip -n srv route get 198.51.100.20 from 192.168.2.10
198.51.100.20 from 192.168.2.10 via 192.168.2.1 dev eth1 table 102 uid 0
    cache
```

A rule added without a priority gets one just below the lowest rule above zero: 32765, before `main`. `ip route get` now names the table it used. Both ways work:

```console runnable
$ sudo ip netns exec srv ping -c 1 -I 192.168.2.10 198.51.100.20
PING 198.51.100.20 (198.51.100.20) from 192.168.2.10 : 56(84) bytes of data.
64 bytes from 198.51.100.20: icmp_seq=1 ttl=63 time=0.040 ms

--- 198.51.100.20 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.040/0.040/0.040/0.000 ms

$ sudo ip netns exec net ping -c 1 192.168.2.10
PING 192.168.2.10 (192.168.2.10) 56(84) bytes of data.
64 bytes from 192.168.2.10: icmp_seq=1 ttl=63 time=0.073 ms

--- 192.168.2.10 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.073/0.073/0.073/0.000 ms
```

The reply to `net` came from 192.168.2.10, matched the rule, and left by `isp2`, the way the request came in. That is the usual reason for policy routing: a machine with addresses from two providers answers each from the right side.

## A table is a whole table

A lookup that matches a rule uses that table and nothing else. Table 102 has one route, the default, so it sends everything through `isp2`, even addresses on `srv`'s own networks:

```console runnable
$ sudo ip -n srv route get 192.168.2.77 from 192.168.2.10
192.168.2.77 from 192.168.2.10 via 192.168.2.1 dev eth1 table 102 uid 0
    cache

$ sudo ip -n srv route get 192.168.1.1 from 192.168.2.10
192.168.1.1 from 192.168.2.10 via 192.168.2.1 dev eth1 table 102 uid 0
    cache
```

192.168.2.77 is on `eth1`'s own network and should be sent to directly, not through the gateway. A table for a source needs the routes of the networks too, as `main` has them:

```console runnable
$ sudo ip -n srv route add 192.168.2.0/24 dev eth1 src 192.168.2.10 table 102

$ sudo ip -n srv route get 192.168.2.77 from 192.168.2.10
192.168.2.77 from 192.168.2.10 dev eth1 table 102 uid 0
    cache
```

The route to 192.168.1.1, on the other side, still goes out by `isp2` from 192.168.2.10. Add a route for it to table 102 too if `srv` should talk to `isp1`'s network from its second address; or let it, if `isp1` would drop it anyway.

## Choosing a table by other things

A rule can match more than the source. **`fwmark`** matches a mark that the firewall, or the program, put on the packet; nftables sets it with `meta mark set`, and `ping -m` sets it on its own packets. `ip route get` takes the same things a rule matches, so each rule can be tested before any traffic flows:

```console runnable
$ sudo ip -n srv rule add fwmark 1 table 102 priority 1000

$ sudo ip -n srv route get 198.51.100.20 mark 1
198.51.100.20 via 192.168.2.1 dev eth1 table 102 src 192.168.2.10 mark 1 uid 0
    cache

$ sudo ip netns exec srv ping -c 1 -m 1 198.51.100.20
PING 198.51.100.20 (198.51.100.20) 56(84) bytes of data.
64 bytes from 198.51.100.20: icmp_seq=1 ttl=63 time=0.047 ms

--- 198.51.100.20 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.047/0.047/0.047/0.000 ms
```

A marked packet from no particular address took table 102, and the kernel chose its source from that table's route, 192.168.2.10. **`ipproto`**, **`sport`** and **`dport`** match the protocol and ports, to send one service's traffic another way:

```console runnable
$ sudo ip -n srv rule add ipproto tcp dport 443 table 102 priority 1100

$ sudo ip -n srv route get 198.51.100.20 ipproto tcp dport 443
198.51.100.20 via 192.168.2.1 dev eth1 table 102 src 192.168.2.10 uid 0
    cache

$ sudo ip -n srv route get 198.51.100.20 ipproto tcp dport 80
198.51.100.20 via 192.168.1.1 dev eth0 src 192.168.1.10 uid 0
    cache
```

**`uidrange`** matches the user whose program sends, and **`iif`** and **`oif`** the interface a packet came in on or goes out by. A rule can also refuse, with the same three actions a route has, and each fails in its own way:

```console runnable
$ sudo ip -n srv rule add uidrange 1500-1500 unreachable priority 900

$ sudo ip -n srv rule add uidrange 1600-1600 prohibit priority 901

$ sudo ip -n srv rule add uidrange 1700-1700 blackhole priority 902

$ for u in 1500 1600 1700 1000; do sudo ip -n srv route get 198.51.100.20 uid $u; done
RTNETLINK answers: Network is unreachable
RTNETLINK answers: Permission denied
RTNETLINK answers: Invalid argument
198.51.100.20 via 192.168.1.1 dev eth0 src 192.168.1.10 uid 1000
    cache
```

`Network is unreachable`, `Permission denied` and `Invalid argument`, before any packet is sent. User 1000 matches none of them and is routed as before. Delete rules by priority, or by repeating what they match:

```console runnable
$ sudo ip -n srv rule del priority 900

$ sudo ip -n srv rule del uidrange 1600-1600 prohibit

$ sudo ip -n srv rule del priority 902

$ sudo ip -n srv rule
0:	from all lookup local
1000:	from all fwmark 0x1 lookup 102
1100:	from all ipproto tcp dport 443 lookup 102
32765:	from 192.168.2.10 lookup 102
32766:	from all lookup main
32767:	from all lookup default
```

## Falling through

A table with no route for the packet does not end the search: the kernel goes on to the next rule. A rule that sends 198.51.100.0/24 to table 300, which is empty, changes nothing:

```console runnable
$ sudo ip -n srv rule add to 198.51.100.0/24 table 300 priority 500

$ sudo ip -n srv route get 198.51.100.20
198.51.100.20 via 192.168.1.1 dev eth0 src 192.168.1.10 uid 0
    cache

$ sudo ip -n srv rule del priority 500
```

**`suppress_prefixlength`** makes a lookup fall through on purpose: it ignores routes in the table whose prefix is that long or shorter. `suppress_prefixlength 0` uses `main` for everything except its default route, which VPNs use to send all other traffic into their own table, as `wg-quick` does:

```console runnable
$ sudo ip -n srv rule add table main suppress_prefixlength 0 priority 100

$ sudo ip -n srv rule add table 102 priority 200

$ sudo ip -n srv route get 192.168.1.1
192.168.1.1 dev eth0 src 192.168.1.10 uid 0
    cache

$ sudo ip -n srv route get 198.51.100.20
198.51.100.20 via 192.168.2.1 dev eth1 table 102 src 192.168.2.10 uid 0
    cache

$ sudo ip -n srv rule del priority 100; sudo ip -n srv rule del priority 200
```

192.168.1.1 is on a network `main` has a route for, and stays there. 198.51.100.20 matches only `main`'s default route, which is suppressed, so it falls to rule 200 and table 102.

## Names and keeping it

Tables have numbers; names are kept in a file. `ip` reads the reserved names from `/usr/share/iproute2/rt_tables`:

```console runnable
$ grep -v '^#' /usr/share/iproute2/rt_tables
255	local
254	main
253	default
0	unspec
```

Your own names go in a file of their own in `/etc/iproute2/rt_tables.d`, ending in `.conf`, after which `table isp2` means `table 102` everywhere:

```
# /etc/iproute2/rt_tables.d/isp2.conf
102 isp2
```

Tables and rules made with `ip` are gone at the next boot, like routes. Netplan keeps them with `table:` on a route and a `routing-policy:` list:

```yaml
network:
  version: 2
  ethernets:
    eth1:
      addresses: [192.168.2.10/24]
      routes:
        - to: default
          via: 192.168.2.1
          table: 102
        - to: 192.168.2.0/24
          scope: link
          table: 102
      routing-policy:
        - from: 192.168.2.10
          table: 102
```

networkd writes the same with `Table=` in a `[Route]` section and a `[RoutingPolicyRule]` section with `From=` and `Table=`.

## Cleaning up

```console runnable
$ for n in srv isp1 isp2 net; do sudo ip netns delete $n; done
```

## Mistakes

- **A table with only a default route.** Addresses on the machine's own networks go through the gateway. Copy the network's route into the table.
- **A rule for the source, and no table route.** The table is empty, the lookup falls through to `main`, and nothing changes. `ip route get ... from` names the table it used.
- **Testing with a plain `ping`.** It sends from the address of the main route. `ping -I ADDRESS`, or `ip route get ... from ADDRESS`.
- **Rules in the wrong order.** Rules are tried by priority, lowest first, and the first table with a route wins. `ip rule` shows the order.
- **Rules lost at the next boot.** Keep them in netplan's `routing-policy:` or networkd's `[RoutingPolicyRule]`.

## Check yourself

```quiz
id: pbr-order
question: "In what order does the kernel use the three rules a machine starts with?"
options:
  - text: "`local`, then `main`, then `default`, by priority 0, 32766 and 32767"
    correct: true
  - "`main` first, since `ip route` shows it"
  - "All three at once, and the longest prefix wins across them"
  - "`default` first, then `main`, then `local`"
explain: "Rules are tried from the lowest priority number up, and the first table with a route for the packet decides."
```

```quiz
id: pbr-why
question: "A server has an address from each of two providers, and one default route through the first. Why does a ping to its second address fail?"
options:
  - text: "The reply leaves through the first provider, which drops a packet from the second provider's address"
    correct: true
  - "The second address has no route of its own network"
  - "The kernel refuses to answer on an interface without a default route"
  - "The second provider does not forward pings"
explain: "Routes are chosen by destination, so the reply takes the one default route, whatever its source. A rule `from` the second address, to a table of its own, sends it back the way it came."
```

```quiz
id: pbr-whole
question: "Table 102 holds only `default via 192.168.2.1 dev eth1`, and a rule sends packets from 192.168.2.10 to it. How is a packet from 192.168.2.10 to 192.168.2.77, on `eth1`'s own network, sent?"
options:
  - text: "Through the gateway 192.168.2.1"
    correct: true
  - "Directly on `eth1`, using `main`'s route for the network"
  - "Not at all"
  - "Through `eth0`"
explain: "A lookup that finds a route in table 102 uses that table alone. Add `192.168.2.0/24 dev eth1` to it."
```

```quiz
id: pbr-fall
question: "A rule sends packets to 198.51.100.0/24 to table 300, which has no routes. What happens to such a packet?"
options:
  - text: "The kernel goes on to the next rule, and `main` routes it"
    correct: true
  - "It is dropped"
  - "It gets Network is unreachable"
  - "The rule is refused when added"
explain: "A table that has no route for a packet does not end the search. Only a rule with an action like `unreachable` stops it."
```

```quiz
id: pbr-suppress
question: "What does `ip rule add table main suppress_prefixlength 0` do?"
options:
  - text: "Looks in `main`, but ignores its default route, so packets only it would match go on to the next rule"
    correct: true
  - "Removes the default route from `main`"
  - "Makes `main` match nothing"
  - "Moves `main` before `local`"
explain: "Routes with a prefix of that length or shorter are ignored for this rule. The default route is the only route with prefix length 0."
```

```quiz
id: pbr-mark-get
question: "How do you see which route a packet with firewall mark 1 would take, before sending any?"
options:
  - text: "`ip route get ADDRESS mark 1`"
    correct: true
  - "`ip rule show fwmark 1`"
  - "`ip route show table 1`"
  - "`nft list ruleset`"
explain: "`ip route get` takes what rules match: `from`, `mark`, `uid`, `ipproto`, `dport` and more, and names the table it used."
```

```command
id: pbr-rule-cmd
question: "Add a rule that sends packets from 192.168.2.10 to table 102."
accept:
  - "ip rule add from 192.168.2.10 table 102"
pattern: '^(sudo )?ip (-4 )?ru(le)? (add|a) from 192\.168\.2\.10(/32)? (table|lookup) 102( (priority|pref|preference) [0-9]+)?$'
explain: "Without a priority, it goes just before `main`."
```

```command
id: pbr-table-cmd
question: "Show the routes in table 102."
accept:
  - "ip route show table 102"
pattern: '^(sudo )?ip (-4 )?r(oute|o|)?( (show|list|ls|sh|l))? (table|tab) 102$'
explain: "`ip route` alone shows only `main`; `table all` shows every table."
```

```command
id: pbr-get-cmd
question: "Ask which route a packet to 198.51.100.20 from 192.168.2.10 would take."
accept:
  - "ip route get 198.51.100.20 from 192.168.2.10"
pattern: '^(sudo )?ip (-4 )?r(oute|o|)? g(et)? (to )?198\.51\.100\.20 from 192\.168\.2\.10$'
explain: "The answer names the table, when it is not `main`."
```

## Practice

```task
id: pbr-source
title: Answer from the right side
goal: |
  `web` has `192.168.61.10` from `pa` and `192.168.62.10` from `pb`, and its default route goes through `pa` (`192.168.61.1`). `world` (`198.51.100.30`) reaches it through either provider, and each provider drops packets whose source is not its own. `world` cannot reach `192.168.62.10`. Make `web` send everything from `192.168.62.10` through `pb` (`192.168.62.1`), using table 162, and still reach its own neighbours on `192.168.62.0/24` directly.
setup: |
  for n in web pa pb world; do sudo ip netns delete $n 2>/dev/null; done
  for n in web pa pb world; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n web link add eth0 type veth peer name eth0 netns pa
  sudo ip -n web link add eth1 type veth peer name eth0 netns pb
  sudo ip -n pa link add eth1 type veth peer name eth1 netns world
  sudo ip -n pb link add eth1 type veth peer name eth2 netns world
  sudo ip -n web addr add 192.168.61.10/24 dev eth0; sudo ip -n web link set eth0 up
  sudo ip -n web addr add 192.168.62.10/24 dev eth1; sudo ip -n web link set eth1 up
  sudo ip -n pa addr add 192.168.61.1/24 dev eth0; sudo ip -n pa link set eth0 up
  sudo ip -n pb addr add 192.168.62.1/24 dev eth0; sudo ip -n pb link set eth0 up
  sudo ip -n pa addr add 10.0.61.1/30 dev eth1; sudo ip -n pa link set eth1 up
  sudo ip -n pb addr add 10.0.62.1/30 dev eth1; sudo ip -n pb link set eth1 up
  sudo ip -n world addr add 10.0.61.2/30 dev eth1; sudo ip -n world link set eth1 up
  sudo ip -n world addr add 10.0.62.2/30 dev eth2; sudo ip -n world link set eth2 up
  sudo ip -n world addr add 198.51.100.30/32 dev lo
  sudo ip -n world route add 192.168.61.0/24 via 10.0.61.1
  sudo ip -n world route add 192.168.62.0/24 via 10.0.62.1
  sudo ip -n pa route add default via 10.0.61.2
  sudo ip -n pb route add default via 10.0.62.2
  for n in pa pb; do sudo ip netns exec $n sysctl -qw net.ipv4.ip_forward=1 net.ipv4.conf.all.rp_filter=1; done
  sudo ip -n web route add default via 192.168.61.1
hints:
  - '`sudo ip -n web route get 198.51.100.30 from 192.168.62.10` shows the reply leaving through `pa`.'
  - 'Table 162 needs a default route through 192.168.62.1 and the route of `eth1`''s own network; then a rule `from 192.168.62.10`.'
  - '`sudo ip -n web route add default via 192.168.62.1 table 162`, `sudo ip -n web route add 192.168.62.0/24 dev eth1 table 162`, `sudo ip -n web rule add from 192.168.62.10 table 162`.'
checks:
  - name: world reaches 192.168.62.10
    run: |
      sudo ip netns exec world ping -c 1 -w 5 192.168.62.10 > /dev/null 2>&1 && echo "192.168.62.10 answers" || echo "192.168.62.10 does not answer"
    expect: 192.168.62.10 answers
  - name: packets from 192.168.62.10 use table 162
    run: |
      sudo ip -n web route get 198.51.100.30 from 192.168.62.10 | grep -o 'via [0-9.]* dev [a-z0-9]* table 162' || echo "not table 162"
    expect: via 192.168.62.1 dev eth1 table 162
  - name: neighbours on 192.168.62.0/24 are reached directly
    run: |
      sudo ip -n web route get 192.168.62.77 from 192.168.62.10 | grep -q via && echo "through a gateway" || echo "directly"
    expect: directly
  - name: the main default route still goes through pa
    run: |
      sudo ip -n web route get 198.51.100.30 | grep -o 'via [0-9.]*'
    expect: via 192.168.61.1
solution: |
  sudo ip -n web route add default via 192.168.62.1 table 162
  sudo ip -n web route add 192.168.62.0/24 dev eth1 src 192.168.62.10 table 162
  sudo ip -n web rule add from 192.168.62.10 table 162
```

```task
id: pbr-mark
title: Marked traffic
goal: |
  On `mk`, table 207 already has a default route through `mb` (`192.168.72.1`), and the main table's default goes through `ma`. Make every packet with firewall mark 7 use table 207, at priority 2000.
setup: |
  for n in mk ma mb; do sudo ip netns delete $n 2>/dev/null; done
  for n in mk ma mb; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n mk link add eth0 type veth peer name eth0 netns ma
  sudo ip -n mk link add eth1 type veth peer name eth0 netns mb
  sudo ip -n mk addr add 192.168.71.10/24 dev eth0; sudo ip -n mk link set eth0 up
  sudo ip -n mk addr add 192.168.72.10/24 dev eth1; sudo ip -n mk link set eth1 up
  sudo ip -n ma addr add 192.168.71.1/24 dev eth0; sudo ip -n ma link set eth0 up
  sudo ip -n mb addr add 192.168.72.1/24 dev eth0; sudo ip -n mb link set eth0 up
  for g in ma mb; do sudo ip -n $g addr add 203.0.113.9/32 dev lo; done
  sudo ip -n mk route add default via 192.168.71.1
  sudo ip -n mk route add default via 192.168.72.1 table 207
hints:
  - 'A rule matches marks with `fwmark`.'
  - '`ip route get 203.0.113.9 mark 7` tests it before any traffic flows.'
  - '`sudo ip -n mk rule add fwmark 7 table 207 priority 2000`.'
checks:
  - name: marked packets go through mb
    run: |
      sudo ip -n mk route get 203.0.113.9 mark 7 | grep -o 'via [0-9.]*'
    expect: via 192.168.72.1
  - name: unmarked packets go through ma
    run: |
      sudo ip -n mk route get 203.0.113.9 | grep -o 'via [0-9.]*'
    expect: via 192.168.71.1
  - name: the rule has priority 2000
    run: |
      sudo ip -n mk -j rule | jq -r '.[] | select(.fwmark == "0x7") | "\(.priority) \(.table)"'
    expect: 2000 207
solution: |
  sudo ip -n mk rule add fwmark 7 table 207 priority 2000
```

```task
id: pbr-uid
title: A user who stays home
goal: |
  On `bk`, the backup program runs as user 1500, and must never send to another machine. Add a rule so that every lookup for user 1500 fails, while the machine's own addresses still work for it and other users are routed as before.
setup: |
  for n in bk bgw; do sudo ip netns delete $n 2>/dev/null; done
  for n in bk bgw; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n bk link add eth0 type veth peer name eth0 netns bgw
  sudo ip -n bk addr add 192.168.81.10/24 dev eth0; sudo ip -n bk link set eth0 up
  sudo ip -n bgw addr add 192.168.81.1/24 dev eth0; sudo ip -n bgw link set eth0 up
  sudo ip -n bk route add default via 192.168.81.1
hints:
  - 'A rule matches the sending user with `uidrange`.'
  - 'A rule can refuse instead of `lookup`: `unreachable`, `prohibit` or `blackhole`. The `local` table, at priority 0, still comes first.'
  - '`sudo ip -n bk rule add uidrange 1500-1500 unreachable`.'
checks:
  - name: user 1500 has no route out
    run: |
      sudo ip -n bk route get 198.51.100.40 uid 1500 > /dev/null 2>&1 && echo "user 1500 has a route" || echo "user 1500 has no route"
      sudo ip -n bk route get 192.168.81.1 uid 1500 > /dev/null 2>&1 && echo "user 1500 reaches the gateway" || echo "user 1500 does not reach the gateway"
    expect: |
      user 1500 has no route
      user 1500 does not reach the gateway
  - name: user 1500 still reaches the machine's own addresses
    run: |
      sudo ip -n bk route get 192.168.81.10 uid 1500 2>&1 | head -n 1 | awk '{print $1}'
    expect: local
  - name: other users are routed as before
    run: |
      sudo ip -n bk route get 198.51.100.40 uid 1000 | grep -o 'via [0-9.]*'
    expect: via 192.168.81.1
solution: |
  sudo ip -n bk rule add uidrange 1500-1500 unreachable
```
