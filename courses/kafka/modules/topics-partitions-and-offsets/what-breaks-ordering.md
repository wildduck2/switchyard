---
id: what-breaks-ordering
title: Ordering guarantees and what breaks them
summary: "Per-key order holds only while every record of a key goes to the same partition, in the order the application meant, and is read by one consumer at a time. Records without keys, a partition count that grows, two partitioners, retries without idempotence and parallel processing on the consumer side each break it in their own way."
minutes: 35
objectives:
  - State exactly what order Kafka promises, and what an application has to do to get per-key order
  - Show that adding partitions moves keys, and explain why records of one key can then be read out of order
  - Explain how retries with several requests in flight reorder records when idempotence is off, and which settings keep order
  - Name the order breakers on the producer and the consumer side
sources:
  - title: "Introduction: the ordering guarantee"
    url: https://kafka.apache.org/44/getting-started/introduction/
  - title: "Basic Kafka operations: modifying topics"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "Producer configs: enable.idempotence, max.in.flight.requests.per.connection, retries, metadata.max.age.ms"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "Design: the producer"
    url: https://kafka.apache.org/44/design/design/
---

## What is promised

The guarantee, once more, in the introduction's words: "any consumer of a given topic-partition will always read that partition's events in exactly the same order as they were written". Three conditions hide in that sentence, and an application that wants "every order's events in order" has to arrange all three:

1. **Every record of the key goes to one partition.** That is the partitioner's job, and it only holds while the key, its encoding, the partitioner and the partition count stay the same.
2. **The records are written in the order the application meant.** "As they were written" means the order the leader appended them, which is not always the order the code called `send`.
3. **The records are processed in the order they are read.** Kafka hands a consumer each partition in order; what the consumer does with them afterwards is up to it.

Each section below breaks one of the three.

## No key, or a key that does not stay one

A record without a key goes to a sticky partition chosen for throughput (the previous lesson). Two events about order 9 sent with null keys can land in two partitions and be read in either order. The same happens when:

- **the key is not the thing that needs order.** Keying by customer keeps a customer's events in order, and with them each order of that customer. Keying by a random request ID keeps nothing in order.
- **the key bytes differ.** `"9"`, `"09"` and the integer 9 are three keys.
- **two producers use two partitioners.** The previous lesson's Java and kcat producers placed `alice` in two different partitions.
- **`partitioner.ignore.keys=true` or `RoundRobinPartitioner`** is set: the key no longer picks the partition.

## Adding partitions moves keys

The partition is `hash % count`, so a new count gives new answers. Build a topic, write some events, then grow it:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic moves --partitions 3
Created topic moves.

$ printf 'alice:1\nbob:1\ndave:1\nalice:2\ndave:2\nalice:3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic moves --reader-property parse.key=true --reader-property key.separator=:

$ kafka-topics.sh --bootstrap-server localhost:9092 --alter --topic moves --partitions 6

$ printf 'alice:4\nbob:2\ndave:3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic moves --reader-property parse.key=true --reader-property key.separator=:

$ kcat -b localhost:9092 -C -t moves -o beginning -e -q -f '%p %o %k %s\n' | sort -k3,3 -k4,4n
0 0 alice 1
0 2 alice 2
0 3 alice 3
3 0 alice 4
0 1 bob 1
0 4 bob 2
1 0 dave 1
1 1 dave 2
4 0 dave 3
```

The `--alter` prints nothing when it succeeds, and neither producer prints anything with piped input. `sort -k3,3 -k4,4n` sorts by the key, then by the step number, so each key's events read top to bottom in the order they were written. The first column is the partition:

- **`alice`** wrote steps 1 to 3 to partition 0, and step 4 to partition 3, a partition that did not exist before the alter.
- **`dave`** moved from partition 1 to partition 4.
- **`bob`** stayed in partition 0.

The basic operations page warns about exactly this: "the default partitioner's mapping logic changes when the partition count increases", so "messages with the same key may be routed to different partitions after the expansion", and "Kafka will not attempt to automatically redistribute existing data" ([basic operations](https://kafka.apache.org/44/operations/basic-kafka-operations/)). Old records stay where they were written.

Why this breaks order: partitions 0 and 3 are read independently, possibly by two different consumers. Nothing stops the consumer of partition 3 from handling `alice 4` while the consumer of partition 0 is still behind on `alice 3`. If step 4 is "ship" and step 3 is "pay", the shipment goes out first.

```note Which keys move
Going from 3 to 6 partitions, a key either stays put or moves to its old partition plus 3, since `h % 6` is either `h % 3` or `h % 3 + 3`. About half the keys move. Going from 3 to 4, there is no such relation, and most keys move: 5 of the six keys in the previous lesson's table would. Doubling is the gentlest growth, but every growth moves keys.
```

Two more effects of a new partition, from the same page:

- **Producers find out late.** "New partitions are not immediately visible to producers and consumers due to metadata refresh intervals." A long-running producer refreshes its metadata every `metadata.max.age.ms`, 300000 ms (5 minutes) by default, so for a while old and new producers may disagree about the count, and the same key goes to two partitions from two producers at once. The console producers above are new processes, so they saw 6 partitions at once.
- **Consumers may skip the start of a new partition.** "Existing consumers configured with `auto.offset.reset=latest` might miss messages produced to the new partitions": by the time the group notices the partition, records already written there are behind its starting point. [[consumer-groups]] covers `auto.offset.reset`.

The cure is to choose the partition count before keyed data matters, which the next lesson does. When a topic must grow anyway, the usual moves are to accept a short window of reordering, to pause producers and drain consumers around the change, or to create a new topic with the new count and move to it.

## Retries without idempotence

The producer sends batches as requests to the leader, and by default keeps up to 5 requests in flight on a connection without waiting for each answer (`max.in.flight.requests.per.connection=5`). Suppose batch A (`alice 1`) and batch B (`alice 2`) for one partition are both in flight, and A fails with a transient error while B succeeds. The producer retries A, and the leader appends it after B. The log now says `alice 2`, `alice 1`.

The producer configs page says when that can happen: "if this configuration is set to be greater than 1 and `enable.idempotence` is set to false, there is a risk of message reordering after a failed send due to retries (i.e., if retries are enabled); if retries are disabled or if `enable.idempotence` is set to true, ordering will be preserved" ([producer configs](https://kafka.apache.org/44/configuration/producer-configs/)).

| Settings | Order under retries |
| --- | --- |
| `enable.idempotence=true` (the default), `max.in.flight.requests.per.connection` at most 5 | kept: the broker numbers each producer's batches and rejects one that arrives out of sequence |
| `enable.idempotence=false`, `max.in.flight.requests.per.connection=1` | kept, at the cost of one request at a time |
| `enable.idempotence=false`, more than 1 in flight, `retries` above 0 | may reorder |
| `retries=0` | kept, but a failed batch is lost |

Idempotence is on by default since Kafka 3.0 and needs `acks=all`, `retries` above 0 and at most 5 in flight; "it is enabled by default if there are no conflicting configurations". Setting `acks=1` for speed, for example, quietly turns it off, and the reordering risk is back. [[delivery-guarantees]] shows the sequence numbers and the duplicates idempotence also prevents.

## Order on the consumer side

Kafka hands each partition to one member of a group, in order. Order is still lost when:

- **a consumer processes records in parallel.** Handing the records of one poll to a thread pool lets `alice 2` finish before `alice 1`. Parallelize by partition, or by key within a partition, not by record.
- **a consumer retries a failed record later.** Moving `alice 1` to a retry topic while `alice 2` goes ahead reorders them; [[consumer-patterns]] weighs that.
- **a share group reads the topic.** Share groups hand records of one partition to many consumers at once and give up order on purpose; [[share-groups]] covers them.

## Many writers

When two producers write the same key, the order in the partition is the order the leader received the batches, not the order of anyone's clock. If two services both emit events for order 9 and the order between them matters, they need a single writer per key or a sequence number in the record that consumers check.

```mistakes
- **Adding partitions to a keyed topic in production without a plan.** Keys move, and records of one key are read out of order for a while.
- **Assuming a running producer sees new partitions at once.** It sees them at its next metadata refresh, up to 5 minutes later by default.
- **Turning off idempotence, or setting `acks=1`, with several requests in flight.** Retries may reorder records.
- **Processing one partition's records on a thread pool.** Kafka delivered them in order; the pool scrambles them.
- **Trusting timestamps for order.** The order is the offset order in the partition, not the producers' clocks.
```

## Practice

```quiz
id: wb-conditions
question: An application keys every event by order ID. Which of these can still put one order's events out of order?
options:
  - text: The topic grows from 6 to 8 partitions
    correct: true
  - text: A Go producer with librdkafka defaults writes some of the events
    correct: true
  - text: The consumer hands each record to a thread pool
    correct: true
  - The topic has a replication factor of 3
