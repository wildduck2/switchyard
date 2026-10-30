---
id: interfaces-with-ip
title: "Interfaces with ip"
summary: "List a machine's interfaces with `ip link` and read every field of its lines, add and delete dummy and veth interfaces, bring them up and watch the carrier come, rename them and change their MAC address, give them addresses with `ip addr` and take them away, and set the MTU, with what a mismatch on one link does to big packets."
minutes: 45
objectives:
  - Read an interface's index, name, flags, MTU, state and link address in `ip link`, in its brief and detailed forms
  - Add and delete dummy and veth interfaces, bring them up and down, and tell an interface that is up from one with a carrier
  - Rename an interface, change its MAC address, and give it an alias and an alternative name
  - Add, replace, delete and flush addresses with `ip addr`, and say what happens to secondary addresses when the primary goes
  - Set an interface's MTU, test a path's MTU with `ping -M do`, and recognise the drops a mismatched MTU causes
sources:
  - title: "ip-link(8)"
    url: https://man7.org/linux/man-pages/man8/ip-link.8.html
  - title: "ip-address(8)"
    url: https://man7.org/linux/man-pages/man8/ip-address.8.html
  - title: "veth(4)"
    url: https://man7.org/linux/man-pages/man4/veth.4.html
  - title: "Linux kernel: IP sysctl, promote_secondaries"
    url: https://docs.kernel.org/networking/ip-sysctl.html
  - title: "Linux kernel: Operational states"
    url: https://docs.kernel.org/networking/operstates.html
  - title: "LPI 109.2: Persistent network configuration"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#109.2_Persistent_network_configuration
  - title: "ping(8)"
    url: https://man7.org/linux/man-pages/man8/ping.8.html
resources:
  - title: "iproute2 cheat sheet"
    url: https://baturin.org/docs/iproute2/
    kind: guide
    note: "Every common `ip` command on one page, with the old net-tools command each replaces."
  - title: "Linux kernel: Network Devices, the Kernel, and You!"
    url: https://docs.kernel.org/networking/netdevices.html
    kind: reference
    note: "How the kernel sees an interface from the inside: its MTU, its states and the driver calls behind `ip link set`."
---

## What an interface is

An **interface** is where packets leave the kernel and arrive in it: a network card, the loopback that carries a machine's packets to itself, or one of the virtual kinds the kernel makes in software. Each has a name, a number, a state, a link-layer address and any number of IP addresses. **`ip link`** shows them, and *Network namespaces* explains the namespace that gives this lesson a machine of its own to change:

```console runnable
$ mkdir -p ~/lab/interfaces-and-configuration/interfaces-with-ip; cd ~/lab/interfaces-and-configuration/interfaces-with-ip

$ sudo ip netns add a

$ sudo ip -n a link
1: lo: <LOOPBACK> mtu 65536 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/loopback 00:00:00:00:00:00 brd 00:00:00:00:00:00
2: tunl0@NONE: <NOARP> mtu 1480 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/ipip 0.0.0.0 brd 0.0.0.0
3: gre0@NONE: <NOARP> mtu 1476 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/gre 0.0.0.0 brd 0.0.0.0
4: gretap0@NONE: <BROADCAST,MULTICAST> mtu 1462 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/ether 00:00:00:00:00:00 brd ff:ff:ff:ff:ff:ff
5: erspan0@NONE: <BROADCAST,MULTICAST> mtu 1450 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/ether 00:00:00:00:00:00 brd ff:ff:ff:ff:ff:ff
6: ip_vti0@NONE: <NOARP> mtu 1480 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/ipip 0.0.0.0 brd 0.0.0.0
7: ip6_vti0@NONE: <NOARP> mtu 1428 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/tunnel6 :: brd :: permaddr c2cd:263d:bcc9::
8: sit0@NONE: <NOARP> mtu 1480 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/sit 0.0.0.0 brd 0.0.0.0
9: ip6tnl0@NONE: <NOARP> mtu 1452 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/tunnel6 :: brd :: permaddr e6c2:5ad9:b0a3::
10: ip6gre0@NONE: <NOARP> mtu 1448 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/gre6 :: brd :: permaddr 9e9a:ae19:abce::
```

`-n a` runs the command in the namespace `a`, as `ip netns exec a ip link` would. Each interface takes two lines. The first of `lo`'s, field by field:

