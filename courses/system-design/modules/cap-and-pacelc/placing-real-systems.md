---
id: placing-real-systems
title: "Placing real systems"
summary: "CAP and PACELC are only useful if you can put a real system on them and say why. This lesson does that for the three archetypes the rest of the course keeps meeting: a single-leader relational database like Postgres, a Dynamo-style leaderless store like Cassandra, and a consensus store like etcd or Spanner. Each gets a two-part PACELC address and a defense grounded in how it actually behaves, not in its marketing. The empirical spine is a three-node quorum write under a partition: the majority side commits while the isolated minority refuses, which is the defining CP behavior of a consensus store, measured rather than asserted. The lesson closes on the honest caveat the slogans hide -- placement is per-configuration and per-operation, so 'is X CP or AP' almost always answers 'it depends which knob and which request.'"
minutes: 36
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Place a single-leader relational database on CAP and PACELC and defend it as PC/EC or PC/EL depending on its replication mode"
  - "Place a Dynamo-style leaderless store as PA/EL and defend it from the always-writeable design goal"
  - "Place a consensus store as PC/EC and defend it from majority-quorum behavior, with Spanner as the globally-distributed case"
  - "Demonstrate the consensus store's CP behavior empirically: a majority-side quorum write commits while the isolated minority refuses"
  - "Explain why a single CAP/PACELC label per system is a simplification, since the choice is per-configuration and per-operation"
sources:
  - title: "Consistency Tradeoffs in Modern Distributed Database System Design (Abadi, 2012)"
    url: https://www.cs.umd.edu/~abadi/papers/abadi-pacelc.pdf
  - title: "Dynamo: Amazon's Highly Available Key-value Store (DeCandia et al., 2007)"
    url: https://www.allthingsdistributed.com/files/amazon-dynamo-sosp2007.pdf
  - title: "Designing Data-Intensive Applications, 2nd edition -- Consistency and Consensus"
    url: https://dataintensive.net/
resources:
  - title: "Spanner, TrueTime and the CAP Theorem (Brewer, 2017)"
    url: https://research.google/pubs/spanner-truetime-and-the-cap-theorem/
    kind: article
    note: "Why Spanner is formally CP yet delivers both C and A in practice, because Google's network partitions so rarely."
  - title: "PostgreSQL High Availability, Load Balancing, and Replication"
    url: https://www.postgresql.org/docs/18/high-availability.html
    kind: docs
---

A classification is worth exactly as much as your ability to defend a placement and have it survive
questioning. "Cassandra is AP" is a fine sentence to put on a slide and a poor one to design with,
because the person who hears it will assume things that are not true -- that Cassandra can never give
a consistent read, or that Postgres, being "CP", stays up through anything. The goal of this lesson
is to place the three archetypes you will meet for the rest of the course precisely enough that the
placement tells you something actionable, and then to admit exactly where the single label breaks
down. We will measure the one placement people most often get wrong -- that a consensus store stays
available on the minority side of a partition; it does not, by design -- and reason carefully about
the other two.

The three archetypes, with the systems that stand in for them:

```mermaid
flowchart TB
  subgraph "Single-leader RDBMS (Postgres)"
    L["one leader takes writes<br/>replicas follow"]
  end
  subgraph "Leaderless / Dynamo (Cassandra, Riak)"
    D["any replica takes writes<br/>reconcile later"]
  end
  subgraph "Consensus store (etcd, ZooKeeper, Spanner)"
    C["majority quorum commits<br/>minority refuses"]
  end
  L --> LP["PC / EC or PC / EL"]
  D --> DP["PA / EL"]
  C --> CP2["PC / EC"]
```

## The single-leader relational database: PC, and EC or EL by a knob

Take Postgres as the stand-in. One node is the leader and is the only node that accepts writes;
replicas receive the leader's change stream and serve reads. Place it:

On **CAP** it is **CP**. A write is linearizable because it goes through one node that applies it in a
single order. When the network partitions, the replicas on the far side of the leader cannot take
writes -- core Postgres does not promote a second leader on its own, precisely so that two leaders
can never accept conflicting writes and diverge. The minority loses write availability; consistency
is kept. That is the consistency-first side of CAP's fork, chosen by refusing to have a second
authority.

