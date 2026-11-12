---
id: slaac-and-router-advertisements
title: "SLAAC and router advertisements"
summary: "Announce an IPv6 prefix, a DNS server and a search domain on the lab's LAN with `radvd`, and watch the clients build their own addresses: the solicitation and the advertisement in a capture and in `rdisc6`, the addresses and the flags `ip` shows on them, temporary and stable private addresses, the DNS options the kernel leaves to a program such as `dhcpcd`, and retiring a prefix or a router with lifetimes."
minutes: 40
objectives:
  - Configure `radvd` in `radvd.conf` to announce a prefix, a DNS server and a search domain, check the file, and run it
  - "Read a router advertisement in a capture and in `rdisc6`: its flags, its router lifetime, the prefix's lifetimes and the DNS options"
  - Read the addresses a client builds, with the flags `ip` shows on them, and have it build temporary or stable private ones
  - Say what the kernel takes from an advertisement and what it leaves to a program, and let `dhcpcd` do all of it
  - Retire a prefix's addresses, or a default router, by their lifetimes
sources:
  - title: "RFC 4861: Neighbor Discovery for IP version 6"
    url: https://www.rfc-editor.org/rfc/rfc4861
  - title: "RFC 4862: IPv6 Stateless Address Autoconfiguration"
    url: https://www.rfc-editor.org/rfc/rfc4862
  - title: "RFC 8106: IPv6 Router Advertisement Options for DNS Configuration"
    url: https://www.rfc-editor.org/rfc/rfc8106
  - title: "RFC 8981: Temporary Address Extensions for Stateless Address Autoconfiguration in IPv6"
    url: https://www.rfc-editor.org/rfc/rfc8981
  - title: "radvd.conf(5)"
    url: https://manpages.debian.org/unstable/radvd/radvd.conf.5.en.html
  - title: "radvd(8)"
    url: https://manpages.debian.org/unstable/radvd/radvd.8.en.html
  - title: "Linux kernel: IP Sysctl"
    url: https://docs.kernel.org/networking/ip-sysctl.html
resources:
  - title: "rdisc6(8)"
    url: https://manpages.debian.org/unstable/ndisc6/rdisc6.8.en.html
    kind: reference
    note: "Asks for a router advertisement and prints every field and option of the answer."
  - title: "dhcpcd.conf(5)"
    url: https://manpages.debian.org/unstable/dhcpcd-base/dhcpcd.conf.5.en.html
    kind: reference
    note: "`slaac`, `ipv6rs`, `ia_na` and `ia_pd`: how dhcpcd handles router advertisements and DHCPv6."
  - title: "RFC 7217: A Method for Generating Semantically Opaque Interface Identifiers with SLAAC"
    url: https://www.rfc-editor.org/rfc/rfc7217
    kind: reference
    note: "Stable private addresses: the same on each network, different between networks, and nothing to do with the MAC."
  - title: "ArchWiki: IPv6"
    url: https://wiki.archlinux.org/title/IPv6
    kind: guide
    note: "Privacy extensions, stable private addresses, and setting up a router with radvd."
---

## Addresses with no server

*How DHCP works* had a server lend each client its address and keep a record of it. IPv6 can do that too, with DHCPv6, the next lesson; but most IPv6 networks do not need to. The router announces the network's prefix, and each machine makes its own address in it: **SLAAC**, stateless address autoconfiguration, RFC 4862. *IPv6 routing* had FRR send the announcements, the **router advertisements**; on a Linux machine that routes a LAN and runs no routing protocol, the usual program is **`radvd`**, the router advertisement daemon.

```figure slaac
```

*Stateless*: no machine keeps a record of who has which address. Each machine makes sure that no other has the one it made, with duplicate address detection, as *ARP and neighbor discovery* showed, and keeps it for as long as the advertisements say.

## The LAN, in IPv6

`dhcp-lab lan` gives `lan0` an IPv6 address too:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/dhcp-lab lan; ip -br -6 addr show lan0
lan0             UP             fd00:10::1/64 fe80::5054:ff:fe00:10fe/64
```

**`fd00:10::1/64`** is in a unique local prefix, as *IPv6 addresses* showed: the lab's has an easy global ID, where a real site picks 40 random bits. **`fe80::5054:ff:fe00:10fe`** is `lan0`'s link-local address, made from its MAC. A client, `pc1`:

```console runnable
$ sudo ip -n pc1 -6 addr show enp1s0; sudo ip -n pc1 -6 route
11: enp1s0@if13: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000 link-netnsid 0
    inet6 fe80::5054:ff:fe00:1001/64 scope link tentative proto kernel_ll
       valid_lft forever preferred_lft forever
fe80::/64 dev enp1s0 proto kernel metric 256 pref medium

