---
id: routing-mesh-and-overlays
title: The routing mesh and overlay networks
summary: Tasks land on whichever nodes the scheduler picks, so neither users nor other services can depend on where they run. The routing mesh makes a published port answer on every node, and overlay networks let services find each other by name across nodes. Follow one request from a node with no task through DNAT, the ingress sandbox, IPVS and the task's own redirect; publish in host mode; resolve virtual IPs, tasks and DNS round robin; watch VXLAN and IPsec on the wire; and set address pools and a custom ingress.
minutes: 40
objectives:
  - Follow a request through the routing mesh, from the node's DNAT and docker-proxy to the ingress sandbox, IPVS and the task's redirect
  - Publish ports by long and short syntax, over TCP or UDP, on a chosen or random port, and in host mode
  - Connect services through an overlay network, and tell a virtual IP, `tasks.<name>`, DNS round robin and direct server return apart
  - Read an overlay network's namespace, VXLAN device and forwarding table, and its packets with and without encryption
  - Choose address pools and the data path port at `docker swarm init`, and replace the ingress network safely
sources:
  - title: "Use Swarm mode routing mesh"
    url: https://docs.docker.com/engine/swarm/ingress/
  - title: "Manage swarm service networks"
    url: https://docs.docker.com/engine/swarm/networking/
  - title: "Overlay network driver"
    url: https://docs.docker.com/engine/network/drivers/overlay/
  - title: "Networking with overlay networks"
    url: https://docs.docker.com/engine/network/tutorials/overlay/
resources:
  - title: "IPVS"
    url: https://en.wikipedia.org/wiki/IP_Virtual_Server
    kind: article
    note: "The Linux kernel load balancer behind the routing mesh and virtual IPs."
  - title: "RFC 7348: VXLAN"
    url: https://www.rfc-editor.org/rfc/rfc7348
    kind: spec
    note: "The encapsulation overlay networks use to carry container traffic between nodes."
  - title: "moby: daemon/libnetwork/service_linux.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/libnetwork/service_linux.go
    kind: reference
    note: "How the Engine publishes ingress ports, marks packets for IPVS and redirects them in each task."
  - title: "traefik/whoami"
    url: https://github.com/traefik/whoami
    kind: tool
    note: "The tiny web server this lesson uses to see which task answered and who it thinks called."
---

## A published port answers on every node

In [[containers-from-zero]], `-p 8080:80` opened a port on one host. A service's published port opens on **every node in the swarm**, whether or not that node runs a task of it. To see it, keep node3 free of tasks with a placement constraint ([[swarm-operations]]), and run `traefik/whoami`, a tiny web server that answers with its own hostname and addresses and the address of whoever asked:

```console runnable
$ docker service create -d --name hello --replicas 2 --constraint node.hostname!=node3 --publish published=8081,target=80 traefik/whoami:v1.11; sleep 6; docker service ps hello --format '{{.Name}} {{.Node}} {{.CurrentState}}'
gwk2qwtor1e7nmdnhu49gf392
hello.1 node2 Running 5 seconds ago
hello.2 node1 Running 5 seconds ago
```

- **`--publish published=8081,target=80`**: the long form of `-p 8081:80`. `published` is the port on the nodes, `target` the port inside the tasks.
- **`--constraint node.hostname!=node3`**: tasks only on node1 and node2.

Now ask node3, which runs nothing:

```console runnable
$ for i in 1 2 3 4; do wget -qO- http://node3:8081 | grep Hostname; done
Hostname: bbd9b0eb8759
Hostname: fd4dfee96996
Hostname: bbd9b0eb8759
Hostname: fd4dfee96996
```

Four answers, from two containers in turn. Every node listens on the published port and passes the connection to one of the service's tasks: this is the **routing mesh** (from the docs): "The routing mesh enables each node in the swarm to accept connections on published ports for any service running in the swarm, even if there's no task running on the node."

```diagram routing-mesh
A request to port 8081 on node3, which runs no task, is passed over the ingress network to a task on node1 or node2.
```

So you can point users, DNS or an external load balancer at any node, or all of them, and tasks moving around never breaks the address. The whole answer:

```console runnable
$ wget -qO- http://node3:8081
Hostname: bbd9b0eb8759
IP: 127.0.0.1
IP: ::1
IP: 10.0.0.7
IP: 172.18.0.3
RemoteAddr: 10.0.0.4:37156
GET / HTTP/1.1
Host: node3:8081
User-Agent: Wget
Accept: */*
Connection: close
```

- **`Hostname: bbd9b0eb8759`**: the container that answered.
- **`IP: 10.0.0.7`**: its address on the **`ingress`** network, and **`IP: 172.18.0.3`** its address on **`docker_gwbridge`**. Every task that publishes a port gets both.
- **`RemoteAddr: 10.0.0.4:37156`**: who connected, as the container sees it. It is not node1, where `wget` ran, but an address on `ingress`: node3's, as the next steps show.

```quiz
id: mesh-no-task
question: node3 runs no task of `hello`. What happens when you open `http://node3:8081`?
options:
  - text: node3 passes the connection to a task on another node, and it answers
    correct: true
  - text: The connection is refused
    why: "Every node listens on a mesh-published port."
  - text: The swarm starts a task on node3 first
    why: "The mesh forwards to the tasks that exist."
  - text: It answers only if node3 is a manager
    why: "Workers take part in the mesh too."
explain: Every node listens on a port published through the mesh and forwards to a task that can serve it.
```

## The path of one request

The service's endpoint, what the managers allocated for it:

```console runnable
$ docker service inspect -f '{{json .Endpoint}}' hello | jq
{
  "Spec": {
    "Mode": "vip",
    "Ports": [
      {
        "Protocol": "tcp",
        "TargetPort": 80,
        "PublishedPort": 8081,
        "PublishMode": "ingress"
      }
    ]
  },
  "Ports": [
    {
      "Protocol": "tcp",
      "TargetPort": 80,
      "PublishedPort": 8081,
      "PublishMode": "ingress"
    }
  ],
  "VirtualIPs": [
    {
      "NetworkID": "rp595j1xfrimi1115ed3t47kf",
      "Addr": "10.0.0.5/24"
    }
  ]
}
```

- **`Spec`**: what you asked for. **`Mode: vip`** is the default endpoint mode, **`PublishMode: ingress`** the routing mesh.
- **`Ports`**: what was allocated, here the same.
- **`VirtualIPs`**: one **virtual IP**, **`10.0.0.5`**, on the network **`rp595j1x…`**, which is `ingress`:

```console runnable
$ docker network inspect ingress | jq '.[0] | {Name, Id, Scope, Driver, Ingress, IPAM: .IPAM.Config, Options, Peers}'; docker network inspect ingress | jq -r '.[0].Containers[] | .Name + " " + .IPv4Address'
{
  "Name": "ingress",
  "Id": "rp595j1xfrimi1115ed3t47kf",
  "Scope": "swarm",
  "Driver": "overlay",
  "Ingress": true,
  "IPAM": [
    {
      "Subnet": "10.0.0.0/24",
      "Gateway": "10.0.0.1"
    }
  ],
  "Options": {
    "com.docker.network.driver.overlay.vxlanid_list": "4096"
  },
  "Peers": [
    {
      "Name": "fe0b4ef9b601",
      "IP": "172.19.0.3"
    },
    {
      "Name": "5f248632f9e7",
      "IP": "172.19.0.4"
    },
    {
      "Name": "6f908a16fce6",
      "IP": "172.19.0.5"
    }
  ]
}
hello.2.0e10xs65wgvrt1kj5lli5vdj9 10.0.0.7/24
ingress-endpoint 10.0.0.2/24
```

- **`Scope: swarm`**, **`Driver: overlay`**, **`Ingress: true`**: the overlay network the swarm creates for the mesh.
- **`Subnet: 10.0.0.0/24`**: the first `/24` of the default pool for swarm networks, `10.0.0.0/8` (from the source, moby `daemon/libnetwork/ipamutils/utils.go`):

```go
	globalScopeDefaultNetworks = []*NetworkToSplit{
		{netip.MustParsePrefix("10.0.0.0/8"), 24},
	}
