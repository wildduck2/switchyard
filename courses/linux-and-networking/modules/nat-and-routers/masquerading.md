---
id: masquerading
title: "Masquerading"
summary: "A LAN of private addresses behind a Linux router: why its packets leave and their replies never come back, the private ranges of RFC 1918, then source NAT in an nftables `nat` chain on `postrouting`, with `masquerade` and with `snat`; the translation in `conntrack -L` and `conntrack -E`, the `nat` chain that sees only a connection's first packet, two PCs on one public address told apart by port, ports from a range, how full the table is with `conntrack -C` and `ctstat`, IPv6 that needs no NAT and the firewall it needs instead, and the same translation with `iptables -t nat`."
minutes: 50
objectives:
  - Say why packets from a private network reach the internet while their replies do not, and name the private address ranges
  - Give a LAN access to the internet through the router's one address with `masquerade`, or with `snat` when the address is fixed
  - Read a translation in `conntrack -L` and `conntrack -E`, and say why a `nat` chain sees only the first packet of a connection
  - Explain how a router tells apart the replies for two machines behind one address, and see how full its connection table is
  - Write the same translation with `iptables -t nat`
sources:
  - title: "nft(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/nft.8.html
  - title: "conntrack(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/conntrack.8.html
  - title: "lnstat(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/lnstat.8.html
  - title: "iptables-extensions(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/iptables-extensions.8.html
  - title: "RFC 1918: Address Allocation for Private Internets"
    url: https://www.rfc-editor.org/rfc/rfc1918
  - title: "RFC 3022: Traditional IP Network Address Translator (Traditional NAT)"
    url: https://www.rfc-editor.org/rfc/rfc3022
  - title: "nftables wiki: Performing Network Address Translation (NAT)"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Performing_Network_Address_Translation_(NAT)
resources:
  - title: "RFC 4787: Network Address Translation (NAT) Behavioral Requirements for Unicast UDP"
    url: https://www.rfc-editor.org/rfc/rfc4787
    kind: spec
    note: "How a NAT should pick and keep ports, so that games, calls and VPNs work through it."
  - title: "RFC 6598: IANA-Reserved IPv4 Prefix for Shared Address Space"
    url: https://www.rfc-editor.org/rfc/rfc6598
    kind: spec
    note: "100.64.0.0/10, the range ISPs number their customers' routers from when the ISP's own NAT, carrier-grade NAT, stands in front of them."
  - title: "Linux kernel: Netfilter conntrack sysfs variables"
    url: https://docs.kernel.org/networking/nf_conntrack-sysctl.html
    kind: reference
    note: "`nf_conntrack_max`, `nf_conntrack_count` and each protocol's timeouts."
---

## A private network

Start the lab machine and its networks:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/nat-lab
```

**`nat-lab`** makes three networks around the lab machine, which is the router between them. Each is a bridge in the machine, a switch, with the router's address on it, and machines plugged into it, each a network namespace of its own:

- **`lan0`**, the LAN: the router at `192.168.10.1`, and two PCs, `pc1` at `192.168.10.11` and `pc2` at `192.168.10.12`, which also runs a web server on port 80.
- **`wan0`**, the internet: the router's one public address, `198.51.100.2`, and a machine out there, `outside`, at `198.51.100.10`, with a web server on port 80 and a DNS server.
- **`dmz0`**, a DMZ: the router at `172.16.0.1`, and two web servers, `web1` at `172.16.0.11` and `web2` at `172.16.0.12`, for the last lesson of this module.

`198.51.100.0/24` is a range RFC 5737 keeps for examples, which stands here for the internet. The bridges and their addresses:

```console runnable
$ ip -br addr show type bridge
lan0             UP             192.168.10.1/24 2001:db8:10::1/64 fe80::d494:2eff:feff:b3b4/64
wan0             UP             198.51.100.2/24 2001:db8:100::2/64 fe80::6038:93ff:fe41:7366/64
dmz0             UP             172.16.0.1/24 fe80::d0c2:b5ff:feb0:afbb/64
```

**`-br`** prints one line an interface: its name, its state, and its addresses; **`show type bridge`** only the bridges. Each network has IPv6 too, which this lesson comes back to. `pc1` sends everything off its own network to the router, and the router forwards:

```console runnable
$ sudo ip netns exec pc1 ip -4 route
default via 192.168.10.1 dev enp1s0
192.168.10.0/24 dev enp1s0 proto kernel scope link src 192.168.10.11

