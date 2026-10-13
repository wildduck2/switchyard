---
id: exposure-and-publishing
title: Exposure and publishing decisions
summary: "Every published port is a door into the host, and Docker opens it on every address unless told otherwise, past the host's own firewall. Prove who can reach an unpublished port and who can reach a published one, pick the address for each service, see INPUT rules miss published ports while a container on the default bridge hits them, write DOCKER-USER rules that block remote clients without breaking the containers' own connections, audit a host with docker ps filters, inspect, ss and a port scan from another machine, and do the same in Compose."
minutes: 35
objectives:
  - Prove who reaches a container's unpublished and published ports, and publish only what outside clients need
  - Publish on all addresses, on localhost only, or on one address, and check the result with `docker port`, curl and `ss`
  - "Explain why host firewall rules in `INPUT` (ufw's) don't apply to published ports, and when they do"
  - Block remote clients in `DOCKER-USER` by the original port and address without cutting the containers' own connections
  - Audit what a host exposes with `docker ps` filters, `docker inspect`, `ss` and a scan from another machine, in plain Docker and in Compose
sources:
  - title: Port publishing and mapping
    url: https://docs.docker.com/engine/network/port-publishing/
  - title: Packet filtering and firewalls
    url: https://docs.docker.com/engine/network/packet-filtering-firewalls/
  - title: Docker with iptables
    url: https://docs.docker.com/engine/network/firewall-iptables/
  - title: "docker container ls: publish and expose filters"
    url: https://docs.docker.com/reference/cli/docker/container/ls/#publish-and-expose
  - title: "Compose file reference: ports and expose"
    url: https://docs.docker.com/reference/compose-file/services/#ports
resources:
  - title: "Packet filtering: Docker and ufw"
    url: https://docs.docker.com/engine/network/packet-filtering-firewalls/#docker-and-ufw
    kind: docs
    note: "Why ufw rules do not apply to published ports, in Docker's own words."
  - title: "Docker with nftables"
    url: https://docs.docker.com/engine/network/firewall-nftables/
    kind: docs
    note: "The newer firewall backend, and how to add rules alongside Docker's."
  - title: "docker container port"
    url: https://docs.docker.com/reference/cli/docker/container/port/
    kind: reference
    note: "List a container's port mappings, all or for one port."
  - title: "Moby docker-v29.8.1: daemon/list.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/list.go
    kind: reference
    note: "The publish and expose filters of docker ps, and which port each one compares."
  - title: "iptables-extensions: conntrack"
    url: https://ipset.netfilter.org/iptables-extensions.man.html#lbAO
    kind: reference
    note: "--ctorigdst, --ctorigdstport and --ctstate, for matching a connection as the client sent it."
---

## Who reaches a port that isn't published

The port publishing docs set out the defaults: "all ports of containers on bridge networks are accessible from the Docker host and other containers connected to the same network. Ports are not accessible from outside the host or, with the default configuration, from containers in other networks. Use the `--publish` or `-p` flag to make a port available outside the host, and to containers in other bridge networks" (from the docs). Each claim, tested. Two containers on a network appnet with the subnet `10.88.0.0/24`: private-api (httpd, nothing published) and public-web (nginx, `-p 8095:80`):

```console runnable
$ docker network create --subnet 10.88.0.0/24 appnet >/dev/null; docker run -d --name private-api --network appnet httpd:alpine >/dev/null; docker run -d --name public-web --network appnet -p 8095:80 nginx:alpine >/dev/null; docker ps --format '{{.Names}}\t{{.Ports}}'
public-web	0.0.0.0:8095->80/tcp, [::]:8095->80/tcp
private-api	80/tcp
```

The `Ports` column shows the difference. `80/tcp` alone means the image exposes port 80 and nothing is published. `0.0.0.0:8095->80/tcp, [::]:8095->80/tcp` means port 8095 on every IPv4 address (`0.0.0.0`) and every IPv6 address (`[::]`) of the node leads to port 80 in the container.

### Containers on the same network

```console runnable
$ docker exec public-web wget -qO- -T 3 http://private-api
<!DOCTYPE HTML PUBLIC "-//W3C//DTD HTML 4.01//EN" "http://www.w3.org/TR/html4/strict.dtd">
<html>
<head>
<title>It works! Apache httpd</title>
</head>
<body>
<p>It works!</p>
</body>
</html>
```

public-web reached private-api by name, on port 80, which nobody published. On a shared network every port of every container is open to the others, published or not.

### The node itself

```console runnable
$ curl -s -m 3 http://10.88.0.2; curl -s -m 3 http://10.88.0.3 | grep -o '<title>.*</title>'
<!DOCTYPE HTML PUBLIC "-//W3C//DTD HTML 4.01//EN" "http://www.w3.org/TR/html4/strict.dtd">
<html>
<head>
<title>It works! Apache httpd</title>
</head>
<body>
<p>It works!</p>
</body>
</html>
<title>Welcome to nginx!</title>
```

The node reached both containers directly by address (private-api is `10.88.0.2`, public-web `10.88.0.3`), through its route to the network's bridge. Publishing isn't needed for the node either.

### Another machine

node2 is another machine on the same LAN as node1 (`172.19.0.0/16`). The published port:

```console runnable
$ ssh node2 curl -s -m 3 -o /dev/null -w '%{http_code}' http://node1:8095; echo
200
```

