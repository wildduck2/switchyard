---
id: packet-filtering
title: Filtering traffic to containers
summary: "Docker writes its own firewall rules, and rules you add in the usual places do not see traffic to containers. Read Docker's filter chains, put your own rules in `DOCKER-USER` where they run first, match the port the client asked for rather than the one DNAT produced, and do the same with the native nftables backend."
minutes: 20
objectives:
  - Read Docker's chains in the filter and raw tables and say what each one accepts or drops
  - Restrict a published port to chosen clients with a rule in DOCKER-USER
  - Match the original destination of a connection with conntrack after DNAT has rewritten it
  - Switch the Engine to the nftables backend and filter with a table of your own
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
---

## Docker's chains

The last lesson ended with a packet rewritten to a container's address and handed to the `filter` table's `FORWARD` chain. Docker hangs its own chains there:

```sh
docker run -d --name web -p 8080:80 nginx:alpine
iptables -S FORWARD
iptables -S DOCKER-FORWARD
iptables -S DOCKER
```

```console
-P FORWARD ACCEPT
-A FORWARD -j DOCKER-USER
-A FORWARD -j DOCKER-FORWARD
-N DOCKER-FORWARD
-A DOCKER-FORWARD -j DOCKER-CT
-A DOCKER-FORWARD -j DOCKER-INTERNAL
-A DOCKER-FORWARD -j DOCKER-BRIDGE
-A DOCKER-FORWARD -i docker0 -j ACCEPT
-N DOCKER
-A DOCKER -d 172.17.0.2/32 ! -i docker0 -o docker0 -p tcp -m tcp --dport 80 -j ACCEPT
-A DOCKER ! -i docker0 -o docker0 -j DROP
```

```diagram forward-chains
Every forwarded packet meets DOCKER-USER before any of Docker's own rules.
```

- `DOCKER-CT` accepts packets of connections that already exist, so replies flow freely.
- `DOCKER-INTERNAL` drops traffic into and out of `--internal` networks.
- `DOCKER-BRIDGE` sends traffic headed into a bridge to `DOCKER`, which accepts published container ports and drops everything else from outside that bridge. That drop is what isolates networks from each other.
- `-i docker0 -j ACCEPT` lets containers' own traffic out.

One more rule sits in the `raw` table, which runs before NAT:

```console
$ iptables -t raw -S PREROUTING
-A PREROUTING -d 172.17.0.2/32 ! -i docker0 -j DROP
```

A machine on the LAN that routes a packet straight to `172.17.0.2`, skipping the published port, is dropped here. `ip6tables` has the same chains for IPv6.

## DOCKER-USER: your rules, first

Docker creates `DOCKER-USER` empty, jumps to it before its own chains, and never changes it, so rules there survive `dockerd` restarts. It is the place for host policy about containers.

The catch is that DNAT has already happened. By the time the packet reaches `FORWARD`, its destination is `172.17.0.2:80`, not port 8080. A rule on `--dport 8080` never matches, and one on `--dport 80` would hit every container's port 80. Connection tracking remembers the connection as the client opened it, so match that instead:

```sh
iptables -I DOCKER-USER -p tcp -m conntrack --ctorigdstport 8080 ! --ctorigsrc 172.19.0.4 -j DROP
iptables -vnL DOCKER-USER
```

```console
Chain DOCKER-USER (1 references)
 pkts bytes target  prot opt in  out  source     destination
    0     0 DROP    tcp  --  *   *    0.0.0.0/0  0.0.0.0/0    ! ctorigsrc 172.19.0.4 ctorigdstport 8080
```

Now only node2 (`172.19.0.4`) reaches port 8080 from outside. The counters show how many packets each rule has matched, which is the quickest way to see whether a rule does anything.

Why `--ctorigsrc` and not `-s`? Both directions of a connection cross `FORWARD`: node2's packets to the container, and the container's answers, which come from `172.17.0.2`. A rule on `! -s 172.19.0.4` drops those answers, so node2 could not connect either. `--ctorigsrc` and `--ctorigdstport` describe the connection, not the packet, so they match both directions the same way.

Three things to keep in mind:

- **Keep rules to the published port.** Without `--ctorigdstport`, `! --ctorigsrc 172.19.0.4 -j DROP` also drops every connection a container opens to the internet, since the container is their original source.
- **`--ctorigdst`** matches the address the client used, for hosts with several addresses.
- **The node's own requests skip it.** `curl localhost:8080` goes through docker-proxy, which is not forwarded traffic.

Setting `"iptables": false` in `daemon.json` stops Docker writing rules at all. Published ports and container internet access then depend on rules you write yourself, so it is rarely what you want.

```quiz
id: ctorigdstport
question: "Why do DOCKER-USER rules match `--ctorigdstport 8080` instead of `--dport 8080` for a port published as `-p 8080:80`?"
options:
  - text: "DNAT has already changed the destination port to 80 when the packet reaches FORWARD"
    correct: true
  - text: "--dport only works in the nat table"
    why: --dport works in any table; it just sees the rewritten port here.
  - text: "Docker blocks --dport rules in DOCKER-USER"
    why: Docker does not inspect your rules.
explain: conntrack keeps both the original and the translated destination of every connection.
```

```task
id: allow-node2
title: Only node2 may connect
goal: "**web** publishes port 8080. Another machine, **outside**, is wired to node1 at `192.168.77.2` (run commands on it with `ip netns exec outside …`). Allow only node2 to reach port 8080 from other machines: requests from outside must be dropped. web must keep answering on node1's localhost and keep its own internet access."
hints:
  - "Rules go in `DOCKER-USER`, and must match the port the client asked for: `-m conntrack --ctorigdstport 8080`."
  - "The container's replies cross `DOCKER-USER` too, from its own address. `--ctorigsrc` matches the client in both directions."
  - "`getent hosts node2` gives node2's address."
  - "Try it: `ip netns exec outside curl --max-time 3 192.168.77.1:8080`."
setup: |
  docker rm -f web >/dev/null 2>&1
  docker run -d --name web -p 8080:80 nginx:alpine >/dev/null
  ip netns delete outside 2>/dev/null
  ip netns add outside
  ip link add out0 type veth peer name out1
  ip link set out1 netns outside
  ip addr add 192.168.77.1/24 dev out0
  ip link set out0 up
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
    run: ip netns exec outside curl -s -o /dev/null -w '%{http_code}' --max-time 3 192.168.77.1:8080
    expect: "000"
  - name: localhost:8080 still answers on node1
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 localhost:8080
    expect: "200"
  - name: web still reaches other machines
    run: docker exec web wget -q -T 3 -O /dev/null http://$(getent hosts mirror | cut -d' ' -f1):5000/v2/ && echo reached
    expect: reached
solution: iptables -I DOCKER-USER -p tcp -m conntrack --ctorigdstport 8080 ! --ctorigsrc $(getent hosts node2 | cut -d' ' -f1) -j DROP
```

## The nftables backend

Current Engines can write native nftables rules instead of going through iptables:

```sh
jq '. + {"firewall-backend": "nftables"}' /etc/docker/daemon.json > /tmp/daemon.json && mv /tmp/daemon.json /etc/docker/daemon.json
sandbox-dockerd restart
docker info -f '{{.FirewallBackend.Driver}}'
docker start web
nft list table ip docker-bridges
```

```console
nftables
table ip docker-bridges {
	…
	chain filter-FORWARD {
		type filter hook forward priority filter; policy accept;
		…
	}
	chain nat-prerouting-and-output {
		iifname != "docker0" tcp dport 8080 counter packets 0 bytes 0 dnat to 172.17.0.2:80 comment "DNAT"
	}
	chain raw-PREROUTING {
		type filter hook prerouting priority raw; policy accept;
		ip daddr 172.17.0.2 iifname != "docker0" counter packets 0 bytes 0 drop comment "DROP DIRECT ACCESS"
	}
	chain filter-forward-in__docker0 {
		ct state established,related counter packets 0 bytes 0 accept
		iifname "docker0" counter packets 0 bytes 0 accept comment "ICC"
		ip daddr 172.17.0.2 tcp dport 80 counter packets 0 bytes 0 accept
		counter packets 0 bytes 0 drop comment "UNPUBLISHED PORT DROP"
	}
	…
}
```

