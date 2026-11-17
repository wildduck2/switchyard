---
id: client-vs-server-discovery
title: "Client vs server discovery"
summary: "Once a registry knows where every instance is, one question decides the shape of your whole system: who queries it? In client-side discovery the caller itself asks the registry, gets the list of live instances, and load-balances across them directly -- no middleman, but every client in every language needs discovery logic. In server-side discovery the caller dials one stable address, a router or load balancer, which queries the registry and forwards -- the clients stay dumb, at the cost of an extra network hop and a component you must keep highly available. This lesson runs both against the same registry: a client that scans the registry and connects to backends itself, and a gateway that hides the registry behind one address, so you can see the hop appear and disappear and feel the trade-off in your hands."
minutes: 32
objectives:
  - "Describe client-side discovery: the caller queries the registry, gets the instance list, and load-balances itself"
  - "Describe server-side discovery: the caller dials one stable router that queries the registry and forwards"
  - "Run client-side discovery and prove the caller connects to backends directly and spreads load across them"
  - "Run server-side discovery and show the extra hop through the router, and that clients hold no backend addresses"
  - "State the trade-off: client complexity and coupling versus an extra hop and a router to keep highly available"
sources:
  - title: "Microservices Patterns -- Client-side discovery"
    url: https://microservices.io/patterns/client-side-discovery.html
  - title: "Microservices Patterns -- Server-side discovery"
    url: https://microservices.io/patterns/server-side-discovery.html
  - title: "Building Microservices, 2nd ed (Sam Newman) -- Service Discovery"
    url: https://www.oreilly.com/library/view/building-microservices-2nd/9781492034018/
resources:
  - title: "Kubernetes -- Service (ClusterIP and kube-proxy)"
    url: https://kubernetes.io/docs/concepts/services-networking/service/
    kind: docs
    note: "The canonical server-side discovery: clients dial a stable virtual IP and kube-proxy forwards to a live pod."
---

The last lesson left a registry that knows where every instance of a service is. That raises a question
that sounds like plumbing and is actually architecture: **who asks the registry?** There are exactly two
answers, and the one you pick decides whether discovery logic lives in every client or in one shared
component, whether there is an extra network hop on every call, and what you have to keep alive for the
system to function at all.

The two answers are **client-side discovery** and **server-side discovery**. Both sit on top of the same
registry; they differ only in who does the looking up and the choosing.

## Client-side discovery: the caller does the work

In client-side discovery, the caller talks to the registry itself. It asks for the live instances of
`orders`, gets back a list of addresses, picks one by whatever load-balancing rule it likes, and opens a
connection straight to that instance. There is no middleman in the data path -- the request goes directly
from caller to chosen instance.

```mermaid
flowchart LR
  C["caller"] -->|"1. look up orders"| R[(registry)]
  R -->|"2. [10.0.0.7, 10.0.0.8]"| C
  C -->|"3. connect directly (caller picks)"| I1["orders @ 10.0.0.7"]
  C -.->|"or"| I2["orders @ 10.0.0.8"]
```

Netflix's Eureka with the Ribbon client library is the classic example. The win is real: there is no extra
hop, so no added latency and no middle component to run or scale; and because the caller holds the whole
list and chooses, it can load-balance with full knowledge -- least-connections, zone-aware routing, sticky
sessions, whatever it wants, per caller.

The cost is equally real and it is about *where the logic lives*. Every client, in every language you
deploy, needs code that can talk to the registry, cache and refresh the instance list, and implement a
load-balancing policy. Three services in Go, Python and Java means three discovery implementations to
write, keep consistent and keep correct. And every client is now coupled to the registry -- it knows the
registry's address and its API. That is a lot of duplicated, discovery-aware code spread across your fleet.

## Server-side discovery: a router does the work

In server-side discovery, the caller does none of that. It dials a single, stable address -- a load
balancer, a router, an API gateway -- and that component queries the registry, picks an instance, and
forwards the request. The caller never sees the registry and never learns a backend address; it knows one
name and sends everything there.

```mermaid
flowchart LR
  C["caller"] -->|"1. connect to orders (one stable address)"| LB["router / load balancer"]
  LB -->|"2. look up orders"| R[(registry)]
  R -->|"3. live instances"| LB
  LB -->|"4. forward to a chosen instance"| I1["orders @ 10.0.0.7"]
  LB -.-> I2["orders @ 10.0.0.8"]
```