$ sysctl net.ipv4.ip_forward
net.ipv4.ip_forward = 1
```

Ping `outside` from `pc1`:

```console runnable
$ sudo ip netns exec pc1 ping -c 2 -W 1 198.51.100.10
PING 198.51.100.10 (198.51.100.10) 56(84) bytes of data.

--- 198.51.100.10 ping statistics ---
2 packets transmitted, 0 received, 100% packet loss, time 1040ms
```

No answer. Watch `wan0` while `pc1` tries once more: `tcpdump` in the background for three seconds, writing to a file, with the parentheses keeping the shell from announcing the job, and `sleep 3` waiting for it to finish:

```console runnable
$ (sudo timeout 3 tcpdump -n -i wan0 icmp < /dev/null > wan.txt 2>&1 &); sleep 1; sudo ip netns exec pc1 ping -c 1 -W 1 198.51.100.10 > /dev/null; sleep 3

$ cat wan.txt
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on wan0, link-type EN10MB (Ethernet), snapshot length 262144 bytes
10:11:14.410487 IP 192.168.10.11 > 198.51.100.10: ICMP echo request, id 379, seq 1, length 64

1 packet captured
1 packet received by filter
0 packets dropped by kernel
```

The router forwarded the request: it went out on `wan0`, from `192.168.10.11`, to `outside`, which got it. No reply went back, because `outside` has no way to send one:

```console runnable
$ sudo ip netns exec outside ip route
198.51.100.0/24 dev eth0 proto kernel scope link src 198.51.100.10

$ sudo ip netns exec outside ip route get 192.168.10.11
RTNETLINK answers: Network is unreachable
```

`outside` knows its own network and nothing else, as a machine on the internet knows no route to `192.168.10.0/24`. That network is **private**. RFC 1918 keeps three ranges for networks that do not connect to the internet directly:

| Range | Prefix | Addresses |
| --- | --- | --- |
| `10.0.0.0` to `10.255.255.255` | `10.0.0.0/8` | 16,777,216 |
| `172.16.0.0` to `172.31.255.255` | `172.16.0.0/12` | 1,048,576 |
| `192.168.0.0` to `192.168.255.255` | `192.168.0.0/16` | 65,536 |

Any network may use them, so thousands of homes use `192.168.10.0/24` at once, and no router on the internet can know which one a packet for `192.168.10.11` is for. They are never routed there; providers drop packets from them at their borders. A network numbered from them reaches the internet only through a router that gives its packets a public address: **NAT**, network address translation.

## Masquerading

The router rewrites the source address of each packet going out on `wan0` to its own, `198.51.100.2`, and the destination of each reply back to the PC's. This is **source NAT**, and its most common form on Linux is **masquerading**: the source becomes the address of the interface the packet leaves by.

nftables does NAT in a chain of type **`nat`**. Make a table for IPv4, a chain on the **`postrouting`** hook, and one rule:

```console runnable
$ sudo nft add table ip nat

$ sudo nft add chain ip nat postrouting '{ type nat hook postrouting priority srcnat; }'

$ sudo nft add rule ip nat postrouting oifname "wan0" masquerade
```

- **`type nat`**: a chain whose rules change addresses and ports. Rules in it see a connection's first packet only, as this lesson shows below.
- **`hook postrouting`**: after the routing decision, the last hook before a packet leaves. Only there does the router know the packet goes out on `wan0`, and every filter rule before it saw the packet's real source.
- **`priority srcnat`**: 100, the place for source NAT among the hook's chains.
- **`oifname "wan0"`**: only packets leaving to the internet. Traffic from the LAN to the DMZ keeps its source.
- **`masquerade`**: the source becomes `wan0`'s address.

`pc1` tries again:

```console runnable
$ sudo ip netns exec pc1 ping -c 1 -W 1 198.51.100.10 | head -2
PING 198.51.100.10 (198.51.100.10) 56(84) bytes of data.
64 bytes from 198.51.100.10: icmp_seq=1 ttl=63 time=0.078 ms

