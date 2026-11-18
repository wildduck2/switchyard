---
id: a-three-node-raft
title: "A three-node Raft"
summary: "You built a Raft in Rust and its tests pass against a simulated network inside one process. This lesson takes the same algorithm out into the world: three Raft nodes, each in its own container, talking over a real network. To watch Raft's own internals -- the term, the elected leader, the replicated log -- you drive etcd, a production Raft that prints all three through etcdctl, so everything you implemented is now something you can read off a live cluster. You bring up three nodes, find the one leader the cluster agreed on, and prove a write the leader accepted reached every follower."
minutes: 28
objectives:
  - "Run three Raft nodes as containers on a network of their own and wait for the cluster to form"
  - "Read the elected leader and the current term from the cluster, and see that exactly one node leads"
  - "Write an entry through the leader and confirm it replicated to every follower"
  - "Explain how the term, the leader and the commit index you implemented map onto what etcd reports"
sources:
  - title: "In Search of an Understandable Consensus Algorithm (Extended Version) -- Ongaro & Ousterhout"
    url: https://raft.github.io/raft.pdf
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Chapter 10)"
    url: https://dataintensive.net/
resources:
  - title: "etcd documentation"
    url: https://etcd.io/docs/
    kind: docs
    note: "etcd is a Raft-backed key-value store; etcdctl endpoint status prints the raft term, the leader and the raft index you built by hand."
  - title: "The Raft website and visualization"
    url: https://raft.github.io/
    kind: reference
    note: "The state machine and the election animation, useful to replay next to a live cluster."
---

In the previous module you wrote a Raft in Rust. Its tests pass because you drove it against a
network you controlled completely: messages were function calls, time was a number you advanced, and
the whole cluster lived in one process where you could inspect every node's term and log whenever you
liked. That is the right way to get the algorithm correct, and it is not the environment Raft was
built for. Raft exists because the network is real: messages are delayed, reordered and dropped, and
nodes die without warning. This module runs a Raft across containers on a real network and does to it
the only thing that proves consensus works -- it kills and partitions the leader and checks that a new
one takes over without losing a committed entry.

To watch that happen you need to read Raft's internal state from the outside: which node is leader,
what term it is, how far the log has committed. Your Rust nodes expose that through a test harness.
A production Raft exposes it through its client tools, and the cleanest one to read is **etcd**: a
key-value store whose entire consistency story is the Raft you just implemented, and whose `etcdctl`
prints the term, the leader and the raft index directly. Every behaviour you see in this module --
the term that climbs by one at each election, the follower that cannot commit alone, the entry that
survives a leader's death -- is the Raft you wrote, now observable on a live cluster. We drive etcd
rather than your binary only because etcd hands you those three numbers without you having to add a
debug endpoint to your own code.

## One leader, one term, one log

Raft's guarantee at rest is simple to state: at any moment there is **at most one leader for a given
term**, every committed entry is on a majority of nodes, and the followers' logs are a prefix of the
leader's. A three-node cluster makes the arithmetic concrete -- a majority is two -- and is the
smallest cluster that can lose a node and keep going, which is why it is the canonical size for a
demonstration.

```mermaid
flowchart TB
  subgraph cluster["raftnet: three Raft nodes"]
    L["n? (leader, term T)"]
    F1["n? (follower)"]
    F2["n? (follower)"]
  end
  C[client] -->|put x=v| L
  L -->|AppendEntries| F1
  L -->|AppendEntries| F2
  F1 -->|ack| L
  F2 -->|ack| L
  L -->|committed once a majority acks| C
```

The diagram does not name which node is the leader, and that is the point: you do not choose it, the
cluster elects it. When the nodes start, each is a follower with an election timer; the first to time
out becomes a candidate, requests votes, and -- if it gets a majority -- becomes leader for a new
term. Which node wins is a race decided by timers and is not something you should ever hard-code a
check against. The invariant is *exactly one leader*, never *n2 is the leader*.

## Build the node image

Build one image that carries both etcd and the networking tools the later lessons need inside a
shaped container -- `tc` from `iproute2` and `iptables`. The etcd binaries are copied straight out of
the official image onto a Debian base, the same image every lesson in this module reuses:

```sh runnable
docker build -t etcd-node - <<'EOF'
FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends iproute2 iptables ca-certificates && rm -rf /var/lib/apt/lists/*
COPY --from=quay.io/coreos/etcd:v3.5.17 /usr/local/bin/etcd /usr/local/bin/etcdctl /usr/local/bin/
EOF
```

## Bring up three nodes

Put the three nodes on a network of their own. Each node lists all three in its initial cluster so
they can find each other, and each launches with `--cap-add NET_ADMIN` so a later lesson can cut its
links with `netsim`:

```sh runnable
docker network create raftnet
for N in n1 n2 n3; do
  docker run -d --name "$N" --network raftnet --cap-add NET_ADMIN etcd-node \
    etcd --name "$N" --data-dir /data \
      --listen-client-urls http://0.0.0.0:2379 --advertise-client-urls "http://$N:2379" \
      --listen-peer-urls http://0.0.0.0:2380 --initial-advertise-peer-urls "http://$N:2380" \
      --initial-cluster n1=http://n1:2380,n2=http://n2:2380,n3=http://n3:2380 \
      --initial-cluster-state new --initial-cluster-token raft
done
```

Do not sleep and hope the election finished; **wait for** a healthy endpoint, which polls and gives
up loudly rather than hanging forever if the cluster never forms:

```console runnable
$ wait-for --timeout 90 -- docker exec n1 etcdctl endpoint health
```

## Read the leader and the term

`etcdctl endpoint status --cluster` asks every node for its view and prints, among other columns,
whether it is the leader and what raft term it is on. The table is the human-readable face of the
three numbers you maintained in Rust:

```console runnable
$ docker exec n1 etcdctl endpoint status --cluster -w table
+----------------+------------------+---------+---------+-----------+------------+-----------+------------+--------------------+--------+
|    ENDPOINT    |        ID        | VERSION | DB SIZE | IS LEADER | IS LEARNER | RAFT TERM | RAFT INDEX | RAFT APPLIED INDEX | ERRORS |
+----------------+------------------+---------+---------+-----------+------------+-----------+------------+--------------------+--------+
| http://n3:2379 | 55d269a5ef85a55c |  3.5.17 |   20 kB |      true |      false |         2 |          9 |                  9 |        |
| http://n2:2379 | 89a627cb21d474a6 |  3.5.17 |   20 kB |     false |      false |         2 |          9 |                  9 |        |
| http://n1:2379 | c9cb87785a87dc8a |  3.5.17 |   20 kB |     false |      false |         2 |          9 |                  9 |        |
+----------------+------------------+---------+---------+-----------+------------+-----------+------------+--------------------+--------+
```

Exactly one row has `true` in the `IS LEADER` column, and every row shows the same `RAFT TERM` --
the cluster agreed on one leader for one term, which is the safety property you implemented as the
rule that a node votes at most once per term. The leader is whichever node won the start-up race; do
not assume it is `n1`.

## Prove the log replicated

A write goes to the leader (etcd forwards it there for you), which appends it to its log, ships it to
the followers, and commits it once a majority has acknowledged. Write one entry and then read it back
from every node -- including the followers, which only have the value because the leader replicated it
to them:

```console runnable
$ docker exec n1 etcdctl put x hello
OK
$ docker exec n1 etcdctl get x --print-value-only
hello
$ docker exec n2 etcdctl get x --print-value-only
hello
$ docker exec n3 etcdctl get x --print-value-only
hello
```

All three return `hello`. That is log replication: the entry exists on `n2` and `n3` not because a
client wrote to them but because the leader's `AppendEntries` carried it there and they applied it in
the same order. The commit index you advanced on a majority in Rust is the reason the read is allowed
to return the value at all.

```console runnable
$ docker rm -f n1 n2 n3
n1
n2
n3
$ docker network rm raftnet
raftnet
```

## What you just watched

Three containers, a real network between them, and the cluster did three things entirely on its own:
it elected a single leader for a single term, it kept every node's view of that term consistent, and
it replicated a committed entry to all three nodes. Nothing here needed you to pick the leader or push
the entry to the followers -- the algorithm did it. The rest of the module removes the leader, first
by killing it and then by partitioning it, and checks that these same invariants hold while the
cluster heals itself.

```quiz
id: tnr-one-leader
question: "You run endpoint status --cluster on a healthy three-node cluster. What should a check assert about the leader?"
options:
  - text: "That exactly one node reports IS LEADER true -- the invariant is one leader per term, not which node it is"
    correct: true
  - text: "That n1 is the leader, since it was listed first in the initial cluster"
    correct: false
  - text: "That all three nodes report IS LEADER true, since they share the log"
    correct: false
  - text: "That no node is leader until a client writes the first key"
    correct: false
explain: "Which node wins the start-up election is a race decided by randomized election timers, so n1 leading is an accident of one run and a check that asserts it will fail the next time the timers fall differently. Raft's safety property is that there is at most one leader for a given term, so the stable invariant is exactly one IS LEADER true. The cluster elects a leader as soon as the nodes start, well before any client write; a write is not what triggers the first election."
```

```quiz
id: tnr-replication
question: "You write x=hello to n1 and then read x from n2 and n3, which also return hello. Why do the followers have the value?"
options:
  - text: "The leader appended the entry and replicated it with AppendEntries; the followers applied it in the same order once it was committed on a majority"
    correct: true
  - text: "The client wrote x to all three nodes in parallel"
    correct: false
  - text: "etcd keeps a shared disk that all three nodes read from"
    correct: false
  - text: "The followers forwarded the read to the leader, so they never actually store x"
    correct: false
explain: "A write in Raft goes to the leader, which appends it to its own log and sends AppendEntries to the followers. Once a majority has the entry it is committed, and each follower applies it to its state machine in log order. So n2 and n3 hold hello because the leader replicated it, not because a client wrote to them and not because of shared storage. This is exactly the commit-index-on-a-majority rule you implemented in the Rust Raft."
```

