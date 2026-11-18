---
id: why-split
title: "Why split"
summary: "A monolith is one deployable unit, and that is both its gift and its ceiling. Splitting it into services buys you a short list of real things -- independent deployability, independent scaling, fault isolation, team autonomy and technology choice per service -- and every one of them is bought with network calls, distributed failure and operational overhead. This lesson separates the reasons that survive a cost-benefit check from the ones that are cargo-culted: resume-driven design, a belief that monoliths are inherently bad, and performance or reuse fantasies that a split rarely delivers. You reproduce the one property a monolith cannot give you -- partial survival -- by showing two endpoints in one process share a single fate."
minutes: 28
objectives:
  - "Name the real reasons to split a monolith: independent deployability, independent scaling, fault isolation, team autonomy and per-service technology choice"
  - "Name the cargo-culted reasons: resume-driven design, 'monoliths are bad', and performance or reuse claims a split rarely delivers"
  - "Explain why every benefit of a split is bought with network calls, distributed failure and operational cost"
  - "Demonstrate shared fate: two endpoints in one process die together, the property a monolith cannot avoid"
  - "Decide, for a given pressure, whether a split pays for itself or a modular monolith is the better answer"
sources:
  - title: "Building Microservices, 2nd ed -- Sam Newman (Chapter 1: What Are Microservices?)"
    url: https://samnewman.io/books/building_microservices_2nd_edition/
  - title: "MonolithFirst -- Martin Fowler"
    url: https://martinfowler.com/bliki/MonolithFirst.html
resources:
  - title: "MicroservicePremium -- Martin Fowler"
    url: https://martinfowler.com/bliki/MicroservicePremium.html
    kind: article
  - title: "Software Architecture: The Hard Parts -- Ford, Richards, Sadalage, Dehghani"
    url: https://www.oreilly.com/library/view/software-architecture-the/9781492086888/
    kind: book
---

A monolith is a single deployable unit: one process (or a fleet of identical copies of one process)
that holds all your code and talks to itself with function calls. For most systems, for most of their
life, that is the right shape. Function calls are instant, typed, and never half-happen. One
deployment pipeline, one place to look when something breaks, one database transaction that spans the
whole request. The reason to leave that behind is never "monoliths are old." It is that a monolith
couples things you have a concrete, costed reason to decouple, and a split is how you buy the
decoupling -- at a price this module spends the next two lessons being honest about.

So the question is never "should we do microservices." It is "which specific coupling is hurting us
enough to pay for a network boundary to remove it." There is a short list of couplings worth paying
to break, and a longer list of reasons people cite that do not survive the arithmetic.

## The reasons that survive the arithmetic

**Independent deployability.** In a monolith, a one-line change to the invoice formatter means
redeploying the entire application, re-running its whole test suite, and risking every other feature
in the same push. If two teams merge into the same artifact, they ship on each other's schedule and
each other's bugs. The single most cited real benefit of services is that a service can be deployed on
its own cadence without a global release. This is worth the most when release coordination is actually
your bottleneck -- many teams, frequent deploys, painful merges.

**Independent scaling.** A monolith scales as a block: to give the image-resizing endpoint more CPU
you run more copies of the whole application, including the parts that are idle. If one component is
CPU-bound and another is memory-bound and a third is bursty, bundling them forces one machine shape on
all of them. Splitting lets each service pick its own instance count and instance type. This pays when
the resource profiles genuinely diverge and the waste is large.

**Fault isolation.** Everything in one process shares a fate. One memory leak, one unbounded
recursion, one `panic` takes down every feature at once, because there is one process to crash. A
separate service is a separate failure domain: the catalog can be down while checkout stays up, *if*
you designed checkout to degrade without it. The isolation is real but conditional -- it exists only
to the extent the caller tolerates the callee being gone, which is work you now have to do.

