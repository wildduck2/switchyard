---
id: causal-vs-linearizable
title: "Causal vs linearizable"
summary: "Linearizability gives you one copy and one total order consistent with real time, so every read sees the latest write and every client agrees on what happened. Causal consistency gives you only the happens-before order, so concurrent writes can be seen differently by different replicas and a read may miss a very recent write by an unrelated client. The thing causal gives up -- a single total order and real-time recency -- is exactly the thing that requires coordination, and coordination is what a partition can block. That is why causal consistency is the strongest model that stays available under a partition, while linearizability must refuse writes on the minority side. This lesson makes both halves concrete under one partition."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Explain what causal consistency gives up: no total order on concurrent writes and no real-time recency across unrelated clients"
  - "Explain what linearizability keeps: one copy, one total order consistent with real time"
  - "Show that linearizability must refuse writes on the minority side of a partition while causal consistency stays available"
  - "Place causal consistency as the strongest consistency model that remains available under a partition"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Linearizability versus causal consistency"
    url: https://dataintensive.net/
  - title: "Highly Available Transactions: Virtues and Limitations (Bailis, Davidson, Fekete, Ghodsi, Hellerstein, Stoica, 2014)"
    url: https://www.vldb.org/pvldb/vol7/p181-bailis.pdf
resources:
  - title: "Jepsen -- Consistency models"
    url: https://jepsen.io/consistency
    kind: reference
    note: "The lattice that places causal below linearizable and marks which models are available under a partition."
---

You now have two models side by side. Linearizability, from the previous module, is the strong one:
it behaves as if there were a single copy of the data and every operation took effect at one instant
between its call and its return, so all operations fall into one total order that respects real time.
Causal consistency, from the last lesson, is the cheaper one: it enforces only happens-before and
leaves concurrent operations unordered. This lesson is about the exact difference between them -- what
causal surrenders, what linearizable keeps, and why the surrender is what buys causal its one great
virtue, staying up when the network splits.

## What causal gives up

Two things, and they are the same thing seen from two angles.

**No total order on concurrent writes.** If two clients write the same key concurrently -- neither
having seen the other's write -- causal consistency does not decide which one wins. Different replicas
may apply them in different orders, and the model is satisfied either way. The two writes simply
coexist as concurrent versions, and something *outside* the consistency model -- a conflict
resolution rule like last-write-wins, or a merge, or handing both versions to the application -- has
to collapse them. Linearizability, by contrast, forces exactly one order: one of the two writes is
first, everyone agrees which, and the second overwrites it. There is never a pair of concurrent
versions to reconcile, because there is no concurrency, only a single timeline.

**No real-time recency.** Under linearizability, if client A finishes a write and then client B begins
a read -- even with no message passing between them, even on the far side of the world -- B is
guaranteed to see A's write, because the write took effect at a real instant before the read began.
Causal consistency makes no such promise. If A's write and B's read are not causally related -- B
never heard from A, directly or through a chain -- then B may read a value from before A's write, and
that is allowed. Causal consistency only orders what is causally connected; a write you have no causal
link to is, as far as your reads are concerned, allowed to not exist yet.

```mermaid
flowchart TB
  subgraph Linearizable
    L["one copy, one total order<br/>respecting real time"] --> L1["every read sees the latest write"]
    L --> L2["concurrent writes: one wins, all agree"]
  end
  subgraph Causal
    C["happens-before order only"] --> C1["a read may miss a recent,<br/>causally-unrelated write"]
    C --> C2["concurrent writes: both kept,<br/>replicas may disagree on order"]
  end
```

Those are real losses. A linearizable store is one you can reason about as a single variable; a
causal store is one where "the current value" is not always a well-defined notion, and you must plan
for concurrent versions and slightly stale reads. The question is what you get in return.

## What the surrender buys: availability under a partition

Here is the deep reason the two models differ in availability, and it comes straight from
happens-before. The thing linearizability adds over causal consistency is a **total order that
respects real time**. Building that order means breaking the ties that happens-before leaves open:
for every pair of concurrent operations, someone must decide which comes first, and everyone must
agree on that decision. Agreement across nodes is coordination, and coordination means a round trip
to a quorum. When the network partitions, a node on the minority side cannot reach a quorum, so it
cannot get its tie broken, so -- to avoid two sides inventing two conflicting orders -- it must
**refuse to serve**. That is the CAP theorem in one sentence: a linearizable system under a partition
has to give up availability on the minority side.

Causal consistency never asks for that agreement. It orders only causally-related operations, and
causal order is carried *with the data* as dependencies -- no quorum, no tie-breaking, no round trip.
So a partitioned node can keep accepting reads and writes using only what it already has, and
reconcile with the other side later when the partition heals. It stays available.

