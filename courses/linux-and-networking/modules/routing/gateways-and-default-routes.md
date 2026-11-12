---
id: gateways-and-default-routes
title: "Gateways and default routes"
summary: "Give a machine two ways out with two default routes and their metrics, then break each gateway in turn: a lost cable, a gateway that stops answering, a failure further away. See which of them the kernel notices, move traffic with `ip route replace`, reach a gateway outside your own network with `onlink`, and watch the table change with `ip monitor` and `rtmon`."
minutes: 35
objectives:
  - Add a default route and a backup with a higher metric, and say which one the kernel uses
  - Tell apart a lost carrier, a gateway that does not answer and a failure past the gateway, by what `ip route`, `ip neigh` and `ping` show
  - Make the kernel skip routes whose link is down with `ignore_routes_with_linkdown`
  - Move a default route to another gateway in one step with `ip route replace`
  - Reach a gateway outside the interface's own network with `onlink`
  - Watch routes change with `ip monitor`, and record changes with `rtmon`
sources:
  - title: "ip-route(8)"
    url: https://man7.org/linux/man-pages/man8/ip-route.8.html
  - title: "ip-monitor(8)"
    url: https://man7.org/linux/man-pages/man8/ip-monitor.8.html
  - title: "Linux kernel: IP sysctl"
    url: https://docs.kernel.org/networking/ip-sysctl.html
  - title: "NetworkManager: nm-settings-nmcli(5)"
    url: https://networkmanager.dev/docs/api/latest/nm-settings-nmcli.html
  - title: "LPI 205.2: Advanced Network Configuration"
    url: https://wiki.lpi.org/wiki/LPIC-2_Objectives_V4.5#205.2_Advanced_Network_Configuration_.28weight:_4.29
resources:
  - title: "systemd.network(5), [Route]"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd.network.html
    kind: reference
    note: "How networkd writes a default route, its `Metric=` and `GatewayOnLink=`."
  - title: "Netplan: YAML configuration, routes"
    url: https://netplan.readthedocs.io/en/stable/netplan-yaml/
    kind: reference
    note: "The `routes:` list with `to: default`, `via:`, `metric:` and `on-link:`."
---

## Two ways out

The **default route**, `default`, is the route for 0.0.0.0/0: its prefix is zero bits long, so it matches every address, and as the shortest prefix it is used only for packets no other route matches. Its gateway is the machine's way out, and many machines have two: a laptop with a cable and Wi-Fi, a server with two uplinks. Build a host `h` with two gateways, `ga` on 192.168.10.0/24 and `gb` on 192.168.20.0/24. Each gateway also holds 203.0.113.9, which stands for some address far away:

```console runnable
$ for n in h ga gb; do sudo ip netns add $n; sudo ip -n $n link set lo up; done

$ sudo ip -n h link add eth0 type veth peer name eth0 netns ga

$ sudo ip -n h link add eth1 type veth peer name eth0 netns gb

$ sudo ip -n h addr add 192.168.10.10/24 dev eth0; sudo ip -n h link set eth0 up

$ sudo ip -n h addr add 192.168.20.10/24 dev eth1; sudo ip -n h link set eth1 up

$ sudo ip -n ga addr add 192.168.10.1/24 dev eth0; sudo ip -n ga link set eth0 up

$ sudo ip -n gb addr add 192.168.20.1/24 dev eth0; sudo ip -n gb link set eth0 up

$ for g in ga gb; do sudo ip -n $g addr add 203.0.113.9/32 dev lo; done
```

Two default routes are the same prefix, so they need different metrics, and the lower one wins. The other is a **backup**, used only when the first is gone:

```console runnable
$ sudo ip -n h route add default via 192.168.10.1 metric 100

$ sudo ip -n h route add default via 192.168.20.1 metric 200

$ sudo ip -n h route
default via 192.168.10.1 dev eth0 metric 100
default via 192.168.20.1 dev eth1 metric 200
192.168.10.0/24 dev eth0 proto kernel scope link src 192.168.10.10
192.168.20.0/24 dev eth1 proto kernel scope link src 192.168.20.10

$ sudo ip -n h route get 203.0.113.9
203.0.113.9 via 192.168.10.1 dev eth0 src 192.168.10.10 uid 0
    cache
```

