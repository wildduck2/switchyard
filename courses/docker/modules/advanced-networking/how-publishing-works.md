---
id: how-publishing-works
title: How publishing works
summary: "`-p 8080:80` looks like one setting but is two mechanisms: a DNAT rule in the kernel for requests from other machines, and a small proxy process for the node's own. Follow a request through both, watch connection tracking record the translation, turn the proxy off, and reach containers with no NAT at all."
minutes: 20
objectives:
  - Find the DNAT rule behind a published port and follow a request through the nat table
  - Read the address translation of a connection in the conntrack table
  - Explain what docker-proxy is for, and what changes with "userland-proxy" false
  - Reach containers directly, without NAT, through a network in the routed gateway mode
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
  - title: "iptables-extensions(8): DNAT and MASQUERADE"
    url: https://man7.org/linux/man-pages/man8/iptables-extensions.8.html
    kind: reference
    note: "What each target and match in Docker's rules does, including addrtype and conntrack."
  - title: "conntrack-tools user manual"
    url: https://conntrack-tools.netfilter.org/manual.html
    kind: reference
    note: "Listing, watching and deleting entries in the connection tracking table."
  - title: "Netfilter (Wikipedia)"
    url: https://en.wikipedia.org/wiki/Netfilter
    kind: article
    note: "Where the nat and filter tables sit in a packet's path, with the well-known packet flow diagram."
---

## Two ways into a container

Publish a port and ask for it from the other node:

```sh
docker run -d --name web -p 8080:80 nginx:alpine
```

```sh node=2
curl -sI node1:8080 | head -1
```

```console
HTTP/1.1 200 OK
```

Nothing on node1 listens for that request in the way a web server listens. Docker has told the kernel to rewrite it. A request from another machine is changed in flight to the container's address; a request from node1 itself is answered by a helper process. Both show up in this lesson.

```diagram publish-path
One published port, two paths: DNAT for other machines, docker-proxy for the node itself.
```

## The DNAT rule

Docker writes its rules into the kernel's netfilter tables with iptables (or, as the next lesson shows, nftables). Rules that change addresses live in the `nat` table:

```sh
iptables -t nat -S
```

```console
-P PREROUTING ACCEPT
…
-A PREROUTING -m addrtype --dst-type LOCAL -j DOCKER
-A OUTPUT ! -d 127.0.0.0/8 -m addrtype --dst-type LOCAL -j DOCKER
-A POSTROUTING -s 172.17.0.0/16 ! -o docker0 -j MASQUERADE
-A DOCKER ! -i docker0 -p tcp -m tcp --dport 8080 -j DNAT --to-destination 172.17.0.2:80
```

Read them in the order a packet meets them:

- `PREROUTING` sees every packet as it arrives. Those addressed to one of the node's own addresses (`--dst-type LOCAL`) go to Docker's `DOCKER` chain.
- In `DOCKER`, a TCP packet for port 8080 has its destination rewritten to `172.17.0.2:80`, the container. From here on the kernel no longer treats it as a packet for the node but as one to **forward** to docker0, so it passes the `filter` table's `FORWARD` chain, not `INPUT`.
- `OUTPUT` does the same for packets the node sends itself, except to `127.0.0.0/8`.
- `POSTROUTING` handles the other direction: containers' outgoing traffic leaves with the node's address (`MASQUERADE`), which is how a container on a private subnet reaches the internet.

Each published port adds one `DNAT` line. `-p 127.0.0.1:8080:80` adds `-d 127.0.0.1` to it, and a UDP port adds a `-p udp` rule.

```quiz
id: forward-not-input
question: "A host firewall accepts only port 22 in the `filter` table's `INPUT` chain. A container publishes `-p 8080:80`. Can other machines reach it?"
options:
  - text: "Yes: after DNAT the packet is addressed to the container, so it is forwarded and never passes INPUT"
    correct: true
  - text: "No: INPUT blocks everything except port 22"
    why: INPUT only sees packets for the node itself, and after PREROUTING this one is for the container.
  - text: "Only if the firewall is ufw"
    why: Any tool that writes INPUT rules behaves the same way.
explain: This is why published ports slip past many host firewalls. The next lesson shows where to filter them.
```

