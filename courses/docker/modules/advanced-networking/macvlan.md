---
id: macvlan
title: Containers on the LAN with macvlan
summary: "A bridge network hides containers behind their host. macvlan does the opposite: each container gets its own MAC address on the host's network interface and shows up on the LAN as a machine of its own. Put a container on the sandbox LAN, see node2 find it by its own MAC, carry it on a VLAN, and learn the limits that decide where macvlan works."
minutes: 18
objectives:
  - Create a macvlan network on a parent interface with the LAN's subnet, gateway and a reserved range
  - Show that a macvlan container has its own MAC address and is reached with no NAT
  - Put containers on an 802.1Q VLAN with a sub-interface parent
  - Explain why the host cannot reach its own macvlan containers, and the shim that fixes it
sources:
  - title: Macvlan network driver
    url: https://docs.docker.com/engine/network/drivers/macvlan/
  - title: Networking using a macvlan network
    url: https://docs.docker.com/engine/network/tutorials/macvlan/
resources:
  - title: "Introduction to Linux interfaces for virtual networking (Red Hat)"
    url: https://developers.redhat.com/blog/2018/10/22/introduction-to-linux-interfaces-for-virtual-networking
    kind: article
    note: "macvlan's bridge, private, VEPA and passthru modes, and how ipvlan and VLAN interfaces compare, with diagrams."
  - title: "ip-link(8)"
    url: https://man7.org/linux/man-pages/man8/ip-link.8.html
    kind: reference
    note: "Creating macvlan and VLAN interfaces by hand, including the host shim."
---

## Machines of their own

On a bridge network, the outside world sees one machine: the host. Containers hide behind its address, and only published ports come through. Some workloads want the opposite: a legacy application that expects its own address on the LAN, a network probe, a service other machines must reach on every port without publishing each one.

The **macvlan** driver attaches containers directly to a host interface, the **parent**. Each container gets its own MAC address on that interface and an address on the LAN, so switches, routers and other machines see it as one more machine.

```diagram macvlan-lan
node2 and the gateway see lanweb as a machine of its own, one hop away.
```

That comes with conditions:

- **The parent must accept frames for other MAC addresses.** A physical switch port does. Most cloud networks and Wi-Fi access points do not; there macvlan fails silently, and ipvlan (next lesson) is the answer.
- **Addresses come from Docker, not from the LAN's DHCP server.** Reserve a range the DHCP server never hands out and give it to Docker with `--ip-range`, or two machines will end up with the same address.
- **No NAT and no port publishing.** Every port the container opens is on the LAN; `-p` does nothing.

## The sandbox LAN

On a real network you would ask whoever runs it for the subnet, the gateway and a free range. In the sandbox, `sandbox-lan` tells you: the network node1 and node2 share, its gateway, and a range nothing else uses.

```sh
sandbox-lan
```

```console
SUBNET=172.19.0.0/16
GATEWAY=172.19.0.1
RANGE=172.19.254.0/24
```

It prints shell assignments, so `eval "$(sandbox-lan)"` puts them in variables.

## A macvlan network

```sh
eval "$(sandbox-lan)"
docker network create -d macvlan --subnet "$SUBNET" --gateway "$GATEWAY" --ip-range "$RANGE" -o parent=eth0 lan
docker run -d --name lanweb --network lan nginx:alpine
docker inspect -f '{{.NetworkSettings.Networks.lan.IPAddress}} {{.NetworkSettings.Networks.lan.MacAddress}}' lanweb
cat /sys/class/net/eth0/address
```

```console
172.19.254.0 96:c1:35:6e:fe:48
36:6b:12:27:a5:98
```

lanweb has an address from the reserved range and a MAC address that is not node1's. (In a `/16`, `172.19.254.0` is an ordinary address; only the first and last of the whole subnet are special.) From node2 it is simply another machine:

```sh node=2
ip=$(ssh node1 docker inspect -f '{{.NetworkSettings.Networks.lan.IPAddress}}' lanweb)
curl -sI $ip | head -1
ip neigh show $ip
```

```console
HTTP/1.1 200 OK
172.19.254.0 dev eth0 lladdr 96:c1:35:6e:fe:48 REACHABLE
```

node2 asked the LAN who has that address (ARP), and lanweb answered with its own MAC. No rule on node1 was involved: `iptables -t nat -S` has nothing for lanweb.

```quiz
id: macvlan-publish
question: "A container on a macvlan network is started with `-p 8080:80`. What does another machine on the LAN use to reach its web server?"
options:
  - text: "The container's own address, port 80"
    correct: true
  - text: "The host's address, port 8080"
    why: macvlan has no NAT, so Docker writes no DNAT rule for it.
  - text: "Either one"
    why: Only the container's own address exists on the LAN for it.
explain: With macvlan, -p is ignored. Every port the container listens on is reachable on the LAN.
```

```task
id: lan-web
title: A web server on the LAN
goal: "On node1, create a macvlan network **lan** on parent eth0 with the subnet and gateway `sandbox-lan` prints and `--ip-range` set to its free range. Run **lanweb** (nginx:alpine) on it. node2 must reach lanweb at lanweb's own address and MAC."
hints:
  - "`eval \"$(sandbox-lan)\"` sets `$SUBNET`, `$GATEWAY` and `$RANGE`."
  - "`-d macvlan … -o parent=eth0`."
