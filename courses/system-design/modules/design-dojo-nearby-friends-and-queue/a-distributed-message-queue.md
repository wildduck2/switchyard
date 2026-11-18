---
id: a-distributed-message-queue
title: "A distributed message queue"
summary: "A message queue makes two promises that sound simple and fight each other at scale: it will not lose your message, and it will keep your messages in order. This capstone builds a scaled-down version of both over Redis -- partitions that give per-key order and a replica that gives durability -- and then proves the promises instead of asserting them. You route messages to partitions by key so that one key's messages stay in order, replicate the whole queue to a follower, kill the leader mid-flight, promote the follower, and show on captured evidence that every message survived and each key's order held. That is a distributed message queue defended the way this course grades: by building it and measuring what it guarantees."
minutes: 36
objectives:
  - "State the two core guarantees of a message queue -- no loss and ordering -- and why ordering is only per partition"
  - "Partition a queue by key so that all of one key's messages land on one partition and keep their order"
  - "Replicate the queue to a follower and promote it when the leader dies"
  - "Prove at-least-once delivery across a leader failure on captured evidence, losing nothing"
  - "Prove per-key order survives the failover, not just that the messages are present"
sources:
  - title: "System Design Interview, vol 2 -- Distributed Message Queue (Chapter 4)"
    url: https://bytebytego.com/
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Log and Message Brokers"
    url: https://dataintensive.net/
resources:
  - title: "Redis replication"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/replication/
    kind: reference
  - title: "Kafka: The Definitive Guide, 2nd ed -- Replication and Reliable Data Delivery"
    url: https://www.confluent.io/resources/kafka-the-definitive-guide/
    kind: book
---

A message queue sits between a producer that is fast and a consumer that is slow, or between a service
that is up and one that is down, and absorbs the difference. Its value is two promises. The first is
**durability**: once the queue accepts a message, it will not lose it, even if a node dies. The second
is **ordering**: messages come out in a defined order, not a random shuffle. Both promises are easy on
one node that never fails and surprisingly hard the moment you make the queue distributed, because the
two mechanisms you reach for -- partitioning for throughput and replication for durability -- each bend
one of the promises.

Partitioning is how a queue scales past one node: split the messages across several partitions, each
an independent ordered log, and you get the combined throughput of all of them. The catch is that
**ordering is only ever per partition**. There is no cheap global order across partitions, because
that would require coordination on every message, which is the throughput you were trying to buy back.
So a real queue gives you a weaker, usable promise: pick a **key** for each message, route all
messages with the same key to the same partition, and that key's messages stay in order relative to
each other. Order within a key, not across the whole queue. That is the promise Kafka makes, and it is
enough for almost everything, because the things that must be ordered -- all events for one user, one
account, one device -- share a key.

```mermaid
flowchart TB
  P["producer"] --> R{"route by key:<br/>hash(key) mod 3"}
  R -->|alice| P0["partition 0<br/>alice:0 alice:1 alice:2 ..."]
  R -->|bob| P1["partition 1<br/>bob:0 bob:1 bob:2 ..."]
  R -->|carol| P2["partition 2<br/>carol:0 carol:1 ..."]
  P0 --> O["order holds within a key,<br/>not across partitions"]
  P1 --> O
  P2 --> O
```

## Partitions that keep a key in order

Build the queue scaled down. A partition is an ordered list: the producer appends to the tail with
`RPUSH`, a consumer takes from the head with `LPOP`, and `LRANGE` reads the whole partition back in
exactly the order things were appended. Three lists are three partitions. A real queue would use an
append-only log with offsets -- the module on the log built one -- but a list has the one property this
lesson is about: it preserves insertion order, so it is honest about ordering while staying small
enough to read in a check. Route by hashing the key, the same `cksum mod 3` the ring lessons used:

```console runnable
$ docker network create mq
8bdc0e60a3afafc89f8a3bc52ea0fda22586ffac6be3f488a52c938b3b6c6404
$ docker run -d --name lead --network mq redis:7-alpine
098220d4dc7790601f8264ee5c2111517e2bea6a2389a1add58a16dad61fe5a3
$ wait-for --timeout 30 -- docker exec lead redis-cli PING
```

Produce three keys, five messages each, round-robin so the sequence numbers interleave across
partitions the way a real stream of mixed traffic would:

```console runnable
$ for seq in 0 1 2 3 4; do \
    for key in alice bob carol; do \
      h=$(( $(printf '%s' "$key" | cksum | cut -d' ' -f1) % 3 )); \
      docker exec lead redis-cli RPUSH part$h "$key:$seq" >/dev/null; \
    done; \
  done
```

