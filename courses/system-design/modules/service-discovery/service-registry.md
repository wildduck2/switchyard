---
id: service-registry
title: "The service registry"
summary: "On one host you call a dependency at a fixed address you wrote down once. In a cluster the address is a moving target: instances are created, rescheduled, autoscaled and replaced, and each new one comes up at a network address nobody chose in advance. A service registry is the database that tracks which instances of a service are live right now and where they are, so a caller asks the registry for a current address instead of hardcoding a stale one. This lesson builds a registry from redis, registers a service, looks it up, and then destroys and recreates the instance at a new address to show the registry absorb the move while the caller's code never changes."
minutes: 30
objectives:
  - "Explain why a fixed host and port breaks in a dynamic cluster, and what a moving target is"
  - "Describe a service registry as the authoritative, current list of a service's live instances and their addresses"
  - "Register an instance, look it up, and connect to the address the registry returns"
  - "Show the registry absorbing an instance's address change so the caller finds it without any code change"
  - "Contrast self-registration with third-party registration, and say why the registry must itself be highly available"
sources:
  - title: "Building Microservices, 2nd ed (Sam Newman) -- Service Discovery"
    url: https://www.oreilly.com/library/view/building-microservices-2nd/9781492034018/
  - title: "Microservices Patterns -- Service registry"
    url: https://microservices.io/patterns/service-registry.html
  - title: "Microservices Patterns -- Self registration"
    url: https://microservices.io/patterns/self-registration.html
resources:
  - title: "Microservices Patterns -- 3rd party registration"
    url: https://microservices.io/patterns/3rd-party-registration.html
    kind: reference
    note: "The sidecar or platform registers the instance on its behalf, so the service code carries no registry logic."
  - title: "Consul -- Service discovery and registration"
    url: https://developer.hashicorp.com/consul/docs/concepts/service-discovery
    kind: docs
---

On a single host, the address of a dependency is a constant you write down once. The database lives at
`localhost:5432`, the cache at `127.0.0.1:6379`, and those strings sit in a config file for the life of
the deployment. You never think about discovery because there is nothing to discover: the thing is where
you put it, and it stays there.

A cluster takes that constant away. Instances of a service are created and destroyed constantly --
a deploy rolls new ones in and old ones out, an autoscaler adds three at the morning peak and reaps them
at noon, a node fails and the scheduler reschedules its workloads somewhere else. Every one of those new
instances comes up at a network address that nobody chose in advance and that will not survive the
instance. The address is a **moving target**. Hardcode it and your caller is pointing at a box that was
recycled an hour ago.

So you need a level of indirection: a stable *name* for the service (`orders`) that maps to whatever
*addresses* its instances happen to have right now. That mapping is a live, changing thing, and the
component that holds it is a **service registry** -- a database whose rows are "this instance of this
service is alive at this address," written when an instance comes up and deleted when it goes away. A
caller that wants `orders` asks the registry for a current address rather than trusting one it cached
last week.

```mermaid
flowchart LR
  I["orders instance<br/>starts up"] -->|"register: orders -> 10.0.0.7"| R[(Service registry)]
  C["caller needs orders"] -->|"look up: where is orders?"| R
  R -->|"10.0.0.7 (current)"| C
  C -->|"connect"| I
```

The registry is the authoritative answer to one question, asked constantly: *where is a live instance of
this service, right now?* Everything else in this module -- who asks it, how a dead instance gets removed
from it -- hangs off that one job.

## The three operations

A registry has a tiny interface, and you already know its shape because it is a key-value store keyed by
service name:

- **register** -- an instance announces "I am an instance of `orders` and I am at this address." This
  happens on startup, once the instance is ready to serve.
- **look up** -- a caller asks "what are the current addresses for `orders`?" and gets back the live set,
  usually more than one because a service runs several instances.
- **deregister** -- an instance (or something watching it) removes its entry when it shuts down or dies,
  so callers stop being handed a dead address. This is the subject of the third lesson, and it is where
  most of the difficulty lives.

