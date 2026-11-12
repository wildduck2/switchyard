---
id: routing-between-networks
title: "Routing between networks"
summary: "Join two networks with a machine between them, turn its forwarding on and off and watch what each does to a packet, follow the hops with `traceroute`, add a third network behind a second router and find the missing route back with the kernel's counters, and turn on reverse path filtering against forged source addresses."
minutes: 40
objectives:
  - Give hosts a route to a router, and say why a host with no route fails at once
  - Turn forwarding on and off with `sysctl` and `/proc/sys/net/ipv4/ip_forward`, per machine and per interface, and say how to keep it across boots
  - Read the hops of a path with `traceroute` and `tracepath`, and the TTL a reply arrives with
  - Route to a network two routers away, and find a missing route back from the counters `nstat` shows
  - Turn on strict reverse path filtering, and say what it drops and why Ubuntu chooses the loose mode
sources:
  - title: "Linux kernel: IP sysctl"
    url: https://docs.kernel.org/networking/ip-sysctl.html
  - title: "sysctl.d(5)"
    url: https://man7.org/linux/man-pages/man5/sysctl.d.5.html
  - title: "traceroute(8)"
    url: https://man7.org/linux/man-pages/man8/traceroute.8.html
  - title: "tracepath(8)"
    url: https://man7.org/linux/man-pages/man8/tracepath.8.html
  - title: "LPI 109.3: Basic network troubleshooting"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#109.3_Basic_network_troubleshooting
resources:
  - title: "RFC 1812: Requirements for IP Version 4 Routers"
    url: https://www.rfc-editor.org/rfc/rfc1812
    kind: reference
    note: "What a router must do with a packet: decrement the TTL, answer with ICMP, and when not to."
  - title: "RFC 3704: Ingress Filtering for Multihomed Networks"
    url: https://www.rfc-editor.org/rfc/rfc3704
    kind: reference
    note: "Strict and loose reverse path filtering, and why strict breaks a network with more than one way in."
---

## Two networks and a machine between them

A **router** is a machine on two or more networks that passes packets from one to another. Any Linux machine can be one. Build two networks with a router between them: `h1` on `10.1.0.0/24`, `h2` on `10.2.0.0/24`, and `r` on both, joined by two veth pairs:

```console runnable
$ for n in h1 r h2; do sudo ip netns add $n; sudo ip -n $n link set lo up; done

$ sudo ip -n h1 link add eth0 type veth peer name eth1 netns r

$ sudo ip -n h2 link add eth0 type veth peer name eth2 netns r

$ sudo ip -n h1 addr add 10.1.0.10/24 dev eth0; sudo ip -n h1 link set eth0 up

$ sudo ip -n h2 addr add 10.2.0.10/24 dev eth0; sudo ip -n h2 link set eth0 up

$ sudo ip -n r addr add 10.1.0.1/24 dev eth1; sudo ip -n r link set eth1 up

$ sudo ip -n r addr add 10.2.0.1/24 dev eth2; sudo ip -n r link set eth2 up
```

`h1` knows only its own network, and fails at once:

```console runnable
$ sudo ip -n h1 route
10.1.0.0/24 dev eth0 proto kernel scope link src 10.1.0.10

$ sudo ip netns exec h1 ping -c 1 10.2.0.10
ping: connect: Network is unreachable
```

`Network is unreachable` is `h1`'s own kernel: no route matched, so the packet was never sent. Each host needs a route to the other network through `r`, and the default route is the usual one:

```console runnable
$ sudo ip -n h1 route add default via 10.1.0.1

$ sudo ip -n h2 route add default via 10.2.0.1
```

## Forwarding

A machine passes packets on only when **forwarding** is on. Linux keeps the switch for IPv4 in **`net.ipv4.ip_forward`**, which is also the file `/proc/sys/net/ipv4/ip_forward`:

```console runnable
$ sudo ip netns exec r sysctl net.ipv4.ip_forward
net.ipv4.ip_forward = 1
```

