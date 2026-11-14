---
id: the-partitioner
title: The partitioner
summary: "The producer, not the broker, chooses each record's partition: an explicit partition first, then a custom partitioner, then a murmur2 hash of the key bytes. Records without a key stick to one partition per batch, and the adaptive partitioner favours faster brokers. librdkafka clients such as kcat hash differently unless told to use murmur2."
minutes: 35
objectives:
  - Give the order in which the Java producer picks a partition
  - Explain the key hash, `toPositive(murmur2(keyBytes)) % partitions`, and what changes it
  - Explain the sticky, adaptive partitioning of records without a key, and `partitioner.ignore.keys`
  - Know `RoundRobinPartitioner`, the old issue the docs still warn about, and the `Partitioner` interface
  - Make a librdkafka client place keys like the Java client with `partitioner=murmur2_random`
sources:
  - title: "Design: the producer (load balancing)"
    url: https://kafka.apache.org/44/design/design/#the-producer
  - title: "Producer configs"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "KafkaProducer.java (partition(), 4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/producer/KafkaProducer.java
  - title: "BuiltInPartitioner.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/producer/internals/BuiltInPartitioner.java
  - title: "librdkafka configuration (partitioner)"
    url: https://raw.githubusercontent.com/confluentinc/librdkafka/master/CONFIGURATION.md
resources:
  - title: "KAFKA-9965: uneven distribution with RoundRobinPartitioner"
    url: https://issues.apache.org/jira/browse/KAFKA-9965
    kind: reference
    note: The issue the producer configs page still points to; it affected clients up to 3.9.
---

## The client chooses

