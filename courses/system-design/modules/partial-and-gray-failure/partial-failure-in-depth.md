---
id: partial-failure-in-depth
title: "Partial failure in depth"
summary: "Part 0 named partial failure and showed one service that was dead to one client and alive to another at the same moment. This lesson takes the harder shape: a single node that answers some requests and silently drops others, over and over, with no pattern you can act on. You put a lossy link between one client and one service and fire a burst of requests, and watch the same node return a success and a failure within the same second. The point is why that intermittent shape defeats every simple remedy -- a failure detector cannot settle, a retry doubles the work, and the node is neither safe to use nor safe to evict."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Reproduce a single node that answers some requests and drops others, from one client over one link"
  - "Explain why intermittent partial failure is harder to handle than a clean crash or a clean partition"
  - "Show a failure detector flapping under intermittent loss, and why no timeout setting fixes it"
  - "Say why a blind retry can make an intermittently failing node worse, and what idempotency buys you"
  - "Capture each request outcome as evidence and assert the both-states invariant rather than a live count"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- The Trouble with Distributed Systems"
    url: https://dataintensive.net/
  - title: "The Network is Reliable (Bailis and Kingsbury, ACM Queue 2014)"
    url: https://queue.acm.org/detail.cfm?id=2655736
resources:
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
    kind: guide
  - title: "The Tail at Scale (Dean and Barroso, CACM 2013)"
    url: https://research.google/pubs/pub40801/
    kind: reference
---

Earlier in the course you met partial failure as a definition: a distributed system has a third
state the single machine never had, partly working, and almost everything difficult about the field
falls out of it. That lesson cut a clean partition and showed one service dead to one client and
alive to another at the same instant. The cut was total and, in its way, polite. This lesson is
about the shape that is not polite, the one you will actually chase at three in the morning: a single
node, talking to a single client, that answers some requests and quietly drops others, with no
pattern you can see and no moment where it is cleanly up or cleanly down.

A clean crash is the easy case. The node stops, connections are refused at once, the failure detector
fires, failover routes around the hole. A clean partition is the next-easiest: both ends agree the
link is gone and act on the same conclusion. The case that costs you is the one in between, where the
node is *mostly* there -- it accepts a connection, answers a request, and then the next request to the
same endpoint times out, and the one after that succeeds. Nothing is broken enough to evict and
nothing is healthy enough to trust.

## One node, two outcomes, same second

We will make this with the network dial rather than a bug, because the network produces it for free in
production -- a congested switch, a flaky NIC, a saturated uplink -- and because the dial is
repeatable. Put a service and a client on their own network. Both are `nicolaka/netshoot` containers
launched with `--cap-add NET_ADMIN`, because shaping the link between them installs a `tc` queueing
discipline inside each container, and shaping is what this lesson needs.

```console runnable
$ docker network create pfnet
d26b8f92bc37484d408d9e29121eb09a0abcb8cbd24eed7784fdd4466d2b113a
$ docker run -d --name svc    --network pfnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
4b15b12c21bf4417d34a30b6a73c69308efa09aba44e0a1d85dc2b625d605f0f
$ docker run -d --name client --network pfnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
ce438c60983eac6e75459250442b146d18c91e1ece49cc0e7d3e7e39e3b1ee56
```

Give `svc` a trivial HTTP responder on port 80. `socat` answers every connection with a fixed
`HTTP/1.0` reply and closes, which is all a reachability probe needs:

```console runnable
$ docker exec -d svc sh -c 'printf "HTTP/1.0 200 OK\r\nConnection: close\r\n\r\nsvc alive\n" > /tmp/resp; socat TCP-LISTEN:80,fork,reuseaddr SYSTEM:"cat /tmp/resp"'
```

Do not sleep and hope it is listening. Wait for a real success, from the client, through the network
you will shortly degrade:

```console runnable
$ wait-for --timeout 30 -- docker exec client sh -c 'wget -q -T 2 -O- http://svc/ | grep -q "svc alive"'
wait-for: timed out after 30s waiting for: docker exec client sh -c wget -q -T 2 -O- http://svc/ | grep -q "svc alive"
--- last attempt ---
BusyBox v1.36.1 (2024-04-26 11:57:08 UTC) multi-call binary.

Usage: wget [-cqS] [--spider] [-O FILE] [-o LOGFILE] [--header STR]
	[--post-data STR | --post-file FILE] [-Y on/off]
	[-P DIR] [-U AGENT] [-T SEC] URL...

Retrieve files via HTTP or FTP

	--spider	Only check URL existence: $? is 0 if exists
	--header STR	Add STR (of form 'header: value') to headers
	--post-data STR	Send STR using POST method
	--post-file FILE	Send FILE using POST method
	-c		Continue retrieval of aborted transfer
	-q		Quiet
	-P DIR		Save to DIR (default .)
	-S    		Show server response
	-T SEC		Network read timeout is SEC seconds
	-O FILE		Save to FILE ('-' for stdout)
	-o LOGFILE	Log messages to FILE
	-U STR		Use STR for User-Agent header
	-Y on/off	Use proxy
```

With the link healthy, every request succeeds. Now turn the dial to loss. `netsim link` installs
packet loss on the egress of each container independently, so a round trip crosses two lossy hops and
the loss a request actually feels is higher than the number you dial -- that compounding is the point
of the loss lesson in the network-dial module, and here it just helps the effect show up:

```console runnable
$ netsim link client svc --loss 30
netsim: shaped client<->svc loss 30%
```

Fire the same request a few times in a row. This is the whole lesson in four lines: the identical
command to the identical node, and the answers disagree.

```console runnable
$ docker exec client sh -c 'wget -q -T 3 -O- http://svc/' || echo "TIMED OUT"
svc alive
$ docker exec client sh -c 'wget -q -T 3 -O- http://svc/' || echo "TIMED OUT"
svc alive
$ docker exec client sh -c 'wget -q -T 3 -O- http://svc/' || echo "TIMED OUT"
svc alive
$ docker exec client sh -c 'wget -q -T 3 -O- http://svc/' || echo "TIMED OUT"
svc alive
```

`svc` did not change between those calls. It is the same process, serving the same bytes, and the
network dropped enough packets on some of the attempts that TCP could not complete the exchange inside
the three-second budget, while on the others every packet it mattered got through. The node is up. The
node is also, from where the client stands, failing. Both are true at once, and which one you observe
depends only on which packets the link happened to drop in that window.

```mermaid
flowchart TB
  C[client fires N identical requests] --> L{lossy link<br/>drops packets}
  L -->|all packets through| OK[request completes -> success]
  L -->|a needed packet dropped<br/>past the timeout| F[request times out -> failure]
  OK --> M["the SAME node produced<br/>both outcomes"]
  F --> M
```

## Why this is the hard case

The trouble is not that requests fail. Requests fail everywhere. The trouble is that the node refuses
to hold still long enough to be classified, and every tool you have for handling failure assumes it
will.

Start with the **failure detector**, the component that decides whether a node is alive. Against a
crashed node it is easy: a run of timeouts, declare it dead, evict it, done. Against this node the
detector sees success, timeout, success, timeout, success. If you tune it to be patient -- declare
dead only after many consecutive failures -- it never fires, because a success keeps arriving to reset
the count, and the node stays in rotation sinking a third of your traffic. If you tune it to be
aggressive -- declare dead after two failures -- it fires, you evict the node, a success arrives, you
reinstate it, two failures arrive, you evict it again. That oscillation has a name, **flapping**, and
it is often worse than either steady state, because every eviction and reinstatement is itself work:
connections drain and re-establish, caches cool, load shifts onto neighbours and back. There is no
timeout value that fixes this, because the thing you are trying to measure -- is this node usable --
genuinely does not have a stable answer.

```mermaid
stateDiagram-v2
  [*] --> Alive
  Alive --> Suspected: a request times out
  Suspected --> Alive: next request succeeds
  Suspected --> Evicted: failures cross the threshold
  Evicted --> Alive: a probe succeeds, reinstated
  Alive --> Suspected: and it times out again
  note right of Evicted
    Each hop is real work:
    drain, re-establish, rebalance.
    The node never settles, so
    the detector never settles.
  end note
```