**Team autonomy (Conway's Law).** A system's architecture tends to mirror the communication structure
of the organization that builds it. Past a certain headcount, one codebase with one deploy becomes a
coordination tax: every change is a negotiation. Giving a team a service with its own API, its own
deploy and its own on-call is often the *real* driver, dressed up as a technical decision. This is a
legitimate reason -- organizational scaling is a genuine force -- as long as you admit that is what
you are optimizing.

**Technology choice per service.** A service boundary lets the search team run its own datastore, the
ML team run Python, and the payments team stay on the boring, battle-tested stack, without forcing one
runtime on everyone. Valuable when the needs truly differ; a tax when it just fragments your
operational knowledge into ten stacks nobody fully understands.

```mermaid
flowchart TB
  P["A pressure you actually have"] --> Q{"Which coupling hurts?"}
  Q -->|"release coordination"| D["Independent deployability"]
  Q -->|"diverging resource needs"| S["Independent scaling"]
  Q -->|"one crash kills everything"| F["Fault isolation"]
  Q -->|"too many teams, one deploy"| T["Team autonomy"]
  Q -->|"one runtime fits none"| H["Technology choice"]
  D --> C["Pay: network calls, partial failure, ops cost"]
  S --> C
  F --> C
  T --> C
  H --> C
```

Notice every arrow ends in the same box. There is no benefit on this list that arrives for free; each
one is purchased with the costs the last lesson of this module measures. The decision is always a
trade, never an upgrade.

## The reasons that do not

**"Monoliths are bad / outdated."** They are not. A well-structured *modular monolith* -- clear
internal module boundaries, enforced by the compiler or by lint rules, all deployed together -- gives
you most of the design discipline of services with none of the network. Many systems that "went
microservices" would have been better served by drawing the same boundaries and keeping them in one
process. The monolith is the correct default; you leave it when a specific pressure forces you to, not
because of its age.

**Resume-driven / cargo-cult design.** Splitting because a conference talk said to, or because the
distributed version looks more impressive, or because an engineer wants the experience on their CV.
This produces a *distributed monolith*: services that must be deployed together, call each other
synchronously in a chain, and share a database -- all the cost of distribution with none of the
independence. It is the worst of both worlds and the most common failure mode.

**Performance.** A split almost always makes a single request *slower*, not faster. A function call is
nanoseconds; a network call is milliseconds, and you have added serialization, a round trip, and the
chance of a retry. You can scale throughput by running more copies, but you could usually do that with
the monolith too. Splitting for latency is backwards in the overwhelming majority of cases.

**Reuse.** "If it is a service, everyone can reuse it." In practice a shared service becomes a shared
dependency with a shared release schedule and a shared outage, and the reuse you imagined turns into
coupling you did not want. A library is often the better unit of reuse than a service.

## The one thing a monolith cannot give you

Strip away the arguments and there is a single physical fact underneath fault isolation: a monolith is
one process, so everything in it shares one fate. Make that concrete. Run a tiny monolith that serves
two endpoints -- `/catalog` and `/orders` -- out of one process, confirm both answer, then kill the
one process and watch what happens to both.

```console runnable
$ docker network create shop
e1d1a33bec43d780f0ca7acdcf9f1bdca9221bc4d80772bec76318d9aa12a6ab
$ docker run -d --name monolith --network shop nginx:1.27-alpine
4c028fdd58e40ec3009386dd370b53bf2c66fa285039099647da5891e02c0f03
$ docker run -d --name client --network shop alpine:3.21 tail -f /dev/null
15946b459831f903daed729b6480d7823f05e75ef3d6f4dda0d91c56643aab44
$ docker exec client sh -c 'apk add --no-cache curl >/dev/null'
```

Load the monolith's two endpoints into one nginx process. (The config is shown here for reading; the
runnable block writes it base64-encoded so the quoting survives the shell.)

```nginx
server {
  listen 80;
  location = /catalog { default_type text/plain; return 200 "catalog v1 served-by=monolith\n"; }
  location = /orders  { default_type text/plain; return 200 "orders served-by=monolith\n"; }
  location / { default_type text/plain; return 200 "monolith root\n"; }
}
```

```console runnable
$ docker exec monolith sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgbG9jYXRpb24gPSAvY2F0YWxvZyB7IGRlZmF1bHRfdHlwZSB0ZXh0L3BsYWluOyByZXR1cm4gMjAwICJjYXRhbG9nIHYxIHNlcnZlZC1ieT1tb25vbGl0aFxuIjsgfQogIGxvY2F0aW9uID0gL29yZGVycyAgeyBkZWZhdWx0X3R5cGUgdGV4dC9wbGFpbjsgcmV0dXJuIDIwMCAib3JkZXJzIHNlcnZlZC1ieT1tb25vbGl0aFxuIjsgfQogIGxvY2F0aW9uIC8geyBkZWZhdWx0X3R5cGUgdGV4dC9wbGFpbjsgcmV0dXJuIDIwMCAibW9ub2xpdGggcm9vdFxuIjsgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf'
$ docker exec monolith nginx -s reload
2026/11/14 02:38:53 [notice] 42#42: signal process started
$ wait-for "docker exec client curl -s http://monolith/catalog -o /dev/null" --timeout 30
```