$ sudo ip netns exec pc1 sysctl net.ipv6.conf.enp1s0.accept_ra net.ipv6.conf.enp1s0.autoconf net.ipv6.conf.enp1s0.addr_gen_mode net.ipv6.conf.enp1s0.use_tempaddr net.ipv6.conf.enp1s0.forwarding; sysctl net.ipv6.conf.all.forwarding
net.ipv6.conf.enp1s0.accept_ra = 1
net.ipv6.conf.enp1s0.autoconf = 1
net.ipv6.conf.enp1s0.addr_gen_mode = 0
net.ipv6.conf.enp1s0.use_tempaddr = 0
net.ipv6.conf.enp1s0.forwarding = 0
net.ipv6.conf.all.forwarding = 0
```

Only a link-local address, still **`tentative`**, since `dhcp-lab` has just made the interface; its link-local route; and no default route. Its settings are the kernel's defaults:

- **`accept_ra = 1`**: take router advertisements, since the interface does not forward.
- **`autoconf = 1`**: make addresses from the prefixes they announce.
- **`addr_gen_mode = 0`**: make interface IDs from the MAC, by EUI-64.
- **`use_tempaddr = 0`**: no temporary addresses.

The lab machine does not forward IPv6, which matters below.

## radvd

`radvd` is installed, and not running:

```console runnable
$ systemctl is-enabled radvd; systemctl is-active radvd; ls -l /etc/radvd.conf; systemctl cat radvd | grep -E "^(Exec|Condition|Type|PIDFile)"
disabled
inactive
ls: cannot access '/etc/radvd.conf': No such file or directory
ConditionPathExists=/etc/radvd.conf
Type=forking
ExecStartPre=/usr/sbin/radvd --logmethod stderr_clean --configtest
ExecStart=/usr/sbin/radvd --logmethod stderr_clean
ExecReload=/usr/sbin/radvd --logmethod stderr_clean --configtest
ExecReload=/bin/kill -HUP $MAINPID
PIDFile=/run/radvd.pid
```

It has no configuration until one is written, and its unit starts only when there is one, **`ConditionPathExists=`**. **`--configtest`** checks the file, and the unit runs it before starting radvd and before every reload, which then sends radvd a `HUP`. `--logmethod stderr_clean` sends its log to standard error, for the journal, without the time and PID it adds on a terminal. A file for `lan0`:

```console runnable
$ sudo tee /etc/radvd.conf >/dev/null <<'EOF'
> interface lan0
> {
>     AdvSendAdvert on;
>     MinRtrAdvInterval 3;
>     MaxRtrAdvInterval 10;
>     prefix fd00:10::/64
>     {
>         AdvOnLink on;
>         AdvAutonomous on;
>     };
>     RDNSS fd00:10::1
>     {
>     };
>     DNSSL lan.test
>     {
>     };
> };
> EOF
```

- **`interface lan0 { … };`**: a block for each interface to advertise on, with a `;` after each setting and each block.
- **`AdvSendAdvert on`**: send advertisements, and answer solicitations. It is `off` by default, and radvd sends nothing on an interface without it.
- **`MinRtrAdvInterval`** and **`MaxRtrAdvInterval`**: radvd sends an advertisement unasked every 3 to 10 seconds, picked at random between them. The defaults are 600 seconds and a third of that; these are short, to see them in the lab.
- **`prefix fd00:10::/64`**: a prefix to announce. **`AdvOnLink`**: the prefix's addresses are on this link, so hosts reach them directly, without a router. **`AdvAutonomous`**: hosts may make their own addresses in it, with SLAAC. Both are on by default.
- **`RDNSS`**, a recursive DNS server, and **`DNSSL`**, a DNS search list: RFC 8106's options, which put a DNS server and a search domain in the advertisement. The empty blocks take the defaults.

The test, and a typo:

```console runnable
$ sudo radvd --configtest; echo "exit $?"
[Oct 31 18:28:51] radvd (192): config file, /etc/radvd.conf, syntax ok
exit 0

