---
id: how-publishing-works
title: How publishing works
summary: "`-p 8080:80` is three things at once: a DNAT rule in the kernel for requests from other machines, a filter rule that lets them through, and a docker-proxy process for the node's own loopback and its containers. Follow six different clients to one published port and see which path each takes and which address the container logs; read connection tracking; see how Docker holds the port and picks one from a range; turn the proxy off and read the rules that replace it; change how outgoing traffic is masqueraded; and reach containers with no NAT at all through direct routing and the four gateway modes."
minutes: 45
objectives:
  - Read every rule a published port adds to the nat, filter and raw tables, and count the packets that pass them
  - Read a conntrack entry's two tuples and watch a connection's states with conntrack -E
  - Predict for six kinds of client whether DNAT or docker-proxy answers, and which address the container logs
  - Explain how Docker holds a host port, picks one from a range, and what its errors mean
  - Turn off the userland proxy and name each rule and kernel setting that takes its place
  - Control outgoing addresses with enable_ip_masquerade and host_ipv4, and default bind addresses with host_binding_ipv4
  - Reach containers directly with allow-direct-routing, trusted_host_interfaces and the nat-unprotected, routed and isolated gateway modes
sources:
  - title: Port publishing and mapping
    url: https://docs.docker.com/engine/network/port-publishing/
  - title: Packet filtering and firewalls
    url: https://docs.docker.com/engine/network/packet-filtering-firewalls/
  - title: Bridge network driver
    url: https://docs.docker.com/engine/network/drivers/bridge/
  - title: Docker with iptables
    url: https://docs.docker.com/engine/network/firewall-iptables/
resources:
  - title: "iptables-extensions(8): DNAT, SNAT, MASQUERADE and addrtype"
    url: https://man7.org/linux/man-pages/man8/iptables-extensions.8.html
    kind: reference
    note: "What each target and match in Docker's rules does."
  - title: "conntrack(8)"
    url: https://manpages.debian.org/stable/conntrack/conntrack.8.en.html
    kind: reference
    note: "Listing, watching and deleting entries in the connection tracking table, with every filter option."
  - title: "conntrack-tools user manual"
    url: https://conntrack-tools.netfilter.org/manual.html
    kind: reference
    note: "How the table works and how to read an entry."
  - title: "Netfilter (Wikipedia)"
    url: https://en.wikipedia.org/wiki/Netfilter
    kind: article
    note: "Where the raw, nat and filter tables sit in a packet's path, with the packet flow diagram."
  - title: "moby: libnetwork's iptables firewaller"
    url: https://github.com/moby/moby/tree/master/daemon/libnetwork/drivers/bridge/internal/iptabler
    kind: reference
    note: "The Go code that writes every rule this lesson reads: port.go, network.go and endpoint.go."
---

This lesson runs everything on node1 and uses node2 as "another machine on the LAN". node1 is `172.19.0.3` and node2 is `172.19.0.4`. Several steps change node1's `daemon.json` and restart its Engine, and every one of them ends with `sudo sandbox-dockerd config-reset`, which puts the original file back. The Engine's configuration and the node's firewall are root's, so those commands run with `sudo`, which the learner's account may use without a password.

## One published port

Publish nginx's port 80 on port 8080 of node1:

```console runnable
$ docker run -d --name web -p 8080:80 nginx:alpine
5d1a2fc37659284f4ebef0c2b85c9ab05ea1bd0c0137ec358e07d29867ca5327
```

The long line is the new container's ID. `docker port` lists what was published:

```console runnable
$ docker port web
80/tcp -> 0.0.0.0:8080
80/tcp -> [::]:8080
```

Two lines for one `-p`. `-p 8080:80` names no host address, so Docker published the port on every IPv4 address (`0.0.0.0`) and on every IPv6 address (`[::]`) of node1. Each line reads *container port/protocol* `->` *host address:host port*. The difference between what was asked for and what was done is in `docker inspect`:

```console runnable
$ docker inspect -f '{{json .HostConfig.PortBindings}}' web
{"80/tcp":[{"HostIp":"","HostPort":"8080"}]}
$ docker inspect -f '{{json .NetworkSettings.Ports}}' web
{"80/tcp":[{"HostIp":"0.0.0.0","HostPort":"8080"},{"HostIp":"::","HostPort":"8080"}]}
```

`HostConfig.PortBindings` is the request, stored as you typed it: container port `80/tcp`, host address empty, host port `8080`. `NetworkSettings.Ports` is the result, one entry per binding the Engine made. The container has an address on the default bridge, and the rules below point at it:

```console runnable
$ docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' web
172.17.0.2
```

Ask for the page from node2 and look at nginx's log. Every command in this lesson reads the client's address with the same pipeline: `docker logs web` prints nginx's access log, `2>/dev/null` hides nginx's start-up messages (it writes them to standard error), `grep HTTP` keeps the request lines, and `cut -d' ' -f1` keeps the first field, the client's address:

```console runnable
$ ssh node2 "curl -sI node1:8080 | head -1"
HTTP/1.1 200 OK
$ docker logs web 2>/dev/null | grep HTTP | cut -d' ' -f1
172.19.0.4
```

nginx saw node2's own address, `172.19.0.4`. The request was addressed to node1, yet the container got it with the client's address intact. Something rewrote only the destination. That something is three sets of rules in the kernel's netfilter tables, and a process. This lesson takes them one at a time.

```diagram publish-path
One published port, two paths: DNAT for other machines, docker-proxy for the loopback and the same bridge.
```

## The nat table: DNAT

Netfilter is the packet filtering framework in the Linux kernel. Its rules are grouped in **tables** by purpose (`raw`, `nat`, `filter` and others) and, inside a table, in **chains**. The built-in chains are hooks at fixed points in a packet's path: `PREROUTING` as a packet arrives, `INPUT` for packets addressed to the machine itself, `FORWARD` for packets routed through it, `OUTPUT` for packets the machine sends, `POSTROUTING` as a packet leaves. Docker adds chains of its own and jumps to them from the built-in ones. `iptables -t nat -S` prints the `nat` table as the commands that would recreate it:

```console runnable
$ sudo iptables -t nat -S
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
-A DOCKER ! -i docker0 -p tcp -m tcp --dport 8080 -j DNAT --to-destination 172.17.0.2:80
-A DOCKER_OUTPUT -d 127.0.0.11/32 -p tcp -m tcp --dport 53 -j DNAT --to-destination 127.0.0.11:37479
-A DOCKER_OUTPUT -d 127.0.0.11/32 -p udp -m udp --dport 53 -j DNAT --to-destination 127.0.0.11:38491
-A DOCKER_POSTROUTING -s 127.0.0.11/32 -p tcp -m tcp --sport 37479 -j SNAT --to-source :53
-A DOCKER_POSTROUTING -s 127.0.0.11/32 -p udp -m udp --sport 38491 -j SNAT --to-source :53
```

Line by line:

| Line | What it is |
| --- | --- |
| `-P PREROUTING ACCEPT` and the other `-P` lines | The **policy** of each built-in chain: what happens to a packet that no rule decides. In `nat`, always `ACCEPT` (leave the address alone) |
| `-N DOCKER` | Docker's own chain for port mappings. `-N` creates a chain |
| `-N DOCKER_OUTPUT`, `-N DOCKER_POSTROUTING` and every line that mentions them | Not from node1's Engine. node1 is itself a container on a user-defined network, and the Engine that runs node1 wrote these for *its* embedded DNS server at `127.0.0.11` (see *The embedded DNS server*). On an ordinary host they are not there |
| `-A PREROUTING -m addrtype --dst-type LOCAL -j DOCKER` | Every arriving packet addressed to one of node1's own addresses (`addrtype` match, `LOCAL` type) jumps to `DOCKER` |
| `-A OUTPUT ! -d 127.0.0.0/8 -m addrtype --dst-type LOCAL -j DOCKER` | The same for packets node1 sends to its own addresses, except the loopback range `127.0.0.0/8` |
| `-A POSTROUTING -s 172.17.0.0/16 ! -o docker0 -j MASQUERADE` | Packets from the default bridge's subnet that leave through any interface other than `docker0` get node1's address as their source. This is how containers reach other machines; it has nothing to do with `-p` |
| `-A DOCKER ! -i docker0 -p tcp -m tcp --dport 8080 -j DNAT --to-destination 172.17.0.2:80` | The published port: a TCP packet for port 8080 that did not come in through `docker0` gets its destination rewritten to `172.17.0.2:80`, web's address and port |

`DNAT` (destination NAT) changes the destination address and port and nothing else. The rule has no `-d`, so it matches port 8080 on any of node1's addresses; the jump from `PREROUTING` already made sure the packet was for node1. The Engine builds the rule in `setPerPortNAT` (from the source, `iptabler/port.go`):

```go
func (n *network) setPerPortNAT(ipv iptables.IPVersion, b types.PortBinding, enable bool) error {
	if b.HostPort == 0 {
		// NAT is disabled.
		return nil
	}
	// iptables interprets "0.0.0.0" as "0.0.0.0/32", whereas we
	// want "0.0.0.0/0". "0/0" is correctly interpreted as "any
	// value" by both iptables and ip6tables.
	hostIP := "0/0"
	if !b.HostIP.IsUnspecified() {
		hostIP = b.HostIP.String()
	}
	args := []string{
		"-p", b.Proto.String(),
		"-d", hostIP,
		"--dport", strconv.Itoa(int(b.HostPort)),
		"-j", "DNAT",
		"--to-destination", net.JoinHostPort(b.IP.String(), strconv.Itoa(int(b.Port))),
	}
	if !n.ipt.config.Hairpin {
		args = append(args, "!", "-i", n.config.IfName)
	}
	if ipv == iptables.IPv6 {
		args = append(args, "!", "-s", "fe80::/10")
	}
	rule := iptables.Rule{IPVer: ipv, Table: iptables.Nat, Chain: dockerChain, Args: args}
	if err := appendOrDelChainRule(rule, "DNAT", enable); err != nil {
		return err
	}

	rule = iptables.Rule{IPVer: ipv, Table: iptables.Nat, Chain: "POSTROUTING", Args: []string{
		"-p", b.Proto.String(),
		"-s", b.IP.String(),
		"-d", b.IP.String(),
		"--dport", strconv.Itoa(int(b.Port)),
		"-j", "MASQUERADE",
	}}
	if err := appendOrDelChainRule(rule, "MASQUERADE", n.ipt.config.Hairpin && enable); err != nil {
		return err
	}

	return nil
}
```

`hostIP` is `0/0` unless the binding names an address, which then becomes `-d`. `! -i` the bridge is added unless the Engine is in "hairpin" mode, which is what `"userland-proxy": false` switches on, as a later section shows. The `MASQUERADE` rule at the end exists only in hairpin mode too. The two jump rules come from `addNATJumpRules` (from the source, `iptabler/network.go`), which adds the `! --dst 127.0.0.0/8` to `OUTPUT` only when hairpin mode is off:

```go
func addNATJumpRules(ipVer iptables.IPVersion, hairpinMode, enable bool) error {
	preroute := iptables.Rule{IPVer: ipVer, Table: iptables.Nat, Chain: "PREROUTING", Args: []string{
		"-m", "addrtype",
		"--dst-type", "LOCAL",
		"-j", dockerChain,
	}}
	if enable {
		if err := preroute.Append(); err != nil {
			return fmt.Errorf("failed to append jump rules to nat-PREROUTING: %s", err)
		}
	} else {
		if err := preroute.Delete(); err != nil {
			return fmt.Errorf("failed to remove jump rules from nat-PREROUTING: %s", err)
		}
	}

	output := iptables.Rule{IPVer: ipVer, Table: iptables.Nat, Chain: "OUTPUT", Args: []string{
		"-m", "addrtype",
		"--dst-type", "LOCAL",
		"-j", dockerChain,
	}}
	if !hairpinMode {
		output.Args = append(output.Args, "!", "--dst", loopbackAddress(ipVer))
	}
	if enable {
		if err := output.Append(); err != nil {
			return fmt.Errorf("failed to append jump rules to nat-OUTPUT: %s", err)
		}
	} else {
		if err := output.Delete(); err != nil {
			return fmt.Errorf("failed to remove jump rules from nat-OUTPUT: %s", err)
		}
	}

	return nil
}
```

After `PREROUTING` has rewritten the destination, the kernel routes the packet again. It is no longer for node1 but for `172.17.0.2`, which is reached through `docker0`, so the packet is **forwarded**: it goes through the `FORWARD` chain, never `INPUT`.

## The filter table: letting it through