A second default with the same metric is refused, as any route with the same prefix and metric is:

```console runnable
$ sudo ip -n h route add default via 192.168.20.1 metric 100
RTNETLINK answers: File exists
```

The programs that configure a machine pick the metrics for you. NetworkManager gives a wired connection 100 and Wi-Fi 600, so a laptop prefers the cable while both are up. With networkd or netplan you set them: `metric: 100` under a route in netplan, `Metric=` in a `.network` file's `[Route]`.

## How a gateway fails

A backup route helps only if the kernel stops using the first. A gateway fails in three ways, and the kernel notices only one of them.

**The cable.** Take `ga`'s side of the link down, as a pulled cable or a switch port that dies would:

```console runnable
$ sudo ip -n ga link set eth0 down

$ sudo ip -n h link show eth0 | grep -o 'NO-CARRIER'
NO-CARRIER

$ sudo ip -n h route
default via 192.168.10.1 dev eth0 metric 100 linkdown
default via 192.168.20.1 dev eth1 metric 200
192.168.10.0/24 dev eth0 proto kernel scope link src 192.168.10.10 linkdown
192.168.20.0/24 dev eth1 proto kernel scope link src 192.168.20.10

$ sudo ip -n h route get 203.0.113.9
203.0.113.9 via 192.168.10.1 dev eth0 src 192.168.10.10 uid 0
    cache

$ sudo ip netns exec h ping -c 1 -W 1 203.0.113.9
PING 203.0.113.9 (203.0.113.9) 56(84) bytes of data.

--- 203.0.113.9 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms
```

`h`'s interface lost its **carrier**, and the routes through it are marked **`linkdown`**. The kernel keeps choosing them anyway, and the ping dies. That is the default, `ignore_routes_with_linkdown` set to 0; set it to 1 for the interface, and a lookup skips routes marked `linkdown`:

```console runnable
$ sudo ip netns exec h sysctl -w net.ipv4.conf.eth0.ignore_routes_with_linkdown=1
net.ipv4.conf.eth0.ignore_routes_with_linkdown = 1

$ sudo ip -n h route get 203.0.113.9
203.0.113.9 via 192.168.20.1 dev eth1 src 192.168.20.10 uid 0
    cache

$ sudo ip netns exec h ping -c 1 -W 1 203.0.113.9
PING 203.0.113.9 (203.0.113.9) 56(84) bytes of data.
64 bytes from 203.0.113.9: icmp_seq=1 ttl=64 time=0.098 ms

--- 203.0.113.9 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.098/0.098/0.098/0.000 ms
```

The backup takes over, and gives the way back when the carrier returns. Setting `net.ipv4.conf.all.ignore_routes_with_linkdown` turns it on for every interface. Turn it off here and plug the cable back in:

```console runnable
$ sudo ip netns exec h sysctl -w net.ipv4.conf.eth0.ignore_routes_with_linkdown=0
net.ipv4.conf.eth0.ignore_routes_with_linkdown = 0

$ sudo ip -n ga link set eth0 up
```

**The gateway.** The cable is fine, and the gateway does not answer: it is switched off behind a switch, or it lost its address. Remove `ga`'s address, and ask `h` to send:

```console runnable
$ sudo ip -n h neigh flush dev eth0

$ sudo ip -n ga addr del 192.168.10.1/24 dev eth0

$ sudo ip netns exec h ping -c 4 203.0.113.9
PING 203.0.113.9 (203.0.113.9) 56(84) bytes of data.
From 192.168.10.10 icmp_seq=1 Destination Host Unreachable
From 192.168.10.10 icmp_seq=2 Destination Host Unreachable
From 192.168.10.10 icmp_seq=3 Destination Host Unreachable
From 192.168.10.10 icmp_seq=4 Destination Host Unreachable

--- 203.0.113.9 ping statistics ---
4 packets transmitted, 0 received, +4 errors, 100% packet loss, time 3066ms
pipe 4

$ sudo ip -n h neigh show dev eth0
192.168.10.1 FAILED

$ sudo ip -n h route
default via 192.168.10.1 dev eth0 metric 100
default via 192.168.20.1 dev eth1 metric 200
192.168.10.0/24 dev eth0 proto kernel scope link src 192.168.10.10
192.168.20.0/24 dev eth1 proto kernel scope link src 192.168.20.10
```