$ sudo sed -i "s/AdvAutonomous on;/AdvAutonomus on;/" /etc/radvd.conf; sudo radvd --configtest; echo "exit $?"; sudo sed -i "s/AdvAutonomus on;/AdvAutonomous on;/" /etc/radvd.conf
/etc/radvd.conf:9 error: syntax error
[Oct 31 18:28:51] radvd (199): exiting, failed to read config file
exit 1
```

`AdvAutonomus`, without its second `o`, and radvd refuses the whole file, with the line.

## Starting it

```console runnable
$ sudo systemctl start radvd; sleep 1; systemctl is-active radvd; sudo journalctl -u radvd -b -o cat | tail -n 8
active
Starting radvd.service - Router advertisement daemon for IPv6...
config file, /etc/radvd.conf, syntax ok
version 2.20 started
IPv6 forwarding setting is: 0, should be 1 or 2
IPv6 forwarding seems to be disabled, but continuing anyway
Started radvd.service - Router advertisement daemon for IPv6.
```

radvd announces the machine as a router, and checks that it is one: IPv6 forwarding is off. It continues anyway. The lab machine is the LAN's router, so forwarding goes on:

```console runnable
$ sudo sysctl -w net.ipv6.conf.all.forwarding=1; sudo systemctl restart radvd; sleep 1; systemctl is-active radvd; sudo journalctl -u radvd -b -o cat | tail -n 5; ps -o user,args -C radvd
net.ipv6.conf.all.forwarding = 1
active
Stopped radvd.service - Router advertisement daemon for IPv6.
Starting radvd.service - Router advertisement daemon for IPv6...
config file, /etc/radvd.conf, syntax ok
version 2.20 started
Started radvd.service - Router advertisement daemon for IPv6.
USER     COMMAND
root     /usr/sbin/radvd --logmethod stderr_clean
root     /usr/sbin/radvd --logmethod stderr_clean
```

No warning now. There are two `radvd` processes: radvd forks a helper that keeps root's privileges, to change interface settings, so that the main process can give them up, with `-u` and a user of its own. The unit gives none, so both run as root.

## Solicitation and advertisement

A capture on `lan0`, of ICMPv6, while `pc2`'s link goes down and up, as a new machine's would:

```console runnable
$ sudo sh -c "timeout 6 tcpdump -ni lan0 -w /tmp/ra.pcap icmp6 >/dev/null 2>&1 &"; sleep 1; sudo ip -n pc2 link set enp2s0 down; sudo ip -n pc2 link set enp2s0 up; sleep 6; sudo tcpdump -n -r /tmp/ra.pcap 2>/dev/null
18:28:54.951769 IP6 fe80::5054:ff:fe00:10fe > ff02::1: ICMP6, router advertisement, length 104
18:28:55.105110 IP6 :: > ff02::1:ff00:1002: ICMP6, neighbor solicitation, who has fe80::5054:ff:fe00:1002, length 32
18:28:55.353509 IP6 :: > ff02::1:ff00:1001: ICMP6, neighbor solicitation, who has fd00:10::5054:ff:fe00:1001, length 32
18:28:56.137233 IP6 fe80::5054:ff:fe00:1002 > ff02::2: ICMP6, router solicitation, length 16
18:28:56.137516 IP6 fe80::5054:ff:fe00:10fe > fe80::5054:ff:fe00:1002: ICMP6, router advertisement, length 104
18:28:57.161441 IP6 :: > ff02::1:ff00:1002: ICMP6, neighbor solicitation, who has fd00:10::5054:ff:fe00:1002, length 32
18:28:58.888933 IP6 fe80::5054:ff:fe00:10fe > fe80::5054:ff:fe00:1002: ICMP6, neighbor solicitation, who has fe80::5054:ff:fe00:1002, length 32
18:28:58.889147 IP6 fe80::5054:ff:fe00:1002 > fe80::5054:ff:fe00:10fe: ICMP6, neighbor advertisement, tgt is fe80::5054:ff:fe00:1002, length 24
```

- **`fe80::5054:ff:fe00:10fe > ff02::1`, router advertisement**: one of radvd's own, unasked, to every node. It is sent from the router's link-local address: hosts use that address as their default gateway, as *IPv6 routing* showed.
- **`:: > ff02::1:ff00:1002`, neighbor solicitation, who has `fe80::5054:ff:fe00:1002`**: `pc2`'s duplicate address detection for its link-local address, from `::`, since it may not use the address yet, to the address's solicited-node group.
- **who has `fd00:10::5054:ff:fe00:1001`**: `pc1`'s, for the address it has just made from that advertisement.
- **`fe80::5054:ff:fe00:1002 > ff02::2`, router solicitation**: `pc2`, with its link-local address now its own, asks every router for an advertisement, rather than wait for the next.
- **router advertisement, to `fe80::5054:ff:fe00:1002`**: radvd's answer, to `pc2` alone.
- **who has `fd00:10::5054:ff:fe00:1002`**: `pc2`'s duplicate address detection for its own new address.
- The last two: the router solicitation gave the lab machine `pc2`'s MAC, and an entry in its neighbour table; it used the entry for its answer, and checks it, as *ARP and neighbor discovery* showed, with a solicitation to that MAC. `pc2` answers.

The advertisements, field by field:

```console runnable
$ sudo tcpdump -nv -r /tmp/ra.pcap 2>/dev/null | grep -A 16 "router advertisement" | head -n 18
18:28:54.951769 IP6 (flowlabel 0xcef97, hlim 255, next-header ICMPv6 (58), payload length 104) fe80::5054:ff:fe00:10fe > ff02::1: [icmp6 sum ok] ICMP6, router advertisement, length 104
	hop limit 64, Flags [none], pref medium, router lifetime 30s, reachable time 0ms, retrans timer 0ms
	  prefix info option (3), length 32 (4): fd00:10::/64, Flags [onlink, auto], valid time 86400s, pref. time 14400s
	  rdnss option (25), length 24 (3):  lifetime 30s, addr: fd00:10::1
	  dnssl option (31), length 24 (3):  lifetime 30s, domain(s): lan.test.
	  source link-address option (1), length 8 (1): 52:54:00:00:10:fe
18:28:55.105110 IP6 (hlim 255, next-header ICMPv6 (58), payload length 32) :: > ff02::1:ff00:1002: [icmp6 sum ok] ICMP6, neighbor solicitation, length 32, who has fe80::5054:ff:fe00:1002
	  unknown option (14), length 8 (1):
	  0x0000:  4870 e7bd c78a
18:28:55.353509 IP6 (hlim 255, next-header ICMPv6 (58), payload length 32) :: > ff02::1:ff00:1001: [icmp6 sum ok] ICMP6, neighbor solicitation, length 32, who has fd00:10::5054:ff:fe00:1001
	  unknown option (14), length 8 (1):
	  0x0000:  f11b cfcd 6849
18:28:56.137233 IP6 (hlim 255, next-header ICMPv6 (58), payload length 16) fe80::5054:ff:fe00:1002 > ff02::2: [icmp6 sum ok] ICMP6, router solicitation, length 16
	  source link-address option (1), length 8 (1): 52:54:00:00:10:02
