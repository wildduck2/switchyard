---
id: partition-keys
title: "Partition keys"
summary: "Ordering is a per-partition guarantee, so the only way to keep two records ordered is to land them in the same partition, and the only control a producer has over that is the record's key. A key is hashed and the hash picks the partition, which means every record with the same key goes to the same partition and stays ordered relative to its siblings. Choosing the key is choosing your unit of order. This lesson shows co-partitioning by key, then three ways a key choice goes wrong: no key scatters related records, a constant key crushes everything into one hot partition, and the wrong field orders the wrong thing."
minutes: 32
objectives:
  - "Explain how a producer maps a record to a partition: explicit partition, else hash of the key, else the sticky partitioner"
  - "Show that all records sharing a key land in one partition and so stay ordered relative to each other (co-partitioning)"
  - "Show that related records with no key or unique keys scatter across partitions and lose their relative order"
  - "Reason about the two bad extremes -- a constant key making one hot partition, and keying by the wrong field -- and pick a key from the ordering the use case needs"
  - "Capture the partition placement as evidence and assert the co-partitioning invariant rather than a specific partition number"
sandbox: { profile: linux, addons: [docker, docker-tools], nodes: 1 }
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Partitioning and Secondary Indexes"
    url: https://dataintensive.net/
  - title: "Apache Kafka Documentation -- Producer and partitioning"
    url: https://kafka.apache.org/documentation/#producerconfigs
resources:
  - title: "Kafka: The Definitive Guide, 2nd ed"
    url: https://www.oreilly.com/library/view/kafka-the-definitive/9781492043072/
    kind: book
  - title: "Apache Kafka -- DefaultPartitioner behaviour"
    url: https://kafka.apache.org/documentation/#design
    kind: docs
---

The last lesson left you with a sharp fact and a problem. The fact: records are ordered only within a
partition. The problem: the producer, not you, decides which partition a record goes to, and if two
records you need ordered land in different partitions, their order is gone and no consumer setting
brings it back. This lesson is the one control you have over that decision, which is the record's
**key**, and it is the single most consequential design choice in a Kafka system.

## How a producer picks a partition

When you hand the producer a record, it chooses a partition by a short ladder of rules:

1. If the record names a partition explicitly, that is the partition. Rare, and usually a smell.
2. Otherwise, if the record has a key, the producer hashes the key and takes the hash modulo the
   number of partitions. Same key, same hash, same partition -- every time, deterministically.
3. Otherwise -- no key -- the producer uses the **sticky partitioner**: it sends a batch of keyless
   records to one partition, then switches to another for the next batch, spreading load without any
   per-record ordering meaning.

Rule 2 is the whole game. The key is not an id and it is not stored as a lookup; its only job is to
decide the partition, and through the partition, the ordering group. Two records with the same key
are guaranteed to share a partition, so they are guaranteed to stay ordered. Two records with
different keys may or may not share a partition, and you should assume they do not. So the question
"which records must stay ordered relative to each other?" has exactly one mechanism behind it: give
those records the same key.

```mermaid
flowchart TB
  R["record (key = cust-42)"] --> H["hash(key)"]
  H --> M["hash mod partitions"]
  M --> P1["partition 1"]
  R2["record (key = cust-42)"] --> H2["hash(key)"]
  H2 --> M
  Note["same key -> same hash -> same partition -> ordered together"]
  P1 --- Note
```

That hash is a fixed function -- Kafka uses murmur2 of the key bytes -- so you cannot and need not
predict which partition a given key lands in. You do not care. The guarantee you lean on is not "key
`cust-42` is in partition 1"; it is "every record keyed `cust-42` is in the **same** partition as
every other." Which one is an implementation detail; that they agree is the contract.

## Co-partitioning: the key you want

Say the records are the lifecycle of one customer's order: `placed`, `paid`, `packed`, `shipped`.
They must be observed in that order, or you ship before you are paid. The unit of order is the
customer -- events for different customers need no order between them -- so the key is the customer.
Start a broker and a three-partition topic:

```console runnable
$ docker run -d --name broker apache/kafka:3.9.0
ddfbe9445213602f8737348d401a3a97539620eb56446ca56c7d8d02667306c7
$ wait-for "docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list" --timeout 60
$ docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 \
    --create --topic orders --partitions 3 --replication-factor 1
Created topic orders.
```

Produce the four events, all keyed `cust-42`. The console producer parses `key:value` lines when you
tell it the separator:

```console runnable
$ printf 'cust-42:placed\ncust-42:paid\ncust-42:packed\ncust-42:shipped\n' \
    | docker exec -i broker /opt/kafka/bin/kafka-console-producer.sh \
        --bootstrap-server localhost:9092 --topic orders \
        --property parse.key=true --property key.separator=:
```

Read them back with the partition printed, and every one of the four is in the same partition, in
send order:

```console runnable
$ docker exec broker /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 \
    --topic orders --from-beginning --timeout-ms 8000 \
    --property print.partition=true --property print.key=true
Partition:2	cust-42	placed
Partition:2	cust-42	paid
Partition:2	cust-42	packed
Partition:2	cust-42	shipped
[2026-11-14 16:20:40,252] ERROR Error processing message, terminating consumer process:  (org.apache.kafka.tools.consumer.ConsoleConsumer)
org.apache.kafka.common.errors.TimeoutException
Processed a total of 4 messages
```

