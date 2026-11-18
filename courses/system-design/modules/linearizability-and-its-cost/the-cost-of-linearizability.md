---
id: the-cost-of-linearizability
title: "The cost of linearizability"
summary: "Linearizability is a promise about recency, and a network partition is the one event that forces a store to choose between keeping the promise and staying available. This lesson makes the choice concrete: you run a three-node etcd cluster, cut one node off from the other two, and watch the majority side keep serving writes while the lone minority node refuses them -- because it cannot know whether it still holds the latest value, so the only way to keep the single-copy promise is to stop. You then show the one escape: a stale, serializable read that stays available precisely by giving linearizability up. This is the CAP theorem, run rather than recited."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Explain why a linearizable store cannot serve a write or a fresh read on the side of a partition that lacks a majority"
  - "Run a three-node etcd cluster and cut one node into the minority with netsim"
  - "Show the majority side accepting a write while the minority side refuses it, and read the error the minority gives"
  - "Show that the minority can stay available only by serving a stale, serializable read -- trading linearizability for availability"
  - "State the CAP choice precisely and capture the partition's outcomes as evidence rather than racing the live cluster"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Chapter 10)"
    url: https://dataintensive.net/
  - title: "Brewer's Conjecture and the Feasibility of Consistent, Available, Partition-Tolerant Web Services (Gilbert & Lynch, 2002)"
    url: https://groups.csail.mit.edu/tds/papers/Gilbert/Brewer2.pdf
resources:
  - title: "etcd documentation"
    url: https://etcd.io/docs/
    kind: docs
    note: "etcd is a linearizable key-value store backed by Raft; its consistency flags are how you ask for a linearizable or a stale read."
---

Linearizability is the single-copy illusion with a recency guarantee: once a value is written, every
later read sees it or newer. Holding that promise across replicas means every operation must somehow
consult enough of the system to be sure it has the latest value and that its own write will not be
overwritten by an older one. Now ask what happens when the network splits the replicas into two groups
that cannot talk to each other -- a **partition**, the fault you have been cutting with `netsim` all
course. Each side is still running. Each side still has clients. And now at least one side cannot be
sure it has the latest value, because the latest value might have been written on the other side,
which it cannot reach.

That is the whole of it. A linearizable store facing a partition has exactly two options, and no
third: **refuse to serve** on the side that cannot confirm it is current (give up availability, keep
the promise), or **serve anyway** with whatever stale data it has (keep availability, break the
promise). It cannot do both, not because the engineers were not clever enough, but because the
information needed to keep the promise is on the other side of a cut it cannot cross. This is the
**CAP theorem**, and the point people miss is that it only bites *during a partition* -- the rest of
the time a system can be both consistent and available. The theorem is not "pick two of three" as a
permanent lifestyle; it is "when a partition happens, you will choose C or A, and you should know in
advance which."

```mermaid
flowchart TB
  subgraph Maj["majority side (2 of 3): has a quorum"]
    N1[(n1)]
    N2[(n2)]
  end
  subgraph Min["minority side (1 of 3): no quorum"]
    N3[(n3)]
  end
  Maj -. partition .- Min
  Maj --> OK["writes: ACCEPT<br/>fresh reads: ACCEPT"]
  Min --> NO["writes: REFUSE<br/>fresh reads: REFUSE<br/>stale read: only by dropping linearizability"]
```

## Why a majority is the line

etcd, like ZooKeeper and every Raft- or Paxos-backed store, resolves the choice with a **majority
quorum**. A write is only committed when a majority of nodes acknowledge it, and a linearizable read
must likewise confirm with a majority that it is seeing the committed state. In a three-node cluster a
majority is two. So when the partition leaves two nodes on one side and one on the other, the arithmetic
decides everything: the two-node side **can** form a majority, so it elects or keeps a leader, commits
writes, and serves fresh reads; the one-node side **cannot** reach two, so it has no leader it can
trust, cannot commit a write, and cannot promise a read is current.

The minority node is not broken and not confused -- it is being *honest*. It knows it is one of three
and can see only itself, so it knows it might be missing writes that a majority on the other side is
busy committing. Serving a read as if it were current would be a lie that breaks recency; accepting a
write it cannot get a majority to agree on would risk two conflicting values for the same key. So it
refuses, and refusing is the correct behaviour for a store whose entire job is the single-copy
promise. Availability is what it spends to keep that promise intact.

## Run it

Build a node image that carries both etcd and the tools `netsim` needs inside a shaped container --
`tc` and `iptables`. The etcd binaries are copied straight out of the official image onto a Debian
base that has the networking tools:

```sh runnable
docker build -t etcd-node - <<'EOF'
FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends iproute2 iptables ca-certificates && rm -rf /var/lib/apt/lists/*
COPY --from=quay.io/coreos/etcd:v3.5.17 /usr/local/bin/etcd /usr/local/bin/etcdctl /usr/local/bin/
EOF
```

Bring up a three-node cluster on a network of its own. Every node lists all three as its initial
cluster, and every node launches with `--cap-add NET_ADMIN` so `netsim` can cut the links later:

```sh runnable
docker network create linnet
for N in n1 n2 n3; do
  docker run -d --name "$N" --network linnet --cap-add NET_ADMIN etcd-node \
    etcd --name "$N" --data-dir /data \
      --listen-client-urls http://0.0.0.0:2379 --advertise-client-urls "http://$N:2379" \
      --listen-peer-urls http://0.0.0.0:2380 --initial-advertise-peer-urls "http://$N:2380" \
      --initial-cluster n1=http://n1:2380,n2=http://n2:2380,n3=http://n3:2380 \
      --initial-cluster-state new --initial-cluster-token lin
done
```

Do not sleep and hope the cluster formed; **wait for** a healthy endpoint, which gives up loudly if
the cluster never comes up:

```console runnable
$ wait-for --timeout 90 -- docker exec n1 etcdctl endpoint health
```

While the network is whole, write a value and read it back. Every node agrees, because every write
reaches a majority:

```console runnable
$ docker exec n1 etcdctl put x v0
OK
$ docker exec n3 etcdctl get x --print-value-only
v0
```

Now cut `n3` off from both of its peers. Two `netsim partition` calls isolate it: one node alone, two
nodes together.

```console runnable
$ netsim partition n1 n3
netsim: partitioned n1<->n3
$ netsim partition n2 n3
netsim: partitioned n2<->n3
```

The majority side still has its quorum, so a write to `n1` is accepted and committed:

```console runnable
$ docker exec n1 etcdctl --command-timeout=5s put x majority-wins
OK
```

The minority node cannot reach a second node, so it cannot commit. A write to `n3` does not succeed --
it fails once the command timeout fires, because there is no leader it can reach to commit the entry:

```console runnable
$ docker exec n3 etcdctl --command-timeout=3s put x minority-tries
{"level":"warn","ts":"2026-11-14T20:55:02.040501Z","logger":"etcd-client","caller":"v3@v3.5.17/retry_interceptor.go:63","msg":"retrying of unary invoker failed","target":"etcd-endpoints://0x400053e000/127.0.0.1:2379","attempt":0,"error":"rpc error: code = DeadlineExceeded desc = context deadline exceeded"}
Error: context deadline exceeded
```

A **linearizable** read on `n3` fails for the same reason: to promise it is current, it would have to
confirm with a majority it cannot reach, so it refuses rather than return a value it cannot stand
behind:

```console runnable
$ docker exec n3 etcdctl --command-timeout=3s get x
{"level":"warn","ts":"2026-11-14T20:55:05.227020Z","logger":"etcd-client","caller":"v3@v3.5.17/retry_interceptor.go:63","msg":"retrying of unary invoker failed","target":"etcd-endpoints://0x40003d01e0/127.0.0.1:2379","attempt":0,"error":"rpc error: code = DeadlineExceeded desc = context deadline exceeded"}
Error: context deadline exceeded
```

## The one escape, and what it costs

The minority node is not out of options -- it is out of *linearizable* options. It still holds the
last value it saw before the cut, and it can hand that back instantly if you ask it to stop insisting
on recency. That is a **serializable** (stale) read, and etcd will do it when you ask with
`--consistency=s`: the node answers from its local state without consulting anyone.

```console runnable
$ docker exec n3 etcdctl --command-timeout=3s get x --consistency=s --print-value-only
v0
```

It returns `v0` -- the value from before the partition -- while the majority side has already moved on
to `majority-wins`. The minority node is now available and wrong: it is serving a value the system as a
whole has superseded. This is the trade in a single command. The *same node* that refused the
linearizable read a moment ago will happily serve the stale one, and the only difference is which
promise you asked it to keep. Availability on the minority side is purchasable at exactly one price,
and the price is linearizability. There is no version of this where you get both, and the flag is the
place the choice is made explicit.

Healing the partition does not simply undo the cost, and the reason is worth sitting with. The minority
write that failed on the client was never thrown away: `n3` had queued it to forward to a leader it
could not reach, and once the link returns that queued request can still find the majority and commit --
landing *after* `majority-wins` and on top of it. A write that times out is not a write that failed. The
minority node could not make progress while the split lasted -- that is the cost of linearizability --
but the request it buffered was never erased, and the client that gave up waiting got no say in whether
it eventually ran. Exactly when it lands depends on retry timing you do not control, which is why you
never read the healed cluster for a verdict. If you need a timed-out write to be truly gone, you have to
go and look, or fence it so a late arrival is rejected; the timeout alone promises nothing.

