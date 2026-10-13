---
id: multiple-and-internal-networks
title: Multiple networks and internal networks
summary: "A container can sit on several networks at once, with an interface, an address and a set of names on each, and an internal network has no way out. Attach containers with repeated `--network` flags, the long syntax and `docker network connect`, predict which network gives the default route and choose it with `gw-priority`, use every option of connect and disconnect, build the front and back layout and see when a container on two networks could route between them. Then take internal networks apart: their routes, firewall rules, DNS, published ports that silently do nothing, the host services they still reach, the isolated gateway mode that closes that too, and `internal: true` in Compose."
minutes: 45
objectives:
  - Attach a container to several networks with repeated `--network` flags, the long `name=...,ip=...,alias=...` syntax and `docker network connect`, and read its interfaces, addresses and routes
  - Predict which network gives a container its default route, and choose it with `gw-priority`
  - Use every option of `docker network connect` and `disconnect` on running and stopped containers, and know the errors for host, none and the default bridge
  - Build a front and back layout, prove who reaches whom, and explain when a container on two networks could route between them
  - "Predict what an internal network blocks and what it doesn't, including published ports, host services, the isolated gateway mode and Compose's `internal: true`"
sources:
  - title: "Networking overview: connecting to multiple networks"
    url: https://docs.docker.com/engine/network/#connecting-to-multiple-networks
  - title: docker network connect
    url: https://docs.docker.com/reference/cli/docker/network/connect/
  - title: docker network disconnect
    url: https://docs.docker.com/reference/cli/docker/network/disconnect/
  - title: "docker network create: --internal"
    url: https://docs.docker.com/reference/cli/docker/network/create/#internal
  - title: "docker run: --network"
    url: https://docs.docker.com/reference/cli/docker/container/run/#network
  - title: "Port publishing and mapping: gateway modes"
    url: https://docs.docker.com/engine/network/port-publishing/
  - title: "Networking in Compose: internal networks"
    url: https://docs.docker.com/compose/how-tos/networking/
resources:
  - title: "Packet filtering and firewalls"
    url: https://docs.docker.com/engine/network/packet-filtering-firewalls/
    kind: docs
    note: "The firewall rules Docker writes to keep networks apart and internal networks sealed."
  - title: "Compose file reference: networks"
    url: https://docs.docker.com/reference/compose-file/networks/
    kind: reference
    note: "The same topology in a Compose file, with internal: true."
  - title: "Moby docker-v29.8.1: daemon/libnetwork/sandbox.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/libnetwork/sandbox.go
    kind: reference
    note: "Endpoint.Less, the order that decides which network gives a container its default route."
  - title: "Moby docker-v29.8.1: daemon/libnetwork/drivers/bridge/bridge_linux.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/libnetwork/drivers/bridge/bridge_linux.go
    kind: reference
    note: "No gateway for internal networks, the isolated gateway mode, and ports published only through the gateway endpoint."
  - title: "OWASP Docker Security Cheat Sheet"
    url: https://cheatsheetseries.owasp.org/cheatsheets/Docker_Security_Cheat_Sheet.html
    kind: guide
    note: "Network segmentation is one of its rules for limiting what a compromised container can reach."
---

## One container, several networks

A container gets one network interface per network it is on, each with an address from that network's subnet. Two networks, frontnet and backnet, were created without options, so Docker picked their subnets: `172.18.0.0/16`, then `172.20.0.0/16`, skipping the node's own LAN `172.19.0.0/16` (*User-defined bridge networks* explains why). A container on both:

```console runnable
$ docker run -d --name app --network frontnet --network backnet alpine sleep 1d >/dev/null; docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{$v.IPAddress}} {{$v.Gateway}}{{println}}{{end}}' app
backnet 172.20.0.2 172.20.0.1
frontnet 172.18.0.2 172.18.0.1
```

`docker run` takes `--network` as many times as you like. The template walks the `.NetworkSettings.Networks` map: `$k` is each network's name and `$v` its settings, here the address and the gateway, and `{{println}}` ends each line. Go templates visit a map in sorted key order, so backnet is printed first whatever the order of the flags.

Inside the container:

```console runnable
$ docker exec app ip -4 -o addr show | grep eth; docker exec app ip route
11: eth0    inet 172.20.0.2/16 brd 172.20.255.255 scope global eth0\       valid_lft forever preferred_lft forever
12: eth1    inet 172.18.0.2/16 brd 172.18.255.255 scope global eth1\       valid_lft forever preferred_lft forever
default via 172.20.0.1 dev eth0
172.18.0.0/16 dev eth1 scope link  src 172.18.0.2
172.20.0.0/16 dev eth0 scope link  src 172.20.0.2
```

- `eth0` is on backnet (`172.20.0.2`) and `eth1` on frontnet (`172.18.0.2`), although frontnet came first on the command line.
- Each network adds a route to its subnet through its own interface: `172.18.0.0/16 dev eth1` and `172.20.0.0/16 dev eth0`. Traffic to a container on either network leaves through the right interface directly.
- There is only **one** default route, `default via 172.20.0.1 dev eth0`, which is backnet's gateway. Everything that is not on one of the two subnets leaves through backnet: the registry mirror at `172.19.0.2`, the internet. Which network gets the default route is the subject of the next section.

The interface names don't follow the order of the flags at all. Six containers created the same way, each printing the address of its own `eth0`:

```console runnable
$ for i in 1 2 3 4 5 6; do docker run -d --name o$i --network frontnet --network backnet alpine sleep 1d >/dev/null; docker exec o$i ip -o -4 addr show eth0 | awk '{print $4}'; done | tr '\n' ' '; echo
172.20.0.2/16 172.18.0.3/16 172.18.0.4/16 172.18.0.5/16 172.20.0.6/16 172.18.0.7/16
```

`eth0` was on backnet (`172.20.x`) for two of them and on frontnet (`172.18.x`) for four. Scripts must not assume that `eth0` is a particular network: find the interface by its address, or ask `docker inspect` by network name.

```console runnable
$ docker exec app cat /etc/resolv.conf | grep -E '^(nameserver|search|options)'; docker exec app sysctl net.ipv4.ip_forward
nameserver 127.0.0.11
options ndots:0
net.ipv4.ip_forward = 1
```

There is still one `resolv.conf`, pointing at the embedded DNS server, which answers names from every network the container is on (*Inside the embedded DNS server* in [[advanced-networking]] shows which network wins when a name exists on two). `net.ipv4.ip_forward = 1` means the kernel in the container's namespace would forward packets from one interface to the other. That matters later, in *Is a container on two networks a router?*

### The long syntax

`--network` also takes comma-separated `key=value` fields, so each network can get its own settings. The fields, from the `docker run` reference:

| Field | Top-level flag | What it sets |
|---|---|---|
| `name` | | The network. Required |
| `alias` | `--network-alias` | An extra name on this network. Repeat it for several |
| `ip`, `ip6` | `--ip`, `--ip6` | A fixed address on this network |
| `mac-address` | `--mac-address` | The interface's MAC address |
| `link-local-ip` | `--link-local-ip` | An extra link-local address |
| `driver-opt` | `docker network connect --driver-opt` | Options for the network driver, such as per-interface sysctls |
| `gw-priority` | | Which network gives the default route (next section) |

The docs' example gives a container a fixed address on each of two networks:

```console runnable
$ docker network create --subnet 192.0.2.0/24 my-net1 >/dev/null; docker network create --subnet 192.0.3.0/24 my-net2 >/dev/null; docker run -itd --network=name=my-net1,ip=192.0.2.42 --network=name=my-net2,ip=192.0.3.42 busybox; docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}}={{$v.IPAddress}} {{end}}' $(docker ps -lq)
Unable to find image 'busybox:latest' locally
latest: Pulling from library/busybox
55d2dadd4bbc: Pulling fs layer
55d2dadd4bbc: Download complete
622159812b01: Download complete
55d2dadd4bbc: Pull complete
Digest: sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e
Status: Downloaded newer image for busybox:latest
1e94abf81ffb2525296c7725eb3115d9447dbc313f619dc787c1fa64513b908e
my-net1=192.0.2.42 my-net2=192.0.3.42
```

`busybox` wasn't on the node yet, so `docker run` pulled it first (through the node's registry mirror) and printed the progress, then the container's ID. `docker ps -lq` gives the ID of the latest container. Each network got the address asked for.

```console runnable
$ docker run -d --name app4 --network name=frontnet,alias=web1,alias=www alpine sleep 1d >/dev/null; docker inspect -f '{{json .NetworkSettings.Networks.frontnet.DNSNames}}' app4
["app4","web1","www","4e7ba82ab5a2"]
```

`alias=web1,alias=www` gave the container two extra names on frontnet. `DNSNames` lists them between the container's name and its short ID.

`driver-opt` is harder, because its value can contain commas of its own. The docs' example sets two sysctls for the container's interface on `my-net`, along with a fixed address:

```console runnable
$ docker network create --subnet 192.0.2.0/24 my-net >/dev/null; docker run -itd --network=name=my-net,\"driver-opt=com.docker.network.endpoint.sysctls=net.ipv4.conf.IFNAME.log_martians=1,net.ipv4.conf.IFNAME.forwarding=0\",ip=192.0.2.42 busybox
de36452a535d8aafa7dd0cbab417d875c4803320f2a07b985cd8d8765f863665
```

```console runnable
$ docker exec $(docker ps -lq) sh -c 'ip -4 -o addr show eth0; cat /proc/sys/net/ipv4/conf/eth0/log_martians /proc/sys/net/ipv4/conf/eth0/forwarding'
11: eth0    inet 192.0.2.42/24 brd 192.0.2.255 scope global eth0\       valid_lft forever preferred_lft forever
1
0
```

The interface's `log_martians` is 1 and its `forwarding` 0, and the address is `192.0.2.42`. Two pieces of quoting made it work:

- The CLI reads the `--network` value as CSV, like a line of a spreadsheet: a field wrapped in double quotes may contain commas. So `"driver-opt=...log_martians=1,...forwarding=0"` is one field, and `ip=192.0.2.42` the next.
- The quotes have to reach the CLI, so they are escaped for the shell as `\"`.

`IFNAME` stands for the interface's name, which Docker only knows when it connects the container. *Connecting and disconnecting* below shows what happens without the quotes, and which sysctls are allowed.

```console runnable
$ docker run -d --name mac1 --network name=my-net,mac-address=92:d0:c6:0a:29:33,link-local-ip=169.254.7.7 alpine sleep 1d >/dev/null; docker exec mac1 ip -o link show eth0 | grep -o 'link/ether [0-9a-f:]*'; docker exec mac1 ip -4 -o addr show eth0 | awk '{print $4}'
link/ether 92:d0:c6:0a:29:33
192.0.2.2/24
169.254.7.7/16
```

`mac-address` set the interface's MAC, and `link-local-ip` added `169.254.7.7/16` next to the address from the network's subnet.

```console runnable
$ docker run -d --name mac2 --network my-net --mac-address 92:d0:c6:0a:29:33 alpine sleep 1d; echo exit $?
6f0277c376aa22042fe14d954de55935c566ddfac2e794720619e322f56a522d
exit 0
```

Docker doesn't check that a MAC address is unique: mac2 started on the same network with mac1's address. As on any Ethernet, give each interface its own.

```console runnable
$ docker run -d --name app9 --network name=frontnet,nosuch=1 alpine sleep 1d; echo exit $?
invalid argument "name=frontnet,nosuch=1" for "--network" flag: invalid field key nosuch

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
exit 125
```

A field the CLI doesn't know is refused before anything is created, with exit status 125.

### Flags without the long syntax

`--network-alias`, `--ip` and the other top-level flags don't say which network they belong to. They go to the first `--network`:

```console runnable
$ docker run -d --name app5 --network frontnet --network-alias shared --network backnet alpine sleep 1d >/dev/null; docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{json $v.Aliases}}{{println}}{{end}}' app5
backnet null
frontnet ["shared"]
```

```console runnable
$ docker run -d --name app6 --network frontnet --ip 172.18.0.99 --network backnet alpine sleep 1d >/dev/null; docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{$v.IPAddress}} {{json $v.IPAMConfig}}{{println}}{{end}}' app6
backnet 172.20.0.9 null
frontnet 172.18.0.99 {"IPv4Address":"172.18.0.99"}
```

`shared` and `172.18.0.99` went to frontnet, the first network, and backnet got neither. Docker stores the first network as the container's `NetworkMode`:

```console runnable
$ docker inspect -f '{{json .HostConfig.NetworkMode}}' app5
"frontnet"
```

With several networks, use the long syntax and say which network each setting is for.

### Networks that can't be combined

```console runnable
$ docker run -d --name app7 --network frontnet --network none alpine sleep 1d; echo exit $?; docker run -d --name app8 --network frontnet --network host alpine sleep 1d; echo exit $?
docker: conflicting options: cannot attach both user-defined and non-user-defined network-modes

Run 'docker run --help' for more information
exit 125
docker: conflicting options: cannot attach both user-defined and non-user-defined network-modes

Run 'docker run --help' for more information
exit 125
```

`none` gives a container no network at all, and `host` gives it the node's own network stack instead of an interface. Neither can be combined with another network, so `docker run` refuses with exit status 125. The default bridge can't be combined with your own networks on the command line either:

```console runnable
$ docker run -d --name both --network appnet --network bridge alpine sleep 1d; docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}}={{$v.IPAddress}} {{end}}' both
docker: conflicting options: cannot attach both user-defined and non-user-defined network-modes

Run 'docker run --help' for more information

error: no such object: both
```

`docker run` failed in the CLI, so no container named both exists and `docker inspect` found nothing. As you will see below, `docker network connect` can still add the default bridge to a running container.

```quiz
id: eth-order
question: "A container is started with `--network frontnet --network backnet`. Which network is its `eth0` on?"
options:
  - frontnet, because it comes first
  - backnet, because networks are sorted by name
  - text: Either; it changes from one container to the next
    correct: true
  - Neither; the first interface is always `eth1`
explain: "Six containers created the same way had `eth0` on backnet twice and on frontnet four times. Find an interface by its address, or ask `docker inspect` by network name."
```

```quiz
id: toplevel-alias
question: "`docker run --network frontnet --network-alias shared --network backnet ...`. Where does the alias `shared` apply?"
options:
  - On both networks
  - text: On frontnet only, the first `--network`
    correct: true
  - On backnet only, the network named closest to it
  - Nowhere; the run fails
explain: "Top-level `--network-alias`, `--ip` and similar flags apply to the first network. Use `--network name=backnet,alias=shared` to put the alias on another network."
```

## Which network gives the default route

The networking overview says: "The default gateway is selected by Docker, and may change whenever a container's network connections change" (from the docs). Here it is changing. app is on frontnet and backnet, with the default route through backnet; then a third network, anet, is connected and disconnected:

```console runnable
$ docker network create anet >/dev/null; docker network connect anet app; docker exec app ip route | head -1; docker network disconnect anet app; docker exec app ip route | head -1
default via 172.21.0.1 dev eth2
default via 172.20.0.1 dev eth0
```

Connecting anet moved the default route to anet's gateway on `eth2`; disconnecting it moved it back. While anet was connected, traffic to the outside left through it. Starting with the flags in the other order changes nothing:

```console runnable
$ docker run -d --name app2 --network backnet --network frontnet alpine sleep 1d >/dev/null; docker exec app2 ip route | head -1; docker exec app2 ip -4 -o addr show | grep eth
default via 172.20.0.1 dev eth1
11: eth0    inet 172.18.0.3/16 brd 172.18.255.255 scope global eth0\       valid_lft forever preferred_lft forever
12: eth1    inet 172.20.0.3/16 brd 172.20.255.255 scope global eth1\       valid_lft forever preferred_lft forever
```

app2 also got backnet's gateway, on `eth1` this time. Docker sorts a container's network connections, its **endpoints**, and the first one gives the default route (from the source, `daemon/libnetwork/sandbox.go`):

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

The comment lists the order, one level after the other, and each level only counts when the levels before it are equal:

| Level | Comes first | Here |
|---|---|---|
| `prio` | The higher `gw-priority` | 0 everywhere, so a tie |
| `gw` | An endpoint that is not on `docker_gwbridge`, the gateway network of swarm services | None is, a tie |
| `internal` | An endpoint on a network that is not internal | None is internal, a tie |
| `hasGw` | An endpoint with both an IPv4 and an IPv6 gateway, then one with either, then none | All have an IPv4 gateway only, a tie |
| `name` | The network whose **name** sorts first | `anet` < `backnet` < `frontnet` |

So without priorities, the network with the alphabetically first name wins: anet beat backnet, and backnet beat frontnet. The order of the flags never counts, and naming a network to win the default route is a bad way to choose it. Use `gw-priority`.

### gw-priority

"The default `gw-priority` is `0` and the gateway in the network with the highest priority is the default gateway. So, when a network should always be the default gateway, it is enough to set its `gw-priority` to `1`" (from the docs).

```console runnable
$ docker run -d --name app3 --network name=frontnet,gw-priority=1 --network backnet alpine sleep 1d >/dev/null; docker exec app3 ip route | head -1; docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}}={{$v.GwPriority}} {{end}}' app3
default via 172.18.0.1 dev eth1
backnet=0 frontnet=1
```

`gw-priority=1` on frontnet made frontnet's gateway the default, although backnet sorts first by name. `GwPriority` is stored per network. `docker network connect` takes `--gw-priority` too:

```console runnable
$ docker network connect --gw-priority 5 anet app3; docker exec app3 ip route | head -1; docker network disconnect anet app3; docker exec app3 ip route | head -1
default via 172.21.0.1 dev eth2
default via 172.18.0.1 dev eth1
```

anet with priority 5 beat frontnet's 1 and took over the default route; after the disconnect frontnet had it again.

```console runnable
$ docker network connect --gw-priority -1 anet app3; docker exec app3 ip route | head -1
default via 172.18.0.1 dev eth1
```

A negative priority puts a network after all the others: anet came back with `-1` and frontnet kept the default route. That is the way to attach a network that must never become the default gateway, whatever its name.

```quiz
id: default-route
question: "A container is on networks `web` and `api`, both ordinary bridges with IPv4 only and no `gw-priority`. Which gateway is its default route?"
options:
  - "`web`'s, if `--network web` came first"
  - text: "`api`'s, because `api` sorts first by name"
    correct: true
  - "The one Docker picks at random"
  - "Neither; a container on two networks has no default route"
explain: "With equal priorities and gateways, the endpoints are sorted by network name. Set `gw-priority` to choose."
```

```command
id: gw-priority-cmd
question: Run `alpine` with `sleep 1d` in the background as `app`, on `frontnet` and `backnet`, with its default route through `frontnet` whatever the names.
accept:
  - docker run -d --name app --network name=frontnet,gw-priority=1 --network backnet alpine sleep 1d
  - docker run -d --name app --network backnet --network name=frontnet,gw-priority=1 alpine sleep 1d
  - docker run -d --name app --network name=backnet,gw-priority=-1 --network frontnet alpine sleep 1d
pattern: '^docker (container )?run -d --name[ =]app (--network[ =]name=frontnet,gw-priority=[1-9][0-9]* --network[ =]backnet|--network[ =]backnet --network[ =]name=frontnet,gw-priority=[1-9][0-9]*|--network[ =]name=backnet,gw-priority=-[1-9][0-9]* --network[ =]frontnet|--network[ =]frontnet --network[ =]name=backnet,gw-priority=-[1-9][0-9]*) alpine sleep 1d$'
```

## Connecting and disconnecting

`docker network connect NETWORK CONTAINER` adds a network to an existing container, and `docker network disconnect NETWORK CONTAINER` removes one, both without restarting it. The options of `connect`, from its reference:

| Option | What it does |
|---|---|
| `--alias` | An extra name on this network. Repeat it for several |
| `--ip`, `--ip6` | A fixed address on this network |
| `--gw-priority` | The priority for the default route, as above |
| `--driver-opt` | Options for the driver, such as per-interface sysctls |
| `--link-local-ip` | An extra link-local address |
| `--link` | A legacy link (see *The default bridge network*) |

For the examples: appnet (subnet picked by Docker, `172.18.0.0/16`), planned (`10.70.0.0/24`, range `10.70.0.128/25`), c1, an Alpine container on the default bridge, and api, nginx on appnet.

```console runnable
$ docker network connect --alias db --alias mysql appnet c1; docker inspect -f '{{json .NetworkSettings.Networks.appnet.Aliases}} {{json .NetworkSettings.Networks.appnet.DNSNames}}' c1
["db","mysql"] ["c1","db","mysql","be6556121a40"]
```

```console runnable
$ docker exec api nslookup -type=a mysql 2>&1 | tail -2
Address: 172.18.0.3
```

c1 joined appnet with two aliases, and api, already on appnet, resolved `mysql` to c1's new address.

```console runnable
$ docker network connect --ip 10.70.0.10 planned c1; docker exec c1 ip -4 -o addr show | awk '{print $2, $4}'
lo 127.0.0.1/8
eth0 172.17.0.2/16
eth1 172.18.0.3/16
eth2 10.70.0.10/24
```

`--ip` gave c1 `10.70.0.10` on planned, outside the range so nothing else gets it. c1 now has three interfaces: `eth0` on the default bridge, where it started, `eth1` on appnet and `eth2` on planned.

### Errors

```console runnable
$ docker network connect appnet c1; echo exit $?
Error response from daemon: endpoint with name c1 already exists in network appnet
exit 1
```

A container connects to a network once. To change its aliases or address there, disconnect and connect again.

```console runnable
$ docker network disconnect planned api; echo exit $?
Error response from daemon: container f67c56db17dc995fac5232f13558d9462946877e9da218eaa06e1570e422ebb1 is not connected to network planned
exit 1
```

```console runnable
$ docker network connect --alias web bridge api; echo exit $?
Error response from daemon: invalid endpoint settings:
network-scoped aliases are only supported for user-defined networks
exit 1
```

Aliases need the embedded DNS server, which the default bridge doesn't have. Without the alias, api can join the default bridge:

```console runnable
$ docker network connect bridge api; docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}}={{$v.IPAddress}} {{end}}' api
appnet=172.18.0.2 bridge=172.17.0.3
```

So a running container can have the default bridge next to its own networks, even though `docker run` refuses to start one that way.

```console runnable
$ docker network connect host c1; echo exit $?; docker network connect none c1; echo exit $?
Error response from daemon: cannot connect container to host network - container must be created in host network mode
exit 1
Error response from daemon: container cannot be connected to multiple networks with one of the networks in private (none) mode
exit 1
```

```console runnable
$ docker run -d --name h1 --network host alpine sleep 1d >/dev/null; docker network connect appnet h1; echo exit $?; docker network disconnect host h1; echo exit $?
Error response from daemon: container sharing network namespace with another container or host cannot be connected to any other network
exit 1
Error response from daemon: cannot disconnect container from host network - container was created in host network mode
exit 1
```

```console runnable
$ docker run -d --name n1 --network none alpine sleep 1d >/dev/null; docker network connect appnet n1; echo exit $?
Error response from daemon: container cannot be connected to multiple networks with one of the networks in private (none) mode
exit 1
```

`host` and `none` work only as the one network a container is created with. A container on another network can't join them, and a container created on them can't join anything else or leave. The messages differ, but the rule is the same as for `docker run`. *Host, none and container networking* covers both modes.

### Leaving every network

```console runnable
$ docker network disconnect bridge c1; docker network disconnect appnet c1; docker network disconnect planned c1; docker exec c1 ip -o link | awk '{print $2}' | grep -v NONE; docker inspect -f '{{.State.Status}} {{json .NetworkSettings.Networks}}' c1
lo:
running {}
```

c1 left all three networks and kept running, with only the loopback interface `lo`. `Networks` is an empty map.

```console runnable
$ docker restart -t 0 c1 >/dev/null; docker inspect -f '{{.State.Status}} {{json .NetworkSettings.Networks}}' c1; docker exec c1 ip -o link | awk '{print $2}' | grep -v NONE
running {}
lo:
```

A restart doesn't bring anything back: the networks c1 started with are gone from its configuration. It stays a container without a network until you connect it again:

```console runnable
$ docker network connect appnet c1; docker exec c1 ip -4 -o addr show | awk '{print $2, $4}'
lo 127.0.0.1/8
eth0 172.18.0.3/16
```

It got appnet back, as `eth0` this time, with the same address as before, `172.18.0.3`, simply because it was still free.

### Stopped containers

The `docker network disconnect` reference says "The container must be running to disconnect it from the network" (from the docs). That isn't true on Docker 29 (see *A stopped container loses its network* in the previous lesson), and neither direction needs a running container:

```console runnable
$ docker stop -t 0 c1 >/dev/null; docker network connect --ip 10.70.0.20 planned c1; docker inspect -f '{{.State.Status}} {{range $k, $v := .NetworkSettings.Networks}}{{$k}}=[{{$v.IPAddress}}] {{end}}' c1
exited appnet=[invalid IP] planned=[invalid IP]
```

c1 is stopped and joined planned all the same. Its `IPAddress` on both networks is `invalid IP`: the template prints Go's empty address value, because a stopped container holds no addresses. The connection is stored and made when the container starts:

```console runnable
$ docker start c1 >/dev/null; docker inspect -f '{{.State.Status}} {{range $k, $v := .NetworkSettings.Networks}}{{$k}}=[{{$v.IPAddress}}] {{end}}' c1
running appnet=[172.18.0.3] planned=[10.70.0.20]
```

### -f

`-f` (`--force`) on `disconnect`:

```console runnable
$ docker network disconnect appnet ghost; echo exit $?; docker network disconnect -f appnet ghost; echo exit $?
Error response from daemon: No such container: ghost
exit 1
Error response from daemon: endpoint ghost not found
exit 1
```

```console runnable
$ docker network disconnect -f appnet c1; echo exit $?; docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' c1
exit 0
planned
```

Without `-f`, a container that doesn't exist is `No such container`. With `-f`, the daemon goes on to look for an endpoint of that name on the network and delete it (from the source, `daemon/network.go` and `daemon/container_operations.go`):

```go
func (daemon *Daemon) DisconnectContainerFromNetwork(containerName string, networkName string, force bool) error {
	ctr, err := daemon.GetContainer(containerName)
	if err != nil {
		if force {
			return daemon.ForceEndpointDelete(containerName, networkName)
		}
		return err
	}
	return daemon.DisconnectFromNetwork(context.TODO(), ctr, networkName, force)
```

```go
// ForceEndpointDelete deletes an endpoint from a network forcefully
func (daemon *Daemon) ForceEndpointDelete(name string, networkName string) error {
	n, err := daemon.FindNetwork(networkName)
	if err != nil {
		return err
	}

	ep, err := n.EndpointByName(name)
	if err != nil {
		return err
	}
	return ep.Delete(context.TODO(), true)
}
```

That cleans up a connection left behind by a container that no longer exists. Here there was none, so `endpoint ghost not found`. On a container that exists, `-f` disconnected it like a plain `disconnect`.

### Per-interface sysctls

"`sysctl` settings that start with `net.ipv4.` and `net.ipv6.` can be set per-interface using `--driver-opt` label `com.docker.network.endpoint.sysctls`. The name of the interface must be replaced by `IFNAME`" (from the docs, `docker network connect` reference). A sysnet network was added for these:

```console runnable
$ docker network connect --driver-opt com.docker.network.endpoint.sysctls=net.ipv4.conf.IFNAME.log_martians=1 sysnet api; docker exec api sh -c 'for f in /proc/sys/net/ipv4/conf/eth*/log_martians; do echo $f $(cat $f); done'
/proc/sys/net/ipv4/conf/eth0/log_martians 0
/proc/sys/net/ipv4/conf/eth1/log_martians 0
/proc/sys/net/ipv4/conf/eth2/log_martians 1
```

```console runnable
$ docker inspect -f '{{json .NetworkSettings.Networks.sysnet.DriverOpts}}' api
{"com.docker.network.endpoint.sysctls":"net.ipv4.conf.IFNAME.log_martians=1"}
```

Only the new interface, `eth2`, got `log_martians` = 1 (log packets with impossible source addresses). The option is stored with the connection in `DriverOpts`.

Two sysctls in one option need the CSV quoting from before. The reference's own example:

```console runnable
$ docker run -d --name c2 --network appnet alpine sleep 1d >/dev/null; docker network connect --driver-opt=\"com.docker.network.endpoint.sysctls=net.ipv4.conf.IFNAME.log_martians=1,net.ipv4.conf.IFNAME.forwarding=0\" sysnet c2; docker inspect -f '{{json .NetworkSettings.Networks.sysnet.DriverOpts}}' c2
{"com.docker.network.endpoint.sysctls":"net.ipv4.conf.IFNAME.log_martians=1,net.ipv4.conf.IFNAME.forwarding=0"}
```

```console runnable
$ docker exec c2 sh -c 'for f in /proc/sys/net/ipv4/conf/eth*/log_martians /proc/sys/net/ipv4/conf/eth*/forwarding; do echo $f $(cat $f); done'
/proc/sys/net/ipv4/conf/eth0/log_martians 0
/proc/sys/net/ipv4/conf/eth1/log_martians 1
/proc/sys/net/ipv4/conf/eth0/forwarding 1
/proc/sys/net/ipv4/conf/eth1/forwarding 0
```

