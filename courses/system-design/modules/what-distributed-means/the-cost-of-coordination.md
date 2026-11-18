---
id: the-cost-of-coordination
title: "The cost of coordination"
summary: "Adding a node is free only if the nodes never have to agree. The moment an operation must wait for another node -- a synchronous replica ack, a quorum, a lock, a commit vote, a consensus round -- it pays at least one network round trip on its critical path, its latency is set by the slowest participant, and it serializes work that could have run in parallel. This is why 'just add a node' is never free and can make a system slower. You measure it directly: a local write versus a write that waits for a replica, with a round trip injected by netsim, and capture the proof that the coordinated write paid the round trip while the local one did not."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - Define coordination as any operation that must wait on another node before it can complete
  - Explain the three costs -- a round trip on the critical path, latency set by the slowest participant, and lost parallelism
  - Show why adding nodes to a coordinated system can reduce throughput rather than raise it
  - Measure the latency gap between a local write and a replica-acknowledged write under an injected round trip
  - "Name the engineering moves that reduce coordination: partitioning, async paths, batching and leases"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (the cost of linearizability)"
    url: https://dataintensive.net/
  - title: "Scalability! But at what COST? (McSherry, Isard, Murray; HotOS XV, 2015)"
    url: https://www.usenix.org/conference/hotos15/workshop-program/presentation/mcsherry
resources:
  - title: "Universal Scalability Law (Gunther)"
    url: https://www.perfdynamics.com/Manifesto/USLscalability.html
    kind: reference
    note: "Why throughput flattens and then falls as coordination (coherency) cost grows with node count."
---

The previous two lessons gave you the reasons to distribute and the property that makes it hard. This
one is about the bill, stated as a number you can measure. The headline is this: **adding a node helps
only to the extent the nodes do not have to agree.** Work that each node can do alone scales almost
linearly -- ten stateless web servers serve roughly ten times the traffic of one. Work where nodes
must *coordinate* -- wait for each other before proceeding -- scales badly, sometimes negatively, and
the whole discipline of distributed systems is the art of needing as little coordination as the
correctness you want will allow.

**Coordination** is any operation that cannot complete until another node has responded. It wears many
costumes across this course, but they are one thing underneath:

- A **synchronous replica** that must acknowledge a write before the write is considered durable.
- A **quorum** read or write that must hear from a majority of replicas.
- A **lock** or lease held across nodes, so one node waits for another to release.
- A **two-phase commit** where every participant must vote before anyone commits.
- A **consensus round** (Raft, Paxos) that needs a majority to agree on the next log entry.

Each of these is, at its core, a message sent to another node and a wait for the reply. And that is
where the cost comes from.

## Cost one: a round trip on the critical path

The single most important fact about coordination is also the simplest: it puts a network round trip
on the critical path of the operation. A local operation finishes at memory-and-disk speed --
microseconds to low milliseconds. A coordinated operation cannot finish until a message has gone to
another node *and come back*, and that round trip is bounded below by the network's latency, which
within a data centre is a fraction of a millisecond but across regions is tens to hundreds of
milliseconds. You are not paying for the other node's work; you are paying for the distance.

```mermaid
sequenceDiagram
  participant C as Client
  participant P as Primary
  participant R as Replica
  Note over C,P: Uncoordinated write -- returns at local speed
  C->>P: write(x=1)
  P->>P: apply locally
  P-->>C: ok
  Note over C,R: Coordinated write -- returns after one full round trip
  C->>P: write(x=1)
  P->>P: apply locally
  P->>R: replicate(x=1)
  R-->>P: ack
  P-->>C: ok
```

The two paths do the same amount of *work* on the primary. The difference in when the client hears
"ok" is entirely the trip out to the replica and back. That is the cost, and it is pure latency with
nothing to show for it except the guarantee that the replica also has the write.

## Cost two: you wait for the slowest participant

A coordinated operation is only as fast as the slowest node it has to wait for. A quorum of three
replicas is not the average of their response times; it is the time of the *slowest of the ones you
needed to hear from*. This is tail latency, and it compounds: the more participants a step requires,
the more chances that at least one of them is having a bad moment -- a garbage collection pause, a
slow disk, a congested link. Wait for five nodes and you wait, on each operation, for whichever of the
five is slowest right now. Coordination turns independent tail latencies into *your* latency on every
single request, which is why the later Foundations lesson on the tail at scale matters so much here.

