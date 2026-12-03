---
id: truth-is-defined-by-majority
title: "Truth is defined by majority"
summary: "A node knows only what its own messages told it, and those messages can lie by omission, so a node cannot be trusted to judge its own state -- the clearest case is a node that feels perfectly healthy while the rest of the cluster has already declared it dead, and is right to. Distributed systems resolve this by never letting a single node's self-assessment be authoritative: truth is whatever a majority agrees on. This lesson shows why one node's view is worthless as ground truth, builds the quorum argument that a decision needs more than half the nodes, and then reproduces the sharpest version -- a target that still serves requests to itself and to one peer while a majority cannot reach it and votes it dead, so the cluster's truth and the node's own reality disagree and the majority wins."
minutes: 30
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Explain why a node cannot be trusted to judge its own state, and what a one-way network failure does to that judgement"
  - "State the quorum rule: a decision is authoritative only when more than half the nodes agree, so two disjoint majorities cannot exist"
  - "Reproduce a target that is healthy to itself and one peer while a majority of peers vote it dead"
  - "Explain why the majority's verdict becomes the truth the system acts on, regardless of the target's private reality"
  - "Capture each vote as evidence and assert the majority invariant rather than racing the live partition"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- The Trouble with Distributed Systems"
    url: https://dataintensive.net/
  - title: "The Chubby lock service for loosely-coupled distributed systems (Burrows, 2006)"
    url: https://research.google/pubs/the-chubby-lock-service-for-loosely-coupled-distributed-systems/
resources:
  - title: "In Search of an Understandable Consensus Algorithm (Raft, Ongaro and Ousterhout, 2014)"
    url: https://raft.github.io/raft.pdf
    kind: reference
    note: "The quorum and majority-vote machinery this lesson motivates, built into a real protocol."
---

Everything in this part has chipped away at what a node can know. You cannot tell a slow node from a
dead one. You cannot tell a lost request from a lost reply. A health check can be green while real
work fails. The common thread is that a node knows only what its own messages revealed to it, and
messages can lie by omission -- silence looks the same whether the other end is dead, slow, or simply
unreachable from here. This lesson draws the conclusion that falls out of all of it: **a single node
cannot be trusted to decide what is true**, not even about itself. The field's answer is to stop
asking any one node and ask a majority instead.

Start with the claim that sounds wrong until you look closely: a node cannot reliably judge its own
state. Surely a node knows whether it is up -- it is the one running. But "up" is not the question a
distributed system cares about. The question is "up *and reachable and participating*", and that is
a fact about the node's relationship to everyone else, which the node is in the worst possible
position to assess. The node sees its own CPU running, its own clock ticking, its own health check
returning 200. None of that tells it whether anyone else can hear it.

## The node that is sure it is fine

The cleanest way this goes wrong is a one-way network fault. Suppose a node's inbound link works but
its outbound link is silently dropping packets. The node receives requests, processes them, sends
replies -- and the replies vanish. From inside, everything is perfect: it is handling traffic, its
logs show success, its own monitoring is green. From outside, it is a black hole that answers
nothing. Every other node times out on it and concludes, correctly for their purposes, that it is
dead.

```mermaid
flowchart TB
  subgraph Cluster
    N["Node X<br/>inbound OK, outbound dropped"]
    P1["Peer 1: X never replies -> X is dead"]
    P2["Peer 2: X never replies -> X is dead"]
    P3["Peer 3: X never replies -> X is dead"]
  end
  N -->|"sees own logs green,<br/>believes it is healthy"| N
  P1 -. "timeout" .-> N
  P2 -. "timeout" .-> N
  P3 -. "timeout" .-> N
```

Which view is correct? Both are internally consistent, and that is exactly the trap. The node is
right that its process is running. The peers are right that they get nothing from it. But a system
has to *act* -- it has to decide whether to route traffic to X, whether to fail its tasks over,
whether to let it keep holding a lock. For that decision there can be only one answer, and letting X
cast the deciding vote is a disaster: a node that cannot send to anyone would veto its own removal and
the cluster would wedge, waiting on a node that can never participate. So the rule has to be the other
way round. **If enough other nodes say you are dead, you are dead -- even if you feel completely
alive, you must stop acting as though you are a member, because the cluster has moved on without
you.** This is not a metaphor. It is the literal rule inside every consensus system: a node that is
removed by the group must accept the verdict, step down, and stop issuing writes, because continuing
is how split brain and corruption happen.

## Why a *majority*, specifically

If one node's vote cannot be authoritative, how many do you need? The answer the field converged on
is **more than half** -- a majority quorum -- and the reason is a single property that nothing weaker
gives you: **two different majorities of the same set must overlap.** If you have five nodes, any
group of three shares at least one member with any other group of three. That shared member is the
mechanism that makes contradiction impossible: it cannot have voted for two conflicting decisions, so
two conflicting decisions cannot both have gathered a majority.