It is on. An Ubuntu machine starts with 0, a host; the namespaces here copy their IPv4 settings from the first namespace the kernel made, and the machine that runs this sandbox turned forwarding on there. So turn it off, and see what a host does with a packet that is not for it:

```console runnable
$ sudo ip netns exec r sysctl -w net.ipv4.ip_forward=0
net.ipv4.ip_forward = 0

$ sudo ip netns exec r nstat -n

$ sudo ip netns exec h1 ping -c 2 -W 1 10.2.0.10
PING 10.2.0.10 (10.2.0.10) 56(84) bytes of data.

--- 10.2.0.10 ping statistics ---
2 packets transmitted, 0 received, 100% packet loss, time 1018ms

$ sudo ip netns exec r nstat IpInReceives IpInAddrErrors IpForwDatagrams
#kernel
IpInReceives                    2                  0.0
IpInAddrErrors                  2                  0.0
```

The pings left `h1` and reached `r`, which dropped them without a word. **`nstat`** prints the counters that changed since its last run, and `nstat -n` only marks the start. Each line is a counter's name and how much it grew; the last column is a rate, which only `nstat`'s daemon mode fills in. `IpInAddrErrors` counts packets that arrived with a destination that was not this machine's, which a host drops. `IpForwDatagrams`, packets forwarded, did not move. Turn forwarding on through the file:

```console runnable
$ echo 1 | sudo ip netns exec r tee /proc/sys/net/ipv4/ip_forward
1

$ sudo ip netns exec h1 ping -c 2 10.2.0.10
PING 10.2.0.10 (10.2.0.10) 56(84) bytes of data.
64 bytes from 10.2.0.10: icmp_seq=1 ttl=63 time=0.086 ms
64 bytes from 10.2.0.10: icmp_seq=2 ttl=63 time=0.109 ms

--- 10.2.0.10 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1002ms
rtt min/avg/max/mdev = 0.086/0.097/0.109/0.011 ms

$ sudo ip netns exec r nstat IpForwDatagrams
#kernel
IpForwDatagrams                 4                  0.0
```

Four packets forwarded: two requests one way, two replies the other. `sysctl -w` and writing the file are the same thing, and both last until the next boot. To keep a setting, a machine of your own gets a file in `/etc/sysctl.d`, which `systemd-sysctl` applies at every boot and `sysctl --system` applies now:

```
# /etc/sysctl.d/60-router.conf
net.ipv4.ip_forward = 1
```

Each interface has a switch of its own too, `net.ipv4.conf.NAME.forwarding`, and writing `ip_forward` sets them all at once:

```console runnable
$ sudo ip netns exec r sysctl net.ipv4.conf.all.forwarding net.ipv4.conf.eth1.forwarding net.ipv4.conf.eth2.forwarding
net.ipv4.conf.all.forwarding = 1
net.ipv4.conf.eth1.forwarding = 1
net.ipv4.conf.eth2.forwarding = 1
```

The switch that counts is the one of the interface a packet **arrives** on. Turn it off on `eth1` alone, and neither side reaches the other. `h1`'s requests arrive on `eth1` and are dropped. `h2`'s requests arrive on `eth2` and pass, but `h1`'s replies to them arrive on `eth1` and are dropped:

```console runnable
$ sudo ip netns exec r sysctl -w net.ipv4.conf.eth1.forwarding=0
net.ipv4.conf.eth1.forwarding = 0

$ sudo ip netns exec h1 ping -c 1 -W 1 10.2.0.10
PING 10.2.0.10 (10.2.0.10) 56(84) bytes of data.

--- 10.2.0.10 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms

$ sudo ip netns exec h2 ping -c 1 -W 1 10.1.0.10
PING 10.1.0.10 (10.1.0.10) 56(84) bytes of data.

--- 10.1.0.10 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms

$ sudo ip netns exec r sysctl -w net.ipv4.conf.eth1.forwarding=1
net.ipv4.conf.eth1.forwarding = 1
```

IPv6 has its own switch, `net.ipv6.conf.all.forwarding`, off here: *IPv6 routing* turns it on.

## The hops on the way

