---
id: arp-and-neighbor-discovery
title: "ARP and neighbor discovery"
summary: "Before a host can send a packet to a neighbour on its own network, it needs the neighbour's MAC address. IPv4 asks with ARP, IPv6 with neighbour discovery, and both keep the answers in the neighbour table. Read and change that table, watch its entries age, ask for an address yourself with arping and ndisc6, move an address and tell everyone, catch a duplicate address, and find a router with rdisc6."
minutes: 55
objectives:
  - Read the neighbour table with `ip neigh` and the old `arp`, and say what each state means
  - Watch an entry age from REACHABLE to STALE, be checked through DELAY, and an unanswered one fail
  - Add, replace, delete and flush entries, permanent ones too
  - Ask who has an address with `arping` and `ndisc6`, and find out whether an address is free before taking it
  - Move an address to another host and update its neighbours at once with a gratuitous ARP
  - Read the Neighbor Solicitations and Advertisements that IPv6 sends instead of ARP, and see a duplicate address caught
  - Find a router with `rdisc6`, and read the address and routes a host builds from its advertisement
sources:
  - title: "RFC 826: An Ethernet Address Resolution Protocol"
    url: https://www.rfc-editor.org/rfc/rfc826.html
  - title: "RFC 4861: Neighbor Discovery for IP version 6"
    url: https://www.rfc-editor.org/rfc/rfc4861
  - title: "RFC 4862: IPv6 Stateless Address Autoconfiguration"
    url: https://www.rfc-editor.org/rfc/rfc4862
  - title: "RFC 5227: IPv4 Address Conflict Detection"
    url: https://www.rfc-editor.org/rfc/rfc5227
  - title: "ip-neighbour(8)"
    url: https://man7.org/linux/man-pages/man8/ip-neighbour.8.html
  - title: "arp(7): the kernel's ARP module"
    url: https://man7.org/linux/man-pages/man7/arp.7.html
  - title: "arp(8)"
    url: https://man7.org/linux/man-pages/man8/arp.8.html
  - title: "arping(8)"
    url: https://man7.org/linux/man-pages/man8/arping.8.html
  - title: "ndisc6(8) and rdisc6(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/ndisc6.8.html
  - title: "Linux kernel: IP sysctl, the neigh and IPv6 settings"
    url: https://docs.kernel.org/networking/ip-sysctl.html
  - title: "LPI 205.2: Advanced network configuration"
    url: https://www.lpi.org/our-certifications/exam-201-202-objectives/
resources:
  - title: "rdisc6(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/rdisc6.8.html
    kind: reference
    note: "Every option of rdisc6, and what each field of an advertisement means."
---

# ARP and neighbor discovery

An IP packet for a host on your own network travels in an Ethernet frame, and the frame needs the other host's MAC address. *Ethernet and switching* showed the question on the wire: a broadcast ARP request, `who-has 10.0.0.2 tell 10.0.0.1`, and a reply. This lesson is about the table the answers go in, how long they are trusted, and the tools that ask for you. It runs in network namespaces, three hosts on one switch.

## The neighbour table

Make a folder for the lesson, a bridge `br0` in the namespace `sw`, and three hosts, `a`, `b` and `c`, each with a cable to it. `address 02:00:00:00:00:0$n` gives each host's `eth0` a MAC address that ends in its own name, `0a`, `0b` and `0c`, so they are easy to tell apart. The switch ports are called `to-a`, `to-b` and `to-c`:

```console runnable
$ mkdir -p ~/lab/addressing/neighbours; cd ~/lab/addressing/neighbours

$ for n in sw a b c; do sudo ip netns add $n; done

$ sudo ip -n sw link add br0 type bridge; sudo ip -n sw link set br0 up

$ for n in a b c; do sudo ip -n sw link add to-$n type veth peer eth0 netns $n address 02:00:00:00:00:0$n; sudo ip -n sw link set to-$n master br0; sudo ip -n sw link set to-$n up; done

$ for n in a b c; do sudo ip -n $n link set lo up; sudo ip -n $n link set eth0 up; done
```

Give them IPv4 addresses, and `a` and `b` IPv6 ones as well, then wait until both have checked their IPv6 address is not taken, which *IPv6 addresses* showed:

```console runnable
$ sudo ip -n a addr add 10.0.0.1/24 dev eth0; sudo ip -n b addr add 10.0.0.2/24 dev eth0; sudo ip -n c addr add 10.0.0.3/24 dev eth0

$ sudo ip -n a addr add 2001:db8:1::a/64 dev eth0; sudo ip -n b addr add 2001:db8:1::b/64 dev eth0

$ while sudo ip -n a -6 addr show tentative | grep -q . || sudo ip -n b -6 addr show tentative | grep -q .; do sleep 0.1; done
```

**`ip neigh`** prints the neighbour table. `ip neighbour` and `ip n` are the same command. `a` has talked to nobody yet:

```console runnable
$ sudo ip -n a neigh
```

Nothing. Ping `b` over both families, and look again:

```console runnable
$ sudo ip netns exec a ping -c 1 10.0.0.2 > /dev/null; sudo ip netns exec a ping -c 1 2001:db8:1::b > /dev/null

$ sudo ip -n a neigh
10.0.0.2 dev eth0 lladdr 02:00:00:00:00:0b REACHABLE
2001:db8:1::b dev eth0 lladdr 02:00:00:00:00:0b REACHABLE
```

One entry for each address `a` sent to: the neighbour's address, the interface it is behind, **`lladdr`**, its link-layer address, which on Ethernet is the MAC, and the entry's state, **`REACHABLE`**. IPv4 and IPv6 share the table, though they fill it in different ways: ARP for `10.0.0.2`, and for `2001:db8:1::b` the neighbour discovery protocol, *IPv6 for neighbours* below. `-4` and `-6` show one family, as with `ip addr`. **`-s`**, statistics, adds the entry's history:

```console runnable
$ sudo ip -n a -s neigh show 10.0.0.2
10.0.0.2 dev eth0 lladdr 02:00:00:00:00:0b  ref 1 used 0/0/0probes 4 REACHABLE
```

