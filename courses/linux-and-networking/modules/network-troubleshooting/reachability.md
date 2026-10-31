---
id: reachability
title: "Reachability"
summary: "Build a path of two routers, then break it every way a ping can show: a host that does not answer ARP, a router without a route, no route at all, a loop, a firewall that rejects and one that drops. Read what `ping`, `traceroute`, `tracepath` and `mtr` print for each, over IPv4 and IPv6, and learn the two lies they tell: a firewall answering as the host, and loss that is only a router keeping its ICMP errors down."
minutes: 55
objectives:
  - Read `ping`'s replies and summary, and use `-c`, `-i`, `-q`, `-w`, `-W`, `-s`, `-t` and `-I`
  - Tell from `ping`'s message which machine answered and why the packet went no further
  - Trace a path with `traceroute`, choose UDP, ICMP or TCP probes, and read its `*`, `!H`, `!N` and `!X`
  - Find the path MTU with `tracepath`, and trace IPv6 paths with `ping -6`, `traceroute6` and `tracepath -6`
  - Read an `mtr` report, and tell real loss from a router limiting its ICMP errors
sources:
  - title: "ping(8)"
    url: https://man7.org/linux/man-pages/man8/ping.8.html
  - title: "traceroute(8)"
    url: https://man7.org/linux/man-pages/man8/traceroute.8.html
  - title: "tracepath(8)"
    url: https://man7.org/linux/man-pages/man8/tracepath.8.html
  - title: "mtr(8), Ubuntu 26.04"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/mtr.8.html
  - title: "rltraceroute6(8), Ubuntu 26.04"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/rltraceroute6.8.html
  - title: "IP sysctl: icmp_ratelimit and icmp_ratemask"
    url: https://docs.kernel.org/networking/ip-sysctl.html
resources:
  - title: "RFC 792: Internet Control Message Protocol"
    url: https://www.rfc-editor.org/rfc/rfc792.html
    kind: reference
    note: "The echo request and reply, and the error messages every face in this lesson comes from: destination unreachable with its codes, and time exceeded."
  - title: "RFC 4443: ICMPv6"
    url: https://www.rfc-editor.org/rfc/rfc4443.html
    kind: reference
    note: "The same messages for IPv6, with their own names: address unreachable, administratively prohibited, hop limit exceeded."
---

## Four machines in a row

`src`, at `10.144.1.2`, reaches `dst`, at `10.144.3.2`, through two routers, `r1` and `r2`, over IPv4 and IPv6:

```console runnable
$ for n in src r1 r2 dst; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.accept_dad=0 net.ipv6.conf.default.accept_dad=0; sudo ip -n $n link set lo up; done

$ sudo ip -n src link add eth0 type veth peer name eth0 netns r1

$ sudo ip -n r1 link add eth1 type veth peer name eth0 netns r2

$ sudo ip -n r2 link add eth1 type veth peer name eth0 netns dst

$ sudo ip -n src addr add 10.144.1.2/24 dev eth0; sudo ip -n src addr add 2001:db8:144:1::2/64 dev eth0

$ sudo ip -n r1 addr add 10.144.1.1/24 dev eth0; sudo ip -n r1 addr add 2001:db8:144:1::1/64 dev eth0

$ sudo ip -n r1 addr add 10.144.2.1/24 dev eth1; sudo ip -n r1 addr add 2001:db8:144:2::1/64 dev eth1

$ sudo ip -n r2 addr add 10.144.2.2/24 dev eth0; sudo ip -n r2 addr add 2001:db8:144:2::2/64 dev eth0

$ sudo ip -n r2 addr add 10.144.3.1/24 dev eth1; sudo ip -n r2 addr add 2001:db8:144:3::1/64 dev eth1

$ sudo ip -n dst addr add 10.144.3.2/24 dev eth0; sudo ip -n dst addr add 2001:db8:144:3::2/64 dev eth0

$ for l in src:eth0 r1:eth0 r1:eth1 r2:eth0 r2:eth1 dst:eth0; do sudo ip -n ${l%:*} link set ${l#*:} up; done
```

**`accept_dad=0`**, set in each namespace before its interfaces exist, skips IPv6's duplicate address check on all of them, so that every address works at once. Then the routes: `src` and `dst` send everything to the router next to them, and each router knows the network on the far side of the other:

```console runnable
$ sudo ip -n src route add default via 10.144.1.1; sudo ip -n src -6 route add default via 2001:db8:144:1::1

$ sudo ip -n dst route add default via 10.144.3.1; sudo ip -n dst -6 route add default via 2001:db8:144:3::1

$ sudo ip -n r1 route add 10.144.3.0/24 via 10.144.2.2; sudo ip -n r1 -6 route add 2001:db8:144:3::/64 via 2001:db8:144:2::2

$ sudo ip -n r2 route add 10.144.1.0/24 via 10.144.2.1; sudo ip -n r2 -6 route add 2001:db8:144:1::/64 via 2001:db8:144:2::1

$ for r in r1 r2; do sudo ip netns exec $r sysctl -w net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1 net.ipv4.icmp_ratelimit=0 net.ipv6.icmp.ratelimit=0; done
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
net.ipv4.icmp_ratelimit = 0
net.ipv6.icmp.ratelimit = 0
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
net.ipv4.icmp_ratelimit = 0
net.ipv6.icmp.ratelimit = 0
```

Besides forwarding, the routers get **`icmp_ratelimit=0`**. A Linux machine sends at most one ICMP error a second to each address, after a burst of six; the errors are what this lesson reads, and a trace sends many probes at once. Without the limit, every probe gets its answer. *mtr* below puts it back, to see what it does.

## ping

**`ping`** sends ICMP echo requests, and the host answers each with an echo reply:

```console runnable
$ sudo ip netns exec src ping -c 3 10.144.3.2
PING 10.144.3.2 (10.144.3.2) 56(84) bytes of data.
64 bytes from 10.144.3.2: icmp_seq=1 ttl=62 time=0.147 ms
64 bytes from 10.144.3.2: icmp_seq=2 ttl=62 time=0.109 ms
64 bytes from 10.144.3.2: icmp_seq=3 ttl=62 time=0.113 ms

--- 10.144.3.2 ping statistics ---
3 packets transmitted, 3 received, 0% packet loss, time 2075ms
rtt min/avg/max/mdev = 0.109/0.123/0.147/0.017 ms
```

`56(84) bytes`: each request carries 56 bytes of data, 84 with the 8 bytes of ICMP header and the 20 of IP. Each reply line gives its size without the IP header, `64 bytes`, its sequence number, **`icmp_seq`**, the **`ttl`** it arrived with, and the round trip, **`time`**. Linux starts its packets at a TTL of 64, and every router on the way takes one off: `ttl=62` says the reply crossed two. The summary counts what went and came back, with the loss, `time` from the first request to the last, and the round trips' minimum, average, maximum and **`mdev`**, how far they stray from the average.

**`-c`** is how many to send; without it, `ping` runs until Ctrl-C. Some other ways to run it:

```console runnable
$ sudo ip netns exec src ping -c 5 -i 0.2 -q 10.144.3.2
PING 10.144.3.2 (10.144.3.2) 56(84) bytes of data.

--- 10.144.3.2 ping statistics ---
5 packets transmitted, 5 received, 0% packet loss, time 829ms
rtt min/avg/max/mdev = 0.023/0.083/0.108/0.031 ms

$ sudo ip netns exec src ping -w 2 10.144.3.2
PING 10.144.3.2 (10.144.3.2) 56(84) bytes of data.
64 bytes from 10.144.3.2: icmp_seq=1 ttl=62 time=0.025 ms
64 bytes from 10.144.3.2: icmp_seq=2 ttl=62 time=0.039 ms

--- 10.144.3.2 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1051ms
rtt min/avg/max/mdev = 0.025/0.032/0.039/0.007 ms

$ sudo ip netns exec src ping -c 1 -s 1000 -t 3 -I eth0 10.144.3.2
PING 10.144.3.2 (10.144.3.2) from 10.144.1.2 eth0: 1000(1028) bytes of data.
1008 bytes from 10.144.3.2: icmp_seq=1 ttl=62 time=0.035 ms

--- 10.144.3.2 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.035/0.035/0.035/0.000 ms
```

**`-i 0.2`** sends every fifth of a second instead of every second, and only root may go below 2 ms; **`-q`** prints only the summary. **`-w 2`** stops after two seconds, however many were sent. **`-s 1000`** sends 1000 bytes of data, **`-t 3`** sets the TTL the requests start with, and **`-I eth0`** sends from that interface; an address after `-I` sends from that address. The first line then names both, `from 10.144.1.2 eth0`, and the sizes: 1000 bytes of data, 1028 with the headers. **`-W`**, which *A troubleshooting method* used, is how long to wait for each reply. With `-M do`, from *MTU and path MTU*, `-s` finds the largest packet that gets through.

## What failure looks like

When a ping gets no reply, it often gets something else: a router, or the machine itself, saying why the packet went no further. The line starts with **`From`** and the address that said it. Ping an address on `src`'s own link that nobody has, then one on `dst`'s link:

```console runnable
$ sudo ip netns exec src ping -c 3 -W 4 10.144.1.9
PING 10.144.1.9 (10.144.1.9) 56(84) bytes of data.
From 10.144.1.2 icmp_seq=1 Destination Host Unreachable
From 10.144.1.2 icmp_seq=2 Destination Host Unreachable
From 10.144.1.2 icmp_seq=3 Destination Host Unreachable

--- 10.144.1.9 ping statistics ---
3 packets transmitted, 0 received, +3 errors, 100% packet loss, time 2064ms
pipe 3

$ sudo ip netns exec src ping -c 3 -W 4 10.144.3.9
PING 10.144.3.9 (10.144.3.9) 56(84) bytes of data.
From 10.144.2.2 icmp_seq=1 Destination Host Unreachable
From 10.144.2.2 icmp_seq=2 Destination Host Unreachable
From 10.144.2.2 icmp_seq=3 Destination Host Unreachable

--- 10.144.3.9 ping statistics ---
3 packets transmitted, 0 received, +3 errors, 100% packet loss, time 2058ms
pipe 3
```

**`Destination Host Unreachable`**, after about three seconds, both times. The first comes from `src` itself: it asked its link for `10.144.1.9` with ARP three times, a second apart, heard nothing, and gave up on every request waiting for the answer. The second comes from `10.144.2.2`, `r2`, which did the same on its own link and told `src`. Either way, the network up to that link works, and the host is down, unplugged, or not where you think. In the summary, **`+3 errors`** counts the answers that were errors instead of replies, and **`pipe 3`** says three requests were waiting at once: `ping` sends one a second, and each waited three seconds for its error. Next, an address no router has a route for:

```console runnable
$ sudo ip netns exec src ping -c 2 10.144.9.9
PING 10.144.9.9 (10.144.9.9) 56(84) bytes of data.
From 10.144.1.1 icmp_seq=1 Destination Net Unreachable
From 10.144.1.1 icmp_seq=2 Destination Net Unreachable

--- 10.144.9.9 ping statistics ---
2 packets transmitted, 0 received, +2 errors, 100% packet loss, time 1022ms
```

**`Destination Net Unreachable`**, from `r1`: `src` sent it to its default gateway, and `r1` has no route for `10.144.9.0/24`. Take away `src`'s own default route, and nothing is sent at all:

```console runnable
$ sudo ip -n src route del default; sudo ip netns exec src ping -c 2 10.144.3.2; sudo ip -n src route add default via 10.144.1.1
ping: connect: Network is unreachable
```

**`connect: Network is unreachable`**, at once, and no statistics: the error comes from `src`'s kernel, before a single packet left. Now a loop: each router sends `10.144.8.0/24` to the other:

```console runnable
$ sudo ip -n r1 route add 10.144.8.0/24 via 10.144.2.2; sudo ip -n r2 route add 10.144.8.0/24 via 10.144.2.1

$ sudo ip netns exec src ping -c 2 10.144.8.8
PING 10.144.8.8 (10.144.8.8) 56(84) bytes of data.
From 10.144.2.2 icmp_seq=1 Time to live exceeded
From 10.144.2.2 icmp_seq=2 Time to live exceeded

--- 10.144.8.8 ping statistics ---
2 packets transmitted, 0 received, +2 errors, 100% packet loss, time 1028ms
```

**`Time to live exceeded`**: the request went back and forth between `r1` and `r2`, each taking one off its TTL, until `r2` got it with a TTL of 1, threw it away, and said so. A packet that runs out of TTL has crossed 64 routers, or gone round in circles. Last, firewalls. `r2` rejects everything for `dst`, first naming the reason, then the way a plain `reject` does:

```console runnable
$ sudo ip netns exec r2 nft add table inet fw

$ sudo ip netns exec r2 nft add chain inet fw forward '{ type filter hook forward priority 0; }'

$ sudo ip netns exec r2 nft add rule inet fw forward ip daddr 10.144.3.2 reject with icmp admin-prohibited

$ sudo ip netns exec src ping -c 2 10.144.3.2
PING 10.144.3.2 (10.144.3.2) 56(84) bytes of data.
From 10.144.2.2 icmp_seq=1 Packet filtered
From 10.144.2.2 icmp_seq=2 Packet filtered

--- 10.144.3.2 ping statistics ---
2 packets transmitted, 0 received, +2 errors, 100% packet loss, time 1049ms

$ sudo ip netns exec r2 nft flush chain inet fw forward

$ sudo ip netns exec r2 nft add rule inet fw forward ip daddr 10.144.3.2 reject

$ sudo ip netns exec src ping -c 2 10.144.3.2
PING 10.144.3.2 (10.144.3.2) 56(84) bytes of data.
From 10.144.2.2 icmp_seq=1 Destination Port Unreachable
From 10.144.2.2 icmp_seq=2 Destination Port Unreachable

--- 10.144.3.2 ping statistics ---
2 packets transmitted, 0 received, +2 errors, 100% packet loss, time 1036ms
```

**`Packet filtered`** is the ICMP *administratively prohibited*: a firewall, and it says so. **`Destination Port Unreachable`** is what `reject` sends when it is not told otherwise, and it is the message a host sends when nothing listens on a UDP port; here it comes from `r2`, not from `dst`, which never saw the request. Then a firewall that drops pings without a word:

```console runnable
$ sudo ip netns exec r2 nft flush chain inet fw forward

$ sudo ip netns exec r2 nft add rule inet fw forward ip daddr 10.144.3.2 icmp type echo-request drop

$ sudo ip netns exec src ping -c 2 -W 1 10.144.3.2
PING 10.144.3.2 (10.144.3.2) 56(84) bytes of data.

--- 10.144.3.2 ping statistics ---
2 packets transmitted, 0 received, 100% packet loss, time 1057ms
```

Nothing, only the summary: `2 received` is `0`, with no `From` line and no errors. A drop looks the same as a host that is off, and a path broken on the way back. The faces together:

| `ping` prints | From | What happened |
|---|---|---|
| `Destination Host Unreachable` | the last router, or your machine | the host's link did not answer ARP: the host is down or not there |
| `Destination Net Unreachable` | a router | that router has no route for the address |
| `connect: Network is unreachable` | nothing; your own kernel | your machine has no route; nothing was sent |
| `Time to live exceeded` | a router | the TTL ran out: a loop, or too many hops |
| `Packet filtered` | a firewall | a rule rejected it, and said so |
| `Destination Port Unreachable` | a firewall | a plain `reject`; a host sends it for a closed UDP port, never for a ping |
| nothing | nobody | a drop, a host that is off, or no way back |

## Every hop on the way: traceroute

`ping` says whether packets get there; **`traceroute`** says how far they get, router by router. It sends probes with a TTL of 1, then 2, then 3: the first router throws the first away and answers *time exceeded*, the second router the second, and so on, until the host itself answers. Its probes are UDP datagrams to high ports nobody listens on, from 33434 up, so the host answers *port unreachable*, and that is the end. `r2` still drops pings, and only pings:

```console runnable
$ sudo ip netns exec src traceroute -n 10.144.3.2
traceroute to 10.144.3.2 (10.144.3.2), 30 hops max, 60 byte packets
 1  10.144.1.1  0.184 ms  0.149 ms  0.143 ms
 2  10.144.2.2  0.137 ms  0.121 ms  0.111 ms
 3  10.144.3.2  0.105 ms  0.077 ms  0.070 ms
```

The first line gives the address, the most hops it tries, **`30 hops max`**, and the probes' size. Then one line for each TTL: the hop, the address that answered, and the round trip of each of three probes. **`-n`** prints addresses without looking up their names; without it, each address waits for a DNS answer, and a slow DNS makes every trace slow. `dst` is reached: it is up, and only ping is dropped. Probes of another kind find another path through a firewall: **`-I`** sends ICMP echo requests, like `ping`, and **`-T`** TCP SYNs, to port 80 unless **`-p`** says otherwise:

```console runnable
$ sudo ip netns exec src traceroute -n -q 1 -w 1 -m 4 -I 10.144.3.2
traceroute to 10.144.3.2 (10.144.3.2), 4 hops max, 60 byte packets
 1  10.144.1.1  0.037 ms
 2  10.144.2.2  0.017 ms
 3  *
 4  *

$ sudo ip netns exec src traceroute -n -q 1 -w 1 -T -p 8080 10.144.3.2
traceroute to 10.144.3.2 (10.144.3.2), 30 hops max, 60 byte packets
 1  10.144.1.1  0.028 ms
 2  10.144.2.2  0.011 ms
 3  10.144.3.2  0.014 ms
```

**`-q 1`** sends one probe for each hop instead of three, **`-w 1`** waits a second for each answer, and **`-m 4`** stops at four hops. A **`*`** is a probe that got no answer in time: with `-I`, nothing past `r2` answers. With `-T`, `dst` answers the SYN with a reset, since nothing listens on 8080, and that is reached too: a trace to a port the firewalls let through, `-T -p 443` for a web server, gets as far as the real traffic does. Now make `r2` reject instead, first with its reason, then plainly:

```console runnable
$ sudo ip netns exec r2 nft flush chain inet fw forward

$ sudo ip netns exec r2 nft add rule inet fw forward ip daddr 10.144.3.2 reject with icmp admin-prohibited

$ sudo ip netns exec src traceroute -n -q 1 10.144.3.2
traceroute to 10.144.3.2 (10.144.3.2), 30 hops max, 60 byte packets
 1  10.144.1.1  0.042 ms
 2  10.144.2.2  0.017 ms
 3  10.144.2.2  0.007 ms !X

$ sudo ip netns exec r2 nft flush chain inet fw forward

$ sudo ip netns exec r2 nft add rule inet fw forward ip daddr 10.144.3.2 reject

$ sudo ip netns exec src traceroute -n -q 1 10.144.3.2
traceroute to 10.144.3.2 (10.144.3.2), 30 hops max, 60 byte packets
 1  10.144.1.1  0.241 ms
 2  10.144.2.2  0.196 ms
 3  10.144.2.2  0.174 ms

$ sudo ip netns exec r2 nft delete table inet fw
```

The probe with a TTL of 2 runs out at `r2`, which answers *time exceeded*, and the one with a TTL of 3 gets past that and meets the rule. **`!X`** after the time is *administratively prohibited*: a firewall. The plain `reject` answers *port unreachable*, the answer `traceroute` waits for from the host, so the trace ends at `r2` as though it were the host, with nothing after the time to say otherwise. The tell is the address: the last line is not the one you traced, and the same router answers twice. The other errors a ping gets show up in a trace too:

```console runnable
$ sudo ip netns exec src traceroute -n -q 1 10.144.3.9
traceroute to 10.144.3.9 (10.144.3.9), 30 hops max, 60 byte packets
 1  10.144.1.1  0.013 ms
 2  10.144.2.2  0.007 ms
 3  10.144.2.2  3110.828 ms !H

$ sudo ip netns exec src traceroute -n -q 1 10.144.9.9
traceroute to 10.144.9.9 (10.144.9.9), 30 hops max, 60 byte packets
 1  10.144.1.1  0.153 ms !N

$ sudo ip netns exec src traceroute -n -q 1 -m 6 10.144.8.8
traceroute to 10.144.8.8 (10.144.8.8), 6 hops max, 60 byte packets
 1  10.144.1.1  0.040 ms
 2  10.144.2.2  0.015 ms
 3  10.144.1.1  0.005 ms
 4  10.144.2.2  0.003 ms
 5  10.144.1.1  0.004 ms
 6  10.144.2.2  0.005 ms
```

**`!H`** is *host unreachable*, from `r2`, after its three seconds of ARP, and **`!N`** *network unreachable*, from `r1`. The 16 probes `traceroute` sends at once all reach `r1`, and only the first gets an answer: a router says it has no route at most once a second to each address, counting from the last ICMP error it sent there, and `icmp_ratelimit=0` does not change that. Run the `!N` trace within a second of another trace through `r1` and all 16 go unanswered: it prints `*` for hops 1 to 16, and probe 17 gets the `!N`. A loop shows as two addresses taking turns, `r1` and `r2`, until the trace gives up. `r1` is `10.144.1.1` every time, even when the probe ran out on its way back from `r2`: a Linux router answers from the address on its route back to you. Take the loop away:

```console runnable
$ sudo ip -n r1 route del 10.144.8.0/24; sudo ip -n r2 route del 10.144.8.0/24
```

A hop that shows `*` while the hops after it answer is a router that does not send the error, or has no route back to you; the packets still go through it.

## tracepath

**`tracepath`**, from the same package as `ping`, does the same without root, with UDP, and finds the path MTU on the way, the largest packet that crosses every link, as *MTU and path MTU* did by hand:

```console runnable
$ sudo ip netns exec src tracepath -n 10.144.3.2
 1?: [LOCALHOST]                      pmtu 1500
 1:  10.144.1.1                                            0.045ms
 1:  10.144.1.1                                            0.004ms
 2:  10.144.2.2                                            0.020ms
 3:  10.144.3.2                                            0.021ms reached
     Resume: pmtu 1500 hops 3 back 3
```

**`1?: [LOCALHOST] pmtu 1500`** is the start: `src`'s own interface takes 1500 bytes, and the `?` says that line's hop number is a guess. Then one line for each answer: the hop, the address and the round trip. Each time `tracepath` learns a smaller path MTU, it starts that hop over, so a hop can print twice, as the first does after `[LOCALHOST]`. **`reached`**: the host answered *port unreachable*. The last line sums up the path MTU, the hops to the host, and **`back`**, the hops on the way back, worked out from the TTL of the host's answer; when the two differ, the path back is another path. Narrow the link between the routers:

```console runnable
$ sudo ip -n r1 link set eth1 mtu 1400; sudo ip -n r2 link set eth0 mtu 1400

$ sudo ip netns exec src tracepath -n 10.144.3.2
 1?: [LOCALHOST]                      pmtu 1500
 1:  10.144.1.1                                            0.033ms
 1:  10.144.1.1                                            0.005ms
 2:  10.144.1.1                                            0.008ms pmtu 1400
 2:  10.144.2.2                                            0.025ms
 3:  10.144.3.2                                            0.018ms reached
     Resume: pmtu 1400 hops 3 back 3

$ sudo ip -n r1 link set eth1 mtu 1500; sudo ip -n r2 link set eth0 mtu 1500; sudo ip -n src route flush cache
```

**`pmtu 1400`**, on the line of the hop whose link is narrower: `r1` could not send 1500 bytes on, and said so with *fragmentation needed*, and `tracepath` carried on at 1400. The flush makes `src` forget the 1400 it learned.

## IPv6

`ping` sends ICMPv6 for an IPv6 address, or with **`-6`** for a name; **`-4`** keeps to IPv4. **`ping6`** and **`ping4`** are the same program, under the names that once were two:

```console runnable
$ sudo ip netns exec src ping -6 -c 2 2001:db8:144:3::2
PING 2001:db8:144:3::2 (2001:db8:144:3::2) 56 data bytes
64 bytes from 2001:db8:144:3::2: icmp_seq=1 ttl=62 time=0.053 ms
64 bytes from 2001:db8:144:3::2: icmp_seq=2 ttl=62 time=0.103 ms

--- 2001:db8:144:3::2 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1004ms
rtt min/avg/max/mdev = 0.053/0.078/0.103/0.025 ms

$ ls -l /usr/bin/ping4 /usr/bin/ping6
lrwxrwxrwx 1 root root 4 Oct 31  2025 /usr/bin/ping4 -> ping
lrwxrwxrwx 1 root root 4 Oct 31  2025 /usr/bin/ping6 -> ping

$ sudo ip netns exec src ping6 -c 1 2001:db8:144:3::2
PING 2001:db8:144:3::2 (2001:db8:144:3::2) 56 data bytes
64 bytes from 2001:db8:144:3::2: icmp_seq=1 ttl=62 time=0.070 ms

--- 2001:db8:144:3::2 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.070/0.070/0.070/0.000 ms
```

The IPv6 header is 40 bytes, so the first line counts only the data, `56 data bytes`, and IPv6's hop limit stands in the place of the TTL. For traces, `tracepath -6`; there is no `tracepath6` any more. And `traceroute6` is two programs, depending on the machine:

```console runnable
$ command -v tracepath6 || echo "no tracepath6"
no tracepath6

$ readlink -f /usr/bin/traceroute6
/usr/bin/rltraceroute6

$ sudo ip netns exec src traceroute6 -n 2001:db8:144:3::2
traceroute to 2001:db8:144:3::2 (2001:db8:144:3::2) from 2001:db8:144:1::2, port 33434, from port 26580, 30 hops max, 60 bytes packets
 1  2001:db8:144:1::1  0.001 ms  0.022 ms  0.016 ms
 2  2001:db8:144:2::2  0.010 ms  0.020 ms  0.005 ms
 3  2001:db8:144:3::2  0.011 ms  0.007 ms  0.000 ms

$ sudo ip netns exec src traceroute -6 -n 2001:db8:144:3::2
traceroute to 2001:db8:144:3::2 (2001:db8:144:3::2), 30 hops max, 80 byte packets
 1  2001:db8:144:1::1  0.058 ms  0.004 ms  0.003 ms
 2  2001:db8:144:2::2  0.027 ms  0.004 ms  0.003 ms
 3  2001:db8:144:3::2  0.016 ms  0.004 ms  0.004 ms

$ sudo ip netns exec src tracepath -6 -n 2001:db8:144:3::2
 1?: [LOCALHOST]                        0.028ms pmtu 1500
 1:  2001:db8:144:1::1                                     0.038ms
 1:  2001:db8:144:1::1                                     0.010ms
 2:  2001:db8:144:2::2                                     0.016ms
 3:  2001:db8:144:3::2                                     0.011ms reached
     Resume: pmtu 1500 hops 3 back 3
```

Here **`traceroute6`** is `rltraceroute6`, from the `ndisc6` package, a program of its own whose first line also gives the source address and ports; elsewhere it is `traceroute -6`, the same `traceroute` as above. Their common options, `-n`, `-q`, `-w`, `-m` and `-I`, mean the same. The failures have IPv6 names:

```console runnable
$ sudo ip netns exec src ping -6 -c 3 -W 4 2001:db8:144:3::9
PING 2001:db8:144:3::9 (2001:db8:144:3::9) 56 data bytes
From 2001:db8:144:2::2 icmp_seq=1 Destination unreachable: Address unreachable
From 2001:db8:144:2::2 icmp_seq=2 Destination unreachable: Address unreachable
From 2001:db8:144:2::2 icmp_seq=3 Destination unreachable: Address unreachable

--- 2001:db8:144:3::9 ping statistics ---
3 packets transmitted, 0 received, +3 errors, 100% packet loss, time 2065ms
```

**`Address unreachable`**, from `r2`: IPv6's *host unreachable*, after `r2` asked its link with neighbour discovery and got no answer.

## mtr

**`mtr`** is `traceroute` and `ping` together: it traces the path, then keeps pinging every hop, and counts. Run full-screen, it updates as it goes, until you press `q`; **`-r`**, report, runs **`-c`** cycles, one a second, and prints the counts:

```console runnable
$ sudo ip netns exec src mtr -n -r -c 5 10.144.3.2
Start: 2026-10-31T01:52:24+0000
HOST: node1                       Loss%   Snt   Last   Avg  Best  Wrst StDev
  1.|-- 10.144.1.1                 0.0%     5    0.1   0.1   0.1   0.1   0.0
  2.|-- 10.144.2.2                 0.0%     5    0.1   0.1   0.1   0.1   0.0
  3.|-- 10.144.3.2                 0.0%     5    0.1   0.1   0.1   0.1   0.0
```

`HOST` is the machine it ran on. For each hop: **`Loss%`**, the share of probes that got no answer, **`Snt`**, how many were sent, then the round trip of the last, the average, the best and the worst, and **`StDev`**, how much they vary. Like `traceroute`, it can send UDP, `-u`, or TCP, **`-T`**, with **`-P`** for the port. Put back the ICMP limit on the routers, and send ten cycles a second for four seconds:

```console runnable
$ for r in r1 r2; do sudo ip netns exec $r sysctl -q -w net.ipv4.icmp_ratelimit=1000; done

$ sudo ip netns exec src mtr -n -r -c 40 -i 0.1 10.144.3.2
Start: 2026-10-31T01:52:34+0000
HOST: node1                       Loss%   Snt   Last   Avg  Best  Wrst StDev
  1.|-- 10.144.1.1                75.0%    40    0.1   0.1   0.0   0.1   0.0
  2.|-- 10.144.2.2                75.0%    40    0.1   0.1   0.0   0.1   0.0
  3.|-- 10.144.3.2                 0.0%    40    0.1   0.1   0.0   0.1   0.0
```

Most of the probes to each router got no answer, and none of those to `dst` were lost. That is not loss: every probe that reached `dst` crossed both routers. `r1` and `r2` answered about one a second, and threw the other probes away without a word: the limit they keep on ICMP errors, one a second to each address after a burst of up to six. `dst`'s answers are echo replies, which the limit leaves alone. Real loss starts at one hop and shows on every hop after it; loss at one hop alone is that hop keeping its errors down. *Finding what is slow* uses `mtr` on a path that does lose packets.

## Cleaning up

```console runnable
$ sudo ip -all netns delete
```

## Mistakes

- **Taking silence for a host that is down.** A firewall that drops pings looks the same. Trace with UDP or TCP probes, or try the port, before you decide.
- **Trusting the last line of a trace.** A firewall that rejects with *port unreachable* ends the trace as though it were the host. Check that the last address is the one you traced.
- **Reading loss at one hop as loss.** Routers limit their ICMP errors. Only loss that carries on to the hops after it is real.
- **Reading a `*` hop as the break.** If later hops answer, the packets went through it; it only did not answer, or had no route back.
- **Tracing without `-n` on a broken network.** Every hop waits for a DNS answer that may never come.
- **Expecting `traceroute6` and `tracepath6` everywhere.** `tracepath -6` and `traceroute -6` work wherever `tracepath` and `traceroute` are; `traceroute6` may be another program.

## Check yourself

```quiz
id: rc-host-unreach
question: "`ping 10.0.2.40` prints `From 10.0.2.1 icmp_seq=1 Destination Host Unreachable`, after about three seconds. `10.0.2.1` is the router on the server's network. What does that tell you?"
options:
  - "The router has no route to 10.0.2.40"
  - text: "The path to that network works, and the router got no ARP answer for 10.0.2.40 on its link"
    correct: true
  - "A firewall on the router rejects the ping"
  - "Your own machine has no route"
explain: "*Host unreachable* after a few seconds is ARP giving up: the router reached the server's link and nobody there has the address. A missing route gives *Net Unreachable* at once."
```

```quiz
id: rc-connect-unreach
question: "`ping 192.0.2.10` prints `ping: connect: Network is unreachable` at once, with no statistics. What is wrong?"
options:
  - "A router on the way has no route"
  - "The host is down"
  - "A firewall drops the ping"
  - text: "Your machine has no route for that address, so nothing was sent"
    correct: true
explain: "The error comes from your own kernel when `ping` asks it where to send. Check `ip route`, and `ip route get 192.0.2.10`."
```

```quiz
id: rc-loop
question: "A trace prints hop 3 as `10.0.4.1`, hop 4 as `10.0.4.2`, hop 5 as `10.0.4.1`, and so on to the end. What is it?"
options:
  - text: "A routing loop: the two routers send that destination to each other"
    correct: true
  - "Two links between the same routers, used in turn"
  - "A firewall that answers for the host"
  - "Loss at hop 3"
explain: "Each router sends the packet back to the other until its TTL runs out. `ping` shows the same loop as `Time to live exceeded`."
```

```quiz
id: rc-mtr-loss
question: "An `mtr` report shows 70% loss at hop 2, and 0% at hops 3 and 4, the destination. Where are packets lost?"
options:
  - "At hop 2"
  - "Between hops 2 and 3"
  - text: "Nowhere: hop 2 limits the ICMP errors it sends, and every probe that reached hop 4 crossed it"
    correct: true
  - "On the way back from hop 2 only"
explain: "Loss that does not carry on to the later hops is the router keeping its errors down, as Linux does at one a second per address after a burst of six."
```

```quiz
id: rc-silence
question: "`ping dst` gets no replies, and no error lines. `traceroute -n dst` reaches it. What do you know?"
options:
  - "The host is down"
  - text: "The host is up and the path works; something drops ICMP echo"
    correct: true
  - "There is no route back from the host"
  - "The host's link does not answer ARP"
explain: "The UDP probes got to the host and its answers got back, so the path works both ways. What is left is a rule that drops pings."
```

```quiz
id: rc-last-hop
question: "You trace `10.0.9.5`, and the trace ends at hop 4 with `10.0.8.1`, no `!` after the time. What is the likeliest reading?"
options:
  - "The host is 10.0.8.1, under another address"
  - "Hop 4 is the last router, and the host answered for it"
  - "The path MTU is reached at hop 4"
  - text: "A firewall at 10.0.8.1 answers the probes with port unreachable, so the host was never reached"
    correct: true
explain: "*Port unreachable* is the answer `traceroute` stops at, whoever sends it. When the last address is not the one you traced, something on the way sent it."
```