Now the reflex you reach for when a request fails: the **retry**. Against a request that was simply
lost, a retry is exactly right. Against an intermittently failing node it is a trap for two separate
reasons. First, the node you are retrying against is often failing *because it is overloaded*, and a
retry adds load to the thing that is already underwater -- the classic way a struggling service is
pushed the rest of the way into a full outage, which the SRE material calls a retry-amplified
cascade. Second, you cannot tell a lost request from a lost reply, so a retry of a request that
actually ran runs it a second time. If the operation was "append to the log" or "charge the card,"
the duplicate is a correctness bug, not a performance one. The only clean way out is to make the
operation **idempotent** -- attach a client-chosen key so the server can recognise a replay and return
the first result instead of doing the work twice -- which turns "did it happen exactly once" into "did
it happen at least once, deduplicated," a question you can actually answer. The exactly-once
impossibility behind that is the two-generals lesson later in this module.

The deepest reason this is the hard case is the one from the earlier lesson, now with teeth: you
cannot tell a slow node from a dead one, and an intermittently failing node is *both, alternating*. It
hands you a steady stream of evidence for "alive" and a steady stream of evidence for "dead," and asks
you to pick. Every real system picks with a guess -- a tuned detector, a capped retry with backoff and
a dead-letter path, a circuit breaker that trips the whole node out after a failure rate rather than a
failure count -- and the circuit breaker is the honest admission that the right unit of decision is not
the single request but the recent *rate*, because the single request has no stable truth to report.

## Assert the invariant, not the count

The exact number of failures in a burst is a property of which packets the link dropped this time, so
it is different on every run and you must never assert on it. What does not vary is the shape: under
loss, across enough attempts to one node, you get at least one success and at least one failure. That
is the invariant that *defines* intermittent partial failure, and it is what the check asserts, over
captured evidence rather than a live race.

Heal the link so the next person starts clean:

```console runnable
$ netsim heal client svc
netsim: healed client<->svc
$ docker exec client sh -c 'wget -q -T 3 -O- http://svc/'
svc alive
```

```task
id: pf-depth-both-states
title: "One node, both answers"
goal: |
  The setup has built a network `pfxnet` with an HTTP service `pfsvc` and a client `pfcli`, both
  `nicolaka/netshoot` containers with NET_ADMIN, and has confirmed `pfsvc` is reachable from `pfcli`
  on a healthy link.

  Reproduce intermittent partial failure from one client to one node and capture it.

  1. Put 50 percent loss on the link between `pfcli` and `pfsvc` with `netsim link`.
  2. Fire the identical request `http://pfsvc/` from `pfcli` 24 times, each a single try with a
     2-second timeout. For each attempt, capture the event `req` with `ok=1` if the request returned
     `svc alive` and `ok=0` otherwise.
  3. Heal the link again with `netsim heal`.

  Each outcome is a property of which packets the link dropped, so capture every attempt to evidence
  with `cap` and let the check assert the invariant, never a fixed count.
hints:
  - "`netsim link pfcli pfsvc --loss 50` shapes the pair; the loss is a bare percentage. A single try per request (`--tries=1`) is what lets the loss actually fail some of them, instead of wget retrying until it gets through."
  - "A loop does it: `for i in $(seq 1 24); do docker exec pfcli sh -c 'wget -q -T 2 --tries=1 -O- http://pfsvc/ | grep -q \"svc alive\"' && cap req ok=1 || cap req ok=0; done`."
  - "`assert-evidence req --where ok=1 --min 1` passes when at least one request succeeded; `--min 1` is at-least-one, not exactly-one."
  - "Heal with `netsim heal pfcli pfsvc` so the final reachability check runs on a clean link."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f pfsvc pfcli >/dev/null 2>&1 || true
  docker network rm pfxnet >/dev/null 2>&1 || true
  docker network create pfxnet >/dev/null
  docker run -d --name pfsvc --network pfxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker run -d --name pfcli --network pfxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker exec -d pfsvc sh -c 'printf "HTTP/1.0 200 OK\r\nConnection: close\r\n\r\nsvc alive\n" > /tmp/resp; socat TCP-LISTEN:80,fork,reuseaddr SYSTEM:"cat /tmp/resp"'
  wait-for --timeout 30 -- docker exec pfcli sh -c 'wget -q -T 2 -O- http://pfsvc/ | grep -q "svc alive"'