```

- **`vxlanid_list: 4096`**: its VXLAN network identifier, the VNI, below.
- **`Peers`**: the three nodes, by their addresses on the nodes' own network.
- **`Containers`** lists only this node's endpoints: **`hello.2`**, the task on node1, at **`10.0.0.7`**, and **`ingress-endpoint`**, **`10.0.0.2`**, the node's own foot in the network.

### On the node that receives it

On node3, port 8081:

```console runnable
$ ssh -n node3 'sudo ss -ltnp | grep 8081; sudo iptables-save -t nat | grep 8081; sudo iptables-save -t filter | grep 8081'
LISTEN 0      4096         0.0.0.0:8081       0.0.0.0:*    users:(("docker-proxy",pid=10407,fd=8))
LISTEN 0      4096            [::]:8081          [::]:*    users:(("docker-proxy",pid=10414,fd=8))
-A DOCKER ! -i docker_gwbridge -p tcp -m tcp --dport 8081 -j DNAT --to-destination 172.18.0.2:8081
-A DOCKER -d 172.18.0.2/32 ! -i docker_gwbridge -o docker_gwbridge -p tcp -m tcp --dport 8081 -j ACCEPT
```

- **`docker-proxy`** listens on 8081, IPv4 and IPv6: the same userland proxy as `docker run -p` ([[networking]]).
- **`DNAT --to-destination 172.18.0.2:8081`**: packets from outside to port 8081 go to **`172.18.0.2`**, on `docker_gwbridge`, still to port 8081.

The docs say "On the swarm nodes themselves, port 8080 may not actually be bound". In Docker 29.8.1, it is: the swarm publishes ingress ports with the bridge driver's own machinery (from the source, moby `daemon/libnetwork/service_linux.go`):

```go
// addIngressPorts publishes the ingress ports being referenced for the first
// time on the load-balancer sandbox's gateway endpoint, reusing the bridge
// driver's port-publishing machinery (DNAT + forwarding rules + host-port
// reservation).
```

`172.18.0.2` is in a network namespace of its own on each node, **`ingress_sbox`**, the ingress sandbox:

```console runnable
$ ssh -n node3 'ns=/run/docker/netns/ingress_sbox; sudo nsenter --net=$ns ip -br addr | grep UP; sudo nsenter --net=$ns iptables -t mangle -S | grep MARK; sudo nsenter --net=$ns iptables -t nat -S POSTROUTING | grep ipvs'
eth0@if256       UP             10.0.0.4/24 10.0.0.5/32
eth1@if259       UP             172.18.0.2/16
-A PREROUTING -p tcp -m tcp --dport 8081 -j MARK --set-xmark 0x10e/0xffffffff
-A INPUT -d 10.0.0.5/32 -j MARK --set-xmark 0x10e/0xffffffff
-A POSTROUTING -d 10.0.0.0/24 -m ipvs --ipvs -j SNAT --to-source 10.0.0.4
```

- **`eth0`**: **`10.0.0.4`**, node3's address on `ingress`, and **`10.0.0.5/32`**, the service's virtual IP.
- **`eth1`**: **`172.18.0.2`**, its address on `docker_gwbridge`, where the DNAT sends the packets.
- **`--dport 8081 -j MARK --set-xmark 0x10e`**: in the `mangle` table, packets to port 8081 get the firewall mark **`0x10e`**, 270. Packets to the virtual IP get the same mark.
- **`-m ipvs --ipvs -j SNAT --to-source 10.0.0.4`**: packets the load balancer sends on get node3's ingress address as their source. That is the **`RemoteAddr: 10.0.0.4`** the task saw.

The mark selects a service in **IPVS**, the kernel's load balancer:

```console runnable
$ ssh -n node3 'sudo nsenter --net=/run/docker/netns/ingress_sbox cat /proc/net/ip_vs'
IP Virtual Server version 1.2.1 (size=4096)
Prot LocalAddress:Port Scheduler Flags
  -> RemoteAddress:Port Forward Weight ActiveConn InActConn
FWM  0000010E rr
  -> 0A000007:0000      Masq    1      0          3
  -> 0A000006:0000      Masq    1      0          2
```

- **`FWM 0000010E rr`**: a virtual service matched by firewall mark `0x10e`, scheduled **round robin**: each new connection goes to the next server.
- **`0A000007:0000`** and **`0A000006:0000`**: the real servers in hex, `10.0.0.7` and `10.0.0.6`, the two tasks, port 0, any port.
- **`Masq`**: forwarded by NAT. **`InActConn`**: closed connections IPVS still remembers, five here from the five requests.

### In the task

The packet crosses `ingress` to the task's node, still to port 8081. The task's own namespace turns it into port 80:

```console runnable
$ p=$(docker inspect -f '{{.State.Pid}}' $(docker ps -q --filter name=hello.)); sudo nsenter -n -t $p ip -br addr | grep UP; sudo nsenter -n -t $p ip route; sudo nsenter -n -t $p iptables -t nat -S PREROUTING | grep REDIRECT; sudo nsenter -n -t $p iptables -S INPUT | grep -v '^-P'
eth0@if342       UP             10.0.0.7/24
eth1@if344       UP             172.18.0.3/16
default via 172.18.0.1 dev eth1
10.0.0.0/24 dev eth0 proto kernel scope link src 10.0.0.7
172.18.0.0/16 dev eth1 proto kernel scope link src 172.18.0.3
-A PREROUTING -d 10.0.0.7/32 -p tcp -m tcp --dport 8081 -j REDIRECT --to-ports 80
-A INPUT -d 10.0.0.7/32 -p tcp -m tcp --dport 80 -m conntrack --ctstate NEW,ESTABLISHED -j ACCEPT
-A INPUT -d 10.0.0.7/32 -p sctp -j DROP
-A INPUT -d 10.0.0.7/32 -p udp -j DROP
-A INPUT -d 10.0.0.7/32 -p tcp -j DROP
```

- **`eth0`** on `ingress`, **`eth1`** on `docker_gwbridge`, and the **default route via `172.18.0.1`**: the task's own outgoing traffic leaves through `docker_gwbridge`, not through the mesh.
- **`REDIRECT --to-ports 80`**: 8081 becomes 80 inside the task.
- **`INPUT`**: on its `ingress` address, the task accepts only port 80, and drops every other TCP, UDP and SCTP packet. Only published ports are reachable through the mesh.

The rules are written per published port (from the source, `service_linux.go`):

```go
		rules = append(rules,
			[]string{"-t", "nat", "-A", "PREROUTING", "-d", ipAddr, "-p", protocol, "--dport", publishedPort, "-j", "REDIRECT", "--to-port", targetPort},

			// Allow only incoming connections to exposed ports
			[]string{"-I", "INPUT", "-d", ipAddr, "-p", protocol, "--dport", targetPort, "-m", "conntrack", "--ctstate", "NEW,ESTABLISHED", "-j", "ACCEPT"},

			// Allow only outgoing connections from exposed ports
			[]string{"-I", "OUTPUT", "-s", ipAddr, "-p", protocol, "--sport", targetPort, "-m", "conntrack", "--ctstate", "ESTABLISHED", "-j", "ACCEPT"},
		)
	}
```

`docker_gwbridge` is a plain bridge network that the swarm creates on every node:

```console runnable
$ docker network inspect docker_gwbridge | jq '.[0] | {Name, Scope, Driver, IPAM: .IPAM.Config, Options}'
{
  "Name": "docker_gwbridge",
  "Scope": "local",
  "Driver": "bridge",
  "IPAM": [
    {
      "Subnet": "172.18.0.0/16",
      "Gateway": "172.18.0.1"
    }
  ],
  "Options": {
    "com.docker.network.bridge.enable_icc": "false",
    "com.docker.network.bridge.enable_ip_masquerade": "true",
    "com.docker.network.bridge.name": "docker_gwbridge"
  }
}
```

- **`Scope: local`**, **`Driver: bridge`**: one per node, not shared.
- **`enable_icc: false`**: containers on it cannot talk to each other through it. It is only their way out.
- **`enable_ip_masquerade: true`**: outgoing traffic is NATed to the node's address, as on the default bridge.

The whole path of `wget http://node3:8081`:

1. node3's `DNAT` sends it to the ingress sandbox, `172.18.0.2:8081`.
2. The sandbox marks it `0x10e`; IPVS picks a task, `10.0.0.6` or `10.0.0.7`, and SNATs the source to `10.0.0.4`.
3. The packet crosses the `ingress` overlay to the task's node.
4. The task's namespace redirects 8081 to 80, and the web server answers.

## Published ports

A published port belongs to one service on the whole swarm:

```console runnable
$ docker service create --name clash -p 8081:80 traefik/whoami:v1.11
Error response from daemon: rpc error: code = InvalidArgument desc = port '8081' is already in use by service 'hello' (gwk2qwtor1e7nmdnhu49gf392) as an ingress port
```

