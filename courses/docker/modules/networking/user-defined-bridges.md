---
id: user-defined-bridges
title: User-defined bridge networks
summary: "One `docker network create` fixes both problems of the default bridge: containers on your own network find each other by name, and containers outside it can't reach in. Create networks and read every field Docker records, see where their subnets come from and plan your own with ranges, gateways and fixed addresses, use every bridge driver option (and the ones Docker accepts without a word), then list, filter, remove and prune networks, including a filter that returns random results and a container that loses its network."
minutes: 45
objectives:
  - Create, list and inspect user-defined bridge networks, and read every field of `docker network inspect` and of a container's network settings
  - Predict which subnet Docker picks, and plan a network with `--subnet`, `--ip-range`, `--gateway`, `--aux-address` and fixed `--ip` addresses
  - Reach containers by name and alias, and show that other networks reach neither the names nor the addresses
  - Use every bridge driver option given with `-o`, and know which mistakes Docker accepts silently
  - Filter, format, remove and prune networks, bring back a container whose network was removed, and write scripts that can run twice
sources:
  - title: Bridge network driver
    url: https://docs.docker.com/engine/network/drivers/bridge/
  - title: docker network create
    url: https://docs.docker.com/reference/cli/docker/network/create/
  - title: docker network ls
    url: https://docs.docker.com/reference/cli/docker/network/ls/
  - title: docker network inspect
    url: https://docs.docker.com/reference/cli/docker/network/inspect/
  - title: docker network connect
    url: https://docs.docker.com/reference/cli/docker/network/connect/
  - title: docker network disconnect
    url: https://docs.docker.com/reference/cli/docker/network/disconnect/
  - title: docker network rm
    url: https://docs.docker.com/reference/cli/docker/network/rm/
  - title: docker network prune
    url: https://docs.docker.com/reference/cli/docker/network/prune/
  - title: "Running containers: container networking"
    url: https://docs.docker.com/engine/containers/run/#container-networking
resources:
  - title: "Networking overview: DNS services"
    url: https://docs.docker.com/engine/network/#dns-services
    kind: docs
    note: "How the embedded DNS server answers names and forwards everything else."
  - title: "Networking in Compose"
    url: https://docs.docker.com/compose/how-tos/networking/
    kind: docs
    note: "Compose creates a user-defined network for every project automatically. [[compose]] relies on it."
  - title: "Moby docker-v29.8.1: daemon/libnetwork/ipamutils/utils.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/libnetwork/ipamutils/utils.go
    kind: reference
    note: "The default address pools that every new network's subnet comes from."
  - title: "Moby docker-v29.8.1: daemon/libnetwork/netutils/utils_linux.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/libnetwork/netutils/utils_linux.go
    kind: reference
    note: "InferReservedNetworks: why Docker skips subnets that a nameserver or an on-link route uses."
  - title: "Moby docker-v29.8.1: daemon/libnetwork/drivers/bridge/bridge_linux.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/libnetwork/drivers/bridge/bridge_linux.go
    kind: reference
    note: "fromLabels and parseNetworkOptions: how every `-o` option is read, and why unknown keys are ignored."
  - title: "Moby docker-v29.8.1: daemon/network/filter.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/network/filter.go
    kind: reference
    note: "The filters of `docker network ls` and `prune`, including matchesType."
  - title: "moby/moby#44973"
    url: https://github.com/moby/moby/issues/44973#issuecomment-1543747718
    kind: reference
    note: "The docs' reference for bridge networks becoming unstable at 1000 containers."
---

Every example below ran in the sandbox's node1, Docker 29.8.1 with kernel 6.12. The node is itself a container: its `eth0` is `172.19.0.3` on a network where the lab's registry mirror answers at `172.19.0.2` port 5000, and nothing below needs the internet. Addresses and IDs in your sandbox will differ.

*The default bridge network* showed what every container gets when you name no network: a shared bridge, addresses only, no names. A network you create yourself fixes both problems at once. Containers on it find each other by name, and containers that are not on it cannot reach in. This lesson creates such networks, takes their configuration apart field by field, and covers every option and error you will meet managing them.

## Creating a network

```console runnable
$ docker network create appnet
f39c066eaa1a15b68a78e9689814fd2230a045ad1f2c8481ae624d23f52f7485
```

`docker network create` prints the new network's ID, 64 hexadecimal characters. Anywhere a command takes a network, the name, the full ID or any unique start of the ID works. `bridge` is the default driver, so this is short for `docker network create --driver bridge appnet` (`-d` for short).

```console runnable
$ docker network ls
NETWORK ID     NAME      DRIVER    SCOPE
f39c066eaa1a   appnet    bridge    local
f958c927cd38   bridge    bridge    local
454199e9bb37   host      host      local
4613a2b6d623   none      null      local
```

`docker network ls` (or `docker network list`) shows one line per network:

| Column | Here | Meaning |
|---|---|---|
| `NETWORK ID` | `f39c066eaa1a` | The first 12 characters of the ID |
| `NAME` | `appnet` | The name you gave, unique on this daemon |
| `DRIVER` | `bridge` | The driver that builds it. `bridge`, `host` and `null` (the `none` network) are the three that come with every daemon |
| `SCOPE` | `local` | Exists on this daemon only. Swarm's overlay networks show `swarm` |

The full record:

```console runnable
$ docker network inspect appnet
[
    {
        "Name": "appnet",
        "Id": "f39c066eaa1a15b68a78e9689814fd2230a045ad1f2c8481ae624d23f52f7485",
        "Created": "2026-10-01T10:20:35.124765554Z",
        "Scope": "local",
        "Driver": "bridge",
        "EnableIPv4": true,
        "EnableIPv6": false,
        "IPAM": {
            "Driver": "default",
            "Options": {},
            "Config": [
                {
                    "Subnet": "172.18.0.0/16",
                    "Gateway": "172.18.0.1"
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
        "Options": {},
        "Labels": {},
        "Containers": {},
        "Status": {
            "IPAM": {
                "Subnets": {
                    "172.18.0.0/16": {
                        "IPsInUse": 3,
                        "DynamicIPsAvailable": 65533
                    }
                }
            }
        }
    }
]
```

`docker network inspect` prints a JSON array, one object per network named on the command line. Field by field:

| Field | Value | Meaning |
|---|---|---|
| `Name`, `Id` | | The name and the full ID |
| `Created` | `2026-10-01T10:20:35...Z` | When it was created, in UTC |
| `Scope`, `Driver` | `local`, `bridge` | As in `ls` |
| `EnableIPv4` | `true` | Containers get IPv4 addresses. `--ipv4=false` turns it off for an IPv6-only network (see *IPv6 networks* in [[advanced-networking]]) |
| `EnableIPv6` | `false` | No IPv6 unless you ask with `--ipv6` |
| `IPAM.Driver` | `default` | IP address management: the component that hands out subnets and addresses. `default` is the built-in one; `--ipam-driver` names a plugin |
| `IPAM.Options` | `{}` | Options for the IPAM driver, from `--ipam-opt` |
| `IPAM.Config` | `172.18.0.0/16`, `172.18.0.1` | The subnet and the gateway. The gateway is the address the bridge itself gets on the node and the containers' default route |
| `Internal` | `false` | `--internal` cuts the network off from everything outside it (next lesson) |
| `Attachable`, `Ingress` | `false` | Swarm settings: whether standalone containers may join a swarm network, and whether this is the routing-mesh network |
| `ConfigFrom`, `ConfigOnly` | `""`, `false` | Config-only networks hold settings for another network to copy (see *macvlan networks* in [[advanced-networking]]) |
| `Options` | `{}` | Driver options from `-o`, all of them covered below. Empty means every default |
| `Labels` | `{}` | Your own key=value metadata, from `--label` |
| `Containers` | `{}` | The **running** containers attached, empty for now |
| `Status.IPAM.Subnets` | `IPsInUse: 3`, `DynamicIPsAvailable: 65533` | Addresses taken and still free to hand out. A `/16` has 65536 addresses; the three in use are the network address `172.18.0.0`, the broadcast address `172.18.255.255` and the gateway `172.18.0.1` |

What Docker built on the node:

```console runnable
$ ip -br addr show type bridge; ip route | grep br-
docker0          DOWN           172.17.0.1/16 fe80::ac05:19ff:feaf:9e50/64
br-f39c066eaa1a  DOWN           172.18.0.1/16
172.18.0.0/16 dev br-f39c066eaa1a proto kernel scope link src 172.18.0.1 linkdown
```

A new Linux bridge, `br-f39c066eaa1a`: `br-` and the first 12 characters of the network ID. It holds the gateway address `172.18.0.1/16`, and the kernel added a route sending the whole subnet to it. The bridge is `DOWN` and the route says `linkdown` because nothing is plugged in yet: a bridge with no ports has no carrier. Both change as soon as the first container joins. `docker0`, the default bridge, is next to it with `172.17.0.1/16`.

## Where the subnet comes from

A second network gets the next free subnet, but not the one you might expect:

```console runnable
$ docker network create other >/dev/null; docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}} {{.Gateway}}{{end}}' other; ip -4 -br addr show eth0
172.20.0.0/16 172.20.0.1
eth0@if179       UP             172.19.0.3/16
```

`other` got `172.20.0.0/16`, skipping `172.19.0.0/16`. The node's own `eth0` sits in `172.19.0.0/16`, and a Docker network there would hide part of the node's LAN behind a bridge.

Docker picks from a list of **default address pools**, built into the daemon (from the source, `daemon/libnetwork/ipamutils/utils.go`):

```go
var (
	localScopeDefaultNetworks = []*NetworkToSplit{
		{netip.MustParsePrefix("172.17.0.0/16"), 16},
		{netip.MustParsePrefix("172.18.0.0/16"), 16},
		{netip.MustParsePrefix("172.19.0.0/16"), 16},
		{netip.MustParsePrefix("172.20.0.0/14"), 16},
		{netip.MustParsePrefix("172.24.0.0/14"), 16},
		{netip.MustParsePrefix("172.28.0.0/14"), 16},
		{netip.MustParsePrefix("192.168.0.0/16"), 20},
	}
	globalScopeDefaultNetworks = []*NetworkToSplit{
		{netip.MustParsePrefix("10.0.0.0/8"), 24},
	}
)
```

Each entry is a block to cut up and the size of the pieces: `172.17.0.0/16` to `172.19.0.0/16` give one `/16` each, the three `/14` blocks give four `/16` each (`172.20` to `172.31`), and `192.168.0.0/16` is cut into sixteen `/20` pieces. That makes 31 subnets for local networks such as bridges. `globalScopeDefaultNetworks`, `10.0.0.0/8` in `/24` pieces, is for Swarm's overlay networks. You can replace the local list with the `default-address-pools` daemon setting (see *The data root and address pools* in [[engine-administration]]).

Before taking a subnet, the daemon removes those that look in use (from the source, `daemon/libnetwork/netutils/utils_linux.go`):

```go
// InferReservedNetworks returns a list of network prefixes that seem to be
// used by the system and that would likely break it if they were assigned to
// some Docker networks. It uses two heuristics to build that list:
//
// 1. Nameservers configured in /etc/resolv.conf ;
// 2. On-link routes ;
//
```