$ sudo ip netns exec pc1 curl -s http://198.51.100.10/ | head -1
outside got GET / HTTP/1.1 from 198.51.100.2
```

Answered, with `ttl=63`: one router on the way. `outside`'s web server answers every request with the address it came from, and it saw the router's, `198.51.100.2`, and never `pc1`'s.

## The translation, in the connection table

NAT needs connection tracking: the router must remember each translation to undo it on the replies. *Stateful filtering* read the table with `conntrack -L`; list the connection to port 80:

```console runnable
$ sudo conntrack -L -p tcp --dport 80
tcp      6 119 TIME_WAIT src=192.168.10.11 dst=198.51.100.10 sport=34568 dport=80 src=198.51.100.10 dst=198.51.100.2 sport=80 dport=34568 [ASSURED] mark=0 use=1
conntrack v1.4.9 (conntrack-tools): 1 flow entries have been shown.
```

The first four fields after the state are the **original direction**, as `pc1` sent the first packet: from `192.168.10.11` port 51672 to `198.51.100.10` port 80. The next four are the **reply direction**, as replies arrive: from `198.51.100.10` port 80 to **`198.51.100.2`** port 51672. Without NAT the reply direction is the original one turned around; here its destination is the router. A packet that arrives on `wan0` and matches the reply direction is a reply to `pc1`, and its destination is changed back to `192.168.10.11` before it is routed.

**`--src-nat`** lists only the flows whose source was translated:

```console runnable
$ sudo conntrack -L --src-nat
icmp     1 29 src=192.168.10.11 dst=198.51.100.10 type=8 code=0 id=469 src=198.51.100.10 dst=198.51.100.2 type=0 code=0 id=469 mark=0 use=1
tcp      6 119 TIME_WAIT src=192.168.10.11 dst=198.51.100.10 sport=34568 dport=80 src=198.51.100.10 dst=198.51.100.2 sport=80 dport=34568 [ASSURED] mark=0 use=1
conntrack v1.4.9 (conntrack-tools): 2 flow entries have been shown.
```

The ping is a flow too. ICMP has no ports, so conntrack tells pings apart by their **`id`**, which the reply carries back: echo request, `type=8`, out; echo reply, `type=0`, back.

## The first packet decides

**`conntrack -E`** shows the table change as it happens. Run it for three seconds in the background while `pc1` fetches the page:

```console runnable
$ (sudo timeout 3 conntrack -E -p tcp > events.txt 2>&1 &); sleep 0.5; sudo ip netns exec pc1 curl -s -o /dev/null http://198.51.100.10/; sleep 3

$ head -n 1 events.txt
    [NEW] tcp      6 120 SYN_SENT src=192.168.10.11 dst=198.51.100.10 sport=34582 dport=80 [UNREPLIED] src=198.51.100.10 dst=198.51.100.2 sport=80 dport=34582
```

The **`[NEW]`** event, for the first SYN, already has the translated reply direction: the NAT decision was made on the first packet, and every later packet of the connection, both ways, is translated from the entry. Rules in a `nat` chain see only that first packet. A **`counter`** in the rule shows it; replace the rule with one that counts:

```console runnable
$ sudo nft flush chain ip nat postrouting; sudo nft add rule ip nat postrouting oifname "wan0" counter masquerade

$ sudo ip netns exec pc1 curl -s -o /dev/null http://198.51.100.10/; sudo nft list chain ip nat postrouting
table ip nat {
	chain postrouting {
		type nat hook postrouting priority srcnat; policy accept;
		oifname "wan0" counter packets 1 bytes 60 masquerade
	}
}
```

The connection sent about five packets out on `wan0`: the SYN, the ACK, the request and the closing ones. The rule counted one, 60 bytes, the SYN. So a change to the `nat` rules does not change a connection already open; deleting its entry with `conntrack -D` makes its next packet a first packet again.

## Two PCs, one address

`pc1` and `pc2` both talk to `outside` from `198.51.100.2`. Have both use source port 40000, the same at both ends, or the first free port after it:

```console runnable
$ sudo ip netns exec pc1 curl -s --local-port 40000-40009 http://198.51.100.10/ | head -1; sudo ip netns exec pc2 curl -s --local-port 40000-40009 http://198.51.100.10/ | head -1
outside got GET / HTTP/1.1 from 198.51.100.2
outside got GET / HTTP/1.1 from 198.51.100.2

