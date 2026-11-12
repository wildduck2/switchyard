---
id: ipv6-routing
title: "IPv6 routing"
summary: "Route IPv6 between networks: turn on IPv6 forwarding and see how it differs from IPv4's, point hosts at a gateway's link-local address, then let a router configure its hosts with router advertisements sent by FRR, read one with `rdisc6`, and keep a router's own default route with `accept_ra`."
minutes: 35
objectives:
  - Turn on IPv6 forwarding, and say how the global and per-interface switches differ from IPv4's
  - Route through a gateway's link-local address, with the interface named
  - Start FRR's daemons for one network namespace, and configure them with `vtysh`
  - Send router advertisements with FRR, and read what a host learns from them with `ip` and `rdisc6`
  - Keep router advertisements working on a machine that forwards, with `accept_ra` set to 2
sources:
  - title: "Linux kernel: IP sysctl"
    url: https://docs.kernel.org/networking/ip-sysctl.html
  - title: "RFC 4861: Neighbor Discovery for IP version 6"
    url: https://www.rfc-editor.org/rfc/rfc4861
  - title: "RFC 4862: IPv6 Stateless Address Autoconfiguration"
    url: https://www.rfc-editor.org/rfc/rfc4862
  - title: "FRR: Zebra, router advertisement"
    url: https://docs.frrouting.org/en/latest/zebra.html
  - title: "FRR: Basic setup, network namespaces"
    url: https://docs.frrouting.org/en/latest/setup.html
  - title: "rdisc6(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/rdisc6.8.html
resources:
  - title: "FRR: VTY shell"
    url: https://docs.frrouting.org/en/latest/vtysh.html
    kind: reference
    note: "How `vtysh` finds the daemons and its own configuration, and what `-N` changes."
  - title: "RFC 4291: IP Version 6 Addressing Architecture"
    url: https://www.rfc-editor.org/rfc/rfc4291
    kind: reference
    note: "Link-local addresses, and the interface identifiers SLAAC builds from a MAC address."
---

## Forwarding, for IPv6

Build the same three machines as for IPv4: `h1` on 2001:db8:1::/64, `h2` on 2001:db8:2::/64, and the router `r` between them. Routers are often given the address **fe80::1** on every link, so that every host's gateway is the same easy address; here `r` makes no link-local address of its own, `addrgenmode none`, and gets fe80::1 instead. `nodad` skips the duplicate address check, so the addresses work at once:

```console runnable
$ for n in h1 r h2; do sudo ip netns add $n; sudo ip -n $n link set lo up; done

$ sudo ip -n h1 link add eth0 type veth peer name eth1 netns r

$ sudo ip -n h2 link add eth0 type veth peer name eth2 netns r

$ for i in 1 2; do sudo ip -n r link set eth$i addrgenmode none; done

$ for i in 1 2; do sudo ip -n r addr add fe80::1/64 dev eth$i nodad; sudo ip -n r addr add 2001:db8:$i::1/64 dev eth$i nodad; sudo ip -n r link set eth$i up; done

$ sudo ip -n h1 addr add 2001:db8:1::10/64 dev eth0 nodad; sudo ip -n h1 link set eth0 up

$ sudo ip -n h2 addr add 2001:db8:2::10/64 dev eth0 nodad; sudo ip -n h2 link set eth0 up
```

The hosts' gateway is `r`'s link-local address. Every link has fe80::/64, so a link-local address alone does not say which link to send on:

```console runnable
$ sudo ip -n h1 -6 route add default via fe80::1
Error: Egress device not specified.

$ sudo ip -n h1 -6 route add default via fe80::1 dev eth0

$ sudo ip -n h2 -6 route add default via fe80::1 dev eth0

$ sudo ip -n h1 -6 route
2001:db8:1::/64 dev eth0 proto kernel metric 256 pref medium
fe80::/64 dev eth0 proto kernel metric 256 pref medium
default via fe80::1 dev eth0 metric 1024 pref medium
```

