---
id: embedded-dns
title: Inside the embedded DNS server
summary: "Every container on a user-defined network asks `127.0.0.11` for names, yet no process in the container listens there. Find the NAT rules and dockerd's sockets behind it, see exactly what it answers itself (names, aliases, `name.network`, reverse lookups, MX) and what it forwards, then put a logging stand-in DNS server behind it to watch the forwarding rules at work: upstream order, NXDOMAIN, SERVFAIL, REFUSED and timeouts, the three-server limit, which namespace each upstream is dialed from, internal networks, and the ndots rule that keeps short names at home. Finish with musl's and glibc's search domains, truncation and TCP, the 1024-query limit, the debug log, IPv6-only containers and the nftables backend."
minutes: 45
objectives:
  - Trace a query to 127.0.0.11 through the NAT rules in the container's network namespace to dockerd's own sockets, and say which containers have the server and when it starts
  - Predict what the server answers itself, with TTL 600 and shuffled addresses, and which queries it forwards
  - "Predict forwarding: upstream order, NXDOMAIN, SERVFAIL, REFUSED and timeouts, the three-server limit, the namespace each upstream is dialed from, and what an internal network changes"
  - Explain the ndots rule that keeps single-label names from leaving, and how musl and glibc use search domains with Docker's `ndots:0`
  - Diagnose resolution with dig, tcpdump and the daemon's debug log, and recognise truncation and the 1024-query limit
sources:
  - title: "Networking overview: DNS services"
    url: https://docs.docker.com/engine/network/#dns-services
  - title: "docker container run: DNS options"
    url: https://docs.docker.com/reference/cli/docker/container/run/#dns
  - title: "Networking overview: custom hosts"
    url: https://docs.docker.com/engine/network/#custom-hosts
resources:
  - title: "Moby docker-v29.8.1: resolver.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/libnetwork/resolver.go
    kind: reference
    note: "The embedded DNS server: its constants, serveDNS, the query handlers, forwardExtDNS and the concurrency limit quoted in this lesson."
  - title: "Moby docker-v29.8.1: resolver_unix.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/libnetwork/resolver_unix.go
    kind: reference
    note: "The iptables and nftables NAT rules that send 127.0.0.11:53 to dockerd's sockets."
  - title: "musl v1.2.5: src/network/lookup_name.c"
    url: https://git.musl-libc.org/cgit/musl/tree/src/network/lookup_name.c?h=v1.2.5
    kind: reference
    note: "name_from_dns_search: why Alpine never uses a search domain with ndots:0."
  - title: "resolv.conf(5)"
    url: https://man7.org/linux/man-pages/man5/resolv.conf.5.html
    kind: reference
    note: "nameserver, search and options such as ndots, timeout and attempts, as glibc reads them."
  - title: "dig(1)"
    url: https://bind9.readthedocs.io/en/latest/manpages.html#dig-dns-lookup-utility
    kind: reference
    note: "Querying a chosen server with +short, +noall +answer, +tcp, +noedns, +ignore and reverse lookups with -x."
---

Every example below ran on node1 of the sandbox: Docker 29.8.1 on Ubuntu 26.04, kernel 6.12.76-linuxkit. Addresses and port numbers in your sandbox will differ.

The docs describe the server in one paragraph (from the docs):

> By default, containers inherit the DNS settings as defined in the `/etc/resolv.conf` configuration file. Containers that attach to the default `bridge` network receive a copy of this file. Containers that attach to a custom network use Docker's embedded DNS server. The embedded DNS server forwards external DNS lookups to the DNS servers configured on the host. The embedded DNS server address is `127.0.0.11`. There is no IPv6 equivalent; the IPv4 address works even in IPv6-only containers. If an application requires an explicit DNS server address, use `127.0.0.11`.

*DNS and hosts files* in [[networking]] covered the files Docker writes and the flags that change them. This lesson opens the server itself: every sentence of that paragraph comes back below with real output, along with what the paragraph leaves out.

## Where 127.0.0.11 lives

Start with the node. It's a container on the Docker that runs the sandbox, on a network named `switchyard-linux`, so its own resolver is that Docker's embedded server:

```console runnable
$ docker info -f '{{.FirewallBackend.Driver}}'
iptables
$ grep -E '^(nameserver|search|options)' /etc/resolv.conf
nameserver 127.0.0.11
options ndots:0
```

`iptables` is the firewall backend in use; the nftables backend comes back at the end. Remember `options ndots:0` in the node's file: it matters a great deal later.

A network, a web server and a client:

```console runnable
$ docker network create appnet
8206bc0a6becf924dfec1c197adb7e763c293819b69bcbf25ff313a083c555ee
$ docker run -d --name web --network appnet nginx:alpine
600ad2977473b4a2368b650b326550931c5fd5febd511f60f136ae3b217d9349
$ docker run -d --name client --network appnet alpine:3.22 sleep 1d
dc294875f15ee10229dff1712a52f7d39a7f5a673acc63ca72fd13b5f28c122d
$ docker exec client cat /etc/resolv.conf
# Generated by Docker Engine.
# This file can be edited; Docker Engine will not make further changes once it
# has been modified.

nameserver 127.0.0.11
options ndots:0

# Based on host file: '/etc/resolv.conf' (internal resolver)
# ExtServers: [host(127.0.0.11)]
# Overrides: []
# Option ndots from: host
$ docker exec client getent hosts web
172.18.0.2        web  web
```

- `nameserver 127.0.0.11` is the only server the container's C library knows.
- `options ndots:0` came from the node's file (the last line says so).
- `# ExtServers: [host(127.0.0.11)]` lists the **upstream** servers: the ones dockerd forwards to when it can't answer itself. It's the node's own nameserver, and `host(…)` means dockerd dials it from the node's network namespace, where `127.0.0.11` is the outer Docker's server. From inside the container, `127.0.0.11` means something else, as you'll see next.
- `getent hosts web` resolved the name the way programs do, through the C library, and got `web`'s address.