`iptables -S` without `-t` prints the `filter` table, where packets are accepted or dropped:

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
-A DOCKER-BRIDGE -o docker0 -j DOCKER
-A DOCKER-CT -o docker0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
-A DOCKER-FORWARD -j DOCKER-CT
-A DOCKER-FORWARD -j DOCKER-INTERNAL
-A DOCKER-FORWARD -j DOCKER-BRIDGE
-A DOCKER-FORWARD -i docker0 -j ACCEPT
```

The path of a forwarded packet to web:

1. `FORWARD` jumps to `DOCKER-USER` (empty: it is yours, see *Packet filtering and firewalls*), then to `DOCKER-FORWARD`.
2. `DOCKER-FORWARD` jumps to `DOCKER-CT`, which accepts packets of connections the kernel already knows (`--ctstate RELATED,ESTABLISHED`) going out through `docker0`. A new connection's first packet is not one of them.
3. `DOCKER-INTERNAL` is empty: there is no `--internal` network.
4. `DOCKER-BRIDGE` jumps to `DOCKER` for packets leaving through `docker0`.
5. In `DOCKER`, the first rule accepts TCP to `172.17.0.2` port `80` coming from any interface but `docker0`. That is the published port's second rule. The second rule drops everything else that enters `docker0` from outside it: an unpublished port, or another container's address.
6. `-A DOCKER-FORWARD -i docker0 -j ACCEPT` is for the other direction: anything *leaving* the bridge is accepted, which is how containers reach the network.

The `DNAT` rule matched the host port, 8080; this rule matches the container port, 80, because by the time a packet reaches `FORWARD` its destination has already been rewritten. The code (from the source, `iptabler/port.go`):

```go
// setPerPortForwarding opens access to a container's published port, as described by binding b.
// It also does something weird, broken, and disabled-by-default related to SCTP. Rules are added
// if enable is true, else removed.
func setPerPortForwarding(b types.PortBinding, ipv iptables.IPVersion, bridgeName string, enable bool) error {
	// Insert rules for open ports at the top of the filter table's DOCKER
	// chain (a per-network DROP rule, which must come after these per-port
	// per-container ACCEPT rules, is appended to the chain when the network
	// is created).
	rule := iptables.Rule{IPVer: ipv, Table: iptables.Filter, Chain: dockerChain, Args: []string{
		"!", "-i", bridgeName,
		"-o", bridgeName,
		"-p", b.Proto.String(),
		"-d", b.IP.String(),
		"--dport", strconv.Itoa(int(b.Port)),
		"-j", "ACCEPT",
	}}
	if err := programChainRule(rule, "OPEN PORT", enable); err != nil {
		return err
	}

	return nil
}
```

The chain's final `DROP` comes from `setDefaultForwardRule` (from the source, `iptabler/network.go`). Its comment gives the reason: without it, a machine that routes to the container's address could reach any port:

```go
func setDefaultForwardRule(ipVersion iptables.IPVersion, ifName string, unprotected bool, enable bool) error {
	// Normally, DROP anything that hasn't been ACCEPTed by a per-port/protocol
	// rule. This prevents direct access to un-mapped ports from remote hosts
	// that can route directly to the container's address (by setting up a
	// route via the host's address).
	action := "DROP"
	if unprotected {
		// If the user really wants to allow all access from the wider network,
		// explicitly ACCEPT anything so that the filter-FORWARD chain's
		// default policy can't interfere.
		action = "ACCEPT"
	}

	rule := iptables.Rule{IPVer: ipVersion, Table: iptables.Filter, Chain: dockerChain, Args: []string{
		"!", "-i", ifName,
		"-o", ifName,
		"-j", action,
	}}

	// Append to the filter table's DOCKER chain (the default rule must follow
	// per-port ACCEPT rules, which will be inserted at the top of the chain).
	if err := appendOrDelChainRule(rule, "DEFAULT FWD", enable); err != nil {
		return fmt.Errorf("failed to add default-drop rule: %w", err)
	}
	return nil
}
```

"Inserted at the top" and "appended" are visible with two containers: a later container's `ACCEPT` rule comes first. `-P FORWARD ACCEPT` is the policy of `FORWARD`. On most hosts Docker sets it to `DROP`, but only when it had to turn IP forwarding on itself:

```console runnable
$ sysctl net.ipv4.ip_forward net.bridge.bridge-nf-call-iptables
net.ipv4.ip_forward = 1
net.bridge.bridge-nf-call-iptables = 1
$ sudo iptables -S FORWARD | head -1
-P FORWARD ACCEPT
```

`net.ipv4.ip_forward` was already `1` in node1's network namespace when its Engine started, so the Engine changed nothing and left the policy alone (from the source, `setup_ip_forwarding.go`; `changed` is true only when the value was written):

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

With the policy `ACCEPT`, the `DROP` at the end of `DOCKER` is what keeps unpublished ports closed. `net.bridge.bridge-nf-call-iptables = 1` makes packets that cross a bridge between two of its ports pass through iptables too; it matters for the hairpin rules later.

```quiz
id: forward-not-input
question: "A host firewall accepts only port 22 in the `filter` table's `INPUT` chain and drops the rest. A container publishes `-p 8080:80`. Can other machines reach it?"
options:
  - text: "Yes: after DNAT the packet is addressed to the container, so it is forwarded and never passes INPUT"
    correct: true
  - text: "No: INPUT drops everything except port 22"
    why: INPUT only sees packets for the node itself, and after PREROUTING this one is for the container.
  - text: "Only if the firewall is ufw"
    why: Any tool that writes INPUT rules behaves the same way.
explain: "The DNAT rule in PREROUTING runs before the routing decision, so the packet goes through FORWARD, where Docker's DOCKER chain accepts it. This is why published ports slip past many host firewalls. The next lesson shows where to filter them: DOCKER-USER."
```

## The raw table: no direct access

The third table Docker writes to is `raw`, which the kernel checks before anything else, before connection tracking and before `nat`:

```console runnable
$ sudo iptables -t raw -S
-P PREROUTING ACCEPT
-P OUTPUT ACCEPT
-A PREROUTING -d 172.17.0.2/32 ! -i docker0 -j DROP
```

`-A PREROUTING -d 172.17.0.2/32 ! -i docker0 -j DROP`: a packet addressed to web's own address that arrives through any interface other than `docker0` is dropped. A machine on the LAN could otherwise add a route to `172.17.0.0/16` via node1 and talk to the container directly, bypassing the published port. The rule is per container, not per port, and it is made when the container joins the network (from the source, `iptabler/endpoint.go`):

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

The comment lists the exceptions this lesson reaches later: internal networks, the `nat-unprotected` and `routed` gateway modes, the daemon's `allow-direct-routing`, and "trusted" interfaces. It also says why node1 itself is unaffected: its own packets to `172.17.0.2` leave through `docker0`, they do not arrive through another interface. The *Direct routing* section shows the rule dropping packets.

## Counting packets

`-L -v -n` lists a chain with two counters per rule, packets (`pkts`) and bytes, and `-n` prints addresses as numbers. After node2's one request:

```console runnable
$ sudo iptables -t nat -L DOCKER -v -n
Chain DOCKER (2 references)
 pkts bytes target     prot opt in     out     source               destination
    1    60 DNAT       tcp  --  !docker0 *       0.0.0.0/0            0.0.0.0/0            tcp dpt:8080 to:172.17.0.2:80
$ sudo iptables -L DOCKER -v -n
Chain DOCKER (1 references)
 pkts bytes target     prot opt in     out     source               destination
    1    60 ACCEPT     tcp  --  !docker0 docker0  0.0.0.0/0            172.17.0.2           tcp dpt:80
    0     0 DROP       all  --  !docker0 docker0  0.0.0.0/0            0.0.0.0/0
```

One packet of 60 bytes in each: node2's TCP `SYN`, the first packet of the connection. The HTTP request, the response and the closing packets never reached these rules. Three more requests:

```console runnable
$ for i in 1 2 3; do ssh node2 'curl -s -o /dev/null node1:8080'; done; sudo iptables -t nat -L DOCKER -v -n; sudo iptables -L DOCKER -v -n
Chain DOCKER (2 references)
 pkts bytes target     prot opt in     out     source               destination
    4   240 DNAT       tcp  --  !docker0 *       0.0.0.0/0            0.0.0.0/0            tcp dpt:8080 to:172.17.0.2:80
Chain DOCKER (1 references)
 pkts bytes target     prot opt in     out     source               destination
    4   240 ACCEPT     tcp  --  !docker0 docker0  0.0.0.0/0            172.17.0.2           tcp dpt:80
    0     0 DROP       all  --  !docker0 docker0  0.0.0.0/0            0.0.0.0/0
```

4 and 240: one packet per connection. The `nat` table is consulted only for a connection's first packet. For the `filter` table, the later packets are accepted earlier, in `DOCKER-CT`, because they belong to a connection the kernel already tracks. "Chain DOCKER (2 references)" in `nat` counts the rules that jump to it, `PREROUTING` and `OUTPUT`.

## Connection tracking

The kernel remembers every connection in the **connection tracking** table (conntrack), including the address translation made for it. It applies the same rewrite to every later packet in the same direction, and the reverse to every reply. `conntrack -L` lists it; `-p tcp --dport 8080` keeps TCP connections to port 8080:

```console runnable
$ sudo conntrack -L -p tcp --dport 8080
tcp      6 119 TIME_WAIT src=172.19.0.4 dst=172.19.0.3 sport=45658 dport=8080 src=172.17.0.2 dst=172.19.0.4 sport=80 dport=45658 [ASSURED] mark=0 use=1
conntrack v1.4.9 (conntrack-tools): 4 flow entries have been shown.
tcp      6 119 TIME_WAIT src=172.19.0.4 dst=172.19.0.3 sport=45662 dport=8080 src=172.17.0.2 dst=172.19.0.4 sport=80 dport=45662 [ASSURED] mark=0 use=1
tcp      6 119 TIME_WAIT src=172.19.0.4 dst=172.19.0.3 sport=45646 dport=8080 src=172.17.0.2 dst=172.19.0.4 sport=80 dport=45646 [ASSURED] mark=0 use=1
tcp      6 119 TIME_WAIT src=172.19.0.4 dst=172.19.0.3 sport=45640 dport=8080 src=172.17.0.2 dst=172.19.0.4 sport=80 dport=45640 [ASSURED] mark=0 use=1
```

Four entries, one per request, and a count line. The count line goes to standard error, so it can land among the entries, as here. Fields of the first entry:

| Field | Meaning |
| --- | --- |
| `tcp`, `6` | The protocol, by name and by number |
| `119` | Seconds until the entry expires |
| `TIME_WAIT` | TCP state: the connection is closed, and the entry is kept 120 seconds for stray packets |
| `src=172.19.0.4 dst=172.19.0.3 sport=45658 dport=8080` | The **original** tuple: the connection as node2 sent it, to node1 port 8080 |
| `src=172.17.0.2 dst=172.19.0.4 sport=80 dport=45658` | The **reply** tuple: what the kernel expects back. The container answers from `172.17.0.2:80`, to node2's own address |
| `[ASSURED]` | Traffic was seen in both directions |
| `mark=0`, `use=1` | A packet mark and a reference count, unused here |

The two tuples are not mirror images, and the difference is the translation. The reply tuple's source is the container, not node1: the kernel knows to rewrite the reply's source back to `172.19.0.3:8080` so that node2 recognises it. The reply's destination is node2's real address, so nothing hid node2 from the container. `--dport` is short for `--orig-port-dst`, the destination port of the original tuple:

```console runnable
$ sudo conntrack -L -p tcp --orig-port-dst 8080 2>&1 | tail -2
tcp      6 119 TIME_WAIT src=172.19.0.4 dst=172.19.0.3 sport=45646 dport=8080 src=172.17.0.2 dst=172.19.0.4 sport=80 dport=45646 [ASSURED] mark=0 use=1
tcp      6 119 TIME_WAIT src=172.19.0.4 dst=172.19.0.3 sport=45640 dport=8080 src=172.17.0.2 dst=172.19.0.4 sport=80 dport=45640 [ASSURED] mark=0 use=1
```

`conntrack -E` prints events as the table changes instead of its contents. Run in the background around one request, with its output in a file:

```console runnable
$ (sudo conntrack -E -p tcp --dport 8080 > /tmp/ev.log 2>&1 &) ; sleep 1; ssh node2 'curl -s -o /dev/null node1:8080'; sleep 1; sudo pkill -x conntrack; cat /tmp/ev.log
    [NEW] tcp      6 120 SYN_SENT src=172.19.0.4 dst=172.19.0.3 sport=45670 dport=8080 [UNREPLIED] src=172.17.0.2 dst=172.19.0.4 sport=80 dport=45670
 [UPDATE] tcp      6 60 SYN_RECV src=172.19.0.4 dst=172.19.0.3 sport=45670 dport=8080 src=172.17.0.2 dst=172.19.0.4 sport=80 dport=45670
 [UPDATE] tcp      6 432000 ESTABLISHED src=172.19.0.4 dst=172.19.0.3 sport=45670 dport=8080 src=172.17.0.2 dst=172.19.0.4 sport=80 dport=45670 [ASSURED]
 [UPDATE] tcp      6 120 FIN_WAIT src=172.19.0.4 dst=172.19.0.3 sport=45670 dport=8080 src=172.17.0.2 dst=172.19.0.4 sport=80 dport=45670 [ASSURED]
 [UPDATE] tcp      6 30 LAST_ACK src=172.19.0.4 dst=172.19.0.3 sport=45670 dport=8080 src=172.17.0.2 dst=172.19.0.4 sport=80 dport=45670 [ASSURED]
 [UPDATE] tcp      6 120 TIME_WAIT src=172.19.0.4 dst=172.19.0.3 sport=45670 dport=8080 src=172.17.0.2 dst=172.19.0.4 sport=80 dport=45670 [ASSURED]
conntrack v1.4.9 (conntrack-tools): 6 flow events have been shown.
```

One connection's life: `[NEW]` with `SYN_SENT` and `[UNREPLIED]` when node2's SYN passed (the reply tuple is already known, with the translation), `SYN_RECV` when the container answered, `ESTABLISHED` and `[ASSURED]` after the handshake, then `FIN_WAIT`, `LAST_ACK` and `TIME_WAIT` as the two sides closed. The number after `6` is the timeout each state gets: 120 seconds for a SYN, 432000 seconds (5 days) for an established connection, 30 for `LAST_ACK`. `conntrack -D` with the same filters deletes entries. That matters with UDP, which has no connection to close: packets keep following an old entry, and its translation, until it times out.

```command
id: conntrack-list
question: "List the connection tracking entries for TCP connections to port 8080."
accept:
  - conntrack -L -p tcp --dport 8080
  - conntrack -L -p tcp --orig-port-dst 8080
pattern: '^conntrack (-L|--dump) (-p|--proto) tcp (--dport|--orig-port-dst) 8080$'
placeholder: conntrack …
```

## docker-proxy

The rules are half of it. Something also listens on port 8080 like an ordinary server:

```console runnable
$ ps -eo pid,args | grep '[d]ocker-proxy'
60216 /usr/bin/docker-proxy -proto tcp -host-ip 0.0.0.0 -host-port 8080 -container-ip 172.17.0.2 -container-port 80 -use-listen-fd
60223 /usr/bin/docker-proxy -proto tcp -host-ip :: -host-port 8080 -container-ip 172.17.0.2 -container-port 80 -use-listen-fd
$ sudo ss -ltnp | grep -E 'State|8080'
State  Recv-Q Send-Q Local Address:Port  Peer Address:PortProcess
LISTEN 0      4096         0.0.0.0:8080       0.0.0.0:*    users:(("docker-proxy",pid=60216,fd=8))
LISTEN 0      4096            [::]:8080          [::]:*    users:(("docker-proxy",pid=60223,fd=8))
```

Two docker-proxy processes, one per binding in `docker port`: one for `0.0.0.0`, one for `::`. `ss -ltnp` lists listening (`-l`) TCP (`-t`) sockets with numeric ports (`-n`) and the process that owns each (`-p`); both sockets belong to docker-proxy, at file descriptor 8. This is the **userland proxy**: a small program that accepts connections on the host port and, for each one, opens its own connection to the container and copies bytes both ways. Its options:

```console runnable
$ /usr/bin/docker-proxy -v
docker-proxy (commit 464cd50) version 29.8.1
$ /usr/bin/docker-proxy -h
Usage of /usr/bin/docker-proxy:
  -container-ip value
    	container ip (default 0.0.0.0)
  -container-port int
    	container port (default -1)
  -host-ip value
    	host ip (default 0.0.0.0)
  -host-port int
    	host port (default -1)
  -proto string
    	proxy protocol (default "tcp")
  -use-listen-fd
    	use a supplied listen fd
  -v	print version information and quit
  -version
    	print version information and quit
