---
id: ipv4-addresses
title: "IPv4 addresses"
summary: "Read an IPv4 address the way the kernel does, as 32 bits, and its prefix as the line between the network and the host. Find a network's address, broadcast address and hosts with ipcalc and by hand, give an interface an address and read what the kernel makes of it, and watch two hosts that disagree on the prefix fail to talk."
minutes: 45
objectives:
  - Write an IPv4 address and a netmask in binary, and turn a prefix length into a netmask and back
  - Find the network address, the broadcast address, the first and last host and the number of hosts of an address and prefix, with ipcalc and by hand
  - Read the address, broadcast address, scope and connected route the kernel shows for an interface's address
  - Say which destinations a host sends to directly, and why two hosts on one network must agree on its prefix
sources:
  - title: "RFC 791: Internet Protocol, section 2.3, Addressing"
    url: https://www.rfc-editor.org/rfc/rfc791#section-2.3
  - title: "RFC 4632: Classless Inter-domain Routing (CIDR)"
    url: https://www.rfc-editor.org/rfc/rfc4632
  - title: "RFC 3021: Using 31-Bit Prefixes on IPv4 Point-to-Point Links"
    url: https://www.rfc-editor.org/rfc/rfc3021
  - title: "LPI 109.1: Fundamentals of internet protocols"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#109.1_Fundamentals_of_internet_protocols
  - title: "ipcalc(1)"
    url: https://manpages.debian.org/trixie/ipcalc/ipcalc.1.en.html
  - title: "ip-address(8)"
    url: https://man7.org/linux/man-pages/man8/ip-address.8.html
  - title: "ip-route(8)"
    url: https://man7.org/linux/man-pages/man8/ip-route.8.html
  - title: "Python: ipaddress"
    url: https://docs.python.org/3/library/ipaddress.html
resources:
  - title: "An introduction to the ipaddress module"
    url: https://docs.python.org/3/howto/ipaddress.html
    kind: guide
    note: "Python's own walk through addresses, networks and interfaces, the three kinds of object this lesson uses."
  - title: "RFC 950: Internet Standard Subnetting Procedure"
    url: https://www.rfc-editor.org/rfc/rfc950
    kind: reference
    note: "Where the subnet mask comes from, in 1985, when a network's size was still set by its class."
---

## An address is 32 bits

An IPv4 address is a number of 32 bits. People write it as four bytes in decimal, each 0 to 255, with dots between them: **dotted decimal**. Each bit of a byte is worth twice the one to its right, 128, 64, 32, 16, 8, 4, 2 and 1, so `192.168.10.37` is:

| Byte | 192 | 168 | 10 | 37 |
|---|---|---|---|---|
| Sum | 128 + 64 | 128 + 32 + 8 | 8 + 2 | 32 + 4 + 1 |
| Bits | `11000000` | `10101000` | `00001010` | `00100101` |

Python prints a number in binary with the format `08b`, eight digits padded with zeros, and its `ipaddress` module turns the whole address into the one number it is:

```console runnable
$ mkdir -p ~/lab/addressing/ipv4-addresses; cd ~/lab/addressing/ipv4-addresses

$ python3 -c 'print(f"{192:08b} {168:08b} {10:08b} {37:08b}")'
11000000 10101000 00001010 00100101

$ python3 -c 'import ipaddress; print(int(ipaddress.ip_address("192.168.10.37")))'
3232238117
```

3232238117 is 192 × 2²⁴ + 168 × 2¹⁶ + 10 × 2⁸ + 37. The dots are for people: the programs that read an address accept the number too. `127.0.0.1`, this machine, is 2130706433:

```console runnable
$ ping -c 1 2130706433
PING 2130706433 (127.0.0.1) 56(84) bytes of data.
64 bytes from 127.0.0.1: icmp_seq=1 ttl=64 time=0.174 ms

--- 2130706433 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.174/0.174/0.174/0.000 ms
```

## The prefix