$ sudo conntrack -L -p tcp --orig-port-src 40000
tcp      6 119 TIME_WAIT src=192.168.10.11 dst=198.51.100.10 sport=40000 dport=80 src=198.51.100.10 dst=198.51.100.2 sport=80 dport=40000 [ASSURED] mark=0 use=1
tcp      6 119 TIME_WAIT src=192.168.10.12 dst=198.51.100.10 sport=40000 dport=80 src=198.51.100.10 dst=198.51.100.2 sport=80 dport=29740 [ASSURED] mark=0 use=1
conntrack v1.4.9 (conntrack-tools): 2 flow entries have been shown.
```

**`--orig-port-src`** filters on the source port of the original direction. `pc1`'s connection kept port 40000. `pc2`'s could not: a second connection from `198.51.100.2` port 40000 to `198.51.100.10` port 80 would have the same reply direction as the first, and the router could not tell whose reply is whose. So it changed `pc2`'s source port too, to 29740 here, and replies to port 29740 go to `pc2`. Translating ports as well as addresses lets thousands of connections share one address; RFC 3022 calls it **NAPT**, network address port translation, and home routers do it all day.

The ports can be held to a range. A port belongs to TCP or UDP, so nftables takes a range only after a match for the protocol:

```console runnable
$ sudo nft add rule ip nat postrouting oifname "wan0" masquerade to :20000-20099
Error: transport protocol mapping is only valid after transport protocol match
add rule ip nat postrouting oifname wan0 masquerade to :20000-20099
                                         ~~~~~~~~~~     ^^^^^^^^^^^

$ sudo nft insert rule ip nat postrouting oifname "wan0" meta l4proto '{ tcp, udp }' masquerade to :20000-20099; sudo conntrack -F
conntrack v1.4.9 (conntrack-tools): connection tracking table has been emptied.

$ sudo ip netns exec pc1 curl -s -o /dev/null http://198.51.100.10/; sudo conntrack -L -p tcp
tcp      6 119 TIME_WAIT src=192.168.10.11 dst=198.51.100.10 sport=34596 dport=80 src=198.51.100.10 dst=198.51.100.2 sport=80 dport=20052 [ASSURED] mark=0 use=1
conntrack v1.4.9 (conntrack-tools): 1 flow entries have been shown.
```

**`insert`** puts the rule first, before the plain `masquerade`, which still takes ICMP. **`conntrack -F`** empties the table, so only the new connection is listed: it left from port 20052. Port ranges matter where a firewall upstream lets only some ports through, or where several routers share one address and must not pick the same port.

## masquerade and snat

**`snat to ADDRESS`** sets the source to an address named in the rule. Replace the rules with one:

```console runnable
$ sudo nft flush chain ip nat postrouting; sudo nft add rule ip nat postrouting oifname "wan0" snat to 198.51.100.2

$ sudo ip netns exec pc1 curl -s http://198.51.100.10/ | head -1
outside got GET / HTTP/1.1 from 198.51.100.2
```

The same result. The difference is in what happens when the address changes:

- **`masquerade`** looks up the outgoing interface's address for each new connection, and forgets every connection that used an address when the address goes or the interface goes down: their old translations would point at an address the router no longer has. It suits an address the provider hands out by DHCP or PPP, which can change.
- **`snat to`** names the address, which suits a fixed one, and the router keeps the connections when the interface goes down for a moment. **`snat to 198.51.100.2-198.51.100.5`** shares connections over a pool of addresses.

What `masquerade` does when the address goes: hold a connection open from `pc2`, as a unit, count the flows, take `wan0`'s address away, and list the open connections:

```console runnable
$ sudo nft flush chain ip nat postrouting; sudo nft add rule ip nat postrouting oifname "wan0" masquerade