```command
id: rc-ping-cmd
question: "Send 4 pings to `10.0.0.5`, a fifth of a second apart, printing only the summary."
accept:
  - "ping -c 4 -i 0.2 -q 10.0.0.5"
  - "ping -q -c 4 -i 0.2 10.0.0.5"
  - "ping -c4 -i0.2 -q 10.0.0.5"
pattern: '^ping (?=.*-c ?4 )(?=.*-i ?0?\.2 )(?=.*-q )(?:(?:-c ?4|-i ?0?\.2|-q) ){3}10\.0\.0\.5$'
explain: "`-c 4` stops after four, `-i 0.2` is the gap in seconds, and `-q` keeps only the first line and the summary."
```

```command
id: rc-trace-icmp-cmd
question: "Trace the path to `10.0.0.5` with ICMP echo probes, printing addresses without names."
accept:
  - "traceroute -n -I 10.0.0.5"
  - "traceroute -I -n 10.0.0.5"
  - "traceroute -nI 10.0.0.5"
pattern: '^(sudo )?traceroute (-n -I|-I -n|-nI|-In) 10\.0\.0\.5$'
explain: "`-I` sends echo requests instead of UDP, and `-n` skips the name lookups. ICMP probes need root."
```

```command
id: rc-tracepath6-cmd
question: "Trace the IPv6 path to `2001:db8::5`, with its path MTU, without root and without names."
accept:
  - "tracepath -6 -n 2001:db8::5"
  - "tracepath -n -6 2001:db8::5"
pattern: '^tracepath (-6 -n|-n -6|-6n|-n6) 2001:db8::5$'
explain: "`tracepath -6` is what `tracepath6` used to be, and `-n` prints addresses only."
```

```command
id: rc-mtr-cmd
question: "Get an `mtr` report of 10 cycles to `10.0.0.5`, with addresses only."
accept:
  - "mtr -n -r -c 10 10.0.0.5"
  - "mtr -r -n -c 10 10.0.0.5"
  - "mtr -rn -c 10 10.0.0.5"
pattern: '^(sudo )?mtr (?=(?:.* )?(?:-rn|-nr|-r|--report) )(?=(?:.* )?(?:-rn|-nr|-n|--no-dns) )(?=.*-c ?10 )(?:(?:-rn|-nr|-r|-n|--report|--no-dns|-c ?10) )+10\.0\.0\.5$'
explain: "`-r` runs the cycles and prints a report instead of the full-screen display, `-c 10` sets the cycles, and `-n` skips names."
```

## Practice

```task
id: rc-silent-hop
title: The hop that says nothing
goal: |
  `h1` cannot reach `h2`, `10.145.4.2`, through the routers `ra`, `rb` and `rc`, and a trace from `h1` stops after two hops. Find what is wrong and fix it, so that `h1` gets replies from `h2`.
setup: |
  for n in h1 ra rb rc h2; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in h1 ra rb rc h2; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n h1 link add eth0 type veth peer name eth0 netns ra
  sudo ip -n ra link add eth1 type veth peer name eth0 netns rb
  sudo ip -n rb link add eth1 type veth peer name eth0 netns rc
  sudo ip -n rc link add eth1 type veth peer name eth0 netns h2
  sudo ip -n h1 addr add 10.145.1.2/24 dev eth0; sudo ip -n ra addr add 10.145.1.1/24 dev eth0; sudo ip -n ra addr add 10.145.2.1/24 dev eth1
  sudo ip -n rb addr add 10.145.2.2/24 dev eth0; sudo ip -n rb addr add 10.145.3.1/24 dev eth1
  sudo ip -n rc addr add 10.145.3.2/24 dev eth0; sudo ip -n rc addr add 10.145.4.1/24 dev eth1; sudo ip -n h2 addr add 10.145.4.2/24 dev eth0
  for l in h1:eth0 ra:eth0 ra:eth1 rb:eth0 rb:eth1 rc:eth0 rc:eth1 h2:eth0; do sudo ip -n ${l%:*} link set ${l#*:} up; done
  sudo ip -n h1 route add default via 10.145.1.1; sudo ip -n h2 route add default via 10.145.4.1
  sudo ip -n ra route add 10.145.3.0/24 via 10.145.2.2; sudo ip -n ra route add 10.145.4.0/24 via 10.145.2.2
  sudo ip -n rb route add 10.145.1.0/24 via 10.145.2.1; sudo ip -n rb route add 10.145.4.0/24 via 10.145.3.2
  sudo ip -n rc route add 10.145.2.0/24 via 10.145.3.1
  for r in ra rb rc; do sudo ip netns exec $r sysctl -q -w net.ipv4.ip_forward=1; done
hints:
  - '`sudo ip netns exec h1 traceroute -n 10.145.4.2`: `ra` and `rb` answer. Is the third hop not there, or unable to answer?'
  - 'A router answers a probe by sending to `h1`. Ask `rc` how it would: `sudo ip -n rc route get 10.145.1.2`.'
  - '`sudo ip -n rc route add 10.145.1.0/24 via 10.145.3.1`.'
checks:
  - name: h1 gets replies from h2
    run: |
      sudo ip netns exec h1 ping -c 1 -W 2 10.145.4.2 > /dev/null && echo "replies" || echo "no reply"
    expect: "replies"
solution: |
  sudo ip -n rc route add 10.145.1.0/24 via 10.145.3.1
```