A **network** is a run of addresses that share their first bits. How many bits they share is the **prefix length**, written after a slash: in `192.168.10.37/22`, the first 22 bits are the **network part**, the same for every address on the network, and the last 10 are the **host part**, different for each host on it. The same line drawn as a 32-bit number is the **netmask**: a 1 for each bit of the network part, then a 0 for each bit of the host part. Twenty-two ones and ten zeros are `11111111.11111111.11111100.00000000`, which is `255.255.252.0`.

**`ipcalc`** does the arithmetic, and shows it in binary:

```console runnable
$ ipcalc 192.168.10.37/22
Address:   192.168.10.37        11000000.10101000.000010 10.00100101
Netmask:   255.255.252.0 = 22   11111111.11111111.111111 00.00000000
Wildcard:  0.0.3.255            00000000.00000000.000000 11.11111111
=>
Network:   192.168.8.0/22       11000000.10101000.000010 00.00000000
HostMin:   192.168.8.1          11000000.10101000.000010 00.00000001
HostMax:   192.168.11.254       11000000.10101000.000010 11.11111110
Broadcast: 192.168.11.255       11000000.10101000.000010 11.11111111
Hosts/Net: 1022                  Class C, Private Internet
```

Line by line, with the binary on the right, where a space marks the end of the prefix:

- **`Address`**: the address as given.
- **`Netmask`**: the prefix as a netmask, `255.255.252.0`, and as a length, `22`.
- **`Wildcard`**: the netmask turned over, ones for the host part. Cisco's access lists and some routing daemons write masks this way.
- **`=>`**: what follows is worked out from the two.
- **`Network`**: the address with every host bit 0, `192.168.8.0/22`. It names the network as a whole, in routes and in configuration, and is not given to a host.
- **`HostMin`** and **`HostMax`**: the first and last addresses a host may have, `192.168.8.1` and `192.168.11.254`.
- **`Broadcast`**: the address with every host bit 1, `192.168.11.255`. A packet sent to it is for every host on the network.
- **`Hosts/Net`**: how many hosts fit: 10 host bits make 2¹⁰ = 1024 addresses, less the network address and the broadcast address, 1022.
- **`Class C, Private Internet`**: the class the address's first bits gave it before 1993, which comes below, and the note that `192.168.0.0/16` is one of the ranges kept for private networks, which *Special addresses* lists.

```figure subnet-anatomy
192.168.10.37/22 taken apart. Its 32 bits in four bytes: 11000000, 10101000, 00001010 and 00100101. A line after the 22nd bit, in the third byte, splits them: the 22 bits on the left are the network part, the 10 on the right the host part. Under them the netmask, 22 ones and 10 zeros, 255.255.252.0. Below, the four addresses the prefix gives: the network address, every host bit 0, 192.168.8.0; the first host, host bits 0 but the last, 192.168.8.1; the last host, host bits 1 but the last, 192.168.11.254; and the broadcast address, every host bit 1, 192.168.11.255. The network holds 2 to the 10, 1024 addresses, and 1022 hosts. The third byte decides it all: 10 is 000010 10, so the network starts where those last two bits are 00, at 8, and ends where they are 11, at 11.
```

The prefix ends inside the third byte, which is where the arithmetic is. In binary, 10 is `000010|10`: the network keeps the first six bits, `000010`, and the host part has the last two. Both 0 make 8, `000010|00`; both 1 make 11, `000010|11`. So a /22 covers what look like four networks, `192.168.8.x`, `.9.x`, `.10.x` and `.11.x`, and they are one. Only a prefix of 8, 16 or 24 ends between two bytes.

## The mask, written three ways

ipcalc takes the mask as a prefix length, as a netmask, or as a wildcard, which it says it took as one. **`-b`** leaves the binary out:

```console runnable
$ ipcalc -b 192.168.10.37 255.255.252.0
Address:   192.168.10.37
Netmask:   255.255.252.0 = 22
Wildcard:  0.0.3.255
=>
Network:   192.168.8.0/22
HostMin:   192.168.8.1
HostMax:   192.168.11.254
Broadcast: 192.168.11.255
Hosts/Net: 1022                  Class C, Private Internet

$ ipcalc -b 192.168.10.37 0.0.3.255
WILDCARD
Address:   192.168.10.37
Netmask:   255.255.252.0 = 22
Wildcard:  0.0.3.255
=>
Network:   192.168.8.0/22
HostMin:   192.168.8.1
HostMax:   192.168.11.254
Broadcast: 192.168.11.255
Hosts/Net: 1022                  Class C, Private Internet
```

A netmask's bits are ones, then zeros, so each of its bytes can only be one of nine numbers: 0, 128, 192, 224, 240, 248, 252, 254 or 255. `255.255.253.0` is no netmask: 253 is `11111101`, a zero between ones. The prefixes most often met:

| Prefix | Netmask | Addresses | Hosts | Used for |
|---|---|---|---|---|
| /8 | 255.0.0.0 | 16,777,216 | 16,777,214 | `10.0.0.0/8`, a whole private range |
| /16 | 255.255.0.0 | 65,536 | 65,534 | a large site |
| /22 | 255.255.252.0 | 1,024 | 1,022 | a building, a Wi-Fi network |
| /24 | 255.255.255.0 | 256 | 254 | the usual office or home network |
| /26 | 255.255.255.192 | 64 | 62 | a quarter of a /24 |
| /28 | 255.255.255.240 | 16 | 14 | a few servers |
| /30 | 255.255.255.252 | 4 | 2 | a link between two routers |
| /31 | 255.255.255.254 | 2 | 2 | the same, with no network or broadcast address |
| /32 | 255.255.255.255 | 1 | 1 | one host |

The last two break the rule that the first and last addresses are not hosts'. On a link between two routers there is no one else to broadcast to, so RFC 3021 lets a /31 give both of its addresses to the two ends; and a /32 is one address, a route to one host:

```console runnable
$ ipcalc -b 10.0.0.0/31
Address:   10.0.0.0
Netmask:   255.255.255.254 = 31
Wildcard:  0.0.0.1
=>
Network:   10.0.0.0/31
HostMin:   10.0.0.0
HostMax:   10.0.0.1
Hosts/Net: 2                     Class A, Private Internet, PtP Link RFC 3021

$ ipcalc -b 10.0.0.7/32
Address:   10.0.0.7
Netmask:   255.255.255.255 = 32
Wildcard:  0.0.0.0
=>
Hostroute: 10.0.0.7
Hosts/Net: 1                     Class A, Private Internet
```

`PtP Link RFC 3021`: a point-to-point link. **`Hostroute`**: one host, with no network around it.

## Classes, and why they went

Until 1993 the first bits of an address set its network's size, its **class**:

| Class | First bits | First byte | Network part |
|---|---|---|---|
| A | `0` | 0 to 127 | 8 bits, /8 |
| B | `10` | 128 to 191 | 16 bits, /16 |
| C | `110` | 192 to 223 | 24 bits, /24 |
| D | `1110` | 224 to 239 | multicast, not networks |
| E | `1111` | 240 to 255 | kept back |

A company with 300 hosts was too big for a class C and had to take a class B, 65,534 addresses, and the Internet was running out of class B networks. **CIDR**, classless inter-domain routing, ended classes: a network may have any prefix length, and a route says its length. Nothing in the kernel looks at classes. The words are left over, "a class C" for a /24 above all, and ipcalc still prints the class, as it does here, given no mask at all:

```console runnable
$ ipcalc 172.16.5.4
Address:   172.16.5.4           10101100.00010000.00000101. 00000100
Netmask:   255.255.255.0 = 24   11111111.11111111.11111111. 00000000
Wildcard:  0.0.0.255            00000000.00000000.00000000. 11111111
=>
Network:   172.16.5.0/24        10101100.00010000.00000101. 00000000
HostMin:   172.16.5.1           10101100.00010000.00000101. 00000001
HostMax:   172.16.5.254         10101100.00010000.00000101. 11111110
Broadcast: 172.16.5.255         10101100.00010000.00000101. 11111111
Hosts/Net: 254                   Class B, Private Internet
```

172 is `10101100`, so it is class B, whose mask was /16. ipcalc's longer help says it takes the class's mask when none is given, but this version takes /24 whatever the class. Give a prefix, always.

## An address on an interface

Two hosts on a cable, made of two network namespaces and a veth pair, as in *Layers and encapsulation*, with MAC addresses easy to read:

```console runnable
$ sudo ip netns add a; sudo ip netns add b

$ sudo ip -n a link add eth0 address 02:00:00:00:00:0a type veth peer eth0 netns b address 02:00:00:00:00:0b

$ for n in a b; do sudo ip -n $n link set lo up; sudo ip -n $n link set eth0 up; done
```

**`ip addr add ADDRESS/PREFIX dev IFACE`** gives an interface an address, and the prefix comes with it:

```console runnable
$ sudo ip -n a addr add 192.168.10.37/22 dev eth0

$ sudo ip -n a addr show dev eth0
11: eth0@if11: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000
    link/ether 02:00:00:00:00:0a brd ff:ff:ff:ff:ff:ff link-netns b
    inet 192.168.10.37/22 scope global eth0
       valid_lft forever preferred_lft forever
    inet6 fe80::ff:fe00:a/64 scope link tentative proto kernel_ll
       valid_lft forever preferred_lft forever
```

Under the interface's own line, its MAC address on the `link/ether` line, then the address:

- **`inet 192.168.10.37/22`**: an IPv4 address, `inet6` for IPv6, with its prefix.
- **`scope global`**: it may be used to reach anything. `scope link` would be for this network only, and `scope host` for this machine only.
- **`eth0`**: the address's label, the interface's name unless one was given.
- **`valid_lft forever preferred_lft forever`**: how long the address lasts. An address set by hand lasts until it is taken away; one from DHCP or IPv6's autoconfiguration counts down.
- **`inet6 fe80::ff:fe00:a/64 scope link`**: an IPv6 address no one asked for. Every interface makes one of its own as it comes up, from its MAC address, and calls it `tentative` until it has checked that no one else on the link has it. *IPv6 addresses* reads it, and *ARP and neighbor discovery* watches the check.

There is no broadcast address on the `inet` line: `ip addr add` sets one only when asked. **`brd +`** asks for the one the prefix gives, and an interface may have more than one address:

```console runnable
$ sudo ip -n a addr add 10.9.9.9/24 brd + dev eth0

$ sudo ip -n a addr show dev eth0 | grep inet
    inet 192.168.10.37/22 scope global eth0
    inet 10.9.9.9/24 brd 10.9.9.255 scope global eth0
    inet6 fe80::ff:fe00:a/64 scope link tentative proto kernel_ll
```

Adding an address did more than set it. **`ip route`** shows the routing table:

```console runnable
$ sudo ip -n a route
10.9.9.0/24 dev eth0 proto kernel scope link src 10.9.9.9
192.168.8.0/22 dev eth0 proto kernel scope link src 192.168.10.37
```

Each address brought a **connected route** for its network: `192.168.8.0/22`, all 1024 addresses, reached **`dev eth0`**, straight out of that interface with no router between, **`proto kernel`**, put there by the kernel, **`scope link`**, on this link, and **`src 192.168.10.37`**, the address to send from. That route is what makes the prefix matter: it tells the host which destinations are its neighbours. The kernel keeps a second table, **`local`**, of the addresses that are this machine's own:

```console runnable
$ sudo ip -n a route show table local
local 10.9.9.9 dev eth0 proto kernel scope host src 10.9.9.9
broadcast 10.9.9.255 dev eth0 proto kernel scope link src 10.9.9.9
local 127.0.0.0/8 dev lo proto kernel scope host src 127.0.0.1
local 127.0.0.1 dev lo proto kernel scope host src 127.0.0.1
broadcast 127.255.255.255 dev lo proto kernel scope link src 127.0.0.1
local 192.168.10.37 dev eth0 proto kernel scope host src 192.168.10.37
broadcast 192.168.11.255 dev eth0 proto kernel scope link src 192.168.10.37
```

`local 192.168.10.37`: a packet to that address is for this machine. `broadcast 192.168.11.255`: a packet to that one is for everyone on the network, and the kernel adds it whatever `ip addr` shows for `brd`. And `local 127.0.0.0/8 dev lo`: not one address but all sixteen million beginning with 127 are this machine, on its loopback interface, which *Special addresses* comes back to.

Left without a prefix, an address gets the longest, /32, and no network at all:

```console runnable
$ sudo ip -n a addr add 10.7.7.7 dev eth0

$ sudo ip -n a addr show dev eth0 | grep 10.7.7.7
    inet 10.7.7.7/32 scope global eth0

$ sudo ip -n a route | grep 10.7 || echo "no route to 10.7.7.0/24"
no route to 10.7.7.0/24
```

The address is there, but no neighbour is: to this host, 10.7.7.8 is somewhere else, to be reached through a router it does not have. Take it away again, with the same prefix it was added with:

```console runnable
$ sudo ip -n a addr del 10.7.7.7/32 dev eth0
```

## Who is on my network

For each packet, the kernel looks for the route that matches its destination. On a connected network, the packet goes straight to the host, whose MAC address ARP finds; elsewhere it goes to a router, if a route names one; if none does, there is nowhere to send it. **`ip route get`** asks which, for one destination. Give `b` an address on `a`'s network, in the part that does not look like it, `192.168.11.200`:

```console runnable
$ sudo ip -n b addr add 192.168.11.200/22 dev eth0

$ sudo ip -n a route get 192.168.11.200
192.168.11.200 dev eth0 src 192.168.10.37 uid 0
    cache

$ sudo ip -n a route get 192.168.12.1
RTNETLINK answers: Network is unreachable
```

`192.168.11.200 dev eth0 src 192.168.10.37`: straight out of `eth0`, with no `via` and so no router, from `a`'s address. `uid 0` is the user who asked, root under sudo, and `cache` that the answer is the kernel's own, worked out for this question. 192.168.12.1 is past the end of `192.168.8.0/22`, and `a` has no other route, so the kernel says **`Network is unreachable`**. A ping across:

```console runnable
$ sudo ip netns exec a ping -c 1 -W 2 192.168.11.200
PING 192.168.11.200 (192.168.11.200) 56(84) bytes of data.
64 bytes from 192.168.11.200: icmp_seq=1 ttl=64 time=0.101 ms

--- 192.168.11.200 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.101/0.101/0.101/0.000 ms
```

Now give `b` the same address with the prefix a /24 user would guess, `192.168.11.200/24`. `ip addr` cannot change a prefix in place: delete the address, and add it again:

```console runnable
$ sudo ip -n b addr del 192.168.11.200/22 dev eth0; sudo ip -n b addr add 192.168.11.200/24 dev eth0

$ sudo ip netns exec b ping -c 1 -W 2 192.168.10.37
ping: connect: Network is unreachable
```

To `b`, the network is now `192.168.11.0/24`, and 192.168.10.37 is outside it, with no route: `ping` cannot even start. The other way, `a` still thinks `b` is a neighbour. Capture on `b`'s side while `a` pings:

```console runnable
$ sudo ip netns exec b tcpdump -i eth0 --immediate-mode -w wrong.pcap 'icmp or arp' 2> /dev/null &
[1] 92269

$ sleep 1; sudo ip netns exec a ping -c 1 -W 2 192.168.11.200
PING 192.168.11.200 (192.168.11.200) 56(84) bytes of data.

--- 192.168.11.200 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms

$ sudo pkill -x tcpdump; wait %1
[1]+  Done                       sudo ip netns exec b tcpdump -i eth0 --immediate-mode -w wrong.pcap 'icmp or arp' 2> /dev/null

$ tcpdump -r wrong.pcap -n 2> /dev/null
15:28:08.821032 IP 192.168.10.37 > 192.168.11.200: ICMP echo request, id 26752, seq 1, length 64
```

One frame, and no ARP, since `a` still knew `b`'s MAC address from the ping before. The echo request reached `b`, and `b` sent nothing back: its reply would go to 192.168.10.37, which it has no route to. Two hosts on one network must agree on its prefix, or each talks to the other in only one direction, and that one goes unanswered.

## Working it out by hand

The network address is the address **AND** the netmask, bit by bit: a 1 only where both have a 1, which keeps the network part and zeroes the host part. The broadcast address is the network address **OR** the wildcard: a 1 where either has one, which sets every host bit. Only the byte the prefix cuts needs any work, the third here, since a mask byte of 255 keeps a byte as it is and one of 0 zeroes it:

```console runnable
$ python3 -c 'print(10 & 252, 8 | 3)'
8 11
```

10 AND 252 is 8, and 8 OR 3 is 11: `192.168.8.0` and `192.168.11.255`. A quicker way to the same numbers: 256 less the cut mask byte is the **block size**, 256 − 252 = 4, and networks start at every multiple of it in that byte, 0, 4, 8, 12 and on. 10 is in the block from 8 to 11. Python's `ipaddress` does all of it, given the address as an **interface**, an address with its prefix:

```console runnable
$ python3 -c 'import ipaddress; i = ipaddress.ip_interface("192.168.10.37/22"); n = i.network; print(n, n.netmask, n.hostmask, n.broadcast_address, n.num_addresses)'
192.168.8.0/22 255.255.252.0 0.0.3.255 192.168.11.255 1024
```

The network, the netmask, the wildcard, which Python calls the host mask, the broadcast address, and `num_addresses`, which counts every address, 1024, the network's and the broadcast's among them.

## Cleaning up

```console runnable
$ sudo ip -all netns delete
```

## Mistakes

- **Reading the third byte as the network.** It is only for a /24. In 192.168.10.37/22, the network starts at 192.168.8.0, and 192.168.11.200 is on it.
- **Giving a host the network or the broadcast address.** Both are the network's: in a /23 from 192.168.40.0, the last host is 192.168.41.254, not .255.
- **Leaving the prefix off.** `ip addr add 10.7.7.7 dev eth0` makes a /32, with no connected route, and the host reaches none of its neighbours.
- **Giving two hosts on one network different prefixes.** One sends straight to the other, which cannot answer.
- **Changing a prefix with `ip addr add`.** It adds a second address beside the first. Delete the old one.
- **Reading `Hosts/Net` as every address.** It leaves out the network and broadcast addresses; Python's `num_addresses` counts them.
- **Trusting an address given without a mask.** ipcalc takes /24 for any IPv4 address given with no mask, whatever its class.

## Check yourself

```quiz
id: ip4-net
question: "What is the network address of `10.20.30.40/20`?"
options:
  - text: "10.20.16.0"
    correct: true
  - "10.20.30.0"
  - "10.20.0.0"
  - "10.20.32.0"
explain: "A /20 cuts the third byte after four bits: 30 is 0001 1110, and with the mask byte 240, 1111 0000, that leaves 0001 0000, 16. The block size is 16, and 30 is in the block from 16 to 31."
```

```quiz
id: ip4-bcast
question: "What is the broadcast address of `172.16.5.100/26`?"
options:
  - text: "172.16.5.127"
    correct: true
  - "172.16.5.255"
  - "172.16.5.63"
  - "172.16.5.128"
explain: "A /26's block is 64: networks start at .0, .64, .128 and .192. 100 is in the one from 64 to 127, and its last address is the broadcast address."
```