$ sudo systemd-run -q --unit=nat-hold ip netns exec pc2 sh -c 'while :; do printf "GET / HTTP/1.1\r\nHost: outside\r\n\r\n"; sleep 1; done | nc 198.51.100.10 80 > /dev/null'; sleep 2; sudo conntrack -L -p tcp --state ESTABLISHED
tcp      6 431999 ESTABLISHED src=192.168.10.12 dst=198.51.100.10 sport=50516 dport=80 src=198.51.100.10 dst=198.51.100.2 sport=80 dport=50516 [ASSURED] mark=0 use=1
conntrack v1.4.9 (conntrack-tools): 1 flow entries have been shown.

$ sudo ip addr del 198.51.100.2/24 dev wan0; sudo conntrack -L -p tcp --state ESTABLISHED; sudo ip addr add 198.51.100.2/24 dev wan0; sudo systemctl stop nat-hold
conntrack v1.4.9 (conntrack-tools): 0 flow entries have been shown.
```

The connection's entry went with the address. Over a home connection whose address just changed, every open connection breaks either way; `masquerade` clears them at once rather than leaving them to time out.

## How full the table is

Every flow through the router is an entry, and the table has a limit:

```console runnable
$ sudo conntrack -C; sysctl net.netfilter.nf_conntrack_max
1
net.netfilter.nf_conntrack_max = 65536
```

**`conntrack -C`** counts the entries, as `net.netfilter.nf_conntrack_count` does. **`nf_conntrack_max`** is the most there may be. When the table is full, the kernel first drops a flow that never saw a reply, and if there is none, it drops the new connection's packet, and logs *nf_conntrack: table full, dropping packet*. A router for many machines, or one under a flood of new connections, can fill it.

**`ctstat`**, from `iproute2`, prints the table's statistics as a table that it can repeat. Plain, it prints nothing here:

```console runnable
$ ctstat -c 1; echo "exit $?"

exit 1

$ ls /proc/net/stat
nf_conntrack  rt_cache  synproxy
```

`ctstat` is a name of **`lnstat`**, which reads files in **`/proc/net/stat`**, and called `ctstat` it reads `ip_conntrack`, the file's name before the kernel's conntrack served IPv6 too. Today it is **`nf_conntrack`**, which **`-f`** names. **`-k`** picks fields, and **`-c 1`** prints one line rather than a line every three seconds until stopped:

```console runnable
$ ctstat -f nf_conntrack -k entries,drop,early_drop,insert_failed -c 1
nf_connt|nf_connt|nf_connt|nf_connt|
 entries|    drop|early_dr|insert_f|
        |        |      op|   ailed|
       1|       0|       0|       0|
```

**`entries`** is the table's count. **`drop`** counts new connections refused because the table was full, **`early_drop`** the old unanswered flows dropped to make room, and **`insert_failed`** the entries that could not be added; a router where they grow needs a larger table or fewer flows. **`conntrack -S`** prints the same counters, one line for each CPU.

## IPv6 needs no NAT

The LAN has an IPv6 prefix too, `2001:db8:10::/64`, a global one: the provider that hands it out routes it to the router, and `outside` stands for that here. `pc1` reaches `outside` over IPv6 with its own address:

```console runnable
$ sudo ip netns exec pc1 ping -6 -c 1 -W 2 2001:db8:100::10 | head -2
PING 2001:db8:100::10 (2001:db8:100::10) 56 data bytes
64 bytes from 2001:db8:100::10: icmp_seq=1 ttl=63 time=0.224 ms

