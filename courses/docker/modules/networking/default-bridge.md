---
id: default-bridge
title: The default bridge network
summary: "Every container you have run so far was plugged into a network called `bridge` without you asking. Take it apart: the docker0 bridge, the veth pair behind a container's eth0, who can reach an unpublished port, how traffic leaves through masquerading, how addresses are handed out and taken back, and why names don't work. Then the legacy features that live only here, links with their hosts entries and environment variables, and every daemon.json key that configures the default bridge, including the docs' own example that cuts containers off and an address that won't go away."
minutes: 45
objectives:
  - List the three networks that always exist, read `docker network inspect bridge`, and follow a container's eth0 through its veth pair to docker0
  - Show who can reach an unpublished port, how containers reach other networks through masquerading, and that containers find each other by address only
  - Predict which address a container gets, when it loses it, and move a running container on and off the default bridge
  - Use and remove legacy links, read the hosts entries and environment variables they create, and know how they fail when the target stops
  - Configure the default bridge with bip, fixed-cidr, default-gateway, mtu, icc, ip, ip-masq and bridge in daemon.json, and recover when a setting breaks it
sources:
  - title: Networking overview
    url: https://docs.docker.com/engine/network/
  - title: Bridge network driver
    url: https://docs.docker.com/engine/network/drivers/bridge/
  - title: "Bridge: differences between user-defined bridges and the default bridge"
    url: https://docs.docker.com/engine/network/drivers/bridge/#differences-between-user-defined-bridges-and-the-default-bridge
  - title: "Bridge: use the default bridge network"
    url: https://docs.docker.com/engine/network/drivers/bridge/#use-the-default-bridge-network
  - title: Legacy container links
    url: https://docs.docker.com/engine/network/links/
resources:
  - title: "Networking with standalone containers"
    url: https://docs.docker.com/engine/network/drivers/bridge/#usage-examples
    kind: guide
    note: "Docker's own walkthrough of the default bridge next to a user-defined one."
  - title: "dockerd reference"
    url: https://docs.docker.com/reference/cli/dockerd/
    kind: reference
    note: "Every daemon flag, including --bip, --bridge, --fixed-cidr, --default-gateway, --icc, --ip, --ip-masq and --mtu, and the daemon.json keys that match them."
  - title: "Moby docker-v29.8.1: daemon/daemon_unix.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/daemon_unix.go
    kind: reference
    note: "verifyDaemonSettings, initBridgeDriver, getDefaultBridgeIPAMConf and selectBIP: how the default bridge is built at every start, and why its address can survive a config change."
  - title: "Moby docker-v29.8.1: daemon/container_operations_unix.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/container_operations_unix.go
    kind: reference
    note: "setupLinkedContainers and addLegacyLinks: the checks, hosts entries and environment variables behind --link."
  - title: "Moby docker-v29.8.1: daemon/links/links.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/links/links.go
    kind: reference
    note: "ToEnv, which builds every link environment variable."
  - title: "moby/moby#44973"
    url: https://github.com/moby/moby/issues/44973#issuecomment-1543747718
    kind: reference
    note: "Why a bridge network becomes unstable at around 1000 containers."
  - title: "Container networking from scratch (iximiuz)"
    url: https://labs.iximiuz.com/tutorials/container-networking-from-scratch
    kind: lab
    note: "Build what Docker's bridge does by hand with network namespaces, veth pairs and a Linux bridge."
---

Every example below ran in the sandbox's node, Docker 29.8.1 on Ubuntu 26.04. The node is itself a container: its `eth0` is `172.19.0.3` on a network where the lab's registry mirror answers at `172.19.0.2`, and nothing below needs the internet. Addresses in your sandbox may differ.

## Three networks from the start

```console runnable
$ docker network ls
NETWORK ID     NAME      DRIVER    SCOPE
a3f584055ac1   bridge    bridge    local
3de61d96f61c   host      host      local
b1895735c369   none      null      local
```

| Column | Meaning |
| --- | --- |
| `NETWORK ID` | The first 12 characters of the network's full ID. |
| `NAME` | `bridge` is the **default bridge**, the subject of this lesson. `host` and `none` are special and covered in *Host and none networking*. |
| `DRIVER` | The code that builds the network: `bridge` for a Linux bridge, `host` for the node's own stack, `null` for no network at all. |
| `SCOPE` | `local`: the network exists on this daemon only. |

These three are **predefined**. You can't remove them, and you can't make another network called `bridge`:

```console runnable
$ docker network rm bridge
Error response from daemon: bridge is a pre-defined network and cannot be removed
exit status 1
$ docker network rm host none
Error response from daemon: host is a pre-defined network and cannot be removed
Error response from daemon: none is a pre-defined network and cannot be removed
exit status 1
$ docker network create --driver bridge bridge
Error response from daemon: operation is not permitted on predefined bridge network
```

`docker network rm` prints the daemon's error for each name it couldn't remove, then `exit status 1` as its own summary line. The create is refused on its name alone; the `bridge` in the message is the name you asked for, not the driver (from the source, `daemon/network.go`):

```go
	if network.IsReserved(create.Name) {
		return nil, errdefs.Forbidden(fmt.Errorf("network name %q is reserved and cannot be created", create.Name))
	}

	if network.IsPredefined(create.Name) {
		return nil, PredefinedNetworkError(create.Name)
	}
```

```go
// PredefinedNetworkError is returned when user tries to create predefined network that already exists.
type PredefinedNetworkError string

func (pnr PredefinedNetworkError) Error() string {
	return fmt.Sprintf("operation is not permitted on predefined %s network ", string(pnr))
}
```

Every container you start without `--network` joins `bridge`. The docs don't hide what they think of it: "User-defined bridge networks are superior to the default `bridge` network" and "The default `bridge` network is considered a legacy detail of Docker and is not recommended for production use" (from the docs). It still matters, because it's what `docker run` gives you by default, and because two old features, links and the daemon-wide bridge settings, exist only here.

```diagram network-drivers
```

## What the network is

```console runnable
$ docker network inspect bridge
[
    {
        "Name": "bridge",
        "Id": "a3f584055ac1a6d13f2d5cabe6483fd8c2d540cbc035e37b56f3131bdb82074d",
        "Created": "2026-09-30T18:33:33.090456716Z",
        "Scope": "local",
        "Driver": "bridge",
        "EnableIPv4": true,
        "EnableIPv6": false,
        "IPAM": {
            "Driver": "default",
            "Options": null,
            "Config": [
                {
                    "Subnet": "172.17.0.0/16",
                    "Gateway": "172.17.0.1"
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
            "com.docker.network.bridge.default_bridge": "true",
            "com.docker.network.bridge.enable_icc": "true",
            "com.docker.network.bridge.enable_ip_masquerade": "true",
            "com.docker.network.bridge.host_binding_ipv4": "0.0.0.0",
            "com.docker.network.bridge.name": "docker0",
            "com.docker.network.driver.mtu": "1500"
        },
        "Labels": {},
        "Containers": {},
        "Status": {
            "IPAM": {
                "Subnets": {
                    "172.17.0.0/16": {
                        "IPsInUse": 3,
                        "DynamicIPsAvailable": 65533
                    }
                }
            }
        }
    }
]
```

Field by field:

| Field | Value here | Meaning |
| --- | --- | --- |
| `Name`, `Id` | `bridge`, `a3f5…` | The name, and the full ID that `docker network ls` shortens. |
| `Created` | a time today | When the daemon made this network, which is when it last started: the default bridge is deleted and created again at every start (see *A new ID at every start* below). |
| `Scope`, `Driver` | `local`, `bridge` | As in `docker network ls`. |
| `EnableIPv4`, `EnableIPv6` | `true`, `false` | "IPv4 address configuration cannot be disabled in the default bridge network" (from the docs). IPv6 is off unless the daemon's `ipv6` key turns it on; *IPv6 networks* in [[advanced-networking]] does that. |
| `IPAM.Driver` | `default` | IPAM, IP address management, is the part that hands out addresses. `default` is Docker's built-in allocator. |
| `IPAM.Config` | `172.17.0.0/16`, gateway `172.17.0.1` | The subnet containers get addresses from, and the gateway address, which is the bridge's own. |
| `Internal`, `Attachable`, `Ingress` | all `false` | Not an internal network (it has a way out), not a swarm-attachable one, not swarm's ingress. |
| `ConfigFrom`, `ConfigOnly` | empty, `false` | Used by config-only networks, which this isn't. |
| `Options` | six keys | The bridge driver's settings, below. |
| `Labels` | `{}` | None. |
| `Containers` | `{}` | The **running** containers attached to it: none yet. |
| `Status.IPAM` | 3 in use, 65533 available | A /16 has 65,536 addresses. Three are taken before any container exists: the subnet's own address, `172.17.0.0`, and its broadcast address, `172.17.255.255`, which no host may use, and the gateway, `172.17.0.1`. |

The six options:

| Option | Value | Meaning |
| --- | --- | --- |
| `com.docker.network.bridge.default_bridge` | `true` | This is the default bridge. |
| `com.docker.network.bridge.enable_icc` | `true` | Containers on it may talk to each other (daemon key `icc`). |
| `com.docker.network.bridge.enable_ip_masquerade` | `true` | Traffic leaving for other networks gets the node's address (daemon key `ip-masq`). |
| `com.docker.network.bridge.host_binding_ipv4` | `0.0.0.0` | The address `-p` binds to when you don't give one (daemon key `ip`). |
| `com.docker.network.bridge.name` | `docker0` | The Linux bridge device on the node (daemon key `bridge`). |
| `com.docker.network.driver.mtu` | `1500` | The MTU of the bridge and of containers' interfaces (daemon key `mtu`). |

They come straight from the daemon's configuration. The daemon builds the default bridge at start with these options (from the source, `daemon/daemon_unix.go`):

```go
func initBridgeDriver(ctx context.Context, controller *libnetwork.Controller, cfg config.BridgeConfig) error {
	bridgeName, userManagedBridge := getDefaultBridgeName(cfg)
	netOption := map[string]string{
		bridge.BridgeName:         bridgeName,
		bridge.DefaultBridge:      strconv.FormatBool(true),
		netlabel.DriverMTU:        strconv.Itoa(cfg.MTU),
		bridge.EnableIPMasquerade: strconv.FormatBool(cfg.EnableIPMasq),
		bridge.EnableICC:          strconv.FormatBool(cfg.InterContainerCommunication),
	}
	// --ip processing
	if cfg.DefaultIP != nil {
		netOption[bridge.DefaultBindingIP] = cfg.DefaultIP.String()
	}
```

So the default bridge is configured in `daemon.json`, not with `docker network create -o` like a network of your own. *Configuring the default bridge* below goes through every key.

### docker0 on the node

The network's bridge is a real Linux device on the node:

```console runnable
$ ip addr show docker0; ip route
12: docker0: <NO-CARRIER,BROADCAST,MULTICAST,UP> mtu 1500 qdisc noqueue state DOWN group default
    link/ether 12:29:e1:d3:1b:bc brd ff:ff:ff:ff:ff:ff
    inet 172.17.0.1/16 brd 172.17.255.255 scope global docker0
       valid_lft forever preferred_lft forever
    inet6 fe80::1029:e1ff:fed3:1bbc/64 scope link proto kernel_ll
       valid_lft forever preferred_lft forever
default via 172.19.0.1 dev eth0
172.17.0.0/16 dev docker0 proto kernel scope link src 172.17.0.1 linkdown
172.19.0.0/16 dev eth0 proto kernel scope link src 172.19.0.3
```

- `docker0` has the gateway address `172.17.0.1/16` and a random MAC address.
- `NO-CARRIER` and `state DOWN`: nothing is plugged into it yet. A Linux bridge has carrier only while at least one port is up.
- The route `172.17.0.0/16 dev docker0` sends the whole subnet to the bridge. `linkdown` marks it as unusable until the bridge gets carrier.
- `default via 172.19.0.1 dev eth0` and the `172.19.0.0/16` route are the node's own network, the one the mirror is on.

## A container's connection

Start nginx, without publishing anything:

```console runnable
$ docker run -d --name db-a nginx:alpine
c342fe4a50d0c2337791752ec2cc9334d9f937df832bf9da6f35b474ed4b0250
$ ip -br addr show docker0; ip route | grep docker0
docker0          UP             172.17.0.1/16 fe80::1029:e1ff:fed3:1bbc/64
172.17.0.0/16 dev docker0 proto kernel scope link src 172.17.0.1
```

The bridge is `UP` now, and the route has lost `linkdown`. What plugged into it is one end of a **veth pair**, a virtual cable with two ends:

```console runnable
$ ip -br link show master docker0
veth83d94b5@if11 UP             0a:24:05:bb:5a:34 <BROADCAST,MULTICAST,UP,LOWER_UP>
$ bridge link show
15: veth83d94b5@eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master docker0 state forwarding priority 32 cost 2
```

`ip -br link show master docker0` lists the ports of the bridge: one interface, `veth83d94b5`, with a random name and MAC. `@if11` says its other end is interface number 11 in another network namespace. `bridge link show` shows the same port, number 15, as a member (`master docker0`) in `state forwarding`: the bridge passes frames through it. `priority 32 cost 2` are the port's spanning-tree settings.

The other end is the container's `eth0`:

```console runnable
$ docker exec db-a ip addr show eth0
11: eth0@if15: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UP
    link/ether 62:72:56:d7:63:ba brd ff:ff:ff:ff:ff:ff
    inet 172.17.0.2/16 brd 172.17.255.255 scope global eth0
       valid_lft forever preferred_lft forever
$ docker exec db-a ip route
default via 172.17.0.1 dev eth0
172.17.0.0/16 dev eth0 scope link  src 172.17.0.2
$ docker exec db-a cat /sys/class/net/eth0/iflink; ip -o link show master docker0 | cut -d: -f1,2
15
15: veth83d94b5@if11
```