18:28:56.137516 IP6 (flowlabel 0x436b7, hlim 255, next-header ICMPv6 (58), payload length 104) fe80::5054:ff:fe00:10fe > fe80::5054:ff:fe00:1002: [icmp6 sum ok] ICMP6, router advertisement, length 104
	hop limit 64, Flags [none], pref medium, router lifetime 30s, reachable time 0ms, retrans timer 0ms
	  prefix info option (3), length 32 (4): fd00:10::/64, Flags [onlink, auto], valid time 86400s, pref. time 14400s
	  rdnss option (25), length 24 (3):  lifetime 30s, addr: fd00:10::1
```

- **`hlim 255`**: neighbor discovery is always sent with a hop limit of 255, and a host drops an advertisement that came with less, since it must have come through a router.
- **`hop limit 64`**: the hop limit hosts are to put on their own packets.
- **`Flags [none]`**: neither **M**, *managed*, which would send hosts to DHCPv6 for their addresses, nor **O**, *other*, which would send them there for the rest of their settings. The next lesson sets them.
- **`router lifetime 30s`**: hosts may use this router as their default gateway for 30 seconds from this advertisement, and each new one starts it again. radvd's default is three times `MaxRtrAdvInterval`. 0 would say: not a default router.
- **`reachable time 0ms, retrans timer 0ms`**: 0 is unspecified, and hosts keep their own neighbour timers.
- **`prefix info`**: the prefix, its **`onlink`** and **`auto`** flags, and its two lifetimes: **valid** for a day, how long an address in it may be used at all, and **preferred** for four hours, how long it is used for new connections. radvd's defaults.
- **`rdnss`** and **`dnssl`**: the DNS server and the search domain, each for 30 seconds, again three times `MaxRtrAdvInterval`.
- **`source link-address`**: the router's MAC, so hosts need not ask for it.
- The solicitations carry **option 14**, which `tcpdump` does not name: a nonce. The kernel adds one to its duplicate address detection, for RFC 7527: a solicitation that comes back with its own nonce is its own, looped back by the network, and not a sign that another machine has the address.

## The address

`pc1`, a few seconds after the advertisement:

```console runnable
$ sleep 2; sudo ip -n pc1 -6 addr show enp1s0; sudo ip -n pc1 -6 route
11: enp1s0@if13: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000 link-netnsid 0
    inet6 fd00:10::5054:ff:fe00:1001/64 scope global dynamic mngtmpaddr proto kernel_ra
       valid_lft 86398sec preferred_lft 14398sec
    inet6 fe80::5054:ff:fe00:1001/64 scope link proto kernel_ll
       valid_lft forever preferred_lft forever
fd00:10::/64 dev enp1s0 proto kernel metric 256 expires 86397sec pref medium
fe80::/64 dev enp1s0 proto kernel metric 256 pref medium
default via fe80::5054:ff:fe00:10fe dev enp1s0 proto ra metric 1024 expires 27sec hoplimit 64 pref medium
```

- **`fd00:10::5054:ff:fe00:1001/64`**: the prefix, and the same interface ID as the link-local address, made from the MAC `52:54:00:00:10:01` by EUI-64.
- **`scope global dynamic`**: an address that can reach beyond the link, with lifetimes, **`valid_lft`** and **`preferred_lft`**, counting down from the advertisement's day and four hours. Each advertisement sets them again.
- **`mngtmpaddr`**: the kernel may make temporary addresses from it, below. **`proto kernel_ra`**: the kernel made it from a router advertisement, where `kernel_ll` is the link-local one.
- **`fd00:10::/64 … expires`**: the on-link route, for the prefix's valid lifetime.
- **`default via fe80::5054:ff:fe00:10fe … proto ra … expires 27sec`**: the default route, through the router's link-local address, for the rest of the router lifetime.

`rdisc6`, from the package `ndisc6`, sends a solicitation and prints the answer:

```console runnable
$ sudo ip netns exec pc1 rdisc6 enp1s0
Soliciting ff02::2 (ff02::2) on enp1s0...

Hop limit                 :           64 (      0x40)
Stateful address conf.    :           No
Stateful other conf.      :           No
Mobile home agent         :           No
Router preference         :       medium
Neighbor discovery proxy  :           No
Router lifetime           :           30 (0x0000001e) seconds
Reachable time            :  unspecified (0x00000000)
Retransmit time           :  unspecified (0x00000000)
 Prefix                   : fd00:10::/64
  On-link                 :          Yes
  Autonomous address conf.:          Yes
  Valid time              :        86400 (0x00015180) seconds
  Pref. time              :        14400 (0x00003840) seconds
 Recursive DNS server     : fd00:10::1
  DNS server lifetime     :           30 (0x0000001e) seconds
 DNS search list          : lan.test
  DNS search list lifetime:           30 (0x0000001e) seconds
 Source link-layer address: 52:54:00:00:10:FE
 from fe80::5054:ff:fe00:10fe