The check is made on the managers before anything is created (from the source, swarmkit `manager/controlapi/service.go`):

```go
	isPortInUse := func(pc *api.PortConfig, service *api.Service) error {
		if pc.PublishedPort == 0 {
			return nil
		}

		switch pc.PublishMode {
		case api.PublishModeHost:
			if _, ok := ingressPorts[pcToStruct(pc)]; ok {
				return status.Errorf(codes.InvalidArgument, "port '%d' is already in use by service '%s' (%s) as a host-published port", pc.PublishedPort, service.Spec.Annotations.Name, service.ID)
			}

			// Multiple services with same port in host publish mode can
			// coexist - this is handled by the scheduler.
			return nil
		case api.PublishModeIngress:
			_, ingressConflict := ingressPorts[pcToStruct(pc)]
			_, hostModeConflict := hostModePorts[pcToStruct(pc)]
			if ingressConflict || hostModeConflict {
				return status.Errorf(codes.InvalidArgument, "port '%d' is already in use by service '%s' (%s) as an ingress port", pc.PublishedPort, service.Spec.Annotations.Name, service.ID)
			}
		}

		return nil
	}
```

- An **ingress** port conflicts with any other use of it.
- Two services can share a **host-mode** port: the scheduler then keeps their tasks on different nodes.

Without `published`, the swarm picks the port:

```console runnable
$ docker service create -d --name rand -p 80 traefik/whoami:v1.11; docker service inspect -f '{{json .Endpoint.Ports}}' rand
6ia5b65t53xso4obxpxndwsxh
[{"Protocol":"tcp","TargetPort":80,"PublishedPort":30000,"PublishMode":"ingress"}]
```

- **`-p 80`**: only the target.
- **`PublishedPort: 30000`**: the first free port of the swarm's own range (from the source, swarmkit `manager/allocator/portallocator.go`):

```go
const (
	// Start of the dynamic port range from which node ports will
	// be allocated when the user did not specify a port.
	dynamicPortStart = 30000

	// End of the dynamic port range from which node ports will be
	// allocated when the user did not specify a port.
	dynamicPortEnd = 32767
```

Ports can be changed on a running service, and the long form sets the protocol:

```console runnable
$ docker service update -d --publish-add published=8053,target=53,protocol=udp --publish-add published=8082,target=80 --publish-rm 80 rand; sleep 2; docker service inspect -f '{{json .Endpoint.Ports}}' rand | jq -c '.[]'; docker service rm rand
rand
{"Protocol":"udp","TargetPort":53,"PublishedPort":8053,"PublishMode":"ingress"}
{"Protocol":"tcp","TargetPort":80,"PublishedPort":8082,"PublishMode":"ingress"}
rand
```

- **`--publish-add published=8053,target=53,protocol=udp`**: UDP; without `protocol`, TCP. The short form is `-p 8053:53/udp`, and one port can be published twice, once per protocol.
- **`--publish-rm 80`**: removes the publication of target port 80, the random one. `--publish-add` and `--publish-rm` in one update replace a port.
- **`docker service rm rand`** prints the name.

## Host mode: around the mesh

`mode=host` publishes a port only on the nodes that run a task, straight to that task, like `docker run -p`. It only exists in the long form:

```console runnable
$ docker service create -d --name edge --mode global --publish mode=host,published=8085,target=80 traefik/whoami:v1.11; sleep 6; docker service ps edge --format '{{.Node}} {{.CurrentState}} {{.Ports}}'
zb5y7aqos2ast3ul63o3q619p
node3 Running 5 seconds ago *:8085->80/tcp,*:8085->80/tcp
node1 Running 5 seconds ago *:8085->80/tcp,*:8085->80/tcp
node2 Running 5 seconds ago *:8085->80/tcp,*:8085->80/tcp
```

- **`--mode global`**: one task per node, so one port per node.
- **`*:8085->80/tcp`**, twice: IPv4 and IPv6. Each task owns its node's port 8085.

```console runnable
$ sudo ss -ltnp | grep 8085; sudo iptables-save -t nat | grep 8085; getent hosts node3; ssh -n node3 wget -qO- http://node1:8085 | grep -E '^(Hostname|IP|RemoteAddr)'
LISTEN 0      4096         0.0.0.0:8085       0.0.0.0:*    users:(("docker-proxy",pid=20196,fd=8))
LISTEN 0      4096            [::]:8085          [::]:*    users:(("docker-proxy",pid=20202,fd=8))
-A DOCKER ! -i docker0 -p tcp -m tcp --dport 8085 -j DNAT --to-destination 172.17.0.2:80
172.19.0.5      node3
Hostname: ce758e7ae06c
IP: 127.0.0.1
IP: ::1
IP: 172.17.0.2
RemoteAddr: 172.19.0.5:37680
```

- **`docker-proxy`** and **`DNAT --to-destination 172.17.0.2:80`**: straight to the container on **`docker0`**, the default bridge. Without the mesh and without an overlay network, a task joins the default bridge like a plain container.
- **`node3`** is **`172.19.0.5`**, and the task sees **`RemoteAddr: 172.19.0.5`**: the client's real address. The mesh would have shown an `ingress` address.

Two reasons to use host mode:

- **Client addresses.** The app sees the real source address.
- **Your own load balancer** already spreads traffic over the nodes, and needs no second hop.

A host-mode port can be held by one task per node:

```console runnable
$ docker service create -d --name edge2 --replicas 4 --publish mode=host,published=8086,target=80 traefik/whoami:v1.11; sleep 6; docker service ps edge2 --no-trunc --format '{{.Name}} {{.Node}} {{.CurrentState}} {{.Error}}'
c4l7ktsqahefvlevlgg41rhxm
edge2.1 node2 Running 5 seconds ago
edge2.2 node1 Running 5 seconds ago
edge2.3  Pending 5 seconds ago "no suitable node (host-mode port already in use on 3 nodes)"
edge2.4 node3 Running 5 seconds ago
```

- Three tasks, one per node, and **`edge2.3`** **`Pending`**: **`"no suitable node (host-mode port already in use on 3 nodes)"`**. It waits until a node frees port 8086 or joins.

Without `published`, each task gets a port of its own:

```console runnable
$ docker service create -d --name edge3 --replicas 4 --publish mode=host,target=80 traefik/whoami:v1.11; sleep 6; docker service ps edge3 --format '{{.Name}} {{.Node}} {{.Ports}}'; cat /proc/sys/net/ipv4/ip_local_port_range; docker service rm edge edge2 edge3
kuh04hxswym8dsmmoo71l6eyv
edge3.1 node3 *:32773->80/tcp,*:32773->80/tcp
edge3.2 node3 *:32772->80/tcp,*:32772->80/tcp
edge3.3 node2 *:32770->80/tcp,*:32770->80/tcp
edge3.4 node1 *:32769->80/tcp,*:32769->80/tcp
32768	60999
edge
edge2
edge3
```

- **`edge3.1`** and **`edge3.2`**, both on node3, on **`32773`** and **`32772`**: each picked by the Engine on its node from the kernel's ephemeral range, **`32768 60999`**, as for `docker run -p 80`. Find them with `docker service ps`.

The docs: "If you expect to run multiple service tasks on each node (such as when you have 5 nodes but run 10 replicas), you cannot specify a static target port. Either allow Docker to assign a random high-numbered port (by leaving off the `published`), or ensure that only a single instance of the service runs on a given node". `--replicas-max-per-node 1` is the other way ([[swarm-operations]]).

## Overlay networks

Published ports are for traffic from outside. Services talk to each other over **overlay networks**: one network spanning every node, with traffic between nodes wrapped in **VXLAN** on UDP port 4789. Create one on a manager:

```console runnable
$ docker network create -d overlay --attachable backend; docker network inspect backend | jq '.[0] | {Name, Scope, Driver, Attachable, Ingress, IPAM: .IPAM.Config, Options}'
r6l8k21k0wv79dqwa8r7egj3j
{
  "Name": "backend",
  "Scope": "swarm",
  "Driver": "overlay",
  "Attachable": true,
  "Ingress": false,
  "IPAM": [
    {
      "Subnet": "10.0.1.0/24",
      "Gateway": "10.0.1.1"
    }
  ],
  "Options": {
    "com.docker.network.driver.overlay.vxlanid_list": "4097"
  }
}
```