- **`used 0/0/0`**: seconds since the entry was last **used** to send a packet, last **confirmed** to be right, and last **updated**.
- **`probes 4`**: the requests sent the last time the address was looked up. A new entry has no MAC address to send unicast requests to, so it skips them, and its count starts after the three it would have sent: one broadcast request makes 4.
- **`ref 1`**: something in the kernel still holds the entry.

## How entries age

A MAC address can change behind an IP address: a card is replaced, a virtual machine moves, another host takes the address over. So an entry is trusted for a while, then checked. The timers are in the neighbour table's settings, which **`ip ntable`** prints. `arp_cache` is IPv4's table:

```console runnable
$ sudo ip -n a ntable show name arp_cache dev eth0
inet arp_cache
    dev eth0
    refcnt 2 reachable 29738 base_reachable 30000 retrans 1000
    gc_stale 60000 delay_probe 5000 queue 101
    app_probes 0 ucast_probes 3 mcast_probes 3 mcast_reprobes 0
    anycast_delay 1000 proxy_delay 800 proxy_queue 64 locktime 1000
```

- **`base_reachable 30000`**: an entry is trusted for about 30 seconds after it was confirmed. **`reachable`** is the time used now: a random value from half to one and a half times the base, picked again every few minutes, so that hosts do not all check at once.
- **`delay_probe 5000`**: how long an entry waits for something else to confirm it, before the kernel asks itself.
- **`ucast_probes 3`** and **`mcast_probes 3`**: how many questions it sends to the MAC address it has, then to everyone, before it gives up. **`retrans 1000`** is the time between them, in milliseconds.
- **`gc_stale 60000`**: an entry nobody has used for a minute may be removed when the table needs room.

The same values are under `/proc/sys/net/ipv4/neigh/eth0/`, as sysctls such as `net.ipv4.neigh.eth0.base_reachable_time_ms`. Wait for the entry to stop being REACHABLE. This takes up to 45 seconds:

```console runnable
$ until sudo ip -n a neigh show 10.0.0.2 | grep -q STALE; do sleep 0.5; done

$ sudo ip -n a -s neigh show 10.0.0.2
10.0.0.2 dev eth0 lladdr 02:00:00:00:00:0b  used 30/30/0probes 4 STALE
```

**`STALE`**: the MAC address is probably right, but nothing has confirmed it for longer than `reachable`. The kernel does not ask about it yet: a STALE entry costs nothing until it is used. `used 30/30/0`: unused and unconfirmed for 30 seconds, updated just now, when its state changed. Now use it:

```console runnable
$ sudo ip netns exec a ping -c 1 10.0.0.2 > /dev/null; sudo ip -n a -s neigh show 10.0.0.2
10.0.0.2 dev eth0 lladdr 02:00:00:00:00:0b  ref 1 used 0/30/0probes 4 DELAY
```

**`DELAY`**: the ping went out at once to the MAC address the entry has, `used 0`, and the kernel now waits `delay_probe`, five seconds, for a sign that it is right. A TCP connection gives one: an acknowledgement from the other end proves the frames arrived. A ping's reply does not count. When five seconds pass with no sign, the entry goes to **`PROBE`**, and the kernel sends an ARP request to that MAC address alone:

```console runnable
$ until sudo ip -n a neigh show 10.0.0.2 | grep -q REACHABLE; do sleep 0.5; done

$ sudo ip -n a -s neigh show 10.0.0.2
10.0.0.2 dev eth0 lladdr 02:00:00:00:00:0b  ref 1 used 0/0/0probes 1 REACHABLE
```

`probes 1`, one unicast request, answered, and the entry is REACHABLE again, confirmed `0` seconds ago. Had `b` not answered, the kernel would have tried twice more, then broadcast. An address nobody has never gets past the first step:

```console runnable
$ sudo ip netns exec a ping -c 1 -W 1 10.0.0.9; sudo ip -n a neigh show 10.0.0.9
PING 10.0.0.9 (10.0.0.9) 56(84) bytes of data.

--- 10.0.0.9 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms

10.0.0.9 dev eth0 INCOMPLETE

$ until sudo ip -n a neigh show 10.0.0.9 | grep -q FAILED; do sleep 0.5; done; sudo ip -n a neigh show 10.0.0.9
10.0.0.9 dev eth0 FAILED
```

**`INCOMPLETE`** while the kernel asks, with no `lladdr` since it has none, and the ping waits with it. After `mcast_probes`, three broadcasts a second apart, **`FAILED`**. Packets for `10.0.0.9` are dropped, and the ping reports the host as unreachable when it waits long enough to hear it. Together:

| State | Meaning |
|---|---|
| `INCOMPLETE` | asked, no answer yet |
| `REACHABLE` | confirmed less than `reachable` ago |
| `STALE` | not confirmed lately; checked the next time it is used |
| `DELAY` | used while STALE; waiting `delay_probe` for a confirmation |
| `PROBE` | asking the known MAC address directly |
| `FAILED` | nobody answered |
| `PERMANENT` | set by hand, never checked and never removed by the kernel |
| `NOARP` | no question needed: the MAC address is computed, as for multicast, or the interface has none |

## Changing the table

**`ip neigh add`** sets an entry by hand, and **`nud permanent`** makes it one the kernel never checks. `nud` is the kernel's name for the state, neighbour unreachability detection. `a` has an entry for `10.0.0.2` already, so `add` refuses, and **`replace`** sets it either way:

```console runnable
$ sudo ip -n a neigh add 10.0.0.2 lladdr 02:00:00:00:00:0b dev eth0 nud permanent
RTNETLINK answers: File exists

$ sudo ip -n a neigh replace 10.0.0.2 lladdr 02:00:00:00:00:0b dev eth0 nud permanent

$ sudo ip -n a neigh add 10.0.0.4 lladdr 02:00:00:00:00:0d dev eth0 nud permanent

$ sudo ip -n a neigh show dev eth0
10.0.0.4 lladdr 02:00:00:00:00:0d PERMANENT
10.0.0.9 FAILED
10.0.0.2 lladdr 02:00:00:00:00:0b PERMANENT
2001:db8:1::b lladdr 02:00:00:00:00:0b REACHABLE
fe80::ff:fe00:b lladdr 02:00:00:00:00:0b REACHABLE
```