```

The same advertisement, in words: `Stateful address conf.` and `Stateful other conf.` are the M and O flags, `No`; the prefix, on-link and autonomous; and the DNS options.

`rdisc6` listens for 4 seconds after its solicitation and prints every advertisement that comes in that time, so when radvd's next unsolicited one falls inside those 4 seconds, the same block is printed twice. `rdisc6 -1` stops at the first one, which is what a script wants.

## DNS, from the advertisement

```console runnable
$ sudo ip netns exec pc1 cat /etc/resolv.conf | grep -c .; sudo ip netns exec pc1 ping -6 -c 1 -W 2 fd00:10::1 | head -n 2
0
PING fd00:10::1 (fd00:10::1) 56 data bytes
64 bytes from fd00:10::1: icmp_seq=1 ttl=64 time=0.065 ms
```

`pc1`'s `resolv.conf`, its own, from `/etc/netns/pc1`, is still empty: the kernel takes addresses and routes from an advertisement, and leaves the DNS options to a program. systemd-networkd and NetworkManager read them, as does `dhcpcd`, below. The address works.

## Temporary addresses

An address made from the MAC follows a laptop from network to network, as *IPv6 addresses* said. **`use_tempaddr`** adds **temporary addresses**, RFC 8981's: a random interface ID for each prefix, replaced every day. 1 makes them, and 2 also uses them, rather than the stable address, for the connections the machine opens. A new value applies to the addresses made after it, so the link goes down and up:

```console runnable
$ sudo ip netns exec pc1 sysctl -w net.ipv6.conf.enp1s0.use_tempaddr=2; sudo ip -n pc1 link set enp1s0 down; sudo ip -n pc1 link set enp1s0 up; sudo ip -n pc1 -6 addr show enp1s0 | grep inet6; sleep 6; sudo ip -n pc1 -6 addr show enp1s0
net.ipv6.conf.enp1s0.use_tempaddr = 2
    inet6 fe80::5054:ff:fe00:1001/64 scope link tentative proto kernel_ll
11: enp1s0@if13: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000 link-netnsid 0
    inet6 fd00:10::e37f:8f67:98:4dd7/64 scope global temporary dynamic
       valid_lft 86398sec preferred_lft 14398sec
    inet6 fd00:10::5054:ff:fe00:1001/64 scope global dynamic mngtmpaddr proto kernel_ra
       valid_lft 86398sec preferred_lft 14398sec
    inet6 fe80::5054:ff:fe00:1001/64 scope link proto kernel_ll
       valid_lft forever preferred_lft forever
```

Just after the link came up, only the link-local address, tentative. Six seconds later, two addresses in the prefix: **`temporary`**, with a random ID, and the EUI-64 one, still there for connections to the machine. A temporary address's preferred lifetime is the smaller of the prefix's and the kernel's own, a day by default, **`temp_prefered_lft`**; when it ends, the kernel makes a new one, and the old one stays, deprecated, until its valid lifetime ends, for the connections that use it.

## Stable private addresses

A server, or a machine that others find by its address, wants one that stays; but the MAC need not be in it. **`addr_gen_mode = 3`** makes **stable private** IDs, RFC 7217's, from a secret, the network's prefix and the interface: the same each time the interface comes up on this network, different on every other, and nothing to do with the MAC. Temporary addresses go off again, to see it alone:

```console runnable
$ sudo ip netns exec pc1 sysctl -w net.ipv6.conf.enp1s0.use_tempaddr=0 net.ipv6.conf.enp1s0.addr_gen_mode=3; sudo ip -n pc1 link set enp1s0 down; sudo ip -n pc1 link set enp1s0 up; sleep 6; sudo ip -n pc1 -6 addr show enp1s0
net.ipv6.conf.enp1s0.use_tempaddr = 0
net.ipv6.conf.enp1s0.addr_gen_mode = 3
11: enp1s0@if13: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000 link-netnsid 0
    inet6 fd00:10::eae:ea21:2afa:1f15/64 scope global dynamic mngtmpaddr stable-privacy proto kernel_ra
       valid_lft 86396sec preferred_lft 14396sec
    inet6 fe80::a68c:b5d:cf24:2933/64 scope link stable-privacy proto kernel_ll
       valid_lft forever preferred_lft forever
```

Both the link-local and the global address are **`stable-privacy`** now. With `addr_gen_mode = 2`, the secret is the one written to the interface's `stable_secret`, which a sysctl file can set at every boot; with 3 and no secret written, the kernel picks a random one, so the addresses change when the machine starts again.

## dhcpcd does it all

`dhcpcd`, from *DHCP clients*, handles advertisements itself, in IPv6 mode. Its configuration, the lab's copy for `pc2` and the machine's own:

```console runnable
$ grep -nE "^(slaac|ipv6rs|ipv4only|ipv6only|noipv6)" /etc/netns/pc2/dhcpcd.conf /etc/dhcpcd.conf
/etc/netns/pc2/dhcpcd.conf:43:slaac private
/etc/dhcpcd.conf:43:slaac private
```

**`slaac private`**: dhcpcd makes RFC 7217 addresses of its own. `pc2`:

```console runnable
$ sudo ip netns exec pc2 dhcpcd -6 enp2s0 2>&1 | tail -n 8; sleep 3; sudo ip -n pc2 -6 addr show enp2s0; sudo ip netns exec pc2 cat /etc/resolv.conf; sudo ip netns exec pc2 sysctl net.ipv6.conf.enp2s0.accept_ra
network namespace: pc2
DUID 00:03:00:01:52:54:00:00:10:02
enp2s0: IAID 00:00:10:02
enp2s0: soliciting an IPv6 router
enp2s0: Router Advertisement from fe80::5054:ff:fe00:10fe
enp2s0: adding address fd00:10::8c42:690b:f12d:ef7b/64
enp2s0: adding route to fd00:10::/64
enp2s0: adding default route via fe80::5054:ff:fe00:10fe
11: enp2s0@if14: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000 link-netnsid 0
    inet6 fd00:10::8c42:690b:f12d:ef7b/64 scope global dynamic mngtmpaddr noprefixroute
       valid_lft 86398sec preferred_lft 14398sec
    inet6 fd00:10::5054:ff:fe00:1002/64 scope global dynamic mngtmpaddr proto kernel_ra
       valid_lft 86388sec preferred_lft 14388sec
    inet6 fe80::5054:ff:fe00:1002/64 scope link proto kernel_ll
       valid_lft forever preferred_lft forever
