---
id: ipv6-addresses
title: "IPv6 addresses"
summary: "IPv6 addresses are 128 bits, written in hex with rules for leaving zeros out. Learn to write them both ways, why subnets are /64, the kinds of address and their prefixes, the link-local address every interface makes for itself and how it comes from the MAC address, the zone that says which cable it is on, and the multicast groups that do broadcast's job."
minutes: 50
objectives:
  - Write an IPv6 address in full and in its shortest form, by the rules of RFC 5952
  - Say why IPv6 subnets are /64, and how many a /48 holds
  - Tell global, unique local, link-local, multicast, loopback and documentation addresses apart by their prefixes
  - Work out an EUI-64 link-local address from a MAC address, and say why hosts may not use one
  - Reach a link-local address with its zone
  - Give an interface global and unique local addresses, and find the multicast groups it joins for them
sources:
  - title: "RFC 4291: IP Version 6 Addressing Architecture"
    url: https://www.rfc-editor.org/rfc/rfc4291
  - title: "RFC 5952: A Recommendation for IPv6 Address Text Representation"
    url: https://www.rfc-editor.org/rfc/rfc5952
  - title: "RFC 4193: Unique Local IPv6 Unicast Addresses"
    url: https://www.rfc-editor.org/rfc/rfc4193
  - title: "RFC 3849: IPv6 Address Prefix Reserved for Documentation"
    url: https://www.rfc-editor.org/rfc/rfc3849
  - title: "RFC 7217: A Method for Generating Semantically Opaque Interface Identifiers"
    url: https://www.rfc-editor.org/rfc/rfc7217
  - title: "RFC 8981: Temporary Address Extensions for Stateless Address Autoconfiguration in IPv6"
    url: https://www.rfc-editor.org/rfc/rfc8981
  - title: "LPI 109.1: Fundamentals of internet protocols"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#109.1_Fundamentals_of_internet_protocols
  - title: "ip-address(8)"
    url: https://man7.org/linux/man-pages/man8/ip-address.8.html
  - title: "Linux kernel: IP sysctl"
    url: https://docs.kernel.org/networking/ip-sysctl.html
  - title: "Python: ipaddress"
    url: https://docs.python.org/3/library/ipaddress.html
resources:
  - title: "IANA IPv6 Special-Purpose Address Registry"
    url: https://www.iana.org/assignments/iana-ipv6-special-registry/iana-ipv6-special-registry.xhtml
    kind: reference
    note: "Every IPv6 range set aside for a purpose, with its RFC, as the IPv4 registry is for *Special addresses*."
---

## 128 bits, in hex

An IPv6 address is 128 bits, four times IPv4's 32. Written in decimal bytes it would take sixteen numbers, so it is written as eight **groups** of 16 bits each, in hexadecimal, separated by colons: `2001:0db8:0000:0000:0001:0000:0000:0001`. That is long, and RFC 5952 sets out how to shorten it, and how to write it the same way every time:

1. Leave out the leading zeros of each group: `0db8` is `db8`, `0000` is `0`, `0001` is `1`.
2. Replace one run of two or more groups of zeros with `::`. Use it for the longest run, and for the first if two runs are equally long.
3. Write the hex letters in lower case.

Python's `ipaddress` prints both forms, **`exploded`**, in full, and **`compressed`**, the shortest:

```console runnable
$ mkdir -p ~/lab/addressing/ipv6; cd ~/lab/addressing/ipv6

$ python3 -c 'import ipaddress as i, sys; [print(i.ip_address(a).exploded, i.ip_address(a).compressed) for a in sys.argv[1:]]' 2001:db8:0:0:1:0:0:1 2001:0DB8:0000:0001:0000:0000:0000:0001 2001:db8:0:0:0:0:0:0 0:0:0:0:0:0:0:1 2001:db8:1:0:1:2:3:4
2001:0db8:0000:0000:0001:0000:0000:0001 2001:db8::1:0:0:1
2001:0db8:0000:0001:0000:0000:0000:0001 2001:db8:0:1::1
2001:0db8:0000:0000:0000:0000:0000:0000 2001:db8::
0000:0000:0000:0000:0000:0000:0000:0001 ::1
2001:0db8:0001:0000:0001:0002:0003:0004 2001:db8:1:0:1:2:3:4
```