A link-local gateway needs its `dev`. It is also the usual kind: routers learn each other's routes over link-local addresses, and hosts get their default route from one. IPv6 routes show their metric, 1024 for a route added by hand and 256 for the network of an address, and a **`pref`**erence that router advertisements can set.

IPv4 forwarding in these namespaces was copied from the first one; IPv6's starts at the kernel's default, off:

```console runnable
$ sudo ip netns exec r sysctl net.ipv6.conf.all.forwarding
net.ipv6.conf.all.forwarding = 0

$ sudo ip netns exec r nstat -n

$ sudo ip netns exec h1 ping -c 2 -W 1 2001:db8:2::10
PING 2001:db8:2::10 (2001:db8:2::10) 56 data bytes

--- 2001:db8:2::10 ping statistics ---
2 packets transmitted, 0 received, 100% packet loss, time 1057ms

$ sudo ip netns exec r nstat Ip6InReceives Ip6InAddrErrors Ip6OutForwDatagrams
#kernel
Ip6InReceives                   10                 0.0
Ip6InAddrErrors                 2                  0.0
```

The same silent drop as IPv4, counted in `Ip6InAddrErrors`. Turn it on:

```console runnable
$ sudo ip netns exec r sysctl -w net.ipv6.conf.all.forwarding=1
net.ipv6.conf.all.forwarding = 1

$ sudo ip netns exec h1 ping -c 1 2001:db8:2::10
PING 2001:db8:2::10 (2001:db8:2::10) 56 data bytes
64 bytes from 2001:db8:2::10: icmp_seq=1 ttl=63 time=0.093 ms

--- 2001:db8:2::10 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.093/0.093/0.093/0.000 ms

$ sudo ip netns exec h1 traceroute -n -q 1 2001:db8:2::10
traceroute to 2001:db8:2::10 (2001:db8:2::10), 30 hops max, 80 byte packets
 1  2001:db8:1::1  0.037 ms
 2  2001:db8:2::10  0.013 ms
```

`ttl=63` is the IPv6 **hop limit**, lowered by one at `r`, as IPv4's TTL is. `traceroute` and `tracepath` take IPv6 addresses as they are. A router with no route answers as an IPv4 one does, in IPv6's words:

```console runnable
$ sudo ip netns exec h1 ping -c 1 -W 1 2001:db8:9::10
PING 2001:db8:9::10 (2001:db8:9::10) 56 data bytes
From 2001:db8:1::1 icmp_seq=1 Destination unreachable: No route

--- 2001:db8:9::10 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
```

The per-interface switch works differently from IPv4's. Only **`all.forwarding`** decides whether the machine forwards; an interface's own `forwarding` says whether that interface behaves as a host or as a router, which is about router advertisements, below:

```console runnable
$ sudo ip netns exec r sysctl -w net.ipv6.conf.eth1.forwarding=0
net.ipv6.conf.eth1.forwarding = 0

$ sudo ip netns exec h1 ping -c 1 2001:db8:2::10
PING 2001:db8:2::10 (2001:db8:2::10) 56 data bytes
64 bytes from 2001:db8:2::10: icmp_seq=1 ttl=63 time=0.028 ms

--- 2001:db8:2::10 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.028/0.028/0.028/0.000 ms

$ sudo ip netns exec r sysctl -w net.ipv6.conf.eth1.forwarding=1
net.ipv6.conf.eth1.forwarding = 1
```

Still forwarded. To stop forwarding on one interface in IPv6, use the firewall. Keep the setting across boots as for IPv4, as `net.ipv6.conf.all.forwarding = 1` in a file in `/etc/sysctl.d`.

## Router advertisements

IPv6 hosts are seldom configured by hand. A router sends **router advertisements**, RAs, to every host on a link, every few minutes and whenever a host asks with a router solicitation. An RA says: I am a router, use me as a default gateway for this long; and here are the prefixes of this link, make yourself addresses in them. A host then builds its own address, **SLAAC**, and its default route.