On **PACELC** the else branch is a configuration knob, which is why the honest label is *PC/EC or
PC/EL*. With `synchronous_commit` set so the leader waits for a standby to confirm each commit
(synchronous replication), a write does not return until a replica has it: you pay a round trip on
every commit and a reader on that replica never sees a committed write missing -- **EC**. With the
default asynchronous replication, the leader commits locally and ships the change stream in the
background: commits are fast, but a replica lags, so a read routed to it can be stale -- **EL**. Same
database, two else-branch behaviors, selected by one setting, which is the per-configuration caveat
this lesson ends on, appearing already in the first system.

The defense has to include the part the slogan hides: Postgres's CP-ness is only as strong as what
happens when the leader itself fails. Core Postgres has no built-in election, so a failover tool
(Patroni and friends) decides who becomes the new leader -- and to avoid promoting two leaders during
a partition, that tool leans on a consensus store with a majority quorum. So "Postgres is CP" is
true, but the C under a leader failure is borrowed from the third archetype below. Without that,
hand-rolled failover is the classic way an allegedly-CP system becomes accidentally AP, with two
leaders and a divergent history to merge.

## The Dynamo-style leaderless store: PA/EL

Cassandra, Riak and the original Dynamo take the opposite design goal, stated plainly in the Dynamo
paper: the store must be **always writeable**. A shopping cart that refuses an "add to cart" because
of a network event is a lost sale, so the system is built to accept writes on any reachable replica
and sort out disagreements afterward, with mechanisms like read repair, hinted handoff, and version
reconciliation through vector clocks or last-write-wins.

On **CAP** that makes it **AP**. During a partition, both sides keep accepting reads and writes; the
price is that two sides can accept conflicting writes to the same key and must reconcile them later,
so a read can return a stale or divergent value in the meantime. It chose availability over
linearizability, which is the other side of CAP's fork.

On **PACELC** it is **PA/EL**: available under partition, and in the else branch it favors latency.
A default write acknowledges from a small number of replicas (often one) without waiting for the rest,
and a default read does the same, so both are fast and both can miss a recent write. The reconciliation
machinery runs behind the request path, not in it.

The defense needs the nuance that makes "AP" an oversimplification in the other direction: these
stores are **tunable per operation**. Cassandra lets each query pick a consistency level, and with
`QUORUM` reads and `QUORUM` writes on the same key you get the overlap guarantee from the quorums
lesson -- a read that touches a majority sees a write that touched a majority. That is much stronger
than "eventual", though still not linearizable without a read-repair or sync phase, which is why
Cassandra added a separate lightweight-transaction path (Paxos) for the cases that truly need it. So
the store spans a range of PACELC points depending on the consistency level per request; PA/EL is
where its defaults sit, not the only place it can be.

## The consensus store: PC/EC, and we will prove it

etcd, ZooKeeper and Consul exist to be the one component in your architecture that is unambiguously
consistent -- the place leases, configuration and leader-election decisions live, because everything
else is trusting them to never return two different answers. Spanner is the same archetype scaled to
the globe.

On **CAP** a consensus store is **CP**, and sharply so. It commits a value only when a majority
quorum has agreed to it, which means the minority side of any partition cannot assemble a quorum and
must refuse to make progress. It would rather stop than risk two conflicting commits. That is the
behavior we will measure below.

On **PACELC** it is **PC/EC**. Even with the network perfectly healthy, a linearizable write (and a
linearizable read) pays a quorum round trip -- the leader must hear back from a majority before the
operation counts -- so you pay latency for consistency in the else branch too. Spanner adds its own
else-branch cost on top: to make commits externally consistent across datacenters it waits out the
uncertainty in its TrueTime clock before a commit returns, trading a few milliseconds of latency for
a global order. Brewer's own note on Spanner is the sharpest statement of the caveat to come: Spanner
is *formally* CP -- on the rare partition it chooses consistency -- yet in practice it delivers both C
and A, because Google's network partitions so seldom that the availability lost to the C-choice is
nearly nil. The label is CP; the lived experience is close to CA, and the gap between those two is
entirely about how often the partition branch is actually reached.

Even here the single label leaks: etcd offers a *serializable* read that skips the quorum and answers
from the local node, fast and possibly slightly stale -- an EL read option bolted onto a PC/EC store,
chosen per request. The archetype whose whole job is consistency still ships a latency knob.

### Measuring the CP behavior

