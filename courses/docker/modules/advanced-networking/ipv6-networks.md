---
id: ipv6-networks
title: IPv6 networks
summary: "Docker networks are IPv4-only until you ask for IPv6. Create a dual-stack network and find out where its `fd…` subnet comes from (a hash of the engine's ID), then read everything IPv6 gives the bridge and a container: NODAD addresses, link-local addresses, routes, sysctls and hosts entries. Trace publishing, NAT, masquerading and the raw-table drops in ip6tables, put a second IPv6 host on the LAN to watch masquerading and blocked direct routing, and switch the network to routed mode. Configure the default bridge (and watch the docs' own example fail), IPv6 address pools, default-network-opts and ip6tables off, build IPv6-only networks, fix addresses, turn IPv6 off in one container, and predict whether musl or glibc tries IPv6 or IPv4 first."
minutes: 45
objectives:
  - "Create dual-stack and IPv6-only networks, and explain where a subnet Docker picks comes from and why it stays the same"
  - "Read what IPv6 gives the bridge and a container: NODAD addresses, link-local addresses, routes, sysctls and hosts entries"
  - "Trace IPv6 publishing and masquerading through docker-proxy and ip6tables, and explain why direct routing fails in nat mode and works in routed mode"
  - "Configure IPv6 on the default bridge and in address pools, and recognise the configurations that stop the daemon from starting"
  - "Give containers fixed IPv6 addresses, turn IPv6 off in one container, and predict whether musl or glibc tries IPv6 or IPv4 first"
sources:
  - title: Use IPv6 networking
    url: https://docs.docker.com/engine/daemon/ipv6/
  - title: "Bridge network driver: IPv6"
    url: https://docs.docker.com/engine/network/drivers/bridge/#use-ipv6-in-a-user-defined-bridge-network
  - title: "Port publishing and mapping: direct routing and gateway modes"
    url: https://docs.docker.com/engine/network/port-publishing/#direct-routing
  - title: "Packet filtering and firewalls"
    url: https://docs.docker.com/engine/network/packet-filtering-firewalls/
  - title: docker network create
    url: https://docs.docker.com/reference/cli/docker/network/create/
resources:
  - title: "RFC 4193: Unique Local IPv6 Unicast Addresses"
    url: https://www.rfc-editor.org/rfc/rfc4193
    kind: reference
    note: "The fd00::/8 range and its 40-bit Global ID, which Docker derives from the engine's ID."
  - title: "RFC 6724: Default Address Selection for IPv6"
    url: https://www.rfc-editor.org/rfc/rfc6724
    kind: reference
    note: "The precedence table musl uses to sort addresses, where ULAs rank below IPv4."
  - title: "gai.conf(5)"
    url: https://man7.org/linux/man-pages/man5/gai.conf.5.html
    kind: reference
    note: "glibc's precedence and label tables, and how to make a glibc container prefer IPv4."
  - title: "Moby docker-v29.8.1: daemon.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/daemon.go
    kind: reference
    note: "networkOptions and deriveULABaseNetwork: the ULA pool added when no IPv6 pool is configured."
  - title: "Moby docker-v29.8.1: daemon_unix.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/daemon_unix.go
    kind: reference
    note: "getDefaultBridgeIPAMConf and selectBIP: how the default bridge chooses its IPv6 subnet."
  - title: "musl v1.2.5: src/network/lookup_name.c"
    url: https://git.musl-libc.org/cgit/musl/tree/src/network/lookup_name.c?h=v1.2.5
    kind: reference
    note: "The address-sorting table and sort key that put IPv4 before a ULA in Alpine containers."
---

Every example below ran on node1 of the sandbox: Docker 29.8.1 on Ubuntu 26.04, kernel 6.12.76-linuxkit. Addresses, IDs and port numbers in your sandbox will differ, and so will the `fdc5:4d9d:f7ae` prefix you'll see everywhere: it comes from your engine's ID, as the second section shows.

The docs start with one limit (from the docs):

> IPv6 is only supported on Docker daemons running on Linux hosts.

## The node before IPv6

```console runnable
$ ip -6 addr show eth0; ip -6 route; cat /proc/sys/net/ipv6/conf/eth0/disable_ipv6
fe80::/64 dev docker0 proto kernel metric 256 linkdown pref medium
1
```

Three commands, and the first printed nothing at all. `ip -6 addr show eth0` found no IPv6 address on node1's LAN interface, not even a link-local one, because the last line, `1`, is `disable_ipv6` for eth0: the sandbox's nodes have IPv6 switched off on their LAN. The only IPv6 route is the kernel's `fe80::/64` link-local route on docker0, marked `linkdown` because nothing is plugged into docker0.

None of that stops containers from using IPv6. A Docker network's IPv6 lives on its bridge, inside the node, and the node itself takes part through the bridge's address. Only talking to other machines needs IPv6 on the LAN, and *Reaching another IPv6 host* switches it on later.

## A network with IPv6

`--ipv6` asks for an IPv6 subnet next to the IPv4 one. This is the docs' first example, word for word:

```console runnable
$ docker network create --ipv6 ip6net; docker network inspect -f '{{json .IPAM.Config}} {{.EnableIPv4}} {{.EnableIPv6}}' ip6net
27363a38ea347f6c86eb67e21f3fe86cbe1060b04a48de0f17a0408ab8051106
[{"Subnet":"172.18.0.0/16","Gateway":"172.18.0.1"},{"Subnet":"fdc5:4d9d:f7ae::/64","Gateway":"fdc5:4d9d:f7ae::1"}] true true
```

The first line is the new network's ID. Then `.IPAM.Config` lists two subnets, each with its gateway:

- `172.18.0.0/16`, gateway `172.18.0.1`: the IPv4 subnet, from Docker's IPv4 pools as always.
- `fdc5:4d9d:f7ae::/64`, gateway `fdc5:4d9d:f7ae::1`: the IPv6 subnet. Nobody chose it, and Docker's built-in pools hold only IPv4.

`true true` are `EnableIPv4` and `EnableIPv6`. The network is *dual-stack*: every container on it gets an address in each family.

### Where fdc5:4d9d:f7ae comes from

The docs explain it in two sentences (from the docs):

> If no IPv6 pools are included in Docker Engine's `default-address-pools`, and no `--subnet` option is given, Unique Local Addresses (ULAs) will be used when IPv6 is enabled. These `/64` subnets include a 40-bit Global ID based on the Docker Engine's randomly generated ID, to give a high probability of uniqueness.

A Unique Local Address is IPv6's answer to `10.0.0.0/8` and `192.168.0.0/16`: addresses for private use that the internet doesn't route. RFC 4193 reserves `fc00::/7` for them; with the "L" bit set, which is the only form in use, that's `fd00::/8`. The next 40 bits are a *Global ID* that a site picks at random, so that two private networks joined later are unlikely to clash. The first 48 bits (`fd` plus 40 bits) make the site's prefix.

The daemon adds that prefix to its pools when it builds its network options (from the source, `daemon.go`):

```go
	defaultAddressPools := ipamutils.GetLocalScopeDefaultNetworks()
	if len(conf.NetworkConfig.DefaultAddressPools.Value()) > 0 {
		defaultAddressPools = conf.NetworkConfig.DefaultAddressPools.Value()
	}
	// If the Engine admin don't configure default-address-pools or if they
	// don't provide any IPv6 prefix, we derive a ULA prefix from the daemon's
	// hostID and add it to the pools. This makes dynamic IPv6 subnet
	// allocation possible out-of-the-box.
	if !slices.ContainsFunc(defaultAddressPools, func(nw *ipamutils.NetworkToSplit) bool {
		return nw.Base.Addr().Is6() && !nw.Base.Addr().Is4In6()
	}) {
		defaultAddressPools = append(defaultAddressPools, deriveULABaseNetwork(hostID))
	}
```

- `GetLocalScopeDefaultNetworks()` is the built-in list: IPv4 only. If `default-address-pools` in daemon.json has entries, they replace it.
- `slices.ContainsFunc` asks whether any pool is IPv6. `Is4In6` excludes IPv4 written as IPv6 (`::ffff:172.17.0.0/112`), which doesn't count.
- If no pool is IPv6, a derived ULA prefix is appended. That's why `--ipv6` works out of the box.

The derivation (from the source, `daemon.go`):

```go
// deriveULABaseNetwork derives a Global ID from the provided hostID and
// appends it to the ULA prefix (with L bit set) to generate a ULA prefix
// unique to this host. The returned ipamutils.NetworkToSplit is stable over
// time if hostID doesn't change.
//
// This is loosely based on the algorithm described in https://datatracker.ietf.org/doc/html/rfc4193#section-3.2.2.
func deriveULABaseNetwork(hostID string) *ipamutils.NetworkToSplit {
	sha := sha256.Sum256([]byte(hostID))
	gid := binary.BigEndian.Uint64(sha[:]) & (1<<40 - 1) // Keep the 40 least significant bits.
	addr := ipbits.Add(netip.MustParseAddr("fd00::"), gid, 80)

	return &ipamutils.NetworkToSplit{
		Base: netip.PrefixFrom(addr, 48),
		Size: 64,
	}
}
```

1. `sha256.Sum256([]byte(hostID))` hashes the host ID.
2. `binary.BigEndian.Uint64(sha[:])` reads the first 8 bytes of the hash as one 64-bit number.
3. `& (1<<40 - 1)` keeps its 40 lowest bits: the Global ID.
4. `ipbits.Add(fd00::, gid, 80)` adds the Global ID shifted left by 80 bits, so it lands right after the `fd` byte: bits 8 to 47 of the address.
5. The result is a `/48` (`Base`), handed out in `/64` pieces (`Size: 64`): 2<sup>16</sup> = 65,536 networks.

`hostID` is the engine's ID, which the daemon keeps in a file in its data root (from the source, `id.go`):

```go
const idFilename = "engine-id"

// LoadOrCreateID loads the engine's ID from the given root, or generates a new ID
// if it doesn't exist. It returns the ID, and any error that occurred when
// saving the file.
//
// Note that this function expects the daemon's root directory to already have
// been created with the right permissions and ownership (usually this would
// be done by daemon.CreateDaemonRoot().
func LoadOrCreateID(root string) (string, error) {
	var id string
	idPath := filepath.Join(root, idFilename)
	idb, err := os.ReadFile(idPath)
	if os.IsNotExist(err) {
		id = uuid.New().String()
		if err := atomicwriter.WriteFile(idPath, []byte(id), os.FileMode(0o600)); err != nil {
			return "", errors.Wrap(err, "error saving ID file")
		}
	} else if err != nil {
		return "", errors.Wrapf(err, "error loading ID file %s", idPath)
	} else {
		id = string(idb)
	}
	return id, nil
}
```

On the first start there is no file, so the daemon generates a UUID and writes it, with no newline. On every later start it reads the file back. The file is root's, so it's read with `sudo`. The same ID shows in `docker info`:

```console runnable
$ sudo cat /var/lib/docker/engine-id; echo; docker info -f '{{.ID}}'
9e7b90e1-1703-4814-a497-4a9a68a3bf00
9e7b90e1-1703-4814-a497-4a9a68a3bf00
```

The file's contents (the `echo` only adds the missing newline) and `docker info`'s `ID` are the same UUID. Recompute the prefix from it with the same four steps in Python:

```console runnable
$ sudo python3 -c "import hashlib, ipaddress; sha = hashlib.sha256(open('/var/lib/docker/engine-id', 'rb').read()).digest(); gid = int.from_bytes(sha[:8], 'big') & (2**40 - 1); print(ipaddress.IPv6Network((int(ipaddress.IPv6Address('fd00::')) + (gid << 80), 48)))"
fdc5:4d9d:f7ae::/48
```

- `hashlib.sha256(open(...).read()).digest()` hashes the file's bytes, which are exactly the ID string.
- `int.from_bytes(sha[:8], 'big')` is `binary.BigEndian.Uint64`.
- `& (2**40 - 1)` keeps 40 bits.
- `int(IPv6Address('fd00::')) + (gid << 80)` is `ipbits.Add`, and `IPv6Network((…, 48))` makes the `/48`.

`fdc5:4d9d:f7ae::/48`: the prefix of every IPv6 subnet in this lesson that nobody chose. Three things follow:

- It doesn't change across restarts, upgrades or a deleted docker0, because the engine-id file doesn't.
- A fresh data root (a reinstall that empties `/var/lib/docker`) means a new UUID and a new prefix.
- Every host has its own prefix, so two hosts' networks don't overlap, which matters as soon as you route between them.

### One /64 per network

```console runnable
$ docker network create --ipv6 ip6net2; docker network create --ipv6 ip6net3; docker network inspect -f '{{.Name}} {{range .IPAM.Config}}{{.Subnet}} {{end}}' ip6net2 ip6net3
91658b1e5b87d277c594b4c4e522b689d48a21c730d471d0695bb193df5cb38d
9a8ee0f84c39dba0cc3323a4fa0ce7d2a678ee2498d32e261c0ba145670ddc91
ip6net2 172.20.0.0/16 fdc5:4d9d:f7ae:1::/64
ip6net3 172.21.0.0/16 fdc5:4d9d:f7ae:2::/64
```

Each network takes the next `/64` of the `/48`: `fdc5:4d9d:f7ae:1::/64`, then `:2::/64`. The IPv4 subnets advance the same way.

```console runnable
$ docker network rm ip6net2 >/dev/null; docker network create --ipv6 ip6net4; docker network inspect -f '{{.Name}} {{range .IPAM.Config}}{{.Subnet}} {{end}}' ip6net4
9013cdcb3c580249fe7c78ade59fd61c4f7ae837108a46f4047679af46d8622a
ip6net4 172.20.0.0/16 fdc5:4d9d:f7ae:1::/64
```

With ip6net2 gone, the next network got both of its subnets: `172.20.0.0/16` and `fdc5:4d9d:f7ae:1::/64`. Free subnets are reused, lowest first. A subnet Docker picked belongs to the network only while the network exists, so remove and recreate a network and its subnet can change.

## The bridge

```console runnable
$ br=br-$(docker network inspect -f '{{.Id}}' ip6net | cut -c1-12); ip addr show $br; cat /proc/sys/net/ipv6/conf/$br/disable_ipv6
519: br-27363a38ea34: <NO-CARRIER,BROADCAST,MULTICAST,UP> mtu 1500 qdisc noqueue state DOWN group default
    link/ether 86:03:bb:b8:3f:bf brd ff:ff:ff:ff:ff:ff
    inet 172.18.0.1/16 brd 172.18.255.255 scope global br-27363a38ea34
       valid_lft forever preferred_lft forever
    inet6 fdc5:4d9d:f7ae::1/64 scope global nodad
       valid_lft forever preferred_lft forever
0
```