```

The Engine starts it with the binding in the flags. `-use-listen-fd` means the proxy does not open the port itself: the Engine has already bound and opened the socket, and passes it to the child as file descriptor 4. File descriptor 3 is a pipe on which the proxy reports back "0" for started or "1" and an error (from the source, `cmd/docker-proxy/main_linux.go`):

```go
// The caller is expected to pass-in open file descriptors ...
const (
	// Pipe for reporting status, as a string. "0\n" if the proxy
	// started normally. "1\n<error message>" otherwise.
	parentPipeFd uintptr = 3 + iota
	// If -use-listen-fd=true, a listening socket ready to accept TCP
	// connections or receive UDP. (Without that option on the command
	// line, the listener needs to be opened by docker-proxy, for
	// compatibility with older docker daemons. In this case fd 4
	// may belong to the Go runtime.)
	listenSockFd
)

func main() {
	// Mark any files we expect to inherit as close-on-exec
	// so that they are not unexpectedly inherited by any child processes
	// if we ever need docker-proxy to exec something.
	// This is safe to do even if the fd belongs to the Go runtime
	// as it would be a no-op:
	// the Go runtime marks all file descriptors it opens as close-on-exec.
	// See the godoc for syscall.ForkLock for more information.
	syscall.CloseOnExec(int(parentPipeFd))
	syscall.CloseOnExec(int(listenSockFd))

	config := parseFlags()
	p, err := newProxy(config)
	if config.ListenSock != nil {
		config.ListenSock.Close()
	}

	_ = syscall.SetNonblock(int(parentPipeFd), true)
	f := os.NewFile(parentPipeFd, "signal-parent")
	if err != nil {
		fmt.Fprintf(f, "1\n%s", err)
		f.Close()
		os.Exit(1)
	}
	go handleStopSignals(p)
	fmt.Fprint(f, "0\n")
	f.Close()

	// Run will block until the proxy stops
	p.Run()
}
```

The socket arrives on fd 4 and is closed there once `net.FileListener` has made its own copy, which is the fd 8 that `ss` shows. What the proxy does per connection is short (from the source, `cmd/docker-proxy/tcp_proxy_linux.go`):

```go
func (proxy *TCPProxy) clientLoop(client *net.TCPConn, quit chan bool) {
	backend, err := net.DialTCP("tcp", nil, proxy.backendAddr)
	if err != nil {
		log.Printf("Can't forward traffic to backend tcp/%v: %s\n", proxy.backendAddr, err)
		client.Close()
		return
	}

	var wg sync.WaitGroup
	broker := func(to, from *net.TCPConn) {
		io.Copy(to, from)
		from.CloseRead()
		to.CloseWrite()
		wg.Done()
	}

	wg.Add(2)
	go broker(client, backend)
	go broker(backend, client)

	finish := make(chan struct{})
	go func() {
		wg.Wait()
		close(finish)
	}()

	select {
	case <-quit:
	case <-finish:
	}
	client.Close()
	backend.Close()
	<-finish
}

// Run starts forwarding the traffic using TCP.
func (proxy *TCPProxy) Run() {
	quit := make(chan bool)
	defer close(quit)
	for {
		client, err := proxy.listener.Accept()
		if err != nil {
			log.Printf("Stopping proxy on tcp/%v for tcp/%v (%s)", proxy.frontendAddr, proxy.backendAddr, err)
			return
		}
		go proxy.clientLoop(client.(*net.TCPConn), quit)
	}
}
```

`net.DialTCP` opens a new connection to the container, and two `broker` goroutines copy each side into the other with `io.Copy`. Hold a connection open to `127.0.0.1:8080` for three seconds and look at node1's TCP sockets:

```console runnable
$ python3 -c "import socket,time; s=socket.create_connection(('127.0.0.1',8080)); time.sleep(3)" & sleep 1; sudo ss -tnp | grep -E 'State|:8080 |:80 '; wait
State Recv-Q Send-Q Local Address:Port  Peer Address:Port Process
ESTAB 0      0          127.0.0.1:46210    127.0.0.1:8080  users:(("python3",pid=62741,fd=3))
ESTAB 0      0          127.0.0.1:8080     127.0.0.1:46210 users:(("docker-proxy",pid=62689,fd=3))
ESTAB 0      0         172.17.0.1:59596   172.17.0.2:80    users:(("docker-proxy",pid=62689,fd=4))
```

Three sockets for one client: the client's (`python3`, from `127.0.0.1:46210`), the proxy's accepted end of it (`127.0.0.1:8080`), and the proxy's own connection from `172.17.0.1`, docker0's address, to web at `172.17.0.2:80`. The container sees that second connection, so it logs the proxy's address, not the client's.

## Six clients, two paths

Which path a request takes depends on where it comes from. These are all the same web container, publishing 8080, with the default settings. From node1 itself, to the loopback address:

```console runnable
$ curl -sI localhost:8080 | head -1; docker logs web 2>/dev/null | grep HTTP | tail -1 | cut -d' ' -f1
HTTP/1.1 200 OK
172.17.0.1
```

`200`, and nginx logged `172.17.0.1`: docker-proxy. A packet to `127.0.0.1` never passes `PREROUTING`, and the `OUTPUT` jump skips `127.0.0.0/8`, so no rule touched it. It reached the proxy's socket on `0.0.0.0:8080`. From node1 to its own LAN address:

```console runnable
$ curl -sI 172.19.0.3:8080 | head -1; docker logs web 2>/dev/null | grep HTTP | tail -1 | cut -d' ' -f1
HTTP/1.1 200 OK
172.19.0.3
$ sudo conntrack -L -p tcp --dport 8080 2>/dev/null | grep -v 172.19.0.4
tcp      6 119 TIME_WAIT src=172.19.0.3 dst=172.19.0.3 sport=49022 dport=8080 src=172.17.0.2 dst=172.19.0.3 sport=80 dport=49022 [ASSURED] mark=0 use=1
```

nginx logged `172.19.0.3`, node1's own address, not the proxy's. This request was DNATed: `172.19.0.3` is a `LOCAL` address and not in `127.0.0.0/8`, so `OUTPUT` sent it to `DOCKER`, and the conntrack entry has the translation (reply from `172.17.0.2`). No masquerade applied, because the only `MASQUERADE` rule is for sources in `172.17.0.0/16`. From a container on the same bridge:

```console runnable
$ docker run --rm alpine wget -qS -O /dev/null http://172.19.0.3:8080/ 2>&1 | head -1; docker logs web 2>/dev/null | grep HTTP | tail -1 | cut -d' ' -f1
  HTTP/1.1 200 OK
172.17.0.1
$ docker run -d --name same alpine sleep 600 >/dev/null; docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' same; docker exec same wget -q -O /dev/null http://172.19.0.3:8080/; sudo conntrack -L 2>/dev/null | grep -E 'src=172.17.0.3 '
172.17.0.3
tcp      6 119 TIME_WAIT src=172.17.0.3 dst=172.19.0.3 sport=48852 dport=8080 src=172.19.0.3 dst=172.17.0.3 sport=8080 dport=48852 [ASSURED] mark=0 use=1
```

(`wget -qS` prints the response headers on standard error; `head -1` keeps the status line.) nginx logged `172.17.0.1` again, and the conntrack entry from `same` (`172.17.0.3`) has a reply tuple that is the mirror of the original: `src=172.19.0.3 ... sport=8080`. No translation: the packet came in through `docker0`, the DNAT rule says `! -i docker0`, so the packet went to node1's own socket, the proxy. From a container on another network:

```console runnable
$ docker network create other; docker run --rm --network other alpine wget -qS -O /dev/null http://172.19.0.3:8080/ 2>&1 | head -1; docker logs web 2>/dev/null | grep HTTP | tail -1 | cut -d' ' -f1
ff9f52df30bdced917823ce44d7358774e0160172f289fc3898a4f1d0de9026b
  HTTP/1.1 200 OK
172.17.0.1
$ docker network inspect -f '{{(index .IPAM.Config 0).Subnet}} {{(index .IPAM.Config 0).Gateway}}' other
172.18.0.0/16 172.18.0.1
$ sleep 4; docker network create other >/dev/null; docker run -d --name cli --network other alpine sleep 600 >/dev/null; docker exec cli wget -q -O /dev/null http://172.19.0.3:8080/; sudo conntrack -L -p tcp --dport 8080 2>/dev/null | grep 172.18
tcp      6 119 TIME_WAIT src=172.18.0.2 dst=172.19.0.3 sport=37334 dport=8080 src=172.17.0.2 dst=172.17.0.1 sport=80 dport=37334 [ASSURED] mark=0 use=1
```

nginx logged `172.17.0.1` a third time, but for a different reason. The first command also created the network `other`; its subnet is `172.18.0.0/16`. The packet came in through `other`'s bridge, not `docker0`, so it was DNATed, and the reply tuple shows two rewrites: from `172.17.0.2` (DNAT) to `dst=172.17.0.1`. On its way out through `docker0` the packet matched `-s 172.18.0.0/16 ! -o br-…` in `POSTROUTING`, the `other` network's masquerade rule, and got docker0's address as its source. The container on `other` never learned the container's address. And from web to itself, through node1's address:

```console runnable
$ docker exec web wget -qS -O /dev/null http://172.19.0.3:8080/ 2>&1 | head -1; docker logs web 2>/dev/null | grep HTTP | tail -1 | cut -d' ' -f1
  HTTP/1.1 200 OK
172.17.0.1
```

The proxy again, like any container on the bridge. From node2 it was DNAT with node2's address. In a table:

| Client | Path | nginx logs |
| --- | --- | --- |
| Another machine (node2) | DNAT in `PREROUTING` | the client, `172.19.0.4` |
| node1, to `127.0.0.1:8080` | docker-proxy | `172.17.0.1` |
| node1, to `172.19.0.3:8080` | DNAT in `OUTPUT` | `172.19.0.3` |
| A container on the same bridge | docker-proxy (`! -i docker0`) | `172.17.0.1` |
| A container on another network | DNAT, then that network's masquerade | `172.17.0.1` |
| The container itself | docker-proxy | `172.17.0.1` |

```quiz
id: which-path
question: "web publishes `-p 8080:80` on the default bridge with the default settings. A container on a user-defined network fetches `http://<node1's LAN address>:8080/`. What serves the request, and which address does web log?"
options:
  - text: "The DNAT rule; web logs docker0's address, because the packet is masqueraded as it enters docker0"
    correct: true
  - text: "docker-proxy; web logs docker0's address"
    why: "Only packets that come in through docker0 skip DNAT (`! -i docker0`). This one comes in through the other network's bridge."
  - text: "The DNAT rule; web logs the client container's address"
    why: "The other network's MASQUERADE rule matches, because the packet leaves through an interface other than that network's own bridge."
  - text: "Nothing: containers on other networks cannot reach published ports"
    why: "They can, through a host address. What they cannot do by default is reach web's own address."
explain: "The conntrack entry shows it: a reply tuple from 172.17.0.2 to 172.17.0.1, two translations."
```

## Holding the port

The proxy's listening socket is also a reservation: while it exists, nothing else can bind port 8080 on node1. A second container that asks for the same port:

```console runnable
$ docker run -d --name web2 -p 8080:80 nginx:alpine; echo exit $?
4e1ee7a94cec741f5538054bb6f5be4177e1d3bb1b700ca26a8e6f54f7f814aa
docker: Error response from daemon: failed to set up container networking: driver failed programming external connectivity on endpoint web2 (fd05cb6e1b30e2365026fcdcb8648209a15faf9a4ce2dac5611c7caeb7ebe216): Bind for 0.0.0.0:8080 failed: port is already allocated

Run 'docker run --help' for more information
exit 125
$ docker ps -a --filter name=web2 --format '{{.Names}} {{.Status}}'
web2 Created
$ docker rm web2
web2
```

The container was created (its ID was printed) and then failed to start, with status `125`, the status `docker run` uses for errors of the Engine. `docker ps -a` shows it left in state `Created`. The message comes from the Engine's port allocator, which keeps its own table of the ports it has handed out and refuses a taken one before asking the kernel (from the source, `portallocator/portallocator.go`, line 34: `"Bind for %s:%d failed: port is already allocated"`). When the port is taken by something that is not Docker:

```console runnable
$ P=http.server; python3 -m $P 8090 >/dev/null 2>&1 & sleep 1; docker run -d --name held -p 8090:80 nginx:alpine; echo exit $?; sudo ss -ltnp | grep 8090; kill %1
2940f58f5f0beee89c2615782a5c808bd53e12e29fa29a20af6aac5ee9d4eae2
docker: Error response from daemon: failed to set up container networking: driver failed programming external connectivity on endpoint held (d3016473dbba2294d67da5295ec070d60a90d3bed068dca01c29a5d7228df035): failed to bind host port 0.0.0.0:8090/tcp: address already in use

Run 'docker run --help' for more information
exit 125
LISTEN 0      5            0.0.0.0:8090       0.0.0.0:*    users:(("python3",pid=62138,fd=3))
$ docker ps -a --filter name=held --format '{{.Names}} {{.Status}}'; docker rm held
held Created
held
```

Python's web server holds `0.0.0.0:8090` (`ss` shows its socket), the allocator had no record of it, so the Engine tried to bind the port itself and the kernel said `EADDRINUSE`: "failed to bind host port 0.0.0.0:8090/tcp: address already in use" (from the source, `portallocator/osallocator_linux.go`, line 222). Once the port is bound, the Engine listens on it at once, before any rule exists, and protects that gap with a socket filter that drops every packet (from the source, `osallocator_linux.go`):

```go
	// We need to listen to make sure that the port is free, and no other process is racing against us to acquire this
	// port. But listening means that connections could be accepted before DNAT rules are inserted, and they'd never
	// reach the container. To avoid this, set a socket filter to drop all connections — TCP SYNs will be
	// re-transmitted anyway. Callers must call DetachSocketFilter.
	//
	// Set the socket filter _before_ binding the socket to make sure that no UDP datagrams will fill the queue.
	if err := setSocketFilter(sd); err != nil {
		return nil, fmt.Errorf("failed to set drop packets filter for %s/%s: %w", addr, proto, err)
	}