# Generated by dhcpcd from enp2s0.ra
# /etc/resolv.conf.head can replace this line
search lan.test
nameserver fd00:10::1
# /etc/resolv.conf.tail can replace this line
net.ipv6.conf.enp2s0.accept_ra = 0
```

- dhcpcd sent a router solicitation, got the advertisement, and made its own address, `fd00:10::8c42:690b:f12d:ef7b`, with the routes. Its `DUID` and `IAID` are for DHCPv6, the next lesson.
- It turned the kernel's handling off, **`accept_ra = 0`**, so that the two do not both act on the advertisements. The kernel's own address, `fd00:10::5054:ff:fe00:1002`, made when `pc2`'s link came up in the capture above, stays until its lifetime ends, since nothing renews it now.
- **`noprefixroute`**: the kernel adds no route for the address's prefix, since dhcpcd adds it.
- `resolv.conf` has the DNS server and the search domain, *generated by dhcpcd from enp2s0.ra*: from the router advertisement's RDNSS and DNSSL options.

## Retiring a prefix, or a router

Every advertisement sets the lifetimes again, so a router changes what hosts do by announcing other ones. A preferred lifetime of 0 **deprecates** the prefix's addresses: the hosts keep them, for the connections that use them, and use other addresses for new ones, as when a network is moving to a new prefix. `systemctl reload` tests the file and has radvd read it again:

```console runnable
$ sudo sed -i "s/AdvAutonomous on;/AdvAutonomous on;\n        AdvPreferredLifetime 0;/" /etc/radvd.conf; sudo radvd --configtest 2>&1 | tail -n 1; sudo systemctl reload radvd; sleep 12; sudo ip -n pc1 -6 addr show enp1s0 | grep -A1 "fd00"
[Oct 31 18:29:23] radvd (377): config file, /etc/radvd.conf, syntax ok
    inet6 fd00:10::eae:ea21:2afa:1f15/64 scope global deprecated dynamic mngtmpaddr stable-privacy proto kernel_ra
       valid_lft 86398sec preferred_lft 0sec
```

**`deprecated`**, **`preferred_lft 0sec`**, and still a day of `valid_lft`. A valid lifetime cannot be cut short so easily: RFC 4862 has hosts keep at least two hours of an existing prefix's valid lifetime, whatever an advertisement says, so that a forged one cannot take a machine's addresses away at once.

A router lifetime of 0 says: I am not a default router. Hosts drop their default route through it, and keep their addresses:

```console runnable
$ sudo sed -i "s/MaxRtrAdvInterval 10;/MaxRtrAdvInterval 10;\n    AdvDefaultLifetime 0;/" /etc/radvd.conf; sudo systemctl reload radvd; sleep 12; sudo ip -n pc1 -6 route show default | grep -c .; sudo ip netns exec pc1 rdisc6 enp1s0 | grep -E "lifetime|Stateful"
0
Stateful address conf.    :           No
Stateful other conf.      :           No
Router lifetime           :            0 (0x00000000) seconds
  DNS server lifetime     :           30 (0x0000001e) seconds
  DNS search list lifetime:           30 (0x0000001e) seconds
```

The file, as it now is:

```console runnable
$ cat /etc/radvd.conf
interface lan0
{
    AdvSendAdvert on;
    MinRtrAdvInterval 3;
    MaxRtrAdvInterval 10;
    AdvDefaultLifetime 0;
    prefix fd00:10::/64
    {
        AdvOnLink on;
        AdvAutonomous on;
        AdvPreferredLifetime 0;
    };
    RDNSS fd00:10::1
    {
    };
    DNSSL lan.test
    {
    };
};

$ sudo ip netns exec pc2 dhcpcd -6 -x enp2s0 2>&1; sudo systemctl stop radvd; echo done
sending signal TERM to pid 318
waiting for pid 318 to exit
done
```

```mistakes
- **Leaving `AdvSendAdvert on` out.** It is off by default, and radvd advertises nothing on that interface.
- **A typo in `radvd.conf`.** radvd refuses the whole file. `radvd --configtest` names the line, and `systemctl reload radvd` runs it first, so a bad file is not loaded.
- **Expecting the kernel to set the DNS server from the advertisement.** It takes the addresses and the routes; the RDNSS and DNSSL options need systemd-networkd, NetworkManager, `dhcpcd` or another program.
- **Announcing a prefix that is not a /64 for SLAAC.** Hosts make 64-bit interface IDs, and ignore an autonomous prefix of another length.
- **Cutting a prefix's valid lifetime to take its addresses away.** Hosts keep at least two hours of it, whatever an advertisement says. A preferred lifetime of 0 deprecates the addresses at once.
- **Using a temporary address for a server.** It changes every day. Servers, and machines that others find by address, want a stable address, EUI-64 or stable private.
- **Letting two programs act on advertisements.** dhcpcd sets `accept_ra` to 0 and makes its own addresses; an address the kernel made before stays, as `pc2`'s did, and a second program would make more.
```

```quiz
id: slaac-dns
question: "`pc1` has an address in `fd00:10::/64` and a default route from radvd's advertisements, which carry an RDNSS option, but its `resolv.conf` is empty. Why?"
options:
  - text: "The kernel takes addresses and routes from an advertisement; the DNS options need a program such as networkd, NetworkManager or `dhcpcd`"
    correct: true
  - "The O flag is not set"
  - "RDNSS works only with DHCPv6"
  - "`autoconf` is 0"
