---
id: sizing-a-topic
title: Sizing a topic
summary: "A topic's size is more than its partition count: it is the throughput it must carry, the consumers it must keep busy, the order it must keep, the replicas every broker holds for it, and the disk its retention fills. This lesson works one topic through all of them with numbers, converts a disk budget into the per-partition retention.bytes Kafka wants, and runs the cut-over to a new topic that growing a keyed topic needs."
minutes: 35
objectives:
  - Size a topic in one pass from target throughput, measured per-partition rates, the largest consumer group, the ordering scope and the key cardinality
  - Work out what the topic adds to each broker in replicas, leaders, bytes and segments, given a replication factor and a cluster size
  - Turn a topic-wide disk budget into `retention.bytes`, which is per partition
  - Move a keyed topic to more partitions with a new topic and a consumer cut-over, and say why that keeps per-key order
sources:
  - title: "Basic Kafka operations: adding topics, modifying topics"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "Topic configs: retention.bytes, retention.ms, segment.bytes"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "How to choose the number of topics/partitions in a Kafka cluster (Jun Rao, Confluent, 2015; vendor source, written before KRaft)"
    url: https://www.confluent.io/blog/how-choose-number-topics-partitions-kafka-cluster/
  - title: "Design: replication"
    url: https://kafka.apache.org/44/design/design/
---

## Where the count came from

[[topics-partitions-and-offsets]] gave the two bounds on a partition count: `max(t/p, t/c)` for throughput, from Jun Rao's 2015 post (a Confluent source, written in the ZooKeeper era), and the size of the largest consumer group. It listed what each partition costs a broker, and it showed that `--alter --partitions` moves keys.

A real topic is sized against more than that. This lesson takes one topic through every question, then makes it on the node, then grows a keyed topic the safe way.

## A worked sizing: shop.orders.created

The order service publishes one event per order. What is known:

| Input | Value | Where it comes from |
| --- | --- | --- |
| Peak rate today | 30,000 records/s of about 1 KB: 30 MB/s | production metrics |
| Peak in two years | 60 MB/s | the business plan, doubled |
| Average rate in two years | 20 MB/s | peak is three times the daily average |
| One partition, producer side (`p`) | 25 MB/s | a test with `kafka-producer-perf-test.sh` |
| One consumer instance (`c`) | 4 MB/s | the billing service writes each order to a database |
| Largest consumer group | 12 instances | billing at peak |
| Order needed | per order: `created` before later events of the same order | the consumers' contract |
| Keys | the order id: millions of distinct values | |
| Cluster | 6 brokers, replication factor 3 | the platform team |
| Retention | 7 days | the replay window the consumers asked for |

**1. Throughput.** Size for the two-year peak, because the count of a keyed topic is hard to change: `t/p = 60/25 = 2.4` partitions for the writes, `t/c = 60/4 = 15` for the reads. The reads decide: 15.

**2. Consumers.** The largest group has 12 members, below 15, so throughput still decides.

**3. Ordering scope.** Order is needed per order id, the key. A partition keeps order for every key in it, so any count keeps per-key order as long as the count never changes. What the scope rules out is a smaller key: if billing needed every order of a merchant in order, the key would be the merchant id, and with 40 merchants no count above 40 could help, and the biggest merchant would set the pace (the next lesson). If the whole topic had to be in one order, the answer would be 1 partition, whatever the throughput, and the topic would be capped at what one partition and one consumer can do.

**4. Key cardinality.** Millions of keys over a few dozen partitions spread evenly by the hash. As a rough guide, a key with fewer distinct values than about ten times the partition count spreads unevenly; the next lesson measures that.

**5. Round up.** 15 is a poor count for a group of 12: three members would get two partitions and nine would get one. Take a number with many divisors at or above 15: **24** splits evenly over 1, 2, 3, 4, 6, 8, 12 and 24 consumers, so billing's 12 get two each.

