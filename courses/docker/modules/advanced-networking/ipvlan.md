---
id: ipvlan
title: ipvlan in L2, L3 and L3S modes
summary: "ipvlan gives containers addresses on the node's network like macvlan does, but every container uses the parent's MAC address, which is what clouds, Wi-Fi and strict switch ports need. Build an L2 network and trace one MAC across two nodes, find out when the node can reach its own containers and give it a shim in the right mode, then work through every default and error: the gateway the docs promise and Docker doesn't set, the dummy parent, what `--internal` really changes, one network per parent, VLAN sub-interfaces and a parent that disappears under a running container. Then route a subnet of its own in L3 mode, put the node's firewall back in the path with L3S, isolate containers with the private and vepa flags, and run IPv6 with Docker's addresses and with a router's."
minutes: 55
objectives:
  - Create an ipvlan L2 network, read its inspect output and the container's link, and show that every container uses the parent's MAC address
  - Predict when the node can reach its own ipvlan containers, and give it a path with a shim link in the same mode as the containers
  - Predict ipvlan's defaults and errors, including the missing gateway, the dummy parent, `--internal`, one network per parent, VLAN sub-interfaces and a parent that disappears
  - Route a container subnet in L3 mode, and choose L3S when the node's firewall and connection tracking must see container traffic
  - Isolate containers with the private and vepa flags, give them IPv6 addresses from Docker or from a router, and declare an ipvlan network in Compose
sources:
  - title: IPvlan network driver
    url: https://docs.docker.com/engine/network/drivers/ipvlan/
  - title: "IPVLAN driver HOWTO (Linux kernel)"
    url: https://docs.kernel.org/networking/ipvlan.html
  - title: "docker network connect: set sysctls for a container's interface"
    url: https://docs.docker.com/reference/cli/docker/network/connect/#sysctl
resources:
  - title: "Macvlan vs Ipvlan (hicu.be)"
    url: https://hicu.be/macvlan-vs-ipvlan
    kind: article
    note: "A short comparison of the two drivers and when each one fits."
  - title: "ip-link(8)"
    url: https://man7.org/linux/man-pages/man8/ip-link.8.html
    kind: reference
    note: "Creating ipvlan and VLAN links by hand: the l2, l3 and l3s modes, the bridge, private and vepa flags, and reorder_hdr."
  - title: "Moby docker-v29.8.1: the ipvlan driver"
    url: https://github.com/moby/moby/tree/docker-v29.8.1/daemon/libnetwork/drivers/ipvlan
    kind: reference
    note: "parseNetworkOptions, createNetwork, GetSkipGwAlloc, Join and the VLAN and dummy helpers quoted in this lesson."
  - title: "Linux v6.12: drivers/net/ipvlan"
    url: https://github.com/torvalds/linux/tree/v6.12/drivers/net/ipvlan
    kind: reference
    note: "ipvlan_link_new (the default L3 mode, dev_id, per-port flags), ipvlan_set_port_mode and ipvlan_xmit_mode_l2."
  - title: "radvd.conf(5)"
    url: https://man7.org/linux/man-pages/man5/radvd.conf.5.html
    kind: reference
    note: "The router advertisement daemon used for the SLAAC example, and its default prefix lifetimes."
---

Every example below ran on the sandbox's two nodes: Docker 29.8.1 on Ubuntu 26.04, kernel 6.12.76-linuxkit. Commands run on node1 unless they start with `ssh node2`. Both nodes sit on the sandbox LAN `172.19.0.0/16`: node1 is `172.19.0.3`, node2 is `172.19.0.4`, and `172.19.0.1` is the LAN's gateway. Addresses and MAC addresses in your sandbox will differ.

## One MAC address, many IP addresses

macvlan (previous lesson) gives each container a MAC address of its own. Many networks refuse that: cloud networks deliver frames only for the MAC addresses they assigned, a Wi-Fi access point accepts one per client, and a switch port with port security allows a fixed number.

**ipvlan** keeps one MAC address, the parent's, for every container and tells them apart by IP address (from the docs: kernel):

> This is conceptually very similar to the macvlan driver with one major exception of using L3 for mux-ing /demux-ing among slaves. This property makes the master device share the L2 with its slave devices.

The kernel's words: the **master** is the parent interface (`eth0` here), a **slave** is an ipvlan link on it (a container's `eth0`), and the kernel calls the set of slaves on one master a **port**. The HOWTO lists when to choose ipvlan (from the docs: kernel):

> (a) The Linux host that is connected to the external switch / router has policy configured that allows only one mac per port.
> (b) No of virtual devices created on a master exceed the mac capacity and puts the NIC in promiscuous mode and degraded performance is a concern.
> (c) If the slave device is to be put into the hostile / untrusted network namespace where L2 on the slave could be changed / misused.

It has three modes. **L2** puts containers on the parent's LAN. **L3** gives them a subnet of their own that the node routes. **L3S** is L3 with the node's firewall and connection tracking in the path.

```diagram ipvlan-modes
L2: addresses on the LAN, one MAC. L3: a subnet of its own, routed through the node.
```

The driver takes three options with `-o` (from the docs):

| Option | Default | Values |
| --- | --- | --- |
| `parent` | none | An interface on the node. A `name.vlan_id` name that doesn't exist, such as `eth0.30`, is created as a VLAN sub-interface. With no parent, Docker makes a dummy link and the network is cut off from everything else. |
| `ipvlan_mode` | `l2` | `l2`, `l3` or `l3s`, in lower case. |
| `ipvlan_flag` | `bridge` | `bridge`, `private` or `vepa`. |

The driver is built in, and the docs ask for kernel 4.2 or later:

```console runnable
$ uname -r
6.12.76-linuxkit
$ docker info --format '{{.Plugins.Network}}'
[bridge host ipvlan macvlan null overlay]
```

The daemon checks the version itself when you create a network (from the source, `ipvlan_network.go`):

```go
	kv, err := kernel.GetKernelVersion()
	if err != nil {
		return fmt.Errorf("failed to check kernel version for ipvlan driver support: %v", err)
	}
	// ensure Kernel version is >= v4.2 for ipvlan support
	if kv.Kernel < ipvlanKernelVer || (kv.Kernel == ipvlanKernelVer && kv.Major < ipvlanMajorVer) {
		return fmt.Errorf("kernel version failed to meet the minimum ipvlan kernel requirement of %d.%d, found %d.%d.%d",
			ipvlanKernelVer, ipvlanMajorVer, kv.Kernel, kv.Major, kv.Minor)
	}
```

## An L2 network

Start with the two nodes: node1's address and MAC address, then node2's MAC address.

```console runnable
$ ip -4 addr show eth0
11: eth0@if130: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default  link-netnsid 0
    inet 172.19.0.3/16 brd 172.19.255.255 scope global eth0
       valid_lft forever preferred_lft forever
$ cat /sys/class/net/eth0/address
ee:d2:5f:b0:82:9e
$ ssh node2 cat /sys/class/net/eth0/address
e2:33:9d:98:b3:89
$ sandbox-lan
SUBNET=172.19.0.0/16
GATEWAY=172.19.0.1
RANGE=172.19.254.0/24
```

- `eth0@if130`: node1 is itself a container, so its `eth0` is one end of a veth pair whose other end, number 130, is on the Docker that runs the sandbox.
- `sandbox-lan` is the sandbox's helper. It prints the LAN's subnet and gateway, and `RANGE`, the last /24 but one, which the sandbox keeps free so that Docker's addresses can't collide with the LAN's own.

An L2 network uses the LAN's own subnet and gateway, with `--ip-range` limiting which addresses Docker hands out:

```console runnable
$ eval "$(sandbox-lan)"; docker network create -d ipvlan --subnet "$SUBNET" --gateway "$GATEWAY" --ip-range "$RANGE" -o parent=eth0 ipl2
d2771b43777d5e9347995d3f17e02c1a1a94d362694d53d2e2a11210a82aff10
$ docker network inspect ipl2
[
    {
        "Name": "ipl2",
        "Id": "d2771b43777d5e9347995d3f17e02c1a1a94d362694d53d2e2a11210a82aff10",
        "Created": "2026-09-30T20:27:34.36020934Z",
        "Scope": "local",
        "Driver": "ipvlan",
        "EnableIPv4": true,
        "EnableIPv6": false,
        "IPAM": {
            "Driver": "default",
            "Options": {},
            "Config": [
                {
                    "Subnet": "172.19.0.0/16",
                    "IPRange": "172.19.254.0/24",
                    "Gateway": "172.19.0.1"
                }
            ]
        },
        "Internal": false,
        "Attachable": false,
        "Ingress": false,
        "ConfigFrom": {
            "Network": ""
        },
        "ConfigOnly": false,
        "Options": {
            "parent": "eth0"
        },
        "Labels": {},
        "Containers": {},
        "Status": {
            "IPAM": {
                "Subnets": {
                    "172.19.0.0/16": {
                        "IPsInUse": 3,
                        "DynamicIPsAvailable": 256
                    }
                }
            }
        }
    }
]
```

| Field | Value | Meaning |
| --- | --- | --- |
| `Driver` | `ipvlan` | |
| `Scope` | `local` | The network exists on this node only. node2 knows nothing about it; it reaches the containers as machines on the LAN. |
| `IPAM.Config` | subnet, range, gateway | Exactly what you gave. `Gateway` is there because you named one: ipvlan never picks a gateway itself (see *Defaults, limits and errors*). |
| `Options` | `parent: eth0` | Only the options you passed. `ipvlan_mode` and `ipvlan_flag` aren't listed when you leave them at `l2` and `bridge`. |
| `Status.IPAM` | 3 in use, 256 available | In use: the subnet's own address `172.19.0.0`, its broadcast address `172.19.255.255` and the gateway you named. Available: the 256 addresses of the range. |

Run a container and look at its interface:

```console runnable
$ docker run -d --name l2web --network ipl2 nginx:alpine
d1f59bde45c145edaa7d962168717a16477db0eb8f101b6fda579e8272dba4f1
$ docker exec l2web ip addr show eth0
154: eth0@if11: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UNKNOWN
    link/ether ee:d2:5f:b0:82:9e brd ff:ff:ff:ff:ff:ff
    inet 172.19.254.0/16 brd 172.19.255.255 scope global eth0
       valid_lft forever preferred_lft forever
$ docker exec l2web ip route
default via 172.19.0.1 dev eth0
172.19.0.0/16 dev eth0 scope link  src 172.19.254.0
$ docker exec l2web cat /sys/class/net/eth0/address
ee:d2:5f:b0:82:9e
```

- `link/ether ee:d2:5f:b0:82:9e` is node1's MAC address. The container has none of its own.
- `eth0@if11`: the link's parent is interface number 11, node1's `eth0` (`11: eth0@if130` above).
- `172.19.254.0/16`: the first address of the range. It ends in `.0`, which is fine: in a /16, only `172.19.0.0` is the subnet's own address.
- `default via 172.19.0.1`: the gateway you named, which is the LAN's real router.
- `state UNKNOWN` is what ipvlan links report here. Traffic flows, as the rest of this section shows.
- `M-DOWN` is noise from BusyBox's `ip`: it looks up interface 11 in the container's own namespace, where it doesn't exist.

On node1 itself, the parent looks the same as before, and no ipvlan link is left behind (`nsenter` enters the container's namespace, which is root's, so it runs with `sudo`):

```console runnable
$ ip -o link show eth0
11: eth0@if130: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default \    link/ether ee:d2:5f:b0:82:9e brd ff:ff:ff:ff:ff:ff link-netnsid 0
$ sudo nsenter -t $(docker inspect -f '{{.State.Pid}}' l2web) -n ip -d link show eth0
154: eth0@if11: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UNKNOWN mode DEFAULT group default
    link/ether ee:d2:5f:b0:82:9e brd ff:ff:ff:ff:ff:ff link-netnsid 0 promiscuity 0 allmulti 0 minmtu 68 maxmtu 65535
    ipvlan  mode l2 bridge addrgenmode eui64 numtxqueues 1 numrxqueues 1 gso_max_size 65536 gso_max_segs 65535 tso_max_size 524280 tso_max_segs 65535 gro_max_size 65536 gso_ipv4_max_size 65536 gro_ipv4_max_size 65536
$ ip -d link show type ipvlan
```

- `ip -o` prints each interface on one line and marks where the line breaks were with `\`.
- `nsenter -t PID -n` runs node1's own `ip` (iproute2, with `-d` for details) inside the container's network namespace. It shows `link-netnsid 0` instead of `M-DOWN`: interface 11 is in another namespace.
- `ipvlan  mode l2 bridge`: the kernel's view of the link, in mode `l2` with the `bridge` flag, the two defaults.
- `addrgenmode eui64`: IPv6 link-local addresses are built from the MAC address. That matters in the IPv6 section.
- The link was made on node1 under a temporary `veth…` name, moved into the container and renamed `eth0`, so `ip -d link show type ipvlan` on node1 prints nothing (from the source, `ipvlan_joinleave.go`):

```go
	// generate a name for the iface that will be renamed to eth0 in the sbox
	containerIfName, err := netutils.GenerateIfaceName(ns.NlHandle(), vethPrefix, vethLen)
	if err != nil {
		return fmt.Errorf("error generating an interface name: %w", err)
	}
	// create the netlink ipvlan interface
	vethName, err := createIPVlan(containerIfName, n.config.Parent, n.config.IpvlanMode, n.config.IpvlanFlag)
	if err != nil {
		return err
	}
```

The container's endpoint on the network:

```console runnable
$ docker inspect -f '{{json .NetworkSettings.Networks.ipl2}}' l2web | python3 -m json.tool
{
    "IPAMConfig": null,
    "Links": null,
    "Aliases": null,
    "DriverOpts": null,
    "GwPriority": 0,
    "NetworkID": "d2771b43777d5e9347995d3f17e02c1a1a94d362694d53d2e2a11210a82aff10",
    "EndpointID": "9061e7b48120ce2166a1ba4874e8c49375a8caf9cc009aa0d9e66463049091b1",
    "Gateway": "172.19.0.1",
    "IPAddress": "172.19.254.0",
    "MacAddress": "",
    "IPPrefixLen": 16,
    "IPv6Gateway": "",
    "GlobalIPv6Address": "",
    "GlobalIPv6PrefixLen": 0,
    "DNSNames": [
        "l2web",
        "d1f59bde45c1"
    ]
}
```

| Field | Meaning |
| --- | --- |
| `IPAMConfig: null` | You didn't ask for an address with `--ip`. |
| `Gateway`, `IPAddress`, `IPPrefixLen` | `172.19.0.1`, `172.19.254.0`, `/16`. |
| `MacAddress: ""` | The ipvlan driver never reports a MAC address for its endpoints, since they have none of their own. |
| `DNSNames` | The names Docker's DNS server answers for this container on this network: its name and its short ID. |

### From node2

node2 reaches the container at its own address, and its neighbour table ties both that address and node1's to the same MAC address:

```console runnable
$ ssh node2 curl -sI 172.19.254.0
HTTP/1.1 200 OK
Server: nginx/1.31.6
Date: Wed, 30 Sep 2026 20:27:34 GMT
Content-Type: text/html
Content-Length: 896
Last-Modified: Tue, 15 Sep 2026 14:18:52 GMT
Connection: keep-alive
ETag: "6aa953cc-380"
Accept-Ranges: bytes
$ ssh node2 ip neigh show dev eth0
172.19.254.0 lladdr ee:d2:5f:b0:82:9e REACHABLE
172.19.0.3 lladdr ee:d2:5f:b0:82:9e REACHABLE
```

node1 and the LAN reach it too, and it reaches them:

```console runnable
$ curl -s -m 3 -o /dev/null -w '%{http_code}\n' 172.19.254.0; echo exit $?
200
exit 0
$ docker exec l2web ping -c 2 -W 1 172.19.0.3
PING 172.19.0.3 (172.19.0.3): 56 data bytes
64 bytes from 172.19.0.3: seq=0 ttl=64 time=0.155 ms
64 bytes from 172.19.0.3: seq=1 ttl=64 time=0.180 ms

--- 172.19.0.3 ping statistics ---
2 packets transmitted, 2 packets received, 0% packet loss
round-trip min/avg/max = 0.155/0.167/0.180 ms
$ docker exec l2web ping -c 2 -W 1 172.19.0.4
PING 172.19.0.4 (172.19.0.4): 56 data bytes
64 bytes from 172.19.0.4: seq=0 ttl=64 time=0.106 ms
64 bytes from 172.19.0.4: seq=1 ttl=64 time=0.148 ms