The escaped quotes kept the comma inside one option, and c2's new `eth1` got both settings: `log_martians` 1 and `forwarding` 0, while `eth0` kept the defaults. Without the quotes:

```console runnable
$ docker run -d --name c3 --network appnet alpine sleep 1d >/dev/null; docker network connect --driver-opt com.docker.network.endpoint.sysctls=net.ipv4.conf.IFNAME.log_martians=1,net.ipv4.conf.IFNAME.forwarding=0 sysnet c3; echo exit $?; docker inspect -f '{{json .NetworkSettings.Networks.sysnet.DriverOpts}}' c3
exit 0
{"com.docker.network.endpoint.sysctls":"net.ipv4.conf.IFNAME.log_martians=1","net.ipv4.conf.IFNAME.forwarding":"0"}
```

```console runnable
$ docker exec c3 sh -c 'for f in /proc/sys/net/ipv4/conf/eth*/forwarding; do echo $f $(cat $f); done'
/proc/sys/net/ipv4/conf/eth0/forwarding 1
/proc/sys/net/ipv4/conf/eth1/forwarding 1
```

The CLI split the value at the comma into two options. The first set `log_martians`. The second became an option of its own whose key is `net.ipv4.conf.IFNAME.forwarding`, which the bridge driver ignored, so `forwarding` stayed 1 and nothing complained.

```console runnable
$ docker run -d --name c4 --network appnet alpine sleep 1d >/dev/null; docker network connect --driver-opt com.docker.network.endpoint.sysctls=net.ipv4.ip_forward=0 sysnet c4; echo exit $?
Error response from daemon: invalid endpoint settings:
unrecognised network interface sysctl 'net.ipv4.ip_forward=0'; represent 'net.X.Y.ethN.Z=V' as 'net.X.Y.IFNAME.Z=V', 'X' must be 'ipv4', 'ipv6' or 'mpls'
exit 1
```

```console runnable
$ docker network connect --driver-opt com.docker.network.endpoint.sysctls=net.core.somaxconn=10 sysnet c4; echo exit $?
Error response from daemon: invalid endpoint settings:
unrecognised network interface sysctl 'net.core.somaxconn=10'; represent 'net.X.Y.ethN.Z=V' as 'net.X.Y.IFNAME.Z=V', 'X' must be 'ipv4', 'ipv6' or 'mpls'
exit 1
```

Only per-interface settings are accepted: the name must have the form `net.X.Y.IFNAME.Z`, with `X` being `ipv4`, `ipv6` or `mpls`. `net.ipv4.ip_forward` and `net.core.somaxconn` are not per interface, so they belong in `docker run --sysctl`, which sets them for the container's whole network namespace (the router example below uses it).

### Link-local addresses

```console runnable
$ docker network connect --link-local-ip 169.254.10.10 sysnet c4; echo exit $?; docker exec c4 ip -4 -o addr show | awk '{print $2, $4}'; docker inspect -f '{{json .NetworkSettings.Networks.sysnet.IPAMConfig}}' c4
exit 0
lo 127.0.0.1/8
eth0 172.18.0.5/16
eth1 172.20.0.5/16
eth1 169.254.10.10/16
{"LinkLocalIPs":["169.254.10.10"]}
```

`--link-local-ip 169.254.10.10` added the address to the new interface `eth1`, next to its address from the subnet, and `IPAMConfig` records it in `LinkLocalIPs`. Link-local addresses (`169.254.0.0/16` for IPv4, `fe80::/10` for IPv6) are only valid on the network segment itself; routers never forward them.

```quiz
id: connect-stopped
question: "`app` is stopped. What does `docker network connect --ip 10.70.0.20 planned app` do?"
options:
  - Fails, because the container must be running
  - Starts the container to connect it
  - text: Stores the connection; the interface and the address appear when the container starts
    correct: true
  - Connects it at once and gives it the address while stopped
explain: "A stopped container holds no addresses, so `IPAddress` reads `invalid IP` until it starts. Disconnecting a stopped container works too, whatever the reference says."
```

```quiz
id: sysctl-comma
question: "`docker network connect --driver-opt com.docker.network.endpoint.sysctls=net.ipv4.conf.IFNAME.log_martians=1,net.ipv4.conf.IFNAME.forwarding=0 net1 app` succeeds. Which sysctls are set?"
options:
  - Both
  - text: Only `log_martians`; the CLI split the value at the comma
    correct: true
  - Neither; the command fails
  - Only `forwarding`
explain: "The value is read as CSV. Wrap the whole option in double quotes, escaped for the shell, so the comma stays inside it."
```

## The front and back layout

"A frontend container may be connected to a bridge network with external access, and a `--internal` network to communicate with containers running backend services that do not need external network access" (from the docs, *Networking overview*). The classic three tiers: web on frontnet, db on an internal backnet, and app on both.

```diagram multi-network
```

```console runnable
$ docker network create --subnet 10.81.0.0/24 frontnet >/dev/null; docker network create --internal --subnet 10.82.0.0/24 backnet >/dev/null; docker run -d --name db --network backnet redis:alpine >/dev/null; docker run -d --name app --network frontnet alpine sleep 1d >/dev/null; docker network connect backnet app; docker run -d --name web --network frontnet nginx:alpine >/dev/null
```

```console runnable
$ docker network inspect -f '{{.Name}}: {{range .Containers}}{{.Name}}={{.IPv4Address}} {{end}}' frontnet backnet
frontnet: web=10.81.0.3/24 app=10.81.0.2/24
backnet: db=10.82.0.2/24 app=10.82.0.3/24
```

frontnet holds web and app, backnet holds db and app. app has an address on each: `10.81.0.2` and `10.82.0.3`.

```console runnable
$ docker exec web nslookup -type=a app 2>&1 | tail -2; docker exec db nslookup -type=a app 2>&1 | tail -2
Address: 10.81.0.2

Address: 10.82.0.3
```

The name `app` resolves to a different address depending on who asks: web, on frontnet, gets app's frontnet address, and db gets its backnet address. The embedded DNS server answers each container with the address on a network they share.

```console runnable
$ docker exec app ip route; docker exec app nc -z -v -w 2 db 6379; docker exec app nc -z -v -w 2 web 80
default via 10.81.0.1 dev eth0
10.81.0.0/24 dev eth0 scope link  src 10.81.0.2
10.82.0.0/24 dev eth1 scope link  src 10.82.0.3
db (10.82.0.2:6379) open
web (10.81.0.3:80) open
```

app's default route goes through frontnet, the only network with a gateway (an internal network doesn't give one; more on that below), and it reaches db on 6379 and web on 80 by name.

```console runnable
$ docker exec web nc -z -v -w 2 db 6379; echo exit $?
nc: bad address 'db'
exit 1
```

By address, with the counters of Docker's rules for internal networks. The firewall is root's, so `iptables` runs with `sudo`:

```console runnable
$ sudo iptables -Z DOCKER-INTERNAL; docker exec web nc -z -v -w 2 10.82.0.2 6379; echo exit $?; sudo iptables -L DOCKER-INTERNAL -v -n | grep 10.82
nc: 10.82.0.2 (10.82.0.2:6379): Operation timed out
exit 1
    2   120 DROP       all  --  *      br-45a508febcec !10.82.0.0/24         0.0.0.0/0
    0     0 DROP       all  --  br-45a508febcec *       0.0.0.0/0           !10.82.0.0/24
```

web can't even resolve `db`, which isn't on any of its networks. By address, the connection timed out, and the counters show where: the first rule of `DOCKER-INTERNAL` dropped two packets, the SYN and one retry, because they were headed into backnet's bridge from outside its subnet. If an attacker takes over web, the database is not one hop away; that is the most common reason to use more than one network.

```console runnable
$ docker exec app wget -qO- -T 3 http://172.19.0.2:5000/v2/; echo; docker exec db wget -qO- -T 2 http://172.19.0.2:5000/v2/; echo exit $?
{}
wget: can't connect to remote host (172.19.0.2): Network unreachable
exit 1
```

```console runnable
$ docker exec web wget -qO- -T 3 http://172.19.0.2:5000/v2/; echo
{}
```

app reaches the mirror through frontnet. db can't: `Network unreachable`, with no default route to try. web reaches it too, as frontnet is an ordinary network.

```quiz
id: web-to-db
question: In the layout above, what happens when web runs `nc -z db 6379`?
options:
  - It connects through app, which is on both networks
  - text: "It fails with `bad address 'db'`: db is on no network web is on"
    correct: true
  - It works; all containers share one DNS server
  - It works after publishing 6379
explain: "Names resolve only on shared networks, and by address the firewall rules for the internal network drop the packets."
```

```quiz
id: internal-egress
question: "app is on frontnet and the internal backnet. Can app reach the internet?"
options:
  - No, an internal network cuts off the whole container
  - text: Yes, through frontnet; only backnet has no way out
    correct: true
  - Only with `-p`
  - Only through db
explain: "The internal network gives app no gateway, so its default route comes from frontnet."
```

## Is a container on two networks a router?

app has `ip_forward = 1`, so its kernel would pass packets from one interface to the other. Could web use app as a router to db? For this test the networks get fixed subnets and addresses, backnet is **not** internal, and web and db get `NET_ADMIN` so they can add routes:

```bash runnable
docker network create --subnet 10.81.0.0/24 frontnet
docker network create --subnet 10.82.0.0/24 backnet
docker run -d --name db --network name=backnet,ip=10.82.0.2 --cap-add NET_ADMIN nginx:alpine
docker run -d --name app --network name=frontnet,ip=10.81.0.10 --network name=backnet,ip=10.82.0.10 alpine sleep 1d
docker run -d --name web --network name=frontnet,ip=10.81.0.2 --cap-add NET_ADMIN alpine sleep 1d
```

```console runnable
$ docker exec web wget -qO- -T 2 http://db; docker exec web ip route
wget: bad address 'db'
default via 10.81.0.1 dev eth0
10.81.0.0/24 dev eth0 scope link  src 10.81.0.2
```