**6. What each broker holds.** With replication factor 3, the topic is 24 × 3 = **72 replicas**. Spread over 6 brokers that is **12 replicas per broker**, of which about **4 are leaders** (24 leaders over 6 brokers): the controller spreads leaders and replicas round-robin, so that "the leaders are evenly distributed among brokers" ([design](https://kafka.apache.org/44/design/design/)). Add those to what each broker already holds before deciding the cluster can take it. Rao's 2015 rule of thumb was at most 100 × b × r partitions per broker (b brokers, r the replication factor), to keep replication latency down; it came from 2015 hardware and ZooKeeper, so measure your own.

**7. Disk.** Seven days at the two-year average: 20 MB/s × 604,800 s = 12,096,000 MB, about **12.1 TB for one copy** of the topic. Three copies: **36.3 TB**, or about **6 TB per broker**. Per partition: 12.1 TB / 24 ≈ **504 GB**, and each of those has to fit on one disk of one broker, since "each partition must fit entirely on a single server" ([basic operations](https://kafka.apache.org/44/operations/basic-kafka-operations/)). Size matters beyond fitting: moving a replica to another broker, or rebuilding one after a disk failure, copies the whole 504 GB. Fewer, larger partitions are slower to move and to recover; [[reassignment-and-scaling]] moves some.

**8. Files.** With the default `segment.bytes` of 1 GiB (1,073.7 MB), a 504 GB partition is about 470 segments. 12 replicas per broker is about 5,640 segments, each with a `.log`, an `.index` and a `.timeindex`: some 17,000 files and up to 11,280 memory-mapped index files on each broker, from this one topic. That is within Linux's default `vm.max_map_count` of 65,530, but it adds up across topics, and it is why the open-files limit on brokers is raised ([[topics-partitions-and-offsets]] counted them).

The answer: **24 partitions, replication factor 3, 7 days**, and a note that the brokers' disks need 6 TB each for this topic alone.

### More, smaller partitions or fewer, bigger ones

| | More partitions | Fewer partitions |
| --- | --- | --- |
| Throughput and consumer parallelism | higher ceiling | lower ceiling |
| Even spread of keys | better | worse |
| Per partition: size, move time, recovery time | smaller, faster | bigger, slower |
| Per broker: files, maps, replication fetchers, leader elections on failure | more | fewer |
| Producer memory and batching | a batch per partition: more memory, smaller batches | fewer, fuller batches |
| Cluster metadata | more records in the metadata log | fewer |

The count is a balance, not a maximum. A topic of a few records a second (configuration, commands, a small retry topic) is fine with 1 to 6.

## retention.bytes is per partition

A disk budget is usually given for the whole topic, and Kafka's size limit is not: `retention.bytes` is "the maximum size a partition (which consists of log segments) can grow to before we will discard old log segments" ([topic configs](https://kafka.apache.org/44/configuration/topic-configs/)). To cap one copy of `shop.orders.created` at 13.2 TB, divide by the partition count: 13.2 TB / 24 = 550 GB, so `retention.bytes=550000000000`. Twice the partitions, and the same setting allows twice the disk.

Make the topic on the lab's node with those settings. The node has one broker, so the replication factor is 1:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic shop.orders.created --partitions 24 --config retention.ms=604800000 --config retention.bytes=550000000000
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic shop.orders.created.

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic shop.orders.created | head -1
Topic: shop.orders.created	TopicId: bQlrpEibQRmsVWbrAQJjzA	PartitionCount: 24	ReplicationFactor: 1	Configs: min.insync.replicas=1,retention.ms=604800000,retention.bytes=550000000000

$ ls /var/lib/kafka/data | grep -c '^shop\.orders\.created-'
24
```

`Configs:` lists the two settings given on the command line and a third that was not: `min.insync.replicas=1` is the cluster-wide default this node keeps in its metadata ([[replication-and-isr]] shows where it comes from), and `kafka-topics.sh` lists every value that is not Kafka's built-in default, so every topic on this node shows it.

- **`--config retention.ms=604800000`**: 7 × 24 × 3,600 × 1,000 ms. It is also the default, set here so the topic keeps 7 days even if the cluster's default changes ([[retention-and-tiered-storage]] shows a cluster default reaching every topic without an override).
- **`--config retention.bytes=550000000000`**: 550 GB per partition. Whichever limit is reached first deletes the oldest segment.
- **`PartitionCount: 24`**, **`ReplicationFactor: 1`**: the count we chose; on the production cluster it would be `--replication-factor 3`.
- **`ls ... | grep -c`**: one directory per partition, `shop.orders.created-0` to `-23`.

## Growing a keyed topic: a new topic and a cut-over

Two years on, billing needs 36 instances. `--alter --partitions 36` on the old topic would move keys: an order whose `created` event sits in partition 5 could get its `paid` event in partition 31, read by a different consumer, possibly first. The safe way is a new topic:

1. Create `...-v2` with the new count and the same configs.
2. Switch the producers to the new topic. From now on each key's new records go to one partition of the new topic.
3. Let the consumers finish the old topic: wait until the group's lag on it is 0.
4. Point the consumers at the new topic from its beginning.
5. Delete the old topic when its retention has passed or nobody needs to replay it.

Each key's history is in one partition of the old topic and its future in one partition of the new one, and the group reads all of the old before any of the new, so per-key order holds. The price: a short pause between steps 3 and 4 for that key's consumers, and every client's configuration changes, which is one more reason for names that do not change for other reasons (the first lesson).

Run it with a small cart topic of 2 partitions, its consumer group `cart-svc`, and a new topic of 6:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic carts --partitions 2
Created topic carts.

$ printf 'cart-1:add\ncart-2:add\ncart-3:add\ncart-4:add\ncart-5:add\ncart-6:add\n' | kcat -b localhost:9092 -P -t carts -K: -X partitioner=murmur2_random

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic carts --group cart-svc --from-beginning --max-messages 6 --timeout-ms 10000 2>/dev/null | wc -l
6

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic carts-v2 --partitions 6
Created topic carts-v2.

$ printf 'cart-1:pay\ncart-2:pay\ncart-3:pay\ncart-4:pay\ncart-5:pay\ncart-6:pay\n' | kcat -b localhost:9092 -P -t carts-v2 -K: -X partitioner=murmur2_random

$ kcat -b localhost:9092 -C -t carts -o beginning -e -q -f '%k p%p %s\n' | sort
cart-1 p1 add
cart-2 p0 add
cart-3 p1 add
cart-4 p1 add
cart-5 p0 add
cart-6 p0 add

$ kcat -b localhost:9092 -C -t carts-v2 -o beginning -e -q -f '%k p%p %s\n' | sort
cart-1 p3 pay
cart-2 p4 pay
cart-3 p5 pay
cart-4 p5 pay
cart-5 p2 pay
cart-6 p0 pay
```

- **`kcat ... -K: -X partitioner=murmur2_random`** writes keyed records (`-K:` splits each line at the first `:`) and places keys as the Java producer does, as in [[topics-partitions-and-offsets]].
- **The console consumer** reads the 6 records as group `cart-svc` and commits its offsets; `wc -l` counts what it printed.
- **The two `kcat -C` reads** print key, partition and value, sorted by key. Every key is in one partition of each topic, but mostly not the same partition number: `cart-1` was in 1 of 2, and is in 3 of 6; only `cart-6` happens to be in 0 in both. That is the move `--alter` would have made inside one topic, here made between two topics, with no key's records split inside either.

Now the consumer side. Check the group has finished the old topic, then start it on the new one from the beginning:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group cart-svc 2>/dev/null | awk '/^GROUP/ || $2=="carts" {print $2, $3, $4, $5, $6}'
TOPIC PARTITION CURRENT-OFFSET LOG-END-OFFSET LAG
carts 0 3 3 0
carts 1 3 3 0

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group cart-svc --topic carts-v2 --to-earliest --execute 2>/dev/null

GROUP           TOPIC           PARTITION  NEW-OFFSET
cart-svc        carts-v2        5          0
cart-svc        carts-v2        4          0
cart-svc        carts-v2        3          0
cart-svc        carts-v2        2          0
cart-svc        carts-v2        1          0
cart-svc        carts-v2        0          0

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic carts-v2 --group cart-svc --max-messages 6 --timeout-ms 10000 2>/dev/null | sort | uniq -c
      6 pay
```

- **`LAG 0`** on both partitions of `carts`: step 3 is done, every `add` was read.
- **`--reset-offsets --to-earliest --execute`** commits offset 0 on every partition of `carts-v2` for the group. It works only while the group has no active members, as here; `--execute` applies it, and without it the tool only shows what it would do ([[consumer-groups]]). It prints a blank line, then one row per partition in no set order (here 5 down to 0), so read the `PARTITION` column rather than the row order.
- **The last consumer** has no `--from-beginning`: it starts from the committed offsets, which are now 0, and reads the 6 `pay` records. `uniq -c` counts them.

Producers switching first is half of the guarantee; the other half is that the group finishes the old topic before it starts the new one. A group subscribed to both topics at once, or by a pattern that matches both, is simpler to run, but gives that up: one member can read a key's new record from `carts-v2` while another has not yet read the same key's last records in `carts`.

```mistakes
- **Sizing from today's peak.** Keyed topics are expensive to grow; use the peak you expect in a year or two.
- **Rounding to a count the group cannot split evenly.** 15 partitions over 12 consumers leaves three doing double work. Pick 12, 24, 36, 48.
- **Forgetting the replication factor in the broker budget.** 24 partitions at RF 3 are 72 replicas on the cluster.
- **Reading `retention.bytes` as a topic limit.** It is per partition: the topic can hold partitions × retention.bytes per copy.
- **Making partitions so big they cannot move.** A 2 TB partition takes hours to reassign or rebuild; more partitions or tiered storage keep them smaller.
- **`--alter --partitions` on a keyed, ordered topic.** Make a new topic and cut over: producers first, consumers after their lag on the old topic is 0.
```

## Practice

```quiz
id: st-scope
question: A topic must keep every record in one total order across the whole topic. How many partitions can it have?
options:
  - text: "One, which caps it at one partition's and one consumer's throughput"
    correct: true
  - As many as the throughput needs
  - As many as the largest consumer group
  - Two, one per replica
explain: Kafka orders records only within a partition.
```

```quiz
id: st-round
question: The throughput bound gives 15 partitions and the largest group will run 12 consumers. Which count is the better choice?
options:
  - "15"
  - "16"
  - text: "24"
    correct: true
  - "12"
explain: 24 is at least 15 and splits evenly over 12 consumers, two each; 12 is below the throughput bound.
```

```quiz
id: st-replicas
question: A topic has 24 partitions, replication factor 3, on a cluster of 6 brokers. About how many of its replicas does each broker hold?
options:
  - "4"
  - text: "12"
    correct: true
  - "24"
  - "72"
explain: 24 × 3 = 72 replicas over 6 brokers; about 4 of each broker's 12 are leaders.
```

```quiz
id: st-bytes
question: A topic has 12 partitions and `retention.bytes=10000000000`. How much can one copy of the whole topic hold before old segments are deleted?
options:
  - 10 GB
  - text: About 120 GB
    correct: true
  - 0.8 GB
  - Unlimited, retention.bytes is ignored when retention.ms is set
explain: retention.bytes is per partition; whichever of the two limits is reached first applies.
```

```quiz
id: st-cutover
question: In a cut-over to a new topic with more partitions, why do producers switch before consumers?
options:
  - Consumers cannot read a topic that has no records
  - text: Each key's old records then all come before its new ones, and the consumers read all of the old topic before any of the new
    correct: true
  - The broker refuses consumers on a topic with no producer
  - It does not matter which switches first
explain: Every key's history stays in one partition of the old topic and its future in one of the new.
```

```task
id: st-size
title: Size a sensor topic
goal: |
  Create the topic `sensor-readings` for these numbers: the planned peak is 40 MB/s; a producer can write 20 MB/s into one partition; one consumer instance processes 8 MB/s; the largest consumer group will run 6 instances. Readings are ordered per sensor, and there are 50,000 sensors. Keep 3 days of data, and at most 60 GB for one copy of the whole topic. Use the smallest partition count that meets every bound, and set both retention limits on the topic.
setup: |
  @include shared/reset.sh
  reset_topic sensor-readings
hints:
  - "max(40/20, 40/8) = 5, and the group needs 6."
  - "3 days is 259200000 ms."
  - "retention.bytes is per partition: 60 GB / 6 = 10000000000."
checks:
  - name: sensor-readings has 6 partitions
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic sensor-readings 2>/dev/null | grep -c '^sensor-readings:'
    expect: "6"
    within: 20
  - name: it keeps 3 days
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name sensor-readings --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:retention\.ms=[0-9-]*'
    expect: "DYNAMIC_TOPIC_CONFIG:retention.ms=259200000"
  - name: it keeps 10 GB per partition
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name sensor-readings --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:retention\.bytes=[0-9-]*'
    expect: "DYNAMIC_TOPIC_CONFIG:retention.bytes=10000000000"
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic sensor-readings --partitions 6 --config retention.ms=259200000 --config retention.bytes=10000000000
```

```task
id: st-move
title: Cut over to more partitions
goal: |
  The 2-partition topic `invoices` is keyed by customer, and the group `invoicer` has read all of it. Move to more partitions without breaking per-customer order: create `invoices-v2` with 6 partitions, and set the group `invoicer` to read `invoices-v2` from its beginning. Leave `invoices` at 2 partitions.
setup: |
  @include shared/reset.sh
  reset_topic invoices
  reset_topic invoices-v2
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group invoicer >/dev/null 2>&1 || true
  make_topic invoices 2
  printf 'c-1:inv-1\nc-2:inv-2\nc-3:inv-3\nc-4:inv-4\n' | kcat -b localhost:9092 -P -t invoices -K: -X partitioner=murmur2_random
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic invoices --group invoicer --from-beginning --max-messages 4 --timeout-ms 20000 >/dev/null 2>&1 || true
hints:
  - "`kafka-topics.sh --bootstrap-server localhost:9092 --create --topic invoices-v2 --partitions 6`"
  - "`kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group invoicer --topic invoices-v2 --to-earliest --execute`"
checks:
  - name: invoices-v2 has 6 partitions
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic invoices-v2 2>/dev/null | grep -c '^invoices-v2:'
    expect: "6"
    within: 20
  - name: invoices still has 2
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic invoices 2>/dev/null | grep -c '^invoices:'
    expect: "2"
  - name: invoicer has an offset of 0 on all six partitions of invoices-v2
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group invoicer 2>/dev/null | awk '$2=="invoices-v2" && $4=="0"' | wc -l
    expect: "6"
    within: 20
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic invoices-v2 --partitions 6
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group invoicer --topic invoices-v2 --to-earliest --execute
```