The first has two runs of two zero groups, and the first run becomes `::`: **`2001:db8::1:0:0:1`**. The second's longest run is the last three groups, so **`2001:db8:0:1::1`**, the upper-case input in lower case. A run at the end leaves `::` at the end, `2001:db8::`, and the loopback address, seven zero groups and a 1, is **`::1`**. The last has a single zero group, and a single group stays `0`. `::` may appear once only, since with two a reader could not tell how many zeros each one stands for:

```console runnable
$ python3 -c 'import ipaddress as i; print(i.ip_address("2001:db8::1::2"))'
Traceback (most recent call last):
  File "<string>", line 1, in <module>
    import ipaddress as i; print(i.ip_address("2001:db8::1::2"))
                                 ~~~~~~~~~~~~^^^^^^^^^^^^^^^^^^
  File "/usr/lib/python3.14/ipaddress.py", line 54, in ip_address
    raise ValueError(f'{address!r} does not appear to be an IPv4 or IPv6 address')
ValueError: '2001:db8::1::2' does not appear to be an IPv4 or IPv6 address
```

**`does not appear to be an IPv4 or IPv6 address`**. Programs accept any valid form, upper case and leading zeros too; the rules matter when you compare addresses as text, in a log or a script, where `2001:DB8::1` and `2001:db8::1` are the same address and not the same string.

## The prefix, and /64

A prefix works as in IPv4: `2001:db8:1::/64` is the addresses whose first 64 bits are those of `2001:db8:1::`. IPv6 has no netmask in dotted form, only the prefix length, and ipcalc prints it so. Its binary column is 128 characters wide, so `awk` keeps the first two:

```console runnable
$ ipcalc -b 2001:db8:1::1/64 | awk 'NF {print $1, $2}'
Address: 2001:db8:1::1
Netmask: 64
Prefix: 2001:db8:1::/64
```

**`Prefix: 2001:db8:1::/64`**, the network. The last 64 bits are the **interface ID**, the host part. Nearly every IPv6 subnet is a **/64**: a host that sets up its own address from a router's advertisement, as *ARP and neighbor discovery* does, makes a 64-bit interface ID, and the standards expect the prefix to leave it 64 bits. A /64 holds 2⁶⁴ addresses, so no network ever runs out, and IPv6 does not count hosts the way IPv4 subnetting does; it counts subnets. A site is given a /48 or a /56, and splits it into /64s:

```console runnable
$ python3 -c 'import ipaddress as i; n = i.ip_network("2001:db8:aa::/48"); s = list(n.subnets(new_prefix=64)); print(len(s), s[0], s[-1])'
65536 2001:db8:aa::/64 2001:db8:aa:ffff::/64
```

65,536 subnets, 2¹⁶, numbered by the fourth group, from **`2001:db8:aa::/64`** to **`2001:db8:aa:ffff::/64`**. IPv6 has no broadcast address, so the first and last addresses of a subnet are ordinary; multicast does what broadcast did.

## Kinds of address

| Prefix | Kind | What it is for |
|---|---|---|
| `::/128` | Unspecified | No address yet, as a source; every address, to listen on, like IPv4's `0.0.0.0` |
| `::1/128` | Loopback | The host itself; one address, not a block as in IPv4 |
| `::ffff:0:0/96` | IPv4-mapped | An IPv4 address seen by an IPv6 socket, as *Dual stack* shows |
| `2000::/3` | Global unicast | The internet: every address from `2000::` to `3fff:...` |
| `2001:db8::/32` | Documentation | Examples, as `192.0.2.0/24` is for IPv4, RFC 3849 |
| `fc00::/7` | Unique local | Inside a site, like IPv4's private ranges, RFC 4193; in use, `fd00::/8` |
| `fe80::/10` | Link-local | One cable; every IPv6 interface has one |
| `ff00::/8` | Multicast | Groups: `ff02::1` every node, `ff02::2` every router |