This is what a Kubernetes `Service` does: your client connects to a stable cluster IP, and `kube-proxy`
(or the equivalent) forwards to a live pod, with the registry (the API server's endpoints) consulted for
you. AWS's ELB in front of an auto-scaling group is the same shape. The win is that clients are **dumb**:
they hold one address and no discovery logic, so a client in any language just makes an ordinary HTTP call.
All the discovery and load-balancing lives in one well-tested component.

The cost is the mirror image of the client-side win. There is an **extra network hop** on every single
request -- caller to router to instance -- which adds latency and another place a request can fail. And
that router is now a component you must run, scale and keep highly available: if it is the only one, it is
a single point of failure for the whole service; if it is several, that is more to operate. The logic moved
out of the clients, but it did not vanish -- it concentrated into a thing you now have to keep alive.

## See the hop appear and disappear

Stand up the same registry and two `orders` instances, and run both discovery styles against them. First
the shared setup:

```console runnable
$ docker network create sd
728d966ef539cade781c78de415785ec4d36a6537141f234d7b7f7d7984366bd
$ docker run -d --name registry --network sd redis:7-alpine
6dbba8c39e4ec21644d0553531216be36664a5c685cbf98d8484336f91715118
$ for n in 1 2; do docker run -d --name orders$n --network sd -w /www alpine:3.21 \
    sh -c "echo orders$n > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www"; done
9c194101c64ad63fe474b324c56a5342cb7f0d9317aab8cca4424ad1bbefc8d0
fd8631fa81de3be4bdf0087a8e48ac21e5ba6e2bd87c1bf908c7a22c590d7748
$ docker run -d --name client --network sd redis:7-alpine tail -f /dev/null
09d6302f7c85f3b27030fd880ed52a09a29d8f14e5f34fffcf829e368d4c3e81
$ wait-for --timeout 30 -- docker exec registry redis-cli ping
$ wait-for --timeout 30 -- docker exec client wget -q -T 2 -O- http://orders1/
```

Register both instances under a shared key prefix so the live set is everything matching `inst:orders:*`:

```console runnable
$ docker exec registry redis-cli SET inst:orders:1 orders1
OK
$ docker exec registry redis-cli SET inst:orders:2 orders2
OK
$ docker exec client redis-cli -h registry --scan --pattern 'inst:orders:*' | sort
inst:orders:1
inst:orders:2
```

### Client-side: the caller scans and chooses

The client itself asks the registry for the instance list and round-robins across it, connecting to each
backend directly. Nothing stands between the client and the instance it chose:

```console runnable
$ docker exec client sh -c '
>     insts=$(redis-cli -h registry --scan --pattern "inst:orders:*" | sort)
>     i=0
>     for n in 1 2 3 4; do
>       set -- $insts
>       shift $(( i % $# ))
>       addr=$(redis-cli -h registry GET "$1")
>       wget -qO- "http://$addr/"
>       i=$(( i + 1 ))
>     done'
orders1
orders2
orders1
orders2
```

The output alternates between `orders1` and `orders2`: the client pulled the list from the registry and
load-balanced across it with its own logic. There is no router container anywhere in this picture -- the
client *is* the load balancer.

### Server-side: one address, a router forwards

Now put a router in front. An nginx gateway holds the instance list in its own config (in a real system a
control plane syncs that list from the registry) and the client dials only the gateway's name:

```console runnable
$ printf 'upstream orders { server orders1; server orders2; }\nserver { listen 80; location / { proxy_pass http://orders; } }\n' > /home/learner/lab/gw.conf
$ docker run -d --name gw --network sd -v /home/learner/lab/gw.conf:/etc/nginx/conf.d/default.conf:ro nginx:1.27-alpine
12d4b96e6e4a46d9590a0f5d55e270008e73903944369b437d94f66d357d845f
$ wait-for --timeout 30 -- docker exec client wget -q -T 2 -O- http://gw/
$ docker exec client sh -c 'for n in 1 2 3 4; do wget -qO- http://gw/; done'
orders1
orders1
orders1
orders2
```

The client's request is identical every time -- `http://gw/` -- and it never learned that `orders1` or
`orders2` exist. The gateway did the discovery and the load-balancing and forwarded each request to a
backend. The hop is visible in the gateway's access log, one line per forwarded request:

```console runnable
$ docker logs gw 2>&1 | grep -c 'GET /'
5
```

Same two backends, same registry, two completely different client experiences: in the first the client is
discovery-aware and connects directly; in the second the client is dumb and every request takes an extra
hop through a component you now have to keep running.

## The trade-off, stated plainly

```mermaid
flowchart TB
  Q{"Where should discovery<br/>and load-balancing live?"}
  Q -->|"in every client"| CS["Client-side<br/>no extra hop, client-controlled LB<br/>-- discovery logic in every language,<br/>clients coupled to the registry"]
  Q -->|"in one shared component"| SS["Server-side<br/>dumb clients, one address, polyglot-friendly<br/>-- extra hop per request,<br/>a router to run and keep HA"]
```

Neither is the right answer in the abstract; they trade the same cost in opposite directions. Client-side
puts discovery in the client: you pay in duplicated, language-specific code and in coupling every client to
the registry, and you are rewarded with no extra hop and per-client control over load balancing. Server-side
puts discovery in a router: you pay in an extra hop and in operating a component that must be highly
available, and you are rewarded with clients so dumb they need no discovery code at all, in any language.

In practice the platform often decides for you. On Kubernetes you get server-side discovery for free -- a
`Service` is a router you did not have to build -- so most teams there never write a line of client-side
discovery. A polyglot fleet leans server-side because nobody wants to reimplement discovery in five
languages. A latency-critical, same-language, high-volume internal path sometimes leans client-side to shed
the hop. The service mesh in a later module is a clever third option: a sidecar proxy beside each service
gives you dumb clients *and* no shared central router, by making the router local to every instance.

Put the lab away:

```console runnable
$ docker rm -f gw registry orders1 orders2 client
gw
registry
orders1
orders2
client
$ docker network rm sd
sd
```

```task
id: cs-client-side-lb
title: "Discover and load-balance from the client"
goal: |
  The setup has built a docker network `sd`, a redis registry `registry` with two `orders` instances
  `orders1` and `orders2` already registered under the keys `inst:orders:1` and `inst:orders:2`, and a
  `client` container with `redis-cli` and `wget`. There is no gateway -- this is client-side discovery.

  Make the client discover the instances from the registry and load-balance across them itself, then prove
  it connected to both backends directly. The per-request outcome is a race against whatever rule you use
  to pick, so **capture** each request's result to evidence rather than letting the checks observe it live.

  1. From the `client`, read the live instance list from the registry (`redis-cli --scan --pattern
     'inst:orders:*'`).
  2. Send six requests. For each, pick an instance from the list yourself (round-robin or alternating is
     fine), read its address with `GET`, connect to it directly with `wget`, and capture the backend that
     answered as the event `served` with field `inst=<name>` (the body the backend returns is its name).
  3. Do not introduce any gateway or proxy; the client connects to the instances directly.

  Use `cap served inst=<name>` to record each answer, then the checks assert over the evidence.
folder: /home/learner/lab/discovery/clientside
setup: |
  : > /tmp/evidence.jsonl
  mkdir -p /home/learner/lab/discovery/clientside
  docker rm -f gw registry orders1 orders2 client >/dev/null 2>&1
  docker network rm sd >/dev/null 2>&1
  docker network create sd >/dev/null
  docker run -d --name registry --network sd redis:7-alpine >/dev/null
  for n in 1 2; do
    docker run -d --name orders$n --network sd -w /www alpine:3.21 \
      sh -c "echo orders$n > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www" >/dev/null
  done
  docker run -d --name client --network sd redis:7-alpine tail -f /dev/null >/dev/null
  wait-for --timeout 30 -- docker exec registry redis-cli ping
  wait-for --timeout 30 -- docker exec client wget -q -T 2 -O- http://orders1/
  docker exec registry redis-cli SET inst:orders:1 orders1 >/dev/null
  docker exec registry redis-cli SET inst:orders:2 orders2 >/dev/null
hints:
  - "List the instances with `docker exec client redis-cli -h registry --scan --pattern 'inst:orders:*'`."
  - "For each request, GET the chosen key to turn it into an address, then `wget -qO- http://$addr/` connects straight to the instance."
  - "`cap served inst=$(wget -qO- http://$addr/)` records whichever backend answered as one evidence line."
  - "Alternate between the two keys so both instances get requests; six requests split three and three is fine."
checks:
  - name: "the client reached orders1 directly"
    run: assert-evidence served --where inst=orders1 --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the client reached orders2 directly"
    run: assert-evidence served --where inst=orders2 --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the client load-balanced across both -- six requests recorded in total"
    run: assert-evidence served --count 6 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "no gateway was introduced -- the client talked to the instances itself"
    run: docker ps --format '{{.Names}}' | grep -qx gw && echo HASGW || echo CONFIRMED
    expect: CONFIRMED
solution: |
  insts=$(docker exec client redis-cli -h registry --scan --pattern 'inst:orders:*' | sort)
  i=0
  for n in 1 2 3 4 5 6; do
    set -- $insts
    shift $(( i % $# ))
    addr=$(docker exec client redis-cli -h registry GET "$1")
    name=$(docker exec client wget -qO- "http://$addr/")
    cap served inst=$name
    i=$(( i + 1 ))
  done
```

```quiz
id: cs-who-asks
question: "A caller connects to one stable address, and a router queries the registry and forwards to a live instance. The caller never learns a backend address. Which discovery style is this?"
options:
  - text: "Server-side discovery: the router does the lookup and load-balancing, so the client stays dumb and holds only one address"
    correct: true
  - text: "Client-side discovery, because the client still initiated the request"
    correct: false
  - text: "Neither; without the client reading the registry there is no discovery happening"
    correct: false
  - text: "Self-registration, because the router registers the client with the instance"
    correct: false
explain: "Who queries the registry is the whole distinction. Here the client dials a fixed address and a router consults the registry and forwards -- that is server-side discovery, the shape of a Kubernetes Service or an ELB in front of an auto-scaling group. Its benefit is dumb, polyglot clients that need no discovery code; its cost is an extra hop per request and a router you must run and keep highly available. In client-side discovery the caller itself reads the registry and connects straight to an instance, with no middleman in the data path."
```

```quiz
id: cs-costs
question: "What does client-side discovery buy you, and what does it cost, compared with server-side?"
options:
  - text: "It removes the extra hop and lets each client control its own load balancing, but it puts discovery logic (registry client, instance caching, LB policy) into every client in every language and couples them all to the registry"
    correct: true
  - text: "It is strictly better: no hop, no code, no coupling -- which is why everyone uses it"
    correct: false
  - text: "It encrypts traffic the router would otherwise see, at the cost of being slower"
    correct: false
  - text: "It removes the registry entirely, since the client no longer needs one"
    correct: false
  - text: "It only works for a single instance, so it cannot load-balance at all"
    correct: false
explain: "Client-side discovery takes the middleman out of the data path, so there is no added latency and the client, holding the whole instance list, can load-balance exactly how it likes. The price is that every client -- in every language you deploy -- needs code to query the registry, refresh the list and choose an instance, and every client is coupled to the registry's address and API. That duplicated, discovery-aware code is why polyglot fleets usually prefer server-side, where one shared router holds all of it and clients stay dumb."
```

```quiz
id: cs-k8s
question: "On Kubernetes you point a client at a Service's cluster IP and never write discovery code, yet it reaches a live pod. What is happening, and what is the cost you are paying?"
options:
  - text: "Server-side discovery: the Service is a router that consults the endpoints (the registry) and forwards to a live pod, so you pay an extra hop and depend on that routing layer being healthy"
    correct: true
  - text: "Client-side discovery, because the client's own kernel reads the registry and chooses the pod"
    correct: false
  - text: "No discovery at all; the cluster IP is a fixed address that always maps to the same single pod"
    correct: false
  - text: "The pods register with the client directly, so there is no router and no hop"
    correct: false
explain: "A Kubernetes Service is server-side discovery you did not have to build: the client dials a stable cluster IP and kube-proxy (or its replacement) forwards to a live pod, consulting the endpoints the control plane maintains as the registry. The benefit is exactly what you observe -- dumb, language-agnostic clients with no discovery code. The cost is the server-side cost: an extra hop on every request and a routing layer that must stay healthy, which the platform operates for you so you rarely think about it until it misbehaves."
```

```mistakes
- mistake: "Assuming client-side discovery is free because it skips the router hop"
  fix: "The hop is gone, but the discovery logic is not -- it moved into every client. You now maintain registry-client code, list caching and a load-balancing policy in each language you deploy, and every client is coupled to the registry. That duplication and coupling is the real cost, and it is why polyglot fleets usually reach for server-side instead."
- mistake: "Treating the server-side router as a passive pipe with no cost"
  fix: "The router adds a network hop to every request -- more latency and another failure point -- and it is a component you must run, scale and keep highly available. If it is a single instance it is a single point of failure for the whole service. The logic the clients shed did not disappear; it concentrated into a thing you now have to operate carefully."
- mistake: "Caching the instance list in a client-side caller and never refreshing it"
  fix: "The list is the moving target from the last lesson: instances come and go, so a stale list sends traffic to dead addresses and misses new ones. A client-side caller must refresh on a cadence or subscribe to registry changes, and fall back to another instance when the one it picked fails. The whole reason to look up is that the answer changes."
- mistake: "Thinking you must choose one style for the whole system"
  fix: "They coexist. A platform like Kubernetes gives you server-side discovery by default, while a latency-critical internal path in one language might use client-side to shed the hop. A service mesh is a third option that gives dumb clients and no shared central router at once, by putting a proxy sidecar next to every instance. Pick per interaction, not per company."
```
