---
id: ordering-within-a-partition
title: "Ordering within a partition"
summary: "A Kafka topic is not one log. It is a fixed set of partitions, each an independent append-only sequence, and the only ordering guarantee the broker makes is scoped to a single partition: messages appended to partition P are handed to a consumer in the exact order they were appended, numbered by a per-partition offset that only ever goes up. Across partitions there is no order at all. This lesson builds a one-partition topic and reads the offsets back in order, then a three-partition topic to see the guarantee stop at the partition boundary."
minutes: 30
objectives:
  - "Explain that a topic is a set of independent partitions and that ordering is a per-partition, not a per-topic, guarantee"
  - "Read the per-partition offset of each record and show it increases monotonically in append order"
  - "Show that a consumer reading one partition sees records in offset order, and that records in different partitions have no defined order between them"
  - "State the guarantee precisely: same partition means ordered, different partition means unordered, and nothing the broker does changes that"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Partitioned Logs"
    url: https://dataintensive.net/
  - title: "Apache Kafka Documentation -- Design and Guarantees"
    url: https://kafka.apache.org/documentation/#intro_concepts_and_terms
resources:
  - title: "Kafka: The Definitive Guide, 2nd ed"
    url: https://www.oreilly.com/library/view/kafka-the-definitive/9781492043072/
    kind: book
  - title: "Apache Kafka -- kafka-console-consumer tool"
    url: https://kafka.apache.org/documentation/#basic_ops_consumer
    kind: docs
---

The word "topic" invites a wrong picture. You imagine a single ordered stream, like a chat log: you
append to the bottom, everyone reads top to bottom, and the order is obvious because there is only
one place to put things. That picture is wrong in exactly the way that matters, and getting it right
is most of what this module is about.

A topic is a set of **partitions**. The number is fixed when you create the topic, and each
partition is a separate append-only log with its own file, its own leader broker, and its own
sequence of numbers. When you produce a record, something decides which single partition it goes to
(the next lesson is about that decision), and the record is appended to the end of that one log and
given the next number in that log's sequence. That number is its **offset**.

The one ordering guarantee Kafka makes is this: within a single partition, records are stored and
delivered in the order they were appended, and the offset reflects that order exactly. Offset 4 was
appended after offset 3 and before offset 5, on every consumer, forever. That is the whole promise,
and it is a strong one. What it does not say is anything at all about two records in two different
partitions. Record at offset 0 of partition 2 and record at offset 0 of partition 0 have no order
between them. Not "roughly simultaneous", not "whichever has the lower offset". None. The broker
never compared them and never will.

```mermaid
flowchart LR
  P[Producer] --> R{partition<br/>chosen}
  R --> P0["partition 0:  a0 . a1 . a2 . a3 ->"]
  R --> P1["partition 1:  b0 . b1 ->"]
  R --> P2["partition 2:  c0 . c1 . c2 ->"]
  P0 --> G0["ordered: a0 < a1 < a2 < a3"]
  P1 --> G1["ordered: b0 < b1"]
  P2 --> G2["ordered: c0 < c1 < c2"]
  G0 --- X["between partitions:<br/>no order at all"]
  G1 --- X
  G2 --- X
```

This is not a limitation Kafka is apologising for. It is the thing that lets a topic scale past one
machine. One log means one leader broker taking every write and one consumer reading them in
sequence, which caps you at a single machine's throughput. Splitting the topic into partitions means
the writes and reads spread across brokers and consumers and run in parallel. Order is the price:
you can have a global sequence or you can have parallelism, and partitions are Kafka handing you the
dial. The last lesson of this module is about that trade in full; this one is about the guarantee you
get on one side of it.

## One partition, read in order

Start a broker. The Apache Kafka image runs a single-node KRaft broker with sensible defaults; it
takes a few seconds to come up, so wait for it rather than sleeping and hoping. The readiness lesson
in Part 0 built `wait-for`; here you use it to block until the broker answers a list request.

```console runnable
$ docker run -d --name broker apache/kafka:3.9.0
e23c13b60325cd8b1f4f88f1d6b4efc10735b4361bfb6a174d52c0cc6d4129ad
$ wait-for "docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list" --timeout 60
```

Create a topic with exactly one partition. With one partition the topic behaves like the naive
mental picture -- a single ordered log -- which is the right place to see the guarantee cleanly
before partitions complicate it.

```console runnable
$ docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 \
    --create --topic single --partitions 1 --replication-factor 1
Created topic single.
$ docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 \
    --describe --topic single
Topic: single	TopicId: X63Clx2WTf-b3dDyRA-qmw	PartitionCount: 1	ReplicationFactor: 1	Configs: segment.bytes=1073741824
	Topic: single	Partition: 0	Leader: 1	Replicas: 1	Isr: 1	Elr: 	LastKnownElr:
```

Produce four records. The console producer reads one record per line from standard input, so a
`printf` piped into it appends them in that order:

```console runnable
$ printf 'a\nb\nc\nd\n' | docker exec -i broker /opt/kafka/bin/kafka-console-producer.sh \
    --bootstrap-server localhost:9092 --topic single
```

Now read them back from the beginning, asking the consumer to print each record's partition and
offset alongside its value. The `--timeout-ms` flag makes the consumer exit once the stream goes
quiet instead of waiting forever:

```console runnable
$ docker exec broker /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 \
    --topic single --from-beginning --timeout-ms 8000 \
    --property print.partition=true --property print.offset=true
Partition:0	Offset:0	a
Partition:0	Offset:1	b
Partition:0	Offset:2	c
Partition:0	Offset:3	d
[2026-11-14 16:19:21,895] ERROR Error processing message, terminating consumer process:  (org.apache.kafka.tools.consumer.ConsoleConsumer)
org.apache.kafka.common.errors.TimeoutException
Processed a total of 4 messages
```

Every line reads `Partition:0`, the offsets run `0 1 2 3` with no gaps, and the values come out
`a b c d` -- the order you sent them. The offset is not a timestamp and not an id you chose; it is
the record's position in the log, assigned by the broker at append time, and reading from the
beginning walks those positions in order. The end of the log is one past the last offset, which is
where the next append will land:

```console runnable
$ docker exec broker /opt/kafka/bin/kafka-get-offsets.sh --bootstrap-server localhost:9092 \
    --topic single
single:0:4
```

That prints `single:0:4`: topic `single`, partition `0`, log-end offset `4`. Four records occupy
offsets 0 through 3, and the next one will be 4. This number is the backbone of everything in the
next module -- a consumer's progress is just the offset it has committed, and resuming means asking
for records from that offset on.

## Three partitions, and the guarantee stops at the boundary

Now make a topic with three partitions and watch the guarantee hold inside each one and vanish
between them.

```console runnable
$ docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 \
    --create --topic triple --partitions 3 --replication-factor 1
Created topic triple.
$ printf '0\n1\n2\n3\n4\n5\n6\n7\n8\n' | docker exec -i broker \
    /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic triple
```

With no key on the records, the producer spreads them across the three partitions. Read the whole
topic with partition and offset printed, and the records no longer come out in send order:

```console runnable
$ docker exec broker /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 \
    --topic triple --from-beginning --timeout-ms 8000 \
    --property print.partition=true --property print.offset=true
Partition:2	Offset:0	0
Partition:2	Offset:1	1
Partition:2	Offset:2	2
Partition:2	Offset:3	3
Partition:2	Offset:4	4
Partition:2	Offset:5	5
Partition:2	Offset:6	6
Partition:2	Offset:7	7
Partition:2	Offset:8	8
[2026-11-14 16:19:50,747] ERROR Error processing message, terminating consumer process:  (org.apache.kafka.tools.consumer.ConsoleConsumer)
org.apache.kafka.common.errors.TimeoutException
Processed a total of 9 messages
```

Group what you get by partition and the picture is clear. Within each partition the offsets still run
`0 1 2 ...` with no gaps, and the records in that partition are in the order they were appended to
it. But the three partitions interleave in the consumer's output in whatever order their records were
fetched, which depends on fetch batching, broker timing, and nothing you control. Each partition's
log-end offset tells you how the nine records were divided:

```console runnable
$ docker exec broker /opt/kafka/bin/kafka-get-offsets.sh --bootstrap-server localhost:9092 \
    --topic triple
triple:0:0
triple:1:0
triple:2:9
```

Three lines come back, one per partition, each ending in that partition's own record count. There is
no fourth number that orders the topic as a whole, because no such number exists. If you need record
`5` to be observed after record `3`, a three-partition topic with no key does not give you that --
they may be in different partitions, and the consumer may hand you `5` first. The fix is not a
consumer setting. It is putting both records in the same partition, which is the next lesson.

```mermaid
sequenceDiagram
  participant Pr as Producer
  participant B as Broker (partition P)
  participant Co as Consumer
  Pr->>B: append record
  B->>B: assign next offset in P (say 7)
  B-->>Pr: ack with (P, 7)
  Note over B: partition P log: ... 5 . 6 . 7 ->
  Co->>B: fetch from offset 0 of P
  B-->>Co: 0,1,2,...,7 in offset order
  Note over Co: within P, always this order;<br/>other partitions arrive interleaved
```

## The guarantee, stated precisely

Say it in one sentence so you can hold the whole module against it: **two records are ordered by
Kafka if and only if they are in the same partition, in which case the one with the lower offset was
appended first and every consumer sees it first; records in different partitions have no order.**

A few consequences fall straight out of that sentence, and they are the ones people trip on:

- Adding more consumers does not reorder anything. A consumer reads a partition start to finish in
  offset order; more consumers just means different partitions are read by different consumers, which
  is parallelism, not reordering.
- A single consumer reading a multi-partition topic still has no global order. It reads from several
  partitions and interleaves them as fetches arrive. One consumer does not rescue you from the
  partition boundary.