"The producer sends data directly to the broker that is the leader for the partition without any intervening routing tier", and "The client controls which partition it publishes messages to" ([design](https://kafka.apache.org/44/design/design/#the-producer)). The broker never moves a record to another partition. So the partitioner, a step inside `send()`, decides what is ordered with what, since order holds only within a partition, and how evenly the load spreads.

The Java producer decides in this order ([KafkaProducer.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/producer/KafkaProducer.java), `partition()`):

1. **The record names a partition.** `new ProducerRecord<>(topic, 2, key, value)` goes to partition 2, whatever the key.
2. **A custom partitioner is set** with `partitioner.class`: it decides.
3. **The record has a key**, and `partitioner.ignore.keys` is false (the default): hash the key.
4. **Otherwise**: the built-in partitioner picks, inside the record accumulator.

## Keyed records: the hash

For a key, the partition is:

```text
partition = toPositive(murmur2(serializedKeyBytes)) % numberOfPartitions
```

`murmur2` is a fast non-cryptographic hash, and `toPositive` clears the sign bit so the result is never negative ([BuiltInPartitioner.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/producer/internals/BuiltInPartitioner.java)). Three things follow:

- **The same key bytes always go to the same partition**, so one key's records stay in order. That is the usual reason to set a key: all events of order 42, or of user u7, in sequence.
- **It hashes the serialized bytes.** The string `"42"` and the integer `42` serialize to different bytes and land in different partitions. Changing a key's serializer moves its records.
- **It depends on the partition count.** Add partitions and most keys map somewhere new, so a key's old records and new records sit in different partitions. [[topics-partitions-and-offsets]] shows this with `--alter --partitions`.

See it with the perf test, which can generate keys: `--key-distribution range --record-key-range 5` gives the keys `0` to `4` in turn, as strings.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic keyed --partitions 3
Created topic keyed.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic keyed --num-records 30 --record-size 10 --throughput -1 --key-distribution range --record-key-range 5
30 records sent, 88.495575 records/sec (0.00 MB/sec), 141.07 ms avg latency, 332.00 ms max latency, 135 ms 50th, 135 ms 95th, 332 ms 99th, 332 ms 99.9th.

$ kcat -b localhost:9092 -C -t keyed -o beginning -e -q -f '%k %p\n' | sort | uniq -c
      6 0 2
      6 1 0
      6 2 2
      6 3 2
      6 4 1
```

The perf test prints only its summary; with 30 tiny records the percentiles are a few records each, so they repeat. kcat's `-f '%k %p\n'` prints each record's key and partition, and `sort | uniq -c` counts each pair. Every key appears with one partition only, six times: 30 records over 5 keys. Partition 0 got key `1` only, so a hash does not spread a handful of keys evenly; with thousands of keys it evens out. A few very busy keys make **hot partitions** whatever the hash, the skew [[topic-design]] deals with.

## kcat hashes differently

The Java client is not the only client, and they do not all hash alike. kcat, like the other clients built on librdkafka (Confluent's Python, Go and .NET clients), has its own default: `consistent_random`, "CRC32 hash of key (Empty and NULL keys are randomly partitioned)", and offers `murmur2_random`, the "Java Producer compatible Murmur2 hash of key" ([librdkafka configuration](https://raw.githubusercontent.com/confluentinc/librdkafka/master/CONFIGURATION.md)).

Write the same five keys with kcat twice, once with its default and once with `-X partitioner=murmur2_random`:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic keyed-crc --partitions 3
Created topic keyed-crc.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic keyed-murmur --partitions 3
Created topic keyed-murmur.

$ printf '0:x\n1:x\n2:x\n3:x\n4:x\n' | kcat -b localhost:9092 -P -t keyed-crc -K:

$ printf '0:x\n1:x\n2:x\n3:x\n4:x\n' | kcat -b localhost:9092 -P -t keyed-murmur -K: -X partitioner=murmur2_random

$ kcat -b localhost:9092 -C -t keyed-crc -o beginning -e -q -f '%k %p\n' | sort
0 2
1 2
2 1
3 1
4 1

$ kcat -b localhost:9092 -C -t keyed-murmur -o beginning -e -q -f '%k %p\n' | sort
0 2
1 0
2 2
3 2
4 1
```

`-X name=value` passes any librdkafka setting. With the default CRC32 hash, keys `1`, `2` and `3` landed in other partitions than the Java producer put them; `0` and `4` agree by chance, as one in three keys will on three partitions. With `murmur2_random` the map matches the perf test's key for key. Mixing clients on one topic without agreeing on the partitioner splits a key's records over two partitions and breaks their order. `@confluentinc/kafka-javascript` is built on librdkafka too, but its KafkaJS-style producer sets `murmur2_random` itself when it is given a `kafkaJS` configuration block; [[node-clients]] meets this again.

## Records without a key

A record with a null key has no hash. Before Kafka 2.4 such records went round-robin, one partition after another, which made many tiny batches. The built-in partitioner now does what the configs page calls sticking to a partition: it "send records to a partition until at least batch.size bytes is produced to the partition", then switches ([producer configs](https://kafka.apache.org/44/configuration/producer-configs/), `partitioner.class`). Batches fill, and over time each partition gets an even share.

A short burst therefore lands in one partition:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic sticky --partitions 3
Created topic sticky.

$ printf 'a\nb\nc\nd\ne\nf\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic sticky

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic sticky
sticky:0:0
sticky:1:0
sticky:2:6
```

All six went to partition 2, chosen at random; on your node it may be another. A long run spreads, about 16 KB at a time:

```console runnable
$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic sticky --num-records 30000 --record-size 100 --throughput -1 | tail -1
30000 records sent, 60000.000000 records/sec (5.72 MB/sec), 96.77 ms avg latency, 219.00 ms max latency, 102 ms 50th, 151 ms 95th, 154 ms 99th, 159 ms 99.9th.

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic sticky
sticky:0:9872
sticky:1:10656
sticky:2:9478
```

`tail -1` keeps the summary line. The offsets add up to 30006, the six lines from before and the 30000 records. Roughly a third each, not exactly, since the switch happens about every `batch.size` bytes, not per record, and each switch picks the next partition at random.

Three settings refine it:

- **`partitioner.adaptive.partitioning.enable`** (default true): "the producer will try to adapt to broker performance and produce more messages to partitions hosted on faster brokers." It sends less to a partition whose leader has a long queue of batches waiting.
- **`partitioner.availability.timeout.ms`** (default 0, off): if a broker cannot take produce requests for a partition for this long, "the partitioner treats that partition as not available" and skips it.
- **`partitioner.rack.aware`** (default false) with `client.rack` set: pick sticky partitions whose leader is in the producer's rack, to save cross-zone traffic.

None of them apply to keyed records, whose partition the hash fixes, or with a custom partitioner.

## Ignoring keys

`partitioner.ignore.keys=true` makes keyed records partition as if they had no key, while keeping the key in the record. It is for keys that carry meaning for consumers but must not decide placement:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic nokeys --partitions 3
Created topic nokeys.

$ printf '0:x\n1:x\n2:x\n3:x\n4:x\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic nokeys --reader-property parse.key=true --reader-property key.separator=: --command-property partitioner.ignore.keys=true

$ kcat -b localhost:9092 -C -t nokeys -o beginning -e -q -f '%k %p\n'
0 1
1 1
2 1
3 1
4 1
```

The keys are there, but all five records went to one sticky partition.

## RoundRobinPartitioner and custom partitioners

Kafka 4.4 ships one partitioner class, `org.apache.kafka.clients.producer.RoundRobinPartitioner`: "each record in a series of consecutive records is sent to a different partition, regardless of whether the 'key' is provided or not". The configs page still warns of "a known issue that will cause uneven distribution when a new batch is created" ([KAFKA-9965](https://issues.apache.org/jira/browse/KAFKA-9965)). Up to Kafka 3.9, when a record started a new batch the producer asked a custom partitioner a second time, which advanced the round-robin counter twice and skipped partitions.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic rr --partitions 3
Created topic rr.

$ printf 'a\nb\nc\nd\ne\nf\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic rr --command-property partitioner.class=org.apache.kafka.clients.producer.RoundRobinPartitioner

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic rr
rr:0:2
rr:1:2
rr:2:2
```

Six records, two per partition: on 4.4 the issue is gone. Kafka 4.0 removed that second call together with the `Partitioner.onNewBatch()` hook it served, so a 4.x producer asks the partitioner once per record. The warning on the configs page is left over from older clients. Round robin still makes small batches, one partition after another, which is what the sticky partitioner was built to avoid. The old classes `DefaultPartitioner` and `UniformStickyPartitioner` are gone in Kafka 4; leaving `partitioner.class` unset gives the built-in behaviour above.

For anything else, implement `org.apache.kafka.clients.producer.Partitioner`:

```java
public interface Partitioner extends Configurable, Closeable {
    int partition(String topic, Object key, byte[] keyBytes,
                  Object value, byte[] valueBytes, Cluster cluster);
    void close();
}
```

`partition()` receives the key and value both as objects and as serialized bytes, and the `Cluster` with the topic's partitions, and returns a partition number, which must not be negative. `configure()` from `Configurable` receives the producer's settings. Before 4.0 the interface also had `onNewBatch()`; Kafka 4.0 removed it. A custom partitioner replaces the key hash too, so it must keep a key's records together itself if order matters.

```mistakes
- **Expecting the broker to balance records.** The producer picks the partition; the broker only stores.
- **Mixing a librdkafka client and a Java client on a keyed topic.** Their default hashes differ; set `partitioner=murmur2_random` in librdkafka.
- **Changing a key's serializer.** The bytes change, so the partition changes.
- **Adding partitions to a keyed topic and expecting keys to stay.** The hash is modulo the partition count.
- **Reading a short run of null-key records as a stuck partitioner.** It sticks to one partition per batch on purpose.
- **Trusting `RoundRobinPartitioner` on a client older than 4.0.** Up to 3.9, KAFKA-9965 skips partitions when batches start; even on 4.x round robin makes many small batches.
```

## Practice

```quiz
id: pt-order
question: A record has key "u1" and names partition 0. A custom partitioner is configured. Where does it go?
options:
  - Where the custom partitioner says
  - Where murmur2("u1") points
  - text: Partition 0
    correct: true
  - The sticky partition
explain: An explicit partition comes first.
```

```quiz
id: pt-hash
question: Which change can move key "u1" to another partition?
options:
  - Restarting the producer
  - A broker restart
  - text: Adding partitions to the topic
    correct: true
  - Raising linger.ms
explain: The hash is taken modulo the partition count. Changing the key's serializer would too.
```

```quiz
id: pt-sticky
question: Why did six null-key lines from the console producer all land in one partition of a three-partition topic?
options:
  - Null keys always go to partition 0
  - text: The built-in partitioner sticks to one partition until about batch.size bytes have gone to it
    correct: true
  - The console producer only writes to one partition
  - The topic was unbalanced
explain: Over a long run the partitions get even shares.
```

```quiz
id: pt-librdkafka
question: What must a librdkafka-based producer set so its keyed records land where the Java producer puts them?
options:
  - partitioner.ignore.keys=true
  - text: partitioner=murmur2_random
    correct: true
  - partitioner=consistent_random
  - Nothing; all clients hash the same
explain: librdkafka's default is consistent_random, a CRC32 hash.
```

```task
id: pt-keys
title: One key, one partition
goal: |
  The file `~/lab/producer-basics/moves.txt` has lines `player:move`. Produce them to the topic `moves` (three partitions) with the console producer, keyed by the player, so that every player's moves are in one partition and in order.
setup: |
  mkdir -p /home/learner/lab/producer-basics
  printf 'p1:e4\np2:e5\np1:nf3\np3:d4\np2:nc6\np1:bb5\np3:d5\n' > /home/learner/lab/producer-basics/moves.txt
  @include shared/fresh-topic.sh
  fresh_topic moves --partitions 3
hints:
  - "`--reader-property parse.key=true --reader-property key.separator=:`"
checks:
  - name: moves holds seven records, keyed p1 three times, p2 twice, p3 twice
    run: kcat -b localhost:9092 -C -t moves -o beginning -e -q -f '%k\n' | sort | uniq -c | awk '{print $2, $1}'
    expect: |
      p1 3
      p2 2
      p3 2
    within: 20
  - name: each player is in exactly one partition
    run: kcat -b localhost:9092 -C -t moves -o beginning -e -q -f '%k %p\n' | sort -u | awk '{print $1}' | uniq -d | wc -l | tr -d ' '
    expect: "0"
  - name: p1's moves are in order
    run: kcat -b localhost:9092 -C -t moves -o beginning -e -q -f '%k %s\n' | awk '$1 == "p1" {print $2}' | paste -sd' '
    expect: "e4 nf3 bb5"
solution: |
  kafka-console-producer.sh --bootstrap-server localhost:9092 --topic moves --reader-property parse.key=true --reader-property key.separator=: < ~/lab/producer-basics/moves.txt
```

```task
id: pt-pinned
title: Pick the partition yourself
goal: |
  Write the three values `x`, `y` and `z` to partition 2 of the topic `pinned` (three partitions), and nothing to the other partitions.
setup: |
  @include shared/fresh-topic.sh
  fresh_topic pinned --partitions 3
hints:
  - "The console producer cannot name a partition; kcat can, with `-p`."
  - "`printf 'x\\ny\\nz\\n' | kcat -b localhost:9092 -P -t pinned -p 2`"
checks:
  - name: only partition 2 holds records, three of them
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic pinned
    expect: |
      pinned:0:0
      pinned:1:0
      pinned:2:3
    within: 20
solution: |
  printf 'x\ny\nz\n' | kcat -b localhost:9092 -P -t pinned -p 2
```

```task
id: pt-like-java
title: Hash like Java
goal: |
  The topic `java-side` holds the keys `a` to `f`, written by the Java console producer. Write the same six keys, each with the value `1`, to the topic `kcat-side` (also three partitions) with kcat, so that every key lands in the same partition number as in `java-side`.
setup: |
  @include shared/fresh-topic.sh
  fresh_topic java-side --partitions 3
  fresh_topic kcat-side --partitions 3
  printf 'a:1\nb:1\nc:1\nd:1\ne:1\nf:1\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic java-side --reader-property parse.key=true --reader-property key.separator=: >/dev/null 2>&1
hints:
  - "kcat's `-K:` splits each line into key and value."
  - "librdkafka's Java-compatible hash is `-X partitioner=murmur2_random`."
checks:
  - name: kcat-side holds the six keys
    run: kcat -b localhost:9092 -C -t kcat-side -o beginning -e -q -f '%k\n' | sort | paste -sd' '
    expect: "a b c d e f"
    within: 20
  - name: every key is in the same partition as in java-side
    run: |
      kcat -b localhost:9092 -C -t java-side -o beginning -e -q -f '%k %p\n' | sort > /tmp/pt-java.txt
      kcat -b localhost:9092 -C -t kcat-side -o beginning -e -q -f '%k %p\n' | sort > /tmp/pt-kcat.txt
      diff /tmp/pt-java.txt /tmp/pt-kcat.txt >/dev/null && echo same || echo different
    expect: same
solution: |
  printf 'a:1\nb:1\nc:1\nd:1\ne:1\nf:1\n' | kcat -b localhost:9092 -P -t kcat-side -K: -X partitioner=murmur2_random
```
