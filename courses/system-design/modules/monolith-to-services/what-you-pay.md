---
id: what-you-pay
title: "What you pay"
summary: "The moment a capability crosses a service boundary, a function call becomes a network call, and you inherit every property of the network: latency you cannot avoid, failures that did not exist in-process, and partitions that make one service unreachable while another is fine. On top of that sits the operational bill -- two deploys, two sets of logs, versioned contracts, and consistency to maintain across a boundary a single transaction used to cover. This lesson makes the technical cost physical: with the catalog carved out behind the facade, you inject latency and then a partition between the facade and the catalog service, and show the catalog route failing a way it never could as a method call while the orders route, still inside the monolith, stays up."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Explain how a split turns a function call into a network call, and the fallacies of distributed computing that assumption hides"
  - "Show the network cost: inject latency on the facade-to-service hop and watch the split route slow while the in-process route does not"
  - "Show the new failure mode: partition the facade from the carved-out service and watch that route fail while the monolith route survives"
  - "Name the operational costs a split adds: separate deploys, logs, contract versioning and cross-boundary consistency"
  - "Capture the partition's effect on each route and assert the invariant on the evidence, not on a live race"
sources:
  - title: "Building Microservices, 2nd ed -- Sam Newman (the costs of microservices)"
    url: https://samnewman.io/books/building_microservices_2nd_edition/
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Trouble with Distributed Systems"
    url: https://dataintensive.net/
resources:
  - title: "Fallacies of distributed computing"
    url: https://en.wikipedia.org/wiki/Fallacies_of_distributed_computing
    kind: reference
  - title: "Software Architecture: The Hard Parts -- distributed trade-offs"
    url: https://www.oreilly.com/library/view/software-architecture-the/9781492086888/
    kind: book
---

When the catalog lived inside the monolith, calling it was a function call: nanoseconds, in the same
address space, same transaction, and it could not partially fail. Either the process was running and
the call returned, or the process was dead and nothing in it ran. The previous lesson moved the
catalog behind the facade into its own process, and in doing so it changed the physics of that call.
It is now a network call, and a network call has properties a function call never had. This is the
bill, and the strangler fig does not spare you a cent of it.

The classic framing is the **fallacies of distributed computing** -- the assumptions people carry over
from in-process code that are all false across a network: the network is reliable, latency is zero,
bandwidth is infinite, the network is secure, topology does not change, there is one administrator,
transport cost is zero, the network is homogeneous. Every one of these was true enough inside the
monolith to ignore. None of them is true across the facade. The split did not introduce a bug; it
introduced a network, and the network brings all eight with it.

```mermaid
flowchart LR
  subgraph "Inside the monolith"
    A[orders code] -->|"function call: ns, same tx,<br/>cannot partition"| B[catalog code]
  end
  subgraph "After the split"
    F[facade] -->|"network call: ms, separate failure,<br/>can time out, can partition"| S[catalog service]
  end
```

## The latency you cannot avoid

Stand the split system up: a monolith serving `/orders`, a catalog service serving the catalog, and a
facade routing `/catalog` to the service and everything else to the monolith. The facade and the
catalog service are launched with `NET_ADMIN` and carry `tc` and `iptables` so this lesson's `netsim`
can shape the link between them.

```console runnable
$ docker network create shop
46cf229598be5867f032ad82f5fc9df065eb0c64daada09075c581dee34a4841
$ docker run -d --name monolith --network shop nginx:1.27-alpine
9be7828d621533ec1697cb18c39b71cd306843fe486c677f04679bd9ec503722
$ docker run -d --name facade  --network shop --cap-add NET_ADMIN nginx:1.27-alpine
4ce8ef5d6e42963e2faebe2fa513645b68c5cbe1f9bf44f2692f9e9b9ae19772
$ docker run -d --name catalog --network shop --cap-add NET_ADMIN nginx:1.27-alpine
7be95e94e612ddb81cb0871521e0c0d063596f6a2b91202b5ba92f8ffecc67d1
$ docker run -d --name client  --network shop alpine:3.21 tail -f /dev/null
179797df1c3fc78600c698f5bd7e1d90829ad3c13f288c432eb44a88c3123460
$ docker exec facade  sh -c 'apk add --no-cache iproute2 iptables >/dev/null'
$ docker exec catalog sh -c 'apk add --no-cache iproute2 iptables >/dev/null'
$ docker exec client  sh -c 'apk add --no-cache curl >/dev/null'
```