`RTNETLINK answers: File exists` from the first `add`. Then both PERMANENT entries, though nobody has `10.0.0.4`: a permanent entry is believed, right or wrong. The FAILED one for `10.0.0.9` is there still, and entries for `b`'s IPv6 addresses. **`ip neigh flush`** empties the table, all but the permanent entries:

```console runnable
$ sudo ip -n a neigh flush dev eth0; sudo ip -n a neigh show dev eth0
10.0.0.4 lladdr 02:00:00:00:00:0d PERMANENT
10.0.0.2 lladdr 02:00:00:00:00:0b PERMANENT
```

To remove a permanent entry, delete it by address with **`ip neigh del`**, or flush with **`nud permanent`**, which removes those alone:

```console runnable
$ sudo ip -n a neigh del 10.0.0.4 dev eth0; sudo ip -n a neigh del 10.0.0.2 dev eth0
```

Before `ip`, there was **`arp`**, from the old net-tools package. It still works, and it shows IPv4 alone. **`-n`** prints addresses, not names; **`-s`** sets a permanent entry, and **`-d`** deletes one:

```console runnable
$ sudo ip netns exec a arp -s 10.0.0.5 02:00:00:00:00:0e; sudo ip netns exec a ping -c 1 10.0.0.2 > /dev/null; sudo ip netns exec a arp -n
Address                  HWtype  HWaddress           Flags Mask            Iface
10.0.0.2                 ether   02:00:00:00:00:0b   C                     eth0
10.0.0.5                 ether   02:00:00:00:00:0e   CM                    eth0
```

**`Flags`**: `C`, complete, the address is known; `M`, permanent, set by hand. Both commands read the same table, and the kernel shows its IPv4 part in a file too, **`/proc/net/arp`**, with the flags as numbers, `0x2` complete and `0x4` permanent:

```console runnable
$ sudo ip netns exec a cat /proc/net/arp
IP address       HW type     Flags       HW address            Mask     Device
10.0.0.2         0x1         0x2         02:00:00:00:00:0b     *        eth0
10.0.0.5         0x1         0x6         02:00:00:00:00:0e     *        eth0

$ sudo ip netns exec a arp -d 10.0.0.5; sudo ip netns exec a arp -n
Address                  HWtype  HWaddress           Flags Mask            Iface
10.0.0.2                 ether   02:00:00:00:00:0b   C                     eth0
```

## Asking with arping

**`arping`** sends ARP requests and prints the answers, the way `ping` sends echo requests. **`-I eth0`** names the interface and **`-c 2`** the count:

```console runnable
$ sudo ip netns exec a arping -c 2 -I eth0 10.0.0.2
ARPING 10.0.0.2 from 10.0.0.1 eth0
Unicast reply from 10.0.0.2 [02:00:00:00:00:0B]  0.552ms
Unicast reply from 10.0.0.2 [02:00:00:00:00:0B]  0.564ms
Sent 2 probes (1 broadcast(s))
Received 2 response(s)
```

`from 10.0.0.1 eth0`: it asks with `a`'s address, as the kernel would. `Unicast reply from 10.0.0.2 [02:00:00:00:00:0B]`, the MAC address in capitals, and the time. `Sent 2 probes (1 broadcast(s))`: the first went to everyone, and once `b` answered, the second went to `b` alone. ARP is not IP, so a host's IP firewall never sees it, and `arping` finds a host that drops pings.

**`-D`**, duplicate address detection, asks from `0.0.0.0`, so the sender needs no address and gives nothing away. It is how a host asks whether an address is free before taking it. It stops at the first answer, and its exit status is the answer: 1 when someone has the address, 0 when nobody replied:

```console runnable
$ sudo ip netns exec a arping -D -c 2 -I eth0 10.0.0.2; echo "exit $?"
ARPING 10.0.0.2 from 0.0.0.0 eth0
Unicast reply from 10.0.0.2 [02:00:00:00:00:0B]  0.556ms
Sent 1 probes (1 broadcast(s))
Received 1 response(s)
exit 1

$ sudo ip netns exec a arping -D -c 2 -I eth0 10.0.0.7; echo "exit $?"
ARPING 10.0.0.7 from 0.0.0.0 eth0
Sent 2 probes (2 broadcast(s))
Received 0 response(s)
exit 0
```

IPv4 has no check of its own in the kernel. `ip addr add` takes an address someone else has without a word; then both hosts answer ARP for it, and each neighbour's entry holds whichever reply came last. RFC 5227 asks hosts to probe with `arping -D`'s kind of request before they use an address, and some DHCP clients do, dhcpcd among them.

## Moving an address

A service address often moves between machines: the server it is on fails, and a standby takes it over. The neighbours still have the old MAC address for it, and the next STALE check of theirs goes to the old machine. A **gratuitous ARP** tells them at once: an ARP request for the sender's own address, broadcast, so that everyone with an entry for the address updates it. Watch from `b`:

```console runnable
$ sudo ip netns exec b tcpdump -i eth0 --immediate-mode -U -w garp.pcap arp 2> garp.log &
[1] 118569
```

Give `a` the service address `10.0.0.100`, and let `b` use it:

```console runnable
$ sudo ip -n a addr add 10.0.0.100/24 dev eth0

$ sudo ip netns exec b ping -c 1 10.0.0.100 > /dev/null; sudo ip -n b neigh show 10.0.0.100
10.0.0.100 dev eth0 lladdr 02:00:00:00:00:0a REACHABLE
```

`b` has it at `a`'s MAC address. Now move it to `c`:

```console runnable
$ sudo ip -n a addr del 10.0.0.100/24 dev eth0; sudo ip -n c addr add 10.0.0.100/24 dev eth0

$ sudo ip -n b neigh show 10.0.0.100
10.0.0.100 dev eth0 lladdr 02:00:00:00:00:0a REACHABLE
```

