---
id: macvlan
title: macvlan in bridge, private, vepa and passthru modes
summary: "A bridge network hides containers behind their node. macvlan does the opposite: every container gets a MAC address of its own on the node's interface and shows up on the LAN as one more machine. Put containers on the sandbox LAN and watch node2 and a packet capture tell them apart, find out when the node can reach its own containers and give it a shim in the right mode, then work through every default and error: the missing gateway and the default route it wins, several networks on one parent, a MAC address that changes at every start and how to pin it, the dummy parent and what `--internal` really changes. Then try all four modes, carry containers on VLANs and lose a VLAN parent under a running container, run IPv6 with Docker's addresses and with a router's, stretch one network across a swarm with a range per node, and declare it all in Compose."
minutes: 55
objectives:
  - Create a macvlan network on the LAN, read its inspect output and the container's link, and show that every container has a MAC address of its own and no NAT
  - Predict when the node can reach its own macvlan containers, and give it a path with a shim in bridge mode or a second network with the right gateway priority
  - Predict macvlan's defaults and errors, including the missing gateway, several networks per parent, random MAC addresses, the dummy parent and `--internal`
  - Choose between the bridge, private, vepa and passthru modes, and carry containers on 802.1Q VLANs, including after the VLAN link disappears
  - Give containers IPv6 addresses from Docker or from a router with a stable MAC address, and build a swarm-scoped macvlan network from per-node configuration networks and in Compose
sources:
  - title: Macvlan network driver
    url: https://docs.docker.com/engine/network/drivers/macvlan/
  - title: "docker network create: swarm networks with local scope drivers"
    url: https://docs.docker.com/reference/cli/docker/network/create/#swarm-networks-with-local-scope-drivers
  - title: "docker network connect: set sysctls for a container's interface"
    url: https://docs.docker.com/reference/cli/docker/network/connect/#sysctl
resources:
  - title: "ip-link(8)"
    url: https://man7.org/linux/man-pages/man8/ip-link.8.html
    kind: reference
    note: "Creating macvlan and VLAN links by hand: the private, vepa, bridge and passthru modes quoted in this lesson."
  - title: "Moby docker-v29.8.1: the macvlan driver"
    url: https://github.com/moby/moby/tree/docker-v29.8.1/daemon/libnetwork/drivers/macvlan
    kind: reference
    note: "parseNetworkOptions, createNetwork, GetSkipGwAlloc, CreateEndpoint, Join and the VLAN and dummy helpers quoted in this lesson."
  - title: "Linux v6.12: drivers/net/macvlan.c"
    url: https://github.com/torvalds/linux/blob/v6.12/drivers/net/macvlan.c
    kind: reference
    note: "macvlan_open, macvlan_queue_xmit, macvlan_handle_frame and macvlan_common_newlink: the default mode, the private and passthru rules and the parent's MAC address."
  - title: "Introduction to Linux interfaces for virtual networking (Red Hat)"
    url: https://developers.redhat.com/blog/2018/10/22/introduction-to-linux-interfaces-for-virtual-networking
    kind: article
    note: "macvlan's modes, and how ipvlan and VLAN links compare, with diagrams."
  - title: "radvd.conf(5)"
    url: https://manpages.debian.org/stable/radvd/radvd.conf.5.en.html
    kind: reference
    note: "The router advertisement daemon used for the SLAAC example."
---

Every example below ran on the sandbox's two nodes: Docker 29.8.1 on Ubuntu 26.04, kernel 6.12.76-linuxkit. Commands run on node1 unless they start with `ssh node2`. Both nodes sit on the sandbox LAN `172.19.0.0/16`: node1 is `172.19.0.3`, node2 is `172.19.0.4`, and `172.19.0.1` is the LAN's gateway. Addresses and MAC addresses in your sandbox will differ.

## Machines of their own

On a bridge network, the outside world sees one machine: the node. Containers hide behind its address, and only published ports come through. The docs describe who wants the opposite (from the docs):

> Some applications, especially legacy applications or applications which monitor network traffic, expect to be directly connected to the physical network. In this type of situation, you can use the `macvlan` network driver to assign a MAC address to each container's virtual network interface, making it appear to be a physical network interface directly connected to the physical network. In this case, you need to designate a physical interface on your Docker host to use for the Macvlan, as well as the subnet and gateway of the network.

The interface you designate is the **parent**. Each container gets a macvlan link on it, with a MAC address of its own and an address on the LAN, so switches, routers and other machines see it as one more machine.

```diagram macvlan-lan
node2 and the gateway see lanweb and lanb as machines of their own, one hop away.
```

The docs' requirements (from the docs):

> - The macvlan driver only works on Linux hosts. It is not supported on Docker Desktop for Mac or Windows, or Docker Engine on Windows.
> - Most cloud providers block macvlan networking. You may need physical access to your networking equipment.
> - Requires at least Linux kernel version 3.9 (version 4.0 or later is recommended).
> - The macvlan driver is not supported in rootless mode.

And their considerations (from the docs):

> - You may unintentionally degrade your network due to IP address exhaustion or to "VLAN spread", a situation that occurs when you have an inappropriately large number of unique MAC addresses in your network.
> - Your networking equipment needs to be able to handle "promiscuous mode", where one physical interface can be assigned multiple MAC addresses.
> - If your application can work using a bridge (on a single Docker host) or overlay (to communicate across multiple Docker hosts), these solutions may be better in the long term.
> - Containers attached to a macvlan network cannot communicate with the host directly, this is a restriction in the Linux kernel. If you need communication between the host and the containers, you can connect the containers to a bridge network as well as the macvlan. It is also possible to create a macvlan interface on the host with the same parent interface, and assign it an IP address in the Docker network's subnet.

Each of these comes back below with real output: promiscuous mode on node1's `eth0`, the node reaching (or not reaching) its own containers, and both of the fixes the last point names.

The driver takes two options with `-o` (from the docs):

| Option | Default | Description |
| --- | --- | --- |
| `macvlan_mode` | `bridge` | Sets the Macvlan mode. Can be one of: `bridge`, `vepa`, `passthru`, `private` |
| `parent` | | Specifies the parent interface to use. |

They are the driver's only two option names (from the source, `macvlan.go`):

```go
const (
	containerVethPrefix = "eth"
	vethPrefix          = "veth"
	vethLen             = len(vethPrefix) + 7
	NetworkType         = "macvlan"      // driver type name
	modePrivate         = "private"      // macvlan mode private
	modeVepa            = "vepa"         // macvlan mode vepa
	modeBridge          = "bridge"       // macvlan mode bridge
	modePassthru        = "passthru"     // macvlan mode passthrough
	parentOpt           = "parent"       // parent interface -o parent
	driverModeOpt       = "macvlan_mode" // macvlan mode ux opt suffix
)
```

`containerVethPrefix` and `vethPrefix` are naming details you'll see below: the link is made under a temporary `veth…` name and renamed `eth0`, `eth1` and so on inside the container.

The Engine's network plugins, and the kernel:

```console runnable
$ uname -r
6.12.76-linuxkit
$ docker info --format '{{.Plugins.Network}}'
[bridge host ipvlan macvlan null overlay]
```

## A network on the LAN

Start with the two nodes: node1's address and MAC address, node2's MAC address, and whether node1's `eth0` is in promiscuous mode:

```console runnable
$ ip -4 addr show eth0
11: eth0@if151: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default  link-netnsid 0
    inet 172.19.0.3/16 brd 172.19.255.255 scope global eth0
       valid_lft forever preferred_lft forever
$ cat /sys/class/net/eth0/address
22:29:85:91:70:21
$ ssh node2 cat /sys/class/net/eth0/address
d2:9b:47:e7:4f:46
$ ip -d link show eth0 | grep -o 'promiscuity [0-9]*'
promiscuity 0
$ sandbox-lan
SUBNET=172.19.0.0/16
GATEWAY=172.19.0.1
RANGE=172.19.254.0/24
```

- `11: eth0@if151`: node1's `eth0` is interface number 11. node1 is itself a container, so its `eth0` is one end of a veth pair whose other end, number 151, is on the Docker that runs the sandbox.
- `promiscuity 0`: the interface only accepts frames addressed to its own MAC address, broadcasts and the multicast groups it joined.
- `sandbox-lan` is the sandbox's helper. On a real network you would ask whoever runs it for the subnet, the gateway and a free range. `sandbox-lan` prints the LAN's subnet and gateway, and `RANGE`, a /24 the sandbox keeps free so that Docker's addresses can't collide with the LAN's own. It prints shell assignments, so `eval "$(sandbox-lan)"` puts them in variables.

A macvlan network uses the LAN's own subnet and gateway, with `--ip-range` limiting which addresses Docker hands out:

```console runnable
$ eval "$(sandbox-lan)"; docker network create -d macvlan --subnet "$SUBNET" --gateway "$GATEWAY" --ip-range "$RANGE" -o parent=eth0 lan
9adf6dec4102ae2beb64039fce0f043e3443882bf97565cd0bd5856d6d6cd1df
$ docker network inspect lan
[
    {
        "Name": "lan",
        "Id": "9adf6dec4102ae2beb64039fce0f043e3443882bf97565cd0bd5856d6d6cd1df",
        "Created": "2026-09-30T21:00:51.145890167Z",
        "Scope": "local",
        "Driver": "macvlan",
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
$ docker network ls -f driver=macvlan
NETWORK ID     NAME      DRIVER    SCOPE
9adf6dec4102   lan       macvlan   local
```

| Field | Value | Meaning |
| --- | --- | --- |
| `Driver` | `macvlan` | |
| `Scope` | `local` | The network exists on this node only. node2 knows nothing about it; it reaches the containers as machines on the LAN. (A swarm-scoped macvlan network is at the end of the lesson.) |
| `IPAM.Config` | subnet, range, gateway | Exactly what you gave. `Gateway` is there because you named one: macvlan never picks a gateway itself (see *Defaults, limits and errors*). |
| `Internal` | `false` | Containers get a default route through the gateway. |
| `Options` | `parent: eth0` | Only the options you passed. `macvlan_mode` isn't listed when you leave it at `bridge`. |
| `Containers` | `{}` | No container yet. |
| `Status.IPAM` | 3 in use, 256 available | In use: the subnet's own address `172.19.0.0`, its broadcast address `172.19.255.255` and the gateway you named. Available: the 256 addresses of the range. |

Docker's addresses and the LAN's DHCP server don't know about each other. Give Docker a range the DHCP server never hands out, or two machines will end up with the same address.

Creating the network doesn't touch the parent:

```console runnable
$ ip -d link show eth0 | grep -o 'promiscuity [0-9]*'
promiscuity 0
```

Run a container and look at its interface and routes:

```console runnable
$ docker run -d --name lanweb --network lan nginx:alpine
934b2dda33d21617ca2423f98df9f78fdba58fcf036b820ba2ae1ec9261c1e46
$ docker exec lanweb ip addr show eth0
36: eth0@if11: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UP
    link/ether e6:da:0f:41:bd:53 brd ff:ff:ff:ff:ff:ff
    inet 172.19.254.0/16 brd 172.19.255.255 scope global eth0
       valid_lft forever preferred_lft forever
$ docker exec lanweb ip route
default via 172.19.0.1 dev eth0
172.19.0.0/16 dev eth0 scope link  src 172.19.254.0
```

- `link/ether e6:da:0f:41:bd:53`: a MAC address of the container's own, not node1's `22:29:85:91:70:21`. The docs' example output shows `02:42:ac:10:56:02`, a MAC address built from the container's IP address, which older releases used. Docker 29 generates a random one (see *MAC addresses* below).
- `eth0@if11`: the link's parent is interface number 11, node1's `eth0`.
- `M-DOWN` is noise from BusyBox's `ip`: it looks up interface 11 in the container's own namespace, where it doesn't exist.
- `172.19.254.0/16`: the first address of the range. It ends in `.0`, which is fine: in a /16, only `172.19.0.0` is the subnet's own address.
- `default via 172.19.0.1`: the gateway you named, the LAN's real router.

Now look at node1's `eth0` again:

```console runnable
$ ip -d link show eth0 | grep -o 'promiscuity [0-9]*'
promiscuity 1
$ ip -d link show eth0
11: eth0@if151: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default
    link/ether 22:29:85:91:70:21 brd ff:ff:ff:ff:ff:ff link-netnsid 0 promiscuity 1 allmulti 0 minmtu 68 maxmtu 65535
    veth addrgenmode eui64 numtxqueues 4 numrxqueues 4 gso_max_size 65536 gso_max_segs 65535 tso_max_size 524280 tso_max_segs 65535 gro_max_size 65536 gso_ipv4_max_size 65536 gro_ipv4_max_size 65536
```

`promiscuity 1`: starting the container, not creating the network, put the parent into promiscuous mode. When a macvlan link comes up, the kernel adds its MAC address to the parent's list of unicast addresses (from the source: kernel, `drivers/net/macvlan.c`):

```c
static int macvlan_open(struct net_device *dev)
{
	struct macvlan_dev *vlan = netdev_priv(dev);
	struct net_device *lowerdev = vlan->lowerdev;
	int err;

	if (macvlan_passthru(vlan->port)) {
		if (!(vlan->flags & MACVLAN_FLAG_NOPROMISC)) {
			err = dev_set_promiscuity(lowerdev, 1);
			if (err < 0)
				goto out;
		}
		goto hash_add;
	}

	err = -EADDRINUSE;
	if (macvlan_addr_busy(vlan->port, dev->dev_addr))
		goto out;

	/* Attempt to populate accel_priv which is used to offload the L2
	 * forwarding requests for unicast packets.
	 */
	if (lowerdev->features & NETIF_F_HW_L2FW_DOFFLOAD)
		vlan->accel_priv =
		      lowerdev->netdev_ops->ndo_dfwd_add_station(lowerdev, dev);

	/* If earlier attempt to offload failed, or accel_priv is not
	 * populated we must add the unicast address to the lower device.
	 */
	if (IS_ERR_OR_NULL(vlan->accel_priv)) {
		vlan->accel_priv = NULL;
		err = dev_uc_add(lowerdev, dev->dev_addr);
		if (err < 0)
			goto out;
	}
```

- `macvlan_addr_busy` refuses a MAC address the parent or another macvlan link on it already has, with `EADDRINUSE`. You'll meet it as "address already in use".
- `ndo_dfwd_add_station` is for cards that can forward to macvlan links in hardware. A veth can't, so the code falls through to `dev_uc_add`.
- `dev_uc_add` adds the link's MAC address to the parent's unicast list. A card with a unicast filter programs the address into it and stays out of promiscuous mode, until the list outgrows the filter. A device without one, like node1's veth, is switched to promiscuous mode instead, once for the whole list. That is the "promiscuous mode" in the docs' considerations, and why the switch sees frames for many MAC addresses behind one port.

The rest of the line: `veth` is the parent's own type, `minmtu 68 maxmtu 65535` its MTU limits, and the `gso`, `tso` and `gro` values its segmentation offload sizes. None of them change for macvlan.

The container's link, seen with node1's own `ip` (iproute2) inside the container's network namespace (entering it is root's, so `nsenter` runs with `sudo`):

```console runnable
$ sudo nsenter -t $(docker inspect -f '{{.State.Pid}}' lanweb) -n ip -d link show eth0
36: eth0@if11: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default
    link/ether e6:da:0f:41:bd:53 brd ff:ff:ff:ff:ff:ff link-netnsid 0 promiscuity 0 allmulti 0 minmtu 68 maxmtu 65535
    macvlan mode bridge bcqueuelen 1000 usedbcqueuelen 1000 addrgenmode eui64 numtxqueues 1 numrxqueues 1 gso_max_size 65536 gso_max_segs 65535 tso_max_size 524280 tso_max_segs 65535 gro_max_size 65536 gso_ipv4_max_size 65536 gro_ipv4_max_size 65536
$ ip -d link show type macvlan
```

- `nsenter -t PID -n` runs the command in the network namespace of process PID, the container's main process. It shows `link-netnsid 0` instead of `M-DOWN`: interface 11 is in another namespace.
- `macvlan mode bridge`: the kernel's view of the link, in Docker's default mode.
- `bcqueuelen 1000 usedbcqueuelen 1000`: broadcasts and multicasts that arrive on the parent are copied to every macvlan link through a queue; `bcqueuelen` is the length this link asked for and `usedbcqueuelen` the length the parent's queue uses, the largest any link asked for (ip-link(8) calls it "the RX queue used to process broadcast and multicast packets").
- `promiscuity 0`: the container's link itself isn't promiscuous.
- `ip -d link show type macvlan` on node1 prints nothing: the link was made on node1 under a temporary `veth…` name, moved into the container and renamed there (from the source, `macvlan_joinleave.go`):

```go
	// generate a name for the iface that will be renamed to eth0 in the sbox
	containerIfName, err := netutils.GenerateIfaceName(ns.NlHandle(), vethPrefix, vethLen)
	if err != nil {
		return fmt.Errorf("error generating an interface name: %w", err)
	}
	// create the netlink macvlan interface
	vethName, err := createMacVlan(containerIfName, n.config.Parent, n.config.MacvlanMode)
	if err != nil {
		return err
	}
```

The container's endpoint on the network:

```console runnable
$ docker inspect -f '{{json .NetworkSettings.Networks.lan}}' lanweb | python3 -m json.tool
{
    "IPAMConfig": null,
    "Links": null,
    "Aliases": null,
    "DriverOpts": null,
    "GwPriority": 0,
    "NetworkID": "9adf6dec4102ae2beb64039fce0f043e3443882bf97565cd0bd5856d6d6cd1df",
    "EndpointID": "4bba564227472015cb1138a050cfa9255c949281c9ae677ee1880a7c8994ad58",
    "Gateway": "172.19.0.1",
    "IPAddress": "172.19.254.0",
    "MacAddress": "e6:da:0f:41:bd:53",
    "IPPrefixLen": 16,
    "IPv6Gateway": "",
    "GlobalIPv6Address": "",
    "GlobalIPv6PrefixLen": 0,
    "DNSNames": [
        "lanweb",
        "934b2dda33d2"
    ]
}
```

| Field | Meaning |
| --- | --- |
| `IPAMConfig: null` | You didn't ask for an address with `--ip`. |
| `Gateway`, `IPAddress`, `IPPrefixLen` | `172.19.0.1`, `172.19.254.0`, `/16`. |
| `MacAddress` | The link's MAC address, `e6:da:0f:41:bd:53`. |
| `DNSNames` | The names Docker's DNS server answers for this container on this network: its name and its short ID. |

The MAC address came from the driver (from the source, `macvlan_endpoint.go`):