```

Then it writes the rules, removes the filter and hands the socket to docker-proxy (from the source, `port_mapping_linux.go`):

```go
	if n.driver.config.EnableProxy {
		for i, pb := range bindings {
			if pb.BoundSocket == nil || pb.RootlesskitUnsupported || pb.StopProxy != nil {
				continue
			}
			if err := portallocator.DetachSocketFilter(bindings[i].BoundSocket); err != nil {
				return nil, fmt.Errorf("failed to detach socket filter for port mapping %s: %w", bindings[i].PortBinding, err)
			}
			var err error
			bindings[i].StopProxy, err = startProxy(pb.ChildPortBinding(), n.driver.config.ProxyPath, pb.BoundSocket)
			if err != nil {
				return nil, fmt.Errorf("failed to start userland proxy for port mapping %s: %w", pb.PortBinding, err)
			}
			if err := bindings[i].BoundSocket.Close(); err != nil {
				log.G(ctx).WithFields(log.Fields{
					"error":   err,
					"mapping": pb.PortBinding,
				}).Warnf("failed to close proxy socket")
			}
			bindings[i].BoundSocket = nil
		}
	}

	return bindings, nil
```

Stopping the container undoes all of it, and starting it again makes new rules for whatever address it gets:

```console runnable
$ docker stop web >/dev/null; ps -eo pid,args | grep -c '[d]ocker-proxy'; sudo iptables -t nat -S DOCKER; sudo iptables -S DOCKER
0
-N DOCKER
-N DOCKER
-A DOCKER ! -i docker0 -o docker0 -j DROP
-A DOCKER ! -i br-ff9f52df30bd -o br-ff9f52df30bd -j DROP
$ docker start web >/dev/null; docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' web; sudo iptables -t nat -S DOCKER
172.17.0.2
-N DOCKER
-A DOCKER ! -i docker0 -p tcp -m tcp --dport 8080 -j DNAT --to-destination 172.17.0.2:80
```

No proxy left (`grep -c` counts `0`), no `DNAT` rule, and the filter `DOCKER` chain keeps only the per-network `DROP` rules, one for `docker0` and one for the `other` network's bridge. After `docker start` the rule is back. The container got `172.17.0.2` again because nothing else took it; if it had changed, the rule would follow.

## Host ports from a range

A binding without a host port, `-p 80`, gets one from the kernel's ephemeral port range:

```console runnable
$ cat /proc/sys/net/ipv4/ip_local_port_range /proc/sys/net/ipv4/ip_local_reserved_ports
32768	60999
$ docker run -d --name rnd -p 80 nginx:alpine >/dev/null; docker port rnd
80/tcp -> 0.0.0.0:32768
80/tcp -> [::]:32768
```

`ip_local_port_range` is `32768	60999` (a tab between them) and `ip_local_reserved_ports` is empty, so the first free port is `32768`. The allocator reads both files (from the source, `portallocator_linux.go`):

```go
func getDynamicPortRange() (start int, end int, _ error) {
	const portRangeKernelParam = "/proc/sys/net/ipv4/ip_local_port_range"
	file, err := os.Open(portRangeKernelParam)
	if err != nil {
		return 0, 0, err
	}
	defer file.Close()

	n, err := fmt.Fscanf(bufio.NewReader(file), "%d\t%d", &start, &end)
	if n != 2 || err != nil {
		if err == nil {
			err = fmt.Errorf("unexpected count of parsed numbers (%d)", n)
		}
		return 0, 0, fmt.Errorf("port allocator - failed to parse system ephemeral port range from %s: %v", portRangeKernelParam, err)
	}
	return start, end, nil
}
```

A host port range, `-p 9000-9001:80`, means "any free port in this range":

```console runnable
$ docker run -d --name rng -p 9000-9001:80 nginx:alpine >/dev/null; docker run -d --name rng2 -p 9000-9001:80 nginx:alpine >/dev/null; docker port rng; docker port rng2
80/tcp -> 0.0.0.0:9000
80/tcp -> [::]:9000
80/tcp -> 0.0.0.0:9001
80/tcp -> [::]:9001
$ docker run -d --name rng3 -p 9000-9001:80 nginx:alpine; echo exit $?
fa3c4b2a0e89cefb5bdf9db478555f926ff11893a421fa18034c8af8e644a7f8
docker: Error response from daemon: failed to set up container networking: driver failed programming external connectivity on endpoint rng3 (04687af4f42aabf2959978380b6c229624989814bd02adf84d1d19bc5d9f6dad): all ports are allocated

Run 'docker run --help' for more information
exit 125
```

rng took 9000, rng2 took 9001, and the third container found the range full: "all ports are allocated" (from the source, `portallocator.go`, line 19). IPv4 and IPv6 got the same port each time, which the Engine does on purpose so that a client can use either address with one port number. Mistakes in the numbers are caught by the CLI before any request, with status 125 and no container created:

```console runnable
$ docker run -d --name bad -p 70000:80 nginx:alpine; echo exit $?
docker: invalid hostPort: 70000

Run 'docker run --help' for more information
exit 125
$ docker run -d --name bad2 -p 9005-9003:80 nginx:alpine; echo exit $?
docker: invalid hostPort: 9005-9003

Run 'docker run --help' for more information
exit 125
$ docker run -d --name bad3 -p 9010-9011:80-82 nginx:alpine; echo exit $?
docker: invalid ranges specified for container and host Ports: 80-82 and 9010-9011

