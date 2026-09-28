---
id: routing-mesh-and-overlays
title: The routing mesh and overlay networks
summary: Tasks land on whichever nodes the scheduler picks, so neither users nor other services can depend on where they run. The routing mesh makes a published port answer on every node, and overlay networks let services on different nodes reach each other by name. Learn both, and when to step around the mesh.
minutes: 15
objectives:
  - Explain how the routing mesh answers on every node and balances across tasks
  - Publish in host mode, and know when it beats the mesh
  - Connect services on different nodes through an overlay network by name
  - Tell a service's virtual IP from `tasks.<name>`, and make an overlay attachable
sources:
  - title: "Use Swarm mode routing mesh"
    url: https://docs.docker.com/engine/swarm/ingress/
  - title: "Manage swarm service networks"
    url: https://docs.docker.com/engine/swarm/networking/
  - title: "Overlay network driver"
    url: https://docs.docker.com/engine/network/drivers/overlay/
resources:
  - title: "Networking with overlay networks"
    url: https://docs.docker.com/engine/network/tutorials/overlay/
    kind: guide
    note: "The official tutorial: default, user-defined and attachable overlays, step by step."
  - title: "IPVS"
    url: https://en.wikipedia.org/wiki/IP_Virtual_Server
    kind: article
    note: "The Linux kernel load balancer that spreads routing mesh and virtual IP traffic."
  - title: "RFC 7348: VXLAN"
    url: https://www.rfc-editor.org/rfc/rfc7348
    kind: spec
    note: "The encapsulation overlay networks use to carry container traffic between nodes."
---

## A published port answers on every node

In [[containers-from-zero]], `-p 8080:80` opened a port on one host. A service's published port opens on **every node in the swarm**, whether or not that node runs a task of it:

```sh
docker service create --name hello --replicas 2 --publish 8081:8000 busybox sh -c 'hostname > /index.html; httpd -f -p 8000 -h /'
```

Each task serves its own hostname, the container ID, so you can see which one answers. Ask one node a few times:

```console
$ for i in 1 2 3 4; do wget -qO- http://node3:8081; done
0139ebf80284
dc07498e848b
0139ebf80284
dc07498e848b
```

Two tasks take turns, wherever they run. This is the **routing mesh**: every node listens on the published port and forwards the connection over the `ingress` network to one of the service's tasks, balanced by the kernel's IPVS load balancer.

```diagram routing-mesh
```

So you can point users, DNS or an external load balancer at any node, or all of them, and moving tasks around never breaks the address. `--publish 8081:8000` is short for `--publish published=8081,target=8000`, and the long form takes more options.

```quiz
id: mesh-no-task
question: node2 runs no task of `hello`. What happens when you open `http://node2:8081`?
options:
  - text: node2 forwards the connection to a task on another node, and it answers
    correct: true
  - The connection is refused
  - The swarm starts a task on node2 first
  - It answers only if node2 is a manager
explain: Every node listens on a mesh-published port and forwards to a task that can serve it.
```

## Stepping around the mesh: host mode

```sh
docker service create --name edge --mode global --publish mode=host,published=8085,target=80 nginx:alpine
```

`mode=host` opens the port only on the nodes that run a task, straight to that task, like `docker run -p`. Two reasons to use it:

- **Client addresses.** The mesh forwards connections, so the app sees an internal address instead of the user's. Host mode keeps the real one.
- **Your own load balancer** already sends traffic to specific nodes.

Only one task per node can hold a host-mode port, so it pairs with global services, or with `--replicas-max-per-node 1` ([[swarm-operations]]).

## Overlay networks

Published ports are for traffic from outside. Services talk to each other over an **overlay network**, one network spanning every node, with traffic between nodes wrapped in VXLAN on port 4789/udp. Create it on a manager:

```sh
docker network create --driver overlay --attachable backend
docker service create --name api --replicas 2 --network backend nginx:alpine
```

Services on the same overlay reach each other by service name, through Docker's embedded DNS, just as containers on a user-defined bridge did in [[networking]]. The name resolves to one **virtual IP** (VIP) for the service, and connections to it are balanced across the tasks:

```console
$ docker run --rm --network backend busybox nslookup api
Name:	api
Address: 10.0.1.2
$ docker run --rm --network backend busybox nslookup tasks.api
Name:	tasks.api
Address: 10.0.1.4
Name:	tasks.api
Address: 10.0.1.3
```

- `api` gives the VIP, which stays the same while tasks come and go.
- `tasks.api` gives every task's own address, for clients that must reach each replica, such as database clusters finding their peers.
- `--endpoint-mode dnsrr` drops the VIP, so the service name itself returns the task addresses. Such a service can publish ports in host mode only.

Useful options:

- `--attachable` lets plain containers join with `docker run --network backend`, handy for debugging and one-off jobs. Without it, only services can use the network.
- `--opt encrypted` encrypts traffic between nodes with IPsec, at some cost in speed. Traffic between nodes is otherwise not encrypted.
- A worker only sees an overlay network once it runs a task attached to it, so `docker network ls` on a worker can look incomplete.

```command
id: tasks-dns
question: From a container on the `backend` network, look up the address of every task of the service `api` with `nslookup`.
accept: [nslookup tasks.api]
pattern: '^nslookup tasks\.api$'
placeholder: nslookup …
```

```quiz
id: attachable
question: "`docker run --network backend busybox` fails with *Could not attach to network backend*. `backend` is an overlay network. Why?"
options:
  - text: It was created without `--attachable`, so only services may use it
    correct: true
  - Overlay networks never accept containers
  - busybox cannot use overlays
  - The command must run on a worker
explain: Recreate the network with `--attachable`, or run the job as a service on it.
```

```mistakes
- **Expecting real client addresses through the mesh.** The app sees forwarded connections. Use host mode, or a proxy that adds `X-Forwarded-For`.
- **Two services publishing the same port.** The mesh holds each published port on every node, so the second service is refused.
- **Blocked ports between nodes.** Without 7946 and 4789/udp open, overlay networks fail between nodes while everything on one node looks fine.
- **Publishing ports that only other services use.** A database needs an overlay network, not a published port on every node.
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
    run: docker run --rm --network backend busybox wget -qO- -T 5 http://api | grep -q 'Welcome to nginx' && echo reachable
    expect: reachable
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
