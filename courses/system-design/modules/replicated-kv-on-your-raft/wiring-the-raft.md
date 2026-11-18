---
id: wiring-the-raft
title: "Wiring the Raft"
summary: "You built a Raft that elects a leader and replicates a log, and you built a key-value store with an apply loop. This lesson wires them together into the thing Raft exists to protect: a replicated state machine. The log decides the order, the state machine decides the meaning, and the one rule that keeps the copies identical is that every node applies the same committed entries in the same order and nothing else. You assemble a three-node cluster, write a few keys, and prove that every node's state machine reached byte-for-byte the same state because it replayed the same committed log."
minutes: 32
objectives:
  - "Explain state-machine replication: a replicated log plus a deterministic apply loop gives identical copies"
  - "Say which entries a node is allowed to apply, and why only committed ones, in log order, keep the copies in step"
  - "Wire a key-value state machine behind the Raft log and watch a write become a committed, applied entry on every node"
  - "Prove the invariant that every node applied the same committed entries by reading each node's own local state"
sources:
  - title: "In Search of an Understandable Consensus Algorithm (Extended Version) -- Ongaro & Ousterhout"
    url: https://raft.github.io/raft.pdf
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Chapter 10)"
    url: https://dataintensive.net/
resources:
  - title: "etcd documentation -- the data model and the Raft index"
    url: https://etcd.io/docs/
    kind: docs
    note: "etcd is a key-value state machine behind a Raft log; endpoint status prints the raft index, applied index and term you maintained by hand."
  - title: "Raft website and the replicated-state-machine visualization"
    url: https://raft.github.io/
    kind: reference
    note: "Replay the apply animation next to a live cluster to see committed entries flow into each node's state machine."
---

This part of the course has handed you two finished pieces. In the consensus modules you wrote a Raft
in Rust: terms, votes, a replicated log, a commit index that advances on a majority, and the safety
rule that a committed entry is never lost. In the replication module you wrote a key-value store: an
ordered log of `PUT` and `DEL` operations, and an `apply` function that folds those operations into a
map a client can read. This capstone is the sentence those two pieces were always a draft of: a
**replicated key-value store** that survives losing the node every write goes through.

The idea that joins them has a name -- **state-machine replication** -- and it is one of the most
useful ideas in the whole field. Take any deterministic program: one that, given the same inputs in
the same order, always reaches the same state. Feed every copy of that program the exact same sequence
of inputs, and every copy ends in the exact same state, with no further coordination required. The
program here is your key-value store, the inputs are the writes, and the thing that guarantees every
copy sees the same writes in the same order is the Raft log. Consensus is not the point; it is the
machinery. The point is identical copies, and the log is how you get them.

```mermaid
flowchart TB
  C["client: put score=42"] --> L["leader appends to the Raft log"]
  L --> R["replicate to a majority<br/>(AppendEntries)"]
  R --> K["committed: a majority has the entry"]
  K --> A1["node 1 applies entry to its KV map"]
  K --> A2["node 2 applies entry to its KV map"]
  K --> A3["node 3 applies entry to its KV map"]
  A1 --> S["every map now holds score=42"]
  A2 --> S
  A3 --> S
```

Notice the division of labour, because it is the whole design. The **log decides the order** -- one
leader assigns each write a position, and that position is the same on every node. The **state machine
decides the meaning** -- what a `PUT` or a `DEL` does to the map. Keep those two jobs separate and the
replication is almost free: a follower does not need to understand the writes, it only needs to receive
the log and replay it through the same `apply` the leader used. This is exactly the shape you built in
the replication module, where a follower pulled `entries_after(offset)` and folded them into its map.
Raft replaces the single leader's say-so with a majority's agreement about the order, and nothing else
changes.

## The one rule: apply committed entries, in order, only

A node has a log, and at any moment part of that log is **committed** -- present on a majority and
therefore permanent -- and part may be uncommitted tail that a future leader could still overwrite.
The rule that keeps every copy identical is narrow and absolute: a node applies an entry to its state
machine **when, and only when, that entry is committed, and it applies entries in log order with no
gaps.** Apply an uncommitted entry early and a leader change can roll the log back underneath you,
leaving your map holding a write the cluster never agreed to. Apply out of order and a `DEL` can land
before the `PUT` it was meant to follow. The commit index you advanced on a majority in your Raft is
precisely the line between "safe to apply" and "not yet."