A router lowers each packet's **TTL** by one as it forwards it, so a reply that crossed `r` arrives with 63 where a neighbour's arrives with 64:

```console runnable
$ sudo ip netns exec h1 ping -c 1 10.2.0.10
PING 10.2.0.10 (10.2.0.10) 56(84) bytes of data.
64 bytes from 10.2.0.10: icmp_seq=1 ttl=63 time=0.085 ms

--- 10.2.0.10 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.085/0.085/0.085/0.000 ms

$ sudo ip netns exec h1 ping -c 1 10.1.0.1
PING 10.1.0.1 (10.1.0.1) 56(84) bytes of data.
64 bytes from 10.1.0.1: icmp_seq=1 ttl=64 time=0.074 ms

--- 10.1.0.1 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.074/0.074/0.074/0.000 ms
```

**`traceroute`** uses that to list the routers on a path. It sends packets with a TTL of 1, then 2, and so on; the router where the TTL reaches 0 drops the packet and answers with ICMP Time Exceeded, from its own address:

```console runnable
$ sudo ip netns exec h1 traceroute -n -q 1 10.2.0.10
traceroute to 10.2.0.10 (10.2.0.10), 30 hops max, 60 byte packets
 1  10.1.0.1  0.124 ms
 2  10.2.0.10  0.086 ms
```

Hop 1 is `r`, by its address on `h1`'s side, the one the packet arrived at; hop 2 is the destination. `-n` prints addresses without looking up their names, and `-q 1` sends one probe per hop instead of three. **`tracepath`** does the same with no options and no root, and reports the path MTU on the way:

```console runnable
$ sudo ip netns exec h1 tracepath -n 10.2.0.10
 1?: [LOCALHOST]                      pmtu 1500
 1:  10.1.0.1                                              0.021ms
 1:  10.1.0.1                                              0.003ms
 2:  10.2.0.10                                             0.065ms reached
     Resume: pmtu 1500 hops 2 back 2
```

Hop 1 shows twice: `tracepath` asks again when an answer looks like a new hop. `pmtu 1500` is the largest packet the path carries whole, and `back 2` the number of hops the answers came back over, read from their TTL.

## A network two routers away

Most networks are further than one router. Put a second router, `r2`, after `r`, with a third network behind it, `10.3.0.0/24`, and a host `h3` on it:

```console runnable
$ for n in r2 h3; do sudo ip netns add $n; sudo ip -n $n link set lo up; done

$ sudo ip -n r link add eth3 type veth peer name eth1 netns r2

$ sudo ip -n r addr add 10.0.12.1/24 dev eth3; sudo ip -n r link set eth3 up

$ sudo ip -n r2 addr add 10.0.12.2/24 dev eth1; sudo ip -n r2 link set eth1 up

$ sudo ip -n h3 link add eth0 type veth peer name eth2 netns r2

$ sudo ip -n r2 addr add 10.3.0.1/24 dev eth2; sudo ip -n r2 link set eth2 up

$ sudo ip -n h3 addr add 10.3.0.10/24 dev eth0; sudo ip -n h3 link set eth0 up

$ sudo ip -n h3 route add default via 10.3.0.1

$ sudo ip netns exec r2 sysctl -w net.ipv4.ip_forward=1
net.ipv4.ip_forward = 1
```

`h1` sends to `h3` by its default route, to `r`, and `r` does not know 10.3.0.0/24:

```console runnable
$ sudo ip netns exec h1 ping -c 1 -W 1 10.3.0.10
PING 10.3.0.10 (10.3.0.10) 56(84) bytes of data.
From 10.1.0.1 icmp_seq=1 Destination Net Unreachable

--- 10.3.0.10 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
```

This time an answer came: **`Destination Net Unreachable`**, from `r`, which had no route and said so, as RFC 1812 asks of a router. Give `r` a route through `r2`:

```console runnable
$ sudo ip -n r route add 10.3.0.0/24 via 10.0.12.2

$ sudo ip netns exec h1 ping -c 1 -W 1 10.3.0.10
PING 10.3.0.10 (10.3.0.10) 56(84) bytes of data.

--- 10.3.0.10 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms
```

