---
id: ipvlan
title: ipvlan in L2 and L3 modes
summary: "ipvlan gives containers addresses on the host's network like macvlan does, but they all share the host's MAC address, which is what clouds and strict switches require. In L2 mode containers sit on the LAN; in L3 mode the host routes a subnet of their own. Build both across two nodes and learn when to choose which driver."
minutes: 16
objectives:
  - Create an ipvlan L2 network and show its containers share the parent's MAC address
  - Create an ipvlan L3 network with a subnet of its own and reach it from another machine through a route
  - Choose between macvlan, ipvlan L2 and ipvlan L3 for a given network
sources:
  - title: IPvlan network driver
    url: https://docs.docker.com/engine/network/drivers/ipvlan/
  - title: "IPVLAN driver HOWTO (Linux kernel)"
    url: https://docs.kernel.org/networking/ipvlan.html
resources:
  - title: "Macvlan vs Ipvlan (hicu.be)"
    url: https://hicu.be/macvlan-vs-ipvlan
    kind: article
    note: "A short comparison of the two drivers and when each one fits."
  - title: "ip-link(8): ipvlan"
    url: https://man7.org/linux/man-pages/man8/ip-link.8.html
    kind: reference
    note: "Creating ipvlan interfaces by hand, with the l2, l3 and l3s modes."
---

## One MAC address, many IP addresses

macvlan needs the network to accept one MAC address per container. Many do not: cloud networks only deliver frames for the MAC addresses they assigned, Wi-Fi access points accept one per client, and switches with port security limit how many one port may use.

**ipvlan** keeps the parent's single MAC address for every container and tells them apart by IP address instead. The kernel receives a frame for the host's MAC, looks at the destination IP, and hands it to the right container. It comes in two main modes.

```diagram ipvlan-modes
L2: addresses on the LAN, one MAC. L3: a subnet of its own, routed through the host.
```

## L2 mode

L2, the default, puts containers on the parent's LAN, like macvlan. Docker allows one macvlan or ipvlan network per parent, so remove lan from the last lesson first:

```sh
docker rm -f lanweb 2>/dev/null; docker network rm lan 2>/dev/null
eval "$(sandbox-lan)"
docker network create -d ipvlan --subnet "$SUBNET" --gateway "$GATEWAY" --ip-range "$RANGE" -o parent=eth0 ipl2
docker run -d --name l2web --network ipl2 nginx:alpine
docker exec l2web cat /sys/class/net/eth0/address
cat /sys/class/net/eth0/address
```

```console
36:6b:12:27:a5:98
36:6b:12:27:a5:98
```

The container's interface has node1's MAC address. node2 reaches it at its own IP address, and its neighbour table ties that address to node1's MAC:

```sh node=2
ip=$(ssh node1 docker inspect -f '{{.NetworkSettings.Networks.ipl2.IPAddress}}' l2web)
curl -sI $ip | head -1
ip neigh show $ip
```

```console
HTTP/1.1 200 OK
172.19.254.0 dev eth0 lladdr 36:6b:12:27:a5:98 REACHABLE
```

Because every container shares one MAC, anything that identifies machines by MAC address sees one machine: a DHCP server hands out one lease, and IPv6 addresses derived from the MAC collide. Docker assigns addresses itself, so containers do not notice. As with macvlan, the host cannot reach its own ipvlan containers directly.

```task
id: l2-shared-mac
title: One MAC for all
goal: "On node1, create an ipvlan network **ipl2** in L2 mode on parent eth0, with the subnet, gateway and free range `sandbox-lan` prints. Run **l2web** (nginx:alpine) on it. node2 must reach l2web, and know it by node1's MAC address."
hints:
  - "`-d ipvlan -o parent=eth0`; L2 is the default mode."
  - "`eval \"$(sandbox-lan)\"` sets `$SUBNET`, `$GATEWAY` and `$RANGE`."
setup: |
  for n in $(docker network ls -q -f driver=macvlan) $(docker network ls -q -f driver=ipvlan); do
    docker ps -aq -f network=$n | xargs -r docker rm -f >/dev/null
    docker network rm $n >/dev/null
  done
  true
checks:
  - name: ipl2 is an ipvlan network on eth0 in L2 mode
    run: docker network inspect ipl2 -f '{{.Driver}} {{index .Options "parent"}} {{or (index .Options "ipvlan_mode") "l2"}}'
    expect: ipvlan eth0 l2
  - name: node2 reaches l2web
    run: ssh node2 curl -s -o /dev/null -w '%{http_code}' --max-time 3 $(docker inspect -f '{{.NetworkSettings.Networks.ipl2.IPAddress}}' l2web)
    expect: "200"
    within: 10
  - name: node2 knows l2web by node1's MAC
    run: ip=$(docker inspect -f '{{.NetworkSettings.Networks.ipl2.IPAddress}}' l2web); ssh node2 "curl -s -o /dev/null --max-time 3 $ip; ip neigh show $ip" | grep -q -i "$(cat /sys/class/net/eth0/address)" && echo shared
    expect: shared