An on-link route is one that says "this subnet is directly on that interface", like the node's `172.19.0.0/16 dev eth0`. That is why `172.19.0.0/16` was skipped. Routes through a gateway don't count, so a subnet you reach through a VPN can still be taken; the fix then is to remove it from `default-address-pools`.

Creating networks until the pools run out shows the whole order:

```console runnable
$ for i in $(seq 1 31); do docker network create net$i >/dev/null || break; done; docker network ls --filter type=custom -q | xargs docker network inspect -f '{{.Name}} {{range .IPAM.Config}}{{.Subnet}}{{end}}' | sort -V | awk '{printf "%-6s %-16s ", $1, $2} NR%5==0 {print ""} END {print ""}'
Error response from daemon: all predefined address pools have been fully subnetted
net1   172.18.0.0/16    net2   172.20.0.0/16    net3   172.21.0.0/16    net4   172.22.0.0/16    net5   172.23.0.0/16
net6   172.24.0.0/16    net7   172.25.0.0/16    net8   172.26.0.0/16    net9   172.27.0.0/16    net10  172.28.0.0/16
net11  172.29.0.0/16    net12  172.30.0.0/16    net13  172.31.0.0/16    net14  192.168.0.0/20   net15  192.168.16.0/20
net16  192.168.32.0/20  net17  192.168.48.0/20  net18  192.168.64.0/20  net19  192.168.80.0/20  net20  192.168.96.0/20
net21  192.168.112.0/20 net22  192.168.128.0/20 net23  192.168.144.0/20 net24  192.168.160.0/20 net25  192.168.176.0/20
net26  192.168.192.0/20 net27  192.168.208.0/20 net28  192.168.224.0/20 net29  192.168.240.0/20
```