- `NO-CARRIER` and `state DOWN`: no container is connected yet.
- `inet 172.18.0.1/16`: the IPv4 gateway address.
- `inet6 fdc5:4d9d:f7ae::1/64 scope global nodad`: the IPv6 gateway address. `scope global` means it isn't link-local; a private ULA is still global in scope. `nodad` means the address was added with the `IFA_F_NODAD` flag, so the kernel skips Duplicate Address Detection and the address works at once instead of after a second or so of probing.
- No `fe80::` link-local address yet.
- The last line, `0`, is `disable_ipv6` for this bridge.

The bridge driver sets that sysctl before it adds any address (from the source, `setup_ipv6_linux.go`):

```go
func setupBridgeIPv6(config *networkConfiguration, i *bridgeInterface) error {
	procFile := "/proc/sys/net/ipv6/conf/" + config.BridgeName + "/disable_ipv6"
	ipv6BridgeData, err := os.ReadFile(procFile)
	if err != nil {
		return fmt.Errorf("Cannot read IPv6 setup for bridge %v: %v", config.BridgeName, err)
	}

	// Disable IPv6 on the bridge if the network is "isolated", so that it
	// doesn't get a kernel-assigned LL address (or any other IPv6 address).
	if config.GwModeIPv6.isolated() {
		if ipv6BridgeData[0] != '1' {
			if err := os.WriteFile(procFile, []byte{'1', '\n'}, 0o644); err != nil {
				return fmt.Errorf("unable to disable IPv6 addresses on bridge for gateway mode 'isolated': %v", err)
			}
		}
		i.bridgeIPv6 = config.AddressIPv6
		return nil
	}

	// Enable IPv6 on the bridge only if it isn't already enabled
	if ipv6BridgeData[0] != '0' {
		if err := os.WriteFile(procFile, []byte{'0', '\n'}, 0o644); err != nil {
			return fmt.Errorf("Unable to enable IPv6 addresses on bridge: %v", err)
		}
	}

	// Remove unwanted addresses from the bridge, add required addresses, and assign
	// values to "i.bridgeIPv6", "i.gatewayIPv6".
	if err := i.programIPv6Addresses(config); err != nil {
		return err
	}
	return nil
}
```

In gateway mode `isolated` (an `--internal` network whose bridge gets no address) it writes `1`, so the bridge doesn't even get a link-local address. Otherwise it writes `0` if needed and programs the gateway address.

```console runnable
$ docker network inspect -f '{{json .Options}}' ip6net
{}
```

The options are empty. `--ipv6` isn't stored as a driver option; it's the network's own `EnableIPv6` field. Remember this when `default-network-opts` shows up later.

The missing link-local address appears once something is plugged in. A fresh network, its bridge before and after a container joins:

```console runnable
$ docker network create --ipv6 fresh6 >/dev/null; br=br-$(docker network inspect -f '{{.Id}}' fresh6 | cut -c1-12); ip -6 addr show $br | grep inet6; docker run -d --name ll1 --network fresh6 alpine:3.22 sleep 1d >/dev/null; sleep 3; ip -6 addr show $br | grep inet6
    inet6 fdc5:4d9d:f7ae::1/64 scope global nodad
    inet6 fdc5:4d9d:f7ae::1/64 scope global nodad
    inet6 fe80::e880:76ff:fe46:922/64 scope link proto kernel_ll
```

Before: only the global address. After: `fe80::e880:76ff:fe46:922/64 scope link proto kernel_ll`, where `proto kernel_ll` marks a link-local address the kernel generated itself. The kernel doesn't configure a link-local address on a link without a carrier, and a bridge has a carrier once one of its ports is up.

## A container on the network

Two containers: nginx to talk to, and Alpine to talk from.

```console runnable
$ docker run -d --name web6 --network ip6net nginx:alpine; docker run -d --name c6 --network ip6net alpine:3.22 sleep 1d
10bbc81ae49fe77336b7618152b98a10cc8075b2e6dd45b1a2ffc9d831d5a345
00cae0fe38153a30c1c8d626ae77b4affd3e598c830fac626c933fa4d636fd10
```

```console runnable
$ docker inspect -f '{{json .NetworkSettings.Networks.ip6net}}' c6 | python3 -m json.tool
{
    "IPAMConfig": null,
    "Links": null,
    "Aliases": null,
    "DriverOpts": null,
    "GwPriority": 0,
    "NetworkID": "27363a38ea347f6c86eb67e21f3fe86cbe1060b04a48de0f17a0408ab8051106",
    "EndpointID": "65a6482d7d9ee812d8c1498bc661f8645c5ce84622b5616223c7753acc055f19",
    "Gateway": "172.18.0.1",
    "IPAddress": "172.18.0.3",
    "MacAddress": "ba:88:7e:85:b7:8e",
    "IPPrefixLen": 16,
    "IPv6Gateway": "fdc5:4d9d:f7ae::1",
    "GlobalIPv6Address": "fdc5:4d9d:f7ae::3",
    "GlobalIPv6PrefixLen": 64,
    "DNSNames": [
        "c6",
        "00cae0fe3815"
    ]
}
```

| Field | Value | What it is |
| --- | --- | --- |
| `IPAMConfig` | `null` | No `--ip` or `--ip6` was given; both addresses were allocated. |
| `Links`, `Aliases`, `DriverOpts`, `GwPriority`, `NetworkID`, `EndpointID` | | As on any network: no links, aliases or driver options, the default gateway priority, and the IDs of the network and of this connection to it. |
| `Gateway`, `IPAddress`, `IPPrefixLen` | `172.18.0.1`, `172.18.0.3`, `16` | The IPv4 half. |
| `MacAddress` | `ba:88:7e:85:b7:8e` | Random. It also builds the link-local address below. |
| `IPv6Gateway` | `fdc5:4d9d:f7ae::1` | The bridge's address. |
| `GlobalIPv6Address` | `fdc5:4d9d:f7ae::3` | The next free address: `::1` is the gateway and `::2` went to web6. |
| `GlobalIPv6PrefixLen` | `64` | The subnet's size. |
| `DNSNames` | `c6`, `00cae0fe3815` | The names the embedded DNS server answers with this container's addresses, both of them. |

"Global" in `GlobalIPv6Address` means global scope, as on the bridge, not "public".

```console runnable
$ docker exec c6 ip addr show eth0; docker exec c6 ip -6 route; docker exec c6 ip -4 route
11: eth0@if524: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UP
    link/ether ba:88:7e:85:b7:8e brd ff:ff:ff:ff:ff:ff
    inet 172.18.0.3/16 brd 172.18.255.255 scope global eth0
       valid_lft forever preferred_lft forever
    inet6 fdc5:4d9d:f7ae::3/64 scope global flags 02
       valid_lft forever preferred_lft forever
    inet6 fe80::b888:7eff:fe85:b78e/64 scope link tentative
       valid_lft forever preferred_lft forever
fdc5:4d9d:f7ae::/64 dev eth0  metric 256
fe80::/64 dev eth0  metric 256
default via fdc5:4d9d:f7ae::1 dev eth0  metric 1024
default via 172.18.0.1 dev eth0
172.18.0.0/16 dev eth0 scope link  src 172.18.0.3
```

`eth0@if524` and `M-DOWN` are the veth pair from *The default bridge network*. The IPv6 lines:

- `inet6 fdc5:4d9d:f7ae::3/64 scope global flags 02`: Alpine's `ip` is BusyBox's, which prints flags it has no name for as hex. `0x02` is `IFA_F_NODAD`, the same flag iproute2 printed as `nodad` on the bridge.
- `inet6 fe80::b888:7eff:fe85:b78e/64 scope link tentative`: the kernel's link-local address, built from the MAC address by the EUI-64 rule. Take `ba:88:7e:85:b7:8e`, flip the universal/local bit of the first byte (`0xba` becomes `0xb8`) and put `ff:fe` in the middle: `b888:7eff:fe85:b78e`. `tentative` means the kernel was still running Duplicate Address Detection on it: the `ip` command ran a moment after the container started.

Three seconds after its start, a container's link-local address has passed the check:

```console runnable
$ docker exec ll1 ip -6 addr show eth0 | grep inet6
    inet6 fdc5:4d9d:f7ae::2/64 scope global flags 02
    inet6 fe80::4cf3:c8ff:feed:6aa4/64 scope link
```

No `tentative`. The global address never had that delay, thanks to NODAD. Docker adds it that way on purpose (from the source, `interface_linux.go`):

```go
func setInterfaceIPv6(ctx context.Context, nlh nlwrap.Handle, iface netlink.Link, i *Interface) error {
	addr := i.AddressIPv6()
	ctx, span := otel.Tracer("").Start(ctx, "libnetwork.osl.setInterfaceIPv6", trace.WithAttributes(
		attribute.String("i.SrcName", i.SrcName()),
		attribute.String("i.DstName", i.DstName()),
		attribute.String("i.AddressIPv6", addr.String())))
	defer span.End()

	// IPv6 must be enabled on the interface if and only if the network is
	// IPv6-enabled. For an interface on an IPv4-only network, if IPv6 isn't
	// disabled, the interface will be put into IPv6 multicast groups making
	// it unexpectedly susceptible to NDP cache poisoning, route injection, etc.
	// (At present, there will always be a pre-configured IPv6 address if the
	// network is IPv6-enabled.)
	if err := setIPv6(i.ns.path, i.DstName(), addr != nil); err != nil {
		return fmt.Errorf("failed to configure ipv6: %v", err)
	}
	if addr == nil {
		return nil
	}
	if err := checkRouteConflict(nlh, addr, netlink.FAMILY_V6); err != nil {
		return err
	}
	nlAddr := &netlink.Addr{IPNet: addr, Label: "", Flags: syscall.IFA_F_NODAD}
	return nlh.AddrAdd(iface, nlAddr)
```

The comment answers another question too: an interface gets IPv6 only if its network has IPv6. More on that under *IPv4-only networks*.

The routes, IPv6 first:

- `fdc5:4d9d:f7ae::/64 dev eth0 metric 256`: the subnet is on the link.
- `fe80::/64 dev eth0 metric 256`: so is every link-local address.
- `default via fdc5:4d9d:f7ae::1 dev eth0 metric 1024`: everything else goes to the bridge's address. 1024 is the metric the kernel gives an IPv6 route added without one, and 256 the one it gives the routes it makes for an address's own subnet.

Then IPv4, as on any network: `default via 172.18.0.1` and the `/16` on the link.

```console runnable
$ docker exec c6 cat /proc/sys/net/ipv6/conf/all/disable_ipv6 /proc/sys/net/ipv6/conf/eth0/disable_ipv6 /proc/sys/net/ipv6/conf/eth0/accept_ra /proc/sys/net/ipv6/conf/eth0/autoconf
0
0
1
1
```

`net.ipv6.conf.all.disable_ipv6` and `eth0`'s are both `0`: IPv6 is on. `accept_ra 1` and `autoconf 1` mean eth0 would accept Router Advertisements and build addresses from them with SLAAC. Docker sends none on its bridges, so the address Docker assigned is the only global one. The macvlan and ipvlan lessons later in this module put a real router advertisement on the wire and watch SLAAC at work.

```console runnable
$ docker exec c6 cat /etc/hosts
127.0.0.1	localhost
::1	localhost ip6-localhost ip6-loopback
fe00::	ip6-localnet
ff00::	ip6-mcastprefix
ff02::1	ip6-allnodes
ff02::2	ip6-allrouters
172.18.0.3	00cae0fe3815
fdc5:4d9d:f7ae::3	00cae0fe3815
```

On an IPv6 network, the hosts file gets the standard IPv6 lines (`::1` for localhost, then `ip6-localnet`, `ip6-mcastprefix`, and the all-nodes and all-routers multicast groups `ff02::1` and `ff02::2`) and one line per address for the container's own hostname, the short ID.

```console runnable
$ docker exec c6 getent hosts web6; docker exec c6 getent ahosts web6 | head -3
fdc5:4d9d:f7ae::2  web6  web6
172.18.0.2      STREAM web6
172.18.0.2      DGRAM  web6
fdc5:4d9d:f7ae::2 STREAM web6
```

- `getent hosts web6` printed one address, the IPv6 one.
- `getent ahosts web6` lists every address with a socket type, in the order `getaddrinfo` returns them. That order is the order a client tries them, and here IPv4 comes first. *Which address a client tries first* explains why.

```console runnable
$ ip6=$(docker inspect -f '{{.NetworkSettings.Networks.ip6net.GlobalIPv6Address}}' web6); curl -s -o /dev/null -w '%{http_code} %{remote_ip}\n' "http://[$ip6]/"; docker exec c6 wget -qO /dev/null "http://[$ip6]/" && echo fetched; docker logs web6 2>/dev/null | cut -d' ' -f1-4
200 fdc5:4d9d:f7ae::2
fetched
/docker-entrypoint.sh: /docker-entrypoint.d/ is not
/docker-entrypoint.sh: Looking for shell
/docker-entrypoint.sh: Launching /docker-entrypoint.d/10-listen-on-ipv6-by-default.sh
10-listen-on-ipv6-by-default.sh: info: Getting the
10-listen-on-ipv6-by-default.sh: info: Enabled listen
/docker-entrypoint.sh: Sourcing /docker-entrypoint.d/15-local-resolvers.envsh
/docker-entrypoint.sh: Launching /docker-entrypoint.d/20-envsubst-on-templates.sh
/docker-entrypoint.sh: Launching /docker-entrypoint.d/30-tune-worker-processes.sh
/docker-entrypoint.sh: Configuration complete; ready
fdc5:4d9d:f7ae::1 - - [30/Sep/2026:22:59:22
fdc5:4d9d:f7ae::3 - - [30/Sep/2026:22:59:22
```

- `200 fdc5:4d9d:f7ae::2`: curl on the node reached web6 over IPv6. In a URL an IPv6 address goes in square brackets, because its colons would otherwise read as a port.
- `fetched`: so did c6.
- The first nine log lines, cut to four words each, are the nginx image's entrypoint. `10-listen-on-ipv6-by-default.sh` is the script that adds an IPv6 `listen` line to nginx's default site, which is why the image answers on IPv6 at all.
- The two requests came from `fdc5:4d9d:f7ae::1`, the node's own address on that bridge, and from `fdc5:4d9d:f7ae::3`, c6. There is no NAT between the node and its bridges, or between containers on one network.

## IPv4-only networks

A plain network, with no `--ipv6`:

```console runnable
$ docker network create v4only; docker run -d --name c4 --network v4only alpine:3.22 sleep 1d; docker exec c4 ip addr show eth0
a826edc3910f536dfd515767caa9868e6c35233b44e0d8cd176964895d5f36fe
6ba46cbc5601a479addd73bd47314fa3462cfada4c5bfafc5309430cb5937695
11: eth0@if526: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UP
    link/ether 8e:44:67:d9:7d:26 brd ff:ff:ff:ff:ff:ff
    inet 172.22.0.2/16 brd 172.22.255.255 scope global eth0
       valid_lft forever preferred_lft forever
```

c4's eth0 has an IPv4 address and nothing else: no IPv6 address, not even a link-local one.

```console runnable
$ docker exec c4 cat /proc/sys/net/ipv6/conf/all/disable_ipv6 /proc/sys/net/ipv6/conf/eth0/disable_ipv6 /proc/sys/net/ipv6/conf/lo/disable_ipv6; docker exec c4 cat /etc/hosts
0
1
0
127.0.0.1	localhost
::1	localhost ip6-localhost ip6-loopback
fe00::	ip6-localnet
ff00::	ip6-mcastprefix
ff02::1	ip6-allnodes
ff02::2	ip6-allrouters
172.22.0.2	6ba46cbc5601
```

`all` is `0`, eth0 is `1` and `lo` is `0`. Docker turned IPv6 off on eth0 only, which `setInterfaceIPv6` above does for an interface with no IPv6 address, to keep it out of IPv6 multicast groups. Loopback keeps IPv6, so `::1` still works and the hosts file keeps its IPv6 lines.

```console runnable
$ docker network connect ip6net c4; docker exec c4 ip -6 addr show; docker exec c4 cat /proc/sys/net/ipv6/conf/all/disable_ipv6; docker exec c4 grep -v '^#' /etc/hosts
1: lo: <LOOPBACK,UP,LOWER_UP> mtu 65536 state UNKNOWN qlen 1000
    inet6 ::1/128 scope host
       valid_lft forever preferred_lft forever
12: eth1@if527: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 state UP
    inet6 fdc5:4d9d:f7ae::4/64 scope global flags 02
       valid_lft forever preferred_lft forever
    inet6 fe80::8809:4bff:fe63:8522/64 scope link tentative
       valid_lft forever preferred_lft forever
0
127.0.0.1	localhost
::1	localhost ip6-localhost ip6-loopback
fe00::	ip6-localnet
ff00::	ip6-mcastprefix
ff02::1	ip6-allnodes
ff02::2	ip6-allrouters
172.22.0.2	6ba46cbc5601
172.18.0.4	6ba46cbc5601
fdc5:4d9d:f7ae::4	6ba46cbc5601
```

Connected to ip6net, c4 gets a second interface, eth1, with `fdc5:4d9d:f7ae::4` and a link-local address, while eth0 stays without IPv6. The hosts file now has a line for each of c4's three addresses.

```quiz
id: ula-source
question: "Two hosts each run `docker network create --ipv6 app`, with no `--subnet` and no IPv6 in `default-address-pools`. What do you expect of the two IPv6 subnets?"
options:
  - text: "Two different /64s, each from a /48 derived from its own engine's ID, so they almost certainly differ"
    correct: true
  - text: "The same fd00::/64 on both hosts, from Docker's built-in pools"
    why: "The built-in pools are IPv4 only. The IPv6 prefix is derived from each engine's ID."
  - text: "A /64 from the host's own IPv6 prefix on the LAN"
    why: "Docker never looks at the LAN's prefix. It uses a ULA prefix of its own."
  - text: "An error: --ipv6 needs --subnet"
    why: "That was true long ago. Without --subnet, Docker takes the next /64 of its ULA pool."
explain: "deriveULABaseNetwork hashes the engine ID with SHA-256 and keeps 40 bits as the Global ID after fd. Each host's /48 is different, and each network gets the next free /64 of it."
```

## Publishing a port over IPv6

The docs' example publishes port 80 and says (from the docs):

> This publishes port 80 on both IPv6 and IPv4.

```console runnable
$ docker run -d --name pub6 --network ip6net -p 8086:80 nginx:alpine; docker port pub6
35ba4359ad2eb76a75195d1fc69efe69c9471fa1bfffe674d3a2a3ad60d0b06d
80/tcp -> 0.0.0.0:8086
80/tcp -> [::]:8086
```

`docker port` confirms: `0.0.0.0:8086` for IPv4 and `[::]:8086` for IPv6.

```console runnable
$ ps -eo pid,args | grep '[d]ocker-proxy'
41117 /usr/bin/docker-proxy -proto tcp -host-ip 0.0.0.0 -host-port 8086 -container-ip 172.18.0.4 -container-port 80 -use-listen-fd
41123 /usr/bin/docker-proxy -proto tcp -host-ip :: -host-port 8086 -container-ip fdc5:4d9d:f7ae::4 -container-port 80 -use-listen-fd
```

Two proxies, one per family:

- `-proto tcp -host-ip 0.0.0.0 -host-port 8086`: where it listens.
- `-container-ip 172.18.0.4` or `-container-ip fdc5:4d9d:f7ae::4`, and `-container-port 80`: where it forwards to, the container's address in the same family.
- `-use-listen-fd`: dockerd opened the listening socket itself and passed it to the proxy.

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' 'http://[::1]:8086/'; curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8086/; docker logs pub6 2>/dev/null | grep HTTP | cut -d' ' -f1
200
200
fdc5:4d9d:f7ae::1
172.18.0.1
```

Both families answer. nginx saw the IPv6 request come from `fdc5:4d9d:f7ae::1` and the IPv4 one from `172.18.0.1`: the bridge's addresses. A connection to a loopback address on the node goes to docker-proxy, which opens a new connection to the container from the bridge. The docs' sample output shows the same thing, `RemoteAddr: [2001:db8::1]:37574` after `curl http://[::1]:80`.

### The ip6tables rules

```console runnable
$ sudo ip6tables -t nat -S
-P PREROUTING ACCEPT
-P INPUT ACCEPT
-P OUTPUT ACCEPT
-P POSTROUTING ACCEPT
-N DOCKER
-A PREROUTING -m addrtype --dst-type LOCAL -j DOCKER
-A OUTPUT ! -d ::1/128 -m addrtype --dst-type LOCAL -j DOCKER
-A POSTROUTING -s fdc5:4d9d:f7ae::/64 ! -o br-27363a38ea34 -j MASQUERADE
-A DOCKER ! -s fe80::/10 ! -i br-27363a38ea34 -p tcp -m tcp --dport 8086 -j DNAT --to-destination [fdc5:4d9d:f7ae::4]:80
```

- `-A PREROUTING -m addrtype --dst-type LOCAL -j DOCKER`: a packet arriving for any of the node's own addresses goes through the DOCKER chain.
- `-A OUTPUT ! -d ::1/128 -m addrtype --dst-type LOCAL -j DOCKER`: the same for packets the node sends to itself, except to `::1`. Loopback connections are left to docker-proxy, which is why nginx saw the bridge's address above.
- `-A POSTROUTING -s fdc5:4d9d:f7ae::/64 ! -o br-27363a38ea34 -j MASQUERADE`: a packet from the subnet that leaves through any interface other than its own bridge gets the outgoing interface's address as its source. IPv6 is masqueraded by default, like IPv4.
- `-A DOCKER ! -s fe80::/10 ! -i br-27363a38ea34 -p tcp -m tcp --dport 8086 -j DNAT --to-destination [fdc5:4d9d:f7ae::4]:80`: TCP to port 8086, not from a link-local source address and not arriving from the bridge itself, has its destination rewritten to the container.

```console runnable
$ sudo ip6tables -S | grep -v '^-P'
-N DOCKER
-N DOCKER-BRIDGE
-N DOCKER-CT
-N DOCKER-FORWARD
-N DOCKER-INTERNAL
-N DOCKER-USER
-A FORWARD -j DOCKER-USER
-A FORWARD -j DOCKER-FORWARD
-A DOCKER -d fdc5:4d9d:f7ae::4/128 ! -i br-27363a38ea34 -o br-27363a38ea34 -p tcp -m tcp --dport 80 -j ACCEPT
-A DOCKER ! -i br-27363a38ea34 -o br-27363a38ea34 -j DROP
-A DOCKER-BRIDGE -o br-27363a38ea34 -j DOCKER
-A DOCKER-CT -o br-27363a38ea34 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
-A DOCKER-FORWARD -j DOCKER-CT
-A DOCKER-FORWARD -j DOCKER-INTERNAL
-A DOCKER-FORWARD -j DOCKER-BRIDGE
-A DOCKER-FORWARD -i br-27363a38ea34 -j ACCEPT
```

The filter table has the same layout as IPv4's, which *Filtering traffic to containers* took apart:

- `FORWARD` jumps to `DOCKER-USER` (empty, yours) and then `DOCKER-FORWARD`.
- `DOCKER-FORWARD` runs `DOCKER-CT` (replies to connections the containers made are accepted), `DOCKER-INTERNAL` (empty: no internal network), `DOCKER-BRIDGE` (one jump to `DOCKER` per bridge), and finally accepts anything coming out of the bridge.
- `DOCKER` accepts TCP port 80 to `fdc5:4d9d:f7ae::4` from outside the bridge, and drops everything else going into the bridge from outside.

```console runnable
$ sudo ip6tables -t raw -S
-P PREROUTING ACCEPT
-P OUTPUT ACCEPT
-A PREROUTING -d fdc5:4d9d:f7ae::2/128 ! -i br-27363a38ea34 -j DROP
-A PREROUTING -d fdc5:4d9d:f7ae::3/128 ! -i br-27363a38ea34 -j DROP
-A PREROUTING -d fdc5:4d9d:f7ae::4/128 ! -i br-27363a38ea34 -j DROP
```

The raw table has one rule per container address: drop a packet for that address unless it arrives on the bridge. The raw table runs before routing and before NAT, so a packet sent straight to a container's address from another interface dies here. A packet for the published port is addressed to the node, so it passes, and DNAT sends it to the container afterwards. This is the rule behind a sentence of the docs (from the docs):

> By default, remote hosts are not allowed direct access to container IP addresses in Docker's Linux bridge networks. They can only access ports published to host IP addresses.

## Reaching another IPv6 host

The sandbox's LAN has no IPv6, so switch it on for this section. Each node is a container with its own network namespace, so the sysctl below changes only that node:

```console runnable
$ sudo sysctl -w net.ipv6.conf.eth0.disable_ipv6=0; sudo ip -6 addr add fd99::1/64 dev eth0 nodad; ssh node2 'sudo sysctl -w net.ipv6.conf.eth0.disable_ipv6=0; sudo ip -6 addr add fd99::2/64 dev eth0 nodad'; ping -c1 -W2 fd99::2 | head -2
net.ipv6.conf.eth0.disable_ipv6 = 0
net.ipv6.conf.eth0.disable_ipv6 = 0
PING fd99::2 (fd99::2) 56 data bytes
64 bytes from fd99::2: icmp_seq=1 ttl=64 time=0.066 ms
```

- `sysctl -w net.ipv6.conf.eth0.disable_ipv6=0` turns IPv6 on for eth0, on node1 and then on node2 over ssh.
- `ip -6 addr add fd99::1/64 dev eth0 nodad`: a ULA address of your own on each node, `fd99::1` and `fd99::2`, without the Duplicate Address Detection delay.
- The ping proves the two nodes reach each other.

A web server on node2 that logs each client:

```console runnable
$ ssh node2 'setsid -f python3 -m http.server 8000 --bind :: --directory /tmp > /tmp/h.log 2>&1 < /dev/null'; sleep 1; ssh node2 'ss -lnt | grep 8000'
LISTEN 0      5                  *:8000             *:*
```

`python3 -m http.server 8000 --bind ::` listens on every address of both families (`*:8000`), and `setsid -f` keeps it running after ssh returns.

### Masquerading

```console runnable
$ docker exec c6 wget -qO /dev/null 'http://[fd99::2]:8000/' && echo fetched; ssh node2 'cat /tmp/h.log'
fetched
fd99::1 - - [30/Sep/2026 23:00:24] "GET / HTTP/1.1" 200 -
```

c6 fetched the page, and node2 logged the client as `fd99::1`, node1's LAN address, not c6's `fdc5:4d9d:f7ae::3`. That's the MASQUERADE rule. conntrack shows the translation:

```console runnable
$ sudo conntrack -L -f ipv6 -p tcp --dport 8000 2>/dev/null
tcp      6 119 TIME_WAIT src=fdc5:4d9d:f7ae::3 dst=fd99::2 sport=43872 dport=8000 src=fd99::2 dst=fd99::1 sport=8000 dport=43872 [ASSURED] mark=0 use=1
```

- The first tuple is the connection as c6 sent it: `src=fdc5:4d9d:f7ae::3 dst=fd99::2 sport=43872 dport=8000`.
- The second is the reply the node expects: from `fd99::2` to `dst=fd99::1`, node1's address. conntrack rewrites that reply back to c6.
- `119` is the seconds left before the entry expires, and `TIME_WAIT` and `[ASSURED]` say the connection finished after traffic in both directions.

Docker also turned on forwarding for both families when it started; without it nothing would pass between eth0 and a bridge:

```console runnable
$ cat /proc/sys/net/ipv6/conf/all/forwarding /proc/sys/net/ipv4/ip_forward
1
1
```

`net.ipv6.conf.all.forwarding` and `net.ipv4.ip_forward` are both `1`.

### The published port from the LAN

```console runnable
$ ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' 'http://[fd99::1]:8086/'"; docker logs pub6 2>/dev/null | grep HTTP | tail -1 | cut -d' ' -f1
200
fd99::2
```

node2 reached the published port at node1's LAN address, `[fd99::1]:8086`, and nginx logged the client as `fd99::2`. DNAT changes only the destination, so the container sees the real client, and no docker-proxy is involved.

### Direct routing is blocked

Give node2 a route to the container subnet through node1, and try the container's own address:

```console runnable
$ ssh node2 'sudo ip -6 route add fdc5:4d9d:f7ae::/64 via fd99::1'; ip6=$(docker inspect -f '{{.NetworkSettings.Networks.ip6net.GlobalIPv6Address}}' pub6); ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 'http://[$ip6]/'"; sudo ip6tables -t raw -S PREROUTING -v | grep DROP
000
-A PREROUTING -d fdc5:4d9d:f7ae::2/128 ! -i br-27363a38ea34 -c 0 0 -j DROP
-A PREROUTING -d fdc5:4d9d:f7ae::3/128 ! -i br-27363a38ea34 -c 0 0 -j DROP
-A PREROUTING -d fdc5:4d9d:f7ae::4/128 ! -i br-27363a38ea34 -c 3 240 -j DROP
```