```quiz
id: ip4-hosts
question: "How many hosts fit on a /27?"
options:
  - text: "30"
    correct: true
  - "32"
  - "62"
  - "14"
explain: "Five host bits make 32 addresses, and two of them are the network's and the broadcast's."
```

```quiz
id: ip4-mask
question: "Which of these is not a netmask?"
options:
  - text: "255.255.253.0"
    correct: true
  - "255.255.254.0"
  - "255.255.255.252"
  - "255.128.0.0"
explain: "A netmask is ones, then zeros. 253 is 1111 1101, with a zero before the last one."
```

```quiz
id: ip4-agree
question: "On one cable, `a` has `10.0.0.5/16` and `b` has `10.0.200.9/24`. What happens when `a` pings `b`?"
options:
  - text: "`a` sends the request straight to `b`, and `b` has no route back to answer it"
    correct: true
  - "`a`'s ping says the network is unreachable"
  - "The ping works, as both are in 10.0.0.0/8"
  - "`a`'s ARP request goes unanswered"
explain: "To `a`, 10.0.200.9 is on 10.0.0.0/16, so it sends straight to it. To `b`, 10.0.0.5 is not on 10.0.200.0/24, and with no other route, it cannot reply."
```

```quiz
id: ip4-noprefix
question: "What does `sudo ip addr add 10.0.0.5 dev eth0` give `eth0`?"
options:
  - text: "10.0.0.5/32, with no route to any neighbour"
    correct: true
  - "10.0.0.5/24, the usual prefix"
  - "10.0.0.5/8, its class's prefix"
  - "Nothing: `ip` refuses an address without a prefix"
explain: "With no prefix, `ip` takes the longest, 32: the address alone, and no connected route comes with it."
```

```command
id: ip4-ipcalc-cmd
question: "Show the network, broadcast address and host range of `10.20.30.40/20` with `ipcalc`, without the binary."
accept:
  - "ipcalc -b 10.20.30.40/20"
  - "ipcalc --nobinary 10.20.30.40/20"
  - "ipcalc -b 10.20.30.40 255.255.240.0"
pattern: '^ipcalc ((-n|--nocolor) )?(-b|--nobinary) ((-n|--nocolor) )?10\.20\.30\.40(/20| 255\.255\.240\.0|/255\.255\.240\.0)$'
explain: "`-b`, or `--nobinary`, leaves out the bits. The mask may be a length or a netmask."
```

## Practice

```task
id: ip4-range
title: A network's edges
goal: |
  For the address `172.20.77.130/19`, write four addresses to `~/lab/addressing/ipv4-addresses/range.txt`, one per line and in this order: the network address, the broadcast address, the first host and the last host. Write each as a plain address, with no prefix.
setup: |
  mkdir -p /home/learner/lab/addressing/ipv4-addresses; rm -f /home/learner/lab/addressing/ipv4-addresses/range.txt
hints:
  - 'A /19 cuts the third byte after three bits, so the block size there is 32.'
  - '77 is in the block from 64 to 95.'
  - '`ipcalc -b 172.20.77.130/19` prints all four.'
checks:
  - name: range.txt has the network, broadcast, first and last host
    run: |
      cat /home/learner/lab/addressing/ipv4-addresses/range.txt 2>/dev/null || echo "no range.txt"
    expect: |
      172.20.64.0
      172.20.95.255
      172.20.64.1
      172.20.95.254
solution: |
  cd ~/lab/addressing/ipv4-addresses; ipcalc -b 172.20.77.130/19 | awk '/^Network/ {sub("/.*", "", $2); n = $2} /^Broadcast/ {b = $2} /^HostMin/ {f = $2} /^HostMax/ {l = $2} END {print n; print b; print f; print l}' > range.txt
```