`alice` hashes to partition 0, `bob` to 1, `carol` to 2, so here each key owns a partition. Read one
partition back and its key's messages are in the order they were sent:

```console runnable
$ docker exec lead redis-cli LRANGE part0 0 -1
alice:0
alice:1
alice:2
alice:3
alice:4
```

That prints `alice:0 alice:1 alice:2 alice:3 alice:4`, top to bottom. The queue did not sort them; the
log preserved the order they arrived in, which is all ordering ever is -- a promise not to reshuffle.
Two different keys that happened to share a partition would interleave, but each key's own subsequence
would still be in order, because appends never jump the line.

## Replication that survives the leader dying

Ordering is half the promise. Durability is the other half, and durability means a message outlives the
node that first accepted it. Add a follower that replicates the leader. Redis does this with one
directive: the follower connects to the leader, copies its whole keyspace, and then streams every
subsequent write, so the follower is a live second copy of all three partitions.

```console runnable
$ docker run -d --name repl --network mq redis:7-alpine redis-server --replicaof lead 6379
515899d08b5ccf63315782fc59ab67202538c07d98764ea17b96c43188948da9
$ wait-for --timeout 30 -- docker exec repl redis-cli PING
```

Wait for the follower to catch up -- do not assume replication is instant. Poll until the follower
holds all fifteen messages across the three partitions, which is the readiness condition that matters
here:

```console runnable
$ wait-for --timeout 30 -- sh -c 't=0; for p in 0 1 2; do n=$(docker exec repl redis-cli LLEN part$p); t=$((t+n)); done; test "$t" -eq 15'
```

Now the dangerous part, which is the only honest way to test durability: kill the leader. `docker stop`
is a clean death -- the leader is gone, its name stops resolving, and the follower is on its own. A
replica that is still following a dead leader is read-only and useless for writes, so promote it to a
standalone master with `REPLICAOF NO ONE`, which is exactly what an automated failover does after its
failure detector fires:

```console runnable
$ docker stop lead
lead
$ docker exec repl redis-cli REPLICAOF NO ONE
OK
$ docker exec repl redis-cli INFO replication | grep '^role:'
role:master
```

The follower now reports `role:master`. Read the partitions back from it and every message is there,
in order, although the node that first accepted them is dead:

```console runnable
$ docker exec repl redis-cli LRANGE part0 0 -1
alice:0
alice:1
alice:2
alice:3
alice:4
```

That is durability made concrete. The leader accepting a message was not the same as the message being
safe; the message became safe when the follower had a copy. This is the acknowledged-write question
the replication part dwelt on: if the producer had been told "accepted" the instant the leader had it
but before the follower did, a leader crash in that window would have lost an acknowledged message.
The order of operations -- replicate, then acknowledge -- is the whole durability guarantee, and it is
why a queue that acknowledges before replicating is lying about not losing messages.

```mermaid
sequenceDiagram
  participant Pr as producer
  participant L as leader
  participant F as follower
  participant C as consumer
  Pr->>L: RPUSH alice:3
  L->>F: replicate alice:3
  Note over L,F: follower now holds all 15
  Note over L: leader crashes (docker stop)
  C->>F: promote (REPLICAOF NO ONE)
  C->>F: LRANGE part0 -> alice:0..4 in order
  Note over C: nothing lost, order held
```

## Prove it, do not claim it

A capstone is graded on evidence. Each message's survival across the failover is a transient fact -- it
depends on whether replication had caught up at the instant the leader died -- so you capture whether
each expected message is present on the promoted follower, then assert the invariants over the record.
The delivery invariant is at-least-once: every one of the fifteen messages is present and none is
missing. The ordering invariant is per-key: read a key's partition and its sequence numbers come out
strictly increasing, the order they were produced. Assert both, and you have proven the two promises
the queue exists to make, under the one event -- a node death -- that tests whether they were real.