`000` is curl's code for "no response" before `--max-time 3`. The raw table's counters (`-c packets bytes`) show why: the rule for `fdc5:4d9d:f7ae::4` dropped 3 packets, 240 bytes. Those are node2's SYN and two retransmissions, 80 bytes each: a 40-byte IPv6 header and a 40-byte TCP header with its options.

The docs contradict themselves here. The *Gateway modes* section says (from the docs):

> Other published container ports in `routed` and `nat` networks are always accessible from remote hosts using direct routing, unless the Docker host's firewall has additional restrictions.

Port 80 is published and the network is in `nat` mode, yet node2 was blocked. The *Direct routing to containers in bridge networks* section quoted earlier describes what 29.8.1 does. It also names the ways to allow it: the daemon option `allow-direct-routing` for every network, or the network option `com.docker.network.bridge.trusted_host_interfaces` for chosen host interfaces. For IPv6, the better answer is usually to stop translating altogether.

```quiz
id: v6-nat
question: "c6, at fdc5:4d9d:f7ae::3 on a network created with `--ipv6` and no other options, fetches a page from fd99::2, another machine on the LAN. node1's LAN address is fd99::1. Which client address does the server log?"
options:
  - text: "fd99::1, node1's LAN address"
    correct: true
  - text: "fdc5:4d9d:f7ae::3, c6's own address"
    why: "That needs gateway mode routed for IPv6. By default Docker masquerades IPv6 too."
  - text: "fdc5:4d9d:f7ae::1, the bridge's address"
    why: "That's what a container sees when the node connects to it through docker-proxy. Outgoing traffic is masqueraded to the outgoing interface's address."
  - text: "Nothing: containers can't open IPv6 connections to other machines"
    why: "They can, once the network has IPv6 and the node has IPv6 on the way out."
explain: "The POSTROUTING rule `-s fdc5:4d9d:f7ae::/64 ! -o br-… -j MASQUERADE` rewrites the source to eth0's address, and conntrack's reply tuple shows dst=fd99::1."
```

## Routed mode: IPv6 without NAT

With IPv6 there are enough addresses to give every container a real one, so NAT is often the wrong tool. The bridge driver has a gateway mode per family (from the docs):

> The default is `nat`, NAT and masquerading rules are set up for each published container port. Packets leaving the host will use a host address.
>
> With mode `routed`, no NAT or masquerading rules are set up, but firewall rules are still set up so that only published container ports are accessible. Outgoing packets from the container will use the container's address, not a host address.

The docs' example uses routed mode for IPv6 and keeps `nat` for IPv4. The same network with a ULA subnet:

```console runnable
$ docker network create --ipv6 --subnet fd00:db8:9::/64 -o com.docker.network.bridge.gateway_mode_ipv6=routed r6; docker network inspect -f '{{json .Options}} {{json .IPAM.Config}}' r6
4a0a780d0df5aadda5d9779a53c98f46dd3f3ebc55c907486cc4aa4d4bd40ebb
{"com.docker.network.bridge.gateway_mode_ipv6":"routed"} [{"Subnet":"fd00:db8:9::/64","Gateway":"fd00:db8:9::1"},{"Subnet":"172.20.0.0/16","Gateway":"172.20.0.1"}]
```

- `-o com.docker.network.bridge.gateway_mode_ipv6=routed` is a driver option, so it's recorded in `Options`, unlike `--ipv6`.
- `.IPAM.Config` lists the IPv6 subnet you gave first, then the IPv4 subnet from the pool.

Two web servers: rweb publishes port 80, rclosed publishes nothing.

```console runnable
$ docker run -d --name rweb --network r6 -p 8080:80 nginx:alpine; docker run -d --name rclosed --network r6 nginx:alpine; docker port rweb; docker inspect -f '{{json .NetworkSettings.Ports}}' rweb
eae0a1f5d4a42e8323c149aba3fee53ccd5926acaa17676019255d47f9b75683
c19ebc352131c33e233ef6f4e0964f61f497aa7b8b3eb8682abad62c8dd69775
80/tcp -> 0.0.0.0:8080
80/tcp -> [::]:
{"80/tcp":[{"HostIp":"0.0.0.0","HostPort":"8080"},{"HostIp":"::","HostPort":""}]}
```

`80/tcp -> [::]:` has no host port, and `.NetworkSettings.Ports` has `"HostPort":""` for `::`, exactly as the docs' example shows. The docs explain (from the docs):

> In `routed` mode, a host port in a `-p` or `--publish` port mapping is not used, and the host address is only used to decide whether to apply the mapping to IPv4 or IPv6.

So `-p 8080:80` means two things here: port 8080 on the node's IPv4 addresses (the IPv4 half is still `nat`), and port 80 on the container's own IPv6 address.

### From the LAN

In routed mode, the other machine must know where the subnet is. node2 gets a route to `fd00:db8:9::/64` through node1:

```console runnable
$ ssh node2 'sudo ip -6 route add fd00:db8:9::/64 via fd99::1; ip -6 route show dev eth0'
fd00:db8:9::/64 via fd99::1 metric 1024 pref medium
fd99::/64 proto kernel metric 256 pref medium
fe80::/64 proto kernel metric 256 pref medium
```

- `fd00:db8:9::/64 via fd99::1 metric 1024`: the new route.
- `fd99::/64 proto kernel`: the route the kernel made for node2's own address.
- `fe80::/64`: link-local.

On a real network the route would come from a router, a static route or BGP, as the docs put it: "static routes, Border Gateway Protocol (BGP), or any other means appropriate for your network".

```console runnable
$ for u in 'http://[fd00:db8:9::2]/' 'http://[fd00:db8:9::3]/' 'http://[fd99::1]:8080/' 'http://172.19.0.3:8080/'; do ssh node2 "curl -s -o /dev/null -w '%{http_code} $u\n' --max-time 3 '$u'"; done
200 http://[fd00:db8:9::2]/
000 http://[fd00:db8:9::3]/
000 http://[fd99::1]:8080/
200 http://172.19.0.3:8080/
```

| URL from node2 | Result | Why |
| --- | --- | --- |
| `[fd00:db8:9::2]/` | `200` | rweb's own address, port 80: published, so the firewall lets it in. |
| `[fd00:db8:9::3]/` | `000` | rclosed publishes nothing, so the DROP rule stops it. |
| `[fd99::1]:8080/` | `000` | The host port isn't used for IPv6 in routed mode: nothing listens there. |
| `172.19.0.3:8080/` | `200` | IPv4 is still `nat`: the host port works. |

```console runnable
$ docker logs rweb 2>/dev/null | grep HTTP | cut -d' ' -f1
fd99::2
172.19.0.4
```

nginx logged `fd99::2` for the IPv6 request, node2's real address, and `172.19.0.4` for the IPv4 one: DNAT keeps the client's address too.

```console runnable
$ ssh node2 'ping -c1 -W2 fd00:db8:9::3; ping -c1 -W2 fd00:db8:9::2' | grep -E '^PING|transmitted'
PING fd00:db8:9::3 (fd00:db8:9::3) 56 data bytes
1 packets transmitted, 1 received, 0% packet loss, time 0ms
PING fd00:db8:9::2 (fd00:db8:9::2) 56 data bytes
1 packets transmitted, 1 received, 0% packet loss, time 0ms
```

Both containers answer ping, rclosed included. The rules show why:

```console runnable
$ br=br-$(docker network inspect -f '{{.Id}}' r6 | cut -c1-12); sudo ip6tables -S | grep $br; sudo ip6tables -t raw -S | grep -c $br
-A DOCKER -d fd00:db8:9::2/128 ! -i br-4a0a780d0df5 -o br-4a0a780d0df5 -p tcp -m tcp --dport 80 -j ACCEPT
-A DOCKER -o br-4a0a780d0df5 -p ipv6-icmp -j ACCEPT
-A DOCKER ! -i br-4a0a780d0df5 -o br-4a0a780d0df5 -j DROP
-A DOCKER-BRIDGE -o br-4a0a780d0df5 -j DOCKER
-A DOCKER-CT -o br-4a0a780d0df5 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
-A DOCKER-FORWARD -i br-4a0a780d0df5 -j ACCEPT
0
```

- `-A DOCKER -d fd00:db8:9::2/128 ! -i br-4a0a780d0df5 -o br-4a0a780d0df5 -p tcp -m tcp --dport 80 -j ACCEPT`: the published port, on the container's address.
- `-A DOCKER -o br-4a0a780d0df5 -p ipv6-icmp -j ACCEPT`: every ICMPv6 message into a routed network is accepted, for every container. IPv6 needs ICMPv6 to work (Packet Too Big messages carry path MTU discovery, for one), and ping comes along with it.
- `-A DOCKER ! -i br-4a0a780d0df5 -o br-4a0a780d0df5 -j DROP`: everything else from outside is dropped.
- The last three rules are the same chain jumps as in `nat` mode.
- `0`: no raw-table rules for this bridge. Direct access is the whole point of routed mode, so the raw drops are gone.

### Outgoing traffic

```console runnable
$ docker exec rweb wget -qO /dev/null 'http://[fd99::2]:8000/' && echo fetched; ssh node2 'tail -1 /tmp/h.log'; sudo ip6tables -t nat -S POSTROUTING
fetched
fd00:db8:9::2 - - [30/Sep/2026 23:01:12] "GET / HTTP/1.1" 200 -
-P POSTROUTING ACCEPT
-A POSTROUTING -s fdc5:4d9d:f7ae::/64 ! -o br-27363a38ea34 -j MASQUERADE
```

node2 logged rweb's own address, `fd00:db8:9::2`. POSTROUTING still has only ip6net's MASQUERADE rule; r6 has none. For this to work, node2 needed its route back to `fd00:db8:9::/64`: without it, the reply would follow node2's default route.

### An IPv6-only port mapping

The docs' last trick (from the docs):

> Alternatively, to make the mapping IPv6-only, disabling IPv4 access to the container's port 80, use the unspecified IPv6 address `[::]` and do not include a host port number

```console runnable
$ docker run -d --name r6only --network r6 -p '[::]::80' nginx:alpine; docker inspect -f '{{json .NetworkSettings.Ports}}' r6only; docker port r6only
8709136d87cdee1b40fcfd53ea6079bb8a9fc0677daccd3352febc5f947d13b2
{"80/tcp":[{"HostIp":"::","HostPort":""}]}
80/tcp -> [::]:
```

Only the `::` entry: port 80 is open on the container's IPv6 address and nothing is published on IPv4.

```quiz
id: routed-unpublished
question: "On a network with `gateway_mode_ipv6=routed`, rclosed runs nginx on port 80 and publishes nothing. A LAN host has a route to the network's subnet through the Docker host. What happens when it pings rclosed's IPv6 address, and when it curls port 80 there?"
options:
  - text: "The ping is answered; the curl gets no answer"
    correct: true
  - text: "Both work: routed mode means no firewall"
    why: "Routed mode drops NAT, not the firewall. Only published ports are accepted."
  - text: "Neither works: an unpublished container can't be reached at all"
    why: "The DOCKER chain accepts every ICMPv6 message into a routed network."
  - text: "Both fail, because the raw table drops packets for container addresses"
    why: "Routed networks have no raw-table drop rules."
explain: "`-o br-… -p ipv6-icmp -j ACCEPT` lets ping in for every container, while TCP to an unpublished port falls through to `! -i br-… -o br-… -j DROP`."
```

```command
id: gateway-mode-v6
question: "Create network **edge6** with IPv6, the subnet `fd00:db8:77::/64`, and routed mode for IPv6 only."
accept:
  - docker network create --ipv6 --subnet fd00:db8:77::/64 -o com.docker.network.bridge.gateway_mode_ipv6=routed edge6
pattern: '^docker network create (?=(.* )?--ipv6 )(?=(.* )?--subnet[ =]fd00:db8:77::/64 )(?=(.* )?(-o|--opt)[ =]com\.docker\.network\.bridge\.gateway_mode_ipv6=routed )((--ipv6|--subnet[ =]fd00:db8:77::/64|(-o|--opt)[ =]com\.docker\.network\.bridge\.gateway_mode_ipv6=routed|(-d|--driver)[ =]bridge) ){3,4}edge6$'
placeholder: docker network create …
```

## The default bridge

`docker network create` doesn't touch the default bridge; daemon.json does (from the docs):

> - Option `ipv6` is required.
> - Option `bip6` is optional, it specifies the address of the default bridge, which will be used as the default gateway by containers. It also specifies the subnet for the bridge network.
> - Option `fixed-cidr-v6` is optional, it specifies the address range Docker may automatically allocate to containers.
> - Option `default-gateway-v6` is optional. If unspecified, the default is the first address in the `fixed-cidr-v6` subnet.

And one limit (from the docs): "IPv4 address configuration cannot be disabled in the default bridge network."

The starting point:

```console runnable
$ cat /etc/docker/daemon.json; docker network inspect -f '{{.EnableIPv6}} {{json .IPAM.Config}}' bridge; ip -6 addr show docker0
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
false [{"Subnet":"172.17.0.0/16","Gateway":"172.17.0.1"}]
12: docker0: <NO-CARRIER,BROADCAST,MULTICAST,UP> mtu 1500 qdisc noqueue state DOWN group default
    inet6 fe80::2072:b1ff:fe8f:6e6b/64 scope link proto kernel_ll
       valid_lft forever preferred_lft forever
```

The node's daemon.json has only the sandbox's settings; the default bridge has `EnableIPv6` false and one IPv4 subnet, and docker0 has only the kernel's link-local address (`proto kernel_ll`).

### ipv6 and fixed-cidr-v6

```console runnable
$ jq '. + {"ipv6": true, "fixed-cidr-v6": "fd00:b1::/64"}' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart; docker network inspect -f '{{.EnableIPv6}} {{json .IPAM.Config}}' bridge
true [{"Subnet":"172.17.0.0/16","Gateway":"172.17.0.1"},{"Subnet":"fd00:b1::/64","IPRange":"fd00:b1::/64","Gateway":"fd00:b1::1"}]
```

`jq '. + {…}'` adds the two keys, `sudo mv` puts the result in place of the file, and `sudo sandbox-dockerd restart` restarts the daemon, which reads daemon.json only when it starts. Now there's a second IPAM entry: `Subnet` and `IPRange` are both `fd00:b1::/64`. `IPRange` is `fixed-cidr-v6`, the range containers get addresses from; with no `bip6`, it's also the subnet.