```quiz
id: tnr-majority
question: "Why is three the smallest useful cluster size for this demonstration?"
options:
  - text: "A majority of three is two, so the cluster can lose one node and the remaining two still form a majority and keep committing"
    correct: true
  - text: "Raft requires an odd number of nodes or it will not start"
    correct: false
  - text: "Three is the maximum etcd supports, so it is the only choice"
    correct: false
  - text: "With three nodes every write is committed instantly without a majority"
    correct: false
explain: "A majority of three is two, so one node can die or be partitioned away and the other two still constitute a majority, elect or keep a leader, and commit writes. Two nodes could not survive a loss because a majority of two is still two. Raft runs with any number of nodes and does not refuse an even count; odd sizes are preferred only because they give better fault tolerance per node, not because the algorithm demands it. Committing still requires a majority with three nodes -- that requirement never goes away."
```

```task
id: xtnr-leader-and-log
title: "Find the one leader and prove the log replicated"
goal: |
  The setup has built the `etcd-node` image and brought up a healthy three-node Raft cluster -- `n1`,
  `n2`, `n3` on the network `raftnet`, each launched with `--cap-add NET_ADMIN`. The cluster has
  already elected a leader.

  Read the cluster's agreed state and prove replication, capturing invariants rather than reading the
  live cluster in the checks.

  1. Find which nodes report themselves as leader. For each node that is the leader of the cluster,
     capture the event `leaders` with field `node=<name>`. Exactly one node should be captured.
  2. Write `x=hello` through any node.
  3. Read `x` from all three nodes. For each node that returns `hello`, capture the event `repl` with
     `ok=1`. All three should be captured.

  A node is the leader when its own status reports a leader id equal to its own member id.
hints:
  - "`docker exec <node> etcdctl -w json endpoint status` prints both the node's own member id (in the header) and the id of the leader it sees; when they are equal, that node is the leader."
  - "Loop over n1 n2 n3, extract the leader id and the member id with grep, and `cap leaders node=$n` only when they match."
  - "`docker exec <node> etcdctl get x --print-value-only` returns the value; compare it to hello and `cap repl ok=1` when it matches."
  - "cap <event> k=v appends one JSON line to /tmp/evidence.jsonl; assert-evidence <event> --count N checks how many landed."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f n1 n2 n3 >/dev/null 2>&1 || true
  docker network rm raftnet >/dev/null 2>&1 || true
  if ! docker image inspect etcd-node >/dev/null 2>&1; then
    docker build -t etcd-node - <<'DOCKER'
  FROM debian:bookworm-slim
  RUN apt-get update && apt-get install -y --no-install-recommends iproute2 iptables ca-certificates && rm -rf /var/lib/apt/lists/*
  COPY --from=quay.io/coreos/etcd:v3.5.17 /usr/local/bin/etcd /usr/local/bin/etcdctl /usr/local/bin/
  DOCKER
  fi
  docker network create raftnet >/dev/null
  for N in n1 n2 n3; do
    docker run -d --name "$N" --network raftnet --cap-add NET_ADMIN etcd-node \
      etcd --name "$N" --data-dir /data \
        --listen-client-urls http://0.0.0.0:2379 --advertise-client-urls "http://$N:2379" \
        --listen-peer-urls http://0.0.0.0:2380 --initial-advertise-peer-urls "http://$N:2380" \
        --initial-cluster n1=http://n1:2380,n2=http://n2:2380,n3=http://n3:2380 \
        --initial-cluster-state new --initial-cluster-token raft >/dev/null
  done
  wait-for --timeout 90 -- docker exec n1 etcdctl endpoint health
checks:
  - name: "exactly one node is the leader"
    run: assert-evidence leaders --count 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "all three nodes returned the replicated value"
    run: assert-evidence repl --where ok=1 --count 3 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the value really is present on the cluster now"
    run: docker exec n2 etcdctl --command-timeout=5s get x --print-value-only
    expect: hello
    within: 30
solution: |
  for n in n1 n2 n3; do
    s=$(docker exec "$n" etcdctl --command-timeout=3s -w json endpoint status 2>/dev/null) || continue
    lid=$(echo "$s" | grep -oE '"leader":"?[0-9]+' | head -1 | grep -oE '[0-9]+')
    mid=$(echo "$s" | grep -oE '"member_id":"?[0-9]+' | head -1 | grep -oE '[0-9]+')
    [ -n "$lid" ] && [ "$lid" = "$mid" ] && cap leaders node="$n"
  done
  docker exec n1 etcdctl put x hello >/dev/null
  for n in n1 n2 n3; do
    v=$(docker exec "$n" etcdctl --command-timeout=3s get x --print-value-only 2>/dev/null)
    [ "$v" = "hello" ] && cap repl ok=1
  done
```