Silence now, and no answer from anyone. The request got further, and the counters say how far. That ping is the only packet that has reached `h3` and `r2`, so their counters since the namespaces were made tell its story; `nstat -a` prints those, instead of the change since the last run:

```console runnable
$ sudo ip netns exec h3 nstat -a IcmpInEchos IcmpOutEchoReps
#kernel
IcmpInEchos                     1                  0.0
IcmpOutEchoReps                 1                  0.0

$ sudo ip netns exec r2 nstat -a IpForwDatagrams IpExtInNoRoutes IcmpOutDestUnreachs
#kernel
IpForwDatagrams                 1                  0.0
IcmpOutDestUnreachs             1                  0.0
IpExtInNoRoutes                 1                  0.0
```

`h3` got the request and sent its reply. `r2` forwarded the request, then got the reply to 10.1.0.10 and had no route for it: **`IpExtInNoRoutes`**. A path needs routes both ways, and `r2` lacks the way back. Its ICMP error, `IcmpOutDestUnreachs`, went to the reply's sender, `h3`, where no `ping` waits to show it. Give `r2` the route back, here as a default through `r`:

```console runnable
$ sudo ip -n r2 route add default via 10.0.12.1

$ sudo ip netns exec h1 ping -c 1 10.3.0.10
PING 10.3.0.10 (10.3.0.10) 56(84) bytes of data.
64 bytes from 10.3.0.10: icmp_seq=1 ttl=62 time=0.073 ms

--- 10.3.0.10 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.073/0.073/0.073/0.000 ms

$ sudo ip netns exec h1 traceroute -n -q 1 10.3.0.10
traceroute to 10.3.0.10 (10.3.0.10), 30 hops max, 60 byte packets
 1  10.1.0.1  0.032 ms
 2  10.0.12.2  0.010 ms
 3  10.3.0.10  0.016 ms
```

Three hops, and a TTL of 62 on the reply: two routers. Every router on the way needs a route forward, and every router on the way back a route back, and the two ways need not be the same routers.

## Packets from where they cannot be

A router can check where a packet comes from. **Reverse path filtering**, `net.ipv4.conf.*.rp_filter`, looks up the route back to a packet's source as it arrives:

- **0**: no check.
- **1**, **strict**: drop the packet if the route back to its source leaves by another interface than the one it came in on.
- **2**, **loose**: drop it only if there is no route back to its source at all.

Ubuntu turns on the loose mode, in a file of the `procps` package:

```console runnable
$ grep -v '^#' /usr/lib/sysctl.d/55-network-security.conf | grep .
net.ipv4.conf.default.rp_filter=2
net.ipv4.conf.all.rp_filter=2

$ sudo ip netns exec r sysctl net.ipv4.conf.all.rp_filter net.ipv4.conf.eth3.rp_filter
net.ipv4.conf.all.rp_filter = 0
net.ipv4.conf.eth3.rp_filter = 0
```

The namespaces here copied 0 from the first namespace, as they copied `ip_forward`. Strict mode stops forged sources: a packet from 10.1.0.0/24 can only be real if it comes in from `h1`'s side. Forge one: give `h3` an address of `h1`'s network and ping `h1` from it. The address is the trick; the packet arrives at `r` on `eth3`, from `r2`:

```console runnable
$ sudo ip -n h3 addr add 10.1.0.77/32 dev lo

$ sudo ip netns exec r nstat -n

$ sudo ip netns exec h3 ping -c 1 -W 1 -I 10.1.0.77 10.1.0.10
PING 10.1.0.10 (10.1.0.10) from 10.1.0.77 : 56(84) bytes of data.

--- 10.1.0.10 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms

$ sudo ip netns exec r nstat IpForwDatagrams TcpExtIPReversePathFilter
#kernel
IpForwDatagrams                 1                  0.0
```

With no check, `r` forwarded the forged packet to `h1`. The ping saw no reply only because `h1` answered 10.1.0.77 on its own network, where no one has that address. Turn strict mode on in `r`, and try again:

```console runnable
$ sudo ip netns exec r sysctl -w net.ipv4.conf.all.rp_filter=1
net.ipv4.conf.all.rp_filter = 1

$ sudo ip netns exec r nstat -n

$ sudo ip netns exec h3 ping -c 1 -W 1 -I 10.1.0.77 10.1.0.10
PING 10.1.0.10 (10.1.0.10) from 10.1.0.77 : 56(84) bytes of data.

--- 10.1.0.10 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms

$ sudo ip netns exec r nstat IpForwDatagrams TcpExtIPReversePathFilter
#kernel
TcpExtIPReversePathFilter       1                  0.0

$ sudo ip netns exec h1 ping -c 1 10.3.0.10
PING 10.3.0.10 (10.3.0.10) 56(84) bytes of data.
64 bytes from 10.3.0.10: icmp_seq=1 ttl=62 time=0.065 ms

--- 10.3.0.10 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.065/0.065/0.065/0.000 ms
```

`TcpExtIPReversePathFilter` counted the drop, despite its name, for any IP packet, and the forged one never reached `h1`. Real traffic from `h1` still flows. The effective value for an interface is the higher of `all` and its own. Strict mode breaks **asymmetric routing**, where traffic arrives by one path and the route back takes another, which a machine with two uplinks often has: so Ubuntu chooses loose, which still drops sources with no route back at all.

## Cleaning up

```console runnable
$ for n in h1 r h2 r2 h3; do sudo ip netns delete $n; done
```

## Mistakes

- **Testing forwarding from the router.** A ping from `r` to `h2` uses `r`'s own address and is not forwarded. Test from a host on one side to a host on the other.
- **Forwarding on, and no route on the hosts.** `Network is unreachable` at once is the sender's own table. Each host needs a route to the router.
- **A route one way only.** The request arrives, the reply dies at a router with no route back. `IpExtInNoRoutes` on that router says which.
- **`sysctl -w` as configuration.** It lasts until the next boot. A file in `/etc/sysctl.d`.
- **Turning forwarding off on the wrong interface.** The switch of the interface a packet arrives on decides.
- **Strict `rp_filter` on a router with two ways in.** Asymmetric paths drop real traffic. Loose, as Ubuntu sets it, or symmetric routes.

## Check yourself

```quiz
id: rbn-hostdrop
question: "`net.ipv4.ip_forward` is 0 on the machine between two networks, and a host pings across it. What does the sender see?"
options:
  - text: "Its pings time out: the machine drops them as not its own, and sends nothing back"
    correct: true
  - "Network is unreachable, at once"
  - "Destination Net Unreachable, from the machine"
  - "Destination Host Unreachable, from its own address"
explain: "A host that receives a packet for another address drops it, and counts it in `IpInAddrErrors`. No ICMP message goes back."
```

```quiz
id: rbn-ingress
question: "On a router, `net.ipv4.conf.eth1.forwarding` is 0 and every other interface's is 1. Which packets does it not forward?"
options:
  - text: "Those that arrive on `eth1`"
    correct: true
  - "Those that would leave by `eth1`"
  - "None: `ip_forward` overrides it"
  - "Every packet: one interface off turns forwarding off"
explain: "The per-interface switch that counts is the one of the interface a packet arrives on."
```

```quiz
id: rbn-net-unreach
question: "A host pings 10.3.0.10 and gets `From 10.1.0.1 icmp_seq=1 Destination Net Unreachable`. What does it tell you?"
options:
  - text: "The router 10.1.0.1 got the packet and has no route to 10.3.0.0/24"
    correct: true
  - "The host has no route to 10.3.0.0/24"
  - "10.3.0.10 is down"
  - "The router does not forward"
explain: "A router with no route answers with ICMP Destination Unreachable, code 0, network unreachable. A router that does not forward says nothing at all."
```