- Inside the container, `eth0` is interface 11, and `@if15` points at number 15 on the node: the two ends of one cable. `/sys/class/net/eth0/iflink` holds that peer number, which is how you find a container's veth on a busy node.
- `M-DOWN` is noise: the `ip` tool looks up the peer's number, 15, among the interfaces of the container's own namespace, finds nothing up there, and says so. The peer is up, on the node.
- The address `172.17.0.2/16` is the first free one after the gateway.
- `default via 172.17.0.1`: everything outside the subnet goes to docker0, the node's side. The second route keeps the subnet itself on `eth0`, so containers on the bridge talk to each other directly, frame by frame through the bridge.
- The MAC address `62:72:56:d7:63:ba` is random. The docs' tutorial output shows `02:42:ac:11:00:02` (from the docs): older Docker versions built the MAC from the IPv4 address (`ac:11:00:02` is 172.17.0.2 in hex). Here each start picks a new one, as the restart below shows.

Docker's own record of the connection is the container's **endpoint** on the network:

```console runnable
$ docker inspect db-a -f '{{json .NetworkSettings.Networks}}' | jq .
{
  "bridge": {
    "IPAMConfig": null,
    "Links": null,
    "Aliases": null,
    "DriverOpts": null,
    "GwPriority": 0,
    "NetworkID": "a3f584055ac1a6d13f2d5cabe6483fd8c2d540cbc035e37b56f3131bdb82074d",
    "EndpointID": "58588d5de32209c96845b86dffa2aebeb64140aebc494df20d755e3d152472ee",
    "Gateway": "172.17.0.1",
    "IPAddress": "172.17.0.2",
    "MacAddress": "62:72:56:d7:63:ba",
    "IPPrefixLen": 16,
    "IPv6Gateway": "",
    "GlobalIPv6Address": "",
    "GlobalIPv6PrefixLen": 0,
    "DNSNames": null
  }
}
```

| Field | Meaning |
| --- | --- |
| `IPAMConfig` | Addresses you asked for with `--ip` or `--ip6`. `null`: you can't ask on this network, as shown below. |
| `Links` | Links made on a user-defined network. The default bridge keeps its links elsewhere, in `HostConfig.Links` (see *Legacy links*). |
| `Aliases` | Network-scoped aliases. The default bridge refuses them. |
| `DriverOpts` | Per-endpoint driver options given with `docker network connect --driver-opt`. |
| `GwPriority` | Which network gives the default route when a container has several. |
| `NetworkID`, `EndpointID` | The network, and this connection to it. |
| `Gateway`, `IPAddress`, `IPPrefixLen`, `MacAddress` | The container's IPv4 settings, as `ip addr` showed them. |
| `IPv6Gateway`, `GlobalIPv6Address`, `GlobalIPv6PrefixLen` | Empty: no IPv6 on this network. |
| `DNSNames` | The names other containers could look this container up by. `null`: on the default bridge nobody can, by any name. |

The network sees the same endpoint from its side:

```console runnable
$ docker network inspect bridge -f '{{json .Containers}}' | jq .
{
  "c342fe4a50d0c2337791752ec2cc9334d9f937df832bf9da6f35b474ed4b0250": {
    "Name": "db-a",
    "EndpointID": "58588d5de32209c96845b86dffa2aebeb64140aebc494df20d755e3d152472ee",
    "MacAddress": "62:72:56:d7:63:ba",
    "IPv4Address": "172.17.0.2/16",
    "IPv6Address": ""
  }
}
```

## Who can reach an unpublished port

`db-a` publishes nothing. The node itself can still load its page by address:

```console runnable
$ docker port db-a; curl -s http://172.17.0.2/ | grep '<title>'
<title>Welcome to nginx!</title>
```

`docker port` prints nothing, and the page loads anyway: the node has a route to `172.17.0.0/16` through docker0, so it reaches every port of every container on it. Other machines have no such route; to them these addresses don't exist. That's what `-p` is for: it maps a port on the node's own addresses to the container (*Exposure and publishing*).

Another container on the same bridge reaches it the same way:

```console runnable
$ docker run -d --name db-b alpine:3.22 sleep 1d
29188d708e18db234fc55ed83d5993d27c72a627463eff5cbd779ab6e5baad4d
$ docker exec db-b wget -qO- http://172.17.0.2/ | grep '<title>'
<title>Welcome to nginx!</title>
$ docker exec db-b ping -c 2 -W 2 172.17.0.2
PING 172.17.0.2 (172.17.0.2): 56 data bytes
64 bytes from 172.17.0.2: seq=0 ttl=64 time=0.447 ms
64 bytes from 172.17.0.2: seq=1 ttl=64 time=0.077 ms

--- 172.17.0.2 ping statistics ---
2 packets transmitted, 2 packets received, 0% packet loss
round-trip min/avg/max = 0.077/0.262/0.447 ms
```

Every port, and ping too: with the default `icc` setting, containers on the default bridge have "unrestricted network access to each other using container IP addresses" (from the docs). This is the isolation problem the docs name: "All containers without a `--network` specified, are attached to the default bridge network. This can be a risk, as unrelated stacks/services/containers are then able to communicate" (from the docs).

### By address only

What containers on the default bridge don't have is **names**. Look at what `db-b` could use to find `db-a`:

```console runnable
$ docker exec db-b cat /etc/hosts
127.0.0.1	localhost
::1	localhost ip6-localhost ip6-loopback
fe00::	ip6-localnet
ff00::	ip6-mcastprefix
ff02::1	ip6-allnodes
ff02::2	ip6-allrouters
172.17.0.3	29188d708e18
$ docker exec db-b grep -E '^(nameserver|search|options)' /etc/resolv.conf
nameserver 8.8.8.8
nameserver 8.8.4.4
options ndots:0
$ docker exec db-b nslookup db-a 127.0.0.11; echo rc=$?
;; connection timed out; no servers could be reached

nslookup: write to '127.0.0.11': Connection refused
rc=1
```

- `/etc/hosts` has the standard localhost lines and one line for the container itself: its address and hostname, the short ID `29188d708e18`. Nothing about `db-a`.
- `resolv.conf` sends lookups to `8.8.8.8` and `8.8.4.4`. The default bridge gets a copy of the node's file with loopback servers removed, and since the node's only server was a loopback one, Docker fell back to Google's public servers (*DNS, hostnames and hosts entries* has the details). Those servers have never heard of `db-a`.
- `127.0.0.11` is where containers on user-defined networks find Docker's embedded DNS server, the thing that answers container names. On the default bridge nothing listens there: BusyBox's `nslookup` times out, reports `Connection refused` for the write, and exits with 1.

So a container on the default bridge can reach another only by an address it learned some other way, and addresses change, as the next section shows. The docs: "Containers on the default bridge network can only access each other by IP addresses, unless you use the `--link` option, which is considered legacy" (from the docs). A user-defined network gives names through that DNS server (*User-defined bridge networks*, next).

```quiz
id: unpublished
question: nginx runs on the default bridge with no `-p`. Who can load its page on port 80?
options:
  - text: The Docker host, using the container's IP, and other containers on the default bridge
    correct: true
  - text: Nobody
    why: "Publishing is for clients that have no route to the bridge. The node has one, and containers on the same bridge share it."
  - text: Any machine on the local network
    why: "Other machines have no route to `172.17.0.0/16`; those addresses exist only inside the host."
  - text: Only containers started with `--link`
    why: "With the default `icc: true`, every container on the default bridge reaches every port by address. Links add a name, not access."
explain: Publishing is only needed for clients outside the host, or on other networks.
```

```quiz
id: bridge-names
question: "A container on the default bridge runs `nslookup db-a 127.0.0.11` and gets `Connection refused`. Why?"
options:
  - text: "Nothing listens on 127.0.0.11 there: Docker's embedded DNS server serves user-defined networks, and the default bridge's containers use the servers in their copied resolv.conf"
    correct: true
  - text: "db-a publishes no port"
    why: "Name lookup has nothing to do with published ports."
  - text: "BusyBox's nslookup can't use 127.0.0.11"
    why: "The same command works on a user-defined network, where the embedded server answers."
  - text: "db-a is stopped"
    why: "A stopped container would give a missing name, not a refused connection to the server."
explain: "On the default bridge, names only come from legacy links, which write /etc/hosts."
```

## Going out: masquerading

A container's packets for other networks go to docker0, and the node forwards them. The mirror is on the node's network. The firewall's rules are root's to read, so `iptables` runs with `sudo`:

```console runnable
$ getent hosts mirror; ip -br addr show eth0
172.19.0.2      mirror
eth0@if101       UP             172.19.0.3/16
$ sudo iptables -t nat -S POSTROUTING
-P POSTROUTING ACCEPT
-A POSTROUTING -s 172.17.0.0/16 ! -o docker0 -j MASQUERADE
-A POSTROUTING -d 127.0.0.11/32 -j DOCKER_POSTROUTING
$ docker exec db-b wget -qO- http://172.19.0.2:5000/v2/; echo
{}
```

The registry answered `{}`. The first rule in the NAT table's `POSTROUTING` chain did the work: packets from `172.17.0.0/16` (`-s`) leaving through any interface except docker0 (`! -o docker0`) get the source address of the interface they leave by (`-j MASQUERADE`). The docs: "They use "masquerading" which means, if the Docker host has Internet access, no additional configuration is needed for the container to have Internet access" (from the docs). The second rule isn't this daemon's: the node is a container on a user-defined network of the outer Docker, and that Docker added it for the node's own embedded DNS at `127.0.0.11`.

The kernel's connection tracking shows the rewrite:

```console runnable
$ sudo conntrack -L -p tcp --dport 5000 2>/dev/null | grep 'src=172.17'
tcp      6 119 TIME_WAIT src=172.17.0.3 dst=172.19.0.2 sport=46010 dport=5000 src=172.19.0.2 dst=172.19.0.3 sport=5000 dport=46010 [ASSURED] mark=0 use=1
```

`tcp 6` is the protocol and its number, `119` the seconds before the entry expires, `TIME_WAIT` the TCP state. Then two tuples: the connection as it was sent (`src=172.17.0.3 dst=172.19.0.2`, db-b to the registry) and the reply as it is expected (`src=172.19.0.2 dst=172.19.0.3`). The reply goes to `172.19.0.3`, the node, not to db-b: the registry saw the node's address. `[ASSURED]` means traffic went both ways.

Traffic to the node's **own** address isn't rewritten. With a Python web server listening on the node's `172.19.0.3:8899` and logging to `~/lab/db/http.log` (started with `python3 -m http.server 8899 --bind 172.19.0.3 > ~/lab/db/http.log 2>&1 &`):

```console runnable
$ docker exec db-b wget -qO- http://172.19.0.3:8899/ > /dev/null; tail -n 1 /home/learner/lab/db/http.log
172.17.0.3 - - [30/Sep/2026 18:39:50] "GET / HTTP/1.1" 200 -
$ sudo iptables -t nat -L POSTROUTING -v -n
Chain POSTROUTING (policy ACCEPT 0 packets, 0 bytes)
 pkts bytes target     prot opt in     out     source               destination
    1    60 MASQUERADE  all  --  *      !docker0  172.17.0.0/16        0.0.0.0/0
   46  3154 DOCKER_POSTROUTING  all  --  *      *       0.0.0.0/0            127.0.0.11
```

The server logged the container's own address, `172.17.0.3`. A packet for one of the node's addresses is delivered locally; it never leaves through an interface, so it never passes `POSTROUTING`. The counters agree: `MASQUERADE` matched **1 packet** of 60 bytes, the first packet of the connection to the registry. The NAT table sees only the first packet of each connection; the rest follow the decision conntrack remembers.

## Addresses come and go

```console runnable
$ docker run -d --name db-c alpine:3.22 sleep 1d
27198cdc305a69a9b0548b90fd3ac0b92e1b8846714132375b9c1287fe867619
$ docker inspect -f '{{.Name}} {{.NetworkSettings.Networks.bridge.IPAddress}} {{.NetworkSettings.Networks.bridge.MacAddress}}' db-a db-b db-c
/db-a 172.17.0.2 62:72:56:d7:63:ba
/db-b 172.17.0.3 56:40:d9:0c:92:b9
/db-c 172.17.0.4 e2:d9:e0:9b:db:d3
$ docker stop -t 0 db-b; docker inspect db-b -f '{{json .NetworkSettings.Networks.bridge}}' | jq -c '{IPAddress, MacAddress, EndpointID, Gateway}'
db-b
{"IPAddress":"","MacAddress":"","EndpointID":"","Gateway":""}
$ docker network inspect bridge -f '{{range .Containers}}{{.Name}} {{.IPv4Address}}{{println}}{{end}}'
db-c 172.17.0.4/16
db-a 172.17.0.2/16
```

- Containers get the lowest free address in order: `.2`, `.3`, `.4`.
- A stopped container has **no** address. The endpoint's fields are empty, and the network lists only running containers. The docs: "Stopped containers lose their IP addresses" (from the docs).

Now start a new container, then db-b again:

```console runnable
$ docker run -d --name db-d alpine:3.22 sleep 1d > /dev/null; docker start db-b > /dev/null; docker inspect -f '{{.Name}} {{.NetworkSettings.Networks.bridge.IPAddress}} {{.NetworkSettings.Networks.bridge.MacAddress}}' db-a db-b db-c db-d
/db-a 172.17.0.2 62:72:56:d7:63:ba
/db-b 172.17.0.5 26:be:45:17:1f:33
/db-c 172.17.0.4 e2:d9:e0:9b:db:d3
/db-d 172.17.0.3 16:3e:cd:5f:97:7b
$ docker restart -t 0 db-c > /dev/null; docker inspect -f '{{.Name}} {{.NetworkSettings.Networks.bridge.IPAddress}} {{.NetworkSettings.Networks.bridge.MacAddress}}' db-c
/db-c 172.17.0.4 36:f5:cd:28:1c:1f
```