`h` asked who has 192.168.10.1, and no one answered: `Destination Host Unreachable`, reported by `h` itself, from its own address, and a neighbour entry that `FAILED`. `pipe 4` says four pings were waiting at once, held while the address was asked for. The route stays as it was, and the next packet asks again. Give `ga` its address back:

```console runnable
$ sudo ip -n ga addr add 192.168.10.1/24 dev eth0
```

**Past the gateway.** The gateway answers, and its own way on is broken. Here `ga` loses the far address:

```console runnable
$ sudo ip -n ga addr del 203.0.113.9/32 dev lo

$ sudo ip netns exec h ping -c 1 -W 1 203.0.113.9
PING 203.0.113.9 (203.0.113.9) 56(84) bytes of data.
From 192.168.10.1 icmp_seq=1 Destination Net Unreachable

--- 203.0.113.9 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms

$ sudo ip -n h route get 203.0.113.9
203.0.113.9 via 192.168.10.1 dev eth0 src 192.168.10.10 uid 0
    cache
```

`ga` had no route and said so: `Destination Net Unreachable`, from 192.168.10.1. Often there is not even that, and packets vanish further on. Either way the kernel goes on sending to `ga`: an ICMP error, or no answer at all, never changes a route.

Only the lost carrier is something the kernel sees, and it acts on it only when told to. To fail over on the other two, something must test the way out and change the routes: a routing protocol, as *OSPF* and *BGP* run, or a program that pings through each gateway.

## Moving the default route

Moving to `gb` by hand is one command. **`ip route replace`** changes the route with the same prefix and metric in place, or adds it if there is none, so there is no moment with no default route at all, as there would be between a `del` and an `add`:

```console runnable
$ sudo ip -n h route replace default via 192.168.20.1 metric 100

$ sudo ip -n h route
default via 192.168.20.1 dev eth1 metric 100
default via 192.168.20.1 dev eth1 metric 200
192.168.10.0/24 dev eth0 proto kernel scope link src 192.168.10.10
192.168.20.0/24 dev eth1 proto kernel scope link src 192.168.20.10

$ sudo ip netns exec h ping -c 1 203.0.113.9
PING 203.0.113.9 (203.0.113.9) 56(84) bytes of data.
64 bytes from 203.0.113.9: icmp_seq=1 ttl=64 time=0.084 ms

--- 203.0.113.9 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.084/0.084/0.084/0.000 ms
```

Gateways that come back are not used again until a route sends to them: `ga` gets its address back, and `h` keeps sending through `gb` until the route moves back:

```console runnable
$ sudo ip -n ga addr add 203.0.113.9/32 dev lo

$ sudo ip -n h route replace default via 192.168.10.1 metric 100
```

## A gateway outside your network

A gateway must be on one of the interface's networks, or the kernel refuses it. Some providers set up servers so that it is not: the server gets one address, a `/32`, and its gateway an address of the provider's, such as `172.31.1.1`. Build that server, `vps`, and its provider, `isp`:

```console runnable
$ for n in vps isp; do sudo ip netns add $n; sudo ip -n $n link set lo up; done

$ sudo ip -n vps link add eth0 type veth peer name eth0 netns isp

$ sudo ip -n vps addr add 203.0.113.50/32 dev eth0; sudo ip -n vps link set eth0 up

$ sudo ip -n isp addr add 172.31.1.1/32 dev eth0; sudo ip -n isp link set eth0 up

$ sudo ip -n isp route add 203.0.113.50/32 dev eth0

$ sudo ip -n isp addr add 198.51.100.9/32 dev lo

$ sudo ip -n vps route add default via 172.31.1.1
Error: Nexthop has invalid gateway.
```

`Nexthop has invalid gateway`: no route of `vps` reaches 172.31.1.1 directly. **`onlink`** tells the kernel to take the gateway as directly on the link anyway, and ask for it there:

```console runnable
$ sudo ip -n vps route add default via 172.31.1.1 dev eth0 onlink

$ sudo ip -n vps route
default via 172.31.1.1 dev eth0 onlink

$ sudo ip netns exec vps ping -c 1 198.51.100.9
PING 198.51.100.9 (198.51.100.9) 56(84) bytes of data.
64 bytes from 198.51.100.9: icmp_seq=1 ttl=64 time=0.052 ms

--- 198.51.100.9 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.052/0.052/0.052/0.000 ms

$ sudo ip -n vps neigh
172.31.1.1 dev eth0 lladdr aa:f2:4e:fb:26:07 REACHABLE
```

`onlink` needs a `dev`, since nothing else says which link the gateway is on. Netplan writes it as `on-link: true` under the route, and networkd as `GatewayOnLink=yes`. The other way is a route to the gateway itself first, `172.31.1.1 dev eth0`, after which the gateway is reachable directly and a plain `via` works.

## Watching the table change

**`ip monitor`** prints each change to the kernel's tables as it happens, until stopped. `ip monitor route` prints routes alone, and `-4` IPv4 alone. In a second terminal it would run until Ctrl-C; here it runs in the background for ten seconds, into a file, while you change `h`'s routes:

```console runnable
$ (sudo timeout 10 ip -n h -4 monitor route > route-events.txt &); sleep 1

$ sudo ip -n h route del default via 192.168.20.1 metric 200

$ sudo ip -n h link set eth0 down; sudo ip -n h link set eth0 up

$ sudo ip -n h route add default via 192.168.20.1 metric 200

$ sleep 1; cat route-events.txt
Deleted default via 192.168.20.1 dev eth1 metric 200
192.168.10.0/24 dev eth0 proto kernel scope link src 192.168.10.10
broadcast 192.168.10.255 dev eth0 table local proto kernel scope link src 192.168.10.10
default via 192.168.20.1 dev eth1 metric 200

$ sudo ip -n h route
default via 192.168.20.1 dev eth1 metric 200
192.168.10.0/24 dev eth0 proto kernel scope link src 192.168.10.10
192.168.20.0/24 dev eth1 proto kernel scope link src 192.168.20.10
```

A route added prints as itself, and one deleted with `Deleted`. Taking `eth0` down removed every route through it, the default route through `ga` too, and none of that shows: the kernel does not announce the routes it removes because a link went down, only the link change. When `eth0` came up, its own network's route and its broadcast address came back, and they do show. The default route through `ga` did not come back: routes added by hand are gone for good when their interface goes down, and only the program that configures the machine puts them back.

**`rtmon`** records the same messages into a file, in the kernel's own format, and every kind of them: links, addresses, neighbours, routes, starting with a list of every link. `ip monitor file` plays the file back, with the time of each:

```console runnable
$ (sudo ip netns exec h timeout 4 rtmon file rt.log &); sleep 1

$ sudo ip -n h route add 10.99.0.0/16 via 192.168.20.1

$ sudo ip -n h route del 10.99.0.0/16 via 192.168.20.1

$ sleep 3; ip monitor file rt.log | grep -B 1 10.99
Timestamp: Fri Oct 30 19:48:55 2026 219733 us
10.99.0.0/16 via 192.168.20.1 dev eth1
Timestamp: Fri Oct 30 19:48:55 2026 358523 us
Deleted 10.99.0.0/16 via 192.168.20.1 dev eth1
```

Started at boot, `rtmon` keeps a record of a machine's network changes to read after the fact.

## Cleaning up

```console runnable
$ for n in h ga gb vps isp; do sudo ip netns delete $n; done; sudo rm -f rt.log route-events.txt
```

## Mistakes

- **Two default routes with no metric.** The second is refused with `File exists`. Give the backup a higher metric.
- **Expecting the backup to take over by itself.** Only a lost carrier can move traffic, and only with `ignore_routes_with_linkdown` on. A dead gateway behind a working switch, or a failure past it, needs something that tests the path.
- **`del` and then `add`.** For a moment there is no route, and anything sent then fails. `ip route replace` does it in one step.
- **Routes added by hand after a link flap.** Taking an interface down deletes its routes; bringing it up restores only its own network. Put routes in the machine's network configuration.
- **A gateway outside the network without `onlink`.** `Nexthop has invalid gateway`. Add `dev NAME onlink`, or a route to the gateway first.
- **Reading `ip monitor` for routes a link took with it.** They go without a message. Watch the links as well.