```quiz
id: rbn-innoroutes
question: "The request reaches the far host, which replies, and the sender sees nothing. On which machine does `IpExtInNoRoutes` go up?"
options:
  - text: "The router on the way back that has no route to the sender"
    correct: true
  - "The sender"
  - "The far host"
  - "Every router on the path"
explain: "`IpExtInNoRoutes` counts packets that arrived to be forwarded and found no route. The reply dies at the first router with no way back."
```

```quiz
id: rbn-ttl
question: "A reply arrives with `ttl=62`, and the far host sends with 64. How many routers did it cross?"
options:
  - text: "Two"
    correct: true
  - "One"
  - "Three"
  - "62"
explain: "Each router lowers the TTL by one as it forwards: 64, then 63, then 62."
```

```quiz
id: rbn-rpf-strict
question: "With `rp_filter` set to 1, strict, which packet does a router drop?"
options:
  - text: "One whose source the router would route back out of another interface than the one it came in on"
    correct: true
  - "One whose source has no route at all, and no other"
  - "One whose destination is not on any of its networks"
  - "One that arrives with a TTL of 1"
explain: "Strict mode checks the interface; loose mode, 2, only checks that some route back exists."
```

```quiz
id: rbn-persist
question: "Where does a machine keep `net.ipv4.ip_forward = 1` so that it is set at every boot?"
options:
  - text: "In a file in `/etc/sysctl.d`, such as `/etc/sysctl.d/60-router.conf`"
    correct: true
  - "In `/proc/sys/net/ipv4/ip_forward`"
  - "By running `sysctl -w` once"
  - "In `/usr/lib/sysctl.d`, edited in place"
explain: "`/proc/sys` is the running kernel and is reset at boot. `systemd-sysctl` applies `/etc/sysctl.d` at every boot; `/usr/lib/sysctl.d` is the packages', and an update may overwrite it."
```

```command
id: rbn-forward-cmd
question: "Turn on IPv4 forwarding with `sysctl`, until the next boot."
accept:
  - "sysctl -w net.ipv4.ip_forward=1"
pattern: '^(sudo )?sysctl (-w |--write )?net[./]ipv4[./]ip_forward=1$'
explain: "`sysctl -w` writes `/proc/sys/net/ipv4/ip_forward`; `echo 1 | sudo tee` that file does the same."
```

```command
id: rbn-trace-cmd
question: "List the routers on the way to 10.3.0.10, with addresses as numbers, using traceroute."
accept:
  - "traceroute -n 10.3.0.10"
pattern: '^(sudo )?traceroute( -q ?[0-9]+)? -n( -q ?[0-9]+)? 10\.3\.0\.10$'
explain: "`-n` skips the name lookups; each line is a hop that answered when the TTL ran out there."
```

## Practice

```task
id: rbn-forward
title: A router that will not route
goal: |
  `a1` (`10.11.0.10`) and `a2` (`10.12.0.10`) each have a default route through `ra`, which sits on both networks. They cannot reach each other. Make `ra` pass packets between them.
setup: |
  for n in a1 ra a2; do sudo ip netns delete $n 2>/dev/null; done
  for n in a1 ra a2; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n a1 link add eth0 type veth peer name eth1 netns ra
  sudo ip -n a2 link add eth0 type veth peer name eth2 netns ra
  sudo ip -n a1 addr add 10.11.0.10/24 dev eth0; sudo ip -n a1 link set eth0 up
  sudo ip -n a2 addr add 10.12.0.10/24 dev eth0; sudo ip -n a2 link set eth0 up
  sudo ip -n ra addr add 10.11.0.1/24 dev eth1; sudo ip -n ra link set eth1 up
  sudo ip -n ra addr add 10.12.0.1/24 dev eth2; sudo ip -n ra link set eth2 up
  sudo ip -n a1 route add default via 10.11.0.1
  sudo ip -n a2 route add default via 10.12.0.1
  sudo ip netns exec ra sysctl -qw net.ipv4.ip_forward=0
hints:
  - 'A ping from `a1` to `a2` reaches `ra`, which drops it as not its own.'
  - 'Forwarding is a setting of `ra`: `sudo ip netns exec ra sysctl net.ipv4.ip_forward`.'
  - '`sudo ip netns exec ra sysctl -w net.ipv4.ip_forward=1`.'
checks:
  - name: a1 reaches a2
    run: |
      sudo ip netns exec a1 ping -c 1 -w 5 10.12.0.10 > /dev/null 2>&1 && echo "10.12.0.10 answers" || echo "10.12.0.10 does not answer"
    expect: 10.12.0.10 answers
  - name: a2 reaches a1
    run: |
      sudo ip netns exec a2 ping -c 1 -w 5 10.11.0.10 > /dev/null 2>&1 && echo "10.11.0.10 answers" || echo "10.11.0.10 does not answer"
    expect: 10.11.0.10 answers
  - name: the replies cross one router
    run: |
      sudo ip netns exec a1 ping -c 1 -w 5 10.12.0.10 2>&1 | grep -m 1 -o 'ttl=[0-9]*' || echo "no reply"
    expect: ttl=63
solution: |
  sudo ip netns exec ra sysctl -w net.ipv4.ip_forward=1
```