```mermaid
sequenceDiagram
  participant Cl as client
  participant Le as leader
  participant F1 as follower 1
  participant F2 as follower 2
  Cl->>Le: PUT score 42
  Le->>Le: append at index i (uncommitted)
  Le->>F1: AppendEntries(i)
  Le->>F2: AppendEntries(i)
  F1-->>Le: ack
  Note over Le: a majority has index i -> committed
  Le->>Le: apply index i to KV map
  Le-->>Cl: OK
  Le->>F1: AppendEntries(commit=i)
  Le->>F2: AppendEntries(commit=i)
  F1->>F1: apply index i to KV map
  F2->>F2: apply index i to KV map
```

The acknowledgement to the client happens the instant the entry is committed, not when all three nodes
have applied it. That is the subtle part worth holding onto: "committed" is a fact about the log (a
majority has it), and "applied" is a fact about one node's state machine (it has folded the entry into
its map). They converge, but a follower can be a few entries behind on applying while the entry is
already committed and already acknowledged. Your linearizable reads in the next lesson exist to paper
over exactly that gap.

## The apply loop is the code you already wrote

Here is the state machine, lifted straight from your replication module. An operation, and the function
that applies one to a map. Nothing about it knows that a Raft sits underneath; that is the point of
keeping the layers apart.

```rust
pub enum Op {
    Put(String, String),
    Delete(String),
}

/// Fold one committed operation into the materialised key-value map.
/// This is the entire "state machine": deterministic, and ignorant of Raft.
pub fn apply(map: &mut BTreeMap<String, String>, op: &Op) {
    match op {
        Op::Put(k, v) => { map.insert(k.clone(), v.clone()); }
        Op::Delete(k) => { map.remove(k); }
    }
}
```

Wiring it behind the Raft is one loop: whenever the commit index advances, apply every newly committed
entry to the map, in order, and remember how far you have applied so you never apply one twice.

```rust
/// Called whenever Raft's commit_index moves forward.
/// last_applied starts at 0 and only ever increases.
fn drive_state_machine(log: &RaftLog, commit_index: u64, last_applied: &mut u64, map: &mut BTreeMap<String, String>) {
    while *last_applied < commit_index {
        *last_applied += 1;
        let entry = log.at(*last_applied);   // the entry committed at this index
        apply(map, &entry.op);               // fold it into the state machine, in order
    }
}
```

That `while` loop, bounded by the commit index and advancing `last_applied` one entry at a time, is the
seam between consensus and storage. Everything below it is your Raft; everything above it is your
key-value store; and because `apply` is deterministic, running the identical loop on every node yields
identical maps. That is the whole store, in one function.

## Running it on a real cluster

Rather than bolt an RPC server and a debug endpoint onto your Rust binary just to read its commit index
from the outside, run the same design as a live three-node cluster using **etcd**. etcd is not a
substitute for what you built -- it *is* what you built: a key-value state machine behind a Raft log,
with a commit index, an applied index and a term, all of which it prints for you. Every number you see
below is one you maintained by hand in Rust; etcd just exposes it without you adding a `/debug` route.
Build the node image, which carries the etcd binaries plus the `tc` and `iptables` tooling a later
lesson needs:

```sh runnable
docker build -t kvraft-node - <<'EOF'
FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends iproute2 iptables ca-certificates && rm -rf /var/lib/apt/lists/*
COPY --from=quay.io/coreos/etcd:v3.5.17 /usr/local/bin/etcd /usr/local/bin/etcdctl /usr/local/bin/
EOF
```

Bring up three nodes on a network of their own, each launched with `--cap-add NET_ADMIN` so the reads
and the leader-kill lessons can shape and cut its links:

```sh runnable
docker network create kvraft
for N in n1 n2 n3; do
  docker run -d --name "$N" --network kvraft --cap-add NET_ADMIN kvraft-node \
    etcd --name "$N" --data-dir /data \
      --listen-client-urls http://0.0.0.0:2379 --advertise-client-urls "http://$N:2379" \
      --listen-peer-urls http://0.0.0.0:2380 --initial-advertise-peer-urls "http://$N:2380" \
      --initial-cluster n1=http://n1:2380,n2=http://n2:2380,n3=http://n3:2380 \
      --initial-cluster-state new --initial-cluster-token kvraft
done
```

Do not sleep and hope the cluster formed; **wait for** a healthy node, which polls and gives up loudly
rather than hanging forever:

```console runnable
$ wait-for --timeout 90 -- docker exec n1 etcdctl endpoint health
```

## Watch a write become a committed, applied entry

`endpoint status --cluster` prints each node's view of the Raft. The columns `RAFT INDEX` and
`RAFT APPLIED INDEX` are the two numbers from the section above: how far the log is committed, and how
far this node has applied into its state machine. Read them before you write anything:

```console runnable
$ docker exec n1 etcdctl endpoint status --cluster -w table
+----------------+------------------+---------+---------+-----------+------------+-----------+------------+--------------------+--------+
|    ENDPOINT    |        ID        | VERSION | DB SIZE | IS LEADER | IS LEARNER | RAFT TERM | RAFT INDEX | RAFT APPLIED INDEX | ERRORS |
+----------------+------------------+---------+---------+-----------+------------+-----------+------------+--------------------+--------+
| http://n1:2379 |  eba8d433362de86 |  3.5.17 |   20 kB |      true |      false |         2 |          9 |                  9 |        |
| http://n3:2379 | 45a9ebf63f061353 |  3.5.17 |   20 kB |     false |      false |         2 |          9 |                  9 |        |
| http://n2:2379 | af92a28c2c7ebd3d |  3.5.17 |   20 kB |     false |      false |         2 |          9 |                  9 |        |
+----------------+------------------+---------+---------+-----------+------------+-----------+------------+--------------------+--------+
```

Now write three keys through the cluster. Each `put` becomes one log entry; the leader commits it on a
majority and acknowledges, and every node applies it to its map:

```console runnable
$ docker exec n1 etcdctl put score 42
OK
$ docker exec n1 etcdctl put user alice
OK
$ docker exec n1 etcdctl del score
1
```

Read the status again and the `RAFT INDEX` has climbed by at least three -- one per write -- on every
node, and every node's `RAFT APPLIED INDEX` has caught up to it. That is the commit index advancing and
the apply loop draining it, exactly as your `drive_state_machine` does:

```console runnable
$ docker exec n1 etcdctl endpoint status --cluster -w table
+----------------+------------------+---------+---------+-----------+------------+-----------+------------+--------------------+--------+
|    ENDPOINT    |        ID        | VERSION | DB SIZE | IS LEADER | IS LEARNER | RAFT TERM | RAFT INDEX | RAFT APPLIED INDEX | ERRORS |
+----------------+------------------+---------+---------+-----------+------------+-----------+------------+--------------------+--------+
| http://n1:2379 |  eba8d433362de86 |  3.5.17 |   20 kB |      true |      false |         2 |         12 |                 12 |        |
| http://n3:2379 | 45a9ebf63f061353 |  3.5.17 |   20 kB |     false |      false |         2 |         12 |                 12 |        |
| http://n2:2379 | af92a28c2c7ebd3d |  3.5.17 |   20 kB |     false |      false |         2 |         12 |                 12 |        |
+----------------+------------------+---------+---------+-----------+------------+-----------+------------+--------------------+--------+
```

The real proof is in the state machines, not the indices. Ask each node for its **own local** copy of
the map, with a serializable read (`--consistency=s`), which answers from that node's applied state
without consulting the leader. If state-machine replication worked, all three agree, because all three
replayed the same committed log through the same `apply`:

```console runnable
$ for n in n1 n2 n3; do echo "$n: user=$(docker exec $n etcdctl get user --consistency=s --print-value-only) score=[$(docker exec $n etcdctl get score --consistency=s --print-value-only)]"; done
n1: user=alice score=[]
n2: user=alice score=[]
n3: user=alice score=[]
```

Every node reports `user=alice` and an empty `score` -- `score` was set to 42 and then deleted, and the
delete, being later in the one agreed order, wins everywhere. No node was told the answer; each computed
it from the same log. That is the store working.

```console runnable
$ docker rm -f n1 n2 n3
n1
n2
n3
$ docker network rm kvraft
kvraft
```

## What you have, and what is missing

You have a replicated key-value store: a Raft log that fixes one order for every write, and a state
machine on each node that replays the committed part of that log into an identical map. The copies stay
in step not because anything compares them but because they consume the same committed entries in the
same order -- the single discipline that makes replication reducible to log shipping.

Two things are still missing, and they are the next two lessons. First, a follower's applied state can
lag the committed log, so a read from the wrong node can be stale; a client that needs the latest value
has to route its reads so they reflect every committed write. Second, the whole design rests on the
leader, and you have not yet taken the leader away while a write is in flight. Those are linearizable
reads and surviving a leader kill, in that order.