Still `02:00:00:00:00:0a`: adding an address tells nobody. **`arping -U`**, unsolicited, sends the gratuitous ARP. `-A` sends it as an ARP reply, which some old devices need; either one does here:

```console runnable
$ sudo ip netns exec c arping -U -c 1 -I eth0 10.0.0.100
ARPING 10.0.0.100 from 10.0.0.100 eth0
Sent 1 probes (1 broadcast(s))
Received 0 response(s)

$ sudo ip -n b neigh show 10.0.0.100
10.0.0.100 dev eth0 lladdr 02:00:00:00:00:0c STALE
```

`Received 0 response(s)`: nobody is meant to answer. `b`'s entry has `c`'s MAC address now, STALE, since an announcement is not a confirmation: the next packet to it starts a check, which `c` will answer. What `b` heard:

```console runnable
$ sudo pkill -x tcpdump; wait %1
[1]+  Done                       sudo ip netns exec b tcpdump -i eth0 --immediate-mode -U -w garp.pcap arp 2> garp.log

$ tcpdump -r garp.pcap -nn -t -e
reading from file garp.pcap, link-type EN10MB (Ethernet), snapshot length 262144
02:00:00:00:00:0b > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 10.0.0.100 tell 10.0.0.2, length 28
02:00:00:00:00:0a > 02:00:00:00:00:0b, ethertype ARP (0x0806), length 42: Reply 10.0.0.100 is-at 02:00:00:00:00:0a, length 28
02:00:00:00:00:0c > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 10.0.0.100 (ff:ff:ff:ff:ff:ff) tell 10.0.0.100, length 28
```

`b`'s own question from the ping, `who-has 10.0.0.100 tell 10.0.0.2`, and `a`'s answer. Then `c`'s announcement, from `02:00:00:00:00:0c` to `ff:ff:ff:ff:ff:ff`: **`who-has 10.0.0.100 (ff:ff:ff:ff:ff:ff) tell 10.0.0.100`**, a question about its own address. The kernel updates an entry it has from it, but does not make a new one, unless the sysctl `arp_accept` says so. Failover tools such as keepalived send these when they move an address.

## IPv6 for neighbours

IPv6 has no ARP. Its **neighbour discovery** protocol, NDP, does the same work with ICMPv6 messages, sent to multicast groups in place of broadcast:

| Message | Type | What it does |
|---|---|---|
| Router Solicitation | 133 | asks the routers on the link to announce themselves |
| Router Advertisement | 134 | a router's announcement: itself, and the prefixes of the link |
| Neighbor Solicitation | 135 | asks for a neighbour's MAC address, or whether anyone has an address |
| Neighbor Advertisement | 136 | the answer |
| Redirect | 137 | a router telling a host there is a better first hop |

Empty both hosts' IPv6 entries, then capture on `a` while it pings `b`. The filter keeps Neighbor Solicitations and Advertisements:

```console runnable
$ sudo ip -n a -6 neigh flush dev eth0; sudo ip -n b -6 neigh flush dev eth0

$ sudo ip netns exec a tcpdump -i eth0 --immediate-mode -U -w nd.pcap 'icmp6[icmp6type] == icmp6-neighborsolicit or icmp6[icmp6type] == icmp6-neighboradvert' 2> nd.log &
[1] 118711

$ sudo ip netns exec a ping -c 1 2001:db8:1::b > /dev/null
```

Wait until `b`'s entry for `a` is REACHABLE, which takes about five seconds, then read the capture:

```console runnable
$ until sudo ip -n b -6 neigh show 2001:db8:1::a | grep -q REACHABLE; do sleep 0.5; done

$ sudo ip -n a -6 neigh; sudo pkill -x tcpdump; wait %1
2001:db8:1::b dev eth0 lladdr 02:00:00:00:00:0b REACHABLE
fe80::ff:fe00:b dev eth0 lladdr 02:00:00:00:00:0b DELAY
[1]+  Done                       sudo ip netns exec a tcpdump -i eth0 --immediate-mode -U -w nd.pcap 'icmp6[icmp6type] == icmp6-neighborsolicit or icmp6[icmp6type] == icmp6-neighboradvert' 2> nd.log

$ tcpdump -r nd.pcap -nn -t -e
reading from file nd.pcap, link-type EN10MB (Ethernet), snapshot length 262144
02:00:00:00:00:0a > 33:33:ff:00:00:0b, ethertype IPv6 (0x86dd), length 86: 2001:db8:1::a > ff02::1:ff00:b: ICMP6, neighbor solicitation, who has 2001:db8:1::b, length 32
02:00:00:00:00:0b > 02:00:00:00:00:0a, ethertype IPv6 (0x86dd), length 86: 2001:db8:1::b > 2001:db8:1::a: ICMP6, neighbor advertisement, tgt is 2001:db8:1::b, length 32
02:00:00:00:00:0b > 02:00:00:00:00:0a, ethertype IPv6 (0x86dd), length 86: fe80::ff:fe00:b > 2001:db8:1::a: ICMP6, neighbor solicitation, who has 2001:db8:1::a, length 32
02:00:00:00:00:0a > 02:00:00:00:00:0b, ethertype IPv6 (0x86dd), length 78: 2001:db8:1::a > fe80::ff:fe00:b: ICMP6, neighbor advertisement, tgt is 2001:db8:1::a, length 24
```

Four messages:

1. `a` asks, `neighbor solicitation, who has 2001:db8:1::b`, to **`ff02::1:ff00:b`**, `b`'s solicited-node group from *IPv6 addresses*, at the Ethernet address `33:33:ff:00:00:0b` made from it. Only hosts whose addresses end in `00:0b` take it in, where ARP's broadcast interrupts everyone.
2. `b` answers `a` alone: `neighbor advertisement, tgt is 2001:db8:1::b`, from `02:00:00:00:00:0b`.
3. The solicitation carried `a`'s MAC address, so `b` sent its echo reply without asking. That entry was not confirmed, so it went through DELAY, and five seconds later `b` checked it: a solicitation to `a`'s MAC address alone, from **`fe80::ff:fe00:b`**, its link-local address.
4. `a` answers it, at that link-local address.