--- 172.19.0.4 ping statistics ---
2 packets transmitted, 2 packets received, 0% packet loss
round-trip min/avg/max = 0.106/0.127/0.148 ms
$ docker exec l2web ping -c 2 -W 1 172.19.0.1
PING 172.19.0.1 (172.19.0.1): 56 data bytes
64 bytes from 172.19.0.1: seq=0 ttl=64 time=0.218 ms
64 bytes from 172.19.0.1: seq=1 ttl=64 time=0.173 ms

--- 172.19.0.1 ping statistics ---
2 packets transmitted, 2 packets received, 0% packet loss
round-trip min/avg/max = 0.173/0.195/0.218 ms
$ docker exec l2web ip neigh
172.19.0.4 dev eth0 lladdr e2:33:9d:98:b3:89 ref 1 used 0/0/0 probes 0 DELAY
172.19.0.1 dev eth0 lladdr e2:27:77:0f:0d:f7 ref 1 used 0/0/0 probes 4 REACHABLE
172.19.0.3 dev eth0 lladdr ee:d2:5f:b0:82:9e ref 1 used 0/0/0 probes 0 DELAY
```

The container's own neighbour table lists node2 (`e2:33:9d:98:b3:89`), the gateway (`e2:27:77:0f:0d:f7`) and node1 at `ee:d2:5f:b0:82:9e`, its own MAC address. The node reaching its own container is not a given; the next section explains why it works here.

A second container gets the same MAC address, and containers find each other by name through Docker's DNS server, as on any user-defined network:

```console runnable
$ docker run -d --name l2b --network ipl2 alpine:3.22 sleep 1d
f9761c2a1c02d3a720c27bce793aa58e6cf664a752ec0f9cc96ed1492009f4ef
$ docker exec l2b cat /sys/class/net/eth0/address
ee:d2:5f:b0:82:9e
$ docker exec l2b ping -c 2 l2web
PING l2web (172.19.254.0): 56 data bytes
64 bytes from 172.19.254.0: seq=0 ttl=64 time=0.152 ms
64 bytes from 172.19.254.0: seq=1 ttl=64 time=0.231 ms

--- l2web ping statistics ---
2 packets transmitted, 2 packets received, 0% packet loss
round-trip min/avg/max = 0.152/0.191/0.231 ms
$ docker exec l2b grep -E '^(nameserver|search|options)' /etc/resolv.conf
nameserver 127.0.0.11
options ndots:0
```

On the wire the two containers are one machine. node2 captured with tcpdump while each container pinged it once:

```bash
# on node2, in the background: print link-level headers (-e), no name lookups (-n), stop after 4 packets
sudo tcpdump -eni eth0 -c 4 icmp > ~/ivtd.txt 2>&1 &
# on node1
docker exec l2web ping -c 1 -W 1 172.19.0.4 >/dev/null
docker exec l2b ping -c 1 -W 1 172.19.0.4 >/dev/null
```

```console runnable
$ ssh node2 cat ~/ivtd.txt
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on eth0, link-type EN10MB (Ethernet), snapshot length 262144 bytes
20:27:40.430127 ee:d2:5f:b0:82:9e > e2:33:9d:98:b3:89, ethertype IPv4 (0x0800), length 98: 172.19.254.0 > 172.19.0.4: ICMP echo request, id 76, seq 0, length 64
20:27:40.430170 e2:33:9d:98:b3:89 > ee:d2:5f:b0:82:9e, ethertype IPv4 (0x0800), length 98: 172.19.0.4 > 172.19.254.0: ICMP echo reply, id 76, seq 0, length 64
20:27:40.465147 ee:d2:5f:b0:82:9e > e2:33:9d:98:b3:89, ethertype IPv4 (0x0800), length 98: 172.19.254.1 > 172.19.0.4: ICMP echo request, id 25, seq 0, length 64
20:27:40.465178 e2:33:9d:98:b3:89 > ee:d2:5f:b0:82:9e, ethertype IPv4 (0x0800), length 98: 172.19.0.4 > 172.19.254.1: ICMP echo reply, id 25, seq 0, length 64
4 packets captured
4 packets received by filter
0 packets dropped by kernel
```

Two source addresses, `172.19.254.0` and `172.19.254.1`, one source MAC, `ee:d2:5f:b0:82:9e`. Anything that tells machines apart by MAC address sees one machine: a DHCP server would hand out one lease for all of them. Docker assigns the addresses itself, so containers don't notice.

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
    run: ip=$(docker inspect -f '{{.NetworkSettings.Networks.ipl2.IPAddress}}' l2web) && [ -n "$ip" ] && ssh node2 "curl -s -o /dev/null --max-time 3 $ip; ip neigh show $ip" | grep -q -i "$(cat /sys/class/net/eth0/address)" && echo shared
    expect: shared
solution: |
  eval "$(sandbox-lan)"
  docker network create -d ipvlan --subnet "$SUBNET" --gateway "$GATEWAY" --ip-range "$RANGE" -o parent=eth0 ipl2
  docker run -d --name l2web --network ipl2 nginx:alpine
```

## What the node can reach

The docs warn, twice, next to their L2 examples (from the docs):

> NOTE: the containers can NOT ping the underlying host interfaces as they are intentionally filtered by Linux for additional isolation.

Yet above, node1 and l2web reached each other. The reason is the sandbox's LAN. node1 pinged l2web once while capturing on its own `eth0`:

```bash runnable
# on node1: forget cached MAC addresses, then capture in the background
ip neigh flush dev eth0
sudo tcpdump -eni eth0 -c 8 'icmp or arp' > ~/t2.txt 2>&1 &
```

```console runnable
$ ping -c 1 -W 1 172.19.254.0
PING 172.19.254.0 (172.19.254.0) 56(84) bytes of data.
64 bytes from 172.19.254.0: icmp_seq=1 ttl=64 time=0.278 ms

--- 172.19.254.0 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.278/0.278/0.278/0.000 ms
$ cat ~/t2.txt
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on eth0, link-type EN10MB (Ethernet), snapshot length 262144 bytes
20:27:47.205743 ee:d2:5f:b0:82:9e > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 172.19.254.0 tell 172.19.0.3, length 28
20:27:47.205788 ee:d2:5f:b0:82:9e > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 172.19.254.0 tell 172.19.0.3, length 28
20:27:47.205824 ee:d2:5f:b0:82:9e > ee:d2:5f:b0:82:9e, ethertype ARP (0x0806), length 42: Reply 172.19.254.0 is-at ee:d2:5f:b0:82:9e, length 28
20:27:47.205826 ee:d2:5f:b0:82:9e > ee:d2:5f:b0:82:9e, ethertype IPv4 (0x0800), length 98: 172.19.0.3 > 172.19.254.0: ICMP echo request, id 18161, seq 0, length 64
20:27:47.205858 ee:d2:5f:b0:82:9e > ee:d2:5f:b0:82:9e, ethertype IPv4 (0x0800), length 98: 172.19.0.3 > 172.19.254.0: ICMP echo request, id 18161, seq 0, length 64
20:27:47.205886 ee:d2:5f:b0:82:9e > ee:d2:5f:b0:82:9e, ethertype IPv4 (0x0800), length 98: 172.19.254.0 > 172.19.0.3: ICMP echo reply, id 18161, seq 0, length 64

6 packets captured
6 packets received by filter
0 packets dropped by kernel
```

Every frame node1 sent appears twice: once going out, and once coming back in from the LAN, which returns frames to the port they came from. The ARP request comes back, the ipvlan port on `eth0` sees it and l2web answers; the echo request comes back addressed to l2web's IP and is delivered to it. The reply appears once, with the same source and destination MAC: it never left node1. A normal switch, or a Linux bridge, never sends a frame back out of the port it came in on, and then neither direction works.

### A LAN that behaves like a switch

To see that, build a small LAN inside node1: a Linux bridge `hlan` as the switch, a veth pair whose `lanA` end plays node1's network card and whose `lanA-p` end is plugged into the switch, and a second machine, the network namespace `other`, at `10.99.0.2` on `lanB`:

```console runnable
$ sudo ip link add hlan type bridge
$ sudo ip link set hlan up
$ sudo ip link add lanA type veth peer name lanA-p
$ sudo ip link set lanA-p master hlan up
$ sudo ip link set lanA up
$ sudo ip addr add 10.99.0.1/24 dev lanA
$ sudo ip netns add other
$ sudo ip link add lanB type veth peer name lanB-p
$ sudo ip link set lanB-p master hlan up
$ sudo ip link set lanB netns other
$ sudo ip -n other addr add 10.99.0.2/24 dev lanB
$ sudo ip -n other link set lanB up
$ bridge link show
158: lanA-p@lanA: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master hlan state forwarding priority 32 cost 2
160: lanB-p@if161: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master hlan state forwarding priority 32 cost 2
```

`bridge link show` lists the switch's two ports, both `forwarding`. `lanB-p@if161` shows a number instead of a name because its peer moved to another namespace. Now an ipvlan network on `lanA` and a web server on it:

```console runnable
$ docker network create -d ipvlan --subnet 10.99.0.0/24 -o parent=lanA hl
0335ec8d0b086cdc3598351a7d869da44e4ae8b36afc2668482d0d5c70170943
$ docker run -d --name hweb --network hl --ip 10.99.0.10 nginx:alpine
ddf0457d30683ea9d078c95c2a2e7541538a7741c561dd97f2a7183e1468ac28
$ sudo ip netns exec other curl -s -m 3 -o /dev/null -w '%{http_code}\n' 10.99.0.10
200
$ curl -s -m 3 -o /dev/null -w '%{http_code}\n' 10.99.0.10; echo exit $?
000
exit 28
$ docker exec hweb ping -c 1 -W 1 10.99.0.1
PING 10.99.0.1 (10.99.0.1): 56 data bytes

--- 10.99.0.1 ping statistics ---
1 packets transmitted, 0 packets received, 100% packet loss
$ docker exec hweb ping -c 1 -W 1 10.99.0.2
PING 10.99.0.2 (10.99.0.2): 56 data bytes
64 bytes from 10.99.0.2: seq=0 ttl=64 time=0.104 ms

--- 10.99.0.2 ping statistics ---
1 packets transmitted, 1 packets received, 0% packet loss
round-trip min/avg/max = 0.104/0.104/0.104 ms
```

The other machine gets the page. node1 gets `000` and curl's exit status 28, its timeout. hweb can't ping node1's `10.99.0.1` either, but reaches `10.99.0.2`. This is the docs' warning. The switch port's **hairpin** setting decides it:

```console runnable
$ bridge -d link show dev lanA-p | grep -o 'hairpin [a-z]*'
hairpin off
$ sudo bridge link set dev lanA-p hairpin on
$ curl -s -m 3 -o /dev/null -w '%{http_code}\n' 10.99.0.10; echo exit $?
200
exit 0
$ sudo bridge link set dev lanA-p hairpin off
```

With hairpin on, the bridge sends frames back out of the port they came in on, like the sandbox's LAN, and node1 reaches hweb. On a real network you rarely control that.

### A shim link for the node

The fix that doesn't depend on the LAN is a **shim**: an ipvlan link of node1's own on the same parent, with an address of its own and a route to the container through it. ipvlan switches between its own links without the LAN.

```console runnable
$ sudo ip neigh flush dev lanA
$ sudo ip link add hshim link lanA type ipvlan mode l2
$ sudo ip addr add 10.99.0.20/32 dev hshim
$ sudo ip link set hshim up
$ sudo ip route add 10.99.0.10/32 dev hshim
$ curl -s -m 3 -o /dev/null -w '%{http_code}\n' 10.99.0.10; echo exit $?
200
exit 0
$ ip route get 10.99.0.10
10.99.0.10 dev hshim src 10.99.0.20 uid 1000
    cache
$ docker exec hweb ip neigh
10.99.0.20 dev eth0 lladdr 5e:c5:e4:32:bc:a9 ref 1 used 0/0/0 probes 0 DELAY
10.99.0.1 dev eth0 lladdr 5e:c5:e4:32:bc:a9 ref 1 used 0/0/0 probes 4 DELAY
10.99.0.2 dev eth0 lladdr d6:45:b3:d2:4d:13 ref 1 used 0/0/0 probes 0 DELAY
```

- `ip neigh flush dev lanA` drops the MAC addresses node1 learned while hairpin was on, so the test starts clean.
- `/32` on both: the shim claims one address, and only traffic to hweb goes through it. Everything else on `10.99.0.0/24` still uses `lanA`.
- `ip route get` shows node1's choice: out of `hshim`, from `10.99.0.20`.
- hweb now has entries for `10.99.0.20` and for `10.99.0.1` with lanA's MAC address, which is also its own: its ARP requests reach node1 through the shim.

### The mode belongs to the parent

`mode l2` in the shim's command is not optional. Without a mode, `ip link add … type ipvlan` makes an **L3** link, and the mode is shared by every link on the parent:

```console runnable
$ sudo ip link del hshim
$ sudo ip link add hshim link lanA type ipvlan
$ ip -d link show hshim | grep -o 'ipvlan  mode [a-z0-9]* [a-z]*'
ipvlan  mode l3 bridge
$ docker exec hweb ip link show eth0
162: eth0@if159: <BROADCAST,MULTICAST,NOARP,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UNKNOWN
    link/ether 5e:c5:e4:32:bc:a9 brd ff:ff:ff:ff:ff:ff
$ sudo ip link del hshim
$ sudo ip -n other neigh flush dev lanB
$ sudo ip netns exec other curl -s -m 3 -o /dev/null -w '%{http_code}\n' 10.99.0.10
000
$ docker network inspect -f '{{.Options}}' hl
map[parent:lanA]
```

hweb's `eth0` now has `NOARP`, even though Docker made it in L2 mode, and it keeps it after the shim is gone: the other machine's cached MAC address flushed, it can no longer reach hweb. `docker network inspect` still shows the network as Docker created it. In the kernel, a new link defaults to L3, the last link added sets the mode and flag for the whole port, and changing the mode sets or clears `NOARP` on every link (from the source, Linux `drivers/net/ipvlan/ipvlan_main.c`):

```c
	u16 mode = IPVLAN_MODE_L3;
```

```c
	/* Flags are per port and latest update overrides. User has
	 * to be consistent in setting it just like the mode attribute.
	 */
	if (data && data[IFLA_IPVLAN_FLAGS])
		port->flags = nla_get_u16(data[IFLA_IPVLAN_FLAGS]);

	if (data && data[IFLA_IPVLAN_MODE])
		mode = nla_get_u16(data[IFLA_IPVLAN_MODE]);

	err = ipvlan_set_port_mode(port, mode, extack);
```

```c
static int ipvlan_set_port_mode(struct ipvl_port *port, u16 nval,
				struct netlink_ext_ack *extack)
{
	struct ipvl_dev *ipvlan;
	unsigned int flags;
	int err;

	ASSERT_RTNL();
	if (port->mode != nval) {
		list_for_each_entry(ipvlan, &port->ipvlans, pnode) {
			flags = ipvlan->dev->flags;
			if (nval == IPVLAN_MODE_L3 || nval == IPVLAN_MODE_L3S) {
				err = dev_change_flags(ipvlan->dev,
						       flags | IFF_NOARP,
						       extack);
			} else {
				err = dev_change_flags(ipvlan->dev,
						       flags & ~IFF_NOARP,
						       extack);
			}
			if (unlikely(err))
				goto fail;
		}
		if (nval == IPVLAN_MODE_L3S) {
			/* New mode is L3S */
			err = ipvlan_l3s_register(port);
			if (err)
				goto fail;
		} else if (port->mode == IPVLAN_MODE_L3S) {
			/* Old mode was L3S */
			ipvlan_l3s_unregister(port);
		}
		port->mode = nval;
	}
	return 0;
```

Restarting hweb makes Docker create its link again, in L2 mode, which switches the port back:

```console runnable
$ docker restart hweb
hweb
$ docker exec hweb ip link show eth0
165: eth0@if159: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UNKNOWN
    link/ether 5e:c5:e4:32:bc:a9 brd ff:ff:ff:ff:ff:ff
$ sudo ip netns exec other curl -s -m 3 -o /dev/null -w '%{http_code}\n' 10.99.0.10
200
```

```quiz
id: shim-mode
question: "To reach its L2 containers, an admin runs `ip link add hshim link eth0 type ipvlan`, adds an address and a route, and deletes the shim again an hour later. What state are the containers in?"
options:
  - text: "Their links are in L3 mode with NOARP, and they stay that way after the shim is deleted, until they are recreated"
    correct: true
  - text: "Unchanged: each ipvlan link has a mode of its own"
    why: "The mode and flag belong to the port, the parent's set of links. The last link added sets them for all."
  - text: "Unchanged, because Docker's network still says L2"
    why: "`docker network inspect` shows what Docker was asked for, not the kernel's state."
  - text: "The shim's creation fails because the parent is in L2 mode"
    why: "The kernel accepts it and switches the whole port to the new mode."
explain: "`ip link add … type ipvlan` with no mode makes an L3 link. Always give the shim the containers' mode, and restart the containers if the port was switched."
```