Reproduce the behavior that defines the consensus store: a write commits on the majority side of a
partition and is refused on the isolated minority side. Three nodes, `n1`, `n2`, `n3`, each serving
its copy of a register, model the store. A "quorum write via node X" means X commits the value only
if it can reach a majority (itself plus at least one peer); otherwise it refuses and writes nothing.
This lesson's sandbox adds `netsim`; every shaped container carries `tc` and `iptables` and runs with
`--cap-add NET_ADMIN`, which `nicolaka/netshoot` provides.

```console runnable
$ docker network create cons
ae665ae237af1fc4296a8796311f98a667ed2b2563fd96f36ea93abad32cc0ab
$ for n in n1 n2 n3; do \
    docker run -d --name $n --network cons --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
      sh -c 'echo 1 > val && python3 -m http.server 80'; \
  done
1c178d907a77c4f572fe484068eb799c9d064b3351fd2d5f81816d0b30962a89
3709f1c5da3efcac37987dffecfc296c97554ebe2efe679b2a98b24466a96d0c
cb38f64f8e0e96afdfe5512ccabdae884d49389c67e236b7af80fd1f272c2994
```

Wait for all three to answer before touching the network:

```console runnable
$ for n in n1 n2 n3; do wait-for --timeout 30 -- docker exec $n curl -fsS http://localhost/val; done
```

Now isolate `n1` from both peers -- it becomes the minority of one, while `n2` and `n3` remain a
majority of two that can still reach each other:

```console runnable
$ netsim partition n1 n2
netsim: partitioned n1<->n2
$ netsim partition n1 n3
netsim: partitioned n1<->n3
```

A quorum write via the isolated `n1`: it probes its peers, reaches neither, counts one ack (itself),
falls short of a majority, and refuses -- nothing is written, so it never serves a value it could not
get a quorum to agree on. This is the minority being unavailable on purpose:

```console runnable
$ acks=1
$ for peer in n2 n3; do docker exec n1 curl -fsS --max-time 3 -o /dev/null http://$peer/val && acks=$((acks+1)); done
curl: (28) Connection timed out after 3002 milliseconds
curl: (28) Connection timed out after 3007 milliseconds
$ echo "n1 acks=$acks -> $([ "$acks" -ge 2 ] && echo COMMIT || echo REFUSE)"
n1 acks=1 -> REFUSE
```

A quorum write via `n2` on the majority side: it probes `n1` (unreachable) and `n3` (reachable),
counts two acks, clears the majority, commits the new value `9` locally and replicates it to the
reachable peer `n3`:

```console runnable
$ acks=1
$ for peer in n1 n3; do docker exec n2 curl -fsS --max-time 3 -o /dev/null http://$peer/val && acks=$((acks+1)); done
curl: (28) Connection timed out after 3006 milliseconds
$ if [ "$acks" -ge 2 ]; then \
    docker exec n2 sh -c 'echo 9 > /www/val'; \
    docker exec n3 curl -fsS --max-time 3 http://n2/val -o /www/val; \
  fi
$ echo "n2 acks=$acks -> $([ "$acks" -ge 2 ] && echo COMMIT || echo REFUSE)"
n2 acks=2 -> COMMIT
```

The majority committed and the minority refused, at the same instant, on the same store. `n2` and
`n3` now hold `9`; `n1` still holds `1` and, crucially, never pretended otherwise -- it did not accept
a write it could not get a majority behind. Confirm the two sides:

```console runnable
$ docker exec n2 cat /www/val
9
$ docker exec n3 cat /www/val
9
$ docker exec n1 cat /www/val
1
```

That is CP, measured. A Dynamo-style store on this same partition would have let `n1` accept the
write locally -- staying available -- and reconciled the divergence later; the consensus store refuses
the write instead. Heal and clean up:

```console runnable
$ netsim reset
netsim: reset
$ docker rm -f n1 n2 n3
n1
n2
n3
$ docker network rm cons
cons
```

### Assert on the capture, not on the race

Whether a probe reaches a peer *right now* depends on the exact instant it runs relative to the
partition, so a live check would race the network. Capture each quorum write's outcome to
`/tmp/evidence.jsonl` with `cap` as it happens, and assert the **invariant** with `assert-evidence`:
the minority write was refused, the majority write committed. The record is stable even though the
partition it recorded was not.