A **unique local address**, ULA, is `fd` followed by a 40-bit global ID that the site picks at random, then a 16-bit subnet ID: `fd12:3456:789a:1::/64` is subnet 1 of the site `fd12:3456:789a::/48`. Picking at random, rather than everyone using `fd00::`, means two sites that later join their networks are unlikely to clash, the trouble two `192.168.1.0/24` networks have. Python's view of the kinds:

```console runnable
$ python3 -c 'import ipaddress as i, sys; [print(f"{a:20} global={i.ip_address(a).is_global!s:5} private={i.ip_address(a).is_private!s:5} link_local={i.ip_address(a).is_link_local}") for a in sys.argv[1:]]' 2606:4700::1111 2001:db8::1 fd12:3456:789a::1 fe80::1 ::1
2606:4700::1111      global=True  private=False link_local=False
2001:db8::1          global=False private=True  link_local=False
fd12:3456:789a::1    global=False private=True  link_local=False
fe80::1              global=False private=True  link_local=True
::1                  global=False private=True  link_local=False
```

`2606:4700::1111`, a public DNS server's, is **`global=True`**; documentation, unique local, link-local and loopback are not.

## Link-local, on every interface

An IPv6 interface gives itself a link-local address as soon as it comes up. Build two namespaces with known MAC addresses:

```console runnable
$ sudo ip netns add a; sudo ip netns add b

$ sudo ip -n a link add eth0 address 52:54:00:12:34:56 type veth peer eth0 netns b address 02:5e:00:aa:bb:cc

$ for n in a b; do sudo ip -n $n link set lo up; sudo ip -n $n link set eth0 up; done

$ sudo ip -n a -6 addr show dev eth0
11: eth0@if11: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000 link-netns b
    inet6 fe80::5054:ff:fe12:3456/64 scope link tentative proto kernel_ll
       valid_lft forever preferred_lft forever
```

`-6` shows IPv6 only. **`inet6 fe80::5054:ff:fe12:3456/64 scope link`**, and **`tentative`**: before using an address, the host asks the cable whether anyone else has it, **duplicate address detection**, DAD, which takes about a second. `ip addr show tentative` lists the addresses still being checked, so a loop waits until neither host has any:

```console runnable
$ while sudo ip -n a -6 addr show tentative | grep -q . || sudo ip -n b -6 addr show tentative | grep -q .; do sleep 0.1; done

$ sudo ip -n a -6 addr show dev eth0
11: eth0@if11: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000 link-netns b
    inet6 fe80::5054:ff:fe12:3456/64 scope link proto kernel_ll
       valid_lft forever preferred_lft forever
```

`tentative` is gone. The interface ID, `5054:ff:fe12:3456`, was made from the MAC address `52:54:00:12:34:56` by the **modified EUI-64** method:

1. Split the 48-bit MAC in half, `52:54:00` and `12:34:56`, and put `ff:fe` between: `52:54:00:ff:fe:12:34:56`, 64 bits.
2. Flip the seventh bit of the first byte, the universal/local bit: `0x52` is `0101 0010`, and with that bit flipped, `0101 0000`, `0x50`.
3. Write it as four groups: `5054:00ff:fe12:3456`, or `5054:ff:fe12:3456` without the leading zeros.

`b`'s MAC, `02:5e:00:aa:bb:cc`, gives `0x02` flipped to `0x00`, and `fe80::5e:ff:feaa:bbcc`. Every interface has its own `fe80::/64`, so a link-local address alone does not say which cable it is on. Give `a` a second interface, a **dummy**, which leads nowhere:

```console runnable
$ sudo ip -n a link add eth1 type dummy; sudo ip -n a link set eth1 up

$ sudo ip -n a -6 route
fe80::/64 dev eth0 proto kernel metric 256 pref medium
fe80::/64 dev eth1 proto kernel metric 256 pref medium

$ sudo ip netns exec a ping -c 1 -W 1 fe80::5e:ff:feaa:bbcc%eth1
PING fe80::5e:ff:feaa:bbcc%eth1 (fe80::5e:ff:feaa:bbcc%eth1) 56 data bytes

--- fe80::5e:ff:feaa:bbcc%eth1 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms

$ sudo ip netns exec a ping -c 1 -W 1 fe80::5e:ff:feaa:bbcc%eth0
PING fe80::5e:ff:feaa:bbcc%eth0 (fe80::5e:ff:feaa:bbcc%eth0) 56 data bytes
64 bytes from fe80::5e:ff:feaa:bbcc%eth0: icmp_seq=1 ttl=64 time=0.098 ms

--- fe80::5e:ff:feaa:bbcc%eth0 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.098/0.098/0.098/0.000 ms
```

`fe80::/64 dev eth0` and `fe80::/64 dev eth1`, one route per interface, the same network on both. The **zone**, after `%`, names the interface the address is on. `%eth1` sends the ping out of the dummy, where there is no `b`, and gets no answer; `%eth0` reaches it. With a single interface, the kernel takes the only `fe80::/64` there is and a bare address works, by luck. Every link-local address in a command, a URL or a configuration file needs its zone, unless the program is told the interface some other way, as `ping -I eth0` does.

An EUI-64 address carries the MAC address, so the same laptop has the same interface ID on every network it joins, and can be followed by it. Two settings stop that. **`addr_gen_mode`** chooses how the interface ID is made: 0 is EUI-64, 2 and 3 the **stable privacy** method of RFC 7217, an ID that looks random and stays the same on each network, 3 with a secret the kernel makes up. **`use_tempaddr`** adds **temporary addresses** for the addresses a router advertises, RFC 8981: random, and replaced every day, used for outgoing connections. They are per interface, in each namespace:

```console runnable
$ sudo ip netns exec a sysctl net.ipv6.conf.eth0.addr_gen_mode net.ipv6.conf.eth0.use_tempaddr
net.ipv6.conf.eth0.addr_gen_mode = 0
net.ipv6.conf.eth0.use_tempaddr = 0

$ sudo ip netns exec b sysctl -w net.ipv6.conf.eth0.addr_gen_mode=3
net.ipv6.conf.eth0.addr_gen_mode = 3

$ sudo ip -n b link set eth0 down; sudo ip -n b link set eth0 up

$ until sudo ip -n b -6 addr show dev eth0 scope link -tentative | grep -q inet6; do sleep 0.1; done

$ sudo ip -n b -6 addr show dev eth0
11: eth0@if11: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000 link-netns a
    inet6 fe80::722b:418f:3471:99ad/64 scope link stable-privacy proto kernel_ll
       valid_lft forever preferred_lft forever
```

The kernel makes the new address a moment after the link comes up, so waiting for no `tentative` address could end before there is one; **`-tentative`**, with the minus, lists the addresses that are not tentative, and `until` waits for a link-local one. Both settings are 0 in `a`, the kernel's defaults; desktop systems often change them, through NetworkManager or a file in `/etc/sysctl.d`. Taking `b`'s link down and up made a new link-local address, with an interface ID nothing like the MAC, marked **`stable-privacy`**. The address will differ from the one above when you run it, since the kernel made up the secret. Temporary addresses come in *ARP and neighbor discovery*, with a router to advertise a prefix.

## Global and unique local addresses

Addresses beyond the link are added as in IPv4:

```console runnable
$ sudo ip -n a addr add 2001:db8:1::a/64 dev eth0; sudo ip -n b addr add 2001:db8:1::b/64 dev eth0

$ sudo ip -n a addr add fd12:3456:789a:1::a/64 dev eth0

$ while sudo ip -n a -6 addr show tentative | grep -q . || sudo ip -n b -6 addr show tentative | grep -q .; do sleep 0.1; done

$ sudo ip -n a -6 addr show dev eth0
11: eth0@if11: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000 link-netns b
    inet6 fd12:3456:789a:1::a/64 scope global
       valid_lft forever preferred_lft forever
    inet6 2001:db8:1::a/64 scope global
       valid_lft forever preferred_lft forever
    inet6 fe80::5054:ff:fe12:3456/64 scope link proto kernel_ll
       valid_lft forever preferred_lft forever

$ sudo ip -n a -6 route
2001:db8:1::/64 dev eth0 proto kernel metric 256 pref medium
fd12:3456:789a:1::/64 dev eth0 proto kernel metric 256 pref medium
fe80::/64 dev eth0 proto kernel metric 256 pref medium
fe80::/64 dev eth1 proto kernel metric 256 pref medium

$ sudo ip netns exec a ping -c 1 2001:db8:1::b
PING 2001:db8:1::b (2001:db8:1::b) 56 data bytes
64 bytes from 2001:db8:1::b: icmp_seq=1 ttl=64 time=0.034 ms

--- 2001:db8:1::b ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.034/0.034/0.034/0.000 ms
```

**`scope global`** for both the documentation address and the unique local one: scope says how far an address reaches, and a ULA is not limited by its scope but by routers that do not carry it. Three IPv6 addresses on one interface are normal: a link-local one always, and as many others as there are prefixes. Each brought a connected route, `2001:db8:1::/64` and `fd12:3456:789a:1::/64`, beside `fe80::/64`. The **`metric 256`** is the kernel's default preference for IPv6 routes, and **`pref medium`** the preference a router can advertise, which *ARP and neighbor discovery* shows.

## Multicast instead of broadcast

IPv4 finds a neighbour by broadcasting an ARP request that every host on the cable must read. IPv6 asks a multicast group that only the host with that address, or one of a few others, is likely to be in: the **solicited-node** group, `ff02::1:ff` followed by the last 24 bits of the address. An interface joins one for each of its addresses:

```console runnable
$ sudo ip -n a maddr show dev eth0
11:	eth0
	link  33:33:00:00:00:01
	link  01:00:5e:00:00:01
	link  33:33:ff:12:34:56
	link  33:33:ff:00:00:0a
	inet  224.0.0.1
	inet6 ff02::1:ff00:a users 2
	inet6 ff02::1:ff12:3456
	inet6 ff02::1
	inet6 ff01::1
```

**`ff02::1:ff12:3456`** for the link-local address, whose last 24 bits are `12:3456`, and **`ff02::1:ff00:a`** for both `2001:db8:1::a` and `fd12:3456:789a:1::a`, which end the same way: **`users 2`** counts the addresses that need the group. **`ff02::1`** is every node on the link, and **`ff01::1`** every node on this interface alone. Each group maps to an Ethernet multicast address, `33:33` followed by the group's last 32 bits, as `33:33:ff:12:34:56`: the network card takes frames for the groups it was told and drops the rest, so a host is not disturbed by neighbour discovery meant for others. The `inet` and `01:00:5e` lines are IPv4's `224.0.0.1`.

Ping `ff02::1`, with its zone, and every node on the cable answers, the IPv6 way to see who is there:

```console runnable
$ sudo ip netns exec a ping -c 2 -W 1 ff02::1%eth0
PING ff02::1%eth0 (ff02::1%eth0) 56 data bytes
64 bytes from fe80::5054:ff:fe12:3456%eth0: icmp_seq=1 ttl=64 time=0.027 ms
64 bytes from fe80::722b:418f:3471:99ad%eth0: icmp_seq=1 ttl=64 time=0.054 ms
64 bytes from fe80::5054:ff:fe12:3456%eth0: icmp_seq=2 ttl=64 time=0.044 ms

--- ff02::1%eth0 ping statistics ---
2 packets transmitted, 2 received, +1 duplicates, 0% packet loss, time 1005ms
rtt min/avg/max/mdev = 0.027/0.041/0.054/0.011 ms
```