This is not merely "causal happens to be available." It is the strongest it could possibly be:
**causal consistency is the strongest consistency model that can remain available under a network
partition.** Anything stronger -- anything that constrains the order of concurrent or
causally-unrelated operations -- requires coordination and therefore must sometimes refuse service.
Causal sits exactly on the line.

```mermaid
flowchart LR
  S["strength"] --> LIN["linearizable<br/>total + real-time order"]
  LIN --> CAU["causal<br/>happens-before order"]
  CAU --> EVE["eventual<br/>convergence only"]
  LIN -. "needs coordination:<br/>UNAVAILABLE under partition" .-> X[" "]
  CAU -. "no coordination:<br/>AVAILABLE under partition" .-> Y[" "]
  EVE -. "available, but<br/>permits causality violations" .-> Z[" "]
```

## See both under one partition

Make the contrast concrete with a three-node cluster and one partition. Nodes `r1`, `r2`, `r3` sit on
a network; a partition isolates `r1` from both `r2` and `r3`, so `r1` is a minority of one and
`{r2, r3}` is a majority of two. This lesson's sandbox adds `netsim`.

```console runnable
$ docker network create cvl
643b055907a0a16a523d9103ae25432b222ed84ff2588c01023f018ae73b47ef
$ for n in r1 r2 r3; do \
    docker run -d --name $n --network cvl --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
      sh -c "echo \"$n up\" > index.html && python3 -m http.server 80"; \
  done
7b96148a343f33def307a7d987f12b91beb698a7122d6772266995f25bc4874a
8eacd84d736d548699ee7e8143858eb127a131bbb2d9a3f7ae92daa7ba0076d6
e9583c8d4c57b9ad41606f68de5990455e94abe5d7909985c997607d2a9bbd5f
$ wait-for --timeout 30 -- docker exec r1 curl -fsS http://r2/
$ wait-for --timeout 30 -- docker exec r1 curl -fsS http://r3/
```

Model each store as its write rule, which is all that differs between them:

- A **linearizable** write must reach a majority (two of the three nodes, counting itself) before it
  can commit, so that every committed write passes through a node that any later write's quorum also
  touches. A node checks this by counting how many nodes it can reach.
- A **causal** write commits locally with no coordination at all; the node writes its own copy and
  moves on.

Partition `r1` off from the majority:

```console runnable
$ netsim partition r1 r2
netsim: partitioned r1<->r2
$ netsim partition r1 r3
netsim: partitioned r1<->r3
```

Attempt a linearizable write on the minority node `r1`. It needs to reach a majority; it can reach
only itself, so it must refuse -- the minority side is **unavailable** to linearizable writes:

```console runnable
$ R2=0; R3=0
$ docker exec r1 curl -fsS --max-time 3 -o /dev/null http://r2/ 2>/dev/null && R2=1
$ docker exec r1 curl -fsS --max-time 3 -o /dev/null http://r3/ 2>/dev/null && R3=1
$ echo "reachable (incl self): $((1 + R2 + R3)) -- majority needs 2"
reachable (incl self): 1 -- majority needs 2
```

The same linearizable write on the majority side `r2` can reach `r3`, forms its quorum of two, and
commits -- the majority side stays **available**:

```console runnable
$ P1=0; P3=0
$ docker exec r2 curl -fsS --max-time 3 -o /dev/null http://r1/ 2>/dev/null && P1=1
$ docker exec r2 curl -fsS --max-time 3 -o /dev/null http://r3/ 2>/dev/null && P3=1
$ docker exec r2 sh -c 'echo B > /store_x'
$ echo "reachable (incl self): $((1 + P1 + P3)) -- commits B"
reachable (incl self): 2 -- commits B
```

Now the causal write on the very same isolated node `r1`. No quorum, no round trip -- it writes
locally and succeeds. The minority side is **available** to causal writes:

```console runnable
$ docker exec r1 sh -c 'echo A > /store_x'
$ echo "r1 committed A locally, with no coordination"
r1 committed A locally, with no coordination
```

Heal the partition and look at the price. `r1` holds `A`, `r2` holds `B`, and the two writes were
concurrent -- neither node saw the other's. Causal consistency kept both nodes available, and the bill
is a key with two concurrent values and no built-in winner:

```console runnable
$ netsim reset
netsim: reset
$ echo "r1 has $(docker exec r1 cat /store_x), r2 has $(docker exec r2 cat /store_x) -- concurrent, must be reconciled"
r1 has A, r2 has B -- concurrent, must be reconciled
```

That is the whole trade in one run. Linearizability refused the minority write to protect its single
timeline; causal accepted it and now owes a conflict resolution. Which you want depends entirely on
the operation: a bank balance wants the refusal, a shopping cart or a "like" counter wants the
availability and can merge later.

## Assert on the capture, not on the race