Run 'docker run --help' for more information
exit 125
```

A container range needs a host range of the same size, and then maps them pair by pair, with one `DNAT` rule each:

```console runnable
$ docker run -d --name multi -p 9020-9021:80-81 nginx:alpine >/dev/null; docker port multi; sudo iptables -t nat -S DOCKER | grep -E '902[01]'
80/tcp -> 0.0.0.0:9020
80/tcp -> [::]:9020
81/tcp -> 0.0.0.0:9021
81/tcp -> [::]:9021
-A DOCKER ! -i docker0 -p tcp -m tcp --dport 9020 -j DNAT --to-destination 172.17.0.7:80
-A DOCKER ! -i docker0 -p tcp -m tcp --dport 9021 -j DNAT --to-destination 172.17.0.7:81
```

*Port publishing in depth* in [[configuring-containers]] covers every form of `-p` and `-P`.

## Binding to one address

A host address in `-p` narrows everything. Publish to `127.0.0.1` only:

```console runnable
$ docker run -d --name lo -p 127.0.0.1:8082:80 nginx:alpine >/dev/null; docker port lo; sudo iptables -t nat -S DOCKER | grep 8082; sudo iptables -t raw -S PREROUTING
80/tcp -> 127.0.0.1:8082
-A DOCKER -d 127.0.0.1/32 ! -i docker0 -p tcp -m tcp --dport 8082 -j DNAT --to-destination 172.17.0.7:80
-P PREROUTING ACCEPT
-A PREROUTING -d 172.17.0.2/32 ! -i docker0 -j DROP
-A PREROUTING -d 172.18.0.2/32 ! -i br-8cd0cf56ec70 -j DROP
-A PREROUTING -d 172.17.0.3/32 ! -i docker0 -j DROP
-A PREROUTING -d 172.17.0.4/32 ! -i docker0 -j DROP
-A PREROUTING -d 172.17.0.5/32 ! -i docker0 -j DROP
-A PREROUTING -d 172.17.0.6/32 ! -i docker0 -j DROP
-A PREROUTING -d 172.17.0.7/32 ! -i docker0 -j DROP
-A PREROUTING -d 127.0.0.1/32 ! -i lo -p tcp -m tcp --dport 8082 -j DROP
$ docker run -d --name lo -p 127.0.0.1:8082:80 nginx:alpine >/dev/null; ps -eo pid,args | grep '[d]ocker-proxy'; sudo ss -ltnp | grep 8082
72746 /usr/bin/docker-proxy -proto tcp -host-ip 127.0.0.1 -host-port 8082 -container-ip 172.17.0.2 -container-port 80 -use-listen-fd
LISTEN 0      4096       127.0.0.1:8082       0.0.0.0:*    users:(("docker-proxy",pid=72746,fd=8))
```

(`lo` here is the container's name.) The `DNAT` rule gained `-d 127.0.0.1/32`, the proxy listens on `127.0.0.1` only, and at the end of `raw PREROUTING` there is a new rule: TCP to `127.0.0.1` port 8082 that arrives on any interface but `lo` is dropped. A packet addressed to `127.0.0.1` should never arrive from the network; if one does, someone on the same LAN is trying to reach a port that was meant for node1 only. The rule and its reason (from the source, `iptabler/port.go`):

```go
// filterPortMappedOnLoopback adds an iptables rule that drops remote
// connections to ports mapped on loopback addresses.
//
// This is a no-op if the portBinding is for IPv6 (IPv6 loopback address is
// non-routable), or over a network with gw_mode=routed (PBs in routed mode
// don't map ports on the host).
func filterPortMappedOnLoopback(ctx context.Context, b types.PortBinding, hostIP net.IP, wsl2Mirrored, enable bool) error {
	if rawRulesDisabled(ctx) {
		return nil
	}
	if b.HostPort == 0 || !hostIP.IsLoopback() || hostIP.To4() == nil {
		return nil
	}

	acceptMirrored := iptables.Rule{IPVer: iptables.IPv4, Table: iptables.Raw, Chain: "PREROUTING", Args: []string{
		"-p", b.Proto.String(),
		"-d", hostIP.String(),
		"--dport", strconv.Itoa(int(b.HostPort)),
		"-i", "loopback0",
		"-j", "ACCEPT",
	}}
	enableMirrored := enable && wsl2Mirrored
	if err := appendOrDelChainRule(acceptMirrored, "LOOPBACK FILTERING - ACCEPT MIRRORED", enableMirrored); err != nil {
		return err
	}

	drop := iptables.Rule{IPVer: iptables.IPv4, Table: iptables.Raw, Chain: "PREROUTING", Args: []string{
		"-p", b.Proto.String(),
		"-d", hostIP.String(),
		"--dport", strconv.Itoa(int(b.HostPort)),
		"!", "-i", "lo",
		"-j", "DROP",
	}}
	if err := appendOrDelChainRule(drop, "LOOPBACK FILTERING - DROP", enable); err != nil {
		return err
	}

	return nil
}
```

From node2, whose request goes to node1's LAN address, the port is closed:

```console runnable
$ ssh node2 'curl -s -o /dev/null -w "%{http_code}\n" --max-time 3 node1:8082'; echo exit $?
000
exit 7
```

`000` is curl's status when no HTTP response came, and exit status 7 is curl's "failed to connect" (running out of `--max-time` would be 28): node1 refused the connection, because no rule rewrote the packet and no socket listens on `172.19.0.3:8082`. Publish to node1's LAN address instead, and the loopback is the one that fails:

```console runnable
$ docker run -d --name one -p 172.19.0.3:8083:80 nginx:alpine >/dev/null; sleep 2; docker port one; sudo iptables -t nat -S DOCKER | grep 8083; ss -ltn | grep 8083
80/tcp -> 172.19.0.3:8083
-A DOCKER -d 172.19.0.3/32 ! -i docker0 -p tcp -m tcp --dport 8083 -j DNAT --to-destination 172.17.0.3:80
LISTEN 0      4096      172.19.0.3:8083       0.0.0.0:*
$ curl -s -o /dev/null -w '%{http_code}\n' localhost:8083; echo exit $?
000
exit 7
$ curl -s -o /dev/null -w '%{http_code}\n' 172.19.0.3:8083; ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' node1:8083"
200
200
```

`-d 172.19.0.3/32` in the rule, the proxy on `172.19.0.3:8083`, nothing on `127.0.0.1:8083`. An address is not an interface, though. Give node1 a second address, `10.99.0.1`, publish to it, and have node2 route to that address through node1:

```console runnable
$ sudo ip addr add 10.99.0.1/24 dev eth0; docker run -d --name pinned -p 10.99.0.1:8088:80 nginx:alpine >/dev/null; sleep 2; docker port pinned; ssh node2 'sudo ip route add 10.99.0.1/32 via 172.19.0.3; curl -s -o /dev/null -w "%{http_code}\n" --max-time 3 10.99.0.1:8088'
80/tcp -> 10.99.0.1:8088
200
$ ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 172.19.0.3:8088"; echo exit $?
000
exit 7
```

node2 reached `10.99.0.1:8088` (200), because its packets arrived at node1 addressed to `10.99.0.1` and the `DNAT` rule matches the destination address, whatever interface the packet came in through. The same port at node1's usual address was refused. The docs note it for hosts with two network cards: "When a port is published to a specific host address in `nat` mode, if IP forwarding is enabled on the Docker host, the published port can be accessed via other host interfaces using direct routing to the host address" (from the docs).

## UDP

`/udp` after the container port publishes UDP, and TCP and UDP on the same number are two separate bindings:

```console runnable
$ docker run -d --name both -p 8081:80/tcp -p 8081:80/udp nginx:alpine >/dev/null; docker port both; ps -eo args | grep '[d]ocker-proxy.*8081'; sudo ss -lntup | grep 8081
80/tcp -> 0.0.0.0:8081
80/tcp -> [::]:8081
80/udp -> 0.0.0.0:8081
80/udp -> [::]:8081
/usr/bin/docker-proxy -proto tcp -host-ip 0.0.0.0 -host-port 8081 -container-ip 172.17.0.3 -container-port 80 -use-listen-fd
/usr/bin/docker-proxy -proto tcp -host-ip :: -host-port 8081 -container-ip 172.17.0.3 -container-port 80 -use-listen-fd
/usr/bin/docker-proxy -proto udp -host-ip 0.0.0.0 -host-port 8081 -container-ip 172.17.0.3 -container-port 80 -use-listen-fd
/usr/bin/docker-proxy -proto udp -host-ip :: -host-port 8081 -container-ip 172.17.0.3 -container-port 80 -use-listen-fd
udp   UNCONN 0      0            0.0.0.0:8081       0.0.0.0:*    users:(("docker-proxy",pid=72874,fd=8))
udp   UNCONN 0      0               [::]:8081          [::]:*    users:(("docker-proxy",pid=72880,fd=8))
tcp   LISTEN 0      4096         0.0.0.0:8081       0.0.0.0:*    users:(("docker-proxy",pid=72851,fd=8))
tcp   LISTEN 0      4096            [::]:8081          [::]:*    users:(("docker-proxy",pid=72859,fd=8))
$ sudo iptables -t nat -S DOCKER; sudo iptables -S DOCKER
-N DOCKER
-A DOCKER -d 127.0.0.1/32 ! -i docker0 -p tcp -m tcp --dport 8082 -j DNAT --to-destination 172.17.0.2:80
-A DOCKER ! -i docker0 -p tcp -m tcp --dport 8081 -j DNAT --to-destination 172.17.0.3:80
-A DOCKER ! -i docker0 -p udp -m udp --dport 8081 -j DNAT --to-destination 172.17.0.3:80
-N DOCKER
-A DOCKER -d 172.17.0.3/32 ! -i docker0 -o docker0 -p udp -m udp --dport 80 -j ACCEPT
-A DOCKER -d 172.17.0.3/32 ! -i docker0 -o docker0 -p tcp -m tcp --dport 80 -j ACCEPT
-A DOCKER -d 172.17.0.2/32 ! -i docker0 -o docker0 -p tcp -m tcp --dport 80 -j ACCEPT
-A DOCKER ! -i docker0 -o docker0 -j DROP
```

Four proxies, `-proto tcp` and `-proto udp` for each address family; `ss -lntup` shows UDP sockets as `UNCONN` because UDP has no connections to listen for. Each protocol has its own `DNAT` rule and its own `ACCEPT` rule. The `ACCEPT` rules appear newest first because they are inserted at the top of the chain, while the `DNAT` rules are appended in order. Removing the container removes its four proxies and its rules and leaves the other container's alone:

```console runnable
$ docker rm -f -v both >/dev/null; ps -eo args | grep -c '[d]ocker-proxy.*8081'; sudo iptables -t nat -S DOCKER
0
-N DOCKER
-A DOCKER -d 127.0.0.1/32 ! -i docker0 -p tcp -m tcp --dport 8082 -j DNAT --to-destination 172.17.0.2:80
```

A UDP service answering "pong" on port 53, published on 5353, asked from node2 and then from node1's loopback:

```console runnable
$ docker run -d --name dns -p 5353:53/udp alpine sh -c 'while true; do nc -lu -p 53 -w 1 -e echo pong; done' >/dev/null; sleep 1; ssh node2 'echo ping | nc -u -w 1 node1 5353'
pong
$ sudo conntrack -L -p udp --dport 5353 2>/dev/null
udp      17 27 src=172.19.0.4 dst=172.19.0.3 sport=34951 dport=5353 src=172.17.0.4 dst=172.19.0.4 sport=53 dport=34951 mark=0 use=1
$ echo ping | nc -u -w 1 127.0.0.1 5353; sudo conntrack -L -p udp 2>/dev/null | grep -E 'dport=(5353|53) '
pong
udp      17 25 src=172.19.0.4 dst=172.19.0.3 sport=34951 dport=5353 src=172.17.0.4 dst=172.19.0.4 sport=53 dport=34951 mark=0 use=1
udp      17 27 src=127.0.0.1 dst=127.0.0.1 sport=55705 dport=5353 src=127.0.0.1 dst=127.0.0.1 sport=5353 dport=55705 mark=0 use=1
udp      17 27 src=172.17.0.1 dst=172.17.0.4 sport=47566 dport=53 src=172.17.0.4 dst=172.17.0.1 sport=53 dport=47566 mark=0 use=1
udp      17 25 src=127.0.0.1 dst=127.0.0.11 sport=41282 dport=53 src=127.0.0.11 dst=127.0.0.1 sport=38491 dport=41282 mark=0 use=1
```

The UDP entries have no state, only a timeout. node2's request was DNATed (reply from `172.17.0.4:53`). node1's own `127.0.0.1` request went to the UDP proxy: one entry from `127.0.0.1` to `127.0.0.1:5353` with no translation, and one from the proxy at `172.17.0.1` to the container. The fourth line is node1's own DNS query to `127.0.0.11`, the outer Engine's DNS server, caught by the `grep` because its destination port is 53.

## Without the proxy

The daemon option `userland-proxy`, `true` by default, turns docker-proxy off. `jq '. + {...}'` merges the key into the existing file. The result goes to `/tmp/d.json` and is then moved over the original with `sudo`, because a shell redirection straight to `/etc/docker/daemon.json` would empty the file before jq read it, and `/etc/docker` is root's. `sudo sandbox-dockerd restart` restarts the Engine, and `sudo truncate -s 0 /var/log/dockerd.log` empties its log, which is root's, so what it logs next is easy to find:

```console runnable
$ jq '. + {"userland-proxy": false}' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart && cat /etc/docker/daemon.json
{
  "hosts": [
    "unix:///var/run/docker.sock"
  ],
  "registry-mirrors": [
    "http://mirror:5000"
  ],
  "userland-proxy": false
}
$ docker info -f '{{.ServerVersion}}'; sudo truncate -s 0 /var/log/dockerd.log; docker run -d --name web -p 8080:80 nginx:alpine; sleep 2; docker port web
29.8.1
b4fe99d7e8ddff62f482ed7b785291b2a91f1171ddca0311bd20041f2259a90c
80/tcp -> 0.0.0.0:8080
$ ps -eo pid,args | grep -c '[d]ocker-proxy'; ss -ltn | grep -c 8080
0
1
```

The container published only `0.0.0.0:8080`, no `[::]:8080`. No docker-proxy process, yet one socket is still listening on port 8080. It is the Engine's own:

```console runnable
$ jq '. + {"userland-proxy": false}' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart && sudo truncate -s 0 /var/log/dockerd.log
$ docker run -d --name web -p 8080:80 nginx:alpine >/dev/null; sudo ss -ltnp | grep 8080
LISTEN 0      4096         0.0.0.0:8080       0.0.0.0:*    users:(("dockerd",pid=65226,fd=32))
$ P=http.server; timeout 3 python3 -m $P 8080 2>&1 | tail -1
OSError: [Errno 98] Address in use
```

`dockerd` holds `0.0.0.0:8080`, and Python cannot bind the port: "Address in use". With the proxy off, `mapPorts` (quoted above) never reaches the part that starts a proxy and closes the socket, so the Engine keeps the socket, still with its drop-everything filter. It reserves the port and answers nothing; the packets are all rewritten before they could reach it. `sudo truncate -s 0 /var/log/dockerd.log` in the first command empties the Engine's log for the next section. The rules:

```console runnable
$ sudo iptables -t nat -S
-P PREROUTING ACCEPT
-P INPUT ACCEPT
-P OUTPUT ACCEPT
-P POSTROUTING ACCEPT
-N DOCKER
-N DOCKER_OUTPUT
-N DOCKER_POSTROUTING
-A PREROUTING -m addrtype --dst-type LOCAL -j DOCKER
-A OUTPUT -d 127.0.0.11/32 -j DOCKER_OUTPUT
-A OUTPUT -m addrtype --dst-type LOCAL -j DOCKER
-A POSTROUTING -o docker0 -m addrtype --src-type LOCAL -j MASQUERADE
-A POSTROUTING -s 172.17.0.0/16 ! -o docker0 -j MASQUERADE
-A POSTROUTING -d 127.0.0.11/32 -j DOCKER_POSTROUTING
-A POSTROUTING -s 172.17.0.2/32 -d 172.17.0.2/32 -p tcp -m tcp --dport 80 -j MASQUERADE
-A DOCKER -p tcp -m tcp --dport 8080 -j DNAT --to-destination 172.17.0.2:80
-A DOCKER_OUTPUT -d 127.0.0.11/32 -p tcp -m tcp --dport 53 -j DNAT --to-destination 127.0.0.11:37479
-A DOCKER_OUTPUT -d 127.0.0.11/32 -p udp -m udp --dport 53 -j DNAT --to-destination 127.0.0.11:38491
-A DOCKER_POSTROUTING -s 127.0.0.11/32 -p tcp -m tcp --sport 37479 -j SNAT --to-source :53
-A DOCKER_POSTROUTING -s 127.0.0.11/32 -p udp -m udp --sport 38491 -j SNAT --to-source :53
```

Four differences from the proxy version:

| Rule | With the proxy | Without |
| --- | --- | --- |
| `OUTPUT` jump | `! -d 127.0.0.0/8` | also for loopback destinations |
| `DNAT` | `! -i docker0` | from every interface, `docker0` included |
| `-A POSTROUTING -o docker0 -m addrtype --src-type LOCAL -j MASQUERADE` | absent | node1's own requests into `docker0` get docker0's address as source |
| `-A POSTROUTING -s 172.17.0.2/32 -d 172.17.0.2/32 -p tcp -m tcp --dport 80 -j MASQUERADE` | absent | a container that reaches itself through the published port is masqueraded |

The Engine calls this **hairpin mode**, and it is nothing more than `Hairpin: !config.EnableProxy` (from the source, `bridge_linux.go`, line 199). The `filter` and `raw` rules are the same as before:

```console runnable
$ sudo iptables -S DOCKER; sudo iptables -t raw -S PREROUTING
-N DOCKER
-A DOCKER -d 172.17.0.2/32 ! -i docker0 -o docker0 -p tcp -m tcp --dport 80 -j ACCEPT
-A DOCKER ! -i docker0 -o docker0 -j DROP
-P PREROUTING ACCEPT
-A PREROUTING -d 172.17.0.2/32 ! -i docker0 -j DROP
```

Two kernel settings change too. For the loopback, the kernel normally refuses to route a packet with a `127.x` address to another interface, so the Engine turns on `route_localnet` for `docker0` (and not for any other interface):

```console runnable
$ grep -h . /proc/sys/net/ipv4/conf/docker0/route_localnet /proc/sys/net/ipv4/conf/eth0/route_localnet
1
0
```

```go
func setupLoopbackAddressesRouting(config *networkConfiguration, i *bridgeInterface) error {
	sysPath := filepath.Join("/proc/sys/net/ipv4/conf", config.BridgeName, "route_localnet")
	ipv4LoRoutingData, err := os.ReadFile(sysPath)
	if err != nil {
		return fmt.Errorf("Cannot read IPv4 local routing setup: %v", err)
	}
	// Enable loopback addresses routing only if it isn't already enabled
	if ipv4LoRoutingData[0] != '1' {
		if err := os.WriteFile(sysPath, []byte{'1', '\n'}, 0o644); err != nil {
			return fmt.Errorf("Unable to enable local routing for hairpin mode: %v", err)
		}
	}
	return nil
}
```

For a container that reaches itself, the packet has to go out of the bridge port it came in through, which a Linux bridge refuses unless the port is in **hairpin** mode. The Engine sets that on each container's veth (from the source, `bridge_linux.go`, lines 1185–1190), readable in sysfs:

```console runnable
$ for v in /sys/class/net/veth*; do echo $v $(cat $v/brport/hairpin_mode); done
/sys/class/net/veth5fbea0b 1
```

`1` on web's veth. `bridge-nf-call-iptables`, seen earlier, makes bridged packets pass the `nat` rules at all; the Engine checks it whenever the proxy is off or `icc` is false (from the source, `bridge_linux.go`, line 853: `enableBrNfCallIptables := !config.EnableICC || !d.config.EnableProxy`). The six clients again:

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' localhost:8080; docker logs web 2>/dev/null | grep HTTP | tail -1 | cut -d' ' -f1; sudo conntrack -L -p tcp --dport 8080 2>/dev/null | grep 'src=127'
200
172.17.0.1
tcp      6 73 TIME_WAIT src=127.0.0.1 dst=127.0.0.1 sport=46210 dport=8080 src=127.0.0.1 dst=127.0.0.1 sport=8080 dport=46210 [ASSURED] mark=0 use=1
tcp      6 119 TIME_WAIT src=127.0.0.1 dst=127.0.0.1 sport=36388 dport=8080 src=172.17.0.2 dst=172.17.0.1 sport=80 dport=36388 [ASSURED] mark=0 use=1
$ curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 'http://[::1]:8080/'; echo exit $?
000
exit 7
$ curl -s -o /dev/null -w '%{http_code}\n' 172.19.0.3:8080; docker logs web 2>/dev/null | grep HTTP | tail -1 | cut -d' ' -f1
200
172.17.0.1
$ ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' node1:8080"; docker logs web 2>/dev/null | grep HTTP | tail -1 | cut -d' ' -f1
200
172.19.0.4
$ docker run -d --name same alpine sleep 600 >/dev/null; docker exec same wget -q -O /dev/null http://172.19.0.3:8080/ && echo fetched; docker logs web 2>/dev/null | grep HTTP | tail -1 | cut -d' ' -f1; sudo conntrack -L 2>/dev/null | grep 'src=172.17.0.3 '
fetched
172.17.0.3
tcp      6 119 TIME_WAIT src=172.17.0.3 dst=172.19.0.3 sport=38278 dport=8080 src=172.17.0.2 dst=172.17.0.3 sport=80 dport=38278 [ASSURED] mark=0 use=1
$ docker exec web wget -q -O /dev/null http://172.19.0.3:8080/ && echo fetched; docker logs web 2>/dev/null | grep HTTP | tail -1 | cut -d' ' -f1; sudo iptables -t nat -L POSTROUTING -v -n
fetched
172.17.0.1
Chain POSTROUTING (policy ACCEPT 0 packets, 0 bytes)
 pkts bytes target     prot opt in     out     source               destination
    2   120 MASQUERADE  all  --  *      docker0  0.0.0.0/0            0.0.0.0/0            ADDRTYPE match src-type LOCAL
    0     0 MASQUERADE  all  --  *      !docker0  172.17.0.0/16        0.0.0.0/0
  228 13610 DOCKER_POSTROUTING  all  --  *      *       0.0.0.0/0            127.0.0.11
    1    60 MASQUERADE  tcp  --  *      *       172.17.0.2           172.17.0.2           tcp dpt:80
```

(The first conntrack line is the old connection from the three-second test, still in `TIME_WAIT`.)

| Client | Path | nginx logs, no proxy | with the proxy |
| --- | --- | --- | --- |
| node2 | DNAT | `172.19.0.4` | `172.19.0.4` |
| node1, `127.0.0.1:8080` | DNAT in `OUTPUT`, then `MASQ LOCAL HOST` | `172.17.0.1` | `172.17.0.1` |
| node1, `[::1]:8080` | nothing: refused | none | `172.17.0.1` |
| node1, `172.19.0.3:8080` | DNAT, then `MASQ LOCAL HOST` | `172.17.0.1` | `172.19.0.3` |
| A container on the same bridge | DNAT, across the bridge | the client, `172.17.0.3` | `172.17.0.1` |
| The container itself | DNAT, then the hairpin `MASQUERADE` | `172.17.0.1` | `172.17.0.1` |