Any store that can hold a key, return it, and expire it can be a registry. Real systems use purpose-built
ones -- Consul, etcd, ZooKeeper, Eureka, or the DNS and control plane inside Kubernetes -- because the
registry has to be consistent, highly available and fast, which is a hard combination. But the operations
are the three above, and to see them plainly we will build the registry from redis, where `SET` is
register, `GET` is look up, and `DEL` is deregister.

## Stand up a registry and a service

Create a network, a redis instance to be the registry, and one instance of an `orders` service that
serves its own name so you can tell which box answered.

```console runnable
$ docker network create sd
9e4a2b299c948afe04e923f58fb2cba777b9d1d25d780cb09091fb018eff7539
$ docker run -d --name registry --network sd redis:7-alpine
0c324c617bfd4fcfe52c30186161b9b9fca0332e3e86ed5d5adc1f6811b3751a
$ docker run -d --name orders1 --network sd -w /www alpine:3.21 \
    sh -c 'echo orders1 > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
9ea44210fc5609b1b3c665ecb40997f5a642d61b698e558c9f80369cbbf94d37
$ docker run -d --name client --network sd redis:7-alpine tail -f /dev/null
aed828b92b0ee29a459a355fc5efab9b338cf88bcacd1e6c6c37e6bbc810d5a0
```

Do not sleep and hope they are up. **Wait for readiness** with a bounded poll that gives up loudly rather
than hanging: first the registry answers `PING`, then the service answers an HTTP request.

```console runnable
$ wait-for --timeout 30 -- docker exec registry redis-cli ping
$ wait-for --timeout 30 -- docker exec client wget -q -T 2 -O- http://orders1/
```

## Register, then look up

Registration is the instance telling the registry its address. In a container the address that matters is
the instance's IP on the network, so read it and store it under the service's name. This is the instance
announcing itself:

```console runnable
$ IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' orders1)
$ docker exec registry redis-cli SET inst:orders:1 "$IP"
OK
```

A caller that needs `orders` now asks the registry rather than guessing. Look up the address and connect
to whatever comes back -- the caller holds no address of its own:

```console runnable
$ docker exec client sh -c 'addr=$(redis-cli -h registry GET inst:orders:1); echo "registry says: $addr"; wget -qO- "http://$addr/"'
registry says: 172.18.0.3
orders1
```

The caller never knew where `orders1` was. It knew the *name* `orders`, asked the registry, and was handed
a live address to connect to. That indirection is the whole point, and it is what the next few paragraphs
put under pressure.

## The moving target

Here is the failure the registry exists to absorb. The instance goes away and a replacement comes up --
a redeploy, a reschedule, a crash and restart -- and the replacement has a **different address**. A caller
that cached the old one is now talking to nothing. A caller that asks the registry finds the new one.

Record where `orders` is now, then destroy the instance and bring up a fresh one. Docker will almost
certainly give the replacement a different IP:

```console runnable
$ docker exec registry redis-cli GET inst:orders:1
172.18.0.3
$ docker rm -f orders1
orders1
$ docker run -d --name orders1 --network sd -w /www alpine:3.21 \
    sh -c 'echo orders1 > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
43932a9342ec9385b07dc77eb7ba27c0e9d55b9d34a58aa17e56984a7a4ca1de
$ wait-for --timeout 30 -- docker exec client wget -q -T 2 -O- http://orders1/
```

The old address in the registry is now a lie -- it points at a container that no longer exists. A caller
using the cached value gets nothing. Re-register the new instance (in a real system the instance does this
itself on startup), and the registry is telling the truth again:

```console runnable
$ IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' orders1)
$ docker exec registry redis-cli SET inst:orders:1 "$IP"
OK
$ docker exec client sh -c 'addr=$(redis-cli -h registry GET inst:orders:1); echo "registry says: $addr"; wget -qO- "http://$addr/"'
registry says: 172.18.0.3
orders1
```