```console runnable
$ ip -6 addr show docker0
12: docker0: <NO-CARRIER,BROADCAST,MULTICAST,UP> mtu 1500 qdisc noqueue state DOWN group default
    inet6 fd00:b1::1/64 scope global nodad
       valid_lft forever preferred_lft forever
    inet6 fe80::2072:b1ff:fe8f:6e6b/64 scope link proto kernel_ll
       valid_lft forever preferred_lft forever
```

docker0 got `fd00:b1::1/64`, the first address in the range, with `nodad`, next to its link-local address.

```console runnable
$ docker run --rm alpine:3.22 sh -c 'ip -6 addr show eth0; ip -6 route'
11: eth0@if548: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 state UP
    inet6 fd00:b1::2/64 scope global flags 02
       valid_lft forever preferred_lft forever
    inet6 fe80::345d:caff:fe18:2d94/64 scope link tentative
       valid_lft forever preferred_lft forever
fd00:b1::/64 dev eth0  metric 256
fe80::/64 dev eth0  metric 256
default via fd00:b1::1 dev eth0  metric 1024
```

A container on the default bridge got `fd00:b1::2` and a default route via `fd00:b1::1`. The docs' sample output shows `IP: 2001:db8:1::242:ac12:2`, an address built from the MAC address `02:42:ac:12:00:02`. In 29.8.1 the address is simply the next free one, and MAC addresses are random.

```console runnable
$ docker run -d --name b1 -p 8089:80 nginx:alpine; docker port b1; docker inspect -f '{{.NetworkSettings.Networks.bridge.GlobalIPv6Address}} {{.NetworkSettings.Networks.bridge.IPv6Gateway}}' b1; curl -s -o /dev/null -w '%{http_code}\n' 'http://[::1]:8089/'; docker rm -f -v b1 >/dev/null
c0d897ecc768d62876f6af38401ccf937f7cba9de2c4708a30351ee52b7430b1
80/tcp -> 0.0.0.0:8089
80/tcp -> [::]:8089
fd00:b1::2 fd00:b1::1
200
```

Publishing on the default bridge works in both families too: `[::]:8089`, and a `200` from `[::1]`.

### A subnet that outlives its setting

Now delete `fixed-cidr-v6` and restart:

```console runnable
$ jq 'del(.["fixed-cidr-v6"])' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart; docker network inspect -f '{{.EnableIPv6}} {{json .IPAM.Config}}' bridge; docker network create --ipv6 after; docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}} {{end}}' after; docker network rm after
true [{"Subnet":"172.17.0.0/16","Gateway":"172.17.0.1"},{"Subnet":"fd00:b1::/64","Gateway":"fd00:b1::1"}]
fa6a0443441e0a7d8623b6b2d5a8073f399a6a7afa8c2fea7dfb6cff0a11f869
172.18.0.0/16 fdc5:4d9d:f7ae::/64
after
```

The default bridge kept `fd00:b1::/64` (only `IPRange` went away). A new `--ipv6` network got `fdc5:4d9d:f7ae::/64`, the ULA pool's first `/64`, since the default bridge's subnet doesn't come from the pool. Why did the subnet survive? With no `bip6`, the daemon reads the bridge's current addresses (from the source, `daemon_unix.go`, in `getDefaultBridgeIPAMConf`):

```go
	if cfgBIP, cfgBIPOpt := opts.bip(); cfgBIP != "" {
		if bIP, bIPNet, err = net.ParseCIDR(cfgBIP); err != nil {
			return nil, errors.Wrap(err, "parse "+cfgBIPOpt+" failed")
		}
	} else {
		if bIP, bIPNet, err = selectBIP(userManagedBridge, bridgeName, opts.nlFamily(), fCidrIP, fCidrIPNet); err != nil {
			return nil, err
		}
	}
```

```go
// selectBIP searches the addresses from family on bridge bridgeName for:
// - An address that encompasses fCidrNet if there is one.
// - Else, an address that is within fCidrNet if there is one.
// - Else, any address, if there is one.
//
// If an address is found, the bridge is docker managed (docker0), and the
// bridge address is not compatible with current fixed-cidr/bip configuration,
// the address is ignored or modified accordingly, so that the current config
// can take effect.
//
// If there is an address, it's returned as bIP with its subnet in canonical
// form in bIPNet.
func selectBIP(
	userManagedBridge bool,
	bridgeName string,
	family int,
	fCidrIP net.IP,
	fCidrNet *net.IPNet,
) (bIP net.IP, bIPNet *net.IPNet, err error) {
	bridgeNws, err := ifaceAddrs(bridgeName, family)
	if err != nil {
		return nil, nil, errors.Wrap(err, "list bridge addresses failed")
	}
	// For IPv6, ignore the kernel-assigned link-local address. Remove all
	// link-local addresses, unless fixed-cidr-v6 has the standard link-local
	// prefix. (If fixed-cidr-v6 is the standard LL prefix, the kernel-assigned
	// address is likely to be used instead of an IPAM assigned address.)
	if family == netlink.FAMILY_V6 && (fCidrIP == nil || !isStandardLL(fCidrIP)) {
		bridgeNws = slices.DeleteFunc(bridgeNws, func(nlAddr netlink.Addr) bool {
			return isStandardLL(nlAddr.IP)
		})
	}
	if len(bridgeNws) > 0 {
		// Pick any address from the bridge as a starting point.
		nw := bridgeNws[0].IPNet
```

`selectBIP` lists docker0's addresses in the family, drops the kernel's link-local ones, and starts from the first address left. docker0 still carried `fd00:b1::1/64` from the last run, so the subnet stayed. The rest of the function only moves away from that address when `fixed-cidr-v6` points somewhere else. To really start over, stop the daemon and delete docker0 while it's down, as *A clean docker0* below does.

### The docs' own example fails

The docs' daemon.json example, with documentation addresses:

```console runnable
$ jq '. + {"bip6": "2001:db8::1111/64", "fixed-cidr-v6": "2001:db8::/64", "default-gateway-v6": "2001:db8:abcd::89"}' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json && jq -c . /etc/docker/daemon.json; dockerd --validate --config-file /etc/docker/daemon.json
{"hosts":["unix:///var/run/docker.sock"],"registry-mirrors":["http://mirror:5000"],"ipv6":true,"bip6":"2001:db8::1111/64","fixed-cidr-v6":"2001:db8::/64","default-gateway-v6":"2001:db8:abcd::89"}
configuration OK
```

`jq -c .` prints the merged file on one line, and `dockerd --validate` says `configuration OK`. Restart:

```console runnable
$ sudo sandbox-dockerd restart; echo "exit $?"; grep -E 'level=(error|fatal)|failed to start' /var/log/dockerd.log | tail -2
dockerd exited as it started, three times. See: sandbox-dockerd logs
exit 1
time="2026-09-30T23:01:44.806870093Z" level=info msg="Daemon shutdown complete" error="failed to start daemon: Error initializing network controller: error creating default \"bridge\" network: auxiliary address: (DefaultGatewayIPv6:2001:db8:abcd::89) must belong to the master pool: 2001:db8::/64"
failed to start daemon: Error initializing network controller: error creating default "bridge" network: auxiliary address: (DefaultGatewayIPv6:2001:db8:abcd::89) must belong to the master pool: 2001:db8::/64
```

The daemon exited three times, and the last log line says why: `auxiliary address: (DefaultGatewayIPv6:2001:db8:abcd::89) must belong to the master pool: 2001:db8::/64`. The line before it is the same error inside the daemon's `Daemon shutdown complete` message.

`default-gateway-v6` becomes an *auxiliary address* named `DefaultGatewayIPv6` in the default bridge's IPAM configuration (from the source, `daemon_unix.go`, at the end of `getDefaultBridgeIPAMConf`):

```go
	if defGw, _, auxAddrLabel := opts.defGw(); defGw != nil {
		ipamConf.AuxAddresses[auxAddrLabel] = defGw.String()
	}
```

and every auxiliary address must be inside the network's subnet (from the source, `network.go`):

```go
		// Auxiliary addresses must be part of the master address pool.
		// If they fall into the container addressable pool, reserve them.
		if cfg.AuxAddresses != nil {
			var ip net.IP
			d.IPAMData.AuxAddresses = make(map[string]*net.IPNet, len(cfg.AuxAddresses))
			for k, v := range cfg.AuxAddresses {
				if ip = net.ParseIP(v); ip == nil {
					return nil, types.InvalidParameterErrorf("non parsable secondary ip address (%s:%s) passed for network %s", k, v, n.Name())
				}
				if !d.Pool.Contains(ip) {
					return nil, types.ForbiddenErrorf("auxiliary address: (%s:%s) must belong to the master pool: %s", k, v, d.Pool)
				}
				// Attempt reservation in the container addressable pool, silent the error if address does not belong to that pool
				if d.IPAMData.AuxAddresses[k], _, err = ipam.RequestAddress(d.PoolID, ip, nil); err != nil && !errors.Is(err, ipamapi.ErrIPOutOfRange) {
					return nil, types.InternalErrorf("failed to allocate secondary ip address (%s:%s): %v", k, v, err)
				}
			}
		}
```

`bip6` makes the subnet `2001:db8::/64`, and `2001:db8:abcd::89` isn't in it. `dockerd --validate` checks the file's syntax and each value, not this, because this is only checked when the bridge network is built. Move the gateway inside the subnet:

```console runnable
$ jq '.["default-gateway-v6"] = "2001:db8::89"' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart; docker network inspect -f '{{.EnableIPv6}} {{json .IPAM.Config}}' bridge; ip -6 addr show docker0 | grep inet6
true [{"Subnet":"172.17.0.0/16","Gateway":"172.17.0.1"},{"Subnet":"2001:db8::/64","IPRange":"2001:db8::/64","Gateway":"2001:db8::1111","AuxiliaryAddresses":{"DefaultGatewayIPv6":"2001:db8::89"}}]
    inet6 2001:db8::1111/64 scope global nodad
    inet6 fe80::2072:b1ff:fe8f:6e6b/64 scope link proto kernel_ll
```

The daemon starts. The IPAM entry now has everything:

- `Subnet` `2001:db8::/64`, from `bip6`.
- `IPRange` `2001:db8::/64`, from `fixed-cidr-v6`.
- `Gateway` `2001:db8::1111`: `bip6`'s address, the bridge's own. docker0 has it.
- `AuxiliaryAddresses` `{"DefaultGatewayIPv6":"2001:db8::89"}`: reserved, so no container gets it.

```console runnable
$ docker run --rm alpine:3.22 sh -c 'ip -6 addr show eth0 | grep global; ip -6 route; ping -c1 -W2 2001:db8::89 | grep transmitted; ip -6 neigh'
    inet6 2001:db8::1/64 scope global flags 02
2001:db8::/64 dev eth0  metric 256
fe80::/64 dev eth0  metric 256
default via 2001:db8::89 dev eth0  metric 1024
1 packets transmitted, 0 packets received, 100% packet loss
2001:db8::89 dev eth0  ref 1 used 0/0/0 probes 5 INCOMPLETE
```

- The container got `2001:db8::1`, the lowest free address: `::1111` is the bridge's.
- Its default route goes via `2001:db8::89`, the `default-gateway-v6`, not via the bridge.
- The ping to `2001:db8::89` got no answer, and the neighbour table shows `INCOMPLETE` after 5 probes: nothing on the bridge has that address.

`default-gateway-v6` names a router that you run on the bridge's subnet. Docker only points containers at it. Without it, containers use the bridge's address, as they did with `fd00:b1::1`. (And `2001:db8::/32` is the documentation range: fine for the docs, unroutable in real life.)

### ipv6 off wins

```console runnable
$ jq '. + {"ipv6": false, "fixed-cidr-v6": "fd00:b1::/64"} | del(.bip6, .["default-gateway-v6"])' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json && jq -c . /etc/docker/daemon.json && sudo sandbox-dockerd restart; docker network inspect -f '{{.EnableIPv6}} {{json .IPAM.Config}}' bridge
{"hosts":["unix:///var/run/docker.sock"],"registry-mirrors":["http://mirror:5000"],"ipv6":false,"fixed-cidr-v6":"fd00:b1::/64"}
false [{"Subnet":"172.17.0.0/16","Gateway":"172.17.0.1"}]
```

`fixed-cidr-v6` without `"ipv6": true` is ignored without a word: the default bridge stays IPv4-only.

```console runnable
$ sudo sandbox-dockerd config-reset; cat /etc/docker/daemon.json; docker network inspect -f '{{.EnableIPv6}} {{json .IPAM.Config}}' bridge
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
false [{"Subnet":"172.17.0.0/16","Gateway":"172.17.0.1"}]
```

`sudo sandbox-dockerd config-reset` puts back the sandbox's original daemon.json and restarts the daemon.

### A clean docker0

```console runnable
$ cat /etc/docker/daemon.json; docker network inspect -f '{{.EnableIPv6}}' bridge; ip -6 addr show docker0 | grep inet6; cat /proc/sys/net/ipv6/conf/docker0/disable_ipv6
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
false
0
```

The original file, `EnableIPv6` false, no IPv6 address at all on docker0 (the `grep inet6` printed nothing), and `disable_ipv6` `0`. Now `"ipv6": true` on its own:

```console runnable
$ jq '. + {"ipv6": true}' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart; docker network inspect -f '{{json .IPAM.Config}}' bridge
[{"Subnet":"172.17.0.0/16","Gateway":"172.17.0.1"},{"Subnet":"fdc5:4d9d:f7ae::/64","Gateway":"fdc5:4d9d:f7ae::1"}]
```

With no `bip6`, no `fixed-cidr-v6` and no address on docker0, the default bridge takes the first `/64` of the ULA pool. The docs say it (from the docs): "If no `bip6` or `fixed-cidr-v6` is specified, a ULA prefix will be chosen."

```console runnable
$ sudo sandbox-dockerd stop; sudo ip link delete docker0; sudo sandbox-dockerd start; docker network inspect -f '{{json .IPAM.Config}}' bridge; ip -6 addr show docker0 | grep inet6
[{"Subnet":"172.17.0.0/16","Gateway":"172.17.0.1"},{"Subnet":"fdc5:4d9d:f7ae::/64","Gateway":"fdc5:4d9d:f7ae::1"}]
    inet6 fdc5:4d9d:f7ae::1/64 scope global nodad
```

`sudo sandbox-dockerd stop`, then `sudo ip link delete docker0` while the daemon is down, then `sudo sandbox-dockerd start`: the same `/64`, because the prefix comes from the engine ID and `::/64` is the pool's first free piece.

```console runnable
$ docker network create --ipv6 after; docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}} {{end}}' after; docker network rm after
e35623677c6487f42b51324dc01fd16bd3a01b056bb160f30a085b1fafa1efad
172.18.0.0/16 fdc5:4d9d:f7ae:1::/64
after
```