- **`--attachable`**: plain containers may join it too, with `docker run --network backend`. Without it, only services can.

  Joining one is not instant. A plain container's attachment has to be allocated by a manager, and
  on a busy node the request can run out of time before that finishes:

```console runnable
$ docker run --rm --network backend busybox wget -qO- http://api
docker: Error response from daemon: failed to set up container networking: attaching to network failed, make sure your network options are correct and check manager logs: context deadline exceeded
```

  `context deadline exceeded` is a timeout, not a refusal: the network options in that message are
  rarely the problem. Run it again, and on a cluster whose managers are healthy it attaches. A
  service task does not hit this, because the manager allocates its network before the task is
  dispatched to a node - it is specific to attaching a container of your own after the fact.
- **`Scope: swarm`**: it exists for the whole swarm.
- **`Subnet: 10.0.1.0/24`**: allocated right away. The docs say "The network's subnet and gateway are dynamically configured when a service connects to the network for the first time"; here the network has a subnet before any service uses it.
- **`vxlanid_list: 4097`**: the next free VNI. They start at 4096 (from the source, moby `daemon/libnetwork/drivers/overlay/ovmanager/ovmanager.go`):

```go
const (
	networkType = "overlay"
	// The lowest VNI value to auto-assign. Windows does not support VXLAN IDs
	// which overlap the range of 802.1Q VLAN IDs [0, 4095].
	vxlanIDStart = 4096
	// The largest VNI value permitted by RFC 7348.
	vxlanIDEnd = (1 << 24) - 1
)
```

A service with no published ports on it:

```console runnable
$ docker service create -d --name api --replicas 3 --network backend traefik/whoami:v1.11; sleep 6; docker service inspect -f '{{json .Endpoint.VirtualIPs}}' api; docker service ps api --format '{{.Name}} {{.Node}}'
ktt253dgoj2qqft8os8jjtrjr
[{"NetworkID":"r6l8k21k0wv79dqwa8r7egj3j","Addr":"10.0.1.2/24"}]
api.1 node2
api.2 node1
api.3 node3
```

- **`VirtualIPs`**: one virtual IP, **`10.0.1.2`**, on `backend`. No `ingress` address: nothing is published.
- Three tasks, one per node.

### Service discovery

Every container on the network asks Docker's embedded DNS server, as on a user-defined bridge ([[networking]]):

```console runnable
$ docker run -d --name client --network backend busybox sleep 3600; docker exec client nslookup api; docker exec client nslookup tasks.api
875beee025ac5a846e060d9f7a0dd4ead774825fc49d27392babf15faded0f9f
Server:		127.0.0.11
Address:	127.0.0.11:53

Non-authoritative answer:
Name:	api
Address: 10.0.1.2

Non-authoritative answer:

Server:		127.0.0.11
Address:	127.0.0.11:53

Non-authoritative answer:
Name:	tasks.api
Address: 10.0.1.5
Name:	tasks.api
Address: 10.0.1.3
Name:	tasks.api
Address: 10.0.1.4

Non-authoritative answer:
```

- **`Server: 127.0.0.11`**: the embedded DNS server, inside the container.
- **`Name: api`**, **`Address: 10.0.1.2`**: the service name resolves to its virtual IP, which stays the same while tasks come and go.
- **`tasks.api`**: every running task's own address, **`10.0.1.5`**, **`10.0.1.3`**, **`10.0.1.4`**. For clients that must reach each replica, such as members of a database cluster finding each other.
- **`Non-authoritative answer:`** appears once per query: BusyBox `nslookup` asks for an IPv4 and an IPv6 address, and the IPv6 query has no answer.

```console runnable
$ for i in 1 2 3; do docker exec client wget -qO- http://api | grep -E '^(Hostname|RemoteAddr)'; done; docker network inspect backend | jq -r '.[0].Containers[] | .Name + " " + .IPv4Address'
Hostname: b06a9d200e71
RemoteAddr: 10.0.1.8:60378
Hostname: 4e2583f48e5a
RemoteAddr: 10.0.1.8:60394
Hostname: 80b47f9fb71c
RemoteAddr: 10.0.1.8:60398
api.2.grpeaa73kunnr2zoaw23joer2 10.0.1.4/24
client 10.0.1.9/24
backend-endpoint 10.0.1.8/24
```

- Three requests to `http://api`, three tasks: connections to the virtual IP are balanced round robin.
- **`RemoteAddr: 10.0.1.8`**: not the client, **`10.0.1.9`**, but **`backend-endpoint`**. `docker network inspect` on node1 lists only node1's endpoints: the task `api.2`, the container `client`, and this one.

`backend-endpoint` is node1's **load balancer** for `backend`, in a namespace of its own:

```console runnable
$ ns=/run/docker/netns/lb_$(docker network inspect -f '{{.ID}}' backend | cut -c1-9); echo $ns; sudo nsenter --net=$ns ip -br addr | grep UP; sudo nsenter --net=$ns iptables -t mangle -S | grep MARK; sudo nsenter --net=$ns iptables -t nat -S POSTROUTING | grep ipvs; sudo nsenter --net=$ns cat /proc/net/ip_vs
/run/docker/netns/lb_r6l8k21k0
eth0@if350       UP             10.0.1.8/24 10.0.1.2/32
-A INPUT -d 10.0.1.2/32 -j MARK --set-xmark 0x108/0xffffffff
-A POSTROUTING -d 10.0.1.0/24 -m ipvs --ipvs -j SNAT --to-source 10.0.1.8
IP Virtual Server version 1.2.1 (size=4096)
Prot LocalAddress:Port Scheduler Flags
  -> RemoteAddress:Port Forward Weight ActiveConn InActConn
FWM  00000108 rr
  -> 0A000103:0000      Masq    1      0          1
  -> 0A000105:0000      Masq    1      0          1
  -> 0A000104:0000      Masq    1      0          1
```

- **`lb_r6l8k21k0`**: `lb_` and the start of the network ID.
- **`eth0`**: **`10.0.1.8`**, and the virtual IP **`10.0.1.2/32`**. A container asking for `10.0.1.2` reaches this namespace.
- **`MARK --set-xmark 0x108`** on packets to the VIP, then IPVS, round robin over **`0A000103`**, **`0A000105`**, **`0A000104`**: the three tasks.
- **`SNAT --to-source 10.0.1.8`**: so the replies come back through the load balancer. The tasks see `10.0.1.8`.

Each node has one per overlay network it uses, and connections are balanced by the node they start from.

```console runnable
$ p=$(docker inspect -f '{{.State.Pid}}' client); sudo nsenter -n -t $p ip -br addr | grep UP; sudo nsenter -n -t $p ip route
eth0@if359       UP             10.0.1.9/24
eth1@if361       UP             172.18.0.5/16
default via 172.18.0.1 dev eth1
10.0.1.0/24 dev eth0 proto kernel scope link src 10.0.1.9
172.18.0.0/16 dev eth1 proto kernel scope link src 172.18.0.5
```

- The container on an overlay has **`eth0`** on `backend`, **`eth1`** on `docker_gwbridge`, and its **default route via `docker_gwbridge`**: the overlay carries only traffic to `10.0.1.0/24`.

```command
id: tasks-dns
question: From a container on the `backend` network, look up the address of every task of the service `api` with `nslookup`.
accept: [nslookup tasks.api]
pattern: '^nslookup tasks\.api$'
placeholder: nslookup …
```

### DNS round robin

`--endpoint-mode dnsrr` drops the virtual IP. The service name then returns the tasks' addresses directly, and the client picks one:

```console runnable
$ docker service create -d --name db --endpoint-mode dnsrr --replicas 2 --network backend traefik/whoami:v1.11; sleep 6; docker service inspect -f '{{json .Spec.EndpointSpec}} {{json .Endpoint.VirtualIPs}}' db; docker exec client nslookup db | grep -A1 '^Name'
pdnyq7oqgpv2u9n2s0grq0dwz
{"Mode":"dnsrr"} null
Name:	db
Address: 10.0.1.10
Name:	db
Address: 10.0.1.11
```

- **`{"Mode":"dnsrr"}`** and **`VirtualIPs: null`**.
- **`db`** returns **`10.0.1.10`** and **`10.0.1.11`**, the two tasks, like `tasks.db`.

It fits clients that balance on their own, or a proxy such as HAProxy reading the list. Nothing balances connections for you, and clients that cache DNS answers keep talking to the same task.

