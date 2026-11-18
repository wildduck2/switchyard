---
id: no-total-order
title: "No total order"
summary: "A total order over a whole topic -- a single sequence that says record A came before record B for every pair -- exists in Kafka only when the topic has one partition, because one partition is one log with one sequence of offsets. The moment you add partitions for parallelism you give up the global order: there is no cross-partition offset, no trustworthy cross-partition clock, and any attempt to merge the partitions into one order reintroduces the single bottleneck you split to avoid. This lesson shows the one-partition total order and the multi-partition parallel-but-unordered topic side by side, and argues that the order you usually need is per-key, not global."
minutes: 28
objectives:
  - "Explain why a topic-wide total order exists only with a single partition, and what that costs in throughput and parallelism"
  - "Show that a multi-partition topic has independent per-partition offset sequences and no global sequence number"
  - "Argue why merging partitions into a total order after the fact needs a single sequencer or a trustworthy global clock, neither of which is cheap"
  - "Decide when global total order is genuinely required versus when per-key order is what the use case actually needs"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Ordering Guarantees and Total Order Broadcast"
    url: https://dataintensive.net/
  - title: "Apache Kafka Documentation -- Design: ordering and throughput"
    url: https://kafka.apache.org/documentation/#design
resources:
  - title: "Kafka: The Definitive Guide, 2nd ed"
    url: https://www.oreilly.com/library/view/kafka-the-definitive/9781492043072/
    kind: book
  - title: "Apache Kafka -- kafka-producer-perf-test tool"
    url: https://kafka.apache.org/documentation/#basic_ops_producer
    kind: docs
---

Two lessons in, the shape of the trade is clear enough to name directly. Ordering lives inside a
partition. A **total order** -- one sequence that places every record in the topic relative to every
other -- is a topic-wide property, and Kafka gives it to you under exactly one condition: the topic
has a single partition. One partition is one append-only log with one sequence of offsets, and that
sequence *is* the total order. Offset 7 came after offset 6, for every record, for every consumer.
There is nothing to merge and no ambiguity, because there is only one log.

Add a second partition and the total order is gone, and not by a little. There is no cross-partition
offset -- `p0:5` and `p1:5` are two unrelated positions in two unrelated logs. There is no timestamp
you can trust to order them, because the earlier parts of this course showed that clocks on different
machines disagree and that you cannot measure the skew from a distance. And there is no consumer
setting that recovers a global order, because the order was never recorded; the broker sequenced each
partition alone and never compared across them. The global order is not hidden or expensive to
compute. It does not exist.

```mermaid
flowchart TB
  subgraph one["1 partition"]
    direction LR
    o["0 . 1 . 2 . 3 . 4 ->"]
    ot["TOTAL ORDER<br/>every record placed"]
  end
  subgraph many["N partitions"]
    direction LR
    p0["p0: 0 . 1 . 2 ->"]
    p1["p1: 0 . 1 ->"]
    p2["p2: 0 . 1 . 2 ->"]
    mt["PARALLELISM<br/>order only within each"]
  end
  one --> cost1["throughput capped at one log,<br/>one leader, one consumer"]
  many --> cost2["scales across brokers and<br/>consumers; no global order"]
```

## The two shapes, side by side

Start a broker and build both topics -- a single-partition `total` and a three-partition `spread`:

```console runnable
$ docker run -d --name broker apache/kafka:3.9.0
Unable to find image 'apache/kafka:3.9.0' locally
3.9.0: Pulling from apache/kafka
97fcc43849b8: Pull complete
84c2b7d3f792: Pull complete
cf04c63912e1: Pull complete
690c1c3c1231: Pull complete
f27d9152cbb6: Pull complete
663e63cf4841: Pull complete
5f47c5795013: Pull complete
912490122601: Pull complete
5ca870e21af1: Pull complete
57da4f9e99e1: Pull complete
b181a1e7c104: Download complete
Digest: sha256:fbc7d7c428e3755cf36518d4976596002477e4c052d1f80b5b9eafd06d0fff2f
Status: Downloaded newer image for apache/kafka:3.9.0
a15de7115ed8d99dd14b44f6778749a0d24979ccb459fa795d16b6feeba902c4
$ wait-for "docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list" --timeout 60
$ docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 \
    --create --topic total --partitions 1 --replication-factor 1
Created topic total.
$ docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 \
    --create --topic spread --partitions 3 --replication-factor 1
Created topic spread.
```