```quiz
id: wtr-smr
question: "What makes state-machine replication produce identical copies on every node?"
options:
  - text: "Every node applies the same committed entries in the same order to a deterministic state machine, so each reaches the same state without any further coordination"
    correct: true
  - text: "The nodes periodically compare their maps and copy over any differences they find"
    correct: false
  - text: "The leader computes the result and sends the finished map to each follower"
    correct: false
  - text: "Each node reads from a single shared disk, so there is really only one copy"
    correct: false
explain: "State-machine replication rests on determinism plus a shared order of inputs: feed every copy of a deterministic program the same inputs in the same sequence and they all end in the same state, with no diffing, no shipping of finished state, and no shared storage. The Raft log supplies the shared order and the apply function is the deterministic program. That separation -- the log decides order, the state machine decides meaning -- is what lets replication reduce to shipping and replaying a log."
```

```quiz
id: wtr-commit-vs-apply
question: "A Raft entry at index i is committed and acknowledged to the client. What does that tell you about whether every node has applied it to its key-value map?"
options:
  - text: "Nothing directly: committed means a majority has the entry in its log, while applied means a particular node has folded it into its map, and a follower can still be a few entries behind on applying"
    correct: true
  - text: "Every node has applied it, because commit and apply are the same step"
    correct: false
  - text: "No node has applied it yet; applying only happens when a client reads the key"
    correct: false
  - text: "Only the leader has applied it, and followers never apply entries, they only store the log"
    correct: false
explain: "Committed is a property of the log -- a majority holds the entry, so it is permanent and the client can be told OK. Applied is a property of one node's state machine -- it has run the entry through apply and the value is now visible in its local map. They converge, but a follower that is a little behind on draining its commit index into the map is committed-but-not-yet-applied there, which is exactly why a local read from such a follower can be stale and why linearizable reads are the next lesson. Followers absolutely do apply entries; that is how their copies stay identical."
```

```quiz
id: wtr-only-committed
question: "Why must a node apply only committed entries to its state machine, and never the uncommitted tail of its log?"
options:
  - text: "An uncommitted entry can still be overwritten by a future leader; applying it early would put a write into the map that the cluster never agreed to and may roll back"
    correct: true
  - text: "Uncommitted entries are encrypted and cannot be read until they commit"
    correct: false
  - text: "Applying uncommitted entries is faster but uses too much memory"
    correct: false
  - text: "There is no real reason; applying the whole log immediately would also be correct"
    correct: false
explain: "Only committed entries are permanent -- present on a majority, so no future leader can erase them. The uncommitted tail is provisional: a leader change can discard it and replace it with different entries at the same indices. If a node applied that tail into its map and the entries were then rolled back, its state machine would hold writes the cluster never committed, and the copies would diverge. The commit index is the exact boundary between provisional and permanent, which is why the apply loop is bounded by it."
```

```mistakes
- mistake: "Applying a log entry to the state machine as soon as the node receives it, before it is committed"
  fix: "A received entry may be uncommitted tail that a new leader overwrites. Apply only up to the commit index, in order, so the map never holds a write the cluster did not agree to. The apply loop is bounded by commit_index for precisely this reason."
- mistake: "Treating committed and applied as the same moment, so a read from any node is assumed fresh"
  fix: "Committed means a majority has the entry in its log; applied means one node has folded it into its map. A follower can lag on applying, so a local read there can miss a committed write. If a read must reflect the latest committed value, it needs the linearizable path, not just any node's local state."
- mistake: "Letting the state machine do something non-deterministic -- a wall-clock timestamp, a random id, iteration order that varies"
  fix: "State-machine replication only yields identical copies if apply is deterministic. Any input that differs between nodes must be baked into the log entry by the leader before it is replicated, never computed independently during apply, or the copies silently diverge."
- mistake: "Having followers rebuild their map by asking the leader for the finished state instead of replaying the log"
  fix: "The copies stay identical because every node replays the same committed log through the same apply, not because anyone ships finished state around. Shipping state reintroduces the coordination the log was there to avoid and loses the ordering that makes a delete land after its put."
```

## Practice