checks:
  - name: "at least one request to the node succeeded"
    run: assert-evidence req --where ok=1 --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "at least one request to the same node failed"
    run: assert-evidence req --where ok=0 --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the node was healthy the whole time -- it serves now the link is healed"
    run: docker exec pfcli sh -c 'wget -q -T 3 -O- http://pfsvc/'
    expect: svc alive
    within: 20
solution: |
  netsim link pfcli pfsvc --loss 50
  for i in $(seq 1 24); do
    docker exec pfcli sh -c 'wget -q -T 2 --tries=1 -O- http://pfsvc/ | grep -q "svc alive"' && cap req ok=1 || cap req ok=0
  done
  netsim heal pfcli pfsvc
```

Tidy up:

```console runnable
$ docker rm -f svc client
svc
client
$ docker network rm pfnet
pfnet
```

The intermittent node is the reason distributed systems are built around rates and quorums rather
than single verdicts. You will meet it again as the thing a circuit breaker is for, as the reason a
health check must exercise real work instead of a cheap self-report -- which is the next lesson, gray
failure -- and as the practical case for making every operation idempotent so a retry is always safe.
The single box taught you that a thing is either working or dead. This node is the standing refutation
of that, and learning to design for it rather than against it is most of what reliability engineering
turns out to be.

```quiz
id: pfd-both-true
question: "You send the same request to one node four times over a lossy link: success, timeout, success, timeout. What is the correct reading?"
options:
  - text: "The node is simultaneously usable and failing from the client's view; which outcome you see depends only on which packets the link dropped, and the node's own state never changed"
    correct: true
  - text: "The node is restarting between requests, which is why every other one works"
    correct: false
  - text: "The client is misconfigured, since a correctly built client gets a consistent answer"
    correct: false
  - text: "The node is healthy and the timeouts are a measurement error you should ignore"
    correct: false
explain: "The service process did not change between the calls -- it served the same bytes each time. The link dropped enough packets on the failing attempts that TCP could not finish inside the timeout, and dropped none that mattered on the others. So 'up' and 'failing' are both accurate descriptions of the same node in the same window, which is exactly what makes intermittent partial failure hard: there is no single true state to detect."
```

```quiz
id: pfd-detector-flap
question: "Why does no timeout setting let a failure detector cleanly classify an intermittently failing node?"
options:
  - text: "A patient detector never fires because successes keep resetting it, and an aggressive one flaps -- evicting and reinstating -- because the node keeps alternating; the quantity being measured has no stable value"
    correct: true
  - text: "The timeout must be set below the network round-trip time, which is impossible on a lossy link"
    correct: false
  - text: "Failure detectors only work on crashed nodes because a slow node sends a special rejection packet"
    correct: false
  - text: "The detector would work with a longer timeout; the lesson simply used one that was too short"
    correct: false
explain: "Tune for patience and a success always arrives to reset the failure count before the threshold, so a node sinking a third of its traffic stays in rotation. Tune for aggression and the node oscillates in and out -- flapping -- and each transition is real work: draining connections, cooling caches, rebalancing load. No single timeout fixes it because 'is this node usable' genuinely lacks a stable answer; the honest unit of decision is the recent failure rate, which is what a circuit breaker measures."
```

```quiz
id: pfd-retry-trap
question: "Against an intermittently failing node, why can a blind retry make things worse, and what makes retries safe?"
options:
  - text: "The node is often failing because it is overloaded, so a retry adds load to it and can tip it into a full outage; and a retry of a request that actually ran repeats the work unless the operation is idempotent"
    correct: true
  - text: "Retries are always safe; the only risk is that they are slower than giving up"
    correct: false
  - text: "A retry changes the source port, which the node rejects as a new client"
    correct: false
  - text: "Retries corrupt the TCP stream, so you must open a fresh connection each time, which is costly"
    correct: false
explain: "Two independent problems. First, an overloaded node is a common cause of intermittent failure, and retrying piles more load onto the thing already underwater -- the retry-amplified cascade. Second, silence cannot distinguish a lost request from a lost reply, so a retry may run an operation that already succeeded a second time, which is a correctness bug for anything that is not idempotent. Attaching a client-chosen idempotency key lets the server dedupe a replay, turning 'exactly once' into 'at least once, deduplicated' -- a question that is actually answerable."
```