With the process up, both endpoints answer, and both say they were served by the monolith:

```console runnable
$ docker exec client curl -s http://monolith/catalog
catalog v1 served-by=monolith
$ docker exec client curl -s http://monolith/orders
orders served-by=monolith
```

Now kill the one process the way a crash would. There is no "kill only the catalog part" -- there is
one process:

```console runnable
$ docker stop monolith
monolith
$ docker exec client curl -s -m 3 http://monolith/catalog ; echo "catalog exit=$?"
catalog exit=6
$ docker exec client curl -s -m 3 http://monolith/orders  ; echo "orders exit=$?"
orders exit=6
```

Both requests fail, together, with the same error, because there was only ever one thing to fail. That
shared fate is not a bug in the monolith; it is the *definition* of a monolith. The only way to let
`/catalog` be down while `/orders` stays up is to make them separate processes -- separate failure
domains -- which is exactly the move the rest of this module makes, and exactly the move you pay for.

```console runnable
$ docker rm -f monolith client
monolith
client
$ docker network rm shop
shop
```

The practice task below captures the shared-fate fact as evidence and asserts it as an invariant,
rather than racing the moment the process dies.

```task
id: why-split-shared-fate
title: "Two endpoints, one fate"
goal: |
  The setup has built a `shop` network, a `monolith` container serving `/catalog` and `/orders` from
  one nginx process, and a `client` with curl. Show the property a monolith cannot avoid.

  1. While the monolith is up, confirm both endpoints answer. Capture `/catalog` as the event
     `up_catalog` with `ok=1` on success (`ok=0` on failure), and `/orders` as `up_orders` the same
     way.
  2. Stop the monolith with `docker stop monolith` -- the one process, the one failure domain.
  3. Request both endpoints again with a short timeout. Both will fail. Capture `/catalog` as
     `down_catalog` with `ok=0` on failure (`ok=1` if it somehow answers), and `/orders` as
     `down_orders` the same way.

  Each request's result is transient, so record it with `cap` and let the checks assert the invariant
  on the evidence.
hints:
  - "`docker exec client curl -sf -m 3 http://monolith/catalog >/dev/null 2>&1 && cap up_catalog ok=1 || cap up_catalog ok=0` records whichever happened; `-f` makes curl fail on a non-200."
  - "`docker stop monolith` ends the single process; there is no way to stop only one endpoint."
  - "After the stop, the same curl against either path fails -- capture `down_catalog ok=0` and `down_orders ok=0`."
  - "`cap <event> k=v` appends one JSON line to /tmp/evidence.jsonl; `assert-evidence <event> --where k=v` reads it back."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f monolith client >/dev/null 2>&1
  docker network rm shop >/dev/null 2>&1
  docker network create shop >/dev/null
  docker run -d --name monolith --network shop nginx:1.27-alpine >/dev/null
  docker run -d --name client --network shop alpine:3.21 tail -f /dev/null >/dev/null
  docker exec client sh -c 'apk add --no-cache curl >/dev/null'
  docker exec monolith sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgbG9jYXRpb24gPSAvY2F0YWxvZyB7IGRlZmF1bHRfdHlwZSB0ZXh0L3BsYWluOyByZXR1cm4gMjAwICJjYXRhbG9nIHYxIHNlcnZlZC1ieT1tb25vbGl0aFxuIjsgfQogIGxvY2F0aW9uID0gL29yZGVycyAgeyBkZWZhdWx0X3R5cGUgdGV4dC9wbGFpbjsgcmV0dXJuIDIwMCAib3JkZXJzIHNlcnZlZC1ieT1tb25vbGl0aFxuIjsgfQogIGxvY2F0aW9uIC8geyBkZWZhdWx0X3R5cGUgdGV4dC9wbGFpbjsgcmV0dXJuIDIwMCAibW9ub2xpdGggcm9vdFxuIjsgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf'
  docker exec monolith nginx -s reload
  wait-for "docker exec client curl -s http://monolith/catalog -o /dev/null" --timeout 30