Each node's reachability during the partition is transient, so capture each outcome with `cap` and
assert the invariants with `assert-evidence`: the linearizable minority write was refused, the
linearizable majority write committed, the causal minority write committed, and after the heal the
key holds two concurrent values. The record is stable even though the partitioned moment was not.

```task
id: cvl-availability-trade
title: "The minority write: refused, then accepted"
goal: |
  The setup has built a network `cvl` with three reachable nodes `r1`, `r2`, `r3`, each serving a
  small page over HTTP and able to hold a local value at `/store_x`.

  Reproduce the availability trade under one partition.

  1. Partition `r1` from `r2` and from `r3`, so `r1` is a minority of one and `{r2, r3}` is a majority.
  2. Linearizable write on the minority `r1`: it commits only if it can reach a majority (itself plus
     at least one peer, so two of three). Count reachable nodes and capture event `lin_minority` with
     `ok=1` if a majority is reachable, else `ok=0`.
  3. Linearizable write on the majority `r2`: same majority rule. Count, write `B` to `r2`'s
     `/store_x`, and capture event `lin_majority` with `ok=1`/`ok=0`.
  4. Causal write on the minority `r1`: no coordination -- write `A` to `r1`'s `/store_x` and capture
     event `causal_minority` with `ok=1`.
  5. Heal with `netsim reset`. Read both stores; capture event `converge` with `concurrent=1` if
     `r1` and `r2` hold different values (a concurrent pair), else `concurrent=0`.

  Reachability during the partition is transient, so capture each outcome with `cap` rather than
  racing the checks against the live network.
hints:
  - "`netsim partition r1 r2` then `netsim partition r1 r3` isolates r1; r2 and r3 stay connected to each other."
  - "Count reachable peers: `docker exec r1 curl -fsS --max-time 3 -o /dev/null http://r2/ 2>/dev/null && R2=1`; the majority count is `1 + R2 + R3`."
  - "`[ \"$((1 + R2 + R3))\" -ge 2 ] && OK=1 || OK=0` encodes the majority rule."
  - "A causal write is just `docker exec r1 sh -c 'echo A > /store_x'`; it always succeeds."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f r1 r2 r3 >/dev/null 2>&1 || true
  docker network rm cvl >/dev/null 2>&1 || true
  docker network create cvl >/dev/null
  for n in r1 r2 r3; do
    docker run -d --name $n --network cvl --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
      sh -c "echo \"$n up\" > index.html && python3 -m http.server 80" >/dev/null
  done
  wait-for --timeout 30 -- docker exec r1 curl -fsS http://r2/
  wait-for --timeout 30 -- docker exec r1 curl -fsS http://r3/
checks:
  - name: "Linearizable write on the isolated minority was refused (unavailable)"
    run: assert-evidence lin_minority --where ok=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "Linearizable write on the majority side committed (available)"
    run: assert-evidence lin_majority --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "Causal write on the same isolated node committed (available)"
    run: assert-evidence causal_minority --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The price: after healing, the key holds two concurrent values"
    run: assert-evidence converge --where concurrent=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The cluster is whole again -- r1 reaches r2"
    run: docker exec r1 curl -fsS --max-time 3 http://r2/
    expect: "r2 up"
    within: 15
solution: |
  netsim partition r1 r2
  netsim partition r1 r3
  R2=0; R3=0
  docker exec r1 curl -fsS --max-time 3 -o /dev/null http://r2/ 2>/dev/null && R2=1
  docker exec r1 curl -fsS --max-time 3 -o /dev/null http://r3/ 2>/dev/null && R3=1
  [ "$((1 + R2 + R3))" -ge 2 ] && OK=1 || OK=0
  cap lin_minority ok=$OK
  P1=0; P3=0
  docker exec r2 curl -fsS --max-time 3 -o /dev/null http://r1/ 2>/dev/null && P1=1
  docker exec r2 curl -fsS --max-time 3 -o /dev/null http://r3/ 2>/dev/null && P3=1
  [ "$((1 + P1 + P3))" -ge 2 ] && OK=1 || OK=0
  docker exec r2 sh -c 'echo B > /store_x'
  cap lin_majority ok=$OK
  docker exec r1 sh -c 'echo A > /store_x'
  cap causal_minority ok=1
  netsim reset
  A=$(docker exec r1 cat /store_x 2>/dev/null)
  B=$(docker exec r2 cat /store_x 2>/dev/null)
  [ "$A" != "$B" ] && CONC=1 || CONC=0
  cap converge concurrent=$CONC