Four lines, all reading the same `Partition:N` (whichever N the hash chose), with values
`placed paid packed shipped`. That is co-partitioning: the key collapsed four records that must stay
together into one partition, and the per-partition guarantee from the last lesson does the rest. A
second customer's events get their own hash and may land anywhere, which is fine -- you never needed
them ordered against `cust-42`.

## Three ways the key goes wrong

**No key, related records.** If you leave those four events unkeyed, the sticky partitioner spreads
them for throughput with no regard for meaning, and they can split across partitions. Once `paid` is
in partition 0 and `shipped` is in partition 2, nothing orders them, and a consumer can hand you
`shipped` before `paid`. The bug does not show up in testing with one customer and one partition; it
shows up in production under load, as a rare, unreproducible "we shipped before payment cleared." The
unkeyed producer is right for records that have no ordering relationship -- log lines, metrics,
independent events -- and wrong the instant two records are part of one story.

**A constant key.** The over-correction is to key everything the same so everything stays ordered.
It works, in that you get a total order -- and you get it by sending every record to one partition,
because one key is one hash is one partition. That partition is now a hot spot taking all the write
traffic while the other two sit idle, your consumer parallelism is capped at one, and you have
rebuilt the single-log bottleneck that partitions existed to avoid. A constant key is a total order
bought at the price of all your scale, which is the subject of the next lesson.

**The wrong field.** The subtle one. You key by `product_id` because it was handy, but the order you
needed was per customer. Now two events for one customer's order carry different product ids, hash to
different partitions, and lose their order -- while unrelated events for the same product are
needlessly forced to share a partition. The key was present, the hashing worked, and the ordering is
still wrong, because the key named the wrong unit. Choosing the key is choosing what "ordered" means
in your system, and the only way to choose it is to ask which records must be observed in a fixed
order relative to each other, and key by whatever identifies that group.

```mermaid
flowchart LR
  subgraph good["key = customer"]
    direction TB
    g1["c42: placed"] --> g2["c42: paid"] --> g3["c42: shipped"]
    gp["all in one partition -> ordered"]
  end
  subgraph bad["no key / wrong key"]
    direction TB
    b1["placed -> partition 0"]
    b2["paid -> partition 2"]
    b3["shipped -> partition 1"]
    bp["scattered -> order lost"]
  end
```

## Assert the invariant, not the partition

The partition a key lands in is a fixed fact of the murmur2 hash, but it is not a fact you should
hard-code into a check -- a different partition count or a Kafka version could move it, and the thing
you actually care about was never the number. The invariant is *co-partitioning*: all records for one
key share one partition. So capture which partitions a key's records occupy, as evidence, and assert
that the set has exactly one member -- without ever naming which. The scatter case asserts the
opposite shape: records with unique keys occupy more than one partition. Both are stable facts about
the placement, read off the durable log, not a live race, but capturing the partition set and
asserting its size is the honest way to state "they stayed together" or "they split apart" without
betting on a specific number.

```task
id: pk-same-key-same-partition
title: "Prove co-partitioning, then break it"
goal: |
  The setup has started a broker and created two topics, each with three partitions: `copart` and
  `scatter`. Show the key doing its job on the first, and the lack of a useful key breaking it on the
  second.

  1. To `copart`, produce four records that all share the key `cust-7`, with values `placed`, `paid`,
     `packed`, `shipped`. Because they share a key they must all land in one partition.
  2. To `scatter`, produce twelve records with twelve distinct keys `e1` through `e12` (any values).
     Distinct keys hash independently and spread across the three partitions.
  3. Capture the set of partitions each topic's records occupy, as evidence, then let the checks
     assert the invariant: `copart` used exactly one partition, `scatter` used at least two.

  For each topic, consume from the beginning with the partition printed, reduce to the distinct
  partition numbers used, and emit one `cap` line per distinct partition -- `cap copart_part part=N`
  for the first topic and `cap scatter_part part=N` for the second. The number of captured events is
  then the number of distinct partitions, which is the invariant the checks read.
folder: /home/learner
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f broker >/dev/null 2>&1
  docker run -d --name broker apache/kafka:3.9.0 >/dev/null
  wait-for "docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list" --timeout 60
  docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --create --topic copart --partitions 3 --replication-factor 1 >/dev/null
  docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --create --topic scatter --partitions 3 --replication-factor 1 >/dev/null
hints:
  - "Produce keyed records with `--property parse.key=true --property key.separator=:` and lines like `cust-7:placed`."
  - "Generate the scatter keys with a loop: `for i in $(seq 1 12); do printf 'e%s:tick\\n' \"$i\"; done | docker exec -i broker ... --topic scatter ...`."
  - "Reduce consumer output to distinct partitions with `awk -F'\\t' 'NF>1{sub(\"Partition:\",\"\",$1); print $1}' | sort -u`, then `cap <event> part=$p` once per line."
  - "`cap copart_part part=0` writes one JSON line to /tmp/evidence.jsonl; `assert-evidence copart_part --count 1` reads the count back."