Load the three configs -- monolith serves `/orders`, catalog serves its own root, facade routes
`/catalog` to the service and the rest to the monolith -- the same ones the strangler lesson built:

```console runnable
$ docker exec monolith sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgbG9jYXRpb24gPSAvY2F0YWxvZyB7IGRlZmF1bHRfdHlwZSB0ZXh0L3BsYWluOyByZXR1cm4gMjAwICJjYXRhbG9nIHYxIHNlcnZlZC1ieT1tb25vbGl0aFxuIjsgfQogIGxvY2F0aW9uID0gL29yZGVycyAgeyBkZWZhdWx0X3R5cGUgdGV4dC9wbGFpbjsgcmV0dXJuIDIwMCAib3JkZXJzIHNlcnZlZC1ieT1tb25vbGl0aFxuIjsgfQogIGxvY2F0aW9uIC8geyBkZWZhdWx0X3R5cGUgdGV4dC9wbGFpbjsgcmV0dXJuIDIwMCAibW9ub2xpdGggcm9vdFxuIjsgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf'
$ docker exec monolith nginx -s reload
2026/11/14 02:37:36 [notice] 42#42: signal process started
$ docker exec catalog sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgbG9jYXRpb24gLyB7IGRlZmF1bHRfdHlwZSB0ZXh0L3BsYWluOyByZXR1cm4gMjAwICJjYXRhbG9nIHYyIHNlcnZlZC1ieT1zZXJ2aWNlXG4iOyB9Cn0K | base64 -d > /etc/nginx/conf.d/default.conf'
$ docker exec catalog nginx -s reload
2026/11/14 02:37:37 [notice] 53#53: signal process started
$ docker exec facade sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgbG9jYXRpb24gL2NhdGFsb2cgeyBwcm94eV9wYXNzIGh0dHA6Ly9jYXRhbG9nLzsgfQogIGxvY2F0aW9uIC8geyBwcm94eV9wYXNzIGh0dHA6Ly9tb25vbGl0aDsgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf'
$ docker exec facade nginx -s reload
2026/11/14 02:37:37 [notice] 52#52: signal process started
$ wait-for "docker exec client curl -s http://facade/catalog -o /dev/null" --timeout 30
```

Both routes are healthy and fast through the facade:

```console runnable
$ docker exec client curl -s -w ' time=%{time_total}s\n' http://facade/catalog
catalog v2 served-by=service
 time=0.000757s
$ docker exec client curl -s -w ' time=%{time_total}s\n' http://facade/orders
orders served-by=monolith
 time=0.000865s
```

Now add 200 ms of delay each way on the facade-to-catalog link. Nothing is broken -- the service is
healthy, the monolith is untouched -- but the catalog route now carries a round trip it did not pay
when it was a method call. The orders route, still served in-process by the monolith, is unaffected:

```console runnable
$ netsim link facade catalog --delay 200ms
netsim: shaped facade<->catalog delay 200ms
$ docker exec client curl -s -w ' time=%{time_total}s\n' http://facade/catalog
catalog v2 served-by=service
 time=0.819320s
$ docker exec client curl -s -w ' time=%{time_total}s\n' http://facade/orders
orders served-by=monolith
 time=0.000769s
$ netsim reset
netsim: reset
```

That latency is not a failure you can fix; it is the cost of the distance. In-process it was zero.
Across the facade it is however long the network and the service take, on every single call, and it
compounds when one request fans out to several services in a chain.

## The failure mode that did not exist before