- db-d took `.3`, db-b's old address, because it was the lowest free one. db-b came back with `.5` and a new MAC.
- db-c kept `.4` across a restart, but only because `.4` was the lowest free address at that moment; its MAC changed.

Nothing ties an address to a container. Anything that stores one, a config file, an environment variable, a firewall rule, breaks the next time containers start in a different order. On the default bridge you can't even pin one:

```console runnable
$ docker run --rm --ip 172.17.0.50 alpine:3.22 true
docker: Error response from daemon: invalid config for network bridge: invalid endpoint settings:
user-specified IP address is supported on user-defined networks only

Run 'docker run --help' for more information
$ docker run --rm --network-alias web alpine:3.22 true
docker: network-scoped aliases are only supported for user-defined networks

Run 'docker run --help' for more information
```

The daemon refuses a fixed address, and the CLI refuses an alias before sending anything (its message has no `Error response from daemon`). The daemon has the same two checks for requests that skip the CLI (from the source, `daemon/container_operations.go`):

```go
	if !containertypes.NetworkMode(nwName).IsUserDefined() {
		hasStaticAddresses := ipamConfig.IPv4Address.IsValid() || ipamConfig.IPv6Address.IsValid()
		// On Linux, user-specified IP address is accepted only by networks with user-specified subnets.
		if hasStaticAddresses && !enableIPOnPredefinedNetwork() {
			errs = append(errs, cerrdefs.ErrInvalidArgument.WithMessage("user-specified IP address is supported on user-defined networks only"))
		}
		if len(epConfig.Aliases) > 0 && !serviceDiscoveryOnDefaultNetwork() {
			errs = append(errs, cerrdefs.ErrInvalidArgument.WithMessage("network-scoped aliases are only supported for user-defined networks"))
		}
	}
```

On a user-defined network both work, a fixed address as long as you chose the network's subnet (*User-defined bridge networks*).

```quiz
id: ip-reuse
question: "db-b (172.17.0.3) stops. db-d starts, then db-b starts again. db-a has .2 and db-c has .4. Which addresses do db-d and db-b get?"
options:
  - text: "db-d gets .3 and db-b gets .5"
    correct: true
  - text: "db-b gets .3 back and db-d gets .5"
    why: "A stopped container keeps no address. db-d asked first and got the lowest free one."
  - text: "db-d gets .5 and db-b gets .3"
    why: "Addresses aren't reserved for stopped containers; the lowest free address goes to whoever asks first."
explain: "The endpoint's IPAddress is empty while a container is stopped."
```

## Leaving and joining while running

The docs say: "To remove a container from the default bridge network, you need to stop the container and recreate it with different network options" (from the docs). Docker 29.8.1 doesn't need that. Starting again from a clean node (`docker rm -f -v db-a db-b db-c db-d`):

```console runnable
$ docker run -d --name db-a -e DB_PASSWORD=labsecret nginx:alpine > /dev/null; docker run -d --name db-c alpine:3.22 sleep 1d > /dev/null; docker exec db-c ip -o -4 addr show
1: lo    inet 127.0.0.1/8 scope host lo\       valid_lft forever preferred_lft forever
11: eth0    inet 172.17.0.3/16 brd 172.17.255.255 scope global eth0\       valid_lft forever preferred_lft forever
$ docker network disconnect bridge db-c; docker exec db-c ip -o -4 addr show; docker inspect db-c -f '{{.HostConfig.NetworkMode}} [{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}]'
1: lo    inet 127.0.0.1/8 scope host lo\       valid_lft forever preferred_lft forever
bridge []
$ docker network connect bridge db-c; docker exec db-c ip -o -4 addr show
1: lo    inet 127.0.0.1/8 scope host lo\       valid_lft forever preferred_lft forever
12: eth0    inet 172.17.0.3/16 brd 172.17.255.255 scope global eth0\       valid_lft forever preferred_lft forever
```

- `docker network disconnect bridge db-c` works on the running container. Only `lo` is left, and the list of networks is empty, while `NetworkMode` still says `bridge`: that's what it was created with, not where it is.
- `docker network connect bridge db-c` gives it a new `eth0`, interface 12 this time: a new veth pair. The address is `.3` again, the lowest free one.

A running container can also move to a network of your own and off the default bridge, which is what the docs' "stop and recreate" is meant to achieve:

```console runnable
$ docker network create lab-net
e01dfc38f8e656553460be5f4a4f5242d2b5276779cd9975c4ee25d41fb8ac1a
$ docker network connect lab-net db-c; docker network disconnect bridge db-c; docker exec db-c ip -o -4 addr show; docker inspect db-c -f '{{.HostConfig.NetworkMode}} [{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}]'
1: lo    inet 127.0.0.1/8 scope host lo\       valid_lft forever preferred_lft forever
13: eth1    inet 172.18.0.2/16 brd 172.18.255.255 scope global eth1\       valid_lft forever preferred_lft forever
bridge [lab-net ]
$ docker restart -t 0 db-c > /dev/null; docker exec db-c ip -o -4 addr show
1: lo    inet 127.0.0.1/8 scope host lo\       valid_lft forever preferred_lft forever
11: eth0    inet 172.18.0.2/16 brd 172.18.255.255 scope global eth0\       valid_lft forever preferred_lft forever
```

The container kept running through both steps and ended up on `lab-net` only. Its interface is `eth1` because `eth0` existed when lab-net was connected; after a restart the one interface is `eth0` again. `NetworkMode` still reads `bridge`, and a restart doesn't put it back on the default bridge: the list of networks is what counts.

### Two names for the default

```console runnable
$ docker run --rm --network default alpine:3.22 ip -o -4 addr show
1: lo    inet 127.0.0.1/8 scope host lo\       valid_lft forever preferred_lft forever
11: eth0    inet 172.17.0.3/16 brd 172.17.255.255 scope global eth0\       valid_lft forever preferred_lft forever
$ docker run --rm --network bridge alpine:3.22 ip -o -4 addr show
1: lo    inet 127.0.0.1/8 scope host lo\       valid_lft forever preferred_lft forever
11: eth0    inet 172.17.0.3/16 brd 172.17.255.255 scope global eth0\       valid_lft forever preferred_lft forever
$ docker create --name db-n alpine:3.22 > /dev/null; docker inspect db-n -f '{{.HostConfig.NetworkMode}}'; docker rm db-n > /dev/null
bridge
```

