---
id: packet-filtering
title: Filtering traffic to containers
summary: "Docker writes its own firewall rules, and rules you add in the usual places do not see traffic to containers. Read every chain Docker writes and follow one connection through their counters, restrict a published port in `DOCKER-USER` by the client and port of the original connection, see what the `FORWARD` policy, IP forwarding and `iptables: false` really do, then move to the nftables backend: its tables, a table of your own at `filter - 1`, and a firewall mark to override its drops."
minutes: 50
objectives:
  - Read Docker's chains in the filter, nat and raw tables, follow a connection through their counters, and say what each rule accepts or drops
  - Restrict a published port to chosen clients in DOCKER-USER with conntrack's original source and destination, without breaking the containers' own connections
  - Explain what the FORWARD DROP policy, ip-forward, ip-forward-no-drop and iptables false change, and route between host interfaces under Docker's policy
  - Switch the Engine to the nftables backend, read docker-bridges, filter with a table of your own and override Docker's drops with bridge-accept-fwmark
sources:
  - title: Packet filtering and firewalls
    url: https://docs.docker.com/engine/network/packet-filtering-firewalls/
  - title: Docker with iptables
    url: https://docs.docker.com/engine/network/firewall-iptables/
  - title: Docker with nftables
    url: https://docs.docker.com/engine/network/firewall-nftables/
resources:
  - title: "nftables wiki: Configuring chains"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Configuring_chains
    kind: reference
    note: "Base chains, hooks and priorities: why a chain at priority filter - 1 runs before Docker's."
  - title: "nftables wiki: Matching connection tracking stateful metainformation"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Matching_connection_tracking_stateful_metainformation
    kind: reference
    note: "The ct expressions, including ct original proto-dst for the port a client asked for."
  - title: "iptables-extensions(8): conntrack"
    url: https://man7.org/linux/man-pages/man8/iptables-extensions.8.html
    kind: reference
    note: "--ctorigdst, --ctorigdstport and --ctstate, the matches DOCKER-USER rules rely on."
  - title: "nftables wiki: Netfilter hooks"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Netfilter_hooks
    kind: reference
    note: "The priority values (raw -300, dstnat -100, filter 0, srcnat 100) Docker's base chains use."
  - title: "moby: nftables rules for bridge networks"
    url: https://github.com/moby/moby/blob/master/integration/network/bridge/nftablesdoc/index.md
    kind: reference
    note: "The project's own description of docker-bridges, generated from its tests, for each network and container configuration."
---

This lesson runs on node1 and uses node2 (`172.19.0.4`) as another machine on the LAN. node1 is `172.19.0.3`. A few steps change node1's `daemon.json` and restart its Engine, or turn its IP forwarding off, and each of those ends by putting things back: `sudo sandbox-dockerd config-reset` restores the original `daemon.json`.

The last lesson followed a packet to a published port up to the point where DNAT had rewritten its destination and the kernel was about to forward it to the container. This one is about what decides whether that forward happens: the filter rules Docker writes, the place it leaves for yours, and the two backends that hold them.

## What Docker writes, and where

Three facts from the docs frame everything below:

- "Docker creates firewall rules for bridge networks. No rules are created for `ipvlan`, `macvlan` or `host` networking." (from the docs). Containers on those drivers are filtered like any other process or address on the host.
- "By default, Docker Engine creates its firewall rules using iptables ... It also has support for nftables" (from the docs). The daemon option `firewall-backend` picks one, and "For bridge networks, iptables and nftables have the same functionality" (from the docs).
- "Because these rules are required for the correct functioning of Docker bridge networks, you should not modify the rules created by Docker" (from the docs). Your rules go in places Docker leaves for them: the `DOCKER-USER` chain with iptables, tables of your own with nftables.

The daemon options this lesson uses, as `dockerd --help` prints them:

```console runnable
$ dockerd --help | awk '/^      --/{p=0} /--(allow-direct-routing|bridge-accept-fwmark|firewall-backend|ip-forward|ip-forward-no-drop|ip6tables|iptables) /{p=1} p'
      --allow-direct-routing                  Allow remote access to
                                              published ports on
                                              container IP addresses
      --bridge-accept-fwmark string           In bridge networks, accept
                                              packets with this firewall
                                              mark/mask
      --firewall-backend string               Firewall backend to use,
                                              iptables or nftables
      --ip-forward                            Enable IP forwarding in
                                              system configuration
                                              (default true)
      --ip-forward-no-drop                    Do not set the
                                              filter-FORWARD policy to
                                              DROP when enabling IP forwarding
      --ip6tables                             Enable addition of
                                              ip6tables rules (default true)
      --iptables                              Enable addition of iptables
                                              rules (default true)
```

| Option | Default | What it controls | Section |
|---|---|---|---|
| `--iptables`, `--ip6tables` | true | Whether Docker writes IPv4 and IPv6 rules at all, for both backends | *Turning the rules off* |
| `--firewall-backend` | iptables | `iptables` or `nftables` | *The nftables backend* |
| `--ip-forward` | true | Whether Docker turns on the kernel's IP forwarding (or, with nftables, checks it is on) | *IP forwarding and the FORWARD policy* |
| `--ip-forward-no-drop` | false | Whether Docker leaves the `FORWARD` policy alone when it turns forwarding on | the same |
| `--bridge-accept-fwmark` | none | A firewall mark that makes Docker accept a packet it would otherwise drop | *Overriding Docker's drop with a mark* |
| `--allow-direct-routing` | false | Covered in *How publishing works* | |

Every one of them can also go in `daemon.json` under the same name without the dashes.

## Docker's chains in the filter table

Start one published container on the default bridge and one container on a network of its own:

```bash runnable
docker run -d --name web -p 8080:80 nginx:alpine
docker network create appnet
docker run -d --name app --network appnet alpine sleep 600
```

`iptables -S` prints the `filter` table (the default when no `-t` is given) as the commands that would rebuild it. The rules are root's to read, so `iptables` runs with `sudo`:

```console runnable
$ sudo iptables -S
-P INPUT ACCEPT
-P FORWARD ACCEPT
-P OUTPUT ACCEPT
-N DOCKER
-N DOCKER-BRIDGE
-N DOCKER-CT
-N DOCKER-FORWARD
-N DOCKER-INTERNAL
-N DOCKER-USER
-A FORWARD -j DOCKER-USER
-A FORWARD -j DOCKER-FORWARD
-A DOCKER -d 172.17.0.2/32 ! -i docker0 -o docker0 -p tcp -m tcp --dport 80 -j ACCEPT
-A DOCKER ! -i docker0 -o docker0 -j DROP
-A DOCKER ! -i br-2cb7885a2207 -o br-2cb7885a2207 -j DROP
-A DOCKER-BRIDGE -o docker0 -j DOCKER
-A DOCKER-BRIDGE -o br-2cb7885a2207 -j DOCKER
-A DOCKER-CT -o docker0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
-A DOCKER-CT -o br-2cb7885a2207 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
-A DOCKER-FORWARD -j DOCKER-CT
-A DOCKER-FORWARD -j DOCKER-INTERNAL
-A DOCKER-FORWARD -j DOCKER-BRIDGE
-A DOCKER-FORWARD -i docker0 -j ACCEPT
-A DOCKER-FORWARD -i br-2cb7885a2207 -j ACCEPT
```