Two answers to each ping, from `a` itself and from `b`, each from its link-local address; ping counts the second as **`+1 duplicates`**. Linux answers multicast pings in IPv6, unlike broadcast ones in IPv4: `net.ipv6.icmp.echo_ignore_multicast` is 0.

## Cleaning up

```console runnable
$ sudo ip -all netns delete
```

## Mistakes

- **Writing `::` twice.** It may stand for one run of zeros only.
- **Comparing addresses as text.** `2001:DB8:0::1` and `2001:db8::1` are the same address. Write them in RFC 5952 form, or compare them with a tool that parses them.
- **Using a link-local address without its zone.** Every interface has `fe80::/64`. Write `fe80::1%eth0`.
- **Giving a LAN a prefix longer than /64.** Hosts that set up their own addresses need a /64.
- **Taking a ULA from `fd00::/64`.** Pick the 40-bit global ID at random, or two sites will clash.
- **Expecting a broadcast address.** IPv6 has none; `ff02::1` reaches every node on the link.
- **Using an address before DAD has finished.** A `tentative` address cannot be a source yet. Wait for the flag to go.

## Check yourself

```quiz
id: v6-compress
question: "What is 2001:0db8:0000:0000:0000:ff00:0042:8329 in its shortest form?"
options:
  - text: "2001:db8::ff00:42:8329"
    correct: true
  - "2001:db8:0::ff00:42:8329"
  - "2001:db8::ff:42:8329"
  - "2001:db8:::ff00:42:8329"
explain: "Leading zeros go, so 0042 is 42; the three zero groups become ::. ff00 keeps its zeros: they are not leading."
```

```quiz
id: v6-tie
question: "Which is the RFC 5952 form of 2001:db8:0:0:1:0:0:1?"
options:
  - text: "2001:db8::1:0:0:1"
    correct: true
  - "2001:db8:0:0:1::1"
  - "2001:db8::1::1"
  - "2001:DB8::1:0:0:1"
explain: "Two runs are equally long, and the first one becomes ::. Two :: would be ambiguous, and the letters are lower case."
```

```quiz
id: v6-which-ula
question: "Which of these is a unique local address?"
options:
  - text: "fd12:3456:789a:1::1"
    correct: true
  - "fe80::1"
  - "2001:db8::1"
  - "ff02::1"
explain: "Unique local addresses are fc00::/7, and fd00::/8 in use. fe80:: is link-local, 2001:db8:: documentation and ff02:: multicast."
```

```quiz
id: v6-zone
question: "Why does `ping fe80::5e:ff:feaa:bbcc%eth0` need `%eth0`?"
options:
  - text: "Every interface has fe80::/64, so the address alone does not say which link it is on"
    correct: true
  - "Link-local addresses are always on eth0"
  - "The zone is the address's prefix length"
  - "Without it, ping uses IPv4"
explain: "The zone names the interface. A host with two interfaces has two fe80::/64 routes."
```

```quiz
id: v6-eui
question: "What interface ID does modified EUI-64 make from the MAC address 52:54:00:12:34:56?"
options:
  - text: "5054:ff:fe12:3456"
    correct: true
  - "5254:ff:fe12:3456"
  - "5254:12:3456:fffe"
  - "5054:12:fffe:3456"
explain: "ff:fe goes in the middle, and the seventh bit of the first byte is flipped, so 0x52 becomes 0x50."
```

```quiz
id: v6-solicited
question: "Which solicited-node group does an interface with 2001:db8::1:2:3:4 join?"
options:
  - text: "ff02::1:ff03:4"
    correct: true
  - "ff02::1:ff02:3"
  - "ff02::1"
  - "ff02::2"
explain: "ff02::1:ff, then the address's last 24 bits: the last two groups are 0003:0004, and their last 24 bits are 03:0004."
```