- **`1:`**: the **interface index**, the number the kernel knows it by. Names can change; the index stays until the interface is deleted.
- **`lo:`**: its name.
- **`<LOOPBACK>`**: its **flags**. `LOOPBACK` is the loopback's own; `UP` would say it has been turned on, and it has not.
- **`mtu 65536`**: the **maximum transmission unit**, the largest packet it sends, in bytes, without the link-layer header.
- **`qdisc noop`**: its **queueing discipline**, the queue packets wait in on the way out. `noop` drops everything, which is what an interface that is down gets.
- **`state DOWN`**: its **operational state**, whether it can carry packets now.
- **`mode DEFAULT group default qlen 1000`**: the link mode, the interface group and the length of its transmit queue in packets. They rarely matter.
- **`link/loopback 00:00:00:00:00:00 brd 00:00:00:00:00:00`**: the kind of link, its **link-layer address**, which is the MAC address on Ethernet, and its broadcast address.

The other nine are tunnels, all down. The kernel's tunnel drivers make one fallback device of each kind in every namespace, to receive packets that no configured tunnel claims. *IP tunnels*, in the *Tunnels and VPNs* module, uses them; here they are noise. **`-br`**, brief, puts each interface on one line, and a name after `show` picks one:

```console runnable
$ sudo ip -n a -br link show lo
lo               DOWN           00:00:00:00:00:00 <LOOPBACK>
```

The name, the state, the link address and the flags.

## Adding and deleting interfaces

**`ip link add NAME type KIND`** makes a virtual interface. A **dummy** is the simplest: an interface with no link at all, which drops everything sent out of it, and holds addresses as well as any. **`ip link del`** deletes one:

```console runnable
$ sudo ip -n a link add dum0 type dummy

$ sudo ip -n a -br link show dum0
dum0             DOWN           2e:e8:e9:ae:0e:a4 <BROADCAST,NOARP>

$ sudo ip -n a link del dum0
```

The kernel made up its MAC address: two machines' dummies never share one, but the next one made gets another. A **veth** pair is two interfaces joined like the two ends of a cable: what goes out of one comes in at the other. The second end, the **peer**, can be put in another namespace as it is made, and each end can be given its MAC address:

```console runnable
$ sudo ip netns add b

$ sudo ip -n a link add eth0 address 02:00:00:00:00:0a type veth peer eth0 netns b address 02:00:00:00:00:0b

$ sudo ip -n a link show eth0
12: eth0@if11: <BROADCAST,MULTICAST> mtu 1500 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:00:0a brd ff:ff:ff:ff:ff:ff link-netns b
```

The address goes before `type`: whatever follows `type veth` is the veth's own arguments, and `peer` begins the other end's. **`eth0@if11`** names the interface the veth is joined to by its index, `if11`: `b`'s `eth0` is number 11 in `b`. **`link-netns b`** names the namespace it is in. `a`'s end is number 12, since the dummy had 11, and an index is not given out again. Both ends are called `eth0`, each in its own namespace. **`-d`**, details, adds the kind and its settings:

```console runnable
$ sudo ip -n a -d link show eth0
12: eth0@if11: <BROADCAST,MULTICAST> mtu 1500 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:00:0a brd ff:ff:ff:ff:ff:ff link-netns b promiscuity 0 allmulti 0 minmtu 68 maxmtu 65535
    veth addrgenmode eui64 numtxqueues 4 numrxqueues 4 gso_max_size 65536 gso_max_segs 65535 tso_max_size 524280 tso_max_segs 65535 gro_max_size 65536 gso_ipv4_max_size 65536 gro_ipv4_max_size 65536
```

`veth`, the kind; `minmtu 68 maxmtu 65535`, the MTUs it accepts; `promiscuity 0`, how many programs have asked it to take in frames for other MAC addresses, as tcpdump does. `addrgenmode eui64` is how it makes its IPv6 link-local address, from its MAC address, as *IPv6 addresses* showed. The rest are the sizes of the batches the kernel hands it, which *Link statistics* comes back to.

## Up, down and the carrier

A new interface is down. **`ip link set dev NAME up`** turns it on. Bring up `a`'s end only:

```console runnable
$ sudo ip -n a link set dev eth0 up

$ sudo ip -n a -br link show eth0
eth0@if11        DOWN           02:00:00:00:00:0a <NO-CARRIER,BROADCAST,MULTICAST,UP>
```