```mermaid
flowchart LR
  subgraph Five nodes
    A((1))
    B((2))
    C((3))
    D((4))
    E((5))
  end
  Q1["Majority A:<br/>{1,2,3}"] --> C
  Q2["Majority B:<br/>{3,4,5}"] --> C
  C --> OV["node 3 is in both<br/>-> they cannot<br/>disagree"]
```

That overlap is why "majority" and not "any agreed group". Pick a threshold of two out of five and
you can form two disjoint groups -- {1,2} and {3,4} -- that never share a member and can happily
ratify opposite decisions, which is split brain by construction. Only once the threshold crosses half
does every pair of quorums collide in at least one node, and that one node is the referee that keeps
the whole set consistent. It is also why an even number of nodes buys you nothing over the next odd
number down: six nodes still need four for a majority and tolerate two failures, exactly like five, so
you pay for a node that only raises the quorum. Clusters are sized odd for this reason.

The majority also decides *who* is in the majority. A node partitioned away from the others is, by
definition, unable to assemble a quorum on its own side unless its side already holds more than half.
So when a network splits a cluster, at most one side can contain a majority, and only that side is
allowed to make progress -- the other side, however healthy its nodes feel, must refuse to act. The
losing side's nodes are not broken; they are simply outvoted, and outvoted is the operational
definition of wrong.

## Healthy to itself, dead to the majority

Reproduce the sharp version. A target service `xc` runs and serves correctly throughout. Three peers,
`v1`, `v2`, `v3`, each vote on whether they can reach it. We cut `xc` away from `v1` and `v2` -- a
majority -- but leave `v3` able to reach it, and leave `xc` able to serve itself. The point is to hold,
in one moment, four true-from-where-they-stand facts that the cluster must collapse into a single
verdict.

This lesson's sandbox adds `netsim`, the helper that cuts and heals the network between named
containers. Bring up the target and three voters on a network of their own:

Every container that `netsim` partitions must carry `tc` and `iptables` and run with `--cap-add
NET_ADMIN`, because `netsim` installs the drop rules inside each one; `nicolaka/netshoot` carries both
tools. The target serves with `python3 -m http.server`, which returns `index.html` for `/`:

```console runnable
$ docker network create quorum
20559663b273e67889925ced8bcb8878897f534401b885ba5f7683f2f8f51e19
$ docker run -d --name xc  --network quorum --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo "x alive" > index.html && python3 -m http.server 80'
96e0490b726ba5f1b0e22b6de20c4010aea4835629337ee7f4135713fec901b2
$ docker run -d --name v1 --network quorum --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
cb39be98482ae12afd44d58d3519f35dcb02e3a483a15af0a5d05b909896e5aa
$ docker run -d --name v2 --network quorum --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
c11681c807e323454ff0f1b72a9a49faec2eb47d4ff351377358ec032482c635
$ docker run -d --name v3 --network quorum --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
22c5fab6287f379f5b6bcf1956cb7735d90019b9e95f4a854750732c9d4c52a2
```

Do not sleep and hope `xc` is serving; **wait for readiness** with a bounded poll that gives up loudly
rather than hanging:

```console runnable
$ wait-for --timeout 30 -- docker exec v3 curl -fsS http://xc/
```

With the network whole, every voter and the target agree -- `xc` is up:

```console runnable
$ docker exec v1 curl -fsS --max-time 2 http://xc/
x alive
$ docker exec v2 curl -fsS --max-time 2 http://xc/
x alive
$ docker exec v3 curl -fsS --max-time 2 http://xc/
x alive
$ docker exec xc  curl -fsS --max-time 2 http://localhost/
x alive
```

Now cut `xc` away from `v1` and `v2` only. `netsim partition` drops traffic in both directions between
the named pair, so two of the three voters lose `xc` while `v3` keeps it:

```console runnable
$ netsim partition xc v1
netsim: partitioned xc<->v1
$ netsim partition xc v2
netsim: partitioned xc<->v2
```

Collect the four views. From `v1` and `v2`, `xc` is dead -- the request leaves and nothing returns, so
`curl` times out and exits non-zero:

```console runnable
$ docker exec v1 curl -fsS -o /dev/null -w 'code=%{http_code}\n' --max-time 3 http://xc/ ; echo "exit=$?"
curl: (28) Connection timed out after 3005 milliseconds
code=000
exit=28
$ docker exec v2 curl -fsS -o /dev/null -w 'code=%{http_code}\n' --max-time 3 http://xc/ ; echo "exit=$?"
curl: (28) Connection timed out after 3006 milliseconds
code=000
exit=28
```