```quiz
id: v6-64
question: "Why is a LAN's IPv6 prefix nearly always /64?"
options:
  - text: "Hosts that set up their own addresses make a 64-bit interface ID"
    correct: true
  - "A /64 is the smallest prefix a router can carry"
  - "IPv6 has no other prefix lengths"
  - "It leaves room for a broadcast address"
explain: "SLAAC and EUI-64 make 64-bit interface IDs, so the prefix must leave 64 bits for them."
```

```command
id: v6-addr-cmd
question: "Show only the IPv6 addresses of the interface `eth0`."
accept:
  - "ip -6 addr show dev eth0"
  - "ip -6 address show eth0"
  - "ip -6 a s dev eth0"
pattern: '^(sudo )?ip -6 (addr|address|a)( (show|list|s|ls))?( dev)? eth0$'
explain: "`-6` limits `ip` to IPv6. `ip -4` does the same for IPv4."
```

## Practice

```task
id: v6-forms
title: Both ways
goal: |
  In `~/lab/addressing/ipv6`, write `expand.txt` with the full form of `2001:db8:a::12:0:1`, eight groups of four hex digits, and `compress.txt` with the RFC 5952 form of `2001:0DB8:0000:0000:00A0:0000:0000:0001`. Each file holds the address alone, on one line.
setup: |
  mkdir -p /home/learner/lab/addressing/ipv6; rm -f /home/learner/lab/addressing/ipv6/expand.txt /home/learner/lab/addressing/ipv6/compress.txt
hints:
  - 'In `2001:db8:a::12:0:1`, six groups are written, so `::` stands for two.'
  - 'In the second address, two runs of two zero groups are equally long: only the first becomes `::`.'
  - '`python3 -c ''import ipaddress; print(ipaddress.ip_address("ADDRESS").exploded)''`, and `.compressed`.'
checks:
  - name: expand.txt has the full form
    run: |
      cat /home/learner/lab/addressing/ipv6/expand.txt 2>/dev/null || echo "no expand.txt"
    expect: 2001:0db8:000a:0000:0000:0012:0000:0001
  - name: compress.txt has the RFC 5952 form
    run: |
      cat /home/learner/lab/addressing/ipv6/compress.txt 2>/dev/null || echo "no compress.txt"
    expect: 2001:db8::a0:0:0:1
solution: |
  cd ~/lab/addressing/ipv6; echo 2001:0db8:000a:0000:0000:0012:0000:0001 > expand.txt; echo 2001:db8::a0:0:0:1 > compress.txt
```

```task
id: v6-ula
title: A site of your own
goal: |
  `a` and `b` are on a cable, with their link-local addresses only. Pick a unique local /64, `fd`, a 40-bit global ID of your own and a 16-bit subnet ID, and give `a` and `b` one address each in it, on `eth0`, so that `a` pings `b` at it.
setup: |
  for n in a b; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add a; sudo ip netns add b
  sudo ip -n a link add eth0 type veth peer eth0 netns b
  for n in a b; do sudo ip -n $n link set lo up; sudo ip -n $n link set eth0 up; done
hints:
  - 'A unique local prefix looks like `fd42:1a2b:3c4d::/48`; subnet 1 of it is `fd42:1a2b:3c4d:1::/64`.'
  - 'Give the two hosts different interface IDs in the same /64, as `::a` and `::b`.'
  - '`sudo ip -n a addr add fd42:1a2b:3c4d:1::a/64 dev eth0`, and the same for `b` with `::b`.'
checks:
  - name: a and b each have one unique local address, in the same /64
    run: |
      for n in a b; do echo "$n $(sudo ip -n $n -6 -o addr show dev eth0 scope global | awk '{print $4}' | paste -sd ,)"; done | python3 -I -c '
      import ipaddress as i, sys
      got = {}
      for line in sys.stdin:
          name, _, v = line.strip().partition(" ")
          v = [x for x in v.split(",") if x]
          if len(v) != 1:
              sys.exit(print(f"{name} has {len(v)} global IPv6 addresses"))
          got[name] = i.ip_interface(v[0])
      for name, a in got.items():
          if a.ip not in i.ip_network("fd00::/8"):
              sys.exit(print(f"{a.ip}, on {name}, is not a unique local address"))
          if a.network.prefixlen != 64:
              sys.exit(print(f"{name} has a /{a.network.prefixlen}"))
      if got["a"].network != got["b"].network:
          sys.exit(print("a and b are on different networks"))
      if got["a"].ip == got["b"].ip:
          sys.exit(print("a and b have the same address"))
      print("one /64 for both")'
    expect: one /64 for both
  - name: a pings b at it
    run: |
      b=$(sudo ip -n b -6 -o addr show dev eth0 scope global | awk '{print $4}' | cut -d/ -f1 | head -n 1); [ -n "$b" ] || { echo "b has no global address"; exit 0; }
      sudo ip netns exec a ping -c 1 -w 5 $b > /dev/null 2>&1 && echo "b answers" || echo "b does not answer"
    expect: b answers
solution: |
  sudo ip -n a addr add fd42:1a2b:3c4d:1::a/64 dev eth0; sudo ip -n b addr add fd42:1a2b:3c4d:1::b/64 dev eth0
```