**`UP`** is in the flags: the interface is on, as it was asked to be. The state is still **`DOWN`**, and the flags say why: **`NO-CARRIER`**, nothing at the other end of the cable. A network card says the same with its cable unplugged, or plugged into a switch that is off. Bring up `b`'s end:

```console runnable
$ sudo ip -n b link set dev eth0 up

$ sudo ip -n a -br link show eth0
eth0@if11        UP             02:00:00:00:00:0a <BROADCAST,MULTICAST,UP,LOWER_UP>
```

**`LOWER_UP`** is the carrier: the link below the interface is up. With both, the state is **`UP`**, and packets can go. These are two different questions, and a link that does not work is first one or the other:

| You see | It means | The fix |
|---|---|---|
| no `UP` flag, `state DOWN` | the interface is off | `ip link set dev NAME up` |
| `UP` and `NO-CARRIER`, `state DOWN` | on, but nothing at the other end | the cable, the switch port, or the peer |
| `UP` and `LOWER_UP`, `state UP` | on, with a carrier | look higher: addresses, routes |
| `UP` and `LOWER_UP`, `state UNKNOWN` | the driver does not say | normal for loopback and dummies |

A dummy has no other end, so the kernel cannot know if it has a carrier: it says `UNKNOWN`, and so does loopback once it is up:

```console runnable
$ sudo ip -n a link set dev lo up

$ sudo ip -n a -br link show lo
lo               UNKNOWN        00:00:00:00:00:00 <LOOPBACK,UP,LOWER_UP>
```

A namespace starts with its loopback down, and a program in it cannot reach 127.0.0.1 until it is up. **`ip link set dev NAME down`** turns an interface off, and its peer loses its carrier:

```console runnable
$ sudo ip -n b link set dev eth0 down

$ sudo ip -n a -br link show eth0
eth0@if11        DOWN           02:00:00:00:00:0a <NO-CARRIER,BROADCAST,MULTICAST,UP>

$ sudo ip -n b link set dev eth0 up
```

## Names, MAC addresses and aliases

`ip link set` changes most of what `ip link` shows. A dummy to change:

```console runnable
$ sudo ip -n a link add dum0 type dummy

$ sudo ip -n a link set dev dum0 name lan0

$ sudo ip -n a link set dev lan0 address 02:00:00:00:00:99 mtu 9000 alias "office link"

$ sudo ip -n a link show lan0
13: lan0: <BROADCAST,NOARP> mtu 9000 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:00:99 brd ff:ff:ff:ff:ff:ff
    alias office link
```

- **`name lan0`**: a new name, up to 15 characters. The index, 13, stays. Programs that keep the old name, a firewall rule or a configuration file, now name nothing.
- **`address 02:00:00:00:00:99`**: a new MAC address. The `02` in the first byte has the bit that marks a locally administered address, one no maker sold, so it cannot clash with a real card's.
- **`alias "office link"`**: a free-text description, shown on a line of its own and used by nothing else.

One `ip link set` can change several settings at once, as the second command did. An interface can also have **alternative names**, more names that every `ip` command accepts, up to 127 characters each:

```console runnable
$ sudo ip -n a link property add dev lan0 altname office-uplink-left

$ sudo ip -n a -br link show office-uplink-left
lan0             DOWN           02:00:00:00:00:99 <BROADCAST,NOARP>

$ sudo ip -n a link del lan0
```

`show office-uplink-left` found `lan0`. systemd's udev gives a real card altnames from where it sits in the machine, `enp3s0` and the like, so a name can be looked up by its slot even when the interface was renamed.

## Addresses

*IPv4 addresses* gave an interface an address with **`ip addr add`**. An interface can hold many, and the first in each network is the **primary**; the others in the same network are **secondary**:

```console runnable
$ sudo ip -n a addr add 192.0.2.1/24 dev eth0

$ sudo ip -n a addr add 192.0.2.2/24 dev eth0

$ sudo ip -n a addr add 198.51.100.1/24 dev eth0

$ sudo ip -n a addr show dev eth0
12: eth0@if11: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000
    link/ether 02:00:00:00:00:0a brd ff:ff:ff:ff:ff:ff link-netns b
    inet 192.0.2.1/24 scope global eth0
       valid_lft forever preferred_lft forever
    inet 198.51.100.1/24 scope global eth0
       valid_lft forever preferred_lft forever
    inet 192.0.2.2/24 scope global secondary eth0
       valid_lft forever preferred_lft forever
    inet6 fe80::ff:fe00:a/64 scope link proto kernel_ll
       valid_lft forever preferred_lft forever
```