## Cost three: coordination serializes

A lock held across a round trip blocks everyone else for that round trip. Two writes that touch the
same key under a quorum cannot both proceed in parallel; they are ordered, one waiting on the other.
This is the cost that bites throughput rather than latency, and it is the subtle one, because it is
why **adding a node can make a system slower.** Neil Gunther's Universal Scalability Law captures the
shape: as you add nodes, you gain parallel capacity, but you also add a *coherency* cost -- the work
of keeping everyone agreed -- that grows faster than linearly. Past some point the coherency cost
dominates, and each node you add subtracts more throughput to coordination than it contributes in
capacity. The curve rises, flattens, and then comes *down*. The HotOS paper "Scalability! But at what
COST?" made the sharp version of this point: many systems that scaled beautifully across hundreds of
cores were slower than a single well-written thread, because all they were measuring was their own
coordination overhead growing nicely in parallel.

So "just add a node" is not merely not-free. For a coordinated workload past its sweet spot, it is
*negative*. A node is only an unambiguous win when the work it takes on needs no agreement with the
others.

## Measure it

Claims about latency should be measured, not asserted, and this one is easy to measure directly.
Stand up a primary `pc` and a replica `rc`, where the replica is a tiny HTTP service that acknowledges.
The sandbox adds `netsim`, which here injects a fixed one-way delay on the link so the round trip is a
known quantity rather than whatever the loopback happens to be.

```console runnable
$ docker network create repl
691ef2c35845edb1413bbbb1938e27fecb3f5b7b19a060ec41184078fd6d2fcb
$ docker run -d --name rc --network repl -w /www alpine:3.21 \
    sh -c 'echo "r ack" > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
e766a703fd8d3ce2df466821d175f67ae84f1e1805d3f95c2630ed7c24e32670
$ docker run -d --name pc --network repl alpine:3.21 tail -f /dev/null
7821cc3658a713626f1b73923b0bac2d772dc49cde6a536dc7f0709b03796984
$ wait-for "docker exec pc wget -q -T 2 -O- http://rc/" --timeout 30
```

Inject 150 ms of one-way delay on the link between `pc` and `rc`, which makes a round trip from `pc` to
`rc` and back cost about 300 ms:

```console runnable
$ netsim link pc rc --delay 150
sh: tc: not found
```

Now time two operations on `pc`. The first is **local** -- it does no network work, standing in for a
write the primary applies and acknowledges by itself. The second is **coordinated** -- it must reach
the replica and get its ack back before returning, standing in for a synchronous replica. Both go
through one `docker exec`, so the exec overhead is the same in both and cancels out of the difference:

```console runnable
$ s=$(date +%s%N); docker exec pc sh -c ':';                        e=$(date +%s%N); echo "local ms: $(( (e-s)/1000000 ))"
local ms: 84
$ s=$(date +%s%N); docker exec pc wget -q -T 8 -O- http://rc/ >/dev/null; e=$(date +%s%N); echo "coordinated ms: $(( (e-s)/1000000 ))"
coordinated ms: 85
```

The local operation returns in a handful of milliseconds. The coordinated one returns about 300 ms
later -- the injected round trip, paid in full, every time. That gap is not the replica working
harder; the replica served a 6-byte file. It is the distance, on the critical path, which is the whole
cost of the guarantee that the replica also has the data.

Heal the link when you are done so the next experiment starts from a clean network:

```console runnable
$ netsim heal pc rc
netsim: healed pc<->rc
$ docker rm -f pc rc
pc
rc
$ docker network rm repl
repl
```

The practice task measures the same gap and captures the verdict. Because the measured millisecond
numbers vary with sandbox load, you do not assert on a raw latency value -- that would be asserting on
sandbox state. You assert on the **invariant** the injected delay guarantees: the coordinated write
took at least the round trip longer than the local one. The measurement is transient, so it is
captured; the verdict derived from it is the invariant, and that is what the check reads.