checks:
  - name: lan is a macvlan network on eth0
    run: docker network inspect lan -f '{{.Driver}} {{index .Options "parent"}}'
    expect: macvlan eth0
  - name: lan hands out addresses from the free range
    run: eval "$(sandbox-lan)"; [ "$(docker network inspect lan -f '{{range .IPAM.Config}}{{.IPRange}}{{end}}')" = "$RANGE" ] && echo reserved
    expect: reserved
  - name: node2 reaches lanweb at its own address
    run: ssh node2 curl -s -o /dev/null -w '%{http_code}' --max-time 3 $(docker inspect -f '{{.NetworkSettings.Networks.lan.IPAddress}}' lanweb)
    expect: "200"
    within: 10
  - name: node2 knows lanweb by lanweb's own MAC
    run: ip=$(docker inspect -f '{{.NetworkSettings.Networks.lan.IPAddress}}' lanweb); ssh node2 "curl -s -o /dev/null --max-time 3 $ip; ip neigh show $ip" | grep -q -i "$(docker inspect -f '{{.NetworkSettings.Networks.lan.MacAddress}}' lanweb)" && echo own
    expect: own
solution: |
  eval "$(sandbox-lan)"
  docker network create -d macvlan --subnet "$SUBNET" --gateway "$GATEWAY" --ip-range "$RANGE" -o parent=eth0 lan
  docker run -d --name lanweb --network lan nginx:alpine
```

## The host cannot reach its own containers

On a physical interface, the kernel does not pass traffic between a macvlan parent and its children: node1 cannot open a connection to lanweb, although every other machine can. (The sandbox's virtual switch happens to send such frames back, so here it may work. Do not count on it.)

The usual fix is a macvlan interface for the host itself, in bridge mode like the containers', with an address Docker is told to leave alone (`--aux-address`) and a route to the container range through it:

```console
$ docker network create -d macvlan … --aux-address host=172.19.254.250 -o parent=eth0 lan
$ ip link add lan-shim link eth0 type macvlan mode bridge
$ ip addr add 172.19.254.250/32 dev lan-shim
$ ip link set lan-shim up
$ ip route add 172.19.254.0/24 dev lan-shim
$ ip route get 172.19.254.0
172.19.254.0 dev lan-shim src 172.19.254.250
```

The host now talks to its containers as one more machine on the LAN.

## VLANs

A parent can be a VLAN sub-interface: `eth0.30` is eth0 carrying 802.1Q VLAN 30. Name it as the parent and Docker creates it, and removes it with the network:

```sh
docker network create -d macvlan --subnet 10.30.0.0/24 --gateway 10.30.0.1 -o parent=eth0.30 vlan30
docker run -d --name tagged --network vlan30 alpine sleep 1d
ip -d link show eth0.30 | grep -o '802.1Q id 30'
```

```console
802.1Q id 30
```

Frames leave tagged with VLAN 30, and only machines on that VLAN receive them. The switch port has to be a trunk that carries it. The sandbox's virtual switch carries tags, so node2 can join the VLAN by hand.

Other modes exist through `-o macvlan_mode=`: `bridge` (the default: containers on the same parent reach each other directly), `private` (they cannot), `vepa` (everything goes out to the switch and back) and `passthru` (one container takes the parent over).

```task
id: vlan30
title: One VLAN, two machines
goal: "On node1, create macvlan network **vlan30** on VLAN 30 of eth0 with subnet `10.30.0.0/24` and gateway `10.30.0.1`, and run **tagged** (alpine, `sleep 1d`) on it. Then put node2 on VLAN 30 by hand with the address `10.30.0.99/24`, so node2 can ping tagged."
hints:
  - "The parent `eth0.30` makes Docker create the VLAN interface."
  - "On node2: `ip link add link eth0 name eth0.30 type vlan id 30`, then an address, then up."
checks:
  - name: node1 has eth0.30 on VLAN 30
    run: ip -d link show eth0.30 | grep -o '802.1Q id 30'
    expect: 802.1Q id 30
  - name: tagged runs on vlan30
    run: docker inspect -f '{{.State.Running}} {{.NetworkSettings.Networks.vlan30.IPAddress}}' tagged
    match: 'true 10\.30\.0\.[0-9]+'
  - name: node2 has 10.30.0.99 on VLAN 30
    node: 2
    run: ip -d -o link show eth0.30 | grep -o 'id 30' && ip -4 -o addr show eth0.30 | awk '{print $4}'
    expect: |-
      id 30
      10.30.0.99/24
  - name: node2 pings tagged
    node: 2
    run: ping -c 1 -W 2 $(ssh node1 docker inspect -f '{{.NetworkSettings.Networks.vlan30.IPAddress}}' tagged) >/dev/null && echo reached
    expect: reached
    within: 10
solution: |
  docker network create -d macvlan --subnet 10.30.0.0/24 --gateway 10.30.0.1 -o parent=eth0.30 vlan30
  docker run -d --name tagged --network vlan30 alpine sleep 1d
  ssh node2 ip link add link eth0 name eth0.30 type vlan id 30
  ssh node2 ip addr add 10.30.0.99/24 dev eth0.30
  ssh node2 ip link set eth0.30 up
```

```mistakes Common mistakes
- **macvlan in the cloud or on Wi-Fi.** The network drops frames from MAC addresses it does not know, and nothing reports why. Use ipvlan there.
- **No `--ip-range`, or one the DHCP server also uses.** Docker and DHCP hand out the same address to two machines.
- **Two hosts with the same range.** Each Engine allocates on its own; give every host a range of its own.
- **Testing from the host itself.** On real hardware the parent cannot reach its children; test from another machine, or add a shim.
- **Mixing drivers on one parent.** An interface with macvlan children cannot also be an ipvlan parent: Docker fails with "device or resource busy".
```