## Check yourself

```quiz
id: gw-metric
question: "A host has `default via 192.168.10.1 metric 100` and `default via 192.168.20.1 metric 200`. Both gateways work. Where does a packet to 8.8.8.8 go?"
options:
  - text: "To 192.168.10.1: the same prefix, and the lower metric wins"
    correct: true
  - "To 192.168.20.1: the higher metric wins"
  - "Half to each"
  - "To whichever route was added first"
explain: "The metric only matters between routes of the same prefix, and then the lowest wins. The other is a backup."
```

```quiz
id: gw-linkdown
question: "`ip route` shows `default via 192.168.10.1 dev eth0 metric 100 linkdown`, and a backup with metric 200. `ignore_routes_with_linkdown` is 0. Which route does a packet take?"
options:
  - text: "The `linkdown` route, and the packet is lost"
    correct: true
  - "The backup, since the first is down"
  - "Neither: the kernel deletes `linkdown` routes"
  - "Both, in turn"
explain: "With `ignore_routes_with_linkdown` at 0, the default, the kernel marks the route and keeps using it. At 1 a lookup skips it."
```

```quiz
id: gw-host-unreach
question: "A ping prints `From 192.168.10.10 icmp_seq=1 Destination Host Unreachable`, and 192.168.10.10 is the sender's own address. What happened?"
options:
  - text: "The sender asked for its gateway's link address and got no answer"
    correct: true
  - "The gateway has no route to the destination"
  - "The destination host is down"
  - "The sender has no route"
explain: "An error from your own address is your own kernel: the neighbour lookup for the next hop failed. A gateway with no route answers from the gateway's address, `Destination Net Unreachable`."
```

```quiz
id: gw-noticed
question: "Which of these makes the kernel stop using a default route, once `ignore_routes_with_linkdown` is 1?"
options:
  - text: "The interface losing its carrier"
    correct: true
  - "The gateway no longer answering ARP"
  - "The gateway answering with Destination Net Unreachable"
  - "Pings through the gateway timing out"
explain: "Only the carrier is something the kernel tracks on a route. The others need a routing protocol or a program that tests the path and changes the routes."
```

```quiz
id: gw-replace
question: "Why use `ip route replace default via 192.168.20.1 metric 100` to move a default route, instead of `ip route del` and then `ip route add`?"
options:
  - text: "It changes the route in one step, so there is never a moment without one"
    correct: true
  - "`ip route del` cannot delete a default route"
  - "`replace` also keeps the old gateway as a backup"
  - "`add` would refuse the new gateway"
explain: "`replace` swaps the route with that prefix and metric, or adds one if there is none."
```

```quiz
id: gw-onlink-gateway
question: "A server has `203.0.113.50/32` on `eth0`, and its provider's gateway is 172.31.1.1. `ip route add default via 172.31.1.1` says `Nexthop has invalid gateway`. What works?"
options:
  - text: "`ip route add default via 172.31.1.1 dev eth0 onlink`"
    correct: true
  - "`ip route add default via 172.31.1.1 metric 1`"
  - "`ip route replace default via 172.31.1.1`"
  - "`ip addr add 172.31.1.1/32 dev eth0`"
explain: "`onlink` takes the gateway as directly on `eth0` even though no address of `eth0` covers it. Adding 172.31.1.1 to the server itself would make it the server's own address."
```

```quiz
id: gw-flap
question: "A default route was added by hand. The interface goes down and comes up again. What is in the table?"
options:
  - text: "The interface's own network, and no default route through it"
    correct: true
  - "Everything as it was"
  - "The default route, marked `linkdown`"
  - "Nothing for that interface until `ip link set up` is run twice"
explain: "Taking an interface down deletes its routes. Bringing it up restores the routes of its addresses, not the ones added by hand."
```