`net1` took `172.18.0.0/16` (`172.17` is `docker0`'s), `net2` jumped over `172.19`, and after `172.31.0.0/16` the daemon moved to `/20` pieces of `192.168.0.0/16`. Twenty-nine networks, then the error, from the thirtieth on:

```console runnable
$ docker network create net32; echo exit $?
Error response from daemon: all predefined address pools have been fully subnetted
exit 1
```

The list is used up, but you can still give a subnet yourself:

```console runnable
$ docker network create --subnet 10.99.0.0/24 manual >/dev/null && echo created
created
```

### Choosing only the size

`--subnet 0.0.0.0/24` means "any free subnet, but a `/24`":

```console runnable
$ docker network create --subnet 0.0.0.0/24 small >/dev/null; docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}} {{.Gateway}}{{end}}' small
172.21.0.0/24 172.21.0.1
```

The daemon took `172.21.0.0/24` from the next free `/16` pool entry. An address of all zeros asks for the size only (from the source, `daemon/libnetwork/ipams/defaultipam/allocator.go`):

```go
		if prefix.Addr().IsUnspecified() {
			// If the prefix is unspecified, we're only interested in the prefix size.
			// We'll attempt to use the specified size to allocate a subnet from the
			// predefined pools.
			req.Pool = ""

			if prefix.Bits() > 0 {
				prefixLength = prefix.Bits()
			}
		} else {
			k.Subnet = prefix
```

### A subnet you name is not checked against the node

The routes check above only applies when Docker picks. A subnet you give is accepted even when it is part of the node's LAN:

```console runnable
$ docker network create --subnet 172.19.5.0/24 inlan >/dev/null; echo exit $?; ip route | grep 172.19; docker network rm inlan >/dev/null
exit 0
default via 172.19.0.1 dev eth0
172.19.0.0/16 dev eth0 proto kernel scope link src 172.19.0.3
172.19.5.0/24 dev br-85d4de9b826e proto kernel scope link src 172.19.5.1 linkdown
```

The network was created, and the node now has `172.19.5.0/24 dev br-85d4de9b826e`. A more specific route wins, so from now on the node sends anything for `172.19.5.x` into that bridge instead of onto its LAN. A real machine at `172.19.5.20` would be unreachable from the node. The source says so on purpose (from the source, `utils_linux.go`):

```go
// If these heuristics don't detect an overlap, users should change their daemon
// config to remove that overlapping prefix from `default-address-pools`. If a
// prefix is found to overlap but users care enough about it being associated
// to a Docker network they can still rely on static allocation.
```

So pick subnets that are free on every network the host can reach, and write them down.

```quiz
id: subnet-skip
question: "A host's LAN is `172.18.0.0/16`, with the on-link route `172.18.0.0/16 dev eth0`, and `docker0` has `172.17.0.0/16`. Which subnet does the first `docker network create` get?"
options:
  - "`172.18.0.0/16`"
  - text: "`172.19.0.0/16`"
    correct: true
  - "`192.168.0.0/20`"
  - It fails until you pass `--subnet`
explain: "Docker skips pool entries that overlap an on-link route or a nameserver in `/etc/resolv.conf`, so `172.18.0.0/16` is passed over and the next entry is taken. A subnet you give with `--subnet` is not checked that way."
```

## Subnet, range, gateway and spare addresses

Four flags shape a network's addresses:

| Flag | Meaning |
|---|---|
| `--subnet` | The whole network, in CIDR form |
| `--ip-range` | A part of the subnet that Docker hands out addresses from. Addresses outside it stay free for you to give with `--ip` |
| `--gateway` | The bridge's address and the containers' default route. Without it, the first address after the network address |
| `--aux-address name=address` | An address Docker must never give out, for a router or another machine that lives on the same bridge. The name is only a label |

```console runnable
$ docker network create --subnet 10.30.0.0/24 --ip-range 10.30.0.128/25 --gateway 10.30.0.254 --aux-address router=10.30.0.129 lab1 >/dev/null; docker network inspect -f '{{json .IPAM}}' lab1 | jq .
{
  "Driver": "default",
  "Options": {},
  "Config": [
    {
      "Subnet": "10.30.0.0/24",
      "IPRange": "10.30.0.128/25",
      "Gateway": "10.30.0.254",
      "AuxiliaryAddresses": {
        "router": "10.30.0.129"
      }
    }
  ]
}
```

`docker network inspect -f '{{json .IPAM}}'` prints only the IPAM part, and `jq .` indents it. Each flag became a field: `Subnet`, `IPRange`, `Gateway` and `AuxiliaryAddresses`. Two containers:

```console runnable
$ docker run -d --name d1 --network lab1 alpine sleep 1d >/dev/null; docker run -d --name d2 --network lab1 alpine sleep 1d >/dev/null; docker network inspect -f '{{range .Containers}}{{.Name}}={{.IPv4Address}} {{end}}' lab1; docker exec d1 ip route
d1=10.30.0.128/24 d2=10.30.0.130/24
default via 10.30.0.254 dev eth0
10.30.0.0/24 dev eth0 scope link  src 10.30.0.128
```

d1 got `10.30.0.128`, the first address of the range. d2 got `10.30.0.130`, not `.129`, because `.129` is the auxiliary address. The prefix is still `/24`: the range limits what Docker hands out, not the size of the network. And d1's default route goes to `10.30.0.254`, the gateway we chose. The addresses in use:

```console runnable
$ docker network inspect -f '{{json .Status}}' lab1 | jq .
{
  "IPAM": {
    "Subnets": {
      "10.30.0.0/24": {
        "IPsInUse": 6,
        "DynamicIPsAvailable": 123
      }
    }
  }
}
```

`IPsInUse` counts across the whole subnet: the network address `10.30.0.0`, the broadcast address `10.30.0.255`, the gateway, the auxiliary address and the two containers make 6. `DynamicIPsAvailable` counts only the range: `10.30.0.128/25` has 128 addresses; the containers, the auxiliary address, the gateway and the broadcast address are all inside it, which leaves 123.

The docs' own example of these flags, run as given:

```console runnable
$ docker network create --driver=bridge --subnet=172.28.0.0/16 --ip-range=172.28.5.0/24 --gateway=172.28.5.254 br0; docker run --rm --network br0 alpine ip -4 -o addr show eth0; ip -4 -o addr show dev br-$(docker network inspect -f '{{slice .Id 0 12}}' br0)
72266db028f56fec12f371d408e6b2ab21c2c883ce7d3a74317bb608e51ef488
11: eth0    inet 172.28.5.0/16 brd 172.28.255.255 scope global eth0\       valid_lft forever preferred_lft forever
311: br-72266db028f5    inet 172.28.5.254/16 brd 172.28.255.255 scope global br-72266db028f5\       valid_lft forever preferred_lft forever
```

The first container got `172.28.5.0`. In a `/24` that would be a network address, but the network is a `/16`, and inside `172.28.0.0/16` the address `172.28.5.0` is an ordinary host address. Docker hands out the range from its first address, so the first container gets the `.0`. It works; it just surprises people reading logs.

A small subnet fills up fast:

```console runnable
$ docker network create --subnet 10.50.0.0/30 tiny >/dev/null; docker network inspect -f '{{json .Status}}' tiny; docker run -d --name t1 --network tiny alpine sleep 1d; docker run -d --name t2 --network tiny alpine sleep 1d; echo exit $?
{"IPAM":{"Subnets":{"10.50.0.0/30":{"IPsInUse":3,"DynamicIPsAvailable":1}}}}
06fa2dd0a08bcb4d8a30fdf429dbd73ae8ff2ab1fe2ee3871ff777fe7faa126d
35c8bec26b1b8d17761538f85da545d9a87038be24155c80ec1b0d5e117b456b
docker: Error response from daemon: failed to set up container networking: no available IPv4 addresses on this network's address pools: tiny (0343309e8b91901e3190b7f80e3ced46bfd91af439579a8e58d90569ae5dcd33)

Run 'docker run --help' for more information
exit 125
```

A `/30` has four addresses. The network address, the broadcast address and the gateway take three, so `DynamicIPsAvailable` is 1. t1 took it; t2 failed with `no available IPv4 addresses on this network's address pools`, and the message names the network and its ID.

```quiz
id: range-first
question: "A network has `--subnet 10.30.0.0/24 --ip-range 10.30.0.128/25 --gateway 10.30.0.254 --aux-address router=10.30.0.128`. Which address does the first container started without `--ip` get?"
options:
  - "`10.30.0.1`"
  - "`10.30.0.2`"
  - "`10.30.0.128`"
  - text: "`10.30.0.129`"
    correct: true
explain: "Dynamic addresses come from the range, starting at its first address. `10.30.0.128` is reserved by `--aux-address`, so the next one is taken."
```

### Errors

```console runnable
$ docker network create appnet; echo exit $?
Error response from daemon: network with name appnet already exists
exit 1
```

```console runnable
$ docker network create --subnet 172.18.5.0/24 overlap; echo exit $?
Error response from daemon: invalid pool request: Pool overlaps with other one on this address space
exit 1
```

```console runnable
$ docker network create --subnet 10.31.0.0/24 --gateway 10.32.0.1 badgw; echo exit $?
no matching subnet for gateway 10.32.0.1
exit 1
```

```console runnable
$ docker network create --subnet 10.33.0.0/24 --subnet 10.34.0.0/24 twosub; echo exit $?
Error response from daemon: bridge driver doesn't support multiple subnets
exit 1
```

```console runnable
$ docker network create --subnet 10.35.0.0/24 --ip-range 10.36.0.0/24 badrange; echo exit $?
no matching subnet for range 10.36.0.0/24
exit 1
```

| Command | Error | Why |
|---|---|---|
| A second `appnet` | `network with name appnet already exists` | Names are unique on a daemon |
| `--subnet 172.18.5.0/24` | `Pool overlaps with other one on this address space` | appnet already has `172.18.0.0/16`. Docker never gives two networks overlapping subnets |
| `--gateway 10.32.0.1` outside `10.31.0.0/24` | `no matching subnet for gateway 10.32.0.1` | No `Error response from daemon` in front: the CLI checks this itself before sending the request |
| Two `--subnet` flags | `bridge driver doesn't support multiple subnets` | A bridge network has one IPv4 subnet (and, with `--ipv6`, one IPv6 subnet). Overlay networks may have several |
| `--ip-range` outside the subnet | `no matching subnet for range 10.36.0.0/24` | Also checked by the CLI |

All of them exit with status 1.

## Containers on the network

`--network` (or `--net`) on `docker run` or `docker create` attaches the new container. A fresh appnet, an nginx server called catalog and an Alpine shell called client:

```console runnable
$ docker run -d --name catalog --network appnet nginx:alpine; docker run -d --name client --network appnet alpine sleep 1d
15549eb7f54e33a3046b2a186ad999d24fa00213655d610cd91597388b0f1aef
48aabc23681539c292031e5e8a97099671aaf4d9571efab25234400a07aa3a34
```

```console runnable
$ docker network inspect -f '{{json .Containers}}' appnet | jq .
{
  "15549eb7f54e33a3046b2a186ad999d24fa00213655d610cd91597388b0f1aef": {
    "Name": "catalog",
    "EndpointID": "2b3a8ab81d26a61af1ba293e0cc4843a9afd0b22b67410bd8bd7d8fe49bd94a3",
    "MacAddress": "6a:22:48:05:83:ac",
    "IPv4Address": "172.18.0.2/16",
    "IPv6Address": ""
  },
  "48aabc23681539c292031e5e8a97099671aaf4d9571efab25234400a07aa3a34": {
    "Name": "client",
    "EndpointID": "3ed336cf1ba599a9e9b2fe6c768f5b93e877c5344d41af649c91a61266460e40",
    "MacAddress": "56:3e:ff:d5:c0:f2",
    "IPv4Address": "172.18.0.3/16",
    "IPv6Address": ""
  }
}
```

`Containers` lists the attached running containers by full ID. For each one:

| Field | Meaning |
|---|---|
| `Name` | The container's name |
| `EndpointID` | The container's connection to this network. A container on two networks has two endpoints |
| `MacAddress` | The MAC address of the container's interface on this network, random for every new connection |
| `IPv4Address` | The address with the network's prefix length: catalog got `172.18.0.2`, the first free address after the gateway, and client `.3` |
| `IPv6Address` | Empty: no IPv6 on this network |

On the node, each container added a port to the bridge:

```console runnable
$ ip -br link show master br-$(docker network inspect -f '{{slice .Id 0 12}}' appnet); ip route | grep br-
veth6453738@if11 UP             de:11:10:f3:6c:f2 <BROADCAST,MULTICAST,UP,LOWER_UP>
veth1781b2f@if11 UP             b6:ea:34:d1:b4:30 <BROADCAST,MULTICAST,UP,LOWER_UP>
172.18.0.0/16 dev br-a329c2338f3b proto kernel scope link src 172.18.0.1
```

`ip -br link show master br-...` lists the interfaces plugged into that bridge: two `veth` interfaces, the node's ends of the two containers' cables (*The default bridge network* traces one end to the other). Both are `UP` with `LOWER_UP`, so the bridge has a carrier now, and the route lost its `linkdown`.

The container's own view of the network, from `docker inspect`:

```console runnable
$ docker inspect -f '{{json .NetworkSettings.Networks}}' catalog | jq .
{
  "appnet": {
    "IPAMConfig": null,
    "Links": null,
    "Aliases": null,
    "DriverOpts": null,
    "GwPriority": 0,
    "NetworkID": "a329c2338f3b0b4539d9ad6214f4acf4279a40d5d71b40d758ebf0c736f7d45e",
    "EndpointID": "2b3a8ab81d26a61af1ba293e0cc4843a9afd0b22b67410bd8bd7d8fe49bd94a3",
    "Gateway": "172.18.0.1",
    "IPAddress": "172.18.0.2",
    "MacAddress": "6a:22:48:05:83:ac",
    "IPPrefixLen": 16,
    "IPv6Gateway": "",
    "GlobalIPv6Address": "",
    "GlobalIPv6PrefixLen": 0,
    "DNSNames": [
      "catalog",
      "15549eb7f54e"
    ]
  }
}
```

`.NetworkSettings.Networks` has one entry per network the container is on, keyed by the network's name:

| Field | Here | Meaning |
|---|---|---|
| `IPAMConfig` | `null` | Addresses you asked for with `--ip` or `--ip6`. Null: Docker picked |
| `Links` | `null` | Legacy links, which on a user-defined network only add a name (see *The default bridge network*) |
| `Aliases` | `null` | Extra names from `--network-alias` |
| `DriverOpts` | `null` | Per-connection driver options, from `docker network connect --driver-opt` |
| `GwPriority` | `0` | Which network gives the default route when a container is on several (next lesson) |
| `NetworkID`, `EndpointID` | | The network and this connection to it |
| `Gateway`, `IPAddress`, `IPPrefixLen` | `172.18.0.1`, `172.18.0.2`, `16` | The container's default route, its address and the prefix length |
| `MacAddress` | | As above |
| `IPv6Gateway`, `GlobalIPv6Address`, `GlobalIPv6PrefixLen` | empty | The same for IPv6 |
| `DNSNames` | `catalog`, `15549eb7f54e` | Every name other containers on this network can use for this one |

## Names

```diagram embedded-dns
```

Every container on a user-defined network uses Docker's embedded DNS server:

```console runnable
$ docker exec client cat /etc/resolv.conf | grep -E '^(nameserver|search|options)'
nameserver 127.0.0.11
options ndots:0
```

`nameserver 127.0.0.11` is a DNS server Docker runs inside each container's network namespace, answered by the daemon. It knows the names of everything on the networks this container is on, and forwards any other name to the node's own DNS servers. `options ndots:0` makes a name without a dot go to DNS as it is, with no search domains appended first. *Inside the embedded DNS server* in [[advanced-networking]] follows a query from end to end.

So client reaches catalog by name:

```console runnable
$ docker exec client wget -qO- -T 3 http://catalog | grep -o '<title>.*</title>'
<title>Welcome to nginx!</title>
```

Or as `<name>.<network>`, the name qualified by a network that both are on:

```console runnable
$ docker exec client ping -c 1 -W 2 catalog.appnet | head -2
PING catalog.appnet (172.18.0.2): 56 data bytes
64 bytes from 172.18.0.2: seq=0 ttl=64 time=0.186 ms
```

### Generated names resolve too

The docs' walkthrough of user-defined networks warns: "Automatic service discovery only resolves custom container names, not default automatically generated names" (from the docs). On Docker 29.8.1 that no longer holds:

```console runnable
$ docker run -d --network appnet alpine sleep 1d >/dev/null; anon=$(docker ps -l --format '{{.Names}}'); echo $anon; docker inspect -f '{{json .NetworkSettings.Networks.appnet.DNSNames}}' $anon; docker exec client nslookup -type=a $anon | tail -n +4
gallant_gould
["gallant_gould","4281eb0f0d1d"]
Non-authoritative answer:
Name:	gallant_gould
Address: 172.18.0.4
```

A container started without `--name` got the generated name `gallant_gould`, which is in its `DNSNames` next to its short ID, and client resolved it to `172.18.0.4`. Docker doesn't treat generated names differently; it puts whatever name the container has in the list. Generated names are still a poor thing to depend on, because a new container gets a new one; give the containers others must find a `--name` or an alias.

```quiz
id: generated-name
question: "A container was started on appnet without `--name`, and Docker named it `gallant_gould`. Can another container on appnet reach it as `gallant_gould`?"
options:
  - "No, only names given with `--name` resolve"
  - text: "Yes, the generated name is in its DNS names like any other"
    correct: true
  - Only by its short ID
  - Only from the node
explain: "Docker puts the container's name, whatever its origin, first in `DNSNames`, followed by the aliases and the short ID. The docs' note that generated names don't resolve doesn't match Docker 29."
```

### Aliases

`--network-alias` (or `--net-alias`) adds names on this one network. Several containers may share one:

```console runnable
$ docker run -d --name api --network appnet --network-alias backend --network-alias api.v1 nginx:alpine >/dev/null; docker run -d --name api2 --network appnet --network-alias backend nginx:alpine >/dev/null; docker inspect -f '{{.Name}} {{json .NetworkSettings.Networks.appnet.Aliases}} {{json .NetworkSettings.Networks.appnet.DNSNames}}' api api2
/api ["backend","api.v1"] ["api","backend","api.v1","b051c9fd4705"]
/api2 ["backend"] ["api2","backend","9289202fc16d"]
```

`Aliases` lists what you asked for, and `DNSNames` is the full list: the name first, then the aliases, then the short ID. A dot in an alias is fine, `api.v1`.

```console runnable
$ docker run --rm --network appnet alpine nslookup -type=a backend | tail -n +4; docker run --rm --network appnet alpine wget -qO- -T 3 http://api.v1 | grep -o '<title>.*</title>'
Non-authoritative answer:
Name:	backend
Address: 172.18.0.2
Name:	backend
Address: 172.18.0.3

<title>Welcome to nginx!</title>
```

`backend` returned both containers' addresses, so clients spread over them; `api.v1` reached api. *Inside the embedded DNS server* covers in which order the addresses come back and how clients pick one.

```quiz
id: alias
question: Two containers were started with `--network appnet --network-alias search`. What does `wget http://search` from a third container on appnet reach?
options:
  - An error; aliases must be unique
  - text: One of the two; the name resolves to both addresses
    correct: true
  - Both at once
  - The node
explain: The DNS answer holds both addresses and the client connects to one. A shared alias is a simple way to have several containers answer one name.
```

### A name follows its container

Addresses are given when a container starts and taken back when it stops, so a container can come back with a different one:

```console runnable
$ docker stop catalog >/dev/null; docker run -d --name taker --network appnet alpine sleep 1d >/dev/null; docker start catalog >/dev/null; docker inspect -f '{{.Name}} {{.NetworkSettings.Networks.appnet.IPAddress}}' catalog taker; docker exec client wget -qO- -T 3 http://catalog | grep -o '<title>.*</title>'
/catalog 172.18.0.6
/taker 172.18.0.2
<title>Welcome to nginx!</title>
```

While catalog was stopped, taker started and got `172.18.0.2`, catalog's old address. catalog came back with `172.18.0.6`, and client still found it by name: the DNS record changed with it. That is the reason to use names on a user-defined network and never write container addresses into configuration.

## Every port, without publishing

Containers on the same network reach **every** port of each other. catalog also gets a small TCP server on port 4444, which no image declares and nothing publishes:

```console runnable
$ docker exec catalog sh -c 'nc -lk -p 4444 -e echo hello-from-catalog &'; docker exec client nc -w 2 catalog 4444
hello-from-catalog
```

`nc -lk -p 4444 -e echo hello-from-catalog` listens on port 4444 (`-l`), keeps listening after each client (`-k`), and runs `echo` for each connection (`-e`). client connected by name and got the greeting.

```console runnable
$ docker exec client sh -c 'nc -zv -w 2 catalog 80; nc -zv -w 2 catalog 4444; nc -zv -w 2 catalog 5555'
catalog (172.18.0.2:80) open
catalog (172.18.0.2:4444) open
```

`nc -z` only tests whether a connection opens, and `-v` reports it. Ports 80 and 4444 are open. Nothing listens on 5555, and BusyBox's `nc -z` prints nothing for a port it could not connect to. No firewall rule sits between containers on one bridge: the packets are switched by the bridge without being routed.

The node itself also reaches any container directly by address, because it has a route to the subnet (`172.18.0.0/16 dev br-...`):

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' http://$(docker inspect -f '{{.NetworkSettings.Networks.appnet.IPAddress}}' catalog)
200
```

So `-p` is for clients that are **not** on the network: other machines, and containers on other networks. Containers on the same network never need it.

## Isolation from other networks

A container on another user-defined network, othernet, gets neither the name nor the address:

```console runnable
$ docker network create othernet >/dev/null; docker run -d --name probe --network othernet alpine sleep 1d >/dev/null; docker exec probe wget -qO- -T 3 http://catalog; echo exit $?
wget: bad address 'catalog'
exit 1
```

`bad address 'catalog'`: probe's DNS server only knows the names on othernet, and the name doesn't exist anywhere else, so the lookup failed.

By address, with the counters of the raw table's rules. The firewall is root's, so `iptables` runs with `sudo`:

```console runnable
$ sudo iptables -t raw -Z PREROUTING; docker exec probe wget -qO- -T 3 http://$(docker inspect -f '{{.NetworkSettings.Networks.appnet.IPAddress}}' catalog); echo exit $?; sudo iptables -t raw -L PREROUTING -v -n
wget: download timed out
exit 1
Chain PREROUTING (policy ACCEPT 0 packets, 0 bytes)
 pkts bytes target     prot opt in     out     source               destination
    3   180 DROP       all  --  !br-a329c2338f3b *       0.0.0.0/0            172.18.0.2
    0     0 DROP       all  --  !br-a329c2338f3b *       0.0.0.0/0            172.18.0.3
    0     0 DROP       all  --  !br-a329c2338f3b *       0.0.0.0/0            172.18.0.4
    0     0 DROP       all  --  !br-3254d5dca9b7 *       0.0.0.0/0            172.20.0.2
```

By address the connection timed out. `iptables -t raw -Z PREROUTING` first set the counters of the raw table's PREROUTING chain to zero, then `-L -v -n` listed the chain with counters (`-v`) and numeric addresses (`-n`). The `raw` table runs before anything else, and Docker writes one rule per container address there. The first row reads: for destination `172.18.0.2`, coming in on any interface except appnet's bridge (`!br-a329c2338f3b`), `DROP`. Only packets that arrive on the container's own bridge may be addressed to it. othernet's container, `172.20.0.2`, has a rule of its own. The counter shows 3 packets of 60 bytes: probe's TCP SYN, the packet that opens a connection, and two retries one and two seconds later before wget gave up after 3 seconds. *How publishing works* in [[advanced-networking]] covers these rules.

A container on the default bridge fares the same:

```console runnable
$ docker run -d --name outsider alpine sleep 1d >/dev/null; docker exec outsider wget -qO- -T 3 http://$(docker inspect -f '{{.NetworkSettings.Networks.appnet.IPAddress}}' catalog); echo exit $?; sudo iptables -t raw -L PREROUTING -v -n | grep 172.18
wget: download timed out
exit 1
    6   360 DROP       all  --  !br-a329c2338f3b *       0.0.0.0/0            172.18.0.2
    0     0 DROP       all  --  !br-a329c2338f3b *       0.0.0.0/0            172.18.0.3
    0     0 DROP       all  --  !br-a329c2338f3b *       0.0.0.0/0            172.18.0.4
```

The counter went from 3 to 6. Behind the raw table there is a second barrier in the filter table:

```console runnable
$ sudo iptables -S DOCKER | grep DROP
-A DOCKER ! -i docker0 -o docker0 -j DROP
-A DOCKER ! -i br-a329c2338f3b -o br-a329c2338f3b -j DROP
-A DOCKER ! -i br-3254d5dca9b7 -o br-3254d5dca9b7 -j DROP
```

One rule per bridge in the `DOCKER` chain: "anything going **into** this bridge (`-o`) that did not come **from** it (`! -i`) is dropped", unless a rule before it accepted the packet for a published port. Its counter stayed at 0 here because the raw table had already dropped everything. *Filtering traffic to containers* in [[advanced-networking]] reads all of Docker's chains.

To let probe in, connect it to appnet as well:

```console runnable
$ docker network connect appnet probe; docker exec probe wget -qO- -T 3 http://catalog | grep -o '<title>.*</title>'; docker exec probe ip -4 -o addr show | grep eth
<title>Welcome to nginx!</title>
11: eth0    inet 172.20.0.2/16 brd 172.20.255.255 scope global eth0\       valid_lft forever preferred_lft forever
12: eth1    inet 172.18.0.5/16 brd 172.18.255.255 scope global eth1\       valid_lft forever preferred_lft forever
```

`docker network connect appnet probe` gave the running container a second interface, `eth1` with `172.18.0.5`, next to its `eth0` on othernet, and catalog answered by name. That is the docs' "alpine4" in their walkthrough: a container on two networks reaches both, and is the deliberate bridge between them. The next lesson, *Multiple networks and internal networks*, builds whole topologies this way.

## Fixed addresses

`--ip` (and `--ip6` for IPv6) gives a container an address you choose. The `docker run` reference says: "To assign a static IP to containers, you must specify subnet block for the network" (from the docs). On Docker 29.8.1 it works on any user-defined network, even one whose subnet Docker picked:

```console runnable
$ docker run -d --name s0 --network appnet --ip 172.18.0.50 alpine sleep 1d >/dev/null; echo exit $?; docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}' appnet; docker inspect -f '{{.NetworkSettings.Networks.appnet.IPAddress}}' s0
exit 0
172.18.0.0/16
172.18.0.50
```

appnet's subnet was chosen by Docker, and s0 got `172.18.0.50` all the same. The check that refuses `--ip` only looks at whether the network is user-defined (from the source, `daemon/container_operations.go`):

```go
	// TODO(aker): move this into api/types/network/endpoint.go once enableIPOnPredefinedNetwork and
	//  serviceDiscoveryOnDefaultNetwork are removed.
	if !containertypes.NetworkMode(nwName).IsUserDefined() {
		hasStaticAddresses := ipamConfig.IPv4Address.IsValid() || ipamConfig.IPv6Address.IsValid()
		// On Linux, user-specified IP address is accepted only by networks with user-specified subnets.
		if hasStaticAddresses && !enableIPOnPredefinedNetwork() {
			errs = append(errs, cerrdefs.ErrInvalidArgument.WithMessage("user-specified IP address is supported on user-defined networks only"))
```

The comment above the `if` still talks about "networks with user-specified subnets", but the code tests `IsUserDefined()`, so only `bridge`, `host` and `none` refuse static addresses. There is still a good reason to pass `--subnet` when you plan addresses: if the network is ever removed and created again, Docker may pick another subnet, and every `--ip` in your scripts would point outside it. On the lab1 network from before (subnet `10.30.0.0/24`, range `.128/25`, gateway `.254`, auxiliary `.129`):

```console runnable
$ docker run -d --name s1 --network lab1 --ip 10.30.0.10 alpine sleep 1d >/dev/null; docker inspect -f '{{json .NetworkSettings.Networks.lab1.IPAMConfig}} {{.NetworkSettings.Networks.lab1.IPAddress}}' s1
{"IPv4Address":"10.30.0.10"} 10.30.0.10
```

`IPAMConfig` records what you asked for, `{"IPv4Address":"10.30.0.10"}`, and `IPAddress` what it got. `.10` lies outside the range, so Docker will never hand it to another container on its own: the usual way to plan a network is a range for dynamic addresses and the rest of the subnet for fixed ones.

```console runnable
$ docker run -d --name s2 --network lab1 --ip 10.30.0.10 alpine sleep 1d; echo exit $?; docker ps -a --filter name=s2 --format '{{.Names}} {{.Status}}'
6e507cea8067c06c8bdc9a43f691dbcde527aa3118a33521be9cbc5d9c6a91fc
docker: Error response from daemon: failed to set up container networking: Address already in use

Run 'docker run --help' for more information
exit 125
s2 Created
```

A second container asking for `.10` failed with `Address already in use`, and the status is 125, `docker run`'s code for "the daemon refused". The container was still **created**: its ID was printed before the error, and `docker ps -a` lists it as `Created`. The address is checked only when the container starts. Remove such leftovers, or the name stays taken.

```console runnable
$ docker run -d --name s3 --network lab1 --ip 10.40.0.10 alpine sleep 1d; echo exit $?
docker: Error response from daemon: invalid config for network lab1: invalid endpoint settings:
no configured subnet contains IP address 10.40.0.10

Run 'docker run --help' for more information
exit 125
```

An address outside every subnet of the network is refused earlier, while the request is checked (`invalid endpoint settings`), and no container is created: no ID was printed.

```console runnable
$ docker run -d --name s4 --network lab1 --ip 10.30.0.129 alpine sleep 1d; echo exit $?; docker run -d --name s5 --network lab1 --ip 10.30.0.254 alpine sleep 1d; echo exit $?
651b2cefd723e7ba24a08472d9f6fe973d90249bdecb8611d065cd50f526d449
docker: Error response from daemon: failed to set up container networking: Address already in use

Run 'docker run --help' for more information
exit 125
d172979edec75f69eb86c591be143712f94f13619e3a8c9fe1b6e96e6bb5baa0
docker: Error response from daemon: failed to set up container networking: Address already in use

Run 'docker run --help' for more information
exit 125
```

The auxiliary address `.129` and the gateway `.254` are taken as far as Docker is concerned, so asking for either gives `Address already in use`, and leaves a `Created` container behind each time.

The docs warn: "If the IP address is no longer available, the container fails to start" (from the docs, `docker network connect` reference). Here is how that happens:

```console runnable
$ docker rm -f s0 s2 s3 s4 s5 >/dev/null 2>&1; docker stop s1 >/dev/null; docker run -d --name s6 --network lab1 --ip 10.30.0.10 alpine sleep 1d >/dev/null; docker start s1; echo exit $?; docker ps -a --filter name=s1 --format '{{.Names}} {{.Status}}'
Error response from daemon: failed to set up container networking: Address already in use
failed to start containers: s1
exit 1
s1 Exited (137) Less than a second ago
```

s1 was stopped, which gave `10.30.0.10` back. s6 asked for the same address and got it. Starting s1 again failed with `Address already in use`, `docker start` added `failed to start containers: s1` and exited with 1, and s1 stayed `Exited`. The `137` is from the `docker stop` before: `sleep` as PID 1 ignores SIGTERM, so Docker killed it after 10 seconds (*PID 1, init, and graceful shutdown* in [[production]]). A fixed address is reserved only while its container runs. Once s6 is gone, s1 starts with its address again:

```console runnable
$ docker rm -f s6 >/dev/null; docker start s1 >/dev/null; docker inspect -f '{{.NetworkSettings.Networks.lab1.IPAddress}}' s1
10.30.0.10
```

```quiz
id: static-gone
question: "Container `db` was started with `--ip 10.30.0.10` and then stopped. While it was stopped, another container was started with `--ip 10.30.0.10`. What does `docker start db` do?"
options:
  - Starts db with a new address from the range
  - Starts db, and both containers share the address
  - text: "Fails with `Address already in use`, and db stays stopped"
    correct: true
  - Stops the other container and starts db
explain: "A stopped container gives its address back. Choosing fixed addresses outside `--ip-range` keeps Docker from handing them to containers that don't ask for one, but not from another `--ip` asking for the same address."
```

## Driver options

`-o key=value` (or `--opt`) passes options to the network's driver. The bridge driver's options, from the docs' table:

| Option | Default | What it does |
|---|---|---|
| `com.docker.network.bridge.name` | `br-<12 characters of the ID>` | The name of the Linux bridge |
| `com.docker.network.bridge.enable_icc` | `true` | Whether containers on this network can reach each other |
| `com.docker.network.bridge.enable_ip_masquerade` | `true` | Whether traffic leaving the network gets the node's address |
| `com.docker.network.driver.mtu` | `0`, meaning the default | The MTU of the bridge and the containers' interfaces |
| `com.docker.network.container_iface_prefix` | `eth` | The name of the containers' interfaces on this network |
| `com.docker.network.bridge.host_binding_ipv4` | all addresses | The node address that `-p` binds to when the mapping names none |
| `com.docker.network.bridge.inhibit_ipv4` | `false` | Leave the gateway address off the bridge |
| `com.docker.network.bridge.gateway_mode_ipv4`, `_ipv6` | `nat` | `nat`, `nat-unprotected`, `routed` or `isolated`: see *How publishing works* in [[advanced-networking]] |
| `com.docker.network.host_ipv4`, `host_ipv6` | | A fixed source address instead of masquerading, also in *How publishing works* |
| `com.docker.network.bridge.trusted_host_interfaces` | | Host interfaces allowed to reach containers directly, also in *How publishing works* |

Some of them have a daemon setting that does the same for the default bridge (`--icc`, `--ip-masq`, `--ip`, `--mtu`; see *The default bridge network*). On your own networks you set them per network, as you create it, and you can't change them afterwards:

```console runnable
$ docker network update plain; echo exit $?
docker: unknown command: docker network update

Usage:  docker network

Run 'docker network --help' for more information
exit 1
```

There is no `docker network update`. To change an option, remove the network and create it again.

### The bridge's name

```console runnable
$ docker network create -o com.docker.network.bridge.name=shopbr0 shopnet >/dev/null; ip -br addr show shopbr0; docker network inspect -f '{{json .Options}}' shopnet
shopbr0          DOWN           172.18.0.1/16
{"com.docker.network.bridge.name":"shopbr0"}
```

The bridge is `shopbr0` instead of `br-<id>`, and the option is stored in `Options`. A name you choose makes firewall rules and captures easier to read. Two networks can't share a bridge, and Linux limits interface names to 15 characters:

```console runnable
$ docker network create -o com.docker.network.bridge.name=shopbr0 shopnet2; echo exit $?
Error response from daemon: cannot create network 7f8857823f3ba3c70776b071649477709486a5ee76582804dd5db4ffc976e710 (shopbr0): conflicts with network 76ad8efe6c30e22be6a559ca5df77634a2b8fe5418c3c3e8ec733dffbe900e06 (shopbr0): networks have same bridge name
exit 1
```

```console runnable
$ docker network create -o com.docker.network.bridge.name=a-very-long-bridge-name longbr; echo exit $?; docker network ls --filter name=longbr --format '{{.Name}}' | wc -l
Error response from daemon: numerical result out of range
exit 1
0
```

The second error is the kernel's: `numerical result out of range` is how Linux reports a name that is too long (`ERANGE`). No network was created.

If a bridge with that name already exists, Docker uses it instead of making one:

```console runnable
$ sudo ip link add mybr0 type bridge; sudo ip link set mybr0 up; docker network create -o com.docker.network.bridge.name=mybr0 usernet >/dev/null; ip -br addr show mybr0; docker network rm usernet >/dev/null; ip -br addr show mybr0
mybr0            UNKNOWN        172.20.0.1/16 fe80::948f:3fff:fe17:4983/64
mybr0            UNKNOWN        172.20.0.1/16 fe80::948f:3fff:fe17:4983/64
```

`ip link add mybr0 type bridge` made a bridge by hand. The network took it over and gave it the gateway address `172.20.0.1/16`. Its state is `UNKNOWN` because it was set up by hand with no ports. After `docker network rm`, the bridge is still there **with the address**: Docker deletes only bridges it created itself. The leftover address keeps its on-link route, so Docker will skip `172.20.0.0/16` when it picks subnets until you remove the address or the bridge (`ip link del mybr0`).

### enable_icc=false: no traffic between containers

```console runnable
$ docker network create -o com.docker.network.bridge.enable_icc=false noicc >/dev/null; docker run -d --name n1 --network noicc nginx:alpine >/dev/null; docker run -d --name n2 --network noicc alpine sleep 1d >/dev/null; docker exec n2 nslookup -type=a n1 | grep Address: | tail -1; docker exec n2 wget -qO- -T 3 http://n1; echo exit $?
Address: 172.20.0.2
wget: download timed out
exit 1
```

n2 could still **resolve** n1, because the DNS server answers from the daemon, but the connection to it timed out. The rule that does it:

```console runnable
$ b=br-$(docker network inspect -f '{{slice .Id 0 12}}' noicc); sudo iptables -S | grep -- "-i $b -o $b"; curl -s -o /dev/null -w '%{http_code}\n' http://$(docker inspect -f '{{.NetworkSettings.Networks.noicc.IPAddress}}' n1)
-A DOCKER ! -i br-f66fab8d396a -o br-f66fab8d396a -j DROP
-A DOCKER-FORWARD -i br-f66fab8d396a -o br-f66fab8d396a -j DROP
200
```

Next to the usual "nothing comes in from outside" rule in `DOCKER`, the network got a rule in `DOCKER-FORWARD`: anything entering the bridge (`-i`) and leaving through the same bridge (`-o`), that is, from one container to another, is dropped. The node is not a container, so its `curl` still got a `200`. And the containers still reach the world:

```console runnable
$ docker exec n2 wget -qO- -T 3 http://172.19.0.2:5000/v2/ ; echo
{}
```

`{}` is the registry mirror's answer on `172.19.0.2:5000`. icc only stops container-to-container traffic. It suits networks where every container talks only to the outside, for example a group of workers that pull jobs from a queue elsewhere.

```quiz
id: icc-off
question: "On a network created with `-o com.docker.network.bridge.enable_icc=false`, what still works?"
options:
  - A container connecting to another container on the network by name
  - text: Resolving the other containers' names, reaching addresses outside the network, and the node reaching the containers
    correct: true
  - Nothing; the network is cut off completely
  - Only traffic between the containers, not to the outside
explain: "The option adds one rule that drops traffic entering and leaving the same bridge. DNS answers come from the daemon, traffic to the outside leaves the bridge, and the node's own traffic never enters it from a container."
```

### enable_ip_masquerade=false: no source NAT

```console runnable
$ docker network create -o com.docker.network.bridge.enable_ip_masquerade=false nomasq >/dev/null; docker network create plain >/dev/null; sudo iptables -t nat -S POSTROUTING
-P POSTROUTING ACCEPT
-A POSTROUTING -s 172.22.0.0/16 ! -o br-9d8ea351326c -j MASQUERADE
-A POSTROUTING -s 172.20.0.0/16 ! -o br-f66fab8d396a -j MASQUERADE
-A POSTROUTING -s 172.18.0.0/16 ! -o shopbr0 -j MASQUERADE
-A POSTROUTING -s 172.17.0.0/16 ! -o docker0 -j MASQUERADE
-A POSTROUTING -d 127.0.0.11/32 -j DOCKER_POSTROUTING
```

Every network gets one `MASQUERADE` rule in the nat table: "traffic from this subnet that leaves through any interface other than its own bridge gets the address of that interface as its source". nomasq's subnet, `172.21.0.0/16`, has none, while plain's `172.22.0.0/16` and the others do. The last rule, for `127.0.0.11`, is not this daemon's: the node is itself a container on a user-defined network, and the Docker that runs it set up its own embedded DNS server in the node's namespace.

```console runnable
$ docker run --rm --network plain alpine wget -qO- -T 3 http://172.19.0.2:5000/v2/; echo exit $?; docker run --rm --network nomasq alpine wget -qO- -T 3 http://172.19.0.2:5000/v2/; echo exit $?
{}exit 0
wget: download timed out
exit 1
```

From plain, the mirror answered `{}`. From nomasq, the request timed out. What left the node:

```console runnable
$ (timeout 6 sudo tcpdump -lni eth0 -c 2 'tcp port 5000 and tcp[tcpflags] & tcp-syn != 0' 2>/dev/null &) ; sleep 1; docker run --rm --network nomasq alpine wget -qO- -T 2 http://172.19.0.2:5000/v2/ >/dev/null 2>&1; sleep 3
10:27:49.577843 IP 172.21.0.2.58840 > 172.19.0.2.5000: Flags [S], seq 3156338196, win 64240, options [mss 1460,sackOK,TS val 3983122612 ecr 0,nop,wscale 7], length 0
10:27:50.629810 IP 172.21.0.2.58840 > 172.19.0.2.5000: Flags [S], seq 3156338196, win 64240, options [mss 1460,sackOK,TS val 3983123664 ecr 0,nop,wscale 7], length 0
```

A capture on the node's `eth0` (`-c 2` stops after two packets, the filter keeps only SYNs to port 5000) shows the SYN leaving with the container's own address, `172.21.0.2`. The mirror received it and sent its answer to `172.21.0.2` through its own default gateway, which has never heard of that subnet, so the answer was lost and the SYN was sent again a second later. Turn masquerading off only when the other side has a route back to the network's subnet, for example in routed setups (see *How publishing works*).

### mtu

```console runnable
$ docker network create -o com.docker.network.driver.mtu=1400 mtu1400 >/dev/null; docker run --rm --network mtu1400 alpine ip link show eth0 | head -1; ip link show br-$(docker network inspect -f '{{slice .Id 0 12}}' mtu1400) | head -1
11: eth0@if195: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1400 qdisc noqueue state UP
194: br-20f97204a04e: <NO-CARRIER,BROADCAST,MULTICAST,UP> mtu 1400 qdisc noqueue state DOWN mode DEFAULT group default
```

Both the container's `eth0` and the bridge have MTU 1400. Without the option, `Options` stays empty and the interface gets 1500:

```console runnable
$ docker network create plain >/dev/null; docker run --rm --network plain alpine ip link show eth0 | head -1; docker network inspect -f '{{json .Options}}' plain
11: eth0@if319: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UP
{}
```
Lower the MTU when the node's own link carries less than 1500 bytes per packet, for example over some VPNs or tunnels; otherwise large packets are dropped and connections hang after the handshake.

### container_iface_prefix

```console runnable
$ docker network create -o com.docker.network.container_iface_prefix=lan lannet >/dev/null; docker run -d --name pfx --network lannet alpine sleep 1d >/dev/null; docker network connect plain pfx; docker exec pfx ip -o link show | awk '{print $2}' | grep -E '^(lan|eth)'
lan0@if198:
eth0@if199:
```

`ip -o link show` prints one line per interface, and `awk '{print $2}'` keeps the names. On lannet the container's interface is `lan0` instead of `eth0`, while the interface on plain, connected second, is `eth0`. The numbering is per prefix: the first `eth` interface is `eth0` even though it is the container's second network. Useful when software inside the container expects certain interface names.

### host_binding_ipv4

```console runnable
$ docker network create -o com.docker.network.bridge.host_binding_ipv4=127.0.0.1 localpub >/dev/null; docker run -d --name lp --network localpub -p 8080:80 nginx:alpine >/dev/null; docker port lp; docker run -d --name lp2 --network localpub -p 0.0.0.0:8081:80 nginx:alpine >/dev/null; docker port lp2
80/tcp -> 127.0.0.1:8080
80/tcp -> 0.0.0.0:8081
```

On localpub, `-p 8080:80` bound to `127.0.0.1` only, so only the node itself can reach the port. A mapping that names an address, `-p 0.0.0.0:8081:80`, still gets exactly that. The docs' example of this option uses `172.19.0.1`:

```console runnable
$ docker network create -o com.docker.network.bridge.host_binding_ipv4=172.19.0.1 simple-network >/dev/null; docker run -d --name sn --network simple-network -p 8082:80 nginx:alpine; echo exit $?
985624875ac5831e7a8bf42b8696169b7e42bb9d0d2c9b8beee4d5c664d697ed
docker: Error response from daemon: failed to set up container networking: driver failed programming external connectivity on endpoint sn (70ddc736c75e9c4ecc6574e9f159d2edd2c4b82fe4afa508a1f520cacc2ed08f): failed to bind host port 172.19.0.1:8082/tcp: cannot assign requested address

Run 'docker run --help' for more information
exit 125
```

On this node, `172.19.0.1` is the address of the LAN's gateway, not one of the node's own addresses, so the port can't be bound there: `cannot assign requested address`. The container was created (the ID came first) and didn't start. The option must name an address the node has.

### inhibit_ipv4

```console runnable
$ docker network create -o com.docker.network.bridge.inhibit_ipv4=true noaddr >/dev/null; b=br-$(docker network inspect -f '{{slice .Id 0 12}}' noaddr); docker run -d --name na --network noaddr nginx:alpine >/dev/null; ip -4 addr show dev $b; ip route | grep $b; docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}} {{.Gateway}}{{end}}' noaddr; docker exec na ip route
172.27.0.0/16 172.27.0.1
default via 172.27.0.1 dev eth0
172.27.0.0/16 dev eth0 scope link  src 172.27.0.2
```

`ip -4 addr show dev` printed nothing and there is no route for the bridge: the bridge has no IPv4 address. The network still records the gateway `172.27.0.1`, and the container still uses it as its default route. Nothing answers there, so the node can't reach the container:

```console runnable
$ curl -s -m 3 -o /dev/null -w '%{http_code}\n' http://$(docker inspect -f '{{.NetworkSettings.Networks.noaddr.IPAddress}}' na); echo exit $?
000
exit 28
```

`curl` gave up after 3 seconds (`-m 3`) with status 28, a timeout. The option is for setups where something else provides the gateway, for example a physical interface you added to the bridge. Giving the bridge the address by hand makes it work:

```console runnable
$ b=br-$(docker network inspect -f '{{slice .Id 0 12}}' noaddr); sudo ip addr add 172.27.0.1/16 dev $b; curl -s -m 3 -o /dev/null -w '%{http_code}\n' http://$(docker inspect -f '{{.NetworkSettings.Networks.noaddr.IPAddress}}' na)
200
```

### Wrong values and unknown options

```console runnable
$ docker network create -o com.docker.network.bridge.enable_icc=no badicc; echo exit $?; docker network create -o com.docker.network.driver.mtu=big badmtu; echo exit $?
Error response from daemon: failed to parse com.docker.network.bridge.enable_icc value: no (strconv.ParseBool: parsing "no": invalid syntax)
exit 1
Error response from daemon: failed to parse com.docker.network.driver.mtu value: big (strconv.Atoi: parsing "big": invalid syntax)
exit 1
```

The bridge driver parses each value: true/false options with Go's `strconv.ParseBool`, which takes `1`, `t`, `T`, `TRUE`, `true`, `True`, `0`, `f`, `F`, `FALSE`, `false` and `False`, and the MTU with `strconv.Atoi`, which wants a whole number. `no` and `big` are refused.

```console runnable
$ docker network create -o com.docker.network.bridge.nosuch=1 -o foo=bar typo >/dev/null; echo exit $?; docker network inspect -f '{{json .Options}}' typo
exit 0
{"com.docker.network.bridge.nosuch":"1","foo":"bar"}
```

A misspelled key, by contrast, is accepted without a word and stored in `Options`. The parser walks the keys it knows and skips the rest (from the source, `daemon/libnetwork/drivers/bridge/bridge_linux.go`):

```go
func (ncfg *networkConfiguration) fromLabels(labels map[string]string) error {
	var err error
	for label, value := range labels {
		switch label {
		case BridgeName:
			ncfg.BridgeName = value
		case netlabel.DriverMTU:
			if ncfg.Mtu, err = strconv.Atoi(value); err != nil {
				return parseErr(label, value, err.Error())
			}
```

The `switch` has a `case` for each known key and no `default`, so a typo such as `enable_icc_=false` creates a perfectly ordinary network. After creating a network with options, check `docker network inspect` and test the behaviour you wanted.

```quiz
id: opt-typo
question: "`docker network create -o com.docker.network.bridge.enable_icc_=false workers` (note the underscore at the end of the key). What happens?"
options:
  - The daemon refuses the unknown option
  - text: The network is created with traffic between containers still allowed, and the misspelled key is stored in `Options`
    correct: true
  - The network is created with traffic between containers blocked
  - The CLI suggests the right key
explain: The bridge driver only looks at the keys it knows and ignores the rest, so a typo gives an ordinary network.
```

## Listing, labels and filters

`--label key=value` puts your own metadata on a network, as on containers, images and volumes. Four networks to search through: shop-prod and shop-dev (labels `team=shop` and `env=prod` or `env=dev`), blog (`team=blog`) and backend, an internal network with no labels.

```console runnable
$ docker network ls --filter type=custom
NETWORK ID     NAME        DRIVER    SCOPE
20f0a729f445   backend     bridge    local
41f9ba4bd23b   blog        bridge    local
463f092fb719   shop-dev    bridge    local
2beec04af61c   shop-prod   bridge    local
```

`--filter` (or `-f`) takes `key=value`. `type=custom` keeps the networks you created, `type=builtin` the three predefined ones.

```console runnable
$ docker network ls --filter name=shop; docker network ls --filter name=^shop-p --format '{{.Name}}'
NETWORK ID     NAME        DRIVER    SCOPE
463f092fb719   shop-dev    bridge    local
2beec04af61c   shop-prod   bridge    local
shop-prod
```

`name` matches **part** of the name, so `shop` found both shop networks. It is in fact a regular expression (from the source, `daemon/internal/filters/parse.go`):

```go
func (args Args) Match(field, source string) bool {
	if args.ExactMatch(field, source) {
		return true
	}

	fieldValues := args.fields[field]
	for name2match := range fieldValues {
		match, err := regexp.MatchString(name2match, source)
		if err != nil {
			continue
		}
		if match {
			return true
		}
	}
	return false
}
```

An exact match first, then every value is tried with `regexp.MatchString`, which finds the pattern anywhere in the name. `^shop-p` anchors it at the start. The `id` filter works the same way on the ID.

How several filters combine depends on the key:

```console runnable
$ docker network ls --filter label=team=shop --filter label=env=dev --format '{{.Name}}'
shop-dev
```

```console runnable
$ docker network ls --filter name=blog --filter name=backend --format '{{.Name}}'
backend
blog
```

```console runnable
$ docker network ls --filter type=custom --filter driver=null --format '{{.Name}}'; echo ---; docker network ls --filter type=builtin --format '{{.Name}}'
---
bridge
host
none
```

| Filters | Combined with | Result |
|---|---|---|
| `label=team=shop` and `label=env=dev` | AND: a network must have **every** label | shop-dev only |
| `name=blog` and `name=backend` | OR: any of the values | both |
| `type=custom` and `driver=null` | AND between different keys | nothing: no network you created uses the `null` driver |

The label rule is in `MatchKVList` (from the source, `parse.go`): "returns true if all the pairs in sources exist as key=value pairs in the mapping at key". `label=team` without a value matches any network that has the key.

### type=custom with type=builtin

The `docker network ls` reference says "Multiple filter flags are combined as an `OR` filter. For example, `-f type=custom -f type=builtin` returns both `custom` and `builtin` networks" (from the docs). Here are six runs of that command with the shop and blog networks present:

```console runnable
$ for i in 1 2 3 4 5 6; do docker network ls -f type=custom -f type=builtin --format '{{.Name}}' | tr '\n' ' '; echo; done
bridge host none
blog bridge none
bridge host none
bridge host shop
bridge host none
bridge host none
```

Every run is different, and none is right. Each network is tested against **one** of the two values, picked at random (from the source, `daemon/network/filter.go`):

```go
func matchesType(netTypes []string, nw FilterNetwork) bool {
	for _, netType := range netTypes {
		switch netType {
		case "builtin":
			return IsPredefined(nw.Name())
		case "custom":
			return !IsPredefined(nw.Name())
		}
	}
	return false
}
```

The loop returns on the first value it sees, so the second is never tried. And `netTypes` comes from `Get`, which collects the values from a Go map with `maps.Keys`; Go returns map keys in a random order each time. So for each network it is a coin toss whether it is tested as `builtin` or as `custom`. Don't combine the two; to list everything, use no filter.

```quiz
id: label-and
question: "`docker network ls -f label=team=shop -f label=env=dev` lists which networks?"
options:
  - Those with either label
  - text: Those with both labels
    correct: true
  - None; two label filters are an error
  - Those with `team=shop`; the second filter is ignored
explain: "Label filters must all match. Two `name` values, by contrast, are combined with OR, and filters with different keys with AND."
```

### id, dangling and errors

```console runnable
$ docker network ls --filter id=$(docker network inspect -f '{{slice .Id 0 5}}' blog) --format '{{.ID}} {{.Name}}'
41f9ba4bd23b blog
```

The first five characters of blog's ID were enough. `--format '{{.ID}} {{.Name}}'` printed just those two fields.

```console runnable
$ docker network ls --filter dangling=true --format '{{.Name}}'
backend
blog
shop-dev
shop-prod
```

```console runnable
$ docker network ls -f dangling=false --format '{{.Name}}' | tr '\n' ' '; echo; docker network ls -f dangling=true --format '{{.Name}}'
bridge host none shop
blog
```

`dangling=true` lists the networks you created that no running container uses: none of the four had a container at the time. In the second run, with a container `live` running on shop, `dangling=false` listed the predefined networks and shop, and `dangling=true` only blog. `dangling` is missing from the reference's list of filters, but the daemon accepts it: it is in the list of accepted keys at the top of `daemon/network/filter.go`.

```console runnable
$ docker network ls --filter nosuch=1; echo exit $?
Error response from daemon: invalid filter 'nosuch'
exit 1
```

```console runnable
$ docker network ls -f 'label!=team' --format '{{.Name}}' | tr '\n' ' '; echo
Error response from daemon: invalid filter 'label!'
```

A key the daemon doesn't know is an error, and so is `label!`, which `docker network prune` accepts but `ls` does not.

### Output formats

```console runnable
$ docker network ls --format 'table {{.Name}}\t{{.Internal}}\t{{.IPv4}}\t{{.IPv6}}\t{{.Label "team"}}\t{{.CreatedAt}}' --filter type=custom
NAME        INTERNAL   IPV4      IPV6      team      CREATED AT
backend     true       true      false               2026-10-01 10:28:22.393564756 +0000 UTC
blog        false      true      false     blog      2026-10-01 10:28:22.364215047 +0000 UTC
shop-dev    false      true      false     shop      2026-10-01 10:28:22.333302464 +0000 UTC
shop-prod   false      true      false     shop      2026-10-01 10:28:22.290362214 +0000 UTC
```

`--format 'table ...'` prints a header and the columns you name, separated by `\t`. The placeholders:

| Placeholder | Meaning |
|---|---|
| `.ID`, `.Name`, `.Driver`, `.Scope` | The four default columns |
| `.Internal` | `true` for an `--internal` network: backend |
| `.IPv4`, `.IPv6` | Whether the network gives out IPv4 and IPv6 addresses. `.IPv4` is missing from the reference's table, but it works |
| `.Labels` | All labels as `key=value` separated by commas |
| `.Label "team"` | One label's value; empty when the network doesn't have it |
| `.CreatedAt` | When the network was created |

```console runnable
$ docker network ls --format json --filter name=blog | jq .
{
  "CreatedAt": "2026-10-01 10:28:22.364215047 +0000 UTC",
  "Driver": "bridge",
  "ID": "41f9ba4bd23b",
  "IPv4": "true",
  "IPv6": "false",
  "Internal": "false",
  "Labels": "team=blog",
  "Name": "blog",
  "Scope": "local"
}
```

`--format json` prints a JSON object per network, with every field as a **string**: `"Internal": "false"`, not `false`. Compare with care in `jq` (`select(.Internal == "true")`).

```console runnable
$ docker network ls -q --filter type=custom; docker network ls --no-trunc --filter name=blog
20f0a729f445
41f9ba4bd23b
463f092fb719
2beec04af61c
NETWORK ID                                                         NAME      DRIVER    SCOPE
41f9ba4bd23bf4fcc46927b5af42dd209c1b04186644aae4f0d2e2ff0b092422   blog      bridge    local
```

`-q` prints only the short IDs, for use in other commands. `--no-trunc` shows the full 64-character IDs.

```console runnable
$ docker network inspect -f '{{.Name}} {{json .Labels}}' shop-prod shop-dev; docker network inspect nosuch; echo exit $?
shop-prod {"env":"prod","team":"shop"}
shop-dev {"env":"dev","team":"shop"}
[]
Error response from daemon: network nosuch not found
exit 1
```

`docker network inspect` takes several networks. `-f` applies the template to each one; `{{json .Labels}}` prints the labels as JSON. A missing network prints an empty array `[]` and the error, and the exit status is 1.

## Removing networks

`docker network rm` (or `docker network remove`) refuses while a running container uses the network:

```console runnable
$ docker run -d --name live --network shop-prod alpine sleep 1d >/dev/null; docker create --name idle --network shop-dev alpine >/dev/null; docker network rm shop-prod; echo exit $?; docker network rm shop-dev; echo exit $?
Error response from daemon: error while removing network: network shop-prod has active endpoints (name:"live" id:"382e4f066a4a")
exit status 1
exit 1
shop-dev
exit 0
```

The error names the container that is in the way: `live`, with its short ID. The CLI then prints `exit status 1` itself and exits with 1. shop-dev, though, was removed although the container `idle` was created on it. `docker create` attaches nothing yet: a container connects to its networks when it **starts**, and the network's endpoints are what `rm` checks. A stopped container doesn't count either.

```console runnable
$ docker network rm blog nosuch backend; echo exit $?
blog
Error response from daemon: network nosuch not found
backend
exit status 1
exit 1
```

Several networks at once: each is tried in turn, the CLI goes on after a failure, prints the name of each network it removed, and exits with 1 if any failed. blog and backend are gone.

```console runnable
$ docker network rm -f nosuch; echo exit $?; docker network rm bridge; echo exit $?
exit 0
Error response from daemon: bridge is a pre-defined network and cannot be removed
exit status 1
exit 1
```

`-f` (`--force`) only means "a network that doesn't exist is not an error". The three predefined networks can't be removed at all.

```quiz
id: net-rm
question: "`docker network rm appnet` fails with `network appnet has active endpoints (name:\"api\" ...)`. What does it mean?"
options:
  - The network is one of the predefined ones
  - text: A running container is still connected; stop it, remove it or disconnect it first
    correct: true
  - The network is internal
  - It needs `-f`
explain: "Only running containers have endpoints. Created and stopped containers don't block `rm` or `prune`, which is how a stopped container can lose its network."
```

### A stopped container loses its network

Because stopped containers don't hold their networks, the network can go while the container still refers to it:

```console runnable
$ docker network create jobs >/dev/null; docker run --name nightly --network jobs alpine echo done; docker ps -a --filter name=nightly --format '{{.Names}} {{.Status}}'; docker network inspect -f '{{len .Containers}}' jobs
done
nightly Exited (0) Less than a second ago
0
```

`len .Containers` is 0: nightly has exited, so the network has no endpoints.

```console runnable
$ docker network prune -f; docker start -a nightly; echo exit $?
Deleted Networks:
jobs

Error response from daemon: failed to set up container networking: network e6aa155d9e165a65d99f687ae9b5805da8388e0e0b1319525914f50527ffa349 not found
exit 1
```

`docker network prune` removed jobs, and nightly can't start any more: `network e6aa155d... not found`. The container stores the network's **ID**, not only its name:

```console runnable
$ docker inspect -f '{{json .NetworkSettings.Networks}}' nightly | jq -c 'to_entries[] | {key, NetworkID: .value.NetworkID}'
{"key":"jobs","NetworkID":"e6aa155d9e165a65d99f687ae9b5805da8388e0e0b1319525914f50527ffa349"}
```

`jq -c 'to_entries[] | {key, NetworkID: .value.NetworkID}'` prints each entry of the map on one line, the network's name with its ID.

```console runnable
$ docker network create jobs >/dev/null; docker start -a nightly; echo exit $?
Error response from daemon: failed to set up container networking: network e6aa155d9e165a65d99f687ae9b5805da8388e0e0b1319525914f50527ffa349 not found
exit 1
```

A new network called jobs has a new ID, so the container still fails. Disconnect and connect again:

```console runnable
$ docker network disconnect jobs nightly; docker network connect jobs nightly; docker start -a nightly; echo exit $?
done
exit 0
```

`docker network disconnect` dropped the entry for the old jobs, `docker network connect` added the new one, and nightly ran. The `docker network disconnect` reference says "The container must be running to disconnect it from the network" (from the docs); it worked here on a stopped container.

```quiz
id: lost-network
question: "A stopped container fails to start with `network e6aa155d... not found`. A network with the same name exists again. What makes the same container start?"
options:
  - "`docker start --network jobs nightly`"
  - text: "`docker network disconnect jobs nightly`, then `docker network connect jobs nightly`"
    correct: true
  - Nothing; it has to be recreated
  - Restarting the daemon
explain: The container stores the old network's ID. Disconnecting removes that entry, and connecting adds one for the network that exists now.
```

## Pruning

`docker network prune` removes every network you created that no running container uses. It asks first; `-f` (`--force`) skips the question. Two filters narrow it:

```console runnable
$ docker network create old1 >/dev/null; docker network create --label keep=yes old2 >/dev/null; sleep 3; docker network create fresh >/dev/null; docker network prune -f --filter until=2s
Deleted Networks:
old1
old2
```

`until=2s` pruned only the networks created more than two seconds before: old1 and old2, made three seconds before the prune. fresh was too new. `until` also takes Go durations such as `24h` or `1h30m`, Unix timestamps, and dates such as `2026-10-01T10:00:00` (from the docs).

```console runnable
$ docker network prune -f --filter label!=keep; docker network ls --filter type=custom --format '{{.Name}}'
Deleted Networks:
fresh

shop-prod
```

`label!=keep` prunes the networks **without** the label `keep`. fresh went. shop-prod, which has no `keep` label either, stayed, because live is running on it.

```console runnable
$ docker network prune -f --filter label=keep; docker network ls --filter type=custom --format '{{.Name}}'
shop-prod
```

`label=keep` would prune only labelled networks; old2 was the only one, and it was already gone, so nothing was printed.

```console runnable
$ docker rm -f -v live idle >/dev/null; docker network prune -f; docker network ls --format '{{.Name}}'
Deleted Networks:
shop-prod

bridge
host
none
```

Once live was removed, a plain prune took shop-prod. The predefined networks are never pruned. `docker system prune` prunes unused networks too, along with stopped containers, dangling images and the build cache.

## Scripts that can run twice

`docker network create` fails when the network exists, which stops scripts with `set -e` on their second run. Check first:

```console runnable
$ docker network prune -f >/dev/null; cat > ~/up.sh <<'X'
docker network inspect shopnet >/dev/null 2>&1 || docker network create shopnet
X
sh ~/up.sh; echo exit $?; sh ~/up.sh; echo exit $?
3020f96c34217f2d515b89bfc945498c43cf1d2b7c14ac6af1fd858f7e550f9f
exit 0
exit 0
```

`docker network inspect shopnet` exits 0 when the network exists and 1 when it doesn't, with its output thrown away (`>/dev/null 2>&1`). `||` runs the create only when the inspect failed. The first run created the network and printed its ID, and the second did nothing; both exited 0.

## Limits

From the docs: "Due to limitations set by the Linux kernel, bridge networks become unstable and inter-container communications may break when 1000 containers or more connect to a single network." The docs point to moby/moby#44973 for the details. Spread large numbers of containers over several networks.

## In Compose

Compose builds on user-defined bridges. "By default, Compose sets up a single network for your app. Each container for a service joins the default network and is both reachable by other containers on that network, and discoverable by its service name. This network uses the `bridge` driver" (from the docs, *Networking in Compose*). The network is called `<project-name>_default`. Networks of your own go under `networks:`:

```yaml
services:
  api:
    image: nginx:alpine
    networks: [backend]
networks:
  backend:
    driver: bridge
    driver_opts:
      com.docker.network.bridge.enable_icc: "true"
    ipam:
      config:
        - subnet: 10.60.0.0/24
          ip_range: 10.60.0.128/25
          gateway: 10.60.0.1
    labels:
      team: shop
```

`driver_opts` are the `-o` options, and `ipam.config` the subnet, range and gateway flags. [[compose]] covers Compose networking in full.

## Commands to remember

```command
id: net-run-cmd
question: Run `redis:alpine` in the background as `cache` on the network `shopnet`, also reachable by the alias `sessions`.
accept:
  - docker run -d --name cache --network shopnet --network-alias sessions redis:alpine
  - docker run -d --network shopnet --network-alias sessions --name cache redis:alpine
  - docker run -d --name cache --net shopnet --network-alias sessions redis:alpine
  - docker run -d --name cache --network shopnet --net-alias sessions redis:alpine
pattern: '^docker (container )?run -d (--name[ =]cache (--network|--net)[ =]shopnet (--network-alias|--net-alias)[ =]sessions|(--network|--net)[ =]shopnet (--network-alias|--net-alias)[ =]sessions --name[ =]cache) redis:alpine$'
```

```command
id: planned-net-cmd
question: Create a network `labnet` with the subnet `10.60.0.0/24` that hands out addresses only from `10.60.0.128/25`.
accept:
  - docker network create --subnet 10.60.0.0/24 --ip-range 10.60.0.128/25 labnet
  - docker network create --ip-range 10.60.0.128/25 --subnet 10.60.0.0/24 labnet
  - docker network create --subnet=10.60.0.0/24 --ip-range=10.60.0.128/25 labnet
  - docker network create -d bridge --subnet 10.60.0.0/24 --ip-range 10.60.0.128/25 labnet
pattern: '^docker network create( (-d|--driver)[ =]bridge)?( --subnet[ =]10\.60\.0\.0/24 --ip-range[ =]10\.60\.0\.128/25| --ip-range[ =]10\.60\.0\.128/25 --subnet[ =]10\.60\.0\.0/24) labnet$'
```

```command
id: prune-keep-cmd
question: Remove every unused network that does not have the label `keep`, without being asked to confirm.
accept:
  - docker network prune -f --filter label!=keep
  - docker network prune --force --filter label!=keep
  - docker network prune --filter label!=keep -f
  - docker network prune -f --filter "label!=keep"
  - docker network prune -f --filter 'label!=keep'
pattern: '^docker network prune( (-f|--force) --filter[ =](label!=keep|"label!=keep"|''label!=keep'')| --filter[ =](label!=keep|"label!=keep"|''label!=keep'') (-f|--force))$'
```

```mistakes
- **Staying on the default bridge** and writing container addresses into configuration, when one `docker network create` gives you names. Addresses change when containers restart; names follow them.
- **Expecting a container on another network to resolve the name** or reach the address. Names and traffic stay within a network; connect the container to it.
- **Publishing ports so that containers can talk.** On a shared network they already reach every port; `-p` is for clients outside it.
- **Choosing a subnet by hand that the LAN or a VPN uses.** Docker checks the subnets it picks, not the ones you give, and the new route hides that part of the network from the host.
- **Misspelling an `-o` key.** It is stored and ignored. Check the behaviour after creating the network.
- **Expecting to change a network's options later.** There is no `docker network update`; remove the network and create it again.
- **Combining `-f type=custom` and `-f type=builtin`.** The result is random.
- **Pruning networks that stopped containers still need.** They fail to start until you disconnect and connect them again.
- **Leaving `Created` containers behind** after `docker run` fails with `Address already in use`. They keep their names taken.
- **Scripts that run `docker network create` unconditionally**, and fail the second time.
```

## Practice

```task
id: appnet
title: Names and aliases
goal: |
  Create a network `appnet`. Run `httpd:alpine` on it in the background as `api`, also reachable by the alias `backend`.
checks:
  - name: backend answers on appnet
    run: docker run --rm --network appnet busybox wget -qO- -T 3 http://backend
    match: '[\s\S]*It works![\s\S]*'
  - name: api can't be reached from the default bridge
    run: docker run --rm busybox wget -qO- -T 2 http://$(docker inspect -f '{{.NetworkSettings.Networks.appnet.IPAddress}}' api) 2>&1 | grep -o 'timed out' | head -1
    expect: timed out
  - name: api is on appnet only
    run: docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' api
    expect: appnet
solution: |
  docker network create appnet
  docker run -d --name api --network appnet --network-alias backend httpd:alpine
```

```task
id: planned
title: An address plan
goal: |
  Create a network **labnet** with the subnet `10.60.0.0/24` and the gateway `10.60.0.1`, which hands out addresses only from `10.60.0.128/25`. On it, run `alpine` with `sleep 1d` in the background twice: as **ledger** at the fixed address `10.60.0.10`, and as **worker** with an address Docker picks.
hints:
  - "`--subnet`, `--gateway` and `--ip-range` on `docker network create`."
  - "`--ip` on `docker run` asks for a fixed address. `.10` is outside the range, so Docker never gives it to anyone else."
setup: |
  docker rm -f -v ledger worker >/dev/null 2>&1
  docker network rm labnet >/dev/null 2>&1
  true
checks:
  - name: labnet has the subnet, the range and the gateway
    run: docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}} {{.IPRange}} {{.Gateway}}{{end}}' labnet
    expect: 10.60.0.0/24 10.60.0.128/25 10.60.0.1
  - name: ledger runs at 10.60.0.10, which it asked for
    run: docker inspect -f '{{.State.Running}} {{.NetworkSettings.Networks.labnet.IPAddress}} {{.NetworkSettings.Networks.labnet.IPAMConfig.IPv4Address}}' ledger
    expect: true 10.60.0.10 10.60.0.10
  - name: worker runs with an address from the range
    run: docker inspect -f '{{.State.Running}} {{.NetworkSettings.Networks.labnet.IPAddress}}' worker
    match: 'true 10\.60\.0\.(12[89]|1[3-9][0-9]|2[0-4][0-9]|25[0-4])'
  - name: worker reaches ledger by name
    run: docker exec worker ping -c 1 -W 2 ledger | grep -o '10\.60\.0\.10' | head -1
    expect: 10.60.0.10