The same-bridge container is the one real gain: it now appears under its own address, and its conntrack entry has the translation (reply from `172.17.0.2` to `172.17.0.3`). The hairpin `MASQUERADE` counted one packet, web's SYN to itself, and the `MASQ LOCAL HOST` rule counted two, node1's two requests. The IPv6 loopback lost its port. The Engine logs why only when the binding asks for IPv6 explicitly:

```console runnable
$ docker run -d --name web6 -p '[::]:8081:80' nginx:alpine >/dev/null; docker port web6; echo exit $?; docker inspect -f '{{json .NetworkSettings.Ports}}' web6
exit 0
{"80/tcp":null}
$ grep 'Cannot map' /var/log/dockerd.log | sed 's/^.*level=/level=/'
level=info msg="Cannot map from IPv6 to an IPv4-only container because the userland proxy is disabled" eid=a1efa3129aab ep=web6 mapping="[::]:8081:80/tcp" net=bridge nid=6f061072843b
```

`docker port` printed nothing and `Ports` is `null`: the only binding asked for was IPv6, and an IPv4-only container can only be reached from IPv6 through the proxy. The log line is at level `info` (from the source, `port_mapping_linux.go`, `sortAndNormPBs`). A `127.0.0.1` binding works without the proxy, through `route_localnet`, with the same `raw` drop:

```console runnable
$ docker run -d --name lo -p 127.0.0.1:8082:80 nginx:alpine >/dev/null; sleep 2; curl -s -o /dev/null -w '%{http_code}\n' 127.0.0.1:8082; sudo iptables -t nat -S DOCKER | grep 8082; sudo iptables -t raw -S PREROUTING | grep 8082
200
-A DOCKER -d 127.0.0.1/32 -p tcp -m tcp --dport 8082 -j DNAT --to-destination 172.17.0.4:80
-A PREROUTING -d 127.0.0.1/32 ! -i lo -p tcp -m tcp --dport 8082 -j DROP
```

Stopping the container closes the Engine's socket:

```console runnable
$ docker stop web >/dev/null; ss -ltn | grep -c 8080
0
```

And the original configuration brings the proxies back. `route_localnet` stays `1` on `docker0`: the Engine only ever turns it on:

```console runnable
$ sudo sandbox-dockerd config-reset; cat /etc/docker/daemon.json; docker start web >/dev/null; ps -eo args | grep -c '[d]ocker-proxy'; grep -h . /proc/sys/net/ipv4/conf/docker0/route_localnet; sudo iptables -t nat -S OUTPUT
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
2
1
-P OUTPUT ACCEPT
-A OUTPUT -d 127.0.0.11/32 -j DOCKER_OUTPUT
-A OUTPUT ! -d 127.0.0.0/8 -m addrtype --dst-type LOCAL -j DOCKER
```

Which to choose: the proxy costs one process per binding and hides the client's address from containers on the same bridge; without it, those containers keep their addresses, nothing copies bytes in user space, and IPv6-to-IPv4 publishing is gone. The default stays on because it works on every host.

```task
id: no-proxy
title: Publishing without the proxy
goal: "Turn the userland proxy off in node1's Engine. Run **web** (nginx:alpine) publishing port 8080 to port 80. No docker-proxy process may run, and `curl localhost:8080` on node1 must still get a page."
hints:
  - "The option is `userland-proxy` in `/etc/docker/daemon.json`; merge it with `jq '. + {\"userland-proxy\": false}'` into `/tmp/d.json`, move that over the original with `sudo mv`, and `sudo sandbox-dockerd restart` applies it."
  - "`ps -o pid,args | grep '[d]ocker-proxy'` shows whether any proxy is left."
checks:
  - name: daemon.json turns the userland proxy off
    run: jq -r '."userland-proxy"' /etc/docker/daemon.json
    expect: "false"
  - name: web publishes port 8080
    run: docker port web 80/tcp | head -1
    match: '0\.0\.0\.0:8080'
  - name: No docker-proxy runs
    run: ps -o args | grep -c '^/usr/bin/[d]ocker-proxy'
    expect: "0"
  - name: localhost:8080 answers on node1
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 localhost:8080
    expect: "200"
    within: 10
solution: |
  jq '. + {"userland-proxy": false}' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json
  sudo sandbox-dockerd restart
  docker run -d --name web -p 8080:80 nginx:alpine
```

```quiz
id: ss-without-proxy
question: "With `\"userland-proxy\": false`, a container publishes `-p 8080:80`. What does `ss -ltnp` on the host show for port 8080?"
options:
  - text: "A socket owned by dockerd, which holds the port but never answers"
    correct: true
  - text: "Nothing: the port exists only as NAT rules"
    why: "The Engine keeps the socket it bound when it allocated the port, so no other program can take it."
  - text: "A docker-proxy socket, as with the default setting"
    why: "No docker-proxy runs with the option off."
  - text: "nginx's socket, because the container's port is now the host's"
    why: "nginx listens inside the container's network namespace, which ss on the host does not list."
explain: "`ss` finds published ports either way, but the owner changes: docker-proxy with the proxy on, dockerd with it off."
```

## Outgoing traffic: masquerade or SNAT

Publishing is about incoming connections. The same `nat` table decides the source address of containers' outgoing ones, through the `MASQUERADE` rule every network gets. For the next steps node2 runs a small web server on port 8000 whose log shows each client's address. From a container on the default bridge:

```console runnable
$ docker run --rm alpine wget -q -O /dev/null http://172.19.0.4:8000/ && echo fetched; ssh node2 'tail -1 /tmp/h.log'
fetched
172.19.0.3 - - [30/Sep/2026 23:33:09] "GET / HTTP/1.1" 200 -
```

node2 saw `172.19.0.3`, node1's address: `MASQUERADE` rewrote the source to the address of the interface the packet left through, `eth0`. The network option `com.docker.network.bridge.enable_ip_masquerade=false` turns that off for one user-defined network:

```console runnable
$ docker network create -o com.docker.network.bridge.enable_ip_masquerade=false --subnet 10.60.0.0/24 nomasq >/dev/null; docker network inspect -f '{{json .Options}}' nomasq; sudo iptables -t nat -S POSTROUTING | grep -E '10.60|MASQ'
{"com.docker.network.bridge.enable_ip_masquerade":"false"}
-A POSTROUTING -s 172.17.0.0/16 ! -o docker0 -j MASQUERADE
$ docker run --rm --network nomasq alpine wget -q -T 3 -O /dev/null http://172.19.0.4:8000/; echo exit $?
wget: download timed out
exit 1
```

No rule for `10.60.0.0/24` (the `grep` found only the default bridge's), and the download timed out: node2 got a request from `10.60.0.2`, an address it has no route to, and its reply went to its default gateway instead. Give node2 a route to the network through node1 and try again:

```console runnable
$ ssh node2 'sudo ip route add 10.60.0.0/24 via 172.19.0.3'; docker run -d --name nm --network nomasq alpine sleep 600 >/dev/null; docker exec nm wget -q -T 3 -O /dev/null http://172.19.0.4:8000/; echo exit $?; sudo iptables -t raw -L PREROUTING -v -n | grep 10.60
wget: download timed out
exit 1
    4   240 DROP       all  --  !br-5efdd72a3a59 *       0.0.0.0/0            10.60.0.2
$ ssh node2 'tail -2 /tmp/h.log'
$ sudo conntrack -L -p tcp --dport 8000 2>/dev/null | grep 10.60
tcp      6 116 SYN_SENT src=10.60.0.2 dst=172.19.0.4 sport=58706 dport=8000 [UNREPLIED] src=172.19.0.4 dst=10.60.0.2 sport=8000 dport=58706 mark=0 use=1
```

Still a timeout, and node2's web server logged nothing because no connection completed. The conntrack entry is stuck in `SYN_SENT` and `[UNREPLIED]`: node2's answers did come back to node1, and `raw PREROUTING` dropped them, 4 packets, with the rule that drops packets addressed to a container from outside its bridge. That rule cannot tell a reply from a new connection: it runs before connection tracking. So in the default `nat` gateway mode, a network without masquerading can send but never hear back. The option works with the gateway modes that remove that rule, `nat-unprotected` and `routed`, both shown below:

```console runnable
$ docker network create -o com.docker.network.bridge.gateway_mode_ipv4=nat-unprotected -o com.docker.network.bridge.enable_ip_masquerade=false --subnet 10.75.0.0/24 unmasq >/dev/null; ssh node2 'sudo ip route add 10.75.0.0/24 via 172.19.0.3'; docker run --rm --network unmasq alpine wget -q -T 3 -O /dev/null http://172.19.0.4:8000/ && echo fetched; ssh node2 'tail -1 /tmp/h.log'
fetched
10.75.0.2 - - [30/Sep/2026 23:34:24] "GET / HTTP/1.1" 200 -
```

With `nat-unprotected`, the same request completed and node2 logged the container's own address, `10.75.0.2`.

To choose the source address instead of letting `MASQUERADE` pick the outgoing interface's, set `com.docker.network.host_ipv4` (or `host_ipv6`). node1 gets a second address on its LAN, `172.19.0.50`, for this:

```console runnable
$ sudo ip addr add 172.19.0.50/16 dev eth0; docker network create -o com.docker.network.host_ipv4=172.19.0.50 --subnet 10.61.0.0/24 snat >/dev/null; sudo iptables -t nat -S POSTROUTING | grep 10.61
-A POSTROUTING -s 10.61.0.0/24 ! -o br-f92ca9795335 -j SNAT --to-source 172.19.0.50
$ docker run --rm --network snat alpine wget -q -O /dev/null http://172.19.0.4:8000/ && echo fetched; ssh node2 'tail -1 /tmp/h.log'
fetched
172.19.0.50 - - [30/Sep/2026 23:33:09] "GET / HTTP/1.1" 200 -
```

The rule is `SNAT --to-source 172.19.0.50` in place of `MASQUERADE`, and node2 logged `172.19.0.50`. The choice between the two is in `setupNonInternalNetworkRules` (from the source, `iptabler/network.go`), which also shows why the docs say "the `com.docker.network.bridge.enable_ip_masquerade` option must be `true`, the default, for these options to have any effect" (from the docs): the rule is only written `if n.config.Masquerade`:

```go
	var natArgs, hpNatArgs []string
	if config.HostIP.IsValid() {
		// The user wants IPv4/IPv6 SNAT with the given address.
		hostAddr := config.HostIP.String()
		natArgs = []string{"-s", config.Prefix.String(), "!", "-o", n.config.IfName, "-j", "SNAT", "--to-source", hostAddr}
		hpNatArgs = []string{"-m", "addrtype", "--src-type", "LOCAL", "-o", n.config.IfName, "-j", "SNAT", "--to-source", hostAddr}
	} else {
		// Use MASQUERADE, which picks the src-ip based on next-hop from the route table
		natArgs = []string{"-s", config.Prefix.String(), "!", "-o", n.config.IfName, "-j", "MASQUERADE"}
		hpNatArgs = []string{"-m", "addrtype", "--src-type", "LOCAL", "-o", n.config.IfName, "-j", "MASQUERADE"}
	}
	natRule := iptables.Rule{IPVer: ipVer, Table: iptables.Nat, Chain: "POSTROUTING", Args: natArgs}
	hpNatRule := iptables.Rule{IPVer: ipVer, Table: iptables.Nat, Chain: "POSTROUTING", Args: hpNatArgs}

	// Set NAT.
	nat := !config.Routed
	if n.config.Masquerade {
		if nat {
			if err := programChainRule(natRule, "NAT", enable); err != nil {
				return err
			}
		}
	}

	// In hairpin mode, masquerade traffic from localhost. If hairpin is disabled or if we're tearing down
	// that bridge, make sure the iptables rule isn't lying around.
	if err := programChainRule(hpNatRule, "MASQ LOCAL HOST", enable && n.ipt.config.Hairpin); err != nil {
		return err
	}
```

```console runnable
$ docker network create -o com.docker.network.host_ipv4=172.19.0.50 -o com.docker.network.bridge.enable_ip_masquerade=false --subnet 10.62.0.0/24 both >/dev/null; sudo iptables -t nat -S POSTROUTING | grep -c 10.62
0
```

`0` rules for `10.62.0.0/24`: with masquerading off, `host_ipv4` was accepted and ignored.

```command
id: snat-network
question: "Create a bridge network **egress** whose containers' outgoing IPv4 packets leave with source address `192.0.2.10`."
accept:
  - docker network create -o com.docker.network.host_ipv4=192.0.2.10 egress
  - docker network create --opt com.docker.network.host_ipv4=192.0.2.10 egress
  - docker network create egress -o com.docker.network.host_ipv4=192.0.2.10
pattern: '^docker network create( -d bridge| --driver[ =]bridge)? ((-o|--opt)[ =]com\.docker\.network\.host_ipv4=192\.0\.2\.10 egress|egress (-o|--opt)[ =]com\.docker\.network\.host_ipv4=192\.0\.2\.10)$'
placeholder: docker network create …
```

## Direct routing

Machines on the LAN normally reach containers only through published ports on the host's addresses. Nothing stops them from sending packets to a container's own address, if they have a route through the host; the `raw` rule is what drops them. A user-defined network, `natnet`, with one published and one unpublished container, and node2 given a route to it:

```console runnable
$ ssh node2 ip route
default via 172.19.0.1 dev eth0
172.17.0.0/16 dev docker0 proto kernel scope link src 172.17.0.1 linkdown
172.19.0.0/16 dev eth0 proto kernel scope link src 172.19.0.4
$ docker network create --subnet 10.77.0.0/24 natnet >/dev/null; docker run -d --name web --network natnet -p 8094:80 nginx:alpine >/dev/null; docker run -d --name quiet --network natnet nginx:alpine >/dev/null; ssh node2 'sudo ip route add 10.77.0.0/24 via 172.19.0.3; for a in 10.77.0.2 10.77.0.3 node1:8094; do curl -s -o /dev/null -w "%{http_code} $a\n" --max-time 3 $a; done'
000 10.77.0.2
000 10.77.0.3
200 node1:8094
$ sudo iptables -t raw -L PREROUTING -v -n | grep 10.77
    3   180 DROP       all  --  !br-9da3da6d36ed *       0.0.0.0/0            10.77.0.2
    3   180 DROP       all  --  !br-9da3da6d36ed *       0.0.0.0/0            10.77.0.3