Linux sends no RAs by itself; a program does. Here it is **FRR**, the routing suite this module uses from now on. FRR is a set of daemons: `zebra` keeps the routes and talks to the kernel, `mgmtd` takes the configuration, and one daemon per protocol, `ospfd`, `bgpd` and more. `vtysh` is its shell, with a command language like a hardware router's. On a machine of its own FRR runs as a service, `frr.service`, with its configuration in `/etc/frr`. To run one FRR per network namespace, each daemon starts inside its namespace with **`-N NAME`**, which gives that instance its own directory for sockets, `/run/frr/NAME`, and for configuration, `/etc/frr/NAME`.

Give `r` a third link, to a host `h3` that has no configuration at all, and start FRR's `mgmtd` and `zebra` in `r`. `-d` runs each in the background, and `--limit-fds` keeps the number of files it prepares for small:

```console runnable
$ sudo ip netns add h3; sudo ip -n h3 link set lo up

$ sudo ip -n h3 link add eth0 type veth peer name eth3 netns r

$ sudo ip -n r link set eth3 addrgenmode none

$ sudo ip -n r addr add fe80::1/64 dev eth3 nodad; sudo ip -n r addr add 2001:db8:3::1/64 dev eth3 nodad; sudo ip -n r link set eth3 up

$ sudo install -d -o frr -g frr /run/frr/r

$ for d in mgmtd zebra; do sudo ip netns exec r /usr/lib/frr/$d -d -N r --limit-fds 1024; done

$ sudo vtysh -N r -c 'show interface brief'
% Can't open configuration file /etc/frr/r/vtysh.conf due to 'No such file or directory'.
Configuration file[/etc/frr/r/frr.conf] processing failure: 11
Interface       Status  VRF             Addresses
---------       ------  ---             ---------
erspan0         down    default
eth1            up      default         + 2001:db8:1::1/64
eth2            up      default         + 2001:db8:2::1/64
eth3            up      default         + 2001:db8:3::1/64
gre0            down    default
gretap0         down    default
ip6_vti0        down    default
ip6gre0         down    default
ip6tnl0         down    default
ip_vti0         down    default
lo              up      default
sit0            down    default
tunl0           down    default
```

The daemons run as the user `frr`, so `install -d -o frr -g frr` makes their socket directory and gives it to that user; the `frr` service does the same at boot for its own `/run/frr`. `vtysh -N r` talks to the daemons of instance `r` through those sockets, and `-c` runs one command. The table has one row per interface: `Status` is the link, up or down; `VRF` is the routing domain it belongs to, `default` unless you make others; and `Addresses` lists the global addresses, `+` marking IPv6 ones. The interfaces are `r`'s, the tunnel devices too, which the kernel puts in every namespace. The first two lines came from `vtysh` itself, on its error output: it looks for its own settings and a saved configuration in `/etc/frr/r`, which this machine does not have. Give it an empty pair in a directory of your own, and point it there with `--config_dir`:

```console runnable
$ mkdir -p ~/frr/r; touch ~/frr/r/vtysh.conf ~/frr/r/frr.conf

$ sudo vtysh -N r --config_dir ~/frr -c 'show interface brief' | grep eth
eth1            up      default         + 2001:db8:1::1/64
eth2            up      default         + 2001:db8:2::1/64
eth3            up      default         + 2001:db8:3::1/64
```

Now configure RAs on `eth3`. Each `-c` is one line, as typed at the `vtysh` prompt: `configure terminal` enters configuration, `interface eth3` picks the interface, then three settings. `no ipv6 nd suppress-ra` turns RAs on, since FRR suppresses them by default; `ipv6 nd prefix` names a prefix to advertise; `ipv6 nd ra-interval 3` sends one every three seconds, so this lesson does not wait for the default of ten minutes:

```console runnable
$ sudo vtysh -N r --config_dir ~/frr -c 'configure terminal' -c 'interface eth3' -c 'ipv6 nd prefix 2001:db8:3::/64' -c 'ipv6 nd ra-interval 3' -c 'no ipv6 nd suppress-ra'

$ sudo vtysh -N r --config_dir ~/frr -c 'show running-config'
Building configuration...

Current configuration:
!
frr version 10.5.1
frr defaults traditional
hostname node1
!
interface eth3
 ipv6 nd prefix 2001:db8:3::/64
 ipv6 nd ra-interval 3
 no ipv6 nd suppress-ra
exit
!
end
```

`hostname node1` is the machine's name, which every namespace shares. Bring up `h3`'s interface, with a fixed MAC address so its address is the same each time, and give it a moment:

```console runnable
$ sudo ip -n h3 link set eth0 address 02:00:00:00:00:03

$ sudo ip -n h3 link set eth0 up; sleep 4

$ sudo ip -n h3 -6 addr show dev eth0
11: eth0@if13: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000 link-netns r
    inet6 2001:db8:3::ff:fe00:3/64 scope global dynamic mngtmpaddr proto kernel_ra
       valid_lft 2592000sec preferred_lft 604800sec
    inet6 fe80::ff:fe00:3/64 scope link proto kernel_ll
       valid_lft forever preferred_lft forever

$ sudo ip -n h3 -6 route
2001:db8:3::/64 dev eth0 proto kernel metric 256 expires 2591998sec pref medium
fe80::/64 dev eth0 proto kernel metric 256 pref medium
default via fe80::1 dev eth0 proto ra metric 1024 expires 7sec hoplimit 64 pref medium
```

`h3` has a global address it made itself from the prefix and its MAC address: 02:00:00:00:00:03 becomes the **interface identifier** `0:ff:fe00:3`, the MAC with `ff:fe` in its middle and one bit of its first byte flipped. Its link-local address is built the same way. `proto kernel_ra` says the kernel made the address from an RA, `dynamic` that it has lifetimes and goes away unless RAs renew it, and `mngtmpaddr` that it is the base for temporary addresses, which a host makes from it when privacy addresses are turned on. Many systems use a random or a hashed identifier for the address itself too, for privacy. The prefix's route `expires` with the prefix, in 30 days. The default route is **`proto ra`**, via `r`'s fe80::1, and `expires` in a few seconds unless the next RA renews it; `hoplimit 64` is the hop limit the RA told hosts to use. `h1` reaches `h3` through `r`:

```console runnable
$ sudo ip netns exec h1 ping -c 1 2001:db8:3::ff:fe00:3
PING 2001:db8:3::ff:fe00:3 (2001:db8:3::ff:fe00:3) 56 data bytes
64 bytes from 2001:db8:3::ff:fe00:3: icmp_seq=1 ttl=63 time=0.068 ms

--- 2001:db8:3::ff:fe00:3 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.068/0.068/0.068/0.000 ms
```

**`rdisc6`**, from the `ndisc6` package, sends a router solicitation and prints the RAs that answer. `-1` stops at the first:

```console runnable
$ sudo ip netns exec h3 rdisc6 -1 eth0
Soliciting ff02::2 (ff02::2) on eth0...

Hop limit                 :           64 (      0x40)
Stateful address conf.    :           No
Stateful other conf.      :           No
Mobile home agent         :           No
Router preference         :       medium
Neighbor discovery proxy  :           No
Router lifetime           :            9 (0x00000009) seconds
Reachable time            :  unspecified (0x00000000)
Retransmit time           :  unspecified (0x00000000)
 Prefix                   : 2001:db8:3::/64
  On-link                 :          Yes
  Autonomous address conf.:          Yes
  Valid time              :      2592000 (0x00278d00) seconds
  Pref. time              :       604800 (0x00093a80) seconds
 Source link-layer address: 6E:BD:FB:3D:A4:4D
 from fe80::1
```

`rdisc6` asked `ff02::2`, the address every router on a link listens to, and `r` answered from fe80::1. Line by line:

- `Hop limit` is the hop limit hosts should give their packets, the `hoplimit 64` on the route.
- `Stateful address conf.` is the **M** flag: yes would send hosts to DHCPv6 for their addresses. `Stateful other conf.` is the **O** flag: yes would send them to DHCPv6 for the rest, such as DNS servers, while they make their addresses by SLAAC.
- `Mobile home agent` and `Neighbor discovery proxy` are flags for Mobile IPv6 and for a router that answers neighbour discovery for another link; both are seldom set.
- `Router preference` breaks ties between two routers on one link, `low`, `medium` or `high`; it is the `pref medium` on the route.
- `Router lifetime` is how long to use the router as a default gateway: 9 seconds here, three times the interval, and 30 minutes with FRR's defaults. A lifetime of 0 means: I route, but do not make me your default.
- `Reachable time` and `Retransmit time` tune how hosts check their neighbours; `unspecified` leaves the hosts' own values.
- Each `Prefix` has its flags: `On-link`, hosts reach the prefix directly, and `Autonomous address conf.`, hosts may make addresses in it. `Valid time` and `Pref. time` are the address's lifetimes, the `valid_lft` and `preferred_lft` that `ip addr` showed: 30 days and 7 days.
- `Source link-layer address` is the router's MAC address, so hosts need not look it up; this one is made at random when the veth pair is created, so yours differs.

## A router that is also a host

A machine that forwards ignores RAs. That is the rule: routers send advertisements, hosts listen to them. Each interface's **`accept_ra`** is 1, which means accept them unless the machine forwards. Turn on forwarding in `h3`, as a machine that runs containers or virtual machines does, and its default route is not renewed:

```console runnable
$ sudo ip netns exec h3 sysctl -w net.ipv6.conf.all.forwarding=1
net.ipv6.conf.all.forwarding = 1

$ sudo ip netns exec h3 sysctl net.ipv6.conf.eth0.accept_ra
net.ipv6.conf.eth0.accept_ra = 1

$ sudo ip -n h3 -6 route flush proto ra; sleep 4

$ sudo ip -n h3 -6 route
2001:db8:3::/64 dev eth0 proto kernel metric 256 expires 2591995sec pref medium
fe80::/64 dev eth0 proto kernel metric 256 pref medium
```

On a real machine nothing seems wrong until the default route's lifetime runs out, half an hour later. **`accept_ra` = 2** accepts RAs even while forwarding:

```console runnable
$ sudo ip netns exec h3 sysctl -w net.ipv6.conf.eth0.accept_ra=2; sleep 4
net.ipv6.conf.eth0.accept_ra = 2

$ sudo ip -n h3 -6 route
2001:db8:3::/64 dev eth0 proto kernel metric 256 expires 2591999sec pref medium
fe80::/64 dev eth0 proto kernel metric 256 pref medium
default via fe80::1 dev eth0 proto ra metric 1024 expires 8sec hoplimit 64 pref medium
```

networkd and NetworkManager handle RAs themselves, so `accept_ra` matters less where they manage the interface. A machine set up by hand, or by a script, is where this bites.

## Cleaning up

The daemons outlive their namespace, so stop them first:

```console runnable
$ sudo ip netns pids r | xargs -r sudo kill

$ for n in h1 r h2 h3; do sudo ip netns delete $n; done; sudo rm -rf /run/frr/r; rm -rf ~/frr
```

## Mistakes

- **A link-local gateway with no `dev`.** `Egress device not specified`. Every link has fe80::/64; name the interface.
- **Turning off forwarding on one interface.** In IPv6 the per-interface switch does not stop forwarding, only `all.forwarding` does. Use the firewall.
- **Expecting `ip_forward` to cover IPv6.** IPv6 has its own `net.ipv6.conf.all.forwarding`.
- **Forwarding on a machine that gets its route by RA.** RAs are ignored, and the default route expires. Set `accept_ra` to 2.
- **FRR advertises nothing.** RAs are suppressed until `no ipv6 nd suppress-ra`.
- **A prefix advertised that the router has no route for.** Hosts make addresses, and replies to them die at the router. Give the router an address in the prefix, or a route.
- **Stopping the lab with `ip netns delete` alone.** The daemons go on running. Kill the namespace's processes first.