```

Clean up:

```console runnable
$ docker rm -f r1 r2 r3
r1
r2
r3
$ docker network rm cvl
cvl
```

That is the spine of the whole consistency-and-consensus part. Linearizability is the model you reach
for when correctness depends on a single agreed value and you can afford to be unavailable during a
partition; causal consistency is the model you reach for when you must stay up and can tolerate
concurrent versions and slightly stale reads. Everything stronger than causal costs coordination and
therefore availability, and everything weaker than causal lets effects outrun their causes. Causal is
the exact top of what a partition allows, which is why so many wide-area systems aim at it. The next
module asks what quorums actually guarantee -- the R + W > N rule the linearizable side leaned on here
-- and where even a quorum returns a value you did not expect.

```quiz
id: cvl-gives-up
question: "What does causal consistency give up compared with linearizability?"
options:
  - text: "A total order on concurrent writes (replicas may order them differently, so concurrent versions must be reconciled) and real-time recency (a read may miss a recent write by a causally-unrelated client)"
    correct: true
  - text: "The guarantee that causally-related writes appear in order, which linearizability keeps"
    correct: false
  - text: "Durability -- causal stores can lose committed writes, linearizable ones cannot"
    correct: false
  - text: "Nothing of substance; the two models are observably identical"
    correct: false
explain: "Causal consistency enforces happens-before and nothing more, so it surrenders exactly the two things that go beyond happens-before: a single agreed order for concurrent writes, and the real-time guarantee that a read sees any write that finished before it began. Both stem from the same root -- causal does not order operations that are not causally connected. It does not give up causal ordering itself (that is the part it keeps), and consistency models are orthogonal to durability. The two models are very much not identical: the differences are precisely the concurrent-version reconciliation and the possibly-stale read."
```

```quiz
id: cvl-why-available
question: "Why can causal consistency stay available under a partition when linearizability cannot?"
options:
  - text: "Linearizability needs a total real-time order, which means breaking ties between concurrent operations by agreement -- coordination a minority node cannot get during a partition, so it must refuse; causal carries order as dependencies with the data and needs no agreement, so a partitioned node keeps serving"
    correct: true
  - text: "Causal consistency replicates faster, so partitions heal before any node notices"
    correct: false
  - text: "Linearizable systems crash during partitions, while causal ones are written more defensively"
    correct: false
  - text: "Causal consistency uses synchronous replication and linearizability uses asynchronous"
    correct: false
explain: "The dividing line is coordination. A total real-time order forces every pair of concurrent operations into an agreed sequence, and agreement is a round trip to a quorum the minority side cannot reach when partitioned, so a linearizable system must give up availability there (CAP). Causal consistency only orders causally-related operations, and that order travels with the data as dependencies -- no quorum, no tie-breaking -- so a partitioned node serves reads and writes from what it already has and reconciles after the heal. It is about coordination, not replication speed, defensiveness, or sync-versus-async."
```

```quiz
id: cvl-strongest-available
question: "In what precise sense is causal consistency 'the strongest model available under a partition'?"
options:
  - text: "Any model stronger than causal constrains the order of concurrent or causally-unrelated operations, which requires coordination and therefore forces unavailability during a partition; causal is the strongest model that avoids that coordination, so it sits exactly on the availability line"
    correct: true
  - text: "It is the fastest model, so it is the strongest you can afford to run"
    correct: false
  - text: "It is the only model that works at all during a partition; every other model fails entirely"
    correct: false
  - text: "It is strongest because it provides real-time recency without coordination"
    correct: false
explain: "Strength here is about how much ordering a model imposes. Everything above causal -- linearizability, sequential consistency, total-order broadcast -- pins down the order of operations that happens-before leaves free, and pinning them down needs agreement that a partition can block, so those models must sometimes refuse. Causal imposes only the happens-before order, which needs no agreement, so it stays available. It is not merely fast, and weaker models (eventual) are available too -- but they permit causality violations. Causal is the strongest that is both available and free of those violations, which is why it is described as sitting on the line. It explicitly does not provide real-time recency."
```

```quiz
id: cvl-capture
question: "Why capture each node's outcome with `cap` and assert with `assert-evidence` rather than reading the live cluster inside the checks?"
options:
  - text: "Reachability during the partition is timing-dependent, so a live check would race the network and grade at random; capturing each write's outcome makes a stable record to assert the availability invariants against"
    correct: true
  - text: "assert-evidence is the only command allowed to run during a partition"
    correct: false
  - text: "cap heals the partition, which the checks require"
    correct: false
  - text: "Reading the live cluster would commit extra writes and change the result"
    correct: false
explain: "Whether a given node can reach a majority right now depends on the exact moment relative to the partition and heal, so observing it live is a race. The evidence contract captures each outcome -- minority linearizable write refused, majority write committed, minority causal write committed, two concurrent values after the heal -- as a JSON line while it happens, then asserts the stable invariants over the record. The one check safe to run live is the final liveness probe, because the cluster has settled by then. cap records; it does not alter the network, and the assertions are reads of the record, not of the race."
```