```

(node2's own `docker0` owns `172.17.0.0/16` there, which is why this uses a `10.77.0.0/24` network and not node1's default bridge.) Both container addresses timed out, each after 3 SYNs that `raw PREROUTING` dropped; the published port through node1's address worked. Containers on other networks of the same node are refused the same way, since their packets come in through another bridge:

```console runnable
$ docker run --rm --network other alpine wget -q -T 3 -O /dev/null http://172.17.0.2/; echo exit $?
wget: download timed out
exit 1
$ sudo iptables -t raw -L PREROUTING -v -n
Chain PREROUTING (policy ACCEPT 15842 packets, 32M bytes)
 pkts bytes target     prot opt in     out     source               destination
    3   180 DROP       all  --  !docker0 *       0.0.0.0/0            172.17.0.2
    0     0 DROP       all  --  !docker0 *       0.0.0.0/0            172.17.0.3
```

Three ways to let direct packets in, from the widest to the narrowest.

**`allow-direct-routing`**, a daemon option, removes the `raw` rules for every network:

```console runnable
$ jq '. + {"allow-direct-routing": true}' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart && docker start web quiet >/dev/null && sudo iptables -t raw -S PREROUTING
-P PREROUTING ACCEPT
$ ssh node2 'for a in 10.77.0.2 10.77.0.3; do curl -s -o /dev/null -w "%{http_code} $a\n" --max-time 3 $a; done'
200 10.77.0.2
000 10.77.0.3
$ docker run --rm --network other alpine sh -c 'wget -q -T 3 -O /dev/null http://10.77.0.2/ && echo fetched 10.77.0.2; wget -q -T 3 -O /dev/null http://10.77.0.3/; echo exit $?'
fetched 10.77.0.2
wget: download timed out
exit 1
```

`raw PREROUTING` is empty after the restart. node2 reached the published container at its own address, `10.77.0.2`, and so did a container on another network. The unpublished container stays closed to both: the `filter` rules still accept only published container ports and drop the rest. `docker info` does not show the option. The docs describe it as "To allow direct access to any published port, on any container, in any Linux bridge network" (from the docs). The next step removes it again.

**`com.docker.network.bridge.trusted_host_interfaces`**, a network option, lets direct packets in through the interfaces it names, separated by colons. The docs' example uses `vxlan.1:eth3`; node1's LAN is `eth0`:

```console runnable
$ docker network create -o com.docker.network.bridge.trusted_host_interfaces=eth0:vxlan.1 --subnet 10.74.0.0/24 trusted >/dev/null; docker run -d --name tweb --network trusted -p 8093:80 nginx:alpine >/dev/null; docker run -d --name tquiet --network trusted nginx:alpine >/dev/null; sudo iptables -t raw -S PREROUTING | grep 10.74
-A PREROUTING -d 10.74.0.2/32 -i eth0 -j ACCEPT
-A PREROUTING -d 10.74.0.2/32 -i vxlan.1 -j ACCEPT
-A PREROUTING -d 10.74.0.2/32 ! -i br-f0300e6006af -j DROP
-A PREROUTING -d 10.74.0.3/32 -i eth0 -j ACCEPT
-A PREROUTING -d 10.74.0.3/32 -i vxlan.1 -j ACCEPT
-A PREROUTING -d 10.74.0.3/32 ! -i br-f0300e6006af -j DROP
$ ssh node2 'sudo ip route add 10.74.0.0/24 via 172.19.0.3; for a in 10.74.0.2 10.74.0.3; do curl -s -o /dev/null -w "%{http_code} $a\n" --max-time 3 $a; done'
200 10.74.0.2
000 10.74.0.3
$ docker network inspect -f '{{json .Options}}' trusted
{"com.docker.network.bridge.trusted_host_interfaces":"eth0:vxlan.1"}
default via 172.19.0.1 dev eth0
172.19.0.0/16 dev eth0 proto kernel scope link src 172.19.0.4
```

Each container gets one `ACCEPT` per trusted interface, before its `DROP`, and `vxlan.1` is accepted although node1 has no such interface: the rules only compare names. node2, whose packets come in through `eth0`, reached the published container directly and not the unpublished one.

**Gateway modes**, next, change a whole network.

## Gateway modes

The bridge driver options `com.docker.network.bridge.gateway_mode_ipv4` and `gateway_mode_ipv6` set how a network meets the outside, separately for each address family. The values:

| Mode | NAT for outgoing | DNAT for `-p` | Direct access from outside |
| --- | --- | --- | --- |
| `nat` (the default) | yes | yes | dropped in `raw` |
| `nat-unprotected` | yes | yes | every port, published or not |
| `routed` | no | no: containers keep their addresses, `-p` opens only the container port | published container ports only |
| `isolated` | no | no | no, and the bridge gets no address. Only with `--internal` |

A mode the driver does not know, and `isolated` without `--internal`, are refused when the network is created:

```console runnable
$ docker network create -o com.docker.network.bridge.gateway_mode_ipv4=bogus bog; echo exit $?
Error response from daemon: failed to parse com.docker.network.bridge.gateway_mode_ipv4 value: bogus (unknown gateway mode bogus)
exit 1
$ docker network create -o com.docker.network.bridge.gateway_mode_ipv4=isolated iso; echo exit $?
Error response from daemon: gateway mode 'isolated' can only be used for an internal network
exit 1
```

### nat-unprotected

```console runnable
$ docker network create -o com.docker.network.bridge.gateway_mode_ipv4=nat-unprotected --subnet 10.71.0.0/24 unprot >/dev/null; docker run -d --name uweb --network unprot -p 8091:80 nginx:alpine >/dev/null; docker run -d --name uquiet --network unprot nginx:alpine >/dev/null; b=br-$(docker network inspect -f '{{printf "%.12s" .Id}}' unprot); sudo iptables -S | grep $b; sudo iptables -t raw -S | grep -c 10.71; sudo iptables -t nat -S | grep 10.71
-A DOCKER ! -i br-66ba6543b1a2 -o br-66ba6543b1a2 -j ACCEPT
-A DOCKER-BRIDGE -o br-66ba6543b1a2 -j DOCKER
-A DOCKER-CT -o br-66ba6543b1a2 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
-A DOCKER-FORWARD -i br-66ba6543b1a2 -j ACCEPT
0
-A POSTROUTING -s 10.71.0.0/24 ! -o br-66ba6543b1a2 -j MASQUERADE
-A DOCKER ! -i br-66ba6543b1a2 -p tcp -m tcp --dport 8091 -j DNAT --to-destination 10.71.0.2:80
$ ssh node2 'sudo ip route add 10.71.0.0/24 via 172.19.0.3; for a in 10.71.0.2 10.71.0.3 node1:8091; do curl -s -o /dev/null -w "%{http_code} $a\n" --max-time 3 $a; done'
200 10.71.0.2
200 10.71.0.3
200 node1:8091
$ docker run --rm --network other alpine wget -q -T 3 -O /dev/null http://10.71.0.3/; echo exit $?
exit 0
```

No `raw` rules (`0`), the usual `MASQUERADE` and `DNAT`, and in `filter` the chain ends with `ACCEPT` for the bridge instead of `DROP`: `setDefaultForwardRule` with `unprotected` true, quoted earlier. node2 reached both containers at their own addresses, published or not, and the host port still works. So did a container on another network, reaching the unpublished `10.71.0.3` directly. The docs say "In `nat` and `nat-unprotected` modes, containers in other bridge networks can only access published ports via the host addresses they are published to. Direct routing from other networks is not allowed" (from the docs); on Docker 29.8.1, for `nat-unprotected`, the capture shows otherwise. The docs call the mode "included for compatibility with legacy default behaviour" (from the docs).

### routed

```console runnable
$ sudo truncate -s 0 /var/log/dockerd.log; docker network create -o com.docker.network.bridge.gateway_mode_ipv4=routed --subnet 10.72.0.0/24 direct >/dev/null; docker run -d --name rweb --network direct -p 8092:80 nginx:alpine >/dev/null; docker run -d --name rquiet --network direct nginx:alpine >/dev/null; docker port rweb; docker inspect -f '{{json .NetworkSettings.Ports}}' rweb
80/tcp -> 0.0.0.0:
80/tcp -> [::]:8092
{"80/tcp":[{"HostIp":"::","HostPort":"8092"},{"HostIp":"0.0.0.0","HostPort":""}]}
$ sudo truncate -s 0 /var/log/dockerd.log; docker network create -o com.docker.network.bridge.gateway_mode_ipv4=routed --subnet 10.72.0.0/24 direct >/dev/null; docker run -d --name rweb --network direct -p 8092:80 nginx:alpine >/dev/null; docker run -d --name rpin --network direct -p 172.19.0.3:8095:80 nginx:alpine >/dev/null; sleep 1; docker port rweb; docker port rpin
80/tcp -> 0.0.0.0:
80/tcp -> [::]:8092
80/tcp -> 0.0.0.0:
$ grep 'NAT is disabled' /var/log/dockerd.log | sed 's/^.*level=/level=/'
level=info msg="Host port ignored, because NAT is disabled" eid=a64fc1dafd31 ep=rweb mapping="0.0.0.0:8092:10.72.0.2:80/tcp" net=direct nid=5061ce566594
level=info msg="Using address 0.0.0.0 because NAT is disabled" eid=0bcc1c96af0a ep=rpin mapping="172.19.0.3:8095:80/tcp" net=direct nid=5061ce566594
level=info msg="Host port ignored, because NAT is disabled" eid=0bcc1c96af0a ep=rpin mapping="0.0.0.0:8095:10.72.0.3:80/tcp" net=direct nid=5061ce566594
```

With `routed` for IPv4, `-p 8092:80` published the container's port 80 with no host port: `docker port` prints `0.0.0.0:` with nothing after the colon, and `Ports` has `"HostPort":""` for IPv4. The Engine logs it at level `info`, and a host address in `-p` is dropped the same way ("Using address 0.0.0.0 because NAT is disabled"). The docs say "a warning message will be logged" (from the docs); the level is `info`. The routed port mapper, whole (from the source, `portmappers/routed/mapper_linux.go`):

```go
// MapPorts returns a PortBinding for every PortBindingReq received, with Forwarding enabled for each. If a HostPort is
// specified, it's logged and ignored.
func (pm PortMapper) MapPorts(ctx context.Context, reqs []portmapperapi.PortBindingReq) ([]portmapperapi.PortBinding, error) {
	if len(reqs) == 0 {
		return nil, nil
	}

	res := make([]portmapperapi.PortBinding, 0, len(reqs))
	for _, c := range reqs {
		pb := portmapperapi.PortBinding{
			PortBinding: c.Copy(),
			Forwarding:  true,
		}
		if pb.HostPort != 0 || pb.HostPortEnd != 0 {
			log.G(ctx).WithFields(log.Fields{"mapping": pb}).Infof(
				"Host port ignored, because NAT is disabled")
			pb.HostPort = 0
			pb.HostPortEnd = 0
		}
		res = append(res, pb)
	}

	return res, nil
}

func (pm PortMapper) UnmapPorts(_ context.Context, _ []portmapperapi.PortBinding) error {
	return nil
}
```

The IPv6 binding, `[::]:8092`, is not routed at all. The network has no IPv6, so its IPv6 gateway mode never applies, and like any IPv4-only container's IPv6 binding it is docker-proxy's:

```console runnable
$ sudo ss -ltnp | grep -E '809[25]'; curl -s -o /dev/null -w '%{http_code}\n' 'http://[::1]:8092/'
LISTEN 0      4096            [::]:8092          [::]:*    users:(("docker-proxy",pid=70218,fd=8))
200
```

The rules:

```console runnable
$ b=br-$(docker network inspect -f '{{printf "%.12s" .Id}}' direct); sudo iptables -S | grep $b; sudo iptables -t raw -S | grep -c 10.72; sudo iptables -t nat -S | grep -c 10.72
-A DOCKER -d 10.72.0.2/32 ! -i br-615d1ea5f716 -o br-615d1ea5f716 -p tcp -m tcp --dport 80 -j ACCEPT
-A DOCKER -o br-615d1ea5f716 -p icmp -j ACCEPT
-A DOCKER ! -i br-615d1ea5f716 -o br-615d1ea5f716 -j DROP
-A DOCKER-BRIDGE -o br-615d1ea5f716 -j DOCKER
-A DOCKER-CT -o br-615d1ea5f716 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
-A DOCKER-FORWARD -i br-615d1ea5f716 -j ACCEPT
0
0
```

No `nat` rules for `10.72.0.0/24` and no `raw` rules (`0` and `0`). In `filter`: `ACCEPT` for rweb's published port 80, `ACCEPT` for ICMP to any container on the network, and the `DROP` for the rest. From node2, with a route:

```console runnable
$ ssh node2 'sudo ip route add 10.72.0.0/24 via 172.19.0.3; for a in 10.72.0.2 10.72.0.3 node1:8092; do curl -s -o /dev/null -w "%{http_code} $a\n" --max-time 3 $a; done; ping -c1 -W2 10.72.0.3 | grep from'
200 10.72.0.2
000 10.72.0.3
000 node1:8092
64 bytes from 10.72.0.3: icmp_seq=1 ttl=63 time=1.602 ms
$ docker logs rweb 2>/dev/null | grep HTTP | cut -d' ' -f1
172.19.0.4
```

rweb answered at its own address, rquiet (nothing published) did not, node1's port 8092 is closed over IPv4, and `ping` reached rquiet, thanks to the ICMP rule. rweb logged node2's own address. Outgoing traffic keeps the container's address too:

```console runnable
$ docker exec rquiet wget -q -O /dev/null http://172.19.0.4:8000/ && echo fetched; ssh node2 'tail -1 /tmp/h.log'
fetched
10.72.0.3 - - [30/Sep/2026 23:34:20] "GET / HTTP/1.1" 200 -
```

node2 logged `10.72.0.3`: no masquerading. That is the point of the mode, and also its requirement: every machine that talks to these containers needs a route back to `10.72.0.0/24` through the host. Containers on other networks of the same node reach published ports directly, and only those:

```console runnable
$ docker run --rm --network other alpine sh -c 'wget -q -T 3 -O /dev/null http://10.72.0.2/ && echo fetched 10.72.0.2; wget -q -T 3 -O /dev/null http://10.72.0.3/; echo exit $?'
fetched 10.72.0.2
wget: download timed out
exit 1
```

### isolated

```console runnable
$ docker network create --internal -o com.docker.network.bridge.gateway_mode_ipv4=isolated --subnet 10.73.0.0/24 iso >/dev/null; docker network create --internal --subnet 10.76.0.0/24 int >/dev/null; for n in iso int; do ip -4 addr show br-$(docker network inspect -f '{{printf "%.12s" .Id}}' $n) | grep -E 'br-|inet'; done
739: br-4b76189d299f: <NO-CARRIER,BROADCAST,MULTICAST,UP> mtu 1500 qdisc noqueue state DOWN group default
    inet 10.76.0.1/24 brd 10.76.0.255 scope global br-4b76189d299f