From `v3`, at the same instant, `xc` is perfectly healthy:

```console runnable
$ docker exec v3 curl -fsS --max-time 3 http://xc/
x alive
```

And `xc` itself is sure it is fine -- its process is up and it serves its own request without trouble:

```console runnable
$ docker exec xc curl -fsS --max-time 3 http://localhost/
x alive
```

Sit with the four facts. `xc` is running and serving. `v3` agrees. `v1` and `v2` see a black hole.
Nobody is buggy; the network delivered some packets and dropped others, and each node built an honest
picture from the messages that reached it. The cluster cannot act on four pictures, so it takes the
vote: two of three say dead, that is a majority, and **the truth the system acts on is that `xc` is
dead** -- it stops routing to `xc`, fails its work over, and revokes anything `xc` was holding. That
`xc` feels alive, and is alive in the narrow sense that its process runs, does not enter into it. The
majority is the truth not because it is metaphysically correct but because it is the only verdict that
keeps the cluster from splitting into two realities that each act as though they are in charge.

Heal the cuts and `xc` rejoins on the terms the majority sets, not its own:

```console runnable
$ netsim reset
netsim: reset
$ docker exec v1 curl -fsS --max-time 3 http://xc/
x alive
```

## Assert on the capture, not on the race

Whether a given request fails *right now* depends on the exact instant it runs relative to the
partition, so a check that observed the votes live would race the network and grade at random. You
never assert on the live race. Each vote is captured to `/tmp/evidence.jsonl` with `cap` as it
happens, and the check asserts an **invariant** over the record with `assert-evidence`: at least two
voters saw `xc` as dead, while `xc`'s own view was alive. The record is stable even though the moment it
recorded was not.

```task
id: tm-majority-verdict
title: "The majority outvotes the node's own view"
goal: |
  The setup has built a network `quorum` with a healthy HTTP target `xc` and three voter containers
  `v1`, `v2`, `v3`, all reachable, plus `xc` able to serve its own `http://localhost/`.

  Reproduce the split where a majority declares `xc` dead while `xc` and one voter still see it alive,
  and capture every view.

  1. Cut `xc` away from `v1` and from `v2` with `netsim partition`, leaving `v3` untouched.
  2. From each voter, request `http://xc/` with a short timeout and capture the result as event `vote`
     with field `node=<name>` and `up=1` on success or `up=0` on failure.
  3. From `xc`, request `http://localhost/` and capture it as event `selfview` with `up=1` on success
     (`up=0` on failure).
  4. Heal everything with `netsim reset`.

  Each view is transient, so capture it with `cap` rather than leaving the checks to race the network.
hints:
  - "`netsim partition xc v1` then `netsim partition xc v2` cuts both majority voters while `v3` keeps `xc`."
  - "`docker exec v1 curl -fsS -o /dev/null --max-time 3 http://xc/ >/dev/null 2>&1 && cap vote node=v1 up=1 || cap vote node=v1 up=0` records whichever happened."
  - "`xc` serves itself: `docker exec xc curl -fsS -o /dev/null --max-time 3 http://localhost/ >/dev/null 2>&1 && cap selfview up=1 || cap selfview up=0`."
  - "`assert-evidence vote --where up=0 --min 2` asserts that at least two voters saw x as dead."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f xc v1 v2 v3 >/dev/null 2>&1 || true
  docker network rm quorum >/dev/null 2>&1 || true
  docker network create quorum >/dev/null
  docker run -d --name xc --network quorum --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo "x alive" > index.html && python3 -m http.server 80' >/dev/null
  docker run -d --name v1 --network quorum --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker run -d --name v2 --network quorum --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker run -d --name v3 --network quorum --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  wait-for --timeout 30 -- docker exec v3 curl -fsS http://xc/
checks:
  - name: "a majority of voters recorded x as dead"
    run: assert-evidence vote --where up=0 --min 2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "at least one voter still reached x"
    run: assert-evidence vote --where up=1 --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "x's own view was that it is alive"
    run: assert-evidence selfview --where up=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "x was never actually down -- it serves again now"
    run: docker exec v3 curl -fsS --max-time 3 http://xc/
    expect: x alive
    within: 15
solution: |
  netsim partition xc v1
  netsim partition xc v2
  docker exec v1 curl -fsS -o /dev/null --max-time 3 http://xc/ >/dev/null 2>&1 && cap vote node=v1 up=1 || cap vote node=v1 up=0
  docker exec v2 curl -fsS -o /dev/null --max-time 3 http://xc/ >/dev/null 2>&1 && cap vote node=v2 up=1 || cap vote node=v2 up=0
  docker exec v3 curl -fsS -o /dev/null --max-time 3 http://xc/ >/dev/null 2>&1 && cap vote node=v3 up=1 || cap vote node=v3 up=0
  docker exec xc  curl -fsS -o /dev/null --max-time 3 http://localhost/ >/dev/null 2>&1 && cap selfview up=1 || cap selfview up=0
  netsim reset