Now look for the server in the container. `nsenter -t <pid> -n` runs a node command in the container's network namespace only, so the node's `iptables`, `ss`, `dig` and `conntrack` work against a minimal image. Entering another process's namespace is root's, so `nsenter` runs with `sudo`. The container's main process ID comes from `docker inspect`:

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' client); echo $pid
18469
$ pid=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -t $pid -n iptables -t nat -S
-P PREROUTING ACCEPT
-P INPUT ACCEPT
-P OUTPUT ACCEPT
-P POSTROUTING ACCEPT
-N DOCKER_OUTPUT
-N DOCKER_POSTROUTING
-A OUTPUT -d 127.0.0.11/32 -j DOCKER_OUTPUT
-A POSTROUTING -d 127.0.0.11/32 -j DOCKER_POSTROUTING
-A DOCKER_OUTPUT -d 127.0.0.11/32 -p tcp -m tcp --dport 53 -j DNAT --to-destination 127.0.0.11:34093
-A DOCKER_OUTPUT -d 127.0.0.11/32 -p udp -m udp --dport 53 -j DNAT --to-destination 127.0.0.11:48658
-A DOCKER_POSTROUTING -s 127.0.0.11/32 -p tcp -m tcp --sport 34093 -j SNAT --to-source :53
-A DOCKER_POSTROUTING -s 127.0.0.11/32 -p udp -m udp --sport 48658 -j SNAT --to-source :53
```

Two chains of Docker's own, `DOCKER_OUTPUT` and `DOCKER_POSTROUTING`, hooked into `OUTPUT` and `POSTROUTING` for packets to or from `127.0.0.11`:

| Rule | What it does |
| --- | --- |
| `-A OUTPUT -d 127.0.0.11/32 -j DOCKER_OUTPUT` | Every packet the container sends to `127.0.0.11` goes through `DOCKER_OUTPUT`. |
| `-A DOCKER_OUTPUT … -p udp … --dport 53 -j DNAT --to-destination 127.0.0.11:48658` | A UDP packet to port 53 is rewritten to port 48658. |
| `-A DOCKER_OUTPUT … -p tcp … --dport 53 -j DNAT --to-destination 127.0.0.11:34093` | The same for TCP, to port 34093. |
| `-A DOCKER_POSTROUTING -s 127.0.0.11/32 … --sport 48658 -j SNAT --to-source :53` | A packet leaving from port 48658 would get source port 53 back. |

The rules come straight from the source (from the source, `resolver_unix.go`):

```go
func (r *Resolver) setupIptablesNAT(laddr, ltcpaddr, resolverIP, ipPort, tcpPort string) error {
	rules := [][]string{
		{"-t", "nat", "-I", outputChain, "-d", resolverIP, "-p", "udp", "--dport", dnsPort, "-j", "DNAT", "--to-destination", laddr},
		{"-t", "nat", "-I", postroutingChain, "-s", resolverIP, "-p", "udp", "--sport", ipPort, "-j", "SNAT", "--to-source", ":" + dnsPort},
		{"-t", "nat", "-I", outputChain, "-d", resolverIP, "-p", "tcp", "--dport", dnsPort, "-j", "DNAT", "--to-destination", ltcpaddr},
		{"-t", "nat", "-I", postroutingChain, "-s", resolverIP, "-p", "tcp", "--sport", tcpPort, "-j", "SNAT", "--to-source", ":" + dnsPort},
	}
```

`laddr` and `ltcpaddr` are the addresses of two sockets, each on a random port. What owns them:

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -t $pid -n ss -lnup; sudo nsenter -t $pid -n ss -lntp
State  Recv-Q Send-Q Local Address:Port  Peer Address:PortProcess
UNCONN 0      0         127.0.0.11:48658      0.0.0.0:*    users:(("dockerd",pid=10492,fd=42))
State  Recv-Q Send-Q Local Address:Port  Peer Address:PortProcess
LISTEN 0      4096      127.0.0.11:34093      0.0.0.0:*    users:(("dockerd",pid=10492,fd=43))
$ pid=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -t $pid -n ip addr show lo
1: lo: <LOOPBACK,UP,LOWER_UP> mtu 65536 qdisc noqueue state UNKNOWN group default qlen 1000
    link/loopback 00:00:00:00:00:00 brd 00:00:00:00:00:00
    inet 127.0.0.1/8 scope host lo
       valid_lft forever preferred_lft forever
    inet6 ::1/128 scope host proto kernel_lo
       valid_lft forever preferred_lft forever
$ docker exec client ps
PID   USER     TIME  COMMAND
    1 root      0:00 sleep 1d
   19 root      0:00 ps
$ pgrep -x dockerd
10492
```

- `UNCONN … 127.0.0.11:48658` and `LISTEN … 127.0.0.11:34093` are the ports in the DNAT rules, and `users:(("dockerd",pid=10492,…))` is the process holding them: dockerd itself, process 10492 on the node, as `pgrep` confirms.
- `ps` in the container shows only `sleep` and `ps`. The server isn't in the container at all; only its sockets are.
- `lo` has only `127.0.0.1/8`. That's enough: the kernel treats the whole `127.0.0.0/8` as local on the loopback interface, so a socket can bind `127.0.0.11` without the address being listed.

dockerd opens the sockets from inside the container's namespace, on port 0 so the kernel picks a free one (from the source, `resolver.go`):

```go
// SetupFunc returns the setup function that should be run in the container's
// network namespace.
func (r *Resolver) SetupFunc(port uint16) func() {
	return func() {
		var err error

		// DNS operates primarily on UDP
		r.conn, err = net.ListenUDP("udp", net.UDPAddrFromAddrPort(
			netip.AddrPortFrom(r.listenAddress, port)),
		)
		if err != nil {
			r.err = fmt.Errorf("error in opening name server socket %v", err)
			return
		}

		// Listen on a TCP as well
		r.tcpListen, err = net.ListenTCP("tcp", net.TCPAddrFromAddrPort(
			netip.AddrPortFrom(r.listenAddress, port)),
		)
		if err != nil {
			r.err = fmt.Errorf("error in opening name TCP server socket %v", err)
			return
		}
		r.err = nil
	}
}
```

`r.listenAddress` is `127.0.0.11`, a constant (from the source, `sandbox_dns_unix.go`):

```go
	resolverIPSandbox = "127.0.0.11"
```

A Go program can hold a socket in another namespace: `SetupFunc` runs in a thread that has entered the container's network namespace, and a socket stays in the namespace it was created in. dockerd serves queries on it from its own threads afterwards.

### Following one query

Watch the counters while `dig` asks for `web`:

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -t $pid -n iptables -t nat -L -n -v
Chain PREROUTING (policy ACCEPT 0 packets, 0 bytes)
 pkts bytes target     prot opt in     out     source               destination

Chain INPUT (policy ACCEPT 0 packets, 0 bytes)
 pkts bytes target     prot opt in     out     source               destination

Chain OUTPUT (policy ACCEPT 0 packets, 0 bytes)
 pkts bytes target     prot opt in     out     source               destination
    2    98 DOCKER_OUTPUT  all  --  *      *       0.0.0.0/0            127.0.0.11

Chain POSTROUTING (policy ACCEPT 2 packets, 98 bytes)
 pkts bytes target     prot opt in     out     source               destination
    2    98 DOCKER_POSTROUTING  all  --  *      *       0.0.0.0/0            127.0.0.11

Chain DOCKER_OUTPUT (1 references)
 pkts bytes target     prot opt in     out     source               destination
    0     0 DNAT       tcp  --  *      *       0.0.0.0/0            127.0.0.11           tcp dpt:53 to:127.0.0.11:34093
    2    98 DNAT       udp  --  *      *       0.0.0.0/0            127.0.0.11           udp dpt:53 to:127.0.0.11:48658

Chain DOCKER_POSTROUTING (1 references)
 pkts bytes target     prot opt in     out     source               destination
    0     0 SNAT       tcp  --  *      *       127.0.0.11           0.0.0.0/0            tcp spt:34093 to::53
    0     0 SNAT       udp  --  *      *       127.0.0.11           0.0.0.0/0            udp spt:48658 to::53
$ pid=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -t $pid -n dig @127.0.0.11 web

; <<>> DiG 9.20.29 <<>> @127.0.0.11 web
; (1 server found)
;; global options: +cmd
;; Got answer:
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 57837
;; flags: qr rd ra; QUERY: 1, ANSWER: 1, AUTHORITY: 0, ADDITIONAL: 0

;; QUESTION SECTION:
;web.				IN	A

;; ANSWER SECTION:
web.			600	IN	A	172.18.0.2

;; Query time: 0 msec
;; SERVER: 127.0.0.11#53(127.0.0.11) (UDP)
;; WHEN: Wed Sep 30 22:11:22 UTC 2026
;; MSG SIZE  rcvd: 40
$ pid=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -t $pid -n iptables -t nat -L DOCKER_OUTPUT -n -v
Chain DOCKER_OUTPUT (1 references)
 pkts bytes target     prot opt in     out     source               destination
    0     0 DNAT       tcp  --  *      *       0.0.0.0/0            127.0.0.11           tcp dpt:53 to:127.0.0.11:34093
    3   170 DNAT       udp  --  *      *       0.0.0.0/0            127.0.0.11           udp dpt:53 to:127.0.0.11:48658
$ pid=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -t $pid -n conntrack -L -p udp 2>&1 | grep 127.0.0.11
udp      17 29 src=127.0.0.1 dst=127.0.0.11 sport=43116 dport=53 src=127.0.0.11 dst=127.0.0.1 sport=48658 dport=43116 mark=0 use=1
udp      17 29 src=127.0.0.1 dst=127.0.0.11 sport=56795 dport=53 src=127.0.0.11 dst=127.0.0.1 sport=48658 dport=56795 mark=0 use=1
udp      17 29 src=127.0.0.1 dst=127.0.0.11 sport=36809 dport=53 src=127.0.0.11 dst=127.0.0.1 sport=48658 dport=36809 mark=0 use=1
```

- Before `dig`, the UDP DNAT rule had already counted **2** packets: `getent hosts web` sent two queries, one for an IPv4 address (A) and one for IPv6 (AAAA). After `dig`, **3**.
- `status: NOERROR`, `flags: qr rd ra`: a normal answer (`qr`), recursion desired by `dig` and available (`rd ra`). There's no `aa` flag: the server doesn't call itself authoritative.
- `web. 600 IN A 172.18.0.2`: **600** seconds is the time to live on every answer dockerd makes itself. A client that caches answers may use an address for ten minutes after its container is gone.
- `SERVER: 127.0.0.11#53(127.0.0.11) (UDP)`: `dig` thinks it talked to port 53. It never saw port 48658.
- The **SNAT counters stay at 0**. NAT rules only see the first packet of each connection. The reply is rewritten by conntrack from the entry the DNAT made, which is what the three conntrack lines show: the original direction `src=127.0.0.1 dst=127.0.0.11 … dport=53`, and the reply direction from `sport=48658`. The kernel picked `127.0.0.1` as the source address, because it's the primary address of `lo`, the interface the route to `127.0.0.11` uses.
- `29` is the seconds left before each UDP conntrack entry expires. Three entries: `getent`'s two queries and `dig`'s one.

TCP works through the other pair of rules:

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -t $pid -n dig +tcp @127.0.0.11 web +short
172.18.0.2
```

### Which containers have it

On the default bridge there's no server:

```console runnable
$ docker run -d --name other alpine:3.22 sleep 1d
091cea4cda7391896dec182cbd36f220e302f39d4a189372fda670c2dca47c31
$ docker exec other cat /etc/resolv.conf
# Generated by Docker Engine.
# This file can be edited; Docker Engine will not make further changes once it
# has been modified.

nameserver 8.8.8.8
nameserver 8.8.4.4
options ndots:0

# Based on host file: '/etc/resolv.conf' (legacy)
# Used default nameservers.
# Overrides: []
# Option ndots from: host
$ pid=$(docker inspect -f '{{.State.Pid}}' other); sudo nsenter -t $pid -n iptables -t nat -S; sudo nsenter -t $pid -n ss -lnu
-P PREROUTING ACCEPT
-P INPUT ACCEPT
-P OUTPUT ACCEPT
-P POSTROUTING ACCEPT
State Recv-Q Send-Q Local Address:Port Peer Address:Port
$ docker exec other nslookup web 127.0.0.11
;; connection timed out; no servers could be reached

nslookup: write to '127.0.0.11': Connection refused
```

- The file is a copy of the node's, with `127.0.0.11` replaced: the node's nameserver is a loopback address, useless in another namespace, so Docker fell back to its defaults, `8.8.8.8` and `8.8.4.4` (`# Used default nameservers.`).
- No NAT rules, no sockets. BusyBox's `nslookup`, told to use `127.0.0.11`, got `Connection refused`: the kernel answered the UDP packet with an ICMP "port unreachable", since nothing listens on port 53.

The server starts the first time a container joins a network that wants it, and then stays:

```console runnable
$ docker network connect appnet other; docker exec other cat /etc/resolv.conf | grep -E '^nameserver'
nameserver 127.0.0.11
$ pid=$(docker inspect -f '{{.State.Pid}}' other); sudo nsenter -t $pid -n ss -lnu
State  Recv-Q Send-Q Local Address:Port  Peer Address:Port
UNCONN 0      0         127.0.0.11:38619      0.0.0.0:*
$ docker network disconnect appnet other; docker exec other grep -E '^nameserver' /etc/resolv.conf; pid=$(docker inspect -f '{{.State.Pid}}' other); sudo nsenter -t $pid -n ss -lnu
nameserver 127.0.0.11
State  Recv-Q Send-Q Local Address:Port  Peer Address:Port
UNCONN 0      0         127.0.0.11:38619      0.0.0.0:*
$ docker exec other nslookup web 127.0.0.11
Server:		127.0.0.11
Address:	127.0.0.11:53

Non-authoritative answer:

Non-authoritative answer:
$ docker restart other >/dev/null; docker exec other grep -E '^nameserver' /etc/resolv.conf; pid=$(docker inspect -f '{{.State.Pid}}' other); sudo nsenter -t $pid -n ss -lnu
nameserver 8.8.8.8
nameserver 8.8.4.4
State Recv-Q Send-Q Local Address:Port Peer Address:Port
$ docker rm -f -v other
other
```

- `docker network connect` started the server and rewrote `resolv.conf` to `127.0.0.11` in the running container.
- After `docker network disconnect`, the socket on port 38619 and the `nameserver 127.0.0.11` line are both still there. `nslookup web` now gets answers with no addresses ("Non-authoritative answer:" twice, once for A and once for AAAA, with nothing under them): `web` is on `appnet`, which `other` left.
- `docker restart` built a new sandbox for the container, and on the default bridge alone it got the copied file and no server again.

The source explains both halves. An endpoint wants the server unless resolution is disabled for it, which is how Docker creates endpoints on the default bridge (from the source, `endpoint.go`):

```go
func (ep *Endpoint) needResolver() bool {
	ep.mu.Lock()
	defer ep.mu.Unlock()
	return !ep.disableResolution
}
```

And the server is started once per sandbox, with `sync.Once`, never stopped when an endpoint leaves (from the source, `sandbox_dns_unix.go`):

```go
func (sb *Sandbox) startResolver(restore bool) {
	sb.resolverOnce.Do(func() {
		var err error
		// The resolver is started with proxyDNS=false if the sandbox does not currently
		// have a gateway. So, if the Sandbox is only connected to an 'internal' network,
		// it will not forward DNS requests to external resolvers. The resolver's
		// proxyDNS setting is then updated as network Endpoints are added/removed.
		sb.resolver = NewResolver(resolverIPSandbox, sb.hasExternalAccess(), sb)
		defer func() {
```

The comment is the other thing to remember from here: `proxyDNS`, whether the server forwards through the host's namespace, depends on whether the container has a gateway. That's the internal-network rule below.

```quiz
id: where-11
question: "In a container on a user-defined network, `ss -lnup` (run in the container's network namespace) shows `127.0.0.11:48658` owned by dockerd. `dig @127.0.0.11 web` works. How does a packet to port 53 reach port 48658?"
options:
  - text: "A DNAT rule in the container's own nat table, in a chain named DOCKER_OUTPUT, rewrites the destination port"
    correct: true
  - text: "dockerd also listens on 127.0.0.11:53, and 48658 is only for TCP"
    why: "The UDP and TCP sockets both use random ports; nothing listens on port 53."
  - text: "The node's iptables rules redirect the packet as it leaves the container"
    why: "Loopback traffic never leaves the container's namespace. The rules are in the container's own nat table."
  - text: "A small DNS process inside the container relays it to dockerd"
    why: "`ps` in the container shows no such process; dockerd opened the sockets in the container's namespace."
explain: "`setupIptablesNAT` inserts DNAT rules for UDP and TCP port 53 into DOCKER_OUTPUT inside the container's namespace, and conntrack rewrites the replies back to port 53."
```

## What it answers itself

On a user-defined network, each container's endpoint has a list of DNS names. Two containers share an alias, and `api1` has a hostname:

```console runnable
$ docker run -d --name api1 --network appnet --network-alias api --hostname box1 alpine:3.22 sleep 1d; docker run -d --name api2 --network appnet --network-alias api alpine:3.22 sleep 1d
e65617cd1de23e27cafe8bb14e42567ec3dd7b6c468f3671b8eb607e0e094523
62f4cc38e3292598eebd77bbb0c6a6271e57d5b026cf65cd39ce75d61a557acc
$ docker inspect -f '{{json .NetworkSettings.Networks.appnet.DNSNames}}' api1 api2
["api1","api","e65617cd1de2","box1"]
["api2","api","62f4cc38e329"]
```

The name, the aliases, the short ID and the hostname, in that order, with duplicates removed (from the source, `container_operations.go`):

```go
// buildEndpointDNSNames constructs the list of DNSNames that should be assigned to a given endpoint. The order within
// the returned slice is important as the first entry will be used to generate the PTR records (for IPv4 and v6)
// associated to this endpoint.
func buildEndpointDNSNames(ctr *container.Container, aliases []string) []string {
	var dnsNames []string

	if ctr.Name != "" {
		dnsNames = append(dnsNames, strings.TrimPrefix(ctr.Name, "/"))
	}

	dnsNames = append(dnsNames, aliases...)

	if ctr.ID != "" {
		dnsNames = append(dnsNames, stringid.TruncateID(ctr.ID))
	}

	if ctr.Config.Hostname != "" {
		dnsNames = append(dnsNames, ctr.Config.Hostname)
	}

	return sliceutil.Dedup(dnsNames)
}
```

The first name matters: it's the one reverse lookups return. Each of those names works, in several spellings:

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' client); for n in api1 api1.appnet API1 box1 api1. $(docker inspect -f '{{slice .Id 0 12}}' api1); do printf '%-14s %s\n' $n "$(sudo nsenter -t $pid -n dig @127.0.0.11 $n +short)"; done
api1           172.18.0.4
api1.appnet    172.18.0.4
API1           172.18.0.4
box1           172.18.0.4
api1.          172.18.0.4
e65617cd1de2   172.18.0.4
```

| Query | Why it matched |
| --- | --- |
| `api1` | The container name. |
| `api1.appnet` | `<name>.<network>`: the name qualified by a network the asking container is on. |
| `API1` | Names are stored and looked up in lower case, so DNS is case-insensitive as it should be. |
| `box1` | The hostname is in `DNSNames`. |
| `api1.` | A trailing dot, meaning "fully qualified", is trimmed. |
| `e65617cd1de2` | The short ID: the first 12 characters of the container ID. |

How dockerd splits a name with dots, from the source (from the source, `sandbox.go`):

```go
func (sb *Sandbox) ResolveName(ctx context.Context, name string, ipType types.IPFamily) ([]net.IP, bool) {
	// Embedded server owns the docker network domain. Resolution should work
	// for both container_name and container_name.network_name
	// We allow '.' in service name and network name. For a name a.b.c.d the
	// following have to tried;
	// {a.b.c.d in the networks container is connected to}
	// {a.b.c in network d},
	// {a.b in network c.d},
	// {a in network b.c.d},

	log.G(ctx).Debugf("Name To resolve: %v", name)
```

So `a.b.c.d` is tried as a whole name on every network, then as `a.b.c` on a network named `d`, and so on. Container and network names may contain dots; this is how both still work.

### Several containers, one name

`api` belongs to two containers:

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -t $pid -n dig @127.0.0.11 api +noall +answer
api.			600	IN	A	172.18.0.4
api.			600	IN	A	172.18.0.5
$ pid=$(docker inspect -f '{{.State.Pid}}' client); for i in 1 2 3 4 5 6; do sudo nsenter -t $pid -n dig @127.0.0.11 api +short | tr '\n' ' '; echo; done
172.18.0.5 172.18.0.4
172.18.0.5 172.18.0.4
172.18.0.5 172.18.0.4
172.18.0.5 172.18.0.4
172.18.0.5 172.18.0.4
172.18.0.5 172.18.0.4
$ for i in 1 2 3 4; do docker exec client getent hosts api; done
172.18.0.4        api  api
172.18.0.5        api  api
172.18.0.4        api  api
172.18.0.4        api  api
$ pid=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -t $pid -n dig @127.0.0.11 api.appnet +short
172.18.0.4
172.18.0.5
```

Both addresses come back every time, in a random order. The shuffle is in the handler for A and AAAA queries (from the source, `resolver.go`):

```go
func (r *Resolver) handleIPQuery(ctx context.Context, query *dns.Msg, ipType types.IPFamily) (*dns.Msg, error) {
	name := query.Question[0].Name
	addr, ok := r.backend.ResolveName(ctx, name, ipType)
	if !ok {
		return nil, nil
	}

	r.log(ctx).Debugf("[resolver] lookup for %s: IP %v", name, addr)

	resp := createRespMsg(query)
	rand.Shuffle(len(addr), func(i, j int) {
		addr[i], addr[j] = addr[j], addr[i]
	})
	if ipType == types.IPv4 {
		for _, ip := range addr {
			resp.Answer = append(resp.Answer, &dns.A{
				Hdr: dns.RR_Header{Name: name, Rrtype: dns.TypeA, Class: dns.ClassINET, Ttl: respTTL},
				A:   ip,
			})
		}
	} else {
		for _, ip := range addr {
			resp.Answer = append(resp.Answer, &dns.AAAA{
				Hdr:  dns.RR_Header{Name: name, Rrtype: dns.TypeAAAA, Class: dns.ClassINET, Ttl: respTTL},
				AAAA: ip,
			})
		}
	}
	return resp, nil
}
```

- `rand.Shuffle` reorders the addresses for every answer. It's random, not a rotation: the six `dig` runs above aren't alternating.
- `getent hosts` prints only the first address, so a program that takes the first answer lands on either container. That spreads new connections across them. It doesn't balance load: a client that caches the answer or keeps its connection open stays on one container.
- `Ttl: respTTL` is where the 600 comes from:

```go
const (
	dnsPort       = "53"
	ptrIPv4domain = ".in-addr.arpa."
	ptrIPv6domain = ".ip6.arpa."
	respTTL       = 600
	maxExtDNS     = 3 // max number of external servers to try
	extIOTimeout  = 4 * time.Second
	maxConcurrent = 1024
	logInterval   = 2 * time.Second
)
```

`maxExtDNS`, `extIOTimeout` and `maxConcurrent` come back when forwarding does.

```quiz
id: alias-rr
question: "api1 and api2 on network appnet both have the alias `api`. A client on appnet runs `getent hosts api` four times. What do you expect?"
options:
  - text: "Each run prints one address, sometimes api1's and sometimes api2's, in no fixed pattern"
    correct: true
  - text: "Always api1's address, since it started first"
    why: "Both addresses are in every answer, shuffled with `rand.Shuffle`."
  - text: "api1, api2, api1, api2: dockerd rotates the order"
    why: "The order is random for every answer, not a rotation."
  - text: "An error: an alias has to be unique on a network"
    why: "Shared aliases are allowed; that's how one name spreads clients across containers."
explain: "dockerd returns every address with the name, in a random order, with TTL 600. `getent hosts` prints the first one."
```

### The other record types

To see what leaves the node, the rest of this lesson uses a stand-in upstream: a 40-line DNS server in Python that prints every query it receives and answers the way it's told. It runs on node1's LAN address, `172.19.0.3`. In `answer` mode it gives `10.0.0.1` for any A query under `corp.example`, an empty answer for other types under `corp.example`, and NXDOMAIN (no such name) for everything else:

```python
# A tiny DNS server for the lab: prints every query, then answers as MODE says.
#   python3 fakedns.py ADDRESS NAME MODE [IP]
# MODE: answer (A records under corp.example get IP, other names NXDOMAIN),
#       nxdomain, servfail, refused, or silent (read the query, never reply).
# Writing a mode to /tmp/NAME.mode changes it while the server runs.
import socket, struct, sys

addr, name, default = sys.argv[1], sys.argv[2], sys.argv[3]
ip = sys.argv[4] if len(sys.argv) > 4 else "10.0.0.1"
types = {1: "A", 28: "AAAA", 15: "MX", 16: "TXT", 33: "SRV", 12: "PTR"}
rcodes = {"nxdomain": 3, "servfail": 2, "refused": 5}

sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.bind((addr, 53))
while True:
    data, peer = sock.recvfrom(4096)
    qid, flags = struct.unpack("!HH", data[:4])
    pos, labels = 12, []
    while data[pos]:
        labels.append(data[pos + 1:pos + 1 + data[pos]].decode())
        pos += 1 + data[pos]
    qtype = struct.unpack("!H", data[pos + 1:pos + 3])[0]
    question = data[12:pos + 5]
    qname = ".".join(labels) + "."
    print(f"{name}: {qname} {types.get(qtype, qtype)} from {peer[0]}", flush=True)
    try:
        mode = open(f"/tmp/{name}.mode").read().strip()
    except FileNotFoundError:
        mode = default
    if mode == "silent":
        continue
    answers, rcode = b"", rcodes.get(mode, 0)
    if mode == "answer":
        if qname.endswith("corp.example.") and qtype == 1:
            answers = b"\xc0\x0c" + struct.pack("!HHIH", 1, 1, 60, 4) + socket.inet_aton(ip)
        elif not qname.endswith("corp.example."):
            rcode = 3
    # QR and RA set, RD copied from the query, then the response code
    header = struct.pack("!HHHHHH", qid, 0x8080 | (flags & 0x0100) | rcode, 1, 1 if answers else 0, 0, 0)
    sock.sendto(header + question + answers, peer)
```

It's lab scaffolding, not something Docker ships: it lets you see every query that dockerd sends upstream, and make the upstream fail on purpose. It listens on port 53, and only root may listen on a port below 1024, so it runs with `sudo`. `probe` uses it through `--dns`, which replaces the upstream list for one container:

```console runnable
$ sudo python3 ~/fakedns.py 172.19.0.3 up answer 10.0.0.1 >> /tmp/up.log 2>&1 & echo started
started
$ docker run -d --name probe --network appnet --dns 172.19.0.3 alpine:3.22 sleep 1d
93fea0f99f15eae4fbcba6ac55c14c7021379fa88b17f1a6a5d2055f441efe36
$ docker exec probe tail -4 /etc/resolv.conf
# Based on host file: '/etc/resolv.conf' (internal resolver)
# ExtServers: [172.19.0.3]
# Overrides: [nameservers]
# Option ndots from: host
```

`# ExtServers: [172.19.0.3]`, without `host(…)`: an address given with `--dns` is dialed from the container's namespace. `# Overrides: [nameservers]` records that the list came from a flag. Now a series of questions, then the stand-in's log:

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' probe); sudo nsenter -t $pid -n dig @127.0.0.11 web AAAA +noall +comments | grep -E 'status|flags'
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 26394
;; flags: qr rd ra; QUERY: 1, ANSWER: 0, AUTHORITY: 0, ADDITIONAL: 0
$ pid=$(docker inspect -f '{{.State.Pid}}' probe); sudo nsenter -t $pid -n dig @127.0.0.11 -x 172.18.0.2 +noall +answer; sudo nsenter -t $pid -n dig @127.0.0.11 -x $(docker inspect -f '{{.NetworkSettings.Networks.appnet.IPAddress}}' api1) +noall +answer
2.0.18.172.in-addr.arpa. 600	IN	PTR	web.appnet.
4.0.18.172.in-addr.arpa. 600	IN	PTR	api1.appnet.
$ docker exec probe getent hosts 172.18.0.2
172.18.0.2        web.appnet  web.appnet
$ pid=$(docker inspect -f '{{.State.Pid}}' probe); sudo nsenter -t $pid -n dig @127.0.0.11 web MX +noall +comments | grep -E 'status|flags'
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 60089
;; flags: qr rd ra; QUERY: 1, ANSWER: 0, AUTHORITY: 0, ADDITIONAL: 0
$ pid=$(docker inspect -f '{{.State.Pid}}' probe); sudo nsenter -t $pid -n dig @127.0.0.11 db.corp.example +short
10.0.0.1
$ pid=$(docker inspect -f '{{.State.Pid}}' probe); for q in 'web TXT' '_http._tcp.web SRV' 'nosuch.corp.example MX' '-x 10.0.0.1' 'nosuchname A'; do printf '%-24s %s\n' "$q" "$(sudo nsenter -t $pid -n dig @127.0.0.11 $q +noall +comments | grep -o 'status: [A-Z]*')"; done
web TXT                  status: NXDOMAIN
_http._tcp.web SRV       status: NXDOMAIN
nosuch.corp.example MX   status: NOERROR
-x 10.0.0.1              status: NXDOMAIN
nosuchname A             status: NOERROR
$ cat /tmp/up.log
up: db.corp.example. A from 172.18.0.6
up: web. TXT from 172.18.0.6
up: _http._tcp.web. SRV from 172.18.0.6
up: nosuch.corp.example. MX from 172.18.0.6
up: 1.0.0.10.in-addr.arpa. PTR from 172.18.0.6
```

Query by query:

| Query | Answer | Forwarded? | Why |
| --- | --- | --- | --- |
| `web AAAA` | NOERROR, no records | No | `web` exists but has no IPv6 address on `appnet`. The name is Docker's, so the answer is "no such record", not a question for the upstream. |
| `-x 172.18.0.2` (PTR) | `web.appnet.` | No | A reverse lookup of a container address gives `<first DNS name>.<network>.` |
| `-x` api1's address | `api1.appnet.` | No | The first DNS name, `api1`, not the alias or the hostname. |
| `web MX` | NOERROR, no records | No | See the MX handler below. |
| `db.corp.example A` | `10.0.0.1` | Yes | Not a Docker name: the stand-in answered. |
| `web TXT` | NXDOMAIN | Yes | TXT is not a type dockerd handles, so it's forwarded even for a container name, and the stand-in doesn't know `web.` |
| `_http._tcp.web SRV` | NXDOMAIN | Yes | See SRV below. |
| `nosuch.corp.example MX` | NOERROR | Yes | Not a Docker name. |
| `-x 10.0.0.1` | NXDOMAIN | Yes | Not a container address: the PTR query for `1.0.0.10.in-addr.arpa.` went upstream. |
| `nosuchname A` | NOERROR, no records | **No** | A single-label name that isn't a container's. Not in the log: this is the ndots rule, below. |

Every forwarded query in the log came `from 172.18.0.6`, `probe`'s own address: dockerd dialed the stand-in from inside the container's namespace.

The dispatcher decides by type (from the source, `resolver.go`):

```go
	switch queryType {
	case dns.TypeA:
		resp, err = r.handleIPQuery(ctx, query, types.IPv4)
	case dns.TypeAAAA:
		resp, err = r.handleIPQuery(ctx, query, types.IPv6)
	case dns.TypeMX:
		resp, err = r.handleMXQuery(ctx, query)
	case dns.TypePTR:
		resp, err = r.handlePTRQuery(ctx, query)
	case dns.TypeSRV:
		resp, err = r.handleSRVQuery(ctx, query)
	default:
		r.log(ctx).Debugf("[resolver] query type %s is not supported by the embedded DNS and will be forwarded to external DNS", dns.TypeToString[queryType])
	}
```

Only A, AAAA, MX, PTR and SRV have handlers; any other type is logged at debug level and forwarded. MX has a handler only to say "no mail exchanger, use the address" for container names (from the source, `resolver.go`):

```go
func (r *Resolver) handleMXQuery(ctx context.Context, query *dns.Msg) (*dns.Msg, error) {
	name := query.Question[0].Name
	addrv4, _ := r.backend.ResolveName(ctx, name, types.IPv4)
	addrv6, _ := r.backend.ResolveName(ctx, name, types.IPv6)

	if addrv4 == nil && addrv6 == nil {
		return nil, nil
	}

	// We were able to resolve the name. Respond with an empty list with
	// RcodeSuccess/NOERROR so that email clients can treat it as "implicit MX"
	// [RFC 5321 Section-5.1] and issue a Type A/AAAA query for the name.

	resp := createRespMsg(query)
	return resp, nil
}
```

SRV has a handler, but it never finds anything on a local network. It looks in a per-network `service` map (from the source, `network.go`):

```go
	svcs, ok := sr.service[svcName]
	if !ok {
		return nil, nil
	}
```

and nothing in the libnetwork package ever adds an entry to that map; the only other uses of `service` are its declaration and this read. So an SRV query always goes upstream, as `_http._tcp.web` did. Swarm services get their DNS names another way: *Routing mesh and overlays* in [[swarm-fundamentals]] shows the service name answering with a virtual IP and `tasks.<service>` with every task's address.

Reverse lookups answer from a map filled when the endpoint joins, keyed by the reversed address, and only the first DNS name goes in it (from the source, `network.go`):

```go
	dnsNames := ep.getDNSNames()
	if isAdd {
		for i, dnsName := range dnsNames {
			ipMapUpdate := i == 0 // ipMapUpdate indicates whether PTR records should be updated.
			n.addSvcRecords(ep.ID(), dnsName, serviceID, ipv4, ipv6, ipMapUpdate, "updateSvcRecord")
		}
```

### Several networks

A container on two networks can reach names on both. `api2` joins a second network, where a third container also answers to `api`, and `probe` joins it too:

```console runnable
$ docker network create backnet; docker network connect backnet api2; docker run -d --name api3 --network backnet --network-alias api alpine:3.22 sleep 1d; docker network connect backnet probe
fdf89f86be3c244938ed03e6f5558652641cdb339172e36e6b6c8851df48cddd
2eac7d2b76663332f86f19fbea807d78dab5193b55cec01bc5deeb8837cb8a77
$ docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{$v.IPAddress}}{{println}}{{end}}' api2
appnet 172.18.0.5
backnet 172.20.0.2
$ : > /tmp/up.log; pid=$(docker inspect -f '{{.State.Pid}}' probe); for n in api api.appnet api.backnet api2 api2.backnet api3 api3.appnet; do printf '%-13s %s\n' $n "$(sudo nsenter -t $pid -n dig @127.0.0.11 $n +short | sort | tr '\n' ' ')"; done
api           172.18.0.4 172.18.0.5
api.appnet    172.18.0.4 172.18.0.5
api.backnet   172.20.0.3
api2          172.18.0.5
api2.backnet  172.20.0.2
api3          172.20.0.3
api3.appnet
$ cat /tmp/up.log
up: api3.appnet. A from 172.18.0.6
$ docker exec probe getent hosts api3.appnet; echo $?
2
```

- `api` gave only `appnet`'s two addresses, not `api3`'s: the first network where the name is found wins, and the networks are tried in the sandbox's endpoint order. Here that's by name, `appnet` before `backnet`, since neither has a gateway priority or is internal.
- `api.backnet` asked for the alias on one network, and got `api3`.
- `api2` is on both networks and got only its `appnet` address; `api2.backnet` picks the other one. Use the qualified form when the network matters.
- `api3.appnet` found nothing on `appnet`, so it went upstream (the stand-in's log shows it) and got NXDOMAIN, which `getent` reports as exit status 2, "not found".

The endpoint order is the one the sandbox keeps for choosing its default gateway (from the source, `sandbox.go`):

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
```

`prio` is the priority set with `--gw-priority`, and `gw` marks an endpoint on `docker_gwbridge`, the gateway network of swarm tasks. Neither applies here, neither network is internal, both have an IPv4 gateway only, so the tie goes to the network name.

The lookup loop, trying aliases before names on each network in turn (from the source, `sandbox.go`):

```go

	epList := sb.Endpoints()

	// In swarm mode, services with exposed ports are connected to user overlay
	// network, ingress network and docker_gwbridge networks. Name resolution
	// should prioritize returning the VIP/IPs on user overlay network.
	//
	// Re-order the endpoints based on the network-type they're attached to;
	//
	//  1. dynamic networks (user overlay networks)
	//  2. ingress network(s)
	//  3. local networks ("docker_gwbridge")
	if sb.controller.isSwarmNode() {
		sort.Sort(ByNetworkType(epList))
	}

	for i := 0; i < len(reqName); i++ {
		// First check for local container alias
		if ip, ok := sb.resolveName(ctx, reqName[i], networkName[i], epList, true, ipType); ok {
			return ip, true
		}
		// Resolve the actual container name
		if ip, ok := sb.resolveName(ctx, reqName[i], networkName[i], epList, false, ipType); ok {
			return ip, true
		}
	}
	return nil, false
```

## Everything else is forwarded

A name that isn't Docker's goes to the upstream servers. By default those are the host's, dialed from the host's namespace. The outer Docker's server knows the sandbox's own machines as `<name>.switchyard-linux`, so a container on node1 can resolve the mirror through two embedded servers:

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -t $pid -n dig @127.0.0.11 mirror.switchyard-linux +short
172.19.0.2
$ dig @127.0.0.11 mirror.switchyard-linux +short
172.19.0.2
$ pid=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -t $pid -n dig @127.0.0.11 mirror.switchyard-linux +short +tcp
172.19.0.2
```

- The first query: `client` asked node1's dockerd, which didn't know the name and forwarded it to `host(127.0.0.11)`, that is `127.0.0.11` in node1's own namespace: the outer Docker's server, which does know it.
- The second ran on node1 itself, with no `nsenter`, and asked the outer server directly. Same answer.
- The third went over TCP. A query that arrives over TCP is forwarded over TCP (`forwardExtDNS` gets the protocol of the connection the query came in on).

Where the `host(…)` marker comes from: upstreams read from the host's file are dialed from the host's namespace, and upstreams given with `--dns` (or `"dns"` in daemon.json) from the container's (from the source, `resolvconf.go`):

```go
	// Add each of the nameservers read from the host's /etc/hosts or supplied as an
	// override to ExtNameServers, for the internal resolver to talk to. Addresses
	// read from host config should be accessed from the host's network namespace
	// (HostLoopback=true). Addresses supplied as overrides are accessed from the
	// container's namespace.
	rc.md.ExtNameServers = nil
	for _, addr := range rc.nameServers {
		rc.md.ExtNameServers = append(rc.md.ExtNameServers, ExtDNSEntry{
			Addr:         addr,
			HostLoopback: !rc.md.NSOverride,
		})
	}
```

and the dial itself (from the source, `resolver.go`):

```go
func (r *Resolver) dialExtDNS(proto string, server extDNSEntry) (net.Conn, error) {
	port := defaultPort
	if server.port != 0 {
		port = strconv.FormatUint(uint64(server.port), 10)
	}
	addr := net.JoinHostPort(server.IPStr, port)

	if server.HostLoopback {
		return net.DialTimeout(proto, addr, extIOTimeout)
	}

	var (
		extConn net.Conn
		dialErr error
	)
	err := r.backend.ExecFunc(func() {
		extConn, dialErr = net.DialTimeout(proto, addr, extIOTimeout)
	})
	if err != nil {
		return nil, err
	}
	if dialErr != nil {
		return nil, dialErr
	}

	return extConn, nil
}
```

`HostLoopback` dials straight from dockerd, which runs in the host's namespace. Anything else runs `net.DialTimeout` through `ExecFunc`, inside the container's namespace. The docs put it this way for `--dns` (from the docs):

> DNS requests will be forwarded from the container's network namespace so, for example, `--dns=127.0.0.1` refers to the container's own loopback address.

*DNS and hosts files* in [[networking]] runs a DNS server on a container's own loopback to show that. The flip side: a nameserver on the host's loopback, such as systemd-resolved's `127.0.0.53`, works for containers only when it comes from the host's `resolv.conf`, since only those entries are dialed from the host.

### Upstream order and failures

The docs' note on several servers (from the docs):

> On a custom network, Docker's embedded DNS server queries upstream servers in order and stops after a successful response or an `NXDOMAIN` response.

Put four stand-ins behind one container, on four of node1's addresses: `one` on the LAN address, `two` on `docker0`, `three` on `appnet`'s gateway and `four` on `backnet`'s gateway. Each answers with its own address, `10.0.0.1` to `10.0.0.4`, so you can tell who answered:

```console runnable
$ sudo python3 ~/fakedns.py 172.19.0.3 one answer 10.0.0.1 >> /tmp/dns.log 2>&1 & python3 ~/fakedns.py 172.17.0.1 two answer 10.0.0.2 >> /tmp/dns.log 2>&1 & python3 ~/fakedns.py 172.18.0.1 three answer 10.0.0.3 >> /tmp/dns.log 2>&1 & python3 ~/fakedns.py 172.20.0.1 four answer 10.0.0.4 >> /tmp/dns.log 2>&1 & echo started
started
$ docker run -d --name fw --network appnet --dns 172.19.0.3 --dns 172.17.0.1 --dns 172.18.0.1 --dns 172.20.0.1 alpine:3.22 sleep 1d
69744f9c1930b3a1404546b0a97e63d8a1714100c88f9568e669a630940cb3d6
$ docker exec fw grep -E '^(nameserver|# ExtServers)' /etc/resolv.conf
nameserver 127.0.0.11
# ExtServers: [172.19.0.3 172.17.0.1 172.18.0.1 172.20.0.1]
$ pid=$(docker inspect -f '{{.State.Pid}}' fw); sudo nsenter -t $pid -n dig @127.0.0.11 db.corp.example +short; cat /tmp/dns.log
10.0.0.1
one: db.corp.example. A from 172.18.0.7
```

All four are listed in `ExtServers`, and the first one answered alone. Now make `one` fail in each way a server can, by writing its mode file:

```console runnable
$ : > /tmp/dns.log; echo nxdomain > /tmp/one.mode; pid=$(docker inspect -f '{{.State.Pid}}' fw); sudo nsenter -t $pid -n dig @127.0.0.11 db.corp.example +noall +comments | grep -o 'status: [A-Z]*'; cat /tmp/dns.log
status: NXDOMAIN
one: db.corp.example. A from 172.18.0.7
$ : > /tmp/dns.log; echo servfail > /tmp/one.mode; pid=$(docker inspect -f '{{.State.Pid}}' fw); sudo nsenter -t $pid -n dig @127.0.0.11 db.corp.example +short; cat /tmp/dns.log
10.0.0.2
one: db.corp.example. A from 172.18.0.7
two: db.corp.example. A from 172.18.0.7
$ : > /tmp/dns.log; echo refused > /tmp/one.mode; echo servfail > /tmp/two.mode; pid=$(docker inspect -f '{{.State.Pid}}' fw); sudo nsenter -t $pid -n dig @127.0.0.11 db.corp.example +short; cat /tmp/dns.log
10.0.0.3
one: db.corp.example. A from 172.18.0.7
two: db.corp.example. A from 172.18.0.7
three: db.corp.example. A from 172.18.0.7
$ : > /tmp/dns.log; echo silent > /tmp/one.mode; rm /tmp/two.mode; pid=$(docker inspect -f '{{.State.Pid}}' fw); sudo nsenter -t $pid -n dig @127.0.0.11 db.corp.example +tries=1 +timeout=20 | grep -E '^db|Query time'; cat /tmp/dns.log
db.corp.example.	60	IN	A	10.0.0.2
;; Query time: 4003 msec
one: db.corp.example. A from 172.18.0.7
two: db.corp.example. A from 172.18.0.7
```

| `one` says | Result | Who was asked |
| --- | --- | --- |
| NXDOMAIN | NXDOMAIN for the client | `one` only. "No such name" is an answer, so the others are never asked, even if they know the name. |
| SERVFAIL | `10.0.0.2` | `one`, then `two`. |
| REFUSED (and `two` SERVFAIL) | `10.0.0.3` | `one`, `two`, then `three`. |
| nothing at all | `10.0.0.2` after **4003 ms** | `one`, which never replied, then `two` once the 4-second timeout ran out. |

`+tries=1 +timeout=20` stops `dig` from retrying or giving up before dockerd does. dockerd keeps no cache, so one dead upstream at the top of the list adds 4 seconds to every lookup that goes upstream, and a client whose own timeout is shorter than that gives up first.

When every server fails:

```console runnable
$ : > /tmp/dns.log; for s in one two three; do echo servfail > /tmp/$s.mode; done; pid=$(docker inspect -f '{{.State.Pid}}' fw); sudo nsenter -t $pid -n dig @127.0.0.11 db.corp.example +noall +comments | grep -o 'status: [A-Z]*'; cat /tmp/dns.log
status: SERVFAIL
one: db.corp.example. A from 172.18.0.7
two: db.corp.example. A from 172.18.0.7
three: db.corp.example. A from 172.18.0.7
$ : > /tmp/dns.log; for s in one two three; do echo silent > /tmp/$s.mode; done; pid=$(docker inspect -f '{{.State.Pid}}' fw); sudo nsenter -t $pid -n dig @127.0.0.11 db.corp.example +tries=1 +timeout=20 | grep -E 'status|Query time'; cat /tmp/dns.log
;; ->>HEADER<<- opcode: QUERY, status: SERVFAIL, id: 43825
;; Query time: 12006 msec
one: db.corp.example. A from 172.18.0.7
two: db.corp.example. A from 172.18.0.7
three: db.corp.example. A from 172.18.0.7
$ rm -f /tmp/one.mode /tmp/two.mode /tmp/three.mode; : > /tmp/dns.log
```

- With `one`, `two` and `three` failing, the client got SERVFAIL, and **`four` was never asked**, although it was listed and would have answered.
- With all three silent, SERVFAIL came after **12006 ms**: three timeouts of 4 seconds, one after another.

Only three upstreams are used. The list is a fixed array of `maxExtDNS` entries (3), and a longer list is cut when it's copied in (from the source, `resolver.go`):

```go
type Resolver struct {
	backend       DNSBackend
	extDNSList    [maxExtDNS]extDNSEntry // Ext servers to use when there's no entry in ipToExtDNS.
	ipToExtDNS    addrToExtDNSMap        // DNS query source IP -> ext servers.
```

```go
// SetExtServers configures the external nameservers the resolver should use
// when forwarding queries, unless SetExtServersForSrc has configured servers
// for the DNS client making the request.
func (r *Resolver) SetExtServers(extDNS []extDNSEntry) {
	copy(r.extDNSList[:], r.filterExtServers(extDNS))
}
```

`copy` copies as many entries as fit. The forwarding loop tries them in order, skips to the next on SERVFAIL, REFUSED or no reply, and returns any other answer, NXDOMAIN included (from the source, `resolver.go`):

```go
func (r *Resolver) forwardExtDNS(ctx context.Context, proto string, remoteAddr net.Addr, query *dns.Msg) *dns.Msg {
	ctx, span := otel.Tracer("").Start(ctx, "resolver.forwardExtDNS")
	defer span.End()

	proxyDNS := r.proxyDNS.Load()
	for _, extDNS := range r.extDNS(netiputil.AddrPortFromNet(remoteAddr)) {
		if extDNS.IPStr == "" {
			break
		}
		// If proxyDNS is false, do not forward the request from the host's namespace
		// (don't access an external DNS server from an internal network). But, it is
		// safe to make the request from the container's network namespace - it'll fail
		// if the DNS server is not accessible, but the server may be on-net.
		if !proxyDNS && extDNS.HostLoopback {
			continue
		}

		// limits the number of outstanding concurrent queries.
		semAcqCtx, cancelSemAcqCtx := context.WithTimeout(ctx, extIOTimeout)
		err := r.fwdSem.Acquire(semAcqCtx, 1)
		cancelSemAcqCtx()

		if err != nil {
			if errors.Is(err, context.DeadlineExceeded) {
				r.logInterval.Do(func() {
					r.log(ctx).Errorf("[resolver] more than %v concurrent queries", maxConcurrent)
				})
			}
			return new(dns.Msg).SetRcode(query, dns.RcodeRefused)
		}
		resp := func() *dns.Msg {
			defer r.fwdSem.Release(1)
			return r.exchange(ctx, proto, extDNS, query)
		}()
		if resp == nil {
			continue
		}

		switch resp.Rcode {
		case dns.RcodeServerFailure, dns.RcodeRefused:
			// Server returned FAILURE: continue with the next external DNS server
			// Server returned REFUSED: this can be a transitional status, so continue with the next external DNS server
			r.log(ctx).Debugf("[resolver] external DNS %s:%s returned failure:\n%s", proto, extDNS.IPStr, resp)
			continue
		}
```

`if resp == nil { continue }` is the timeout or connection error, and `case dns.RcodeServerFailure, dns.RcodeRefused` the two answers that mean "ask someone else". Any other answer, NXDOMAIN included, is returned to the client once the A and AAAA records in it have been logged:

```go
		if len(resp.Answer) == 0 {
			r.log(ctx).Debugf("[resolver] external DNS %s:%s returned response with no answers:\n%s", proto, extDNS.IPStr, resp)
		}
		resp.Compress = true
		span.AddEvent("response from upstream server")
		return resp
	}

	span.AddEvent("no response from upstream servers")
	return nil
}
```

Ending the loop with nothing gives `nil`, which `serveDNS` turns into SERVFAIL:

```go
	if resp == nil {
		// We were unable to get an answer from any of the upstream DNS
		// servers or the backend doesn't support proxying DNS requests.
		resp = new(dns.Msg).SetRcode(query, dns.RcodeServerFailure)
	}
	reply(resp)
```

### Its own address as an upstream

`--dns 127.0.0.11` would make dockerd forward to itself:

```console runnable
$ docker run -d --name self --network appnet --dns 127.0.0.11 alpine:3.22 sleep 1d; docker exec self grep -E '^(nameserver|# ExtServers)' /etc/resolv.conf
25af890d9fd94b0706eed0b5dff6b42cfa12f9b580c129461cc10184ba061383
nameserver 127.0.0.11
# ExtServers: [127.0.0.11]
$ grep 'not using own address' /var/log/dockerd.log | tail -1
time="2026-09-30T22:14:35.580652590Z" level=info msg="[resolver] not using own address (127.0.0.11) as an external DNS server"
$ pid=$(docker inspect -f '{{.State.Pid}}' self); sudo nsenter -t $pid -n dig @127.0.0.11 db.corp.example +noall +comments | grep -o 'status: [A-Z]*'; sudo nsenter -t $pid -n dig @127.0.0.11 web +short
status: SERVFAIL
172.18.0.2
```

`ExtServers` shows `[127.0.0.11]`, but the daemon log says it was dropped (from the source, `resolver.go`):

```go
// filterExtServers removes the resolver's own address from extDNS if present,
// and returns the result.
func (r *Resolver) filterExtServers(extDNS []extDNSEntry) []extDNSEntry {
	result := make([]extDNSEntry, 0, len(extDNS))
	for _, e := range extDNS {
		if !e.HostLoopback {
			if ra, _ := netip.ParseAddr(e.IPStr); ra == r.listenAddress {
				log.G(context.TODO()).Infof("[resolver] not using own address (%s) as an external DNS server",
					r.listenAddress)
				continue
			}
		}
		result = append(result, e)
	}
	return result
}
```

So `self` has no upstream at all: container names work and every other name is SERVFAIL. The log line is at `info` level, so it's there without debug mode.

```quiz
id: upstream-order
question: "A container has `--dns 10.0.0.53 --dns 10.0.1.53`. For `db.corp.example`, 10.0.0.53 answers NXDOMAIN and 10.0.1.53 knows the name. What does the container get?"
options:
  - text: "NXDOMAIN: dockerd stops at the first server that gives an answer, and NXDOMAIN is an answer"
    correct: true
  - text: "The address from 10.0.1.53: dockerd moves on after an NXDOMAIN"
    why: "Only SERVFAIL, REFUSED and no reply move on to the next server."
  - text: "Whichever server replies first: dockerd asks both at once"
    why: "It asks them one at a time, in order."
  - text: "SERVFAIL, because the servers disagree"
    why: "dockerd never compares answers; it returns the first one that isn't SERVFAIL or REFUSED."
explain: "`forwardExtDNS` continues only on SERVFAIL, REFUSED or no answer. List servers that know the same names, or put the one that knows more first."
```

### Internal networks

An internal network has no gateway, and the docs' promise is that nothing leaves. DNS included:

```console runnable
$ docker network create --internal vault; docker network inspect -f '{{json .IPAM.Config}}' vault
db96f7bccd5b102ecf5eb6ebcf15914bba64c3e0d4ec5f4f698aa5d8df20c136
[{"Subnet":"172.21.0.0/16","Gateway":"172.21.0.1"}]
$ docker run -d --name sealed --network vault alpine:3.22 sleep 1d; docker exec sealed ip route
a07f44788423c44c51dfc76dfa8a47dfe13132e3626a905db1cd229966848010
172.21.0.0/16 dev eth0 scope link  src 172.21.0.2
$ docker exec sealed grep -E '^# ExtServers' /etc/resolv.conf; pid=$(docker inspect -f '{{.State.Pid}}' sealed); sudo nsenter -t $pid -n dig @127.0.0.11 mirror.switchyard-linux +noall +comments | grep -o 'status: [A-Z]*'; sudo nsenter -t $pid -n dig @127.0.0.11 sealed +short
# ExtServers: [host(127.0.0.11)]
status: SERVFAIL
172.21.0.2
```

- `ip route` has only the subnet: no default route.
- `ExtServers` still lists `host(127.0.0.11)`, yet `mirror.switchyard-linux` is SERVFAIL. dockerd skipped the upstream rather than reach outside from the host's namespace on behalf of an internal container. Names on the network still work.

The rule is the `if !proxyDNS && extDNS.HostLoopback` check at the top of `forwardExtDNS`, quoted above: when `proxyDNS` is false, `HostLoopback` servers are skipped. The comment explains why servers given with `--dns` aren't: they're dialed from the container's namespace, where they either work because the server is on the network, or fail. Both cases:

```console runnable
$ docker run -d --name sealed2 --network vault --dns 172.19.0.3 alpine:3.22 sleep 1d; pid=$(docker inspect -f '{{.State.Pid}}' sealed2); sudo nsenter -t $pid -n dig @127.0.0.11 db.corp.example +noall +comments | grep -o 'status: [A-Z]*'; cat /tmp/dns.log
e2151c776c5e2140a1b9b51ff47330b081299f2a3a2cafe70e0ec9a3450d164a
status: SERVFAIL
$ grep 'connect failed' /var/log/dockerd.log | tail -1
time="2026-09-30T22:14:36.038547382Z" level=warning msg="[resolver] connect failed" error="dial udp 172.19.0.3:53: connect: network is unreachable"
$ sudo python3 ~/fakedns.py 172.21.0.1 onnet answer 10.0.0.9 >> /tmp/dns.log 2>&1 & docker run -d --name sealed3 --network vault --dns 172.21.0.1 alpine:3.22 sleep 1d
3aa3b926767510502df287a9a90e781b9c4b02f14e9230bd1c8836563e10cde0
$ pid=$(docker inspect -f '{{.State.Pid}}' sealed3); sudo nsenter -t $pid -n dig @127.0.0.11 db.corp.example +short; cat /tmp/dns.log
10.0.0.9
onnet: db.corp.example. A from 172.21.0.4
```

- `sealed2` asked `172.19.0.3`, which is off the network: SERVFAIL, and the stand-in's log stayed empty. The daemon log, at `warning` level, says why: `dial udp 172.19.0.3:53: connect: network is unreachable`. Dialing a UDP socket looks up the route, and the container has none for that address.
- `sealed3` asked a server on the network's own subnet, `172.21.0.1`, the bridge's address on node1. That worked, from `172.21.0.4`, `sealed3`'s address. A DNS server running as a container on the internal network works the same way.

`proxyDNS` is decided by whether any endpoint has a gateway, and it's updated as the container joins and leaves networks (from the source, `sandbox.go`):

```go
// hasExternalAccess returns true if any of sb's Endpoints appear to have external
// network access.
func (sb *Sandbox) hasExternalAccess() bool {
	for _, ep := range sb.Endpoints() {
		nw := ep.getNetwork()
		if nw.Internal() || nw.Type() == "null" || nw.Type() == "host" {
			continue
		}
		if v4, v6 := ep.hasGatewayOrDefaultRoute(); v4 || v6 {
			return true
		}
	}
	return false
}
```

```console runnable
$ docker network connect appnet sealed; pid=$(docker inspect -f '{{.State.Pid}}' sealed); sudo nsenter -t $pid -n dig @127.0.0.11 mirror.switchyard-linux +short
172.19.0.2
$ docker network disconnect appnet sealed; pid=$(docker inspect -f '{{.State.Pid}}' sealed); sudo nsenter -t $pid -n dig @127.0.0.11 mirror.switchyard-linux +noall +comments | grep -o 'status: [A-Z]*'
status: SERVFAIL
```

Connected to `appnet`, `sealed` has a gateway and forwarding through the host works; disconnected, it's SERVFAIL again.

```quiz
id: internal-upstream
question: "A container is only on an `--internal` network. Its resolv.conf says `# ExtServers: [host(10.0.0.2)]`. What does it get for `example.com`?"
options:
  - text: "SERVFAIL: dockerd skips upstreams it would reach from the host's namespace when the container has no gateway"
    correct: true
  - text: "The real answer: dockerd forwards from the host, which has a route"
    why: "That's exactly what `proxyDNS=false` prevents."
  - text: "NXDOMAIN"
    why: "No upstream is asked, so there's no NXDOMAIN to pass on; the result is SERVFAIL."
  - text: "A timeout, after 4 seconds"
    why: "The server is skipped, not tried; the answer is immediate."
explain: "`forwardExtDNS` skips `HostLoopback` servers when `proxyDNS` is false. Give the container a DNS server on the internal network with `--dns` instead."
```

## Short names and ndots

Back to the question the stand-in never saw. `probe` asked for `nosuchname` and got an empty answer, and nothing went upstream. The rule is at the end of `serveDNS` (from the source, `resolver.go`):

```go
	// If the user sets ndots > 0 explicitly and the query is
	// in the root domain don't forward it out. We will return
	// failure and let the client retry with the search domain
	// attached.
	if (queryType == dns.TypeA || queryType == dns.TypeAAAA) && r.backend.NdotsSet() &&
		!strings.Contains(strings.TrimSuffix(queryName, "."), ".") {
		resp = createRespMsg(query)
	} else {
		resp = r.forwardExtDNS(ctx, w.LocalAddr().Network(), w.RemoteAddr(), query)
	}
```

For an A or AAAA query for a name with no dot, that no container has, dockerd answers "no records" itself when `NdotsSet()` is true, "and let the client retry with the search domain attached". Otherwise it forwards. `NdotsSet` is decided when the container's `resolv.conf` is built (from the source, `sandbox_dns_unix.go`):

```go
	// Work out whether ndots has been set from host config or overrides.
	_, sb.ndotsSet = rc.Option("ndots")
```

`rc` there is the host's file with the container's overrides applied. So the rule is on whenever an `ndots` option comes from **anywhere**: the host's file or `--dns-option`. The code comment says "sets ndots > 0 explicitly", but the check doesn't look at the value, and the sandbox shows it: node1's own file has `ndots:0`, so every container here has the rule on, and `probe`'s file says so:

```console runnable
$ sudo python3 ~/fakedns.py 172.19.0.3 up answer 10.0.0.1 >> /tmp/up.log 2>&1 & echo started
started
$ docker exec probe tail -4 /etc/resolv.conf
# Based on host file: '/etc/resolv.conf' (internal resolver)
# ExtServers: [172.19.0.3]
# Overrides: [nameservers]
# Option ndots from: host
$ pid=$(docker inspect -f '{{.State.Pid}}' probe); sudo nsenter -t $pid -n dig @127.0.0.11 nosuchname +noall +comments | grep -E 'status|flags'; sudo nsenter -t $pid -n dig @127.0.0.11 nosuchname AAAA +noall +comments | grep -o 'status: [A-Z]*'; cat /tmp/up.log
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 7019
;; flags: qr rd ra; QUERY: 1, ANSWER: 0, AUTHORITY: 0, ADDITIONAL: 0
status: NOERROR
```

`# Option ndots from: host`, NOERROR with no answer for both types, and an empty log. Now a container whose options come only from a flag that doesn't mention ndots. `--dns-option` replaces the whole options list, so the host's `ndots:0` is gone and Docker adds its own:

```console runnable
$ docker run -d --name nd --network appnet --dns 172.19.0.3 --dns-option timeout:2 alpine:3.22 sleep 1d; docker exec nd grep -v '^#' /etc/resolv.conf; docker exec nd tail -4 /etc/resolv.conf
e6d19cb07d58b7cdd031740eb4e17376ffa52b850a6edaa12f0e7bfafabc258a

nameserver 127.0.0.11
options timeout:2 ndots:0

# Based on host file: '/etc/resolv.conf' (internal resolver)
# ExtServers: [172.19.0.3]
# Overrides: [nameservers options]
# Option ndots from: internal
$ pid=$(docker inspect -f '{{.State.Pid}}' nd); sudo nsenter -t $pid -n dig @127.0.0.11 nosuchname +noall +comments | grep -o 'status: [A-Z]*'; cat /tmp/up.log
status: NXDOMAIN
up: nosuchname. A from 172.18.0.7
```

The file looks the same (`options timeout:2 ndots:0`), but `# Option ndots from: internal` means Docker added `ndots:0` itself, and `NdotsSet` is false. `nosuchname.` went upstream and came back NXDOMAIN. On an ordinary host, whose `/etc/resolv.conf` has no `ndots` line, that's what every container does: single-label names nobody on the network has are sent to the upstream servers.

The two answers mean different things to a resolver library. NXDOMAIN says the name doesn't exist. NOERROR with no records says the name exists but has no record of that type (called NODATA), and glibc goes on to try the search domains after it.

### Search domains in musl and glibc

`ndots` is a resolver library setting (from the docs: resolv.conf(5)):

> ndots:n — Sets a threshold for the number of dots which must appear in a name given to res_query(3) (see resolver(3)) before an initial absolute query will be made. The default for n is 1, meaning that if there are any dots in a name, the name will be tried first as an absolute name before any search list elements are appended to it. The value for this option is silently capped to 15.

Docker writes `ndots:0` into every container on a user-defined network (`ResolverOptions` in `resolver.go` returns `["ndots:0"]`), so every name, even one with no dots, is tried as it is first. That keeps container names fast: `web` is asked as `web`, not `web.<search domain>` first. What happens next depends on the C library. Alpine uses musl:

```console runnable
$ : > /tmp/up.log; docker run -d --name s0 --network appnet --dns 172.19.0.3 --dns-search corp.example alpine:3.22 sleep 1d; docker exec s0 grep -E '^(search|options)' /etc/resolv.conf
8cbf7037eb1086bf2840c8ec2a486d49a21dec11fa6eebb39173a60926e36893
search corp.example
options ndots:0
$ docker exec s0 getent hosts db; echo $?; cat /tmp/up.log
2
```

`search corp.example` is in the file, and `getent hosts db` failed with nothing sent upstream. musl never tried `db.corp.example` (from the source: musl, `lookup_name.c`):

```c
	/* Count dots, suppress search when >=ndots or name ends in
	 * a dot, which is an explicit request for global scope. */
	for (dots=l=0; name[l]; l++) if (name[l]=='.') dots++;
	if (dots >= conf.ndots || name[l-1]=='.') *search = 0;
```

With `ndots:0`, `dots >= conf.ndots` is always true, so musl empties the search list: a musl program in a Docker container never uses a search domain unless `ndots` is raised. It asked for `db` as it is, and dockerd's ndots rule answered "no records" locally. Raise `ndots` to 1:

```console runnable
$ docker run -d --name s1 --network appnet --dns 172.19.0.3 --dns-search corp.example --dns-option ndots:1 alpine:3.22 sleep 1d; docker exec s1 grep -E '^(search|options)' /etc/resolv.conf; docker exec s1 tail -1 /etc/resolv.conf
8e12b1335c3b4b12f9fd7d3232baa534b598af7e49e404f93e2b320a85c0a80c
search corp.example
options ndots:1
# Option ndots from: override
$ docker exec s1 getent hosts db; cat /tmp/up.log
10.0.0.1          db.corp.example  db.corp.example db
up: db.corp.example. AAAA from 172.18.0.9
up: db.corp.example. A from 172.18.0.9
$ : > /tmp/up.log; docker exec s1 getent hosts web; cat /tmp/up.log
10.0.0.1          web.corp.example  web.corp.example web
up: web.corp.example. AAAA from 172.18.0.9
up: web.corp.example. A from 172.18.0.9
$ : > /tmp/up.log; docker exec s1 getent hosts web.; docker exec s1 getent hosts web.appnet; cat /tmp/up.log
172.18.0.2        web  web web.
172.18.0.2        web.appnet  web.appnet
```

- `db` now has fewer dots than `ndots`, so musl tried the search domain first: `db.corp.example`, A and AAAA at once, and got `10.0.0.1`.
- **`web` resolved to `10.0.0.1` too**, not to the container: musl asked for `web.corp.example` first, and the upstream had an answer. The stand-in answers every name under `corp.example`, a wildcard, which real corporate DNS sometimes has too. With `ndots` raised, a search domain can shadow container names.
- A trailing dot (`web.`) or the network-qualified name (`web.appnet`, which has a dot) skip the search list and reach the container. Nothing went upstream for them.

Debian's glibc, with the same flags as `s0` (search domain, `ndots:0` from the host):

```console runnable
$ : > /tmp/up.log; docker run --rm --network appnet --dns 172.19.0.3 --dns-search corp.example debian:bookworm-slim getent hosts db; cat /tmp/up.log
10.0.0.1        db.corp.example
up: db.corp.example. AAAA from 172.18.0.10
up: db.corp.example. A from 172.18.0.10
$ : > /tmp/up.log; docker run --rm --network appnet --dns 172.19.0.3 --dns-search corp.example debian:bookworm-slim getent hosts web; cat /tmp/up.log
172.18.0.2      web
up: web.corp.example. AAAA from 172.18.0.10
$ : > /tmp/up.log; docker run --rm --network appnet --dns 172.19.0.3 --dns-search corp.example --dns-option timeout:2 debian:bookworm-slim getent hosts nosuchname; echo $?; cat /tmp/up.log
10.0.0.1        nosuchname.corp.example
0
up: nosuchname. AAAA from 172.18.0.10
up: nosuchname.corp.example. AAAA from 172.18.0.10
up: nosuchname. A from 172.18.0.10
up: nosuchname.corp.example. A from 172.18.0.10
```

- `db` **worked** on glibc where musl failed. glibc asked `db` as it is (dockerd answered "no records" locally, so the log doesn't show it; the loopback capture below does), then went on to the search list: `db.corp.example`.
- `web` returned the container. glibc's `getent hosts` asks for IPv6 first: `web` AAAA got "no records" from dockerd, so glibc tried `web.corp.example` AAAA upstream (in the log), found nothing, then asked `web` A and got the container's address.
- With `timeout:2` replacing the options, the ndots rule is off. `nosuchname.` went upstream and got NXDOMAIN, then `nosuchname.corp.example` got `10.0.0.1`: four queries in the log, AAAA before A for each name.

The upstream log shows only what left the node. To see every query each library sent to `127.0.0.11`, capture on the container's loopback. The DNAT rule rewrites the port before the packet reaches `lo`, so a filter on port 53 would miss the queries: filter on the address instead, and `-T domain` makes tcpdump decode them as DNS on the random port:

```console runnable
$ sudo python3 ~/fakedns.py 172.19.0.3 up answer 10.0.0.1 >> /tmp/up.log 2>&1 & echo started
started
$ docker run -d --name s0 --network appnet --dns 172.19.0.3 --dns-search corp.example alpine:3.22 sleep 1d; docker run -d --name g0 --network appnet --dns 172.19.0.3 --dns-search corp.example debian:bookworm-slim sleep 1d
cc378cfd00a299806741f36d9e037feac2b49430d2d57c4762313380c85a0897
6e955a6d798e3087be23adec0bffa7d818ea530d66ddcf4c4152813168769113
$ pid=$(docker inspect -f '{{.State.Pid}}' s0); sudo nsenter -t $pid -n tcpdump -i lo -n -l -T domain 'udp and dst host 127.0.0.11' 2>/dev/null > /tmp/s0.pcap.txt & sleep 1; docker exec s0 getent hosts db; sleep 1; kill $!; cut -d' ' -f2- /tmp/s0.pcap.txt
IP 127.0.0.1.34756 > 127.0.0.11.52098: 51578+ AAAA? db. (20)
IP 127.0.0.1.33320 > 127.0.0.11.52098: 14278+ A? db. (20)
$ pid=$(docker inspect -f '{{.State.Pid}}' g0); sudo nsenter -t $pid -n tcpdump -i lo -n -l -T domain 'udp and dst host 127.0.0.11' 2>/dev/null > /tmp/g0.pcap.txt & sleep 1; docker exec g0 getent hosts db; sleep 1; kill $!; cut -d' ' -f2- /tmp/g0.pcap.txt; cat /tmp/up.log
10.0.0.1        db.corp.example
IP 127.0.0.1.56595 > 127.0.0.11.45177: 11863+ AAAA? db. (20)
IP 127.0.0.1.50071 > 127.0.0.11.45177: 24809+ AAAA? db.corp.example. (33)
IP 127.0.0.1.42567 > 127.0.0.11.45177: 36039+ A? db. (20)
IP 127.0.0.1.33114 > 127.0.0.11.45177: 5640+ A? db.corp.example. (33)

up: db.corp.example. AAAA from 172.18.0.5
up: db.corp.example. A from 172.18.0.5
$ : > /tmp/up.log; pid=$(docker inspect -f '{{.State.Pid}}' g0); sudo nsenter -t $pid -n tcpdump -i lo -n -l -T domain 'udp and dst host 127.0.0.11' 2>/dev/null > /tmp/g0.pcap.txt & sleep 1; docker exec g0 getent hosts web; sleep 1; kill $!; cut -d' ' -f2- /tmp/g0.pcap.txt; cat /tmp/up.log
172.18.0.2      web
IP 127.0.0.1.48410 > 127.0.0.11.45177: 32362+ AAAA? web. (21)
IP 127.0.0.1.46153 > 127.0.0.11.45177: 30104+ AAAA? web.corp.example. (34)
IP 127.0.0.1.58087 > 127.0.0.11.45177: 36106+ A? web. (21)

up: web.corp.example. AAAA from 172.18.0.5
$ docker rm -f -v s0 g0
s0
g0
```

- musl (`s0`) sent `AAAA? db.` and `A? db.`, and nothing else. `+` after the query ID means "recursion desired", and `(20)` is the message size in bytes. Both went to port 52098, the DNAT target in `s0` (`g0` has its own, 45177), and dockerd answered both locally with the ndots rule, so `getent` printed nothing.
- glibc (`g0`) asked `db.` then `db.corp.example.`, for AAAA and then for A. The two `db.` queries never left the node; the two `db.corp.example.` queries are the pair in the upstream log.
- For `web`, glibc stopped after `A? web.`: that one had an answer. The `AAAA? web.corp.example.` in between is the search it made after `web` had no IPv6 address.

| Library | `ndots:0`, search domain set | Short name that isn't a container |
| --- | --- | --- |
| musl (Alpine) | Search list never used | Fails, unless `ndots` is raised |
| glibc (Debian, Ubuntu) | Name as it is first, then the search list | Found through the search domain |

```quiz
id: musl-search
question: "An Alpine container on a user-defined network runs with `--dns-search corp.example` and no other DNS flags. `getent hosts db` fails although `db.corp.example` exists. Why?"
options:
  - text: "Docker's `ndots:0` makes musl skip the search list, so it only ever asks for `db`"
    correct: true
  - text: "The embedded DNS server strips search domains from queries"
    why: "Search domains are applied by the client's C library; dockerd only sees the names it's asked."
  - text: "`--dns-search` only works on the default bridge"
    why: "The `search` line is in the file; musl just doesn't use it with `ndots:0`."
  - text: "The upstream server needs `--dns` to be set as well"
    why: "The query for `db.corp.example` is never sent at all."
explain: "musl's `name_from_dns_search` empties the search list when a name has at least `ndots` dots, which with `ndots:0` is always. Add `--dns-option ndots:1`, or use the full name."
```

## Limits

### Big answers: truncation and TCP

A DNS message over UDP is limited to 512 bytes, unless the client adds an EDNS option that advertises a bigger buffer. dig adds one; `+qr` prints the query it sent as well as the answer:

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -t $pid -n dig @127.0.0.11 web +qr | grep -E 'EDNS|MSG SIZE|^web'
; EDNS: version: 0, flags:; udp: 1232
web.			600	IN	A	172.18.0.2
;; MSG SIZE  rcvd: 40
```

- `; EDNS: version: 0, flags:; udp: 1232` is from the query: dig can take 1232 bytes over UDP.
- There's only one `EDNS` line: dockerd's answer carries no EDNS option of its own.
- `MSG SIZE rcvd: 40`: a 12-byte header, the question (`web.` in 5 bytes, plus type and class) and one A record of 19 bytes, with the name `web.` written out in full.

musl's resolver, in Alpine, adds no EDNS option, so its limit is 512 bytes. A name shared by many containers makes a big answer, so give one alias to 32 containers:

```console runnable
$ for i in $(seq 1 32); do docker run -d --name m$i --network appnet --network-alias many alpine:3.22 sleep 1d >/dev/null; done; docker network inspect -f '{{len .Containers}}' appnet
37
$ pid=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -t $pid -n dig @127.0.0.11 many +noall +comments +stats | grep -E 'flags|MSG SIZE|SERVER'
;; flags: qr rd ra; QUERY: 1, ANSWER: 32, AUTHORITY: 0, ADDITIONAL: 0
;; SERVER: 127.0.0.11#53(127.0.0.11) (UDP)
;; MSG SIZE  rcvd: 662
```

- `37`: the 32 new containers plus the five already on `appnet`.
- `+noall +comments +stats` prints only the header comments and the statistics at the end. The `grep` keeps three of those lines.
- `flags: qr rd ra` and `ANSWER: 32`: all 32 addresses came back. `qr` marks a response, `rd` echoes the client's "recursion desired", and `ra` says recursion is available.
- `SERVER: 127.0.0.11#53(127.0.0.11) (UDP)`: over UDP, because dig advertised a buffer bigger than the answer.
- `MSG SIZE rcvd: 662`: the answer's size in bytes. 662 = 22 + 32 × 20. The header is 12 bytes and the question (`many.` plus type and class) 10, so 22; each A record is 20 bytes: the name `many.` written out in full (6 bytes), type, class, TTL and length (10), and the address (4).

Without EDNS, the limit is 512 bytes:

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -t $pid -n dig @127.0.0.11 many +noedns +ignore +noall +comments +stats | grep -E 'flags|MSG SIZE|SERVER'
;; flags: qr tc rd ra; QUERY: 1, ANSWER: 30, AUTHORITY: 0, ADDITIONAL: 0
;; SERVER: 127.0.0.11#53(127.0.0.11) (UDP)
;; MSG SIZE  rcvd: 502
$ pid=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -t $pid -n dig @127.0.0.11 many +noedns | grep -E 'Truncated|flags|MSG SIZE|SERVER'
;; Truncated, retrying in TCP mode.
;; flags: qr rd ra; QUERY: 1, ANSWER: 32, AUTHORITY: 0, ADDITIONAL: 0
;; SERVER: 127.0.0.11#53(127.0.0.11) (TCP)
;; MSG SIZE  rcvd: 662
$ pid=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -t $pid -n dig @127.0.0.11 many +bufsize=300 +ignore +noall +comments +stats | grep -E 'flags|MSG SIZE'
;; flags: qr tc rd ra; QUERY: 1, ANSWER: 30, AUTHORITY: 0, ADDITIONAL: 0
;; MSG SIZE  rcvd: 502
```

- `+noedns` sends the query without an EDNS option. `+ignore` tells dig to keep a truncated answer instead of retrying over TCP.
- `flags: qr tc rd ra` and `ANSWER: 30`: dockerd dropped two records and set `tc`, "truncated". The answer is 502 bytes: 22 + 30 × 16. The records are 16 bytes now because the name is written once and each record points back to it with a 2-byte pointer (name compression). A 31st record would make 518 bytes, over 512.
- Without `+ignore`, dig prints `;; Truncated, retrying in TCP mode.` and asks again over TCP: `(TCP)`, 32 answers, 662 bytes. dockerd listens on TCP too, through the second DNAT rule.
- `+bufsize=300` advertises a 300-byte buffer with EDNS. That is below 512, and dockerd still used 512: 30 answers, `tc`, 502 bytes.
- To ask over TCP from the start, give dig `+tcp` (from the docs: dig(1)).

The rule is in `serveDNS`, for the answers dockerd makes itself (from the source, `resolver.go`):

```go
	if resp != nil {
		// We are the authoritative DNS server for this request so it's
		// on us to truncate the response message to the size limit
		// negotiated by the client.
		maxSize := dns.MinMsgSize
		if w.LocalAddr().Network() == "tcp" {
			maxSize = dns.MaxMsgSize
		} else {
			if optRR := query.IsEdns0(); optRR != nil {
				if udpsize := int(optRR.UDPSize()); udpsize > maxSize {
					maxSize = udpsize
				}
			}
		}
		resp.Truncate(maxSize)
		span.AddEvent("found local record", trace.WithAttributes(
			attribute.String("libnet.resolver.resp", resp.String()),
```

`dns.MinMsgSize` is 512 and `dns.MaxMsgSize` is 65535, the limit for TCP. A client's EDNS size only counts when it's bigger than 512, which is why 300 got 512. The sizes show that the truncated answer was also compressed: 16-byte records instead of 20. Answers from an upstream server don't go through this code; `forwardExtDNS` only switches compression on for them (`resp.Compress = true`).

A real client does the same retry. musl, in Alpine, asks for `A` and `AAAA` at once:

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -t $pid -n tcpdump -i lo -n -c 6 'port 53' 2>/dev/null & sleep 1; docker exec client getent hosts many; wait
172.18.0.24       many  many
22:36:14.453892 IP 127.0.0.11.53 > 127.0.0.1.42355: 48393 0/0/0 (22)
22:36:14.454083 IP 127.0.0.11.53 > 127.0.0.1.33781: 40724| 30/0/0 A 172.18.0.37, A 172.18.0.16, A 172.18.0.15, A 172.18.0.35, A 172.18.0.26, A 172.18.0.7, A 172.18.0.38, A 172.18.0.22, A 172.18.0.34, A 172.18.0.14, A 172.18.0.30, A 172.18.0.27, A 172.18.0.31, A 172.18.0.17, A 172.18.0.19, A 172.18.0.10, A 172.18.0.24, A 172.18.0.33, A 172.18.0.12, A 172.18.0.25, A 172.18.0.32, A 172.18.0.18, A 172.18.0.29, A 172.18.0.23, A 172.18.0.28, A 172.18.0.11, A 172.18.0.9, A 172.18.0.13, A 172.18.0.8, A 172.18.0.36 (502)
22:36:14.454169 IP 127.0.0.11.53 > 127.0.0.1.60182: Flags [S.], seq 2289714292, ack 2091642425, win 65483, options [mss 65495,sackOK,TS val 1344751648 ecr 2483670069,nop,wscale 7], length 0
22:36:14.454239 IP 127.0.0.11.53 > 127.0.0.1.60182: Flags [.], ack 25, win 512, options [nop,nop,TS val 1344751648 ecr 2483670070], length 0
22:36:14.454409 IP 127.0.0.11.53 > 127.0.0.1.60182: Flags [P.], seq 1:665, ack 25, win 512, options [nop,nop,TS val 1344751648 ecr 2483670070], length 664 40724 32/0/0 A 172.18.0.14, A 172.18.0.8, A 172.18.0.26, A 172.18.0.20, A 172.18.0.28, A 172.18.0.17, A 172.18.0.38, A 172.18.0.23, A 172.18.0.13, A 172.18.0.31, A 172.18.0.15, A 172.18.0.33, A 172.18.0.24, A 172.18.0.19, A 172.18.0.16, A 172.18.0.29, A 172.18.0.10, A 172.18.0.32, A 172.18.0.30, A 172.18.0.37, A 172.18.0.27, A 172.18.0.12, A 172.18.0.36, A 172.18.0.22, A 172.18.0.11, A 172.18.0.7, A 172.18.0.35, A 172.18.0.18, A 172.18.0.9, A 172.18.0.34, A 172.18.0.21, A 172.18.0.25 (662)
22:36:14.454458 IP 127.0.0.11.53 > 127.0.0.1.60182: Flags [F.], seq 665, ack 26, win 512, options [nop,nop,TS val 1344751648 ecr 2483670070], length 0
$ docker rm -f -v $(docker ps -aq --filter 'name=^m[0-9]+$') | wc -l
32
```

The filter `port 53` on `lo` catches only the replies: the queries were rewritten to dockerd's random ports before they reached `lo`, and the replies were rewritten back to port 53. `-c 6` stops after six packets, and `wait` waits for tcpdump to exit.

| Packet | What it is |
| --- | --- |
| `48393 0/0/0 (22)` | The reply to `AAAA? many`: 0 answers, 0 authority and 0 additional records, 22 bytes. None of the containers has an IPv6 address. |
| `40724| 30/0/0 A 172.18.0.37, …` | The reply to `A? many` over UDP: 30 answers. The `|` after the ID is how tcpdump shows the `tc` flag. |
| `Flags [S.]` | dockerd accepting a TCP connection on port 53: the client asked again over TCP. |
| `Flags [.], ack 25` | dockerd acknowledging the query: 2 bytes of length plus 22 bytes of query, then the SYN, make 25. |
| `Flags [P.], … length 664 40724 32/0/0` | The full answer, 32 records, with the same query ID 40724. 664 = a 2-byte length prefix + 662. |
| `Flags [F.], seq 665, ack 26` | dockerd closing its side. `ack 26` counts the client's own FIN, one more than 25: the client closed first. |

`getent` printed one address, from the full TCP answer. The shuffle means it's a different one each time.

### The 1024-query limit

dockerd forwards at most 1024 queries at once for a container (`maxConcurrent` in the constants shown earlier). To reach the limit you need queries that stay open, so the stand-in gets a mode that logs each query and never answers (`silent`), and a small script sends many queries at once:

```python
# Sends N A queries to 127.0.0.11 within about a second, then counts the replies by status.
#   python3 flood.py N
import collections, socket, struct, sys, time

n = int(sys.argv[1])
names = {0: "NOERROR", 2: "SERVFAIL", 3: "NXDOMAIN", 5: "REFUSED"}
sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
# room for every reply: SO_RCVBUFFORCE ignores net.core.rmem_max, and needs CAP_NET_ADMIN
sock.setsockopt(socket.SOL_SOCKET, 33, 16 << 20)  # 33 is SO_RCVBUFFORCE
start = time.time()
for i in range(n):
    qname = b"".join(bytes([len(p)]) + p.encode() for p in f"q{i}.corp.example".split(".")) + b"\0"
    sock.sendto(struct.pack("!HHHHHH", i, 0x0100, 1, 0, 0, 0) + qname + struct.pack("!HH", 1, 1), ("127.0.0.11", 53))
    if i % 50 == 49:
        time.sleep(0.01)  # in bursts of 50, so the server's socket buffer never overflows
print(f"sent {n} queries in {time.time() - start:.1f} s")
count, first, last = collections.Counter(), {}, {}
sock.settimeout(1)
while time.time() < start + 15:
    try:
        data = sock.recv(4096)
    except socket.timeout:
        continue
    status = names.get(struct.unpack("!H", data[2:4])[0] & 0xF, "other")
    count[status] += 1
    first.setdefault(status, time.time() - start)
    last[status] = time.time() - start
for status in sorted(count):
    print(f"{status}: {count[status]}, the first after {first[status]:.1f} s, the last after {last[status]:.1f} s")
print(f"no reply: {n - sum(count.values())}")
```

Each query asks for a different name, `q0.corp.example`, `q1.corp.example` and so on, with ID `i` and the "recursion desired" flag `0x0100`. The status is the low four bits of the reply's flags. The bursts and the big receive buffer are there so no query or reply is lost on the way, which would make the counts meaningless. The container `flood` uses the silent stand-in as its only upstream:

```console runnable
$ sudo python3 ~/fakedns.py 172.19.0.3 hole silent >> /tmp/hole.log 2>&1 & docker run -d --name flood --network appnet --dns 172.19.0.3 alpine:3.22 sleep 1d
3903241ff9cdeef6ffe83c4af08800f7452e2d5f8c3c708ff48f74706207d3c4
$ pid=$(docker inspect -f '{{.State.Pid}}' flood); sudo nsenter -t $pid -n python3 ~/flood.py 1000
sent 1000 queries in 0.2 s
SERVFAIL: 1000, the first after 4.0 s, the last after 4.2 s
no reply: 0
$ pid=$(docker inspect -f '{{.State.Pid}}' flood); sudo nsenter -t $pid -n python3 ~/flood.py 3000; sudo nsenter -t $pid -n nstat -az UdpRcvbufErrors
sent 3000 queries in 0.7 s
REFUSED: 952, the first after 4.5 s, the last after 4.7 s
SERVFAIL: 2048, the first after 4.0 s, the last after 8.2 s
no reply: 0
#kernel
UdpRcvbufErrors                 0                  0.0
$ grep 'concurrent queries' /var/log/dockerd.log | tail -2
time="2026-09-30T22:35:46.439871177Z" level=error msg="[resolver] more than 1024 concurrent queries"
time="2026-09-30T22:36:40.037671424Z" level=error msg="[resolver] more than 1024 concurrent queries"
$ wc -l < /tmp/hole.log
3048
```

- **1000 queries**, under the limit: every one was forwarded, waited 4 seconds (`extIOTimeout`) for a reply that never came, and got `SERVFAIL`, between 4.0 and 4.2 seconds after the start. There is no second upstream to try.
- **3000 queries**:
  - 1024 were forwarded at once and failed after 4 seconds, like before.
  - As each of them gave up, a waiting query took its place: another 1024, which failed 4 seconds later, up to 8.2 seconds. That makes 2048 `SERVFAIL`.
  - The other 952 waited 4 seconds for a free place and got none: `REFUSED`, between 4.5 and 4.7 seconds. They were sent between 0.5 and 0.7 seconds, and 4 seconds of waiting brings them to 4.5 to 4.7.
- `no reply: 0` and `UdpRcvbufErrors 0`: no packet was dropped for lack of buffer space in the container. `nstat -az` prints a kernel counter even when it's zero (`-a` absolute, `-z` zeros too).
- The log line is an error, printed at most once every 2 seconds (`logInterval`). The first of the two lines is from an earlier run of the same test.
- `3048` queries reached the stand-in: 1000 + 2048. The 952 refused queries never left the node.

The limit and both errors come from `forwardExtDNS` (from the source, `resolver.go`):

```go

		// limits the number of outstanding concurrent queries.
		semAcqCtx, cancelSemAcqCtx := context.WithTimeout(ctx, extIOTimeout)
		err := r.fwdSem.Acquire(semAcqCtx, 1)
		cancelSemAcqCtx()

		if err != nil {
			if errors.Is(err, context.DeadlineExceeded) {
				r.logInterval.Do(func() {
					r.log(ctx).Errorf("[resolver] more than %v concurrent queries", maxConcurrent)
				})
			}
			return new(dns.Msg).SetRcode(query, dns.RcodeRefused)
		}
		resp := func() *dns.Msg {
			defer r.fwdSem.Release(1)
			return r.exchange(ctx, proto, extDNS, query)
		}()
```

A query waits for a place for at most `extIOTimeout`, the same 4 seconds as the exchange itself. When that runs out, the answer is `REFUSED` and the next upstream server isn't tried. The semaphore `fwdSem` belongs to the `Resolver`, and each container's sandbox makes its own resolver (`sb.resolver = NewResolver(…)`, shown earlier), so each container has its own 1024 places.

```quiz
id: truncated
question: "A container asks the embedded DNS server over UDP, without EDNS, for the alias `many`, which 40 containers share. What does it get?"
options:
  - text: "30 addresses with the TC flag set, so the client should ask again over TCP to get all 40"
    correct: true
  - text: "All 40 addresses in one UDP packet"
    why: "Without EDNS the limit is 512 bytes; 40 records don't fit."
  - text: "SERVFAIL, because the answer is too big"
    why: "dockerd truncates the answer and sets TC; it doesn't fail."
  - text: "The first 30 addresses, and the other 10 on the next query"
    why: "Every answer is shuffled and truncated anew; nothing is carried over between queries."
explain: "dockerd truncates its own answers to 512 bytes for UDP without EDNS (to the EDNS size when it's bigger), sets TC, and answers the TCP retry in full. For a name as short as `many`, 30 compressed A records fit in 512 bytes."
```

```quiz
id: flood-refused
question: "An upstream DNS server stops answering. A container sends 3000 lookups for different names in under a second. What do the first 1024 and the last few hundred get?"
options:
  - text: "The first 1024 get SERVFAIL after about 4 s; the last ones get REFUSED after waiting 4 s for a free place"
    correct: true
  - text: "All 3000 get SERVFAIL after 4 s"
    why: "Only 1024 queries can be forwarded at once; a query that waits more than 4 s for a place gets REFUSED."
  - text: "The queries over 1024 are dropped without an answer"
    why: "They wait up to 4 s for a place, then get REFUSED."
  - text: "Other containers can't resolve names either until the flood ends"
    why: "Each container's sandbox has its own resolver, with its own limit."
explain: "A query needs one of 1024 places to be forwarded, and waits at most 4 s for one. The upstream's 4-second timeout frees places in batches, so some waiting queries get a place and fail with SERVFAIL 4 s later, and the rest get REFUSED."
```

## The debug log

With the daemon's debug mode on, dockerd logs what the resolver does with each query. Debug mode can be switched on with a reload, without restarting containers (the lesson *Daemon logs and debugging* in the Engine administration module covers it). `probe` still uses the stand-in, back in its normal mode:

```console runnable
$ jq '. + {debug: true}' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd reload; sleep 1; docker info -f '{{.Debug}}'
true
$ wc -l < /var/log/dockerd.log > ~/mark; pid=$(docker inspect -f '{{.State.Pid}}' probe); sudo nsenter -t $pid -n dig @127.0.0.11 web +short; sudo nsenter -t $pid -n dig @127.0.0.11 -x 172.18.0.2 +short
172.18.0.2
web.appnet.
$ tail -n +$(($(cat ~/mark)+1)) /var/log/dockerd.log | grep resolver
time="2026-09-30T22:37:27.035986418Z" level=debug msg="[resolver] lookup for web.: IP [172.18.0.2]"
time="2026-09-30T22:37:27.056467418Z" level=debug msg="[resolver] lookup for IP 2.0.18.172: name web.appnet"
```

`wc -l < … > ~/mark` saves the log's line count, and `tail -n +N` prints from line N on, so each `grep` sees only the lines the queries in between wrote.

- `[resolver] lookup for web.: IP [172.18.0.2]`: a name dockerd answered itself, with the addresses it found. The name has the trailing dot DNS adds.
- `[resolver] lookup for IP 2.0.18.172: name web.appnet`: a reverse lookup. `2.0.18.172` is the address reversed, as it appears in `2.0.18.172.in-addr.arpa`, and the name is `web.appnet` without the dot dig shows.

A forwarded query, from `probe` (upstream from `--dns`) and from `client` (upstream from the node's own file):

```console runnable
$ wc -l < /var/log/dockerd.log > ~/mark; pid=$(docker inspect -f '{{.State.Pid}}' probe); sudo nsenter -t $pid -n dig @127.0.0.11 db.corp.example +short
10.0.0.1
$ tail -n +$(($(cat ~/mark)+1)) /var/log/dockerd.log | grep resolver
time="2026-09-30T22:37:27.147025209Z" level=debug msg="[resolver] forwarding query" client-addr="udp:172.18.0.6:45645" dns-server="udp:172.19.0.3:53" question=";db.corp.example.\tIN\t A"
time="2026-09-30T22:37:27.149212376Z" level=debug msg="[resolver] received A record \"10.0.0.1\" for \"db.corp.example.\" from udp:172.19.0.3"
$ wc -l < /var/log/dockerd.log > ~/mark; pid=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -t $pid -n dig @127.0.0.11 mirror.switchyard-linux +short
172.19.0.2
$ tail -n +$(($(cat ~/mark)+1)) /var/log/dockerd.log | grep resolver
time="2026-09-30T22:37:27.250531043Z" level=debug msg="[resolver] forwarding query" client-addr="udp:127.0.0.1:34603" dns-server="udp:127.0.0.11:53" question=";mirror.switchyard-linux.\tIN\t A"
time="2026-09-30T22:37:27.252649793Z" level=debug msg="[resolver] received A record \"172.19.0.2\" for \"mirror.switchyard-linux.\" from udp:127.0.0.11"
```

| Field | `probe` | `client` |
| --- | --- | --- |
| `client-addr` | `udp:172.18.0.6:45645`: dockerd's socket in `probe`'s namespace, with `probe`'s address | `udp:127.0.0.1:34603`: a socket in the node's own namespace |
| `dns-server` | `udp:172.19.0.3:53`, the stand-in | `udp:127.0.0.11:53`, the node's own name server |
| `question` | `;db.corp.example.\tIN\t A`: the question in zone-file form, with tabs | `;mirror.switchyard-linux.\tIN\t A` |

`client` has no `--dns`, so its upstream is `host(127.0.0.11)` from node1's `/etc/resolv.conf`. node1 is itself a container, on a user-defined network of the Docker Engine that runs the lab, so its name server is that Engine's embedded DNS server: the name `mirror.switchyard-linux` is the lab's registry mirror, which only that server knows. The address `127.0.0.11` is also the inner resolver's own address, but it isn't filtered as "own address", because the check skips host entries (from the source, `resolver.go`):

```go
// filterExtServers removes the resolver's own address from extDNS if present,
// and returns the result.
func (r *Resolver) filterExtServers(extDNS []extDNSEntry) []extDNSEntry {
	result := make([]extDNSEntry, 0, len(extDNS))
	for _, e := range extDNS {
		if !e.HostLoopback {
			if ra, _ := netip.ParseAddr(e.IPStr); ra == r.listenAddress {
				log.G(context.TODO()).Infof("[resolver] not using own address (%s) as an external DNS server",
					r.listenAddress)
				continue
			}
		}
		result = append(result, e)
	}
	return result
}
```

A host entry is dialed from the node's namespace, where `127.0.0.11` is the outer Engine's server. On an ordinary Linux host, this line would show the host's name server from `/etc/resolv.conf`.

`received A record "…" for "…" from …` is logged for each A or AAAA record in the upstream's answer. The other outcomes:

```console runnable
$ wc -l < /var/log/dockerd.log > ~/mark; pid=$(docker inspect -f '{{.State.Pid}}' probe); sudo nsenter -t $pid -n dig @127.0.0.11 web TXT +noall +comments | grep -o 'status: [A-Z]*'
status: NXDOMAIN
$ tail -n +$(($(cat ~/mark)+1)) /var/log/dockerd.log | grep -A12 resolver
time="2026-09-30T22:37:27.361289168Z" level=debug msg="[resolver] query type TXT is not supported by the embedded DNS and will be forwarded to external DNS"
time="2026-09-30T22:37:27.362102959Z" level=debug msg="[resolver] forwarding query" client-addr="udp:172.18.0.6:38147" dns-server="udp:172.19.0.3:53" question=";web.\tIN\t TXT"
time="2026-09-30T22:37:27.364999043Z" level=debug msg="[resolver] external DNS udp:172.19.0.3 returned response with no answers:\n;; opcode: QUERY, status: NXDOMAIN, id: 44640\n;; flags: qr rd ra; QUERY: 1, ANSWER: 0, AUTHORITY: 0, ADDITIONAL: 0\n\n;; QUESTION SECTION:\n;web.\tIN\t TXT\n"
$ echo servfail > /tmp/up.mode; wc -l < /var/log/dockerd.log > ~/mark; pid=$(docker inspect -f '{{.State.Pid}}' probe); sudo nsenter -t $pid -n dig @127.0.0.11 db.corp.example +noall +comments | grep -o 'status: [A-Z]*'
status: SERVFAIL
$ tail -n +$(($(cat ~/mark)+1)) /var/log/dockerd.log | grep -A12 resolver
time="2026-09-30T22:37:27.450106376Z" level=debug msg="[resolver] forwarding query" client-addr="udp:172.18.0.6:39039" dns-server="udp:172.19.0.3:53" question=";db.corp.example.\tIN\t A"
time="2026-09-30T22:37:27.451055334Z" level=debug msg="[resolver] external DNS udp:172.19.0.3 returned failure:\n;; opcode: QUERY, status: SERVFAIL, id: 37416\n;; flags: qr rd ra; QUERY: 1, ANSWER: 0, AUTHORITY: 0, ADDITIONAL: 0\n\n;; QUESTION SECTION:\n;db.corp.example.\tIN\t A\n"
$ rm /tmp/up.mode; wc -l < /var/log/dockerd.log > ~/mark; pid=$(docker inspect -f '{{.State.Pid}}' probe); sudo nsenter -t $pid -n dig @127.0.0.11 nosuchname +short; sudo nsenter -t $pid -n dig @127.0.0.11 web AAAA +short
$ tail -n +$(($(cat ~/mark)+1)) /var/log/dockerd.log | grep resolver
time="2026-09-30T22:37:27.548903543Z" level=debug msg="[resolver] lookup for web.: IP []"
$ jq '.debug = false' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd reload; sleep 1; docker info -f '{{.Debug}}'
false
```

| Query | Log lines |
| --- | --- |
| `web TXT` | `query type TXT is not supported by the embedded DNS and will be forwarded to external DNS`, then `forwarding query`, then `external DNS udp:172.19.0.3 returned response with no answers:` followed by the whole answer (`status: NXDOMAIN`), with `\n` for each line break |
| `db.corp.example` with the stand-in failing | `forwarding query`, then `external DNS udp:172.19.0.3 returned failure:` with the answer (`status: SERVFAIL`). With a second upstream, the next `forwarding query` would follow. |
| `nosuchname` | Nothing. The ndots rule answers without a log line. |
| `web AAAA` | `lookup for web.: IP []`: a name dockerd knows, with no IPv6 address. |

The last command switches debug off. Deleting the key wouldn't: a reload leaves debug mode as it is when the key is absent.

## IPv6-only networks

A network can have no IPv4 at all. The server still lives at `127.0.0.11`, inside the container:

```console runnable
$ docker network create --ipv4=false --ipv6 v6only; docker network inspect -f '{{json .IPAM.Config}} {{.EnableIPv4}} {{.EnableIPv6}}' v6only
54138230b277d9f27430e6b56dfc177bf9d5ae9aa47d6868a8a746563349361f
[{"Subnet":"fdc5:4d9d:f7ae::/64","Gateway":"fdc5:4d9d:f7ae::1"}] false true
$ docker run -d --name six --network v6only nginx:alpine; docker run -d --name sixc --network v6only alpine:3.22 sleep 1d
5ebd014ccbc4aadfc643d16b58de161e866c8358b2240a422dc07bef8edddffe
3af5316874a5533b31dfeb46fba18d974e85b09bca95fd6d103f8868078f46ec
$ docker exec sixc ip addr show eth0; docker exec sixc ip -6 route; docker exec sixc ip -4 route
11: eth0@if466: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UP
    link/ether aa:08:5c:01:48:77 brd ff:ff:ff:ff:ff:ff
    inet6 fdc5:4d9d:f7ae::3/64 scope global flags 02
       valid_lft forever preferred_lft forever
    inet6 fe80::a808:5cff:fe01:4877/64 scope link tentative
       valid_lft forever preferred_lft forever
fdc5:4d9d:f7ae::/64 dev eth0  metric 256
fe80::/64 dev eth0  metric 256
default via fdc5:4d9d:f7ae::1 dev eth0  metric 1024
$ docker exec sixc grep -E '^(nameserver|options|# ExtServers)' /etc/resolv.conf
nameserver 127.0.0.11
options ndots:0
# ExtServers: [host(127.0.0.11)]
$ docker exec sixc getent hosts six
fdc5:4d9d:f7ae::2  six  six
$ pid=$(docker inspect -f '{{.State.Pid}}' sixc); sudo nsenter -t $pid -n dig @127.0.0.11 six AAAA +short; sudo nsenter -t $pid -n dig @127.0.0.11 six A +noall +comments | grep -o 'status: [A-Z]*, id\|ANSWER: [0-9]*'
fdc5:4d9d:f7ae::2
status: NOERROR, id
ANSWER: 0
$ pid=$(docker inspect -f '{{.State.Pid}}' sixc); sudo nsenter -t $pid -n dig @127.0.0.11 -x $(docker inspect -f '{{.NetworkSettings.Networks.v6only.GlobalIPv6Address}}' six) +short
six.v6only.
$ pid=$(docker inspect -f '{{.State.Pid}}' sixc); sudo nsenter -t $pid -n iptables -t nat -S DOCKER_OUTPUT; sudo nsenter -t $pid -n ip6tables -t nat -S
-N DOCKER_OUTPUT
-A DOCKER_OUTPUT -d 127.0.0.11/32 -p tcp -m tcp --dport 53 -j DNAT --to-destination 127.0.0.11:40171
-A DOCKER_OUTPUT -d 127.0.0.11/32 -p udp -m udp --dport 53 -j DNAT --to-destination 127.0.0.11:56388
-P PREROUTING ACCEPT
-P INPUT ACCEPT
-P OUTPUT ACCEPT
-P POSTROUTING ACCEPT
$ pid=$(docker inspect -f '{{.State.Pid}}' sixc); sudo nsenter -t $pid -n dig @::1 six +tries=1 +timeout=2 | grep -E 'connection|timed out|refused' | head -2
;; communications error to ::1#53: connection refused
$ docker rm -f -v six sixc >/dev/null; docker network rm v6only
v6only
```

- `--ipv4=false --ipv6` with no subnet: Docker picked a unique local `/64`, `fdc5:4d9d:f7ae::/64`, from its default IPv6 pool. `EnableIPv4` is `false`.
- `sixc` has no `inet` line and no IPv4 route: `ip -4 route` printed nothing. Its only addresses are `fdc5:4d9d:f7ae::3` and a link-local `fe80::` address (`tentative` while the kernel checks it's unique).
- The file still says `nameserver 127.0.0.11`: the loopback interface has `127.0.0.1/8` in every namespace, IPv4 or not, and the server's sockets are on `lo`.
- `getent hosts six` returned the IPv6 address. `dig … six A` got `NOERROR` with `ANSWER: 0`: the name exists, it has no IPv4 address, and the query isn't forwarded (the empty answer shown earlier for `web` AAAA, the other way round).
- The reverse lookup of the IPv6 address works: `six.v6only.`.
- The NAT rules are IPv4 only: `DOCKER_OUTPUT` holds the two DNAT rules, and the IPv6 NAT table is empty (only its four default policies). There is no IPv6 address for the server, and `dig @::1` gets `connection refused`: nothing listens on port 53 of `::1`.
- The upstream is still `host(127.0.0.11)`, the node's own server, dialed from the node's namespace as on any other network.

## Entries from --add-host

`--add-host` writes a line into the container's `/etc/hosts`, and nothing else:

```console runnable
$ docker run -d --name hosty --network appnet --dns 172.19.0.3 --add-host db.corp.example=10.9.9.9 alpine:3.22 sleep 1d; docker exec hosty grep corp /etc/hosts
24691c074d36b58c9104936958ca0f35da04544b87d5a4911a4a1e33c378c3f1
10.9.9.9	db.corp.example
$ docker exec hosty getent hosts db.corp.example; pid=$(docker inspect -f '{{.State.Pid}}' hosty); sudo nsenter -t $pid -n dig @127.0.0.11 db.corp.example +short; docker exec probe getent hosts db.corp.example
10.9.9.9          db.corp.example  db.corp.example
10.0.0.1
10.0.0.1          db.corp.example  db.corp.example
$ docker exec hosty nslookup db.corp.example
Server:		127.0.0.11
Address:	127.0.0.11:53

Non-authoritative answer:

Non-authoritative answer:
Name:	db.corp.example
Address: 10.0.0.1
$ docker rm -f -v hosty
hosty
```

- `getent hosts` in `hosty` returned `10.9.9.9`: the C library reads `/etc/hosts` before it asks DNS.
- The embedded DNS server, asked directly, returned the stand-in's `10.0.0.1`: it doesn't know about the entry.
- `probe`, on the same network, got `10.0.0.1` too: the entry belongs to `hosty` alone.
- BusyBox `nslookup` in `hosty` asks the DNS server and never reads `/etc/hosts`, so it printed `10.0.0.1`. The first `Non-authoritative answer:` heading belongs to the AAAA answer, which is empty.

The lesson *DNS, hostnames, and hosts entries* in the Networking module covers `--add-host` and the special `host-gateway` value.

## With the nftables firewall backend

The Engine can write its rules with nftables instead of iptables (the lesson *Filtering traffic to containers* in this module covers it). The resolver's rules change with it:

```console runnable
$ jq '. + {"firewall-backend": "nftables"}' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart; docker info -f '{{.FirewallBackend.Driver}}'
nftables
$ docker start web client >/dev/null; pid=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -t $pid -n nft list ruleset
table ip docker-dns {
	chain dns-dnat {
		type nat hook output priority dstnat; policy accept;
		ip daddr 127.0.0.11 udp dport 53 counter packets 0 bytes 0 dnat to 127.0.0.11:59897
		ip daddr 127.0.0.11 tcp dport 53 counter packets 0 bytes 0 dnat to 127.0.0.11:45629
	}

	chain dns-snat {
		type nat hook postrouting priority srcnat; policy accept;
		ip saddr 127.0.0.11 udp sport 59897 counter packets 0 bytes 0 snat to :53
		ip saddr 127.0.0.11 tcp sport 45629 counter packets 0 bytes 0 snat to :53
	}
}
$ pid=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -t $pid -n iptables -t nat -S | grep -c DOCKER; sudo nsenter -t $pid -n dig @127.0.0.11 web +short; sudo nsenter -t $pid -n nft list chain ip docker-dns dns-dnat | grep counter
0
172.18.0.2
		ip daddr 127.0.0.11 udp dport 53 counter packets 1 bytes 72 dnat to 127.0.0.11:59897
		ip daddr 127.0.0.11 tcp dport 53 counter packets 0 bytes 0 dnat to 127.0.0.11:45629
$ sudo sandbox-dockerd config-reset; docker info -f '{{.FirewallBackend.Driver}}'
iptables
```

- The backend is chosen at start, so the change needs a restart, and the containers have to be started again (they have no restart policy).
- In `client`'s namespace there is one table, `ip docker-dns`, with two chains:
  - `dns-dnat`, hooked on `output` at priority `dstnat`: the nftables form of `DOCKER_OUTPUT`, sending `127.0.0.11:53` to dockerd's ports 59897 (UDP) and 45629 (TCP).
  - `dns-snat`, hooked on `postrouting` at priority `srcnat`: the form of `DOCKER_POSTROUTING`, giving replies source port 53 again.
- There are no `DOCKER` chains in the container's iptables NAT table any more (`0`).
- The rules have counters: after one lookup, the UDP rule shows `packets 1 bytes 72`. Only the first packet of a connection goes through a NAT chain; later ones follow the conntrack entry.
- `sudo sandbox-dockerd config-reset` puts the lab's original `daemon.json` back and restarts, and the backend is iptables again.

The rules are the same four as with iptables (from the source, `resolver_unix.go`):

```go
	const dnatChain = "dns-dnat"
	tm.Create(nftables.BaseChain{
		Name:      dnatChain,
		ChainType: nftables.BaseChainTypeNAT,
		Hook:      nftables.BaseChainHookOutput,
		Priority:  nftables.BaseChainPriorityDstNAT,
	})
	tm.Create(nftables.Rule{
		Chain: dnatChain,
		Rule:  []string{"ip daddr", resolverIP, "udp dport", dnsPort, "counter dnat to", laddr},
	})
	tm.Create(nftables.Rule{
		Chain: dnatChain,
		Rule:  []string{"ip daddr", resolverIP, "tcp dport", dnsPort, "counter dnat to", ltcpaddr},
	})

	const snatChain = "dns-snat"
	tm.Create(nftables.BaseChain{
		Name:      snatChain,
		ChainType: nftables.BaseChainTypeNAT,
		Hook:      nftables.BaseChainHookPostrouting,
		Priority:  nftables.BaseChainPrioritySrcNAT,
	})
	tm.Create(nftables.Rule{
		Chain: snatChain,
		Rule:  []string{"ip saddr", resolverIP, "udp sport", ipPort, "counter snat to :" + dnsPort},
	})
	tm.Create(nftables.Rule{
		Chain: snatChain,
		Rule:  []string{"ip saddr", resolverIP, "tcp sport", tcpPort, "counter snat to :" + dnsPort},
	})
```

## Practice

```task
id: round-robin
title: One name, two servers
goal: "Create network **rr** and run **api1** and **api2** (alpine, `sleep 1d`) on it, both with the network alias **api**. A lookup of `api` on rr must return both their addresses."
hints:
  - "`--network-alias api` on each `docker run`."
  - "Check with `sudo nsenter -t <pid> -n dig +short @127.0.0.11 api`."
checks:
  - name: api resolves to exactly the addresses of api1 and api2
    run: pid=$(docker inspect -f '{{.State.Pid}}' api1); a=$(sudo nsenter -t $pid -n dig +short @127.0.0.11 api | sort | tr '\n' ' '); b=$(for c in api1 api2; do docker inspect -f '{{.NetworkSettings.Networks.rr.IPAddress}}' $c; done | sort | tr '\n' ' '); [ -n "$a" ] && [ "$a" = "$b" ] && echo both
    expect: both
solution: |
  docker network create rr
  docker run -d --name api1 --network rr --network-alias api alpine sleep 1d
  docker run -d --name api2 --network rr --network-alias api alpine sleep 1d
```

The next two tasks use a stand-in for a company DNS server, `~/lab/edns/corpdns.py`, which the setup writes and starts. It knows one name, `db.corp.example` (`10.0.0.5`), answers `NXDOMAIN` for every other name, and logs each question to `~/lab/edns/<address>.log` as `name type from client`, where type 1 is A and 28 is AAAA.

```task
id: search-domain
title: Short names from a company domain
goal: "Network **corp** has a container **web**, and a company DNS server listens on the node at `10.53.0.1`. Run an Alpine container **app** on corp (`sleep 1d`) in which `getent hosts db` finds `db.corp.example` through that server, while `getent hosts web` still finds the container web."
hints:
  - "`--dns 10.53.0.1` makes the server the upstream, and `--dns-search corp.example` adds the search domain."
  - "Alpine's musl skips the search list while `ndots` is 0, which is what Docker writes. `--dns-option ndots:1` makes it use the list for names without a dot."
  - "Test with `docker exec app getent hosts db`, and look at `~/lab/edns/10.53.0.1.log`."
setup: |
  mkdir -p /home/learner/lab/edns
  cat > /home/learner/lab/edns/corpdns.py <<'PY'
  # A stand-in for a company DNS server: db.corp.example is 10.0.0.5, every other name is NXDOMAIN.
  #   python3 corpdns.py ADDRESS  (logs each question to /home/learner/lab/edns/ADDRESS.log)
  import socket, struct, sys
  addr = sys.argv[1]
  log = open(f"/home/learner/lab/edns/{addr}.log", "a", buffering=1)
  sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
  sock.bind((addr, 53))
  while True:
      query, client = sock.recvfrom(4096)
      qid, flags = struct.unpack("!HH", query[:4])
      i, labels = 12, []
      while query[i]:
          labels.append(query[i + 1:i + 1 + query[i]].decode())
          i += 1 + query[i]
      qtype = struct.unpack("!H", query[i + 1:i + 3])[0]
      name = ".".join(labels).lower()
      log.write(f"{name} {qtype} from {client[0]}\n")
      answers = []
      if name == "db.corp.example" and qtype == 1:
          answers.append(b"\xc0\x0c" + struct.pack("!HHIH", 1, 1, 60, 4) + socket.inet_aton("10.0.0.5"))
      rcode = 0 if name == "db.corp.example" else 3
      header = struct.pack("!HHHHHH", qid, 0x8080 | (flags & 0x0100) | rcode, 1, len(answers), 0, 0)
      sock.sendto(header + query[12:i + 5] + b"".join(answers), client)
  PY
  docker network create --subnet 10.53.0.0/24 corp >/dev/null
  docker run -d --name web --network corp alpine sleep 1d >/dev/null
  rm -f /home/learner/lab/edns/10.53.0.1.log
  P=corpdns.py
  sudo pkill -f "[c]orpdns.py 10.53.0.1" || true
  sudo setsid -f python3 /home/learner/lab/edns/$P 10.53.0.1 > /dev/null 2>&1 < /dev/null
before: |
  P=corpdns.py
  pgrep -f "[c]orpdns.py 10.53.0.1" >/dev/null || sudo setsid -f python3 /home/learner/lab/edns/$P 10.53.0.1 > /dev/null 2>&1 < /dev/null
  sleep 1
checks:
  - name: app is an Alpine container on corp
    run: i=$(docker inspect -f '{{.Config.Image}}' app); n=$(docker inspect -f '{{range $n, $e := .NetworkSettings.Networks}}{{$n}}{{end}}' app); case "$i" in alpine*) echo "alpine $n";; *) echo "$i $n";; esac
    expect: alpine corp
  - name: db resolves to 10.0.0.5, asked of the company server by app
    run: a=$(docker exec app getent hosts db | awk '{print $1}'); ip=$(docker inspect -f '{{.NetworkSettings.Networks.corp.IPAddress}}' app); grep -q "^db.corp.example 1 from $ip$" /home/learner/lab/edns/10.53.0.1.log && echo "$a"
    expect: "10.0.0.5"
  - name: web still resolves to the container
    run: a=$(docker exec app getent hosts web | awk '{print $1}'); b=$(docker inspect -f '{{.NetworkSettings.Networks.corp.IPAddress}}' web); [ -n "$a" ] && [ "$a" = "$b" ] && echo container
    expect: container
solution: |
  docker run -d --name app --network corp --dns 10.53.0.1 --dns-search corp.example --dns-option ndots:1 alpine sleep 1d
```

```task
id: internal-dns
title: Names on an internal network
goal: "Network **locked** is internal, and the company DNS server listens on its bridge address `10.77.0.1`. Run **vault** (alpine, `sleep 1d`) on locked so that `getent hosts db.corp.example` works in it. locked must stay internal, and vault must have no other network."
hints:
  - "Without `--dns`, the only upstream is the node's own server, which is dialed from the node's namespace; on an internal network that's not allowed, so every forwarded name gets SERVFAIL."
  - "An upstream given with `--dns` is dialed from the container's own namespace, so a server on the internal network itself can be reached."
setup: |
  mkdir -p /home/learner/lab/edns
  cat > /home/learner/lab/edns/corpdns.py <<'PY'
  # A stand-in for a company DNS server: db.corp.example is 10.0.0.5, every other name is NXDOMAIN.
  #   python3 corpdns.py ADDRESS  (logs each question to /home/learner/lab/edns/ADDRESS.log)
  import socket, struct, sys
  addr = sys.argv[1]
  log = open(f"/home/learner/lab/edns/{addr}.log", "a", buffering=1)
  sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
  sock.bind((addr, 53))
  while True:
      query, client = sock.recvfrom(4096)
      qid, flags = struct.unpack("!HH", query[:4])
      i, labels = 12, []
      while query[i]:
          labels.append(query[i + 1:i + 1 + query[i]].decode())
          i += 1 + query[i]
      qtype = struct.unpack("!H", query[i + 1:i + 3])[0]
      name = ".".join(labels).lower()
      log.write(f"{name} {qtype} from {client[0]}\n")
      answers = []
      if name == "db.corp.example" and qtype == 1:
          answers.append(b"\xc0\x0c" + struct.pack("!HHIH", 1, 1, 60, 4) + socket.inet_aton("10.0.0.5"))
      rcode = 0 if name == "db.corp.example" else 3
      header = struct.pack("!HHHHHH", qid, 0x8080 | (flags & 0x0100) | rcode, 1, len(answers), 0, 0)
      sock.sendto(header + query[12:i + 5] + b"".join(answers), client)
  PY
  docker network create --internal --subnet 10.77.0.0/24 locked >/dev/null
  rm -f /home/learner/lab/edns/10.77.0.1.log
  P=corpdns.py
  sudo pkill -f "[c]orpdns.py 10.77.0.1" || true
  sudo setsid -f python3 /home/learner/lab/edns/$P 10.77.0.1 > /dev/null 2>&1 < /dev/null
before: |
  P=corpdns.py
  pgrep -f "[c]orpdns.py 10.77.0.1" >/dev/null || sudo setsid -f python3 /home/learner/lab/edns/$P 10.77.0.1 > /dev/null 2>&1 < /dev/null
  sleep 1
checks:
  - name: locked is still internal and vault is only on it
    run: echo "$(docker network inspect -f '{{.Internal}}' locked) $(docker inspect -f '{{range $n, $e := .NetworkSettings.Networks}}{{$n}}{{end}}' vault)"
    expect: "true locked"
  - name: db.corp.example resolves to 10.0.0.5, asked of the company server by vault
    run: a=$(docker exec vault getent hosts db.corp.example | awk '{print $1}'); ip=$(docker inspect -f '{{.NetworkSettings.Networks.locked.IPAddress}}' vault); grep -q "^db.corp.example 1 from $ip$" /home/learner/lab/edns/10.77.0.1.log && echo "$a"
    expect: "10.0.0.5"
  - name: vault has no default route
    run: docker exec vault ip -4 route | grep -c default
    expect: "0"
solution: |
  docker run -d --name vault --network locked --dns 10.77.0.1 alpine sleep 1d
```

```command
id: dig-in-netns
question: "The variable `pid` holds the main PID of container api1. From the node, ask Docker's DNS server in api1's network namespace for the name `web`, with `dig`."
accept:
  - nsenter -t $pid -n dig @127.0.0.11 web
  - nsenter --target $pid --net dig @127.0.0.11 web
  - sudo nsenter -t $pid -n dig @127.0.0.11 web
pattern: '^(sudo )?nsenter (-t|--target) \$pid (-n|--net) dig (\+short )?@127\.0\.0\.11 (\+short )?web$'
placeholder: nsenter …
```

```command
id: dig-tcp
question: "Same container, same `pid`: ask the embedded DNS server for `many` over TCP instead of UDP."
accept:
  - nsenter -t $pid -n dig @127.0.0.11 many +tcp
  - nsenter -t $pid -n dig +tcp @127.0.0.11 many
  - sudo nsenter -t $pid -n dig @127.0.0.11 many +tcp
pattern: '^(sudo )?nsenter (-t|--target) \$pid (-n|--net) dig (\+(tcp|vc) @127\.0\.0\.11 many|@127\.0\.0\.11 \+(tcp|vc) many|@127\.0\.0\.11 many \+(tcp|vc))$'
placeholder: nsenter …
```

```mistakes Common mistakes
- **Looking for a DNS server process in the container.** It is dockerd, reached through NAT rules inside the container's namespace.
- **Expecting names on the default bridge.** Containers there have no embedded DNS server; use a user-defined network.
- **Expecting round-robin DNS to balance load evenly.** Clients cache answers and reuse connections; the shuffle only spreads new lookups.
- **Adding a search domain to an Alpine container and nothing else.** musl ignores the search list while `ndots` is 0; add `--dns-option ndots:1`, and make sure the domain's server doesn't answer every name, or it will shadow container names.
- **Setting `--dns-option` for a timeout and losing the ndots rule.** Any `--dns-option` replaces the options; Docker then writes `ndots:0` itself, and short names that aren't containers go upstream.
- **Expecting an internal network to reach the host's name server.** Forwarding from the node's namespace is off there; give an upstream on the internal network with `--dns`.
- **Pointing `--dns` at `127.0.0.11`.** dockerd drops its own address from the upstream list, and forwarded names get SERVFAIL.
- **Testing with BusyBox `nslookup`.** It skips `/etc/hosts` and tries only the first search domain; use `getent hosts`, which resolves the way applications do.
- **Forgetting that `--add-host` is per container.** The line is in one container's `/etc/hosts`; the embedded DNS server and other containers never see it.
- **Treating REFUSED from 127.0.0.11 as a firewall problem.** It's the 1024-query limit: a client sending that many lookups at once to a slow upstream.
```