Latency is the gentle part. The sharper cost is that the call can now **partition**: the network
between the facade and the catalog service can drop every packet while both processes stay perfectly
healthy. A function call can never do this -- there is no network between a caller and a callee in the
same process. Cut the link and watch the catalog route die while the orders route, which never left
the monolith, keeps serving.

```console runnable
$ netsim partition facade catalog
netsim: partitioned facade<->catalog
$ docker exec client curl -s -m 3 http://facade/catalog ; echo "catalog exit=$?"
catalog exit=28
$ docker exec client curl -s -m 3 http://facade/orders  ; echo "orders exit=$?"
orders served-by=monolith
orders exit=0
```

The catalog route times out; the orders route answers immediately. The catalog service did not crash
-- it is up, healthy, serving nothing because nothing reaches it. This is partial failure, and it is a
state the monolith simply did not have: in-process, the catalog capability was reachable exactly when
the orders capability was, because they were the same process. The split bought you independence and
handed you, in the same transaction, the possibility that one half is unreachable while the other is
fine. Heal it and catalog recovers on its own:

```console runnable
$ netsim heal facade catalog
netsim: healed facade<->catalog
$ docker exec client curl -s -m 3 http://facade/catalog
catalog v2 served-by=service
```

Everything the resilience part of this course teaches -- timeouts, retries with jitter, circuit
breakers, bulkheads, fallbacks -- exists to manage this new failure mode. None of it was needed when
catalog was a function call. It is all cost the split added.

## The operational bill

The network is only half the invoice. The other half is the operational surface, and it is easy to
under-count because it does not show up in a latency graph.

- **Two deploys, not one.** The catalog service has its own pipeline, its own rollout, its own
  rollback. Multiply by every service you carve out. Release got more independent and also more
  numerous.
- **Observability across a boundary.** A request that used to be one stack trace is now a facade log,
  a catalog log and a monolith log on three different containers. To follow one request you need a
  correlation ID threaded through all of them and, past a few services, distributed tracing. That is a
  whole observability part of this course that a monolith barely needed.
- **A versioned contract.** The facade-to-catalog call is now an API that two separately deployed
  things depend on. You cannot change its shape in one atomic commit anymore; you version it, support
  the old and new shapes during rollout, and coordinate the retirement. The compiler no longer catches
  a breaking change.
- **Consistency across the boundary.** The single database transaction that once covered both catalog
  and orders is gone. A change that spans them now needs a saga, an outbox, or compensation, and must
  tolerate being half-applied. The distributed-transactions module is dedicated to this, and it exists
  entirely because of boundaries like this one.

```mermaid
flowchart TB
  SP["Split one capability out"] --> N["Network cost"]
  SP --> O["Operational cost"]
  N --> N1["latency on every call"]
  N --> N2["timeouts and partitions"]
  N --> N3["retries, circuit breakers, bulkheads"]
  O --> O1["a second deploy pipeline"]
  O --> O2["logs across containers, tracing"]
  O --> O3["a versioned API contract"]
  O --> O4["cross-boundary consistency: sagas, outbox"]
```

None of this is an argument against splitting. It is the price list you hold up against the benefit
from the first lesson. If the pressure was real -- a release bottleneck, a scaling mismatch, a blast
radius you could not accept -- these costs are worth paying and you pay them deliberately. If the
split was cargo-culted, you pay the entire bill and get a distributed monolith in return. Knowing the
bill is what lets you tell the two apart.