```

Clean up:

```console runnable
$ docker rm -f xc v1 v2 v3
xc
v1
v2
v3
$ docker network rm quorum
quorum
```

The majority rule is the hinge the rest of the course turns on. It is why the replication parts put a
primary behind an election rather than a self-declaration, why the consensus part asks a quorum to
agree a log entry before it counts as committed, and why the next two lessons in this module are
needed at all: a node that *was* in the majority a moment ago -- that legitimately held a lease -- can
be outvoted while it is paused and not notice, and then wake up and act on a truth that is no longer
true. The majority decides what is true; the problem is that a node can be slow to hear the verdict,
and that gap is where corruption gets in.

```quiz
id: tm-self-judge
question: "Why can a node not be trusted to judge whether it is up?"
options:
  - text: "Because 'up' for a distributed system means up-and-reachable-and-participating, which is a fact about the node's relationship to every other node, and the node sees only its own internals"
    correct: true
  - text: "Because a node's clock is unreliable, so it cannot timestamp its own health accurately"
    correct: false
  - text: "Because a healthy node is too busy serving traffic to run its own health check"
    correct: false
  - text: "Because a node can always be trusted about itself; it is only slow to report the result"
    correct: false
explain: "A node sees its CPU running, its logs green, its own health check passing -- none of which tells it whether anyone else can hear it. A one-way fault that drops its outbound packets leaves it certain it is healthy while every peer times out on it and is right to. The question the system must answer is about the node's relationship to the group, and the node is in the worst position to assess that, which is why the group decides instead."
```

```quiz
id: tm-why-majority
question: "Why does a quorum have to be a majority (more than half) and not just any agreed-on group?"
options:
  - text: "Because any two majorities of the same set must share at least one member, and that shared member cannot have voted for two conflicting decisions, so two conflicting decisions cannot both reach a majority"
    correct: true
  - text: "Because a majority is faster to assemble than a smaller quorum"
    correct: false
  - text: "Because a majority guarantees that every node is reachable at all times"
    correct: false
  - text: "Because the standard requires an odd number of votes"
    correct: false
explain: "Overlap is the whole mechanism. With a threshold above half, every pair of quorums collides in at least one node, and that node is the referee that cannot ratify two contradictory decisions. A threshold at or below half lets you form two disjoint groups that never share a member and can approve opposite outcomes -- split brain by construction. This is also why an even node count buys nothing over the odd number below it: six still need four and tolerate two failures, exactly like five."
```

```quiz
id: tm-two-truths
question: "A partition leaves `xc` serving requests to itself and to `v3`, while `v1` and `v2` time out and vote it dead. What is the correct reading?"
options:
  - text: "The majority verdict -- dead -- is the truth the system acts on; `xc` feeling alive and `v3` agreeing does not change that, because the only verdict that keeps the cluster from splitting into two realities is the one a majority holds"
    correct: true
  - text: "`xc` is authoritative about itself, so the cluster should treat it as alive and ignore `v1` and `v2`"
    correct: false
  - text: "The cluster is in an undefined state and must halt until every node agrees"
    correct: false
  - text: "`v1` and `v2` are misconfigured, since a running service cannot be unreachable"
    correct: false
explain: "All four views are honest -- the network delivered some packets and dropped others. But the system has to act as one, so it takes the vote: two of three say dead, which is a majority, and the cluster treats `xc` as dead, revoking its work and its leases. The majority is the truth not because it is metaphysically right but because it is the only choice that prevents two sides from each acting as though they are in charge. `xc` being alive in the narrow sense that its process runs is irrelevant to the decision."
```

```quiz
id: tm-capture
question: "Why does the task capture each vote with `cap` and assert with `assert-evidence --min 2` rather than having a check probe the voters live?"
options:
  - text: "The outcome of each probe depends on the exact instant it runs relative to the partition, so a live check would race the network and grade at random; capturing each vote makes a stable record to assert the majority invariant against"
    correct: true
  - text: "assert-evidence is the only command permitted inside a check"
    correct: false
  - text: "cap partitions the network, which the check relies on"
    correct: false
  - text: "Capturing is faster than probing, which keeps the check inside its time budget"
    correct: false
explain: "Whether a request fails right now is timing-dependent, so observing the votes live is a race that passes or fails on luck. The evidence contract separates the concerns: capture each transient view as one JSON line while it happens, then assert a stable invariant -- at least two voters saw up=0, x saw up=1 -- over the record, which does not move. `--min 2` encodes the majority directly: the check passes only when a majority of the three voters recorded the target as dead."
```