solution: |
  docker network create --subnet 10.60.0.0/24 --ip-range 10.60.0.128/25 --gateway 10.60.0.1 labnet
  docker run -d --name ledger --network labnet --ip 10.60.0.10 alpine sleep 1d
  docker run -d --name worker --network labnet alpine sleep 1d
```

```task
id: no-icc
title: Workers that can't reach each other
goal: |
  Create a network **workers** on which containers can't connect to each other, while their names still resolve and the node can still reach them. Run `nginx:alpine` on it in the background twice, as **w1** and **w2**.
hints:
  - "One bridge driver option, set with `-o` when the network is created, controls traffic between the containers of a network."
setup: |
  docker rm -f -v w1 w2 >/dev/null 2>&1
  docker network rm workers >/dev/null 2>&1
  true
checks:
  - name: w2 resolves w1 but can't connect to it
    run: |-
      docker exec w2 nslookup -type=a w1 2>/dev/null | grep -c '^Address: '; docker exec w2 wget -q -T 2 -O /dev/null http://w1 2>/dev/null && echo connected || echo blocked
    expect: |-
      1
      blocked
  - name: The node reaches w1
    run: curl -s -m 3 -o /dev/null -w '%{http_code}' http://$(docker inspect -f '{{.NetworkSettings.Networks.workers.IPAddress}}' w1)
    expect: "200"
  - name: Traffic between containers is turned off for the network
    run: docker network inspect -f '{{index .Options "com.docker.network.bridge.enable_icc"}}' workers
    match: 'false|False|FALSE|f|F|0'