`--network default` and `--network bridge` land in the same place, and a container created without `--network` records `bridge` as its network mode. (`ip -o` prints one line per address, with `\` where the next line would start.)

```quiz
id: move-running
question: "A running container is on the default bridge. How do you move it to your network `app-net` without stopping it?"
options:
  - text: "`docker network connect app-net NAME`, then `docker network disconnect bridge NAME`"
    correct: true
  - text: "It can't be done: stop the container and recreate it with `--network app-net`"
    why: "That's what the docs say, but connect and disconnect both work on a running container in Docker 29."
  - text: "`docker update --network app-net NAME`"
    why: "`docker update` changes resource limits and the restart policy, not networks."
explain: "Connect first, then disconnect, and the container is never without a network. NetworkMode keeps saying bridge."
```

## Legacy links

Before user-defined networks, the only way to give one container a name for another was `--link NAME:ALIAS`. It still works on the default bridge in Docker 29, with a warning. The docs: "Links on the default `bridge` network are deprecated and scheduled for removal in Docker Engine 30.0. Starting with Docker Engine 29.6, Docker emits a deprecation warning when you create a container with these links" (from the docs). Learn to read links in old scripts and Compose files, and to take them out.

db-a from the last section runs nginx with `-e DB_PASSWORD=labsecret`. Link a new container to it under the alias `db`:

```console runnable
$ docker run -d --name web --link db-a:db alpine:3.22 sleep 1d
WARNING: Links on the default bridge network are deprecated and will be removed in a future release. Use a custom network instead.
4893528d6cf098a14eecdcb4e871783b96d28da9cde7b9935c37938442e56f27
$ docker inspect -f '{{.HostConfig.Links}}' web
[/db-a:/web/db]
```

The warning comes from the daemon's create call, for any container on the default bridge that has links (from the source, `daemon/create.go`):

```go
	if runtime.GOOS == "linux" && (opts.params.HostConfig.NetworkMode.IsDefault() || opts.params.HostConfig.NetworkMode.IsBridge()) && len(opts.params.HostConfig.Links) > 0 {
		warnings = append(warnings, "Links on the default bridge network are deprecated and will be removed in a future release. Use a custom network instead.")
	}
```

`HostConfig.Links` stores the link as `/db-a:/web/db`: the target's name, then the link's own name, the recipient's name and the alias. That second part, `/web/db`, is how you refer to the link later.

### The hosts entry

```console runnable
$ docker exec web cat /etc/hosts
127.0.0.1	localhost
::1	localhost ip6-localhost ip6-loopback
fe00::	ip6-localnet
ff00::	ip6-mcastprefix
ff02::1	ip6-allnodes
ff02::2	ip6-allrouters
172.17.0.2	db 7b1d4deaed4e db-a
172.17.0.3	4893528d6cf0
$ docker exec web env | sort
HOME=/root
HOSTNAME=4893528d6cf0
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
$ docker exec web wget -qO- http://db/ | grep '<title>'
<title>Welcome to nginx!</title>
$ docker exec web wget -qO- http://db-a/ | grep '<title>'
<title>Welcome to nginx!</title>
```

The link is a line in the recipient's `/etc/hosts`, above its own line: db-a's address, then the alias `db`, db-a's hostname `7b1d4deaed4e` and its name `db-a`. Any of the three works, with no DNS server involved. The environment has nothing from db-a (see *Link environment variables*). The daemon writes that line when the recipient joins the bridge (from the source, `daemon/container_operations_unix.go`):

```go
	for linkAlias, child := range children {
		_, alias := path.Split(linkAlias)
		// allow access to the linked container via the alias, real name, and container hostname
		aliasList := alias + " " + child.Config.Hostname
		// only add the name if alias isn't equal to the name
		if alias != child.Name[1:] {
			aliasList = aliasList + " " + child.Name[1:]
		}
		defaultNW := child.NetworkSettings.Networks[network.DefaultNetwork]
		if defaultNW.IPAddress.IsValid() {
			if err := sb.AddHostsEntry(ctx, aliasList, defaultNW.IPAddress.Unmap()); err != nil {
				return errors.Wrapf(err, "failed to add address to /etc/hosts for link to %s", child.Name)
			}
		}
```

The name is left out when you link without an alias, since the alias is then the name already. Links go one way only:

```console runnable
$ docker exec db-a tail -n 1 /etc/hosts
172.17.0.2	7b1d4deaed4e
$ docker inspect -f '{{json .NetworkSettings.Networks.bridge.Links}}' web
null
```

db-a has no line for web; for that, db-a would need its own link, which is why the docs warn that links "need to be created in both directions" (from the docs). And the endpoint's `Links` field stays `null`: the default bridge's links live in `HostConfig.Links`.

### When the target moves

A link follows its target's address. These examples come from a second run of the same setup, so db-a's hostname is `dcff3ddf6495` this time. Stop db-a, let another container take its address, and start db-a again:

```console runnable
$ docker exec web tail -n 2 /etc/hosts
172.17.0.2	db dcff3ddf6495 db-a
172.17.0.3	72d25578345d
$ docker stop -t 0 db-a > /dev/null; docker run -d --name taker alpine:3.22 sleep 1d > /dev/null; docker start db-a > /dev/null; docker inspect -f '{{.Name}} {{.NetworkSettings.Networks.bridge.IPAddress}}' web taker db-a; docker exec web tail -n 2 /etc/hosts
/web 172.17.0.3
/taker 172.17.0.2
/db-a 172.17.0.4
172.17.0.4	db dcff3ddf6495 db-a
172.17.0.3	72d25578345d
$ docker exec web wget -qO- http://db/ | grep '<title>'
<title>Welcome to nginx!</title>
```

taker got `.2`, db-a came back as `.4`, and web's line changed to `.4` while web kept running. When a container joins the bridge, the daemon rewrites the entry in every container that links to it (from the source):

```go
	for alias, parent := range parents {
		_, alias = path.Split(alias)
		// Update ctr's IP address in /etc/hosts files in containers with legacy-links to ctr.
		log.G(context.TODO()).Debugf("Update /etc/hosts of %s for alias %s with ip %s", parent.ID, alias, epConfig.IPAddress)
		if psb, _ := daemon.netController.GetSandbox(parent.ID); psb != nil {
			if err := psb.UpdateHostsEntry(alias, epConfig.IPAddress); err != nil {
				return errors.Wrapf(err, "failed to update /etc/hosts of %s for alias %s with IP %s",
					parent.ID, alias, epConfig.IPAddress)
			}
```

This is the one thing the docs promise about links that holds without conditions: "If you restart the source container, the `/etc/hosts` files on the linked containers are automatically updated with the source container's new IP address" (from the docs).

Several links from one container:

```console runnable
$ docker run --rm --link db-a:db --link db-a:db2 alpine:3.22 tail -n 3 /etc/hosts
WARNING: Links on the default bridge network are deprecated and will be removed in a future release. Use a custom network instead.
172.17.0.4	db dcff3ddf6495 db-a
172.17.0.4	db2 dcff3ddf6495 db-a
172.17.0.5	8caa74f69fef
$ docker run --rm --link db-a:db --link taker:db alpine:3.22 tail -n 3 /etc/hosts
WARNING: Links on the default bridge network are deprecated and will be removed in a future release. Use a custom network instead.
ff02::2	ip6-allrouters
172.17.0.4	db dcff3ddf6495 db-a
172.17.0.5	3c45055c22c3
```

Two aliases for one target give two lines. Two targets under one alias give only the first: a link's name, `/<container>/db`, can point at one container, and the second is dropped without an error.

### When the target stops

A link to a stopped container is an error wherever the daemon checks links:

```console runnable
$ docker stop -t 0 db-a > /dev/null; docker run --rm --link db-a:db alpine:3.22 true; echo rc=$?
WARNING: Links on the default bridge network are deprecated and will be removed in a future release. Use a custom network instead.
docker: Error response from daemon: Cannot link to a non running container: /db-a AS /stupefied_banzai/db

Run 'docker run --help' for more information
rc=125
$ docker stop -t 0 db-a > /dev/null; docker restart -t 0 web; docker ps -a --filter name=web --format '{{.Names}} {{.Status}}'
Error response from daemon: Cannot restart container web: Cannot link to a non running container: /db-a AS /web/db
web Exited (137) Less than a second ago
$ docker stop -t 0 db-a > /dev/null; docker exec web true; echo rc=$?
Error response from daemon: Cannot link to a non running container: /db-a AS /web/db
rc=1
$ docker start db-a > /dev/null; docker exec web true; echo rc=$?
rc=0
```

- A new container with a link to a stopped one doesn't start: `docker run` fails with 125. `stupefied_banzai` is the random name the new container would have had.
- `docker restart web` is worse: the stop half works, the start half fails, and web is left **Exited (137)**, stopped by SIGKILL after `-t 0`. A restart policy or a script that restarts the recipient first takes it down.
- Even `docker exec` into a running web (in another run, with both containers started again) fails with the same message, and works again once db-a runs.

All three run the same check. It's in `setupLinkedContainers`, which a container start and every exec call (from the source):

```go
func (daemon *Daemon) setupLinkedContainers(ctr *container.Container) ([]string, error) {
	bridgeSettings := ctr.NetworkSettings.Networks[network.DefaultNetwork]
	if bridgeSettings == nil || bridgeSettings.EndpointSettings == nil {
		return nil, nil
	}

	var env []string
	for linkAlias, child := range daemon.linkIndex.children(ctr) {
		if !child.State.IsRunning() {
			return nil, fmt.Errorf("Cannot link to a non running container: %s AS %s", child.Name, linkAlias)
		}

		childBridgeSettings := child.NetworkSettings.Networks[network.DefaultNetwork]
		if childBridgeSettings == nil || childBridgeSettings.EndpointSettings == nil {
			return nil, fmt.Errorf("container %s not attached to default bridge network", child.ID)
		}

		// Environment variables defined when using legacy links are deprecated and will be removed in a future release.
		// Allow users to restore the old behavior through this escape hatch.
		if os.Getenv("DOCKER_KEEP_DEPRECATED_LEGACY_LINKS_ENV_VARS") == "1" {
			linkEnvVars := links.EnvVars(
				netipstringer.Addr(bridgeSettings.IPAddress.Unmap()),
				netipstringer.Addr(childBridgeSettings.IPAddress.Unmap()),
				linkAlias,
				child.Config.Env,
				child.Config.ExposedPorts,
			)
			env = append(env, linkEnvVars...)
		}
	}

	return env, nil
}
```

```go
	linkedEnv, err := daemon.setupLinkedContainers(cntr)
	if err != nil {
		return "", err
	}
	execConfig.Env = container.ReplaceOrAppendEnvValues(cntr.CreateDaemonEnvironment(options.Tty, linkedEnv), options.Env)
```

Other errors:

```console runnable
$ docker run --rm --link nosuch:db alpine:3.22 true
docker: Error response from daemon: could not get container for nosuch: No such container: nosuch

Run 'docker run --help' for more information
```

### Removing a link

`docker rm --link` removes a link and leaves both containers alone:

```console runnable
$ docker rm --link /web/db; docker inspect -f '{{.HostConfig.Links}}' web; docker exec web tail -n 1 /etc/hosts
/web/db
[]
172.17.0.4	4893528d6cf0
$ docker rm --link /web/db
Error response from daemon: No such container: web/db
```

It prints the link's name, and `HostConfig.Links` is empty. A second try finds nothing: the message says "container" because link names live in the same registry as container names. The hosts line goes at once, as the second run shows:

```console runnable
$ docker start db-a web > /dev/null; docker rm --link /web/db; docker exec web tail -n 2 /etc/hosts; docker exec web wget -qO- http://db/ | grep '<title>'
/web/db
ff02::2	ip6-allrouters
172.17.0.4	72d25578345d
wget: bad address 'db'
$ docker restart -t 0 web > /dev/null; docker exec web tail -n 2 /etc/hosts
ff02::2	ip6-allrouters
172.17.0.4	72d25578345d
```

The `db` line is gone from the running container's file (the two last lines are `ff02::2` and web's own). wget found no hosts entry, asked the servers in resolv.conf, and got nothing back for `db`: `bad address`. It stays gone after a restart.

### Links on a user-defined network

`--link` also works on user-defined networks, where it isn't deprecated: "Links on non-default networks remain supported" (from the docs). There it's just another name in the embedded DNS server:

```console runnable
$ docker network create lab-net > /dev/null; docker run -d --name u1 --network lab-net nginx:alpine > /dev/null; docker run --rm --network lab-net --link u1:olddb alpine:3.22 sh -c 'tail -n 1 /etc/hosts; nslookup olddb 127.0.0.11'
172.18.0.3	3fff398ac503
Server:		127.0.0.11
Address:	127.0.0.11:53

Non-authoritative answer:

Non-authoritative answer:
Name:	olddb
Address: 172.18.0.2
$ docker run --rm --network lab-net --link db-a:x alpine:3.22 sh -c 'tail -n 1 /etc/hosts; nslookup x 127.0.0.11'
172.18.0.3	5f0ed7eb190e
Server:		127.0.0.11
Address:	127.0.0.11:53

Non-authoritative answer:

Non-authoritative answer:
```

- `olddb` resolves to u1's address, `172.18.0.2`, through `127.0.0.11`. BusyBox's `nslookup` prints a block for each of the two questions it asks, an IPv4 and an IPv6 address; only the IPv4 one has an answer.
- A link on lab-net to db-a, which is on the default bridge, is accepted without a word, and `x` resolves to nothing: the two containers share no network.

The other way round is refused. From the default bridge to u1 on lab-net:

```console runnable
$ docker run --rm --link u1:x alpine:3.22 true
WARNING: Links on the default bridge network are deprecated and will be removed in a future release. Use a custom network instead.
docker: Error response from daemon: container 5b351178ffcf6769c8d06eb744959da07d3ba687febaa9a4e417d9444793a837 not attached to default bridge network

Run 'docker run --help' for more information
```

That's the second check in `setupLinkedContainers` above, which names the target by its ID: a link from the default bridge needs its target there too.

### Link environment variables

Links used to put the target's details into the recipient's environment. Not any more: web's environment, printed with its hosts file above, had only `HOME`, `HOSTNAME` and `PATH`.

The docs: "Legacy-link environment variables were deprecated in Docker Engine 28.4, are disabled by default in Docker Engine 29.0, and are scheduled for removal in Docker Engine 30.0. In Docker Engine 29.x, set `DOCKER_KEEP_DEPRECATED_LEGACY_LINKS_ENV_VARS=1` in the `dockerd` process environment and restart the daemon to temporarily re-enable them" (from the docs). The check is the `os.Getenv` in `setupLinkedContainers` above. To see what old applications expected, the daemon was started by hand, as root, with the variable set (on a systemd host it would go into a drop-in's `Environment=` line):

```bash runnable
sudo sandbox-dockerd stop
sudo sh -c 'DOCKER_KEEP_DEPRECATED_LEGACY_LINKS_ENV_VARS=1 dockerd >> /var/log/dockerd.log 2>&1 &'
```

```console runnable
$ sudo cat /proc/$(cat /var/run/docker.pid)/environ | tr '\0' '\n' | grep ^DOCKER_KEEP
DOCKER_KEEP_DEPRECATED_LEGACY_LINKS_ENV_VARS=1
$ docker run -d --name db-e -e DB_PASSWORD=labsecret --expose 8000-8002 --expose 53/udp nginx:alpine > /dev/null; docker inspect db-e -f '{{json .Config.ExposedPorts}}'
{"53/udp":{},"80/tcp":{},"8000/tcp":{},"8001/tcp":{},"8002/tcp":{}}
$ docker run --rm --link db-e:db alpine:3.22 env | grep '^DB_' | sort
WARNING: Links on the default bridge network are deprecated and will be removed in a future release. Use a custom network instead.
DB_ENV_ACME_VERSION=0.4.1
DB_ENV_DB_PASSWORD=labsecret
DB_ENV_DYNPKG_RELEASE=1
DB_ENV_NGINX_VERSION=1.31.6
DB_ENV_NJS_RELEASE=1
DB_ENV_NJS_VERSION=1.0.1
DB_ENV_PKG_RELEASE=1
DB_NAME=/nervous_mccarthy/db
DB_PORT=tcp://172.17.0.2:80
DB_PORT_53_UDP=udp://172.17.0.2:53
DB_PORT_53_UDP_ADDR=172.17.0.2
DB_PORT_53_UDP_PORT=53
DB_PORT_53_UDP_PROTO=udp
DB_PORT_8000_TCP=tcp://172.17.0.2:8000
DB_PORT_8000_TCP_ADDR=172.17.0.2
DB_PORT_8000_TCP_END=tcp://172.17.0.2:8002
DB_PORT_8000_TCP_PORT=8000
DB_PORT_8000_TCP_PORT_END=8002
DB_PORT_8000_TCP_PORT_START=8000
DB_PORT_8000_TCP_PROTO=tcp
DB_PORT_8000_TCP_START=tcp://172.17.0.2:8000
DB_PORT_8001_TCP=tcp://172.17.0.2:8001
DB_PORT_8001_TCP_ADDR=172.17.0.2
DB_PORT_8001_TCP_PORT=8001
DB_PORT_8001_TCP_PROTO=tcp
DB_PORT_8002_TCP=tcp://172.17.0.2:8002
DB_PORT_8002_TCP_ADDR=172.17.0.2
DB_PORT_8002_TCP_PORT=8002
DB_PORT_8002_TCP_PROTO=tcp
DB_PORT_80_TCP=tcp://172.17.0.2:80
DB_PORT_80_TCP_ADDR=172.17.0.2
DB_PORT_80_TCP_PORT=80
DB_PORT_80_TCP_PROTO=tcp
```

`/proc/<pid>/environ` holds a process's environment separated by NUL bytes; `tr` turns them into newlines. db-e exposes five ports: nginx's `80/tcp`, the range `8000-8002` and `53/udp`. From those, the link produced 33 variables. `ToEnv` builds them (from the source, `daemon/links/links.go`):

```go
func (l *Link) ToEnv() []string {
	_, n := path.Split(l.Name)
	alias := strings.ReplaceAll(strings.ToUpper(n), "-", "_")

	// sort the ports so that we can bulk the continuous ports together
	slices.SortFunc(l.Ports, withTCPPriority)

	env := make([]string, 0, 1+len(l.Ports)*4)
	var pStart, pEnd network.Port

	for i, p := range l.Ports {
		if i == 0 {
			pStart, pEnd = p, p
			env = append(env, fmt.Sprintf("%s_PORT=%s://%s:%d", alias, p.Proto(), l.ChildIP, p.Num()))
		}

		// These env-vars are produced for every port, regardless if they're part of a port-range.
		prefix := fmt.Sprintf("%s_PORT_%d_%s", alias, p.Num(), strings.ToUpper(string(p.Proto())))
		env = append(env, fmt.Sprintf("%s=%s://%s:%d", prefix, p.Proto(), l.ChildIP, p.Num()))
		env = append(env, fmt.Sprintf("%s_ADDR=%s", prefix, l.ChildIP))
		env = append(env, fmt.Sprintf("%s_PORT=%d", prefix, p.Num()))
		env = append(env, fmt.Sprintf("%s_PROTO=%s", prefix, p.Proto()))

		// Detect whether this port is part of a range (consecutive port number and same protocol).
		if p.Num() == pEnd.Num()+1 && p.Proto() == pEnd.Proto() {
			pEnd = p
			if i < len(l.Ports)-1 {
				continue
			}
		}

		if pEnd != pStart {
			prefix = fmt.Sprintf("%s_PORT_%d_%s", alias, pStart.Num(), strings.ToUpper(string(pStart.Proto())))
			env = append(env, fmt.Sprintf("%s_START=%s://%s:%d", prefix, pStart.Proto(), l.ChildIP, pStart.Num()))
			env = append(env, fmt.Sprintf("%s_PORT_START=%d", prefix, pStart.Num()))
			env = append(env, fmt.Sprintf("%s_END=%s://%s:%d", prefix, pEnd.Proto(), l.ChildIP, pEnd.Num()))
			env = append(env, fmt.Sprintf("%s_PORT_END=%d", prefix, pEnd.Num()))
		}

		// Reset for next range (if any)
		pStart, pEnd = p, p
	}

	// Load the linked container's name into the environment
	env = append(env, fmt.Sprintf("%s_NAME=%s", alias, l.Name))

	if l.ChildEnvironment != nil {
		for _, v := range l.ChildEnvironment {
			name, val, ok := strings.Cut(v, "=")
			if !ok {
				continue
			}
			// Ignore a few variables that are added during docker build (and not really relevant to linked containers)
			if name == "HOME" || name == "PATH" {
				continue
			}
			env = append(env, fmt.Sprintf("%s_ENV_%s=%s", alias, name, val))
		}
	}
	return env
}
```

Reading the list with the code:

| Variables | Where they come from |
| --- | --- |
| `DB_` | The alias upper-cased, with `-` turned into `_`. |
| `DB_PORT=tcp://172.17.0.2:80` | The first port after sorting: TCP ports first, lowest number first (`withTCPPriority`). So 80/tcp, not 53/udp. |
| `DB_PORT_80_TCP`, `…_ADDR`, `…_PORT`, `…_PROTO` | Four variables for every exposed port: the URL, the address, the number and the protocol. |
| `DB_PORT_8000_TCP_START`, `…_END`, `…_PORT_START`, `…_PORT_END` | Consecutive ports of one protocol are also described as a range, under the first port's name. |
| `DB_PORT_53_UDP…` | The UDP port, with the same four variables. |
| `DB_NAME=/nervous_mccarthy/db` | The link's name: the recipient's random name and the alias. |
| `DB_ENV_…` | Every variable in the target's `Config.Env`, from the image and from `-e`, except `HOME` and `PATH`. |

`DB_ENV_DB_PASSWORD=labsecret` is the reason the docs warn that "all environment variables originating from Docker within a container are made available to any container that links to it. This could have serious security implications if sensitive data is stored in them" (from the docs).

The variables aren't stored in the recipient. The daemon works them out each time a process starts in it:

```console runnable
$ docker run -d --name web2 --link db-e:db alpine:3.22 sleep 1d > /dev/null 2>&1; docker exec web2 env | grep -c '^DB_'; docker inspect web2 -f '{{json .Config.Env}}'
33
["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"]
```

`docker exec` sees all 33, but `Config.Env` holds only `PATH`: `setupLinkedContainers` runs for exec too. That makes two of the docs' statements only half right. "IP addresses stored in the environment variables are not automatically updated if the source container is restarted" and "These environment variables are only set for the first process in the container" (from the docs):

```console runnable
$ docker exec web2 printenv DB_PORT; docker exec web2 cat /proc/1/environ | tr '\0' '\n' | grep ^DB_PORT=
tcp://172.17.0.2:80
DB_PORT=tcp://172.17.0.2:80
$ docker stop -t 0 db-e > /dev/null; docker run -d --name taker alpine:3.22 sleep 1d > /dev/null; docker start db-e > /dev/null; docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' db-e; docker exec web2 printenv DB_PORT; docker exec web2 cat /proc/1/environ | tr '\0' '\n' | grep ^DB_PORT=
172.17.0.4
tcp://172.17.0.4:80
DB_PORT=tcp://172.17.0.2:80
```

After db-e moved from `.2` to `.4`, a new exec got the new address, while PID 1, started before the move, kept the old one: a process's environment is fixed when it starts. So the variables are set for **every** process the daemon starts, each with the values of its moment. Restarting the recipient gives PID 1 the new value too:

```console runnable
$ docker restart -t 0 web2 > /dev/null; docker exec web2 sh -c 'echo $DB_PORT'
tcp://172.17.0.4:80
```

An alias with a dash:

```console runnable
$ docker run --rm --link db-e:my-db alpine:3.22 env | grep -E '^MY_DB_(NAME|PORT)='
WARNING: Links on the default bridge network are deprecated and will be removed in a future release. Use a custom network instead.
MY_DB_PORT=tcp://172.17.0.4:80
MY_DB_NAME=/sharp_wescoff/my-db
```

Afterwards the hand-started daemon was stopped and the usual one started again, and the variable was gone:

```bash runnable
sudo kill $(cat /var/run/docker.pid); while [ -e /var/run/docker.pid ]; do sleep 0.5; done
sudo sandbox-dockerd start
```

```console runnable
$ sudo sandbox-dockerd status; sudo cat /proc/$(cat /var/run/docker.pid)/environ | tr '\0' '\n' | grep -c ^DOCKER_KEEP
running, pid 8779
0
```

The escape hatch is for an application you can't change yet. The fix is a user-defined network and configuration you pass on purpose.

```quiz
id: link-restart
question: "web was started with `--link db:db`. db is stopped. What does `docker restart web` do?"
options:
  - text: "It fails with `Cannot link to a non running container`, and web is left stopped"
    correct: true
  - text: "It restarts web, whose hosts entry for db is removed"
    why: "The start half checks every link first, and a stopped target is an error."
  - text: "It starts db first, then web"
    why: "Links never start other containers."
  - text: "It fails, and web keeps running"
    why: "restart stops first. The stop works, the start fails, and web ends Exited (137)."
explain: "docker exec into web fails the same way while db is stopped. Start db, then web."
```

```quiz
id: link-env-fresh
question: "With link environment variables re-enabled, web2 links to db-e as `db`. db-e restarts and moves from .2 to .4. What do `docker exec web2 printenv DB_PORT` and web2's PID 1 see?"
options:
  - text: "exec sees .4; PID 1 still has .2"
    correct: true
  - text: "Both see .2, because the variables are only set for the first process"
    why: "The daemon computes them for every exec too, with the current address."
  - text: "Both see .4, because the variables are updated like /etc/hosts"
    why: "A running process's environment never changes. Only new processes get the new value."
explain: "Config.Env doesn't store them; setupLinkedContainers runs at each start and exec."
```

```command
id: rm-link
question: "Remove the link that gives container `web` the name `db` for another container, without removing any container."
accept:
  - docker rm --link /web/db
  - docker container rm --link /web/db
  - docker rm -l /web/db
pattern: '^docker (container )?rm (--link|-l) /web/db$'
```

## A new ID at every start

The default bridge is rebuilt each time the daemon starts, and gets a new ID:

```console runnable
$ network_id_before=$(docker network ls -q -f name=^bridge$); sudo sandbox-dockerd restart; echo $network_id_before $(docker network ls -q -f name=^bridge$)
8b740183f6e1 19473791cef9
```

At start, the daemon deletes the bridge network it stored last time, then builds a new one from the current configuration, unless `bridge` is `none` (from the source, `daemon/daemon_unix.go`):

```go
	// Clear stale bridge network
	if n, err := controller.NetworkByName(network.NetworkBridge); err == nil {
		if err = n.Delete(); err != nil {
			return errors.Wrapf(err, `could not delete the default %q network`, network.NetworkBridge)
		}
		if len(conf.NetworkConfig.DefaultAddressPools.Value()) > 0 && !conf.LiveRestoreEnabled {
			removeDefaultBridgeInterface()
		}
	}

	if !conf.DisableBridge {
		// Initialize default driver "bridge"
		if err := initBridgeDriver(ctx, controller, conf.BridgeConfig); err != nil {
			return err
		}
	} else {
		removeDefaultBridgeInterface()
	}
```

Refer to the default bridge by its name, `bridge`, never by ID. Note what `n.Delete()` doesn't do unless `default-address-pools` is set: remove the docker0 **device**. That detail comes back below.

## Configuring the default bridge

"If your containers use the default bridge network, you can configure it, but all the containers use the same settings, such as MTU and `iptables` rules. In addition, configuring the default bridge network happens outside of Docker itself, and requires a restart of Docker" (from the docs). The keys and their flags:

| daemon.json key | Flag | Sets |
| --- | --- | --- |
| `bip` | `--bip` | docker0's address, in CIDR form; its subnet becomes the network's. |
| `fixed-cidr` | `--fixed-cidr` | The smaller range, inside the subnet, that containers get addresses from. |
| `default-gateway` | `--default-gateway` | The gateway containers use instead of docker0's address. |
| `mtu` | `--mtu` | The MTU of docker0 and containers' interfaces. |
| `icc` | `--icc` | Whether containers on it may reach each other. |
| `ip` | `--ip` | The default address `-p` binds to. |
| `ip-masq` | `--ip-masq` | Whether traffic leaving it is masqueraded. |
| `bridge` | `-b`, `--bridge` | A bridge device you manage instead of docker0, or `none` for no default bridge. |
| `ipv6`, `bip6`, `fixed-cidr-v6`, `default-gateway-v6` | same names | The IPv6 side, in *IPv6 networks* ([[advanced-networking]]). |

`dockerd --help` describes them (the help wraps descriptions over lines; `-A1` prints the line after each match):

```console runnable
$ dockerd --help | grep -E -A1 -- '--(bridge|bip|fixed-cidr|default-gateway|icc|ip|ip-masq|mtu) '
      --bip string                            IPv4 address for the
                                              default bridge
--
  -b, --bridge string                         Attach containers to a
                                              network bridge
--
      --default-gateway ip                    Default gateway IPv4
                                              address for the default
--
      --fixed-cidr string                     IPv4 subnet for the default
                                              bridge network
--
      --icc                                   Enable inter-container
                                              communication for the
--
      --ip ip                                 Host IP for port publishing
                                              from the default bridge
--
      --ip-masq                               Enable IP masquerading for
                                              the default bridge network
--
      --mtu int                               Set the MTU for the default
                                              "bridge" network (default 1500)
```

In the daemon's configuration they sit in `DefaultBridgeConfig` (from the source, `daemon/config/config_linux.go`, and `daemon/config/config.go` for the last two):

```go
// DefaultBridgeConfig stores all the parameters for the default bridge network.
type DefaultBridgeConfig struct {
	commonBridgeConfig

	// Fields below here are platform specific.
	EnableIPv6                  bool   `json:"ipv6,omitempty"`
	FixedCIDRv6                 string `json:"fixed-cidr-v6,omitempty"`
	MTU                         int    `json:"mtu,omitempty"`
	DefaultIP                   net.IP `json:"ip,omitempty"`
	IP                          string `json:"bip,omitempty"`
	IP6                         string `json:"bip6,omitempty"`
	DefaultGatewayIPv4          net.IP `json:"default-gateway,omitempty"`
	DefaultGatewayIPv6          net.IP `json:"default-gateway-v6,omitempty"`
	InterContainerCommunication bool   `json:"icc,omitempty"`
}
```

```go
// commonBridgeConfig stores all the platform-common bridge driver specific
// configuration.
type commonBridgeConfig struct {
	Iface     string `json:"bridge,omitempty"`
	FixedCIDR string `json:"fixed-cidr,omitempty"`
}
```

`ip-masq` sits in the wider `BridgeConfig`, next to `iptables`, but it's a default-bridge setting like the others: in the test below, `false` leaves a network you create masquerading. `dns` isn't a bridge key at all: it sets the DNS servers for containers on every network (*DNS, hostnames and hosts entries*).

### icc: false

`"icc": false` in daemon.json, then a restart:

```console runnable
$ cat /etc/docker/daemon.json; docker network inspect bridge -f '{{index .Options "com.docker.network.bridge.enable_icc"}}'
{
  "hosts": [
    "unix:///var/run/docker.sock"
  ],
  "registry-mirrors": [
    "http://mirror:5000"
  ],
  "icc": false
}
false
$ docker run -d --name db-a nginx:alpine > /dev/null; docker run -d --name db-b alpine:3.22 sleep 1d > /dev/null; docker exec db-b wget -T 3 -qO- http://172.17.0.2/; echo rc=$?
wget: download timed out
rc=1
$ docker exec db-b ping -c 1 -W 2 172.17.0.2; echo rc=$?
PING 172.17.0.2 (172.17.0.2): 56 data bytes

--- 172.17.0.2 ping statistics ---
1 packets transmitted, 0 packets received, 100% packet loss
rc=1
$ curl -s -m 3 http://172.17.0.2/ | grep '<title>'
<title>Welcome to nginx!</title>
$ docker exec db-b wget -qO- http://172.19.0.2:5000/v2/; echo
{}
```

Container to container is cut: wget times out after 3 seconds (`-T 3`) and ping loses every packet. The node still reaches the container, and the container still reaches other networks. The filter rules that mention docker0:

```console runnable
$ sudo iptables -S | grep docker0
-A DOCKER ! -i docker0 -o docker0 -j DROP
-A DOCKER-BRIDGE -o docker0 -j DOCKER
-A DOCKER-CT -o docker0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
-A DOCKER-FORWARD -i docker0 -o docker0 -j DROP
-A DOCKER-FORWARD -i docker0 ! -o docker0 -j ACCEPT
```

| Rule | What it does |
| --- | --- |
| `-A DOCKER ! -i docker0 -o docker0 -j DROP` | Traffic coming from another interface into docker0 that no earlier `DOCKER` rule accepted is dropped. Published ports get ACCEPT rules in `DOCKER` ahead of it. |
| `-A DOCKER-BRIDGE -o docker0 -j DOCKER` | Anything going out to docker0 is checked by the `DOCKER` chain. |
| `-A DOCKER-CT -o docker0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT` | Replies to connections containers made are let back in. |
| `-A DOCKER-FORWARD -i docker0 -o docker0 -j DROP` | **The icc rule**: in from docker0 and out to docker0, container to container, dropped. |
| `-A DOCKER-FORWARD -i docker0 ! -o docker0 -j ACCEPT` | From containers to anywhere else: allowed. |

The node's own traffic to a container goes through `OUTPUT`, not `FORWARD`, so none of these rules touch it. *Packet filtering and firewalls* ([[advanced-networking]]) walks through the chains.

A link opens a hole. The recipient gets exactly the target's exposed ports:

```console runnable
$ docker run -d --name web --link db-a:db alpine:3.22 sleep 1d > /dev/null 2>&1; docker exec web wget -T 3 -qO- http://db/ | grep '<title>'
<title>Welcome to nginx!</title>
$ docker exec web ping -c 1 -W 2 db; echo rc=$?
PING db (172.17.0.2): 56 data bytes

--- db ping statistics ---
1 packets transmitted, 0 packets received, 100% packet loss
rc=1
$ sudo iptables -S | grep -E '172\.17\.0\.(2|4)'
-A DOCKER -s 172.17.0.4/32 -d 172.17.0.2/32 -i docker0 -o docker0 -p tcp -m tcp --dport 80 -j ACCEPT
-A DOCKER -s 172.17.0.2/32 -d 172.17.0.4/32 -i docker0 -o docker0 -p tcp -m tcp --sport 80 -j ACCEPT
```

web (`.4`) reaches db-a's port 80, the one nginx's image exposes, but not ping. Two rules in `DOCKER` allow TCP from web to db-a's port 80 and the answers back from it. This is the setup the links docs describe when they say "The connection is secure and private; only the linked `web` container can communicate with the `db` container" (from the docs). With the default `icc: true`, it isn't: every container on the bridge reaches db-a, linked or not.

`icc` doesn't close published ports. A container can still reach another through the node's address and a published port:

```console runnable
$ docker run -d --name db-p -p 8080:80 nginx:alpine > /dev/null; docker exec db-b wget -T 3 -qO- http://172.19.0.3:8080/ | grep '<title>'
<title>Welcome to nginx!</title>
```

*Daemon security defaults* in [[engine-hardening]] sets `icc` as part of a safe node and does the same for networks you create.

### ip, mtu and ip-masq

Three keys at once, then a restart:

```console runnable
$ cat /etc/docker/daemon.json; docker network inspect bridge -f '{{json .Options}}' | jq .
{
  "hosts": [
    "unix:///var/run/docker.sock"
  ],
  "registry-mirrors": [
    "http://mirror:5000"
  ],
  "ip": "127.0.0.1",
  "mtu": 1400,
  "ip-masq": false
}
{
  "com.docker.network.bridge.default_bridge": "true",
  "com.docker.network.bridge.enable_icc": "true",
  "com.docker.network.bridge.enable_ip_masquerade": "false",
  "com.docker.network.bridge.host_binding_ipv4": "127.0.0.1",
  "com.docker.network.bridge.name": "docker0",
  "com.docker.network.driver.mtu": "1400"
}
```

The options changed with them: `enable_ip_masquerade` false, `host_binding_ipv4` `127.0.0.1`, `mtu` 1400.

**`ip`** changes where `-p` binds by default. For comparison, with the default configuration:

```console runnable
$ docker run -d --name p0 -p 8080:80 nginx:alpine > /dev/null; docker port p0; docker rm -f -v p0 > /dev/null
80/tcp -> 0.0.0.0:8080
80/tcp -> [::]:8080
```

`-p 8080:80` binds every IPv4 and IPv6 address. With `"ip": "127.0.0.1"`:

```console runnable
$ docker run -d --name p1 -p 8080:80 nginx:alpine > /dev/null; docker port p1
80/tcp -> 127.0.0.1:8080
$ curl -s -m 3 http://127.0.0.1:8080/ | grep '<title>'; curl -s -m 3 http://172.19.0.3:8080/; echo rc=$?
<title>Welcome to nginx!</title>
rc=7
$ docker run -d --name p3 -p 0.0.0.0:8082:80 nginx:alpine > /dev/null; docker port p3
80/tcp -> 0.0.0.0:8082
$ docker network create lab-net > /dev/null; docker run -d --name p2 --network lab-net -p 8081:80 nginx:alpine > /dev/null; docker port p2; docker network inspect lab-net -f '{{json .Options}}'
80/tcp -> 0.0.0.0:8081
80/tcp -> [::]:8081
{}
```

- The port is on `127.0.0.1` only: loopback works, the node's own address is refused (curl's exit code 7, failed to connect). Other machines can't reach it.
- An address in `-p` wins over the default.
- A container on `lab-net` still binds everything, and lab-net's options are empty: `ip` is a setting of the default bridge only.

**`mtu`**:

```console runnable
$ ip link show docker0 | head -n 1; docker exec p1 ip link show eth0 | head -n 1; docker exec p2 ip link show eth0 | head -n 1
12: docker0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1400 qdisc noqueue state UP mode DEFAULT group default
11: eth0@if125: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1400 qdisc noqueue state UP
11: eth0@if128: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UP
```

docker0 and p1 on the default bridge are at 1400, p2 on lab-net at 1500. Lower the MTU when the node's own link carries less than 1500 bytes per packet, for example inside a VPN, or large packets from containers are lost.

**`ip-masq: false`**:

```console runnable
$ sudo iptables -t nat -S POSTROUTING
-P POSTROUTING ACCEPT
-A POSTROUTING -s 172.18.0.0/16 ! -o br-b31386c96268 -j MASQUERADE
-A POSTROUTING -d 127.0.0.11/32 -j DOCKER_POSTROUTING
$ docker exec p1 wget -T 3 -qO- http://172.19.0.2:5000/v2/; echo rc=$?
wget: download timed out
rc=1
$ sudo conntrack -L -p tcp --dport 5000 2>/dev/null | grep 'src=172.17'
tcp      6 108 TIME_WAIT src=172.17.0.3 dst=172.19.0.2 sport=56730 dport=5000 src=172.19.0.2 dst=172.19.0.3 sport=5000 dport=56730 [ASSURED] mark=0 use=1
tcp      6 116 SYN_SENT src=172.17.0.2 dst=172.19.0.2 sport=49206 dport=5000 [UNREPLIED] src=172.19.0.2 dst=172.17.0.2 sport=5000 dport=49206 mark=0 use=1
$ docker exec p2 wget -T 3 -qO- http://172.19.0.2:5000/v2/; echo
{}
```

- The `MASQUERADE` rule for `172.17.0.0/16` is gone; lab-net's (`172.18.0.0/16` leaving through anything but its bridge `br-b31386c96268`) is still there.
- p1 can't reach the registry. Its connection is the `SYN_SENT` line: p1's first packet went out with its own address `172.17.0.2`, the reply tuple expects the answer at `172.17.0.2`, and `[UNREPLIED]` says none came: the registry's side has no route back to `172.17.0.0/16` through the node. The `TIME_WAIT` line above it is an older connection, db-b's registry request from the `icc` test, which still shows the masqueraded reply address `172.19.0.3`.
- p2 on lab-net works.

Turn masquerading off only when the network outside knows a route to the bridge's subnet through the node.

### The docs' example, taken literally

The docs configure the default bridge with this example, with the explanation "The bridge's address is "192.168.1.1/24" (from `bip`). The bridge network's subnet is "192.168.1.0/24" (from `bip`). Container addresses will be allocated from "192.168.1.0/25" (from `fixed-cidr`)" (from the docs):

```console runnable
$ cat /etc/docker/daemon.json
{
  "hosts": [
    "unix:///var/run/docker.sock"
  ],
  "registry-mirrors": [
    "http://mirror:5000"
  ],
  "bip": "192.168.1.1/24",
  "fixed-cidr": "192.168.1.0/25",
  "mtu": 1500,
  "default-gateway": "192.168.1.254",
  "dns": [
    "10.20.1.2",
    "10.20.1.3"
  ]
}
```

A reload isn't enough:

```console runnable
$ sudo sandbox-dockerd reload; sleep 1; tail -n 1 /var/log/dockerd.log | cut -c1-110; ip -4 addr show docker0 | grep inet
time="2026-09-30T18:43:17.738195708Z" level=info msg="Reloaded configuration" config="{\"pidfile\":\"/var/run/
    inet 172.17.0.1/16 brd 172.17.255.255 scope global docker0
```

The daemon logs `Reloaded configuration`, and docker0 keeps `172.17.0.1/16`: none of these keys can be reloaded. A restart applies them:

```console runnable
$ sudo sandbox-dockerd restart; ip -4 addr show docker0 | grep inet; ip route | grep docker0
    inet 192.168.1.1/24 brd 192.168.1.255 scope global docker0
192.168.1.0/24 dev docker0 proto kernel scope link src 192.168.1.1 linkdown
$ docker network inspect bridge -f '{{json .IPAM}}' | jq .
{
  "Driver": "default",
  "Options": null,
  "Config": [
    {
      "Subnet": "192.168.1.0/24",
      "IPRange": "192.168.1.0/25",
      "Gateway": "192.168.1.1",
      "AuxiliaryAddresses": {
        "DefaultGatewayIPv4": "192.168.1.254"
      }
    }
  ]
}
```

- docker0 is `192.168.1.1/24`, from `bip`, and the subnet is `192.168.1.0/24`.
- `IPRange` `192.168.1.0/25` is `fixed-cidr`: containers get addresses from the lower half of the subnet.
- `AuxiliaryAddresses` holds `DefaultGatewayIPv4` `192.168.1.254`, from `default-gateway`: an address reserved in the subnet and handed to containers as their gateway.

```console runnable
$ docker run -d --name g1 alpine:3.22 sleep 1d > /dev/null; docker exec g1 ip -o -4 addr show eth0; docker exec g1 ip route
11: eth0    inet 192.168.1.2/24 brd 192.168.1.255 scope global eth0\       valid_lft forever preferred_lft forever
default via 192.168.1.254 dev eth0
192.168.1.0/24 dev eth0 scope link  src 192.168.1.2
$ docker exec g1 grep -E '^(nameserver|search|options)' /etc/resolv.conf
nameserver 10.20.1.2
nameserver 10.20.1.3
options ndots:0
$ docker exec g1 wget -T 3 -qO- http://172.19.0.2:5000/v2/; echo rc=$?
wget: download timed out
rc=1
```

The container got `192.168.1.2`, the DNS servers from `dns`, and a default route via `192.168.1.254`. And it can't reach anything outside its subnet:

```console runnable
$ docker exec g1 ping -c 1 -W 2 192.168.1.1 | tail -n 2
1 packets transmitted, 1 packets received, 0% packet loss
round-trip min/avg/max = 0.229/0.229/0.229 ms
$ docker exec g1 ip neigh
192.168.1.1 dev eth0 lladdr 12:29:e1:d3:1b:bc ref 1 used 0/0/0 probes 4 REACHABLE
192.168.1.254 dev eth0  used 0/0/0 probes 6 FAILED
$ docker inspect g1 -f '{{.NetworkSettings.Networks.bridge.Gateway}}'
192.168.1.254
```

docker0 answers at `.1`. `ip neigh` is the container's ARP table: `.1` is `REACHABLE` with docker0's MAC, `.254` is `FAILED` after 6 probes. Nothing on the bridge has that address. `default-gateway` doesn't create a router; it tells containers to use one that already exists on the bridge's subnet, which only makes sense when the bridge is connected to such a network, typically a bridge you manage yourself. Taken as-is, the docs' example cuts every container off. Without that key:

```console runnable
$ sudo sandbox-dockerd restart; docker run --rm alpine:3.22 sh -c 'ip route; wget -T 3 -qO- http://172.19.0.2:5000/v2/'; echo
default via 192.168.1.1 dev eth0
192.168.1.0/24 dev eth0 scope link  src 192.168.1.2
{}
```

The route is via `192.168.1.1`, docker0, and the registry answers. (The `dns` servers `10.20.1.2` and `10.20.1.3` are the docs' example addresses too; nothing here looked up a name, so they were never asked.)

```quiz
id: default-gateway
question: "daemon.json has `\"bip\": \"192.168.1.1/24\"` and `\"default-gateway\": \"192.168.1.254\"`, and nothing on the node has 192.168.1.254. What happens to a container on the default bridge?"
options:
  - text: "It gets a default route via 192.168.1.254 and can't reach anything outside 192.168.1.0/24"
    correct: true
  - text: "Docker creates a router at 192.168.1.254 for it"
    why: "Docker only reserves the address and tells containers to use it; ARP for it fails."
  - text: "The daemon refuses to start"
    why: "It starts and applies the setting; only traffic fails."
  - text: "It ignores default-gateway and routes via 192.168.1.1"
    why: "Its route and its endpoint's Gateway both say .254."
explain: "Leave default-gateway out unless a real router answers at that address on the bridge's subnet."
```

### An address that won't go away

Take `bip` and everything else back out of daemon.json and restart:

```console runnable
$ cat /etc/docker/daemon.json; sudo sandbox-dockerd restart; ip -4 addr show docker0 | grep inet; docker network inspect bridge -f '{{json .IPAM.Config}}'
{
  "hosts": [
    "unix:///var/run/docker.sock"
  ],
  "registry-mirrors": [
    "http://mirror:5000"
  ]
}
    inet 192.168.1.1/24 brd 192.168.1.255 scope global docker0
[{"Subnet":"192.168.1.0/24","Gateway":"192.168.1.1"}]
$ docker run --rm alpine:3.22 ip -o -4 addr show eth0
11: eth0    inet 192.168.1.2/24 brd 192.168.1.255 scope global eth0\       valid_lft forever preferred_lft forever
```

The default bridge stays on `192.168.1.0/24`. Even deleting the device doesn't help:

```console runnable
$ sudo sandbox-dockerd stop; sudo ip link delete docker0; sudo sandbox-dockerd start; ip -4 addr show docker0 | grep inet; docker network inspect bridge -f '{{json .IPAM.Config}}'
    inet 192.168.1.1/24 brd 192.168.1.255 scope global docker0
[{"Subnet":"192.168.1.0/24","Gateway":"192.168.1.1"}]
```

Without `bip`, the daemon takes the address from the bridge itself (from the source, the comment above `getDefaultBridgeIPAMConf`):

```go
// - existing bridge addresses
//   - for a user-managed bridge
//   - an address is selected from the bridge to perform the same role as
//     bip for a daemon-managed bridge.
//   - for docker0
//   - if there's an address on the bridge that's compatible with the other
//     options, it's used as the gateway address and - because it's always
//     worked this way, to determine the subnet if it's bigger than the
//     sub-pool configured through fixed-cidr[-v6]. For example, if the
//     bridge has address 10.11.12.13/16 and fixed-cidr=10.11.22.0/24, the
//     default bridge network's subnet is 10.11.0.0/16, sub-pool for
//     automatic address allocation 10.11.22.0/24, gateway 10.11.12.13.
```

and `selectBIP` reads whatever address docker0 has. docker0 kept `192.168.1.1/24` over the restart, because the stale network's delete doesn't remove the device. After `ip link delete docker0` the address came back anyway: the network the daemon stored last time, with that address, is loaded at start and builds the device again before the daemon clears it. Deleting that store together with the device does give a new address, as shown below, which is the evidence for it.

The dependable way back is to say what you want, restart, and then remove the key:

```console runnable
$ cat /etc/docker/daemon.json; ip -4 addr show docker0 | grep inet; sudo ls -l /var/lib/docker/network/files/
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
    inet 192.168.1.1/24 brd 192.168.1.255 scope global docker0
total 64
-rw-r--r-- 1 root root 65536 Sep 30 18:43 local-kv.db
$ jq '. + {"bip": "172.17.0.1/16"}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart; ip -4 addr show docker0 | grep inet
    inet 172.17.0.1/16 brd 172.17.255.255 scope global docker0
$ sudo sandbox-dockerd config-reset; ip -4 addr show docker0 | grep inet; docker network inspect bridge -f '{{json .IPAM.Config}}'
    inet 172.17.0.1/16 brd 172.17.255.255 scope global docker0
[{"Subnet":"172.17.0.0/16","Gateway":"172.17.0.1"}]
```

After `config-reset` (the sandbox's way of writing the default daemon.json back and restarting), `bip` is gone and `172.17.0.1/16` stays, for the same reason `192.168.1.1/24` did.

The stored network is in `/var/lib/docker/network/files/local-kv.db`, listed above. Deleting it is the other way out, and a worse one. With docker0 on `192.168.1.1/24` again and a network `lab-net` created:

```console runnable
$ cat /etc/docker/daemon.json; ip -4 addr show docker0 | grep inet; docker network create lab-net > /dev/null; docker network ls --format '{{.Name}}'
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
    inet 192.168.1.1/24 brd 192.168.1.255 scope global docker0
bridge
host
lab-net
none
$ sudo sandbox-dockerd stop; sudo rm /var/lib/docker/network/files/local-kv.db; sudo ip link delete docker0; sudo sandbox-dockerd start; ip -4 addr show docker0 | grep inet; docker network ls --format '{{.Name}}'
    inet 172.18.0.1/16 brd 172.18.255.255 scope global docker0
bridge
host
none
```

The file holds **every** network the daemon knows, so `lab-net` is gone. And docker0 came up as `172.18.0.1/16`, not 172.17:

```console runnable
$ ip -o -4 addr show type bridge | cut -c1-80; ip route | grep -v eth0
1: lo    inet 127.0.0.1/8 scope host lo\       valid_lft forever preferred_lft f
11: eth0    inet 172.19.0.3/16 brd 172.19.255.255 scope global eth0\       valid
146: br-5003e77b20b6    inet 172.17.0.1/16 brd 172.17.255.255 scope global br-50
151: docker0    inet 172.18.0.1/16 brd 172.18.255.255 scope global docker0\
172.17.0.0/16 dev br-5003e77b20b6 proto kernel scope link src 172.17.0.1 linkdown
172.18.0.0/16 dev docker0 proto kernel scope link src 172.18.0.1 linkdown
$ docker network ls --format '{{.Name}}'
bridge
host
none
```

`br-5003e77b20b6` is a user network's bridge (`br-` and the first 12 characters of a network ID) that no network owns any more. It must have been lab-net's: lab-net was the only user network, created while docker0 was on 192.168.1.1, so the first free pool, `172.17.0.0/16`, was open to it. Its record went with the file, and its device stayed. With 172.17 taken, the new docker0 moved on to the next pool. Delete the orphan, and point docker0 back with `bip`:

```console runnable
$ sudo ip link delete br-5003e77b20b6; ip -o link show type bridge | cut -d: -f2
 docker0
```

```bash runnable
jq '. + {"bip": "172.17.0.1/16"}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart
sudo sandbox-dockerd config-reset
```

```quiz
id: bip-sticks
question: "docker0 is 192.168.1.1/24 because of `bip`. You remove `bip` from daemon.json and restart. What is docker0's address?"
options:
  - text: "Still 192.168.1.1/24: without bip, the daemon uses the address the bridge already has"
    correct: true
  - text: "172.17.0.1/16, the default"
    why: "The default only applies when docker0 has no address. It keeps the old one over the restart."
  - text: "The daemon picks the first free pool from default-address-pools"
    why: "Only if docker0 has no address, or default-address-pools is set, which removes the device at start."
explain: "Set bip to the address you want, restart, then remove it."
```

### A bridge you manage

`"bridge": "br-lab"` tells the daemon to use a Linux bridge you created, with the address you gave it, instead of docker0:

```console runnable
$ sudo ip link add br-lab type bridge && sudo ip addr add 10.99.0.1/24 dev br-lab && sudo ip link set br-lab up && ip -4 addr show br-lab | grep inet
    inet 10.99.0.1/24 scope global br-lab
$ jq '. + {"bridge": "br-lab"}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart; docker network inspect bridge -f '{{json .IPAM.Config}} {{index .Options "com.docker.network.bridge.name"}}'
[{"Subnet":"10.99.0.0/24","Gateway":"10.99.0.1"}] br-lab
$ docker run --rm alpine:3.22 sh -c 'ip -o -4 addr show eth0; ip route'; ip link show docker0 | head -n 1; bridge link show | grep -c br-lab
11: eth0    inet 10.99.0.2/24 brd 10.99.0.255 scope global eth0\       valid_lft forever preferred_lft forever
default via 10.99.0.1 dev eth0
10.99.0.0/24 dev eth0 scope link  src 10.99.0.2
140: docker0: <NO-CARRIER,BROADCAST,MULTICAST,UP> mtu 1500 qdisc noqueue state DOWN mode DEFAULT group default
0
$ docker run -d --name g2 alpine:3.22 sleep 1d > /dev/null; bridge link show | grep br-lab
144: vethcce2b0b@eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br-lab state forwarding priority 32 cost 2
```

- The default bridge network took its subnet and gateway from br-lab's address: `10.99.0.0/24`, gateway `10.99.0.1`. The `name` option is `br-lab`.
- Containers get `10.99.0.x` and their veth joins br-lab. The count of 0 is from after the `--rm` container had gone; g2's veth is there while it runs.
- docker0 still exists, down and unused; the daemon doesn't delete it for you.

The daemon doesn't create, address or remove a bridge you manage (from the source):

```go
func getDefaultBridgeName(cfg config.BridgeConfig) (bridgeName string, userManagedBridge bool) {
	// cfg.Iface is --bridge, the option to supply a user-managed bridge.
	if cfg.Iface != "" {
		// The default network will use a user-managed bridge, the daemon will not
		// create it, and it is not possible to supply an address using --bip.
		return cfg.Iface, true
	}
	return bridge.DefaultBridgeName, false
}
```

So `bip` and `bridge` can't be combined, but `dockerd --validate` doesn't know that:

```console runnable
$ jq '. + {"bip": "10.99.0.1/24"}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && dockerd --validate; echo rc=$?
configuration OK
rc=0
$ sudo sandbox-dockerd restart; echo rc=$?; grep -c 'mutually exclusive' /var/log/dockerd.log
dockerd exited as it started, three times. See: sandbox-dockerd logs
rc=1
6
$ tail -n 1 /var/log/dockerd.log
failed to start daemon: You specified -b & --bip, mutually exclusive options. Please specify only one
$ grep 'mutually exclusive' /var/log/dockerd.log | tail -n 2
time="2026-09-30T18:43:41.364095678Z" level=info msg="Daemon shutdown complete" error="failed to start daemon: You specified -b & --bip, mutually exclusive options. Please specify only one"
failed to start daemon: You specified -b & --bip, mutually exclusive options. Please specify only one
```

The daemon refuses to start. Each attempt logs the message twice, once as the error and once inside `Daemon shutdown complete`, and the sandbox tried three times: 6 lines. The check is in `verifyDaemonSettings`, which runs at start, not in `--validate` (from the source):

```go
	// Check for mutually incompatible config options
	if conf.BridgeConfig.Iface != "" && conf.BridgeConfig.IP != "" {
		return errors.New("You specified -b & --bip, mutually exclusive options. Please specify only one")
	}
	if conf.BridgeConfig.Iface != "" && conf.BridgeConfig.IP6 != "" {
		return errors.New("You specified -b & --bip6, mutually exclusive options. Please specify only one")
	}
	if !conf.BridgeConfig.InterContainerCommunication {
		if !conf.BridgeConfig.EnableIPTables {
			return errors.New("You specified --iptables=false with --icc=false. ICC=false uses iptables to function. Please set --icc or --iptables to true")
		}
		if conf.BridgeConfig.EnableIPv6 && !conf.BridgeConfig.EnableIP6Tables {
			return errors.New("You specified --ip6tables=false with --icc=false. ICC=false uses ip6tables to function. Please set --icc or --ip6tables to true")
		}
	}
```

### No default bridge at all

`"bridge": "none"`:

```console runnable
$ jq '. + {"bridge": "none"}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart; docker network ls; ip link show docker0
NETWORK ID     NAME      DRIVER    SCOPE
e3a1328b11fc   host      host      local
2cbd14bdcf81   none      null      local
Device "docker0" does not exist.
$ docker run --rm alpine:3.22 ip -o -4 addr show
1: lo    inet 127.0.0.1/8 scope host lo\       valid_lft forever preferred_lft forever
$ docker run --rm --network bridge alpine:3.22 ip -o -4 addr show
1: lo    inet 127.0.0.1/8 scope host lo\       valid_lft forever preferred_lft forever
$ docker run -d --name nb alpine:3.22 sleep 1d > /dev/null; docker inspect nb -f '{{.HostConfig.NetworkMode}} {{json .NetworkSettings.Networks}}'
bridge {"bridge":{"IPAMConfig":null,"Links":null,"Aliases":null,"DriverOpts":null,"GwPriority":0,"NetworkID":"","EndpointID":"","Gateway":"","IPAddress":"","MacAddress":"","IPPrefixLen":0,"IPv6Gateway":"","GlobalIPv6Address":"","GlobalIPv6PrefixLen":0,"DNSNames":null}}
$ docker network create lab-net > /dev/null; docker network connect lab-net nb; docker exec nb ip -o -4 addr show; docker network rm lab-net 2>&1
1: lo    inet 127.0.0.1/8 scope host lo\       valid_lft forever preferred_lft forever
11: eth0    inet 172.18.0.2/16 brd 172.18.255.255 scope global eth0\       valid_lft forever preferred_lft forever
Error response from daemon: error while removing network: network lab-net has active endpoints (name:"nb" id:"ef24aac9a779")
exit status 1
```

- There is no `bridge` network and no docker0 (`removeDefaultBridgeInterface` in the start code above).
- Containers that would have joined it, with or without `--network bridge`, start with only `lo` and no error. Their network mode says `bridge`, with an empty endpoint. The daemon marks them as having no network (from the source):

```go
	if cfg.DisableBridge && containertypes.NetworkMode(idOrName).IsBridge() {
		ctr.Config.NetworkDisabled = true
		return nil
	}
```

- They can join a network of your own. (`docker network rm lab-net` then fails while nb is attached to it.)

On a node where every container gets an explicit network, `bridge: none` makes a forgotten `--network` obvious: the container has no network at all instead of landing quietly on a shared one.

### What --validate lets through

`dockerd --validate` loads the configuration and runs the checks that come with loading it, such as unknown keys, conflicts with flags and invalid log levels (*Daemon logs and debugging* covers it). The bridge's own checks run later, when the daemon starts and builds the network, so bridge settings that parse but can't work pass:

```console runnable
$ echo '{"bip": "192.168.1.1"}' > /home/learner/lab/db/a.json; dockerd --validate --config-file /home/learner/lab/db/a.json; echo rc=$?
configuration OK
rc=0
$ echo '{"icc": false, "iptables": false}' > /home/learner/lab/db/a.json; dockerd --validate --config-file /home/learner/lab/db/a.json; echo rc=$?
configuration OK
rc=0
$ echo '{"bip": "192.168.1.1/24", "fixed-cidr": "10.0.0.0/24"}' > /home/learner/lab/db/a.json; dockerd --validate --config-file /home/learner/lab/db/a.json; echo rc=$?
configuration OK
rc=0
```

All three say `configuration OK`. Each added to the real daemon.json:

```console runnable
$ jq '. + {"bip": "192.168.1.1"}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart; tail -n 1 /var/log/dockerd.log
dockerd exited as it started, three times. See: sandbox-dockerd logs
failed to start daemon: Error initializing network controller: parse bip failed: invalid CIDR address: 192.168.1.1
$ jq '. + {"icc": false, "iptables": false}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart; tail -n 1 /var/log/dockerd.log
dockerd exited as it started, three times. See: sandbox-dockerd logs
failed to start daemon: You specified --iptables=false with --icc=false. ICC=false uses iptables to function. Please set --icc or --iptables to true
```

- `bip` needs the prefix length: `192.168.1.1/24`, not `192.168.1.1`. The daemon doesn't start.
- `icc: false` is made of iptables rules, so it needs `iptables`. The daemon doesn't start.

The third starts, and fails later:

```console runnable
$ jq '. + {"bip": "192.168.1.1/24", "fixed-cidr": "10.0.0.0/24"}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart; docker network inspect bridge -f '{{json .IPAM.Config}}'
[{"Subnet":"192.168.1.0/24","IPRange":"10.0.0.0/24","Gateway":"192.168.1.1"}]
$ docker run --rm alpine:3.22 sh -c 'ip -o -4 addr show eth0; ip route'; echo rc=$?
docker: Error response from daemon: failed to set up container networking: add-any, range '10.0.0.0/24' is not in subnet '192.168.1.0/24'

Run 'docker run --help' for more information
rc=125
$ grep -E 'fixed-cidr|10\.0\.0\.0' /var/log/dockerd.log | tail -n 3 | cut -c1-220
time="2026-09-30T18:45:58.069056922Z" level=error msg="Handler for POST /containers/{name:.*}/start returned error" error-response="failed to set up container networking: add-any, range '10.0.0.0/24' is not in subnet '19
```

The network was created with a range, `10.0.0.0/24`, outside its subnet, `192.168.1.0/24`, and every container start on it fails: exit code 125, and an `error` line in the daemon's log for the start request. After a change to the bridge settings, start a container and look at its address before you walk away.

To finish, the node was put back:

```console runnable
$ jq '. + {"bip": "172.17.0.1/16"} | del(.["fixed-cidr"])' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart; ip -4 addr show docker0 | grep inet
    inet 172.17.0.1/16 brd 172.17.255.255 scope global docker0
$ sudo sandbox-dockerd config-reset; cat /etc/docker/daemon.json; ip -4 addr show docker0 | grep inet; docker network inspect bridge -f '{{json .IPAM.Config}}'
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
    inet 172.17.0.1/16 brd 172.17.255.255 scope global docker0
[{"Subnet":"172.17.0.0/16","Gateway":"172.17.0.1"}]
$ docker run --rm alpine:3.22 ip -o -4 addr show eth0
11: eth0    inet 172.17.0.2/16 brd 172.17.255.255 scope global eth0\       valid_lft forever preferred_lft forever
```

```quiz
id: validate-gap
question: "`dockerd --validate` says `configuration OK` for `{\"bip\": \"192.168.1.1\"}`. What happens at the next restart?"
options:
  - text: "The daemon fails to start: `parse bip failed: invalid CIDR address`"
    correct: true
  - text: "docker0 gets 192.168.1.1/24"
    why: "bip needs the prefix length; there's no default for it."
  - text: "The daemon starts and ignores bip"
    why: "The address is parsed when the default bridge is built, and the error stops the start."
explain: "--validate checks the file's syntax and types. The bridge settings are checked only when the daemon builds the network."
```

## Two more limits

- "Due to limitations set by the Linux kernel, bridge networks become unstable and inter-container communications may break when 1000 containers or more connect to a single network" (from the docs). That's any bridge network, and the default one collects every container started without `--network`.
- The status counts: with two containers running, three addresses plus two are in use:

```console runnable
$ docker network inspect bridge -f '{{json .Status}}'
{"IPAM":{"Subnets":{"172.17.0.0/16":{"IPsInUse":5,"DynamicIPsAvailable":65531}}}}
```

```command
id: ip-cmd
question: Print the IP address of the container `web` on the default bridge network, using a Go template.
accept:
  - docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' web
  - docker inspect --format '{{.NetworkSettings.Networks.bridge.IPAddress}}' web
  - docker container inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' web
  - docker inspect -f "{{.NetworkSettings.Networks.bridge.IPAddress}}" web
pattern: '^docker (container )?inspect (-f|--format)[ =](''|")\{\{ ?\.NetworkSettings\.Networks\.bridge\.IPAddress ?\}\}(''|") web$'
```

## Practice

```task
id: net-a
title: Reach an unpublished container
goal: |
  Run `nginx:alpine` in the background as `net-a` with **no** published ports. Save its IP address on the default bridge into `~/lab/m07/net-a-ip.txt`, and load its page from your shell with that address.
hints:
  - "`mkdir -p ~/lab/m07 && docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' net-a > ~/lab/m07/net-a-ip.txt`"
  - "`curl -s http://$(cat ~/lab/m07/net-a-ip.txt)/`"
checks:
  - name: The saved IP is net-a's, and it serves nginx
    run: ip=$(cat /home/learner/lab/m07/net-a-ip.txt); [ -n "$ip" ] && [ "$ip" = "$(docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' net-a)" ] && curl -s "http://$ip/" | grep -o 'Welcome to nginx!' | head -1
    expect: Welcome to nginx!
    within: 20
  - name: Nothing is published
    run: docker port net-a | wc -l
    expect: "0"
solution: |
  docker run -d --name net-a nginx:alpine
  mkdir -p /home/learner/lab/m07
  docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' net-a > /home/learner/lab/m07/net-a-ip.txt
  curl -s "http://$(cat /home/learner/lab/m07/net-a-ip.txt)/"
```

```task
id: by-ip-not-name
title: Addresses work, names don't
goal: |
  Start `alpine:3.22` in the background as `net-b`, running `sleep 1d`, on the default bridge. From inside `net-b`:

  - fetch net-a's page **by IP** with `wget -qO-` and save the output on the host as `~/lab/m07/by-ip.html`
  - ask Docker's DNS address for net-a with `nslookup net-a 127.0.0.11`, and save everything it prints, output and errors, as `~/lab/m07/by-name.txt`

  The button below starts `net-a` if it isn't running.
hints:
  - "`docker exec net-b wget -qO- http://$(cat ~/lab/m07/net-a-ip.txt) > ~/lab/m07/by-ip.html`"
  - "`docker exec net-b nslookup net-a 127.0.0.11 > ~/lab/m07/by-name.txt 2>&1`"
setup: |
  mkdir -p /home/learner/lab/m07
  docker inspect net-a >/dev/null 2>&1 || docker run -d --name net-a nginx:alpine >/dev/null
  docker start net-a >/dev/null
  docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' net-a > /home/learner/lab/m07/net-a-ip.txt
  rm -f /home/learner/lab/m07/by-ip.html /home/learner/lab/m07/by-name.txt
checks:
  - name: net-b is on the default bridge
    run: docker inspect net-b -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' | xargs
    expect: bridge
  - name: by-ip.html has the nginx page
    run: grep -o 'Welcome to nginx!' /home/learner/lab/m07/by-ip.html | head -1
    expect: Welcome to nginx!
  - name: by-name.txt shows nothing answers at 127.0.0.11
    run: grep -q -E 'Connection refused|no servers could be reached' /home/learner/lab/m07/by-name.txt && echo no dns
    expect: no dns
solution: |
  docker run -d --name net-b alpine:3.22 sleep 1d
  docker exec net-b wget -qO- "http://$(cat /home/learner/lab/m07/net-a-ip.txt)" > /home/learner/lab/m07/by-ip.html
  docker exec net-b nslookup net-a 127.0.0.11 > /home/learner/lab/m07/by-name.txt 2>&1
  cat /home/learner/lab/m07/by-name.txt
```

```task
id: link-alias
title: A name for an old app
goal: |
  An old application expects its web server at the name `db`. Without creating a network, start `alpine:3.22` in the background as `web`, running `sleep 1d`, so that inside it the name `db` means `net-a`. Then fetch `http://db/` from inside `web` and save the page on the host as `~/lab/m07/via-link.html`.

  The button below starts `net-a` if it isn't running.
hints:
  - "`--link NAME:ALIAS` on `docker run`; ignore the deprecation warning."
  - "`docker exec web wget -qO- http://db/ > ~/lab/m07/via-link.html`"
setup: |
  mkdir -p /home/learner/lab/m07
  docker inspect net-a >/dev/null 2>&1 || docker run -d --name net-a nginx:alpine >/dev/null
  docker start net-a >/dev/null
  rm -f /home/learner/lab/m07/via-link.html
checks:
  - name: web links to net-a under the alias db
    run: docker inspect -f '{{.HostConfig.Links}}' web
    expect: "[/net-a:/web/db]"
  - name: In web's /etc/hosts, db is net-a's current address
    run: '[ "$(docker exec web grep -w db /etc/hosts | cut -f1)" = "$(docker inspect -f ''{{.NetworkSettings.Networks.bridge.IPAddress}}'' net-a)" ] && echo same'
    expect: same
  - name: via-link.html has the nginx page
    run: grep -o 'Welcome to nginx!' /home/learner/lab/m07/via-link.html | head -1
    expect: Welcome to nginx!
solution: |
  docker run -d --name web --link net-a:db alpine:3.22 sleep 1d
  docker exec web wget -qO- http://db/ > /home/learner/lab/m07/via-link.html
```

```task
id: move-off-bridge
title: Off the default bridge, without a restart
goal: |
  `legacy` runs nginx on the default bridge. Move it onto a new network called `app-net`, where other containers reach it by the name `legacy`, and take it off the default bridge. It must keep running the whole time: don't stop, restart or recreate it.
hints:
  - "`docker network create app-net`, then `docker network connect` and `docker network disconnect`."
  - "Connect first, then disconnect `bridge`."
setup: |
  mkdir -p /home/learner/lab/m07
  docker rm -f -v legacy >/dev/null 2>&1
  docker network rm app-net >/dev/null 2>&1
  docker run -d --name legacy nginx:alpine >/dev/null
  docker inspect -f '{{.State.StartedAt}}' legacy > /home/learner/lab/m07/.legacy-started
checks:
  - name: legacy is on app-net only
    run: docker inspect legacy -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' | xargs
    expect: app-net
  - name: legacy has been running since the setup
    run: '[ "$(docker inspect -f ''{{.State.Running}} {{.State.StartedAt}}'' legacy)" = "true $(cat /home/learner/lab/m07/.legacy-started)" ] && echo same run'
    expect: same run
  - name: A container on app-net reaches it by name
    run: docker run --rm --network app-net alpine:3.22 wget -qO- http://legacy/ | grep -o 'Welcome to nginx!' | head -1
    expect: Welcome to nginx!
    within: 20
solution: |
  docker network create app-net
  docker network connect app-net legacy
  docker network disconnect bridge legacy
```

```task
id: allocation-range
title: A smaller range and a smaller MTU
goal: |
  Configure the default bridge so that new containers on it get their addresses from `172.17.5.0/24` only, while docker0 keeps `172.17.0.1/16` and the subnet stays `172.17.0.0/16`. Also set its MTU to 1400. Use `/etc/docker/daemon.json`, and apply it with `sudo sandbox-dockerd restart`.
hints:
  - "`fixed-cidr` is the range containers get addresses from; `bip` isn't needed, since docker0 already has the address you want."
  - "`jq '. + {\"fixed-cidr\": \"172.17.5.0/24\", \"mtu\": 1400}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json`"
setup: |
  sudo sandbox-dockerd config-reset >/dev/null 2>&1
  sudo sandbox-dockerd start >/dev/null
  if ! ip -4 addr show docker0 2>/dev/null | grep -q 'inet 172.17.0.1/16'; then jq '. + {"bip": "172.17.0.1/16"}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart >/dev/null; sudo sandbox-dockerd config-reset >/dev/null 2>&1; fi
  docker pull -q alpine:3.22 >/dev/null
checks:
  - name: The network has the range, the subnet and the gateway
    run: docker network inspect bridge -f '{{range .IPAM.Config}}{{.Subnet}} {{.IPRange}} {{.Gateway}}{{end}}'
    expect: 172.17.0.0/16 172.17.5.0/24 172.17.0.1
  - name: A new container gets an address in 172.17.5.0/24
    run: docker run --rm alpine:3.22 ip -o -4 addr show eth0 | awk '{print $4}'
    match: '172\.17\.5\.[0-9]+/16'
  - name: Its interface has MTU 1400
    run: docker run --rm alpine:3.22 cat /sys/class/net/eth0/mtu
    expect: "1400"
  - name: docker0 keeps its address
    run: ip -4 addr show docker0 | grep -o 'inet [0-9./]*'
    expect: inet 172.17.0.1/16
solution: |
  jq '. + {"fixed-cidr": "172.17.5.0/24", "mtu": 1400}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json
  sudo sandbox-dockerd restart
  docker run --rm alpine:3.22 ip -o -4 addr show eth0
```

```mistakes Common mistakes
- **Hard-coding container addresses.** A stopped container has none, and the next start gets the lowest free one.
- **Expecting names on the default bridge.** Nothing answers at 127.0.0.11 there; create a network.
- **Leaving everything on the default bridge**, where unrelated containers reach every port of each other.
- **Recreating a container to move it off the default bridge.** `docker network connect` and `disconnect` work while it runs.
- **Adding `--link` to new work.** It's deprecated on the default bridge, goes one way, and breaks `docker restart` and `docker exec` of the recipient whenever the target is stopped.
- **Trusting link environment variables.** They're off by default in Docker 29, copy every variable of the target, secrets included, and PID 1 keeps stale addresses.
- **Copying the docs' daemon.json example with `default-gateway`.** Unless a real router answers there, containers lose everything outside their subnet.
- **Removing `bip` and expecting 172.17 back.** docker0 keeps its address; set `bip` to what you want, restart, then remove it.
- **Deleting local-kv.db to reset the bridge.** It forgets every network, and their bridges stay behind as orphans.
- **Trusting `dockerd --validate` for bridge settings.** A bip without a prefix, icc without iptables and a fixed-cidr outside the subnet all pass it.
- **Using `.NetworkSettings.IPAddress`** from old tutorials. Read the address from `.NetworkSettings.Networks.<name>`.
```