```console runnable
$ docker service create --name bad --endpoint-mode dnsrr -p 8090:80 traefik/whoami:v1.11; docker service create -d --name db2 --endpoint-mode dnsrr --publish mode=host,published=8090,target=80 traefik/whoami:v1.11; docker service rm db2
Error response from daemon: rpc error: code = InvalidArgument desc = EndpointSpec: port published with ingress mode can't be used with dnsrr mode
vhxacm7mqsx20u3pxegnxz99g
db2
```

- **`port published with ingress mode can't be used with dnsrr mode`**: the mesh needs a virtual IP.
- **`mode=host`** works with `dnsrr`: **`db2`** was created and removed.

The managers' reasoning (from the source, `service.go`):

```go
		// Publish mode = "ingress" represents Routing-Mesh and current implementation
		// of routing-mesh relies on IPVS based load-balancing with input=published-port.
		// But Endpoint-Spec mode of DNSRR relies on multiple A records and cannot be used
		// with routing-mesh (PublishMode="ingress") which cannot rely on DNSRR.
		// But PublishMode="host" doesn't provide Routing-Mesh and the DNSRR is applicable
		// for the backend network and hence we accept that configuration.

		if epSpec.Mode == api.ResolutionModeDNSRoundRobin && port.PublishMode == api.PublishModeIngress {
			return status.Errorf(codes.InvalidArgument, "EndpointSpec: port published with ingress mode can't be used with dnsrr mode")
		}
```

### Direct server return

By default, the load balancer rewrites the source address, and the replies come back through it. With **direct server return**, "IPVS routes packets by changing the destination MAC address. The source IP and destination virtual IP (VIP) remain unchanged" (from the docs):

```console runnable
$ docker network create -d overlay --opt dsr --attachable dsrnet; docker service create -d --name dapi --replicas 2 --network dsrnet traefik/whoami:v1.11; docker run -d --name dclient --network dsrnet busybox sleep 600; sleep 6; for i in 1 2; do docker exec dclient wget -qO- http://dapi | grep -E '^(Hostname|RemoteAddr)'; done; docker network inspect dsrnet | jq -r '.[0].Containers[] | .Name + " " + .IPv4Address'
ip3jznx06c2u46elcwrqsxx1t
pr01xcj8he34u16apmsc8y4tq
66cd4b816e5339cb5a987aba131ce030983b4ceaa092005d571b1d054aeb81a1
Hostname: 3373ec68056a
RemoteAddr: 10.0.2.7:33696
Hostname: a4efb562136f
RemoteAddr: 10.0.2.7:33710
dclient 10.0.2.7/24
dapi.2.fa4kp9gzbghygsxv0eagcv5is 10.0.2.4/24
dsrnet-endpoint 10.0.2.6/24
```

- **`--opt dsr`** on the network.
- **`RemoteAddr: 10.0.2.7`**: the client's own address, **`dclient`**. The tasks see who called.

```console runnable
$ ns=/run/docker/netns/lb_$(docker network inspect -f '{{.ID}}' dsrnet | cut -c1-9); sudo nsenter --net=$ns cat /proc/net/ip_vs; sudo nsenter --net=$ns iptables -t nat -S POSTROUTING | grep -c ipvs; docker rm -f -v dclient; docker service rm dapi; sleep 3; docker network rm dsrnet
IP Virtual Server version 1.2.1 (size=4096)
Prot LocalAddress:Port Scheduler Flags
  -> RemoteAddress:Port Forward Weight ActiveConn InActConn
FWM  0000010A rr
  -> 0A000203:0000      Route   1      0          1
  -> 0A000204:0000      Route   1      0          1
0
dclient
dapi
dsrnet
```

- **`Route`** instead of **`Masq`**: IPVS forwards the packet unchanged to the task's MAC address, and the task answers the client directly.
- **`0`**: no `SNAT` rule.

The docs: "DSR is supported only for traffic between services on Linux nodes. The ingress routing mesh does not use DSR."

## Inside an overlay network

On each node, an overlay network is a namespace with a bridge and a VXLAN device:

```console runnable
$ ns=/run/docker/netns/1-$(docker network inspect -f '{{.ID}}' backend | cut -c1-10); echo $ns; sudo nsenter --net=$ns ip -br link | grep -v NONE; sudo nsenter --net=$ns ip -d link show vxlan0 | grep -o 'vxlan id.*dstport [0-9]*'; sudo nsenter --net=$ns bridge fdb show dev vxlan0 | grep dst
/run/docker/netns/1-r6l8k21k0w
lo               UNKNOWN        00:00:00:00:00:00 <LOOPBACK,UP,LOWER_UP>
br0              UP             0e:ad:8c:86:4f:e4 <BROADCAST,MULTICAST,UP,LOWER_UP>
vxlan0@if348     UNKNOWN        82:3e:e5:fb:25:31 <BROADCAST,MULTICAST,UP,LOWER_UP>
veth0@if349      UP             de:e1:7a:6c:bd:61 <BROADCAST,MULTICAST,UP,LOWER_UP>
veth1@if354      UP             f2:de:41:bc:54:61 <BROADCAST,MULTICAST,UP,LOWER_UP>
veth2@if358      UP             0e:ad:8c:86:4f:e4 <BROADCAST,MULTICAST,UP,LOWER_UP>
vxlan id 4097 srcport 0 0 dstport 4789
02:42:0a:00:01:07 dst 172.19.0.4 link-netnsid 0 self permanent
02:42:0a:00:01:06 dst 172.19.0.5 link-netnsid 0 self permanent
02:42:0a:00:01:05 dst 172.19.0.5 link-netnsid 0 self permanent
02:42:0a:00:01:03 dst 172.19.0.4 link-netnsid 0 self permanent
02:42:0a:00:01:0b dst 172.19.0.4 link-netnsid 0 self permanent
02:42:0a:00:01:0a dst 172.19.0.5 link-netnsid 0 self permanent
```

- **`1-r6l8k21k0w`**: `1-` and the start of the network ID.
- **`br0`**: a bridge, with **`veth0`**, **`veth1`** and **`veth2`**: one pair per local endpoint, here the load balancer, the task `api.2` and `client`.
- **`vxlan0`**: **`vxlan id 4097`**, the network's VNI, **`dstport 4789`**.
- **`bridge fdb show dev vxlan0`**: the forwarding table. **`02:42:0a:00:01:03 dst 172.19.0.4`**: the endpoint with MAC `02:42:0a:00:01:03`, which is `10.0.1.3` in hex, lives on node2, `172.19.0.4`. The entries are **`permanent`**: Docker writes them from what the nodes tell each other over port 7946, instead of the bridge learning them from traffic.

A ping from `client` on node1 to the task on node2, caught on node1's own network:

```console runnable
$ ip=$(ssh -n node2 "docker inspect -f '{{.NetworkSettings.Networks.backend.IPAddress}}' \$(docker ps -q --filter label=com.docker.swarm.service.name=api)"); echo "api task on node2: $ip"; timeout 15 tcpdump -c 2 -nni eth0 udp port 4789 > /home/learner/lab/vx.txt 2>/dev/null & sleep 1; docker exec client ping -c 1 $ip | sed -n 2p; wait; cat /home/learner/lab/vx.txt
api task on node2: 10.0.1.3
64 bytes from 10.0.1.3: seq=0 ttl=64 time=0.291 ms
19:10:23.045991 IP 172.19.0.3.43197 > 172.19.0.4.4789: VXLAN, flags [I] (0x08), vni 4097
IP 10.0.1.9 > 10.0.1.3: ICMP echo request, id 43, seq 0, length 64
19:10:23.046130 IP 172.19.0.4.43197 > 172.19.0.3.4789: VXLAN, flags [I] (0x08), vni 4097
IP 10.0.1.3 > 10.0.1.9: ICMP echo reply, id 43, seq 0, length 64
```

- **`172.19.0.3.43197 > 172.19.0.4.4789: VXLAN, flags [I] (0x08), vni 4097`**: a UDP packet from node1 to node2, port 4789, carrying VNI 4097.
- **`IP 10.0.1.9 > 10.0.1.3: ICMP echo request`**: inside it, the container's own packet, unchanged.

This is why the nodes need UDP 4789 open between them, and why the overlay is not encrypted by default: anyone on the path sees the inner packets.

## Overlay networks on workers

```console runnable
$ docker network create -d overlay lonely; ssh -n node3 'docker network ls --filter name=lonely -q | wc -l'; docker service create -d --name solo --network lonely --constraint node.hostname==node3 busybox sleep 600; sleep 5; ssh -n node3 "docker network ls --filter name=lonely --format '{{.Name}} {{.ID}} {{.Scope}}'"
2r1pd4d7jfy8hoj3vm9rgbv0s
0
mlk6cd9905pq2t8qo1qzcp1sj
lonely 2r1pd4d7jfy8 swarm
```