solution: |
  docker network create -o com.docker.network.bridge.enable_icc=false workers
  docker run -d --name w1 --network workers nginx:alpine
  docker run -d --name w2 --network workers nginx:alpine
```

```task
id: revive
title: A container whose network was removed
goal: |
  The container **report** ran once on the network **reports** and exited. Since then the network was removed, and `docker start report` fails. Make `docker start report` work again, on a network called **reports**, keeping the container (the same ID).
hints:
  - "`docker start report` names the network it is missing by ID. A new network with the old name has a new ID."
  - "`docker network disconnect` and `docker network connect` work on a stopped container."
setup: |
  docker rm -f -v report >/dev/null 2>&1
  docker network rm reports >/dev/null 2>&1
  mkdir -p /home/learner/lab
  docker network create reports >/dev/null
  docker run --name report --network reports alpine echo report-done >/dev/null
  docker inspect -f '{{.Id}}' report > /home/learner/lab/.report-id
  docker network rm reports >/dev/null
checks:
  - name: report starts and runs to the end
    run: docker start -a report
    expect: report-done
  - name: It is the same container
    run: '[ "$(docker inspect -f "{{.Id}}" report)" = "$(cat /home/learner/lab/.report-id)" ] && echo same'
    expect: same
  - name: It is connected to the reports network that exists now
    run: '[ "$(docker inspect -f "{{.NetworkSettings.Networks.reports.NetworkID}}" report)" = "$(docker network inspect -f "{{.Id}}" reports)" ] && echo current'
    expect: current
