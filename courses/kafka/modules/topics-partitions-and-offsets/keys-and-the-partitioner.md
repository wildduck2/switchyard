---
id: keys-and-the-partitioner
title: Keys and the default partitioner
summary: "The producer, not the broker, decides which partition a record goes to. With a key, the Java client hashes the key's bytes with murmur2 and takes the result modulo the partition count; without one, it sticks to one partition until about a batch's worth of bytes has gone there, then moves on. Other clients may hash differently, which kcat shows."
minutes: 40
objectives:
  - Say who chooses a record's partition, and the three ways it is chosen (an explicit partition, a key, no key)
  - Explain the built-in partitioner of the Java client, murmur2 of the serialized key modulo the partition count, and predict that the same key always lands in the same partition
  - Explain sticky partitioning for records without a key, and why it replaced round robin (KIP-480, KIP-794)
  - Use `partitioner.ignore.keys` and `RoundRobinPartitioner` and say what each does to placement
  - See with kcat `-K` and `%p` that librdkafka's default partitioner (CRC32) places keys differently, and make it match with `partitioner=murmur2_random`
sources:
  - title: "Design: the producer, load balancing"
    url: https://kafka.apache.org/44/design/design/
  - title: "Producer configs: partitioner.class, partitioner.ignore.keys, partitioner.adaptive.partitioning.enable"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "BuiltInPartitioner.java"
    url: https://raw.githubusercontent.com/apache/kafka/trunk/clients/src/main/java/org/apache/kafka/clients/producer/internals/BuiltInPartitioner.java
  - title: "KIP-794: Strictly Uniform Sticky Partitioner"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-794%3A+Strictly+Uniform+Sticky+Partitioner
  - title: "Upgrading to 4.0: removed partitioner classes"
    url: https://kafka.apache.org/44/getting-started/upgrade/
  - title: "librdkafka configuration: partitioner"
    url: https://raw.githubusercontent.com/confluentinc/librdkafka/master/CONFIGURATION.md
resources:
  - title: "KIP-480: Sticky Partitioner"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-480%3A+Sticky+Partitioner
    kind: spec
    note: The first sticky partitioner, for records without a key, and the latency numbers that motivated it.
---

## The client chooses