```task
id: host-shim
title: Reach your own container
goal: "node1 has a lab LAN: a bridge **hlan** acting as a switch, node1 on it as **lanA** (`10.99.0.1`), and a second machine, the network namespace **other**, at `10.99.0.2`. **hweb** (nginx:alpine) runs at `10.99.0.10` on the ipvlan L2 network **hl** on lanA. `other` reaches hweb; node1 can't. Make `curl 10.99.0.10` work on node1 without turning hairpin on, and keep it working from `other`."
hints:
  - "An ipvlan link of node1's own on lanA, with a /32 address and a /32 route to hweb through it."
  - "`ip link add … type ipvlan` without a mode makes an L3 link, and switches every link on lanA, hweb's too."
setup: |
  for n in $(docker network ls -q -f driver=macvlan) $(docker network ls -q -f driver=ipvlan); do
    docker ps -aq -f network=$n | xargs -r docker rm -f >/dev/null
    docker network rm $n >/dev/null
  done
  sudo ip netns del other 2>/dev/null; sudo ip link del lanA 2>/dev/null; sudo ip link del hlan 2>/dev/null
  ip -o link show type ipvlan | awk -F': ' '{print $2}' | cut -d@ -f1 | xargs -r -n1 sudo ip link del 2>/dev/null
  sudo ip link add hlan type bridge && sudo ip link set hlan up
  sudo ip link add lanA type veth peer name lanA-p && sudo ip link set lanA-p master hlan up && sudo ip link set lanA up
  sudo ip addr add 10.99.0.1/24 dev lanA
  sudo ip netns add other
  sudo ip link add lanB type veth peer name lanB-p && sudo ip link set lanB-p master hlan up
  sudo ip link set lanB netns other && ip -n other addr add 10.99.0.2/24 dev lanB && ip -n other link set lanB up
  docker network create -d ipvlan --subnet 10.99.0.0/24 -o parent=lanA hl >/dev/null
  docker run -d --name hweb --network hl --ip 10.99.0.10 nginx:alpine >/dev/null
  true
checks:
  - name: node1 and other both reach hweb
    run: echo $(curl -s -o /dev/null -w '%{http_code}' --max-time 3 10.99.0.10) $(sudo ip netns exec other curl -s -o /dev/null -w '%{http_code}' --max-time 3 10.99.0.10)
    expect: 200 200
    within: 10
  - name: hairpin is still off, and node1's route to hweb uses an L2 ipvlan link
    run: echo $(bridge -d link show dev lanA-p | grep -o 'hairpin [a-z]*') $(ip -d link show $(ip route get 10.99.0.10 | grep -o 'dev [^ ]*' | cut -d' ' -f2) | grep -o 'ipvlan  mode [a-z0-9]*')
    expect: hairpin off ipvlan mode l2
solution: |
  sudo ip link add hshim link lanA type ipvlan mode l2
  sudo ip addr add 10.99.0.20/32 dev hshim
  sudo ip link set hshim up
  sudo ip route add 10.99.0.10/32 dev hshim
```

## Defaults, limits and errors

### No gateway unless you name one

Leave out `--subnet` and `--gateway`, and use a parent that doesn't exist yet:

```console runnable
$ docker network create -d ipvlan -o parent=eth0.50 v50
1b364732d696d5a4d41f5aef53c4b8be000873dd5be91ff2950a85fb5edffcf0
$ docker network inspect -f '{{json .IPAM.Config}}' v50
[{"Subnet":"172.18.0.0/16"}]
$ ip -d link show eth0.50
166: eth0.50@eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default
    link/ether ee:d2:5f:b0:82:9e brd ff:ff:ff:ff:ff:ff promiscuity 0 allmulti 0 minmtu 0 maxmtu 65535
    vlan protocol 802.1Q id 50 <REORDER_HDR> addrgenmode eui64 numtxqueues 1 numrxqueues 1 gso_max_size 65536 gso_max_segs 65535 tso_max_size 524280 tso_max_segs 65535 gro_max_size 65536 gso_ipv4_max_size 65536 gro_ipv4_max_size 65536
$ docker run --rm --network v50 alpine:3.22 ip route
172.18.0.0/16 dev eth0 scope link  src 172.18.0.1
```

- The subnet is the first free one from Docker's default pools, `172.18.0.0/16` here, as the docs say.
- `eth0.50` didn't exist, so Docker created it: a VLAN sub-interface of `eth0` for VLAN 50 (`vlan protocol 802.1Q id 50`) with eth0's MAC address. `REORDER_HDR`, on by default, makes it look like plain Ethernet: the tag is added as a frame leaves through `eth0` and removed as one arrives (from ip-link(8)).
- There is no `Gateway`, and the container has no default route. It got `172.18.0.1` itself.

The docs say otherwise (from the docs):

> Similarly, if the `--gateway` is left empty, the first usable address on the network will be set as the gateway. For example, if the subnet provided in the network create is `--subnet=192.168.1.0/24` then the gateway the container receives is `192.168.1.1`.

Not in Docker 29.8.1, with or without a subnet:

```console runnable
$ docker network create -d ipvlan --subnet 10.51.0.0/24 -o parent=eth0.51 v51
e37a929169849f550ee4dd1065489c7169d8d75836aa8cba52e919372bedb8cf
$ docker network inspect -f '{{json .IPAM.Config}}' v51
[{"Subnet":"10.51.0.0/24"}]
$ docker run --rm --network v51 alpine:3.22 ip route
10.51.0.0/24 dev eth0 scope link  src 10.51.0.1
```

The driver tells Docker's address manager not to reserve a gateway, and without one, Join adds no default route (from the source, `ipvlan_network.go` and `ipvlan_joinleave.go`):

```go
func (d *driver) GetSkipGwAlloc(opts options.Generic) (ipv4, ipv6 bool, _ error) {
	// L3 ipvlans connect the default route to an interface, no gateway address is set up.
	// L2 ipvlans only need a gateway address if the user configured one (the driver will
	// configure a default route via the gateway, but the gateway is external to the Docker
	// network, the driver doesn't assign it to anything).
	return true, true, nil
}
```

```go
		case modeL2:
			// parse and correlate the endpoint v4 address with the available v4 subnets
			if ep.addr != nil && len(n.config.Ipv4Subnets) > 0 {
				s := getSubnetForIP(ep.addr, n.config.Ipv4Subnets)
				if s == nil {
					return fmt.Errorf("could not find a valid ipv4 subnet for endpoint %s", eid)
				}
				if s.GwIP == "" {
					// Can't set up a default gateway, but the network is not internal, so it should
					// be treated as having external connectivity. (This preserves old behavior,
					// where a gateway address was assigned from IPAM that did not necessarily
					// correspond with a working gateway.)
					jinfo.ForceGw4()
				} else {
					v4gw, _, err := net.ParseCIDR(s.GwIP)
					if err != nil {
						return fmt.Errorf("gateway %s is not a valid ipv4 address: %v", s.GwIP, err)
					}
					err = jinfo.SetGateway(v4gw)
					if err != nil {
						return err
					}
				}
				log.G(ctx).Debugf("Ipvlan Endpoint Joined with IPv4_Addr: %s, Gateway: %s, Ipvlan_Mode: %s, Parent: %s",
					ep.addr.IP.String(), s.GwIP, n.config.IpvlanMode, n.config.Parent)
			}
```

So an L2 network whose containers must reach other networks needs `--gateway` set to the LAN's router. Removing the networks removes the VLAN sub-interfaces Docker created:

```console runnable
$ docker network rm v50 v51
v50
v51
$ ip link show eth0.50
Device "eth0.50" does not exist.
```

```quiz
id: no-gateway
question: "An ipvlan L2 network is created with `--subnet 192.168.1.0/24 -o parent=eth0` and no `--gateway`. The LAN's router is 192.168.1.1. What default route does a container on it get?"
options:
  - text: "None: only the route to 192.168.1.0/24"
    correct: true
  - text: "`default via 192.168.1.1`, the first usable address"
    why: "That is what the docs promise. In Docker 29.8.1 the driver skips gateway allocation, and the container can even get .1 as its own address."
  - text: "`default dev eth0`"
    why: "That is L3 mode's route."
  - text: "`default via` the node's own gateway"
    why: "Docker never copies the node's routes into a container."
explain: "Give L2 networks `--gateway` set to the LAN's router whenever containers must reach beyond the LAN."
```

### No parent: a dummy link

```console runnable
$ docker network create -d ipvlan --subnet 10.52.0.0/24 --gateway 10.52.0.1 iso
508b033572dda6894f18273504636825828a5d8bb02aac698dc5b325a13fdd69
$ docker network inspect -f '{{.Internal}} {{.Options}}' iso
false map[]
$ docker network ls --no-trunc -f name=iso --format '{{.ID}}'
508b033572dda6894f18273504636825828a5d8bb02aac698dc5b325a13fdd69
$ ip -d link show type dummy
170: di-508b033572dd: <BROADCAST,NOARP,UP,LOWER_UP> mtu 1500 qdisc noqueue state UNKNOWN mode DEFAULT group default
    link/ether ca:4f:25:15:94:50 brd ff:ff:ff:ff:ff:ff promiscuity 0 allmulti 0 minmtu 0 maxmtu 0
    dummy addrgenmode eui64 numtxqueues 1 numrxqueues 1 gso_max_size 65536 gso_max_segs 65535 tso_max_size 65536 tso_max_segs 65535 gro_max_size 65536 gso_ipv4_max_size 65536 gro_ipv4_max_size 65536
$ docker run --rm --network iso alpine:3.22 ip route
10.52.0.0/24 dev eth0 scope link  src 10.52.0.2
$ docker network rm iso
iso
$ ip link show type dummy
```

- The parent is a **dummy** link called `di-` plus the first 12 characters of the network's ID. It is `NOARP`, has a random MAC address of its own and leads nowhere, so containers reach only each other.
- The container got `10.52.0.2`: the gateway you named is reserved. It still has no default route: the driver treats a network without a parent as internal. `docker network inspect` says `Internal: false`, because it shows what you asked for.
- Removing the network removes the dummy.

```go
	// if parent interface not specified, create a dummy type link to use named dummy+net_id
	if config.Parent == "" {
		config.Parent = getDummyName(config.ID)
	}
```

```go
	// With no parent interface, the network is "internal".
	if config.Parent == "" {
		config.Internal = true
	}
```

```go
// getDummyName returns the name of a dummy parent with truncated net ID and driver prefix
func getDummyName(netID string) string {
	if len(netID) > dummyIDLength {
		netID = netID[:dummyIDLength]
	}
	return dummyPrefix + netID
}
```

### One ipvlan network per parent

ipl2 still uses eth0. A second ipvlan network on it:

```console runnable
$ docker network create -d ipvlan -o parent=eth0 second
Error response from daemon: network di-d2771b43777d is already using parent interface eth0
$ docker network ls --no-trunc -f name=ipl2 --format '{{.ID}} {{.Name}}'
d2771b43777d5e9347995d3f17e02c1a1a94d362694d53d2e2a11210a82aff10 ipl2
```

The error names the network already using eth0 by `di-` and its first 12 ID characters, the dummy-style name, not by `ipl2` (from the source, `ipvlan_network.go`):

```go
	for _, nw := range networkList {
		if config.Parent == nw.config.Parent {
			if config.ID != nw.config.ID {
				return false, fmt.Errorf("network %s is already using parent interface %s",
					getDummyName(nw.config.ID), config.Parent)
			}
```

For more networks on one card, use VLAN sub-interfaces (`eth0.30`, `eth0.40`), or put several subnets on one network. macvlan on the same parent is accepted at creation and fails when a container starts, because the kernel lets only one of the two drivers attach to a device:

```console runnable
$ docker network create -d macvlan --subnet 10.55.0.0/24 -o parent=eth0 mv
63dbb969d2958c6d54c71adde10fc689067239fab254f690d43f1c1a26d550d9
$ docker run --rm --network mv alpine:3.22 true
docker: Error response from daemon: failed to set up container networking: failed to create the macvlan port: device or resource busy

Run 'docker run --help' for more information
$ docker network rm mv
mv
```

The same rule from ipvlan's side of the kernel (from the source, Linux `ipvlan_main.c`):

```c
	} else if (!netif_is_ipvlan_port(phy_dev)) {
		/* Exit early if the underlying link is invalid or busy */
		if (phy_dev->type != ARPHRD_ETHER ||
		    phy_dev->flags & IFF_LOOPBACK) {
			netdev_err(phy_dev,
				   "Master is either lo or non-ether device\n");
			return -EINVAL;
		}

		if (netdev_is_rx_handler_busy(phy_dev)) {
			netdev_err(phy_dev, "Device is already in use.\n");
			return -EBUSY;
		}
	}
```

### Options that fail, and options that are ignored

```console runnable
$ docker network create -d ipvlan --subnet 10.56.0.0/24 -o parent=lo lonet
Error response from daemon: loopback interface is not a valid ipvlan parent link
$ docker network create -d ipvlan --subnet 10.56.0.0/24 -o parent=eth0.60 -o ipvlan_mode=l4 badmode
Error response from daemon: requested ipvlan mode 'l4' is not valid, 'l2' mode is the ipvlan driver default
$ docker network create -d ipvlan --subnet 10.56.0.0/24 -o parent=eth0.60 -o ipvlan_mode=L3 upper
Error response from daemon: requested ipvlan mode 'L3' is not valid, 'l2' mode is the ipvlan driver default
$ docker network create -d ipvlan --subnet 10.56.0.0/24 -o parent=eth0.60 -o ipvlan_flag=shared badflag
Error response from daemon: requested ipvlan flag 'shared' is not valid, 'bridge' is the ipvlan driver default
$ docker network create -d ipvlan --subnet 10.56.0.0/24 -o parent=nosuch nosuch
Error response from daemon: invalid subinterface vlan name nosuch, example formatting is eth0.10
$ docker network create -d ipvlan --subnet 10.56.0.0/24 -o parent=eth9.10 eth9
Error response from daemon: -o parent interface was not found on the host: eth9
$ docker network create -d ipvlan --subnet 10.56.0.0/24 -o parent=eth0.5000 vid5000
Error response from daemon: vlan id must be between 1-4094, received: 5000
$ docker network create -d ipvlan --subnet 10.56.0.0/24 -o parent=eth0.0 vid0
Error response from daemon: vlan id must be between 1-4094, received: 0
$ docker network create -d ipvlan --subnet 10.56.0.0/24 -o parent=eth0.1.2 twodots
Error response from daemon: required interface name format is: name.vlan_id, ex. eth0.10 for vlan 10, instead received eth0.1.2
$ docker network create -d ipvlan --subnet 10.56.0.0/24 -o parent=eth0.x vidx
Error response from daemon: unable to parse a valid vlan id from: x (ex. eth0.10 for vlan 10)
$ docker network ls --format '{{.Name}} {{.Driver}}'
bridge bridge
hl ipvlan
host host
ipl2 ipvlan
none null
```

| Parent or option | Why it fails |
| --- | --- |
| `lo` | Refused by name in parseNetworkOptions. |
| `ipvlan_mode=l4`, `ipvlan_mode=L3` | Only `l2`, `l3` and `l3s`, compared exactly: upper case is refused. |
| `ipvlan_flag=shared` | Only `bridge`, `private` and `vepa`. |
| `nosuch` | A parent that doesn't exist must be a VLAN name to be created, and it has no dot. |
| `eth9.10` | A VLAN name, but its interface `eth9` doesn't exist. |
| `eth0.5000`, `eth0.0` | VLAN IDs run from 1 to 4094. |
| `eth0.1.2`, `eth0.x` | Exactly one dot, then a number. |

The mode and flag are checked before the parent, so `eth0.60` was never created. None of the networks exist; `hl` is the lab network from the previous section.

```go
	// verify the ipvlan mode from -o ipvlan_mode option
	switch config.IpvlanMode {
	case "":
		// default to ipvlan L2 mode if -o ipvlan_mode is empty
		config.IpvlanMode = modeL2
	case modeL2, modeL3, modeL3S:
		// valid option
	default:
		return nil, fmt.Errorf("requested ipvlan mode '%s' is not valid, 'l2' mode is the ipvlan driver default", config.IpvlanMode)
	}

	// verify the ipvlan flag from -o ipvlan_flag option
	switch config.IpvlanFlag {
	case "":
		// default to bridge if -o ipvlan_flag is empty
		config.IpvlanFlag = flagBridge
	case flagBridge, flagPrivate, flagVepa:
		// valid option
	default:
		return nil, fmt.Errorf("requested ipvlan flag '%s' is not valid, 'bridge' is the ipvlan driver default", config.IpvlanFlag)
	}

	// loopback is not a valid parent link
	if config.Parent == "lo" {
		return nil, errors.New("loopback interface is not a valid ipvlan parent link")
	}
```