`-w '%{http_code}'` makes curl print the HTTP status and `-o /dev/null` throws the page away: 200, the page came back. Now the unpublished port. node2 has no route to `10.88.0.0/24`, so it gets one, through node1, as a router on the LAN would (with `sudo`: routes are root's to change):

```console runnable
$ ssh node2 'sudo ip route add 10.88.0.0/24 via 172.19.0.3; curl -s -m 3 http://10.88.0.2; echo exit $?; curl -s -m 3 http://10.88.0.3; echo exit $?; sudo ip route del 10.88.0.0/24 via 172.19.0.3'
exit 28
exit 28
```

Both connections timed out (curl's exit status 28 means the 3-second limit of `-m 3` ran out), for private-api and for public-web's port 80 alike. A route isn't enough, because of these rules on node1:

```console runnable
$ sudo iptables -t raw -S PREROUTING | grep 10.88
-A PREROUTING -d 10.88.0.2/32 ! -i br-31f674d13b82 -j DROP
-A PREROUTING -d 10.88.0.3/32 ! -i br-31f674d13b82 -j DROP
```

The `raw` table runs before every other table. Each rule drops packets addressed to one container that didn't arrive on the network's bridge (`! -i br-31f674d13b82`). Packets from node2 arrive on node1's `eth0`, so they are dropped whatever the port. `docker run` added one rule per container. The docs' NOTE on direct routing: "These packets are dropped by a rule in the `raw` table's `PREROUTING` chain, which is processed before the `filter` table. So, they never reach the `DOCKER-USER` chain, and a rule in `DOCKER-USER` cannot allow them" (from the docs). *How publishing works* in [[advanced-networking]] shows the options that allow direct routing on purpose.

### Containers on other networks

```console runnable
$ docker network create othernet >/dev/null; docker run --rm --network othernet busybox wget -qO- -T 3 http://172.19.0.3:8095 | grep -o '<title>.*</title>'; docker run --rm --network othernet busybox wget -qO- -T 3 http://10.88.0.2; echo exit $?
<title>Welcome to nginx!</title>
wget: download timed out
exit 1
```

From a container on othernet: the published port, through the node's address `172.19.0.3:8095`, worked. private-api's address timed out: the packet came in on othernet's bridge, not appnet's, and the same raw rule dropped it. So other networks see exactly what other machines see: published ports, on the node's addresses.

```console runnable
$ docker run --rm busybox wget -qO- -T 3 http://172.17.0.1:8095 | grep -o '<title>.*</title>'
<title>Welcome to nginx!</title>
```

A container on the default bridge reached the published port through the default bridge's gateway, `172.17.0.1`, which is one of the node's addresses as well. A port published on all addresses answers on every address of the node, the gateway address of a Docker network included.

| Client | Unpublished port | Published port |
|---|---|---|
| A container on the same network | Reachable, by name or address | Reachable, on the container's own port |
| The node | Reachable, by the container's address | Reachable on any node address |
| Another machine | Dropped, even with a route | Reachable on the node's addresses |
| A container on another network | Dropped | Reachable on the node's addresses |

## Publish only what outside clients need

So `-p` is never needed for containers to talk to each other: put them on a shared network. It is for clients that are **not** on the container's networks, and the question for each service is who those clients are:

| Service | Who needs it | Publish |
|---|---|---|
| The public website | Everyone | `-p 80:80`, all addresses |
| An admin panel, a database you query by hand | You, on the node | `-p 127.0.0.1:8080:80` |
| A service for one internal network | Machines on that network | `-p 10.0.0.5:8080:80`, that network's address of the host |
| A database, cache or queue used only by the app | Nobody outside | Nothing; share a network with the app |

```quiz
id: unpublished-reach
question: "private-api publishes nothing. Which client can reach its port 80?"
options:
  - text: A container on the same user-defined network
    correct: true
  - A container on another network, by private-api's address
  - Another machine with a route to the network's subnet
  - Nobody until it is published
explain: "Containers on the same network reach every port of each other, and the node reaches them by address. Other networks and other machines are dropped by rules in the raw table and see only published ports."
```

## Choosing the address

The forms of `-p`, from the docs:

| Flag value | Description (from the docs) |
|---|---|
| `-p 8080:80` | Map port `8080` on the Docker host to TCP port `80` in the container |
| `-p 192.168.1.100:8080:80` | Map port `8080` on the Docker host IP `192.168.1.100` to TCP port `80` in the container |
| `-p 8080:80/udp` | Map port `8080` on the Docker host to UDP port `80` in the container |
| `-p 8080:80/tcp -p 8080:80/udp` | Map TCP port `8080` on the Docker host to TCP port `80` in the container, and map UDP port `8080` on the Docker host to UDP port `80` in the container |

And the warning that comes with them: "Publishing container ports is insecure by default. Meaning, when you publish a container's ports it becomes available not only to the Docker host, but to the outside world as well. If you include the localhost IP address (`127.0.0.1`, or `::1`) with the publish flag, only the Docker host can access the published container port" (from the docs).

Three more containers next to public-web, each bound to one address:

```console runnable
$ docker run -d --name loc -p 127.0.0.1:8087:80 nginx:alpine >/dev/null; docker run -d --name one -p 172.19.0.3:8088:80 nginx:alpine >/dev/null; docker run -d --name v6 -p '[::1]:8089:80' nginx:alpine >/dev/null; for c in public-web loc one v6; do echo $c: $(docker port $c | tr '\n' ' '); done
public-web: 80/tcp -> 0.0.0.0:8095 80/tcp -> [::]:8095
loc: 80/tcp -> 127.0.0.1:8087
one: 80/tcp -> 172.19.0.3:8088
v6: 80/tcp -> [::1]:8089
```

| Container | `-p` | Listens on |
|---|---|---|
| public-web | `8095:80` | Every IPv4 and every IPv6 address of the node |
| loc | `127.0.0.1:8087:80` | The IPv4 loopback address only |
| one | `172.19.0.3:8088:80` | node1's LAN address only |
| v6 | `[::1]:8089:80` | The IPv6 loopback address only. The square brackets separate the address's own colons from the port, and the quotes keep the shell from reading the brackets as a pattern |

`docker port NAME` lists each binding as `CONTAINER-PORT/PROTOCOL -> ADDRESS:HOST-PORT`; `tr` joined the lines here. From the node itself, on the loopback address and on the LAN address:

```console runnable
$ for p in 8095 8087 8088; do echo $p local=$(curl -s -m 2 -o /dev/null -w '%{http_code}' http://127.0.0.1:$p) lan=$(curl -s -m 2 -o /dev/null -w '%{http_code}' http://172.19.0.3:$p); done; echo 8089 ipv6-local=$(curl -s -m 2 -o /dev/null -w '%{http_code}' 'http://[::1]:8089')
8095 local=200 lan=200
8087 local=200 lan=000
8088 local=000 lan=200
8089 ipv6-local=200
```

`000` is curl's code when no HTTP answer came back at all. public-web answers on both addresses. loc answers only on `127.0.0.1`, one only on `172.19.0.3`, and v6 on `[::1]`. A binding to one address is exactly that: the other addresses of the same machine don't have the port. From node2:

```console runnable
$ ssh node2 'for p in 8095 8087 8088 8089; do echo $p $(curl -s -m 2 -o /dev/null -w %{http_code} http://node1:$p); done'
8095 200
8087 000
8088 200
8089 000
```

Only public-web and one, the two bound to an address node2 can reach. Who listens:

```console runnable
$ sudo ss -ltnp | grep -E ':(8095|8087|8088|8089) ' | awk '{print $4, $6}'
0.0.0.0:8095 users:(("docker-proxy",pid=75453,fd=8))
172.19.0.3:8088 users:(("docker-proxy",pid=75992,fd=8))
127.0.0.1:8087 users:(("docker-proxy",pid=75895,fd=8))
[::1]:8089 users:(("docker-proxy",pid=76084,fd=8))
[::]:8095 users:(("docker-proxy",pid=75460,fd=8))
```

`ss -ltnp` lists listening TCP sockets (`-l`, `-t`) with numeric addresses (`-n`) and their processes (`-p`). Each binding is a `docker-proxy` process listening on exactly the address given in `-p`, and the kernel delivers a connection only to a socket bound to the address it was sent to. *docker-proxy* in *How publishing works* in [[advanced-networking]] shows what the proxy does and which traffic skips it.

```console runnable
$ sudo iptables -t raw -S PREROUTING | grep 8087
-A PREROUTING -d 127.0.0.1/32 ! -i lo -p tcp -m tcp --dport 8087 -j DROP
```

The warning in the docs goes on: "In releases older than 28.0.0, hosts within the same L2 segment (for example, hosts connected to the same network switch) can reach ports published to localhost" (from the docs). This rule closes that: it drops any packet addressed to `127.0.0.1:8087` that didn't come in on the loopback interface `lo`, the trick of a neighbour that sends packets for `127.0.0.1` to the host's MAC address. *Binding to one address* in *How publishing works* in [[advanced-networking]] has the whole story, and *The default bind address* there makes `127.0.0.1` the default for a network or the whole daemon, so a forgotten address fails safe.

What to choose:

- **All addresses** (`-p 8080:80`) for a service that must answer everyone who can reach the node.
- **`127.0.0.1`** (and `[::1]` for IPv6) for tools only you use on the node: admin panels, a database you inspect by hand. From another machine, reach them through an SSH tunnel (`ssh -L 8087:127.0.0.1:8087 node1`) instead of opening them.
- **One address** for a node with several networks, to answer on the internal one only.

```quiz
id: localhost-bind
question: An admin panel is published with `-p 127.0.0.1:9000:80`. Who can open it?
options:
  - Anyone who can reach the host
  - text: Only clients on the Docker host itself
    correct: true
  - Only other containers
  - Nobody; 127.0.0.1 is the container's own loopback
explain: "The address is the host's: docker-proxy listens on the host's loopback address, and a raw-table rule drops packets for it that arrive on any other interface. Reach it remotely through an SSH tunnel if needed."
```

```quiz
id: one-address
question: "A container is published with `-p 172.19.0.3:8088:80`, and 172.19.0.3 is the host's LAN address. What does `curl http://127.0.0.1:8088` on the host get?"
options:
  - The page, because 127.0.0.1 is the same machine
  - text: No answer; the port exists only on 172.19.0.3
    correct: true
  - A redirect to 172.19.0.3
  - The page, but only over IPv6
explain: "The proxy listens on the address in the binding and nowhere else. The node got 000 on 127.0.0.1 and 200 on 172.19.0.3."
```

## EXPOSE and -P

`EXPOSE` in a Dockerfile publishes nothing; it records the ports the image listens on:

```console runnable
$ docker image inspect -f '{{.RepoTags}} {{json .Config.ExposedPorts}}' nginx:alpine redis:alpine httpd:alpine
[nginx:alpine] {"80/tcp":{}}
[redis:alpine] {"6379/tcp":{}}
[httpd:alpine] {"80/tcp":{}}
```

That is the `80/tcp` that private-api showed in its `Ports` column. `-P` (`--publish-all`) publishes every exposed port on a random free host port, and `--expose` adds ports to the list at `docker run`:

```console runnable
$ docker run -d --name allp -P nginx:alpine >/dev/null; docker port allp; docker run -d --name exp --expose 9000 -P redis:alpine >/dev/null; docker port exp
80/tcp -> 0.0.0.0:32773
80/tcp -> [::]:32773
6379/tcp -> 0.0.0.0:32774
6379/tcp -> [::]:32774
9000/tcp -> 0.0.0.0:32775
9000/tcp -> [::]:32775
```

allp got nginx's port 80 on `32773`; exp got redis's 6379 and the extra 9000, on the next free ports. All on every address: `-P` takes no address. The ports change every time the container is recreated, and every exposed port is opened, wanted or not. Good for a quick test, a poor fit for a server. *Port publishing in depth* in [[configuring-containers]] covers every form of `-p`, ranges and the random port range.

```command
id: publish-local-cmd
question: Run `httpd:alpine` in the background as `admin`, reachable only from the Docker host itself on port 9000.
accept:
  - docker run -d --name admin -p 127.0.0.1:9000:80 httpd:alpine
  - docker run -d -p 127.0.0.1:9000:80 --name admin httpd:alpine
  - docker run -d --name admin --publish 127.0.0.1:9000:80 httpd:alpine
pattern: '^docker (container )?run -d (--name[ =]admin (-p|--publish)[ =]127\.0\.0\.1:9000:80|(-p|--publish)[ =]127\.0\.0\.1:9000:80 --name[ =]admin) httpd:alpine$'
```

## Host firewalls don't see published ports

From *Packet filtering and firewalls*: "When you publish a container's ports using Docker, traffic to and from that container gets diverted before it goes through the ufw firewall settings. Docker routes container traffic in the `nat` table, which means that packets are diverted before it reaches the `INPUT` and `OUTPUT` chains that ufw uses. Packets are routed before the firewall rules can be applied, effectively ignoring your firewall configuration" (from the docs). ufw is a front end that writes rules into `INPUT`, so the same test works with plain iptables: a typical host firewall in `INPUT`, and three services on node1.

- A web server on the node itself, port 7070, serving one line (`hello-from-node`).
- public-web, nginx published with `-p 8095:80`.
- db, Redis published with `-p 6379:6379`.

Before the firewall, from node2:

```console runnable
$ python3 -m http.server 7070 --directory /home/learner/lab >/dev/null 2>&1 & sleep 1; ssh node2 'curl -s -m 3 http://node1:7070; curl -s -m 3 -o /dev/null -w "%{http_code}\n" http://node1:8095; nc -z -v -w 2 node1 6379'
hello-from-node
200
Connection to node1 (172.19.0.3) 6379 port [tcp/redis] succeeded!
```

All three answered: the page, the status `200`, and `succeeded!` from `nc -z` (`-z` connects without sending anything, `-v` prints the result, `-w 2` waits at most two seconds). Now a firewall that lets in only SSH:

```console runnable
$ sudo iptables -A INPUT -i lo -j ACCEPT; sudo iptables -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT; sudo iptables -A INPUT -p tcp --dport 22 -j ACCEPT; sudo iptables -P INPUT DROP; sudo iptables -S INPUT
-P INPUT DROP
-A INPUT -i lo -j ACCEPT
-A INPUT -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
-A INPUT -p tcp -m tcp --dport 22 -j ACCEPT
```

| Rule | Meaning |
|---|---|
| `-P INPUT DROP` | The policy: a packet no rule accepts is dropped |
| `-A INPUT -i lo -j ACCEPT` | Everything on the loopback interface |
| `-A INPUT -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT` | Replies to connections the node opened itself, so its own outgoing traffic still works |
| `-A INPUT -p tcp -m tcp --dport 22 -j ACCEPT` | New connections to SSH |

The same three tests from node2:

```console runnable
$ sudo iptables -Z INPUT; ssh node2 'curl -s -m 3 http://node1:7070; echo exit $?; curl -s -m 3 -o /dev/null -w "%{http_code}\n" http://node1:8095; nc -z -v -w 2 node1 6379'
exit 28
200
Connection to node1 (172.19.0.3) 6379 port [tcp/redis] succeeded!
```

The node's own web server is cut off: curl timed out (exit status 28). The two published ports still answered, `200` and `succeeded!`, as if the firewall weren't there. The counters show who saw what (`-Z` zeroed them before the test):

```console runnable
$ sudo iptables -L INPUT -v -n
Chain INPUT (policy DROP 3 packets, 180 bytes)
 pkts bytes target     prot opt in     out     source               destination
    4   225 ACCEPT     all  --  lo     *       0.0.0.0/0            0.0.0.0/0
   24  5742 ACCEPT     all  --  *      *       0.0.0.0/0            0.0.0.0/0            ctstate RELATED,ESTABLISHED
    0     0 ACCEPT     tcp  --  *      *       0.0.0.0/0            0.0.0.0/0            tcp dpt:22
```

`policy DROP 3 packets, 180 bytes`: three packets of 60 bytes, the size of a TCP connection request, curl's attempts on 7070, dropped by the policy. The rule for port 22 counted 0: node1 opened the SSH connection to node2, so its packets came back as `ESTABLISHED`. And nothing at all for 8095 or 6379, because those packets never entered `INPUT`:

```console runnable
$ sudo iptables -t nat -L DOCKER -v -n | grep -E 'dpt:(8095|6379)'
    2   120 DNAT       tcp  --  !docker0 *       0.0.0.0/0            0.0.0.0/0            tcp dpt:8095 to:172.17.0.2:80
    2   120 DNAT       tcp  --  !docker0 *       0.0.0.0/0            0.0.0.0/0            tcp dpt:6379 to:172.17.0.3:6379
```

Both `DNAT` rules counted 2 packets: the first packet of node2's connection before the firewall and the one after. The `nat` table sees only the first packet of each connection; the rest follow the same translation. In `PREROUTING`, before the routing decision, the destination `172.19.0.3:8095` became `172.17.0.2:80`, an address that isn't the node's, so the kernel **forwarded** the packet to the container instead of delivering it locally. Forwarded packets go through `FORWARD`, never `INPUT`. *How publishing works* in [[advanced-networking]] follows one connection through every table.

### When INPUT does apply

The `DNAT` rules start with `! -i docker0`: they skip packets that come in on the default bridge itself, the bridge public-web and db are on. A client on another network and a client on the default bridge, both connecting to `172.19.0.3:6379` with the firewall still in place:

```console runnable
$ docker network create othernet >/dev/null; docker run --rm --network othernet busybox nc -z -v -w 2 172.19.0.3 6379; sudo iptables -Z INPUT; docker run --rm busybox nc -z -v -w 2 172.19.0.3 6379; echo exit $?; sudo iptables -L INPUT -v -n | head -1
172.19.0.3 (172.19.0.3:6379) open
nc: 172.19.0.3 (172.19.0.3:6379): Connection timed out
exit 1
Chain INPUT (policy DROP 2 packets, 120 bytes)
```

From othernet, `open`: the packet came in on othernet's bridge, `DNAT` applied, and it was forwarded. From the default bridge, the connection timed out, and the policy counted two dropped packets. Without `DNAT`, that packet was addressed to the node itself and went to `INPUT`, where the proxy listening on `0.0.0.0:6379` would have taken it, but the policy dropped it first. (*Six clients, two paths* in *How publishing works* follows a client on the container's own bridge through docker-proxy.) So a host firewall in `INPUT` does affect published ports, but only for containers on the same bridge network as the published container, the one case where it usually isn't wanted.

What to do about it:

- Don't publish what doesn't need it, and bind the rest to `127.0.0.1` or one address: these are decided at `docker run` and need no firewall at all.
- Filter what remains in `DOCKER-USER`, the chain Docker keeps for your rules, below.
- With the nftables backend, the daemon doesn't add the jump to `DOCKER-USER`, so rules there are ignored unless a jump from before is still in place; *Filtering traffic to containers* in [[advanced-networking]] shows your own nftables table instead.

```quiz
id: ufw
question: "`ufw` blocks every incoming port except 22, yet a Redis container started with `-p 6379:6379` is reachable from another machine. Why?"
options:
  - ufw is not running
  - text: Docker's DNAT rule rewrites the destination to the container in PREROUTING, so the packet is forwarded and never reaches INPUT, where ufw's rules are
    correct: true
  - Redis opens the port itself
  - The container runs in host mode
explain: "The INPUT counters stayed at zero for the published ports while the DNAT rules counted every new connection. Filter published ports in DOCKER-USER, or don't publish internal services."
```

```quiz
id: input-bridge
question: "With an INPUT policy of DROP, which client fails to reach `HOST-ADDRESS:6379`, published by a Redis container on the default bridge?"
options:
  - A machine on the LAN
  - A container on a user-defined network
  - text: Another container on the default bridge
    correct: true
  - None of them; INPUT never sees published ports
explain: "The DNAT rule skips packets from the container's own bridge (`! -i docker0`). Those are addressed to the host, so they go through INPUT to docker-proxy, and the policy drops them."
```

## DOCKER-USER: rules for published ports

"Packets that get accepted or rejected by rules in these custom chains will not be seen by user-defined rules appended to the `FORWARD` chain. So, to add additional rules to filter these packets, use the `DOCKER-USER` chain" (from the docs, *Docker with iptables*). On node1, with public-web published on 8095 again:

```console runnable
$ sudo iptables -S FORWARD
-P FORWARD ACCEPT
-A FORWARD -j DOCKER-USER
-A FORWARD -j DOCKER-FORWARD
```

`FORWARD` jumps to `DOCKER-USER` first, then to `DOCKER-FORWARD`, where Docker's own rules start. Docker creates `DOCKER-USER` empty and leaves its contents to you. (The policy is `ACCEPT` on this node; the docs say Docker sets it to `DROP` when it is the one that turns IP forwarding on. *IP forwarding and the FORWARD policy* in *Filtering traffic to containers* in [[advanced-networking]] covers both cases.)

### Which port to match

The obvious rule, against the published port:

```console runnable
$ sudo iptables -I DOCKER-USER -i eth0 -p tcp --dport 8095 -j DROP; ssh node2 curl -s -m 3 -o /dev/null -w '%{http_code}' http://node1:8095; echo; sudo iptables -L DOCKER-USER -v -n | grep 8095 | awk '{print $1, $2, $3, $NF}'
200
0 0 DROP dpt:8095
```

node2 still got `200`, and the rule counted 0 packets. The docs explain: "When packets arrive to the `DOCKER-USER` chain, they have already passed through a Destination Network Address Translation (DNAT) filter. That means that the `iptables` flags you use can only match internal IP addresses and ports of containers" (from the docs). By the time the packet reaches `FORWARD`, its destination port is the container's 80, not 8095:

```console runnable
$ sudo iptables -F DOCKER-USER; sudo iptables -I DOCKER-USER -i eth0 -p tcp --dport 80 -j DROP; ssh node2 curl -s -m 3 -o /dev/null -w '%{http_code}' http://node1:8095; echo; sudo iptables -L DOCKER-USER -v -n | grep dpt:80 | awk '{print $1, $2, $3, $NF}'
000
3 180 DROP dpt:80
```

That one matched: `000` for node2, and three packets counted. But `--dport 80` matches port 80 of **every** container on the node, published on any host port, which is rarely what you mean. To match the port the client actually used, the docs point to the `conntrack` match, which can read the connection as it was before the translation:

```bash
sudo iptables -I DOCKER-USER -p tcp -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
sudo iptables -I DOCKER-USER -p tcp -m conntrack --ctorigdst 198.51.100.2 --ctorigdstport 80 -j ACCEPT
```

(from the docs; `198.51.100.2` stands for one of the host's addresses). The same idea, to keep Redis, published on 6379, away from other machines (back to the setup of the firewall section, with `INPUT` still dropping):

```console runnable
$ sudo iptables -I DOCKER-USER -i eth0 -p tcp -m conntrack --ctstate NEW --ctorigdstport 6379 -j DROP; sudo iptables -S DOCKER-USER
-N DOCKER-USER
-A DOCKER-USER -i eth0 -p tcp -m conntrack --ctstate NEW --ctorigdstport 6379 -j DROP
```

| Part | Meaning |
|---|---|
| `-I DOCKER-USER` | Insert at the top of the chain |
| `-i eth0` | Packets that came in on node1's LAN interface. On a server, its external interface |
| `-p tcp -m conntrack` | TCP, and load the `conntrack` match |
| `--ctstate NEW` | Only the first packet of a connection, so packets of connections that already exist, in either direction, are left alone |
| `--ctorigdstport 6379` | The destination port of the connection **as the client sent it**, before `DNAT` |
| `-j DROP` | Drop it |

```console runnable
$ ssh node2 'nc -z -v -w 2 node1 6379; echo exit $?'; nc -z -v -w 2 172.19.0.3 6379
nc: connect to node1 (172.19.0.3) port 6379 (tcp) timed out: Operation now in progress
exit 1
Connection to 172.19.0.3 6379 port [tcp/redis] succeeded!
```

node2's connection timed out, and the node itself still connects: its traffic to its own address never passes through `FORWARD`.

```console runnable
$ sudo iptables -L DOCKER-USER -v -n | grep 6379 | awk '{print $1, $2, $3, $6, $NF}'
2 120 DROP eth0 6379
```

Two packets, node2's connection request and its retry. The docs add a caution about this match: "Using the `conntrack` extension may result in degraded performance" (from the docs).

### Only some clients

The docs' way to let only one address in: "insert a negated rule at the top of the `DOCKER-USER` filter chain. For example, the following rule drops packets from all IP addresses except `192.0.2.2`" (from the docs):

```bash
iptables -I DOCKER-USER -i ext_if ! -s 192.0.2.2 -j DROP
```

On node1, with `eth0` for `ext_if` and an address that isn't node2's (`172.19.0.99`), so node2 is the one shut out:

```console runnable
$ sudo iptables -F DOCKER-USER; sudo iptables -I DOCKER-USER -i eth0 ! -s 172.19.0.99 -j DROP; sudo iptables -S DOCKER-USER
-N DOCKER-USER
-A DOCKER-USER ! -s 172.19.0.99/32 -i eth0 -j DROP
```

```console runnable
$ ssh node2 curl -s -m 3 -o /dev/null -w '%{http_code}' http://node1:8095; echo; docker exec public-web wget -qO- -T 3 http://172.19.0.2:5000/v2/; echo exit $?
000
wget: download timed out
exit 1
```

node2 got `000`, as wanted. But public-web's own request to the registry mirror on the LAN timed out as well. The request left through docker0, which this rule doesn't match, but the mirror's **replies** came in on `eth0` from `172.19.0.2`, not `172.19.0.99`, and were dropped. The docs know this: "You may need to allow responses from servers outside the permitted external address ranges. For example, containers may send DNS or HTTP requests to hosts that are not allowed to access the container's services. The following rule accepts any incoming or outgoing packet belonging to a flow that has already been accepted by other rules. It must be placed before `DROP` rules" (from the docs):

```console runnable
$ sudo iptables -I DOCKER-USER -m state --state RELATED,ESTABLISHED -j ACCEPT; sudo iptables -S DOCKER-USER; docker exec public-web wget -qO- -T 3 http://172.19.0.2:5000/v2/; echo
-N DOCKER-USER
-A DOCKER-USER -m state --state RELATED,ESTABLISHED -j ACCEPT
-A DOCKER-USER ! -s 172.19.0.99/32 -i eth0 -j DROP
{}
```

```console runnable
$ sudo iptables -L DOCKER-USER -v -n
Chain DOCKER-USER (1 references)
 pkts bytes target     prot opt in     out     source               destination
   10   830 ACCEPT     all  --  *      *       0.0.0.0/0            0.0.0.0/0            state RELATED,ESTABLISHED
    7   420 DROP       all  --  eth0   *      !172.19.0.99          0.0.0.0/0
```

With the `ESTABLISHED` rule inserted above it (`-I` puts it first), the mirror answered, `{}`. The `ACCEPT` rule counted 10 packets: the second wget's exchange with the mirror. The `DROP` rule's 7 are node2's attempts and the replies dropped during the first wget.

```console runnable
$ sudo iptables -F DOCKER-USER; sudo iptables -S DOCKER-USER
-N DOCKER-USER
```

Back on the firewall setup, where the rule for 6379 is still in place: the same allow-list in one rule, for one port, with the `conntrack` match from before:

```console runnable
$ sudo iptables -I DOCKER-USER -i eth0 -p tcp -m conntrack --ctstate NEW --ctorigdstport 8095 ! --ctorigsrc 172.19.0.99 -j DROP; sudo iptables -S DOCKER-USER; ssh node2 'curl -s -m 3 -o /dev/null -w "%{http_code}\n" http://node1:8095; echo exit $?'; curl -s -m 3 -o /dev/null -w '%{http_code}\n' http://172.19.0.3:8095
-N DOCKER-USER
-A DOCKER-USER -i eth0 -p tcp -m conntrack --ctstate NEW ! --ctorigsrc 172.19.0.99 --ctorigdstport 8095 -j DROP
-A DOCKER-USER -i eth0 -p tcp -m conntrack --ctstate NEW --ctorigdstport 6379 -j DROP
000
exit 28
200
```

`! --ctorigsrc 172.19.0.99` is the client's original source address, and `--ctstate NEW` limits the rule to new connections, so the containers' replies need no extra rule. node2 got `000` (curl gave up, exit status 28), the node got `200`, and public-web's own connection still worked:

```console runnable
$ docker exec public-web wget -qO- -T 3 http://172.19.0.2:5000/v2/; echo
{}
```

```console runnable
$ sudo iptables -F DOCKER-USER; sudo iptables -P INPUT ACCEPT; sudo iptables -F INPUT; pkill -f '[h]ttp.server 7070'; sudo iptables -S INPUT; sudo iptables -S DOCKER-USER
-P INPUT ACCEPT
-N DOCKER-USER
```

The last step put everything back: the `INPUT` policy to `ACCEPT`, both chains empty. Rules you add with `iptables` are lost at the next reboot unless your distribution saves them; *Filtering traffic to containers* in [[advanced-networking]] covers keeping them, rule order, `--ctorigsrc` against `-s`, and the same rules with nftables.

```quiz
id: dport-forward
question: "web is published with `-p 8080:80`. Why does `iptables -I DOCKER-USER -p tcp --dport 8080 -j DROP` never drop anything?"
options:
  - DOCKER-USER is only for outgoing traffic
  - text: "DNAT already changed the destination port to the container's 80 before the packet reached FORWARD"
    correct: true
  - Rules in DOCKER-USER need `-j REJECT`
  - The rule must be in INPUT
explain: "Match the client's original port with `-m conntrack --ctorigdstport 8080`. `--dport 80` would hit port 80 of every container."
```

```quiz
id: allowlist-replies
question: "After `iptables -I DOCKER-USER -i eth0 ! -s 192.0.2.2 -j DROP`, containers can no longer download anything. Why?"
options:
  - The rule blocks the containers' outgoing packets
  - text: "The replies from outside servers arrive on eth0 from addresses other than 192.0.2.2, and the rule drops them"
    correct: true
  - DOCKER-USER disables masquerading
  - DNS is blocked by the rule
explain: "Put `-m state --state RELATED,ESTABLISHED -j ACCEPT` above it, as the docs say, or match only new connections with `-m conntrack --ctstate NEW`."
```

## Auditing a host

What does a node expose? Four containers on appnet for the audit:

| Container | Started with |
|---|---|
| public-web | nginx, `-p 8095:80` |
| cache | redis, `-p 127.0.0.1:6379:6379` |
| random | nginx, `-p 80`, a host port picked by Docker |
| api | httpd, `--expose 9000`, nothing published |

```console runnable
$ docker ps --format 'table {{.Names}}\t{{.Ports}}'
NAMES        PORTS
api          80/tcp, 9000/tcp
random       0.0.0.0:32772->80/tcp, [::]:32772->80/tcp
cache        127.0.0.1:6379->6379/tcp
public-web   0.0.0.0:8095->80/tcp, [::]:8095->80/tcp
```

Read the `Ports` column entry by entry:

- `0.0.0.0:...` and `[::]:...` are open to every network the node is on. Each one needs a reason.
- `127.0.0.1:...` is local only.
- A port with no `->`, like api's `80/tcp, 9000/tcp`, is exposed and not published: reachable only from its own networks.

### Filtering docker ps by port

`docker ps` has two port filters. The reference: "The `publish` and `expose` filters show only containers that have published or exposed port with a given port number, port range, and/or protocol. The default protocol is `tcp` when not specified" (from the docs).

```console runnable
$ docker ps --filter publish=8095 --format '{{.Names}}'; echo ---; docker ps --filter publish=80 --format '{{.Names}}'; echo ---; docker ps --filter expose=80 --format '{{.Names}}'
public-web
---
---
api
random
public-web
```

`publish=8095` found public-web, but `publish=80` found nothing, although random publishes its port 80, and `expose=80` found three containers. The daemon compares `publish` with the **host** port and `expose` with the **container** port (from the source, `daemon/list.go`):

```go
	if len(filter.expose) > 0 || len(filter.publish) > 0 {
		shouldSkip := true
		for _, port := range container.Ports {
			publishedPort := fmt.Sprintf("%d/%s", port.PublicPort, port.Type)
			exposedPort := fmt.Sprintf("%d/%s", port.PrivatePort, port.Type)
			if filter.publish[publishedPort] || filter.expose[exposedPort] {
				shouldSkip = false
				break
			}
		}
		if shouldSkip {
			return excludeContainer
		}
	}
```

`PublicPort` is the host side of a binding and `PrivatePort` the container side. An exposed port that isn't published is in the list with `PublicPort` 0, which is how api matched `expose=80`: httpd's image exposes 80. The reference's own example shows a container published as `0.0.0.0:32768->80/tcp` found with `--filter publish=80`; on Docker 29.8.1 that filter matches host port 80 only, so search for a container port with `expose`.

```console runnable
$ docker ps --filter expose=9000 --format '{{.Names}}'; echo ---; docker ps --filter publish=6000-7000 --format '{{.Names}}'; echo ---; docker ps --filter publish=6379/udp --format '{{.Names}}'
api
---
cache
---
```

`expose=9000` found api through `--expose 9000`. A range, `6000-7000`, matched cache's 6379. `/udp` changes the protocol, and cache publishes TCP only.

```console runnable
$ docker ps --filter publish=127.0.0.1:6379
Error response from daemon: filter for 'publish' should not contain ':': 127.0.0.1:6379
```

```console runnable
$ docker ps --filter publish=80/xyz
CONTAINER ID   IMAGE     COMMAND   CREATED   STATUS    PORTS     NAMES
```

The value is a port or a range with an optional protocol, never an address. An unknown protocol isn't an error; it simply matches nothing. How the value is read (from the source, `daemon/list.go`):

```go
func portOp(key string, filter map[string]bool) func(value string) error {
	return func(value string) error {
		if strings.Contains(value, ":") {
			return fmt.Errorf("filter for '%s' should not contain ':': %s", key, value)
		}
		// support two formats, original format <portnum>/[<proto>] or <startport-endport>/[<proto>]
		portRange, err := network.ParsePortRange(value)
		if err != nil {
			return fmt.Errorf("error while looking up for %s %s: %s", key, value, err)
		}
		for p := range portRange.All() {
			filter[p.String()] = true
		}
		return nil
	}
}
```

### What was asked and what was given

```console runnable
$ docker inspect -f '{{json .HostConfig.PortBindings}}' random; docker inspect -f '{{json .NetworkSettings.Ports}}' random
{"80/tcp":[{"HostIp":"","HostPort":""}]}
{"80/tcp":[{"HostIp":"0.0.0.0","HostPort":"32772"},{"HostIp":"::","HostPort":"32772"}]}
```

`HostConfig.PortBindings` is what `-p 80` asked for: container port 80, no address, no host port. `NetworkSettings.Ports` is what the running container got: `0.0.0.0` and `::`, port 32772. Audit the second; the first only says what the next start will ask for.

```console runnable
$ docker inspect -f '{{json .Config.ExposedPorts}}' api; docker inspect -f '{{json .NetworkSettings.Ports}}' api
{"80/tcp":{},"9000/tcp":{}}
{"80/tcp":null,"9000/tcp":null}
```

`ExposedPorts` holds both of api's ports, 80 from the image and 9000 from `--expose`, and `Ports` maps each to `null`: exposed, not published.

```console runnable
$ for c in $(docker ps -q); do docker inspect -f '{{.Name}}{{range $p, $b := .NetworkSettings.Ports}}{{range $b}} {{.HostIp}}:{{.HostPort}}->{{$p}}{{end}}{{end}}' $c; done
/api
/random 0.0.0.0:32772->80/tcp :::32772->80/tcp
/cache 127.0.0.1:6379->6379/tcp
/public-web 0.0.0.0:8095->80/tcp :::8095->80/tcp
```

One line per container with every binding. The template ranges over `Ports`, a map from the container port (`$p`) to a list of bindings (`$b`), and prints each binding as `ADDRESS:PORT->CONTAINER-PORT`. `::` is the IPv6 "every address". api has no bindings, so only its name.

### From the node's side

```console runnable
$ sudo ss -ltnp | grep docker-proxy | awk '{print $4, $6}'
127.0.0.1:6379 users:(("docker-proxy",pid=73751,fd=8))
0.0.0.0:8095 users:(("docker-proxy",pid=73633,fd=8))
0.0.0.0:32772 users:(("docker-proxy",pid=73853,fd=8))
[::]:8095 users:(("docker-proxy",pid=73639,fd=8))
[::]:32772 users:(("docker-proxy",pid=73860,fd=8))
```

The same five listening sockets, all docker-proxy, with the exact addresses. `ss` also catches what isn't Docker's: a service started on the node itself appears in the same list, so audit with `ss -ltnp` and not only with `docker ps`.

### From another machine

The final word belongs to a client on the network. A small scanner in node2's home folder that tries every TCP port of node1, using bash's `/dev/tcp`:

```console runnable
$ ssh node2 cat scan.sh
for p in $(seq 1 65535); do
  (exec 3<>/dev/tcp/node1/$p) 2>/dev/null && echo "$p open"
done
```

`(exec 3<>/dev/tcp/node1/$p)` opens a connection on file descriptor 3 in a subshell, which succeeds only if something accepted it, and `&&` prints the port then. 65535 tries took about half a minute.

```console runnable
$ ssh node2 bash scan.sh
22 open
8095 open
32772 open
```

Exactly three ports open from the LAN: SSH, public-web's `8095`, and random's `32772`. cache on `127.0.0.1:6379` and api's unpublished ports are invisible. If a scan from another machine shows a port nobody can explain, close it.

```quiz
id: publish-filter
question: "`docker run -d -p 80 nginx` got host port 32772. Which command finds it?"
options:
  - "`docker ps --filter publish=80`"
  - text: "`docker ps --filter publish=32772` or `docker ps --filter expose=80`"
    correct: true
  - "`docker ps --filter publish=0.0.0.0:32772`"
  - "`docker ps --filter port=80`"
explain: "`publish` compares the host port and `expose` the container port. An address in the value is an error: `filter for 'publish' should not contain ':'`."
```

```command
id: filter-publish-cmd
question: List only the containers that publish host port 5432.
accept:
  - docker ps --filter publish=5432
  - docker ps -f publish=5432
  - docker container ls --filter publish=5432
pattern: '^docker (ps|container (ls|ps|list)) (--filter|-f)[ =]publish=5432(/tcp)?$'
```

## In Compose

The same decisions in a Compose file. The reference warns on `ports`: "If you do not specify a host IP (such as `127.0.0.1`), Docker binds to all interfaces (`0.0.0.0`), bypassing host firewall rules. This can expose the container directly to the internet if the host has a public IP address" (from the docs, *Compose file reference*). A project in a folder called shop:

```console runnable
$ cd /home/learner/lab/shop && cat compose.yaml
services:
  web:
    image: nginx:alpine
    ports:
      - "127.0.0.1:8080:80"
  admin:
    image: nginx:alpine
    ports:
      - target: 80
        published: "8081"
        host_ip: 127.0.0.1
  api:
    image: httpd:alpine
    expose:
      - "9000"
```

- `web` uses the short syntax, `"HOST-IP:HOST-PORT:CONTAINER-PORT"`, quoted as the reference asks, "to avoid conflicts with YAML base-60 float" (from the docs).
- `admin` uses the long syntax: `target` is the container port, `published` the host port, as a string, and `host_ip` the address. "If it is not set, it binds to all network interfaces (`0.0.0.0`)" (from the docs).
- `api` only has `expose`: "These ports must be accessible to linked services and should not be published to the host machine. Only the internal container ports can be specified" (from the docs).

```console runnable
$ cd /home/learner/lab/shop && docker compose up -d --quiet-pull 2>/dev/null; docker compose ps --format 'table {{.Service}}\t{{.Ports}}'
SERVICE   PORTS
admin     127.0.0.1:8081->80/tcp
api       80/tcp, 9000/tcp
web       127.0.0.1:8080->80/tcp
```

`--quiet-pull` hides the download progress, and `2>/dev/null` hides Compose's progress lines. Both nginx services are on `127.0.0.1` only. api shows `80/tcp, 9000/tcp`: its image's port and the one from `expose`, neither published.

```console runnable
$ cd /home/learner/lab/shop && docker compose port web 80; docker compose port admin 80; docker compose port api 9000; echo exit $?; docker port shop-api-1 9000; echo exit $?
127.0.0.1:8080
127.0.0.1:8081
invalid IP:0
exit 0
no public port '9000' published for shop-api-1
exit 1
```

`docker compose port SERVICE PORT` prints the binding of one service's port, like `docker port`. For api's unpublished 9000, Compose printed `invalid IP:0`, an empty address and port 0, and exited with status 0; `docker port` on the same container says it plainly and exits with 1. Don't rely on `docker compose port` failing in a script.

```console runnable
$ cd /home/learner/lab/shop && docker compose config | sed -n '/^  admin:/,/^  api:/p'
  admin:
    image: nginx:alpine
    networks:
      default: null
    ports:
      - mode: ingress
        host_ip: 127.0.0.1
        target: 80
        published: "8081"
        protocol: tcp
  api:
```

`docker compose config` prints the file as Compose understood it. The long syntax gained two defaults: `protocol: tcp`, and `mode: ingress`, which the reference describes as how "the port is published in a Swarm setup" (from the docs). On a single engine, as here, the port was published like any other. `networks: default: null` is the project's default network.

```console runnable
$ cd /home/learner/lab/shop && docker compose exec web wget -qO- -T 3 http://api | grep -o '<title>.*</title>'; curl -s -m 2 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080; curl -s -m 2 -o /dev/null -w '%{http_code}\n' http://172.19.0.3:8080; echo exit $?
<title>It works! Apache httpd</title>
200
000
exit 7
```

web reached api by its service name on port 80, through the project's network, with nothing published. From the node, web answered on `127.0.0.1:8080` and not on the LAN address (exit status 7: nothing listening there).

```console runnable
$ cd /home/learner/lab/shop && docker compose down 2>&1 | tail -n 3
 Container shop-api-1 Removed
 Network shop_default Removing
 Network shop_default Removed
```

`docker compose down` removed the containers and the network.

```quiz
id: compose-ports
question: "A Compose service has `ports: [\"8080:80\"]`. Who can reach it?"
options:
  - Only other services in the project
  - Only the Docker host
  - text: Any machine that can reach the host, on port 8080
    correct: true
  - Nobody until `expose` is added
explain: "Without a host IP, Compose publishes on every address, like `docker run -p 8080:80`. Use `\"127.0.0.1:8080:80\"` or `host_ip` to keep it local, and neither `ports` nor `expose` for services that only other services use."
```

## Commands to remember

```command
id: docker-user-cmd
question: "Redis is published on port 6379 of all addresses. Insert a rule at the top of DOCKER-USER that drops new connections to that published port arriving on `eth0`, matching the port the client used."
accept:
  - iptables -I DOCKER-USER -i eth0 -p tcp -m conntrack --ctstate NEW --ctorigdstport 6379 -j DROP
  - iptables -I DOCKER-USER -i eth0 -p tcp -m conntrack --ctorigdstport 6379 --ctstate NEW -j DROP
  - sudo iptables -I DOCKER-USER -i eth0 -p tcp -m conntrack --ctstate NEW --ctorigdstport 6379 -j DROP
pattern: '^(sudo )?iptables -I DOCKER-USER -i eth0 -p tcp -m conntrack (--ctstate NEW --ctorigdstport 6379|--ctorigdstport 6379 --ctstate NEW) -j DROP$'
```

```mistakes
- **Publishing databases and caches so the app can reach them.** A shared network is enough, and nothing outside sees them.
- **Leaving the address out of `-p` for tools only you use.** `-p 8080:80` is every address; write `-p 127.0.0.1:8080:80`.
- **Trusting ufw, firewalld or any `INPUT` rule to protect published ports.** DNAT sends the packets through `FORWARD`.
- **Matching the published port in `DOCKER-USER` with `--dport`.** The packet already carries the container's port; use `-m conntrack --ctorigdstport`.
- **Copying the docs' `! -s` allow-list rule without the `ESTABLISHED` rule above it.** The containers' own connections lose their replies.
- **Auditing with `docker ps --filter publish=CONTAINER-PORT`.** `publish` compares the host port; use `expose` for the container's.
- **Using `-P` on a server.** Every exposed port opens, on every address, on a port that changes with each new container.
- **Trusting `docker compose port` to fail for an unpublished port.** It prints `invalid IP:0` and exits with 0.
```

## Practice

```task
id: private-public
title: One private, one local-only
goal: |
  On `appnet` (the button below creates it if needed), run `httpd:alpine` as `private-api` with **no** published ports, and `nginx:alpine` as `public-web` published on host port **8087** of `127.0.0.1` only. Check that public-web reaches private-api by name.
setup: docker network inspect appnet >/dev/null 2>&1 || docker network create appnet >/dev/null
checks:
  - name: private-api publishes nothing
    run: docker port private-api | wc -l
    expect: "0"
  - name: public-web is published on 127.0.0.1:8087 only
    run: docker port public-web 80/tcp
    expect: 127.0.0.1:8087
  - name: public-web reaches private-api
    run: docker exec public-web wget -qO- -T 3 http://private-api
    match: '[\s\S]*It works![\s\S]*'
solution: |
  docker network inspect appnet >/dev/null 2>&1 || docker network create appnet
  docker run -d --name private-api --network appnet httpd:alpine
  docker run -d --name public-web --network appnet -p 127.0.0.1:8087:80 nginx:alpine
  docker exec public-web wget -qO- http://private-api
```

```task
id: find-exposed
title: Which doors face the LAN?
goal: |
  The button below starts four containers, `svc-a` to `svc-d`. Write the names of those a machine on the LAN can connect to, one per line in alphabetical order, to `~/lab/exposed.txt`.
hints:
  - "`docker ps --format '{{.Names}} {{.Ports}}'`. Which bindings are on every address?"
  - "A port without `->` is not published, and `127.0.0.1` is local."
setup: |
  docker rm -f -v svc-a svc-b svc-c svc-d >/dev/null 2>&1
  mkdir -p /home/learner/lab && rm -f /home/learner/lab/exposed.txt
  docker run -d --name svc-a -p 127.0.0.1:8091:80 nginx:alpine >/dev/null
  docker run -d --name svc-b -p 8092:80 nginx:alpine >/dev/null
  docker run -d --name svc-c --expose 8093 nginx:alpine >/dev/null
  docker run -d --name svc-d -P redis:alpine >/dev/null
  true
checks:
  - name: exposed.txt lists exactly the containers node2 can reach
    run: cat /home/learner/lab/exposed.txt
    expect: |-
      svc-b
      svc-d
  - name: node2 really reaches them
    run: |-
      ssh node2 nc -z -w 2 node1 8092 && ssh node2 nc -z -w 2 node1 $(docker port svc-d 6379/tcp | head -1 | cut -d: -f2) && echo both
    expect: both
    within: 20
solution: |
  docker ps --filter name=svc- --format '{{.Names}} {{.Ports}}' | grep -E '0\.0\.0\.0|\[::\]' | cut -d' ' -f1 | sort > /home/learner/lab/exposed.txt
  cat /home/learner/lab/exposed.txt
```

```task
id: remote-block
title: Published, but not for the LAN
goal: |
  The container **web** is published with `-p 8090:80` on every address, and must stay that way: don't recreate it. Add a firewall rule so that other machines, such as node2, can no longer connect to port 8090, while the node itself still can, and web's own connections to other machines keep working.
hints:
  - "INPUT never sees published ports. Docker leaves the DOCKER-USER chain for your rules."
  - "In FORWARD the destination port is already 80. `-m conntrack --ctorigdstport 8090` matches the port the client used, and `--ctstate NEW` leaves replies alone."
setup: |
  docker rm -f -v web >/dev/null 2>&1
  sudo iptables -F DOCKER-USER
  mkdir -p /home/learner/lab
  docker run -d --name web -p 8090:80 nginx:alpine >/dev/null
  docker inspect -f '{{.Id}}' web > /home/learner/lab/web.id
  true
checks:
  - name: web is the same container, published on 0.0.0.0:8090
    run: |-
      [ "$(docker inspect -f '{{.Id}}' web)" = "$(cat /home/learner/lab/web.id)" ] && docker port web 80/tcp | head -1
    expect: 0.0.0.0:8090
  - name: The node still gets the page
    run: curl -s -m 3 -o /dev/null -w '%{http_code}' http://127.0.0.1:8090
    expect: "200"
    within: 20
  - name: node2 can't connect
    run: ssh node2 curl -s -m 3 -o /dev/null -w '%{http_code}' http://node1:8090; true
    expect: "000"
  - name: web still reaches the registry mirror
    run: docker exec web wget -qO- -T 3 http://$(getent hosts mirror | awk '{print $1}'):5000/v2/
    expect: "{}"
    within: 20
solution: |
  sudo iptables -I DOCKER-USER -i eth0 -p tcp -m conntrack --ctstate NEW --ctorigdstport 8090 -j DROP
  sudo iptables -S DOCKER-USER
```

```exercise
id: close-doors
title: Close the doors that should be closed
prompt: |
  This script starts a shop, and publishes far too much. Fix it so that:

  - `shop-db` (Redis) is **not published** at all
  - `shop-admin` is reachable only from the Docker host, on `127.0.0.1:8098`
  - `shop-web` stays published on port **8097** on all addresses
  - `shop-web` can still reach `shop-db` on port 6379

  The checker runs the script and inspects the ports.
file: /home/learner/lab/m07/shop.sh
lang: shell
starter: |
  #!/bin/sh
  docker network inspect edge >/dev/null 2>&1 || docker network create edge
  docker rm -f shop-db shop-admin shop-web >/dev/null 2>&1
  docker run -d --name shop-db --network edge -p 6379:6379 redis:alpine
  docker run -d --name shop-admin --network edge -p 8098:80 httpd:alpine
  docker run -d --name shop-web --network edge -p 8097:80 nginx:alpine
before: docker rm -f shop-db shop-admin shop-web >/dev/null 2>&1; true
checks:
  - name: The script runs
    run: sh /home/learner/lab/m07/shop.sh >/dev/null 2>&1; docker inspect -f '{{.State.Running}}' shop-db shop-admin shop-web | sort -u
    expect: "true"
  - name: shop-db is not published
    run: docker port shop-db | wc -l
    expect: "0"
  - name: shop-admin is on 127.0.0.1:8098 only
    run: docker port shop-admin 80/tcp
    expect: 127.0.0.1:8098
  - name: shop-web is on 8097, all addresses
    run: docker port shop-web 80/tcp | grep -c '^0\.0\.0\.0:8097$'
    expect: "1"
  - name: shop-web still reaches shop-db
    run: docker exec shop-web sh -c 'nc -z -w 2 shop-db 6379 && echo reachable'
    expect: reachable
solution: |
  #!/bin/sh
  docker network inspect edge >/dev/null 2>&1 || docker network create edge
  docker rm -f shop-db shop-admin shop-web >/dev/null 2>&1
  docker run -d --name shop-db --network edge redis:alpine
  docker run -d --name shop-admin --network edge -p 127.0.0.1:8098:80 httpd:alpine
  docker run -d --name shop-web --network edge -p 8097:80 nginx:alpine
```