## Check yourself

```quiz
id: v6-dev
question: "Why does `ip -6 route add default via fe80::1` fail with `Egress device not specified`?"
options:
  - text: "Every link has fe80::/64, so the address does not say which link the gateway is on"
    correct: true
  - "IPv6 routes cannot use link-local gateways"
  - "fe80::1 is a reserved address"
  - "The default route needs a metric"
explain: "Link-local addresses repeat on every link. `dev eth0` names the one."
```

```quiz
id: v6-per-if
question: "On a Linux router, `net.ipv6.conf.all.forwarding` is 1 and `net.ipv6.conf.eth1.forwarding` is 0. Are IPv6 packets that arrive on `eth1` forwarded?"
options:
  - text: "Yes: only `all.forwarding` decides; the interface's switch makes it act as a host there"
    correct: true
  - "No: the interface a packet arrives on decides, as in IPv4"
  - "No: any interface at 0 turns forwarding off"
  - "Only to `eth1`"
explain: "IPv4's per-interface `forwarding` decides by ingress interface. IPv6's sets host or router behaviour on that interface; forwarding itself is global."
```

```quiz
id: v6-ra
question: "What does a host learn from a router advertisement?"
options:
  - text: "A default gateway and how long to use it, and the link's prefixes to make addresses in"
    correct: true
  - "Its full address, chosen by the router"
  - "The DNS server only"
  - "Every route the router knows"
explain: "The host builds its own address from an advertised prefix, SLAAC, and adds a default route `proto ra` via the router's link-local address."
```

```quiz
id: v6-forward-ra
question: "A machine gets its IPv6 default route by RA. After `sysctl -w net.ipv6.conf.all.forwarding=1`, what happens?"
options:
  - text: "RAs are ignored, and the default route disappears when its lifetime runs out"
    correct: true
  - "Nothing changes"
  - "The machine starts sending RAs"
  - "The default route is deleted at once"
explain: "`accept_ra` 1 means accept unless forwarding. Set it to 2 to accept them while forwarding."
```

```quiz
id: v6-lifetime
question: "An RA says `Router lifetime: 0`. What does a host do?"
options:
  - text: "Uses its prefixes, but does not use the router as a default gateway"
    correct: true
  - "Ignores the whole advertisement"
  - "Uses the router as its gateway forever"
  - "Removes its addresses"
explain: "The router lifetime is about the default route only. Prefixes have their own lifetimes."
```

```quiz
id: v6-frr-n
question: "What does `-N r` do for an FRR daemon or for `vtysh`?"
options:
  - text: "Names the instance: its sockets go in `/run/frr/r` and its configuration in `/etc/frr/r`"
    correct: true
  - "Moves the daemon into the network namespace `r`"
  - "Sets the router's hostname"
  - "Starts FRR without root"
explain: "`-N` is FRR's pathspace. The daemon enters the network namespace because it is started with `ip netns exec r`."
```

```command
id: v6-forward-cmd
question: "Turn on IPv6 forwarding with `sysctl`, until the next boot."
accept:
  - "sysctl -w net.ipv6.conf.all.forwarding=1"
pattern: '^(sudo )?sysctl (-w |--write )?net[./]ipv6[./]conf[./]all[./]forwarding=1$'
explain: "`all.forwarding` is the switch that decides; it also sets every interface to router behaviour."
```

```command
id: v6-gw-cmd
question: "Add an IPv6 default route through fe80::1 on `eth0`."
accept:
  - "ip -6 route add default via fe80::1 dev eth0"
pattern: '^(sudo )?ip -6 r(oute|o|)? (add|a) (default|::/0) via fe80::1 dev eth0( metric [0-9]+)?$'
explain: "A link-local gateway needs `dev`."
```