```console runnable
$ docker exec web wget -qO- -T 2 http://10.82.0.2; echo exit $?
wget: download timed out
exit 1
```

No name, and by address web sends to its default gateway on the node, where Docker's rules keep the networks apart (*Isolation from other networks* in the previous lesson).

```console runnable
$ docker exec app sysctl net.ipv4.ip_forward net.ipv4.conf.all.forwarding
net.ipv4.ip_forward = 1
net.ipv4.conf.all.forwarding = 1
```

```console runnable
$ docker exec web ip route add 10.82.0.0/24 via 10.81.0.10; docker exec db ip route add 10.81.0.0/24 via 10.82.0.10; docker exec web ip route; docker exec db ip route
default via 10.81.0.1 dev eth0
10.81.0.0/24 dev eth0 scope link  src 10.81.0.2
10.82.0.0/24 via 10.81.0.10 dev eth0
default via 10.82.0.1 dev eth0
10.81.0.0/24 via 10.82.0.10 dev eth0
10.82.0.0/24 dev eth0 scope link  src 10.82.0.2
```

`all.forwarding` is the same switch as `ip_forward`. web now sends traffic for backnet to app's frontnet address, and db sends its answers for frontnet to app's backnet address.

```console runnable
$ sudo iptables -t raw -Z PREROUTING; docker exec web wget -qO- -T 2 http://10.82.0.2; echo exit $?; sudo iptables -t raw -L PREROUTING -v -n | grep 10.82.0.2
wget: download timed out
exit 1
    2   120 DROP       all  --  !br-c9cfe7e54c17 *       0.0.0.0/0            10.82.0.2
```

Still blocked, and the counter shows who did it: the raw table's rule for db's address, `! -i br-c9cfe7e54c17 ... 10.82.0.2 DROP`, which drops anything addressed to db that didn't arrive on backnet's bridge. The packet from web to app travels inside **frontnet's** bridge (to app's MAC address, with db's IP address), and the rule saw it there.

Why does a firewall rule see a packet that only crosses a bridge, without being routed? Because of this:

```console runnable
$ sysctl net.bridge.bridge-nf-call-iptables
net.bridge.bridge-nf-call-iptables = 1
```

`net.bridge.bridge-nf-call-iptables = 1` makes the kernel pass packets crossing a Linux bridge through iptables as well. On the node it is on, and this experiment turns it off for a moment:

```console runnable
$ sudo sysctl -w net.bridge.bridge-nf-call-iptables=0; docker exec web wget -qO- -T 2 http://10.82.0.2 | grep -o '<title>.*</title>'
net.bridge.bridge-nf-call-iptables = 0
<title>Welcome to nginx!</title>
```

```console runnable
$ docker logs db 2>/dev/null | tail -1 | cut -d' ' -f1-7
10.81.0.2 - - [01/Oct/2026:11:03:18 +0000] "GET /
```

Now web got db's page, and nginx's log shows the client as `10.81.0.2`, web's own address: app forwarded the packets unchanged. (The sandbox node keeps this setting in its own network namespace, so the change affected only the node.) With forwarding switched off inside app, the same route fails again:

```console runnable
$ docker rm -f app >/dev/null; docker run -d --name app --network name=frontnet,ip=10.81.0.10 --network name=backnet,ip=10.82.0.10 --sysctl net.ipv4.ip_forward=0 alpine sleep 1d >/dev/null; docker exec app sysctl net.ipv4.ip_forward; docker exec web wget -qO- -T 2 http://10.82.0.2; echo exit $?
net.ipv4.ip_forward = 0
wget: download timed out
exit 1
```

`--sysctl net.ipv4.ip_forward=0` set the switch in app's namespace when the container started, and app dropped what it was asked to forward. The setting went back to 1 afterwards:

```console runnable
$ sudo sysctl -w net.bridge.bridge-nf-call-iptables=1
net.bridge.bridge-nf-call-iptables = 1
```

The lessons:

- Docker doesn't make a container on two networks a router: neighbours would need routes through it, which takes `NET_ADMIN` or their own configuration, and Docker's raw rules drop such traffic while `bridge-nf-call-iptables` is 1.
- A container on two networks is still the bridge between them for whoever controls it. Anyone who takes over app can talk to db directly, with no routing needed. Put on both networks only the containers that need both.
- `--sysctl net.ipv4.ip_forward=0` on such a container removes one more way through.

```quiz
id: router
question: "app is on frontnet and backnet with `ip_forward = 1`, and web on frontnet has a route to backnet via app. On this node, why can't web reach db?"
options:
  - Containers can't have routes
  - text: "Docker's raw-table rule drops packets addressed to db that arrive on a bridge other than backnet's, and bridged packets pass through iptables"
    correct: true
  - app has forwarding switched off by default
  - db doesn't answer clients from other subnets
explain: "With `bridge-nf-call-iptables` set to 0, the same route worked, and db saw web's own address. Docker's isolation counts on bridged packets going through iptables."
```

## Internal networks

From the `docker network create` reference: "Containers on an internal network may communicate between each other, but not with any other network, as no default route is configured and firewall rules are set up to drop all traffic to or from other networks. Communication with the gateway IP address (and thus appropriately configured host services) is possible, and the host may communicate with any container IP directly" (from the docs). Each part of that, in turn.

```console runnable
$ docker network create --internal backend
87914f7607e5f33e6b86a5e869ed69d86b6b339a142f44de9b98b972e021270e
```

```console runnable
$ docker network inspect -f '{{.Internal}} {{range .IPAM.Config}}{{.Subnet}} {{.Gateway}}{{end}}' backend; docker network ls -f name=backend --format '{{.Name}} {{.Internal}}'
true 172.18.0.0/16 172.18.0.1
backend true
```

`--internal` is the only flag. `Internal` is `true` in `docker network inspect` and `docker network ls`, and the network still has a subnet and a **gateway** address.

```console runnable
$ ip -4 -o addr show dev br-$(docker network inspect -f '{{.Id}}' backend | cut -c1-12) | awk '{print $2, $4}'; ip route | grep br-
br-87914f7607e5 172.18.0.1/16
172.18.0.0/16 dev br-87914f7607e5 proto kernel scope link src 172.18.0.1 linkdown
```

The bridge has the gateway address `172.18.0.1/16`, exactly like an ordinary network, and the node has a route to the subnet (`linkdown` until a container plugs in).

### No default route

```console runnable
$ docker run -d --name db --network backend nginx:alpine >/dev/null; docker run -d --name worker --network backend alpine sleep 1d >/dev/null; docker exec worker ip route
172.18.0.0/16 dev eth0 scope link  src 172.18.0.3
```

worker's only route is to the network's own subnet. The bridge driver hands the container its gateway only for networks that aren't internal (from the source, `daemon/libnetwork/drivers/bridge/bridge_linux.go`):

```go
	if !network.config.Internal {
		if err := jinfo.SetGateway(network.bridge.gatewayIPv4); err != nil {
			return err
		}
		if err := jinfo.SetGatewayIPv6(network.bridge.gatewayIPv6); err != nil {
			return err
		}
	}
```

```console runnable
$ docker exec worker wget -qO- -T 2 http://db | grep -o '<title>.*</title>'
<title>Welcome to nginx!</title>
```

```console runnable
$ docker exec worker wget -qO- -T 2 http://172.19.0.2:5000/v2/; echo exit $?
wget: can't connect to remote host (172.19.0.2): Network unreachable
exit 1
```

```console runnable
$ docker exec worker sh -c 'ping -c 1 -W 2 172.19.0.2 2>&1'; echo exit $?
PING 172.19.0.2 (172.19.0.2): 56 data bytes
ping: sendto: Network unreachable
exit 1
```