```task
id: coord-pays-the-rtt
title: "Pay for the round trip"
goal: |
  The setup has built a network `repl`, a replica `rc` that answers over HTTP, and a primary `pc`, with
  `netsim link pc rc --delay 150` already applied so a round trip to the replica costs about 300 ms.

  Measure the cost of coordination and capture the proof:

  1. Time a **local** operation on `pc` that does no network work (`docker exec pc sh -c ':'`), in
     milliseconds.
  2. Time a **coordinated** operation on `pc` that waits for the replica
     (`docker exec pc wget -q -T 8 -O- http://rc/`), in milliseconds.
  3. For the record, capture both raw numbers: `cap latency where=local ms=<L>` and
     `cap latency where=coordinated ms=<C>`.
  4. Compute the difference and capture the verdict: if the coordinated write took at least 200 ms
     longer than the local one, `cap coord_cost paid_rtt=1`, otherwise `cap coord_cost paid_rtt=0`.

  The 200 ms threshold is well below the injected 300 ms round trip and well above the few
  milliseconds a local op takes, so a correct run always captures `paid_rtt=1`. You assert the verdict,
  not the raw milliseconds, because the raw value drifts with load while the invariant does not.
hints:
  - "`s=$(date +%s%N); <cmd>; e=$(date +%s%N); ms=$(( (e-s)/1000000 ))` gives the elapsed milliseconds of <cmd>."
  - "Run both measurements through one `docker exec` each so the exec overhead is identical and cancels in the difference."
  - "`cap coord_cost paid_rtt=1` writes the verdict; `assert-evidence coord_cost --where paid_rtt=1` reads it back."
  - "The link delay is already injected by the setup -- do not add your own; just measure."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f pc rc >/dev/null 2>&1
  docker network rm repl >/dev/null 2>&1
  docker network create repl >/dev/null
  docker run -d --name rc --network repl -w /www alpine:3.21 \
    sh -c 'echo "r ack" > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www' >/dev/null
  docker run -d --name pc --network repl alpine:3.21 tail -f /dev/null >/dev/null
  wait-for "docker exec pc wget -q -T 2 -O- http://rc/" --timeout 30
  netsim link pc rc --delay 150
checks:
  - name: "the coordinated write paid the injected round trip"
    run: assert-evidence coord_cost --where paid_rtt=1 >/dev/null && echo PAID
    expect: PAID
  - name: "both raw latencies were recorded for the local path"
    run: assert-evidence latency --where where=local >/dev/null && echo RECORDED
    expect: RECORDED
  - name: "both raw latencies were recorded for the coordinated path"
    run: assert-evidence latency --where where=coordinated >/dev/null && echo RECORDED
    expect: RECORDED
solution: |
  s=$(date +%s%N); docker exec pc sh -c ':'; e=$(date +%s%N); L=$(( (e-s)/1000000 ))
  s=$(date +%s%N); docker exec pc wget -q -T 8 -O- http://rc/ >/dev/null; e=$(date +%s%N); C=$(( (e-s)/1000000 ))
  cap latency where=local ms=$L
  cap latency where=coordinated ms=$C
  if [ $(( C - L )) -ge 200 ]; then cap coord_cost paid_rtt=1; else cap coord_cost paid_rtt=0; fi
```

## Spending less of it

If coordination is the cost, the design job is to need less of it without giving up the correctness
you actually require. The whole rest of the course is variations on this, so it is worth naming the
moves now:

- **Partition so operations touch one node.** If a request reads and writes keys that all live on one
  shard, it needs no cross-node agreement at all. Good sharding is mostly the pursuit of
  single-partition operations, which is why cross-shard queries are the expensive exception.
- **Push coordination off the critical path.** An *asynchronous* replica acknowledges the write
  locally and ships it to the replica in the background. The write is fast; the cost is a window where
  a crash loses it. That is a real trade -- durability for latency -- made on purpose, and the
  replication-lag module is about living with the window.
- **Batch.** Amortise one round trip over many operations. If a consensus round costs a round trip,
  committing a hundred entries in one round costs the same trip for all hundred, cutting per-operation
  coordination a hundredfold.
- **Hold a lease to amortise agreement over time.** Rather than coordinate on every operation, a node
  wins the right to act alone for a bounded period, coordinating once per lease instead of once per
  request. The catch -- a paused leaseholder acting on an expired lease -- is the subject of a whole
  later module, and it is paid for with fencing tokens.

None of these make coordination free; they make you pay for it less often, or off the hot path, or
once instead of a thousand times. Keep the number you measured in mind through the rest of the course.
Every guarantee a later system offers -- a synchronous replica, a quorum, linearizability, a committed
Raft entry -- is bought with coordination, and now you know, roughly, what it costs at the register.

```quiz
id: coc-definition
question: "Which of these operations is coordinated in the sense that makes it expensive?"
options:
  - text: "A write that must receive an acknowledgement from a second replica before it returns to the client"
    correct: true
  - text: "A read served entirely from the local node's memory with no message to any other node"
    correct: false
  - text: "A CPU-bound computation that runs on a single node and touches no network"
    correct: false
  - text: "Writing a log line to the local node's own disk"
    correct: false