```go
	ep := &endpoint{
		id:     eid,
		nid:    nid,
		addr:   ifInfo.Address(),
		addrv6: ifInfo.AddressIPv6(),
		mac:    ifInfo.MacAddress(),
	}
	if ep.mac == nil {
		ep.mac = netutils.GenerateRandomMAC()
		if err := ifInfo.SetMacAddress(ep.mac); err != nil {
			return err
		}
	}
```

`ifInfo.MacAddress()` is the address you asked for, if any. Without one, the driver generates a random address and reports it back, which is why the endpoint shows it.

### From node2

node2 reaches lanweb at its own address, and its neighbour table ties that address to lanweb's own MAC address:

```console runnable
$ ssh node2 curl -sI 172.19.254.0
HTTP/1.1 200 OK
Server: nginx/1.31.6
Date: Wed, 30 Sep 2026 21:00:51 GMT
Content-Type: text/html
Content-Length: 896
Last-Modified: Tue, 15 Sep 2026 14:18:52 GMT
Connection: keep-alive
ETag: "6aa953cc-380"
Accept-Ranges: bytes
$ ssh node2 ip neigh show dev eth0
172.19.254.0 lladdr e6:da:0f:41:bd:53 REACHABLE
172.19.0.3 lladdr 22:29:85:91:70:21 REACHABLE
$ sudo iptables -t nat -S | grep -c 172.19.254
0
```

- node2 asked the LAN who has `172.19.254.0` (ARP), and lanweb answered with `e6:da:0f:41:bd:53`. node1's own entry, `172.19.0.3`, has node1's MAC address: two machines, as far as node2 can tell.
- No NAT rule on node1 mentions the container's range: the traffic never passes through node1's IP stack at all.

### A second container

A second container gets the next address and another MAC address. The parent stays at `promiscuity 1`:

```console runnable
$ docker run -d --name lanb --network lan alpine:3.22 sleep 1d
Unable to find image 'alpine:3.22' locally
3.22: Pulling from library/alpine
16fc4f52163f: Pulling fs layer
237cf59f8e65: Download complete
37a98a5c0ed3: Download complete
16fc4f52163f: Download complete
16fc4f52163f: Pull complete
Digest: sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
Status: Downloaded newer image for alpine:3.22
40c37d35713d8de80a52e1b6468d585f0ee21e682a7494f37d730726c527d31d
$ docker exec lanb cat /sys/class/net/eth0/address
5a:6b:4d:40:b2:fd
$ ip -d link show eth0 | grep -o 'promiscuity [0-9]*'
promiscuity 1
```

The image wasn't on node1 yet, so `docker run` pulled it first; the lines before the container ID are the pull.

Containers on the same macvlan network find each other by name through Docker's DNS server, like on any user-defined network, and reach the gateway and node2:

```console runnable
$ docker exec lanb ping -c 2 lanweb
PING lanweb (172.19.254.0): 56 data bytes
64 bytes from 172.19.254.0: seq=0 ttl=64 time=0.098 ms
64 bytes from 172.19.254.0: seq=1 ttl=64 time=0.165 ms

--- lanweb ping statistics ---
2 packets transmitted, 2 packets received, 0% packet loss
round-trip min/avg/max = 0.098/0.131/0.165 ms
$ docker exec lanb grep -E '^(nameserver|search|options)' /etc/resolv.conf
nameserver 127.0.0.11
options ndots:0
$ docker exec lanb ping -c 2 -W 1 172.19.0.1
PING 172.19.0.1 (172.19.0.1): 56 data bytes
64 bytes from 172.19.0.1: seq=0 ttl=64 time=0.216 ms
64 bytes from 172.19.0.1: seq=1 ttl=64 time=0.203 ms

--- 172.19.0.1 ping statistics ---
2 packets transmitted, 2 packets received, 0% packet loss
round-trip min/avg/max = 0.203/0.209/0.216 ms
$ docker exec lanb ping -c 2 -W 1 172.19.0.4
PING 172.19.0.4 (172.19.0.4): 56 data bytes
64 bytes from 172.19.0.4: seq=0 ttl=64 time=0.229 ms
64 bytes from 172.19.0.4: seq=1 ttl=64 time=0.213 ms

--- 172.19.0.4 ping statistics ---
2 packets transmitted, 2 packets received, 0% packet loss
round-trip min/avg/max = 0.213/0.221/0.229 ms
```

- `nameserver 127.0.0.11` is Docker's embedded DNS server, inside the container's namespace. `options ndots:0` makes every name go to it as it is.
- The ping to lanweb stays inside node1: in bridge mode, the kernel hands a frame from one macvlan link to another on the same parent directly (see *The four modes*).

node2 can tell the two containers apart. A capture ran on node2 in the background while each container pinged node2 once:

```bash runnable
ssh node2 'rm -f ~/mvtd.txt; (timeout 6 sudo tcpdump -eni eth0 -c 4 icmp > ~/mvtd.txt 2>&1 &)'
docker exec lanweb ping -c 1 -W 1 172.19.0.4 >/dev/null
docker exec lanb ping -c 1 -W 1 172.19.0.4 >/dev/null
```

```console runnable
$ ssh node2 cat ~/mvtd.txt
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on eth0, link-type EN10MB (Ethernet), snapshot length 262144 bytes
21:00:58.922631 e6:da:0f:41:bd:53 > d2:9b:47:e7:4f:46, ethertype IPv4 (0x0800), length 98: 172.19.254.0 > 172.19.0.4: ICMP echo request, id 46, seq 0, length 64
21:00:58.922667 d2:9b:47:e7:4f:46 > e6:da:0f:41:bd:53, ethertype IPv4 (0x0800), length 98: 172.19.0.4 > 172.19.254.0: ICMP echo reply, id 46, seq 0, length 64
21:00:58.964045 5a:6b:4d:40:b2:fd > d2:9b:47:e7:4f:46, ethertype IPv4 (0x0800), length 98: 172.19.254.1 > 172.19.0.4: ICMP echo request, id 37, seq 0, length 64
21:00:58.964080 d2:9b:47:e7:4f:46 > 5a:6b:4d:40:b2:fd, ethertype IPv4 (0x0800), length 98: 172.19.0.4 > 172.19.254.1: ICMP echo reply, id 37, seq 0, length 64
4 packets captured
4 packets received by filter
0 packets dropped by kernel
$ docker exec lanb ip neigh
172.19.0.4 dev eth0 lladdr d2:9b:47:e7:4f:46 ref 1 used 0/0/0 probes 4 REACHABLE
172.19.254.0 dev eth0 lladdr e6:da:0f:41:bd:53 ref 1 used 0/0/0 probes 4 REACHABLE
172.19.0.1 dev eth0 lladdr 5e:0e:8d:74:f0:4e ref 1 used 0/0/0 probes 4 REACHABLE
```

- `tcpdump -e` prints each frame's source and destination MAC addresses first, `-n` leaves addresses as numbers, `-i eth0` picks the interface and `-c 4` stops after four frames.
- Each request arrives from its container's own MAC address, `e6:da:0f:41:bd:53` from `172.19.254.0` and `5a:6b:4d:40:b2:fd` from `172.19.254.1`, and each reply goes back to it. With ipvlan (next lesson), both would carry node1's MAC address.
- lanb's neighbour table has node2, lanweb and the gateway `5e:0e:8d:74:f0:4e`, each at its own MAC address.

```quiz
id: macvlan-publish
question: "A container on a macvlan network is started with `-p 8080:80`. What does another machine on the LAN use to reach its web server?"
options:
  - text: "The container's own address, port 80"
    correct: true
  - text: "The node's address, port 8080"
    why: macvlan has no NAT, so Docker writes no DNAT rule for it.
  - text: "Either one"
    why: Only the container's own address exists on the LAN for it.
  - text: "Neither: `docker run` fails because macvlan can't publish ports"
    why: "The container starts. The driver logs a warning in the daemon's log and ignores the option."
explain: "With macvlan, `-p` is ignored with a warning in the daemon's log. Every port the container listens on is reachable at its own address."
```

```task
id: lan-web
title: A web server on the LAN
goal: "On node1, create a macvlan network **lan** on parent eth0 with the subnet and gateway `sandbox-lan` prints and `--ip-range` set to its free range. Run **lanweb** (nginx:alpine) on it. node2 must reach lanweb at lanweb's own address and MAC address."
hints:
  - "`eval \"$(sandbox-lan)\"` sets `$SUBNET`, `$GATEWAY` and `$RANGE`."
  - "`-d macvlan … -o parent=eth0`."
setup: |
  for n in $(docker network ls -q -f driver=macvlan) $(docker network ls -q -f driver=ipvlan); do
    docker ps -aq -f network=$n | xargs -r docker rm -f -v >/dev/null
    docker network rm $n >/dev/null
  done
  true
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
  - name: node2 knows lanweb by lanweb's own MAC address
    run: ip=$(docker inspect -f '{{.NetworkSettings.Networks.lan.IPAddress}}' lanweb) && [ -n "$ip" ] && ssh node2 "curl -s -o /dev/null --max-time 3 $ip; ip neigh show $ip" | grep -q -i "$(docker inspect -f '{{.NetworkSettings.Networks.lan.MacAddress}}' lanweb)" && echo own
    expect: own
solution: |
  eval "$(sandbox-lan)"
  docker network create -d macvlan --subnet "$SUBNET" --gateway "$GATEWAY" --ip-range "$RANGE" -o parent=eth0 lan
  docker run -d --name lanweb --network lan nginx:alpine
```

## What the node can reach

The docs' last consideration (from the docs):

> Containers attached to a macvlan network cannot communicate with the host directly, this is a restriction in the Linux kernel.

On node1, it works anyway. A capture on node1's `eth0` ran in the background during one ping:

```bash runnable
ip neigh flush dev eth0
(timeout 4 sudo tcpdump -eni eth0 -c 8 'icmp or arp' > ~/t2.txt 2>&1 &)
```

```console runnable
$ ping -c 1 -W 1 172.19.254.0
PING 172.19.254.0 (172.19.254.0) 56(84) bytes of data.
64 bytes from 172.19.254.0: icmp_seq=1 ttl=64 time=0.308 ms