```go
// createVlanLink parses sub-interfaces and vlan id for creation
func createVlanLink(parentName string) error {
	if strings.Contains(parentName, ".") {
		parent, vidInt, err := parseVlan(parentName)
		if err != nil {
			return err
		}
		// VLAN identifier or VID is a 12-bit field specifying the VLAN to which the frame belongs
		if vidInt > 4094 || vidInt < 1 {
			return fmt.Errorf("vlan id must be between 1-4094, received: %d", vidInt)
		}
		// get the parent link to attach a vlan subinterface
		parentLink, err := ns.NlHandle().LinkByName(parent)
		if err != nil {
			return fmt.Errorf("failed to find master interface %s on the Docker host: %v", parent, err)
		}
		vlanLink := &netlink.Vlan{
			LinkAttrs: netlink.LinkAttrs{
				Name:        parentName,
				ParentIndex: parentLink.Attrs().Index,
			},
			VlanId: vidInt,
		}
		// create the subinterface
		if err := ns.NlHandle().LinkAdd(vlanLink); err != nil {
			return fmt.Errorf("failed to create %s vlan link: %v", vlanLink.Name, err)
		}
		// Bring the new netlink iface up
		if err := ns.NlHandle().LinkSetUp(vlanLink); err != nil {
			return fmt.Errorf("failed to enable %s the ipvlan parent link %v", vlanLink.Name, err)
		}
		log.G(context.TODO()).Debugf("Added a vlan tagged netlink subinterface: %s with a vlan id: %d", parentName, vidInt)
		return nil
	}

	return fmt.Errorf("invalid subinterface vlan name %s, example formatting is eth0.10", parentName)
}
```

```go
// parseVlan parses and verifies a slave interface name: -o parent=eth0.10
func parseVlan(linkName string) (string, int, error) {
	// parse -o parent=eth0.10
	splitName := strings.Split(linkName, ".")
	if len(splitName) != 2 {
		return "", 0, fmt.Errorf("required interface name format is: name.vlan_id, ex. eth0.10 for vlan 10, instead received %s", linkName)
	}
	parent, vidStr := splitName[0], splitName[1]
	// validate type and convert vlan id to int
	vidInt, err := strconv.Atoi(vidStr)
	if err != nil {
		return "", 0, fmt.Errorf("unable to parse a valid vlan id from: %s (ex. eth0.10 for vlan 10)", vidStr)
	}
	// Check if the interface exists
	if !parentExists(parent) {
		return "", 0, fmt.Errorf("-o parent interface was not found on the host: %s", parent)
	}

	return parent, vidInt, nil
}
```

Unknown options and the MTU option are accepted and have no effect:

```console runnable
$ docker network create -d ipvlan --subnet 10.53.0.0/24 -o parent=eth0.53 -o com.docker.network.driver.mtu=1400 -o colour=blue v53
6fbccfe9a0496b78cb8a8a83688148ecfedbe9cd072e78cf09e0d162aae44093
$ docker network inspect -f '{{.Options}}' v53
map[colour:blue com.docker.network.driver.mtu:1400 parent:eth0.53]
$ docker run --rm --network v53 alpine:3.22 cat /sys/class/net/eth0/mtu
1500
$ docker network rm v53
v53
```

The driver reads only three labels, and the kernel gives a new ipvlan link its parent's MTU. To change the MTU, change the parent's.

```go
// newConfigFromLabels creates a new configuration from the given labels.
func newConfigFromLabels(labels map[string]string) *configuration {
	config := &configuration{}
	for label, value := range labels {
		switch label {
		case parentOpt:
			// parse driver option '-o parent'
			config.Parent = value
		case driverModeOpt:
			// parse driver option '-o ipvlan_mode'
			config.IpvlanMode = value
		case driverFlagOpt:
			// parse driver option '-o ipvlan_flag'
			config.IpvlanFlag = value
		}
	}

	return config
}
```

Two `docker run` options don't fit ipvlan either. A MAC address is refused, and published ports are dropped with only a warning in the daemon's log:

```console runnable
$ docker run --rm --network ipl2 --mac-address 02:42:ac:13:fe:09 alpine:3.22 true
docker: Error response from daemon: failed to set up container networking: failed to create endpoint sharp_heyrovsky on network ipl2: ipvlan interfaces do not support custom mac address assignment

Run 'docker run --help' for more information
$ docker run -d --name pub --network ipl2 -p 8080:80 nginx:alpine; docker port pub; docker ps -f name=pub --format '{{.Ports}}'
53ffb47c819b92cbe4e196b8cb073159e991a9cc1f30c947f1fd90e00910f80a
$ grep -h 'does not support port' /var/log/dockerd.log | tail -2
time="2026-09-30T20:27:45.794350012Z" level=warning msg="ipvlan driver does not support port mappings"
time="2026-09-30T20:27:45.794371429Z" level=warning msg="ipvlan driver does not support port exposures"
$ docker rm -f -v pub
pub
```

`docker port` prints nothing and the `PORTS` column is empty. The container is reached at its own address, on its own ports.

```go
	if ifInfo.MacAddress() != nil {
		return errors.New("ipvlan interfaces do not support custom mac address assignment")
	}
	ep := &endpoint{
		id:     eid,
		nid:    nid,
		addr:   ifInfo.Address(),
		addrv6: ifInfo.AddressIPv6(),
	}
	// disallow port mapping -p
	if opt, ok := epOptions[netlabel.PortMap]; ok {
		if _, ok := opt.([]types.PortBinding); ok {
			if len(opt.([]types.PortBinding)) > 0 {
				log.G(ctx).Warnf("ipvlan driver does not support port mappings")
			}
		}
	}
	// disallow port exposure --expose
	if opt, ok := epOptions[netlabel.ExposedPorts]; ok {
		if _, ok := opt.([]types.TransportPort); ok {
			if len(opt.([]types.TransportPort)) > 0 {
				log.G(ctx).Warnf("ipvlan driver does not support port exposures")
			}
		}
	}
```


### `--internal` is not the same as no parent

The docs describe the two as identical (from the docs):

> Since network isolation is tightly coupled to the network's parent interface the result of leaving the `-o parent=` option off of a `docker network create` is the exact same as the `--internal` option. If the parent interface is not specified or the `--internal` flag is used, a netlink type `dummy` parent interface is created for the user and used as the parent interface effectively isolating the network completely.

With a parent, `--internal` keeps the parent. First remove ipl2, since eth0 can carry only one ipvlan network:

```console runnable
$ docker rm -f -v l2web l2b
l2web
l2b
$ docker network rm ipl2
ipl2
$ eval "$(sandbox-lan)"; docker network create -d ipvlan --internal --subnet "$SUBNET" --gateway "$GATEWAY" --ip-range "$RANGE" -o parent=eth0 inl
03effc423d84b0fcb81261b923277e18cd53735045c1a77df9baddcdf6f0e97b
$ docker run -d --name inweb --network inl nginx:alpine
50daa6444d9e8e8aa4b7390393bf18ca72fbfc65d9aa7cbcf0fa81906f3c492f
$ docker exec inweb ip route
172.19.0.0/16 dev eth0 scope link  src 172.19.254.0
$ ssh node2 "curl -s -m 3 -o /dev/null -w '%{http_code}\n' 172.19.254.0"
200
$ docker exec inweb ping -c 1 -W 1 172.19.0.4
PING 172.19.0.4 (172.19.0.4): 56 data bytes
64 bytes from 172.19.0.4: seq=0 ttl=64 time=0.095 ms

--- 172.19.0.4 ping statistics ---
1 packets transmitted, 1 packets received, 0% packet loss
round-trip min/avg/max = 0.095/0.095/0.095 ms
$ docker exec inweb ping -c 1 -W 1 1.1.1.1
PING 1.1.1.1 (1.1.1.1): 56 data bytes
ping: sendto: Network unreachable
$ docker rm -f -v inweb
inweb
$ docker network rm inl
inl
```

The container is still on the LAN: node2 gets its page and it pings node2. The only change is the missing default route, so everything beyond the LAN is `Network unreachable`. `--internal` marks the network internal, the dummy is made only when the parent is empty, and Join skips the routes of an internal network:

```go
	if val, ok := option[netlabel.Internal]; ok {
		if internal, ok := val.(bool); ok && internal {
			config.Internal = true
		}
	}
```

```go
	if !n.config.Internal {
```

```quiz
id: internal-vs-noparent
question: "Network A is `-d ipvlan --internal -o parent=eth0`, network B is `-d ipvlan` with no parent. What can a container on each reach?"
options:
  - text: "A: machines on eth0's LAN, but nothing beyond it. B: only containers on B"
    correct: true
  - text: "Both reach only containers on their own network"
    why: "That is what the docs say, but `--internal` keeps a real parent: only the default route goes."
  - text: "A: everything, since `--internal` is ignored by ipvlan"
    why: "The driver honours it: A's containers get no default route."
  - text: "B: the LAN, through the dummy link"
    why: "A dummy link leads nowhere."
explain: "Only an empty parent makes the dummy. `--internal` removes the default route and leaves the LAN reachable."
```

## L3 mode

In L3 mode the containers are not on the LAN. They get a subnet of their own, which node1 routes. One network can hold several subnets:

```console runnable
$ docker network create -d ipvlan -o parent=eth0 -o ipvlan_mode=l3 --subnet 10.60.0.0/24 --subnet 10.61.0.0/24 ipl3
8f7fbc3bbebe9c7d470bd74ee584f512416ecc3b4b26bedea2b407b21dc05bd6
$ docker network inspect -f '{{json .IPAM.Config}} {{.Options}}' ipl3
[{"Subnet":"10.60.0.0/24"},{"Subnet":"10.61.0.0/24"}] map[ipvlan_mode:l3 parent:eth0]
$ docker run -d --name l3web --network ipl3 --ip 10.60.0.10 nginx:alpine
464469fcf3982ea9fa3e6120b81c4808b7473d1b9ae9cc9943123b1101fd7ebb
$ docker run -d --name l3b --network ipl3 --ip 10.61.0.20 alpine:3.22 sleep 1d
1debd2b30235bbe07d26c24f7ea250394e2e52d7c5ba4546c2afce133837021c
$ docker exec l3web ip addr show eth0
175: eth0@if11: <BROADCAST,MULTICAST,NOARP,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UNKNOWN
    link/ether ee:d2:5f:b0:82:9e brd ff:ff:ff:ff:ff:ff
    inet 10.60.0.10/24 brd 10.60.0.255 scope global eth0
       valid_lft forever preferred_lft forever
$ sudo nsenter -t $(docker inspect -f '{{.State.Pid}}' l3web) -n ip -d link show eth0 | grep -o 'ipvlan  mode [a-z0-9]* [a-z]*'
ipvlan  mode l3 bridge
$ docker exec l3web ip route
default dev eth0 scope link
10.60.0.0/24 dev eth0 scope link  src 10.60.0.10
$ docker exec l3b ip route
default dev eth0 scope link
10.61.0.0/24 dev eth0 scope link  src 10.61.0.20
```

- No gateways in `IPAM.Config`, and `ipvlan_mode: l3` in the options.
- `NOARP`: the link never asks for MAC addresses. Broadcast and multicast don't pass in L3 mode at all.
- `default dev eth0 scope link`: no gateway address. Everything goes out of `eth0` into node1's routing.

The subnets reach each other, and names work (from the docs: "Unlike IPvlan l2 modes, different subnets/networks can ping one another as long as they share the same parent interface"):

```console runnable
$ docker exec l3b ping -c 2 10.60.0.10
PING 10.60.0.10 (10.60.0.10): 56 data bytes
64 bytes from 10.60.0.10: seq=0 ttl=64 time=0.084 ms
64 bytes from 10.60.0.10: seq=1 ttl=64 time=0.121 ms

--- 10.60.0.10 ping statistics ---
2 packets transmitted, 2 packets received, 0% packet loss
round-trip min/avg/max = 0.084/0.102/0.121 ms
$ docker exec l3b wget -qO- l3web | grep title
<title>Welcome to nginx!</title>
```

Join adds the gateway-less default routes for L3 and L3S (from the source, `ipvlan_joinleave.go`):

```go
	if !n.config.Internal {
		switch n.config.IpvlanMode {
		case modeL3, modeL3S:
			// disable gateway services to add a default gw using dev eth0 only
			jinfo.DisableGatewayService()
			if ep.addr != nil {
				if err := jinfo.AddStaticRoute(defaultV4Net, types.CONNECTED, nil); err != nil {
					return fmt.Errorf("failed to set an ipvlan l3/l3s mode ipv4 default gateway: %v", err)
				}
				log.G(ctx).Debugf("Ipvlan Endpoint Joined with IPv4_Addr: %s, Ipvlan_Mode: %s, Parent: %s",
					ep.addr.IP.String(), n.config.IpvlanMode, n.config.Parent)
			}
			// If the endpoint has a v6 address, set a v6 default route
			if ep.addrv6 != nil {
				if err := jinfo.AddStaticRoute(defaultV6Net, types.CONNECTED, nil); err != nil {
					return fmt.Errorf("failed to set an ipvlan l3/l3s mode ipv6 default gateway: %v", err)
				}
				log.G(ctx).Debugf("Ipvlan Endpoint Joined with IPv6_Addr: %s, Ipvlan_Mode: %s, Parent: %s",
					ep.addrv6.IP.String(), n.config.IpvlanMode, n.config.Parent)
			}
```

### Other machines need a route

```console runnable
$ ssh node2 "curl -s -m 3 -o /dev/null -w '%{http_code}\n' 10.60.0.10; echo exit \$?"
000
exit 28
$ ssh node2 ip route get 10.60.0.10
10.60.0.10 via 172.19.0.1 dev eth0 src 172.19.0.4 uid 1000
    cache
$ ssh node2 sudo ip route add 10.60.0.0/24 via 172.19.0.3
$ ssh node2 curl -sI 10.60.0.10 | head -1
HTTP/1.1 200 OK
$ ssh node2 ip neigh show dev eth0
172.19.0.3 lladdr ee:d2:5f:b0:82:9e REACHABLE
$ docker exec l3web ip neigh
```

- node2 sent `10.60.0.10` to its default gateway, `172.19.0.1`, which has never heard of it.
- With a route via node1, node2 gets the page. On a real network the route goes on the router, or in a cloud's route table, once for everyone.
- node2's neighbour table has only node1: the container is a routed destination behind it, not a machine on the LAN. The container's own table is empty.

Replies need the route too, so only the routed subnet can reach node2, and nothing leaves the LAN: Docker adds no masquerading for ipvlan, and the gateway has no route back.

```console runnable
$ docker exec l3web ping -c 1 -W 1 172.19.0.4
PING 172.19.0.4 (172.19.0.4): 56 data bytes
64 bytes from 172.19.0.4: seq=0 ttl=64 time=0.079 ms

--- 172.19.0.4 ping statistics ---
1 packets transmitted, 1 packets received, 0% packet loss
round-trip min/avg/max = 0.079/0.079/0.079 ms
$ docker exec l3b ping -c 1 -W 1 172.19.0.4
PING 172.19.0.4 (172.19.0.4): 56 data bytes

--- 172.19.0.4 ping statistics ---
1 packets transmitted, 0 packets received, 100% packet loss
$ docker exec l3web ping -c 1 -W 1 172.19.0.1
PING 172.19.0.1 (172.19.0.1): 56 data bytes

--- 172.19.0.1 ping statistics ---
1 packets transmitted, 0 packets received, 100% packet loss
```

### The node itself

node1 can't reach its own L3 containers: its routing table sends `10.60.0.10` to the LAN's gateway as well.

```console runnable
$ curl -s -m 3 -o /dev/null -w '%{http_code}\n' 10.60.0.10; echo exit $?
000
exit 28
$ ip route get 10.60.0.10
10.60.0.10 via 172.19.0.1 dev eth0 src 172.19.0.3 uid 1000
    cache
```

A shim in L3 mode fixes it, the same way as in L2 (captured on a fresh ipl3 with only l3web):

```console runnable
$ curl -s -m 3 -o /dev/null -w '%{http_code}\n' 10.60.0.10; echo exit $?
000
exit 28
$ sudo ip link add l3shim link eth0 type ipvlan mode l3
$ sudo ip addr add 10.60.0.254/32 dev l3shim
$ sudo ip link set l3shim up
$ sudo ip route add 10.60.0.0/24 dev l3shim
$ curl -s -m 3 -o /dev/null -w '%{http_code}\n' 10.60.0.10; echo exit $?
200
exit 0
$ sudo ip link del l3shim
```

### Gateways and several subnets