```task
id: rc-loop-fix
title: Round in circles
goal: |
  From `h1`, `ping 10.146.4.2` gets `Time to live exceeded`. `h1` reaches `h2` through `ra`, `rb` and `rc`, in that order. Find the router that sends the packets the wrong way, and fix its route, so that `h1` gets replies from `h2`.
setup: |
  for n in h1 ra rb rc h2; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in h1 ra rb rc h2; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n h1 link add eth0 type veth peer name eth0 netns ra
  sudo ip -n ra link add eth1 type veth peer name eth0 netns rb
  sudo ip -n rb link add eth1 type veth peer name eth0 netns rc
  sudo ip -n rc link add eth1 type veth peer name eth0 netns h2
  sudo ip -n h1 addr add 10.146.1.2/24 dev eth0; sudo ip -n ra addr add 10.146.1.1/24 dev eth0; sudo ip -n ra addr add 10.146.2.1/24 dev eth1
  sudo ip -n rb addr add 10.146.2.2/24 dev eth0; sudo ip -n rb addr add 10.146.3.1/24 dev eth1
  sudo ip -n rc addr add 10.146.3.2/24 dev eth0; sudo ip -n rc addr add 10.146.4.1/24 dev eth1; sudo ip -n h2 addr add 10.146.4.2/24 dev eth0
  for l in h1:eth0 ra:eth0 ra:eth1 rb:eth0 rb:eth1 rc:eth0 rc:eth1 h2:eth0; do sudo ip -n ${l%:*} link set ${l#*:} up; done
  sudo ip -n h1 route add default via 10.146.1.1; sudo ip -n h2 route add default via 10.146.4.1
  sudo ip -n ra route add 10.146.3.0/24 via 10.146.2.2; sudo ip -n ra route add 10.146.4.0/24 via 10.146.2.2
  sudo ip -n rb route add 10.146.1.0/24 via 10.146.2.1; sudo ip -n rb route add 10.146.4.0/24 via 10.146.2.1
  sudo ip -n rc route add 10.146.1.0/24 via 10.146.3.1; sudo ip -n rc route add 10.146.2.0/24 via 10.146.3.1
  for r in ra rb rc; do sudo ip netns exec $r sysctl -q -w net.ipv4.ip_forward=1; done
hints:
  - '`sudo ip netns exec h1 traceroute -n -m 8 10.146.4.2`. Which two addresses take turns?'
  - 'The router that should send `10.146.4.0/24` on to `rc` sends it back instead: `sudo ip -n rb route get 10.146.4.2`.'
  - '`sudo ip -n rb route replace 10.146.4.0/24 via 10.146.3.2`.'
checks:
  - name: h1 gets replies from h2
    run: |
      sudo ip netns exec h1 ping -c 1 -W 2 10.146.4.2 > /dev/null && echo "replies" || echo "no reply"
    expect: "replies"
solution: |
  sudo ip -n rb route replace 10.146.4.0/24 via 10.146.3.2
```

```task
id: rc-v6-stops
title: IPv4 only
goal: |
  `h1` reaches `h2` over IPv4, at `10.147.3.2`, through `ra` and `rb`, but not over IPv6, at `2001:db8:147:3::2`. Find where IPv6 stops, and fix it, so that `h1` gets replies from `h2` over both.
setup: |
  for n in h1 ra rb h2; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in h1 ra rb h2; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.accept_dad=0 net.ipv6.conf.default.accept_dad=0; sudo ip -n $n link set lo up; done
  sudo ip -n h1 link add eth0 type veth peer name eth0 netns ra
  sudo ip -n ra link add eth1 type veth peer name eth0 netns rb
  sudo ip -n rb link add eth1 type veth peer name eth0 netns h2
  for x in h1:eth0:1.2 ra:eth0:1.1 ra:eth1:2.1 rb:eth0:2.2 rb:eth1:3.1 h2:eth0:3.2; do h=${x%%:*}; d=${x#*:}; d=${d%:*}; a=${x##*:}; sudo ip -n $h addr add 10.147.$a/24 dev $d; sudo ip -n $h addr add 2001:db8:147:${a%.*}::${a#*.}/64 dev $d; sudo ip -n $h link set $d up; done
  sudo ip -n h1 route add default via 10.147.1.1; sudo ip -n h1 -6 route add default via 2001:db8:147:1::1
  sudo ip -n h2 route add default via 10.147.3.1; sudo ip -n h2 -6 route add default via 2001:db8:147:3::1
  sudo ip -n ra route add 10.147.3.0/24 via 10.147.2.2; sudo ip -n ra -6 route add 2001:db8:147:3::/64 via 2001:db8:147:2::2
  sudo ip -n rb route add 10.147.1.0/24 via 10.147.2.1; sudo ip -n rb -6 route add 2001:db8:147:1::/64 via 2001:db8:147:2::1
  sudo ip netns exec ra sysctl -q -w net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1
  sudo ip netns exec rb sysctl -q -w net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=0
hints:
  - '`sudo ip netns exec h1 traceroute -6 -n 2001:db8:147:3::2`: how far does it get?'
  - 'Does the router after the last answer pass IPv6 packets on? `sudo ip netns exec rb sysctl net.ipv6.conf.all.forwarding`.'
  - '`sudo ip netns exec rb sysctl -w net.ipv6.conf.all.forwarding=1`.'
checks:
  - name: h1 gets replies from h2 over IPv6 and IPv4
    run: |
      sudo ip netns exec h1 ping -6 -c 1 -W 2 2001:db8:147:3::2 > /dev/null && a="replies" || a="no reply"
      sudo ip netns exec h1 ping -4 -c 1 -W 2 10.147.3.2 > /dev/null && b="replies" || b="no reply"
      echo "IPv6: $a, IPv4: $b"
    expect: "IPv6: replies, IPv4: replies"
solution: |
  sudo ip netns exec rb sysctl -w net.ipv6.conf.all.forwarding=1
```