## Connection tracking remembers the translation

Only the first packet of a connection goes through the `nat` table. The kernel's **connection tracking** (conntrack) records the rewrite and applies it to every later packet, in both directions: the container's replies get their source changed back to node1:8080 so the client recognises them. The table is visible with `conntrack`:

```sh node=2
curl -s -o /dev/null node1:8080
```

```sh
conntrack -L -p tcp --dport 8080
```

```console
tcp      6 118 TIME_WAIT src=172.19.0.4 dst=172.19.0.3 sport=41822 dport=8080 src=172.17.0.2 dst=172.19.0.4 sport=80 dport=41822 [ASSURED] mark=0 use=1
```

Each entry has two tuples. The first is the connection as the client sent it: node2 (`172.19.0.4`) to node1 port 8080. The second is what the kernel expects back: the container (`172.17.0.2`) answering from port 80. Only the destination was rewritten, so the container sees the client's real address:

```sh
docker logs web 2>/dev/null | tail -1 | cut -d' ' -f1
```

```console
172.19.0.4
```

`conntrack -E` prints new entries as they happen, and `conntrack -D` deletes them. That matters with UDP, where an entry made before a port was published can keep sending packets the old way until it times out.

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

A request from node1 to `localhost:8080` never passes `PREROUTING`, and `OUTPUT` skips `127.0.0.0/8`, because the kernel refuses to route a packet with a loopback address out of another interface. Yet it works:

```sh
curl -sI localhost:8080 | head -1
pgrep -a docker-proxy
```

```console
HTTP/1.1 200 OK
1432 /usr/local/bin/docker-proxy -proto tcp -host-ip 0.0.0.0 -host-port 8080 -container-ip 172.17.0.2 -container-port 80 -use-listen-fd
1438 /usr/local/bin/docker-proxy -proto tcp -host-ip :: -host-port 8080 -container-ip 172.17.0.2 -container-port 80 -use-listen-fd
```

That is the **userland proxy**: one process per published port and address family, listening on the port like an ordinary server and opening its own connection to the container for each client. It serves what DNAT cannot, requests to the loopback address and requests from containers on the same bridge (the `! -i docker0` in the rule), and it holds the port, so another program cannot take it and `docker run` fails early with "port is already allocated". Because it opens a new connection, the container sees the proxy, not the client:

```console
$ docker logs web 2>/dev/null | tail -1 | cut -d' ' -f1
172.17.0.1
```

### Without the proxy

Setting `"userland-proxy": false` in `daemon.json` removes the processes and does everything with rules:

```sh
jq '. + {"userland-proxy": false}' /etc/docker/daemon.json > /tmp/daemon.json && mv /tmp/daemon.json /etc/docker/daemon.json
sandbox-dockerd restart
docker start web
pgrep -a docker-proxy || echo "no proxy"
iptables -t nat -S | grep -E 'OUTPUT|DNAT|MASQUERADE'
```

```console
no proxy
-A OUTPUT -m addrtype --dst-type LOCAL -j DOCKER
-A POSTROUTING -o docker0 -m addrtype --src-type LOCAL -j MASQUERADE
-A POSTROUTING -s 172.17.0.0/16 ! -o docker0 -j MASQUERADE
-A POSTROUTING -s 172.17.0.2/32 -d 172.17.0.2/32 -p tcp -m tcp --dport 80 -j MASQUERADE
-A DOCKER -p tcp -m tcp --dport 8080 -j DNAT --to-destination 172.17.0.2:80
```

Compare with before. `OUTPUT` now sends loopback traffic to `DOCKER` too, and Docker sets `net.ipv4.conf.docker0.route_localnet=1` so the kernel accepts routing it. The DNAT rule applies to packets from docker0 as well, and two new `MASQUERADE` rules make the replies come back the right way: one for the node's own requests, one for a container reaching itself through the published port ("hairpin" NAT).

The trade-off: no process copies bytes and nothing appears in `ss -ltn`, which is faster and surprises people who audit a host with `ss`. The default stays on because it works everywhere.