```task
id: pay-partition-one-route
title: "The split route fails, the in-process route survives"
goal: |
  The setup has built the split system on the `shop` network: a `monolith` serving `/orders`, a
  `catalog` service, a `facade` routing `/catalog` to the service and `/orders` to the monolith, and a
  `client` with curl. The facade and catalog carry NET_ADMIN and tc/iptables for `netsim`. Show the
  new failure mode the split introduced.

  1. Partition the network between `facade` and `catalog` with `netsim partition`.
  2. From the client, request `http://facade/catalog` with a short timeout. It will fail, because the
     carved-out service is now unreachable across the cut. Capture the event `split_route` with
     `ok=0` on failure (`ok=1` if it somehow answers).
  3. From the client, request `http://facade/orders` the same way. It will succeed, because orders
     never left the monolith and the facade-to-monolith link was not cut. Capture `inproc_route` with
     `ok=1` on success (`ok=0` on failure).
  4. Heal the network with `netsim heal` so the catalog route recovers.

  Each outcome is transient and timing-dependent, so capture it with `cap` and let the checks assert
  the invariant on the evidence rather than racing the live partition.
hints:
  - "`netsim partition facade catalog` drops traffic both ways between just those two; the monolith and its link to the facade are untouched."
  - "`docker exec client curl -sf -m 3 http://facade/catalog >/dev/null 2>&1 && cap split_route ok=1 || cap split_route ok=0` records whichever happened."
  - "`docker exec client curl -sf -m 3 http://facade/orders >/dev/null 2>&1 && cap inproc_route ok=1 || cap inproc_route ok=0`."
  - "Heal with `netsim heal facade catalog` at the end so the final check can reach catalog again."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f monolith facade catalog client >/dev/null 2>&1
  docker network rm shop >/dev/null 2>&1
  docker network create shop >/dev/null
  docker run -d --name monolith --network shop nginx:1.27-alpine >/dev/null
  docker run -d --name facade  --network shop --cap-add NET_ADMIN nginx:1.27-alpine >/dev/null
  docker run -d --name catalog --network shop --cap-add NET_ADMIN nginx:1.27-alpine >/dev/null
  docker run -d --name client  --network shop alpine:3.21 tail -f /dev/null >/dev/null
  docker exec facade  sh -c 'apk add --no-cache iproute2 iptables >/dev/null'
  docker exec catalog sh -c 'apk add --no-cache iproute2 iptables >/dev/null'
  docker exec client  sh -c 'apk add --no-cache curl >/dev/null'
  docker exec monolith sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgbG9jYXRpb24gPSAvY2F0YWxvZyB7IGRlZmF1bHRfdHlwZSB0ZXh0L3BsYWluOyByZXR1cm4gMjAwICJjYXRhbG9nIHYxIHNlcnZlZC1ieT1tb25vbGl0aFxuIjsgfQogIGxvY2F0aW9uID0gL29yZGVycyAgeyBkZWZhdWx0X3R5cGUgdGV4dC9wbGFpbjsgcmV0dXJuIDIwMCAib3JkZXJzIHNlcnZlZC1ieT1tb25vbGl0aFxuIjsgfQogIGxvY2F0aW9uIC8geyBkZWZhdWx0X3R5cGUgdGV4dC9wbGFpbjsgcmV0dXJuIDIwMCAibW9ub2xpdGggcm9vdFxuIjsgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf'
  docker exec monolith nginx -s reload
  docker exec catalog sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgbG9jYXRpb24gLyB7IGRlZmF1bHRfdHlwZSB0ZXh0L3BsYWluOyByZXR1cm4gMjAwICJjYXRhbG9nIHYyIHNlcnZlZC1ieT1zZXJ2aWNlXG4iOyB9Cn0K | base64 -d > /etc/nginx/conf.d/default.conf'
  docker exec catalog nginx -s reload
  docker exec facade sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgbG9jYXRpb24gL2NhdGFsb2cgeyBwcm94eV9wYXNzIGh0dHA6Ly9jYXRhbG9nLzsgfQogIGxvY2F0aW9uIC8geyBwcm94eV9wYXNzIGh0dHA6Ly9tb25vbGl0aDsgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf'
  docker exec facade nginx -s reload
  wait-for "docker exec client curl -s http://facade/catalog -o /dev/null" --timeout 30