`192.0.2.2/24` is **`secondary`**: there is a primary in `192.0.2.0/24` already. 198.51.100.1 is the first in its network, so it is a primary too. The kernel sends from the primary when it chooses an address for that network, and the secondary answers for itself. Delete the primary:

```console runnable
$ sudo ip -n a addr del 192.0.2.1/24 dev eth0

$ sudo ip -n a addr show dev eth0 | grep inet
    inet 198.51.100.1/24 scope global eth0
    inet6 fe80::ff:fe00:a/64 scope link proto kernel_ll
```

192.0.2.2 went with it. Deleting a primary deletes its secondaries, unless the interface's **`promote_secondaries`** setting is on, which makes the first secondary the new primary. It is off by default, as it is on Ubuntu and Debian; Fedora and the distributions that ship systemd's own `/usr/lib/sysctl.d/50-default.conf` turn it on for every interface. `sysctl` reads and sets it, inside the namespace:

```console runnable
$ sudo ip netns exec a sysctl net.ipv4.conf.eth0.promote_secondaries
net.ipv4.conf.eth0.promote_secondaries = 0

$ sudo ip netns exec a sysctl -w net.ipv4.conf.eth0.promote_secondaries=1
net.ipv4.conf.eth0.promote_secondaries = 1

$ sudo ip -n a addr add 192.0.2.1/24 dev eth0; sudo ip -n a addr add 192.0.2.2/24 dev eth0

$ sudo ip -n a addr del 192.0.2.1/24 dev eth0

$ sudo ip -n a addr show dev eth0 | grep inet
    inet 198.51.100.1/24 scope global eth0
    inet 192.0.2.2/24 scope global eth0
    inet6 fe80::ff:fe00:a/64 scope link proto kernel_ll
```

This time 192.0.2.2 stayed, and is the primary now. **`ip addr flush dev NAME`** deletes every address on an interface at once; with `-4` or `-6` before `addr`, only one family's:

```console runnable
$ sudo ip -n a -4 addr flush dev eth0

$ sudo ip -n a addr show dev eth0 | grep inet
    inet6 fe80::ff:fe00:a/64 scope link proto kernel_ll
```

**`ip addr replace`** adds an address, or changes one that is there, without the error `add` gives for an address that exists. It can give an address a lifetime, as DHCP does:

```console runnable
$ sudo ip -n a addr replace 192.0.2.1/24 dev eth0 valid_lft 600 preferred_lft 300

$ sudo ip -n a addr show dev eth0 | grep -A 1 "inet "
    inet 192.0.2.1/24 scope global dynamic eth0
       valid_lft 600sec preferred_lft 300sec
```

**`dynamic`**: the address has a lifetime. After 300 seconds it is **deprecated**, and new connections stop choosing it; after 600 the kernel deletes it. A DHCP client renews the lease, and the lifetimes with it, before that happens. Make it permanent again, and give `b` an address:

```console runnable
$ sudo ip -n a addr replace 192.0.2.1/24 dev eth0 valid_lft forever preferred_lft forever

$ sudo ip -n b addr add 192.0.2.2/24 dev eth0
```

For scripts, **`-o`** puts each address on one line, and **`-j`** prints JSON, which `jq` reads:

```console runnable
$ sudo ip -n a -o -4 addr show dev eth0
12: eth0    inet 192.0.2.1/24 scope global eth0\       valid_lft forever preferred_lft forever

$ sudo ip -n a -j addr show dev eth0 | jq -r '.[0].addr_info[] | "\(.family) \(.local)/\(.prefixlen)"'
inet 192.0.2.1/24
inet6 fe80::ff:fe00:a/64
```

The backslash in `-o`'s line stands for the line break it took out. JSON does not change between versions of `ip` the way the text does, so it is what a script should parse.

## The MTU

Every link has a largest packet it carries, its MTU, and Ethernet's is 1500 bytes. **`ping -M do`** sets the **don't fragment** bit, so a packet too big for the way goes nowhere, and `-s` sets the size of its data. With the 8-byte ICMP header and the 20-byte IP header, 1472 bytes of data make a 1500-byte packet:

```console runnable
$ sudo ip netns exec a ping -c 1 -W 2 -M do -s 1472 192.0.2.2
PING 192.0.2.2 (192.0.2.2) 1472(1500) bytes of data.
1480 bytes from 192.0.2.2: icmp_seq=1 ttl=64 time=0.105 ms

--- 192.0.2.2 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.105/0.105/0.105/0.000 ms

$ sudo ip netns exec a ping -c 1 -W 2 -M do -s 1473 192.0.2.2
PING 192.0.2.2 (192.0.2.2) 1473(1501) bytes of data.
ping: sendmsg: Message too long

--- 192.0.2.2 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
```

`1472(1500)`: the data, and the whole IP packet. The second ping never left: at 1501 bytes it was bigger than `eth0`'s MTU, the kernel would not fragment it, and **`Message too long`** came back to `ping` at once. Without `-M do`, the kernel would have cut it into two fragments and sent both.

A larger MTU, a **jumbo frame**, carries more data for the same headers, and storage networks often use 9000. **`ip link set dev NAME mtu N`** sets it, and both ends of a link must agree. Raise `a`'s end only, and note `b`'s counters first:

```console runnable
$ sudo ip -n a link set dev eth0 mtu 9000

$ sudo ip -n b -s link show eth0
11: eth0@if12: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:00:0b brd ff:ff:ff:ff:ff:ff link-netns a
    RX:  bytes packets errors dropped  missed   mcast
          2322      11      0       0       0       0
    TX:  bytes packets errors dropped carrier collsns
          2322      11      0       0       0       0
```

**`-s`**, statistics, adds the counters: what has been received, **`RX`**, and sent, **`TX`**, in bytes and packets, and how many went wrong. A ping of 4000 bytes, which fits `a`'s new MTU and not `b`'s:

```console runnable
$ sudo ip netns exec a ping -c 3 -W 1 -M do -s 4000 192.0.2.2
PING 192.0.2.2 (192.0.2.2) 4000(4028) bytes of data.
ping: sendmsg: No buffer space available
ping: sendmsg: No buffer space available
ping: sendmsg: No buffer space available

--- 192.0.2.2 ping statistics ---
3 packets transmitted, 0 received, 100% packet loss, time 3042ms

$ sudo ip -n b -s link show eth0
11: eth0@if12: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:00:0b brd ff:ff:ff:ff:ff:ff link-netns a
    RX:  bytes packets errors dropped  missed   mcast
          2364      12      0       4       0       0
    TX:  bytes packets errors dropped carrier collsns
          2364      12      0       0       0       0
```

`b`'s `RX dropped` went from 0 to 4: each packet reached `b`'s end, too big for its MTU, and was thrown away there. A veth tells the sender, and `ping` says **`No buffer space available`**, which it takes for a full queue: it tries the same packet again half a second later while its wait allows, so three pings made four tries. A real card cannot know what the other end will take, the frames vanish on the wire, and a switch or the far card counts them as errors. Small packets still pass:

```console runnable
$ sudo ip netns exec a ping -c 1 -W 2 -s 1000 192.0.2.2
PING 192.0.2.2 (192.0.2.2) 1000(1028) bytes of data.
1008 bytes from 192.0.2.2: icmp_seq=1 ttl=64 time=0.101 ms

--- 192.0.2.2 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.101/0.101/0.101/0.000 ms
```

That is what makes a mismatched MTU hard to find: ping works, a login works, and a large download or file copy hangs, since only the full-sized packets are lost. Set `b` to match, and the big ping goes through:

```console runnable
$ sudo ip -n b link set dev eth0 mtu 9000

$ sudo ip netns exec a ping -c 1 -W 2 -M do -s 4000 192.0.2.2
PING 192.0.2.2 (192.0.2.2) 4000(4028) bytes of data.
4008 bytes from 192.0.2.2: icmp_seq=1 ttl=64 time=0.016 ms

--- 192.0.2.2 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.016/0.016/0.016/0.000 ms
```

## None of it lasts

Everything `ip` does is in the kernel's memory, and none of it is written anywhere: the interfaces, their state, names, MTUs and addresses are gone at the next boot. That is what makes `ip` the tool to try a change, and to find out what a machine has now. What a machine gets at every boot comes from configuration that a program applies as it starts, in files that differ from one distribution to another: netplan, systemd-networkd, NetworkManager and ifupdown, the rest of this module. Each of them, in the end, does what this lesson did, through the same interface to the kernel `ip` uses, **netlink**.