The same logic, in tables of Docker's own: `ip docker-bridges` and `ip6 docker-bridges`. There is **no `DOCKER-USER`** here. In nftables every table can attach its own **base chain** to a hook, and chains on the same hook run in order of priority, lowest first. Docker's `filter-FORWARD` has priority `filter` (0), so a chain at `filter - 1` runs before it:

```sh
nft add table ip lab
nft add chain ip lab forward '{ type filter hook forward priority filter - 1; policy accept; }'
nft add rule ip lab forward ct original ip saddr != 172.19.0.4 ct original proto-dst 8080 drop
```

`ct original ip saddr` and `ct original proto-dst` are the nftables forms of `--ctorigsrc` and `--ctorigdstport`. A `drop` in any base chain is final. An `accept` is not: it ends your chain, and the packet still goes through Docker's, which may drop it.

Do not edit `docker-bridges` or the `ip filter` and `ip nat` tables that `iptables` creates: Docker rewrites the first, and the others belong to iptables. Those iptables tables stay behind after a switch, and so do your `DOCKER-USER` rules, still filtering: move them to nftables and delete them with `iptables -F DOCKER-USER`.

```task
id: nft-filter
title: The same policy in nftables
goal: "Switch node1's Engine to the nftables firewall backend and run **web** (nginx:alpine) publishing port 8080 to port 80. In an nftables table named **lab**, drop requests to port 8080 from every machine except node2. The machine **outside** at `192.168.77.2` is wired to node1 again."
hints:
  - "`firewall-backend` in daemon.json, then `sandbox-dockerd restart`."
  - "A chain with `type filter hook forward priority filter - 1` runs before Docker's."
  - "`ct original proto-dst 8080` matches the port the client asked for, and `ct original ip saddr` the client."
setup: |
  docker rm -f web >/dev/null 2>&1
  iptables -F DOCKER-USER 2>/dev/null
  ip netns delete outside 2>/dev/null
  ip netns add outside
  ip link add out0 type veth peer name out1
  ip link set out1 netns outside
  ip addr add 192.168.77.1/24 dev out0
  ip link set out0 up
  ip -n outside addr add 192.168.77.2/24 dev out1
  ip -n outside link set out1 up
  ip -n outside route add default via 192.168.77.1
checks:
  - name: The Engine uses the nftables backend
    run: docker info -f '{{.FirewallBackend.Driver}}'
    expect: nftables
  - name: The table lab exists
    run: nft list table ip lab >/dev/null && echo exists
    expect: exists
  - name: node2 reaches port 8080
    node: 2
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 node1:8080
    expect: "200"
    within: 10
  - name: outside is dropped
    run: ip netns exec outside curl -s -o /dev/null -w '%{http_code}' --max-time 3 192.168.77.1:8080
    expect: "000"
solution: |
  jq '. + {"firewall-backend": "nftables"}' /etc/docker/daemon.json > /tmp/daemon.json && mv /tmp/daemon.json /etc/docker/daemon.json
  sandbox-dockerd restart
  docker run -d --name web -p 8080:80 nginx:alpine
  nft add table ip lab
  nft add chain ip lab forward '{ type filter hook forward priority filter - 1; policy accept; }'
  nft add rule ip lab forward ct original ip saddr != $(getent hosts node2 | cut -d' ' -f1) ct original proto-dst 8080 drop
```

```mistakes Common mistakes
- **Rules in `INPUT` or in ufw/firewalld for published ports.** Forwarded packets never reach them. Use `DOCKER-USER`, or a base chain of your own with nftables.
- **Matching `--dport 8080` in `DOCKER-USER`.** DNAT has already changed it; match `--ctorigdstport`.
- **Matching the client with `-s`.** The container's replies have its own source address and are dropped with everyone else's; match `--ctorigsrc`.
- **A source allowlist with no port.** It also drops the replies to connections the containers make, so they lose the internet.
- **Expecting an nftables `accept` to override Docker.** Every base chain on the hook runs; only a drop is final.
- **Rules that vanish at reboot.** `DOCKER-USER` survives `dockerd` restarts, not host reboots: save it with your distribution's firewall tooling, or keep nftables rules in `/etc/nftables.conf`.
```