The caller's code did not change by a single character. It asked the registry, got the *new* address, and
connected. The instance moved; the name did not; the registry carried the difference. That is what buys you
the freedom to redeploy, reschedule and autoscale without every caller being reconfigured -- and it is why
a hardcoded host and port is a bug waiting for the first time an instance moves.

## Who does the registering

Someone has to write the entry, and there are two schools.

**Self-registration**: the service registers itself. On startup it calls the registry's API to announce its
address, and on a clean shutdown it deregisters. Simple, and the instance knows its own readiness better
than anyone. The cost is that every service, in every language, now carries registry client code and the
knowledge of the registry's address -- discovery logic smeared across your whole codebase.

**Third-party registration**: something else registers the instance on its behalf -- a sidecar process
next to it, or the platform that scheduled it. Kubernetes does this: you never write registration code,
because the control plane knows it started your pod and registers it for you, and knows when it dies and
removes it. The service code stays ignorant of discovery entirely. The cost is another moving part -- the
registrar -- that has to be correct and running.

```mermaid
flowchart TB
  subgraph self["Self-registration"]
    S1["service instance"] -->|"registers itself"| R1[(registry)]
  end
  subgraph third["Third-party registration"]
    S2["service instance"]
    A["registrar / platform"] -->|"watches S2, registers it"| R2[(registry)]
    S2 -.->|"started by"| A
  end
```

## The registry is itself a distributed system

One uncomfortable truth to carry out of this lesson: the registry is a single source of truth that
everything depends on, which makes it the most important thing to keep alive. If the registry is down, no
caller can find any service, and you have converted a cluster into a pile of unreachable boxes. So the
registry cannot be one instance of redis on one host, the way we just built it -- it must be replicated
and highly available, which means it runs straight into the consistency-versus-availability trade-off from
the CAP part. A registry that favours consistency (etcd, ZooKeeper, which use a consensus protocol) may
refuse to answer during a partition rather than hand out a stale address; one that favours availability
(Eureka) will keep answering with possibly-stale data rather than go dark. Neither is wrong; they are
different choices about what a registry should do when it cannot be both correct and up. The lab registry
here is a teaching toy precisely because it is a single point of failure, which a real one must never be.

Put the lab away:

```console runnable
$ docker rm -f registry orders1 client
registry
orders1
client
$ docker network rm sd
sd
```

A service registry trades a fixed address you cannot keep for a stable name you can, by holding the live,
changing mapping between them. Register on startup, look up on demand, deregister on death. The next lesson
asks who does the looking up -- the caller itself, or a load balancer standing in front of it -- because
that single choice shapes the whole shape of the system.