```figure config-writers
Where each network configuration system keeps its files, and what reads them, in three columns that end in one kernel. Along the top, the files you write: netplan's YAML in /etc/netplan, for either renderer, across the first two columns, and ifupdown's /etc/network/interfaces with interfaces.d, in the third. netplan generate, at every boot and on netplan apply, turns the YAML into each renderer's files. First column, systemd-networkd's files: .network, .netdev and .link, in /etc/systemd/network, yours, /run/systemd/network, netplan's, and /usr/lib/systemd/network, the packages'; systemd-networkd reads them, and networkctl shows its state. Second column, NetworkManager's keyfiles, NAME.nmconnection, in system-connections under /etc/NetworkManager, yours and nmcli's, and under /run/NetworkManager, netplan's; NetworkManager reads them, and nmcli shows and changes them. A dashed arrow runs from NetworkManager back up to netplan: on Ubuntu, a profile nmcli makes is saved as /etc/netplan/90-NM-UUID.yaml, and netplan generates its keyfile. Third column, ifupdown has no generator: networking.service runs ifup -a at boot and reads the interfaces file itself, as every ifup and ifdown does, keeping what is up in /run/network/ifstate. At the bottom, all three reach the kernel through netlink, as ip does, and set its interfaces, addresses and routes.
```

Netplan writes for the other two; ifupdown reads its own file. Which of them a machine runs is the first thing to find out before you change its network, and the *netplan* lesson begins with Ubuntu's answer.

## Cleaning up

```console runnable
$ sudo ip -all netns delete
```

## Mistakes

- **Reading `UP` as working.** `UP` says the interface was turned on. `LOWER_UP` says it has a carrier, and the state says whether it can carry packets.
- **Bringing up one end of a veth.** The other end is down, and this one has `NO-CARRIER`. Both ends, and in a namespace, its loopback too.
- **Deleting a primary address to leave its secondary.** With `promote_secondaries` off, the secondaries go with it. Turn it on, or add the address you keep again.
- **Writing `ip addr add` to change an address.** It adds another. `ip addr replace`, or delete the old one.
- **Putting `address` after `type veth`.** What follows `type` is the kind's own arguments: the address goes first, and the peer's after `peer`.
- **Raising the MTU at one end.** Small packets pass and big ones are dropped, so ping works and copies hang. Both ends, and every switch between them.
- **Trusting a change made with `ip` to last.** It is gone at the next boot. The distribution's configuration makes it last.
- **Parsing `ip`'s text in a script.** It changes between versions. `-j`, and `jq`.

## Check yourself

```quiz
id: ifip-carrier
question: "`ip -br link show eth0` prints `eth0 DOWN ... <NO-CARRIER,BROADCAST,MULTICAST,UP>`. What is wrong?"
options:
  - text: "The interface is on, and nothing answers at the other end of its link"
    correct: true
  - "The interface is off, and needs `ip link set dev eth0 up`"
  - "It has no IP address"
  - "Its MTU is too small for its link"
explain: "`UP` is there: it was turned on. `NO-CARRIER` says the link below has no peer, a cable unplugged, a switch port off, or a veth whose other end is down."
```

```quiz
id: ifip-unknown
question: "A dummy interface that is up shows `state UNKNOWN`. Why?"
options:
  - text: "It has no link, so its driver cannot say whether it has a carrier"
    correct: true
  - "The kernel has not finished bringing it up"
  - "It has no address"
  - "Its MAC address was made up by the kernel"
explain: "`UNKNOWN` is a dummy's and loopback's normal state when up: the flags `UP,LOWER_UP` are what to read."
```

```quiz
id: ifip-secondary
question: "`eth0` has `10.0.0.5/24`, then `10.0.0.6/24` was added, and `promote_secondaries` is off. What does `ip addr del 10.0.0.5/24 dev eth0` leave?"
options:
  - text: "No IPv4 address in 10.0.0.0/24: 10.0.0.6 was its secondary, and went with it"
    correct: true
  - "10.0.0.6/24, now the primary"
  - "10.0.0.6/24, still marked secondary"
  - "Nothing changes: a primary with secondaries cannot be deleted"
explain: "A secondary depends on its primary. With `promote_secondaries` on, the first secondary would take its place."
```