## Practice

```task
id: v6-forward
title: IPv6 across a router
goal: |
  `s1` (`2001:db8:11::10`) and `s2` (`2001:db8:12::10`) each have a default route through `sr`, which is `fe80::1` on both links. IPv4 crosses `sr`; IPv6 does not. Make `sr` forward IPv6.
setup: |
  for n in s1 sr s2; do sudo ip netns delete $n 2>/dev/null; done
  for n in s1 sr s2; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n s1 link add eth0 type veth peer name eth1 netns sr
  sudo ip -n s2 link add eth0 type veth peer name eth2 netns sr
  for i in 1 2; do sudo ip -n sr link set eth$i addrgenmode none; sudo ip -n sr addr add fe80::1/64 dev eth$i nodad; sudo ip -n sr addr add 2001:db8:1$i::1/64 dev eth$i nodad; sudo ip -n sr link set eth$i up; done
  sudo ip -n s1 addr add 2001:db8:11::10/64 dev eth0 nodad; sudo ip -n s1 link set eth0 up
  sudo ip -n s2 addr add 2001:db8:12::10/64 dev eth0 nodad; sudo ip -n s2 link set eth0 up
  for s in s1 s2; do sudo ip -n $s -6 route add default via fe80::1 dev eth0; done
  sudo ip netns exec sr sysctl -qw net.ipv6.conf.all.forwarding=0
hints:
  - 'IPv6 has its own forwarding switch, apart from `ip_forward`.'
  - 'Only the `all` one decides.'
  - '`sudo ip netns exec sr sysctl -w net.ipv6.conf.all.forwarding=1`.'
checks:
  - name: s1 reaches s2 over IPv6
    run: |
      sudo ip netns exec s1 ping -c 1 -w 5 2001:db8:12::10 > /dev/null 2>&1 && echo "2001:db8:12::10 answers" || echo "2001:db8:12::10 does not answer"
    expect: 2001:db8:12::10 answers
  - name: s2 reaches s1 over IPv6
    run: |
      sudo ip netns exec s2 ping -c 1 -w 5 2001:db8:11::10 > /dev/null 2>&1 && echo "2001:db8:11::10 answers" || echo "2001:db8:11::10 does not answer"
    expect: 2001:db8:11::10 answers
solution: |
  sudo ip netns exec sr sysctl -w net.ipv6.conf.all.forwarding=1
```

```task
id: v6-gateway
title: A host with no way out
goal: |
  `t1` has the address `2001:db8:21::10/64` on `eth0` and no default route. Its router is `fe80::1` on that link, and forwards to `2001:db8:22::10`. Give `t1` an IPv6 default route through the router.
setup: |
  for n in t1 tr t2; do sudo ip netns delete $n 2>/dev/null; done
  for n in t1 tr t2; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n t1 link add eth0 type veth peer name eth1 netns tr
  sudo ip -n t2 link add eth0 type veth peer name eth2 netns tr
  for i in 1 2; do sudo ip -n tr link set eth$i addrgenmode none; sudo ip -n tr addr add fe80::1/64 dev eth$i nodad; sudo ip -n tr addr add 2001:db8:2$i::1/64 dev eth$i nodad; sudo ip -n tr link set eth$i up; done
  sudo ip -n t1 addr add 2001:db8:21::10/64 dev eth0 nodad; sudo ip -n t1 link set eth0 up
  sudo ip -n t2 addr add 2001:db8:22::10/64 dev eth0 nodad; sudo ip -n t2 link set eth0 up
  sudo ip -n t2 -6 route add default via fe80::1 dev eth0
  sudo ip netns exec tr sysctl -qw net.ipv6.conf.all.forwarding=1
hints:
  - 'The gateway is a link-local address.'
  - 'A link-local gateway needs the interface: `dev eth0`.'
  - '`sudo ip -n t1 -6 route add default via fe80::1 dev eth0`.'
checks:
  - name: t1 has a default route through fe80::1
    run: |
      sudo ip -n t1 -6 route show default | grep -o 'via fe80::1 dev eth0' || echo "no default route through fe80::1"
    expect: via fe80::1 dev eth0
  - name: t1 reaches 2001:db8:22::10
    run: |
      sudo ip netns exec t1 ping -c 1 -w 5 2001:db8:22::10 > /dev/null 2>&1 && echo "2001:db8:22::10 answers" || echo "2001:db8:22::10 does not answer"
    expect: 2001:db8:22::10 answers
solution: |
  sudo ip -n t1 -6 route add default via fe80::1 dev eth0
```