## Assert on the capture, not on the race

Whether a given write on the minority side fails *now* depends on the exact instant you run it
relative to the leader losing contact, so you never grade the live cluster -- you **capture** each
outcome as it happens and assert the invariant on the record. The practice task reproduces the
partition and captures two facts: the majority write was accepted, and the minority write was refused.
Those two together are the cost of linearizability, made into evidence that does not move.

```task
id: xcl-partition-the-store
title: "The minority side must refuse the write"
goal: |
  The setup has built a healthy three-node etcd cluster -- `n1`, `n2`, `n3` on the network `linnet`,
  each launched with `--cap-add NET_ADMIN` -- and written `x=v0` while the network was whole. Every
  node can see `x`.

  Partition one node into the minority and prove the cost of linearizability.

  1. Cut `n3` off from both peers with `netsim partition n1 n3` and `netsim partition n2 n3`.
  2. On the majority side, write `x=majority-wins` from `n1`. If the leader was the node you just
     isolated, the majority has to re-elect first, so retry with a short per-attempt timeout until the
     write lands. Capture the outcome as event `maj_write` with `ok=1` if it succeeded (`ok=0` if not).
  3. On the minority side, try to write `x=minority-tries` from `n3` with a short command timeout. It
     will fail. Capture it as event `min_write` with `ok=1` if it succeeded or `ok=0` if it failed.
  4. Heal the network with `netsim heal`.

  The write outcomes are transient, so capture them with `cap` and let the checks assert the invariant
  rather than reading the live cluster, which would race the partition timing.
hints:
  - "The majority can commit, but it may have to re-elect first, so retry the write until it lands and etcdctl exits zero: `wait-for \"docker exec n1 etcdctl --command-timeout=3s put x majority-wins\" --timeout 30 >/dev/null 2>&1 && cap maj_write ok=1 || cap maj_write ok=0`."
  - "Use a short --command-timeout on the minority write (3s) so it returns an error instead of hanging: `docker exec n3 etcdctl --command-timeout=3s put x minority-tries`."
  - "Two partition calls are needed to isolate n3, one against each peer; `netsim heal` with no arguments restores every link at the end."
  - "cap <event> ok=1 appends one JSON line to /tmp/evidence.jsonl; assert-evidence <event> --where ok=1 reads it back."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f n1 n2 n3 >/dev/null 2>&1 || true
  docker network rm linnet >/dev/null 2>&1 || true
  if ! docker image inspect etcd-node >/dev/null 2>&1; then
    docker build -t etcd-node - <<'DOCKER'
  FROM debian:bookworm-slim
  RUN apt-get update && apt-get install -y --no-install-recommends iproute2 iptables ca-certificates && rm -rf /var/lib/apt/lists/*
  COPY --from=quay.io/coreos/etcd:v3.5.17 /usr/local/bin/etcd /usr/local/bin/etcdctl /usr/local/bin/
  DOCKER
  fi
  docker network create linnet >/dev/null
  for N in n1 n2 n3; do
    docker run -d --name "$N" --network linnet --cap-add NET_ADMIN etcd-node \
      etcd --name "$N" --data-dir /data \
        --listen-client-urls http://0.0.0.0:2379 --advertise-client-urls "http://$N:2379" \
        --listen-peer-urls http://0.0.0.0:2380 --initial-advertise-peer-urls "http://$N:2380" \
        --initial-cluster n1=http://n1:2380,n2=http://n2:2380,n3=http://n3:2380 \
        --initial-cluster-state new --initial-cluster-token lin >/dev/null
  done
  wait-for --timeout 90 -- docker exec n1 etcdctl endpoint health
  docker exec n1 etcdctl put x v0 >/dev/null
checks:
  - name: "the majority side accepted the write"
    run: assert-evidence maj_write --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the minority side refused the write"
    run: assert-evidence min_write --where ok=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  netsim partition n1 n3
  netsim partition n2 n3
  wait-for "docker exec n1 etcdctl --command-timeout=3s put x majority-wins" --timeout 30 >/dev/null 2>&1 && cap maj_write ok=1 || cap maj_write ok=0
  docker exec n3 etcdctl --command-timeout=3s put x minority-tries >/dev/null 2>&1 && cap min_write ok=1 || cap min_write ok=0
  netsim heal
```

Clean up:

```console runnable
$ docker rm -f n1 n2 n3
n1
n2
n3
$ docker network rm linnet
linnet
```

What you watched is not etcd being fragile; it is etcd being correct. The minority node refused
because the only honest answer it could give was "I cannot be sure", and a linearizable store turns "I
cannot be sure" into "I will not serve" rather than into a stale value dressed up as current. The
majority side stayed up because a majority is exactly the quorum that can keep committing without the
missing node. And the stale serializable read was there the whole time for anyone willing to trade the
promise for the uptime. That trade is the hinge the rest of this part turns on: the next module builds
**causal consistency**, the strongest model that stays fully available under a partition, and the one
after states CAP and PACELC precisely enough to place real systems on them without the slogans.

```quiz
id: cl-why-refuse
question: "Under a partition of a three-node linearizable store, why must the lone minority node refuse a write?"
options:
  - text: "A linearizable write must be committed by a majority (two of three); the isolated node cannot reach a second node, so it cannot commit without risking a value that conflicts with what the majority may commit, and refusing is the only way to keep the single-copy promise"
    correct: true
  - text: "The minority node has crashed and cannot process any request"
    correct: false
  - text: "etcd randomly picks one node to disable during a partition to save resources"
    correct: false
  - text: "The minority node could commit the write, but etcd refuses purely to force an alert to fire"
    correct: false
explain: "The node is healthy and honest. It knows it is one of three and can reach no other, so it cannot form the majority that a linearizable commit requires, and it cannot rule out that the majority on the other side is committing a different value for the same key. Serving the write anyway would risk two conflicting values and break recency, so it refuses. Availability on that side is the price of keeping the single-copy promise, which is precisely the CAP choice."
```

```quiz
id: cl-cap
question: "What does the CAP theorem actually say, as this lesson demonstrated it?"
options:
  - text: "When a network partition occurs, a store must choose between remaining consistent (linearizable) and remaining available on every node; it cannot have both during the partition, though it can have both when there is no partition"
    correct: true
  - text: "A distributed system can provide at most two of consistency, availability, and partition tolerance at all times, as a permanent design limit"
    correct: false
  - text: "Partitions can be eliminated by adding enough replicas, after which both consistency and availability are always achievable"
    correct: false
  - text: "Availability and consistency are the same property measured in different units"
    correct: false
explain: "CAP is a statement about what happens during a partition specifically: with the network cut, a node that cannot confirm it is current must either refuse (sacrifice availability, stay consistent) or answer with possibly-stale data (stay available, sacrifice consistency). The popular 'pick two of three' framing is misleading because partition tolerance is not optional on a real network and the trade only applies while a partition is actually happening. The rest of the time a system is free to be both consistent and available."
```

```quiz
id: cl-stale-read
question: "On the isolated minority node, a linearizable read fails but `etcdctl get x --consistency=s` returns v0. What does that show?"
options:
  - text: "The minority node can stay available only by serving a stale, serializable read from its local state -- it trades linearizability for availability, since v0 has already been superseded by majority-wins on the other side"
    correct: true
  - text: "The serializable read is linearizable too; it just uses a faster code path"
    correct: false
  - text: "etcd was never actually partitioned, since the node could still answer"
    correct: false
  - text: "v0 is the current value; the majority side's write was lost"
    correct: false
explain: "The same node that refused the linearizable read happily serves the serializable one, because the serializable read answers from local state without consulting a majority. That is availability bought at the exact price of recency: it returns v0 while the majority has already committed majority-wins, so the answer is stale. The write on the majority side was not lost -- the minority simply cannot see it. This single flag is where the CAP choice is made concrete per request."
```

```quiz
id: cl-capture
question: "Why does the task capture each write's outcome with `cap` and assert with `assert-evidence` instead of reading the live cluster?"
options:
  - text: "Whether the minority write fails at a given instant depends on the partition and leader timing, so a live read would race the cluster and grade nondeterministically; capturing each outcome makes a stable record to assert the invariant -- majority accepted, minority refused"
    correct: true
  - text: "assert-evidence is the only command permitted to run etcdctl"
    correct: false
  - text: "cap heals the partition automatically, which the checks require"
    correct: false
  - text: "Reading the live cluster is impossible while any node is partitioned"
    correct: false
explain: "The exact moment a write fails relative to the leader losing contact with the minority is timing-dependent, so observing it live is a race that can pass or fail on luck. The evidence contract separates the concerns: record each write's accepted-or-refused outcome as it happens, then assert the stable invariant over the record. This is the same capture-then-assert pattern every chaos lab in the course uses, and here the invariant it pins down is the cost of linearizability itself."
```