$ docker network inspect -f '{{json .IPAM.Config}}' iso int
[{"Subnet":"10.73.0.0/24"}]
[{"Subnet":"10.76.0.0/24","Gateway":"10.76.0.1"}]
$ docker run -d --name iweb --network iso nginx:alpine >/dev/null; docker run -d --name intweb --network int nginx:alpine >/dev/null; sleep 1; docker inspect -f '{{.Name}} {{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' iweb intweb; for a in 10.73.0.2 10.76.0.2; do curl -s -o /dev/null -w "%{http_code} $a\n" --max-time 3 $a; done
/iweb 10.73.0.1
/intweb 10.76.0.2
000 10.73.0.2
200 10.76.0.2
$ docker exec iweb ip route; docker exec intweb ip route
10.73.0.0/24 dev eth0 scope link  src 10.73.0.1
10.76.0.0/24 dev eth0 scope link  src 10.76.0.2
```

Two internal networks, `iso` with `isolated` and `int` without. `int`'s bridge has `10.76.0.1` and its IPAM configuration has a `Gateway`; `iso`'s bridge has no IPv4 address at all (`grep` printed nothing for it) and no gateway. Without a gateway to reserve, the first address, `10.73.0.1`, went to the first container. node1 reaches the container on `int` (`200`) and not the one on `iso` (`000`): with no address on the bridge, the host has no route into the network, and containers there have nothing on the host to talk to. The docs: "No address is assigned to the bridge when the network is created with gateway mode `isolated`" (from the docs).

```quiz
id: routed-port
question: "On an IPv4-only network with `gateway_mode_ipv4=routed`, a container runs with `-p 8081:80`. How does a machine on the LAN, with a route to the network through the host, reach its web server over IPv4?"
options:
  - text: "At the container's own address, port 80"
    correct: true
  - text: "At the host's address, port 8081"
    why: "Routed mode writes no DNAT rule, and the Engine logs \"Host port ignored, because NAT is disabled\"."
  - text: "At the container's own address, port 8081"
    why: "The host port is ignored; the container port is what the filter rule opens."
  - text: "Not at all: routed networks cannot publish ports"
    why: "Publishing opens the container port in the filter rules; without it, direct access would be dropped."
explain: "Routed mode keeps the filtering and drops the address translation. The host port still shows up for IPv6, where docker-proxy serves it on the host's IPv6 addresses."
```

```quiz
id: masq-off
question: "A network is created with `-o com.docker.network.bridge.enable_ip_masquerade=false` and the default gateway mode. The LAN router has a route to the network through the host. Can a container on it download from a LAN server?"
options:
  - text: "No: the server's replies are addressed to the container, and raw PREROUTING drops them before connection tracking can match them"
    correct: true
  - text: "Yes: the route lets the replies come back"
    why: "They do come back, and the direct-access rule drops them: 4 packets counted in the capture."
  - text: "No: the container has no default route"
    why: "It has one, via the bridge; the request left and reached the server."
  - text: "Yes, but the server sees the host's address"
    why: "Nothing rewrites the source with masquerading off."
explain: "Use gateway_mode_ipv4=routed (or nat-unprotected) for a network whose containers keep their own addresses."
```

```task
id: routed
title: Reach a container with no NAT
goal: "On node1, create network **direct** with the routed IPv4 gateway mode and subnet `10.50.0.0/24`. Run **app** (nginx:alpine) on it with container port 80 published, at `10.50.0.2`. Give node2 a route so that `curl 10.50.0.2` there reaches app directly."
hints:
  - "The option is `-o com.docker.network.bridge.gateway_mode_ipv4=routed`."
  - "`getent hosts node1` gives node1's address; node2 needs `ip route add 10.50.0.0/24 via <that address>`."
  - "`ssh node2 <command>` runs a command there, or use node2's terminal."
setup: |
  ssh node2 sudo ip route del 10.50.0.0/24 2>/dev/null
  true
checks:
  - name: direct uses the routed gateway mode
    run: docker network inspect direct -f '{{index .Options "com.docker.network.bridge.gateway_mode_ipv4"}}'
    expect: routed
  - name: app has 10.50.0.2 on direct
    run: docker inspect -f '{{.NetworkSettings.Networks.direct.IPAddress}}' app
    expect: 10.50.0.2
  - name: node2 reaches app at 10.50.0.2
    node: 2
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 10.50.0.2
    expect: "200"
    within: 10
  - name: app sees node2's own address, so nothing was translated
    run: ssh node2 curl -s -o /dev/null --max-time 3 10.50.0.2; [ "$(docker logs app 2>/dev/null | tail -1 | cut -d' ' -f1)" = "$(getent hosts node2 | cut -d' ' -f1)" ] && echo untranslated
    expect: untranslated
solution: |
  docker network create -o com.docker.network.bridge.gateway_mode_ipv4=routed --subnet 10.50.0.0/24 direct
  docker run -d --name app --network direct -p 80 nginx:alpine
  ssh node2 sudo ip route add 10.50.0.0/24 via $(getent hosts node1 | cut -d' ' -f1)
```

```task
id: trusted-lan
title: Direct access through one interface
goal: "On node1, create network **lan** with subnet `10.74.0.0/24`, in the default nat gateway mode, whose containers can be reached directly through node1's `eth0`. Run **site** (nginx:alpine) on it with container port 80 published, and **db** (nginx:alpine) with nothing published. Give node2 a route to the network: node2 must reach site at its own address, and must not reach db."
hints:
  - "The network option is `com.docker.network.bridge.trusted_host_interfaces`."
  - "`iptables -t raw -S PREROUTING` shows an ACCEPT rule per container and trusted interface, before the DROP."
  - "node2 needs `ip route add 10.74.0.0/24 via <node1's address>`."
setup: |
  ssh node2 sudo ip route del 10.74.0.0/24 2>/dev/null
  true
checks:
  - name: lan trusts eth0
    run: docker network inspect lan -f '{{index .Options "com.docker.network.bridge.trusted_host_interfaces"}}'
    match: '(.*:)?eth0(:.*)?'
  - name: lan keeps the nat gateway mode
    run: docker network inspect lan -f '{{with index .Options "com.docker.network.bridge.gateway_mode_ipv4"}}{{.}}{{else}}nat{{end}}'
    expect: nat
  - name: site publishes port 80
    run: docker inspect -f '{{json .HostConfig.PortBindings}}' site
    match: '.*"80/tcp".*'
  - name: node2 reaches site at its own address
    run: ip=$(docker inspect -f '{{.NetworkSettings.Networks.lan.IPAddress}}' site) && [ -n "$ip" ] && ssh node2 curl -s -o /dev/null -w '%{http_code}' --max-time 3 "$ip"
    expect: "200"
    within: 10
  - name: node2 does not reach db
    run: ip=$(docker inspect -f '{{.NetworkSettings.Networks.lan.IPAddress}}' db) && [ -n "$ip" ] && ssh node2 curl -s -o /dev/null -w '%{http_code}' --max-time 3 "$ip"
    expect: "000"
solution: |
  docker network create -o com.docker.network.bridge.trusted_host_interfaces=eth0 --subnet 10.74.0.0/24 lan
  docker run -d --name site --network lan -p 80 nginx:alpine
  docker run -d --name db --network lan nginx:alpine
  ssh node2 sudo ip route add 10.74.0.0/24 via $(getent hosts node1 | cut -d' ' -f1)
```

## The default bind address

A `-p` without a host address uses the network's default binding address, `0.0.0.0` unless set otherwise. `com.docker.network.bridge.host_binding_ipv4` sets it per network:

```console runnable
$ docker network create -o com.docker.network.bridge.host_binding_ipv4=127.0.0.1 --subnet 10.63.0.0/24 localonly >/dev/null; docker run -d --name lweb --network localonly -p 8085:80 nginx:alpine >/dev/null; docker port lweb; sudo iptables -t nat -S DOCKER | grep 8085
80/tcp -> 127.0.0.1:8085
-A DOCKER -d 127.0.0.1/32 ! -i br-4bed37b797a0 -p tcp -m tcp --dport 8085 -j DNAT --to-destination 10.63.0.2:80
```

`docker port` and the `DNAT` rule's `-d 127.0.0.1/32` show the port bound to the loopback, as if `-p 127.0.0.1:8085:80` had been typed. "Despite the option name, it is possible to specify an IPv6 address" (from the docs):

```console runnable
$ docker network create -o com.docker.network.bridge.host_binding_ipv4=:: --subnet 10.64.0.0/24 v6bind >/dev/null; docker run -d --name v6web --network v6bind -p 8086:80 nginx:alpine >/dev/null; sleep 2; docker port v6web; curl -s -o /dev/null -w '%{http_code}\n' 127.0.0.1:8086; curl -s -o /dev/null -w '%{http_code}\n' 'http://[::1]:8086/'
80/tcp -> [::]:8086
000
200
$ docker run -d --name v6web2 --network v6bind -p 0.0.0.0:8087:80 nginx:alpine >/dev/null; docker port v6web2
80/tcp -> 0.0.0.0:8087
```

With `::` the binding became IPv6 only, `[::]:8086`: IPv4's `127.0.0.1` was refused and IPv6's `[::1]` answered. That is the difference the docs point out: "Setting the default binding address to `::` means port bindings with no host address specified will work for any IPv6 address on the host. But, `0.0.0.0` means any IPv4 or IPv6 address" (from the docs). An explicit address in `-p` still wins (`0.0.0.0:8087`). For every new user-defined bridge network at once, put the option in the daemon's `default-network-opts`:

```console runnable
$ jq 'del(."allow-direct-routing") + {"default-network-opts": {"bridge": {"com.docker.network.bridge.host_binding_ipv4": "127.0.0.1"}}}' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart && cat /etc/docker/daemon.json
{
  "hosts": [
    "unix:///var/run/docker.sock"
  ],
  "registry-mirrors": [
    "http://mirror:5000"
  ],
  "default-network-opts": {
    "bridge": {
      "com.docker.network.bridge.host_binding_ipv4": "127.0.0.1"
    }
  }
}
$ docker network create dflt >/dev/null; docker network inspect -f '{{json .Options}}' dflt; docker run -d --name dweb --network dflt -p 8096:80 nginx:alpine >/dev/null; docker port dweb
{"com.docker.network.bridge.host_binding_ipv4":"127.0.0.1"}
80/tcp -> 127.0.0.1:8096
$ docker run -d --name bweb -p 8097:80 nginx:alpine >/dev/null; docker port bweb; docker network inspect -f '{{json .Options}}' natnet
80/tcp -> 0.0.0.0:8097
80/tcp -> [::]:8097
{}
$ sudo sandbox-dockerd config-reset >/dev/null; cat /etc/docker/daemon.json
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
default via 172.19.0.1 dev eth0
172.17.0.0/16 dev docker0 proto kernel scope link src 172.17.0.1 linkdown
172.19.0.0/16 dev eth0 proto kernel scope link src 172.19.0.4
```

The new network `dflt` has the option in its `Options` and published on `127.0.0.1`. The default bridge did not (`0.0.0.0` and `[::]`), and neither does `natnet`, created before the change (its `Options` are `{}`): default options are copied into a network when it is created. The default bridge has its own key, `"ip"` in `daemon.json`, shown in *The default bridge network*.

```task
id: local-default
title: Local-only by default
goal: "On node1, create network **private** whose published ports bind to `127.0.0.1` when `-p` gives no address. Run **admin** (nginx:alpine) on it with `-p 8085:80`. node1 must reach it at `localhost:8085`, and node2 must not reach node1's port 8085."
hints:
  - "The option is `com.docker.network.bridge.host_binding_ipv4`."
  - "`docker port admin` should show `127.0.0.1:8085`."
checks:
  - name: private binds to 127.0.0.1 by default
    run: docker network inspect private -f '{{index .Options "com.docker.network.bridge.host_binding_ipv4"}}'
    expect: 127.0.0.1
  - name: admin was published without an address
    run: docker inspect -f '{{json .HostConfig.PortBindings}}' admin
    expect: '{"80/tcp":[{"HostIp":"","HostPort":"8085"}]}'
  - name: admin is published on 127.0.0.1:8085
    run: docker port admin 80/tcp
    expect: 127.0.0.1:8085
  - name: localhost:8085 answers on node1
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 localhost:8085
    expect: "200"
    within: 10
  - name: node2 cannot reach node1:8085
    node: 2
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 node1:8085
    expect: "000"
solution: |
  docker network create -o com.docker.network.bridge.host_binding_ipv4=127.0.0.1 private
  docker run -d --name admin --network private -p 8085:80 nginx:alpine
```

```mistakes Common mistakes
- **Filtering published ports in `INPUT`.** After DNAT the packet is forwarded, so rules in `INPUT` never see it. Use `DOCKER-USER`, covered next.
- **Expecting the client's address behind the proxy.** Requests through docker-proxy (the host's loopback, containers on the same bridge, the container itself) arrive from the bridge's address. Requests from other machines, through DNAT, keep theirs, and containers on other networks are masqueraded to the bridge's address.
- **Thinking `"userland-proxy": false` frees the port.** The Engine keeps the socket it bound, so `ss` shows `dockerd` holding it and nothing else can bind it. What goes away is IPv6-to-IPv4 publishing.
- **Reading "port is already allocated" as a problem in the container.** It is the Engine's allocator: another container holds the port. "address already in use" means a process outside Docker does; `ss -ltnp` names it. Either way the new container is left `Created`.
- **Turning off `enable_ip_masquerade` in the `nat` gateway mode.** The replies are dropped in `raw`. Use `routed`, or `nat-unprotected`, for containers that keep their addresses.
- **`host_ipv4` with masquerading off.** It is ignored: no rule is written.
- **`host_binding_ipv4=::` expecting "everything".** `::` is IPv6 only; `0.0.0.0` covers both.
- **Routed mode without a route back.** Other machines need a route to the container subnet through the host, for their requests and for their replies to the containers' own requests.
- **Deleting a route by prefix alone.** `ip route del 172.17.0.0/16` removes the first route that matches, which can be the machine's own `docker0` route. Add routes for subnets the other machine does not use, and delete them with `via`.
- **`ip route add … via node1`.** `ip` takes addresses, not names: resolve the name first.
```