A new network now starts at `:1::/64`: the default bridge holds the first one.

```console runnable
$ sudo sandbox-dockerd config-reset; sudo sandbox-dockerd stop; sudo ip link delete docker0; sudo sandbox-dockerd start; docker network inspect -f '{{.EnableIPv6}} {{json .IPAM.Config}}' bridge; ip -6 addr show docker0 | grep -c global
false [{"Subnet":"172.17.0.0/16","Gateway":"172.17.0.1"}]
0
```

The full reset: the original daemon.json, and docker0 deleted while the daemon is down. The default bridge is IPv4-only again and docker0 has no global IPv6 address (`0`).

```quiz
id: default-gw-v6
question: "daemon.json has `\"ipv6\": true`, `\"bip6\": \"2001:db8::1111/64\"`, `\"fixed-cidr-v6\": \"2001:db8::/64\"` and `\"default-gateway-v6\": \"2001:db8:abcd::89\"`. `dockerd --validate` prints `configuration OK`. What happens at the next start?"
options:
  - text: "The daemon fails to start: the default gateway must be inside the bridge's subnet, 2001:db8::/64"
    correct: true
  - text: "It starts, and containers use 2001:db8:abcd::89 as their default gateway"
    why: "The gateway is stored as an auxiliary address, and auxiliary addresses must belong to the network's pool."
  - text: "It starts and ignores default-gateway-v6, using 2001:db8::1111"
    why: "It isn't ignored. Creating the default bridge fails, and so does the daemon."
  - text: "It starts, but containers get no IPv6 address"
    why: "It doesn't start at all."
explain: "`auxiliary address: (DefaultGatewayIPv6:2001:db8:abcd::89) must belong to the master pool: 2001:db8::/64`. --validate doesn't build networks, so it can't catch this."
```

## Address pools

To choose where subnets come from, the docs say (from the docs):

> To use different pools of IPv6 subnets for dynamic address allocation, you must manually configure address pools of the daemon to include:
>
> - The default IPv4 address pools
> - One or more IPv6 pools of your own

Their example, one IPv4 pool and one IPv6 pool, each giving 256 subnets:

```console runnable
$ jq '. + {"default-address-pools": [{"base": "172.17.0.0/16", "size": 24}, {"base": "2001:db8::/56", "size": 64}]}' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart; docker network inspect -f '{{json .IPAM.Config}}' bridge; for n in p1 p2 p3; do docker network create --ipv6 $n >/dev/null; docker network inspect -f '{{.Name}} {{range .IPAM.Config}}{{.Subnet}} {{end}}' $n; done; docker network rm p1 p2 p3
[{"Subnet":"172.17.0.0/24","Gateway":"172.17.0.1"}]
p1 172.17.1.0/24 2001:db8::/64
p2 172.17.2.0/24 2001:db8:0:1::/64
p3 172.17.3.0/24 2001:db8:0:2::/64
p1
p2
p3
```

- The default bridge moved to `172.17.0.0/24`, the first `/24` of the new IPv4 pool.
- p1, p2 and p3 got the next `/24`s and `2001:db8::/64`, `2001:db8:0:1::/64` and `2001:db8:0:2::/64`: `/64`s from the `/56`.
- No `fdc5:4d9d:f7ae` anywhere: the ULA prefix is added only when no pool is IPv6, as `networkOptions` showed.

What if you forget the IPv4 pools?

```console runnable
$ jq '.["default-address-pools"] = [{"base": "fd00:77::/56", "size": 64}]' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json && jq -c '.["default-address-pools"]' /etc/docker/daemon.json; sudo sandbox-dockerd restart; grep 'failed to start' /var/log/dockerd.log | tail -1
[{"base":"fd00:77::/56","size":64}]
dockerd exited as it started, three times. See: sandbox-dockerd logs
failed to start daemon: Error initializing network controller: error creating default "bridge" network: invalid address pool
```

The daemon won't start: `error creating default "bridge" network: invalid address pool`. The only pool is IPv6, and the default bridge, whose IPv4 can't be turned off, can't be created from it. Put an IPv4 pool back and it starts.

### IPv6 for every new network

`default-network-opts` in daemon.json sets driver options for every new network of a driver. `com.docker.network.enable_ipv6` is the option behind `--ipv6`:

```console runnable
$ sudo sandbox-dockerd config-reset; jq '. + {"default-network-opts": {"bridge": {"com.docker.network.enable_ipv6": "true"}}}' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart; docker network create dn1 >/dev/null; docker network create --ipv6=false dn2 >/dev/null; docker network inspect -f '{{.Name}} {{.EnableIPv6}} {{json .Options}}' dn1 dn2; docker network inspect -f '{{.EnableIPv6}}' bridge; docker network rm dn1 dn2
dn1 true {"com.docker.network.enable_ipv6":"true"}
dn2 false {}
false
dn1
dn2
```

- dn1, created with no flags, has `EnableIPv6` true, and the option shows in its `Options`.
- dn2, created with `--ipv6=false`, is IPv4-only: the flag beats the default.
- The default bridge is still `false`: the default options are for new networks, and the default bridge has its own `ipv6` key.

## ip6tables off

The docs warn (from the docs):

> Setting the `iptables` or `ip6tables` keys to `false` in daemon configuration, will prevent Docker from creating most of its `iptables` or `nftables` rules. But, this option is not appropriate for most users, it is likely to break container networking for the Docker Engine.
>
> For example, with Docker's firewalling disabled and no replacement rules, containers in bridge networks will not be able to access internet hosts by masquerading, but all of their ports will be accessible to hosts on the local network.

Try it on IPv6 only:

```console runnable
$ sudo sandbox-dockerd config-reset; jq '. + {"ip6tables": false}' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart; docker network create --ipv6 n6 >/dev/null; docker run -d --name p6 --network n6 -p 8090:80 nginx:alpine >/dev/null; sleep 1; docker port p6
80/tcp -> 0.0.0.0:8090
80/tcp -> [::]:8090
```

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' 'http://[::1]:8090/'; curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8090/; docker logs p6 2>/dev/null | grep HTTP | cut -d' ' -f1
200
200
fdc5:4d9d:f7ae::1
172.18.0.1
```

The published port still works in both families, and nginx saw the bridge's addresses: `docker-proxy` is doing all the IPv6 work on its own.

```console runnable
$ sudo ip6tables -t nat -S; sudo ip6tables -t raw -S; sudo ip6tables -S | grep -c br-
-P PREROUTING ACCEPT
-P INPUT ACCEPT
-P OUTPUT ACCEPT
-P POSTROUTING ACCEPT
-N DOCKER
-A PREROUTING -m addrtype --dst-type LOCAL -j DOCKER
-A OUTPUT ! -d ::1/128 -m addrtype --dst-type LOCAL -j DOCKER
-P PREROUTING ACCEPT
-P OUTPUT ACCEPT
0
```

- The nat table has only the base chains and the two jumps to DOCKER, and DOCKER is empty: no DNAT, no MASQUERADE.
- The raw table is empty: nothing blocks direct access to container addresses.
- `0`: no filter rule mentions a bridge.

```console runnable
$ sudo iptables -t nat -S | grep -c 'br-'
2
```

IPv4's nat table still has its two rules for the bridge, the MASQUERADE and the DNAT: `ip6tables` covers IPv6 only. With no MASQUERADE rule, a container's IPv6 packets would leave with its ULA source address, which nobody outside can answer, and with no filter or raw rules, every port of every container is open to a host with a route, as the docs warn.

The docs mention `ip6tables` once more, for Docker in Docker (from the docs):

> On a host using `xtables` (legacy `iptables`) instead of `nftables`, kernel module `ip6_tables` must be loaded before an IPv6 Docker network can be created, It is normally loaded automatically when Docker starts.
>
> However, if you running Docker in Docker that is not based on a recent version of the official `docker` image, you may need to run `modprobe ip6_tables` on your host. Alternatively, use daemon option `--ip6tables=false` to disable `ip6tables` for the containerized Docker Engine.

```console runnable
$ sudo ip6tables -V; sudo iptables -V
ip6tables v1.8.13 (nf_tables)
iptables v1.8.13 (nf_tables)
```

The sandbox's nodes are Docker in Docker, and their `ip6tables` and `iptables` are the `nf_tables` variants, so the `ip6_tables` module question doesn't come up here.

## IPv6 clients, IPv4-only containers

One more sentence from the docs (from the docs):

> Ports on the host's IPv6 addresses will map to the container's IPv4 address if no host IP is given in a port mapping, the bridge network is IPv4-only, and `--userland-proxy=true` (default).

```console runnable
$ docker network create v4net >/dev/null; docker run -d --name w4 --network v4net -p 8091:80 nginx:alpine >/dev/null; sleep 1; docker port w4; ps -eo args | grep '[d]ocker-proxy.*8091'
80/tcp -> 0.0.0.0:8091
80/tcp -> [::]:8091
/usr/bin/docker-proxy -proto tcp -host-ip 0.0.0.0 -host-port 8091 -container-ip 172.18.0.2 -container-port 80 -use-listen-fd
/usr/bin/docker-proxy -proto tcp -host-ip :: -host-port 8091 -container-ip 172.18.0.2 -container-port 80 -use-listen-fd
```

An IPv4-only network, yet `docker port` shows `[::]:8091` too, and both proxies forward to `172.18.0.2`.

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' 'http://[::1]:8091/'; docker logs w4 2>/dev/null | grep HTTP | cut -d' ' -f1; sudo ip6tables -t nat -S | grep -c 8091
200
172.18.0.1
0
```

An IPv6 client on `[::1]` got a `200`, nginx logged the proxy's `172.18.0.1`, and ip6tables has no rule for port 8091 (`0`). The IPv6 half exists only because docker-proxy listens on `::` and connects to the container over IPv4. With `--userland-proxy=false` it wouldn't be there, as the docs' third condition says.

## IPv6-only networks

The docs (from the docs):

> To skip IPv4 address configuration on the bridge and in its containers, create the network with option `--ipv4=false`, and enable IPv6 using `--ipv6`.

Forget `--ipv6`:

```console runnable
$ docker network create --ipv4=false only6x
Error response from daemon: IPv4 or IPv6 must be enabled
```

A network needs at least one family (from the source, `bridge_linux.go`):

```go
	// Parse the config.
	config, err := parseNetworkOptions(id, option)
	if err != nil {
		return err
	}

	if !config.EnableIPv4 && !config.EnableIPv6 {
		return types.InvalidParameterErrorf("IPv4 or IPv6 must be enabled")
	}
	if config.EnableIPv4 && (len(ipV4Data) == 0 || ipV4Data[0].Pool.String() == "0.0.0.0/0") {
		return types.InvalidParameterErrorf("ipv4 pool is empty")
	}
	if config.EnableIPv6 && (len(ipV6Data) == 0 || ipV6Data[0].Pool.String() == "::/0") {
		return types.InvalidParameterErrorf("ipv6 pool is empty")
	}
```

The same check refuses an enabled family with no pool (`ipv4 pool is empty`, `ipv6 pool is empty`).

```console runnable
$ docker network create --ipv6 --ipv4=false only6; docker network inspect -f '{{.EnableIPv4}} {{.EnableIPv6}} {{json .IPAM.Config}}' only6; br=br-$(docker network inspect -f '{{.Id}}' only6 | cut -c1-12); ip addr show $br | grep inet
255923f30d5aee5c2e72c5cfda19f967f8a6f861b367d7ab1f791b2e665bfc14
false true [{"Subnet":"fdc5:4d9d:f7ae::/64","Gateway":"fdc5:4d9d:f7ae::1"}]
    inet6 fdc5:4d9d:f7ae::1/64 scope global nodad
```

`false true`, one subnet, and the bridge has an `inet6` address and no `inet` one.

```console runnable
$ docker run -d --name solo --network only6 -p 8087:80 nginx:alpine; docker run -d --name soloc --network only6 alpine:3.22 sleep 1d; sleep 1; docker port solo; docker inspect -f '{{json .NetworkSettings.Networks.only6}}' solo | python3 -m json.tool | grep -E 'IPAddress|Gateway|IPv6'
67cd4adec8b9c6f609b45cfda7b837157fffb19bb341e96712e45cff36db6fe3
40a0184bb4a860ec239a9617fa855cebffc5405653e99c2070ebe53dc723acb2
80/tcp -> [::]:8087
    "Gateway": "",
    "IPAddress": "",
    "IPv6Gateway": "fdc5:4d9d:f7ae::1",
    "GlobalIPv6Address": "fdc5:4d9d:f7ae::2",
    "GlobalIPv6PrefixLen": 64,
```

- `docker port solo` shows only `[::]:8087`.
- `Gateway` and `IPAddress` are empty strings: no IPv4. The IPv6 fields are filled in as usual.

```console runnable
$ docker exec soloc ip addr show eth0; docker exec soloc ip -4 route | wc -l; docker exec soloc wget -qO /dev/null --timeout 3 http://172.19.0.2:5000/v2/; docker exec soloc wget -qO /dev/null --timeout 3 http://mirror:5000/v2/
11: eth0@if585: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UP
    link/ether 7a:65:0a:ab:a2:ed brd ff:ff:ff:ff:ff:ff
    inet6 fdc5:4d9d:f7ae::3/64 scope global flags 02
       valid_lft forever preferred_lft forever
    inet6 fe80::7865:aff:feab:a2ed/64 scope link tentative
       valid_lft forever preferred_lft forever
0
wget: can't connect to remote host (172.19.0.2): Network unreachable
wget: bad address 'mirror:5000'
```

- soloc's eth0 has only `inet6` lines.
- `ip -4 route | wc -l` is `0`: no IPv4 route at all.
- `wget` to the mirror's IPv4 address fails at once with `Network unreachable`: there's no route to try.
- `wget` to `mirror:5000` fails earlier still, with `bad address`: `mirror` is a name only the node's own resolver knows, and in the sandbox the embedded DNS server doesn't forward single-label names (the ndots rule in *Inside the embedded DNS server*, later in this module).

The embedded server itself still works: it's at `127.0.0.11` on the container's loopback interface, which has IPv4 even here.

```console runnable
$ docker exec soloc cat /etc/hosts; docker exec soloc wget -qO /dev/null --timeout 3 http://172.19.0.2:5000/v2/; docker exec soloc ping -c1 -W2 fdc5:4d9d:f7ae::1 | grep transmitted
127.0.0.1	localhost
::1	localhost ip6-localhost ip6-loopback
fe00::	ip6-localnet
ff00::	ip6-mcastprefix
ff02::1	ip6-allnodes
ff02::2	ip6-allrouters
fdc5:4d9d:f7ae::3	40a0184bb4a8
wget: can't connect to remote host (172.19.0.2): Network unreachable
1 packets transmitted, 1 packets received, 0% packet loss
```

The hosts file has the IPv6 lines and one line for the container's own IPv6 address, and no IPv4 line for it. IPv6 to the gateway works.

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8087/; curl -s -o /dev/null -w '%{http_code}\n' 'http://[::1]:8087/'; ps -eo args | grep '[d]ocker-proxy'; docker logs solo 2>/dev/null | grep HTTP | cut -d' ' -f1
000
200
/usr/bin/docker-proxy -proto tcp -host-ip :: -host-port 8087 -container-ip fdc5:4d9d:f7ae::2 -container-port 80 -use-listen-fd
fdc5:4d9d:f7ae::1
```