```task
id: v6-neighbour
title: The neighbour's addresses
goal: |
  `a` and `b` are on a cable. In `~/lab/addressing/ipv6`, write `link.txt` with `b`'s link-local address, with the zone `a` reaches it by, and `group.txt` with the solicited-node multicast group that `b` joined for that address.
setup: |
  for n in a b; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  mkdir -p /home/learner/lab/addressing/ipv6; rm -f /home/learner/lab/addressing/ipv6/link.txt /home/learner/lab/addressing/ipv6/group.txt
  sudo ip netns add a; sudo ip netns add b
  sudo ip -n a link add eth0 address 52:54:00:00:00:0a type veth peer eth0 netns b address 6a:00:00:c0:ff:ee
  for n in a b; do sudo ip -n $n link set lo up; sudo ip -n $n link set eth0 up; done
hints:
  - '`sudo ip -n b -6 addr show dev eth0` shows the link-local address. The zone is the name of the interface on `a`.'
  - '`sudo ip -n b maddr show dev eth0` lists the groups; the solicited-node one starts `ff02::1:ff`.'
  - 'Write them as `fe80::...%eth0` and `ff02::1:ff...`.'
checks:
  - name: link.txt holds b's link-local address, with a's interface as its zone
    run: |
      f=/home/learner/lab/addressing/ipv6/link.txt; [ -f $f ] || { echo "no link.txt"; exit 0; }
      ll=$(sudo ip -n b -6 -o addr show dev eth0 scope link | awk '{print $4}' | cut -d/ -f1)
      python3 -I -c '
      import ipaddress as i, sys
      text, ll = open(sys.argv[1]).read().strip(), sys.argv[2]
      addr, _, zone = text.partition("%")
      try:
          ok = i.ip_address(addr) == i.ip_address(ll)
      except ValueError:
          sys.exit(print(f"{addr} is not an address"))
      if not ok:
          sys.exit(print(f"{addr} is not the link-local address of b"))
      print("the address and its zone" if zone == "eth0" else "the address, without the zone a reaches it by")' $f $ll
    expect: the address and its zone
  - name: group.txt holds its solicited-node group
    run: |
      f=/home/learner/lab/addressing/ipv6/group.txt; [ -f $f ] || { echo "no group.txt"; exit 0; }
      python3 -I -c '
      import ipaddress as i, sys
      try:
          g = i.ip_address(open(sys.argv[1]).read().strip())
      except ValueError:
          sys.exit(print("group.txt does not hold an address"))
      print("the solicited-node group" if g == i.ip_address("ff02::1:ffc0:ffee") else f"{g} is not the group")' $f
    expect: the solicited-node group
solution: |
  cd ~/lab/addressing/ipv6; echo 'fe80::6800:ff:fec0:ffee%eth0' > link.txt; echo ff02::1:ffc0:ffee > group.txt
```