--- 172.19.254.0 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.308/0.308/0.308/0.000 ms
$ cat ~/t2.txt
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on eth0, link-type EN10MB (Ethernet), snapshot length 262144 bytes
21:02:09.005177 22:29:85:91:70:21 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 172.19.254.0 tell 172.19.0.3, length 28
21:02:09.005220 22:29:85:91:70:21 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 172.19.254.0 tell 172.19.0.3, length 28
21:02:09.005277 e6:da:0f:41:bd:53 > 22:29:85:91:70:21, ethertype ARP (0x0806), length 42: Reply 172.19.254.0 is-at e6:da:0f:41:bd:53, length 28
21:02:09.005281 e6:da:0f:41:bd:53 > 22:29:85:91:70:21, ethertype ARP (0x0806), length 42: Reply 172.19.254.0 is-at e6:da:0f:41:bd:53, length 28
21:02:09.005283 22:29:85:91:70:21 > e6:da:0f:41:bd:53, ethertype IPv4 (0x0800), length 98: 172.19.0.3 > 172.19.254.0: ICMP echo request, id 6040, seq 0, length 64
21:02:09.005329 22:29:85:91:70:21 > e6:da:0f:41:bd:53, ethertype IPv4 (0x0800), length 98: 172.19.0.3 > 172.19.254.0: ICMP echo request, id 6040, seq 0, length 64
21:02:09.005370 e6:da:0f:41:bd:53 > 22:29:85:91:70:21, ethertype IPv4 (0x0800), length 98: 172.19.254.0 > 172.19.0.3: ICMP echo reply, id 6040, seq 0, length 64
21:02:09.005375 e6:da:0f:41:bd:53 > 22:29:85:91:70:21, ethertype IPv4 (0x0800), length 98: 172.19.254.0 > 172.19.0.3: ICMP echo reply, id 6040, seq 0, length 64
8 packets captured
8 packets received by filter
0 packets dropped by kernel
$ curl -s -m 3 -o /dev/null -w '%{http_code}\n' 172.19.254.0; echo exit $?
200
exit 0
```

Every frame appears twice: once going out of `eth0`, and once coming back in from the LAN, which returns frames to the port they came from.

1. node1 broadcasts "who has 172.19.254.0". The kernel doesn't hand it to lanweb on the way out: frames node1 itself sends leave through the parent, and the macvlan code only sees frames that *arrive* on the parent.
2. The LAN sends the broadcast back. Now it arrives on `eth0`, the macvlan code copies it to every link, and lanweb answers.
3. lanweb's reply, addressed to node1's MAC address, leaves through `eth0` (a macvlan link's frames for anything that isn't another bridge-mode link go out through the parent), and comes back again to be delivered to node1.

That is the restriction in the docs. The kernel never passes frames between the parent's own stack and its macvlan links directly (from the source: kernel, `macvlan_queue_xmit`):

```c
static int macvlan_queue_xmit(struct sk_buff *skb, struct net_device *dev)
{
	const struct macvlan_dev *vlan = netdev_priv(dev);
	const struct macvlan_port *port = vlan->port;
	const struct macvlan_dev *dest;

	if (vlan->mode == MACVLAN_MODE_BRIDGE) {
		const struct ethhdr *eth = skb_eth_hdr(skb);

		/* send to other bridge ports directly */
		if (is_multicast_ether_addr(eth->h_dest)) {
			skb_reset_mac_header(skb);
			macvlan_broadcast(skb, port, dev, MACVLAN_MODE_BRIDGE);
			goto xmit_world;
		}

		dest = macvlan_hash_lookup(port, eth->h_dest);
		if (dest && dest->mode == MACVLAN_MODE_BRIDGE) {
			/* send to lowerdev first for its network taps */
			dev_forward_skb(vlan->lowerdev, skb);

			return NET_XMIT_SUCCESS;
		}
	}
xmit_world:
	skb->dev = vlan->lowerdev;
	return dev_queue_xmit_accel(skb,
```

A link in bridge mode hands a frame to another bridge-mode link on the same parent directly (`dev_forward_skb`). Everything else, including frames for the parent's own MAC address, goes out through the parent (`xmit_world`, `dev_queue_xmit` on `lowerdev`). The sandbox LAN happens to send frames back out of the port they came in on. A normal switch or a Linux bridge doesn't, and then neither direction works.

### A LAN that behaves like a switch

To see the docs' case, build a small LAN on node1: a Linux bridge **hlan** as the switch, node1 plugged in through the veth pair **lanA**/**lanA-p** with `10.99.0.1`, and a second machine, the network namespace **other**, plugged in through **lanB**/**lanB-p** with `10.99.0.2`. lanA is the macvlan parent:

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
```

The network reserves `10.99.0.20` for later with `--aux-address`, and hweb gets a fixed address:

```console runnable
$ docker network create -d macvlan --subnet 10.99.0.0/24 --aux-address shim=10.99.0.20 -o parent=lanA hm
ef0a5ac54d1ff031703d2da666e7142a69c32d1e3b7830fca6ba9854a9b0ac1d
$ docker network inspect -f '{{json .IPAM.Config}} {{json .Status.IPAM}}' hm
[{"Subnet":"10.99.0.0/24","AuxiliaryAddresses":{"shim":"10.99.0.20"}}] {"Subnets":{"10.99.0.0/24":{"IPsInUse":3,"DynamicIPsAvailable":253}}}
$ docker run -d --name hweb --network hm --ip 10.99.0.10 nginx:alpine
55a8ffbdea4d86b96f784fe74936c4cc19a26d38b560a642bfe95267d176a90f
```

- `AuxiliaryAddresses {"shim":"10.99.0.20"}`: the name is a label for you; Docker only keeps the address out of its allocations.
- `IPsInUse 3`: the subnet's own address, its broadcast address and the auxiliary address. No gateway was named, so none is counted. `DynamicIPsAvailable 253` is the rest of the /24.

The other machine reaches hweb; node1 doesn't:

```console runnable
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
64 bytes from 10.99.0.2: seq=0 ttl=64 time=0.095 ms

--- 10.99.0.2 ping statistics ---
1 packets transmitted, 1 packets received, 0% packet loss
round-trip min/avg/max = 0.095/0.095/0.095 ms
$ ip neigh show dev lanA
10.99.0.10 FAILED
$ bridge -d link show dev lanA-p | grep -o 'hairpin [a-z]*'
hairpin off
```

- `000` and `exit 28`: curl timed out (28 is curl's timeout exit status) without an HTTP answer.
- `10.99.0.10 FAILED`: node1's ARP requests for hweb went into the bridge and never came back, so node1 never learned hweb's MAC address.
- hweb reaches `10.99.0.2` but not node1's `10.99.0.1`, the same restriction from the other side.
- `hairpin off`: the bridge port `lanA-p` doesn't send a frame back out of the port it came in on, the way a normal switch port behaves.

Turning hairpin on makes the lab bridge behave like the sandbox LAN:

```console runnable
$ sudo bridge link set dev lanA-p hairpin on
$ curl -s -m 3 -o /dev/null -w '%{http_code}\n' 10.99.0.10; echo exit $?
200
exit 0
$ sudo bridge link set dev lanA-p hairpin off
$ sudo ip neigh flush dev lanA
```

On a real network, that is a setting on the switch port, called hairpin or reflective relay, and many switches don't offer it. `ip neigh flush` removes the MAC address node1 learned while hairpin was on, so the next test starts clean.

### A shim for the node

The docs' second fix: "a macvlan interface on the host with the same parent interface". node1 gets a macvlan link of its own, **hshim**, with the reserved address and a route to hweb through it. First without a mode:

```console runnable
$ sudo ip link add hshim link lanA type macvlan
$ ip -d link show hshim | grep -o 'macvlan mode [a-z]*'
macvlan mode vepa
$ sudo ip addr add 10.99.0.20/32 dev hshim
$ sudo ip link set hshim up
$ sudo ip route add 10.99.0.10/32 dev hshim
$ curl -s -m 3 -o /dev/null -w '%{http_code}\n' 10.99.0.10; echo exit $?
000
exit 28
$ sudo nsenter -t $(docker inspect -f '{{.State.Pid}}' hweb) -n ip -d link show eth0 | grep -o 'macvlan mode [a-z]*'
macvlan mode bridge
```

The shim came up in **vepa** mode, not bridge. That is the kernel's default for a new macvlan link (from the source: kernel, `macvlan_common_newlink`):

```c
	vlan->mode     = MACVLAN_MODE_VEPA;
	if (data && data[IFLA_MACVLAN_MODE])
		vlan->mode = nla_get_u32(data[IFLA_MACVLAN_MODE]);
```

ip-link(8) says the same: "vepa … This is the default mode." Docker always passes a mode, so its links are in bridge mode; `ip link add` without `mode` isn't. A vepa link sends everything out to the switch, and with hairpin off nothing comes back. hweb's link is still in bridge mode: with macvlan, the mode belongs to each link, and adding the shim changed nothing for hweb. (With ipvlan, the mode belongs to the parent, and a shim without a mode switches every container on it.)

With `mode bridge`, it works:

```console runnable
$ sudo ip link del hshim
$ sudo ip link add hshim link lanA type macvlan mode bridge
$ sudo ip addr add 10.99.0.20/32 dev hshim
$ sudo ip link set hshim up
$ sudo ip route add 10.99.0.10/32 dev hshim
$ curl -s -m 3 -o /dev/null -w '%{http_code}\n' 10.99.0.10; echo exit $?
200
exit 0
$ ip route get 10.99.0.10
10.99.0.10 dev hshim src 10.99.0.20 uid 1000
    cache
$ cat /sys/class/net/hshim/address
02:c5:02:af:4a:0a
$ docker exec hweb ip neigh
10.99.0.2 dev eth0 lladdr 66:41:1c:f9:e8:c8 ref 1 used 0/0/0 probes 1 REACHABLE
10.99.0.20 dev eth0 lladdr 02:c5:02:af:4a:0a ref 1 used 0/0/0 probes 0 DELAY
10.99.0.1 dev eth0 lladdr 5a:b0:e4:96:52:87 ref 1 used 0/0/0 probes 4 DELAY
```

- `ip addr add 10.99.0.20/32`: a /32 adds the address without a subnet route, so only the one route you add goes through the shim, and node1's other traffic to `10.99.0.0/24` still uses lanA. With a whole range of containers, route the range instead, `ip route add 10.99.0.0/25 dev hshim` for example.
- `ip route get` shows which way the kernel sends a packet: out of `hshim`, from `10.99.0.20`.
- hweb's neighbour table has the shim at the shim's MAC address `02:c5:02:af:4a:0a`, and lanA at `5a:b0:e4:96:52:87`, learned from lanA's ARP requests although its answers never reached lanA.

This is why the network reserved `10.99.0.20` with `--aux-address`. Docker won't give it to a container:

```console runnable
$ docker run --rm --network hm --ip 10.99.0.20 alpine:3.22 true
docker: Error response from daemon: failed to set up container networking: Address already in use

Run 'docker run --help' for more information
$ sudo ip link del hshim
```

The shim isn't Docker's: it disappears when the node reboots unless you add it to the node's network configuration, and Docker never removes it.

### A second network for the node

The docs' first fix: "connect the containers to a bridge network as well as the macvlan". node1 reaches containers on its own bridge networks directly:

```console runnable
$ docker network create side
575fd8582399b9ce0a74f9499a50ef5c4d75c36810bb5e023f313712e785fd48
$ docker network connect side hweb
$ docker exec hweb ip route
10.99.0.0/24 dev eth0 scope link  src 10.99.0.10
172.18.0.0/16 dev eth1 scope link  src 172.18.0.2
$ curl -s -m 3 -o /dev/null -w '%{http_code}\n' $(docker inspect -f '{{.NetworkSettings.Networks.side.IPAddress}}' hweb)
200
$ docker network disconnect side hweb
$ docker network rm side
side
```

node1 reaches hweb at its bridge address. But hweb now has **no default route**: neither `via 10.99.0.1`, since hm has no gateway, nor `via 172.18.0.1`, side's gateway. The gateways Docker knows for each network:

```console runnable
$ docker network create side
b46817adf5bfbe0e8ab7fff465f2cca548cf143f164f9e00901a26de38bc8323
$ docker network connect side hweb
$ docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}}: gateway={{$v.Gateway}} priority={{$v.GwPriority}}{{println}}{{end}}' hweb
hm: gateway=invalid IP priority=0
side: gateway=172.18.0.1 priority=0
```

- `{{range $k, $v := …}}` walks the map of networks with each name in `$k` and its settings in `$v`.
- `gateway=invalid IP`: hm has no gateway. The field is a Go `netip.Addr`, whose empty value prints as `invalid IP` in a template and as `""` in JSON.
- `priority=0` for both: neither was connected with `--gw-priority`.

A container with several networks takes its default route from one of them, the first in this order (from the source, `sandbox.go`):

```go
// Less defines an ordering over endpoints, with better candidates for the default
// gateway sorted first.
//
//	<=> Returns true if a < b, false if a > b and advances to next level if a == b
//	ep.prio <=> epj.prio           # 2 < 1
//	ep.gw <=> epj.gw               # non-gw < gw
//	ep.internal <=> epj.internal   # non-internal < internal
//	ep.hasGw <=> epj.hasGw         # (gw4 and gw6) < (gw4 or gw6) < (no gw)
//	ep.name <=> epj.name           # bar < foo
func (ep *Endpoint) Less(epj *Endpoint) bool {
	sbi, _ := ep.getSandbox()
	sbj, _ := epj.getSandbox()

	// Prio defaults to 0
	var prioi, prioj int
	if sbi != nil {
		prioi = sbi.epPriority[ep.ID()]
	}
	if sbj != nil {
		prioj = sbj.epPriority[epj.ID()]
	}
	if prioi != prioj {
		return prioi > prioj
	}

	gwNeti := ep.endpointInGWNetwork()
	gwNetj := epj.endpointInGWNetwork()
	if gwNeti != gwNetj {
		return gwNetj
	}

	inti := ep.getNetwork().Internal()
	intj := epj.getNetwork().Internal()
	if inti != intj {
		return intj
	}

	gwCount := func(ep *Endpoint) int {
		gw4, gw6 := ep.hasGatewayOrDefaultRoute()
		if gw4 && gw6 {
			return 2
		}
		if gw4 || gw6 {
			return 1
		}
		return 0
	}
	gwCounti := gwCount(ep)
	gwCountj := gwCount(epj)
	if gwCounti != gwCountj {
		return gwCounti > gwCountj
	}

	return ep.network.Name() < epj.network.Name()
}
```

1. A higher `--gw-priority` wins. Both are 0.
2. `endpointInGWNetwork` is about `docker_gwbridge`, for swarm containers. Neither is.
3. A non-internal network wins over an internal one. Neither is internal.
4. A network with a gateway wins. Here both count as having one. hm has no gateway, but it isn't internal either, so macvlan's Join marks it with `ForceGw4` "to be treated as having external connectivity" (from the source, `macvlan_joinleave.go`):

```go
	if !n.config.Internal {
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
```

5. Otherwise the name decides, and `hm` sorts before `side`. hm wins, and it has no gateway to install.

Connect with a higher priority and side's gateway becomes the default route:

```console runnable
$ docker network disconnect side hweb
$ docker network connect --gw-priority 1 side hweb
$ docker exec hweb ip route
default via 172.18.0.1 dev eth1
10.99.0.0/24 dev eth0 scope link  src 10.99.0.10
172.18.0.0/16 dev eth1 scope link  src 172.18.0.2
$ docker network disconnect side hweb
$ docker network rm side
side
```

A bridge network whose name sorts before the macvlan network's wins without a priority. Here hm and hweb were made again later, the same way, without a gateway:

```console runnable
$ docker network create -d macvlan --subnet 10.99.0.0/24 -o parent=lanA hm
6b51902316415721a2f22eb299711bc8611c7d00bd186681ec93178b2ac9ba24
$ docker run -d --name hweb --network hm --ip 10.99.0.10 nginx:alpine
e184dc2272ce16febf5e615d3586563db19482943cce9edafad0ee6451da8e55
$ docker network create abc
ed3683a4ad0955322d763781a8dff91f3f6418e7001e2d418211f5a53e00cc1a
$ docker network connect abc hweb
$ docker exec hweb ip route
default via 172.18.0.1 dev eth1
10.99.0.0/24 dev eth0 scope link  src 10.99.0.10
172.18.0.0/16 dev eth1 scope link  src 172.18.0.2
$ docker network disconnect abc hweb
$ docker network rm abc
abc
```

Relying on names is fragile. Give the network that should carry the default route a `--gw-priority`, or give the macvlan network a `--gateway` when the LAN has a router.

```quiz
id: gw-election
question: "hweb runs on the macvlan network `lan2`, created without `--gateway`. It's then connected to the bridge network `mgmt`, whose gateway is `172.18.0.1`. What is hweb's default route?"
options:
  - text: "via 172.18.0.1, since mgmt is the only network with a gateway"
    why: "lan2 isn't internal, so macvlan counts it as having a gateway, and the comparison falls through to the names."
  - text: "It has none: lan2 wins the choice by name and has no gateway to install"
    correct: true
  - text: "via the LAN's router, which macvlan finds on the parent"
    why: "Docker never looks for a router; without `--gateway` a macvlan network has no gateway."
  - text: "Both, as two default routes"
    why: "Docker installs one default route per address family."
explain: "`lan2` sorts before `mgmt`, and ties are decided by name. `docker network connect --gw-priority 1 mgmt hweb` would give mgmt the default route."
```

```task
id: host-shim
title: Reach your own container
goal: "node1 has a lab LAN: a bridge **hlan** acting as a switch, node1 on it as **lanA** (`10.99.0.1`), and a second machine, the network namespace **other**, at `10.99.0.2`. **hweb** (nginx:alpine) runs at `10.99.0.10` on the macvlan network **hm** on lanA, which reserves `10.99.0.20` for the node. `other` reaches hweb; node1 can't. Make `curl 10.99.0.10` work on node1 from the reserved address without turning hairpin on, and keep it working from `other`."
hints:
  - "A macvlan link of node1's own on lanA, with `10.99.0.20/32` and a /32 route to hweb through it."
  - "`ip link add … type macvlan` without a mode makes a vepa link, which sends everything out to the switch. hweb's link is in bridge mode."
setup: |
  for n in $(docker network ls -q -f driver=macvlan) $(docker network ls -q -f driver=ipvlan); do
    docker ps -aq -f network=$n | xargs -r docker rm -f -v >/dev/null
    docker network rm $n >/dev/null
  done
  sudo ip netns del other 2>/dev/null; sudo ip link del lanA 2>/dev/null; sudo ip link del hlan 2>/dev/null
  ip -o link show type macvlan | awk -F': ' '{print $2}' | cut -d@ -f1 | xargs -r -n1 sudo ip link del 2>/dev/null
  sudo ip link add hlan type bridge && sudo ip link set hlan up
  sudo ip link add lanA type veth peer name lanA-p && sudo ip link set lanA-p master hlan up && sudo ip link set lanA up
  sudo ip addr add 10.99.0.1/24 dev lanA
  sudo ip netns add other
  sudo ip link add lanB type veth peer name lanB-p && sudo ip link set lanB-p master hlan up
  sudo ip link set lanB netns other && ip -n other addr add 10.99.0.2/24 dev lanB && ip -n other link set lanB up
  docker network create -d macvlan --subnet 10.99.0.0/24 --aux-address shim=10.99.0.20 -o parent=lanA hm >/dev/null
  docker run -d --name hweb --network hm --ip 10.99.0.10 nginx:alpine >/dev/null
  true
checks:
  - name: node1 and other both reach hweb
    run: echo $(curl -s -o /dev/null -w '%{http_code}' --max-time 3 10.99.0.10) $(sudo ip netns exec other curl -s -o /dev/null -w '%{http_code}' --max-time 3 10.99.0.10)
    expect: 200 200
    within: 10
  - name: hairpin is still off, and node1's route to hweb uses a macvlan link in bridge mode
    run: echo $(bridge -d link show dev lanA-p | grep -o 'hairpin [a-z]*') $(ip -d link show $(ip route get 10.99.0.10 | grep -o 'dev [^ ]*' | cut -d' ' -f2) | grep -o 'macvlan mode [a-z]*')
    expect: hairpin off macvlan mode bridge
  - name: node1 talks to hweb from the reserved address
    run: ip route get 10.99.0.10 | grep -o 'src [0-9.]*'
    expect: src 10.99.0.20
solution: |
  sudo ip link add hshim link lanA type macvlan mode bridge
  sudo ip addr add 10.99.0.20/32 dev hshim
  sudo ip link set hshim up
  sudo ip route add 10.99.0.10/32 dev hshim
```

```command
id: shim-bridge
question: "On node1, create a macvlan link named `shim` on the parent `eth0` that can talk directly to Docker's macvlan containers on eth0."
accept:
  - ip link add shim link eth0 type macvlan mode bridge
  - ip link add link eth0 name shim type macvlan mode bridge
pattern: '^ip l(ink)? (add|a) (shim link eth0|link eth0 (name )?shim|name shim link eth0) type macvlan mode bridge$'
placeholder: ip link add …
```

## Defaults, limits and errors

### No gateway unless you name one

hweb's endpoint on hm, the network created without `--gateway`:

```console runnable
$ docker inspect -f '{{json .NetworkSettings.Networks.hm}}' hweb | python3 -m json.tool
{
    "IPAMConfig": {
        "IPv4Address": "10.99.0.10"
    },
    "Links": null,
    "Aliases": null,
    "DriverOpts": null,
    "GwPriority": 0,
    "NetworkID": "ef0a5ac54d1ff031703d2da666e7142a69c32d1e3b7830fca6ba9854a9b0ac1d",
    "EndpointID": "a7638ca79a1538761254214c2eaf898ee62aca5727545b19f96168bad66ca67e",
    "Gateway": "",
    "IPAddress": "10.99.0.10",
    "MacAddress": "d6:06:1f:37:27:48",
    "IPPrefixLen": 24,
    "IPv6Gateway": "",
    "GlobalIPv6Address": "",
    "GlobalIPv6PrefixLen": 0,
    "DNSNames": [
        "hweb",
        "55a8ffbdea4d"
    ]
}
```

- `IPAMConfig: {"IPv4Address": "10.99.0.10"}`: the address you asked for with `--ip`, kept so that it's the same at every start.
- `Gateway: ""`: no gateway, so no default route.
- `MacAddress`: random, like lanweb's.

The driver tells IPAM never to pick a gateway (from the source, `macvlan_network.go`):

```go
func (d *driver) GetSkipGwAlloc(options.Generic) (ipv4, ipv6 bool, _ error) {
	// Only set up a default gateway if the user configured one (the gateway
	// must be external to the Docker macvlan network, the driver doesn't assign
	// the address to anything).
	return true, true, nil
}
```

On a bridge network, Docker takes the subnet's first address as the gateway and gives it to the bridge. A macvlan network's gateway is a router on the LAN that Docker doesn't run, so Docker won't guess its address. Without `--gateway`, nothing reserves `.1`, and the first container takes it:

```console runnable
$ docker network create -d macvlan --subnet 10.51.0.0/24 -o parent=eth0 ng
d1dbea936091aa4f46ed773e4a9f8d1f5a1a59d71c3f4eefc5c528b9aa54d5b2
$ docker network inspect -f '{{json .IPAM.Config}} {{json .Status.IPAM}}' ng
[{"Subnet":"10.51.0.0/24"}] {"Subnets":{"10.51.0.0/24":{"IPsInUse":2,"DynamicIPsAvailable":254}}}
$ docker run --rm --network ng alpine:3.22 sh -c 'ip -4 addr show eth0; ip route'
56: eth0@if11: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UP
    inet 10.51.0.1/24 brd 10.51.0.255 scope global eth0
       valid_lft forever preferred_lft forever
10.51.0.0/24 dev eth0 scope link  src 10.51.0.1
```

- `IPsInUse 2`: only the subnet's own address and its broadcast address.
- `10.51.0.1`: if the LAN's router is `10.51.0.1`, a container now answers ARP for the router's address, and machines on the LAN may send their traffic to it.
- No `default` route: the container reaches its own subnet and nothing else.

Always give a macvlan network the LAN's real gateway, and a range that stays clear of it.

### Several networks on one parent

lan and ng both have `eth0` as their parent, and hm has lanA:

```console runnable
$ docker network ls -f driver=macvlan --format '{{.Name}} {{.Driver}}'
hm macvlan
lan macvlan
ng macvlan
$ docker network inspect -f '{{.Name}} {{.Options.parent}}' lan ng hm
lan eth0
ng eth0
hm lanA
```

macvlan allows as many networks on one parent as you like, each with its own subnet, because every container is a link of its own with a MAC address of its own. (ipvlan allows one network per parent.) The exception is passthru mode, which takes the parent over:

```console runnable
$ docker network create -d macvlan -o macvlan_mode=passthru --subnet 10.53.0.0/24 -o parent=eth0 pt
Error response from daemon: cannot use mode passthru, macvlan network d1dbea936091aa4f46ed773e4a9f8d1f5a1a59d71c3f4eefc5c528b9aa54d5b2 is already using parent interface eth0
$ docker network ls --no-trunc -f driver=macvlan --format '{{.ID}} {{.Name}}'
ef0a5ac54d1ff031703d2da666e7142a69c32d1e3b7830fca6ba9854a9b0ac1d hm
9adf6dec4102ae2beb64039fce0f043e3443882bf97565cd0bd5856d6d6cd1df lan
d1dbea936091aa4f46ed773e4a9f8d1f5a1a59d71c3f4eefc5c528b9aa54d5b2 ng
```

The error names ng's full ID, the first network on `eth0` the driver found in its list (from the source, `macvlan_network.go`):

```go
// createNetwork is used by new network callbacks and persistent network cache
func (d *driver) createNetwork(config *configuration) (bool, error) {
	foundExisting := false
	networkList := d.getNetworks()
	for _, nw := range networkList {
		if config.Parent == nw.config.Parent {
			if config.ID != nw.config.ID {
				if config.MacvlanMode == modePassthru {
					return false, fmt.Errorf(
						"cannot use mode passthru, macvlan network %s is already using parent interface %s",
						nw.config.ID,
						config.Parent,
					)
				} else if nw.config.MacvlanMode == modePassthru {
					return false, fmt.Errorf(
						"macvlan network %s is already using parent interface %s in mode passthru",
						nw.config.ID,
						config.Parent,
					)
				}
				continue
			}
			log.G(context.TODO()).Debugf("Create Network for the same ID %s\n", config.ID)
			foundExisting = true
			break
		}
	}
```

The check runs both ways: a passthru network refuses to share its parent, and any network refuses a parent a passthru network already has ("… in mode passthru").

### Options that fail, and options that are ignored

Eight bad options, and the check each one hits:

```console runnable
$ docker network create -d macvlan -o macvlan_mode=source -o parent=eth0 bad1
Error response from daemon: requested macvlan mode 'source' is not valid, 'bridge' mode is the macvlan driver default
$ docker network create -d macvlan -o macvlan_mode=Bridge -o parent=eth0 bad2
Error response from daemon: requested macvlan mode 'Bridge' is not valid, 'bridge' mode is the macvlan driver default
$ docker network create -d macvlan -o parent=lo bad3
Error response from daemon: loopback interface is not a valid macvlan parent link
$ docker network create -d macvlan -o parent=eth9 bad4
Error response from daemon: invalid subinterface vlan name eth9, example formatting is eth0.10
$ docker network create -d macvlan -o parent=eth0.5000 bad5
Error response from daemon: vlan id must be between 1-4094, received: 5000
$ docker network create -d macvlan -o parent=eth0.x bad6
Error response from daemon: unable to parse a valid vlan id from: x (ex. eth0.10 for vlan 10)
$ docker network create -d macvlan -o parent=eth9.10 bad7
Error response from daemon: -o parent interface was not found on the host: eth9
$ docker network create -d macvlan -o parent=eth0.1.2 bad8
Error response from daemon: required interface name format is: name.vlan_id, ex. eth0.10 for vlan 10, instead received eth0.1.2
$ docker network ls -q -f name=bad | wc -l
0
```

The mode and `lo` are checked first (from the source, `macvlan_network.go`):

```go
	// verify the macvlan mode from -o macvlan_mode option
	switch config.MacvlanMode {
	case "":
		// default to macvlan bridge mode if -o macvlan_mode is empty
		config.MacvlanMode = modeBridge
	case modeBridge, modePrivate, modePassthru, modeVepa:
		// valid option
	default:
		return nil, fmt.Errorf("requested macvlan mode '%s' is not valid, 'bridge' mode is the macvlan driver default", config.MacvlanMode)
	}

	// loopback is not a valid parent link
	if config.Parent == "lo" {
		return nil, errors.New("loopback interface is not a valid macvlan parent link")
	}

	// With no parent interface, the network is "internal".
	if config.Parent == "" {
		config.Internal = true
	}
```

- `source` is a real kernel mode (ip-link(8) lists `mode source`), but Docker accepts only the four in the table.
- `Bridge` fails: the names are case-sensitive.
- An empty parent is allowed; it makes the network internal (see *No parent* below).

A parent that doesn't exist is taken for a VLAN sub-interface to create (from the source, `macvlan_setup.go`):

```go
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
			return fmt.Errorf("failed to enable %s the macvlan parent link %v", vlanLink.Name, err)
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

- `eth9` has no dot, so `createVlanLink` ends with "invalid subinterface vlan name". The message is about VLAN names, but the problem is that eth9 doesn't exist.
- `eth0.5000`: a VLAN ID is 12 bits, and 0 and 4095 are reserved, so 1 to 4094.
- `eth0.x`: `strconv.Atoi` can't read `x` as a number.
- `eth9.10`: the name is fine, but its parent `eth9` doesn't exist.
- `eth0.1.2`: the name must split into exactly two parts at the dots. For a VLAN on a VLAN, make the links yourself (see *Links you made are yours*).
- None of them left a network behind: `wc -l` counts 0.

Options the driver doesn't know are stored and ignored:

```console runnable
$ docker network create -d macvlan --subnet 10.54.0.0/24 -o parent=eth0 -o com.docker.network.driver.mtu=1400 -o foo=bar opts
9ecaa7cb229232cf1277f9449ab9f2152958d2942f0f10d943157e2b32c98c2e
$ docker network inspect -f '{{.Options}}' opts
map[com.docker.network.driver.mtu:1400 foo:bar parent:eth0]
$ docker run --rm --network opts alpine:3.22 cat /sys/class/net/eth0/mtu
1500
$ docker network rm opts
opts
```

`com.docker.network.driver.mtu` works on bridge networks, but the macvlan driver reads two keys and nothing else (from the source, `macvlan_network.go`):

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
			// parse driver option '-o macvlan_mode'
			config.MacvlanMode = value
		}
	}

	return config
}
```

A macvlan link takes its parent's MTU, 1500 here. A typo like `-o macvlan-mode=private` is ignored the same way, and the network quietly stays in bridge mode.

### Ports

```console runnable
$ docker run -d --name pub --network lan -p 8080:80 --expose 9000 nginx:alpine
7a91987311b0064a9089cfc42c2fa8ef060acee4367e0113cb740537fa3f52bd
$ docker port pub; docker ps -f name=pub --format '{{.Ports}}'
$ grep -h 'macvlan driver does not support' /var/log/dockerd.log | tail -2
time="2026-09-30T21:03:36.488626216Z" level=warning msg="macvlan driver does not support port mappings"
time="2026-09-30T21:03:36.488645550Z" level=warning msg="macvlan driver does not support port exposures"
$ docker rm -f -v pub
pub
```

The container starts; `docker port` and the `PORTS` column are empty, and the only trace is two warnings in the daemon's log (`/var/log/dockerd.log` in the sandbox), from `CreateEndpoint` (from the source, `macvlan_endpoint.go`):

```go
	// disallow portmapping -p
	if opt, ok := epOptions[netlabel.PortMap]; ok {
		if _, ok := opt.([]types.PortBinding); ok {
			if len(opt.([]types.PortBinding)) > 0 {
				log.G(ctx).Warnf("macvlan driver does not support port mappings")
			}
		}
	}
	// disallow port exposure --expose
	if opt, ok := epOptions[netlabel.ExposedPorts]; ok {
		if _, ok := opt.([]types.TransportPort); ok {
			if len(opt.([]types.TransportPort)) > 0 {
				log.G(ctx).Warnf("macvlan driver does not support port exposures")
			}
		}
	}
```

Every port pub listens on is open at its own address; `-p` and `--expose` add nothing and take nothing away.

### MAC addresses

The random MAC address is new at every start. Docker removes a container's endpoints when it stops and creates them again when it starts, and `CreateEndpoint` generates a new address each time:

```console runnable
$ docker exec lanb cat /sys/class/net/eth0/address
5a:6b:4d:40:b2:fd
$ docker restart lanb
lanb
$ docker exec lanb cat /sys/class/net/eth0/address
5a:89:4b:38:f6:71
```

Other machines keep the old address in their neighbour tables until it expires, a DHCP server would see a new client, and a switch port with a MAC limit counts one more address. Give a container that must keep its MAC address one with `--mac-address`:

```console runnable
$ docker run -d --name fixed --network lan --mac-address 02:42:ac:13:fe:09 alpine:3.22 sleep 1d
a84f198eea1db78f1957b1245b291892ee69f24003a2ba650ee087f8eec4bfa2
$ docker exec fixed cat /sys/class/net/eth0/address
02:42:ac:13:fe:09
$ docker inspect -f '{{.NetworkSettings.Networks.lan.MacAddress}} {{.NetworkSettings.Networks.lan.IPAddress}} {{.Config.MacAddress}}' fixed

template parsing error: template: :1:98: executing "" at <.Config.MacAddress>: map has no entry for key "MacAddress"
$ ssh node2 ping -c 1 -W 1 172.19.254.2 >/dev/null; ssh node2 ip neigh show 172.19.254.2
172.19.254.2 dev eth0 lladdr 02:42:ac:13:fe:09 REACHABLE
$ docker restart fixed
fixed
$ docker exec fixed cat /sys/class/net/eth0/address
02:42:ac:13:fe:09
```

- `02:42:ac:13:fe:09`: the second bit of the first byte (`02`) marks a locally administered address, one that no card maker assigned. Use such addresses for containers, so they can't clash with real hardware.
- The `docker inspect` template failed as a whole: in Docker 29, the container's `Config` has no `MacAddress` key any more. The address you ask for belongs to the network endpoint. `docker inspect` templates work on the JSON, so a missing key is an error, and only an empty line and the error were printed.
- node2 knows `172.19.254.2` at the address you chose, and the address survives `docker restart`.

Without the `Config` key:

```console runnable
$ docker run -d --name fixed --network lan --mac-address 02:42:ac:13:fe:09 alpine:3.22 sleep 1d
8f22836cebacade8ed9c752b3bb7f5a8d3739baa645d928c5764b2363dd6cbcb
$ docker inspect -f '{{.NetworkSettings.Networks.lan.MacAddress}} {{.NetworkSettings.Networks.lan.IPAddress}}' fixed
02:42:ac:13:fe:09 172.19.254.2
$ docker inspect -f '{{json .HostConfig.NetworkMode}} {{json .NetworkSettings.Networks.lan.DriverOpts}}' fixed
"lan" null
$ docker network inspect -f '{{range .Containers}}{{.Name}} {{.MacAddress}} {{.IPv4Address}}{{println}}{{end}}' lan
lanb 5a:89:4b:38:f6:71 172.19.254.1/16
fixed 02:42:ac:13:fe:09 172.19.254.2/16
lanweb e6:da:0f:41:bd:53 172.19.254.0/16
$ docker rm -f -v fixed
fixed
```

- `HostConfig.NetworkMode` is `"lan"`, the network `--network` named, and `DriverOpts` is `null`: `--mac-address` applies to that network's endpoint.
- `docker network inspect`'s `Containers` lists each container's MAC address and address: the quickest inventory of what a macvlan network puts on the LAN.

A MAC address can be in use once per parent. A second container with the same one, or a container with the parent's own:

```console runnable
$ docker run --rm --network lan --mac-address 02:42:ac:13:fe:09 alpine:3.22 true
docker: Error response from daemon: failed to set up container networking: failed to add interface veth5a48f98 to sandbox: error setting interface "veth5a48f98" MAC to "02:42:ac:13:fe:09": address already in use

Run 'docker run --help' for more information
$ docker run --rm --network lan --mac-address $(cat /sys/class/net/eth0/address) alpine:3.22 true
docker: Error response from daemon: failed to set up container networking: failed to add interface veth6b47f66 to sandbox: error setting interface "veth6b47f66" MAC to "22:29:85:91:70:21": address already in use

Run 'docker run --help' for more information
```

Docker creates the link, then sets the MAC address you asked for while moving it into the container. The kernel refuses (from the source: kernel, `macvlan_set_mac_address` and `macvlan_addr_busy`):

```c
static int macvlan_set_mac_address(struct net_device *dev, void *p)
{
	struct macvlan_dev *vlan = netdev_priv(dev);
	struct sockaddr *addr = p;

	if (!is_valid_ether_addr(addr->sa_data))
		return -EADDRNOTAVAIL;

	/* If the addresses are the same, this is a no-op */
	if (ether_addr_equal(dev->dev_addr, addr->sa_data))
		return 0;

	if (vlan->mode == MACVLAN_MODE_PASSTHRU) {
		macvlan_set_addr_change(vlan->port);
		return dev_set_mac_address(vlan->lowerdev, addr, NULL);
	}

	if (macvlan_addr_busy(vlan->port, addr->sa_data))
		return -EADDRINUSE;
```

```c
static bool macvlan_addr_busy(const struct macvlan_port *port,
			      const unsigned char *addr)
{
	/* Test to see if the specified address is
	 * currently in use by the underlying device or
	 * another macvlan.
	 */
	if (!macvlan_passthru(port) && !macvlan_addr_change(port) &&
	    ether_addr_equal_64bits(port->dev->dev_addr, addr))
		return true;

	if (macvlan_hash_lookup(port, addr))
		return true;

	return false;
```

- `macvlan_addr_busy` is true for the parent's own address and for any address another link on the same parent has (`macvlan_hash_lookup`), so the error is `EADDRINUSE`, printed as "address already in use".
- `vethXXX` is the link's temporary name, before it becomes `eth0`.
- The passthru branch is the exception, and changes the parent's own address (see *The four modes*).

`--mac-address` applies to the first network only. `--network`'s long form sets it per network, which is also how you give a MAC address on the second network of a container:

```console runnable
$ docker run --rm --network name=lan,mac-address=02:42:ac:13:fe:0a alpine:3.22 cat /sys/class/net/eth0/address
02:42:ac:13:fe:0a
```

```command
id: mac-per-network
question: "Run `app` (nginx:alpine) detached on the network `lan` with the MAC address `02:42:ac:13:fe:40`, using `--network`'s long form instead of `--mac-address`."
accept:
  - docker run -d --name app --network name=lan,mac-address=02:42:ac:13:fe:40 nginx:alpine
  - docker run --name app -d --network name=lan,mac-address=02:42:ac:13:fe:40 nginx:alpine
pattern: '^docker (container )?run ((-d|--detach) --name[ =]app|--name[ =]app (-d|--detach)) --network[ =]name=lan,mac-address=02:42:ac:13:fe:40 nginx:alpine$'
placeholder: docker run …
```

```task
id: fixed-mac
title: A MAC address that stays
goal: "An old license server on the LAN only answers a client with the MAC address `02:42:ac:13:fe:32`. The macvlan network **lan** exists on node1. Run **license** (nginx:alpine) on lan at `172.19.254.50` with that MAC address, so that it keeps both across `docker restart` and node2 finds it at that MAC address."
hints:
  - "Without a MAC address of your own, the driver picks a random one at every start."
  - "`--ip` and `--mac-address`, or `--network name=lan,ip=…,mac-address=…`."
setup: |
  for n in $(docker network ls -q -f driver=macvlan) $(docker network ls -q -f driver=ipvlan); do
    docker ps -aq -f network=$n | xargs -r docker rm -f -v >/dev/null
    docker network rm $n >/dev/null
  done
  eval "$(sandbox-lan)"
  docker network create -d macvlan --subnet "$SUBNET" --gateway "$GATEWAY" --ip-range "$RANGE" -o parent=eth0 lan >/dev/null
  true
checks:
  - name: after a restart, license still has its address and MAC address
    run: docker restart license >/dev/null && docker exec license cat /sys/class/net/eth0/address && docker inspect -f '{{.NetworkSettings.Networks.lan.IPAddress}}' license
    expect: |-
      02:42:ac:13:fe:32
      172.19.254.50
  - name: node2 finds license at that MAC address
    run: ssh node2 "curl -s -o /dev/null --max-time 3 172.19.254.50; ip neigh show 172.19.254.50" | grep -o -i '02:42:ac:13:fe:32'
    expect: 02:42:ac:13:fe:32
    within: 10
solution: |
  docker run -d --name license --network lan --ip 172.19.254.50 --mac-address 02:42:ac:13:fe:32 nginx:alpine
```

### No parent: a dummy link

A macvlan network without `-o parent`:

```console runnable
$ docker network create -d macvlan --subnet 10.52.0.0/24 --gateway 10.52.0.1 iso
7d0210a42fe7c7f044e48e7384bc38a19b67a85345882ff298b8c8290c14fcbd
$ docker network inspect -f '{{.Internal}} {{.Options}}' iso
false map[]
$ docker network ls --no-trunc -f name=iso --format '{{.ID}}'
7d0210a42fe7c7f044e48e7384bc38a19b67a85345882ff298b8c8290c14fcbd
$ ip -d link show type dummy
65: dm-7d0210a42fe7: <BROADCAST,NOARP,UP,LOWER_UP> mtu 1500 qdisc noqueue state UNKNOWN mode DEFAULT group default
    link/ether 0e:03:06:6a:dd:8f brd ff:ff:ff:ff:ff:ff promiscuity 0 allmulti 0 minmtu 0 maxmtu 0
    dummy addrgenmode eui64 numtxqueues 1 numrxqueues 1 gso_max_size 65536 gso_max_segs 65535 tso_max_size 65536 tso_max_segs 65535 gro_max_size 65536 gso_ipv4_max_size 65536 gro_ipv4_max_size 65536
$ docker run --rm --network iso alpine:3.22 ip route
10.52.0.0/24 dev eth0 scope link  src 10.52.0.2
$ docker network rm iso
iso
$ ip link show type dummy
```

- The driver made its own parent, `dm-7d0210a42fe7`: `dm-` and the first 12 characters of the network's ID. A dummy link is an interface with no wire; its `NOARP` flag means it answers no ARP.
- The container got `10.52.0.2`, since the gateway you named takes `.1`, but **no default route**, although you named a gateway and `Internal` says `false`.
- `docker network rm` removed the dummy link again.

The driver sets its own `Internal` flag when the parent is empty (lines 233 to 236 above), and `Join` adds a gateway only for networks that aren't internal (the `if !n.config.Internal` around the gateway code above). The dummy link comes from `CreateNetwork`, and `createNetwork` makes it when the parent doesn't exist; the same code creates a missing VLAN link, and marks who owns it (from the source, `macvlan_network.go` and `macvlan_setup.go`):

```go
	// if parent interface not specified, create a dummy type link to use named dummy+net_id
	if config.Parent == "" {
		config.Parent = getDummyName(config.ID)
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
	} else {
		// Check and mark this network if the interface was created for another network
		for _, testN := range d.getNetworks() {
			if config.Parent == testN.config.Parent && testN.config.CreatedSlaveLink {
				config.CreatedSlaveLink = true
				break
			}
		}
	}
```

```go
const (
	dummyPrefix   = "dm-" // prefix for dummy macvlan parent interfaces.
	dummyIDLength = 12    // length for dummy parent interface IDs.
)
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

The debug message states what that means: "Empty -o parent= flags limit communications to other containers inside of network". Containers on iso on the same node reach each other, and nothing else.

### `--internal` with a parent

With a parent, `--internal` is a different thing. The network create reference describes it for all drivers (from the reference):

> Containers on an internal network may communicate between each other, but not with any other network, as no default route is configured and firewall rules are set up to drop all traffic to or from other networks.

An internal network on the LAN, with its own range:

```console runnable
$ eval "$(sandbox-lan)"; docker network create -d macvlan --internal --subnet "$SUBNET" --ip-range 172.19.253.0/24 -o parent=eth0 inl
03e1227d1164b7786b6dff456acc159e53219e8945e446fd23ee8a575b4840c4
$ docker run -d --name inweb --network inl --ip 172.19.253.10 nginx:alpine
7b5c3338cc98c0b054843779b6ba063b796e6eebce3beeea192bd96d8c2c3049
$ docker exec inweb ip route
172.19.0.0/16 dev eth0 scope link  src 172.19.253.10
$ ssh node2 "curl -s -m 3 -o /dev/null -w '%{http_code}\n' 172.19.253.10"
200
$ docker exec inweb ping -c 1 -W 1 172.19.254.0
PING 172.19.254.0 (172.19.254.0): 56 data bytes
64 bytes from 172.19.254.0: seq=0 ttl=64 time=0.122 ms

--- 172.19.254.0 ping statistics ---
1 packets transmitted, 1 packets received, 0% packet loss
round-trip min/avg/max = 0.122/0.122/0.122 ms
$ docker exec inweb ping -c 1 -W 1 1.1.1.1
PING 1.1.1.1 (1.1.1.1): 56 data bytes
ping: sendto: Network unreachable
$ docker rm -f -v inweb
inweb
$ docker network rm inl ng
inl
ng
```

- No default route, and that's all `--internal` changed: node2 reaches inweb, and inweb reaches lanweb on another macvlan network, because they are all on the same LAN.
- `sendto: Network unreachable`: without a default route, the kernel has nowhere to send `1.1.1.1`.
- No firewall rule is involved. Macvlan traffic doesn't pass through node1's IP stack, so node1's iptables rules couldn't filter it anyway.

An internal macvlan network keeps the whole LAN subnet reachable. To cut containers off the LAN, give them no parent, or a VLAN that nothing else is on.

## The four modes

`macvlan_mode` sets the kernel's mode for each container's link (from the source, `macvlan_setup.go`):

```go
// setMacVlanMode setter for one of the four macvlan port types
func setMacVlanMode(mode string) (netlink.MacvlanMode, error) {
	switch mode {
	case modePrivate:
		return netlink.MACVLAN_MODE_PRIVATE, nil
	case modeVepa:
		return netlink.MACVLAN_MODE_VEPA, nil
	case modeBridge:
		return netlink.MACVLAN_MODE_BRIDGE, nil
	case modePassthru:
		return netlink.MACVLAN_MODE_PASSTHRU, nil
	default:
		return 0, fmt.Errorf("unknown macvlan mode: %s", mode)
	}
}
```

ip-link(8) describes the four modes (from the docs: ip-link(8)):

> mode private - Do not allow communication between macvlan instances on the same physical interface, even if the external switch supports hairpin mode.
>
> mode vepa - Virtual Ethernet Port Aggregator mode. Data from one macvlan instance to the other on the same physical interface is transmitted over the physical interface. Either the attached switch needs to support hairpin mode, or there must be a TCP/IP router forwarding the packets in order to allow communication. This is the default mode.
>
> mode bridge - In bridge mode, all endpoints are directly connected to each other, communication is not redirected through the physical interface's peer.
>
> mode passthru [ nopromisc ] - This mode gives more power to a single endpoint, usually in macvtap mode. It is not allowed for more than one endpoint on the same physical interface. All traffic will be forwarded to this endpoint, allowing virtio guests to change MAC address or set promiscuous mode in order to bridge the interface or create vlan interfaces on top of it. By default, this mode forces the underlying interface into promiscuous mode. Passing the nopromisc flag prevents this, so the promisc flag may be controlled using standard tools.

"This is the default mode" is the kernel's default, for `ip link add`. Docker's default is bridge, which you've been using all along: containers on the same parent reach each other directly, through `dev_forward_skb` in `macvlan_queue_xmit`. The other three run on the lab LAN, with hairpin off unless the text says otherwise.

### private

```console runnable
$ docker network create -d macvlan --subnet 10.99.0.0/24 -o parent=lanA -o macvlan_mode=private hp
7d68a83535d44fb4bb8a4122f6c1d41af3d2093c9b10ba31b5c2613ceefa53ba
$ docker run -d --name p1 --network hp --ip 10.99.0.11 alpine:3.22 sleep 1d
f9d1eea377242f6d158d63ac5a037991450c99f23cb207d29c22fb4ae0c1722d
$ docker run -d --name p2 --network hp --ip 10.99.0.12 alpine:3.22 sleep 1d
558172fc8e6e50f1a715bdd5cd835fe386f82cffe40c5e91fe31290c6c741e21
$ sudo nsenter -t $(docker inspect -f '{{.State.Pid}}' p1) -n ip -d link show eth0 | grep -o 'macvlan mode [a-z]*'
macvlan mode private
$ docker exec p1 ping -c 1 -W 1 p2
PING p2 (10.99.0.12): 56 data bytes

--- p2 ping statistics ---
1 packets transmitted, 0 packets received, 100% packet loss
$ docker exec p1 ping -c 1 -W 1 10.99.0.2
PING 10.99.0.2 (10.99.0.2): 56 data bytes
64 bytes from 10.99.0.2: seq=0 ttl=64 time=0.187 ms

--- 10.99.0.2 ping statistics ---
1 packets transmitted, 1 packets received, 0% packet loss
round-trip min/avg/max = 0.187/0.187/0.187 ms
$ sudo ip netns exec other ping -c 1 -W 1 10.99.0.12
PING 10.99.0.12 (10.99.0.12) 56(84) bytes of data.
64 bytes from 10.99.0.12: icmp_seq=1 ttl=64 time=0.135 ms

--- 10.99.0.12 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.135/0.135/0.135/0.000 ms
```

p1 and p2 can't reach each other, and both reach the rest of the LAN. The name `p2` still resolved: Docker's DNS server answers inside each container, whatever the mode. Hairpin on doesn't help, as ip-link(8) promises:

```console runnable
$ sudo bridge link set dev lanA-p hairpin on
$ docker exec p1 ping -c 1 -W 1 p2
PING p2 (10.99.0.12): 56 data bytes

--- p2 ping statistics ---
1 packets transmitted, 0 packets received, 100% packet loss
```

The reason is ARP. p1's broadcast "who has 10.99.0.12" goes out to the bridge and comes back, and the kernel delivers a broadcast from a private link only back to that link (from the source: kernel, `macvlan_handle_frame`):

```c
	if (is_multicast_ether_addr(eth->h_dest)) {
		unsigned int hash;

		skb = ip_check_defrag(dev_net(skb->dev), skb, IP_DEFRAG_MACVLAN);
		if (!skb)
			return RX_HANDLER_CONSUMED;
		*pskb = skb;
		eth = eth_hdr(skb);
		if (macvlan_forward_source(skb, port, eth->h_source)) {
			kfree_skb(skb);
			return RX_HANDLER_CONSUMED;
		}
		src = macvlan_hash_lookup(port, eth->h_source);
		if (src && src->mode != MACVLAN_MODE_VEPA &&
		    src->mode != MACVLAN_MODE_BRIDGE) {
			/* forward to original port. */
			vlan = src;
			ret = macvlan_broadcast_one(skb, vlan, eth, 0) ?:
			      __netif_rx(skb);
			handle_res = RX_HANDLER_CONSUMED;
			goto out;
		}

		hash = mc_hash(NULL, eth->h_dest);
		if (test_bit(hash, port->bc_filter))
			macvlan_broadcast_enqueue(port, src, skb);
		else if (test_bit(hash, port->mc_filter))
			macvlan_multicast_rx(port, src, skb);

		return RX_HANDLER_PASS;
	}

	if (macvlan_forward_source(skb, port, eth->h_source)) {
		kfree_skb(skb);
		return RX_HANDLER_CONSUMED;
	}
	if (macvlan_passthru(port))
		vlan = list_first_or_null_rcu(&port->vlans,
					      struct macvlan_dev, list);
	else
		vlan = macvlan_hash_lookup(port, eth->h_dest);
	if (!vlan || vlan->mode == MACVLAN_MODE_SOURCE)
		return RX_HANDLER_PASS;
```

`src` is the macvlan link whose MAC address the broadcast came from. If it's neither vepa nor bridge (so private or passthru), the frame goes to that link alone. The unicast path below it looks up the link by destination MAC address, with no check of the source's mode. p2 never hears the question, and p1 never learns p2's MAC address. Give both containers each other's MAC address by hand, from node1:

```console runnable
$ sudo nsenter -t $(docker inspect -f '{{.State.Pid}}' p1) -n ip neigh replace 10.99.0.12 lladdr fa:10:9f:57:fa:1d dev eth0 nud permanent
$ sudo nsenter -t $(docker inspect -f '{{.State.Pid}}' p2) -n ip neigh replace 10.99.0.11 lladdr c6:ae:64:73:b4:da dev eth0 nud permanent
$ docker exec p1 ping -c 1 -W 1 p2
PING p2 (10.99.0.12): 56 data bytes
64 bytes from 10.99.0.12: seq=0 ttl=64 time=0.045 ms

--- p2 ping statistics ---
1 packets transmitted, 1 packets received, 0% packet loss
round-trip min/avg/max = 0.045/0.045/0.045 ms
$ sudo bridge link set dev lanA-p hairpin off
$ docker exec p1 ping -c 1 -W 1 p2
PING p2 (10.99.0.12): 56 data bytes

--- p2 ping statistics ---
1 packets transmitted, 0 packets received, 100% packet loss
$ docker rm -f -v p1 p2
p1
p2
$ docker network rm hp
hp
```

- `ip neigh replace … lladdr … nud permanent` adds a neighbour entry that never expires: p2's MAC address in p1's table, and p1's in p2's.
- With hairpin on, the ping works: unicast frames come back from the bridge and the kernel delivers them by destination MAC address, whatever the source link's mode (`macvlan_hash_lookup` on `h_dest` in the excerpt above).
- With hairpin off, it fails again: private mode never forwards between links inside node1.

So private mode stops containers from finding each other; it doesn't filter frames. Changing a neighbour table needs `CAP_NET_ADMIN`, which Docker doesn't give containers by default; here node1 did it from outside.

### vepa

vepa sends everything out through the parent, even to a link on the same parent, and relies on the switch to send it back:

```bash runnable
(timeout 4 sudo tcpdump -eni lanA -c 8 'icmp or arp' > ~/t4.txt 2>&1 &)
```

```console runnable
$ docker network create -d macvlan --subnet 10.99.0.0/24 -o parent=lanA -o macvlan_mode=vepa hv
c3b926d2cb6a16d6954da3cd74f215c1fe65ac577dab0e24208ea6a5ca505023
$ docker run -d --name v1 --network hv --ip 10.99.0.11 alpine:3.22 sleep 1d
42427218dea719358ce8f8e9a56084b6a9334f65879e09010dcf31840358b278
$ docker run -d --name v2 --network hv --ip 10.99.0.12 alpine:3.22 sleep 1d
e22a527af8eccc03770cfbc4ebabeaf963252f55b983e67463ca7a70436bdd63
$ docker exec v1 ping -c 1 -W 1 v2
PING v2 (10.99.0.12): 56 data bytes

--- v2 ping statistics ---
1 packets transmitted, 0 packets received, 100% packet loss
$ sudo bridge link set dev lanA-p hairpin on
$ docker exec v1 ping -c 1 -W 1 v2
PING v2 (10.99.0.12): 56 data bytes
64 bytes from 10.99.0.12: seq=0 ttl=64 time=0.466 ms

--- v2 ping statistics ---
1 packets transmitted, 1 packets received, 0% packet loss
round-trip min/avg/max = 0.466/0.466/0.466 ms
$ cat ~/t4.txt
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on lanA, link-type EN10MB (Ethernet), snapshot length 262144 bytes
21:04:34.472519 f6:50:15:3e:51:d6 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 10.99.0.12 tell 10.99.0.11, length 28
21:04:34.472562 f6:50:15:3e:51:d6 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 10.99.0.12 tell 10.99.0.11, length 28
21:04:34.472625 aa:58:0d:bf:33:cc > f6:50:15:3e:51:d6, ethertype ARP (0x0806), length 42: Reply 10.99.0.12 is-at aa:58:0d:bf:33:cc, length 28
21:04:34.472629 aa:58:0d:bf:33:cc > f6:50:15:3e:51:d6, ethertype ARP (0x0806), length 42: Reply 10.99.0.12 is-at aa:58:0d:bf:33:cc, length 28
21:04:34.472632 f6:50:15:3e:51:d6 > aa:58:0d:bf:33:cc, ethertype IPv4 (0x0800), length 98: 10.99.0.11 > 10.99.0.12: ICMP echo request, id 7, seq 0, length 64
21:04:34.472652 f6:50:15:3e:51:d6 > aa:58:0d:bf:33:cc, ethertype IPv4 (0x0800), length 98: 10.99.0.11 > 10.99.0.12: ICMP echo request, id 7, seq 0, length 64
21:04:34.472700 aa:58:0d:bf:33:cc > f6:50:15:3e:51:d6, ethertype IPv4 (0x0800), length 98: 10.99.0.12 > 10.99.0.11: ICMP echo reply, id 7, seq 0, length 64
21:04:34.472704 aa:58:0d:bf:33:cc > f6:50:15:3e:51:d6, ethertype IPv4 (0x0800), length 98: 10.99.0.12 > 10.99.0.11: ICMP echo reply, id 7, seq 0, length 64
8 packets captured
12 packets received by filter
0 packets dropped by kernel
$ docker exec v1 cat /sys/class/net/eth0/address; docker exec v2 cat /sys/class/net/eth0/address
f6:50:15:3e:51:d6
aa:58:0d:bf:33:cc
$ sudo bridge link set dev lanA-p hairpin off
$ docker rm -f -v v1 v2
v1
v2
$ docker network rm hv
hv
```

- Without hairpin: no reply. With hairpin: it works.
- The capture on lanA (started in the background before the second ping) shows every frame twice: once out to the bridge and once back. Each carries the containers' own MAC addresses, `f6:50:15:3e:51:d6` and `aa:58:0d:bf:33:cc`. `8 packets captured` is where `-c 8` stopped; the filter had seen 12.
- A vepa link's unicast frames always go out: `macvlan_queue_xmit` only short-cuts bridge mode.

The broadcast rules for each mode (from the source: kernel, `macvlan_multicast_rx`):

```c
static void macvlan_multicast_rx(const struct macvlan_port *port,
				 const struct macvlan_dev *src,
				 struct sk_buff *skb)
{
	if (!src)
		/* frame comes from an external address */
		macvlan_broadcast(skb, port, NULL,
				  MACVLAN_MODE_PRIVATE |
				  MACVLAN_MODE_VEPA    |
				  MACVLAN_MODE_PASSTHRU|
				  MACVLAN_MODE_BRIDGE);
	else if (src->mode == MACVLAN_MODE_VEPA)
		/* flood to everyone except source */
		macvlan_broadcast(skb, port, src->dev,
				  MACVLAN_MODE_VEPA |
				  MACVLAN_MODE_BRIDGE);
	else
		/*
		 * flood only to VEPA ports, bridge ports
		 * already saw the frame on the way out.
		 */
		macvlan_broadcast(skb, port, src->dev,
				  MACVLAN_MODE_VEPA);
}
```

- A broadcast from outside goes to links in every mode.
- One that comes back from a vepa link goes to every vepa and bridge link except the source.
- One from a bridge link goes only to vepa links: the bridge links already got it on the way out (the `macvlan_broadcast` call in `macvlan_queue_xmit`).

vepa is for networks where the switch must see and filter all traffic, even between containers on one machine: the switch's access lists and monitoring then apply to it. It needs a switch port with hairpin (reflective relay) on.

### Several modes on one parent

Networks in different modes can share a parent, except passthru:

```console runnable
$ docker network create -d macvlan --subnet 10.99.0.0/24 -o parent=lanA -o macvlan_mode=bridge mb
c95fa4dfb39b46b0b1318c42f16d3e5ff56482b5a839c6af9bd23292ed540ef1
$ docker network create -d macvlan --subnet 10.98.0.0/24 -o parent=lanA -o macvlan_mode=private mp
88c873b013bb7033ac9760a1dddef01dd6aeccb718ac03e6635a854cb286a233
$ docker network create -d macvlan --subnet 10.97.0.0/24 -o parent=lanA -o macvlan_mode=passthru mpt
Error response from daemon: cannot use mode passthru, macvlan network c95fa4dfb39b46b0b1318c42f16d3e5ff56482b5a839c6af9bd23292ed540ef1 is already using parent interface lanA
$ docker network rm mb mp
mb
mp
```

Each link has its own mode. A bridge-mode link and a private one on the same parent don't reach each other directly: `macvlan_queue_xmit` short-cuts only to bridge-mode destinations.

### passthru

One container takes the parent over, including its MAC address:

```console runnable
$ cat /sys/class/net/lanA/address; ip -d link show lanA | grep -o 'promiscuity [0-9]*'
5a:b0:e4:96:52:87
promiscuity 0
$ docker network create -d macvlan --subnet 10.99.0.0/24 -o parent=lanA -o macvlan_mode=passthru hpt
80970c38db96c5a7bc7e36c11c883e864550589f444e90ba0da9f77b5e336592
$ docker run -d --name pt1 --network hpt --ip 10.99.0.11 alpine:3.22 sleep 1d
0e3ad5243b200dfe2cf612cb4482d168e71996f99123a1277d65481a6a400246
$ docker exec pt1 cat /sys/class/net/eth0/address
be:82:88:8c:c9:0b
$ cat /sys/class/net/lanA/address; ip -d link show lanA | grep -o 'promiscuity [0-9]*'
be:82:88:8c:c9:0b
promiscuity 1
$ docker rm -f -v pt1
pt1
$ cat /sys/class/net/lanA/address; ip -d link show lanA | grep -o 'promiscuity [0-9]*'
5a:b0:e4:96:52:87
promiscuity 0
$ docker network rm hpt
hpt
```

lanA's MAC address became pt1's, `be:82:88:8c:c9:0b`, lanA went into promiscuous mode, and both were put back when pt1 was removed. Four pieces of the kernel do that (from the source: kernel):

```c
	if (vlan->mode == MACVLAN_MODE_PASSTHRU) {
		if (port->count) {
			err = -EINVAL;
			goto destroy_macvlan_port;
		}
		macvlan_set_passthru(port);
		eth_hw_addr_inherit(dev, lowerdev);
	}
```

```c
	if (vlan->mode == MACVLAN_MODE_PASSTHRU) {
		macvlan_set_addr_change(vlan->port);
		return dev_set_mac_address(vlan->lowerdev, addr, NULL);
	}
```

```c
	if (macvlan_passthru(vlan->port)) {
		if (!(vlan->flags & MACVLAN_FLAG_NOPROMISC)) {
			err = dev_set_promiscuity(lowerdev, 1);
			if (err < 0)
				goto out;
		}
		goto hash_add;
```

```c
	/* If the lower device address has been changed by passthru
	 * macvlan, put it back.
	 */
	if (macvlan_passthru(port) &&
	    !ether_addr_equal(port->dev->dev_addr, port->perm_addr)) {
		struct sockaddr sa;

		sa.sa_family = port->dev->type;
		memcpy(&sa.sa_data, port->perm_addr, port->dev->addr_len);
		dev_set_mac_address(port->dev, &sa, NULL);
	}
```

1. A new passthru link marks the parent's port as passthru and first inherits the parent's MAC address (`eth_hw_addr_inherit`).
2. Docker then sets the container's random MAC address on the link. In passthru mode that changes the parent's address instead (`dev_set_mac_address(vlan->lowerdev, …)`).
3. Opening the link sets the parent promiscuous, unless the link was made with `nopromisc`, which Docker doesn't use.
4. When the last link goes, the kernel puts the parent's permanent address back.

What pt1 and node1 can reach:

```console runnable
$ docker network create -d macvlan --subnet 10.99.0.0/24 -o parent=lanA -o macvlan_mode=passthru hpt
2fcfb5f7dae81f19f3e09ded0dc9e70488be6d90f5a781ca6da663405627c360
$ docker run -d --name pt1 --network hpt --ip 10.99.0.11 alpine:3.22 sleep 1d
1e6aec0a381002c428b1a7593652b560e3361af9263f9d48ed662b317a4d4433
$ docker exec pt1 ip link show eth0
72: eth0@if43: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UP
    link/ether 66:be:67:a8:a9:33 brd ff:ff:ff:ff:ff:ff
$ sudo nsenter -t $(docker inspect -f '{{.State.Pid}}' pt1) -n ip -d link show eth0 | grep -o 'macvlan mode [a-z]*'
macvlan mode passthru
$ sudo ip netns exec other ping -c 1 -W 1 10.99.0.11
PING 10.99.0.11 (10.99.0.11) 56(84) bytes of data.
64 bytes from 10.99.0.11: icmp_seq=1 ttl=64 time=0.126 ms

--- 10.99.0.11 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.126/0.126/0.126/0.000 ms
$ ping -c 1 -W 1 10.99.0.11
PING 10.99.0.11 (10.99.0.11) 56(84) bytes of data.

--- 10.99.0.11 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms
$ ip addr show lanA
43: lanA@lanA-p: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000
    link/ether 66:be:67:a8:a9:33 brd ff:ff:ff:ff:ff:ff
    inet 10.99.0.1/24 scope global lanA
       valid_lft forever preferred_lft forever
    inet6 fe80::58b0:e4ff:fe96:5287/64 scope link proto kernel_ll
       valid_lft forever preferred_lft forever
$ docker run --rm --network hpt alpine:3.22 true
docker: Error response from daemon: failed to set up container networking: failed to create the macvlan port: invalid argument

Run 'docker run --help' for more information
$ docker rm -f -v pt1
pt1
$ docker network rm hpt
hpt
```

- `other` reaches pt1. node1 doesn't: in passthru mode, every frame that arrives on lanA goes to pt1 (`list_first_or_null_rcu` in lines 498 to 500 above), so node1's own lanA receives nothing while pt1 runs.
- `ip addr show lanA`: lanA has pt1's MAC address, `66:be:67:a8:a9:33` in this run. Its IPv6 link-local address `fe80::58b0:e4ff:fe96:5287` was built from its original address `5a:b0:e4:96:52:87` and didn't change.
- A second container fails with "invalid argument", `EINVAL` from the kernel:

```c
	port = macvlan_port_get_rtnl(lowerdev);

	/* Only 1 macvlan device can be created in passthru mode */
	if (macvlan_passthru(port)) {
		/* The macvlan port must be not created this time,
		 * still goto destroy_macvlan_port for readability.
		 */
		err = -EINVAL;
		goto destroy_macvlan_port;
	}
```

Docker wraps it in its own message, "failed to create the macvlan port" (from the source, `macvlan_setup.go`):

```go
	if err := ns.NlHandle().LinkAdd(macvlan); err != nil {
		// If a user creates a macvlan and ipvlan on same parent, only one slave iface can be active at a time.
		return "", fmt.Errorf("failed to create the macvlan port: %v", err)
```

Passthru is for one container that needs the whole interface: one that changes its own MAC address, runs in promiscuous mode, or makes VLAN links of its own. Usually the parent is a dedicated card or a VLAN link, since the node loses it while the container runs.

```quiz
id: private-hairpin
question: "Two containers are on a macvlan network in private mode, and the switch port has hairpin on. Neither has a static neighbour entry. Can they ping each other?"
options:
  - text: "No: their ARP broadcasts come back from the switch, but the kernel delivers a broadcast from a private link only to that link"
    correct: true
  - text: "Yes: hairpin sends their traffic back to the parent"
    why: "It does, but the ARP requests never reach the other container, so neither learns the other's MAC address."
  - text: "Yes, but only by name through Docker's DNS server"
    why: "DNS gives the address; reaching it still needs ARP."
  - text: "No, because private mode drops all frames between links, unicast too"
    why: "With static neighbour entries and hairpin on, unicast frames do get through."
explain: "`macvlan_handle_frame` sends a broadcast from a private (or passthru) link back to its source only. vepa needs hairpin; private blocks discovery even with it."
```

```quiz
id: passthru-mac
question: "The parent `eth1` has MAC address `aa:aa:aa:aa:aa:01`. A container starts on a passthru macvlan network on eth1 with the random MAC address `5e:11:22:33:44:55`. What does `cat /sys/class/net/eth1/address` print on the node while it runs, and after it's removed?"
options:
  - text: "`5e:11:22:33:44:55`, then `aa:aa:aa:aa:aa:01` again"
    correct: true
  - text: "`aa:aa:aa:aa:aa:01` both times: the container's link has its own address"
    why: "In passthru mode, setting the link's MAC address sets the parent's."
  - text: "`5e:11:22:33:44:55` both times, until the node reboots"
    why: "When the last link goes, the kernel restores the parent's permanent address."
  - text: "The container can't start: passthru refuses random MAC addresses"
    why: "It starts; only a second link on the same parent is refused."
explain: "`macvlan_set_mac_address` changes the lower device's address for a passthru link, and `macvlan_port_destroy` puts the permanent address back."
```

## VLAN parents

A parent can be a VLAN sub-interface: `eth0.30` is eth0 carrying 802.1Q VLAN 30. The docs call this "802.1Q trunk bridge mode" (from the docs):

> If you specify a `parent` interface name with a dot included, such as `eth0.50`, Docker interprets that as a sub-interface of `eth0` and creates the sub-interface automatically.

```console runnable
$ docker network create -d macvlan --subnet 10.30.0.0/24 --gateway 10.30.0.1 -o parent=eth0.30 vlan30
4c444a25b5cffa91d70ff6c5924301308026ce16d13739b2b0e90f304af8fb94
$ ip -d link show eth0.30
79: eth0.30@eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default
    link/ether 22:29:85:91:70:21 brd ff:ff:ff:ff:ff:ff promiscuity 0 allmulti 0 minmtu 0 maxmtu 65535
    vlan protocol 802.1Q id 30 <REORDER_HDR> addrgenmode eui64 numtxqueues 1 numrxqueues 1 gso_max_size 65536 gso_max_segs 65535 tso_max_size 524280 tso_max_segs 65535 gro_max_size 65536 gso_ipv4_max_size 65536 gro_ipv4_max_size 65536
```

- `eth0.30@eth0`: a VLAN link on eth0, created by Docker since it didn't exist.
- `link/ether 22:29:85:91:70:21`: a VLAN link has its parent's MAC address. The containers' macvlan links on it still have their own.
- `vlan protocol 802.1Q id 30`: frames leaving through it get a VLAN 30 tag.
- `<REORDER_HDR>`, on by default, makes the link look like plain Ethernet: the tag is added as a frame leaves through `eth0` and removed as one arrives (ip-link(8): "specifies whether ethernet headers are reordered or not (default is on)").

Several networks can share one VLAN link, and the switch port must be a trunk that carries the VLAN:

```console runnable
$ docker network create -d macvlan --subnet 10.31.0.0/24 -o parent=eth0.30 vlan30b
103196d0677d81375e203893041163909ceb1160bb40f1ac6d943024c744fed4
$ docker network inspect -f '{{.Name}} {{.Options}}' vlan30 vlan30b
vlan30 map[parent:eth0.30]
vlan30b map[parent:eth0.30]
$ docker run -d --name tagged --network vlan30 --ip 10.30.0.10 nginx:alpine
8857a57864123a7695e5c1a1cb3bf65f388886036c920dc761033647e66bc340
```

node2 joins VLAN 30 by hand, the same way Docker did on node1, and reaches tagged. The sandbox LAN carries tagged frames like a trunk:

```console runnable
$ ssh node2 sudo ip link add link eth0 name eth0.30 type vlan id 30
$ ssh node2 sudo ip addr add 10.30.0.99/24 dev eth0.30
$ ssh node2 sudo ip link set eth0.30 up
$ ssh node2 curl -sI 10.30.0.10 | head -1
HTTP/1.1 200 OK
```

A capture on node2's `eth0`, the untagged interface under its VLAN link, ran during one ping from node2:

```bash runnable
ssh node2 'rm -f ~/t5.txt; (timeout 5 sudo tcpdump -eni eth0 -c 30 vlan > ~/t5.txt 2>&1 &)'
ssh node2 ping -c 1 -W 1 10.30.0.10 > /dev/null
```

```console runnable
$ ssh node2 "grep 'ICMP echo' ~/t5.txt"
21:05:28.959842 d2:9b:47:e7:4f:46 > e2:d9:cb:e8:85:2a, ethertype 802.1Q (0x8100), length 102: vlan 30, p 0, ethertype IPv4 (0x0800), 10.30.0.99 > 10.30.0.10: ICMP echo request, id 2947, seq 0, length 64
21:05:28.959872 e2:d9:cb:e8:85:2a > d2:9b:47:e7:4f:46, ethertype 802.1Q (0x8100), length 102: vlan 30, p 0, ethertype IPv4 (0x0800), 10.30.0.10 > 10.30.0.99: ICMP echo reply, id 2947, seq 0, length 64
$ docker exec tagged cat /sys/class/net/eth0/address
e2:d9:cb:e8:85:2a
$ docker exec tagged ping -c 1 -W 1 172.19.0.4
PING 172.19.0.4 (172.19.0.4): 56 data bytes

--- 172.19.0.4 ping statistics ---
1 packets transmitted, 0 packets received, 100% packet loss
```

- `ethertype 802.1Q (0x8100)`, `vlan 30, p 0`: the tag, with VLAN ID 30 and priority 0. The frame inside is ordinary IPv4.
- The reply comes from `e2:d9:cb:e8:85:2a`, tagged's own MAC address.
- tagged can't reach node2's untagged address `172.19.0.4`: it isn't on VLAN 30, and the gateway `10.30.0.1` that would route between the two doesn't exist in the sandbox.

The VLAN link belongs to the networks that use it. Removing one of them keeps it; removing the last one deletes it:

```console runnable
$ docker rm -f -v tagged
tagged
$ docker network rm vlan30
vlan30
$ ip -o link show eth0.30
79: eth0.30@eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default \    link/ether 22:29:85:91:70:21 brd ff:ff:ff:ff:ff:ff
$ docker network rm vlan30b
vlan30b
$ ip -o link show eth0.30
Device "eth0.30" does not exist.
```

`DeleteNetwork` deletes the link only when this driver created it and this network is its last user (from the source, `macvlan_network.go`):

```go
// DeleteNetwork deletes the network for the specified driver type
func (d *driver) DeleteNetwork(nid string) error {
	n := d.network(nid)
	if n == nil {
		return fmt.Errorf("network id %s not found", nid)
	}
	// if the driver created the slave interface and this network is the last user, delete it, otherwise leave it
	if n.config.CreatedSlaveLink && parentExists(n.config.Parent) && d.parentHasSingleUser(n.config.Parent) {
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

vlan30b didn't create eth0.30, but `createNetwork` marked it as the link's owner too, because another network had created it (lines 121 to 129 above).

```quiz
id: vlan-shared
question: "Docker created `eth0.40` for the macvlan network `v40`. You then create `v40b` on the same parent and remove `v40`. What happens to eth0.40?"
options:
  - text: "It stays until v40b is removed too"
    correct: true
  - text: "It's deleted with v40, and v40b's containers lose their network"
    why: "`parentHasSingleUser` keeps the link while another network uses it."
  - text: "It stays forever, because Docker never deletes VLAN links"
    why: "It deletes the ones it created, when their last network goes."
  - text: "`docker network rm v40` fails while v40b uses the link"
    why: "Networks don't block each other's removal; only containers do."
explain: "The link goes with the last network that uses it. A link you made yourself stays even then."
```

```task
id: vlan30
title: One VLAN, two machines
goal: "On node1, create macvlan network **vlan30** on VLAN 30 of eth0 with subnet `10.30.0.0/24` and gateway `10.30.0.1`, and run **tagged** (alpine:3.22, `sleep 1d`) on it. Then put node2 on VLAN 30 by hand with the address `10.30.0.99/24`, so node2 can ping tagged."
hints:
  - "The parent `eth0.30` makes Docker create the VLAN link."
  - "On node2: `ip link add link eth0 name eth0.30 type vlan id 30`, then an address, then up."
setup: |
  for n in $(docker network ls -q -f driver=macvlan) $(docker network ls -q -f driver=ipvlan); do
    docker ps -aq -f network=$n | xargs -r docker rm -f -v >/dev/null
    docker network rm $n >/dev/null
  done
  sudo ip link del eth0.30 2>/dev/null
  ssh node2 sudo ip link del eth0.30 2>/dev/null
  true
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
  docker run -d --name tagged --network vlan30 alpine:3.22 sleep 1d
  ssh node2 sudo ip link add link eth0 name eth0.30 type vlan id 30
  ssh node2 sudo ip addr add 10.30.0.99/24 dev eth0.30
  ssh node2 sudo ip link set eth0.30 up
```

### When the parent disappears

Delete the VLAN link under a running container, and restart it:

```console runnable
$ docker network create -d macvlan --subnet 10.30.0.0/24 --gateway 10.30.0.1 -o parent=eth0.30 vlan30
97b03460b3079f911a1b4d31dd18a11fb836b86c83ba73657e44d162a39854fb
$ docker run -d --name tagged --network vlan30 --ip 10.30.0.10 nginx:alpine
f79f2f5957665fc3c66ee9651de4b8b5d1c3472bc361eec509f201293f619437
$ sudo ip link del eth0.30
$ docker restart tagged
Error response from daemon: Cannot restart container tagged: failed to set up container networking: the requested parent interface eth0.30 was not found on the Docker host
$ docker inspect -f '{{.State.Status}} {{json .NetworkSettings.Networks}}' tagged
exited {}
```

Deleting eth0.30 deleted tagged's link with it, since a macvlan link can't outlive its parent. The restart failed in `createMacVlan` (from the source, `macvlan_setup.go`):

```go
	// verify the Docker host interface acting as the macvlan parent iface exists
	if !parentExists(parent) {
		return "", fmt.Errorf("the requested parent interface %s was not found on the Docker host", parent)
	}
```

and left tagged `exited` with an empty network list. A plain `docker start` now succeeds, with nothing to connect:

```console runnable
$ docker start tagged
tagged
$ docker exec tagged ip -o link
1: lo: <LOOPBACK,UP,LOWER_UP> mtu 65536 qdisc noqueue state UNKNOWN qlen 1000\    link/loopback 00:00:00:00:00:00 brd 00:00:00:00:00:00
2: tunl0@NONE: <NOARP> mtu 1480 qdisc noop state DOWN qlen 1000\    link/ipip 0.0.0.0 brd 0.0.0.0
3: gre0@NONE: <NOARP> mtu 1476 qdisc noop state DOWN qlen 1000\    link/gre 0.0.0.0 brd 0.0.0.0
4: gretap0@NONE: <BROADCAST,MULTICAST> mtu 1462 qdisc noop state DOWN qlen 1000\    link/ether 00:00:00:00:00:00 brd ff:ff:ff:ff:ff:ff
5: erspan0@NONE: <BROADCAST,MULTICAST> mtu 1450 qdisc noop state DOWN qlen 1000\    link/ether 00:00:00:00:00:00 brd ff:ff:ff:ff:ff:ff
6: ip_vti0@NONE: <NOARP> mtu 1480 qdisc noop state DOWN qlen 1000\    link/ipip 0.0.0.0 brd 0.0.0.0
7: ip6_vti0@NONE: <NOARP> mtu 1428 qdisc noop state DOWN qlen 1000\    link/tunnel6 00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00 brd 00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00
8: sit0@NONE: <NOARP> mtu 1480 qdisc noop state DOWN qlen 1000\    link/sit 0.0.0.0 brd 0.0.0.0
9: ip6tnl0@NONE: <NOARP> mtu 1452 qdisc noop state DOWN qlen 1000\    link/tunnel6 00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00 brd 00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00
10: ip6gre0@NONE: <NOARP> mtu 1448 qdisc noop state DOWN qlen 1000\    link/[823] 00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00 brd 00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00
```

Only `lo`, and the kernel's fallback tunnel devices: with the IPIP, GRE, VTI, SIT and IPv6 tunnel modules loaded on the node, the kernel adds one of each (`tunl0`, `gre0`, `gretap0`, `erspan0`, `ip_vti0`, `ip6_vti0`, `sit0`, `ip6tnl0`, `ip6gre0`), down, to every new network namespace. They carry nothing. `@NONE` means they have no parent.

To bring tagged back, the VLAN link must exist again. Restarting the daemon recreates it, because on start the driver restores each network from its store and runs `createNetwork`, which creates a missing VLAN link (lines 99 to 120 above). `sudo sandbox-dockerd restart` is the sandbox's way of restarting the daemon (`sudo systemctl restart docker` on a systemd host). Then reconnect tagged with its old address:

```console runnable
$ docker stop tagged
tagged
$ sudo sandbox-dockerd restart
$ ip -o link show eth0.30
83: eth0.30@eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default \    link/ether 22:29:85:91:70:21 brd ff:ff:ff:ff:ff:ff
$ docker network connect --ip 10.30.0.10 vlan30 tagged
$ docker start tagged
tagged
$ ssh node2 curl -sI 10.30.0.10 | head -1
HTTP/1.1 200 OK
$ docker rm -f -v tagged
tagged
$ docker network rm vlan30
vlan30
$ ip link show eth0.30
Device "eth0.30" does not exist.
```

`ip link add link eth0 name eth0.30 type vlan id 30` and `ip link set eth0.30 up` would have done instead of the daemon restart, which also stops every container without a restart policy.

### Links you made are yours

A VLAN link you created, with any name, is used as it is and never deleted by Docker:

```console runnable
$ sudo ip link add link eth0 name foo type vlan id 40
$ sudo ip link set foo up
$ docker network create -d macvlan --subnet 10.40.0.0/24 -o parent=foo mfoo
08c1dc0a40b3f53788b6437eea8a039b078aac033403ba4d2397abea07c3106a
$ docker run --rm --network mfoo alpine:3.22 ip -4 addr show eth0
86: eth0@if85: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UP
    inet 10.40.0.1/24 brd 10.40.0.255 scope global eth0
       valid_lft forever preferred_lft forever
$ docker network rm mfoo
mfoo
$ ip -o link show foo
85: foo@eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default qlen 1000\    link/ether 22:29:85:91:70:21 brd ff:ff:ff:ff:ff:ff
$ sudo ip link del foo
$ ssh node2 sudo ip link del eth0.30
```

- foo existed, so `createNetwork` didn't mark mfoo as its owner, and `DeleteNetwork` left it.
- The container got `10.40.0.1`: no gateway was named.
- `delVlanLink` would refuse a name without a dot anyway (from the source, `macvlan_setup.go`):

```go
// delVlanLink verifies only sub-interfaces with a vlan id get deleted
func delVlanLink(linkName string) error {
	if strings.Contains(linkName, ".") {
		_, _, err := parseVlan(linkName)
		if err != nil {
			return err
		}
		// delete the vlan subinterface
		vlanLink, err := ns.NlHandle().LinkByName(linkName)
		if err != nil {
			return fmt.Errorf("failed to find interface %s on the Docker host : %v", linkName, err)
		}
		// verify a parent interface isn't being deleted
		if vlanLink.Attrs().ParentIndex == 0 {
			return fmt.Errorf("interface %s does not appear to be a slave device: %v", linkName, err)
		}
		// delete the macvlan slave device
		if err := ns.NlHandle().LinkDel(vlanLink); err != nil {
			return fmt.Errorf("failed to delete  %s link: %v", linkName, err)
		}
		log.G(context.TODO()).Debugf("Deleted a vlan tagged netlink subinterface: %s", linkName)
	}
	// if the subinterface doesn't parse to iface.vlan_id leave the interface in
	// place since it could be a user-specified name not created by the driver.
	return nil
}
```

Make the links yourself when you need a name Docker won't parse, a VLAN on a VLAN, or a link that must survive the network: in the node's network configuration, so they're back after a reboot before Docker starts.

## IPv6

### Addresses from Docker

The docs' dual-stack example (from the docs):

> If you have configured the Docker daemon to allow IPv6, you can use dual-stack IPv4/IPv6 `macvlan` networks.

```bash
docker network create -d macvlan \
    --subnet=192.168.216.0/24 --subnet=192.168.218.0/24 \
    --gateway=192.168.216.1 --gateway=192.168.218.1 \
    --subnet=2001:db8:abc8::/64 --gateway=2001:db8:abc8::10 \
     -o parent=eth0.218 \
     -o macvlan_mode=bridge macvlan216
```

Run exactly as written, on one line:

```console runnable
$ docker network create -d macvlan --subnet=192.168.216.0/24 --subnet=192.168.218.0/24 --gateway=192.168.216.1 --gateway=192.168.218.1 --subnet=2001:db8:abc8::/64 --gateway=2001:db8:abc8::10 -o parent=eth0.218 -o macvlan_mode=bridge macvlan216
2eb317a2bdbb9990f8c3f8e54e1eae6ada644e5b2ca25e81f66f1ecb960faf45
$ docker network create -d macvlan --ipv6 --subnet=192.168.216.0/24 --subnet=192.168.218.0/24 --gateway=192.168.216.1 --gateway=192.168.218.1 --subnet=2001:db8:abc8::/64 --gateway=2001:db8:abc8::10 -o parent=eth0.218 -o macvlan_mode=bridge macvlan216
Error response from daemon: network with name macvlan216 already exists
$ docker network inspect -f '{{.EnableIPv6}} {{json .IPAM.Config}}' macvlan216
false [{"Subnet":"192.168.216.0/24","Gateway":"192.168.216.1"},{"Subnet":"192.168.218.0/24","Gateway":"192.168.218.1"}]
```

The first command succeeded, so the second, with `--ipv6`, failed on the name. The network has `EnableIPv6 false` and only the two IPv4 subnets: the IPv6 subnet and gateway were dropped without an error or a warning. "Configured the Docker daemon to allow IPv6" is out of date: what enables IPv6 on a network is `--ipv6` on that network. A container on it:

```console runnable
$ docker run -d --name d1 --network macvlan216 alpine:3.22 sleep 1d
0408f9f1eac73074c02658aab394494f4f2412b744768227743a0d67d58226db
$ docker exec d1 ip addr show eth0
88: eth0@if87: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UP
    link/ether 1a:fa:b2:99:56:3c brd ff:ff:ff:ff:ff:ff
    inet 192.168.216.2/24 brd 192.168.216.255 scope global eth0
       valid_lft forever preferred_lft forever
$ docker exec d1 ip route
default via 192.168.216.1 dev eth0
192.168.216.0/24 dev eth0 scope link  src 192.168.216.2
$ docker exec d1 ip -6 route
$ docker run --rm --network macvlan216 --ip 192.168.218.20 alpine:3.22 sh -c 'ip -4 addr show eth0; ip route'
89: eth0@if87: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UP
    inet 192.168.218.20/24 brd 192.168.218.255 scope global eth0
       valid_lft forever preferred_lft forever
default via 192.168.218.1 dev eth0
192.168.218.0/24 dev eth0 scope link  src 192.168.218.20
$ docker rm -f -v d1
d1
$ docker network rm macvlan216
macvlan216
```

- d1 got `192.168.216.2` from the first subnet, whose gateway takes `.1`. No IPv6 address, and no IPv6 routes at all.
- An address from the second subnet, with `--ip`, gets that subnet's gateway. `Join` looks up which subnet the address is in (from the source, `macvlan_joinleave.go`):

```go
// getSubnetForIP returns the (IPv4 or IPv6) subnet to which the given IP belongs.
func getSubnetForIP(ip *net.IPNet, subnets []*ipSubnet) *ipSubnet {
	for _, s := range subnets {
		_, snet, err := net.ParseCIDR(s.SubnetIP)
		if err != nil {
			return nil
		}
		// first check if the mask lengths are the same
		i, _ := snet.Mask.Size()
		j, _ := ip.Mask.Size()
		if i != j {
			continue
		}
		if snet.Contains(ip.IP) {
			return s
		}
	}

	return nil
}
```

With `--ipv6`:

```console runnable
$ docker network create -d macvlan --ipv6 --subnet=192.168.216.0/24 --subnet=192.168.218.0/24 --gateway=192.168.216.1 --gateway=192.168.218.1 --subnet=2001:db8:abc8::/64 --gateway=2001:db8:abc8::10 -o parent=eth0.218 -o macvlan_mode=bridge macvlan216
06c3794f7a864cc954ee261cf363fd5c79dbcc87620df59011d5141d247f5e86
$ docker network inspect -f '{{.EnableIPv6}} {{json .IPAM.Config}}' macvlan216
true [{"Subnet":"192.168.216.0/24","Gateway":"192.168.216.1"},{"Subnet":"192.168.218.0/24","Gateway":"192.168.218.1"},{"Subnet":"2001:db8:abc8::/64","Gateway":"2001:db8:abc8::10"}]
$ docker run -d --name d1 --network macvlan216 alpine:3.22 sleep 1d
99a577024d01eb48d4c8d2e373024c7aa4410d636a91536ce780873160caaf9a
$ docker exec d1 ip addr show eth0
100: eth0@if99: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UP
    link/ether 32:f0:1e:c8:cb:a3 brd ff:ff:ff:ff:ff:ff
    inet 192.168.216.2/24 brd 192.168.216.255 scope global eth0
       valid_lft forever preferred_lft forever
    inet6 2001:db8:abc8::1/64 scope global flags 02
       valid_lft forever preferred_lft forever
    inet6 fe80::30f0:1eff:fec8:cba3/64 scope link
       valid_lft forever preferred_lft forever
$ docker exec d1 cat /sys/class/net/eth0/address
32:f0:1e:c8:cb:a3
$ docker exec d1 ip -6 route
2001:db8:abc8::/64 dev eth0  metric 256
fe80::/64 dev eth0  metric 256
default via 2001:db8:abc8::10 dev eth0  metric 1024
$ docker inspect -f '{{.NetworkSettings.Networks.macvlan216.GlobalIPv6Address}} {{.NetworkSettings.Networks.macvlan216.IPv6Gateway}}' d1
2001:db8:abc8::1 2001:db8:abc8::10
$ docker rm -f -v d1
d1
$ docker network rm macvlan216
macvlan216
$ ip link show eth0.218
Device "eth0.218" does not exist.
```

- `2001:db8:abc8::1/64`: the first address after the subnet's own. The gateway you named is `::10`, so nothing reserves `::1`.
- `flags 02` is `IFA_F_NODAD`: Docker adds its addresses without duplicate address detection. iproute2 prints the same flag as `nodad`.
- `fe80::30f0:1eff:fec8:cba3`: the link-local address the kernel builds from the MAC address `32:f0:1e:c8:cb:a3`, with `ff:fe` in the middle and the second bit of the first byte flipped (`32` becomes `30`).
- `default via 2001:db8:abc8::10`: the IPv6 gateway you named.
- eth0.218, created for the network, went with it.

### Addresses from a router (SLAAC)

The docs let a router on the LAN assign IPv6 addresses instead, with stateless address autoconfiguration (from the docs):

> When a `macvlan` network has no IPv6 subnet, Docker disables IPv6 on the container's interface, so it can't accept the router advertisements that SLAAC relies on. To re-enable IPv6 on the interface, set its `disable_ipv6` sysctl to `0` when you connect the container to the network

and (from the docs):

> Use the literal string `IFNAME` in the sysctl name. Docker replaces it with the name of the container's interface on this network. `disable_ipv6` is a per-interface sysctl, so it must be set with the `endpoint.sysctls` driver option rather than `docker run --sysctl`.

First, an IPv4-only macvlan network on VLAN 35, and a container connected to it without the option:

```console runnable
$ docker network create -d macvlan --subnet 10.35.0.0/24 -o parent=eth0.35 mv35
460c05abfae13fe1cfc66b2b93f8118b87939b4dd962acc18d118c20b3d299e6
$ docker run -d --name my-container alpine:3.22 sleep 1d
1b742fb9b6ef421c41e1680a0b7b4fdbc128d68682406a835d08836c572d2c4a
$ docker network connect mv35 my-container
$ docker exec my-container sh -c 'sysctl net.ipv6.conf.eth1.disable_ipv6; ip -6 addr show eth1'
net.ipv6.conf.eth1.disable_ipv6 = 1
$ docker network disconnect mv35 my-container
```

my-container started on the default bridge (`eth0`), so the macvlan interface is `eth1`. `disable_ipv6 = 1`, and `ip -6 addr` prints nothing: no IPv6 at all on it, not even a link-local address.

node2 plays the router: it joins VLAN 35 and runs radvd, which advertises the prefix `2001:db8:35::/64`:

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

- `apt-get update` fetches the package lists, which the node doesn't keep, and `apt-get install -y radvd` installs radvd on node2 (the nodes run Ubuntu), both with `sudo`. `-qq` and the redirect keep them quiet; `radvd --version` shows it's there.
- `AdvSendAdvert on` sends advertisements, every 3 to 4 seconds here instead of radvd's default of minutes.
- `AdvOnLink on`: the prefix is on this link. `AdvAutonomous on`: hosts may build addresses in it themselves.
- IPv6 forwarding goes on first, as on a router; the capture turned it off again at the end.
- `-C` names the configuration file, `-p` the PID file, and `-m logfile -l` sends radvd's log to a file.

Then the docs' command, with the network and container names from above:

```console runnable
$ docker network connect --driver-opt="com.docker.network.endpoint.sysctls=net.ipv6.conf.IFNAME.disable_ipv6=0" mv35 my-container
$ docker exec my-container ip -6 addr show eth1
93: eth1@if90: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 state UP
    inet6 2001:db8:35:0:588b:1bff:fe68:add/64 scope global dynamic flags 100
       valid_lft 86398sec preferred_lft 14398sec
    inet6 fe80::588b:1bff:fe68:add/64 scope link
       valid_lft forever preferred_lft forever
$ docker exec my-container cat /sys/class/net/eth1/address
5a:8b:1b:68:0a:dd
$ docker exec my-container ip -6 route
2001:db8:35::/64 dev eth1  metric 256  expires 0sec
fe80::/64 dev eth1  metric 256
default via fe80::d09b:47ff:fee7:4f46 dev eth1  metric 1024  expires 0sec
$ docker inspect -f '{{json .NetworkSettings.Networks.mv35}}' my-container | python3 -m json.tool
{
    "IPAMConfig": {},
    "Links": null,
    "Aliases": [],
    "DriverOpts": {
        "com.docker.network.endpoint.sysctls": "net.ipv6.conf.IFNAME.disable_ipv6=0"
    },
    "GwPriority": 0,
    "NetworkID": "460c05abfae13fe1cfc66b2b93f8118b87939b4dd962acc18d118c20b3d299e6",
    "EndpointID": "4a55a2e7671e97c86318c95773117eb7d80c3dbee2b2584afec48dcc4e2a7d08",
    "Gateway": "",
    "IPAddress": "10.35.0.1",
    "MacAddress": "5a:8b:1b:68:0a:dd",
    "IPPrefixLen": 24,
    "IPv6Gateway": "",
    "GlobalIPv6Address": "",
    "GlobalIPv6PrefixLen": 0,
    "DNSNames": [
        "my-container",
        "1b742fb9b6ef"
    ]
}
$ ssh node2 ping -c 2 2001:db8:35:0:588b:1bff:fe68:add
PING 2001:db8:35:0:588b:1bff:fe68:add (2001:db8:35:0:588b:1bff:fe68:add) 56 data bytes
64 bytes from 2001:db8:35:0:588b:1bff:fe68:add: icmp_seq=1 ttl=64 time=0.109 ms
64 bytes from 2001:db8:35:0:588b:1bff:fe68:add: icmp_seq=2 ttl=64 time=0.198 ms

--- 2001:db8:35:0:588b:1bff:fe68:add ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1001ms
rtt min/avg/max/mdev = 0.109/0.153/0.198/0.045 ms
$ ssh node2 ip -6 neigh show dev eth0.35
2001:db8:35:0:588b:1bff:fe68:add lladdr 5a:8b:1b:68:0a:dd REACHABLE
fe80::588b:1bff:fe68:add lladdr 5a:8b:1b:68:0a:dd REACHABLE
fe80::d09b:47ff:fee7:4f46 lladdr d2:9b:47:e7:4f:46 router STALE
```

- `2001:db8:35:0:588b:1bff:fe68:add`: the router's prefix plus an interface ID built from the MAC address `5a:8b:1b:68:0a:dd`, like the link-local address below it.
- `dynamic`: the address has lifetimes, `86398sec` and `14398sec`, counting down from radvd's defaults of a day and four hours. `flags 100` is `IFA_F_MANAGETEMPADDR`: the kernel may make temporary privacy addresses from it.
- `default via fe80::d09b:47ff:fee7:4f46`: node2's link-local address, from its MAC address `d2:9b:47:e7:4f:46`. `expires` marks the routes that came from the advertisements.
- `DriverOpts` keeps the sysctl option. `GlobalIPv6Address` is empty: Docker doesn't know about addresses the kernel configured itself.
- node2 has the container at its own MAC address, and itself as `router`.

The address is built from the MAC address, and the MAC address is random at every start:

```console runnable
$ docker restart my-container
my-container
$ docker exec my-container cat /sys/class/net/eth1/address
82:27:07:81:d1:4a
$ docker exec my-container ip -6 addr show eth1 scope global
96: eth1@if90: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 state UP
    inet6 2001:db8:35:0:8027:7ff:fe81:d14a/64 scope global dynamic flags 100
       valid_lft 86397sec preferred_lft 14397sec
$ docker exec my-container sysctl net.ipv6.conf.eth1.disable_ipv6
net.ipv6.conf.eth1.disable_ipv6 = 0
$ docker rm -f -v my-container
my-container
```

A new MAC address, so a new IPv6 address, while the old one stays in DNS records and firewall rules on the LAN. The sysctl was applied again (`disable_ipv6 = 0`) because `DriverOpts` is stored with the endpoint. A fixed MAC address alone isn't enough either, since then the option is missing:

```console runnable
$ docker run -d --name slaacfix --network mv35 --mac-address 02:42:0a:23:00:05 alpine:3.22 sleep 1d
c4ca347678883ccb0145f5d473721d2e713f20d8cbdc82eb99dbbb83a4fa4e84
$ docker exec slaacfix ip -6 addr show eth0
$ docker rm -f -v slaacfix
slaacfix
$ docker network rm mv35
mv35
$ ssh node2 'sudo kill $(cat ~/radvd.pid); sudo ip link del eth0.35; sudo sysctl -w net.ipv6.conf.all.forwarding=0'
net.ipv6.conf.all.forwarding = 0
```

Both together, in `--network`'s long form, give a stable address:

```console runnable
$ docker network create -d macvlan --subnet 10.35.0.0/24 -o parent=eth0.35 mv35
0a59dec812d42e601755076b05f9aecb1835f64ec066b151fb37e3ee039c59ee
$ ssh node2 sudo ip link add link eth0 name eth0.35 type vlan id 35
$ ssh node2 sudo ip link set eth0.35 up
$ ssh node2 sudo ip addr add 2001:db8:35::1/64 dev eth0.35
$ ssh node2 sudo sysctl -w net.ipv6.conf.all.forwarding=1
net.ipv6.conf.all.forwarding = 1
$ ssh node2 sudo radvd -C ~/radvd.conf -p ~/radvd.pid -m logfile -l ~/radvd.log
$ docker run -d --name slaacfix --network name=mv35,mac-address=02:42:0a:23:00:05,driver-opt=com.docker.network.endpoint.sysctls=net.ipv6.conf.IFNAME.disable_ipv6=0 alpine:3.22 sleep 1d
e0dd3b9c8b949a0eaeb962b256f39b521c1e66240538d31fca8fd47384460a5b
$ docker exec slaacfix ip -6 addr show eth0 scope global
102: eth0@if101: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 state UP
    inet6 2001:db8:35:0:42:aff:fe23:5/64 scope global dynamic flags 100
       valid_lft 86398sec preferred_lft 14398sec
$ docker restart slaacfix
slaacfix
$ docker exec slaacfix ip -6 addr show eth0 scope global
103: eth0@if101: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 state UP
    inet6 2001:db8:35:0:42:aff:fe23:5/64 scope global dynamic flags 100
       valid_lft 86399sec preferred_lft 14399sec
$ docker rm -f -v slaacfix
slaacfix
$ docker network rm mv35
mv35
$ ssh node2 'sudo kill $(cat ~/radvd.pid); sudo ip link del eth0.35; sudo sysctl -w net.ipv6.conf.all.forwarding=0'
net.ipv6.conf.all.forwarding = 0
```

`2001:db8:35:0:42:aff:fe23:5` both times: `02:42:0a:23:00:05` with the bit flipped (`02` becomes `00`) and `ff:fe` in the middle. The option value has no comma, so it can go inside `--network`'s comma-separated list as it is.

```quiz
id: slaac-mac
question: "A container on an IPv4-only macvlan network was connected with the `disable_ipv6=0` endpoint sysctl and took an address from the LAN's router. After `docker restart`, its IPv6 address is different. Why, and what keeps it stable?"
options:
  - text: "The random MAC address changed, and the address is built from it: give the endpoint a fixed MAC address as well as the sysctl"
    correct: true
  - text: "The sysctl isn't applied again at restart: connect the container again after every start"
    why: "`DriverOpts` is stored with the endpoint, and `disable_ipv6` was 0 again after the restart."
  - text: "The router gave out a new prefix: fix the prefix in radvd.conf"
    why: "The prefix stayed `2001:db8:35::/64`; only the interface ID changed."
  - text: "Add `--ipv6` to the network"
    why: "That makes Docker assign addresses from an IPv6 subnet of its own, a different design."
explain: "`--network name=NET,mac-address=…,driver-opt=com.docker.network.endpoint.sysctls=net.ipv6.conf.IFNAME.disable_ipv6=0` keeps both."
```

## One network across a swarm

A macvlan network is local to its node. In a swarm, you can still have one network for a service, as long as each node gets its own settings (from the reference):

> For network drivers which provide connectivity across hosts (ex. macvlan), if node specific configurations are needed in order to plumb the network on each host, you will supply that configuration via a configuration only network. When you create the swarm scoped network, you will then specify the name of the network which contains the configuration.

The reference's example:

```bash
node1$ docker network create --config-only --subnet 192.168.100.0/24 --gateway 192.168.100.115 mv-config
node2$ docker network create --config-only --subnet 192.168.200.0/24 --gateway 192.168.200.202 mv-config
node1$ docker network create -d macvlan --scope swarm --config-from mv-config --attachable swarm-network
```

On the sandbox LAN, both nodes share a subnet, so each gets half of `172.19.252.0/24` as its range. Otherwise both nodes would hand out the same addresses: each allocates on its own. First a swarm:

```console runnable
$ docker swarm init --advertise-addr 172.19.0.3 >/dev/null; docker swarm join-token -q worker > ~/wtoken; echo ok
ok
$ ssh node2 docker swarm join --token $(cat ~/wtoken) 172.19.0.3:2377
This node joined a swarm as a worker.
$ docker node ls --format '{{.Hostname}} {{.Status}} {{.ManagerStatus}}'
node1 Ready Leader
node2 Ready
```

The configuration networks, one per node, with the same name:

```console runnable
$ docker network create --config-only --subnet 172.19.0.0/16 --gateway 172.19.0.1 --ip-range 172.19.252.0/25 -o parent=eth0 mv-config
5352383c3e6f4a3cf2f7917af24a5423b1adefb726b95759070a51acc7c351f0
$ ssh node2 docker network create --config-only --subnet 172.19.0.0/16 --gateway 172.19.0.1 --ip-range 172.19.252.128/25 -o parent=eth0 mv-config
7a78b77f5aa442785668c74738388e6c99d5268114b6d3807ba5291aa90f9c08
$ docker network ls -f name=mv-config
NETWORK ID     NAME        DRIVER    SCOPE
5352383c3e6f   mv-config   null      local
$ docker network inspect mv-config
[
    {
        "Name": "mv-config",
        "Id": "5352383c3e6f4a3cf2f7917af24a5423b1adefb726b95759070a51acc7c351f0",
        "Created": "2026-09-30T21:21:01.185360797Z",
        "Scope": "local",
        "Driver": "null",
        "EnableIPv4": true,
        "EnableIPv6": false,
        "IPAM": {
            "Driver": "default",
            "Options": {},
            "Config": null
        },
        "Internal": false,
        "Attachable": false,
        "Ingress": false,
        "ConfigFrom": {
            "Network": ""
        },
        "ConfigOnly": true,
        "Options": {
            "parent": "eth0"
        },
        "Labels": {},
        "Containers": {},
        "Status": {
            "IPAM": {}
        }
    }
]
$ docker run --rm --network mv-config alpine:3.22 true
docker: Error response from daemon: failed to set up container networking: cannot create endpoint on configuration-only network

Run 'docker run --help' for more information
```

- `DRIVER null`, `ConfigOnly true`: a configuration network is a container for settings, with no driver behind it, and no container can join it.
- `Options: parent eth0` is kept. `IPAM.Config` shows `null` in Docker 29.8.1, although the subnet and range are stored and used, as the swarm network's inspect on node2 shows below.

A driver given with `--config-only` is ignored in the same way:

```console runnable
$ docker network create --config-only -d macvlan --subnet 10.70.0.0/24 bad-config
127ca87ff9ff039802391f35703bff8cb7e7d9d1e8695a9bf2b07da902003a34
$ docker network inspect -f '{{.Driver}} {{.ConfigOnly}}' bad-config
null true
$ docker network rm bad-config
bad-config
```

The swarm-scoped network, created once on the manager:

```console runnable
$ docker network create -d macvlan --scope swarm --config-from mv-config --attachable swarm-network
d6rrv9l2at6d1nr9zzibbkqvl
$ docker network ls -f name=swarm-network
NETWORK ID     NAME            DRIVER    SCOPE
d6rrv9l2at6d   swarm-network   macvlan   swarm
$ docker network inspect -f '{{.Scope}} {{.Driver}} {{.Attachable}} {{json .ConfigFrom}} {{json .IPAM.Config}} {{.Options}}' swarm-network
swarm macvlan true {"Network":"mv-config"} [] map[]
$ ssh node2 docker network ls -f name=swarm-network
NETWORK ID   NAME      DRIVER    SCOPE
```

- The ID `d6rrv9l2at6d…` is a swarm ID, 25 characters, not a 64-character local one.
- `SCOPE swarm`, `ConfigFrom mv-config`. `IPAM.Config []` and `Options map[]`: the settings come from each node's mv-config when the network is set up there.
- node2 doesn't list the network yet. A swarm network appears on a worker when a task that uses it is scheduled there.
- `--attachable` lets plain `docker run` containers join it too.

A global service runs one task on every node:

```console runnable
$ docker service create -d --name web --mode global --network swarm-network nginx:alpine
okkyep2m32hm8j2ynz9ffegmd
$ docker service ps web --format '{{.Node}} {{.CurrentState}}'
node2 Running 14 seconds ago
node1 Running 14 seconds ago
$ docker network inspect -f '{{range .Containers}}{{.Name}} {{.IPv4Address}} {{.MacAddress}}{{println}}{{end}}' swarm-network
web.oak0g7xecgi8m24w4kikvug2h.kvmeheoenxnbllhr8ohr0ms5x 172.19.252.0/16 6e:e7:c0:d7:3d:bd
$ ssh node2 "docker network inspect -f '{{range .Containers}}{{.Name}} {{.IPv4Address}} {{.MacAddress}}{{println}}{{end}}' swarm-network"
web.k6rum31fb9m9722noifyowk5i.5frehhum7k7opp2k1ine0saax 172.19.252.128/16 8e:02:82:d8:92:1f
$ ssh node2 "docker network inspect -f '{{.Scope}} {{json .ConfigFrom}} {{json .IPAM.Config}}' swarm-network"
swarm {"Network":"mv-config"} [{"Subnet":"172.19.0.0/16","IPRange":"172.19.252.128/25","Gateway":"172.19.0.1"}]
$ curl -s -o /dev/null -w '%{http_code}\n' 172.19.252.128
200
$ ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' 172.19.252.0"
200
$ docker run --rm --network swarm-network alpine:3.22 ip -4 addr show eth0
127: eth0@if11: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UP
    inet 172.19.252.1/16 brd 172.19.255.255 scope global eth0
       valid_lft forever preferred_lft forever
```

- node1's task got `172.19.252.0`, the start of node1's range, and node2's `172.19.252.128`, the start of node2's. Each node's inspect lists only its own containers.
- node2's inspect shows the range from its own mv-config.
- Each node reaches the other's task directly on the LAN, with no overlay or routing mesh: a macvlan network publishes no ports, and a service on it is reached at its tasks' own addresses.
- The attachable `docker run` container on node1 got the next address in node1's range, `172.19.252.1`.

A configuration network can't be removed while a network uses it. Clean up in order:

```console runnable
$ docker network rm mv-config
Error response from daemon: error while removing network: configuration network "mv-config" is in use
exit status 1
$ docker service rm web
web
$ docker network rm swarm-network
swarm-network
$ docker network rm mv-config
mv-config
$ ssh node2 docker network rm mv-config
mv-config
$ ssh node2 docker swarm leave
Node left the swarm.
$ docker swarm leave --force
Node left the swarm.
$ docker network ls --format '{{.Name}} {{.Driver}}'
bridge bridge
docker_gwbridge bridge
host host
none null
```

`docker network rm` prints each failure, then `exit status 1`, and exits with status 1. `docker_gwbridge`, which the swarm created on node1, stays after `swarm leave`; `docker network rm docker_gwbridge` removes it.

```quiz
id: config-only
question: "What does `docker network create --config-only -d macvlan --subnet 10.70.0.0/24 cfg` create?"
options:
  - text: "A network with driver null that only stores settings for a swarm network to use"
    correct: true
  - text: "A macvlan network that containers can join once a swarm uses it"
    why: "The driver is ignored, and no container can ever join a configuration network."
  - text: "Nothing: the command fails because `--config-only` and `-d` conflict"
    why: "It succeeds and quietly drops the driver."
  - text: "A swarm-scoped macvlan network"
    why: "That's what `--scope swarm --config-from cfg` creates afterwards."
explain: "Each node gets its own configuration network with the same name; `--config-from` then picks up the local one on every node."
```

```task
id: swarm-lan
title: One macvlan network for a swarm
goal: "node1 and node2 form a swarm, node1 the manager. Create a swarm-scoped macvlan network **swarm-lan** on the sandbox LAN (parent eth0, subnet `172.19.0.0/16`, gateway `172.19.0.1`) where node1's containers get addresses from `172.19.252.0/25` and node2's from `172.19.252.128/25`. Run the global service **web** (nginx:alpine) on it, so node2 reaches node1's task at its own address."
hints:
  - "One `--config-only` network per node, same name, different `--ip-range`."
  - "`docker network create -d macvlan --scope swarm --config-from …`, then `docker service create --mode global --network swarm-lan …`."
setup: |
  docker service rm web >/dev/null 2>&1
  for n in $(docker network ls -q -f driver=macvlan) $(docker network ls -q -f driver=ipvlan); do
    docker ps -aq -f network=$n | xargs -r docker rm -f -v >/dev/null
    docker network rm $n >/dev/null 2>&1
  done
  docker swarm leave --force >/dev/null 2>&1; ssh node2 docker swarm leave --force >/dev/null 2>&1
  for n in $(docker network ls -q -f driver=null); do docker network rm $n >/dev/null 2>&1; done
  ssh node2 'for n in $(docker network ls -q -f driver=null); do docker network rm $n >/dev/null 2>&1; done'
  docker swarm init --advertise-addr 172.19.0.3 >/dev/null
  ssh node2 docker swarm join --token $(docker swarm join-token -q worker) 172.19.0.3:2377 >/dev/null
  true
checks:
  - name: swarm-lan is a swarm-scoped macvlan network
    run: docker network inspect -f '{{.Scope}} {{.Driver}}' swarm-lan
    expect: swarm macvlan
  - name: node1's web task has an address from node1's range
    run: docker network inspect -f '{{range .Containers}}{{.Name}} {{.IPv4Address}}{{println}}{{end}}' swarm-lan | grep '^web\.' | cut -d' ' -f2 | cut -d/ -f1 | awk -F. '$1==172 && $2==19 && $3==252 && $4<128 {print "node1 range"}'
    expect: node1 range
    within: 30
  - name: node2's web task has an address from node2's range
    node: 2
    run: docker network inspect -f '{{range .Containers}}{{.Name}} {{.IPv4Address}}{{println}}{{end}}' swarm-lan | grep '^web\.' | cut -d' ' -f2 | cut -d/ -f1 | awk -F. '$1==172 && $2==19 && $3==252 && $4>=128 {print "node2 range"}'
    expect: node2 range
    within: 30
  - name: node2 reaches node1's task
    node: 2
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 $(ssh node1 "docker network inspect -f '{{range .Containers}}{{.Name}} {{.IPv4Address}}{{println}}{{end}}' swarm-lan" | grep '^web\.' | cut -d' ' -f2 | cut -d/ -f1)
    expect: "200"
    within: 20
solution: |
  docker network create --config-only --subnet 172.19.0.0/16 --gateway 172.19.0.1 --ip-range 172.19.252.0/25 -o parent=eth0 mv-config
  ssh node2 docker network create --config-only --subnet 172.19.0.0/16 --gateway 172.19.0.1 --ip-range 172.19.252.128/25 -o parent=eth0 mv-config
  docker network create -d macvlan --scope swarm --config-from mv-config swarm-lan
  docker service create -d --name web --mode global --network swarm-lan nginx:alpine
```

## In Compose

A macvlan network in Compose takes the same settings: `driver`, `driver_opts` for `parent` (and `macvlan_mode`), and `ipam` for the subnet, gateway and range. A service gets a fixed address and MAC address on it:

```console runnable
$ cat compose.yaml
services:
  web:
    image: nginx:alpine
    networks:
      lan:
        ipv4_address: 172.19.254.10
        mac_address: 02:42:ac:13:fe:0a
networks:
  lan:
    driver: macvlan
    driver_opts:
      parent: eth0
    ipam:
      config:
        - subnet: 172.19.0.0/16
          gateway: 172.19.0.1
          ip_range: 172.19.254.0/24
$ docker compose up -d
 Network lanapp_lan Creating
 Network lanapp_lan Creating
 Network lanapp_lan Created
 Network lanapp_lan Created
 Container lanapp-web-1 Creating
 Container lanapp-web-1 Created
 Container lanapp-web-1 Starting
 Container lanapp-web-1 Started
$ docker network inspect -f '{{.Name}} {{.Driver}} {{.Options}} {{json .IPAM.Config}} {{json .Labels}}' lanapp_lan
lanapp_lan macvlan map[parent:eth0] [{"Subnet":"172.19.0.0/16","IPRange":"172.19.254.0/24","Gateway":"172.19.0.1"}] {"com.docker.compose.config-hash":"9284ea671914c6b812350698255382ce33c24b75be9f9c75130647680f0c8546","com.docker.compose.network":"lan","com.docker.compose.project":"lanapp","com.docker.compose.version":"5.5.1"}
$ docker compose exec web cat /sys/class/net/eth0/address
02:42:ac:13:fe:0a
$ ssh node2 curl -sI 172.19.254.10 | head -1
HTTP/1.1 200 OK
$ ssh node2 ip neigh show 172.19.254.10
172.19.254.10 dev eth0 lladdr 02:42:ac:13:fe:0a REACHABLE
$ docker compose up -d --force-recreate
 Container lanapp-web-1 Recreate
 Container lanapp-web-1 Recreated
 Container lanapp-web-1 Starting
 Container lanapp-web-1 Started
$ docker compose exec web cat /sys/class/net/eth0/address
02:42:ac:13:fe:0a
$ docker compose down
 Container lanapp-web-1 Stopping
 Container lanapp-web-1 Stopped
 Container lanapp-web-1 Removing
 Container lanapp-web-1 Removed
 Network lanapp_lan Removing
 Network lanapp_lan Removed
$ docker network ls --format '{{.Name}} {{.Driver}}'
bridge bridge
host host
none null
```

- The project is named after its folder, `lanapp`, so the network is `lanapp_lan`, with Compose's labels: a hash of its configuration, the network's name in the file, the project and Compose's version, 5.5.1.
- Compose 5.5.1 printed each network line twice; one network was created, as the inspect shows.
- `ipv4_address` and `mac_address` under the service's network entry are the `--ip` and MAC address of that endpoint. The MAC address survived `--force-recreate`, which makes a new container.
- `docker compose down` removed the network with the project.

Two Compose projects on the same LAN need ranges that don't overlap, and each project creates its own network. To share one, create it with `docker network create` and declare it `external: true` in each file.

## Choosing macvlan or ipvlan

| | macvlan | ipvlan L2 |
| --- | --- | --- |
| Container MAC addresses | one each, random at every start unless fixed | the parent's, for all |
| The switch and the parent must accept | many MAC addresses per port; promiscuous mode on cards without room in their filter | one MAC address per port |
| DHCP, MAC-based rules, network monitoring | see each container | see one machine with many addresses |
| Default route | `via` the `--gateway`, none without one | the same |
| Networks per parent | many; passthru takes the parent alone | one |
| The node reaches its containers | only if the LAN returns frames, or through a shim in bridge mode | only if the LAN returns frames, or through an L2 shim |
| Modes | bridge, private, vepa, passthru, set per link | L2, L3, L3S with bridge, private or vepa, set per parent |
| Clouds and Wi-Fi | usually blocked | works |

Choose macvlan when the LAN should see separate machines: DHCP reservations, MAC-based access rules, monitoring tools, or legacy software licensed to a MAC address. Choose ipvlan when the network allows one MAC address per port, in clouds, on Wi-Fi or behind port security, or when hundreds of containers would overflow the card's filter. Choose a bridge network with published ports when nothing needs a LAN address of its own.

```quiz
id: choose-macvlan
question: "Which situation needs macvlan rather than ipvlan L2?"
options:
  - text: "The LAN's DHCP server has a reservation for each container's MAC address"
    correct: true
  - text: "The containers run on cloud VMs"
    why: "Most clouds deliver frames only for the MAC addresses they assigned, which rules macvlan out."
  - text: "The node must reach its own containers without a shim"
    why: "Both drivers have the same restriction."
  - text: "Several hundred containers share one network card"
    why: "Each macvlan container adds a MAC address to the card's filter; ipvlan adds none."
explain: "Only macvlan gives each container a MAC address of its own, which is what DHCP reservations and MAC-based rules need. Fix it with `--mac-address` so it survives restarts."
```

```mistakes Common mistakes
- **macvlan in the cloud or on Wi-Fi.** The network drops frames from MAC addresses it didn't assign, and nothing reports why. Use ipvlan there.
- **No `--gateway`.** Containers get no default route, and the first one takes `.1`, often the router's address.
- **No `--ip-range`, or one the DHCP server also uses.** Docker and DHCP hand out the same address to two machines. Two nodes with the same range do the same.
- **Testing from the node itself.** Whether the node reaches its containers depends on the LAN returning frames; test from another machine, or add a shim.
- **A shim without a mode.** `ip link add … type macvlan` makes a vepa link, which can't reach bridge-mode containers without hairpin. Add `mode bridge`.
- **Connecting a second network and losing the default route.** A gateway-less macvlan network counts as having a gateway and can win by name. Use `--gw-priority`.
- **Relying on the random MAC address.** It changes at every start, and so does a SLAAC address built from it. Fix it per network with `mac-address=`.
- **Expecting `--internal` to cut containers off the LAN.** With a parent, it only removes the default route.
- **Passing `-p`, or driver options macvlan doesn't know.** Both are ignored, with a warning in the daemon's log for `-p` and silence for the options.
- **Private mode as a firewall.** It stops ARP between containers; a container that can edit its neighbour table and a switch with hairpin get through.
- **Deleting a VLAN parent under a container.** The failed start empties the container's network list; recreate the link and reconnect with `docker network connect --ip`.
- **Forgetting `--ipv6` on a dual-stack network.** The IPv6 subnet is dropped without a word.
```