```task
id: place-consensus-cp
title: "A consensus store refuses the minority and commits the majority"
goal: |
  The setup has built a network `cons` with three nodes `n1`, `n2`, `n3`, each serving its register at
  `1`. Model a consensus store's quorum write and show its CP behavior under a partition.

  1. Isolate `n1` from both `n2` and `n3` with `netsim partition`, leaving `n2` and `n3` able to reach
     each other.
  2. Quorum write via `n1`: count acks as 1 (itself) plus each of `n2`, `n3` it can reach with a short
     timeout. If acks are at least 2, commit and `cap qwrite side=minority committed=1`; otherwise
     write nothing and `cap qwrite side=minority committed=0`.
  3. Quorum write of the value `9` via `n2`: count acks as 1 plus each of `n1`, `n3` it can reach. If
     at least 2, write `9` to `n2`, have the reachable peer `n3` pull it, and
     `cap qwrite side=majority committed=1`; otherwise `cap qwrite side=majority committed=0`.
  4. Heal with `netsim reset`.

  Each probe is transient, so capture the outcome with `cap` rather than racing the live partition.
hints:
  - "`netsim partition n1 n2` then `netsim partition n1 n3` makes n1 a minority of one and leaves n2+n3 a majority."
  - "Count acks in a loop: `acks=1; for p in n2 n3; do docker exec n1 curl -fsS --max-time 3 -o /dev/null http://$p/val && acks=$((acks+1)); done`."
  - "Commit only on a majority: `if [ \"$acks\" -ge 2 ]; then ...commit...; cap qwrite side=minority committed=1; else cap qwrite side=minority committed=0; fi`."
  - "On the majority write, replicate to the reachable peer with `docker exec n3 curl -fsS --max-time 3 http://n2/val -o /www/val`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f n1 n2 n3 >/dev/null 2>&1 || true
  docker network rm cons >/dev/null 2>&1 || true
  docker network create cons >/dev/null
  for n in n1 n2 n3; do
    docker run -d --name $n --network cons --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
      sh -c 'echo 1 > val && python3 -m http.server 80' >/dev/null
  done
  for n in n1 n2 n3; do wait-for --timeout 30 -- docker exec $n curl -fsS http://localhost/val; done
checks:
  - name: "the isolated minority refused the write"
    run: assert-evidence qwrite --where side=minority >/dev/null && assert-evidence qwrite --where committed=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the majority side committed the write"
    run: assert-evidence qwrite --where side=majority >/dev/null && assert-evidence qwrite --where committed=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the majority holds the new value once healed"
    run: docker exec n3 cat /www/val
    expect: "9"
    within: 15
  - name: "the minority never accepted the write it could not get a quorum for"
    run: docker exec n1 cat /www/val
    expect: "1"
    within: 15
solution: |
  netsim partition n1 n2
  netsim partition n1 n3
  acks=1
  for peer in n2 n3; do docker exec n1 curl -fsS --max-time 3 -o /dev/null http://$peer/val && acks=$((acks+1)); done
  if [ "$acks" -ge 2 ]; then docker exec n1 sh -c 'echo 9 > /www/val'; cap qwrite side=minority committed=1; else cap qwrite side=minority committed=0; fi
  acks=1
  for peer in n1 n3; do docker exec n2 curl -fsS --max-time 3 -o /dev/null http://$peer/val && acks=$((acks+1)); done
  if [ "$acks" -ge 2 ]; then docker exec n2 sh -c 'echo 9 > /www/val'; docker exec n3 curl -fsS --max-time 3 http://n2/val -o /www/val; cap qwrite side=majority committed=1; else cap qwrite side=majority committed=0; fi
  netsim reset
```

## The caveat the slogans hide

Place the three archetypes side by side and the pattern is clean: the single-leader database is PC and
EC-or-EL by a knob, the Dynamo-style store is PA/EL with a per-query path to stronger reads, and the
consensus store is PC/EC with a per-request fast-read escape hatch. Notice that every one of them
carried a qualifier. That is not sloppiness in the classification; it is the truth the slogan form
erases. A real system's CAP and PACELC placement is **per-configuration** (Postgres's synchronous
commit, Cassandra's replication factor) and **per-operation** (Cassandra's consistency level, etcd's
serializable reads, Postgres reads routed to a replica). The useful question is almost never "is this
system CP or AP"; it is "for *this* operation, under *this* configuration, which side of the fork does
it take, and does the latency it pays in the common case match what this operation needs." Place a
system by its behavior on the request in front of you, defend the placement with what you can measure,
and treat the one-letter brochure label as the starting point of the argument, not the end of it.

```quiz
id: place-postgres
question: "How should a single-leader Postgres deployment be placed on CAP and PACELC, and what is the strongest defense?"
options:
  - text: "CP, and PC/EC or PC/EL depending on replication mode: one leader keeps writes linearizable and the minority loses write availability under a partition, while synchronous replication pays a round trip to keep replicas current (EC) and asynchronous replication commits locally and lets replica reads lag (EL)"
    correct: true
  - text: "CA, because a single datacenter deployment never partitions"
    correct: false
  - text: "AP, because replicas keep serving reads during a partition"
    correct: false
  - text: "PA/EL, because Postgres favors availability and latency over consistency"
    correct: false