Produce the same six records to each, a clean sequence so the order is easy to read:

```console runnable
$ printf '1\n2\n3\n4\n5\n6\n' | docker exec -i broker \
    /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic total
$ printf '1\n2\n3\n4\n5\n6\n' | docker exec -i broker \
    /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic spread
```

The single-partition topic has one log, so its offsets are the total order and reading from the
beginning replays the sequence exactly:

```console runnable
$ docker exec broker /opt/kafka/bin/kafka-get-offsets.sh --bootstrap-server localhost:9092 \
    --topic total
total:0:6
$ docker exec broker /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 \
    --topic total --from-beginning --timeout-ms 8000
1
2
3
4
5
6
[2026-11-14 16:17:54,778] ERROR Error processing message, terminating consumer process:  (org.apache.kafka.tools.consumer.ConsoleConsumer)
org.apache.kafka.common.errors.TimeoutException
Processed a total of 6 messages
```

One offset line, `total:0:6`, and the values come back `1 2 3 4 5 6`. The three-partition topic has
three logs, three independent offset sequences each starting at 0, and no number that orders the
topic as a whole:

```console runnable
$ docker exec broker /opt/kafka/bin/kafka-get-offsets.sh --bootstrap-server localhost:9092 \
    --topic spread
spread:0:6
spread:1:0
spread:2:0
```

Three lines come back -- `spread:0:...`, `spread:1:...`, `spread:2:...` -- one per partition, each
with its own count. There is no `spread:6` that means "the sixth record of the topic," because the
topic has no sixth record in any global sense; it has three logs that were filled independently. Read
the whole topic and the six values arrive interleaved across the partitions in fetch order, not in
the `1 2 3 4 5 6` you sent:

```console runnable
$ docker exec broker /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 \
    --topic spread --from-beginning --timeout-ms 8000 \
    --property print.partition=true --property print.offset=true
Partition:0	Offset:0	1
Partition:0	Offset:1	2
Partition:0	Offset:2	3
Partition:0	Offset:3	4
Partition:0	Offset:4	5
Partition:0	Offset:5	6
[2026-11-14 16:18:13,805] ERROR Error processing message, terminating consumer process:  (org.apache.kafka.tools.consumer.ConsoleConsumer)
org.apache.kafka.common.errors.TimeoutException
Processed a total of 6 messages
```

## What a total order costs, measured

The single partition's total order is not free; it is a throughput ceiling. All writes to `total` go
to one leader broker and one log, so the topic's write rate is capped at what one partition can
sustain, no matter how many brokers the cluster has. The multi-partition topic spreads writes across
partitions and leaders, so its ceiling rises with the partition count. The producer perf tool makes
the gap visible -- run it against each topic and compare the records-per-second it reports:

```console runnable
$ docker exec broker /opt/kafka/bin/kafka-producer-perf-test.sh --topic total \
    --num-records 200000 --record-size 200 --throughput -1 \
    --producer-props bootstrap.servers=localhost:9092
18175 records sent, 3604.0 records/sec (0.69 MB/sec), 1591.6 ms avg latency, 3156.0 ms max latency.
82757 records sent, 16551.4 records/sec (3.16 MB/sec), 5041.2 ms avg latency, 6688.0 ms max latency.
200000 records sent, 13539.128080 records/sec (2.58 MB/sec), 6109.79 ms avg latency, 8990.00 ms max latency, 6619 ms 50th, 8675 ms 95th, 8899 ms 99th, 8976 ms 99.9th.
$ docker exec broker /opt/kafka/bin/kafka-producer-perf-test.sh --topic spread \
    --num-records 200000 --record-size 200 --throughput -1 \
    --producer-props bootstrap.servers=localhost:9092
110856 records sent, 22074.1 records/sec (4.21 MB/sec), 1058.0 ms avg latency, 1701.0 ms max latency.
200000 records sent, 27192.386132 records/sec (5.19 MB/sec), 1657.96 ms avg latency, 3208.00 ms max latency, 1564 ms 50th, 3070 ms 95th, 3172 ms 99th, 3205 ms 99.9th.
```

The exact numbers depend on the machine and are not the point; the shape is. One partition is one
log's worth of throughput, and that is the bill for a total order. If you ever find yourself wanting
both a global order and high throughput, you want two things that trade directly against each other,
and something has to give.