- `127.0.0.1:8087` gets `000`: nothing listens on IPv4 port 8087.
- `[::1]:8087` gets `200`.
- One docker-proxy, for `::` only, and nginx saw the bridge's address.

IPv6-only networks are the honest test of whether an application works without IPv4: a hard-coded IPv4 address or an IPv4-only listener fails right away.

```quiz
id: loopback-proxy
question: "On a network created with `--ipv6 --ipv4=false`, solo runs nginx with `-p 8087:80`. On the Docker host, what do `curl http://127.0.0.1:8087/` and `curl 'http://[::1]:8087/'` get?"
options:
  - text: "The IPv4 one gets nothing; the IPv6 one gets the page"
    correct: true
  - text: "Both get the page: docker-proxy maps IPv4 to IPv6"
    why: "Only the other way round: an IPv4-only network gets an IPv6 listener. Here there's one proxy, on ::."
  - text: "Both fail: IPv6-only networks can't publish ports"
    why: "They publish on IPv6 addresses. `docker port` shows `[::]:8087`."
  - text: "The IPv4 one gets the page; the IPv6 one fails"
    why: "The container has no IPv4 address, so nothing can serve IPv4."
explain: "`docker port` shows only `80/tcp -> [::]:8087`, and one docker-proxy runs with `-host-ip ::`."
```

## Fixed addresses

`--ip6` chooses a container's IPv6 address, as `--ip` does for IPv4. It works on a subnet Docker picked:

```console runnable
$ docker network create --ipv6 auto6; docker run --rm --network auto6 --ip6 fdc5:4d9d:f7ae:1::99 alpine:3.22 true
a921f2d9d71d760d3a908ea7dcc4be0771ab641ac52f0c886f7a8feb7ecd32fe
```

No error: the container ran and exited. As a long-running container:

```console runnable
$ docker run -d --name fixed --network auto6 --ip6 fdc5:4d9d:f7ae:1::99 alpine:3.22 sleep 1d; docker inspect -f '{{.NetworkSettings.Networks.auto6.GlobalIPv6Address}} {{json .NetworkSettings.Networks.auto6.IPAMConfig}}' fixed; docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}} {{end}}' auto6
3ab7671fbcbb43523ad0a3ce7c541c3d8e24b1854a7e51d55573bf6ae6e0fb33
fdc5:4d9d:f7ae:1::99 {"IPv6Address":"fdc5:4d9d:f7ae:1::99"}
172.18.0.0/16 fdc5:4d9d:f7ae:1::/64
```

`GlobalIPv6Address` is the one asked for, and `IPAMConfig` records the request, `{"IPv6Address":"fdc5:4d9d:f7ae:1::99"}`. It works, but remember *One /64 per network*: remove and recreate auto6 and its subnet can be another `/64`, and the fixed address stops fitting. For fixed addresses, choose the subnet yourself.

An address outside every subnet:

```console runnable
$ docker network create --ipv6 --subnet fd00:db8:5::/64 v6; docker run --rm --network v6 --ip6 fd00:db8:6::10 alpine:3.22 true
2c9b42789f333633c18be6f4b1b8c5b331dfcdfd22575e96fcbac4bc99f742a2
docker: Error response from daemon: invalid config for network v6: invalid endpoint settings:
no configured subnet contains IP address fd00:db8:6::10

Run 'docker run --help' for more information
```

`docker run` refuses with `no configured subnet contains IP address fd00:db8:6::10` (from the source, `container_operations.go`):

```go
func validateEndpointIPAddress(epAddr netip.Addr, ipamInfo []*libnetwork.IpamInfo) error {
	if !epAddr.IsValid() {
		return nil
	}

	for _, subnet := range ipamInfo {
		if subnet.Pool.Contains(epAddr.AsSlice()) {
			return nil
		}
	}

	return fmt.Errorf("no configured subnet contains IP address %s", epAddr)
}
```

The address only has to be inside one of the network's subnets.

```console runnable
$ docker run -d --name web6 --network v6 --ip6 fd00:db8:5::10 nginx:alpine; docker run -d --name other --network v6 alpine:3.22 sleep 1d; docker network create --ipv6 --subnet fd00:db8:8::/64 v6b; docker network connect --ip6 fd00:db8:8::20 v6b other; docker inspect -f '{{range $n, $e := .NetworkSettings.Networks}}{{$n}} {{$e.GlobalIPv6Address}} {{end}}' web6 other
1651db9a7c04cb89e0090e89da52cdea64a5c934e683d1181c76dcca1461ac85
5c8a945b4c72105a7825e1748c6329924e5bd2af7fc7ba61ed040178132beef9
6e6c99065a4d4cb97db77d7713a290356f5a083d5f85824d3fc7af8ee098bad6
v6 fd00:db8:5::10
v6 fd00:db8:5::2 v6b fd00:db8:8::20
```

- web6 got `fd00:db8:5::10`, as asked; other got `fd00:db8:5::2` from the allocator.
- `docker network connect --ip6 fd00:db8:8::20 v6b other` gave other a fixed address on a second network. `--ip6` works with `connect` as with `run`.

### Subnets you give, subnets you don't

```console runnable
$ docker network create --ipv6 --subnet 10.10.0.0/24 v4given; docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}} {{end}}' v4given; docker network create --ipv6 --subnet fd00:db8:7::/120 small; docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}} {{end}}' small
dbd647c0e6ac0e05de812b7914f0f40ca4b5ea9b6f2dcd42d287e9e36fd3172d
10.10.0.0/24 fdc5:4d9d:f7ae:2::/64
0627bead4b256f44f30f2b164c81cf438e67928565da2ce00829ede2c381589b
fd00:db8:7::/120 172.22.0.0/16
```

- `--ipv6 --subnet 10.10.0.0/24`: you gave an IPv4 subnet only, so the IPv6 one came from the pool, `fdc5:4d9d:f7ae:2::/64`.
- `--ipv6 --subnet fd00:db8:7::/120`: an IPv6 subnet can be smaller than a `/64` (256 addresses here). Addresses and routes work the same; only SLAAC needs a `/64`.
- In both, the subnets you gave come first in `.IPAM.Config`.

```console runnable
$ docker network create --subnet fd00:db8:3::/64 nov6flag; docker network inspect -f '{{.EnableIPv6}} {{range .IPAM.Config}}{{.Subnet}} {{end}}' nov6flag
34a735919107a4f6a54875659a0bfa67debf8f1c881eae27b7ba70e9b5e3e8e0
false 172.23.0.0/16
```

An IPv6 `--subnet` without `--ipv6`: `EnableIPv6` is false and the IPv6 subnet is simply gone. Only the IPv4 subnet from the pool is left, and the command succeeded.

```console runnable
$ grep -c 'fd00:db8:3' /var/log/dockerd.log
0
```

And the daemon's log doesn't mention it (`0` lines with `fd00:db8:3`). Always pass `--ipv6` with an IPv6 subnet.

```command
id: ip6-flag
question: "Run nginx:alpine as **api** on network v6 with the fixed IPv6 address `fd00:db8:5::20`."
accept:
  - docker run -d --name api --network v6 --ip6 fd00:db8:5::20 nginx:alpine
pattern: '^docker (container )?run (-d |--detach )?(--name[ =]api |(--network|--net)[ =]v6 |--ip6[ =]fd00:db8:5::20 ){3}(-d |--detach )?nginx:alpine$'
placeholder: docker run …
```

## IPv6 off in one container

A container can refuse IPv6 on an IPv6 network with a per-namespace sysctl:

```console runnable
$ docker run --rm --network v6 --sysctl net.ipv6.conf.all.disable_ipv6=1 alpine:3.22 ip -6 addr show eth0
```

`ip -6 addr show eth0` printed nothing: no global address, no link-local address.

```console runnable
$ docker run -d --name noip6 --network v6 --sysctl net.ipv6.conf.all.disable_ipv6=1 alpine:3.22 sleep 1d; docker inspect -f '{{.NetworkSettings.Networks.v6.GlobalIPv6Address}}' noip6; docker exec noip6 ip -6 addr; docker exec noip6 cat /etc/hosts
3f12eb86073d28074c68e5de8b04d7be3531455b1d2de541991633e4cefa3b7e
invalid IP
127.0.0.1	localhost
172.20.0.4	3f12eb86073d
```

- `GlobalIPv6Address` is `invalid IP`: the field holds Go's zero `netip.Addr`, whose `String()` is `invalid IP`. The container got no IPv6 address, and Docker allocated none.
- `ip -6 addr` prints nothing at all: `all.disable_ipv6=1` removed IPv6 from loopback too.
- The hosts file has no IPv6 lines, and only its IPv4 address for the hostname.

```console runnable
$ docker exec other getent hosts noip6; docker exec other ping -c1 -W2 noip6 | head -1
172.20.0.4        noip6  noip6
PING noip6 (172.20.0.4): 56 data bytes
```

Other containers resolve noip6 to its IPv4 address only. The embedded DNS server answers with the addresses the container actually has.

## Which address a client tries first

A dual-stack name has two addresses, and a client connects to whichever comes first in `getaddrinfo`'s answer, falling back to the next one if that fails. On ip6net, c6 listed IPv4 first. Two more networks, a ULA one (`v6`) and one with a global-looking subnet from the documentation range (`docnet`), asked from Alpine:

```console runnable
$ docker network create --ipv6 --subnet 2001:db8:5::/64 docnet; docker run -d --name gweb --network docnet nginx:alpine >/dev/null; docker run --rm --network docnet alpine:3.22 getent ahosts gweb; docker run --rm --network v6 alpine:3.22 getent ahosts web6
fa05cfca2b99f2b0e3cc8ea3d7603abb7542b2a8151d117852f7923877019a75
2001:db8:5::2   STREAM gweb
2001:db8:5::2   DGRAM  gweb
172.24.0.2      STREAM gweb
172.24.0.2      DGRAM  gweb
172.20.0.2      STREAM web6
172.20.0.2      DGRAM  web6
fd00:db8:5::10  STREAM web6
fd00:db8:5::10  DGRAM  web6
```

- On docnet, `2001:db8:5::2` comes first.
- On v6, `172.20.0.2` comes first, ahead of the ULA `fd00:db8:5::10`.

The embedded DNS server returns the same records either way; the sorting happens in the C library. Alpine's is musl (from the source, `lookup_name.c`):

```c
	/* The following implements a subset of RFC 3484/6724 destination
	 * address selection by generating a single 31-bit sort key for
	 * each address. Rules 3, 4, and 7 are omitted for having
	 * excessive runtime and code size cost and dubious benefit.
	 * So far the label/precedence table cannot be customized. */