```task
id: xmq-survive-the-leader
title: "Kill the leader and prove the queue kept its promises"
goal: |
  The setup has built a docker network `mq`, a leader Redis `lead`, and a follower Redis `repl` that
  is replicating `lead`. Both are empty and reachable. Build the partitioned queue, replicate it, kill
  the leader, and prove nothing was lost and order held.

  1. Produce fifteen messages: for each `seq` in 0..4, and each `key` in `alice`, `bob`, `carol`,
     route the key to a partition with `h = cksum(key) mod 3` and append `"<key>:<seq>"` to the list
     `part<h>` on the leader with `RPUSH`.
  2. Wait until the follower holds all fifteen messages across `part0`, `part1`, `part2`.
  3. Stop the leader with `docker stop lead`, then promote the follower with
     `REPLICAOF NO ONE`.
  4. On the promoted follower, for each of the fifteen expected `"<key>:<seq>"` messages, check whether
     it is present in its partition and capture the event `deliver` with `found=1` if present, else
     `found=0`.

  Capture each presence check with `cap` so the checks assert delivery over the record, not over the
  live store, and read the order back directly from the follower.
folder: /home/learner/lab/dojo/queue
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f lead repl >/dev/null 2>&1 || true
  docker network rm mq >/dev/null 2>&1 || true
  docker network create mq >/dev/null
  docker run -d --name lead --network mq redis:7-alpine >/dev/null
  mkdir -p /home/learner/lab/dojo/queue
  wait-for --timeout 30 -- docker exec lead redis-cli PING
  docker run -d --name repl --network mq redis:7-alpine redis-server --replicaof lead 6379 >/dev/null
  wait-for --timeout 30 -- docker exec repl redis-cli PING
hints:
  - "Partition of a key: h=$(( $(printf '%s' \"$key\" | cksum | cut -d' ' -f1) % 3 )). Append with docker exec lead redis-cli RPUSH part$h \"$key:$seq\"."
  - "Wait for the follower to catch up before killing the leader: poll until the three LLENs on repl sum to 15."
  - "After docker stop lead, run docker exec repl redis-cli REPLICAOF NO ONE to make the follower a writable, standalone master."
  - "Presence of a message: docker exec repl redis-cli LRANGE part$h 0 -1 | grep -qx \"$key:$seq\" && cap deliver found=1 || cap deliver found=0, with key= and seq= fields too."
checks:
  - name: "the leader is actually down -- the test means something"
    run: docker inspect -f '{{.State.Running}}' lead
    expect: "false"
  - name: "the follower was promoted to a standalone master"
    run: docker exec repl redis-cli INFO replication | grep -q '^role:master' && echo CONFIRMED
    expect: CONFIRMED
  - name: "nothing was lost across the failover -- no message missing"
    run: assert-evidence deliver --where found=0 --count 0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "every message survived -- all fifteen present"
    run: assert-evidence deliver --where found=1 --min 15 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "alice's order held through the failover"
    run: "H=$(( $(printf '%s' alice | cksum | cut -d' ' -f1) % 3 )); docker exec repl redis-cli LRANGE part$H 0 -1 | grep '^alice:' | cut -d: -f2 | paste -sd' ' -"
    expect: "0 1 2 3 4"
solution: |
  for seq in 0 1 2 3 4; do
    for key in alice bob carol; do
      h=$(( $(printf '%s' "$key" | cksum | cut -d' ' -f1) % 3 ))
      docker exec lead redis-cli RPUSH part$h "$key:$seq" >/dev/null
    done
  done
  wait-for --timeout 30 -- sh -c 't=0; for p in 0 1 2; do n=$(docker exec repl redis-cli LLEN part$p); t=$((t+n)); done; test "$t" -eq 15'
  docker stop lead
  docker exec repl redis-cli REPLICAOF NO ONE
  : > /tmp/evidence.jsonl
  for seq in 0 1 2 3 4; do
    for key in alice bob carol; do
      h=$(( $(printf '%s' "$key" | cksum | cut -d' ' -f1) % 3 ))
      if docker exec repl redis-cli LRANGE part$h 0 -1 | grep -qx "$key:$seq"; then
        cap deliver key="$key" seq="$seq" found=1
      else
        cap deliver key="$key" seq="$seq" found=0
      fi
    done
  done
```

Clean up:

```console runnable
$ docker rm -f lead repl
lead
repl
$ docker network rm mq
mq
```

You built a distributed message queue the only way this course accepts: partitions that give per-key
order, a replica that gives durability, and a kill that proves both held when the leader died. The
promises were not asserted from a diagram -- they were measured on captured evidence after a real
failure. The parts that a production queue adds on top of this -- consumer groups tracking offsets so a
restarted consumer resumes, acknowledgements that drive at-least-once versus at-most-once, and
automatic failover that promotes the follower without a human -- are each a module you have already
done. This capstone is where they come together into a thing that survives being hit.