$ sudo ip netns exec outside ip -6 route | head -1
2001:db8:10::/64 via 2001:db8:100::2 dev eth0 metric 1024 pref medium
```

No rule translated it: the `ip nat` table is IPv4's alone. And `outside` can reach `pc1` just as well:

```console runnable
$ sudo ip netns exec outside ping -6 -c 1 -W 2 2001:db8:10::11 | tail -n 2
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.046/0.046/0.046/0.000 ms
```

Over IPv4, a packet from the internet for `198.51.100.2` that matches no entry in the table is for the router itself: masquerading happens to keep the LAN out of sight. That is a side effect, not a firewall, and over IPv6 even that is gone. What keeps the internet from starting connections to the LAN is a `forward` chain that drops by default and accepts the replies, as in *Stateful filtering*; *A Linux router* builds one. nftables can translate IPv6 too, in a table `ip6 nat`, and RFC 6296 maps one prefix onto another, but a network with a global prefix rarely needs either.

## The iptables form

Guides and older machines write the same rule with **`iptables`**. Clear the ruleset and add it:

```console runnable
$ sudo nft flush ruleset; sudo iptables -t nat -A POSTROUTING -o wan0 -j MASQUERADE

$ sudo ip netns exec pc1 curl -s http://198.51.100.10/ | head -1; sudo iptables -t nat -L POSTROUTING -n -v
outside got GET / HTTP/1.1 from 198.51.100.2
Chain POSTROUTING (policy ACCEPT 0 packets, 0 bytes)
 pkts bytes target     prot opt in     out     source               destination
    1    60 MASQUERADE  all  --  *      wan0    0.0.0.0/0            0.0.0.0/0
```

**`-t nat`** picks the `nat` table, whose built-in **`POSTROUTING`** chain is the `postrouting` hook; **`-o wan0`** is `oifname`, and **`-j MASQUERADE`** the action. The counters show one packet again. The `snat` form is **`-j SNAT --to-source 198.51.100.2`**, and **`-s 192.168.10.0/24`** limits either to the LAN's addresses. These `iptables` commands write nftables rules, in a table `ip nat` of their own, so mixing them with `nft` rules works, but one tool for a machine's rules is easier to read. Clear them, and leave the machine:

```console runnable
$ sudo iptables -t nat -F

$ exit
logout
```

```mistakes
- **Masquerading on every interface.** A rule without `oifname "wan0"` translates the LAN's traffic to the DMZ as well, and the DMZ's servers see every client as the router.
- **A NAT rule and no forwarding.** The `nat` chain changes addresses; it lets nothing through. With `ip_forward` at 0, as an Ubuntu machine starts, or a `forward` chain that drops the LAN's packets, nothing leaves.
- **Expecting a new NAT rule to change open connections.** A `nat` chain sees only a connection's first packet; `conntrack -D` makes the next one first.
- **A port range with no protocol.** `masquerade to :20000-20099` needs `meta l4proto { tcp, udp }` or `tcp` before it.
- **`masquerade` on a fixed address.** It works, and forgets every connection when the interface goes down; `snat to` keeps them.
- **Taking NAT for a firewall.** It hides the LAN only by accident, and not at all over IPv6; a `forward` chain with `policy drop` does the work.
- **Reading `ctstat`'s empty output as an empty table.** Called `ctstat` it looks for `ip_conntrack`; `-f nf_conntrack` reads today's file.
```

```quiz
id: ms-private
question: "Which address is not in a private range of RFC 1918?"
options:
  - text: "`172.32.0.10`"
    correct: true
  - "`10.200.1.1`"
  - "`172.31.255.1`"
  - "`192.168.0.1`"
explain: "The middle range is `172.16.0.0/12`, `172.16.0.0` to `172.31.255.255`; `172.32.0.10` is past its end."
```

```quiz
id: ms-no-reply
question: "With forwarding on and no NAT, `pc1`, at `192.168.10.11`, pings a server on the internet. A capture on the router's internet side shows the request going out. Why does no reply come?"
options:
  - text: "The server has no route to `192.168.10.0/24`: no router on the internet carries private addresses"
    correct: true
  - "The router drops replies it has not translated"
  - "The server refuses packets from private addresses"
  - "ICMP replies need `ct state related`"
explain: "The request arrives with a private source the server can only answer if it knows a route back, and the internet routes no private range."
```

```quiz
id: ms-postrouting
question: "Why does source NAT go on the `postrouting` hook?"
options:
  - text: "Only after the routing decision does the router know which interface the packet leaves by, and the filter rules before it see the real source"
    correct: true
  - "Because `prerouting` cannot change addresses"
  - "Because replies pass `postrouting` first"
  - "It does not matter: any hook works for `masquerade`"