```task
id: rbn-return
title: The way back
goal: |
  `b1` (`10.21.0.10`) reaches the router `rb1`, which sends `10.23.0.0/24` to a second router, `rb2`, over `10.0.22.0/24`. `b3` (`10.23.0.10`) is behind `rb2`. A ping from `b1` to `b3` gets no answer. Make `b1` and `b3` reach each other, changing only `rb2`.
setup: |
  for n in b1 rb1 rb2 b3; do sudo ip netns delete $n 2>/dev/null; done
  for n in b1 rb1 rb2 b3; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n b1 link add eth0 type veth peer name eth1 netns rb1
  sudo ip -n rb1 link add eth2 type veth peer name eth1 netns rb2
  sudo ip -n b3 link add eth0 type veth peer name eth2 netns rb2
  sudo ip -n b1 addr add 10.21.0.10/24 dev eth0; sudo ip -n b1 link set eth0 up
  sudo ip -n rb1 addr add 10.21.0.1/24 dev eth1; sudo ip -n rb1 link set eth1 up
  sudo ip -n rb1 addr add 10.0.22.1/24 dev eth2; sudo ip -n rb1 link set eth2 up
  sudo ip -n rb2 addr add 10.0.22.2/24 dev eth1; sudo ip -n rb2 link set eth1 up
  sudo ip -n rb2 addr add 10.23.0.1/24 dev eth2; sudo ip -n rb2 link set eth2 up
  sudo ip -n b3 addr add 10.23.0.10/24 dev eth0; sudo ip -n b3 link set eth0 up
  sudo ip -n b1 route add default via 10.21.0.1
  sudo ip -n b3 route add default via 10.23.0.1
  sudo ip -n rb1 route add 10.23.0.0/24 via 10.0.22.2
  for n in rb1 rb2; do sudo ip netns exec $n sysctl -qw net.ipv4.ip_forward=1; done
hints:
  - 'Mark the counters with `sudo ip netns exec rb2 nstat -n`, ping from `b1`, then read `sudo ip netns exec rb2 nstat IpExtInNoRoutes`.'
  - '`rb2` gets `b3`''s replies to 10.21.0.10 and has no route for them.'
  - '`sudo ip -n rb2 route add 10.21.0.0/24 via 10.0.22.1`, or a default route through 10.0.22.1.'
checks:
  - name: b1 reaches b3
    run: |
      sudo ip netns exec b1 ping -c 1 -w 5 10.23.0.10 > /dev/null 2>&1 && echo "10.23.0.10 answers" || echo "10.23.0.10 does not answer"
    expect: 10.23.0.10 answers
  - name: b3 reaches b1
    run: |
      sudo ip netns exec b3 ping -c 1 -w 5 10.21.0.10 > /dev/null 2>&1 && echo "10.21.0.10 answers" || echo "10.21.0.10 does not answer"
    expect: 10.21.0.10 answers
  - name: rb1 still has only its own routes
    run: |
      sudo ip -n rb1 route | grep -v 'proto kernel' | sort
    expect: 10.23.0.0/24 via 10.0.22.2 dev eth2
solution: |
  sudo ip -n rb2 route add 10.21.0.0/24 via 10.0.22.1
```