```command
id: gw-backup-cmd
question: "Add a backup default route via 192.168.20.1 with metric 200."
accept:
  - "ip route add default via 192.168.20.1 metric 200"
pattern: '^(sudo )?ip (-4 )?r(oute|o|)? (add|a) (default|0\.0\.0\.0/0) via 192\.168\.20\.1( dev \S+)? (metric|priority|preference) 200$'
explain: "Same prefix as the main default, higher metric: used only when the first is gone."
```

```command
id: gw-replace-cmd
question: "Change the default route with metric 100 so it goes via 192.168.20.1, in one step."
accept:
  - "ip route replace default via 192.168.20.1 metric 100"
pattern: '^(sudo )?ip (-4 )?r(oute|o|)? (replace|change) (default|0\.0\.0\.0/0) via 192\.168\.20\.1( dev \S+)? (metric|priority|preference) 100$'
explain: "`replace` changes the route with that prefix and metric in place; `change` does too, when it exists."
```

```command
id: gw-monitor-cmd
question: "Watch the routing table change as it happens."
accept:
  - "ip monitor route"
pattern: '^(sudo )?ip (-4 |-6 )?mon(itor)? (route|all)$'
explain: "`ip monitor route` prints each route added, replaced and deleted until Ctrl-C."
```

## Practice

```task
id: gw-backup
title: A second way out
goal: |
  The laptop `lt` reaches the world through `ra` (`192.168.31.1`), its default route. It also has a second link, to `rb` (`192.168.32.1`). Add a default route through `rb` that the laptop uses only when the route through `ra` is gone.
setup: |
  for n in lt ra rb; do sudo ip netns delete $n 2>/dev/null; done
  for n in lt ra rb; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n lt link add eth0 type veth peer name eth0 netns ra
  sudo ip -n lt link add eth1 type veth peer name eth0 netns rb
  sudo ip -n lt addr add 192.168.31.10/24 dev eth0; sudo ip -n lt link set eth0 up
  sudo ip -n lt addr add 192.168.32.10/24 dev eth1; sudo ip -n lt link set eth1 up
  sudo ip -n ra addr add 192.168.31.1/24 dev eth0; sudo ip -n ra link set eth0 up
  sudo ip -n rb addr add 192.168.32.1/24 dev eth0; sudo ip -n rb link set eth0 up
  for g in ra rb; do sudo ip -n $g addr add 203.0.113.9/32 dev lo; done
  sudo ip -n lt route add default via 192.168.31.1 metric 100
hints:
  - 'Both are the same prefix, `default`; the kernel chooses between them by metric.'
  - 'The route through `ra` has metric 100. The backup needs a higher one.'
  - '`sudo ip -n lt route add default via 192.168.32.1 metric 200`.'
checks:
  - name: lt still goes through ra
    run: |
      sudo ip -n lt route get 203.0.113.9 | grep -o 'via [0-9.]*' || echo "no route"
    expect: via 192.168.31.1
  - name: a default route through rb, with a higher metric
    run: |
      sudo ip -n lt -j route show default | jq -r '(map(select(.gateway == "192.168.31.1")) | .[0].metric // 0) as $a | map(select(.gateway == "192.168.32.1")) | if length == 0 then "no default route through rb" elif (.[0].metric // 0) > $a then "a backup through rb" else "the route through rb is not a backup" end'
    expect: a backup through rb
  - name: lt still has its route through ra
    run: |
      sudo ip -n lt route show default via 192.168.31.1 | grep -c . || true
    expect: "1"
solution: |
  sudo ip -n lt route add default via 192.168.32.1 metric 200
```