- The offset is per partition, so "offset 5" is meaningless without a partition. `triple:1:5` is a
  place; `offset 5` is not.

Clean up the broker when you are done:

```console runnable
$ docker rm -f broker
broker
```

The strong, cheap guarantee -- total order inside a partition -- is the one you will build almost
everything on, because it turns out that the order you actually need is usually per-customer or
per-account or per-device, not global. The next lesson is how you tell Kafka which records share an
ordering by choosing their key, and how the wrong key quietly throws the guarantee away.

```quiz
id: owp-scope
question: "A topic has three partitions. You produce record X, then later record Y. What does Kafka guarantee about the order a consumer observes them in?"
options:
  - text: "Nothing, unless X and Y landed in the same partition; only then is X (lower offset) guaranteed to be observed before Y"
    correct: true
  - text: "X is always observed before Y, because it was produced first and has an earlier timestamp"
    correct: false
  - text: "X is observed before Y only if the consumer reads partitions in numeric order"
    correct: false
  - text: "Y may be observed first, but only if the topic has replication enabled"
    correct: false
explain: "Ordering is a per-partition guarantee. If X and Y are in the same partition, the broker gave X a lower offset and every consumer reads that partition in offset order, so X comes first. If they are in different partitions, the broker never ordered them relative to each other and the consumer interleaves the partitions by fetch timing, so either can arrive first. Production time and timestamps do not create a cross-partition order."
```

```quiz
id: owp-offset
question: "What is a Kafka offset?"
options:
  - text: "A record's position in one partition's append-only log, assigned by the broker at append time and strictly increasing within that partition"
    correct: true
  - text: "A globally unique, topic-wide sequence number that orders every record in the topic"
    correct: false
  - text: "A timestamp in milliseconds recording when the producer sent the record"
    correct: false
  - text: "An id the producer chooses and attaches to the record before sending"
    correct: false
explain: "The offset is the record's slot number in a single partition's log. It is assigned by the broker when the record is appended, it only ever goes up within that partition, and it is how a consumer tracks progress and resumes. It is not topic-wide -- 'offset 5' only means something once you also name the partition -- and it is neither a timestamp nor a producer-chosen id."
```

```quiz
id: owp-one-consumer
question: "You run a single consumer reading a topic that has four partitions. Does using exactly one consumer give you a global order over the whole topic?"
options:
  - text: "No. One consumer fetches from all four partitions and interleaves them by fetch timing; the partition boundary still removes any cross-partition order"
    correct: true
  - text: "Yes. With only one consumer there is no parallelism, so the records come out in strict global order"
    correct: false
  - text: "Yes, but only if you read with --from-beginning"
    correct: false
  - text: "No, and a single consumer cannot read a multi-partition topic at all"
    correct: false
explain: "The lack of cross-partition order comes from the partitions, not from how many consumers you have. A single consumer reads each of the four partitions in its own offset order but splices them together as fetches arrive, so you still get no guarantee between records in different partitions. The number of partitions, not the number of consumers, is what determines whether a global order exists -- and above one partition, it does not."
```

```task
id: owp-read-the-offsets
title: "Append in order, read the offsets back"
goal: |
  The setup has started a Kafka broker and created a topic `ledger` with a single partition. Produce
  five records, in this exact order, one per line: `open`, `fund`, `trade`, `trade`, `close`. Then
  prove the partition preserved the order you sent and that the log ends where it should.

  You do not need to write any files. The checks read the topic directly, because the data is durable
  in the log once you have produced it -- there is no race to capture here.

  Produce with the console producer reading lines from standard input, and leave the records
  unkeyed; with one partition there is nowhere else for them to go.
folder: /home/learner
setup: |
  docker rm -f broker >/dev/null 2>&1
  docker run -d --name broker apache/kafka:3.9.0 >/dev/null
  wait-for "docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list" --timeout 60
  docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --create --topic ledger --partitions 1 --replication-factor 1 >/dev/null
hints:
  - "`printf 'open\\nfund\\ntrade\\ntrade\\nclose\\n' | docker exec -i broker /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic ledger` appends them in that order."
  - "Read them back with `kafka-console-consumer.sh --from-beginning --timeout-ms 8000`; the consumer exits once the stream is idle."
  - "`kafka-get-offsets.sh --topic ledger` prints the log-end offset as `ledger:0:N`, where N is one past the last record."
checks:
  - name: "The single partition gave back the records in send order"
    run: docker exec broker /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic ledger --from-beginning --timeout-ms 8000 2>/dev/null
    expect: |
      open
      fund
      trade
      trade
      close
    within: 25
  - name: "Five records, so the log ends at offset 5"
    run: docker exec broker /opt/kafka/bin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic ledger
    expect: "ledger:0:5"
    within: 25
solution: |
  printf 'open\nfund\ntrade\ntrade\nclose\n' | docker exec -i broker /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic ledger
```