solution: |
  eval "$(sandbox-lan)"
  docker network create -d ipvlan --subnet "$SUBNET" --gateway "$GATEWAY" --ip-range "$RANGE" -o parent=eth0 ipl2
  docker run -d --name l2web --network ipl2 nginx:alpine
```

## L3 mode

In L3 mode the containers are not on the LAN at all. They get a subnet of their own, and the host acts as their router: no broadcast, no ARP for container addresses, and so no limit from the LAN's size or its switches.

```sh
docker rm -f l2web; docker network rm ipl2
docker network create -d ipvlan -o parent=eth0 -o ipvlan_mode=l3 --subnet 10.60.0.0/24 ipl3
docker run -d --name l3web --network ipl3 --ip 10.60.0.10 nginx:alpine
docker exec l3web ip route
```

```console
default dev eth0 scope link
10.60.0.0/24 dev eth0 scope link  src 10.60.0.10
```

The default route has no gateway: everything goes to the parent, which routes it. Replies to l3web come back the same way, but other machines must know that `10.60.0.0/24` lives behind node1, which on a real network means a route on the router. Here, on node2:

```sh node=2
ip route add 10.60.0.0/24 via $(getent hosts node1 | cut -d' ' -f1)
curl -sI 10.60.0.10 | head -1
```

```console
HTTP/1.1 200 OK
```

An L3 network can hold several subnets (repeat `--subnet`), and containers in different ones reach each other through the same routing. A third mode, `l3s`, behaves like L3 but passes traffic through the host's netfilter hooks, so iptables rules and connection tracking apply to it.

```quiz
id: choose-driver
question: "Containers on cloud VMs must be reachable from other VMs at addresses of their own, and the cloud network only delivers frames for each VM's own MAC address. Which driver fits?"
options:
  - text: "ipvlan, since every container uses the VM's MAC address"
    correct: true
  - text: "macvlan"
    why: The cloud network would drop frames for the containers' extra MAC addresses.
  - text: "A bridge network with published ports"
    why: That reaches containers at the VM's address, not at their own.
explain: In a cloud, ipvlan L3 with a route to the container subnet in the VPC's route table is the usual shape.
```

| | macvlan | ipvlan L2 | ipvlan L3 |
| --- | --- | --- | --- |
| MAC address per container | own | the parent's | the parent's |
| Container addresses | on the LAN | on the LAN | a routed subnet |
| Works in clouds and on Wi-Fi | rarely | usually | yes |
| Other machines need | nothing | nothing | a route to the subnet |
| Broadcast and multicast | yes | yes | no |

```task
id: l3-routed
title: A routed container subnet
goal: "On node1, create an ipvlan network **ipl3** in L3 mode on parent eth0 with the subnet `10.60.0.0/24`. Run **l3web** (nginx:alpine) on it at `10.60.0.10`. Add a route on node2 so that `curl 10.60.0.10` there reaches l3web."
hints:
  - "`-o ipvlan_mode=l3`. L3 networks need no gateway."
  - "node2 needs `ip route add 10.60.0.0/24 via <node1's address>`."
setup: |
  for n in $(docker network ls -q -f driver=macvlan) $(docker network ls -q -f driver=ipvlan); do
    docker ps -aq -f network=$n | xargs -r docker rm -f >/dev/null
    docker network rm $n >/dev/null
  done
  ssh node2 ip route del 10.60.0.0/24 2>/dev/null
  true
checks:
  - name: ipl3 is an ipvlan network in L3 mode
    run: docker network inspect ipl3 -f '{{.Driver}} {{index .Options "ipvlan_mode"}}'
    expect: ipvlan l3
  - name: l3web has 10.60.0.10
    run: docker inspect -f '{{.NetworkSettings.Networks.ipl3.IPAddress}}' l3web
    expect: 10.60.0.10
  - name: node2 routes 10.60.0.0/24 through node1
    node: 2
    run: ip route get 10.60.0.10 | grep -o "via $(getent hosts node1 | cut -d' ' -f1)"
    match: 'via [0-9.]+'
  - name: node2 reaches l3web
    node: 2
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 10.60.0.10
    expect: "200"
    within: 10
solution: |
  docker network create -d ipvlan -o parent=eth0 -o ipvlan_mode=l3 --subnet 10.60.0.0/24 ipl3
  docker run -d --name l3web --network ipl3 --ip 10.60.0.10 nginx:alpine
  ssh node2 ip route add 10.60.0.0/24 via $(getent hosts node1 | cut -d' ' -f1)
```

```mistakes Common mistakes
- **A second network on the same parent.** Docker allows one macvlan or ipvlan network per parent interface. Use VLAN sub-interfaces (`eth0.30`) for more.
- **Expecting L3 containers to be on the LAN.** Nothing on the LAN knows their subnet until a router, or each machine, has a route to it.
- **Giving an L3 network a gateway.** There is none to give: the parent routes, and the container's default route points at its interface.
- **Using ipvlan where a DHCP server must tell containers apart.** Every container presents the same MAC address.
```