- **`0`**: before any task uses it, node3 does not know `lonely`.
- After `solo` started there: **`lonely 2r1pd4d7jfy8 swarm`**, with the same ID as on the manager.

```console runnable
$ docker service rm solo; s=$(date +%s); for i in $(seq 120); do [ -z "$(ssh -n node3 docker network ls -q --filter name=lonely)" ] && break; sleep 1; done; echo "gone from node3 after $(( $(date +%s) - s )) s"; docker network ls --filter name=lonely --format '{{.Name}} {{.Scope}}'; docker network rm lonely
solo
gone from node3 after 14 s
lonely swarm
lonely
```

- **`gone from node3 after 14 s`**: when its last task is removed, the worker deletes its copy of the network (from the source, moby `daemon/cluster/executor/container/adapter.go`, called when a task's container is removed):

```go
func (c *containerAdapter) removeNetworks(ctx context.Context) error {
	var (
		activeEndpointsError *libnetwork.ActiveEndpointsError
		errNoSuchNetwork     libnetwork.ErrNoSuchNetwork
	)

	for name, nw := range c.container.networks {
		if err := c.backend.DeleteManagedNetwork(nw.ID); err != nil {
			switch {
			case errors.As(err, &activeEndpointsError):
				continue
			case errors.As(err, &errNoSuchNetwork):
				continue
			default:
				swarmlog.G(ctx).Errorf("network %s remove failed: %v", name, err)
				return err
			}
		}
	}
```

- **`lonely swarm`**: the managers still have it, until `docker network rm`.

The docs say "Overlay networks are automatically created on swarm worker nodes as needed, but aren't automatically removed"; in Docker 29.8.1, they are removed once unused. So `docker network ls` on a worker shows only the overlays its tasks use now.

```console runnable
$ docker network rm backend
Error response from daemon: rpc error: code = FailedPrecondition desc = network r6l8k21k0wv79dqwa8r7egj3j is in use by service ktt253dgoj2qqft8os8jjtrjr
exit status 1
```

- A network in use by a service cannot be removed: **`is in use by service ktt253dg…`**, the ID of `api`.

```quiz
id: attachable
question: "`docker run --network backend busybox` fails with *Could not attach to network backend*. `backend` is an overlay network. Why?"
options:
  - text: It was created without `--attachable`, so only services may use it
    correct: true
  - text: Overlay networks never accept containers
    why: "Attachable overlays do."
  - text: busybox cannot use overlays
    why: "Any image can."
  - text: The command must run on a worker
    why: "Managers run containers too."
explain: Recreate the network with `--attachable`, or run the job as a service on it.
```

## Encrypted overlays

The managers' traffic, on port 2377, is always encrypted. Application traffic over an overlay is not, unless the network asks for it:

```console runnable
$ docker network create -d overlay --opt encrypted --attachable secure; docker service create -d --name sapi --network secure --constraint node.hostname==node2 traefik/whoami:v1.11; docker run -d --name sclient --network secure busybox sleep 600; sleep 6; docker network inspect secure -f '{{json .Options}}'
d6n2bny4syh7zm1fl768k62g7
k19t4dp0gvnottyhcojvx302a
0c4f8b80ad522532b8ae3b072590eb9a7b233b5ff34e9c6940f319ccf9c34148
{"com.docker.network.driver.overlay.vxlanid_list":"4100","encrypted":""}
```

- **`"encrypted": ""`** among the options, and **`vxlanid_list: 4100`**.

```console runnable
$ ip=$(ssh -n node2 "docker inspect -f '{{.NetworkSettings.Networks.secure.IPAddress}}' \$(docker ps -q --filter label=com.docker.swarm.service.name=sapi)"); timeout 15 tcpdump -c 2 -nni eth0 'esp or udp port 4789' > /home/learner/lab/esp.txt 2>/dev/null & sleep 1; docker exec sclient ping -c 1 $ip | sed -n 2p; wait; cat /home/learner/lab/esp.txt
64 bytes from 10.0.2.3: seq=0 ttl=64 time=0.443 ms
19:10:52.152375 IP 172.19.0.3 > 172.19.0.4: ESP(spi=0xcb9c2232,seq=0x1), length 140
19:10:52.152555 IP 172.19.0.4 > 172.19.0.3: ESP(spi=0x552cbfaa,seq=0x1), length 140
```

- **`ESP(spi=0xcb9c2232,seq=0x1)`**: the same ping, now IPsec ESP between node1 and node2. No VXLAN header, no inner addresses are visible.

```console runnable
$ sudo ip xfrm state | grep -E '^src|proto esp'; sudo ip xfrm policy | sed -n 1,5p; sudo iptables-save | grep 'dport 4789'
src 172.19.0.4 dst 172.19.0.3
	proto esp spi 0xfd1e270f reqid 13681891 mode transport
src 172.19.0.4 dst 172.19.0.3
	proto esp spi 0x80f4ed25 reqid 13681891 mode transport
src 172.19.0.3 dst 172.19.0.4
	proto esp spi 0xcb9c2232 reqid 13681891 mode transport
src 172.19.0.4 dst 172.19.0.3
	proto esp spi 0x552cbfaa reqid 13681891 mode transport
src 172.19.0.3/32 dst 172.19.0.4/32 proto udp dport 4789
	dir out priority 0 ptype main
	mark 0xd0c4e3/0xffffffff
	tmpl src 172.19.0.3 dst 172.19.0.4
		proto esp spi 0xcb9c2232 reqid 13681891 mode transport
-A OUTPUT -p udp -m udp --dport 4789 -m bpf --bytecode "7,32 0 0 4294963252,7 0 0 0,64 0 0 4,116 0 0 8,21 1 0 4100,6 0 0 0,6 0 0 4294967295" -j MARK --set-xmark 0xd0c4e3/0xffffffff
-A INPUT -p udp -m policy --dir in --pol none -m udp --dport 4789 -m bpf --bytecode "7,32 0 0 4294963252,7 0 0 0,64 0 0 4,116 0 0 8,21 1 0 4100,6 0 0 0,6 0 0 4294967295" -j DROP
```

- **`ip xfrm state`**: IPsec security associations with node2, **`mode transport`**, with Docker's **`reqid 13681891`**, which is `0xD0C4E3`. Three are for receiving, **`src 172.19.0.4 dst 172.19.0.3`**, one per key the swarm keeps, and one for sending, with the current key only. Packets encrypted with an older or a newer key still decrypt while the keys rotate.
- **`ip xfrm policy`**: UDP to port 4789 for node2 that carries the mark **`0xd0c4e3`** must be encrypted with that association.
- **`OUTPUT … -m bpf --bytecode "… 21 1 0 4100 …" -j MARK --set-xmark 0xd0c4e3`**: outgoing VXLAN packets whose VNI is **`4100`**, this network, get the mark.
- **`INPUT -m policy --dir in --pol none … -j DROP`**: incoming VXLAN for VNI 4100 that was **not** decrypted is dropped.

The mark, and the small BPF program that reads the VNI out of the VXLAN header (from the source, moby `daemon/libnetwork/drivers/overlay/encryption.go` and `bpf.go`):

```go
const (
	// Value used to mark outgoing packets which should have our IPsec
	// processing applied. It is also used as a label to identify XFRM
	// states (Security Associations) and policies (Security Policies)
	// programmed by us so we know which ones we can clean up without
	// disrupting other VPN connections on the system.
	mark = 0xD0C4E3
```

```go
func vniMatchBPF(vni uint32) []bpf.RawInstruction {
	asm, err := bpf.Assemble([]bpf.Instruction{
		// Load offset of UDP payload into X.
		bpf.LoadExtension{Num: bpf.ExtPayloadOffset}, // ld poff
		bpf.TAX{}, // tax

		bpf.LoadIndirect{Off: 4, Size: 4},                      // ld [x + 4] ; Load VXLAN ID into top 24 bits of A
		bpf.ALUOpConstant{Op: bpf.ALUOpShiftRight, Val: 8},     // rsh #8     ; A >>= 8
		bpf.JumpIf{Cond: bpf.JumpEqual, Val: vni, SkipTrue: 1}, // jeq $vni, match
		bpf.RetConstant{Val: 0},                                // ret #0
		bpf.RetConstant{Val: ^uint32(0)},                       // match: ret #-1
	})
```

The managers generate the keys, keep three, and rotate them every 12 hours (from the source, swarmkit `manager/keymanager/keymanager.go`):

```go
	// DefaultKeyRotationInterval used by key manager
	DefaultKeyRotationInterval = 12 * time.Hour
```

```go
	// number of keys to mainrain in the key ring.
	keyringSize = 3
```

Encryption costs CPU; the docs: "This encryption imposes a non-negligible performance penalty, so you should test this option before using it in production." Windows nodes do not support it.

## Address pools and a custom ingress

The subnets come from the swarm's **default address pool**, `10.0.0.0/8` in `/24` blocks. Both are chosen at `docker swarm init`, with the VXLAN port:

```console runnable
$ docker swarm init --default-addr-pool 10.20.0.0/16 --default-addr-pool-mask-length 26 --data-path-port 4790 >/dev/null; docker info 2>/dev/null | grep -A2 'Default Address Pool'; docker network inspect ingress -f '{{json .IPAM.Config}}'
  Default Address Pool: 10.20.0.0/16
  SubnetSize: 26
  Data Path Port: 4790
[{"Subnet":"10.20.0.0/26","Gateway":"10.20.0.1"}]
```

- **`--default-addr-pool 10.20.0.0/16 --default-addr-pool-mask-length 26`**: subnets of 64 addresses from `10.20.0.0/16`.
- **`--data-path-port 4790`**: VXLAN on UDP 4790 instead of 4789. **`Data Path Port: 4790`**.
- **`ingress`** took the first block, **`10.20.0.0/26`**.

```console runnable
$ docker network create -d overlay one >/dev/null; docker network create -d overlay two >/dev/null; docker network create -d overlay --subnet 10.30.0.0/24 three >/dev/null; docker network inspect one two three -f '{{.Name}} {{json .IPAM.Config}}'; docker swarm update --default-addr-pool 10.40.0.0/16
one [{"Subnet":"10.20.0.64/26","Gateway":"10.20.0.65"}]
two [{"Subnet":"10.20.0.128/26","Gateway":"10.20.0.129"}]
three [{"Subnet":"10.30.0.0/24","Gateway":"10.30.0.1"}]
unknown flag: --default-addr-pool

Usage:  docker swarm update [OPTIONS]

Run 'docker swarm update --help' for more information
```

- **`one`** and **`two`**: the next blocks, **`10.20.0.64/26`** and **`10.20.0.128/26`**.
- **`three`**: **`--subnet`** chooses its own, outside the pool.
- **`unknown flag: --default-addr-pool`**: the pool cannot be changed later. The docs: "Default address pools can only be configured on `swarm init` and cannot be altered after cluster creation."

The docs recommend `/24` for overlays, about 256 addresses: for more tasks, use several networks or `dnsrr` behind your own load balancer, rather than a larger subnet.

### Replacing ingress

When `10.0.0.0/24` clashes with a network you already use, or to change the MTU, or to encrypt the mesh, recreate `ingress`. It cannot go while a service publishes through it:

```console runnable
$ docker service create -d --name pub -p 8081:80 traefik/whoami:v1.11; sleep 4; echo y | docker network rm ingress; echo
llmr207wkyyqxtznv3d5xe3wi
WARNING! Before removing the routing-mesh network, make sure all the nodes in your swarm run the same docker engine version. Otherwise, removal may not be effective and functionality of newly create ingress networks will be impaired.
Are you sure you want to continue? [y/N] Error response from daemon: rpc error: code = FailedPrecondition desc = ingress network cannot be removed because service llmr207wkyyqxtznv3d5xe3wi depends on it
exit status 1
```

- **`echo y |`** answers the prompt. **`-f`** on `docker network rm` does not skip it: `-f` only ignores missing networks.
- **`ingress network cannot be removed because service llmr207w… depends on it`** (from the source, swarmkit `manager/controlapi/network.go`):

```go
func (s *Server) removeIngressNetwork(id string) error {
	return s.store.Update(func(tx store.Tx) error {
		services, err := store.FindServices(tx, store.All)
		if err != nil {
			return status.Errorf(codes.Internal, "could not find services using network %s: %v", id, err)
		}
		for _, srv := range services {
			if allocator.IsIngressNetworkNeeded(srv) {
				return status.Errorf(codes.FailedPrecondition, "ingress network cannot be removed because service %s depends on it", srv.ID)
			}
		}
		return store.DeleteNetwork(tx, id)
	})
```

```console runnable
$ docker service rm pub; s=$(date +%s); until [ -z "$(docker ps -aq)" ]; do sleep 1; done; echo "containers gone after $(( $(date +%s) - s )) s"; echo y | docker network rm ingress; echo; docker network create --driver overlay --ingress --subnet 10.11.0.0/16 --gateway 10.11.0.2 --opt com.docker.network.driver.mtu=1200 my-ingress; docker network create --driver overlay --ingress second
pub
containers gone after 6 s
WARNING! Before removing the routing-mesh network, make sure all the nodes in your swarm run the same docker engine version. Otherwise, removal may not be effective and functionality of newly create ingress networks will be impaired.
Are you sure you want to continue? [y/N] ingress

h8a1nur6nnpcqprb0dkfsg3w0
Error response from daemon: rpc error: code = AlreadyExists desc = ingress network (h8a1nur6nnpcqprb0dkfsg3w0) is already present
```

- **`containers gone after 6 s`**: wait until the publishing services' containers are gone from every node before removing `ingress`.
- **`--ingress`** makes the new network the swarm's routing mesh, with its own subnet, gateway and MTU.
- **`ingress network (h8a1nur6…) is already present`**: there can be one at a time, whatever its name.

```console runnable
$ docker network inspect my-ingress -f '{{.Ingress}} {{json .IPAM.Config}} {{json .Options}}'; docker service create -d --name pub -p 8081:80 traefik/whoami:v1.11; sleep 6; wget -qO- http://node1:8081 | grep -E '^(IP|RemoteAddr)'; docker service create --name nopub --network my-ingress traefik/whoami:v1.11
true [{"Subnet":"10.11.0.0/16","Gateway":"10.11.0.2"}] {"com.docker.network.driver.mtu":"1200","com.docker.network.driver.overlay.vxlanid_list":"4100"}
rys3qefxfzjpb9a2iixlx3obt
IP: 127.0.0.1
IP: ::1
IP: 10.11.0.3
IP: 172.18.0.3
RemoteAddr: 10.11.0.4:60256
Error response from daemon: rpc error: code = InvalidArgument desc = Service cannot be explicitly attached to the ingress network "my-ingress"
```

- **`true`**, the new subnet, and **`mtu: 1200`**.
- The mesh works again: the task's ingress address is **`10.11.0.3`**.
- **`Service cannot be explicitly attached to the ingress network "my-ingress"`**: services join ingress only by publishing ports.

`docker_gwbridge` can be replaced too, but only on a node outside any swarm: stop Docker, delete the bridge, start Docker, `docker network create` a bridge named `docker_gwbridge` with your subnet, then join (from the docs).

### Separate interfaces

`--data-path-addr`, on `init` and `join`, sends overlay traffic over another interface than `--advertise-addr` (from the docs): "Traffic about joining, leaving, and managing the swarm is sent over the `--advertise-addr` interface, and traffic among a service's containers is sent over the `--data-path-addr` interface."

```mistakes
- **Expecting real client addresses through the mesh.** The task sees the ingress address of the node that took the connection. Use host mode, or a proxy that adds `X-Forwarded-For`.
- **Two services publishing the same port.** The mesh holds each published port on every node, so the second service is refused before it is created.
- **Blocked ports between nodes.** Without 7946 TCP and UDP and 4789 UDP (or your `--data-path-port`) open between the nodes, overlays fail between nodes while everything on one node looks fine.
- **Publishing ports that only other services use.** A database needs an overlay network and its service name, not a published port on every node.
- **More host-mode replicas than nodes** with a fixed published port. The extra tasks stay `Pending` with "host-mode port already in use".
- **Removing `ingress` right after removing the services.** If a node still has a task's endpoint on it, that node keeps the old ingress, and new tasks there are rejected with `ingress sandbox already present` until its Engine restarts. Wait until the containers are gone.
- **An overlay pool that overlaps your own networks.** `10.0.0.0/8` is the default; choose another with `--default-addr-pool` at `docker swarm init`, as it cannot change later.
- **`dnsrr` with clients that cache DNS.** They keep using one task. Balance in the client, or keep the virtual IP.
```

## Practice

```task
id: mesh
title: Balanced on every node
goal: |
  Create a service **hello** with **2 replicas** that serves its hostname, publishing port **8081** to the container's port 8000:

  `busybox sh -c 'hostname > /index.html; httpd -f -p 8000 -h /'`
hints: ["Copy the command from the top of the lesson, or run it with its Run button."]
setup: |
  @include shared/cluster.sh
checks:
  - name: hello wants 2 replicas
    run: docker service inspect -f '{{.Spec.Mode.Replicated.Replicas}}' hello
    expect: "2"
  - name: Port 8081 is published through the mesh to 8000
    run: docker service inspect -f '{{range .Endpoint.Ports}}{{.PublishMode}} {{.PublishedPort}}:{{.TargetPort}}{{end}}' hello
    expect: ingress 8081:8000
  - name: node3 answers from both tasks in turn
    run: for i in 1 2 3 4; do wget -qO- -T 3 http://node3:8081; done | sort -u | wc -l
    expect: "2"
    within: 30
solution: docker service create --name hello --replicas 2 --publish 8081:8000 busybox sh -c 'hostname > /index.html; httpd -f -p 8000 -h /'
```

```task
id: overlay
title: Services that find each other
goal: |
  Create an **attachable overlay** network **backend**, and a service **api** with **2 replicas** of `nginx:alpine` on it, publishing **no** ports. Then fetch `http://api` from a plain container on `backend` to see it answer.
hints:
  - "`--driver overlay` and `--attachable` go on `docker network create`."
  - "`docker run --rm --network backend busybox wget -qO- http://api` tests it."
setup: |
  @include shared/cluster.sh
checks:
  - name: backend is an attachable overlay network
    run: docker network inspect -f '{{.Driver}} {{.Attachable}} {{.Scope}}' backend
    expect: overlay true swarm
  - name: api runs 2 replicas on backend
    run: echo "$(docker service inspect -f '{{.Spec.Mode.Replicated.Replicas}} {{range .Spec.TaskTemplate.Networks}}{{.Target}}{{end}}' api)" | sed "s/$(docker network inspect -f '{{.ID}}' backend)/backend/"
    expect: 2 backend
  - name: api publishes no ports
    run: docker service inspect -f '{{len .Spec.EndpointSpec.Ports}}' api 2>/dev/null || echo 0
    expect: "0"
  - name: A container on backend reaches api by name
    # Run 5 failed here while the three checks above PASSED, so the network was an attachable
    # overlay and api had its 2 replicas - only joining an ad-hoc container to it failed:
    #   failed to set up container networking: attaching to network failed, make sure your
    #   network options are correct and check manager logs: context deadline exceeded
    # An attach to an overlay is allocated by the MANAGER, so this says the manager did not
    # answer in time rather than anything about the network's options. What would settle it is
    # the manager's state and how much it is holding - a `status` stack left by an earlier run
    # was deliberately not removed before this run, and it would show up here. No second attempt
    # is made: the failing attach already burns much of the 30s exec budget.
    run: |
      out=$(docker run --rm --network backend busybox wget -qO- -T 5 http://api 2>&1)
      case "$out" in
        *"Welcome to nginx"*) echo reachable ;;
        *)
          printf '%s\n' "$out" | head -3
          echo "--- the network, which the checks above already found correct:"
          docker network inspect backend -f 'driver={{.Driver}} attachable={{.Attachable}} containers={{len .Containers}} subnet={{range .IPAM.Config}}{{.Subnet}}{{end}}' 2>&1
          echo "--- the swarm, because the manager allocates the attach:"
          docker node ls --format '{{.Hostname}} {{.Status}} {{.Availability}} {{.ManagerStatus}}' 2>&1
          echo "--- what else the manager is holding:"
          docker service ls --format '{{.Name}} {{.Mode}} {{.Replicas}}' 2>&1
          docker network ls --filter driver=overlay --format '{{.Name}} {{.Scope}}' 2>&1
          echo "--- api's own tasks:"
          docker service ps api --no-trunc --format '{{.Node}} {{.CurrentState}} {{.Error}}' 2>&1 | head -3
          ;;
      esac
    expect: reachable
    within: 30