explain: "RFC 8106's options are in the advertisement, as `rdisc6` shows; the kernel ignores them. The O flag would send hosts to DHCPv6 for their DNS server instead."
```

```quiz
id: slaac-flags
question: "`rdisc6` shows `Stateful address conf.: No`, `Stateful other conf.: No`, and one prefix with `Autonomous address conf.: Yes`. What does a host do?"
options:
  - text: "Makes its own address in the prefix, and uses no DHCPv6"
    correct: true
  - "Asks DHCPv6 for an address"
  - "Asks DHCPv6 for its DNS server only"
  - "Waits for a prefix with the M flag"
explain: "The M flag, `Stateful address conf.`, would send it to DHCPv6 for addresses, and the O flag, `Stateful other conf.`, for the other settings. With both off, the advertisement is all there is."
```

```quiz
id: slaac-deprecated
question: "After radvd announces the prefix with `AdvPreferredLifetime 0`, `ip` shows `pc1`'s address as `deprecated`, with `preferred_lft 0sec` and `valid_lft 86398sec`. What does that mean?"
options:
  - text: "pc1 keeps the address, for connections that use it, but uses other addresses for new ones"
    correct: true
  - "The address is gone"
  - "The address failed duplicate address detection"
  - "The prefix has moved to DHCPv6"
explain: "The preferred lifetime is how long an address is used for new connections; the valid lifetime, how long it may be used at all."
```

```quiz
id: slaac-router
question: "radvd's file gets `AdvDefaultLifetime 0;`, and radvd is reloaded. What happens on `pc1`?"
options:
  - text: "Its default route through the lab machine goes, and its addresses stay"
    correct: true
  - "Its addresses go, and its default route stays"
  - "Both go"
  - "Nothing, until the prefix's valid lifetime ends"
explain: "The router lifetime is about the router's use as a default gateway only. A router lifetime of 0 says: not a default router."
```

```quiz
id: slaac-temp
question: "`use_tempaddr` is 2 on `pc1`'s interface. Which address does it use for a connection it opens to `fd00:10::1`?"
options:
  - text: "The temporary one, with the random interface ID"
    correct: true
  - "The EUI-64 one"
  - "The link-local one"
  - "Whichever is older"
explain: "1 makes temporary addresses and still prefers the stable one; 2 makes them and prefers them, for the connections the machine opens."
```

```task
id: slaac-announce
title: Announce the LAN's prefix
goal: |
  In the lab machine, nothing advertises IPv6 on `lan0`. Run `radvd` as a service, announcing `fd00:10::/64` on `lan0` for hosts to make addresses in, with `fd00:10::1` as the DNS server and `lan.test` as the search domain, so that `pc1` gets an address in the prefix.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dhcp-lab lan'
  lab run 'for i in $(seq 1 40); do t=$(ip -6 addr show tentative; ip -n pc1 -6 addr show tentative; ip -n pc2 -6 addr show tentative); [ -z "$t" ] && break; sleep 0.25; done'
hints:
  - '`/etc/radvd.conf` takes an `interface lan0 { … };` block, with `AdvSendAdvert on;` and a `prefix fd00:10::/64 { };` block in it.'
  - '`RDNSS fd00:10::1 { };` and `DNSSL lan.test { };` go in the interface block. `sudo radvd --configtest` checks the file.'
  - '`sudo ip netns exec pc1 rdisc6 enp1s0` shows what `pc1` is told.'
checks:
  - name: radvd runs
    run: |
      lab run 'systemctl is-active radvd'
    expect: active
  - name: pc1 has an address in fd00:10::/64
    run: |
      lab run 'for i in $(seq 1 60); do ip -n pc1 -6 addr show enp1s0 scope global | grep -q "inet6 fd00:10::" && break; sleep 0.5; done; ip -n pc1 -6 addr show enp1s0 scope global' | grep -Eo 'inet6 fd00:10::[0-9a-f:]+/64' | head -n 1 | sed 's/.*/an address in fd00:10::\/64/'
    expect: an address in fd00:10::/64
  - name: the advertisement names the DNS server and the search domain
    run: |
      lab run 'ip netns exec pc1 rdisc6 -1 enp1s0' | grep -E '^ (Recursive DNS server|DNS search list) +:' | sed 's/  */ /g; s/^ //; s/ $//'
    expect: |
      Recursive DNS server : fd00:10::1
      DNS search list : lan.test
solution: |
  lab run 'printf "%s\n" "interface lan0" "{" "    AdvSendAdvert on;" "    prefix fd00:10::/64" "    {" "    };" "    RDNSS fd00:10::1" "    {" "    };" "    DNSSL lan.test" "    {" "    };" "};" > /etc/radvd.conf; systemctl start radvd'