checks:
  - name: "the split route failed under the partition"
    run: assert-evidence split_route --where ok=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the in-process route survived at the same moment"
    run: assert-evidence inproc_route --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "catalog was never down -- it serves again after the heal"
    run: docker exec client curl -s -m 3 http://facade/catalog
    expect: "catalog v2 served-by=service"
    within: 15
solution: |
  netsim partition facade catalog
  docker exec client curl -sf -m 3 http://facade/catalog >/dev/null 2>&1 && cap split_route ok=1 || cap split_route ok=0
  docker exec client curl -sf -m 3 http://facade/orders  >/dev/null 2>&1 && cap inproc_route ok=1 || cap inproc_route ok=0
  netsim heal facade catalog
```

```console runnable
$ docker rm -f monolith facade catalog client
monolith
facade
catalog
client
$ docker network rm shop
shop
```

The monolith's great virtue was that its internal calls could not fail independently or slowly,
because they were not calls over anything. Every service boundary you draw trades that virtue for
independence, and the trade is only worth making where the independence buys you something the first
lesson could name. That is the whole module in one sentence: split for a reason, behind a facade, and
pay the network and operational bill with your eyes open.

```quiz
id: pay-function-vs-network
question: "After the catalog is carved into its own service behind the facade, what fundamentally changed about calling it, compared to when it was code inside the monolith?"
options:
  - text: "It became a network call: it now has non-zero latency on every call and can fail or partition independently of the caller, none of which an in-process function call can do"
    correct: true
  - text: "Nothing fundamental changed; the call is just routed through one extra hop but behaves the same"
    correct: false
  - text: "It became faster, because the catalog service has less code to execute"
    correct: false
  - text: "It became more reliable, because the service is a separate process"
    correct: false
explain: "An in-process function call is nanoseconds, in the same address space and transaction, and cannot partially fail -- either the process runs and it returns or the process is dead and nothing runs. Across the facade it is a network call, so it inherits latency on every invocation and the possibility of timing out or being partitioned while both processes stay healthy. That is the fallacies of distributed computing made physical: the assumptions that were safe in-process are all false across the network."
```

```quiz
id: pay-partition-asymmetry
question: "You partition the facade from the catalog service. The /catalog route times out but /orders answers immediately. Why?"
options:
  - text: "Orders never left the monolith, so its route is still an in-process call behind an uncut link, while catalog is now across the partitioned network from the facade"
    correct: true
  - text: "The catalog service crashed when the partition was applied"
    correct: false
  - text: "nginx automatically failed catalog over to the monolith, which is slower"
    correct: false
  - text: "The orders route is cached by the facade, so it does not need the network"
    correct: false
explain: "The catalog service is healthy throughout -- it serves nothing only because the cut drops every packet between it and the facade. Orders is still served in-process by the monolith, and the facade-to-monolith link was not partitioned, so that route is unaffected. This asymmetry -- one capability unreachable while another is fine -- is partial failure, a state the monolith did not have because its capabilities shared one process and one fate. It is exactly the failure mode the resilience part's timeouts, retries and circuit breakers exist to manage."
```

```quiz
id: pay-operational-cost
question: "Beyond network latency and partitions, which of these is an operational cost the split adds that a single-process monolith largely avoided?"
options:
  - text: "A change spanning catalog and orders can no longer ride one database transaction, so it needs a saga, outbox or compensation and must tolerate being half-applied"
    correct: true
  - text: "The code must be rewritten in a different programming language"
    correct: false
  - text: "The facade removes the need for any logging or monitoring"
    correct: false
  - text: "Function calls inside each service become slower after the split"
    correct: false
explain: "Inside the monolith a change touching both capabilities was one local transaction -- atomic, all-or-nothing, caught by the compiler if it broke. Once catalog is its own service with its own store, that atomicity is gone: a cross-boundary change needs a saga, an outbox or compensating actions and must be designed to survive being partially applied. Alongside it come a second deploy pipeline, logs scattered across containers that now need correlation IDs or tracing, and a versioned contract you can no longer change in one atomic commit. These are the operational half of the bill, invisible on a latency graph but just as real."
```