```task
id: sr-survive-a-move
title: "Register a service, then survive its move"
goal: |
  The setup has built a docker network `sd`, a redis registry `registry`, one `orders` instance `orders1`
  serving its own name on port 80, and a `client` container with `redis-cli` and `wget`. Nothing is
  registered yet.

  Register the instance, prove a caller can find it through the registry, then replace the instance and
  prove the caller still finds it at its new address without changing how it looks things up. Work in
  `/home/learner/lab/discovery/registry` and write four files:

  1. `before.txt`: the address the registry holds for `orders` after you first register `orders1` -- read
     it back out of the registry, so it is one line, an IP.
  2. `after.txt`: the address the registry holds after you destroy `orders1`, bring up a fresh instance of
     the same name, and re-register it -- one line, an IP.
  3. `moved.txt`: the single word `CONFIRMED` if, and only if, the two addresses differ (the instance
     really moved).
  4. `reached.txt`: the body the caller gets when it looks the service up in the registry and connects to
     whatever address it is handed, after the move -- it should be the service's name.

  Register an instance by reading its IP with `docker inspect` and storing it under the key `inst:orders:1`
  with `redis-cli SET`.
folder: /home/learner/lab/discovery/registry
setup: |
  mkdir -p /home/learner/lab/discovery/registry
  rm -f /home/learner/lab/discovery/registry/*.txt
  docker rm -f registry orders1 client >/dev/null 2>&1
  docker network rm sd >/dev/null 2>&1
  docker network create sd >/dev/null
  docker run -d --name registry --network sd redis:7-alpine >/dev/null
  docker run -d --name orders1 --network sd -w /www alpine:3.21 \
    sh -c 'echo orders1 > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www' >/dev/null
  docker run -d --name client --network sd redis:7-alpine tail -f /dev/null >/dev/null
  wait-for --timeout 30 -- docker exec registry redis-cli ping
  wait-for --timeout 30 -- docker exec client wget -q -T 2 -O- http://orders1/
hints:
  - "Read an instance's IP with `docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' orders1`."
  - "Register with `docker exec registry redis-cli SET inst:orders:1 \"$IP\"`; read it back with `GET`."
  - "After `docker rm -f orders1`, start a new one with the same run command, `wait-for` it, then read its new IP and SET the key again. Docker hands a freed IP straight back to the next container, so to make the replacement land on a genuinely new address (as a rescheduled instance would), hold the old one with a throwaway container while the new instance starts, then remove it."
  - "The caller looks up with `redis-cli -h registry GET inst:orders:1` and connects to that address with wget -- it holds no address of its own."
checks:
  - name: "the registry held an address before the move"
    run: cd /home/learner/lab/discovery/registry && test -s before.txt && grep -qE '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' before.txt && echo CONFIRMED
    expect: CONFIRMED
  - name: "the registry holds an address after the move"
    run: cd /home/learner/lab/discovery/registry && test -s after.txt && grep -qE '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' after.txt && echo CONFIRMED
    expect: CONFIRMED
  - name: "the instance really moved to a new address"
    run: cd /home/learner/lab/discovery/registry && test "$(cat before.txt)" != "$(cat after.txt)" && echo CONFIRMED
    expect: CONFIRMED
  - name: "the caller reached the service at its new address through the registry"
    run: cd /home/learner/lab/discovery/registry && cat reached.txt
    expect: orders1
solution: |
  cd /home/learner/lab/discovery/registry
  IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' orders1)
  docker exec registry redis-cli SET inst:orders:1 "$IP" >/dev/null
  docker exec registry redis-cli GET inst:orders:1 > before.txt
  docker rm -f orders1 >/dev/null
  docker run -d --name moved_placeholder --network sd alpine:3.21 sleep 60 >/dev/null
  docker run -d --name orders1 --network sd -w /www alpine:3.21 \
    sh -c 'echo orders1 > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www' >/dev/null
  docker rm -f moved_placeholder >/dev/null
  wait-for --timeout 30 -- docker exec client wget -q -T 2 -O- http://orders1/
  IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' orders1)
  docker exec registry redis-cli SET inst:orders:1 "$IP" >/dev/null
  docker exec registry redis-cli GET inst:orders:1 > after.txt
  if [ "$(cat before.txt)" != "$(cat after.txt)" ]; then echo CONFIRMED > moved.txt; fi
  docker exec client sh -c 'addr=$(redis-cli -h registry GET inst:orders:1); wget -qO- "http://$addr/"' > reached.txt
```

```quiz
id: sr-moving-target
question: "Why does a fixed host and port that works on a single server break in a cluster of containers?"
options:
  - text: "Instances are created, rescheduled and replaced constantly, and each replacement comes up at a new network address, so a cached address soon points at an instance that no longer exists"
    correct: true
  - text: "Containers cannot open network ports, so there is no fixed address to cache in the first place"
    correct: false
  - text: "A cluster encrypts all addresses, so they must be looked up to be decrypted"
    correct: false
  - text: "Ports are randomised on every request for security, so no address is stable even for one instance"
    correct: false