| Line | Meaning |
|---|---|
| `-P INPUT ACCEPT`, `-P FORWARD ACCEPT`, `-P OUTPUT ACCEPT` | The **policy** of each built-in chain: the verdict for a packet that reaches the end of the chain without a rule deciding. `FORWARD` is `ACCEPT` here; why, and when Docker sets it to `DROP`, is in *IP forwarding and the FORWARD policy* |
| `-N DOCKER` … `-N DOCKER-USER` | Six chains Docker created. A user-defined chain does nothing until a rule jumps to it |
| `-A FORWARD -j DOCKER-USER` | Every forwarded packet jumps to `DOCKER-USER` first. It is empty, so packets return and go on |
| `-A FORWARD -j DOCKER-FORWARD` | Then to `DOCKER-FORWARD`, where all of Docker's own decisions start |
| `-A DOCKER-FORWARD -j DOCKER-CT` | First stop: connection tracking |
| `-A DOCKER-CT -o docker0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT` | A packet going **into** `docker0` (`-o`, the output interface) that belongs to a connection conntrack already knows is accepted. One such rule per bridge: the second is for `br-2cb7885a2207`, the bridge of `appnet` (`br-` plus the first 12 characters of the network ID) |
| `-A DOCKER-FORWARD -j DOCKER-INTERNAL` | Second stop: rules for `--internal` networks. Empty, since there is none yet |
| `-A DOCKER-FORWARD -j DOCKER-BRIDGE` | Third stop |
| `-A DOCKER-BRIDGE -o docker0 -j DOCKER` | A packet going into a bridge jumps to `DOCKER`, one rule per bridge |
| `-A DOCKER -d 172.17.0.2/32 ! -i docker0 -o docker0 -p tcp -m tcp --dport 80 -j ACCEPT` | The published port: TCP to `172.17.0.2:80` (web's address and port, after DNAT) arriving from any interface but `docker0` is accepted |
| `-A DOCKER ! -i docker0 -o docker0 -j DROP` | Anything else entering `docker0` from another interface is dropped: unpublished ports, and other networks |
| `-A DOCKER ! -i br-2cb7885a2207 -o br-2cb7885a2207 -j DROP` | The same for `appnet`, which publishes nothing |
| `-A DOCKER-FORWARD -i docker0 -j ACCEPT` | A packet coming **out of** a bridge (`-i`, the input interface) is accepted: containers may send anywhere, and their replies leave this way. One rule per bridge |

```diagram forward-chains
Every forwarded packet meets DOCKER-USER before any of Docker's own rules, and the raw table drops some before the filter table sees them.
```

The order is not an accident. Docker inserts its jumps with `EnsureJumpRule`, which deletes a jump and puts it back at the **top** of the chain (from the source, `libnetwork/iptables/iptables.go`):

```go
func (iptable IPTable) EnsureJumpRule(table Table, fromChain, toChain string, rule ...string) error {
	if err := iptable.DeleteJumpRule(table, fromChain, toChain, rule...); err != nil {
		return err
	}
	rule = append(rule, "-j", toChain)
	if err := iptable.RawCombinedOutput(append([]string{"-t", string(table), "-I", fromChain}, rule...)...); err != nil {
		return fmt.Errorf("unable to insert jump to %s rule in %s chain: %v", toChain, fromChain, err)
	}
	return nil
}
```

`setupIPChains` calls it in reverse order, so each call pushes the previous one down (from the source, `iptabler/iptabler.go`):

```go
	// Make sure the filter-FORWARD chain has rules to accept related packets and
	// jump to the isolation and docker chains. (Re-)insert at the top of the table,
	// in reverse order.
	if err := iptable.EnsureJumpRule(iptables.Filter, "FORWARD", dockerForwardChain); err != nil {
		return err
	}
	if err := iptable.EnsureJumpRule(iptables.Filter, dockerForwardChain, dockerBridgeChain); err != nil {
		return err
	}
	if err := iptable.EnsureJumpRule(iptables.Filter, dockerForwardChain, dockerInternalChain); err != nil {
		return err
	}
	if err := iptable.EnsureJumpRule(iptables.Filter, dockerForwardChain, dockerCTChain); err != nil {
		return err
	}
```

`-I` is insert, at position 1 when no number is given. The jump to `DOCKER-USER` is made the same way, by `setupUserChain` (from the source, `libnetwork/firewall_linux.go`):

```go
// setupUserChain sets up the DOCKER-USER chain for the given [iptables.IPVersion].
//
// This chain allows users to configure firewall policies in a way that
// persist daemon operations/restarts. The daemon does not delete or modify
// any pre-existing rules from the DOCKER-USER filter chain.
//
// Once the DOCKER-USER chain is created, the daemon does not remove it when
// IPTableForwarding is disabled, because it contains rules configured by user
// that are beyond the daemon's control.
func setupUserChain(ipVersion iptables.IPVersion) error {
	ipt := iptables.GetIptable(ipVersion)
	if _, err := ipt.NewChain(userChain, iptables.Filter); err != nil {
		return fmt.Errorf("failed to create %s %v chain: %v", userChain, ipVersion, err)
	}
	if err := ipt.EnsureJumpRule(iptables.Filter, "FORWARD", userChain); err != nil {
		return fmt.Errorf("failed to ensure the jump rule for %s %v: %w", userChain, ipVersion, err)
	}
	return nil
}
```

It creates the chain if it is missing, puts the jump at the top of `FORWARD`, and never touches the rules inside. At every start the iptables code first removes all of its own chains and builds them again (`NewIptabler` calls `removeIPChains`, then `setupIPChains`), and `DOCKER-USER` is not on the list it removes (from the source, `iptabler/network.go`):

```go
// Obsolete chains from previous docker versions
const (
	oldIsolationChain = "DOCKER-ISOLATION"
	oldIngressChain   = "DOCKER-INGRESS"
)

func removeIPChains(ctx context.Context, version iptables.IPVersion) {
	ipt := iptables.GetIptable(version)

	// Remove obsolete rules from default chains
	ipt.ProgramRule(iptables.Filter, "FORWARD", iptables.Delete, []string{"-j", oldIsolationChain})

	// Remove chains
	for _, chainInfo := range []iptables.ChainInfo{
		{Name: dockerChain, Table: iptables.Nat, IPVersion: version},
		{Name: dockerForwardChain, Table: iptables.Filter, IPVersion: version},
		{Name: dockerBridgeChain, Table: iptables.Filter, IPVersion: version},
		{Name: dockerChain, Table: iptables.Filter, IPVersion: version},
		{Name: dockerCTChain, Table: iptables.Filter, IPVersion: version},
		{Name: dockerInternalChain, Table: iptables.Filter, IPVersion: version},
		{Name: isolationChain1, Table: iptables.Filter, IPVersion: version},
		{Name: isolationChain2, Table: iptables.Filter, IPVersion: version},
		{Name: oldIsolationChain, Table: iptables.Filter, IPVersion: version},
		{Name: oldIngressChain, Table: iptables.Filter, IPVersion: version},
		{Name: oldIngressChain, Table: iptables.Nat, IPVersion: version},
	} {
		if err := chainInfo.Remove(); err != nil {
			log.G(ctx).Warnf("Failed to remove existing iptables entries in table %s chain %s : %v", chainInfo.Table, chainInfo.Name, err)
		}
	}
}
```

That list also explains a name the docs still give. The docs list `DOCKER-INGRESS`, "Rules related to Swarm networking", among Docker's chains (from the docs). On Engine 29.8.1 it is one of the "Obsolete chains from previous docker versions" that `removeIPChains` deletes. With a Swarm service publishing port 8081, nothing in either table mentions it:

```console runnable
$ docker swarm init --advertise-addr 172.19.0.3 >/dev/null; docker service create -d --name websvc -p 8081:80 nginx:alpine >/dev/null; sleep 5; sudo iptables -S | grep -E 'INGRESS|^-A FORWARD'; sudo iptables -t nat -S | grep INGRESS
-A FORWARD -j DOCKER-USER
-A FORWARD -j DOCKER-FORWARD
$ ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 node1:8081"; sudo iptables -L DOCKER-INGRESS -v -n
200
iptables: No chain/target/match by that name.
```

The service answered node2, and `DOCKER-INGRESS` does not exist. The routing mesh's published port is now an ordinary `DNAT` in the `nat` table's `DOCKER` chain, to an address on the `docker_gwbridge` bridge (the *Swarm* module covers the mesh).

### Rules in FORWARD itself

The docs warn that "Rules appended to the `FORWARD` chain will be processed after Docker's rules" (from the docs). Measured, with a rule that drops TCP to port 80, the port web's packets have after DNAT:

```console runnable
$ sudo iptables -A FORWARD -p tcp --dport 80 -j DROP; ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 node1:8080"; sudo iptables -L FORWARD -v -n
200
Chain FORWARD (policy ACCEPT 0 packets, 0 bytes)
 pkts bytes target     prot opt in     out     source               destination
   12  1848 DOCKER-USER  all  --  *      *       0.0.0.0/0            0.0.0.0/0
   12  1848 DOCKER-FORWARD  all  --  *      *       0.0.0.0/0            0.0.0.0/0
    0     0 DROP       tcp  --  *      *       0.0.0.0/0            0.0.0.0/0            tcp dpt:80
```

node2 still got `200`, and the `DROP` rule counted 0 packets. The 12 packets of the connection were all accepted inside `DOCKER-FORWARD`, and an `ACCEPT` there ends the packet's trip through the `filter` table's `FORWARD` hook. Nothing after it runs. Inserted at the top instead, the same rule works:

```console runnable
$ sudo iptables -D FORWARD -p tcp --dport 80 -j DROP; sudo iptables -I FORWARD -p tcp --dport 80 -j DROP; ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 node1:8080"; sudo iptables -S FORWARD
000
-P FORWARD ACCEPT
-A FORWARD -p tcp -m tcp --dport 80 -j DROP
-A FORWARD -j DOCKER-USER
-A FORWARD -j DOCKER-FORWARD
```

`000` means curl got no HTTP answer at all: the rule dropped node2's packets before `DOCKER-USER` ran. Then restart the Engine:

```console runnable
$ sudo sandbox-dockerd restart; sudo iptables -S FORWARD
-P FORWARD ACCEPT
-A FORWARD -j DOCKER-USER
-A FORWARD -j DOCKER-FORWARD
-A FORWARD -p tcp -m tcp --dport 80 -j DROP
```

`EnsureJumpRule` put both jumps back at the top, and the rule is last again, where it will never match. A rule in `FORWARD` works only until the next `dockerd` start. This is why Docker gives you `DOCKER-USER`.

### Both IP versions

`ip6tables` has the same chains for IPv6, with the same two jumps:

```console runnable
$ sudo ip6tables -S | grep -E '^-(N|A FORWARD)'
-N DOCKER
-N DOCKER-BRIDGE
-N DOCKER-CT
-N DOCKER-FORWARD
-N DOCKER-INTERNAL
-N DOCKER-USER
-A FORWARD -j DOCKER-USER
-A FORWARD -j DOCKER-FORWARD
```

Docker writes them because `ip6tables` is on by default (`--ip6tables`, "default true" above). A rule you write for IPv4 does nothing for IPv6: on a host whose containers have IPv6 addresses, write each rule twice, once with `iptables` and once with `ip6tables`.

### One connection through the chains

Zero all counters (`-Z`), make one request from node2, and read every chain with its counters (`-L` lists, `-v` adds counters, `-n` prints numbers instead of names):

```console runnable
$ sudo iptables -Z; ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 node1:8080"; sudo iptables -L FORWARD -v -n; sudo iptables -L DOCKER-FORWARD -v -n; sudo iptables -L DOCKER-CT -v -n; sudo iptables -L DOCKER-BRIDGE -v -n; sudo iptables -L DOCKER -v -n
200
Chain FORWARD (policy ACCEPT 0 packets, 0 bytes)
 pkts bytes target     prot opt in     out     source               destination
   12  1848 DOCKER-USER  all  --  *      *       0.0.0.0/0            0.0.0.0/0
   12  1848 DOCKER-FORWARD  all  --  *      *       0.0.0.0/0            0.0.0.0/0
Chain DOCKER-FORWARD (1 references)
 pkts bytes target     prot opt in     out     source               destination
   12  1848 DOCKER-CT  all  --  *      *       0.0.0.0/0            0.0.0.0/0
    6  1462 DOCKER-INTERNAL  all  --  *      *       0.0.0.0/0            0.0.0.0/0
    6  1462 DOCKER-BRIDGE  all  --  *      *       0.0.0.0/0            0.0.0.0/0
    5  1402 ACCEPT     all  --  docker0 *       0.0.0.0/0            0.0.0.0/0
Chain DOCKER-CT (1 references)
 pkts bytes target     prot opt in     out     source               destination
    6   386 ACCEPT     all  --  *      docker0  0.0.0.0/0            0.0.0.0/0            ctstate RELATED,ESTABLISHED
Chain DOCKER-BRIDGE (1 references)
 pkts bytes target     prot opt in     out     source               destination
    1    60 DOCKER     all  --  *      docker0  0.0.0.0/0            0.0.0.0/0
Chain DOCKER (1 references)
 pkts bytes target     prot opt in     out     source               destination
    1    60 ACCEPT     tcp  --  !docker0 docker0  0.0.0.0/0            172.17.0.2           tcp dpt:80
    0     0 DROP       all  --  !docker0 docker0  0.0.0.0/0            0.0.0.0/0
```

The connection was 12 packets, and the counters show where each was decided:

| Chain and rule | Packets | Which packets |
|---|---|---|
| `FORWARD` → `DOCKER-USER` | 12 | All of them. `DOCKER-USER` is empty, so all came back |
| `DOCKER-FORWARD` → `DOCKER-CT` | 12 | All of them again |
| `DOCKER-CT`: `-o docker0 ... RELATED,ESTABLISHED ACCEPT` | 6 | node2's packets after the first one: they belong to a connection conntrack has seen, so they are accepted here and go no further |
| `DOCKER-FORWARD` → `DOCKER-INTERNAL` | 6 | The other 6 went on. `DOCKER-INTERNAL` is empty |
| `DOCKER-FORWARD` → `DOCKER-BRIDGE` | 6 | |
| `DOCKER-BRIDGE` → `DOCKER` (`-o docker0`) | 1 | One packet of 60 bytes going into `docker0`: node2's first packet, the TCP SYN that opens the connection (a 20-byte IP header and a 40-byte TCP header with options) |
| `DOCKER`: the port-80 `ACCEPT` | 1 | That SYN, accepted because it is addressed to the published container port |
| `DOCKER`: the `DROP` | 0 | |
| `DOCKER-FORWARD`: `-i docker0 -j ACCEPT` | 5 | web's answers, coming out of `docker0`. `DOCKER-CT` only looks at packets going into a bridge, so the answers are accepted by this rule |

Only a connection's first packet is checked against the published port. Everything after it rides on the conntrack entry, which you met in the last lesson:

```console runnable
$ sudo conntrack -L -p tcp --orig-port-dst 8080 2>/dev/null
tcp      6 119 TIME_WAIT src=172.19.0.4 dst=172.19.0.3 sport=35570 dport=8080 src=172.17.0.2 dst=172.19.0.4 sport=80 dport=35570 [ASSURED] mark=0 use=1
```

The first tuple is the connection as node2 opened it: from `172.19.0.4` to `172.19.0.3:8080`. The second is the reply direction after DNAT: from `172.17.0.2:80` back to node2. Both tuples belong to every packet of the connection, in either direction. Rules in `DOCKER-USER` will match on the first one.

### Internal networks

`DOCKER-INTERNAL` is empty until there is an `--internal` network:

```console runnable
$ docker network create --internal intnet >/dev/null; sudo iptables -S DOCKER-INTERNAL
-N DOCKER-INTERNAL
-A DOCKER-INTERNAL ! -s 172.20.0.0/16 -o br-24311d3d36e7 -j DROP
-A DOCKER-INTERNAL ! -d 172.20.0.0/16 -i br-24311d3d36e7 -j DROP
```

Docker gave the network `172.20.0.0/16`. `172.18.0.0/16` was taken by `appnet`, and `172.19.0.0/16` holds node1's own `eth0` address, so Docker skipped it. The two rules are written by `setupInternalNetworkRules`:

```go
func setupInternalNetworkRules(ctx context.Context, bridgeIface string, prefix netip.Prefix, icc, insert bool) error {
	var version iptables.IPVersion
	var inDropRule, outDropRule iptables.Rule

	if prefix.Addr().Is4() {
		version = iptables.IPv4
		inDropRule = iptables.Rule{
			IPVer: version,
			Table: iptables.Filter,
			Chain: dockerInternalChain,
			Args:  []string{"-i", bridgeIface, "!", "-d", prefix.String(), "-j", "DROP"},
		}
		outDropRule = iptables.Rule{
			IPVer: version,
			Table: iptables.Filter,
			Chain: dockerInternalChain,
			Args:  []string{"-o", bridgeIface, "!", "-s", prefix.String(), "-j", "DROP"},
		}
	} else {
		version = iptables.IPv6
		inDropRule = iptables.Rule{
			IPVer: version,
			Table: iptables.Filter,
```

| Rule | Drops |
|---|---|
| `! -s 172.20.0.0/16 -o br-24311d3d36e7 -j DROP` | A packet going into the internal bridge whose source is not on the network: nothing from outside gets in |
| `! -d 172.20.0.0/16 -i br-24311d3d36e7 -j DROP` | A packet coming out of the bridge whose destination is not on the network: nothing gets out |

`-S` prints them in a slightly different order from the code's arguments (`! -s` before `-o`), because it prints each rule in a fixed order of its own, not as it was typed.

### Rules inside containers

The docs add that "For bridge and other network types, iptables rules for DNS are also created in the container's network namespace" (from the docs). `nsenter -t <pid> -n` runs a command in the network namespace of a process, here the container's first process:

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' app); sudo nsenter -t $pid -n iptables -t nat -S
-P PREROUTING ACCEPT
-P INPUT ACCEPT
-P OUTPUT ACCEPT
-P POSTROUTING ACCEPT
-N DOCKER_OUTPUT
-N DOCKER_POSTROUTING
-A OUTPUT -d 127.0.0.11/32 -j DOCKER_OUTPUT
-A POSTROUTING -d 127.0.0.11/32 -j DOCKER_POSTROUTING
-A DOCKER_OUTPUT -d 127.0.0.11/32 -p tcp -m tcp --dport 53 -j DNAT --to-destination 127.0.0.11:45421
-A DOCKER_OUTPUT -d 127.0.0.11/32 -p udp -m udp --dport 53 -j DNAT --to-destination 127.0.0.11:38202
-A DOCKER_POSTROUTING -s 127.0.0.11/32 -p tcp -m tcp --sport 45421 -j SNAT --to-source :53
-A DOCKER_POSTROUTING -s 127.0.0.11/32 -p udp -m udp --sport 38202 -j SNAT --to-source :53
$ pid=$(docker inspect -f '{{.State.Pid}}' web); sudo nsenter -t $pid -n iptables -t nat -S
-P PREROUTING ACCEPT
-P INPUT ACCEPT
-P OUTPUT ACCEPT
-P POSTROUTING ACCEPT
```

`app` is on a user-defined network, so it uses the embedded DNS server at `127.0.0.11`, and its namespace has the two DNAT and two SNAT rules that send port 53 to the ports the server really listens on (the *Embedded DNS* lesson reads them in full). `web` is on the default bridge, which has no embedded DNS: its namespace has no rules. These rules never filter anything. node1's own `nat` table has the same kind of rules for the same reason: node1 is itself a container on a user-defined network, and the Engine that runs it wrote them. On an ordinary host they are not there.

## The raw table: before anything else

One more rule is in the `raw` table, whose `PREROUTING` chain runs before connection tracking, before DNAT and before any `filter` rule:

```console runnable
$ sudo iptables -t raw -S PREROUTING
-P PREROUTING ACCEPT
-A PREROUTING -d 172.17.0.2/32 ! -i docker0 -j DROP
```

It drops any packet addressed to web's own address that did not arrive on web's own bridge. The code that writes it (from the source, `iptabler/endpoint.go`):

```go
// filterDirectAccess drops packets addressed directly to the container's IP address,
// when direct routing is not permitted by network configuration.
//
// It is a no-op if:
//   - the network is internal
//   - gateway mode is "nat-unprotected" or "routed".
//   - direct routing is enabled at the daemon level.
//   - "raw" rules are disabled (possibly because the host doesn't have the necessary
//     kernel support).
//
// Packets originating on the bridge's own interface and addressed directly to the
// container are allowed - the host always has direct access to its own containers
// (it doesn't need to use the port mapped to its own addresses, although it can).
//
// "Trusted interfaces" are treated in the same way as the bridge itself.
func (n *network) filterDirectAccess(ctx context.Context, ipv iptables.IPVersion, config firewaller.NetworkConfigFam, epIP netip.Addr, enable bool) error {
	if n.config.Internal || config.Unprotected || config.Routed {
		return nil
	}
	// For config that may change between daemon restarts, make sure rules are
	// removed - if the container was left running when the daemon stopped, and
	// direct routing has since been disabled, the rules need to be deleted when
	// cleanup happens on restart. This also means a change in config over a
	// live-restore restart will take effect.
	if n.ipt.config.AllowDirectRouting || rawRulesDisabled(ctx) {
		enable = false
	}
	for _, ifName := range n.config.TrustedHostInterfaces {
		accept := iptables.Rule{IPVer: ipv, Table: iptables.Raw, Chain: "PREROUTING", Args: []string{
			"-d", epIP.String(),
			"-i", ifName,
			"-j", "ACCEPT",
		}}
		if err := appendOrDelChainRule(accept, "DIRECT ACCESS FILTERING - ACCEPT", enable); err != nil {
			return err
		}
	}
	accept := iptables.Rule{IPVer: ipv, Table: iptables.Raw, Chain: "PREROUTING", Args: []string{
		"-d", epIP.String(),
		"!", "-i", n.config.IfName,
		"-j", "DROP",
	}}
	return appendOrDelChainRule(accept, "DIRECT ACCESS FILTERING - DROP", enable)
}
```

So a machine on the LAN that routes a packet straight to `172.17.0.2`, skipping the published port, is dropped here, unless the network is internal, uses the `nat-unprotected` or `routed` gateway mode, the daemon has `allow-direct-routing`, or the packet arrives on one of the network's trusted host interfaces (all in *How publishing works*). It has a second effect that is easy to miss: a container on another network is "not on web's bridge" either. Send a request from web (on `docker0`) to the container `app` on `appnet` (`172.18.0.2`, this time running nginx):

```console runnable
$ sudo iptables -t raw -Z; docker exec web wget -q -T 3 -O /dev/null http://172.18.0.2/; echo exit $?; sudo iptables -t raw -L PREROUTING -v -n
wget: download timed out
exit 1
Chain PREROUTING (policy ACCEPT 0 packets, 0 bytes)
 pkts bytes target     prot opt in     out     source               destination
    0     0 DROP       all  --  !docker0 *       0.0.0.0/0            172.17.0.2
    3   180 DROP       all  --  !br-21e9841532c0 *       0.0.0.0/0            172.18.0.2
```

`-Z` on the `raw` table zeroed its counters first. The request timed out, and the `raw` rule for `172.18.0.2` counted the 3 attempts, all from the wrong bridge. Containers on different networks are kept apart in the `raw` table before the `filter` table sees anything, so nothing in `DOCKER-USER` can let them talk. Here is the attempt, with an `ACCEPT` for exactly that traffic:

```console runnable
$ sudo iptables -F DOCKER-USER; ip=$(docker inspect -f '{{.NetworkSettings.Networks.appnet.IPAddress}}' app); echo $ip; docker exec web wget -q -T 3 -O /dev/null http://$ip/; echo exit $?
172.18.0.2
wget: download timed out
exit 1
$ br=br-$(docker network inspect -f '{{printf "%.12s" .Id}}' appnet); echo $br; sudo iptables -I DOCKER-USER -i docker0 -o $br -j ACCEPT; ip=$(docker inspect -f '{{.NetworkSettings.Networks.appnet.IPAddress}}' app); docker exec web wget -q -T 3 -O /dev/null http://$ip/ && echo reached; sudo iptables -L DOCKER-USER -v -n
br-6a86477b149e
wget: download timed out
Chain DOCKER-USER (1 references)
 pkts bytes target     prot opt in     out     source               destination
    0     0 ACCEPT     all  --  docker0 br-6a86477b149e  0.0.0.0/0            0.0.0.0/0
```

0 packets: the `ACCEPT` never saw them. The docs say the same of direct routing: these packets "never reach the `DOCKER-USER` chain, and a rule in `DOCKER-USER` cannot allow them" (from the docs). The way to let two networks talk is to connect a container to both (`docker network connect`), or to publish the port and use the host's address.

```quiz
id: raw-before-user
question: "A container on network A cannot reach an unpublished port of a container on network B, and an `ACCEPT` rule for exactly that traffic in `DOCKER-USER` counts 0 packets. Why?"
options:
  - text: "A rule in the raw table's PREROUTING chain drops packets for B's container that do not arrive on B's bridge, before the filter table runs"
    correct: true
  - text: "DOCKER-USER only sees traffic from other machines, not from containers"
    why: "It sees every forwarded packet, containers' included; these packets were dropped before the filter table."
  - text: "The ACCEPT is overridden by the DROP in the DOCKER chain"
    why: "In iptables an ACCEPT in DOCKER-USER ends the FORWARD chain; Docker's DROP would never run. The counter would show packets."
  - text: "Containers on different networks have no route to each other"
    why: "The host routes between all its bridges; the packets are dropped by a firewall rule, not lost for lack of a route."
explain: "The raw table runs before conntrack, NAT and filtering. Docker's per-container DROP there is what isolates networks today, and only network or daemon options (trusted interfaces, gateway modes, allow-direct-routing) change it."
```

## DOCKER-USER: your rules, first

`DOCKER-USER` starts empty, with one reference (the jump from `FORWARD`):

```console runnable
$ sudo iptables -L DOCKER-USER -v -n
Chain DOCKER-USER (1 references)
 pkts bytes target     prot opt in     out     source               destination
```

Docker never adds rules to it and never removes yours. To test rules you need a machine that is not node2. The `outside` network namespace is one: a namespace of its own wired to node1 by a veth pair (two virtual interfaces joined like a cable), with `out0` on node1 at `192.168.77.1` and `out1` inside at `192.168.77.2`, and node1 as its default gateway:

```console runnable
$ sudo ip netns add outside; sudo ip link add out0 type veth peer name out1; sudo ip link set out1 netns outside; sudo ip addr add 192.168.77.1/24 dev out0; sudo ip link set out0 up; sudo ip -n outside addr add 192.168.77.2/24 dev out1; sudo ip -n outside link set out1 up; sudo ip -n outside route add default via 192.168.77.1; sudo ip netns exec outside ip route
default via 192.168.77.1 dev out1
192.168.77.0/24 dev out1 proto kernel scope link src 192.168.77.2
```

Both machines reach web's published port:

```console runnable
$ sudo ip netns exec outside curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 192.168.77.1:8080; ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 node1:8080"
200
200
```

### The port in FORWARD is not the port you published

The obvious rule drops TCP to port 8080:

```console runnable
$ sudo iptables -I DOCKER-USER -p tcp --dport 8080 -j DROP; sudo ip netns exec outside curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 192.168.77.1:8080; sudo iptables -L DOCKER-USER -v -n
200
Chain DOCKER-USER (1 references)
 pkts bytes target     prot opt in     out     source               destination
    0     0 DROP       tcp  --  *      *       0.0.0.0/0            0.0.0.0/0            tcp dpt:8080
```

outside still got `200`, and the rule counted 0 packets. DNAT ran in `nat PREROUTING`, before the `filter` table. By the time a packet reaches `FORWARD`, its destination is `172.17.0.2:80`. No forwarded packet has port 8080. A rule on `--dport 80` would match, but it would match every container's port 80, published on any host port or not.

The docs suggest combining a source with `-d` to make "rules specific to" one of the host's addresses (from the docs). The same thing happens:

```console runnable
$ sudo iptables -I DOCKER-USER -d 192.168.77.1 -j DROP; sudo ip netns exec outside curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 192.168.77.1:8080; sudo iptables -L DOCKER-USER -v -n
200
Chain DOCKER-USER (1 references)
 pkts bytes target     prot opt in     out     source               destination
    0     0 DROP       all  --  *      *       0.0.0.0/0            192.168.77.1
```

`-d 192.168.77.1` never matches either: after DNAT, the destination address is the container's too.

What still has the original port and address is the conntrack entry, read above. The `conntrack` match reads it: `--ctorigsrc` is the source of the original direction (the client), `--ctorigdst` and `--ctorigdstport` its destination (the address and port the client asked for). Allow node2 and drop everyone else, on port 8080 only:

```console runnable
$ sudo iptables -F DOCKER-USER; sudo iptables -I DOCKER-USER -p tcp -m conntrack --ctorigdstport 8080 ! --ctorigsrc 172.19.0.4 -j DROP; sudo ip netns exec outside curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 192.168.77.1:8080; ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 node1:8080"; sudo iptables -L DOCKER-USER -v -n
000
200
Chain DOCKER-USER (1 references)
 pkts bytes target     prot opt in     out     source               destination
    3   180 DROP       tcp  --  *      *       0.0.0.0/0            0.0.0.0/0            ! ctorigsrc 172.19.0.4 ctorigdstport 8080
```

outside got `000` and node2 `200`. The counter says 3 packets of 60 bytes: outside's SYN and two retransmissions before `--max-time 3` gave up. `iptables -S` prints the rule in its own order:

```console runnable
$ sudo iptables -S DOCKER-USER
-N DOCKER-USER
-A DOCKER-USER -p tcp -m conntrack ! --ctorigsrc 172.19.0.4 --ctorigdstport 8080 -j DROP
```

`-m conntrack` loads the match module, and every option after it belongs to it. A rule limited to the published port leaves the containers' own traffic alone. `172.19.0.2` is the sandbox's registry mirror, a machine on the LAN that is neither node:

```console runnable
$ docker exec app wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/ && echo reached
reached
```

### Why `--ctorigsrc` and not `-s`

Both directions of a connection cross `FORWARD`. The obvious way to name the client is `-s`, the packet's source:

```console runnable
$ sudo iptables -F DOCKER-USER; sudo iptables -I DOCKER-USER -p tcp -m conntrack --ctorigdstport 8080 ! -s 172.19.0.4 -j DROP; ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 node1:8080"; sudo iptables -L DOCKER-USER -v -n
000
Chain DOCKER-USER (1 references)
 pkts bytes target     prot opt in     out     source               destination
    4   240 DROP       tcp  --  *      *      !172.19.0.4           0.0.0.0/0            ctorigdstport 8080
```

node2 is dropped too. Its own packets pass (their source is `172.19.0.4`), but web's answers have the source `172.17.0.2`, and `--ctorigdstport 8080` is true for them as well, since it describes the connection, not the packet. So the answers are dropped: 4 packets of 60 bytes, web's SYN-ACK answers to node2's attempts. `--ctorigsrc` has the same value for both directions, so it does not have this problem.

### Order and scope

Two more mistakes, in one command. The first `iptables` puts `! --ctorigsrc` before `-m conntrack`, so `iptables` does not know the option yet. The second gets the order right but leaves out the port:

```console runnable
$ sudo iptables -F DOCKER-USER; sudo iptables -I DOCKER-USER ! --ctorigsrc 172.19.0.4 -m conntrack -j DROP 2>&1 | head -2; sudo iptables -I DOCKER-USER -m conntrack ! --ctorigsrc 172.19.0.4 -j DROP; docker exec app wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/; echo exit $?; sudo iptables -L DOCKER-USER -v -n
iptables v1.8.13 (nf_tables): unknown option "--ctorigsrc"
Try `iptables -h' or 'iptables --help' for more information.
wget: download timed out
exit 1
Chain DOCKER-USER (1 references)
 pkts bytes target     prot opt in     out     source               destination
    3   180 DROP       all  --  *      *       0.0.0.0/0            0.0.0.0/0            ! ctorigsrc 172.19.0.4
```

The rule without a port drops every connection whose original source is not node2. That includes the connections the containers open: app's request to the mirror has the original source `172.18.0.2`, so its packets were dropped (3 of them), and the download timed out.

### The docs' examples

The docs restrict external connections with a rule on the external interface: `iptables -I DOCKER-USER -i ext_if ! -s 192.0.2.2 -j DROP` (from the docs). On node1 the external interface is `eth0` and the allowed client is node2:

```console runnable
$ sudo iptables -F DOCKER-USER; sudo iptables -I DOCKER-USER -i eth0 ! -s 172.19.0.4 -j DROP; ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 node1:8080"; sudo ip netns exec outside curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 192.168.77.1:8080; docker exec app wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/; echo exit $?
200
200
wget: download timed out
exit 1
```

| Client | Result | Why |
|---|---|---|
| node2 | `200` | Its packets come in on `eth0` from `172.19.0.4`; web's answers go out through `docker0`, so `-i eth0` does not match them |
| outside | `200` | It comes in on `out0`, not `eth0`. A rule on one interface says nothing about the others |
| app to the mirror | timed out | The **answers** from the mirror come in on `eth0`, from `172.19.0.2` |

The docs see this coming: "You may need to allow responses from servers outside the permitted external address ranges" (from the docs), and give the rule for it, which must be above the `DROP`. `-I` with no number inserts at the top:

```console runnable
$ sudo iptables -I DOCKER-USER -m state --state RELATED,ESTABLISHED -j ACCEPT; docker exec app wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/ && echo reached; sudo iptables -L DOCKER-USER -v -n
reached
Chain DOCKER-USER (1 references)
 pkts bytes target     prot opt in     out     source               destination
   10   830 ACCEPT     all  --  *      *       0.0.0.0/0            0.0.0.0/0            state RELATED,ESTABLISHED
    4   240 DROP       all  --  eth0   *      !172.19.0.4           0.0.0.0/0
```

The `ACCEPT` counted 10 packets: every packet of app's connection after the first, in both directions. The first, app's SYN, was `NEW`, so it went on to Docker's chains, which accepted it. The `DROP` still shows the 4 answers it dropped in the previous attempt. `-m state --state` is an older name for the same check as `-m conntrack --ctstate`. With the `ACCEPT` on top, connections the containers open work again, and the `DROP` only sees packets that start something.

`--src-range` takes a range instead of one address or a subnet, with `-m iprange` loaded first (from the docs). outside's `192.168.77.2` is not in `.3`–`.9`:

```console runnable
$ sudo iptables -F DOCKER-USER; sudo iptables -I DOCKER-USER -m iprange -i out0 ! --src-range 192.168.77.3-192.168.77.9 -j DROP; sudo ip netns exec outside curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 192.168.77.1:8080; sudo iptables -S DOCKER-USER
000
-N DOCKER-USER
-A DOCKER-USER -i out0 -m iprange ! --src-range 192.168.77.3-192.168.77.9 -j DROP
```

And the docs' `--ctorigdst` form, which picks out one of the host's addresses. outside reaches node1 at two addresses: `192.168.77.1` on `out0`, and `172.19.0.3` (node1's `eth0` address, through its default route):

```console runnable
$ sudo iptables -F DOCKER-USER; sudo iptables -I DOCKER-USER -p tcp -m conntrack --ctorigdst 192.168.77.1 --ctorigdstport 8080 -j DROP; sudo ip netns exec outside curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 192.168.77.1:8080; sudo ip netns exec outside curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 172.19.0.3:8080
000
200
```

The same published port, closed on one address and open on the other. The docs add that "Using the `conntrack` extension may result in degraded performance" (from the docs): every packet the rule examines needs its connection looked up. On a busy host, put the rule after an `ESTABLISHED` accept so it only runs for a connection's first packet.

### Rules that survive

`DOCKER-USER` keeps its rules across Engine restarts, and keeps its place:

```console runnable
$ sudo sandbox-dockerd restart; sudo iptables -S DOCKER-USER; sudo iptables -S FORWARD
-N DOCKER-USER
-A DOCKER-USER -p tcp -m conntrack --ctorigdst 192.168.77.1 --ctorigdstport 8080 -j DROP
-P FORWARD ACCEPT
-A FORWARD -j DOCKER-USER
-A FORWARD -j DOCKER-FORWARD
$ sudo iptables -F DOCKER-USER; sudo iptables -S DOCKER-USER
-N DOCKER-USER
```

`-F` flushes the chain (removes every rule in it). A restart is not a reboot: the kernel forgets every rule when the host restarts, so rules you want to keep must be saved with your distribution's tools (`iptables-save` and the service that restores it, for example).

### An ACCEPT is final

In iptables, `ACCEPT` ends the packet's trip through the current table's built-in chain. An `ACCEPT` in `DOCKER-USER` therefore overrides Docker's `DROP` rules, for packets the `raw` table let through. A network with outside's interface trusted shows it. `trusted_host_interfaces` lets packets addressed straight to a container in through the `raw` table when they arrive on the named interface:

```console runnable
$ docker network create --subnet 10.62.0.0/24 -o com.docker.network.bridge.trusted_host_interfaces=out0 metrics >/dev/null; docker run -d --name app --network metrics nginx:alpine >/dev/null; sleep 1; sudo ip netns exec outside curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 10.62.0.2:80; sudo iptables -t raw -S PREROUTING
000
-P PREROUTING ACCEPT
-A PREROUTING -d 10.62.0.2/32 -i out0 -j ACCEPT
-A PREROUTING -d 10.62.0.2/32 ! -i br-d388965b9bf9 -j DROP
```

The `raw` table now has an `ACCEPT` for `10.62.0.2` arriving on `out0`, above the usual `DROP`. Yet outside's request to the container's unpublished port 80 failed:

```console runnable
$ br=br-$(docker network inspect -f '{{printf "%.12s" .Id}}' metrics); sudo iptables -S DOCKER | grep $br; sudo iptables -L DOCKER -v -n | grep -E 'pkts|DROP'
-A DOCKER ! -i br-d388965b9bf9 -o br-d388965b9bf9 -j DROP
 pkts bytes target     prot opt in     out     source               destination
    0     0 DROP       all  --  !docker0 docker0  0.0.0.0/0            0.0.0.0/0
    3   180 DROP       all  --  !br-d388965b9bf9 br-d388965b9bf9  0.0.0.0/0            0.0.0.0/0
```

The `DROP` in `DOCKER` for this bridge counted 3 packets: past the `raw` table, an unpublished port is still closed. An `ACCEPT` in `DOCKER-USER` opens it, for outside's interface and port 80 only:

```console runnable
$ br=br-$(docker network inspect -f '{{printf "%.12s" .Id}}' metrics); sudo iptables -I DOCKER-USER -i out0 -o $br -p tcp --dport 80 -j ACCEPT; sudo ip netns exec outside curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 10.62.0.2:80; sudo iptables -L DOCKER-USER -v -n
200
Chain DOCKER-USER (1 references)
 pkts bytes target     prot opt in     out     source               destination
    7   445 ACCEPT     tcp  --  out0   br-d388965b9bf9  0.0.0.0/0            0.0.0.0/0            tcp dpt:80
```

`200`. Seven packets were accepted in `DOCKER-USER`, and Docker's chains never saw them. This is the power that makes `DOCKER-USER` useful, and the reason to keep its `ACCEPT` rules narrow. The nftables backend works differently here, as you will see.

```quiz
id: ctorigdstport
question: "Why do DOCKER-USER rules match `--ctorigdstport 8080` instead of `--dport 8080` for a port published as `-p 8080:80`?"
options:
  - text: "DNAT has already changed the destination port to 80 when the packet reaches FORWARD"
    correct: true
  - text: "--dport only works in the nat table"
    why: --dport works in any table; it just sees the rewritten port here.
  - text: "Docker blocks --dport rules in DOCKER-USER"
    why: Docker never reads or changes the rules in DOCKER-USER.
  - text: "--dport needs -m tcp, which DOCKER-USER does not load"
    why: "`-p tcp` loads the tcp match implicitly; the rule was accepted and simply never matched."
explain: "conntrack keeps both the original and the translated destination of every connection, and `-m conntrack --ctorigdstport` reads the original one."
```

```quiz
id: s-drops-replies
question: "`iptables -I DOCKER-USER -p tcp -m conntrack --ctorigdstport 8080 ! -s 172.19.0.4 -j DROP` blocks node2 (`172.19.0.4`) as well as everyone else. Why?"
options:
  - text: "The container's answers have the container's address as their source, and match the rule"
    correct: true
  - text: "-s matches the address after SNAT, which is node1's"
    why: "Nothing SNATs node2's requests; the container logs node2's own address."
  - text: "! -s needs -m iprange to work"
    why: "-s is a basic match; -m iprange is only for --src-range and --dst-range."
  - text: "--ctorigdstport only matches the reply direction"
    why: "It matches both directions, which is exactly why the answers are caught."
explain: "Use `! --ctorigsrc 172.19.0.4`: it names the client of the connection, which is the same for both directions."
```

```task
id: allow-node2
title: Only node2 may connect
goal: "**web** publishes port 8080. Another machine, **outside**, is wired to node1 at `192.168.77.2` (run commands on it with `ip netns exec outside …`). Allow only node2 to reach port 8080 from other machines: requests from outside must be dropped. web must keep answering on node1's localhost and keep its own access to other machines."
hints:
  - "Rules go in `DOCKER-USER`, and must match the port the client asked for: `-m conntrack --ctorigdstport 8080`."
  - "The container's replies cross `DOCKER-USER` too, from its own address. `--ctorigsrc` matches the client in both directions."
  - "`getent hosts node2` gives node2's address."
  - "Try it: `ip netns exec outside curl --max-time 3 192.168.77.1:8080`."
setup: |
  docker rm -f web >/dev/null 2>&1
  sudo iptables -F DOCKER-USER
  docker run -d --name web -p 8080:80 nginx:alpine >/dev/null
  ip netns delete outside 2>/dev/null
  sudo ip link delete out0 2>/dev/null
  sudo ip netns add outside
  sudo ip link add out0 type veth peer name out1
  sudo ip link set out1 netns outside
  sudo ip addr add 192.168.77.1/24 dev out0
  sudo ip link set out0 up
  ip -n outside addr add 192.168.77.2/24 dev out1
  ip -n outside link set out1 up
  ip -n outside route add default via 192.168.77.1
checks:
  - name: node2 reaches port 8080
    node: 2
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 node1:8080
    expect: "200"
    within: 10
  - name: outside is dropped
    run: sudo ip netns exec outside curl -s -o /dev/null -w '%{http_code}' --max-time 3 192.168.77.1:8080
    expect: "000"
  - name: localhost:8080 still answers on node1
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 localhost:8080
    expect: "200"
  - name: web still reaches other machines
    run: docker exec web wget -q -T 3 -O /dev/null http://$(getent hosts mirror | cut -d' ' -f1):5000/v2/ && echo reached
    expect: reached
solution: sudo iptables -I DOCKER-USER -p tcp -m conntrack --ctorigdstport 8080 ! --ctorigsrc $(getent hosts node2 | cut -d' ' -f1) -j DROP
```

## IP forwarding and the FORWARD policy

A packet from outside to a container is not for the host itself: the kernel has to **forward** it, from `eth0` to `docker0`, as a router would. Linux only forwards when the `net.ipv4.ip_forward` setting (and `net.ipv6.conf.all.forwarding` for IPv6) is 1. The docs, under "Docker on a router":

> On Linux, Docker needs "IP Forwarding" enabled on the host. So, it enables the `sysctl` settings `net.ipv4.ip_forward` and `net.ipv6.conf.all.forwarding` if they are not already enabled when it starts. When it does that, it also configures the firewall to drop forwarded packets unless they are explicitly accepted. (from the docs)

Forwarding is a setting of the whole host, so turning it on makes the host a router for **every** interface, not only Docker's. The `DROP` policy is Docker's way of not opening that door by accident. To see both, give node1 a second LAN. Next to `outside` on `out0`, a namespace `lan2` on `lan0`, at `10.88.0.2` with node1 at `10.88.0.1` as its gateway:

```bash runnable
sudo ip netns add lan2
sudo ip link add lan0 type veth peer name lan1
sudo ip link set lan1 netns lan2
sudo ip addr add 10.88.0.1/24 dev lan0
sudo ip link set lan0 up
ip -n lan2 addr add 10.88.0.2/24 dev lan1
ip -n lan2 link set lan1 up
ip -n lan2 route add default via 10.88.0.1
```

`sysctl` reads a kernel setting. In the sandbox, forwarding was already on when node1's Engine started:

```console runnable
$ sysctl net.ipv4.ip_forward; sudo iptables -S FORWARD | head -1
net.ipv4.ip_forward = 1
-P FORWARD ACCEPT
```

So Docker changed nothing, and the policy is still `ACCEPT`. node1 routes between its two LANs:

```console runnable
$ sudo ip netns exec outside ping -c1 -W1 10.88.0.2 | grep -E 'packets|bytes from'
64 bytes from 10.88.0.2: icmp_seq=1 ttl=63 time=0.090 ms
1 packets transmitted, 1 received, 0% packet loss, time 0ms
```

`ttl=63`: the reply's time-to-live went down by one, one router hop (node1). This is what the code does (from the source, `drivers/bridge/bridge_linux.go`):

```go
		// Enable IP Forwarding
		{
			config.EnableIPv4 && d.config.EnableIPForwarding,
			"setupIPv4Forwarding",
			func(*networkConfiguration, *bridgeInterface) error {
				ffd, ok := d.firewaller.(filterForwardDropper)
				if !ok {
					// The firewaller can't drop non-Docker forwarding. It's up to the user to enable
					// forwarding on their host, and configure their firewall appropriately.
					return checkIPv4Forwarding()
				}
				// Enable forwarding and set a default-drop forwarding policy if necessary.
				return setupIPv4Forwarding(ffd, d.config.EnableIPTables && !d.config.DisableFilterForwardDrop)
			},
```

and (from the source, `drivers/bridge/setup_ip_forwarding.go`):

```go
func setupIPv4Forwarding(ffd filterForwardDropper, wantFilterForwardDrop bool) (retErr error) {
	changed, err := configureIPForwarding(ipv4ForwardConf, '1')
	if err != nil {
		return err
	}
	if changed {
		defer func() {
			if retErr != nil {
				if _, err := configureIPForwarding(ipv4ForwardConf, '0'); err != nil {
					log.G(context.TODO()).WithError(err).Error("Cannot disable IPv4 forwarding")
				}
			}
		}()
	}

	// When enabling ip_forward set the default policy on forward chain to drop.
	if changed && wantFilterForwardDrop {
		if err := ffd.FilterForwardDrop(context.TODO(), firewaller.IPv4); err != nil {
			return err
		}
	}
	return nil
}
```

`configureIPForwarding` writes `1` to `/proc/sys/net/ipv4/ip_forward` and reports whether the value **changed**. The `DROP` policy is set only when it changed, and only when `iptables` is on and `ip-forward-no-drop` is not. The iptables backend sets it like this, and sets it again whenever firewalld reloads its rules (from the source, `iptabler/iptabler.go`):

```go
func (ipt *Iptabler) FilterForwardDrop(ctx context.Context, ipv firewaller.IPVersion) error {
	var iptv iptables.IPVersion
	switch ipv {
	case firewaller.IPv4:
		iptv = iptables.IPv4
	case firewaller.IPv6:
		iptv = iptables.IPv6
	default:
		return fmt.Errorf("unknown IP version %v", ipv)
	}
	iptable := iptables.GetIptable(iptv)
	if err := iptable.SetDefaultPolicy(iptables.Filter, "FORWARD", iptables.Drop); err != nil {
		return err
	}
	iptables.OnReloaded(func() {
		log.G(ctx).WithFields(log.Fields{"ipv": ipv}).Debug("Setting the default DROP policy on firewall reload")
		if err := iptable.SetDefaultPolicy(iptables.Filter, "FORWARD", iptables.Drop); err != nil {
			log.G(ctx).WithFields(log.Fields{
				"error": err,
				"ipv":   ipv,
			}).Warn("Failed to set the default DROP policy on firewall reload")
		}
	})
	return nil
}
```

Turn forwarding off and restart the Engine. Network settings like this one belong to a network namespace, and node1 is a container with a namespace of its own, so this changes nothing for the machine that runs the sandbox. On a real host, it is the host's setting:

```console runnable
$ sudo sysctl -w net.ipv4.ip_forward=0; sudo sandbox-dockerd restart; sysctl net.ipv4.ip_forward; sudo iptables -S FORWARD
net.ipv4.ip_forward = 0
net.ipv4.ip_forward = 1
-P FORWARD DROP
-A FORWARD -j DOCKER-USER
-A FORWARD -j DOCKER-FORWARD
```

`sysctl -w` writes the setting. The first line is the write (`0`), the second the value after the restart: Docker turned it back on, and this time it also set `-P FORWARD DROP`. node1 has stopped routing between the LANs:

```console runnable
$ sudo ip netns exec outside ping -c1 -W1 10.88.0.2 | grep -E 'packets|bytes from'; sudo iptables -L FORWARD -v -n | head -3
1 packets transmitted, 0 received, 100% packet loss, time 0ms
Chain FORWARD (policy DROP 1 packets, 84 bytes)
 pkts bytes target     prot opt in     out     source               destination
    1    84 DOCKER-USER  all  --  *      *       0.0.0.0/0            0.0.0.0/0
```

The policy line counts the packet it dropped: 1 packet of 84 bytes, the ping (a 20-byte IP header, an 8-byte ICMP header and 56 bytes of data). It passed through `DOCKER-USER` and `DOCKER-FORWARD`, no rule decided, and it fell off the end of `FORWARD`.

### Allowing forwarding between host interfaces

The docs' answer: "If Docker has set the default policy of the `FORWARD` chain in the `filter` table to `DROP`, a rule in `DOCKER-USER` can be used to allow forwarding between host interfaces", with the example `iptables -I DOCKER-USER -i src_if -o dst_if -j ACCEPT` (from the docs):

```console runnable
$ sudo iptables -I DOCKER-USER -i out0 -o lan0 -j ACCEPT; sudo ip netns exec outside ping -c1 -W1 10.88.0.2 | grep -E 'packets|bytes from'; sudo iptables -L DOCKER-USER -v -n; sudo iptables -L FORWARD -v -n | head -1
1 packets transmitted, 0 received, 100% packet loss, time 0ms
Chain DOCKER-USER (1 references)
 pkts bytes target     prot opt in     out     source               destination
    1    84 ACCEPT     all  --  out0   lan0    0.0.0.0/0            0.0.0.0/0
Chain FORWARD (policy DROP 2 packets, 168 bytes)
```

Still `100% packet loss`. The `ACCEPT` counted 1 packet, the request, which reached lan2. The reply comes back the other way, from `lan0` to `out0`, and nothing accepts that direction: the policy counter went from 1 to 2. Docker's `DOCKER-CT` would not help, because it only accepts established connections going into a Docker bridge. The docs' rule is one direction; a conversation needs both:

```console runnable
$ sudo iptables -I DOCKER-USER -i lan0 -o out0 -j ACCEPT; sudo ip netns exec outside ping -c1 -W1 10.88.0.2 | grep -E 'packets|bytes from'; sudo iptables -L DOCKER-USER -v -n
64 bytes from 10.88.0.2: icmp_seq=1 ttl=63 time=0.057 ms
1 packets transmitted, 1 received, 0% packet loss, time 0ms
Chain DOCKER-USER (1 references)
 pkts bytes target     prot opt in     out     source               destination
    1    84 ACCEPT     all  --  lan0   out0    0.0.0.0/0            0.0.0.0/0
    2   168 ACCEPT     all  --  out0   lan0    0.0.0.0/0            0.0.0.0/0
```

Now both rules count packets, and the ping works. Instead of the second rule you could accept `-m conntrack --ctstate RELATED,ESTABLISHED`, which lets replies back but lets lan2 start nothing.

### The policy outlives the reason for it

Docker never sets the policy back. Flush your rules, restore the default `daemon.json` and restart:

```console runnable
$ sudo iptables -F DOCKER-USER; sudo sandbox-dockerd config-reset; sudo sandbox-dockerd restart; sudo iptables -S FORWARD | head -1
-P FORWARD DROP
```

Still `DROP`. Only a reboot (the kernel starts with `ACCEPT`) or `iptables -P FORWARD ACCEPT` changes it. A host where Docker was installed and then removed can keep a `DROP` policy until the next reboot.

### ip-forward-no-drop

"To stop Docker from setting the forwarding policy to "drop", include `"ip-forward-no-drop": true` in `/etc/docker/daemon.json`" (from the docs). Put the policy back by hand, turn forwarding off again, and start with the option:

```console runnable
$ sudo iptables -P FORWARD ACCEPT; sudo sysctl -w net.ipv4.ip_forward=0; jq '. + {"ip-forward-no-drop": true}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json; sudo sandbox-dockerd restart; sysctl net.ipv4.ip_forward; sudo iptables -S FORWARD | head -1; docker info -f '{{json .FirewallBackend}}'
net.ipv4.ip_forward = 0
net.ipv4.ip_forward = 1
-P FORWARD ACCEPT
{"Driver":"iptables","Info":[["EnableUserlandProxy","true"],["UserlandProxyPath","/usr/bin/docker-proxy"]]}
```

`jq '. + {...}'` adds a key to the JSON object. It writes to `/tmp/d.json` first because a shell redirect into the file `jq` is reading would empty it before `jq` read it; `sudo mv` then moves the result over the original, in `/etc/docker`, which is root's. Docker turned forwarding on (`0`, then `1`) and left the policy at `ACCEPT`. The last line is the Engine's firewall section of `docker info`: the backend (`iptables`), and two facts about it, that the userland proxy is on and where its binary is.

```console runnable
$ sudo ip netns exec outside ping -c1 -W1 10.88.0.2 | grep -E 'packets|bytes from'
64 bytes from 10.88.0.2: icmp_seq=1 ttl=63 time=0.048 ms
1 packets transmitted, 1 received, 0% packet loss, time 0ms
```

node1 routes between the LANs again with no rule at all. The docs call `DROP` "the recommended setting when IP Forwarding is enabled, unless router functionality is required" (from the docs). With `ip-forward-no-drop`, filtering the routed traffic is your job.

### ip-forward false

`"ip-forward": false` tells Docker not to touch the setting at all. With forwarding off:

```console runnable
$ sudo sysctl -w net.ipv4.ip_forward=0; jq 'del(."ip-forward-no-drop") + {"ip-forward": false}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json; cat /etc/docker/daemon.json; sudo sandbox-dockerd restart; sysctl net.ipv4.ip_forward; sudo iptables -S FORWARD | head -1
net.ipv4.ip_forward = 0
{
  "hosts": [
    "unix:///var/run/docker.sock"
  ],
  "registry-mirrors": [
    "http://mirror:5000"
  ],
  "ip-forward": false
}
net.ipv4.ip_forward = 0
-P FORWARD ACCEPT
$ docker run -d --name web -p 8080:80 nginx:alpine; sleep 1; curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 localhost:8080; ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 node1:8080"; docker exec web wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/; echo exit $?
WARNING: IPv4 forwarding is disabled. Networking will not work.
14bcd43d9cab4e6bcbe109f3597e499b411b5582fdea80ddfe9c077160eb6b7b
200
000
wget: download timed out
exit 1
```

The policy stayed `ACCEPT` and forwarding stayed `0`. `docker run` printed a warning before the container's ID: the CLI asks the daemon for `docker info` and warns when forwarding is off. Then:

| Client | Result | Why |
|---|---|---|
| node1's own `localhost:8080` | `200` | The connection goes to docker-proxy, a process on node1, which opens its own connection to the container. Nothing is forwarded from one interface to another by the kernel |
| node2 | `000` | DNAT rewrites the packet to `172.17.0.2:80`, and then the kernel would have to forward it from `eth0` to `docker0`. It does not |
| web to the mirror | timed out | The container's packets would have to be forwarded from `docker0` to `eth0` |

The counters show where node2's packets stopped:

```console runnable
$ sudo iptables -L FORWARD -v -n | head -1; sudo iptables -t nat -L DOCKER -v -n
Chain FORWARD (policy ACCEPT 17 packets, 2195 bytes)
Chain DOCKER (2 references)
 pkts bytes target     prot opt in     out     source               destination
    3   180 DNAT       tcp  --  !docker0 *       0.0.0.0/0            0.0.0.0/0            tcp dpt:8080 to:172.17.0.2:80
```

The `DNAT` rule counted 3 packets: node2's SYN and two retransmissions were rewritten. Forwarding off means the kernel's routing step refuses a packet that is not for the host itself, so they never reached `FORWARD`. The policy counter on the first line is from earlier experiments in this namespace; counters only start again from 0 with `-Z`. Turn forwarding on, and the same container works for everyone:

```console runnable
$ sudo sysctl -w net.ipv4.ip_forward=1; ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 node1:8080"; docker exec web wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/ && echo reached
net.ipv4.ip_forward = 1
200
reached
```

`docker info` keeps warning while forwarding is off:

```console runnable
$ docker info 2>&1 | grep -i -A1 warning
WARNING: IPv4 forwarding is disabled
```

`ip-forward: false` is for hosts where something else manages forwarding and the firewall. With the iptables backend, the Engine then never checks the setting. With nftables it is different, as you will see.

```quiz
id: forward-policy
question: "On a host where `net.ipv4.ip_forward` is 0, the Engine starts with the iptables backend and default options. What happens to the FORWARD chain's policy, and when does it change back?"
options:
  - text: "Docker sets forwarding to 1 and the policy to DROP; the policy stays DROP until a reboot or iptables -P FORWARD ACCEPT, even after Docker stops"
    correct: true
  - text: "Docker sets forwarding to 1 and leaves the policy at ACCEPT"
    why: "That is what happens when forwarding was already 1, or with ip-forward-no-drop."
  - text: "Docker sets the policy to DROP and puts it back to ACCEPT when it stops"
    why: "Docker never restores the policy; a restart with the default daemon.json left it at DROP."
  - text: "Docker refuses to start until forwarding is turned on"
    why: "That is the nftables backend; the iptables backend turns forwarding on itself."
explain: "setupIPv4Forwarding sets the DROP policy only when it changed the setting itself. Allow other routed traffic with ACCEPT rules in DOCKER-USER, in both directions, or start with ip-forward-no-drop."
```

```task
id: router
title: Route between two LANs again
goal: "node1 is also the router between two LANs: **outside** (`192.168.77.2`, on node1's `out0`) and **lan2** (`10.88.0.2`, on node1's `lan0`). Since the Engine turned IP forwarding on, its `DROP` policy has stopped that. Let outside and lan2 ping each other in both directions **without** changing the `FORWARD` policy. **web**'s published port 8080 must keep working for node2."
hints:
  - "`iptables -L FORWARD -v -n` shows the policy and how many packets it has dropped."
  - "Rules in `DOCKER-USER` run before the policy, and survive Engine restarts."
  - "A ping is a request and a reply, and each crosses `FORWARD` in its own direction."
setup: |
  docker rm -f web >/dev/null 2>&1
  sudo iptables -F DOCKER-USER
  ip netns delete outside 2>/dev/null
  ip netns delete lan2 2>/dev/null
  sudo ip link delete out0 2>/dev/null
  sudo ip link delete lan0 2>/dev/null
  sudo sandbox-dockerd config-reset >/dev/null 2>&1
  sysctl -qw net.ipv4.ip_forward=0
  sudo sandbox-dockerd restart >/dev/null
  sudo ip netns add outside
  sudo ip link add out0 type veth peer name out1
  sudo ip link set out1 netns outside
  sudo ip addr add 192.168.77.1/24 dev out0
  sudo ip link set out0 up
  ip -n outside addr add 192.168.77.2/24 dev out1
  ip -n outside link set out1 up
  ip -n outside route add default via 192.168.77.1
  sudo ip netns add lan2
  sudo ip link add lan0 type veth peer name lan1
  sudo ip link set lan1 netns lan2
  sudo ip addr add 10.88.0.1/24 dev lan0
  sudo ip link set lan0 up
  ip -n lan2 addr add 10.88.0.2/24 dev lan1
  ip -n lan2 link set lan1 up
  ip -n lan2 route add default via 10.88.0.1
  docker run -d --name web -p 8080:80 nginx:alpine >/dev/null
checks:
  - name: The FORWARD policy is still DROP
    run: sudo iptables -S FORWARD | head -1
    expect: -P FORWARD DROP
  - name: outside pings lan2
    run: sudo ip netns exec outside ping -c1 -W2 10.88.0.2 >/dev/null && echo ok
    expect: ok
  - name: lan2 pings outside
    run: sudo ip netns exec lan2 ping -c1 -W2 192.168.77.2 >/dev/null && echo ok
    expect: ok
  - name: node2 reaches port 8080
    node: 2
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 node1:8080
    expect: "200"
    within: 10
solution: |
  sudo iptables -I DOCKER-USER -i out0 -o lan0 -j ACCEPT
  sudo iptables -I DOCKER-USER -i lan0 -o out0 -j ACCEPT
```

## Turning the rules off: iptables false

The docs describe the switch, and advise against it:

> Setting the `iptables` or `ip6tables` keys to `false` in daemon configuration, will prevent Docker from creating most of its `iptables` or `nftables` rules. But, this option is not appropriate for most users, it is likely to break container networking for the Engine. (from the docs)

and what it breaks: "with Docker's firewalling disabled and no replacement rules, containers in bridge networks will not be able to access internet hosts by masquerading, but all of their ports will be accessible to hosts on the local network" (from the docs). Restart with `"iptables": false` and look at the masquerading rules before and after:

```console runnable
$ sudo sandbox-dockerd config-reset; sudo iptables -t nat -S POSTROUTING; jq '. + {"iptables": false}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json; sudo sandbox-dockerd restart; sudo iptables -t nat -S POSTROUTING
-P POSTROUTING ACCEPT
-A POSTROUTING -s 172.17.0.0/16 ! -o docker0 -j MASQUERADE
-A POSTROUTING -s 172.18.0.0/16 ! -o br-6a86477b149e -j MASQUERADE
-A POSTROUTING -d 127.0.0.11/32 -j DOCKER_POSTROUTING
-P POSTROUTING ACCEPT
-A POSTROUTING -s 172.17.0.0/16 ! -o docker0 -j MASQUERADE
-A POSTROUTING -s 172.18.0.0/16 ! -o br-6a86477b149e -j MASQUERADE
-A POSTROUTING -d 127.0.0.11/32 -j DOCKER_POSTROUTING
```

The same rules, before and after. With `iptables` off, the bridge driver still creates its iptables firewaller, but with IPv4 and IPv6 both off (`IPv4: config.EnableIPTables`), so `NewIptabler` skips `removeIPChains` and `setupIPChains`. Nothing removes the rules of the previous run, and they stay exactly as they were. They do not grow, either. Start web, a network `lan` on `10.61.0.0/24` and a container `app` (nginx) on it, then read all three tables:

```console runnable
$ docker run -d --name web -p 8080:80 nginx:alpine >/dev/null; docker network create --subnet 10.61.0.0/24 lan >/dev/null; docker run -d --name app --network lan nginx:alpine >/dev/null; sudo iptables -S; sudo iptables -t nat -S; sudo iptables -t raw -S
-P INPUT ACCEPT
-P FORWARD ACCEPT
-P OUTPUT ACCEPT
-N DOCKER
-N DOCKER-BRIDGE
-N DOCKER-CT
-N DOCKER-FORWARD
-N DOCKER-INTERNAL
-N DOCKER-USER
-A FORWARD -j DOCKER-USER
-A FORWARD -j DOCKER-FORWARD
-A DOCKER ! -i docker0 -o docker0 -j DROP
-A DOCKER-BRIDGE -o docker0 -j DOCKER
-A DOCKER-CT -o docker0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
-A DOCKER-FORWARD -j DOCKER-CT
-A DOCKER-FORWARD -j DOCKER-INTERNAL
-A DOCKER-FORWARD -j DOCKER-BRIDGE
-A DOCKER-FORWARD -i docker0 -j ACCEPT
-P PREROUTING ACCEPT
-P INPUT ACCEPT
-P OUTPUT ACCEPT
-P POSTROUTING ACCEPT
-N DOCKER
-N DOCKER_OUTPUT
-N DOCKER_POSTROUTING
-A PREROUTING -m addrtype --dst-type LOCAL -j DOCKER
-A OUTPUT -d 127.0.0.11/32 -j DOCKER_OUTPUT
-A OUTPUT ! -d 127.0.0.0/8 -m addrtype --dst-type LOCAL -j DOCKER
-A POSTROUTING -s 172.17.0.0/16 ! -o docker0 -j MASQUERADE
-A POSTROUTING -d 127.0.0.11/32 -j DOCKER_POSTROUTING
-A DOCKER_OUTPUT -d 127.0.0.11/32 -p tcp -m tcp --dport 53 -j DNAT --to-destination 127.0.0.11:37479
-A DOCKER_OUTPUT -d 127.0.0.11/32 -p udp -m udp --dport 53 -j DNAT --to-destination 127.0.0.11:38491
-A DOCKER_POSTROUTING -s 127.0.0.11/32 -p tcp -m tcp --sport 37479 -j SNAT --to-source :53
-A DOCKER_POSTROUTING -s 127.0.0.11/32 -p udp -m udp --sport 38491 -j SNAT --to-source :53
-P PREROUTING ACCEPT
-P OUTPUT ACCEPT
```

Compare with the start of the lesson: there is no `ACCEPT` for web's port in `DOCKER`, no `DNAT` for 8080 in the `nat` table, nothing for the new network's bridge, and the `raw` table is empty. What is there is the default bridge's rules from the run before.

Each of the docs' claims, tested:

```console runnable
$ ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 node1:8080"; ps -eo args | grep '^/usr/bin/[d]ocker-proxy'
200
/usr/bin/docker-proxy -proto tcp -host-ip 0.0.0.0 -host-port 8080 -container-ip 172.17.0.2 -container-port 80 -use-listen-fd
/usr/bin/docker-proxy -proto tcp -host-ip :: -host-port 8080 -container-ip 172.17.0.2 -container-port 80 -use-listen-fd
```

The published port still answers node2, because docker-proxy listens on `0.0.0.0:8080` and `[::]:8080` whatever the firewall does: the request reaches node1 itself, and the proxy opens its own connection to the container. As the last lesson showed, the container then sees the proxy's address, not node2's.

```console runnable
$ docker exec app wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/; echo exit $?
wget: download timed out
exit 1
```

No masquerading for the new network: app's packets leave node1 with their source `10.61.0.2`, and the mirror has no route back to that address.

```console runnable
$ ssh node2 'sudo ip route add 10.61.0.0/24 via 172.19.0.3 && curl -s -o /dev/null -w "%{http_code}\n" --max-time 3 10.61.0.2:80; sudo ip route del 10.61.0.0/24 via 172.19.0.3'
200
```

"all of their ports will be accessible": node2, with a route to `10.61.0.0/24` through node1, reached app's port 80 directly, a port app never published. No `raw` rule drops it and no `DOCKER` rule filters it. The `ip route del ... via` at the end removes node2's route again.

Leftover rules keep doing their job, which hides the effect for older networks:

```console runnable
$ docker run -d --name web -p 8080:80 nginx:alpine >/dev/null; docker network create --subnet 10.61.0.0/24 lan >/dev/null; docker run -d --name app --network lan nginx:alpine >/dev/null; sleep 1; docker exec web wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/ && echo reached; docker exec app wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/; echo exit $?
reached
wget: download timed out
exit 1
```

web, on the default bridge, still reaches the mirror, through the `MASQUERADE` rule left from the previous run. app, on the new network, does not. Delete the leftover and web is cut off too:

```console runnable
$ sudo iptables -t nat -D POSTROUTING -s 172.17.0.0/16 ! -o docker0 -j MASQUERADE; docker exec web wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/; echo exit $?
wget: download timed out
exit 1
```

Masquerading is now yours to write. The rule Docker would have written for `lan`:

```console runnable
$ sudo iptables -t nat -I POSTROUTING -s 10.61.0.0/24 ! -o br-$(docker network inspect -f '{{printf "%.12s" .Id}}' lan) -j MASQUERADE; docker exec app wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/ && echo reached; sudo iptables -t nat -S POSTROUTING
reached
-P POSTROUTING ACCEPT
-A POSTROUTING -s 10.61.0.0/24 ! -o br-829cbddf4da5 -j MASQUERADE
-A POSTROUTING -s 172.18.0.0/16 ! -o br-6a86477b149e -j MASQUERADE
-A POSTROUTING -d 127.0.0.11/32 -j DOCKER_POSTROUTING
```

`br-` plus the first 12 characters of the network ID is the bridge's name. app reaches the mirror again. Not everything stops, either. The embedded DNS server still answers on the user network:

```console runnable
$ docker exec app nslookup app | grep -E '^(Server|Name|Address)'
Server:		127.0.0.11
Address:	127.0.0.11:53
Name:	app
Address: 10.61.0.2
```

because the rules that send `127.0.0.11:53` to it, inside the container's namespace, are still written. Start a container on the default bridge (no DNS rules), then connect it to a user network:

```console runnable
$ jq '. + {"iptables": false}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json; sudo sandbox-dockerd restart; docker run -d --name app nginx:alpine >/dev/null; pid=$(docker inspect -f '{{.State.Pid}}' app); sudo nsenter -t $pid -n iptables -t nat -S
-P PREROUTING ACCEPT
-P INPUT ACCEPT
-P OUTPUT ACCEPT
-P POSTROUTING ACCEPT
$ docker network create lan >/dev/null; docker network connect lan app; sudo nsenter -t $(docker inspect -f '{{.State.Pid}}' app) -n iptables -t nat -S
-P PREROUTING ACCEPT
-P INPUT ACCEPT
-P OUTPUT ACCEPT
-P POSTROUTING ACCEPT
-N DOCKER_OUTPUT
-N DOCKER_POSTROUTING
-A OUTPUT -d 127.0.0.11/32 -j DOCKER_OUTPUT
-A POSTROUTING -d 127.0.0.11/32 -j DOCKER_POSTROUTING
-A DOCKER_OUTPUT -d 127.0.0.11/32 -p tcp -m tcp --dport 53 -j DNAT --to-destination 127.0.0.11:42591
-A DOCKER_OUTPUT -d 127.0.0.11/32 -p udp -m udp --dport 53 -j DNAT --to-destination 127.0.0.11:54389
-A DOCKER_POSTROUTING -s 127.0.0.11/32 -p tcp -m tcp --sport 42591 -j SNAT --to-source :53
-A DOCKER_POSTROUTING -s 127.0.0.11/32 -p udp -m udp --sport 54389 -j SNAT --to-source :53
```

The DNS rules arrived with the user network, `iptables: false` or not. This is the docs' "It is not possible to completely prevent Docker from creating firewall rules" (from the docs). Restore the default `daemon.json`:

```console runnable
$ sudo sandbox-dockerd config-reset; sudo iptables -t nat -S POSTROUTING
-P POSTROUTING ACCEPT
-A POSTROUTING -s 172.17.0.0/16 ! -o docker0 -j MASQUERADE
-A POSTROUTING -s 10.61.0.0/24 ! -o br-829cbddf4da5 -j MASQUERADE
-A POSTROUTING -s 172.18.0.0/16 ! -o br-6a86477b149e -j MASQUERADE
-A POSTROUTING -d 127.0.0.11/32 -j DOCKER_POSTROUTING
```

Docker rebuilt its own rules, and the rule written by hand for `10.61.0.0/24` is still there, now pointing at a bridge that no longer exists (the network was removed). Docker only removes rules it wrote. Delete such a rule with the same arguments after `-D`.

```quiz
id: iptables-false
question: "A host runs with `\"iptables\": false`. A container on a new user-defined network publishes `-p 8080:80` and runs a web server on port 9000 that it does not publish. What can another machine on the LAN do?"
options:
  - text: "Reach port 8080 through docker-proxy, and reach port 9000 directly if it routes the network's subnet through the host"
    correct: true
  - text: "Nothing: with iptables off, no ports are published"
    why: "docker-proxy still listens on the published port and relays to the container."
  - text: "Reach port 8080 only; port 9000 is still dropped by the raw table"
    why: "With iptables off Docker writes no raw rules for new containers, so direct routing reaches every port."
  - text: "Reach both ports, and the container can reach the internet through masquerading"
    why: "No MASQUERADE rule is written for the new network, so its outgoing traffic has no way back."
explain: "With its firewalling off, Docker writes no DNAT, filter, raw or masquerade rules for new networks and containers. Rules from an earlier run stay until you delete them, and DNS rules inside containers are still written."
```

## The nftables backend

nftables is the newer packet filter in the Linux kernel, the successor to iptables. Its rules live in **tables** that you name yourself, each holding **chains**; a chain with a `hook` and a `priority` is a **base chain**, which the kernel calls at that hook. Several base chains can sit on the same hook, from different tables, and the kernel runs them in order of priority, lowest number first. The docs' warning comes first:

> Support for nftables introduced in Docker 29.0.0 is experimental, configuration options, behavior and implementation may all change in future releases. The rules for overlay networks have not yet been migrated from iptables. Therefore, nftables cannot be enabled when the Docker daemon is running in Swarm mode. (from the docs)

### Switching

The option takes exactly two values:

```console runnable
$ jq '. + {"firewall-backend": "nft"}' /etc/docker/daemon.json > ~/bad.json; dockerd --validate --config-file /home/learner/bad.json; echo exit $?
unable to configure the Docker daemon with file /home/learner/bad.json: merged configuration validation from file and command line flags failed: invalid firewall-backend: allowed values are "iptables" and "nftables"
exit 1
```

`dockerd --validate` checks a configuration file without starting anything (the *Daemon logs* lesson covers it). Before switching, remove app and the `metrics` network from *An ACCEPT is final*, and put the port-8080 rule back in `DOCKER-USER`, to see what happens to it. Then switch:

```console runnable
$ sudo iptables -F DOCKER-USER; sudo iptables -I DOCKER-USER -p tcp -m conntrack --ctorigdstport 8080 ! --ctorigsrc 172.19.0.4 -j DROP; docker rm -f -v app >/dev/null; docker network rm metrics >/dev/null; jq '. + {"firewall-backend": "nftables"}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json; sudo sandbox-dockerd restart; docker info -f '{{json .FirewallBackend}}'
{"Driver":"nftables","Info":[["EnableUserlandProxy","true"],["UserlandProxyPath","/usr/bin/docker-proxy"]]}
```

`FirewallBackend.Driver` is now `nftables`. The choice is made once, at start (from the source, `libnetwork/firewall_linux.go`):

```go
func (c *Controller) selectFirewallBackend() error {
	// If explicitly configured to use iptables, don't consider nftables.
	if c.cfg.FirewallBackend == "iptables" {
		return nil
	}
	// If configured to use nftables, but it can't be initialised, return an error.
	if c.cfg.FirewallBackend == "nftables" {
		if err := nftables.Enable(); err != nil {
			return fmt.Errorf("firewall-backend is set to nftables: %v", err)
		}
		return nil
	}
	return nil
}
```

`nftables.Enable` checks that the kernel and the `nft` library work. If they do not, an Engine configured for nftables does not fall back to iptables: `selectFirewallBackend` returns an error and the daemon does not start.

### What happened to the iptables rules

```console runnable
$ sudo iptables -S; sudo iptables -t nat -S | grep -v DOCKER_; sudo iptables -t raw -S
-P INPUT ACCEPT
-P FORWARD ACCEPT
-P OUTPUT ACCEPT
-N DOCKER-USER
-A FORWARD -j DOCKER-USER
-A DOCKER-USER -p tcp -m conntrack ! --ctorigsrc 172.19.0.4 --ctorigdstport 8080 -j DROP
-P PREROUTING ACCEPT
-P INPUT ACCEPT
-P OUTPUT ACCEPT
-P POSTROUTING ACCEPT
-P PREROUTING ACCEPT
-P OUTPUT ACCEPT
```

(`grep -v DOCKER_` hides the outer Engine's DNS rules in node1's own namespace, read earlier.) Docker's chains are gone, from all three tables, except one: `DOCKER-USER` and the jump to it, with your rule still in it. The bridge driver picks its firewaller like this (from the source, `drivers/bridge/bridge_linux.go`):

```go
var newFirewaller = func(ctx context.Context, config firewaller.Config) (firewaller.Firewaller, error) {
	if nftables.Enabled() {
		fw, err := nftabler.NewNftabler(ctx, config)
		if err != nil {
			return nil, err
		}
		// Without seeing config (interface names, addresses, and so on), the iptabler's
		// cleaner can't clean up network or port-specific rules that may have been added
		// to iptables built-in chains. So, if cleanup is needed, give the cleaner to
		// the nftabler. Then, it'll use it to delete old rules as networks are restored.
		fw.SetFirewallCleaner(iptabler.NewCleaner(ctx, config))
		return fw, nil
	}

	// The nftabler can clean all of its rules in one go. So, even if there's cleanup
	// to do, there's no need to pass a cleaner to the iptabler.
	nftabler.Cleanup(ctx, config)
	return iptabler.NewIptabler(ctx, config)
}
```

With nftables enabled, the iptables **cleaner** deletes Docker's old iptables rules as networks are restored. With iptables, `nftabler.Cleanup` deletes the nftables tables instead. Neither touches `DOCKER-USER`, which is created and kept by different code, and that code does nothing at all under nftables (from the source, `libnetwork/firewall_linux.go`):

```go
// Sets up the DOCKER-USER chain for each iptables version (IPv4, IPv6) that's
// enabled in the controller's configuration.
func (c *Controller) setupUserChains() {
	// There's no equivalent to DOCKER-USER in the nftables implementation.
	if nftables.Enabled() {
		return
	}

```

"There's no equivalent to DOCKER-USER in the nftables implementation." Docker no longer creates the chain, and no longer moves the jump to the top of `FORWARD`; but nothing deletes them either.

### Tables

`nft list tables` lists every table in the namespace, with its family (`ip` for IPv4, `ip6` for IPv6, `inet` for both):

```console runnable
$ sudo nft list tables
table ip nat
table ip filter
table ip6 nat
table ip6 filter
table ip raw
table ip6 raw
table ip docker-bridges
table ip6 docker-bridges
```

Six of them are not Docker's. The `iptables` on node1 is the nf_tables variant (its error message earlier said `iptables v1.8.13 (nf_tables)`): it stores the rules you write with `iptables` and `ip6tables` as nftables tables named `filter`, `nat` and `raw`. That is why `DOCKER-USER` still runs: it is an ordinary nftables chain to the kernel. Docker's own are the last two, `ip docker-bridges` and `ip6 docker-bridges` (from the docs: "For bridge networks, Docker creates two tables").

Two warnings from the docs before reading them: "Do not modify Docker's tables directly as the modifications are likely to be lost, Docker expects to have full ownership of its tables", and "the tables and their rules are likely to change between Docker Engine releases" (from the docs). The moby repository describes the rules for each network and container configuration in `integration/network/bridge/nftablesdoc/index.md`. The daemon options `iptables` and `ip6tables` still turn rule creation off: "These options apply to both iptables and nftables" (from the docs).

### Reading docker-bridges

The same two containers as at the start of the lesson, web publishing 8080 on the default bridge and app on `appnet`, and the whole IPv4 table:

```console runnable
$ docker run -d --name web -p 8080:80 nginx:alpine >/dev/null; docker network create appnet >/dev/null; docker run -d --name app --network appnet alpine sleep 600 >/dev/null; sleep 1; sudo nft list table ip docker-bridges
table ip docker-bridges {
	map filter-forward-in-jumps {
		type ifname : verdict
		elements = { "docker0" : jump filter-forward-in__docker0,
			     "br-64b9c09de63c" : jump filter-forward-in__br-64b9c09de63c }
	}

	map filter-forward-out-jumps {
		type ifname : verdict
		elements = { "docker0" : jump filter-forward-out__docker0,
			     "br-64b9c09de63c" : jump filter-forward-out__br-64b9c09de63c }
	}

	map nat-postrouting-in-jumps {
		type ifname : verdict
		elements = { "docker0" : jump nat-postrouting-in__docker0,
			     "br-64b9c09de63c" : jump nat-postrouting-in__br-64b9c09de63c }
	}

	map nat-postrouting-out-jumps {
		type ifname : verdict
		elements = { "docker0" : jump nat-postrouting-out__docker0,
			     "br-64b9c09de63c" : jump nat-postrouting-out__br-64b9c09de63c }
	}

	chain filter-FORWARD {
		type filter hook forward priority filter; policy accept;
		oifname vmap @filter-forward-in-jumps
		iifname vmap @filter-forward-out-jumps
	}

	chain nat-OUTPUT {
		type nat hook output priority dstnat; policy accept;
		ip daddr != 127.0.0.0/8 fib daddr type local counter packets 0 bytes 0 jump nat-prerouting-and-output
	}

	chain nat-POSTROUTING {
		type nat hook postrouting priority srcnat; policy accept;
		iifname vmap @nat-postrouting-out-jumps
		oifname vmap @nat-postrouting-in-jumps
	}

	chain nat-PREROUTING {
		type nat hook prerouting priority dstnat; policy accept;
		fib daddr type local counter packets 0 bytes 0 jump nat-prerouting-and-output
	}

	chain nat-prerouting-and-output {
		iifname != "docker0" tcp dport 8080 counter packets 0 bytes 0 dnat to 172.17.0.2:80 comment "DNAT"
	}

	chain raw-PREROUTING {
		type filter hook prerouting priority raw; policy accept;
		ip daddr 172.17.0.2 iifname != "docker0" counter packets 0 bytes 0 drop comment "DROP DIRECT ACCESS"
		ip daddr 172.18.0.2 iifname != "br-64b9c09de63c" counter packets 0 bytes 0 drop comment "DROP DIRECT ACCESS"
	}

	chain filter-forward-in__docker0 {
		ct state established,related counter packets 0 bytes 0 accept
		iifname "docker0" counter packets 0 bytes 0 accept comment "ICC"
		ip daddr 172.17.0.2 tcp dport 80 counter packets 0 bytes 0 accept
		counter packets 0 bytes 0 drop comment "UNPUBLISHED PORT DROP"
	}

	chain filter-forward-out__docker0 {
		ct state established,related counter packets 0 bytes 0 accept
		counter packets 0 bytes 0 accept comment "OUTGOING"
	}

	chain nat-postrouting-in__docker0 {
	}

	chain nat-postrouting-out__docker0 {
		oifname != "docker0" ip saddr 172.17.0.0/16 counter packets 0 bytes 0 masquerade comment "MASQUERADE"
	}

	chain filter-forward-in__br-64b9c09de63c {
		ct state established,related counter packets 0 bytes 0 accept
		iifname "br-64b9c09de63c" counter packets 0 bytes 0 accept comment "ICC"
		counter packets 0 bytes 0 drop comment "UNPUBLISHED PORT DROP"
	}

	chain filter-forward-out__br-64b9c09de63c {
		ct state established,related counter packets 0 bytes 0 accept
		counter packets 0 bytes 0 accept comment "OUTGOING"
	}

	chain nat-postrouting-in__br-64b9c09de63c {
	}

	chain nat-postrouting-out__br-64b9c09de63c {
		oifname != "br-64b9c09de63c" ip saddr 172.18.0.0/16 counter packets 0 bytes 0 masquerade comment "MASQUERADE"
	}
}
```

The table, chain by chain, with what each replaces from iptables:

| Chain or map | What it does | iptables equivalent |
|---|---|---|
| `map filter-forward-in-jumps` | `ifname : verdict`: interface name to a jump. One element per bridge | the `-o docker0` rules in `DOCKER-CT` and `DOCKER-BRIDGE` |
| `map filter-forward-out-jumps` | the same for packets leaving a bridge | the `-i docker0` rules |
| `chain filter-FORWARD` | Base chain: `type filter hook forward priority filter` (priority 0), policy `accept`. Two rules: a packet whose output interface (`oifname`) is in the map jumps to that bridge's `in` chain; one whose input interface is in the other map jumps to its `out` chain | `FORWARD` → `DOCKER-FORWARD` |
| `chain nat-PREROUTING` | Base chain at `dstnat` (-100). `fib daddr type local`: the destination is one of the host's own addresses (a routing lookup, like iptables' `addrtype --dst-type LOCAL`); then jump to the shared NAT chain | `PREROUTING -j DOCKER` in `nat` |
| `chain nat-OUTPUT` | The same for packets the host sends itself, except to `127.0.0.0/8`: the loopback is left to docker-proxy while the userland proxy is on | `OUTPUT ! -d 127.0.0.0/8 ... -j DOCKER` |
| `chain nat-prerouting-and-output` | The DNAT rule: not from `docker0`, TCP to 8080, rewrite to `172.17.0.2:80`. `comment "DNAT"` is a label Docker attaches | the `DNAT` in `nat DOCKER` |
| `chain nat-POSTROUTING` | Base chain at `srcnat` (100), jumping per bridge through two more maps | `POSTROUTING` |
| `chain nat-postrouting-out__docker0` | Masquerade packets from `172.17.0.0/16` leaving through any other interface (`snat to` a fixed address instead, comment `SNAT`, when the network sets `com.docker.network.host_ipv4`) | `-s 172.17.0.0/16 ! -o docker0 -j MASQUERADE` |
| `chain nat-postrouting-in__docker0` | Empty. With the userland proxy off, Docker puts `fib saddr type local ... masquerade comment "MASQUERADE FROM HOST"` here: packets the host itself sends into the bridge get the bridge's address as their source | the hairpin `MASQUERADE` |
| `chain raw-PREROUTING` | Base chain at `raw` (-300): one `DROP DIRECT ACCESS` rule per container | the `raw` table's `PREROUTING` drops |
| `chain filter-forward-in__docker0` | Into `docker0`: established connections accepted; from `docker0` itself accepted (`ICC`, inter-container communication); TCP to `172.17.0.2:80` accepted (the published port); everything else dropped (`UNPUBLISHED PORT DROP`) | `DOCKER-CT`, then `DOCKER` |
| `chain filter-forward-out__docker0` | Out of `docker0`: established, then everything (`OUTGOING`) | `-i docker0 -j ACCEPT` |
| `...__br-64b9c09de63c` | The same four chains for `appnet`, with no port rule | |

The source says why the maps exist: "packets that aren't related to docker don't need to traverse any per-network filter forward rules" (from the source, `nftabler/nftabler.go`):

```go
	// Set up the filter forward chain.
	//
	// This base chain only contains two rules that use verdict maps:
	// - if a packet is entering a bridge network, jump to that network's filter-forward ingress chain.
	// - if a packet is leaving a bridge network, jump to that network's filter-forward egress chain.
	//
	// So, packets that aren't related to docker don't need to traverse any per-network filter forward
	// rules - and packets that are entering or leaving docker networks only need to traverse rules
	// related to those networks.
	tm.Create(nftables.BaseChain{
		Name:      forwardChain,
		ChainType: nftables.BaseChainTypeFilter,
		Hook:      nftables.BaseChainHookForward,
		Priority:  nftables.BaseChainPriorityFilter,
	})
	// Instantiate the verdict maps and add the jumps.
	tm.Create(nftables.Map{
		Name:        filtFwdInVMap,
		ElementType: nftables.Ifname.VMap(),
	})
	tm.Create(nftables.Rule{
		Chain: forwardChain,
		Group: initialRuleGroup,
		Rule:  []string{"oifname vmap @", filtFwdInVMap},
	})

	tm.Create(nftables.Map{
		Name:        filtFwdOutVMap,
		ElementType: nftables.Ifname.VMap(),
	})
	tm.Create(nftables.Rule{
		Chain: forwardChain,
		Group: initialRuleGroup,
		Rule:  []string{"iifname vmap @", filtFwdOutVMap},
	})
```

and writes each bridge's rules in `configure` (from the source, `nftabler/network.go`):

```go
	// Conntrack

	tm.Create(nftables.Rule{
		Chain: chainFilterFwdIn(n.config.IfName),
		Group: initialRuleGroup,
		Rule:  []string{"ct state established,related counter accept"},
	})
	tm.Create(nftables.Rule{
		Chain: chainFilterFwdOut(n.config.IfName),
		Group: initialRuleGroup,
		Rule:  []string{"ct state established,related counter accept"},
	})

	iccVerdict := "accept"
	if !n.config.ICC {
		iccVerdict = "drop"
	}

	if n.config.Internal {
		// Drop anything that's not from this network.
		tm.Create(nftables.Rule{
			Chain: fwdInChain,
			Group: initialRuleGroup,
			Rule:  []string{`iifname != `, n.config.IfName, `counter drop comment "INTERNAL NETWORK INGRESS"`},
		})
		tm.Create(nftables.Rule{
			Chain: fwdOutChain,
			Group: initialRuleGroup,
			Rule:  []string{`oifname != `, n.config.IfName, `counter drop comment "INTERNAL NETWORK EGRESS"`},
		})

		// Accept or drop Inter-Container Communication.
		tm.Create(nftables.Rule{
			Chain: fwdInChain,
			Group: fwdInICCRuleGroup,
			Rule:  []string{"counter", iccVerdict, "comment ICC"},
		})
	} else {
		// AcceptFwMark
		if n.config.AcceptFwMark != "" {
			fwm, err := nftFwMark(n.config.AcceptFwMark)
			if err != nil {
				return nil, fmt.Errorf("adding fwmark %q for %q: %w", n.config.AcceptFwMark, n.config.IfName, err)
			}
			tm.Create(nftables.Rule{
				Chain: fwdInChain,
				Group: fwdInAcceptFwMarkRuleGroup,
				Rule:  []string{`meta mark `, fwm, ` counter accept comment "ALLOW FW MARK"`},
			})
		}

		// Inter-Container Communication
		tm.Create(nftables.Rule{
			Chain: fwdInChain,
			Group: fwdInICCRuleGroup,
			Rule:  []string{"iifname ==", n.config.IfName, "counter", iccVerdict, "comment ICC"},
		})

		// Outgoing traffic
		tm.Create(nftables.Rule{
			Chain: fwdOutChain,
			Group: initialRuleGroup,
			Rule:  []string{"counter accept comment OUTGOING"},
		})

		// Incoming traffic
		if conf.Unprotected {
			tm.Create(nftables.Rule{
				Chain: fwdInChain,
				Group: fwdInFinalRuleGroup,
				Rule:  []string{`counter accept comment "UNPROTECTED"`},
			})
		} else {
			tm.Create(nftables.Rule{
				Chain: fwdInChain,
				Group: fwdInFinalRuleGroup,
				Rule:  []string{`counter drop comment "UNPUBLISHED PORT DROP"`},
			})
		}
```

```command
id: nft-list-docker
question: "Show Docker's IPv4 nftables table, with every chain, map and rule in it."
accept:
  - nft list table ip docker-bridges
pattern: '^nft (-[ans]+ )?list table (ip )?docker-bridges$'
placeholder: nft list …
```

An `--internal` network gets `INTERNAL NETWORK INGRESS` and `INTERNAL NETWORK EGRESS` drops instead of the published-port rules, in its own two chains: the work `DOCKER-INTERNAL` does with iptables. The `ip6` table has the same base chains, with empty maps because no network has IPv6:

```console runnable
$ sudo nft list table ip6 docker-bridges | head -20
table ip6 docker-bridges {
	map filter-forward-in-jumps {
		type ifname : verdict
	}

	map filter-forward-out-jumps {
		type ifname : verdict
	}

	map nat-postrouting-in-jumps {
		type ifname : verdict
	}

	map nat-postrouting-out-jumps {
		type ifname : verdict
	}

	chain filter-FORWARD {
		type filter hook forward priority filter; policy accept;
		oifname vmap @filter-forward-in-jumps
```

"For bridge and other network types, nftables rules for DNS are also created in the container's network namespace" (from the docs). In app, on `appnet`, they are in a table of their own, and the container's iptables `nat` table is empty:

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' app); sudo nsenter -t $pid -n nft list ruleset; sudo nsenter -t $pid -n iptables -t nat -S
table ip docker-dns {
	chain dns-dnat {
		type nat hook output priority dstnat; policy accept;
		ip daddr 127.0.0.11 udp dport 53 counter packets 0 bytes 0 dnat to 127.0.0.11:36938
		ip daddr 127.0.0.11 tcp dport 53 counter packets 0 bytes 0 dnat to 127.0.0.11:42321
	}

	chain dns-snat {
		type nat hook postrouting priority srcnat; policy accept;
		ip saddr 127.0.0.11 udp sport 36938 counter packets 0 bytes 0 snat to :53
		ip saddr 127.0.0.11 tcp sport 42321 counter packets 0 bytes 0 snat to :53
	}
}
-P PREROUTING ACCEPT
-P INPUT ACCEPT
-P OUTPUT ACCEPT
-P POSTROUTING ACCEPT
```

`dns-dnat` sends queries for `127.0.0.11:53` to the ports the embedded DNS server really listens on (36938 for UDP, 42321 for TCP, chosen at random), and `dns-snat` puts 53 back as the answers' source port: the same pair of rules as `DOCKER_OUTPUT` and `DOCKER_POSTROUTING` under iptables (see *Rules inside containers*).

```diagram nft-forward-hook
With nftables, every base chain on a hook runs in priority order. A drop anywhere is final; an accept only ends the chain it is in.
```

### DOCKER-USER after the switch

The rule left in `DOCKER-USER` drops port 8080 for everyone but node2. web is running again, so test it:

```console runnable
$ sudo ip netns exec outside curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 192.168.77.1:8080; ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 node1:8080"; sudo iptables -L DOCKER-USER -v -n
000
200
Chain DOCKER-USER (1 references)
 pkts bytes target     prot opt in     out     source               destination
    3   180 DROP       tcp  --  *      *       0.0.0.0/0            0.0.0.0/0            ! ctorigsrc 172.19.0.4 ctorigdstport 8080
```

outside is dropped, node2 is not, and the counter moved. The kernel still runs the iptables `FORWARD` chain (it is the `ip filter` table in the list above), and the chain still jumps to `DOCKER-USER`. The docs: "rules created in `DOCKER-USER` will continue to run until the jump is removed or the host is rebooted", and "When starting with nftables, the daemon will not add the jump. So, unless there is an existing jump, rules in `DOCKER-USER` will be ignored" (from the docs). Drop rules like this one keep working while the jump is there; `ACCEPT` rules meant to override Docker's drops do not (see *Overriding Docker's drop with a mark*). Move them to nftables (next section), then remove the jump and the chain:

```console runnable
$ sudo iptables -F DOCKER-USER; sudo iptables -D FORWARD -j DOCKER-USER; sudo iptables -X DOCKER-USER; sudo iptables -S; sudo ip netns exec outside curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 192.168.77.1:8080
-P INPUT ACCEPT
-P FORWARD ACCEPT
-P OUTPUT ACCEPT
200
```

`-F` empties the chain, `-D FORWARD -j DOCKER-USER` deletes the jump, `-X` deletes the now-empty chain, and outside gets `200` again: nothing else filters port 8080.

## Your own table instead of DOCKER-USER

The docs' advice for nftables: "rules can be added in separate tables, with base chains that have the same types and hook points as Docker's base chains", and "If your rules need to run before Docker's rules, give the base chains a lower `priority` number than Docker's chain" (from the docs). Docker's `filter-FORWARD` is at priority `filter`, which is 0, so `filter - 1` runs first:

```console runnable
$ sudo nft add table ip lab; sudo nft add chain ip lab forward '{ type filter hook forward priority filter - 1; policy accept; }'; sudo nft add rule ip lab forward ct original ip saddr != 172.19.0.4 ct original proto-dst 8080 counter drop
```

Three commands and no output: a table `lab` in the `ip` family, a base chain `forward` on the forward hook at priority `filter - 1` with policy `accept` (a packet that no rule drops goes on), and one rule. `ct original ip saddr` and `ct original proto-dst` are the nftables forms of `--ctorigsrc` and `--ctorigdstport`: the original direction's source address and destination port. `nft` accepted `proto-dst` without a protocol; a stricter version names TCP first with `meta l4proto tcp`:

```console runnable
$ sudo nft add rule ip lab forward meta l4proto tcp ct original ip saddr != 172.19.0.4 ct original proto-dst 8080 counter drop; sudo nft list table ip lab
table ip lab {
	chain forward {
		type filter hook forward priority filter - 1; policy accept;
		ct original ip saddr != 172.19.0.4 ct original proto-dst 8080 counter packets 0 bytes 0 drop
		meta l4proto tcp ct original ip saddr != 172.19.0.4 ct original proto-dst 8080 counter packets 0 bytes 0 drop
	}
}
```

Both rules are now in the chain. Test it:

```console runnable
$ sudo ip netns exec outside curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 192.168.77.1:8080; ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 node1:8080"; docker exec app wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/ && echo reached; sudo nft list chain ip lab forward
000
200
reached
table ip lab {
	chain forward {
		type filter hook forward priority filter - 1; policy accept;
		ct original ip saddr != 172.19.0.4 ct original proto-dst 8080 counter packets 3 bytes 180 drop
		meta l4proto tcp ct original ip saddr != 172.19.0.4 ct original proto-dst 8080 counter packets 0 bytes 0 drop
	}
}
```

outside is dropped, node2 gets through, app still reaches the mirror. The first rule counted the 3 packets and the second counted none: in a chain, the first rule that gives a verdict ends the chain, and a `drop` is a verdict.

### The docs' example, and the replies it drops

The docs' nftables example drops everything on the external interface that does not come from one address: `iifname "ext_if" ip saddr != 192.0.2.2 counter drop` (from the docs). With `eth0` and node2:

```console runnable
$ sudo nft delete table ip lab; sudo nft add table ip my-table; sudo nft add chain ip my-table my-filter-forward '{ type filter hook forward priority filter; policy accept; }'; sudo nft add rule ip my-table my-filter-forward iifname eth0 ip saddr != 172.19.0.4 counter drop; ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 node1:8080"; sudo ip netns exec outside curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 192.168.77.1:8080; docker exec app wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/; echo exit $?
200
200
wget: download timed out
exit 1
```

The same result as its iptables twin earlier: node2 passes, outside passes (it is not on `eth0`), and app's request to the mirror times out, because the mirror's answer comes in on `eth0` from an address that is not node2's. Unlike the iptables page, the nftables page does not add the rule that fixes it. It is one line, inserted at the top:

```console runnable
$ sudo nft insert rule ip my-table my-filter-forward ct state established,related accept; docker exec app wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/ && echo reached; sudo nft list table ip my-table
reached
table ip my-table {
	chain my-filter-forward {
		type filter hook forward priority filter; policy accept;
		ct state established,related accept
		iifname "eth0" ip saddr != 172.19.0.4 counter packets 4 bytes 240 drop
	}
}
```

`nft insert` puts a rule first, `nft add` last. The drop's counter shows what the timeout was: 4 packets of 60 bytes, the mirror's TCP answers (SYN-ACK) to app's first request, sent again and again until wget gave up. Here an `accept` is harmless: Docker's chains accept established connections anyway. The example also uses `priority filter`, the same as Docker's chain. For a chain that only drops, the order does not matter: a `drop` is final whichever chain runs first.

The docs give two variations (not run here): `ip saddr != 192.0.2.0/24` accepts a whole subnet instead of one address, and `iifname "ext_if" oifname "br-*" ip saddr != 192.0.2.0/24 counter drop` limits the drop to packets going into user-defined networks, whose bridges are named `br-` and an ID, so other forwarding on the host is left alone. `br-*` does not match `docker0`, the default bridge.

### The iptables FORWARD policy still applies

"An iptables chain with `FORWARD` policy `DROP` will drop packets that have been accepted by Docker's nftables rules, because the packet will be processed by the iptables chains as well as Docker's nftables chains" (from the docs):

```console runnable
$ sudo nft delete table ip my-table; sudo iptables -P FORWARD DROP; ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 node1:8080"; sudo iptables -L FORWARD -v -n | head -1; sudo iptables -P FORWARD ACCEPT; ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 node1:8080"
000
Chain FORWARD (policy DROP 4 packets, 240 bytes)
200
```

With the iptables policy at `DROP`, node2 gets `000` and the policy counter shows the 4 packets it dropped; back at `ACCEPT`, `200`. A host that ran Docker with iptables before may have that `DROP` policy left over (see *The policy outlives the reason for it*); the docs: "if you stop Docker to migrate to nftables, it may have set a `DROP` that you need to remove. It will be removed anyway on reboot" (from the docs). Check both families with `iptables -L FORWARD` and `ip6tables -L FORWARD`, and set `ACCEPT` with `-P FORWARD ACCEPT`. If you keep a `DROP` policy on purpose, the docs say to "add explicit `ACCEPT` rules for Docker related traffic" to the iptables `FORWARD` chain (from the docs).

## Overriding Docker's drop with a mark

With iptables, an `ACCEPT` in `DOCKER-USER` let outside reach an unpublished port on a network that trusts `out0`. Try the same with nftables. Swarm is out, as the docs said:

```console runnable
$ cat /etc/docker/daemon.json; docker info -f '{{.FirewallBackend.Driver}}'
{
  "hosts": [
    "unix:///var/run/docker.sock"
  ],
  "registry-mirrors": [
    "http://mirror:5000"
  ],
  "firewall-backend": "nftables"
}
nftables
$ docker swarm init --advertise-addr 172.19.0.3; echo exit $?
Error response from daemon: --firewall-backend=nftables is incompatible with swarm mode
exit 1
```

Now the network that trusts `out0` (`metrics`), and a second one that does not (`plain`), each with an nginx container:

```console runnable
$ docker network create --subnet 10.62.0.0/24 -o com.docker.network.bridge.trusted_host_interfaces=out0 metrics >/dev/null; docker network create --subnet 10.63.0.0/24 plain >/dev/null; docker run -d --name app --network metrics nginx:alpine >/dev/null; docker run -d --name app2 --network plain nginx:alpine >/dev/null; sleep 1; sudo ip netns exec outside curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 10.62.0.2:80; sudo nft list chain ip docker-bridges raw-PREROUTING
000
table ip docker-bridges {
	chain raw-PREROUTING {
		type filter hook prerouting priority raw; policy accept;
		ip daddr 10.62.0.2 iifname != { "out0", "br-82369162bff2" } counter packets 0 bytes 0 drop comment "DROP DIRECT ACCESS"
		ip daddr 10.63.0.2 iifname != "br-c49bc2df4371" counter packets 0 bytes 0 drop comment "DROP DIRECT ACCESS"
	}
}
```

outside gets `000`. `raw-PREROUTING` shows the trusted interface differently from iptables: one rule, with a set of the two interfaces that may send to `10.62.0.2`, `out0` and the network's own bridge. The `plain` container's rule names only its bridge. Accept the traffic in a table of your own, at `filter - 1`, before Docker:

```console runnable
$ sudo nft add table ip lab; sudo nft add chain ip lab forward '{ type filter hook forward priority filter - 1; policy accept; }'; sudo nft add rule ip lab forward iifname out0 ip daddr 10.62.0.2 tcp dport 80 counter accept; sudo ip netns exec outside curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 10.62.0.2:80; sudo nft list chain ip lab forward; br=br-$(docker network inspect -f '{{printf "%.12s" .Id}}' metrics); sudo nft list chain ip docker-bridges filter-forward-in__$br
000
table ip lab {
	chain forward {
		type filter hook forward priority filter - 1; policy accept;
		iifname "out0" ip daddr 10.62.0.2 tcp dport 80 counter packets 3 bytes 180 accept
	}
}
table ip docker-bridges {
	chain filter-forward-in__br-82369162bff2 {
		ct state established,related counter packets 0 bytes 0 accept
		iifname "br-82369162bff2" counter packets 0 bytes 0 accept comment "ICC"
		counter packets 6 bytes 360 drop comment "UNPUBLISHED PORT DROP"
	}
}
```

Still `000`. Your `accept` counted 3 packets, and then Docker's `UNPUBLISHED PORT DROP` counted 6: the 3 from before and the same 3 again. The docs explain: "In nftables, an "accept" rule is not final. It terminates processing for its base chain, but the accepted packet will still be processed by other base chains, which may drop it" (from the docs).

"To override Docker's `drop` rule, you must use a firewall mark" (from the docs). A firewall mark is a number the kernel attaches to a packet while it is on the host; any rule can set it and any later rule can read it. Tell the Engine which mark to accept with `bridge-accept-fwmark`, and restart:

```console runnable
$ jq '. + {"bridge-accept-fwmark": "1"}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json; sudo sandbox-dockerd restart; docker start app app2 >/dev/null; br=br-$(docker network inspect -f '{{printf "%.12s" .Id}}' metrics); sudo nft list chain ip docker-bridges filter-forward-in__$br
table ip docker-bridges {
	chain filter-forward-in__br-82369162bff2 {
		ct state established,related counter packets 0 bytes 0 accept
		meta mark 0x00000001 counter packets 0 bytes 0 accept comment "ALLOW FW MARK"
		iifname "br-82369162bff2" counter packets 0 bytes 0 accept comment "ICC"
		counter packets 0 bytes 0 drop comment "UNPUBLISHED PORT DROP"
	}
}
```

`docker start` brings the two containers back: they have no restart policy, so the Engine's restart left them stopped. Docker wrote its table again at the restart, so the counters are back to 0, and each bridge's `in` chain now has a new second rule: `meta mark 0x00000001 ... accept comment "ALLOW FW MARK"`, before the `UNPUBLISHED PORT DROP`. Instead of accepting in your table, set the mark:

```console runnable
$ sudo nft flush chain ip lab forward; sudo nft add rule ip lab forward iifname out0 tcp dport 80 counter meta mark set 1; sleep 1; sudo ip netns exec outside curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 10.62.0.2:80; sudo ip netns exec outside curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 10.63.0.2:80; sudo nft list chain ip lab forward
200
000
table ip lab {
	chain forward {
		type filter hook forward priority filter - 1; policy accept;
		iifname "out0" tcp dport 80 counter packets 7 bytes 445 meta mark set 0x00000001
	}
}
```

`meta mark set 1` sets the mark and gives no verdict, so the packet goes on to Docker's chain, which now accepts it: `200`. `nft flush chain` emptied the chain first, removing the `accept` rule. The new rule names no address, so it would mark port 80 traffic to both containers, yet `plain`'s answered `000`; and its 7 packets are all from the one connection to metrics (the handshake, the request, the acknowledgements and the close). None of the packets to `plain` reached it:

```console runnable
$ sudo nft list chain ip docker-bridges raw-PREROUTING
table ip docker-bridges {
	chain raw-PREROUTING {
		type filter hook prerouting priority raw; policy accept;
		ip daddr 10.62.0.2 iifname != { "out0", "br-82369162bff2" } counter packets 0 bytes 0 drop comment "DROP DIRECT ACCESS"
		ip daddr 10.63.0.2 iifname != "br-c49bc2df4371" counter packets 3 bytes 180 drop comment "DROP DIRECT ACCESS"
	}
}
```

The `plain` container's `DROP DIRECT ACCESS` counted 3 packets: the client's first packet (SYN) and two retries, dropped at the prerouting hook, before the forward hook where the mark is set. The docs warn of exactly this: because `raw-PREROUTING` "runs at the `prerouting` hook, before Docker's `filter-FORWARD` rules, a firewall mark added with `--bridge-accept-fwmark` has no effect on it" (from the docs). A mark opens what the `filter` chains close; only the network's options (trusted interfaces, gateway modes) or `allow-direct-routing` open what `raw` closes. The docs also say the mark "must be added before Docker's rules run. So if the mark is added in a chain with type `filter` and hook `forward`, it must have priority `filter - 1` or lower" (from the docs): with an equal priority, Docker's chain might run first.

The rule Docker writes (from the source, `nftabler/network.go`):

```go
		// AcceptFwMark
		if n.config.AcceptFwMark != "" {
			fwm, err := nftFwMark(n.config.AcceptFwMark)
			if err != nil {
				return nil, fmt.Errorf("adding fwmark %q for %q: %w", n.config.AcceptFwMark, n.config.IfName, err)
			}
			tm.Create(nftables.Rule{
				Chain: fwdInChain,
				Group: fwdInAcceptFwMarkRuleGroup,
				Rule:  []string{`meta mark `, fwm, ` counter accept comment "ALLOW FW MARK"`},
			})
		}
```

and how it reads the value (from the source, the same file):

```go
// nftFwMark takes a string representing a firewall mark with an optional
// "/mask", parses the mark and mask, and returns an nftables expression
// representing the same mask/mark. Numbers are converted to decimal, because
// strings.ParseUint accepts more integer formats than nft.
func nftFwMark(val string) (string, error) {
	markStr, maskStr, haveMask := strings.Cut(val, "/")
	mark, err := strconv.ParseUint(markStr, 0, 32)
	if err != nil {
		return "", fmt.Errorf("invalid firewall mark %q: %w", val, err)
	}
	if haveMask {
		mask, err := strconv.ParseUint(maskStr, 0, 32)
		if err != nil {
			return "", fmt.Errorf("invalid firewall mask %q: %w", val, err)
		}
		return fmt.Sprintf("and %d == %d", mask, mark), nil
	}
	return strconv.FormatUint(mark, 10), nil
}
```

`strconv.ParseUint(markStr, 0, 32)` accepts decimal, `0x` hexadecimal and other Go number forms, up to 32 bits. A value with a `/` is a mark and a mask: only the bits in the mask are compared. The docs' example, `0x1/0x3`:

```console runnable
$ jq '. + {"bridge-accept-fwmark": "0x1/0x3"}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json; sudo sandbox-dockerd restart; docker start app app2 >/dev/null; br=br-$(docker network inspect -f '{{printf "%.12s" .Id}}' metrics); sudo nft list chain ip docker-bridges filter-forward-in__$br | grep MARK
		meta mark & 0x00000003 == 0x00000001 counter packets 0 bytes 0 accept comment "ALLOW FW MARK"
```

`meta mark & 0x00000003 == 0x00000001`: of the two lowest bits, the first must be set and the second clear; other bits are ignored. That lets the mark share the packet with other software that uses the higher bits. A value that is not a number is refused when the configuration is read, before anything starts:

```console runnable
$ jq '. + {"bridge-accept-fwmark": "blue"}' /etc/docker/daemon.json > ~/bad.json; dockerd --validate --config-file /home/learner/bad.json; echo exit $?
unable to configure the Docker daemon with file /home/learner/bad.json: merged configuration validation from file and command line flags failed: invalid bridge-accept-fwmark: invalid firewall mark "blue": strconv.ParseUint: parsing "blue": invalid syntax
exit 1
```

The option is not only for nftables, though the docs only describe it there. With iptables, it becomes the first rule of `DOCKER-FORWARD`:

```console runnable
$ jq '. + {"bridge-accept-fwmark": "1"}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json; sudo sandbox-dockerd restart; sudo iptables -S DOCKER-FORWARD
-N DOCKER-FORWARD
-A DOCKER-FORWARD -m mark --mark 0x1 -j ACCEPT
-A DOCKER-FORWARD -j DOCKER-CT
-A DOCKER-FORWARD -j DOCKER-INTERNAL
-A DOCKER-FORWARD -j DOCKER-BRIDGE
-A DOCKER-FORWARD -i docker0 -j ACCEPT
```

(from the source, `iptabler/network.go`):

```go
func (n *network) setupNonInternalNetworkRules(ctx context.Context, ipVer iptables.IPVersion, config firewaller.NetworkConfigFam, enable bool) error {
	if n.config.AcceptFwMark != "" {
		fwm, err := iptablesFwMark(n.config.AcceptFwMark)
		if err != nil {
			return err
		}
		if err := programChainRule(iptables.Rule{IPVer: ipVer, Table: iptables.Filter, Chain: dockerForwardChain, Args: []string{
			"-m", "mark", "--mark", fwm, "-j", "ACCEPT",
		}}, "ALLOW FW MARK", enable); err != nil {
			return err
		}
	}
```

With iptables you rarely need it, since `ACCEPT` in `DOCKER-USER` is final. It is useful when the mark is set by other software anyway, or to write one policy that works with both backends.

```command
id: mark-rule
question: "The Engine runs with `bridge-accept-fwmark` set to `1`. Add a rule to the chain `forward` of your IPv4 table `lab` that sets mark 1 on TCP packets to port 80 that arrive on `out0`."
accept:
  - nft add rule ip lab forward iifname out0 tcp dport 80 meta mark set 1
  - nft add rule ip lab forward iifname out0 tcp dport 80 counter meta mark set 1
pattern: '^nft add rule (ip )?lab forward (iifname "?out0"? tcp dport 80|tcp dport 80 iifname "?out0"?) (counter )?(meta )?mark set (1|0x0*1)$'
placeholder: nft add rule …
```

```quiz
id: fwmark-raw
question: "With `bridge-accept-fwmark` set and your chain marking the packets, outside reaches port 80 of a container on a network that trusts `out0`, but not of a container on a network that does not. Why?"
options:
  - text: "Docker's raw-PREROUTING drop for that container runs at the prerouting hook, before the forward hook where the mark is set and checked"
    correct: true
  - text: "The mark is only accepted for published ports"
    why: "The container on the trusted network publishes nothing, and its traffic got through."
  - text: "Each network needs its own mark value"
    why: "One bridge-accept-fwmark value applies to every bridge network's chain."
  - text: "The second network's chain was created before the Engine restart"
    why: "Docker wrote its whole table again at the restart, with the mark rule for both bridges."
explain: "A drop in raw-PREROUTING is final and comes first. A mark opens what Docker's filter chains close; what raw closes needs the network's trusted interfaces, a gateway mode such as nat-unprotected or routed, or allow-direct-routing."
```

## nftables and IP forwarding

"With its nftables firewall backend enabled, Docker will not enable IP forwarding itself. It will report an error if forwarding is needed, but not already enabled" (from the docs). With forwarding off:

```console runnable
$ jq 'del(."bridge-accept-fwmark")' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json; sudo sysctl -w net.ipv4.ip_forward=0; sudo sandbox-dockerd restart; echo exit $?; grep -m1 'failed to start daemon' <(tail -n 60 /var/log/dockerd.log)
net.ipv4.ip_forward = 0
dockerd exited as it started, three times. See: sandbox-dockerd logs
exit 1
time="2026-09-30T23:54:39.233953589Z" level=info msg="Daemon shutdown complete" error="failed to start daemon: Error initializing network controller: error creating default \"bridge\" network: IPv4 forwarding is disabled: check your host's firewalling and set sysctl net.ipv4.ip_forward=1, or disable this check using daemon option --ip-forward=false"
```

The restart failed three times (the sandbox's supervisor gives up after three quick exits, like systemd's start limit), and the line the `grep` found in the daemon log, its last words before it exited, names the reason: `IPv4 forwarding is disabled: check your host's firewalling and set sysctl net.ipv4.ip_forward=1, or disable this check using daemon option --ip-forward=false`. The code path is the one read earlier: the nftables firewaller has no `FilterForwardDrop`, so the bridge driver calls the check instead (from the source, `drivers/bridge/setup_ip_forwarding.go`):

```go
func checkIPv4Forwarding() error {
	enabled, err := getKernelBoolParam(ipv4ForwardConf)
	if err != nil {
		return fmt.Errorf("checking IPv4 forwarding: %w", err)
	}
	if enabled {
		return nil
	}
	// It's the user's responsibility to enable forwarding and secure their host. Or,
	// start docker with --ip-forward=false to disable this check.
	return errors.New("IPv4 forwarding is disabled: check your host's firewalling and set sysctl net.ipv4.ip_forward=1, or disable this check using daemon option --ip-forward=false")
}
```

It fails while creating the default `bridge` network, which is why the Engine cannot start at all. `ip-forward: false` turns the check off:

```console runnable
$ jq '. + {"ip-forward": false}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json; sudo sandbox-dockerd restart; echo exit $?; sysctl net.ipv4.ip_forward; docker info 2>&1 | grep WARNING
exit 0
net.ipv4.ip_forward = 0
WARNING: IPv4 forwarding is disabled
```

The Engine starts, forwarding stays off, and `docker info` warns. With iptables, Docker turned forwarding on and set the `DROP` policy to go with it; with nftables it does neither, and the docs say why in a warning: "When enabling IP forwarding, make sure you have firewall rules to block unwanted forwarding between non-Docker interfaces" (from the docs). A VM with one interface has nothing to block, but "on a physical host with multiple network interfaces, forwarding between those interfaces should probably be blocked with nftables rules unless the host is acting as a router" (from the docs). The docs show a table for two interfaces, `eth0` and `eth1`; as `nft` commands:

```bash
nft add table inet no-ext-forwarding
nft add chain inet no-ext-forwarding no-ext-forwarding '{ type filter hook forward priority filter; policy accept; }'
nft add rule inet no-ext-forwarding no-ext-forwarding iifname eth0 oifname eth1 drop
nft add rule inet no-ext-forwarding no-ext-forwarding iifname eth1 oifname eth0 drop
```

The `inet` family covers IPv4 and IPv6 in one table. On a host running firewalld, "Docker's bridges are in a firewalld zone called `docker`, it creates a forwarding policy called `docker-forwarding` that accepts forwarding from `ANY` zone to the `docker` zone" (from the docs), and firewalld's own policies can block the rest.

The docs also warn of a trap when migrating: "If you stop Docker to migrate to nftables, Docker may have already enabled IP forwarding on your system. After a reboot, if no other service re-enables forwarding, Docker will fail to start" (from the docs). Set `net.ipv4.ip_forward=1` (and `net.ipv6.conf.all.forwarding=1`) in a file under `/etc/sysctl.d/`, such as the docs' example `/etc/sysctl.d/99-sysctl.conf`, before switching.

### Switching back

Turn forwarding on and restore the default `daemon.json`:

```console runnable
$ sudo sysctl -w net.ipv4.ip_forward=1; sudo sandbox-dockerd config-reset; docker info -f '{{.FirewallBackend.Driver}}'; sudo nft list tables; grep -E 'nftables IPv[46] rules' /var/log/dockerd.log | tail -n 2
net.ipv4.ip_forward = 1
iptables
table ip nat
table ip filter
table ip6 nat
table ip6 filter
table ip raw
table ip6 raw
table ip lab
time="2026-09-30T23:54:41.764519632Z" level=info msg="Deleted nftables IPv4 rules"
time="2026-09-30T23:54:41.798831632Z" level=info msg="Deleted nftables IPv6 rules"
```

The Engine is on iptables again, `docker-bridges` is gone from both families, and the daemon log has the two lines `nftabler.Cleanup` writes (from the source, `nftabler/cleaner.go`):

```go
func tryCleanup(ctx context.Context, family nftables.Family, label string) {
	err := nftables.RunCmd(ctx, fmt.Appendf(nil, "delete table %s %s", family, dockerTable))
	if err != nil {
		// May not exist ("Error: Could not process rule: No such file or directory")
		log.G(ctx).WithError(err).Info("Deleting nftables " + label + " rules")
		return
	}

	log.G(ctx).Info("Deleted nftables " + label + " rules")
}
```

`table ip lab`, your table, is still there: Docker deletes only its own. Delete it with `nft delete table ip lab` when you are done.

```quiz
id: nft-accept
question: "With the nftables backend, a chain of yours at `priority filter - 1` has `accept` for traffic to a container's unpublished port. The traffic is still dropped. What lets it through?"
options:
  - text: "Set a firewall mark in your chain and start the Engine with bridge-accept-fwmark set to that mark"
    correct: true
  - text: "Give your chain a lower priority, such as filter - 10"
    why: "It would still run before Docker's chain, and an accept still would not stop Docker's chain from running."
  - text: "Use priority filter + 1, so your accept comes last"
    why: "Docker's chain would drop the packet first, and a drop is final."
  - text: "Add the accept rule to the docker-bridges table"
    why: "Docker owns that table and rewrites it; the docs say not to modify it."
explain: "Every base chain on a hook runs. An accept only ends its own chain; a drop anywhere is final. Docker accepts packets carrying the mark you configured, so setting the mark before its chain runs is the way to override its drop."
```

```task
id: nft-filter
title: The same policy in nftables
goal: "Switch node1's Engine to the nftables firewall backend and run **web** (nginx:alpine) publishing port 8080 to port 80. In an nftables table named **lab**, drop requests to port 8080 from every machine except node2. The machine **outside** at `192.168.77.2` is wired to node1 again."
hints:
  - "`firewall-backend` in daemon.json, then `sudo sandbox-dockerd restart`. `/etc/docker` is root's: write the new file elsewhere and move it over with `sudo mv`: `jq ... /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json`."
  - "A chain with `type filter hook forward priority filter - 1` runs before Docker's."
  - "`ct original proto-dst 8080` matches the port the client asked for, and `ct original ip saddr` the client."
setup: |
  docker rm -f web >/dev/null 2>&1
  sudo iptables -F DOCKER-USER 2>/dev/null
  sudo nft delete table ip lab 2>/dev/null
  sudo iptables -P FORWARD ACCEPT
  sysctl -qw net.ipv4.ip_forward=1
  sudo sandbox-dockerd config-reset >/dev/null 2>&1
  sudo sandbox-dockerd start >/dev/null 2>&1
  ip netns delete outside 2>/dev/null
  sudo ip link delete out0 2>/dev/null
  sudo ip netns add outside
  sudo ip link add out0 type veth peer name out1
  sudo ip link set out1 netns outside
  sudo ip addr add 192.168.77.1/24 dev out0
  sudo ip link set out0 up
  ip -n outside addr add 192.168.77.2/24 dev out1
  ip -n outside link set out1 up
  ip -n outside route add default via 192.168.77.1
checks:
  - name: The Engine uses the nftables backend
    run: docker info -f '{{.FirewallBackend.Driver}}'
    expect: nftables
  - name: The table lab exists
    run: sudo nft list table ip lab >/dev/null && echo exists
    expect: exists
  - name: node2 reaches port 8080
    node: 2
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 node1:8080
    expect: "200"
    within: 10
  - name: outside is dropped
    run: sudo ip netns exec outside curl -s -o /dev/null -w '%{http_code}' --max-time 3 192.168.77.1:8080
    expect: "000"
solution: |
  jq '. + {"firewall-backend": "nftables"}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json
  sudo sandbox-dockerd restart
  docker run -d --name web -p 8080:80 nginx:alpine
  sudo nft add table ip lab
  sudo nft add chain ip lab forward '{ type filter hook forward priority filter - 1; policy accept; }'
  sudo nft add rule ip lab forward ct original ip saddr != $(getent hosts node2 | cut -d' ' -f1) ct original proto-dst 8080 drop
```

```task
id: fwmark-metrics
title: Open an unpublished port with a mark
goal: "node1 runs the nftables backend. The container **metrics** (nginx) is on the network **mon**, which trusts node1's interface `out0`, at `10.62.0.2`, and publishes nothing. Let the machine **outside** (`192.168.77.2`, on `out0`) reach port 80 of `10.62.0.2` directly, without publishing the port and without changing the network or its gateway mode. Keep the nftables backend."
hints:
  - "An `accept` in a table of your own is not enough: Docker's chain still runs and drops the packet."
  - "`bridge-accept-fwmark` in daemon.json makes Docker accept packets carrying a mark. The container restarts by itself after an Engine restart."
  - "Set the mark in a chain at `type filter hook forward priority filter - 1`: `meta mark set 1`."
setup: |
  docker rm -f metrics >/dev/null 2>&1
  docker network rm mon >/dev/null 2>&1
  sudo iptables -F DOCKER-USER 2>/dev/null
  sudo nft delete table ip lab 2>/dev/null
  ip netns delete outside 2>/dev/null
  sudo ip link delete out0 2>/dev/null
  sudo ip netns add outside
  sudo ip link add out0 type veth peer name out1
  sudo ip link set out1 netns outside
  sudo ip addr add 192.168.77.1/24 dev out0
  sudo ip link set out0 up
  ip -n outside addr add 192.168.77.2/24 dev out1
  ip -n outside link set out1 up
  ip -n outside route add default via 192.168.77.1
  sudo iptables -P FORWARD ACCEPT
  sysctl -qw net.ipv4.ip_forward=1
  sudo sandbox-dockerd config-reset >/dev/null 2>&1
  jq '. + {"firewall-backend": "nftables"}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json
  sudo sandbox-dockerd restart >/dev/null
  docker network create --subnet 10.62.0.0/24 -o com.docker.network.bridge.trusted_host_interfaces=out0 mon >/dev/null
  docker run -d --name metrics --restart unless-stopped --network mon --ip 10.62.0.2 nginx:alpine >/dev/null
checks:
  - name: The Engine uses the nftables backend
    run: docker info -f '{{.FirewallBackend.Driver}}'
    expect: nftables
  - name: metrics publishes no ports
    run: docker inspect -f '{{json .HostConfig.PortBindings}}' metrics
    expect: "{}"
  - name: mon is still in nat gateway mode
    run: docker network inspect -f '{{with index .Options "com.docker.network.bridge.gateway_mode_ipv4"}}{{.}}{{else}}nat{{end}}' mon
    expect: nat
  - name: outside reaches 10.62.0.2:80
    run: sudo ip netns exec outside curl -s -o /dev/null -w '%{http_code}' --max-time 3 10.62.0.2:80
    expect: "200"
    within: 20
solution: |
  jq '. + {"bridge-accept-fwmark": "1"}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json
  sudo sandbox-dockerd restart
  sudo nft add table ip lab
  sudo nft add chain ip lab forward '{ type filter hook forward priority filter - 1; policy accept; }'
  sudo nft add rule ip lab forward iifname out0 ip daddr 10.62.0.2 tcp dport 80 meta mark set 1
```

```mistakes Common mistakes
- **Rules in `INPUT`, or in ufw or firewalld's zones, for published ports.** Forwarded packets never reach `INPUT`. The docs: Docker's routing happens "before it reaches the `INPUT` and `OUTPUT` chains that ufw uses" (from the docs). Use `DOCKER-USER`, or a base chain of your own with nftables.
- **Rules appended to `FORWARD`.** Docker's chains accept the traffic first, and a rule inserted above them moves below them at the next `dockerd` start.
- **Matching `--dport 8080` or `-d <host address>` in `DOCKER-USER`.** DNAT has already rewritten both; match `--ctorigdstport` and `--ctorigdst`.
- **Matching the client with `-s`.** The container's replies have its own source address and are dropped with everyone else's; match `--ctorigsrc`.
- **A source allowlist with no port, or on the external interface with no `ESTABLISHED` accept above it.** It drops the replies to connections the containers open, so they lose the internet.
- **Expecting `DOCKER-USER` to connect two networks.** The `raw` table drops packets for a container that arrive from another bridge, before `DOCKER-USER` runs.
- **Writing rules for IPv4 only.** `ip6tables` has its own `DOCKER-USER`; IPv6 traffic skips rules written with `iptables`.
- **Forgetting the reverse direction when letting the host route.** With Docker's `DROP` policy, `-i a -o b -j ACCEPT` lets requests through and drops the replies.
- **Expecting Docker to undo its `DROP` policy.** It stays after Docker restarts or stops, until a reboot or `iptables -P FORWARD ACCEPT`.
- **Turning `iptables` off and expecting a clean slate.** Rules from the previous run stay and keep working, new networks get no masquerading, and every container port becomes reachable to machines that route to it.
- **Expecting an nftables `accept` to override Docker.** Every base chain on the hook runs; only a drop is final. Set a mark and use `bridge-accept-fwmark`.
- **Switching to nftables with forwarding turned on only by Docker.** After a reboot the setting is 0 again, and the Engine refuses to start.
- **Forgetting `DOCKER-USER` after a switch to nftables.** Its rules keep running from the iptables `FORWARD` chain until you remove the jump or reboot.
- **Rules that vanish at reboot.** `DOCKER-USER` survives `dockerd` restarts, not host reboots: save it with your distribution's firewall tooling, or keep nftables rules in `/etc/nftables.conf`.
```