solution: |
  docker network create --driver overlay --attachable backend
  docker service create --name api --replicas 2 --network backend nginx:alpine
  docker run --rm --network backend busybox wget -qO- http://api
```

```task
id: host-mode
title: Host mode on every node
optional: true
goal: Create a **global** service **edge** from `nginx:alpine` that publishes port **8085** in **host** mode to port 80.
hints: ["`--publish mode=host,published=8085,target=80`"]
setup: |
  @include shared/cluster.sh
checks:
  - name: edge is global
    run: docker service inspect -f '{{if .Spec.Mode.Global}}global{{end}}' edge
    expect: global
  - name: Port 8085 is published in host mode
    run: docker service inspect -f '{{range .Spec.EndpointSpec.Ports}}{{.PublishMode}} {{.PublishedPort}}:{{.TargetPort}}{{end}}' edge
    expect: host 8085:80
  - name: Every node answers on 8085
    run: for n in node1 node2 node3; do wget -qO- -T 3 http://$n:8085 | grep -q 'Welcome to nginx' && echo $n; done | tr '\n' ' '
    expect: node1 node2 node3
    within: 30
solution: docker service create --name edge --mode global --publish mode=host,published=8085,target=80 nginx:alpine
```

```task
id: dnsrr-db
title: A service without a virtual IP
goal: |
  Create an **attachable overlay** network **data**, and a service **db** on it with **2 replicas** of `traefik/whoami:v1.11` in **DNS round-robin** endpoint mode. The name `db` must return both tasks' addresses.