```task
id: ip4-prefix
title: One network for two
goal: |
  The namespaces `a` and `b` share a cable. `a`'s `eth0` has `10.1.2.3/24` and `b`'s has `10.1.5.9/24`, and they cannot reach each other. Keep both addresses, and give them the longest prefix that puts both on one network, so that each reaches the other. Each `eth0` keeps one IPv4 address.
setup: |
  for n in a b; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add a; sudo ip netns add b
  sudo ip -n a link add eth0 type veth peer eth0 netns b
  sudo ip -n a addr add 10.1.2.3/24 dev eth0; sudo ip -n b addr add 10.1.5.9/24 dev eth0
  for n in a b; do sudo ip -n $n link set lo up; sudo ip -n $n link set eth0 up; done
hints:
  - 'The longest prefix that holds both is the number of leading bits the two addresses share.'
  - 'They share the first two bytes. In the third, 2 is 00000010 and 5 is 00000101.'
  - '`ip addr` cannot change a prefix in place: `sudo ip -n a addr del 10.1.2.3/24 dev eth0`, then add it with the new prefix.'
checks:
  - name: a reaches 10.1.5.9
    run: |
      sudo ip netns exec a ping -c 1 -w 5 10.1.5.9 > /dev/null 2>&1 && echo "10.1.5.9 answers" || echo "10.1.5.9 does not answer"
    expect: 10.1.5.9 answers
  - name: b reaches 10.1.2.3
    run: |
      sudo ip netns exec b ping -c 1 -w 5 10.1.2.3 > /dev/null 2>&1 && echo "10.1.2.3 answers" || echo "10.1.2.3 does not answer"
    expect: 10.1.2.3 answers
  - name: a's eth0 has one IPv4 address, with the longest prefix
    run: |
      sudo ip -n a -4 -o addr show dev eth0 | awk '{print $4}' | paste -sd ' ' | grep . || echo "no address"
    expect: 10.1.2.3/21
  - name: b's eth0 has one IPv4 address, with the longest prefix
    run: |
      sudo ip -n b -4 -o addr show dev eth0 | awk '{print $4}' | paste -sd ' ' | grep . || echo "no address"
    expect: 10.1.5.9/21
solution: |
  sudo ip -n a addr del 10.1.2.3/24 dev eth0; sudo ip -n a addr add 10.1.2.3/21 dev eth0; sudo ip -n b addr del 10.1.5.9/24 dev eth0; sudo ip -n b addr add 10.1.5.9/21 dev eth0
```

```task
id: ip4-last
title: The last host
goal: |
  The namespace `a` has `192.168.40.10/23` on a cable to `b`, whose `eth0` has no address. Give `b`'s `eth0` the last host address of `a`'s network, with the same prefix, so that `a` reaches it.
setup: |
  for n in a b; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add a; sudo ip netns add b
  sudo ip -n a link add eth0 type veth peer eth0 netns b
  sudo ip -n a addr add 192.168.40.10/23 dev eth0
  for n in a b; do sudo ip -n $n link set lo up; sudo ip -n $n link set eth0 up; done
hints:
  - 'A /23 cuts the third byte after seven bits: its block there is 2, so the network runs from 192.168.40.0 to 192.168.41.255.'
  - 'The last address is the broadcast address. The last host is the one before it.'
  - '`sudo ip -n b addr add ADDRESS/23 dev eth0`.'
checks:
  - name: b's eth0 has the last host address, with a's prefix
    run: |
      sudo ip -n b -4 -o addr show dev eth0 | awk '{print $4}' | paste -sd ' ' | grep . || echo "no address"
    expect: 192.168.41.254/23
  - name: a reaches it
    run: |
      sudo ip netns exec a ping -c 1 -w 5 192.168.41.254 > /dev/null 2>&1 && echo "192.168.41.254 answers" || echo "192.168.41.254 does not answer"
    expect: 192.168.41.254 answers
solution: |
  sudo ip -n b addr add 192.168.41.254/23 dev eth0
```