checks:
  - name: "catalog answered while the process was up"
    run: assert-evidence up_catalog --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "orders answered while the process was up"
    run: assert-evidence up_orders --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "catalog died when the process died"
    run: assert-evidence down_catalog --where ok=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "orders died at the same moment -- shared fate"
    run: assert-evidence down_orders --where ok=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  docker exec client curl -sf -m 3 http://monolith/catalog >/dev/null 2>&1 && cap up_catalog ok=1 || cap up_catalog ok=0
  docker exec client curl -sf -m 3 http://monolith/orders  >/dev/null 2>&1 && cap up_orders ok=1 || cap up_orders ok=0
  docker stop monolith
  docker exec client curl -sf -m 3 http://monolith/catalog >/dev/null 2>&1 && cap down_catalog ok=1 || cap down_catalog ok=0
  docker exec client curl -sf -m 3 http://monolith/orders  >/dev/null 2>&1 && cap down_orders ok=1 || cap down_orders ok=0
```

The monolith is the right default and a modular monolith is an underrated one. You leave it when a
named pressure -- a release bottleneck, a scaling mismatch, a blast radius you cannot accept, an
organization too large for one deploy -- is costing you more than a network boundary would. The next
lesson shows how to carve the first service out without a big-bang rewrite; the one after it measures
what the boundary costs.

```quiz
id: why-split-real-reason
question: "Which of these is a reason to split a monolith that survives a cost-benefit check?"
options:
  - text: "Release coordination is the bottleneck: many teams merging into one artifact ship on each other's schedule, and a service lets each deploy on its own cadence"
    correct: true
  - text: "Microservices are the modern architecture and monoliths are outdated"
    correct: false
  - text: "A split will make each individual request faster than a function call"
    correct: false
  - text: "Everyone will be able to reuse the service, which a library could never offer"
    correct: false
explain: "Independent deployability is a concrete coupling you can pay to remove, and it pays most when release coordination is genuinely your bottleneck. 'Modern vs outdated' is not an argument. A split almost always makes a single request slower, since a function call is nanoseconds and a network call is milliseconds plus serialization and a possible retry. And a shared service tends to become a shared dependency with a shared release and a shared outage -- a library is often the better unit of reuse."
```

```quiz
id: why-split-distributed-monolith
question: "A team splits a monolith into services that must be deployed together, call each other synchronously in a chain, and share one database. What have they built?"
options:
  - text: "A distributed monolith: all the cost of distribution with none of the independence"
    correct: true
  - text: "A correct microservices architecture, since the code is now in separate services"
    correct: false
  - text: "A modular monolith, because the modules are clearly separated"
    correct: false
  - text: "An event-driven system, because the services talk over the network"
    correct: false
explain: "Deploying together removes independent deployability, synchronous chains remove fault isolation (any link down fails the request), and a shared database couples them at the worst possible layer. They now have network latency, partial failure and double the operational surface, and none of the autonomy that was the point. This distributed monolith is the most common way a split goes wrong, usually driven by cargo-cult rather than a named pressure."
```

```quiz
id: why-split-fault-isolation
question: "You put /catalog and /orders in one process, and killing the process takes both down together. What does this demonstrate about fault isolation?"
options:
  - text: "A monolith is one failure domain, so fault isolation between its features is impossible without splitting them into separate processes -- and even then the caller must tolerate the callee being gone"
    correct: true
  - text: "The monolith has a bug; a correctly written one would keep /orders up when /catalog crashes"
    correct: false
  - text: "Nothing -- the endpoints are independent and only failed together by coincidence"
    correct: false
  - text: "Fault isolation is automatic once you split, with no further work required"
    correct: false
explain: "One process is one fate: there is no 'crash only the catalog part' because there is only one thing to crash. That shared fate is the definition of a monolith, not a defect. Splitting into separate processes creates separate failure domains, but isolation is only realized if the caller is designed to degrade when the callee is gone -- the isolation is conditional on work you now have to do, which is part of what the split costs."
```