explain: Replication does not change order. A new count and a second partitioner move keys, and a thread pool reorders on the consumer side.
```

```quiz
id: wb-move
question: A topic grows from 3 to 6 partitions. A key used to land in partition 2. Where can it land now?
options:
  - Anywhere from 0 to 5
  - text: In partition 2 or partition 5
    correct: true
  - Always partition 2
  - Always a new partition
explain: "`h % 6` is either `h % 3` or `h % 3 + 3`."
```

```quiz
id: wb-old
question: After kafka-topics.sh --alter --partitions raises a topic's count, what happens to the records already in it?
options:
  - Kafka rehashes them into the new partitions
  - text: Nothing; they stay in the partitions they were written to
    correct: true
  - They are deleted
  - They are copied to every partition
explain: "\"Kafka will not attempt to automatically redistribute existing data.\""
```

```quiz
id: wb-retry
question: Which producer settings allow records of one partition to be reordered by retries?
options:
  - enable.idempotence=true, max.in.flight.requests.per.connection=5
  - text: enable.idempotence=false, max.in.flight.requests.per.connection=5, retries above 0
    correct: true
  - enable.idempotence=false, max.in.flight.requests.per.connection=1
  - retries=0
explain: With idempotence off, a retried batch can land after a later batch that was in flight with it.
```

```quiz
id: wb-metadata
question: A producer has been running for an hour when its topic gains partitions. When does it start using them?
options:
  - Immediately
  - text: At its next metadata refresh, within metadata.max.age.ms (5 minutes by default)
    correct: true
  - Only after a restart
  - Never; it keeps the count it started with
explain: New partitions "are not immediately visible to producers and consumers due to metadata refresh intervals".
```

```command
id: wb-alter
question: Raise the partition count of the topic `orders` to 12 on the broker at localhost:9092.
accept:
  - kafka-topics.sh --bootstrap-server localhost:9092 --alter --topic orders --partitions 12
pattern: '^kafka-topics\.sh (?=.*--bootstrap-server localhost:9092)(?=.*--alter)(?=.*--topic orders)(?=.*--partitions 12)(?:--bootstrap-server localhost:9092|--alter|--topic orders|--partitions 12| )+$'
placeholder: kafka-topics.sh …
```

```task
id: wb-riders
title: Which keys move?
goal: |
  The topic `rides` has 3 partitions and one record for each of the keys `rider-1` to `rider-6`. Grow it to 4 partitions. Then find out which keys the console producer now sends to a different partition than before, and write those keys, one per line in sorted order, to `~/lab/partitions/moved.txt`.
setup: |
  @include shared/reset.sh
  reset_topic rides
  make_topic rides 3
  mkdir -p /home/learner/lab/partitions
  rm -f /home/learner/lab/partitions/moved.txt
  printf 'rider-1:before\nrider-2:before\nrider-3:before\nrider-4:before\nrider-5:before\nrider-6:before\n' | /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic rides --reader-property parse.key=true --reader-property key.separator=: >/dev/null 2>&1
folder: /home/learner/lab/partitions
hints:
  - "`kafka-topics.sh --alter --topic rides --partitions 4`"
  - "Produce `rider-1:after` to `rider-6:after` with the console producer, then print `%k %s %p` with kcat and compare each key's two partitions."
checks:
  - name: rides has 4 partitions
    run: /opt/kafka/bin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic rides 2>/dev/null | grep -c '^rides:'
    expect: "4"
    within: 20
  - name: moved.txt lists the keys that changed partition
    run: cat /home/learner/lab/partitions/moved.txt
    expect: |
      rider-1
      rider-3
      rider-6
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --alter --topic rides --partitions 4
  printf 'rider-1:after\nrider-2:after\nrider-3:after\nrider-4:after\nrider-5:after\nrider-6:after\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic rides --reader-property parse.key=true --reader-property key.separator=:
  kcat -b localhost:9092 -C -t rides -o beginning -e -q -f '%k %s %p\n' | sort
  printf 'rider-1\nrider-3\nrider-6\n' > ~/lab/partitions/moved.txt
```