A gateway on an L3 network is stored and ignored, as the docs say ("The field is ignored if one is specified `l3` mode"):

```console runnable
$ docker network create -d ipvlan -o parent=eth0.70 -o ipvlan_mode=l3 --subnet 10.70.0.0/24 --gateway 10.70.0.1 l3gw
91873aca0eb1eda240e82800defeb0e5d227ff9458a94901e42fe2df4995026f
$ docker network inspect -f '{{json .IPAM.Config}}' l3gw
[{"Subnet":"10.70.0.0/24","Gateway":"10.70.0.1"}]
$ docker run --rm --network l3gw alpine:3.22 ip route
default dev eth0 scope link
10.70.0.0/24 dev eth0 scope link  src 10.70.0.2
$ docker network rm l3gw
l3gw
```

In L2 mode, several subnets on one network don't reach each other: a container sends to another subnet through its gateway, and here that gateway doesn't exist. The docs say the same ("That requires a router to proxy-arp the requests with a secondary subnet"):

```console runnable
$ docker network create -d ipvlan -o parent=eth0.80 --subnet 10.80.0.0/24 --subnet 10.81.0.0/24 --gateway 10.80.0.1 --gateway 10.81.0.1 two2
30901cfab0733386950c120181478e16be764d1822e6b1ffebaadaf8f4517655
$ docker run -d --name a80 --network two2 --ip 10.80.0.10 alpine:3.22 sleep 1d
573403ec0848cfb405d7ed7ccf4145b174dad0e451cd37f87d1809db498ba2b2
$ docker run --rm --network two2 --ip 10.80.0.11 alpine:3.22 ping -c 1 -W 1 10.80.0.10
PING 10.80.0.10 (10.80.0.10): 56 data bytes
64 bytes from 10.80.0.10: seq=0 ttl=64 time=0.083 ms

--- 10.80.0.10 ping statistics ---
1 packets transmitted, 1 packets received, 0% packet loss
round-trip min/avg/max = 0.083/0.083/0.083 ms
$ docker run --rm --network two2 --ip 10.81.0.10 alpine:3.22 sh -c 'ip route; ping -c 1 -W 1 10.80.0.10'
default via 10.81.0.1 dev eth0
10.81.0.0/24 dev eth0 scope link  src 10.81.0.10
PING 10.80.0.10 (10.80.0.10): 56 data bytes

--- 10.80.0.10 ping statistics ---
1 packets transmitted, 0 packets received, 100% packet loss
$ docker rm -f -v a80
a80
$ docker network rm two2
two2
```

The docs' own L3 example leaves out the parent, which makes the network internal: no default route, so its two subnets can't reach each other. Within one subnet it works:

```console runnable
$ docker network create -d ipvlan --subnet=192.168.214.0/24 --subnet=10.1.214.0/24 -o ipvlan_mode=l3 ipnet210
f0b6a6deebbe278c78370b09e6c3415ae4ec84828f044baa33c03163ffeeef1a
$ docker run -d --name t10 --net=ipnet210 --ip=10.1.214.10 alpine:3.22 sleep 1d
c4a8737bf2cdabaead28f3b0d3ca868a10763cb5f72aa3cb4b2cd5e3b9c3d089
$ docker run --rm --net=ipnet210 --ip=192.168.214.9 alpine:3.22 sh -c 'ip route; ping -c 2 -W 1 10.1.214.10'
192.168.214.0/24 dev eth0 scope link  src 192.168.214.9
ping: sendto: Network unreachable
PING 10.1.214.10 (10.1.214.10): 56 data bytes
$ docker run --rm --net=ipnet210 --ip=10.1.214.9 alpine:3.22 ping -c 2 -W 1 10.1.214.10
PING 10.1.214.10 (10.1.214.10): 56 data bytes
64 bytes from 10.1.214.10: seq=0 ttl=64 time=0.086 ms
64 bytes from 10.1.214.10: seq=1 ttl=64 time=0.108 ms

--- 10.1.214.10 ping statistics ---
2 packets transmitted, 2 packets received, 0% packet loss
round-trip min/avg/max = 0.086/0.097/0.108 ms
$ docker rm -f -v t10
t10
$ docker network rm ipnet210
ipnet210
```

To route between subnets in L3 mode, give the network a real parent, as ipl3 has.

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
  ssh node2 sudo ip route del 10.60.0.0/24 2>/dev/null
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
  ssh node2 sudo ip route add 10.60.0.0/24 via $(getent hosts node1 | cut -d' ' -f1)
```

```command
id: l3-route
question: "On node2, send the container subnet `10.60.0.0/24` through node1 at `172.19.0.3`."
accept:
  - ip route add 10.60.0.0/24 via 172.19.0.3
pattern: '^ip r(oute)? (add|a) 10\.60\.0\.0/24 via 172\.19\.0\.3( dev eth0)?$'
placeholder: ip route …
```

## L3S and the node's firewall

Docker writes no firewall rules for ipvlan networks: no NAT, no filtering.

```console runnable
$ sudo iptables -S | grep -c 10.60; sudo iptables -t nat -S | grep -c 10.60
0
0
```

Your own rules on node1 don't see L3 traffic either. A rule in node1's `INPUT` chain that drops port 80 of l3web:

```console runnable
$ sudo iptables -I INPUT -d 10.60.0.10 -p tcp --dport 80 -j DROP
$ ssh node2 curl -sI 10.60.0.10 | head -1
HTTP/1.1 200 OK
$ sudo iptables -L INPUT -v -n | head -3
Chain INPUT (policy ACCEPT 2407 packets, 574K bytes)
 pkts bytes target     prot opt in     out     source               destination
    0     0 DROP       tcp  --  *      *       0.0.0.0/0            10.60.0.10           tcp dpt:80
$ sudo conntrack -L -s 172.19.0.4 -d 10.60.0.10
conntrack v1.4.9 (conntrack-tools): 0 flow entries have been shown.
$ sudo iptables -D INPUT -d 10.60.0.10 -p tcp --dport 80 -j DROP
```

node2 still gets the page, the rule counted 0 packets, and connection tracking has no entry. L2 behaves the same (captured on a fresh ipl2 with l2web at `172.19.254.0`):

```console runnable
$ sudo iptables -I INPUT -d 172.19.254.0 -p tcp --dport 80 -j DROP
$ ssh node2 curl -sI 172.19.254.0 | head -1
HTTP/1.1 200 OK
$ sudo iptables -L INPUT -v -n | head -3
Chain INPUT (policy ACCEPT 3243 packets, 771K bytes)
 pkts bytes target     prot opt in     out     source               destination
    0     0 DROP       tcp  --  *      *       0.0.0.0/0            172.19.254.0         tcp dpt:80
$ sudo conntrack -L -d 172.19.254.0
conntrack v1.4.9 (conntrack-tools): 0 flow entries have been shown.
$ sudo iptables -D INPUT -d 172.19.254.0 -p tcp --dport 80 -j DROP
```

**L3S** puts the node's netfilter hooks back in the path (from the docs: kernel):

> This is very similar to the L3 mode except that iptables (conn-tracking) works in this mode and hence it is L3-symmetric (L3s). This will have slightly less performance but that shouldn't matter since you are choosing this mode over plain-L3 mode to make conn-tracking work.

```console runnable
$ docker rm -f -v l3web l3b
l3web
l3b
$ docker network rm ipl3
ipl3
$ docker network create -d ipvlan -o parent=eth0 -o ipvlan_mode=l3s --subnet 10.60.0.0/24 ipl3s
ec7c3ac31594e40ae2615621877418d73f167efe3e477eb3a1c075dbdb18ba10
$ docker run -d --name l3web --network ipl3s --ip 10.60.0.10 nginx:alpine
70056b4ff36a64b1f273c087a4ed467f362047bbdfdd8614d5d0b4ac17d7746e
$ sudo nsenter -t $(docker inspect -f '{{.State.Pid}}' l3web) -n ip -d link show eth0 | grep -o 'ipvlan  mode [a-z0-9]* [a-z]*'
ipvlan  mode l3s bridge
$ ssh node2 curl -sI 10.60.0.10 | head -1
HTTP/1.1 200 OK
$ sudo conntrack -L -s 172.19.0.4 -d 10.60.0.10
tcp      6 119 TIME_WAIT src=172.19.0.4 dst=10.60.0.10 sport=35690 dport=80 src=10.60.0.10 dst=172.19.0.4 sport=80 dport=35690 [ASSURED] mark=0 use=1
conntrack v1.4.9 (conntrack-tools): 1 flow entries have been shown.
```

node2's route from the L3 section still applies. This time the connection is tracked:

| Part | Meaning |
| --- | --- |
| `tcp 6` | The protocol and its number. |
| `119` | Seconds until the entry expires. |
| `TIME_WAIT` | The connection has closed; the entry stays a little longer. |
| `src=172.19.0.4 dst=10.60.0.10 sport=35690 dport=80` | The original direction, node2 to l3web. |
| `src=10.60.0.10 dst=172.19.0.4 sport=80 dport=35690` | The reply direction. Identical addresses swapped: no NAT. |
| `[ASSURED]` | Traffic was seen both ways. |

The same `INPUT` rule now works:

```console runnable
$ sudo iptables -I INPUT -d 10.60.0.10 -p tcp --dport 80 -j DROP
$ ssh node2 "curl -s -m 3 -o /dev/null -w '%{http_code}\n' 10.60.0.10; echo exit \$?"
000
exit 28
$ sudo iptables -L INPUT -v -n | head -3
Chain INPUT (policy ACCEPT 2464 packets, 586K bytes)
 pkts bytes target     prot opt in     out     source               destination
    3   180 DROP       tcp  --  *      *       0.0.0.0/0            10.60.0.10           tcp dpt:80
$ sudo iptables -D INPUT -d 10.60.0.10 -p tcp --dport 80 -j DROP
```

3 packets, 180 bytes: curl's first SYN and two retransmissions in its 3 seconds, 60 bytes each. An L3S container's link looks like L3's, `NOARP` with `default dev eth0` (captured with a throwaway container):

```console runnable
$ docker run --rm --network ipl3s alpine:3.22 sh -c 'ip link show eth0; ip route'
226: eth0@if11: <BROADCAST,MULTICAST,NOARP,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UNKNOWN
    link/ether ee:d2:5f:b0:82:9e brd ff:ff:ff:ff:ff:ff
default dev eth0 scope link
10.60.0.0/24 dev eth0 scope link  src 10.60.0.1
```

node1 needs a shim to reach its L3S containers, and it must be L3S too, or it would switch the port:

```console runnable
$ curl -s -m 3 -o /dev/null -w '%{http_code}\n' 10.60.0.10; echo exit $?
000
exit 28
$ sudo ip link add l3shim link eth0 type ipvlan mode l3s
$ sudo ip addr add 10.60.0.254/32 dev l3shim
$ sudo ip link set l3shim up
$ sudo ip route add 10.60.0.0/24 dev l3shim
$ curl -s -m 3 -o /dev/null -w '%{http_code}\n' 10.60.0.10; echo exit $?
200
exit 0
$ ssh node2 curl -sI 10.60.0.10 | head -1
HTTP/1.1 200 OK
$ sudo ip link del l3shim
$ docker rm -f -v l3web
l3web
$ docker network rm ipl3s
ipl3s
$ ssh node2 sudo ip route del 10.60.0.0/24
```

The shim changes nothing for node2. Switching a port to L3S is also where the kernel registers the netfilter hooks (the `ipvlan_l3s_register` call in the `ipvlan_set_port_mode` excerpt earlier).

```quiz
id: l3-firewall
question: "node1 has `iptables -I INPUT -d 10.60.0.10 -p tcp --dport 80 -j DROP`, yet node2 still gets the page of an ipvlan container at 10.60.0.10. The rule's counter is 0. What is the fix?"
options:
  - text: "Recreate the network with `-o ipvlan_mode=l3s`, so the node's netfilter hooks see container traffic"
    correct: true
  - text: "Put the rule in DOCKER-USER instead"
    why: "DOCKER-USER is part of FORWARD, and L3 traffic skips the node's netfilter hooks altogether. Docker adds no rules for ipvlan networks either."
  - text: "Use `-j REJECT` instead of `-j DROP`"
    why: "The rule never matches: its counter is 0."
  - text: "Add a gateway to the network"
    why: "An L3 network ignores its gateway."
explain: "In L2 and L3 mode, traffic to ipvlan containers passes the node without touching INPUT or connection tracking. L3S makes them apply."
```

```task
id: l3s-firewall
title: A firewall that applies
goal: "On node1, create an ipvlan network **ipl3s** on eth0 in L3S mode with the subnet `10.60.0.0/24`, run **l3web** (nginx:alpine) at `10.60.0.10`, and route `10.60.0.0/24` through node1 on node2. Then, with a rule in node1's INPUT chain, stop node2 from reaching l3web's port 80. node2 must still be able to ping l3web."
hints:
  - "`-o ipvlan_mode=l3s`, then the same route on node2 as for L3."
  - "`iptables -I INPUT -d 10.60.0.10 -p tcp --dport 80 -j DROP` drops only TCP port 80; ping is ICMP."
setup: |
  for n in $(docker network ls -q -f driver=macvlan) $(docker network ls -q -f driver=ipvlan); do
    docker ps -aq -f network=$n | xargs -r docker rm -f >/dev/null
    docker network rm $n >/dev/null
  done
  sudo iptables -F INPUT
  ssh node2 sudo ip route del 10.60.0.0/24 2>/dev/null
  true