```task
id: no-proxy
title: Publishing without the proxy
goal: "Turn the userland proxy off in node1's Engine. Run **web** (nginx:alpine) publishing port 8080 to port 80. No docker-proxy process may run, and `curl localhost:8080` on node1 must still get a page."
hints:
  - "The option is `userland-proxy` in `/etc/docker/daemon.json`; `sandbox-dockerd restart` applies it."
  - "`pgrep -a docker-proxy` shows whether any proxy is left."
checks:
  - name: daemon.json turns the userland proxy off
    run: jq -r '."userland-proxy"' /etc/docker/daemon.json
    expect: "false"
  - name: web publishes port 8080
    run: docker port web 80/tcp | head -1
    match: '0\.0\.0\.0:8080'
  - name: No docker-proxy runs
    run: pgrep -c docker-proxy
    expect: "0"
  - name: localhost:8080 answers on node1
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 localhost:8080
    expect: "200"
    within: 10
solution: |
  jq '. + {"userland-proxy": false}' /etc/docker/daemon.json > /tmp/daemon.json && mv /tmp/daemon.json /etc/docker/daemon.json
  sandbox-dockerd restart
  docker run -d --name web -p 8080:80 nginx:alpine
```

## Routing instead of NAT

NAT hides containers behind the node's address, which is what most hosts want. When the network around the host can route to container subnets, as a data centre network or a cloud VPC often can, the rewriting is unnecessary. A bridge network's **gateway mode** decides, per address family:

| `com.docker.network.bridge.gateway_mode_ipv4` | Behaviour |
| --- | --- |
| `nat` (default) | Masquerade outgoing traffic, DNAT published ports, drop direct access to container addresses |
| `nat-unprotected` | NAT as above, but also accept direct access to every container port |
| `routed` | No NAT at all; containers are reached at their own addresses, and only published container ports are let in |
| `isolated` | Only for `--internal` networks: the bridge gets no address, so the host cannot reach it either |

In routed mode, publishing still matters, but only the container port: `-p 80` opens port 80 at the container's address, and a host port, if given, is ignored.

```sh
docker network create -o com.docker.network.bridge.gateway_mode_ipv4=routed --subnet 10.50.0.0/24 direct
docker run -d --name app --network direct -p 80 nginx:alpine
getent hosts node1
```

```console
172.19.0.3        node1  node1
```

node2 has no idea where `10.50.0.0/24` is. On a real network the router would be told; here, tell node2 itself. `ip route` needs an address, not a host name:

```sh node=2
ip route add 10.50.0.0/24 via 172.19.0.3
curl -sI 10.50.0.2 | head -1
```

```console
HTTP/1.1 200 OK
```

No DNAT rule was involved, and app logs node2's real address. A port app did not publish stays closed from outside, and the node's own port 8080 means nothing to this network.

```quiz
id: routed-port
question: "On a network with `gateway_mode_ipv4=routed`, a container runs with `-p 8081:80`. How does a machine with a route to the network reach its web server?"
options:
  - text: "At the container's own address, port 80"
    correct: true
  - text: "At the node's address, port 8081"
    why: Routed mode writes no DNAT rule for IPv4, so the host port is ignored.
  - text: "Not at all: routed networks cannot publish ports"
    why: Publishing opens the container port in the filter rules; without it, direct access would be dropped.
explain: Routed mode keeps the filtering and drops the address translation.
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
  ssh node2 ip route del 10.50.0.0/24 2>/dev/null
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
  ssh node2 ip route add 10.50.0.0/24 via $(getent hosts node1 | cut -d' ' -f1)
```

```mistakes Common mistakes
- **Filtering published ports in `INPUT`.** After DNAT the packet is forwarded, so rules in `INPUT` never see it. Use `DOCKER-USER`, covered next.
- **Auditing a host with `ss -ltn` alone.** With the userland proxy off, published ports have no listening socket at all; `docker ps` and the `nat` table are the truth.
- **Expecting the client's address behind the proxy.** Requests through docker-proxy arrive from the bridge's gateway address. Requests from other machines, through DNAT, keep theirs.
- **`ip route add … via node1`.** `ip` takes addresses, not names: resolve the name first.
- **Routed mode without a route.** The containers are only reachable from machines that know the container subnet is behind this host.
```