```quiz
id: ifip-mtu
question: "Two hosts on one switch: one has MTU 9000, the other 1500. What do their users see?"
options:
  - text: "Pings and small requests work, and large transfers from the first host stall"
    correct: true
  - "Nothing reaches the second host"
  - "Everything works, a little slower, as the first host fragments its packets"
  - "The interfaces refuse to come up"
explain: "Only packets bigger than 1500 bytes are lost, and those are the full-sized ones a large transfer sends. No one sends back an error for a frame dropped on its own link."
```

```quiz
id: ifip-pingsize
question: "`ping -M do -s 1472 HOST` works and `ping -M do -s 1473 HOST` fails. What is the MTU of the path?"
options:
  - text: "1500 bytes"
    correct: true
  - "1472 bytes"
  - "1473 bytes"
  - "1480 bytes"
explain: "1472 bytes of data, with an 8-byte ICMP header and a 20-byte IP header, is a 1500-byte packet: the largest that passed."
```

```quiz
id: ifip-persist
question: "An administrator fixes a machine with `sudo ip addr add 10.1.1.5/24 dev eth0`, and it works. What happens at the next boot?"
options:
  - text: "The address is gone: `ip` changes only the running kernel"
    correct: true
  - "It comes back, as `ip` saves it in /etc/network"
  - "It comes back if the interface keeps its name"
  - "It comes back as a secondary address"
explain: "`ip` writes nothing to disk. The distribution's own configuration, netplan, networkd, NetworkManager or ifupdown, is what applies addresses at boot."
```

```command
id: ifip-mtu-cmd
question: "Set the MTU of `eth0` to 9000."
accept:
  - "sudo ip link set dev eth0 mtu 9000"
  - "sudo ip link set eth0 mtu 9000"
  - "ip link set dev eth0 mtu 9000"
pattern: '^(sudo )?ip (link|l|li|lin) (set|s|se) (dev )?eth0 mtu 9000$'
explain: "`ip link set` changes an interface's settings, `mtu` among them. Both ends of the link need the same."
```

```command
id: ifip-flush-cmd
question: "Delete every IPv4 address on `eth0`, and leave its IPv6 addresses."
accept:
  - "sudo ip -4 addr flush dev eth0"
  - "sudo ip -4 address flush dev eth0"
  - "sudo ip -4 addr flush eth0"
pattern: '^(sudo )?ip (-4|-f inet|-family inet) (addr|address|a|ad|add) (flush|f|fl|flu) (dev )?eth0$'
explain: "`flush` deletes every address that matches, and `-4` limits it to IPv4."
```

## Practice

```task
id: ifip-up
title: Nothing answers
goal: |
  The namespace `a` has a veth `eth0` to `b`, whose end is up with `10.20.0.2/24`. From `a`, ping 10.20.0.2 and 127.0.0.1 both fail. Make `a` reach both: give `a`'s `eth0` the address `10.20.0.1/24`, and bring up what is down.
setup: |
  for n in a b; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add a; sudo ip netns add b
  sudo ip -n a link add eth0 type veth peer eth0 netns b
  sudo ip -n b addr add 10.20.0.2/24 dev eth0; sudo ip -n b link set lo up; sudo ip -n b link set eth0 up
hints:
  - '`sudo ip -n a -br link` shows what is down. A namespace''s loopback starts down too.'
  - '`sudo ip -n a link set dev eth0 up`, and the same for `lo`.'
  - '`sudo ip -n a addr add 10.20.0.1/24 dev eth0`.'
checks:
  - name: a reaches 10.20.0.2
    run: |
      sudo ip netns exec a ping -c 1 -w 5 10.20.0.2 > /dev/null 2>&1 && echo "10.20.0.2 answers" || echo "10.20.0.2 does not answer"
    expect: 10.20.0.2 answers
  - name: a reaches its own 127.0.0.1
    run: |
      sudo ip netns exec a ping -c 1 -w 5 127.0.0.1 > /dev/null 2>&1 && echo "127.0.0.1 answers" || echo "127.0.0.1 does not answer"
    expect: 127.0.0.1 answers
  - name: a's eth0 has 10.20.0.1/24 and no other IPv4 address
    run: |
      sudo ip -n a -4 -o addr show dev eth0 | awk '{print $4}' | paste -sd ' ' | grep . || echo "no address"
    expect: 10.20.0.1/24
solution: |
  sudo ip -n a link set dev lo up; sudo ip -n a link set dev eth0 up; sudo ip -n a addr add 10.20.0.1/24 dev eth0
```