```task
id: xwtr-apply-everywhere
title: "Prove every node applied the same committed log"
goal: |
  The setup has built the `kvraft-node` image and brought up a healthy three-node cluster -- `n1`,
  `n2`, `n3` on the network `kvraft`, each launched with `--cap-add NET_ADMIN`. It has truncated
  `/tmp/evidence.jsonl`.

  Write a short sequence of operations through the cluster, then prove that every node's state machine
  reached the same state by reading each node's own local (serializable) copy -- not by trusting the
  leader.

  1. Through any node, write these three operations in this order: `put color green`, `put color blue`,
     `put shape square`. The final agreed state is therefore `color=blue` and `shape=square`.
  2. Wait until all three nodes have applied the writes -- poll, do not sleep -- so no node is still
     behind on its apply loop.
  3. For each node, read `color` and `shape` with a serializable read (`--consistency=s`), which answers
     from that node's own applied state. For each node whose local state is exactly `color=blue` and
     `shape=square`, capture the event `applied` with field `node=<name>`. All three should be captured.

  The per-node applied state is what you assert on; capture it with `cap` and assert the invariant with
  `assert-evidence`.
hints:
  - "Write through any node, e.g. `docker exec n1 etcdctl put color green` and so on, in order."
  - "A serializable read from a specific node: `docker exec n2 etcdctl get color --consistency=s --print-value-only` returns n2's own applied value."
  - "Wait for convergence by polling that a node's serializable read of color equals blue: `wait-for --timeout 20 -- sh -c '[ \"$(docker exec n3 etcdctl get color --consistency=s --print-value-only)\" = blue ]'`."
  - "Loop over n1 n2 n3; when a node's color is blue and shape is square, `cap applied node=$n`. Assert with `assert-evidence applied --count 3`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f n1 n2 n3 >/dev/null 2>&1 || true
  docker network rm kvraft >/dev/null 2>&1 || true
  if ! docker image inspect kvraft-node >/dev/null 2>&1; then
    docker build -t kvraft-node - <<'DOCKER'
  FROM debian:bookworm-slim
  RUN apt-get update && apt-get install -y --no-install-recommends iproute2 iptables ca-certificates && rm -rf /var/lib/apt/lists/*
  COPY --from=quay.io/coreos/etcd:v3.5.17 /usr/local/bin/etcd /usr/local/bin/etcdctl /usr/local/bin/
  DOCKER
  fi
  docker network create kvraft >/dev/null
  for N in n1 n2 n3; do
    docker run -d --name "$N" --network kvraft --cap-add NET_ADMIN kvraft-node \
      etcd --name "$N" --data-dir /data \
        --listen-client-urls http://0.0.0.0:2379 --advertise-client-urls "http://$N:2379" \
        --listen-peer-urls http://0.0.0.0:2380 --initial-advertise-peer-urls "http://$N:2380" \
        --initial-cluster n1=http://n1:2380,n2=http://n2:2380,n3=http://n3:2380 \
        --initial-cluster-state new --initial-cluster-token kvraft >/dev/null
  done
  wait-for --timeout 90 -- docker exec n1 etcdctl endpoint health
checks:
  - name: "all three nodes applied the same committed log"
    run: assert-evidence applied --count 3 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the agreed final state is correct on a survivor's local read"
    run: docker exec n2 etcdctl get color --consistency=s --print-value-only
    expect: blue
    within: 20
  - name: "the second key is present everywhere too"
    run: docker exec n3 etcdctl get shape --consistency=s --print-value-only
    expect: square
    within: 20
solution: |
  docker exec n1 etcdctl put color green >/dev/null
  docker exec n1 etcdctl put color blue >/dev/null
  docker exec n1 etcdctl put shape square >/dev/null
  for n in n1 n2 n3; do
    wait-for --timeout 20 -- sh -c "[ \"\$(docker exec $n etcdctl get color --consistency=s --print-value-only)\" = blue ]"
  done
  for n in n1 n2 n3; do
    c=$(docker exec "$n" etcdctl get color --consistency=s --print-value-only 2>/dev/null)
    s=$(docker exec "$n" etcdctl get shape --consistency=s --print-value-only 2>/dev/null)
    [ "$c" = "blue" ] && [ "$s" = "square" ] && cap applied node="$n"
  done
```

The store is assembled: one log, one order, and a state machine on every node that replays the committed
part of it into the same map. The next lesson sits a client in front of this and confronts the gap
between committed and applied -- how to read a value and be certain it reflects every write the cluster
has agreed to, even when the node you happen to ask is behind.