```task
id: gw-carrier
title: A cable that is out
goal: |
  The host `hc` has two default routes: metric 100 through `ca` (`192.168.41.1`, on `eth0`) and metric 200 through `cb` (`192.168.42.1`, on `eth1`). The cable to `ca` is out, and `hc` cannot reach 203.0.113.9. Make `hc` skip routes whose link is down, without deleting the route through `ca`.
setup: |
  for n in hc ca cb; do sudo ip netns delete $n 2>/dev/null; done
  for n in hc ca cb; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n hc link add eth0 type veth peer name eth0 netns ca
  sudo ip -n hc link add eth1 type veth peer name eth0 netns cb
  sudo ip -n hc addr add 192.168.41.10/24 dev eth0; sudo ip -n hc link set eth0 up
  sudo ip -n hc addr add 192.168.42.10/24 dev eth1; sudo ip -n hc link set eth1 up
  sudo ip -n cb addr add 192.168.42.1/24 dev eth0; sudo ip -n cb link set eth0 up
  sudo ip -n ca addr add 192.168.41.1/24 dev eth0
  for g in ca cb; do sudo ip -n $g addr add 203.0.113.9/32 dev lo; done
  sudo ip -n hc route add default via 192.168.41.1 metric 100
  sudo ip -n hc route add default via 192.168.42.1 metric 200
  sudo ip netns exec hc sysctl -qw net.ipv4.conf.all.ignore_routes_with_linkdown=0 net.ipv4.conf.eth0.ignore_routes_with_linkdown=0 net.ipv4.conf.eth1.ignore_routes_with_linkdown=0
hints:
  - '`sudo ip -n hc route` marks the route through `ca` with `linkdown`, and `ip route get` still picks it.'
  - 'The kernel skips such routes only when `ignore_routes_with_linkdown` is 1.'
  - '`sudo ip netns exec hc sysctl -w net.ipv4.conf.eth0.ignore_routes_with_linkdown=1`, or the same for `all`.'
checks:
  - name: hc reaches 203.0.113.9
    run: |
      sudo ip netns exec hc ping -c 1 -w 5 203.0.113.9 > /dev/null 2>&1 && echo "203.0.113.9 answers" || echo "203.0.113.9 does not answer"
    expect: 203.0.113.9 answers
  - name: the route through ca is still there
    run: |
      sudo ip -n hc route show default via 192.168.41.1 | grep -o 'metric 100'
    expect: metric 100
  - name: hc goes back to ca when its cable returns
    run: |
      sudo ip -n ca link set eth0 up
      for i in $(seq 1 20); do sudo ip -n hc route show default via 192.168.41.1 | grep -q linkdown || break; sleep 0.1; done
      sudo ip -n hc route get 203.0.113.9 | grep -o 'via [0-9.]*'
      sudo ip -n ca link set eth0 down
    expect: via 192.168.41.1
solution: |
  sudo ip netns exec hc sysctl -w net.ipv4.conf.eth0.ignore_routes_with_linkdown=1
```

```task
id: gw-onlink
title: A gateway on someone else's network
goal: |
  The server `srv` has one address, `203.0.113.60/32` on `eth0`. Its provider's gateway is `172.31.1.1`, on the same cable. Give `srv` a default route through that gateway, so that it reaches `198.51.100.9`.
setup: |
  for n in srv prov; do sudo ip netns delete $n 2>/dev/null; done
  for n in srv prov; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip -n srv link add eth0 type veth peer name eth0 netns prov
  sudo ip -n srv addr add 203.0.113.60/32 dev eth0; sudo ip -n srv link set eth0 up
  sudo ip -n prov addr add 172.31.1.1/32 dev eth0; sudo ip -n prov link set eth0 up
  sudo ip -n prov route add 203.0.113.60/32 dev eth0
  sudo ip -n prov addr add 198.51.100.9/32 dev lo
hints:
  - '`sudo ip -n srv route add default via 172.31.1.1` says `Nexthop has invalid gateway`: no network of `srv` holds 172.31.1.1.'
  - 'Tell the kernel the gateway is on the link anyway: `onlink`, with the interface named.'
  - '`sudo ip -n srv route add default via 172.31.1.1 dev eth0 onlink`.'
checks:
  - name: srv has a default route through 172.31.1.1
    run: |
      sudo ip -n srv route show default | grep -o 'via 172.31.1.1 dev eth0' || echo "no default route through 172.31.1.1"
    expect: via 172.31.1.1 dev eth0
  - name: srv reaches 198.51.100.9
    run: |
      sudo ip netns exec srv ping -c 1 -w 5 198.51.100.9 > /dev/null 2>&1 && echo "198.51.100.9 answers" || echo "198.51.100.9 does not answer"
    expect: 198.51.100.9 answers
solution: |
  sudo ip -n srv route add default via 172.31.1.1 dev eth0 onlink
```