## Why you cannot cheaply merge it back

The obvious escape -- split for parallelism, then reassemble a total order in the consumer -- does
not work cheaply, for reasons this course has already built up:

- **Merge by a global sequence number.** Then something has to hand out that number, in order, to
  every record before it is produced. That something is a single sequencer, a single point that every
  write passes through -- which is the single-log bottleneck again, wearing a different hat.
- **Merge by timestamp.** Then you are trusting that clocks on different producers agree closely
  enough to order events that happened microseconds apart. The clocks lesson showed they do not, and
  that you cannot measure the skew remotely, so a timestamp merge silently reorders near-simultaneous
  events. (Spanner spends a hardware clock and a deliberate wait to make this safe; that is how
  expensive honest global ordering is.)
- **Buffer and sort.** Then you hold records back until you are sure nothing earlier is still coming,
  which on an open stream is never, so you add unbounded latency and still need one of the two
  mechanisms above to define "earlier."

Every road back to a total order runs through a single point or a trustworthy global clock, and the
whole reason you partitioned was to escape the first and the whole reason distributed systems are
hard is that you do not have the second.

```mermaid
stateDiagram-v2
  [*] --> NeedOrder
  NeedOrder --> PerKey: order is per entity<br/>(customer, account, device)
  NeedOrder --> Global: order is truly topic-wide<br/>(a single ledger)
  PerKey --> Keyed: key by the entity,<br/>many partitions, full parallelism
  Global --> OnePartition: single partition,<br/>accept the throughput ceiling
  Keyed --> [*]
  OnePartition --> [*]
```

## When you must pay, and when you do not

The honest move is to question the requirement before you pay for it, because global total order is
needed far less often than it is asked for. A single append-only ledger where every entry must have a
defined position relative to every other -- a general ledger, a sequence of blocks, a small
control-plane command stream -- genuinely needs a total order, and the right answer is a single
partition and a clear-eyed acceptance of its throughput ceiling. These streams are usually low volume
precisely because they are global, so the ceiling is not a problem.

Far more often, what sounds like "we need everything in order" means "we need each customer's events
in order," or each account's, or each device's. That is not a global total order; it is a **per-key
order**, and the last lesson showed it costs nothing -- key by the entity, use as many partitions as
you like, and get full parallelism with every entity's events perfectly ordered. The skill is telling
the two apart. Reach for a single partition only when the order that matters is genuinely over the
whole topic and no smaller key will do; otherwise find the key, and keep your parallelism.

```task
id: nto-total-vs-spread
title: "One partition orders, three partitions do not"
goal: |
  The setup has started a broker and created a single-partition topic `journal` and a three-partition
  topic `events`. Show the structural difference that decides whether a total order exists.

  1. Produce exactly these six records, in order, one per line, to `journal`: `a b c d e f`.
  2. Produce the same six records to `events`.
  3. The checks read the topics directly -- the logs are durable, so there is no race.

  You only need to produce the records. The point is not what you do but what the two topic shapes
  guarantee: `journal` has one log whose offsets are a total order, and `events` has three
  independent logs with no global sequence between them.
folder: /home/learner
setup: |
  docker rm -f broker >/dev/null 2>&1
  docker run -d --name broker apache/kafka:3.9.0 >/dev/null
  wait-for "docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list" --timeout 60
  docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --create --topic journal --partitions 1 --replication-factor 1 >/dev/null
  docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --create --topic events --partitions 3 --replication-factor 1 >/dev/null
hints:
  - "Produce with `printf 'a\\nb\\nc\\nd\\ne\\nf\\n' | docker exec -i broker /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic journal` and again for events."
  - "The single partition replays the exact send order on `kafka-console-consumer.sh --from-beginning --timeout-ms 8000`."
  - "`kafka-get-offsets.sh --topic events` prints one `events:P:count` line per partition; the partition numbers are a fixed 0, 1, 2 even though the counts vary."
checks:
  - name: "The single partition is a total order: send order comes back exactly"
    run: docker exec broker /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic journal --from-beginning --timeout-ms 8000 2>/dev/null
    expect: |
      a
      b
      c
      d
      e
      f
    within: 25
  - name: "The single partition ends at offset 6"
    run: docker exec broker /opt/kafka/bin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic journal
    expect: "journal:0:6"
    within: 25
  - name: "The three-partition topic has three independent logs, not one global sequence"
    run: "docker exec broker /opt/kafka/bin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic events | awk -F: '{print $2}' | sort"
    expect: |
      0
      1
      2
    within: 25
solution: |
  printf 'a\nb\nc\nd\ne\nf\n' | docker exec -i broker /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic journal
  printf 'a\nb\nc\nd\ne\nf\n' | docker exec -i broker /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic events
```