A broker never moves a record to another partition. The producer looks up the topic's partitions and their leaders in the cluster metadata, picks one partition for each record, and sends the record straight to that partition's leader: "The client controls which partition it publishes messages to" ([design](https://kafka.apache.org/44/design/design/)). The piece of the producer that picks is the **partitioner**.

For each record, the Java client decides in this order:

1. **The record names a partition.** It goes there, no questions asked. The console producer cannot set one; kcat can with `-p`, and the client APIs take it as a field of the record.
2. **The record has a key.** The partitioner hashes the key and goes to the partition the hash points to.
3. **Neither.** The partitioner picks a "sticky" partition and keeps using it for a while.

The design page gives the purpose of the key: "if the key chosen was a user id then all data for a given user would be sent to the same partition. This in turn will allow consumers to make locality assumptions about their consumption."

## Keyed records: murmur2 modulo the count

The Java client's built-in partitioner computes a keyed record's partition in one line ([BuiltInPartitioner.java](https://raw.githubusercontent.com/apache/kafka/trunk/clients/src/main/java/org/apache/kafka/clients/producer/internals/BuiltInPartitioner.java)):

```java
return Utils.toPositive(Utils.murmur2(serializedKey)) % numPartitions;
```

- **`serializedKey`**: the key's bytes after the key serializer ran. The hash sees bytes, not your type, so the string `"42"` and a 4-byte integer 42 are different keys and may land in different partitions. Every producer of a topic must serialize keys the same way.
- **`Utils.murmur2`**: the 32-bit MurmurHash2 function, fast and well spread. The result is a signed 32-bit number.
- **`Utils.toPositive`**: clears the sign bit (`hash & 0x7fffffff`), so the number is never negative. It is not an absolute value; that difference is why other clients that use `abs()` get different answers for some keys.
- **`% numPartitions`**: the remainder modulo the topic's current partition count.

So the partition depends on exactly two things: the key's bytes and the number of partitions. The same key with the same count always gives the same partition, from any Java producer, on any machine, on any day. Change the count and the answer changes, which the next lesson takes apart.

Here are a few keys worked through for a topic of 3 partitions:

| Key | `murmur2` (signed) | `toPositive` | `% 3` |
| --- | --- | --- | --- |
| `alice` | 1951417749 | 1951417749 | 0 |
| `bob` | -2048144690 | 99338958 | 0 |
| `carol` | 271431602 | 271431602 | 2 |
| `dave` | 1727131798 | 1727131798 | 1 |
| `erin` | 708372308 | 708372308 | 2 |
| `frank` | -1883253241 | 264230407 | 1 |

`bob` hashes to a negative number; clearing the sign bit adds 2^31 to it. Check the table against a real producer:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic people --partitions 3
Created topic people.

$ printf 'alice:1\nbob:1\ncarol:1\ndave:1\nerin:1\nfrank:1\nalice:2\nbob:2\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic people --reader-property parse.key=true --reader-property key.separator=:

$ kcat -b localhost:9092 -C -t people -o beginning -e -q -f '%k -> %p\n' | sort
alice -> 0
alice -> 0
bob -> 0
bob -> 0
carol -> 2
dave -> 1
erin -> 2
frank -> 1
```

The console producer prints nothing with piped input. `%k -> %p` prints each record's key and partition; `sort` puts them in a stable order, since reading several partitions has none. Both `alice` records and both `bob` records share partition 0, as the hash said, and the six keys landed where the table put them.

```note A hash spreads keys, not load
Six keys over three partitions came out two, two and two here, but nothing guarantees an even split: two keys may well share a partition while another gets none. With thousands of keys the counts even out. With a few very busy keys, one partition can carry most of the traffic, a **hot partition**. [[topic-design]] covers skew.
```

## Records without a key: sticky partitioning

A record with a null key has nothing to hash. Older clients sent such records round robin, one per partition in turn. That spreads them evenly but makes many tiny batches, one per partition, and small batches cost throughput and latency. KIP-480 (Kafka 2.4) changed it to a **sticky** partitioner: keep sending to one partition until its batch is sent, then pick another.

KIP-794 (Kafka 3.3) found that this was "not uniform in a problematic way: it actually distributes more records to slower brokers", because a slow broker's batches stay open longer and keep collecting records. The partitioner built into the Java client since then switches by bytes instead of by batch. The producer configs page describes the default: it sends "records to a partition until at least batch.size bytes is produced to the partition", and for a record with no partition and no key it chooses "the sticky partition that changes when at least `batch.size` bytes are produced to the partition" ([producer configs](https://kafka.apache.org/44/configuration/producer-configs/)). `batch.size` defaults to 16384 bytes.

When it switches, it picks the next partition at random, favouring partitions whose queues of unsent bytes are shorter: with `partitioner.adaptive.partitioning.enable` at its default `true`, "the producer will try to adapt to broker performance and produce more messages to partitions hosted on faster brokers". Setting it to `false` picks uniformly.

See it with a small batch of lines without a key:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic loose --partitions 3
Created topic loose.

$ seq 1 20 | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic loose

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic loose
loose:0:0
loose:1:0
loose:2:20
```

All 20 records went to one partition, here partition 2: twenty short records are far less than 16 KB, so the partitioner never had a reason to switch. Which partition the first stint picks is random, so on your node it may be another one. Now send many more:

```console runnable
$ seq 1 50000 | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic loose

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic loose
loose:0:17993
loose:1:14153
loose:2:17874
```

The offsets add up to 50020: the 20 from before and the 50000 just sent. Your three numbers will differ, but they will be of the same size.

Fifty thousand records of a few bytes each are several hundred kilobytes, so the partitioner moved on dozens of times and every partition got a share. The split is close to even but not exact: each stint is about one `batch.size` of bytes, and each switch picks at random. Over time it evens out; for one small burst it does not.

Records without a key are spread for throughput. They have no per-key order, since consecutive records of the same "thing" may land anywhere. Use null keys only for records where order between them does not matter.

```note The history of the class names
Before 4.0, a producer could set `partitioner.class` to `DefaultPartitioner` or `UniformStickyPartitioner`. KIP-794 deprecated both in 3.3, and Kafka 4.0 removed them: "The `org.apache.kafka.clients.producer.internals.DefaultPartitioner` and `...UniformStickyPartitioner` classes were removed" ([upgrade notes](https://kafka.apache.org/44/getting-started/upgrade/)). Today the default logic is used when `partitioner.class` is not set at all, and an old config that names one of those classes fails to start. Leave `partitioner.class` unset unless you have a reason.
```

## Changing the partitioner

Three settings change placement. Each is a producer config, so the console producer takes it with `--command-property`.

| Setting | Default | Effect |
| --- | --- | --- |
| `partitioner.class` | unset (the built-in logic above) | A class implementing `org.apache.kafka.clients.producer.Partitioner`. Kafka ships one, `RoundRobinPartitioner`. |
| `partitioner.ignore.keys` | `false` | With `true`, "the producer won't use record keys to choose a partition": keyed records are placed like null-keyed ones. |
| `partitioner.adaptive.partitioning.enable` | `true` | Favour partitions on faster brokers when switching; `false` picks uniformly. |

`partitioner.ignore.keys=true` keeps the keys on the records (consumers still see them) but stops them from choosing the partition:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic people-loose --partitions 3
Created topic people-loose.

$ printf 'alice:1\nbob:1\ncarol:1\ndave:1\nerin:1\nfrank:1\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic people-loose --reader-property parse.key=true --reader-property key.separator=: --command-property partitioner.ignore.keys=true

$ kcat -b localhost:9092 -C -t people-loose -o beginning -e -q -f '%k -> %p\n' | sort
alice -> 1
bob -> 1
carol -> 1
dave -> 1
erin -> 1
frank -> 1
```

All six landed in one sticky partition, here partition 1, the keys ignored; with their keys they would have gone to 0, 0, 2, 1, 2 and 1, as on `people`. That is useful when the key is there for consumers (to label records, or for compaction later) but placement should be for throughput only.

`RoundRobinPartitioner` sends "each record in a series of consecutive records ... to a different partition, regardless of whether the 'key' is provided or not". The docs add a warning: "There's a known issue that will cause uneven distribution when a new batch is created. See KAFKA-9965." See it:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic turns --partitions 3
Created topic turns.

$ seq 1 6 | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic turns --command-property partitioner.class=org.apache.kafka.clients.producer.RoundRobinPartitioner

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic turns
turns:0:2
turns:1:2
turns:2:2
```

Six records over three partitions, two each: on 4.4 round robin does what it says. The KAFKA-9965 warning still on the configs page is about older clients. Up to 3.9, when a record was the first for a partition and needed a new batch, the producer called a custom partitioner a second time, which advanced the round-robin counter twice and skipped a partition (the same six records came out three, three and none). Kafka 4.0 removed that second call together with the `Partitioner.onNewBatch` hook, so a 4.x client counts each record once. Round robin still makes the small batches that sticky partitioning was built to avoid: every record opens or joins a batch on a different partition. It is rarely what you want.

## Another client, another hash

A partitioner is code in the client, so a different client library can place the same key somewhere else. kcat is built on librdkafka, whose default `partitioner` is `consistent_random`: "CRC32 hash of key (Empty and NULL keys are randomly partitioned)" ([librdkafka configuration](https://raw.githubusercontent.com/confluentinc/librdkafka/master/CONFIGURATION.md)). CRC32, not murmur2.

Produce the same six keys with kcat. `-P` produces, and `-K:` splits each line at the first `:` into key and value; there is no `-p`, so the partitioner decides:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic people-rd --partitions 3
Created topic people-rd.

$ printf 'alice:1\nbob:1\ncarol:1\ndave:1\nerin:1\nfrank:1\n' | kcat -b localhost:9092 -P -t people-rd -K:

$ kcat -b localhost:9092 -C -t people-rd -o beginning -e -q -f '%k -> %p\n' | sort
alice -> 2
bob -> 2
carol -> 2
dave -> 2
erin -> 0
frank -> 2
```

Every key except `carol` landed somewhere other than where the Java producer put it, and five of the six keys share partition 2, while the Java hash spread the same keys two, two and two. Neither is wrong; they are different functions, and with six keys either one can bunch them up. It matters as soon as two kinds of producer write the same topic: a Java service and a Python, Go or Node service (all librdkafka-based) writing `alice` would split her events over two partitions, and her order with them.

librdkafka offers the Java behaviour as `murmur2_random`, "functionally equivalent to the default partitioner in the Java Producer". kcat passes any librdkafka setting with `-X name=value`:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic people-m2 --partitions 3
Created topic people-m2.

$ printf 'alice:1\nbob:1\ncarol:1\ndave:1\nerin:1\nfrank:1\n' | kcat -b localhost:9092 -P -t people-m2 -K: -X partitioner=murmur2_random

$ kcat -b localhost:9092 -C -t people-m2 -o beginning -e -q -f '%k -> %p\n' | sort
alice -> 0
bob -> 0
carol -> 2
dave -> 1
erin -> 2
frank -> 1
```

`partitioner` is a topic-level property in librdkafka, but librdkafka accepts a topic property set on its global configuration and uses it as the default for every topic, so it works without kcat's `topic.` prefix. Now kcat agrees with the console producer key for key. The librdkafka partitioners:

| `partitioner` | Hash | Null key |
| --- | --- | --- |
| `consistent_random` (default) | CRC32 | random |
| `consistent` | CRC32 | one fixed partition |
| `murmur2_random` | murmur2, as Java | random |
| `murmur2` | murmur2, as Java | one fixed partition |
| `fnv1a_random`, `fnv1a` | FNV-1a | random, or one fixed partition |
| `random` | none | random |

A mixed fleet should set `murmur2_random` on every librdkafka producer, so all of them agree with Java. [[node-clients]] and [[other-clients]] set it in code.

```mistakes
- **Assuming the broker places records.** The producer does; two clients with different partitioners place one key differently.
- **Mixing key encodings.** `"42"` as a string and 42 as an integer are different bytes, so different keys.
- **Reading `toPositive` as `abs`.** It clears the sign bit; a client that uses `abs()` disagrees for negative hashes.
- **Expecting null keys to spread evenly in a small burst.** They stick to one partition for about `batch.size` bytes.
- **Setting `partitioner.class` to `DefaultPartitioner` from an old guide.** It was removed in 4.0; leave the setting unset.
```

## Practice

```quiz
id: kp-who
question: Who decides which partition a record goes to?
options:
  - The partition's leader broker
  - The active controller
  - text: The producer's partitioner
    correct: true
  - The consumer group
explain: The client looks up the partitions in the metadata and sends each record straight to the chosen partition's leader.
```

```quiz
id: kp-formula
question: How does the Java producer choose a partition for a keyed record, with no partition set?
options:
  - CRC32 of the key, modulo the partition count
  - text: murmur2 of the serialized key with the sign bit cleared, modulo the partition count
    correct: true
  - The partition with the shortest queue
  - The next partition in turn
explain: "`Utils.toPositive(Utils.murmur2(serializedKey)) % numPartitions`."
```

```quiz
id: kp-null
question: The console producer sends 30 short lines with no key to a 6-partition topic. Where do they go?
options:
  - Five to each partition
  - text: Most likely all to one partition, since the sticky partitioner switches only after about batch.size bytes
    correct: true
  - All to partition 0
  - They are rejected without a key
explain: Thirty short records are far less than 16384 bytes.
```

```quiz
id: kp-ignore
question: What does partitioner.ignore.keys=true change?
options:
  - It removes the keys from the records
  - text: Keys stay on the records but no longer choose the partition
    correct: true
  - It hashes keys with CRC32
  - It makes every record go to partition 0
explain: The records are placed like null-keyed ones.
```

```quiz
id: kp-mixed
question: A Java service and a Go service using librdkafka with default settings both write records with the key `alice` to one topic. What happens?
options:
  - Both put alice in the same partition, since the key is the same
  - text: They may put alice in different partitions, since librdkafka's default hashes with CRC32
    correct: true
  - The broker rejects one of them
  - The Go service's records have no key
explain: Set `partitioner=murmur2_random` on the librdkafka side to match Java.
```

```quiz
id: kp-removed
question: An old producer config sets partitioner.class=org.apache.kafka.clients.producer.internals.DefaultPartitioner. What happens on a 4.4 client?
options:
  - It works as before
  - text: It fails, since Kafka 4.0 removed that class; leaving the setting unset gives the default logic
    correct: true
  - It falls back to round robin
  - It is ignored with a warning
explain: KIP-794 deprecated it in 3.3 and 4.0 removed it.
```

```task
id: kp-acct
title: Where does a key land?
goal: |
  The topic `payments` has 6 partitions. Find out which partition the Java producer (the console producer) puts records with the key `acct-42` in, and write that partition number to `~/lab/partitions/acct-42.txt`.
setup: |
  @include shared/reset.sh
  reset_topic payments
  make_topic payments 6
  mkdir -p /home/learner/lab/partitions
  rm -f /home/learner/lab/partitions/acct-42.txt
folder: /home/learner/lab/partitions
hints:
  - "Produce one record with the key `acct-42` with the console producer, `parse.key=true` and `key.separator=:`."
  - "Then `kcat -C -t payments -o beginning -e -q -f '%k %p\\n'` shows its partition."
checks:
  - name: acct-42.txt names the partition murmur2 picks
    run: tr -d ' \n' < /home/learner/lab/partitions/acct-42.txt
    expect: "3"
solution: |
  printf 'acct-42:probe\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic payments --reader-property parse.key=true --reader-property key.separator=:
  kcat -b localhost:9092 -C -t payments -o beginning -e -q -f '%k %p\n'
  echo 3 > ~/lab/partitions/acct-42.txt
```

```task
id: kp-agree
title: Make kcat agree with Java
goal: |
  Produce four records to the 4-partition topic `ledger-mixed` with kcat, without choosing partitions yourself, so that each key lands where the Java producer would put it: `acct-42` with the value `a`, `acct-7` with `b`, `acct-13` with `c` and `sku-1` with `d`.
setup: |
  @include shared/reset.sh
  reset_topic ledger-mixed
  make_topic ledger-mixed 4
hints:
  - "kcat's default partitioner hashes with CRC32. `-X partitioner=murmur2_random` makes it hash like Java."
  - "`printf 'acct-42:a\\n...' | kcat -b localhost:9092 -P -t ledger-mixed -K: -X partitioner=murmur2_random`"
checks:
  - name: each key is in the partition murmur2 picks for 4 partitions
    run: kcat -b localhost:9092 -C -t ledger-mixed -o beginning -e -q -f '%k=%s %p\n' | sort
    expect: |
      acct-13=c 2
      acct-42=a 3
      acct-7=b 0
      sku-1=d 3
    within: 20
solution: |
  printf 'acct-42:a\nacct-7:b\nacct-13:c\nsku-1:d\n' | kcat -b localhost:9092 -P -t ledger-mixed -K: -X partitioner=murmur2_random
```