```quiz
id: mq-per-partition-order
question: "A distributed queue partitions messages across nodes for throughput. What happens to the ordering guarantee, and how is it made usable?"
options:
  - text: "Ordering becomes per-partition, not global; you pick a key per message and route all messages with the same key to the same partition, so that key's messages stay in order relative to each other"
    correct: true
  - text: "Ordering is unaffected; partitions are kept in lockstep so the global order is preserved for free"
    correct: false
  - text: "Ordering is lost entirely; a partitioned queue can make no ordering promise of any kind"
    correct: false
  - text: "Ordering is preserved globally by timestamping every message and sorting on the consumer"
    correct: false
explain: "A global order across partitions would require coordination on every message, which cancels the throughput that partitioning buys, so no high-throughput queue offers it. The usable promise is weaker and sufficient: route by key, and all messages sharing a key land on one partition, which is an ordered log, so that key's messages keep their relative order. Everything that genuinely must be ordered -- all events for one user, account or device -- shares a key, so per-key order is almost always the order you actually needed."
```

```quiz
id: mq-ack-after-replicate
question: "The queue acknowledges a write to the producer only after the follower has a copy, not when the leader first accepts it. Why does the order of those two steps matter?"
options:
  - text: "If the producer were told 'accepted' before the follower had the message, a leader crash in that window would lose a message the producer believes is safe; replicating before acknowledging is what makes 'we will not lose it' true"
    correct: true
  - text: "It does not matter; the message is safe as soon as the leader has it in memory"
    correct: false
  - text: "Acknowledging first is faster and just as safe, because the follower always catches up eventually"
    correct: false
  - text: "The order only matters for ordering, not for durability"
    correct: false
explain: "Durability is a promise about acknowledged writes: a message the producer was told is safe must survive a node death. If the leader acknowledges before the follower has replicated, there is a window where the producer thinks the message is durable but only one copy exists, and a leader crash in that window loses an acknowledged message -- the queue lied. Replicating first, then acknowledging, closes the window: by the time the producer hears 'accepted', a second copy exists. That ordering is the entire durability guarantee, which is why this lab waits for the follower to hold all fifteen before trusting the kill."
```

```quiz
id: mq-prove-not-claim
question: "Why does the lab capture each message's presence on the promoted follower and assert over the evidence, rather than just reading the partitions once after the failover?"
options:
  - text: "Whether a given message survived depends on whether replication had caught up at the instant the leader died, so the fact is transient; capturing it makes a stable record over which you can assert the invariants 'nothing missing' and 'all fifteen present'"
    correct: true
  - text: "Reading the partitions once is impossible after a failover because the follower is read-only"
    correct: false
  - text: "assert-evidence is the only command allowed to run after docker stop"
    correct: false
  - text: "Capturing evidence automatically re-replicates any messages that were lost"
    correct: false
explain: "The point of the drill is the failure, and the failure is timing-dependent: a message is safe only if it replicated before the crash, so observing survival is observing a race. The evidence contract separates capture from assertion -- record whether each expected message is present as a line of evidence, then assert the stable invariants (found=0 count 0 means nothing was lost, found=1 min 15 means everything survived) over the record. The waits before the kill are what make the outcome deterministic; the evidence is what lets you prove it the same way every chaos drill in the course does."
```

```mistakes
- mistake: "Promising a single global order across all partitions"
  fix: "A global order needs coordination on every message, which cancels the throughput partitioning exists to provide. Offer per-key order instead: route by key so all of one key's messages share one partition and keep their relative order. Order the things that must be ordered by giving them the same key; do not promise an order across keys you cannot cheaply keep."
- mistake: "Acknowledging a write as soon as the leader accepts it"
  fix: "The leader having a message is not the message being safe. If you acknowledge before the follower has replicated, a leader crash in that window loses a message the producer believes is durable. Replicate first, then acknowledge, so that by the time the producer hears 'accepted' a second copy exists."
- mistake: "Testing durability without actually killing a node"
  fix: "A queue that has never lost its leader has never been tested. Kill the leader for real, promote the follower, and read the messages back from it -- that is the only evidence that the replica was a live copy and not a hopeful setting. Assert the leader is genuinely down so the survival you measured means something."
- mistake: "Proving the messages are present but not that their order survived"
  fix: "Durability and ordering are two separate promises, and a failover can keep one while breaking the other. Assert both: that every message is present (nothing lost) and that each key's sequence numbers come out strictly increasing on the promoted follower (order held). Presence alone is half a proof."
```