Clean up:

```console runnable
$ docker rm -f broker
broker
```

```quiz
id: nto-when-total
question: "Under what condition does a Kafka topic have a genuine total order over all its records?"
options:
  - text: "When it has a single partition, because one partition is one log whose offset sequence orders every record"
    correct: true
  - text: "Always, as long as every record carries a timestamp the consumer can sort by"
    correct: false
  - text: "When every record uses the same key, regardless of the partition count"
    correct: false
  - text: "When there is only one consumer reading the topic"
    correct: false
explain: "A total order is a single sequence over every record, and Kafka only maintains that within one log, which means one partition. Timestamps do not help because producer clocks disagree and cannot be compared remotely. A constant key does force everything into one partition and so does give a total order -- but by sending all traffic to one partition, which is the single-partition case in disguise, with the same throughput ceiling. One consumer changes nothing: the order has to exist in the logs, and above one partition it does not."
```

```quiz
id: nto-cost
question: "Why does a single-partition topic cap throughput no matter how large the Kafka cluster is?"
options:
  - text: "All writes go to that one partition's single leader and single log, so the ceiling is one partition's capacity and extra brokers cannot share the load"
    correct: true
  - text: "Single-partition topics disable batching, which is the only way Kafka gets throughput"
    correct: false
  - text: "A single partition forces synchronous replication to every broker, which is slow"
    correct: false
  - text: "There is no cap; a single partition scales with the cluster like any other topic"
    correct: false
explain: "A partition has one leader broker that takes all of its writes, and a topic's write capacity is the sum over its partitions. With one partition that sum is one partition's worth, and adding brokers cannot help because they hold no part of that single log. That ceiling is exactly the price of the total order a single partition gives you, which is why global ordering and high throughput pull against each other."
```

```quiz
id: nto-merge
question: "A team splits a stream into partitions for throughput, then wants to reassemble a total order in the consumer. Why is there no cheap way to do it?"
options:
  - text: "Every method needs either a single sequencer that all writes pass through, or a trustworthy global clock -- the first is the bottleneck they split to avoid, and the second does not exist in a distributed system"
    correct: true
  - text: "Kafka hides the global offsets for licensing reasons, so the consumer cannot read them"
    correct: false
  - text: "Consumers are single-threaded, so sorting is too slow to keep up with the stream"
    correct: false
  - text: "It is cheap: the consumer just sorts each batch by offset before processing"
    correct: false
explain: "To order records across partitions you need a shared notion of 'before'. A global sequence number means a single point assigning it in order -- the single-log bottleneck again. A timestamp merge trusts clocks that disagree and whose skew you cannot measure remotely, so it silently reorders close events. Buffering and sorting needs one of those two to define 'earlier' and adds unbounded latency on an open stream. Sorting by offset does nothing, because offsets are per partition and not comparable across them."
```

```quiz
id: nto-per-key
question: "A product owner says 'all events must be processed in order.' What is the first question to ask, and the usual answer?"
options:
  - text: "Ask whether the order is truly topic-wide or per-entity; it is almost always per-entity, which a partition key gives you with full parallelism and no single-partition ceiling"
    correct: true
  - text: "Ask how many partitions they want, then set that many and key everything the same"
    correct: false
  - text: "Ask for the retention period, since order depends on how long records are kept"
    correct: false
  - text: "No question needed: always use a single partition, because that is the only safe default"
    correct: false
explain: "Global total order is requested far more often than it is needed. 'In order' usually means each customer's or account's or device's events in order, which is a per-key order -- key by the entity, use many partitions, and get full parallelism with every entity's events perfectly sequenced. A genuine topic-wide order (a single ledger, a command stream) does need one partition and its ceiling, but those streams are low volume precisely because they are global. Telling the two apart is the whole skill; defaulting to one partition throws away scale you did not need to spend."
```