`a`'s table has `2001:db8:1::b`, REACHABLE, and `fe80::ff:fe00:b` in DELAY: an entry learnt from message 3 and used for message 4, whose own check is due in five seconds. Each address a host talks to gets its own entry, even for the same MAC address.

**`ndisc6`**, from the ndisc6 package, sends a solicitation and prints the answer, as `arping` does for IPv4. It takes the address and the interface:

```console runnable
$ sudo ip netns exec b ndisc6 2001:db8:1::a eth0
Soliciting 2001:db8:1::a (2001:db8:1::a) on eth0...
Target link-layer address: 02:00:00:00:00:0A
 from 2001:db8:1::a

$ sudo ip netns exec b ndisc6 -q 2001:db8:1::a eth0
02:00:00:00:00:0A
```

**`Target link-layer address: 02:00:00:00:00:0A`**, ` from 2001:db8:1::a`. **`-q`** prints the MAC address alone, for scripts. An address nobody has times out. **`-1`** stops at the first answer, and **`-r 1`** sends one solicitation, where the default is three:

```console runnable
$ sudo ip netns exec b ndisc6 -1 -r 1 2001:db8:1::99 eth0; echo "exit $?"
Soliciting 2001:db8:1::99 (2001:db8:1::99) on eth0...
Timed out.
No response.
exit 2
```

`Timed out.`, `No response.`, exit status 2.

## Duplicate addresses

IPv6 checks every address before it uses one, with **duplicate address detection**. The new address is **`tentative`** while the host sends a Neighbor Solicitation for it from **`::`**, the unspecified address, since it may not use the address yet. If anyone answers, the address is taken. Capture on `c`, and give it `a`'s address by mistake:

```console runnable
$ sudo ip netns exec c tcpdump -i eth0 --immediate-mode -U -w dad.pcap 'icmp6[icmp6type] == icmp6-neighborsolicit or icmp6[icmp6type] == icmp6-neighboradvert' 2> dad.log &
[1] 118891

$ sudo ip -n c addr add 2001:db8:1::a/64 dev eth0

$ until sudo ip -n c -6 addr show dadfailed | grep -q inet6; do sleep 0.1; done

$ sudo ip -n c -6 addr show dev eth0 scope global
11: eth0@if14: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000 link-netns sw
    inet6 2001:db8:1::a/64 scope global dadfailed tentative
       valid_lft forever preferred_lft forever
```

**`dadfailed tentative`**: the check failed, and the address stays tentative for good. The kernel will not send from it:

```console runnable
$ sudo ip netns exec c ping -c 1 -w 2 -I 2001:db8:1::a 2001:db8:1::b; echo "exit $?"
ping: bind icmp socket: Cannot assign requested address
exit 2

$ sudo pkill -x tcpdump; wait %1
[1]+  Done                       sudo ip netns exec c tcpdump -i eth0 --immediate-mode -U -w dad.pcap 'icmp6[icmp6type] == icmp6-neighborsolicit or icmp6[icmp6type] == icmp6-neighboradvert' 2> dad.log

$ tcpdump -r dad.pcap -nn -t -e
reading from file dad.pcap, link-type EN10MB (Ethernet), snapshot length 262144
02:00:00:00:00:0c > 33:33:ff:00:00:0a, ethertype IPv6 (0x86dd), length 86: :: > ff02::1:ff00:a: ICMP6, neighbor solicitation, who has 2001:db8:1::a, length 32
02:00:00:00:00:0a > 33:33:00:00:00:01, ethertype IPv6 (0x86dd), length 86: 2001:db8:1::a > ff02::1: ICMP6, neighbor advertisement, tgt is 2001:db8:1::a, length 32
```

`Cannot assign requested address`: there is no such address to send from. The capture has the check: `:: > ff02::1:ff00:a`, who has `2001:db8:1::a`, and `a`'s answer, sent to **`ff02::1`**, every host on the link, since a question from `::` has no address to answer. Remove the failed address and give `c` its own:

```console runnable
$ sudo ip -n c addr del 2001:db8:1::a/64 dev eth0; sudo ip -n c addr add 2001:db8:1::c/64 dev eth0 nodad

$ sudo ip -n c -6 addr show dev eth0 scope global
11: eth0@if14: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000 link-netns sw
    inet6 2001:db8:1::c/64 scope global nodad
       valid_lft forever preferred_lft forever
```

**`nodad`** skips the check, so the address is usable at once, and `ip addr` says so. Use it only for addresses that cannot clash, such as one end of a link with two hosts you configure yourself. The sysctls `accept_dad` and `dad_transmits`, under `net.ipv6.conf.eth0`, turn the check off for an interface or change how many solicitations it sends.

## Finding a router

A host finds its IPv6 routers with neighbour discovery too: it sends a **Router Solicitation** to `ff02::2`, every router on the link, and each router answers with a **Router Advertisement**. **`rdisc6`**, also from ndisc6, sends a solicitation and prints the advertisements. There is no router yet:

```console runnable
$ sudo ip netns exec b rdisc6 -1 -r 1 eth0; echo "exit $?"
Soliciting ff02::2 (ff02::2) on eth0...
Timed out.
No response.
exit 2
```

`Soliciting ff02::2 (ff02::2) on eth0...`, then nothing, exit status 2. A real network runs `radvd` or a router's own advertisements, which *SLAAC and router advertisements* sets up. Here a short Python program stands in for one. It opens a raw ICMPv6 socket, joins `ff02::2`, and builds one advertisement by hand: type 134, a hop limit of 64 for hosts to use, a router lifetime of 1800 seconds, its own MAC address, and one prefix, a `/64` with the on-link and autonomous flags, `0xC0`, valid for a day and preferred for four hours. It sends it to `ff02::1` when it starts, and again for each solicitation, type 133. Write it:

```sh runnable
cat > ra.py <<'EOF'
# ra.py DEV PREFIX: a stand-in for radvd; advertises PREFIX/64 on DEV at start and for each Router Solicitation
import socket, struct, sys
dev, prefix = sys.argv[1], sys.argv[2]
idx = socket.if_nametoindex(dev)
mac = bytes.fromhex(open(f"/sys/class/net/{dev}/address").read().strip().replace(":", ""))
s = socket.socket(socket.AF_INET6, socket.SOCK_RAW, socket.IPPROTO_ICMPV6)
s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_MULTICAST_HOPS, 255)
s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_MULTICAST_IF, idx)
s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_JOIN_GROUP, socket.inet_pton(socket.AF_INET6, "ff02::2") + struct.pack("@I", idx))
ra = struct.pack("!BBHBBHII", 134, 0, 0, 64, 0, 1800, 0, 0)
ra += struct.pack("!BB6s", 1, 1, mac)
ra += struct.pack("!BBBBIII16s", 3, 4, 64, 0xC0, 86400, 14400, 0, socket.inet_pton(socket.AF_INET6, prefix))
s.sendto(ra, ("ff02::1", 0, 0, idx))
while True:
    m, _ = s.recvfrom(1500)
    if m[0] == 133:
        s.sendto(ra, ("ff02::1", 0, 0, idx))
EOF
```

`IPV6_MULTICAST_HOPS` is 255 because every neighbour discovery message must arrive with a hop limit of 255: one that crossed a router would have less, so a host knows it came from its own link. The kernel fills in the checksum. Add a router, `r`, to the switch, wait for its link-local address, then start the program there:

```console runnable
$ sudo ip netns add r; sudo ip -n sw link add to-r type veth peer eth0 netns r address 02:00:00:00:00:fe; sudo ip -n sw link set to-r master br0; sudo ip -n sw link set to-r up

$ sudo ip -n r link set lo up; sudo ip -n r link set eth0 up

$ until sudo ip -n r -6 addr show dev eth0 scope link -tentative | grep -q inet6; do sleep 0.1; done

$ sudo ip netns exec r setsid -f python3 ra.py eth0 2001:db8:5:: < /dev/null > /dev/null 2>&1
```

A host takes advertisements when IPv6 forwarding is off, as it is in a new namespace. Wait for `b` to build an address from it, and look:

```console runnable
$ until sudo ip -n b -6 addr show dev eth0 scope global -tentative | grep -q 2001:db8:5; do sleep 0.1; done

$ sudo ip -n b -6 addr show dev eth0
11: eth0@if13: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000 link-netns sw
    inet6 2001:db8:5::ff:fe00:b/64 scope global dynamic mngtmpaddr proto kernel_ra
       valid_lft 86399sec preferred_lft 14399sec
    inet6 2001:db8:1::b/64 scope global
       valid_lft forever preferred_lft forever
    inet6 fe80::ff:fe00:b/64 scope link proto kernel_ll
       valid_lft forever preferred_lft forever

$ sudo ip -n b -6 route
2001:db8:1::/64 dev eth0 proto kernel metric 256 pref medium
2001:db8:5::/64 dev eth0 proto kernel metric 256 expires 86398sec pref medium
fe80::/64 dev eth0 proto kernel metric 256 pref medium
default via fe80::ff:fe00:fe dev eth0 proto ra metric 1024 expires 1798sec hoplimit 64 pref medium
```

- **`2001:db8:5::ff:fe00:b/64`**: the advertised prefix and an interface identifier made from `b`'s MAC address, as its link-local address was. **`dynamic`**, with lifetimes, `valid_lft 86399sec preferred_lft 14399sec`, counting down from the advertisement's. **`proto kernel_ra`**: the kernel made it from a router advertisement. `mngtmpaddr` is for temporary addresses, which *SLAAC and router advertisements* covers.
- **`2001:db8:5::/64 dev eth0`**: the prefix is on the link, `expires` with it.
- **`default via fe80::ff:fe00:fe dev eth0 proto ra`**: `r` is a router, reached by its link-local address, for `expires 1798sec`, the router lifetime. **`hoplimit 64`** is the advertisement's hop limit.

`rdisc6` asks, and prints what comes back. **`-1`** stops at the first advertisement:

```console runnable
$ sudo ip netns exec b rdisc6 -1 eth0
Soliciting ff02::2 (ff02::2) on eth0...

Hop limit                 :           64 (      0x40)
Stateful address conf.    :           No
Stateful other conf.      :           No
Mobile home agent         :           No
Router preference         :       medium
Neighbor discovery proxy  :           No
Router lifetime           :         1800 (0x00000708) seconds
Reachable time            :  unspecified (0x00000000)
Retransmit time           :  unspecified (0x00000000)
 Source link-layer address: 02:00:00:00:00:FE
 Prefix                   : 2001:db8:5::/64
  On-link                 :          Yes
  Autonomous address conf.:          Yes
  Valid time              :        86400 (0x00015180) seconds
  Pref. time              :        14400 (0x00003840) seconds
 from fe80::ff:fe00:fe
```

Each field of the program's advertisement: `Hop limit 64`, `Router lifetime 1800`, the `Source link-layer address`, and the prefix with `On-link: Yes`, `Autonomous address conf.: Yes`, its valid and preferred times. **`from fe80::ff:fe00:fe`**: the router's link-local address, the one in `b`'s default route. `Stateful address conf.: No` and `Stateful other conf.: No` are the flags that send hosts to DHCPv6, which the program left off.

## Cleaning up

Stop the program in `r`, then delete the namespaces:

```console runnable
$ sudo ip netns pids r | xargs -r sudo kill; sudo ip -all netns delete
```

## Mistakes

- **Pinging an address to see whether it is free.** A host that drops pings still answers ARP. Ask with `arping -D`, and read its exit status.
- **`ip neigh add` on an address the table has.** It fails with `File exists`, even for a FAILED or STALE entry. `ip neigh replace` sets it either way.
- **Expecting `ip neigh flush` to clear permanent entries.** It keeps them. Delete them with `ip neigh del`, or flush with `nud permanent`.
- **A permanent entry for a MAC address that changes.** The host never asks again, so after a card or a virtual machine is replaced, the neighbour is unreachable until someone removes the entry.
- **Moving an address without a gratuitous ARP.** The neighbours keep sending to the old MAC address until their entries go STALE and the check fails, half a minute or more. Send `arping -U` from the host that has the address now.
- **Giving a host a static IPv4 address without checking.** The kernel does not check, so both hosts answer for it and their neighbours flip between them. IPv6 catches it, and the address shows `dadfailed`.
- **Shortening `base_reachable_time_ms` to watch an entry go STALE.** Below `delay_probe`'s five seconds, a ping leaves the entry in DELAY, its probe makes it REACHABLE again, and STALE never comes. The defaults show every state.