checks:
  - name: "All of cust-7's records shared one partition"
    run: assert-evidence copart_part --count 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
    within: 30
  - name: "The twelve distinct keys spread across more than one partition"
    run: assert-evidence scatter_part --min 2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
    within: 30
  - name: "Order held inside cust-7's partition"
    run: docker exec broker /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic copart --from-beginning --timeout-ms 8000 2>/dev/null
    expect: |
      placed
      paid
      packed
      shipped
    within: 30
solution: |
  printf 'cust-7:placed\ncust-7:paid\ncust-7:packed\ncust-7:shipped\n' \
    | docker exec -i broker /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic copart --property parse.key=true --property key.separator=:
  for i in $(seq 1 12); do printf 'e%s:tick\n' "$i"; done \
    | docker exec -i broker /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic scatter --property parse.key=true --property key.separator=:
  docker exec broker /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic copart --from-beginning --timeout-ms 8000 --property print.partition=true 2>/dev/null \
    | awk -F'\t' 'NF>1{sub("Partition:","",$1); print $1}' | sort -u \
    | while read p; do cap copart_part part="$p"; done
  docker exec broker /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic scatter --from-beginning --timeout-ms 8000 --property print.partition=true 2>/dev/null \
    | awk -F'\t' 'NF>1{sub("Partition:","",$1); print $1}' | sort -u \
    | while read p; do cap scatter_part part="$p"; done
```

Clean up:

```console runnable
$ docker rm -f broker
broker
```

```quiz
id: pk-mechanism
question: "Two records carry the same key. What does Kafka guarantee about their partitions?"
options:
  - text: "They go to the same partition, because the key is hashed and the hash picks the partition deterministically"
    correct: true
  - text: "They go to different partitions, so the load is spread evenly across the cluster"
    correct: false
  - text: "They go to the same partition only if you also set the same explicit partition number"
    correct: false
  - text: "Nothing is guaranteed; the key is stored with the record but does not affect routing"
    correct: false
explain: "With a key present and no explicit partition, the producer hashes the key with murmur2 and takes it modulo the partition count, so equal keys always produce equal partitions. That is the entire point of the key: it is the one lever that forces records into the same partition and therefore keeps them ordered. Which partition is unpredictable and irrelevant; that equal keys agree is the contract."
```

```quiz
id: pk-no-key
question: "You produce a customer's `placed`, `paid`, `shipped` events with no key to a three-partition topic. What can happen?"
options:
  - text: "The events can land in different partitions, so a consumer may observe `shipped` before `paid` -- their relative order is lost"
    correct: true
  - text: "Nothing bad: keyless records still preserve send order across the whole topic"
    correct: false
  - text: "The producer refuses the records because a multi-partition topic requires a key"
    correct: false
  - text: "All three always land in one partition, because they were produced close together in time"
    correct: false
explain: "With no key the sticky partitioner routes for throughput, not meaning, so related records can split across partitions. Once they are in different partitions there is no order between them and a consumer can deliver `shipped` before `paid`. This is the classic production-only bug: it is invisible with one partition or one customer in a test, and shows up under load as a rare, unreproducible out-of-order event. If records belong to one story, key them."
```

```quiz
id: pk-constant
question: "To be safe, a team keys every record with the constant string `all` so everything stays ordered. What have they actually done?"
options:
  - text: "Forced every record into one partition, recreating a single-log bottleneck: total order at the cost of all write and consumer parallelism"
    correct: true
  - text: "Achieved a global total order at no cost, since the key does not affect performance"
    correct: false
  - text: "Spread records evenly, because a constant key hashes to a different partition each time"
    correct: false
  - text: "Disabled ordering entirely, because a constant key is treated as no key"
    correct: false
explain: "One key is one hash is one partition, so a constant key sends the entire topic to a single partition. You do get a total order, but you get it by making one partition a hot spot that takes all the writes while the others idle, and by capping consumer parallelism at one. That is exactly the single-log bottleneck partitions were invented to escape, which is why global total order is expensive -- the subject of the next lesson. Key by the real ordering unit instead."
```

```quiz
id: pk-wrong-field
question: "A system needs per-customer ordering but keys its order events by `product_id`. The hashing works fine. Why is the ordering still wrong?"
options:
  - text: "The key names the wrong unit: one customer's events carry different product ids, so they hash to different partitions and lose their order"
    correct: true
  - text: "product_id values collide in the hash, so some records are dropped"
    correct: false
  - text: "A numeric key like product_id cannot be hashed, so the producer falls back to no key"
    correct: false
  - text: "It is not wrong; any consistent key gives you per-customer ordering"
    correct: false
explain: "Co-partitioning groups records by key, so keying by product_id orders events per product, not per customer. A single customer's order touches several products, those events get different keys, hash to different partitions, and their order is lost -- while unrelated events for the same product are needlessly tied together. Choosing the key is choosing what 'ordered' means; it must be whatever identifies the group that has to stay in sequence."
```