hints:
  - "`--endpoint-mode dnsrr` on `docker service create`."
  - "`docker run --rm --network data busybox nslookup db` shows what the name returns."
setup: |
  @include shared/cluster.sh
  docker service rm db >/dev/null 2>&1 || true
checks:
  - name: data is an attachable overlay network
    run: docker network inspect -f '{{.Driver}} {{.Attachable}}' data
    expect: overlay true
  - name: db uses dnsrr and has no virtual IP
    run: docker service inspect -f '{{.Spec.EndpointSpec.Mode}} {{len .Endpoint.VirtualIPs}}' db
    expect: dnsrr 0
  - name: The name db returns two task addresses
    run: 'docker run --rm --network data busybox nslookup db | grep -c ''^Address: 10\.'''
    expect: "2"
    within: 30
solution: |
  docker network create -d overlay --attachable data
  docker service create --name db --endpoint-mode dnsrr --replicas 2 --network data traefik/whoami:v1.11
  docker run --rm --network data busybox nslookup db
```

```task
id: random-port
title: Find the port the swarm picked
goal: |
  Create a service **peek** from `traefik/whoami:v1.11` that publishes its port **80** through the mesh **without choosing** the published port. Find the port the swarm picked, write it to `~/lab/port.txt`, and fetch the page from **node2** on that port.
hints:
  - "`-p 80` publishes target 80 on a port the swarm chooses."
  - "`docker service inspect -f '{{range .Endpoint.Ports}}{{.PublishedPort}}{{end}}' peek` prints it."
setup: |
  @include shared/cluster.sh
  docker service rm peek >/dev/null 2>&1 || true
  mkdir -p /home/learner/lab && rm -f /home/learner/lab/port.txt
checks:
  - name: peek publishes 80 on a port from 30000 to 32767
    run: docker service inspect -f '{{range .Endpoint.Ports}}{{.PublishMode}} {{.TargetPort}} {{.PublishedPort}}{{end}}' peek
    match: 'ingress 80 3[0-2][0-9]{3}'
  - name: ~/lab/port.txt holds that port
    run: '[ "$(cat /home/learner/lab/port.txt)" = "$(docker service inspect -f ''{{range .Endpoint.Ports}}{{.PublishedPort}}{{end}}'' peek)" ] && echo same'
    expect: same
  - name: node2 answers on it
    run: wget -qO- -T 5 http://node2:$(cat /home/learner/lab/port.txt) | grep -c '^Hostname'
    expect: "1"
    within: 30
solution: |
  docker service create --name peek -p 80 traefik/whoami:v1.11
  docker service inspect -f '{{range .Endpoint.Ports}}{{.PublishedPort}}{{end}}' peek > /home/learner/lab/port.txt
  wget -qO- http://node2:$(cat /home/learner/lab/port.txt)
```