## Check yourself

```quiz
id: nq-why
question: "a, at 10.0.0.1/24, pings 10.0.0.2 on its own network for the first time. What does it need before it can send the echo request?"
options:
  - text: "10.0.0.2's MAC address, which it asks everyone for with a broadcast ARP request"
    correct: true
  - "10.0.0.2's MAC address, which the router sends it"
  - "Nothing: IP packets go onto the cable as they are"
  - "A route to 10.0.0.2 from DHCP"
explain: "The echo request travels in an Ethernet frame, addressed to a MAC address. A host on the same network is reached directly, so a asks who has 10.0.0.2."
```

```quiz
id: nq-stale
question: "What does STALE mean for an entry in the neighbour table?"
options:
  - text: "The MAC address has not been confirmed lately, and will be checked the next time it is used"
    correct: true
  - "The MAC address is wrong, and the entry is about to be deleted"
  - "The neighbour did not answer"
  - "The entry was added by hand"
explain: "STALE entries are still used. The first packet sent with one moves it to DELAY, and if nothing confirms it in five seconds, the kernel asks the neighbour directly."
```

```quiz
id: nq-flush
question: "Which entries does `ip neigh flush dev eth0` leave in the table?"
options:
  - text: "The permanent ones"
    correct: true
  - "None"
  - "The REACHABLE ones"
  - "The IPv6 ones"
explain: "Flush removes what the kernel learnt. Permanent entries go with `ip neigh del`, or `ip neigh flush ... nud permanent`."
```

```quiz
id: nq-dad-exit
question: "`arping -D -c 2 -I eth0 10.0.0.50` exits with status 1. What does that mean?"
options:
  - text: "Someone answered: 10.0.0.50 is taken"
    correct: true
  - "Nobody has 10.0.0.50"
  - "eth0 has no IPv4 address"
  - "arping may not send broadcasts"
explain: "With `-D`, arping asks from 0.0.0.0 and exits with 0 when nobody replied, 1 when someone did."
```

```quiz
id: nq-garp
question: "A standby server takes over a service address. Why does it send a gratuitous ARP?"
options:
  - text: "So that neighbours whose entries hold the old server's MAC address update them now"
    correct: true
  - "To check that the address is free"
  - "To ask the router for a route"
  - "To make the old server give the address up"
explain: "Without it, neighbours keep sending to the old MAC address until their entries go STALE and the check fails."
```

```quiz
id: nq-ns-group
question: "A host has no entry for 2001:db8:1::b. Where does it send its Neighbor Solicitation?"
options:
  - text: "To the solicited-node group ff02::1:ff00:b"
    correct: true
  - "To ff:ff:ff:ff:ff:ff, as ARP does"
  - "To ff02::2, the routers"
  - "To 2001:db8:1::b's MAC address"
explain: "The group is made from the address's last 24 bits, so only hosts whose addresses end that way take the message in. A unicast solicitation is for checking an entry the host has."
```

```quiz
id: nq-dadfailed
question: "`ip addr` shows `inet6 2001:db8:1::a/64 scope global dadfailed tentative`. What happened?"
options:
  - text: "Another host on the link answered for 2001:db8:1::a, so this host will not use it"
    correct: true
  - "The check is still running, and the address will be ready in a second"
  - "The router refused the address"
  - "The prefix is not a /64"
explain: "Duplicate address detection failed. The address stays tentative, and nothing can be sent from it, until it is removed."
```

```command
id: nq-arp-cmd
question: "With the old `arp` command, show the ARP table with addresses, not names."
accept:
  - "arp -n"
  - "arp -an"
  - "arp -a -n"
pattern: '^(sudo )?arp (-n|-an|-na|-a -n|-n -a)$'
explain: "`arp -n` prints the table in columns. With `-a` it uses the BSD layout, one line per entry."
```

## Practice

```task
id: nd-static
title: A gateway that never changes
goal: |
  The namespace `host`, at `10.0.0.1/24`, reaches its gateway, the namespace `gw`, at `10.0.0.254`. Find the gateway's MAC address from `host`, and give `host` a permanent neighbour entry for `10.0.0.254` with it, so that `host` never asks for it again.
setup: |
  for n in sw a b c r host gw lan pc h1 h2 old new client; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add host; sudo ip netns add gw
  sudo ip -n host link add eth0 type veth peer eth0 netns gw address 02:00:00:00:00:fe
  sudo ip -n host addr add 10.0.0.1/24 dev eth0; sudo ip -n gw addr add 10.0.0.254/24 dev eth0
  for n in host gw; do sudo ip -n $n link set lo up; sudo ip -n $n link set eth0 up; done
hints:
  - '`sudo ip netns exec host arping -c 1 -I eth0 10.0.0.254` asks for it and prints the MAC address in the reply.'
  - '`ip neigh replace ADDRESS lladdr MAC dev eth0 nud permanent` sets a permanent entry, whether there is one already or not.'
  - '`sudo ip -n host neigh replace 10.0.0.254 lladdr 02:00:00:00:00:fe dev eth0 nud permanent`.'
checks:
  - name: host has a permanent entry for 10.0.0.254, with gw's MAC address
    run: |
      sudo ip -n host neigh show 10.0.0.254 dev eth0 | awk '{print $3, $NF}' | grep . || echo "no entry for 10.0.0.254"
    expect: 02:00:00:00:00:fe PERMANENT
  - name: host reaches the gateway
    run: |
      sudo ip netns exec host ping -c 1 -w 5 10.0.0.254 > /dev/null 2>&1 && echo "10.0.0.254 answers" || echo "10.0.0.254 does not answer"
    expect: 10.0.0.254 answers
solution: |
  sudo ip netns exec host arping -c 1 -I eth0 10.0.0.254; sudo ip -n host neigh replace 10.0.0.254 lladdr 02:00:00:00:00:fe dev eth0 nud permanent
```