explain: "`oifname` is known after routing, and changing the source last lets the `forward` rules see the LAN's addresses. nftables accepts `masquerade` only on `postrouting`."
```

```quiz
id: ms-reply-dir
question: "`conntrack -L` shows `src=192.168.10.11 dst=198.51.100.10 sport=51672 dport=80 src=198.51.100.10 dst=198.51.100.2 sport=80 dport=51672`. Where do the server's replies go first?"
options:
  - text: "To `198.51.100.2` port 51672, the router, which changes their destination to `192.168.10.11`"
    correct: true
  - "Straight to `192.168.10.11` port 51672"
  - "To `198.51.100.10` port 80"
  - "To the router's port 80"
explain: "The reply direction is how replies arrive: to the router's address. Matching it, the router undoes the translation."
```

```quiz
id: ms-counter
question: "A connection sends twenty packets out through `oifname \"wan0\" counter masquerade`. What does the rule's counter say?"
options:
  - text: "One packet: a `nat` chain sees only a connection's first packet"
    correct: true
  - "Twenty packets"
  - "Forty packets, both ways"
  - "Zero: `masquerade` rules do not count"
explain: "The first packet makes the translation, which goes into the connection's entry; the rest are translated from the entry without passing the chain."
```

```quiz
id: ms-two-pcs
question: "Two PCs behind one public address connect from the same source port to the same server and port. How does the router tell their replies apart?"
options:
  - text: "It gives the second connection another source port, so the two reply directions differ"
    correct: true
  - "It refuses the second connection"
  - "It sends each reply to both PCs"
  - "It uses the IP ID field of the replies"
explain: "Two entries with the same reply direction would be ambiguous, so NAT translates the port too; the reply's destination port says whose it is."
```

```quiz
id: ms-masq-snat
question: "When is `masquerade` the better choice over `snat to`?"
options:
  - text: "When the outside address comes from the provider by DHCP or PPP and can change"
    correct: true
  - "When the router has a fixed public address"
  - "When the LAN uses IPv6"
  - "When there are more than 256 machines on the LAN"
explain: "`masquerade` takes the interface's address for each new connection and forgets the connections of an address that went; `snat to` names a fixed address."
```

```quiz
id: ms-ipv6
question: "A router masquerades IPv4 and routes the LAN's global IPv6 prefix, with no filter rules. What stops a machine on the internet from connecting to a PC over IPv6?"
options:
  - text: "Nothing: over IPv6 the PC is reachable, and only a `forward` chain with `policy drop` would stop it"
    correct: true
  - "The masquerade rule"
  - "The PC's private address"
  - "The router's connection table"
explain: "NAT keeps unasked IPv4 traffic out only by accident, and does nothing for IPv6; a firewall is what stops connections from outside."
```

```task
id: ms-masquerade
title: The LAN on the internet
goal: |
  In the lab machine, with `nat-lab`'s networks, give the LAN access to the internet: every connection from the LAN out on `wan0` must leave from the router's address, `198.51.100.2`, which the machine's network may change, so take it from the interface. Connections from the LAN to the DMZ must keep their own addresses.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/nat-lab' >/dev/null 2>&1
hints:
  - 'A table `ip nat` with a chain of `type nat hook postrouting priority srcnat`.'
  - '`oifname "wan0" masquerade` translates only what leaves to the internet.'
checks:
  - name: pc1 and pc2 reach outside from the router's address
    run: |
      lab run 'ip netns exec pc1 curl -s -m 2 http://198.51.100.10/ | head -1; ip netns exec pc2 curl -s -m 2 http://198.51.100.10/ | head -1'
    expect: "outside got GET / HTTP/1.1 from 198.51.100.2\noutside got GET / HTTP/1.1 from 198.51.100.2"
  - name: the address comes from the interface
    run: |
      lab run 'nft list ruleset | grep -c "masquerade"'
    match: "[1-9][0-9]*"
  - name: the DMZ sees the LAN's own addresses
    run: |
      lab run 'ip netns exec pc1 curl -s -m 2 http://172.16.0.11/ | head -1'
    expect: "web1 got GET / HTTP/1.1 from 192.168.10.11"