```task
id: rbn-spoof
title: Not from that side
goal: |
  The router `rc` joins `c1` (`10.31.0.0/24`, on `eth1`) and the router `rc2` (`10.0.32.0/24`, on `eth2`), with `c3` (`10.33.0.0/24`) behind `rc2`. Packets that claim a source in `10.31.0.0/24` but arrive from `rc2` are forged. Make `rc` drop them, while `c1` and `c3` still reach each other.
setup: |
  for n in c1 rc rc2 c3; do sudo ip netns delete $n 2>/dev/null; done
  for n in c1 rc rc2 c3; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n c1 link add eth0 type veth peer name eth1 netns rc
  sudo ip -n rc link add eth2 type veth peer name eth1 netns rc2
  sudo ip -n c3 link add eth0 type veth peer name eth2 netns rc2
  sudo ip -n c1 addr add 10.31.0.10/24 dev eth0; sudo ip -n c1 link set eth0 up
  sudo ip -n rc addr add 10.31.0.1/24 dev eth1; sudo ip -n rc link set eth1 up
  sudo ip -n rc addr add 10.0.32.1/24 dev eth2; sudo ip -n rc link set eth2 up
  sudo ip -n rc2 addr add 10.0.32.2/24 dev eth1; sudo ip -n rc2 link set eth1 up
  sudo ip -n rc2 addr add 10.33.0.1/24 dev eth2; sudo ip -n rc2 link set eth2 up
  sudo ip -n c3 addr add 10.33.0.10/24 dev eth0; sudo ip -n c3 link set eth0 up
  sudo ip -n c3 addr add 10.31.0.77/32 dev lo
  sudo ip -n c1 route add default via 10.31.0.1
  sudo ip -n c3 route add default via 10.33.0.1
  sudo ip -n rc route add 10.33.0.0/24 via 10.0.32.2
  sudo ip -n rc2 route add default via 10.0.32.1
  for n in rc rc2; do sudo ip netns exec $n sysctl -qw net.ipv4.ip_forward=1 net.ipv4.conf.all.rp_filter=0 net.ipv4.conf.default.rp_filter=0 net.ipv4.conf.eth1.rp_filter=0 net.ipv4.conf.eth2.rp_filter=0; done
hints:
  - '`c3` has the address 10.31.0.77 to forge with: `sudo ip netns exec c3 ping -c 1 -W 1 -I 10.31.0.77 10.31.0.10`.'
  - 'Reverse path filtering in strict mode drops a packet whose route back leaves by another interface.'
  - '`sudo ip netns exec rc sysctl -w net.ipv4.conf.all.rp_filter=1`, or the same for `eth2` alone.'
checks:
  - name: rc drops a forged packet from 10.31.0.77
    run: |
      sudo ip netns exec rc nstat -n
      sudo ip netns exec c3 ping -c 1 -W 1 -I 10.31.0.77 10.31.0.10 > /dev/null 2>&1
      n=$(sudo ip netns exec rc nstat TcpExtIPReversePathFilter | awk '/TcpExtIPReversePathFilter/ {print $2}')
      [ "${n:-0}" -ge 1 ] && echo "rc dropped the forged packet" || echo "rc let the forged packet through"
    expect: rc dropped the forged packet
  - name: c1 and c3 reach each other
    run: |
      sudo ip netns exec c1 ping -c 1 -w 5 10.33.0.10 > /dev/null 2>&1 && echo "10.33.0.10 answers" || echo "10.33.0.10 does not answer"
      sudo ip netns exec c3 ping -c 1 -w 5 10.31.0.10 > /dev/null 2>&1 && echo "10.31.0.10 answers" || echo "10.31.0.10 does not answer"
    expect: |
      10.33.0.10 answers
      10.31.0.10 answers
solution: |
  sudo ip netns exec rc sysctl -w net.ipv4.conf.all.rp_filter=1
```