solution: |
  docker network create reports
  docker network disconnect reports report
  docker network connect reports report
```

```exercise
id: shop-up
title: An idempotent start script
prompt: |
  Write `up.sh`, which starts a small shop on its own network and can be run **any number of times** without errors:

  - a network `shopnet`, created only if it does not exist
  - `catalog`: `httpd:alpine` on shopnet, reachable as `products`, **not** published
  - `storefront`: `nginx:alpine` on shopnet, published on host port **8093**

  Each run replaces the two containers. The checker runs the script twice and then looks around.
file: /home/learner/lab/m07/up.sh
lang: shell
starter: |
  #!/bin/sh
  set -e
  # start the shop on its own network
lint:
  - name: Creates the network only when missing
    match: 'docker network (inspect|ls)'
before: |
  docker rm -f catalog storefront >/dev/null 2>&1
  docker network rm shopnet >/dev/null 2>&1
  true
checks:
  - name: The script runs twice without errors
    run: sh /home/learner/lab/m07/up.sh >/dev/null 2>&1 && sh /home/learner/lab/m07/up.sh >/dev/null 2>&1 && echo twice-ok
    expect: twice-ok
  - name: storefront reaches catalog as products
    run: docker exec storefront wget -qO- -T 3 http://products
    match: '[\s\S]*It works![\s\S]*'
  - name: storefront is published on 8093, catalog is not published
    run: docker port storefront 80/tcp | grep -c '^0\.0\.0\.0:8093$'; docker port catalog | wc -l
    expect: |-
      1
      0
  - name: Both are on shopnet
    run: docker network inspect shopnet -f '{{range .Containers}}{{.Name}} {{end}}' | tr ' ' '\n' | grep . | sort | tr '\n' ' '
    expect: catalog storefront
solution: |
  #!/bin/sh
  set -e
  # start the shop on its own network
  docker network inspect shopnet >/dev/null 2>&1 || docker network create shopnet
  docker rm -f catalog storefront >/dev/null 2>&1 || true
  docker run -d --name catalog --network shopnet --network-alias products httpd:alpine
  docker run -d --name storefront --network shopnet -p 8093:80 nginx:alpine
```