explain: "On one host the dependency stays where you put it, so a hardcoded address is correct forever. In a cluster the address is a moving target: a deploy, an autoscale event or a reschedule destroys instances and creates replacements at addresses nobody chose in advance. The cached address outlives the instance and becomes a pointer to nothing. A registry fixes this by holding a stable name and the current, changing set of addresses behind it, so callers ask for a live one instead of trusting a stale cache."
```

```quiz
id: sr-three-ops
question: "A caller needs the `orders` service. In the registry model, what does it actually do?"
options:
  - text: "It asks the registry for a current address for `orders` and connects to what it is handed, holding no address of its own"
    correct: true
  - text: "It reads `orders` from its own config file, which the registry keeps up to date by editing the file"
    correct: false
  - text: "It broadcasts to every host on the network asking which one is `orders`"
    correct: false
  - text: "It connects to the registry and the registry proxies every request to `orders` for it"
    correct: false
explain: "Look-up is one of the registry's three operations (register, look up, deregister). The caller holds only the service name, asks the registry for a live address, and connects to that. It does not keep its own copy, because the whole point is that the address moves and the registry is the one place that tracks the move. (Whether the registry hands back an address for the caller to dial itself, or fronts the instances behind one virtual address, is the client-side versus server-side question of the next lesson -- but either way the caller does not hardcode an instance address.)"
```

```quiz
id: sr-registration-styles
question: "In Kubernetes you never write code to register your pods, yet they are discoverable. Which registration style is that, and what is its cost?"
options:
  - text: "Third-party registration: the platform registers and deregisters instances on their behalf, so service code carries no discovery logic -- at the cost of another moving part, the registrar, that must be correct"
    correct: true
  - text: "Self-registration: each pod calls the registry on startup, which Kubernetes hides inside the language runtime"
    correct: false
  - text: "No registration at all: Kubernetes scans every port on every node continuously to build the list"
    correct: false
  - text: "Client-side registration: the caller registers the services it discovers so others can reuse them"
    correct: false
explain: "The platform started the pod, so the platform knows it exists and registers it; when the pod dies the platform knows that too and removes it. That is third-party registration, and its benefit is that your service code stays entirely ignorant of discovery -- no registry client, no registry address compiled in. Its cost is the registrar itself: a component that has to be running and correct, because if it mis-registers or fails to deregister, callers are handed wrong or dead addresses. Self-registration puts that logic in every service instead, trading a central moving part for discovery code smeared across every codebase and language."
```

```mistakes
- mistake: "Caching an instance address the first time you look it up and reusing it"
  fix: "The address is a moving target; the instance you cached can be rescheduled or replaced at any time, and your cached entry then points at nothing. Look up through the registry on a cadence (or subscribe to changes), and treat any address as good only until the next failure. The registry is the source of truth precisely because the address underneath it changes."
- mistake: "Running the registry as a single instance because it is 'just a lookup'"
  fix: "The registry is the thing every caller depends on to find every service, so if it is down the whole cluster goes dark. It must be replicated and highly available, which drags it into the CAP trade-off: a CP registry (etcd, ZooKeeper) may refuse during a partition rather than serve stale data, a AP one (Eureka) keeps serving possibly-stale data. The single-redis registry in this lab is a teaching toy and a textbook single point of failure."
- mistake: "Putting registration logic in every service by default"
  fix: "Self-registration works but smears registry client code and the registry's address across every service in every language, and a service that crashes before deregistering leaves a stale entry. On a platform that can register for you (Kubernetes, a service mesh, a sidecar), third-party registration keeps the service code ignorant of discovery entirely. Choose self-registration only when nothing is positioned to register on the instance's behalf."
- mistake: "Treating a registry entry as proof the instance is healthy"
  fix: "An entry means someone wrote 'this address was live when I registered it,' not that it is serving right now. An instance can crash without deregistering and leave a lying entry behind. Keeping entries honest -- expiring the dead ones -- is a separate job the registry must do with health checks or leases, which is the third lesson of this module."
```