```

```c
static const struct policy {
	unsigned char addr[16];
	unsigned char len, mask;
	unsigned char prec, label;
} defpolicy[] = {
	{ "\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\1", 15, 0xff, 50, 0 },
	{ "\0\0\0\0\0\0\0\0\0\0\xff\xff", 11, 0xff, 35, 4 },
	{ "\x20\2", 1, 0xff, 30, 2 },
	{ "\x20\1", 3, 0xff, 5, 5 },
	{ "\xfc", 0, 0xfe, 3, 13 },
#if 0
	/* These are deprecated and/or returned to the address
	 * pool, so despite the RFC, treating them as special
	 * is probably wrong. */
	{ "", 11, 0xff, 1, 3 },
	{ "\xfe\xc0", 1, 0xc0, 1, 11 },
	{ "\x3f\xfe", 1, 0xff, 1, 12 },
#endif
	/* Last rule must match all addresses to stop loop. */
	{ "", 0, 0, 40, 1 },
```

The table is RFC 6724's, entry by entry, with three deprecated ones under `#if 0`. `len` is how many bytes must match, and `mask` applies to the next byte:

| Entry | Prefix | Precedence | Label |
| --- | --- | --- | --- |
| `…\1`, 15, `0xff` | `::1/128` | 50 | 0 |
| `…\xff\xff`, 11, `0xff` | `::ffff:0:0/96` (every IPv4 address) | 35 | 4 |
| `\x20\2`, 1, `0xff` | `2002::/16` (6to4) | 30 | 2 |
| `\x20\1`, 3, `0xff` | `2001::/32` (Teredo) | 5 | 5 |
| `\xfc`, 0, `0xfe` | `fc00::/7` (ULAs) | 3 | 13 |
| `""`, 0, 0 | `::/0` (everything else) | 40 | 1 |

Each address gets a sort key built from those values (from the source, `lookup_name.c`):

```c
		const struct policy *dpolicy = policyof(&da6.sin6_addr);
		int dscope = scopeof(&da6.sin6_addr);
		int dlabel = dpolicy->label;
		int dprec = dpolicy->prec;
		int prefixlen = 0;
		int fd = socket(family, SOCK_DGRAM|SOCK_CLOEXEC, IPPROTO_UDP);
		if (fd >= 0) {
			if (!connect(fd, da, dalen)) {
				key |= DAS_USABLE;
				if (!getsockname(fd, sa, &salen)) {
					if (family == AF_INET) memcpy(
						sa6.sin6_addr.s6_addr+12,
						&sa4.sin_addr, 4);
					if (dscope == scopeof(&sa6.sin6_addr))
						key |= DAS_MATCHINGSCOPE;
					if (dlabel == labelof(&sa6.sin6_addr))
						key |= DAS_MATCHINGLABEL;
					prefixlen = prefixmatch(&sa6.sin6_addr,
						&da6.sin6_addr);
				}
			}
			close(fd);
		}
		key |= dprec << DAS_PREC_SHIFT;
		key |= (15-dscope) << DAS_SCOPE_SHIFT;
		key |= prefixlen << DAS_PREFIX_SHIFT;
		key |= (MAXADDRS-i) << DAS_ORDER_SHIFT;
		buf[i].sortkey = key;
	}
```

- An IPv4 address is looked up as `::ffff:a.b.c.d`, so it gets precedence 35.
- musl `connect`s a UDP socket to each address (no packet is sent) to learn whether there's a route (`DAS_USABLE`) and which source address would be used, then compares the source's scope and label with the destination's (`DAS_MATCHINGSCOPE`, `DAS_MATCHINGLABEL`).
- The precedence comes next in the key, then the scope, then the length of the prefix shared with the source address, then the original order.

On both networks both addresses are usable, with matching scope and label, so precedence decides:

- `fd00:db8:5::10` is a ULA: precedence 3. IPv4's 35 wins, so IPv4 goes first.
- `2001:db8:5::2` doesn't match `2001::/32` (its third byte is `0x0d`, not `0x00`), so it falls to `::/0`: precedence 40. It beats IPv4's 35.

Debian's glibc, on the same two networks:

```console runnable
$ docker run --rm --network docnet debian:bookworm-slim getent ahosts gweb; docker run --rm --network v6 debian:bookworm-slim getent ahosts web6
2001:db8:5::2   STREAM gweb
2001:db8:5::2   DGRAM
2001:db8:5::2   RAW
172.24.0.2      STREAM
172.24.0.2      DGRAM
172.24.0.2      RAW
fd00:db8:5::10  STREAM web6
fd00:db8:5::10  DGRAM
fd00:db8:5::10  RAW
172.20.0.2      STREAM
172.20.0.2      DGRAM
172.20.0.2      RAW
```

IPv6 first on both, the ULA included. glibc uses the older RFC 3484 table, which Debian's `/etc/gai.conf` lists in comments:

```console runnable
$ docker run --rm debian:bookworm-slim grep -E '^#(precedence|label)' /etc/gai.conf
#label ::1/128       0
#label ::/0          1
#label 2002::/16     2
#label ::/96         3
#label ::ffff:0:0/96 4
#label fec0::/10     5
#label fc00::/7      6
#label 2001:0::/32   7
#precedence  ::1/128       50
#precedence  ::/0          40
#precedence  2002::/16     30
#precedence ::/96          20
#precedence ::ffff:0:0/96  10
#precedence ::ffff:0:0/96  100
```

```console runnable
$ docker run --rm debian:bookworm-slim grep -n -B9 '^#precedence  ::1/128' /etc/gai.conf
37-#    see the IPv6 be preferred.  The result is a long delay because the
38-#    site-local IPv6 addresses cannot be used while the IPv4 address is
39-#    (at least for the foreseeable future) NATed.  We also treat Teredo
40-#    tunnels special.
41-#
42-# precedence  <mask>   <value>
43-#    Add another rule to the RFC 3484 precedence table.  See section 2.1
44-#    and 10.3 in RFC 3484.  The default is:
45-#
46:#precedence  ::1/128       50
```

"The default is:" and then the table: `::/0` has precedence 40 and `::ffff:0:0/96`, IPv4, has 10, and there's no line for `fc00::/7`, so a ULA counts as `::/0`. The label table has the same comment:

```console runnable
$ docker run --rm debian:bookworm-slim grep -n -B4 '^#label ::1/128' /etc/gai.conf
18-# label   <mask>   <value>
19-#    Add another rule to the RFC 3484 label table.  See section 2.1 in
20-#    RFC 3484.  The default is:
21-#
22:#label ::1/128       0
```

To make a glibc container prefer IPv4, the file's comments suggest one change:

```console runnable
$ docker run --rm debian:bookworm-slim grep -B3 'precedence ::ffff:0:0/96  100' /etc/gai.conf
#
#    For sites which prefer IPv4 connections change the last line to
#
#precedence ::ffff:0:0/96  100
```

Uncomment that line (precedence 100 for IPv4) in the image's `/etc/gai.conf`. musl has no such file: "So far the label/precedence table cannot be customized."

The practical upshot: on a ULA network, Alpine clients try IPv4 first and Debian clients try IPv6 first. A server that listens on only one family works for one kind of client and fails over for the other, so listen on both, as the nginx image does.

```quiz
id: addr-order
question: "web has 172.20.0.2 and fd00:db8:5::10 on a dual-stack network. An Alpine container and a Debian container on that network each run `getent ahosts web`. What comes first?"
options:
  - text: "Alpine lists 172.20.0.2 first; Debian lists fd00:db8:5::10 first"
    correct: true
  - text: "Both list the IPv6 address first: IPv6 is always preferred"
    why: "musl follows RFC 6724, where ULAs (fc00::/7) have precedence 3 and IPv4 has 35."
  - text: "Both list the IPv4 address first, because Docker's DNS returns A records first"
    why: "The C library sorts the answer. Debian's glibc uses the RFC 3484 table, where IPv4 has precedence 10 and ::/0 has 40."
  - text: "The order changes randomly with every lookup"
    why: "The embedded server shuffles addresses only when several containers share a name. Which family comes first is decided by the C library's sort, the same way every time."
explain: "musl's table (RFC 6724) ranks ULAs below IPv4; glibc's default (RFC 3484) has no ULA entry, so fd00::/8 gets ::/0's 40, above IPv4's 10."
```

## In Compose

The docs' Compose example, with a ULA subnet:

```console runnable
$ cd ~/v6c && cat compose.yaml && docker compose up -d 2>&1 | tail -2 && docker network inspect -f '{{.Name}} {{.EnableIPv6}} {{range .IPAM.Config}}{{.Subnet}} {{end}}' v6c_ip6net && docker compose exec web ip -6 addr show eth0 | grep global; docker compose down 2>&1 | tail -1
services:
  web:
    image: nginx:alpine
    networks: [ip6net]
networks:
  ip6net:
    enable_ipv6: true
    ipam:
      config:
        - subnet: fd00:db8:c::/64
 Container v6c-web-1 Starting
 Container v6c-web-1 Started
v6c_ip6net true fd00:db8:c::/64 172.25.0.0/16
    inet6 fd00:db8:c::2/64 scope global flags 02
 Network v6c_ip6net Removed
```

- `enable_ipv6: true` is Compose's `--ipv6`.
- `ipam.config[].subnet` is `--subnet`.
- The network is named `v6c_ip6net` (project `v6c`, from the folder), with `EnableIPv6` true, the given IPv6 subnet and an IPv4 subnet from the pool.
- The container got `fd00:db8:c::2`.
- `docker compose down` removed the network again.

As on the command line, a subnet without `enable_ipv6: true` isn't enough, and without a subnet Compose's network gets a `/64` from the ULA pool.

## Practice

```task
id: v6-web
title: A web server with a fixed IPv6 address
goal: "Create network **v6** with IPv6 and the subnet `fd00:db8:5::/64`. Run **web6** (nginx:alpine) on it at `fd00:db8:5::10`, publishing port 8086 to port 80. It must answer at its own address and at `[::1]:8086`."
hints:
  - "`--ipv6 --subnet …` on the network: without `--ipv6`, the IPv6 subnet is dropped without a word."
  - "`--ip6 …` on the container, and `curl 'http://[fd00:db8:5::10]/'` to test."
checks:
  - name: v6 has IPv6 with the subnet fd00:db8:5::/64
    run: docker network inspect v6 -f '{{.EnableIPv6}} {{range .IPAM.Config}}{{.Subnet}} {{end}}'
    match: 'true .*fd00:db8:5::/64.*'
  - name: web6 has fd00:db8:5::10
    run: docker inspect -f '{{.NetworkSettings.Networks.v6.GlobalIPv6Address}}' web6
    expect: fd00:db8:5::10
  - name: web6 answers at its IPv6 address
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 'http://[fd00:db8:5::10]/'
    expect: "200"
    within: 10
  - name: web6 answers at [::1]:8086
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 'http://[::1]:8086/'
    expect: "200"
    within: 10
solution: |
  docker network create --ipv6 --subnet fd00:db8:5::/64 v6
  docker run -d --name web6 --network v6 --ip6 fd00:db8:5::10 -p 8086:80 nginx:alpine
```

```task
id: routed-v6
title: Real IPv6 addresses, no NAT
goal: "Create network **r6** with IPv6, the subnet `fd00:db8:9::/64` and routed mode for IPv6 (IPv4 stays `nat`). Run **rweb** (nginx:alpine) on it, publishing container port 80 with `-p 8080:80`. The node must reach rweb at its own IPv6 address, and no IPv6 NAT rule may mention the subnet."
hints:
  - "The option is `com.docker.network.bridge.gateway_mode_ipv6=routed`, given with `-o` when the network is created."
  - "In routed mode the host port applies only to IPv4: `docker inspect` shows an empty `HostPort` for `::`."
checks:
  - name: r6 is routed for IPv6
    run: docker network inspect r6 -f '{{index .Options "com.docker.network.bridge.gateway_mode_ipv6"}} {{.EnableIPv6}} {{range .IPAM.Config}}{{.Subnet}} {{end}}'
    match: 'routed true .*fd00:db8:9::/64.*'
  - name: rweb's port 80 is published with no IPv6 host port
    run: docker inspect -f '{{json .NetworkSettings.Ports}}' rweb
    match: '.*"HostIp":"::","HostPort":"".*'
  - name: No IPv6 NAT rule mentions the subnet
    run: sudo ip6tables -t nat -S | grep -c 'fd00:db8:9'
    expect: "0"
  - name: rweb answers at its own IPv6 address
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 "http://[$(docker inspect -f '{{.NetworkSettings.Networks.r6.GlobalIPv6Address}}' rweb)]/"
    expect: "200"
    within: 10
solution: |
  docker network create --ipv6 --subnet fd00:db8:9::/64 -o com.docker.network.bridge.gateway_mode_ipv6=routed r6
  docker run -d --name rweb --network r6 -p 8080:80 nginx:alpine
```

```task
id: bridge-v6
title: IPv6 on the default bridge
goal: "Enable IPv6 on node1's default bridge network with the subnet `fd00:b1::/64`, so that a container started with no `--network` gets an address in it."
hints:
  - "Two daemon.json keys: `ipv6` and `fixed-cidr-v6`."
  - "The daemon reads daemon.json when it starts: `sudo sandbox-dockerd restart`. `/etc/docker` is root's: write the new file to `/tmp` and `sudo mv` it over."
checks:
  - name: The default bridge has IPv6 with the subnet fd00:b1::/64
    run: docker network inspect bridge -f '{{.EnableIPv6}} {{range .IPAM.Config}}{{.Subnet}} {{end}}'
    match: 'true .*fd00:b1::/64.*'
  - name: A new container on it gets an address in fd00:b1::/64
    run: docker run --rm alpine ip -6 -o addr show eth0 scope global | awk '{print $4}'
    match: 'fd00:b1::[0-9a-f:]+/64'
solution: |
  jq '. + {"ipv6": true, "fixed-cidr-v6": "fd00:b1::/64"}' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json
  sudo sandbox-dockerd restart
```

```task
id: v6-pools
title: IPv6 subnets from your own pool
goal: "Configure node1's daemon so that a network created with `docker network create --ipv6 NAME` gets a `/64` from `fd00:77::/56`, while networks still get IPv4 subnets and the daemon still starts."
hints:
  - "`default-address-pools` in daemon.json, with one entry per pool: `{\"base\": …, \"size\": …}`."
  - "Pools replace the built-in ones, and an IPv6 pool alone stops the daemon: keep an IPv4 pool such as `172.17.0.0/16` with size 24."
checks:
  - name: The daemon is running
    run: docker info -f '{{.ServerVersion}}' >/dev/null && echo up
    expect: up
  - name: An --ipv6 network gets a /64 from fd00:77::/56
    run: docker network create --ipv6 poolcheck >/dev/null && docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}} {{end}}' poolcheck; docker network rm poolcheck >/dev/null 2>&1
    match: '.*fd00:77:(:|0:[0-9a-f]{1,2}::)/64.*'
  - name: A plain network still gets an IPv4 subnet
    run: docker network create poolcheck4 >/dev/null && docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}} {{end}}' poolcheck4; docker network rm poolcheck4 >/dev/null 2>&1
    match: '.*[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/[0-9]+.*'
solution: |
  jq '. + {"default-address-pools": [{"base": "172.17.0.0/16", "size": 24}, {"base": "fd00:77::/56", "size": 64}]}' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json
  sudo sandbox-dockerd restart
```

```task
id: v6-only
title: A container with no IPv4
goal: "Create network **only6** with IPv6 and without IPv4, and run **solo** (nginx:alpine) on it, publishing port 8087 to port 80. The node must reach it at `[::1]:8087`."
hints:
  - "`--ipv4=false` removes IPv4 from a network, and it needs `--ipv6`."
checks:
  - name: only6 has no IPv4
    run: docker network inspect only6 -f '{{.EnableIPv4}} {{.EnableIPv6}}'
    expect: false true
  - name: solo has an IPv6 address and no IPv4 one
    run: docker exec solo ip -o addr show eth0 | awk '{print $3}' | sort -u | tr '\n' ' '
    expect: inet6
  - name: solo answers at [::1]:8087
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 'http://[::1]:8087/'
    expect: "200"
    within: 10
solution: |
  docker network create --ipv6 --ipv4=false only6
  docker run -d --name solo --network only6 -p 8087:80 nginx:alpine
```

```mistakes Common mistakes
- **An IPv6 `--subnet` without `--ipv6`.** The network is created IPv4-only and the IPv6 subnet is dropped, with no error and no log line.
- **Expecting `--ipv6` to reach the default bridge.** Only daemon.json configures it: `ipv6`, and optionally `bip6`, `fixed-cidr-v6` and `default-gateway-v6`.
- **A `default-gateway-v6` outside the bridge's subnet.** `dockerd --validate` passes it, and the daemon then fails to start, as with the docs' own example.
- **Removing `fixed-cidr-v6` and expecting the old subnet to go.** docker0 keeps its address, and the daemon keeps using it until docker0 is deleted while the daemon is stopped.
- **Only IPv6 in `default-address-pools`.** The pools replace the built-in IPv4 ones, and the default bridge can't be created: the daemon won't start.
- **An IPv6 address in a URL without brackets.** `http://fd00:db8:5::10:80/` is ambiguous; write `http://[fd00:db8:5::10]:80/`.
- **Assuming IPv6 means no NAT.** Docker masquerades IPv6 and DNATs published ports by default. Gateway mode `routed` turns that off.
- **Expecting direct routing to a published port in `nat` mode.** The raw table drops packets for container addresses that don't come from the bridge. Use routed mode, or `allow-direct-routing` or `trusted_host_interfaces`.
- **Relying on a fixed address in a subnet Docker picked.** It works, but a recreated network can get another `/64`. Choose the subnet when addresses matter.
- **A server that listens on one family.** On a ULA network, Alpine clients try IPv4 first and Debian clients try IPv6 first. Listen on both.
```