explain: "A single leader gives a linearizable write order and refuses a second authority, so the far side of a partition loses write availability -- that is CP. The else branch is a knob: synchronous_commit waiting on a standby is EC (round trip per commit, replica never behind), default asynchronous replication is EL (fast local commit, replicas lag, replica reads can be stale). The defense must add that Postgres's consistency under a leader failure depends on failover tooling that itself uses a consensus store, which is where the C actually comes from when the leader dies."
```

```quiz
id: place-dynamo
question: "Cassandra defaults are placed at PA/EL, yet the same cluster can serve a read that sees any write that reached a majority. How is that not a contradiction?"
options:
  - text: "Placement is per-operation: PA/EL describes the low-consistency-level defaults, but a query can request QUORUM reads and writes, whose majorities overlap, giving a much stronger guarantee on that request -- still not linearizable without a sync phase, but far past 'eventual'"
    correct: true
  - text: "It is a contradiction; Cassandra is mislabeled and should be CP"
    correct: false
  - text: "QUORUM reads turn the whole cluster into a consensus store permanently"
    correct: false
  - text: "The read only sees the write because partitions never happen in Cassandra"
    correct: false
explain: "A Dynamo-style store is built to be always writeable, so its defaults sit at PA/EL -- available under partition, latency-favoring otherwise, accepting writes on a few replicas without waiting. But consistency level is chosen per query, and QUORUM on both reads and writes to a key forces their majorities to overlap, so the read sees the write. That is stronger than eventual consistency and weaker than linearizable (concurrent writes still need reconciliation), which is exactly why a single CAP label cannot capture the store -- it spans a range of points the application selects per request."
```

```quiz
id: place-consensus
question: "The experiment isolated n1 and a quorum write via n1 was refused while a quorum write via n2 (which could still reach n3) committed. What placement does this demonstrate, and why does the refusal matter?"
options:
  - text: "CP (and PC/EC): the minority cannot assemble a majority quorum so it refuses rather than accept a write two sides might disagree on, which is the defining consistency-first behavior a consensus store is chosen for"
    correct: true
  - text: "AP, because n2 stayed available proves the store favors availability"
    correct: false
  - text: "CA, because part of the cluster kept working"
    correct: false
  - text: "PA/EL, because the write eventually succeeded somewhere"
    correct: false
explain: "A consensus store commits only with a majority quorum, so at most one side of a partition can make progress and the minority must refuse -- n1, alone, counted one ack, fell short of two, and wrote nothing. That refusal is the point: it is how the store guarantees it never returns two conflicting answers, which is why leases, config and elections live there. The majority side (n2 with n3) cleared the quorum and committed. A Dynamo-style store would instead have let n1 accept the write and reconciled later, trading that guarantee for availability."
```

```quiz
id: place-caveat
question: "Why is 'is system X CP or AP' usually the wrong question?"
options:
  - text: "Because a real system's placement is per-configuration and per-operation -- Postgres's synchronous_commit, Cassandra's consistency level, etcd's serializable reads all move it on the chart -- so the useful question is which side of the fork a specific operation takes under a specific configuration"
    correct: true
  - text: "Because CAP and PACELC are obsolete and no longer describe real systems"
    correct: false
  - text: "Because every modern system is actually CA once partitions are ruled out"
    correct: false
  - text: "Because the labels are marketing terms with no technical meaning"
    correct: false
explain: "Each archetype in this lesson carried a qualifier: Postgres is EC or EL by a knob, Cassandra spans PA/EL to near-quorum by consistency level, etcd is PC/EC with a fast serializable-read escape hatch. The single letter erases that. Placement is a property of a configuration and an operation, not of a product name, so the actionable question is always about the request in front of you -- which side of the fork it takes and whether the latency it pays in the common case fits what it needs. The brochure label is where the argument starts."
```