```task
id: v6-accept-ra
title: The route that went away
goal: |
  `vh` runs virtual machines, so it forwards. It gets its own IPv6 default route from the router advertisements `vr` sends on its link, through FRR, and since forwarding was turned on that route is gone. Make `vh` accept router advertisements on `eth0` while it forwards, so the route comes back.
setup: |
  for n in vh vr; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill; done
  for n in vh vr; do for i in $(seq 1 50); do [ -z "$(sudo ip netns pids $n 2>/dev/null)" ] && break; sleep 0.1; done; sudo ip netns delete $n 2>/dev/null; done
  sudo rm -rf /run/frr/vr
  for n in vh vr; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n vh link add eth0 type veth peer name eth0 netns vr
  sudo ip -n vr link set eth0 addrgenmode none
  sudo ip -n vr addr add fe80::1/64 dev eth0 nodad; sudo ip -n vr addr add 2001:db8:31::1/64 dev eth0 nodad; sudo ip -n vr link set eth0 up
  sudo ip -n vr addr add 2001:db8:39::1/128 dev lo
  sudo ip netns exec vh sysctl -qw net.ipv6.conf.all.forwarding=1 net.ipv6.conf.eth0.accept_ra=1
  sudo ip -n vh link set eth0 up
  sudo install -d -o frr -g frr /run/frr/vr
  for d in mgmtd zebra; do sudo ip netns exec vr /usr/lib/frr/$d -d -N vr --limit-fds 1024; done
  sudo vtysh -N vr -c 'configure terminal' -c 'interface eth0' -c 'ipv6 nd prefix 2001:db8:31::/64' -c 'ipv6 nd ra-interval 3' -c 'no ipv6 nd suppress-ra' > /dev/null 2>&1
hints:
  - '`sudo ip netns exec vh sysctl net.ipv6.conf.eth0.accept_ra` is 1: accept, unless the machine forwards.'
  - 'The value that accepts RAs while forwarding is 2.'
  - '`sudo ip netns exec vh sysctl -w net.ipv6.conf.eth0.accept_ra=2`, and wait a few seconds for the next advertisement.'
checks:
  - name: vh has a default route from the router advertisements
    run: |
      for i in $(seq 1 50); do sudo ip -n vh -6 route show default | grep -q 'proto ra' && break; sleep 0.2; done
      sudo ip -n vh -6 route show default | grep -o 'via fe80::1 dev eth0 proto ra' || echo "no default route from an RA"
    expect: via fe80::1 dev eth0 proto ra
  - name: vh still forwards
    run: |
      sudo ip netns exec vh sysctl -n net.ipv6.conf.all.forwarding
    expect: "1"
  - name: vh reaches 2001:db8:39::1
    run: |
      for i in $(seq 1 50); do sudo ip -n vh -6 route show default | grep -q 'proto ra' && break; sleep 0.2; done
      sudo ip netns exec vh ping -c 1 -w 5 2001:db8:39::1 > /dev/null 2>&1 && echo "2001:db8:39::1 answers" || echo "2001:db8:39::1 does not answer"
    expect: 2001:db8:39::1 answers
solution: |
  sudo ip netns exec vh sysctl -w net.ipv6.conf.eth0.accept_ra=2
```