Containers on the network reach each other by name as usual. Anything else fails at once with `Network unreachable`: the kernel has no route to try, so not a single packet leaves (`ping` couldn't even send its one request). Compare the timeouts of blocked traffic elsewhere in this lesson, where packets left and were dropped.

### DNS

```console runnable
$ docker exec worker cat /etc/resolv.conf | grep -E '^(nameserver|search|options)'; docker exec worker nslookup -type=a db 2>&1 | tail -2
nameserver 127.0.0.11
options ndots:0
Address: 172.18.0.2
```

```console runnable
$ docker exec worker nslookup -type=a mirror.switchyard-docker 2>&1; echo exit $?
Server:		127.0.0.11
Address:	127.0.0.11:53

** server can't find mirror.switchyard-docker: SERVFAIL

exit 1
```

The embedded DNS server still answers names on the network, but a name it has to forward to the node's DNS server, `mirror.switchyard-docker`, gets `SERVFAIL`. For a container whose networks are all internal, dockerd doesn't forward queries from the node's namespace; *Inside the embedded DNS server* in [[advanced-networking]] shows the code and the ways around it.

### The node's services

The gateway address is the node's own address on this network, so services on the node are reachable. A small web server on the node, listening on every address (`0.0.0.0`) on port 7070:

```console runnable
$ cat /home/learner/lab/index.html; python3 -m http.server 7070 --directory /home/learner/lab >/dev/null 2>&1 & sleep 1; ss -ltn | grep 7070
hello-from-node
LISTEN 0      5            0.0.0.0:7070       0.0.0.0:*
```

```console runnable
$ docker exec worker wget -qO- -T 2 http://172.18.0.1:7070/
hello-from-node
```

worker reached it at `172.18.0.1`. Keep that in mind: a service on the host that listens on all addresses is reachable from an internal network. The isolated gateway mode below closes that door.

```console runnable
$ curl -s -m 3 http://$(docker inspect -f '{{.NetworkSettings.Networks.backend.IPAddress}}' db) | grep -o '<title>.*</title>'
<title>Welcome to nginx!</title>
```

And the node reaches the containers directly by address, through its route to the subnet.

### The firewall rules

```console runnable
$ sudo iptables -S DOCKER-FORWARD; sudo iptables -S DOCKER-INTERNAL
-N DOCKER-FORWARD
-A DOCKER-FORWARD -j DOCKER-CT
-A DOCKER-FORWARD -j DOCKER-INTERNAL
-A DOCKER-FORWARD -j DOCKER-BRIDGE
-A DOCKER-FORWARD -i docker0 -j ACCEPT
-A DOCKER-FORWARD -i br-87914f7607e5 -o br-87914f7607e5 -j ACCEPT
-N DOCKER-INTERNAL
-A DOCKER-INTERNAL ! -s 172.18.0.0/16 -o br-87914f7607e5 -j DROP
-A DOCKER-INTERNAL ! -d 172.18.0.0/16 -i br-87914f7607e5 -j DROP
```

`DOCKER-FORWARD` is the chain Docker's forwarding rules start from. Its second rule sends every forwarded packet through `DOCKER-INTERNAL`, which has two rules per internal network:

| Rule | Meaning |
|---|---|
| `! -s 172.18.0.0/16 -o br-87914f7607e5 -j DROP` | Drop anything going into the bridge from outside its subnet |
| `! -d 172.18.0.0/16 -i br-87914f7607e5 -j DROP` | Drop anything coming out of the bridge to outside its subnet |

The last rule of `DOCKER-FORWARD` accepts traffic between containers of the network (`-i` and `-o` the same bridge). The node's own traffic to and from the gateway address never passes through `FORWARD`, which is why both directions with the node work.

```console runnable
$ sudo iptables -t nat -S POSTROUTING | grep -E '172\.18|MASQ'
-A POSTROUTING -s 172.17.0.0/16 ! -o docker0 -j MASQUERADE
```

No `MASQUERADE` rule for `172.18.0.0/16`: only the default bridge's subnet has one at this point. Nothing from the internal network is meant to leave, so there is nothing to rewrite.

```console runnable
$ docker network create othernet >/dev/null; sudo iptables -Z DOCKER-INTERNAL; docker run --rm --network othernet busybox wget -qO- -T 2 http://172.18.0.2; echo exit $?; sudo iptables -L DOCKER-INTERNAL -v -n
wget: download timed out
exit 1
Chain DOCKER-INTERNAL (1 references)
 pkts bytes target     prot opt in     out     source               destination
    2   120 DROP       all  --  *      br-87914f7607e5 !172.18.0.0/16        0.0.0.0/0
    0     0 DROP       all  --  br-87914f7607e5 *       0.0.0.0/0           !172.18.0.0/16
```

A container on othernet, by address: timed out, and the counter of the first rule rose to 2, its SYN and one retry. The second rule stays at 0 because the SYN never got in.

### Published ports

```console runnable
$ docker run -d --name pub --network backend -p 8095:80 nginx:alpine; docker port pub; echo ports $(docker inspect -f '{{json .NetworkSettings.Ports}}' pub); curl -s -m 3 http://127.0.0.1:8095; echo exit $?
a3053c410a0133540075e7a06f8f13d09e5248eb63bd7c120ef631cd00daa091
ports {"80/tcp":null}
exit 7
```

```console runnable
$ sudo iptables -t nat -S DOCKER | grep -c 8095; sudo iptables -S DOCKER | grep -c 'dport 80 '; tail -n 4 /var/log/dockerd.log | cut -c1-200
0
0
time="2026-10-01T11:14:26.657992136Z" level=info msg="cleaning up dead shim" id=2e9079399915063d910412864d7e013580fe0e20c595a60366cc794f3b03e9b2 namespace=moby
time="2026-10-01T11:14:26.658042761Z" level=info msg="received task-delete event from containerd" container=2e9079399915063d910412864d7e013580fe0e20c595a60366cc794f3b03e9b2 module=libcontainerd namesp
time="2026-10-01T11:14:26.821566178Z" level=info msg="connecting to shim a3053c410a0133540075e7a06f8f13d09e5248eb63bd7c120ef631cd00daa091" address="unix:///run/containerd/s/149969b225b2dd8948987f49ab6
time="2026-10-01T11:14:26.865972886Z" level=info msg="sbJoin: gwep4 ''->'', gwep6 ''->''" eid=f4bee7c4ee4e ep=pub net=backend nid=87914f7607e5
```

`-p 8095:80` was accepted without a word, and nothing was published: `docker port` printed nothing, `Ports` maps `80/tcp` to `null`, curl couldn't connect to the node's `127.0.0.1:8095` (exit status 7, "failed to connect"), and there is no NAT or filter rule for it. The daemon log doesn't mention it either; its last line about pub, `sbJoin: gwep4 ''->''`, says the container has no **gateway endpoint**.

Ports are published only through the endpoint that acts as the container's gateway (from the source, `bridge_linux.go`):

```go
	// Always include rules for routed-mode port mappings - they'll be removed on Leave.
	pbmReq := portBindingMode{routed: true}
	// Act as the IPv4 gateway if explicitly selected.
	if gw4Id == eid {
		pbmReq.ipv4 = true
	}
	// Act as the IPv6 gateway if explicitly selected - or if there's no IPv6
	// gateway, but this endpoint is the IPv4 gateway (in which case, the userland
	// proxy may proxy between host v6 and container v4 addresses.)
	if gw6Id == eid || (gw6Id == "" && gw4Id == eid) {
		pbmReq.ipv6 = true
	}
```

`gw4Id` is the ID of the endpoint that gives the container its IPv4 default route. Only when that is this endpoint are the IPv4 bindings (`pbmReq.ipv4`) set up, and the IPv6 ones too when no other endpoint gives an IPv6 route, so that the proxy can carry IPv6 clients to the container's IPv4 address. (`routed` concerns networks in the routed gateway mode, covered in *How publishing works* in [[advanced-networking]].) An internal network gives no gateway, so the container has no gateway endpoint and no published ports. Connecting it to an ordinary network changes that:

```console runnable
$ docker run -d --name pub --network backend -p 8095:80 nginx:alpine >/dev/null; docker port pub; echo none-yet
none-yet
```

```console runnable
$ docker network connect othernet pub; docker port pub; curl -s -m 3 http://127.0.0.1:8095 | grep -o '<title>.*</title>'
80/tcp -> 0.0.0.0:8095
80/tcp -> [::]:8095
<title>Welcome to nginx!</title>
```

```console runnable
$ docker network disconnect othernet pub; docker port pub; echo none-again
none-again
```

The moment pub joined othernet, othernet's endpoint became its gateway and the port was published from the `-p` the container was created with, on all IPv4 addresses (`0.0.0.0`) and all IPv6 addresses (`[::]`), as the code above says. Disconnecting took it away again.

`gw-priority` can't make an internal network the gateway:

```console runnable
$ docker run -d --name prio --network name=backend,gw-priority=5 --network othernet alpine sleep 1d >/dev/null; docker exec prio ip route; docker exec prio wget -qO- -T 3 http://172.19.0.2:5000/v2/; echo exit $?
default via 172.20.0.1 dev eth1
172.18.0.0/16 dev eth0 scope link  src 172.18.0.3
172.20.0.0/16 dev eth1 scope link  src 172.20.0.2
{}exit 0
```

```console runnable
$ grep -o 'sbJoin: gwep4[^"]*" eid=[0-9a-f]* ep=prio net=[a-z]*' /var/log/dockerd.log | tail -2
sbJoin: gwep4 ''->'', gwep6 ''->''" eid=eaa3b97ed3bb ep=prio net=backend
sbJoin: gwep4 ''->'ec7c9fc2a0b5', gwep6 ''->''" eid=ec7c9fc2a0b5 ep=prio net=othernet
```

prio asked for priority 5 on backend. The daemon log shows its two joins: on backend the gateway endpoint stayed empty (`''->''`), and on othernet it became othernet's endpoint, `ec7c9fc2a0b5`. The default route is othernet's, and the mirror answered.

### With an ordinary network as well

```console runnable
$ docker network connect othernet worker; docker exec worker ip route; docker exec worker wget -qO- -T 3 http://172.19.0.2:5000/v2/; echo; docker exec worker nslookup -type=a mirror.switchyard-docker 2>&1 | tail -2
default via 172.20.0.1 dev eth1
172.18.0.0/16 dev eth0 scope link  src 172.18.0.3
172.20.0.0/16 dev eth1 scope link  src 172.20.0.2
{}
Address: 172.19.0.2
```

```console runnable
$ docker exec worker wget -qO- -T 2 http://db | grep -o '<title>.*</title>'
<title>Welcome to nginx!</title>
```

Connected to othernet, worker got a default route through it, reached the mirror, and could resolve `mirror.switchyard-docker` again, as forwarding is allowed for a container that has a gateway. db is still reachable on backend. What an internal network blocks is traffic **on that network**; a container's other networks work as usual.

```quiz
id: internal-publish
question: "`docker run -d -p 8080:80 --network backend nginx` where backend is internal. What happens?"
options:
  - The run fails because internal networks can't publish ports
  - text: "The container runs and nothing is published, without a warning"
    correct: true
  - The port is published on 127.0.0.1 only
  - The port is published, and only the node can use it
explain: "Ports are bound through the gateway endpoint, and an internal network gives none. Connect the container to an ordinary network and the port appears."
```

```quiz
id: internal-host
question: "A container on an internal network connects to the network's gateway address, where a service on the host listens on 0.0.0.0. Does it work?"
options:
  - No, internal networks block everything outside the subnet
  - text: Yes; the gateway is the host's own address, and that traffic isn't forwarded
    correct: true
  - Only if the port is published
  - Only for ping
explain: "The rules in `DOCKER-INTERNAL` are in the forwarding path. Traffic to the host itself goes to `INPUT`. Use the isolated gateway mode to remove the bridge's address."
```

### The isolated gateway mode

The gateway address lets containers on an internal network reach the node. The port publishing docs describe a mode without it: "Mode `isolated` can only be used when the network is also created with CLI flag `--internal`, or equivalent. An address is normally assigned to the bridge device in an `internal` network. So, processes on the Docker host can access the network, and containers in the network can access host services listening on that bridge address (including services listening on "any" host address, `0.0.0.0` or `::`). No address is assigned to the bridge when the network is created with gateway mode `isolated`" (from the docs).

```console runnable
$ docker network create -o com.docker.network.bridge.gateway_mode_ipv4=isolated loose; echo exit $?
Error response from daemon: gateway mode 'isolated' can only be used for an internal network
exit 1
```

```console runnable
$ docker network create --internal -o com.docker.network.bridge.gateway_mode_ipv4=isolated sealed
f523f7d805db5fc6b3eb155fe4f792a4017fce141d1c75117654c49b2eafb26f
```

The mode is the driver option `com.docker.network.bridge.gateway_mode_ipv4` (`_ipv6` for IPv6), and the daemon refuses it without `--internal` (from the source, `bridge_linux.go`):

```go
	if (config.GwModeIPv4.isolated() || config.GwModeIPv6.isolated()) && !config.Internal {
		return nil, errors.New("gateway mode 'isolated' can only be used for an internal network")
	}
```

```console runnable
$ docker network inspect -f '{{.Internal}} {{json .Options}} {{json .IPAM.Config}}' sealed
true {"com.docker.network.bridge.gateway_mode_ipv4":"isolated"} [{"Subnet":"172.18.0.0/16"}]
```

`IPAM.Config` has a subnet and **no gateway**. Docker didn't even reserve one (from the source, `bridge_linux.go`):

```go
func (d *driver) GetSkipGwAlloc(opts options.Generic) (ipv4, ipv6 bool, _ error) {
	// The network doesn't exist yet, so use a dummy id that's long enough to be
	// truncated to a short-id (12 characters) and used in the bridge device name.
	cfg, err := parseNetworkOptions("dummyNetworkId", opts)
	if err != nil {
		return false, false, err
	}
	// An isolated network should not have a gateway. Also, cfg.InhibitIPv4 means no
	// gateway address will be assigned to the bridge. So, if the network is also
	// cfg.Internal, there will not be a default route to use the gateway address.
	ipv4 = cfg.GwModeIPv4.isolated() || (cfg.InhibitIPv4 && cfg.Internal)
	ipv6 = cfg.GwModeIPv6.isolated()
	return ipv4, ipv6, nil
}
```

`GetSkipGwAlloc` tells the address allocator to skip the gateway for an isolated network, and also for an internal network created with `inhibit_ipv4` (*Driver options* in the previous lesson), whose gateway nobody could use either.

```console runnable
$ br=br-$(docker network inspect -f '{{.Id}}' sealed | cut -c1-12); ip -4 -o addr show dev $br | wc -l; ip route | grep -c $br; ip -o link show $br | grep -o 'state [A-Z]*'
0
0
state DOWN
```

On the node: no IPv4 address on the bridge (`wc -l` counted 0 lines), no route to the subnet, and the bridge is `DOWN` while no container is plugged in.

```console runnable
$ docker run -d --name s1 --network sealed nginx:alpine >/dev/null; docker run -d --name s2 --network sealed alpine sleep 1d >/dev/null; docker exec s2 ip route; docker exec s2 wget -qO- -T 2 http://s1 | grep -o '<title>.*</title>'
172.18.0.0/16 dev eth0 scope link  src 172.18.0.2
<title>Welcome to nginx!</title>
```

```console runnable
$ docker inspect -f '{{.Name}} {{.NetworkSettings.Networks.sealed.IPAddress}} gateway={{.NetworkSettings.Networks.sealed.Gateway}}' s1 s2
/s1 172.18.0.1 gateway=invalid IP
/s2 172.18.0.2 gateway=invalid IP
```

s2 reached s1 by name, as on any network. Their addresses show what the missing gateway means: s1 got `172.18.0.1`, the first address of the subnet, which is the gateway on every other network. `Gateway` prints `invalid IP`, Go's empty address.

```console runnable
$ docker exec s2 wget -qO- -T 2 http://172.18.0.1:7070/; echo exit $?
wget: can't connect to remote host (172.18.0.1): Connection refused
exit 1
```

```console runnable
$ curl -sS -m 3 http://$(docker inspect -f '{{.NetworkSettings.Networks.sealed.IPAddress}}' s1); echo exit $?
curl: (7) Failed to connect to 172.18.0.1:80 after 0 ms: Could not connect to server
exit 7
```

So `172.18.0.1` is s1, and the connection to port 7070 was refused by s1 itself, where nothing listens on 7070. The node has no address on this network, so its web server has nothing to be reached at. The other way round, the node has no route to the subnet, and curl failed at once. For comparison, an ordinary internal network, with the node's server still running:

```console runnable
$ docker network create --internal plainint >/dev/null; docker run --rm --network plainint busybox wget -qO- -T 2 http://$(docker network inspect -f '{{range .IPAM.Config}}{{.Gateway}}{{end}}' plainint):7070/
hello-from-node
```

From plainint, the gateway answered with the node's page. Choose `isolated` when the containers must not reach anything on the host, and remember the node can't reach them either, so `docker exec` is the way in.

```quiz
id: isolated-mode
question: "What does `-o com.docker.network.bridge.gateway_mode_ipv4=isolated` change on an internal network?"
options:
  - Nothing; internal networks are already isolated from the host
  - text: The bridge gets no address, so containers can't reach host services and the host can't reach the containers
    correct: true
  - Containers on the network can no longer reach each other
  - It turns an ordinary network into an internal one
explain: "Without `isolated`, the bridge has the gateway address and host services listening on it, or on `0.0.0.0`, are reachable. The option is refused on a network that isn't internal."
```

```command
id: vault-cmd
question: Create an internal network `vault` whose bridge gets no IPv4 address at all.
accept:
  - docker network create --internal -o com.docker.network.bridge.gateway_mode_ipv4=isolated vault
  - docker network create -o com.docker.network.bridge.gateway_mode_ipv4=isolated --internal vault
  - docker network create --internal --opt com.docker.network.bridge.gateway_mode_ipv4=isolated vault
pattern: '^docker network create (--internal (-o|--opt)[ =]com\.docker\.network\.bridge\.gateway_mode_ipv4=isolated|(-o|--opt)[ =]com\.docker\.network\.bridge\.gateway_mode_ipv4=isolated --internal) vault$'
```

## In Compose

"Setting `internal: true` on a network creates it without a connection to the host's network interfaces. It has no default gateway for external connectivity" (from the docs, *Networking in Compose*). The docs' example, with `alpine` standing in for their `myworker` image, in a folder called shop:

```console runnable
$ cat compose.yaml
services:
  cache:
    image: redis:alpine
    networks:
      - isolated
  worker:
    image: alpine
    command: sleep 1d
    networks:
      - isolated
      - public

networks:
  isolated:
    internal: true
  public: {}
```

```console runnable
$ docker compose up -d --quiet-pull
 Network shop_isolated Creating
 Network shop_public Creating
 Network shop_public Creating
 Network shop_isolated Creating
 Network shop_isolated Created
 Network shop_isolated Created
 Container shop-cache-1 Creating
 Network shop_public Created
 Network shop_public Created
 Container shop-worker-1 Creating
 Container shop-cache-1 Created
 Container shop-worker-1 Created
 Container shop-cache-1 Starting
 Container shop-worker-1 Starting
 Container shop-cache-1 Started
 Container shop-worker-1 Started
```

`--quiet-pull` hides the download progress. Without a terminal, Compose's progress output lists each network and container as it is created and started; a few network lines appear twice.

```console runnable
$ docker network ls -f label=com.docker.compose.project=shop --format '{{.Name}} {{.Internal}}'; docker network inspect -f '{{json .Labels}}' shop_isolated
shop_isolated true
shop_public false
{"com.docker.compose.config-hash":"033c49bb819e812073ac7ac83120060f8ad5634e5945f238448670bfeff8671d","com.docker.compose.network":"isolated","com.docker.compose.project":"shop","com.docker.compose.version":"5.5.1"}
```

The networks are named `<project>_<network>`, and isolated is internal. Compose labels the network with the project, the network's name in the Compose file, the Compose version and a hash of the network's configuration.

```console runnable
$ docker compose exec -T cache ip route; docker compose exec -T worker ip route
172.18.0.0/16 dev eth0 scope link  src 172.18.0.2
default via 172.20.0.1 dev eth1
172.18.0.0/16 dev eth0 scope link  src 172.18.0.3
172.20.0.0/16 dev eth1 scope link  src 172.20.0.2
```

```console runnable
$ docker compose exec -T worker wget -qO- -T 3 http://172.19.0.2:5000/v2/; echo; docker compose exec -T cache wget -qO- -T 2 http://172.19.0.2:5000/v2/; echo exit $?
{}
wget: can't connect to remote host (172.19.0.2): Network unreachable
exit 1
```

```console runnable
$ docker compose exec -T worker nc -z -v -w 2 cache 6379
cache (172.18.0.2:6379) open
```

cache, on isolated only, has no default route and can't reach the mirror. worker's default route goes through public, and it reaches the mirror and, over isolated, cache's Redis port. "Note that a service connected to both an internal and a non-internal network (like `worker` above) can still reach the internet via the non-internal network `public`" (from the docs).

```console runnable
$ docker compose down
 Container shop-worker-1 Stopping
 Container shop-cache-1 Stopping
 Container shop-cache-1 Stopped
 Container shop-cache-1 Removing
 Container shop-cache-1 Removed
 Container shop-worker-1 Stopped
 Container shop-worker-1 Removing
 Container shop-worker-1 Removed
 Network shop_public Removing
 Network shop_isolated Removing
 Network shop_isolated Removed
 Network shop_public Removed
```

`docker compose down` removed the containers and both networks. *Networks and service discovery* in [[compose]] covers the rest of Compose's network settings.

## Commands to remember

```command
id: connect-cmd
question: Attach the running container `worker` to the network `backnet`, giving it the extra alias `jobs` there.
accept:
  - docker network connect --alias jobs backnet worker
  - docker network connect backnet worker --alias jobs
  - docker network connect --alias=jobs backnet worker
pattern: '^docker network connect (--alias[ =]jobs backnet worker|backnet worker --alias[ =]jobs)$'
```

```command
id: internal-cmd
question: Create an internal network called `backnet`.
accept:
  - docker network create --internal backnet
  - docker network create backnet --internal
  - docker network create -d bridge --internal backnet
pattern: '^docker network create( (-d|--driver)[ =]bridge)?( --internal backnet| backnet --internal)$'
```

```mistakes
- **Putting the database on the same network as the public-facing container** "because it is easier". Split the tiers, and put only the containers that need both on both.
- **Forgetting that a container on two networks is a bridge between them** for anyone who controls it.
- **Assuming `eth0` is the first `--network`.** The order of interfaces changes from one container to the next.
- **Letting network names choose the default route.** Without `gw-priority`, the alphabetically first network wins, and connecting a new network can move the route.
- **Giving top-level `--ip` or `--network-alias` with several networks** and expecting them on any but the first. Use the long syntax.
- **Expecting an internal network to allow publishing.** `-p` is accepted and does nothing until the container joins an ordinary network.
- **Thinking an internal network can't reach the host.** The gateway address is the host's; services listening on all addresses answer. Use the isolated gateway mode if they must not.
- **Writing two sysctls in one `--driver-opt` without quotes.** The second is silently ignored.
- **Reading `.NetworkSettings.Networks` with a fixed network name** when a container may be on several. Range over the map.
```

## Practice

```task
id: front-back
title: Keep the database in the back
goal: |
  1. Create an **internal** network `backnet`. The button below makes sure `appnet` exists.
  2. Run `redis:alpine` in the background as `db` on `backnet` only.
  3. Run `alpine:3.22` in the background as `app` (`sleep 1d`) on `appnet`, then connect it to `backnet` as well.
setup: |
  docker rm -f -v db app >/dev/null 2>&1
  docker network rm backnet >/dev/null 2>&1
  docker network inspect appnet >/dev/null 2>&1 || docker network create appnet >/dev/null
  true
checks:
  - name: app is on appnet and backnet
    run: docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' app
    expect: appnet backnet
  - name: backnet is internal
    run: docker network inspect -f '{{.Internal}}' backnet
    expect: "true"
  - name: app reaches db on port 6379
    run: docker exec app sh -c 'nc -z -w 2 db 6379 && echo db-ok'
    expect: db-ok
  - name: A container on appnet alone cannot resolve db
    run: docker run --rm --network appnet redis:alpine redis-cli -h db ping 2>&1 | grep -c PONG; docker network inspect backnet -f '{{range .Containers}}{{.Name}} {{end}}' | grep -cw db
    expect: |-
      0
      1
  - name: db has no default route, app has one
    run: docker exec db ip route | grep -c '^default'; docker exec app ip route | grep -c '^default'
    expect: |-
      0
      1
solution: |
  docker network inspect appnet >/dev/null 2>&1 || docker network create appnet
  docker network create --internal backnet
  docker run -d --name db --network backnet redis:alpine
  docker run -d --name app --network appnet alpine:3.22 sleep 1d
  docker network connect backnet app
```

```task
id: pick-gateway
title: Choose the default route
goal: |
  The networks `alpha` and `zulu` exist. Run `alpine` with `sleep 1d` in the background as **edge**, on both, so that its default route goes through **zulu**, and keeps going through zulu when other networks are connected to it later with the default priority.
hints:
  - "Without priorities, the network whose name sorts first gives the default route."
  - "`--network name=...,gw-priority=N`. The default is 0, and the highest wins."
setup: |
  docker rm -f -v edge >/dev/null 2>&1
  for n in alpha zulu able; do docker network rm $n >/dev/null 2>&1; done
  docker network create alpha >/dev/null
  docker network create zulu >/dev/null
  docker network create able >/dev/null
  true
checks:
  - name: edge is running on alpha and zulu
    run: docker inspect -f '{{.State.Running}} {{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' edge
    expect: true alpha zulu
  - name: The default route goes through zulu's gateway
    run: '[ "$(docker exec edge ip route | awk ''/^default/ {print $3}'')" = "$(docker network inspect -f ''{{range .IPAM.Config}}{{.Gateway}}{{end}}'' zulu)" ] && echo via-zulu'
    expect: via-zulu
  - name: It stays on zulu when the network able joins
    run: |-
      docker network connect able edge && r=$(docker exec edge ip route | awk '/^default/ {print $3}'); docker network disconnect able edge; [ "$r" = "$(docker network inspect -f '{{range .IPAM.Config}}{{.Gateway}}{{end}}' zulu)" ] && echo still-zulu
    expect: still-zulu
solution: |
  docker run -d --name edge --network alpha --network name=zulu,gw-priority=1 alpine sleep 1d
```

```task
id: port-on-internal
title: A port that never opened
goal: |
  The container **api** runs nginx on the internal network `backend`, created with `-p 8096:80`, but nothing answers on port 8096 of the machine. Make `http://127.0.0.1:8096` answer **without recreating api** (it must keep its ID) and while keeping it on `backend`.
hints:
  - "`docker port api` is empty. Ports are published through the network that gives the container its default route."
  - "An internal network never gives one. `docker network connect` works on a running container."
setup: |
  docker rm -f -v api >/dev/null 2>&1
  docker network rm backend front >/dev/null 2>&1
  mkdir -p /home/learner/lab
  docker network create --internal backend >/dev/null
  docker run -d --name api --network backend -p 8096:80 nginx:alpine >/dev/null
  docker inspect -f '{{.Id}}' api > /home/learner/lab/.api-id
checks:
  - name: Port 8096 answers with nginx
    run: curl -s -m 3 http://127.0.0.1:8096 | grep -o '<title>.*</title>'
    expect: <title>Welcome to nginx!</title>
  - name: It is the same container
    run: '[ "$(docker inspect -f "{{.Id}}" api)" = "$(cat /home/learner/lab/.api-id)" ] && echo same'
    expect: same
  - name: api is still on backend, which is still internal
    run: docker inspect -f '{{if .NetworkSettings.Networks.backend}}on-backend{{end}}' api; docker network inspect -f '{{.Internal}}' backend
    expect: |-
      on-backend
      true
solution: |
  docker network create front
  docker network connect front api
```

```task
id: vault
title: A network the host can't touch
goal: |
  Create an internal network **vault** whose bridge has no IPv4 address, so that its containers can't reach any service on the machine and the machine can't reach them. Run `nginx:alpine` on it in the background as **safe**.
hints:
  - "An ordinary internal network gives its bridge the gateway address."
  - "The bridge driver option `com.docker.network.bridge.gateway_mode_ipv4` has a mode for this, accepted only together with `--internal`."
setup: |
  docker rm -f -v safe >/dev/null 2>&1
  docker network rm vault >/dev/null 2>&1
  true
checks:
  - name: vault is internal in the isolated gateway mode
    run: docker network inspect -f '{{.Internal}} {{index .Options "com.docker.network.bridge.gateway_mode_ipv4"}}' vault
    expect: true isolated
  - name: The bridge has no IPv4 address
    run: ip -4 -o addr show dev br-$(docker network inspect -f '{{.Id}}' vault | cut -c1-12) | wc -l
    expect: "0"
  - name: safe runs, and the machine can't reach it
    run: docker inspect -f '{{.State.Running}}' safe; curl -s -m 2 -o /dev/null http://$(docker inspect -f '{{.NetworkSettings.Networks.vault.IPAddress}}' safe) && echo reached || echo unreachable
    expect: |-
      true
      unreachable
solution: |
  docker network create --internal -o com.docker.network.bridge.gateway_mode_ipv4=isolated vault
  docker run -d --name safe --network vault nginx:alpine
```

```exercise
id: topology
title: Script a three-tier layout
prompt: |
  Write `topology.sh`, runnable any number of times, that builds:

  - networks `frontnet` (normal) and `backnet3` (**internal**), created only when missing
  - `web`: `nginx:alpine` on frontnet
  - `app`: `httpd:alpine` on frontnet **and** backnet3
  - `db`: `redis:alpine` on backnet3

  Each run replaces the three containers. The checker runs it twice, then tests who can reach whom.
file: /home/learner/lab/m07/topology.sh
lang: shell
starter: |
  #!/bin/sh
  set -e
lint:
  - name: Creates an internal network
    match: 'network create [^\n]*--internal'
before: |
  docker rm -f web app db >/dev/null 2>&1
  docker network rm frontnet backnet3 >/dev/null 2>&1
  true
checks:
  - name: The script runs twice without errors
    run: sh /home/learner/lab/m07/topology.sh >/dev/null 2>&1 && sh /home/learner/lab/m07/topology.sh >/dev/null 2>&1 && echo twice-ok
    expect: twice-ok
  - name: web reaches app over HTTP
    run: docker exec web wget -qO- -T 3 http://app
    match: '[\s\S]*It works![\s\S]*'
  - name: app reaches db, web does not
    run: docker exec app sh -c 'nc -z -w 2 db 6379 && echo app-to-db'; docker exec web sh -c 'nc -z -w 2 db 6379 >/dev/null 2>&1 && echo web-to-db || echo web-blocked'
    expect: |-
      app-to-db
      web-blocked
  - name: backnet3 is internal
    run: docker network inspect -f '{{.Internal}}' backnet3
    expect: "true"
solution: |
  #!/bin/sh
  set -e
  docker network inspect frontnet >/dev/null 2>&1 || docker network create frontnet
  docker network inspect backnet3 >/dev/null 2>&1 || docker network create --internal backnet3
  docker rm -f web app db >/dev/null 2>&1 || true
  docker run -d --name db --network backnet3 redis:alpine
  docker run -d --name app --network frontnet httpd:alpine
  docker network connect backnet3 app
  docker run -d --name web --network frontnet nginx:alpine
```