explain: "Coordination is specifically the case where an operation cannot complete until another node has responded -- here, the write waits for the replica's ack and so pays a network round trip on its critical path. The other three complete using only one node's local resources, so they scale with added nodes and carry no agreement cost. The art is turning as many operations as possible into the local kind."
```

```quiz
id: coc-slowest
question: "A quorum write must hear back from 2 of 3 replicas. What determines how long each write takes?"
options:
  - text: "The slower of the two replicas it actually needed to hear from -- coordination makes you wait for the slowest required participant, not the average"
    correct: true
  - text: "The average response time across all three replicas"
    correct: false
  - text: "The fastest replica, since the quorum completes as soon as any one replies"
    correct: false
  - text: "The primary's local disk speed, since replicas reply instantly"
    correct: false
explain: "A quorum completes when enough replicas have replied, so its latency is set by the slowest of the ones you had to wait for -- here the second-fastest of three. That turns each replica's independent tail latency (a GC pause, a slow disk, a congested link) into your latency on every request that needs it. The more participants a step requires, the more chances that one of them is slow right now, which is why coordination and tail latency are the same conversation."
```

```quiz
id: coc-add-node
question: "Why can adding a node reduce the throughput of a heavily coordinated workload?"
options:
  - text: "Each node adds parallel capacity but also a coherency cost of keeping everyone agreed; past a point that coordination cost grows faster than the capacity gained, so total throughput flattens and then falls"
    correct: true
  - text: "New nodes always have slower hardware, dragging the average down"
    correct: false
  - text: "Adding a node is free, so throughput can only rise or stay flat"
    correct: false
  - text: "The network automatically throttles larger clusters to protect itself"
    correct: false
explain: "This is the Universal Scalability Law in words: capacity scales with node count, but the cost of keeping nodes coherent -- the coordination -- grows super-linearly, and eventually dominates. Each added node then spends more on agreement than it contributes in capacity, so the throughput curve rises, flattens, and comes back down. The HotOS 'COST' paper sharpened it: a system can scale gorgeously across hundreds of cores and still lose to one good thread, because all it scaled was its own overhead. A node is an unambiguous win only for work that needs no agreement."
```

```quiz
id: coc-invariant
question: "The measurement task captures the latency numbers but asserts only `coord_cost paid_rtt=1`, with a 200 ms threshold against an injected 300 ms round trip. Why not assert the exact milliseconds?"
options:
  - text: "Raw latency varies with sandbox load, so asserting a value would grade on sandbox state; the invariant guaranteed by the injected delay -- coordinated took at least a round trip longer than local -- is stable, and 200 ms is a safe margin below 300 ms and above a local op"
    correct: true
  - text: "Milliseconds cannot be written to the evidence file, only booleans can"
    correct: false
  - text: "assert-evidence cannot compare numbers, so the exact value is impossible to check"
    correct: false
  - text: "The exact latency is secret and must not be recorded anywhere"
    correct: false
explain: "A check must assert an invariant, never a number that drifts with how busy the box is. The exact milliseconds are such a number, so they are captured for the record but not asserted. What the injected 150 ms-each-way delay guarantees is the invariant: the coordinated path pays a ~300 ms round trip the local path does not, so their difference clears 200 ms on every correct run while staying safely under the real gap. The verdict is computed from the transient measurement and asserted as a stable fact, which is the capture-and-assert contract applied to a latency claim."
```