```

```task
id: slaac-stable
title: An address without the MAC
goal: |
  In the lab machine, radvd announces `fd00:10::/64` on `lan0`, and `pc1` has made its address in it from its MAC. Have `pc1`'s `enp1s0` make stable private addresses instead, RFC 7217's, from a secret the kernel picks, so that its address in the prefix no longer carries the MAC.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dhcp-lab lan'
  lab run 'cat > /etc/radvd.conf' <<'EOF'
  interface lan0
  {
      AdvSendAdvert on;
      MinRtrAdvInterval 3;
      MaxRtrAdvInterval 10;
      prefix fd00:10::/64
      {
      };
  };
  EOF
  lab run 'for i in $(seq 1 40); do t=$(ip -6 addr show tentative; ip -n pc1 -6 addr show tentative; ip -n pc2 -6 addr show tentative); [ -z "$t" ] && break; sleep 0.25; done'
  lab run 'sysctl -q -w net.ipv6.conf.all.forwarding=1; systemctl start radvd' >/dev/null 2>&1
hints:
  - '`addr_gen_mode`, in `net.ipv6.conf.enp1s0`, chooses how interface IDs are made; set it with `sudo ip netns exec pc1 sysctl -w …`.'
  - 'The kernel makes addresses with the new mode the next time the link comes up: `sudo ip -n pc1 link set enp1s0 down`, then `up`.'
checks:
  - name: pc1 makes stable private addresses
    run: |
      lab run 'ip netns exec pc1 sysctl -n net.ipv6.conf.enp1s0.addr_gen_mode' | sed 's/^[23]$/stable private/'
    expect: stable private
  - name: its address in the prefix is stable private, not from the MAC
    run: |
      lab run 'for i in $(seq 1 60); do ip -n pc1 -6 addr show enp1s0 scope global | grep -q "inet6 fd00:10::.*stable-privacy" && break; sleep 0.5; done; ip -n pc1 -6 addr show enp1s0 scope global' | grep 'inet6 fd00:10::' | sed -e 's/.*5054:ff:fe00:1001.*/made from the MAC/' -e 's/.*stable-privacy.*/stable private/' | sort -u
    expect: stable private
solution: |
  lab run 'ip netns exec pc1 sysctl -w net.ipv6.conf.enp1s0.addr_gen_mode=3; ip -n pc1 link set enp1s0 down; ip -n pc1 link set enp1s0 up' >/dev/null
```

```task
id: slaac-retire
title: Moving off a router
goal: |
  In the lab machine, radvd announces `fd00:10::/64` on `lan0`, and `pc1` has an address in it and a default route through the lab machine. The LAN is moving to another router and another prefix. Change radvd's announcements so that the LAN's hosts stop using the lab machine as their default router, and stop using their addresses in `fd00:10::/64` for new connections, while they keep those addresses for the connections that use them. Keep radvd running.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dhcp-lab lan'
  lab run 'cat > /etc/radvd.conf' <<'EOF'
  interface lan0
  {
      AdvSendAdvert on;
      MinRtrAdvInterval 3;
      MaxRtrAdvInterval 10;
      prefix fd00:10::/64
      {
          AdvOnLink on;
          AdvAutonomous on;
      };
  };
  EOF
  lab run 'for i in $(seq 1 40); do t=$(ip -6 addr show tentative; ip -n pc1 -6 addr show tentative; ip -n pc2 -6 addr show tentative); [ -z "$t" ] && break; sleep 0.25; done'
  lab run 'sysctl -q -w net.ipv6.conf.all.forwarding=1; systemctl start radvd' >/dev/null 2>&1
hints:
  - 'A router lifetime of 0, `AdvDefaultLifetime 0;` in the interface block, says: not a default router.'
  - 'A preferred lifetime of 0, `AdvPreferredLifetime 0;` in the prefix block, deprecates the prefix''s addresses.'
  - '`sudo systemctl reload radvd` tests the file and has radvd read it; the next advertisement, within ten seconds, carries the change.'
checks:
  - name: radvd runs
    run: |
      lab run 'systemctl is-active radvd'
    expect: active
  - name: pc1 has no default route
    run: |
      lab run 'for i in $(seq 1 60); do [ -z "$(ip -n pc1 -6 route show default)" ] && break; sleep 0.5; done; ip -n pc1 -6 route show default | grep -c .'
    expect: "0"
  - name: pc1 keeps its address, deprecated
    run: |
      lab run 'for i in $(seq 1 60); do ip -n pc1 -6 addr show enp1s0 scope global | grep -q "inet6 fd00:10::.*deprecated" && break; sleep 0.5; done; ip -n pc1 -6 addr show enp1s0 scope global' | grep 'inet6 fd00:10::' | sed -e 's/.*deprecated.*/kept, deprecated/' -e 's/.*inet6 fd00:10::.*/kept, still preferred/' | sort -u
    expect: kept, deprecated
solution: |
  lab run 'sed -i -e "s/MaxRtrAdvInterval 10;/MaxRtrAdvInterval 10;\n    AdvDefaultLifetime 0;/" -e "s/AdvAutonomous on;/AdvAutonomous on;\n        AdvPreferredLifetime 0;/" /etc/radvd.conf; systemctl reload radvd'
```