```task
id: ifip-jumbo
title: Big packets vanish
goal: |
  The namespaces `a` and `b` share a veth link, `a` with `10.30.0.1/24` and `b` with `10.30.0.2/24`. Small pings work both ways, and a ping of 4000 bytes with the don't-fragment bit set does not. The network uses jumbo frames of 9000 bytes, and `a` has them. Fix `b` so that 4000-byte pings work both ways.
setup: |
  for n in a b; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add a; sudo ip netns add b
  sudo ip -n a link add eth0 mtu 9000 type veth peer eth0 netns b mtu 1500
  sudo ip -n a addr add 10.30.0.1/24 dev eth0; sudo ip -n b addr add 10.30.0.2/24 dev eth0
  for n in a b; do sudo ip -n $n link set lo up; sudo ip -n $n link set eth0 up; done
hints:
  - '`sudo ip -n a link show eth0` and `sudo ip -n b link show eth0`: compare their `mtu`.'
  - '`sudo ip -n b -s link show eth0` counts what it dropped.'
  - '`sudo ip -n b link set dev eth0 mtu 9000`.'
checks:
  - name: a 4000-byte ping from a to b works
    run: |
      sudo ip netns exec a ping -c 1 -w 5 -M do -s 4000 10.30.0.2 > /dev/null 2>&1 && echo "4000 bytes pass" || echo "4000 bytes are lost"
    expect: 4000 bytes pass
  - name: a 4000-byte ping from b to a works
    run: |
      sudo ip netns exec b ping -c 1 -w 5 -M do -s 4000 10.30.0.1 > /dev/null 2>&1 && echo "4000 bytes pass" || echo "4000 bytes are lost"
    expect: 4000 bytes pass
  - name: both ends have the network's MTU of 9000
    run: |
      for n in a b; do printf '%s ' $n; sudo ip -n $n -j link show eth0 | jq -r '.[0].mtu'; done
    expect: |
      a 9000
      b 9000
solution: |
  sudo ip -n b link set dev eth0 mtu 9000
```

```task
id: ifip-keep
title: Keep the second address
goal: |
  The namespace `a`'s `eth0` has `10.40.0.1/24` and `10.40.0.2/24`, and `b` reaches both. The first address must go, and the second must stay: leave `a`'s `eth0` with `10.40.0.2/24` as its only IPv4 address, answering `b`.
setup: |
  for n in a b; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add a; sudo ip netns add b
  sudo ip -n a link add eth0 type veth peer eth0 netns b
  sudo ip -n a addr add 10.40.0.1/24 dev eth0; sudo ip -n a addr add 10.40.0.2/24 dev eth0; sudo ip -n b addr add 10.40.0.9/24 dev eth0
  for n in a b; do sudo ip -n $n link set lo up; sudo ip -n $n link set eth0 up; done
hints:
  - '`sudo ip -n a addr show dev eth0`: 10.40.0.2 is `secondary`, and goes when its primary does.'
  - 'Either turn on `net.ipv4.conf.eth0.promote_secondaries` in `a` with `sudo ip netns exec a sysctl -w` first, or add 10.40.0.2 again after.'
  - '`sudo ip netns exec a sysctl -w net.ipv4.conf.eth0.promote_secondaries=1`, then `sudo ip -n a addr del 10.40.0.1/24 dev eth0`.'
checks:
  - name: a's eth0 has 10.40.0.2/24 as its only IPv4 address
    run: |
      sudo ip -n a -4 -o addr show dev eth0 | awk '{print $4}' | paste -sd ' ' | grep . || echo "no address"
    expect: 10.40.0.2/24
  - name: b reaches 10.40.0.2
    run: |
      sudo ip netns exec b ping -c 1 -w 5 10.40.0.2 > /dev/null 2>&1 && echo "10.40.0.2 answers" || echo "10.40.0.2 does not answer"
    expect: 10.40.0.2 answers
solution: |
  sudo ip netns exec a sysctl -q -w net.ipv4.conf.eth0.promote_secondaries=1; sudo ip -n a addr del 10.40.0.1/24 dev eth0
```