checks:
  - name: ipl3s is an ipvlan network on eth0 in L3S mode
    run: docker network inspect ipl3s -f '{{.Driver}} {{index .Options "parent"}} {{index .Options "ipvlan_mode"}}'
    expect: ipvlan eth0 l3s
  - name: l3web has 10.60.0.10 and serves its page inside
    run: echo $(docker inspect -f '{{.NetworkSettings.Networks.ipl3s.IPAddress}}' l3web) $(docker exec l3web wget -qO- -T 2 http://127.0.0.1 | grep -o 'Welcome to nginx!' | head -1)
    expect: 10.60.0.10 Welcome to nginx!
  - name: node2 pings l3web, but its HTTP requests are dropped
    node: 2
    run: ping -c 1 -W 2 10.60.0.10 >/dev/null && curl -s -o /dev/null -w '%{http_code}' --max-time 3 10.60.0.10
    expect: "000"
    within: 10
solution: |
  docker network create -d ipvlan -o parent=eth0 -o ipvlan_mode=l3s --subnet 10.60.0.0/24 ipl3s
  docker run -d --name l3web --network ipl3s --ip 10.60.0.10 nginx:alpine
  ssh node2 sudo ip route add 10.60.0.0/24 via $(getent hosts node1 | cut -d' ' -f1)
  sudo iptables -I INPUT -d 10.60.0.10 -p tcp --dport 80 -j DROP
```

## The private and vepa flags

The flag decides how containers on one parent reach each other (from the docs: kernel):

> 5.1 bridge: This is the default option. […] This is the traditional mode where slaves can cross-talk among themselves apart from talking through the master device.
>
> 5.2 private: If this option is added to the command-line, the port is set in private mode. i.e. port won't allow cross communication between slaves.
>
> 5.3 vepa: If this is added to the command-line, the port is set in VEPA mode. i.e. port will offload switching functionality to the external entity as described in 802.1Qbg
> Note: VEPA mode in IPvlan has limitations. IPvlan uses the mac-address of the master-device, so the packets which are emitted in this mode for the adjacent neighbor will have source and destination mac same. This will make the switch / router send the redirect message.

The kernel's L2 send path shows all three: a frame whose destination MAC is its source MAC is for this machine; with `bridge` it goes straight to the container that owns the IP address, with `private` it is dropped, and with `vepa` the check is skipped and the frame goes out to the LAN (from the source, Linux `ipvlan_core.c`):

```c
static int ipvlan_xmit_mode_l2(struct sk_buff *skb, struct net_device *dev)
{
	const struct ipvl_dev *ipvlan = netdev_priv(dev);
	struct ethhdr *eth = skb_eth_hdr(skb);
	struct ipvl_addr *addr;
	void *lyr3h;
	int addr_type;

	if (!ipvlan_is_vepa(ipvlan->port) &&
	    ether_addr_equal(eth->h_dest, eth->h_source)) {
		lyr3h = ipvlan_get_L3_hdr(ipvlan->port, skb, &addr_type);
		if (lyr3h) {
			addr = ipvlan_addr_lookup(ipvlan->port, lyr3h, addr_type, true);
			if (addr) {
				if (ipvlan_is_private(ipvlan->port)) {
					consume_skb(skb);
					return NET_XMIT_DROP;
				}
				ipvlan_rcv_frame(addr, &skb, true);
				return NET_XMIT_SUCCESS;
			}
		}
		skb = skb_share_check(skb, GFP_ATOMIC);
		if (!skb)
			return NET_XMIT_DROP;

		/* Packet definitely does not belong to any of the
		 * virtual devices, but the dest is local. So forward
		 * the skb for the main-dev. At the RX side we just return
		 * RX_PASS for it to be processed further on the stack.
		 */
		dev_forward_skb(ipvlan->phy_dev, skb);
		return NET_XMIT_SUCCESS;

	} else if (is_multicast_ether_addr(eth->h_dest)) {
		skb_reset_mac_header(skb);
		ipvlan_skb_crossing_ns(skb, NULL);
		ipvlan_multicast_enqueue(ipvlan->port, skb, true);
		return NET_XMIT_SUCCESS;
	}

	skb->dev = ipvlan->phy_dev;
	return dev_queue_xmit(skb);
}
```

On the lab LAN from earlier, with hweb and hl removed:

```console runnable
$ docker rm -f -v hweb
hweb
$ docker network rm hl
hl
$ docker network create -d ipvlan --subnet 10.99.0.0/24 -o parent=lanA -o ipvlan_flag=private hp
807c9594b6a266b34989992f61aed2668a0088eb8670a826865d67bbf71d3a2b
$ docker run -d --name p1 --network hp --ip 10.99.0.11 alpine:3.22 sleep 1d
af6653bfd4e168d5b22ee0c9f1a8aeece4c8e5c3533058555bf6a83025a801e1
$ docker run -d --name p2 --network hp --ip 10.99.0.12 alpine:3.22 sleep 1d
98d595cd81fae79d3c2ebad3620f47bfb5a2c25993ed83aea69ccc425977706f
$ sudo nsenter -t $(docker inspect -f '{{.State.Pid}}' p1) -n ip -d link show eth0 | grep -o 'ipvlan  mode [a-z0-9]* [a-z]*'
ipvlan  mode l2 private
$ docker exec p1 ping -c 1 -W 1 p2
PING p2 (10.99.0.12): 56 data bytes

--- p2 ping statistics ---
1 packets transmitted, 0 packets received, 100% packet loss
$ docker exec p1 ping -c 1 -W 1 10.99.0.2
PING 10.99.0.2 (10.99.0.2): 56 data bytes
64 bytes from 10.99.0.2: seq=0 ttl=64 time=0.192 ms

--- 10.99.0.2 ping statistics ---
1 packets transmitted, 1 packets received, 0% packet loss
round-trip min/avg/max = 0.192/0.192/0.192 ms
$ sudo ip netns exec other ping -c 1 -W 1 10.99.0.12
PING 10.99.0.12 (10.99.0.12) 56(84) bytes of data.
64 bytes from 10.99.0.12: icmp_seq=1 ttl=64 time=0.137 ms

--- 10.99.0.12 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.137/0.137/0.137/0.000 ms
$ sudo bridge link set dev lanA-p hairpin on
$ docker exec p1 ping -c 1 -W 1 p2
PING p2 (10.99.0.12): 56 data bytes

--- p2 ping statistics ---
1 packets transmitted, 0 packets received, 100% packet loss
$ sudo bridge link set dev lanA-p hairpin off
$ docker rm -f -v p1 p2
p1
p2
$ docker network rm hp
hp
```

`private`: p1 resolves p2's name but can't reach it, even with hairpin on: frames between two links of one port have the same source and destination MAC, and on a private port the kernel drops them. Both still talk to other machines, and other machines to them.

```console runnable
$ docker network create -d ipvlan --subnet 10.99.0.0/24 -o parent=lanA -o ipvlan_flag=vepa hv
efc646f3bcbec9d2709f6f09a8163cd96d103bf5e3bf765e3e79433a0735b357
$ docker run -d --name v1 --network hv --ip 10.99.0.11 alpine:3.22 sleep 1d
db65bb13e5d8c91d5625f3cb112788a24fe837a9080a827888ed2bfd436b88b3
$ docker run -d --name v2 --network hv --ip 10.99.0.12 alpine:3.22 sleep 1d
6ec43154a2080ee04b086cac1ea74ac1518a1196bd7bd30d241fe6ece90914f2
$ docker exec v1 ping -c 1 -W 1 v2
PING v2 (10.99.0.12): 56 data bytes

--- v2 ping statistics ---
1 packets transmitted, 0 packets received, 100% packet loss
$ sudo bridge link set dev lanA-p hairpin on
$ docker exec v1 ping -c 1 -W 1 v2
PING v2 (10.99.0.12): 56 data bytes
64 bytes from 10.99.0.12: seq=0 ttl=64 time=0.100 ms

--- v2 ping statistics ---
1 packets transmitted, 1 packets received, 0% packet loss
round-trip min/avg/max = 0.100/0.100/0.100 ms
```

`vepa`: v1 reaches v2 only when the switch sends frames back, the "external entity" doing the switching. A capture on lanA during the second ping:

```bash runnable
# on node1, in the background, before the ping
sudo tcpdump -eni lanA -c 6 icmp > ~/t5.txt 2>&1 &
```

```console runnable
$ cat ~/t5.txt
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on lanA, link-type EN10MB (Ethernet), snapshot length 262144 bytes
20:28:27.764775 5e:c5:e4:32:bc:a9 > 5e:c5:e4:32:bc:a9, ethertype IPv4 (0x0800), length 98: 10.99.0.11 > 10.99.0.12: ICMP echo request, id 13, seq 0, length 64
20:28:27.764806 5e:c5:e4:32:bc:a9 > 5e:c5:e4:32:bc:a9, ethertype IPv4 (0x0800), length 98: 10.99.0.11 > 10.99.0.12: ICMP echo request, id 13, seq 0, length 64
20:28:27.764823 5e:c5:e4:32:bc:a9 > 5e:c5:e4:32:bc:a9, ethertype IPv4 (0x0800), length 98: 10.99.0.12 > 10.99.0.11: ICMP echo reply, id 13, seq 0, length 64
20:28:27.764825 5e:c5:e4:32:bc:a9 > 5e:c5:e4:32:bc:a9, ethertype IPv4 (0x0800), length 98: 10.99.0.12 > 10.99.0.11: ICMP echo reply, id 13, seq 0, length 64

4 packets captured
4 packets received by filter
0 packets dropped by kernel
```

Every frame has lanA's MAC address as both source and destination, the limitation the HOWTO warns about, and each appears twice: once out to the switch and once back. Clean up the lab:

```console runnable
$ sudo bridge link set dev lanA-p hairpin off
$ docker rm -f -v v1 v2
v1
v2
$ docker network rm hv
hv
$ sudo ip netns del other
$ sudo ip link del lanA
$ sudo ip link del hlan
```

```quiz
id: flags
question: "Two containers on one ipvlan parent must never talk to each other, while both keep talking to the rest of the LAN. Which flag?"
options:
  - text: "`-o ipvlan_flag=private`"
    correct: true
  - text: "`-o ipvlan_flag=vepa`"
    why: "vepa sends their traffic to the switch, which delivers it back if its port has hairpin (reflective relay) on."
  - text: "`-o ipvlan_flag=bridge`"
    why: "bridge, the default, lets them talk directly."
  - text: "`--internal`"
    why: "That removes the default route and leaves them on the LAN together."
explain: "private drops traffic between links on the same port in the kernel, whatever the switch does."
```

## VLAN parents

A parent named `eth0.30` is VLAN 30 on `eth0`. Docker creates it if it doesn't exist:

```console runnable
$ docker network create -d ipvlan --subnet 10.30.0.0/24 --gateway 10.30.0.1 -o parent=eth0.30 ipv30
cae0e60978661ffc08238bca8d534a41913efab2a04296fc6e4f6da24fc17170
$ docker network inspect -f '{{.Options}}' ipv30
map[parent:eth0.30]
$ ip -d link show eth0.30
193: eth0.30@eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default
    link/ether ee:d2:5f:b0:82:9e brd ff:ff:ff:ff:ff:ff promiscuity 0 allmulti 0 minmtu 0 maxmtu 65535
    vlan protocol 802.1Q id 30 <REORDER_HDR> addrgenmode eui64 numtxqueues 1 numrxqueues 1 gso_max_size 65536 gso_max_segs 65535 tso_max_size 524280 tso_max_segs 65535 gro_max_size 65536 gso_ipv4_max_size 65536 gro_ipv4_max_size 65536
$ docker run -d --name v30web --network ipv30 --ip 10.30.0.10 nginx:alpine
a56add0c10516c54aa677ef96224563b5f18d9f186cb1060f24a52aadf881c34
```

node2 joins VLAN 30 by hand, with the command the docs give as the equivalent of what Docker does:

```console runnable
$ ssh node2 sudo ip link add link eth0 name eth0.30 type vlan id 30
$ ssh node2 sudo ip addr add 10.30.0.2/24 dev eth0.30
$ ssh node2 sudo ip link set eth0.30 up
$ ssh node2 curl -sI 10.30.0.10 | head -1
HTTP/1.1 200 OK
```

On the wire, node2's `eth0` carries tagged frames. A capture while node2 pinged v30web:

```bash runnable node=2
# on node2: capture tagged frames in the background, then ping
sudo tcpdump -eni eth0 -c 30 vlan > ~/t6.txt 2>&1 &
ping -c 1 -W 1 10.30.0.10 > /dev/null
```

```console runnable
$ ssh node2 "grep 'ICMP echo' ~/t6.txt"
20:28:32.851942 e2:33:9d:98:b3:89 > ee:d2:5f:b0:82:9e, ethertype 802.1Q (0x8100), length 102: vlan 30, p 0, ethertype IPv4 (0x0800), 10.30.0.2 > 10.30.0.10: ICMP echo request, id 1363, seq 0, length 64
20:28:32.852070 ee:d2:5f:b0:82:9e > e2:33:9d:98:b3:89, ethertype 802.1Q (0x8100), length 102: vlan 30, p 0, ethertype IPv4 (0x0800), 10.30.0.10 > 10.30.0.2: ICMP echo reply, id 1363, seq 0, length 64
```

`ethertype 802.1Q (0x8100)`, `vlan 30, p 0` (priority 0), then the IPv4 packet inside. The frames are 4 bytes longer than untagged ones, 102 instead of 98. On real hardware, the switch port must carry VLAN 30.

### When the parent disappears

A VLAN link Docker created can be deleted under a running container, by hand or by a network script:

```console runnable
$ sudo ip link del eth0.30
$ docker restart v30web
Error response from daemon: Cannot restart container v30web: failed to set up container networking: the requested parent interface eth0.30 was not found on the Docker host
$ docker inspect -f '{{.State.Status}} {{json .NetworkSettings.Networks}} {{.HostConfig.NetworkMode}}' v30web
exited {} ipv30
$ docker start v30web
v30web
$ docker exec v30web ip -o link show eth0
ip: can't find device 'eth0'
$ docker exec v30web ip -o addr
1: lo    inet 127.0.0.1/8 scope host lo\       valid_lft forever preferred_lft forever
1: lo    inet6 ::1/128 scope host \       valid_lft forever preferred_lft forever
$ ip -o link show eth0.30
Device "eth0.30" does not exist.
```

The restart fails, and the failure costs more than one start: the container's network list is now empty, `{}`, although `NetworkMode` still says `ipv30`. The next `docker start` succeeds, with no `eth0` at all, only `lo`. When connecting fails, the daemon removes the network from the container's settings (from the source, `daemon/container_operations.go`):

```go
	delete(ctr.NetworkSettings.Networks, n.ID())
	ctr.NetworkSettings.Networks[nwName] = endpointConfig
	defer func() {
		if retErr != nil {
			delete(ctr.NetworkSettings.Networks, nwName)
		}
	}()
```

A start fills the list from `NetworkMode` only when it is missing (`nil`), not when it is empty, and then connects whatever is in it:

```go
	if ctr.NetworkSettings.Networks == nil {
		ctr.NetworkSettings.Networks = make(map[string]*network.EndpointSettings)
		ctr.NetworkSettings.Networks[networkName] = &network.EndpointSettings{
			EndpointSettings: &networktypes.EndpointSettings{},
		}
	}
```

```go
func (daemon *Daemon) allocateNetwork(ctx context.Context, cfg *config.Config, ctr *container.Container) (retErr error) {
	start := time.Now()

	// An intermediate map is necessary because "connectToNetwork" modifies "container.NetworkSettings.Networks"
	networks := make(map[string]*network.EndpointSettings)
	maps.Copy(networks, ctr.NetworkSettings.Networks)
	for netName, epConf := range networks {
		cleanOperationalData(epConf)
		if err := daemon.connectToNetwork(ctx, cfg, ctr, netName, epConf); err != nil {
			return err
		}
	}
```

Restarting the daemon recreates the VLAN link, since the driver restores its networks at start with the same code that created them. The container stays unconnected until you connect it again, with its old address:

```console runnable
$ docker stop v30web
v30web
$ sudo sandbox-dockerd restart
$ ip -o link show eth0.30
195: eth0.30@eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default \    link/ether ee:d2:5f:b0:82:9e brd ff:ff:ff:ff:ff:ff
$ docker network connect --ip 10.30.0.10 ipv30 v30web
$ docker start v30web
v30web
$ ssh node2 curl -sI 10.30.0.10 | head -1
HTTP/1.1 200 OK
```

```go
	for _, kvo := range kvol {
		config := kvo.(*configuration)
		if _, err = d.createNetwork(config); err != nil {
			log.G(context.TODO()).Warnf("could not create ipvlan network for id %s from persistent state", config.ID)
		}
	}
```

```go
	if !parentExists(config.Parent) {
		// Create a dummy link if a dummy name is set for parent
		if dummyName := getDummyName(config.ID); dummyName == config.Parent {
			err := createDummyLink(config.Parent, dummyName)
			if err != nil {
				return false, err
			}
			config.CreatedSlaveLink = true

			// notify the user in logs that they have limited communications
			log.G(context.TODO()).Debugf("Empty -o parent= flags limit communications to other containers inside of network: %s",
				config.Parent)
		} else {
			// if the subinterface parent_iface.vlan_id checks do not pass, return err.
			//  a valid example is 'eth0.10' for a parent iface 'eth0' with a vlan id '10'
			err := createVlanLink(config.Parent)
			if err != nil {
				return false, err
			}
			// if driver created the networks slave link, record it for future deletion
			config.CreatedSlaveLink = true
		}
	}
```

`sudo sandbox-dockerd restart` is the sandbox's way to restart dockerd. Creating the link again by hand, as in the task below, works without a restart.

### Links you made are yours

Removing a network deletes the VLAN link only if Docker created it:

```console runnable
$ docker rm -f -v v30web
v30web
$ docker network rm ipv30
ipv30
$ ip link show eth0.30
Device "eth0.30" does not exist.
$ sudo ip link add link eth0 name eth0.40 type vlan id 40
$ sudo ip link set eth0.40 up
$ docker network create -d ipvlan --subnet 10.40.0.0/24 -o parent=eth0.40 ip40
a361a29338a3c1e3c4276eb5d50eddfd7aa16d8a8ac83342e7c85ac20a7ac0be
$ docker network rm ip40
ip40
$ ip -o link show eth0.40
197: eth0.40@eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default qlen 1000\    link/ether ee:d2:5f:b0:82:9e brd ff:ff:ff:ff:ff:ff
$ sudo ip link del eth0.40
```

A pre-made VLAN link can have any name, as the docs note ("Links, when manually created, can be named anything as long as they exist when the network is created"):

```console runnable
$ sudo ip link add link eth0 name foo type vlan id 40
$ sudo ip link set foo up
$ docker network create -d ipvlan --subnet 10.40.0.0/24 -o parent=foo ipfoo
f79c27247f297a2ca1f2b069f7cd575a6427de0d16ddbd8cd44d7604411044af
$ docker run --rm --network ipfoo alpine:3.22 ip addr show eth0
199: eth0@if198: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UNKNOWN
    link/ether ee:d2:5f:b0:82:9e brd ff:ff:ff:ff:ff:ff
    inet 10.40.0.1/24 brd 10.40.0.255 scope global eth0
       valid_lft forever preferred_lft forever
$ docker network rm ipfoo
ipfoo
$ ip -o link show foo
198: foo@eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default qlen 1000\    link/ether ee:d2:5f:b0:82:9e brd ff:ff:ff:ff:ff:ff
$ sudo ip link del foo
$ ssh node2 sudo ip link del eth0.30
```

The driver records whether it created the link (`CreatedSlaveLink`), and deletes only a dummy of its own or a `name.vlan_id` link it made:

```go
	// if the driver created the slave interface, delete it, otherwise leave it
	// if the interface exists, only delete if it matches iface.vlan or dummy.net_id naming
	if n.config.CreatedSlaveLink && parentExists(n.config.Parent) {
		// only delete the link if it is named the net_id
		if n.config.Parent == getDummyName(nid) {
			if err := delDummyLink(n.config.Parent); err != nil {
				log.G(context.TODO()).WithError(err).Debugf("link %s was not deleted, continuing the delete network operation", n.config.Parent)
			}
		} else {
			// only delete the link if it matches iface.vlan naming
			if err := delVlanLink(n.config.Parent); err != nil {
				log.G(context.TODO()).WithError(err).Debugf("link %s was not deleted, continuing the delete network operation", n.config.Parent)
			}
		}
	}
```

```quiz
id: lost-parent
question: "eth0.30, the parent of network ipv30, was deleted. `docker restart web` failed with \"the requested parent interface eth0.30 was not found\". A colleague runs `docker start web`, which succeeds. What network does web have?"
options:
  - text: "None but `lo`: the failed start removed ipv30 from its settings, and a start doesn't add it back"
    correct: true
  - text: "ipv30, since the start succeeded"
    why: "It succeeded because there was nothing to connect: the container's network list is empty."
  - text: "The default bridge, as a fallback"
    why: "Docker has no fallback network."
  - text: "ipv30 on a new dummy parent"
    why: "A dummy is made only for networks created without a parent."
explain: "Recreate the VLAN link (or restart the daemon), then `docker network connect --ip <old address> ipv30 web` and start it."
```

```task
id: reconnect-parent
title: A container without its network
goal: "**v30web** (nginx:alpine) ran at `10.30.0.10` on the ipvlan network **ipv30**, whose parent is the VLAN link eth0.30. Someone deleted eth0.30 and restarted v30web, which failed. Bring the same container back: running on ipv30 at `10.30.0.10`, reachable from node2 over VLAN 30 (node2 has `10.30.0.2` on its own eth0.30). Don't remove or recreate v30web."
hints:
  - "`docker inspect -f '{{json .NetworkSettings.Networks}}' v30web` shows what the failed start did."
  - "eth0.30 is VLAN 30 on eth0. After it exists again, connect v30web to ipv30 with its old address, then start it."
setup: |
  for n in $(docker network ls -q -f driver=macvlan) $(docker network ls -q -f driver=ipvlan); do
    docker ps -aq -f network=$n | xargs -r docker rm -f >/dev/null
    docker network rm $n >/dev/null
  done
  sudo ip link del eth0.30 2>/dev/null
  ssh node2 'sudo ip link del eth0.30 2>/dev/null; sudo ip link add link eth0 name eth0.30 type vlan id 30 && sudo ip addr add 10.30.0.2/24 dev eth0.30 && sudo ip link set eth0.30 up'
  docker network create -d ipvlan --subnet 10.30.0.0/24 --gateway 10.30.0.1 -o parent=eth0.30 ipv30 >/dev/null
  docker run -d --name v30web --network ipv30 --ip 10.30.0.10 nginx:alpine >/dev/null
  mkdir -p /home/learner/lab && docker inspect -f '{{.Id}}' v30web > /home/learner/lab/v30web.id
  sudo ip link del eth0.30
  docker restart v30web >/dev/null 2>&1
  true
checks:
  - name: the same v30web runs on ipv30 at 10.30.0.10
    run: '[ "$(docker inspect -f "{{.Id}}" v30web)" = "$(cat /home/learner/lab/v30web.id)" ] && docker inspect -f "{{.State.Status}} {{.NetworkSettings.Networks.ipv30.IPAddress}}" v30web'
    expect: running 10.30.0.10
  - name: eth0.30 is VLAN 30 again
    run: ip -d link show eth0.30 | grep -o 'vlan protocol 802.1Q id [0-9]*'
    expect: vlan protocol 802.1Q id 30
  - name: node2 reaches v30web over VLAN 30
    node: 2
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 10.30.0.10
    expect: "200"
    within: 10
solution: |
  sudo ip link add link eth0 name eth0.30 type vlan id 30
  sudo ip link set eth0.30 up
  docker network connect --ip 10.30.0.10 ipv30 v30web
  docker start v30web
```

## IPv6

### Addresses from Docker

`--ipv6` with a subnet and gateway, on VLAN 31:

```console runnable
$ docker network create -d ipvlan --ipv6 --subnet fd00:31::/64 --gateway fd00:31::1 -o parent=eth0.31 v6net
f5ece066fa2d98d5a5a9236541c8389daf6491bc851e485692e1fb541670e65f
$ docker network inspect -f '{{.EnableIPv4}} {{.EnableIPv6}} {{json .IPAM.Config}}' v6net
true true [{"Subnet":"fd00:31::/64","Gateway":"fd00:31::1"},{"Subnet":"172.18.0.0/16"}]
$ docker run -d --name s1 --network v6net alpine:3.22 sleep 1d
9b908689f80bc54103bbafdfc4c10e65cd63c7f0e47fe7fd67db9b68ee9a0d57
$ docker run -d --name s2 --network v6net alpine:3.22 sleep 1d
57d8669570e0beb304ec64de98b4021cb65638d9d223585f1d68bd3a37791390
$ docker exec s1 ip addr show eth0
201: eth0@if200: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UNKNOWN
    link/ether ee:d2:5f:b0:82:9e brd ff:ff:ff:ff:ff:ff
    inet 172.18.0.1/16 brd 172.18.255.255 scope global eth0
       valid_lft forever preferred_lft forever
    inet6 fd00:31::2/64 scope global flags 02
       valid_lft forever preferred_lft forever
    inet6 fe80::eed2:5f00:1b0:829e/64 scope link
       valid_lft forever preferred_lft forever
$ docker exec s2 ip addr show eth0
202: eth0@if200: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UNKNOWN
    link/ether ee:d2:5f:b0:82:9e brd ff:ff:ff:ff:ff:ff
    inet 172.18.0.2/16 brd 172.18.255.255 scope global eth0
       valid_lft forever preferred_lft forever
    inet6 fd00:31::3/64 scope global flags 02
       valid_lft forever preferred_lft forever
    inet6 fe80::eed2:5f00:2b0:829e/64 scope link
       valid_lft forever preferred_lft forever
$ docker exec s1 ip route
172.18.0.0/16 dev eth0 scope link  src 172.18.0.1
$ docker exec s1 ip -6 route
fd00:31::/64 dev eth0  metric 256
fe80::/64 dev eth0  metric 256
default via fd00:31::1 dev eth0  metric 1024
```

- IPv4 is on as well, with a subnet from the default pools and, with no IPv4 gateway, no IPv4 default route. Add `--ipv4=false` for an IPv6-only network (below).
- `fd00:31::2` and `::3`: `::1` is the gateway you named. `flags 02` is `IFA_F_NODAD`: Docker adds its addresses without duplicate address detection. The docs' output shows the same flag as `nodad`, the way iproute2 prints it.
- `default via fd00:31::1 metric 1024`: the IPv6 gateway you named.

The two link-local addresses differ, although both links have the same MAC address: `fe80::eed2:5f00:1b0:829e` and `fe80::eed2:5f00:2b0:829e`. The docs' example shows the second container's as `tentative dadfailed`, a duplicate. On kernel 6.12 each ipvlan link on a parent gets a 16-bit `dev_id` of its own, and the address uses it where the MAC-derived address normally has `ff:fe` (from the source, Linux `ipvlan_main.c` and `include/net/addrconf.h`):

```c
	/* Since L2 address is shared among all IPvlan slaves including
	 * master, use unique 16 bit dev-ids to differentiate among them.
	 * Assign IDs between 0x1 and 0xFFFE (used by the master) to each
	 * slave link [see addrconf_ifid_eui48()].
	 */
	err = ida_alloc_range(&port->ida, port->dev_id_start, 0xFFFD,
			      GFP_KERNEL);
	if (err < 0)
		err = ida_alloc_range(&port->ida, 0x1, port->dev_id_start - 1,
				      GFP_KERNEL);
	if (err < 0)
		goto unregister_netdev;
	dev->dev_id = err;

	/* Increment id-base to the next slot for the future assignment */
	port->dev_id_start = err + 1;
```

```c
	/*
	 * The zSeries OSA network cards can be shared among various
	 * OS instances, but the OSA cards have only one MAC address.
	 * This leads to duplicate address conflicts in conjunction
	 * with IPv6 if more than one instance uses the same card.
	 *
	 * The driver for these cards can deliver a unique 16-bit
	 * identifier for each instance sharing the same card.  It is
	 * placed instead of 0xFFFE in the interface identifier.  The
	 * "u" bit of the interface identifier is not inverted in this
	 * case.  Hence the resulting interface identifier has local
	 * scope according to RFC2373.
	 */

	addrconf_addr_eui48_base(eui, dev->dev_addr);

	if (dev->dev_id) {
		eui[3] = (dev->dev_id >> 8) & 0xFF;
		eui[4] = dev->dev_id & 0xFF;
	} else {
		eui[0] ^= 2;
	}
```

With MAC `ee:d2:5f:b0:82:9e`, the base is `ee d2 5f ff fe b0 82 9e`. The first link gets `dev_id` 1, so bytes 3 and 4 become `00 01`: `eed2:5f00:01b0:829e`. The second gets 2. The usual flip of the first byte, `ee` to `ec`, is skipped when there is a `dev_id`. The mechanism was written for mainframe network cards shared by several systems; ipvlan reuses it, and keeps `ff fe`, the `0xFFFE` in its comment, for the parent.

```console runnable
$ docker exec s2 ping -6 -c 2 s1
PING s1 (fd00:31::2): 56 data bytes
64 bytes from fd00:31::2: seq=0 ttl=64 time=0.220 ms
64 bytes from fd00:31::2: seq=1 ttl=64 time=0.136 ms

--- s1 ping statistics ---
2 packets transmitted, 2 packets received, 0% packet loss
round-trip min/avg/max = 0.136/0.178/0.220 ms
$ ssh node2 sudo ip link add link eth0 name eth0.31 type vlan id 31
$ ssh node2 sudo ip addr add fd00:31::99/64 dev eth0.31
$ ssh node2 sudo ip link set eth0.31 up
$ ssh node2 ping -c 2 fd00:31::2
PING fd00:31::2 (fd00:31::2) 56 data bytes
64 bytes from fd00:31::2: icmp_seq=1 ttl=64 time=0.172 ms
64 bytes from fd00:31::2: icmp_seq=2 ttl=64 time=0.241 ms

--- fd00:31::2 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1001ms
rtt min/avg/max/mdev = 0.172/0.206/0.241/0.035 ms
$ ssh node2 ip -6 neigh show dev eth0.31
fd00:31::2 lladdr ee:d2:5f:b0:82:9e REACHABLE
```

Containers find each other by name over IPv6, and node2 on VLAN 31 reaches s1 at node1's MAC address. The docs mention a possible bug when a fixed IPv6 address is reused; it doesn't happen here:

```console runnable
$ docker run --rm --network v6net --ip6 fd00:31::50 alpine:3.22 ip -6 addr show eth0 scope global
203: eth0@if200: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 state UNKNOWN
    inet6 fd00:31::50/64 scope global flags 02
       valid_lft forever preferred_lft forever
$ docker run --rm --network v6net --ip6 fd00:31::50 alpine:3.22 ip -6 addr show eth0 scope global
204: eth0@if200: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 state UNKNOWN
    inet6 fd00:31::50/64 scope global flags 02
       valid_lft forever preferred_lft forever
```

L3 mode, IPv6 with no subnet, and IPv6 only:

```console runnable
$ docker network create -d ipvlan -o ipvlan_mode=l3 --ipv6 --subnet 10.32.0.0/24 --subnet fd00:32::/64 -o parent=eth0.32 v6l3
ada6ec25bd4bd6cc9c3f6086dd468b8f82fdc8a76c4bacfc0adbdf3280fdeeb5
$ docker run --rm --network v6l3 alpine:3.22 sh -c 'ip addr show eth0; ip -6 route'
206: eth0@if205: <BROADCAST,MULTICAST,NOARP,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UNKNOWN
    link/ether ee:d2:5f:b0:82:9e brd ff:ff:ff:ff:ff:ff
    inet 10.32.0.1/24 brd 10.32.0.255 scope global eth0
       valid_lft forever preferred_lft forever
    inet6 fd00:32::1/64 scope global flags 02
       valid_lft forever preferred_lft forever
    inet6 fe80::eed2:5f00:1b0:829e/64 scope link tentative
       valid_lft forever preferred_lft forever
fd00:32::/64 dev eth0  metric 256
fe80::/64 dev eth0  metric 256
default dev eth0  metric 1024
$ docker network create -d ipvlan --ipv6 -o parent=eth0.33 auto6
6679520c3c97ec70135a75da8749f8d7ef297b695469e09adf50e757c3becf5d
$ docker network inspect -f '{{json .IPAM.Config}}' auto6
[{"Subnet":"172.20.0.0/16"},{"Subnet":"fd01:ecc:1d20::/64"}]
$ docker network create -d ipvlan --ipv4=false --ipv6 --subnet fd00:34::/64 -o parent=eth0.34 only6
83207748e4723186603438215e03af54a98ef33e93180ac03aa5b7e6ac432e7b
$ docker run --rm --network only6 alpine:3.22 ip addr show eth0
209: eth0@if208: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UNKNOWN
    link/ether ee:d2:5f:b0:82:9e brd ff:ff:ff:ff:ff:ff
    inet6 fd00:34::1/64 scope global flags 02
       valid_lft forever preferred_lft forever
    inet6 fe80::eed2:5f00:1b0:829e/64 scope link tentative
       valid_lft forever preferred_lft forever
$ docker network rm v6l3 auto6 only6
v6l3
auto6
only6
```

- L3: `default dev eth0 metric 1024`, the IPv6 twin of the IPv4 route. The link-local address is still `tentative`: the container printed it right after starting, before detection finished. Docker's own address skips detection.
- With `--ipv6` and no subnets, both come from Docker's default pools: `172.20.0.0/16` (`172.18.0.0/16` is v6net's, `172.19.0.0/16` the sandbox LAN's) and a `/64` in `fd00::/8`.
- `--ipv4=false` leaves no `inet` line at all.

### Addresses from a router (SLAAC)

On an IPv4-only ipvlan network, the container's interface has IPv6 turned off entirely:

```console runnable
$ docker network create -d ipvlan --subnet 10.35.0.0/24 -o parent=eth0.35 v4only
f1fe958d3979769ffc17f9abde6f5f9a0f0c20f9697b3e73208f46d96982ba9d
$ docker run --rm --network v4only alpine:3.22 sh -c 'sysctl net.ipv6.conf.eth0.disable_ipv6; ip -6 addr show eth0'
net.ipv6.conf.eth0.disable_ipv6 = 1
```

The docs show how to let a router on the LAN assign IPv6 addresses instead, with stateless address autoconfiguration: turn IPv6 back on for that one interface when you connect the container (from the docs):

> When an `ipvlan` network has no IPv6 subnet, Docker disables IPv6 on the container's interface, so it can't accept the router advertisements that SLAAC relies on. To re-enable IPv6 on the interface, set its `disable_ipv6` sysctl to `0` when you connect the container to the network

node2 plays the router: it joins VLAN 35 and runs radvd, which advertises the prefix `2001:db8:35::/64` every few seconds:

```console runnable
$ ssh node2 'sudo apt-get update -qq && sudo apt-get install -y -qq radvd >/dev/null 2>&1'; ssh node2 radvd --version | head -1
Version: 2.20
$ ssh node2 sudo ip link add link eth0 name eth0.35 type vlan id 35
$ ssh node2 sudo ip link set eth0.35 up
$ ssh node2 sudo ip addr add 2001:db8:35::1/64 dev eth0.35
$ ssh node2 cat ~/radvd.conf
interface eth0.35 {
  AdvSendAdvert on;
  MinRtrAdvInterval 3;
  MaxRtrAdvInterval 4;
  prefix 2001:db8:35::/64 {
    AdvOnLink on;
    AdvAutonomous on;
  };
};
$ ssh node2 sudo sysctl -w net.ipv6.conf.all.forwarding=1
net.ipv6.conf.all.forwarding = 1
$ ssh node2 sudo radvd -C ~/radvd.conf -p ~/radvd.pid -m logfile -l ~/radvd.log
```

- `AdvSendAdvert on` sends advertisements, every 3 to 4 seconds here instead of radvd's default of minutes.
- `AdvOnLink on`: the prefix is on this link. `AdvAutonomous on`: hosts may build addresses in it themselves.
- The capture turned on IPv6 forwarding on node2, as a router has it, and turned it off again at the end.

Then the docs' command. `IFNAME` is replaced with the container's interface name on this network:

```console runnable
$ docker run -d --name slaac1 alpine:3.22 sleep 1d
444f2e34ea763523272816471bff81321c3c1d2bfb7fcb47330cf754b66301d4
$ docker network connect --driver-opt=com.docker.network.endpoint.sysctls=net.ipv6.conf.IFNAME.disable_ipv6=0 v4only slaac1
$ docker run -d --name slaac2 alpine:3.22 sleep 1d
77e10e4ad2392ed95c50aa5d563ca7e5bbf3e8008afd4bd54495850050cbbbcf
$ docker network connect --driver-opt=com.docker.network.endpoint.sysctls=net.ipv6.conf.IFNAME.disable_ipv6=0 v4only slaac2
$ docker exec slaac1 ip -6 addr show eth1
213: eth1@if210: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 state UNKNOWN
    inet6 2001:db8:35:0:eed2:5f00:1b0:829e/64 scope global dynamic flags 100
       valid_lft 86398sec preferred_lft 14398sec
    inet6 fe80::eed2:5f00:1b0:829e/64 scope link
       valid_lft forever preferred_lft forever
$ docker exec slaac2 ip -6 addr show eth1
215: eth1@if210: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 state UNKNOWN
    inet6 2001:db8:35:0:eed2:5f00:2b0:829e/64 scope global dynamic flags 100
       valid_lft 86398sec preferred_lft 14398sec
    inet6 fe80::eed2:5f00:2b0:829e/64 scope link
       valid_lft forever preferred_lft forever
$ docker exec slaac1 ip -6 route
2001:db8:35::/64 dev eth1  metric 256  expires 0sec
fe80::/64 dev eth1  metric 256
default via fe80::e033:9dff:fe98:b389 dev eth1  metric 1024  expires 0sec
```

- The containers started on the default bridge (`eth0`), so the ipvlan interface is `eth1`.
- `2001:db8:35:0:eed2:5f00:1b0:829e`: the router's prefix plus the same `dev_id` interface ID as the link-local address, so the two containers differ.
- `dynamic`: the address has lifetimes, `86398sec` and `14398sec`, counting down from radvd's defaults of a day and four hours. `flags 100` is `IFA_F_MANAGETEMPADDR`: the kernel may make temporary privacy addresses from it.
- The default route is `via fe80::e033:9dff:fe98:b389`, node2's link-local address: its MAC `e2:33:9d:98:b3:89` with `ff:fe` in the middle and `e2` flipped to `e0`, the usual form without a `dev_id`. `expires` marks the routes that came from the advertisements.

To set two sysctls, the reference says to quote the whole value (from the reference):

> To set more than one `sysctl` for an interface, quote the whole value of the `driver-opt` field, remembering to escape the quotes for the shell if necessary.

The quotes must reach Docker. Quotes the shell removes don't count:

```console runnable
$ docker run -d --name slaac3 alpine:3.22 sleep 1d
5a5ea4942356056b77f790f589730185c30a43f2123eac3b99d8a0e025f61747
$ docker network connect --driver-opt="com.docker.network.endpoint.sysctls=net.ipv6.conf.IFNAME.addr_gen_mode=3,net.ipv6.conf.IFNAME.disable_ipv6=0" v4only slaac3
$ docker exec slaac3 ip -6 addr show eth1
$ docker inspect -f '{{json .NetworkSettings.Networks.v4only.DriverOpts}}' slaac3
{"com.docker.network.endpoint.sysctls":"net.ipv6.conf.IFNAME.addr_gen_mode=3","net.ipv6.conf.IFNAME.disable_ipv6":"0"}
$ docker network inspect -f '{{range .Containers}}{{.Name}} {{.IPv4Address}} [{{.IPv6Address}}] {{end}}' v4only
slaac1 10.35.0.1/24 [invalid Prefix] slaac3 10.35.0.3/24 [invalid Prefix] slaac2 10.35.0.2/24 [invalid Prefix]
```

`--driver-opt` is a comma-separated list, parsed like a CSV line, so the value split in two at the comma: the second sysctl became a driver option of its own, `net.ipv6.conf.IFNAME.disable_ipv6: "0"`, which nothing reads, and IPv6 stayed off. The network's view has no IPv6 address for any of them, since Docker didn't assign one; the empty value prints as `invalid Prefix`.

```go
	flags.StringSliceVar(&options.driverOpts, "driver-opt", []string{}, "driver options for the network")
```

With the quotes escaped, as the reference shows, the shell passes them on and the CSV parser keeps the value whole:

```console runnable
$ docker network disconnect v4only slaac3
$ docker network connect --driver-opt=\"com.docker.network.endpoint.sysctls=net.ipv6.conf.IFNAME.addr_gen_mode=3,net.ipv6.conf.IFNAME.disable_ipv6=0\" v4only slaac3
$ docker inspect -f '{{json .NetworkSettings.Networks.v4only.DriverOpts}}' slaac3
{"com.docker.network.endpoint.sysctls":"net.ipv6.conf.IFNAME.addr_gen_mode=3,net.ipv6.conf.IFNAME.disable_ipv6=0"}
$ docker exec slaac3 ip -6 addr show eth1
218: eth1@if210: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 state UNKNOWN
    inet6 2001:db8:35:0:b510:5066:b2fc:73b9/64 scope global dynamic flags 900
       valid_lft 86399sec preferred_lft 14399sec
    inet6 fe80::fdc9:4e0e:1f4e:b34a/64 scope link flags 800
       valid_lft forever preferred_lft forever
$ docker exec slaac3 sysctl net.ipv6.conf.eth1.addr_gen_mode net.ipv6.conf.eth1.disable_ipv6
net.ipv6.conf.eth1.addr_gen_mode = 3
net.ipv6.conf.eth1.disable_ipv6 = 0
```

`addr_gen_mode` 3 builds interface IDs with the stable-privacy method from a random secret instead of from the MAC address: both addresses look random, and `flags 800` is `IFA_F_STABLE_PRIVACY` (`900` adds `MANAGETEMPADDR`):

```c
#define IFA_F_SECONDARY		0x01
#define IFA_F_TEMPORARY		IFA_F_SECONDARY

#define	IFA_F_NODAD		0x02
#define IFA_F_OPTIMISTIC	0x04
#define IFA_F_DADFAILED		0x08
#define	IFA_F_HOMEADDRESS	0x10
#define IFA_F_DEPRECATED	0x20
#define IFA_F_TENTATIVE		0x40
#define IFA_F_PERMANENT		0x80
#define IFA_F_MANAGETEMPADDR	0x100
#define IFA_F_NOPREFIXROUTE	0x200
#define IFA_F_MCAUTOJOIN	0x400
#define IFA_F_STABLE_PRIVACY	0x800
```

From node2, the router:

```console runnable
$ ssh node2 ping -c 2 2001:db8:35:0:eed2:5f00:1b0:829e
PING 2001:db8:35:0:eed2:5f00:1b0:829e (2001:db8:35:0:eed2:5f00:1b0:829e) 56 data bytes
64 bytes from 2001:db8:35:0:eed2:5f00:1b0:829e: icmp_seq=1 ttl=64 time=0.134 ms
64 bytes from 2001:db8:35:0:eed2:5f00:1b0:829e: icmp_seq=2 ttl=64 time=0.090 ms

--- 2001:db8:35:0:eed2:5f00:1b0:829e ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1001ms
rtt min/avg/max/mdev = 0.090/0.112/0.134/0.022 ms
$ ssh node2 ip -6 neigh show dev eth0.35
fe80::fdc9:4e0e:1f4e:b34a lladdr ee:d2:5f:b0:82:9e REACHABLE
fe80::e033:9dff:fe98:b389 lladdr e2:33:9d:98:b3:89 router STALE
2001:db8:35:0:eed2:5f00:1b0:829e lladdr ee:d2:5f:b0:82:9e REACHABLE
fe80::eed2:5f00:2b0:829e lladdr ee:d2:5f:b0:82:9e REACHABLE
fe80::ecd2:5fff:feb0:829e lladdr ee:d2:5f:b0:82:9e REACHABLE
fe80::eed2:5f00:1b0:829e lladdr ee:d2:5f:b0:82:9e REACHABLE
```

Every container address, and the address of node1's own `eth0.35`, `fe80::ecd2:5fff:feb0:829e` (the usual form, with `ff:fe` and `ee` flipped to `ec`), sits at node1's MAC. The `router` line is node2's own address: the sandbox's LAN returned node2's advertisements to it, as it returned node1's frames earlier. Clean up:

```console runnable
$ docker rm -f -v s1 s2 slaac1 slaac2 slaac3
s1
s2
slaac1
slaac2
slaac3
$ docker network rm v6net v4only
v6net
v4only
$ ssh node2 'sudo kill $(cat ~/radvd.pid); sudo ip link del eth0.31; sudo ip link del eth0.35; sudo sysctl -w net.ipv6.conf.all.forwarding=0'
net.ipv6.conf.all.forwarding = 0
```

```quiz
id: driver-opt-split
question: "`docker network connect --driver-opt=\"com.docker.network.endpoint.sysctls=net.ipv6.conf.IFNAME.addr_gen_mode=3,net.ipv6.conf.IFNAME.disable_ipv6=0\" lan app`, typed with plain double quotes in bash. Which sysctls are set?"
options:
  - text: "Only `addr_gen_mode`: the value is split at the comma, and `disable_ipv6=0` becomes a driver option nobody reads"
    correct: true
  - text: "Both"
    why: "bash removes the quotes, and `--driver-opt` splits its value like a CSV line."
  - text: "Neither: the command fails"
    why: "The command succeeds; DriverOpts shows two keys."
  - text: "Only `disable_ipv6`"
    why: "The first part keeps the `com.docker.network.endpoint.sysctls` key; the second loses it."
explain: "Escape the quotes (`\\\"…\\\"`) or wrap the whole option in single quotes so the literal double quotes reach the CLI."
```

```quiz
id: ipv6-dev-id
question: "Two containers on the same ipvlan parent, MAC `ee:d2:5f:b0:82:9e`, get the link-local addresses `fe80::eed2:5f00:1b0:829e` and `fe80::eed2:5f00:2b0:829e`. Where do the 1 and 2 come from?"
options:
  - text: "The kernel gives each ipvlan link on a parent a 16-bit dev_id, and it replaces ff:fe in the MAC-derived address"
    correct: true
  - text: "Docker numbers its containers"
    why: "Docker doesn't set link-local addresses."
  - text: "Duplicate address detection renumbered the second one"
    why: "Detection only marks duplicates as dadfailed; it never changes an address."
  - text: "They are random"
    why: "Random interface IDs come from addr_gen_mode 2 or 3, and look nothing like the MAC."
explain: "That is why ipvlan containers sharing a MAC don't collide on IPv6, and why their SLAAC addresses differ too."
```

```command
id: slaac-connect
question: "Connect the running container `app` to the ipvlan network `lan`, turning IPv6 on for its interface on that network so it can take a router's SLAAC address."
accept:
  - docker network connect --driver-opt=com.docker.network.endpoint.sysctls=net.ipv6.conf.IFNAME.disable_ipv6=0 lan app
  - docker network connect --driver-opt com.docker.network.endpoint.sysctls=net.ipv6.conf.IFNAME.disable_ipv6=0 lan app
pattern: '^docker network connect --driver-opt[ =]([''"]?)com\.docker\.network\.endpoint\.sysctls=net\.ipv6\.conf\.IFNAME\.disable_ipv6=0\1 lan app$'
placeholder: docker network connect …
```

## In Compose

The network's `driver`, `driver_opts` and `ipam` keys map to the same options. In a folder called `shop`:

```console runnable
$ cat compose.yaml
services:
  web:
    image: nginx:alpine
    networks:
      routed:
        ipv4_address: 10.60.0.10
networks:
  routed:
    driver: ipvlan
    driver_opts:
      parent: eth0
      ipvlan_mode: l3
    ipam:
      config:
        - subnet: 10.60.0.0/24
$ docker compose up -d
 Network shop_routed Creating
 Network shop_routed Creating
 Network shop_routed Created
 Network shop_routed Created
 Container shop-web-1 Creating
 Container shop-web-1 Created
 Container shop-web-1 Starting
 Container shop-web-1 Started
$ docker network inspect -f '{{.Name}} {{.Driver}} {{.Options}} {{json .IPAM.Config}} {{json .Labels}}' shop_routed
shop_routed ipvlan map[ipvlan_mode:l3 parent:eth0] [{"Subnet":"10.60.0.0/24"}] {"com.docker.compose.config-hash":"05d4a75b42464943d2e596d75bb11d56a1976a49efdb79fedd1a402acd56e303","com.docker.compose.network":"routed","com.docker.compose.project":"shop","com.docker.compose.version":"5.5.1"}
$ docker compose exec web ip route
default dev eth0 scope link
10.60.0.0/24 dev eth0 scope link  src 10.60.0.10
$ ssh node2 sudo ip route add 10.60.0.0/24 via 172.19.0.3
$ ssh node2 curl -sI 10.60.0.10 | head -1
HTTP/1.1 200 OK
$ docker compose down
 Container shop-web-1 Stopping
 Container shop-web-1 Stopped
 Container shop-web-1 Removing
 Container shop-web-1 Removed
 Network shop_routed Removing
 Network shop_routed Removed
$ ip -d link show type ipvlan; docker network ls --format '{{.Name}} {{.Driver}}'
bridge bridge
host host
none null
$ ssh node2 sudo ip route del 10.60.0.0/24
```

- The network is `shop_routed`: the project name, from the folder, then the network's key.
- Compose 5.5.1 printed each network line twice; one network was created, as the inspect shows.
- The labels mark the network as Compose's: its project, its key in the file, the Compose version and a hash of its configuration.
- `ipv4_address` is the Compose form of `--ip`.
- `down` removes the container and the network.

## Choosing a driver and a mode

| | ipvlan L2 | ipvlan L3 | ipvlan L3S |
| --- | --- | --- | --- |
| Container links | ARP on | `NOARP` | `NOARP` |
| Container addresses | on the parent's LAN | a subnet of their own | a subnet of their own |
| Default route | `via` the `--gateway`, none without one | `default dev eth0`, `--gateway` ignored | `default dev eth0` |
| Other machines need | nothing | a route to the subnet via the node | a route to the subnet via the node |
| Broadcast and multicast | yes | no | no |
| The node's INPUT rules and connection tracking | not applied | not applied | applied |
| The node reaches its containers | only if the LAN returns frames, or through an L2 shim | through an L3 shim | through an L3S shim |

Against macvlan: macvlan gives each container a MAC address of its own, so the LAN sees separate machines, and DHCP and MAC-based rules can tell them apart. Choose ipvlan when the network accepts only one MAC address per port, in clouds, on Wi-Fi, behind port security, or when many containers would overflow the card's MAC filter. Choose L3 or L3S when you can route a subnet to the node and want no broadcast traffic, and L3S when the node's firewall must apply.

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

```command
id: mode-check
question: "From the node, show the details of the `eth0` link inside the container `web`, including its ipvlan mode and flag, using nsenter and the node's `ip`."
accept:
  - "nsenter -t $(docker inspect -f '{{.State.Pid}}' web) -n ip -d link show eth0"
  - "sudo nsenter -t $(docker inspect -f '{{.State.Pid}}' web) -n ip -d link show eth0"
pattern: '^(?:sudo )?nsenter -t \$\(docker (container )?inspect (-f|--format)[ =]([''"])\{\{ ?\.State\.Pid ?\}\}\3 web\) -n ip -d(etails)? l(ink)? show (dev )?eth0$'
placeholder: nsenter -t …
```

```mistakes Common mistakes
- **Trusting the docs' default gateway.** Without `--gateway`, an L2 network's containers get no default route, and one can even take the router's `.1` address.
- **Expecting `--internal` to cut containers off the LAN.** With a parent, it only removes the default route. Only an empty parent gives a dummy link.
- **A shim without a mode.** `ip link add … type ipvlan` makes an L3 link and switches every link on the parent, containers included. Give it the containers' mode.
- **Testing from the node itself.** Whether the node reaches its own containers depends on the LAN returning frames; test from another machine, or add a shim.
- **A second network on the same parent.** One ipvlan network per parent; macvlan on it fails when a container starts. Use VLAN sub-interfaces or several subnets on one network.
- **Expecting L3 containers to be on the LAN.** Nothing knows their subnet until a router, or each machine, has a route to it through the node.
- **Filtering L2 or L3 traffic in the node's INPUT chain.** It never sees it. Use L3S.
- **Deleting a VLAN parent under a container.** The failed start empties the container's network list; reconnect it with `docker network connect --ip`.
- **Passing `-p` or `--mac-address`.** Ports are ignored with a warning in the daemon's log, and MAC addresses are refused.
- **Two sysctls in one `--driver-opt` with shell-only quotes.** The value is split at the comma; escape the quotes.
```