solution: |
  lab
  sudo nft add table ip nat
  sudo nft add chain ip nat postrouting '{ type nat hook postrouting priority srcnat; }'
  sudo nft add rule ip nat postrouting oifname "wan0" masquerade
```

```task
id: ms-snat
title: A fixed address, with iptables
goal: |
  In the lab machine, with `nat-lab`'s networks, the router's address on `wan0`, `198.51.100.2`, is fixed. With `iptables`, translate the source of what the LAN, `192.168.10.0/24`, sends out on `wan0` to that address, named in the rule, and nothing else: the DMZ, `172.16.0.0/24`, must stay untranslated.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/nat-lab' >/dev/null 2>&1
hints:
  - 'The `nat` table''s `POSTROUTING` chain: `sudo iptables -t nat -A POSTROUTING ...`.'
  - '`-s 192.168.10.0/24 -o wan0 -j SNAT --to-source 198.51.100.2`.'
checks:
  - name: an SNAT rule for the LAN to the router's address
    run: |
      lab run 'iptables -t nat -S POSTROUTING | grep -c -- "-s 192.168.10.0/24 .*-j SNAT --to-source 198.51.100.2"'
    expect: "1"
  - name: pc1 reaches outside from the router's address
    run: |
      lab run 'ip netns exec pc1 curl -s -m 2 http://198.51.100.10/ | head -1'
    expect: "outside got GET / HTTP/1.1 from 198.51.100.2"
  - name: the DMZ is not translated
    run: |
      lab run 'ip netns exec web1 curl -s -m 2 http://198.51.100.10/ | grep -c outside'
    expect: "0"
solution: |
  lab
  sudo iptables -t nat -A POSTROUTING -s 192.168.10.0/24 -o wan0 -j SNAT --to-source 198.51.100.2
```

```task
id: ms-who
title: Who is behind the router
goal: |
  In the lab machine, with `nat-lab`'s networks and the LAN masqueraded, one of the PCs keeps a connection open to `outside`'s web server, `198.51.100.10` port 80, which sees only the router's address. Find from the router which PC it is, and write its LAN address, and nothing else, to `talker.txt` in your home directory in the lab machine.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/nat-lab; nft add table ip nat; nft add chain ip nat postrouting "{ type nat hook postrouting priority srcnat; }"; nft add rule ip nat postrouting oifname wan0 masquerade; p=$(shuf -n 1 -e pc1 pc2); systemd-run -q --unit=nat-hold ip netns exec $p sh -c "while :; do printf \"GET / HTTP/1.1\r\nHost: outside\r\n\r\n\"; sleep 1; done | nc 198.51.100.10 80 > /dev/null"; for i in $(seq 50); do conntrack -L -p tcp --state ESTABLISHED 2>/dev/null | grep -q 198.51.100.10 && break; sleep 0.1; done' >/dev/null 2>&1
hints:
  - 'The router''s connection table has the connection''s original direction, with the PC''s address.'
  - '`sudo conntrack -L -p tcp --dport 80 --state ESTABLISHED` lists the open connections to port 80.'
checks:
  - name: talker.txt names the PC that holds the connection
    run: |
      lab run 't=$(conntrack -L -p tcp -d 198.51.100.10 --dport 80 --state ESTABLISHED 2>/dev/null | grep -o "src=192\.168\.10\.1[12] " | head -n 1 | cut -d= -f2 | tr -d " "); f=$(su learner -c "cd && cat talker.txt 2>/dev/null" | tr -d " "); [ -n "$t" ] && [ "$t" = "$f" ] && echo right || echo "talker.txt says: $f"'
    expect: "right"
solution: |
  lab
  sudo conntrack -L -p tcp -d 198.51.100.10 --dport 80 --state ESTABLISHED 2>/dev/null | grep -o 'src=192[^ ]*' | head -n 1 | cut -d= -f2 > talker.txt
```