```task
id: nd-free
title: The one free address
goal: |
  The namespace `pc` is new on the network `10.0.0.0/24`, whose router is `10.0.0.1`. The hosts here take their addresses from `10.0.0.2` to `10.0.0.9`, and all of those but one are taken. Without giving `pc` an address first, find the free one, and give it to `pc`'s `eth0` with its `/24`, so that `pc` reaches the router.
setup: |
  for n in sw a b c r host gw lan pc h1 h2 old new client; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in lan pc gw h1 h2; do sudo ip netns add $n; done
  sudo ip -n lan link add br0 type bridge; sudo ip -n lan link set br0 up
  for n in pc gw h1 h2; do sudo ip -n lan link add to-$n type veth peer eth0 netns $n; sudo ip -n lan link set to-$n master br0; sudo ip -n lan link set to-$n up; sudo ip -n $n link set lo up; sudo ip -n $n link set eth0 up; done
  sudo ip -n gw addr add 10.0.0.1/24 dev eth0
  for i in 2 3 4 5; do sudo ip -n h1 addr add 10.0.0.$i/24 dev eth0; done
  for i in 7 8 9; do sudo ip -n h2 addr add 10.0.0.$i/24 dev eth0; done
hints:
  - '`arping -D` asks whether anyone has an address, from `0.0.0.0`, so `pc` needs no address of its own. It exits with 0 when nobody answers.'
  - 'Try each address in turn: `for i in 2 3 4 5 6 7 8 9; do sudo ip netns exec pc arping -D -q -c 1 -I eth0 10.0.0.$i && echo 10.0.0.$i is free; done`. `-q` keeps it quiet.'
  - 'Then give `pc` the free one, `sudo ip -n pc addr add 10.0.0.6/24 dev eth0`.'
checks:
  - name: pc's eth0 has one IPv4 address, the free one, with its /24
    run: |
      sudo ip -n pc -4 -o addr show dev eth0 | awk '{print $4}' | paste -sd ' ' | grep . || echo "no IPv4 address on eth0"
    expect: 10.0.0.6/24
  - name: pc reaches the router
    run: |
      sudo ip netns exec pc ping -c 1 -w 5 10.0.0.1 > /dev/null 2>&1 && echo "10.0.0.1 answers" || echo "10.0.0.1 does not answer"
    expect: 10.0.0.1 answers
solution: |
  for i in 2 3 4 5 6 7 8 9; do sudo ip netns exec pc arping -D -q -c 1 -I eth0 10.0.0.$i && echo 10.0.0.$i is free; done; sudo ip -n pc addr add 10.0.0.6/24 dev eth0
```

```task
id: nd-move
title: Move the service address
goal: |
  The service address `10.0.0.100/24` is on the namespace `old`, and `client` has been using it. Move it to `new`: take it off `old`'s `eth0` and put it on `new`'s. Then tell the network, from `new`, so that `client`'s neighbour entry for `10.0.0.100` has `new`'s MAC address at once, without waiting for it to age and without touching `client`.
setup: |
  for n in sw a b c r host gw lan pc h1 h2 old new client; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in sw old new client; do sudo ip netns add $n; done
  sudo ip -n sw link add br0 type bridge; sudo ip -n sw link set br0 up
  sudo ip -n sw link add to-old type veth peer eth0 netns old address 02:00:00:00:0a:01
  sudo ip -n sw link add to-new type veth peer eth0 netns new address 02:00:00:00:0a:02
  sudo ip -n sw link add to-client type veth peer eth0 netns client
  for p in to-old to-new to-client; do sudo ip -n sw link set $p master br0; sudo ip -n sw link set $p up; done
  for n in old new client; do sudo ip -n $n link set lo up; sudo ip -n $n link set eth0 up; done
  sudo ip -n old addr add 10.0.0.10/24 dev eth0; sudo ip -n old addr add 10.0.0.100/24 dev eth0
  sudo ip -n new addr add 10.0.0.11/24 dev eth0; sudo ip -n client addr add 10.0.0.1/24 dev eth0
  sudo ip netns exec client ping -c 1 -w 5 10.0.0.100 > /dev/null 2>&1
hints:
  - '`sudo ip -n old addr del 10.0.0.100/24 dev eth0`, then `sudo ip -n new addr add 10.0.0.100/24 dev eth0`.'
  - 'Adding an address tells nobody. A gratuitous ARP announces it to everyone on the cable: `arping -U`, sent by the host that has the address now.'
  - '`sudo ip netns exec new arping -U -c 1 -I eth0 10.0.0.100`.'
checks:
  - name: 10.0.0.100/24 is on new's eth0, and off old's
    run: |
      sudo ip -n old -4 -o addr show dev eth0 | grep -q ' 10\.0\.0\.100/' && { echo "old still has 10.0.0.100"; exit 0; }
      sudo ip -n new -4 -o addr show dev eth0 | awk '{print $4}' | grep -x 10.0.0.100/24 || echo "new has no 10.0.0.100/24 on eth0"
    expect: 10.0.0.100/24
  - name: client's entry for 10.0.0.100 has new's MAC address
    run: |
      sudo ip -n client neigh show 10.0.0.100 dev eth0 | awk '{print $3}' | grep . || echo "client has no MAC address for 10.0.0.100"
    expect: 02:00:00:00:0a:02
  - name: client reaches 10.0.0.100
    run: |
      sudo ip netns exec client ping -c 1 -w 5 10.0.0.100 > /dev/null 2>&1 && echo "10.0.0.100 answers" || echo "10.0.0.100 does not answer"
    expect: 10.0.0.100 answers
solution: |
  sudo ip -n old addr del 10.0.0.100/24 dev eth0; sudo ip -n new addr add 10.0.0.100/24 dev eth0; sudo ip netns exec new arping -U -c 1 -I eth0 10.0.0.100
```
