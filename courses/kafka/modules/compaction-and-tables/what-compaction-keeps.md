---
id: what-compaction-keeps
title: What compaction keeps
summary: "Retention throws old segments away whole. Compaction keeps a topic's history down to the latest record for each key instead, so the topic can always rebuild the current state of every key. Turn it on with cleanup.policy=compact, see the head and the tail of a compacted log, and watch with kcat and kafka-dump-log.sh that the survivors keep their offsets and their order."
minutes: 35
objectives:
  - Explain which data compaction is for, and how it differs from retention by time and size
  - Set `cleanup.policy` to `compact`, `compact,delete` or `delete`, at creation and on a live topic
  - Name the head and the tail of a compacted log, and say what a consumer sees in each
  - Show that compaction keeps the latest value per key, at its original offset, in its original order
  - Explain why a compacted topic refuses records without a key
sources:
  - title: "Design: log compaction"
    url: https://kafka.apache.org/44/design/design/#log-compaction
  - title: "Topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "Broker configs"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "LogValidator.java (records without keys on compacted topics)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/LogValidator.java
  - title: "kcat README"
    url: https://github.com/edenhill/kcat
---

## Keyed, changing data

[[the-log-on-disk]] showed the `delete` policy: segments go whole when they are too old or the partition too big. That suits events that stand alone, a click or a log line, where an old one is simply no longer interesting.

Some topics hold something else: the **changes to keyed, mutable data**. The design docs' example is a topic of email addresses, keyed by user id, where every change of address is a new record ([design](https://kafka.apache.org/44/design/design/#log-compaction)):

```text
123 => bill@microsoft.com
        .
        .
        .
123 => bill@gatesfoundation.org
        .
        .
        .
123 => bill@gmail.com
```

Time retention is wrong for this. After seven days the record for a user who changed address once, a year ago, is gone, and a new consumer reading the topic from the start can no longer learn that user's address. Infinite retention is wrong too: the topic grows with every change, even when the set of users does not.

**Log compaction** is the third way. It "ensures that Kafka will always retain at least the last known value for each message key within the log of data for a single topic partition." Older records for a key go once a newer one exists; the newest stays for as long as the topic does. So "downstream consumers can restore their own state off this topic without us having to retain a complete log of all changes." The docs name three uses: keeping a cache, search index or warehouse in step with a database (change data capture), event sourcing, and journaling a process's local state so another can take over, as Kafka Streams does (the fourth lesson).

## cleanup.policy

The topic config **`cleanup.policy`** picks the policy; its broker default is **`log.cleanup.policy`**:

| Value | What happens to old data |
| --- | --- |
| `delete` (the default) | whole segments go by `retention.ms` and `retention.bytes` |
| `compact` | older records for a key go once a newer record with the same key exists; nothing goes by age or size |
| `compact,delete` | both: segments go by retention, and those that remain are compacted |
| empty | nothing is ever removed: "An empty list means infinite retention" |

The type is a list, so `compact,delete` and `delete,compact` mean the same. The topic configs page puts it: "old segments will be discarded per the retention time and size configuration, while retained segments will be compacted" ([topic configs](https://kafka.apache.org/44/configuration/topic-configs/)). The policy is per topic, so one cluster has delete topics, compacted topics and both side by side.

Compaction is done by the **log cleaner**, a pool of background threads in every broker. It is on by default. Its old switch `log.cleaner.enable` still exists in 4.4, but it "has been deprecated and will be removed in Kafka 5.0. Users should not set it to false" ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)): Kafka's own `__consumer_offsets` is compacted, so a broker without a cleaner would let it grow for ever. The next lesson takes the cleaner apart.

## A compacted topic

Make one. Three settings beyond the policy make the lab fast; the next lesson explains each:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic users --partitions 1 --config cleanup.policy=compact --config segment.ms=100 --config min.cleanable.dirty.ratio=0.01 --config file.delete.delay.ms=1000
Created topic users.
```

- **`cleanup.policy=compact`**: the topic is compacted.
- **`segment.ms=100`**: roll the active segment once its records span 100 ms. The cleaner never touches the active segment, so records must leave it first.
- **`min.cleanable.dirty.ratio=0.01`**: clean once 1% of the log is new, instead of the default 50%.
- **`file.delete.delay.ms=1000`**: remove replaced segment files after one second instead of a minute, as in [[the-log-on-disk]].

Write five changes for three users in one go, two of them overwriting earlier ones:

```console runnable
$ printf 'u1:ada@example.com\nu2:bo@example.com\nu1:ada@example.org\nu3:cy@example.com\nu2:bo@example.net\n' | kcat -b localhost:9092 -P -t users -K:

$ kcat -b localhost:9092 -C -t users -o beginning -e -q -K: 2>/dev/null
u1:ada@example.com
u2:bo@example.com
u1:ada@example.org
u3:cy@example.com
u2:bo@example.net
```

- **`-P -K:`**: produce, splitting each line at the first `:` into key and value, as in [[first-steps]].
- **`-C -o beginning -e -q -K:`**: consume from the first offset, exit at the end of the partition, print nothing but records, and print each as `key:value`.
- **`2>/dev/null`** hides librdkafka's `CONFWARN` warning on stderr, which [[first-steps]] explained.

All five are there. Nothing is compacted yet, and nothing will be: they are all in the active segment.

```console runnable
$ ls /var/lib/kafka/data/users-0 | grep '\.log$'
00000000000000000000.log
```

One more record, written more than 100 ms later, rolls the segment. `sleep 1` makes sure of the gap:

```console runnable
$ sleep 1

$ echo 'u4:di@example.com' | kcat -b localhost:9092 -P -t users -K:

$ ls /var/lib/kafka/data/users-0 | grep '\.log$'
00000000000000000000.log
00000000000000000005.log
```

Segment `0` is closed, holding offsets 0 to 4, and `5` is active with `u4`. The cleaner looks for work every 15 seconds when it has none, so wait until the topic holds four records, for at most two minutes:

```console runnable
$ timeout 120 sh -c 'until [ "$(kcat -b localhost:9092 -C -t users -o beginning -e -q 2>/dev/null | wc -l)" -eq 4 ]; do sleep 2; done'

$ kcat -b localhost:9092 -C -t users -o beginning -e -q -K: 2>/dev/null
u1:ada@example.org
u3:cy@example.com
u2:bo@example.net
u4:di@example.com
```

Each user's latest address, and only that. The table view is the point: read the topic from the start and you have the current state of every key.

## Offsets stay, order stays

Print the offsets:

```console runnable
$ kcat -b localhost:9092 -C -t users -o beginning -e -q -f '%o %k=%s\n' 2>/dev/null
2 u1=ada@example.org
3 u3=cy@example.com
4 u2=bo@example.net
5 u4=di@example.com
```

`-f` prints through a format: `%o` the offset, `%k` the key, `%s` the value. Offsets 0 and 1 are gone, and nothing was renumbered: `u1`'s survivor is still offset 2, where it was written. The docs list the guarantees ([design](https://kafka.apache.org/44/design/design/#log-compaction)):

1. A consumer that keeps up "will see every message that is written; these messages will have sequential offsets." Compaction only removes records that are superseded, and only behind the head.
2. "Ordering of messages is always maintained. Compaction will never re-order messages, just remove some."
3. "The offset for a message never changes. It is the permanent identifier for a position in the log."
4. A consumer reading from the start "will see at least the final state of all records in the order they were written", plus the deletes, if it is quick enough; the third lesson takes that up.

An offset that was compacted away is still a valid position: "this position is indistinguishable from the next highest offset that does appear in the log." Start at offset 0 or 1 and the first record you get is offset 2:

```console runnable
$ kcat -b localhost:9092 -C -t users -o 1 -e -q -f '%o %k=%s\n' 2>/dev/null
2 u1=ada@example.org
3 u3=cy@example.com
4 u2=bo@example.net
5 u4=di@example.com
```

And the earliest offset did not move; compaction removes records from inside the log, not its start:

```console runnable
$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic users --time earliest
users:0:0

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic users --time latest
users:0:6
```

So the rule from [[first-steps]], records = latest - earliest, no longer holds: 6 - 0 is six, and the partition holds four.

## The head and the tail

The design docs draw a compacted log in two parts:

- **The tail**: the part the cleaner has already cleaned. One record per key at most, with gaps in the offsets.
- **The head**: everything written since the last cleaning, the active segment included. It "is identical to a traditional Kafka log. It has dense, sequential offsets and retains all messages."

A consumer that reads the head sees every change, duplicates included; a consumer that starts from the beginning reads the tail first, the latest values as of the last cleaning, then the head. Compaction only ever moves the line between them forward, and the cleaner keeps the offset of that line in a checkpoint file, the next lesson's subject.

## What kafka-dump-log.sh shows

The cleaner rewrote segment `0`. Dump it, as in [[the-log-on-disk]]:

```console runnable
$ kafka-dump-log.sh --files /var/lib/kafka/data/users-0/00000000000000000000.log --print-data-log
Dumping /var/lib/kafka/data/users-0/00000000000000000000.log
Log starting offset: 0
baseOffset: 0 lastOffset: 4 count: 3 baseSequence: -1 lastSequence: -1 producerId: -1 producerEpoch: -1 partitionLeaderEpoch: 0 isTransactional: false isControl: false deleteHorizonMs: OptionalLong.empty position: 0 CreateTime: 1794683912241 size: 131 magic: 2 compresscodec: none crc: 566871179 isvalid: true
| offset: 2 CreateTime: 1794683912241 keySize: 2 valueSize: 15 sequence: -1 headerKeys: [] key: u1 payload: ada@example.org
| offset: 3 CreateTime: 1794683912241 keySize: 2 valueSize: 14 sequence: -1 headerKeys: [] key: u3 payload: cy@example.com
| offset: 4 CreateTime: 1794683912241 keySize: 2 valueSize: 14 sequence: -1 headerKeys: [] key: u2 payload: bo@example.net
Non-consecutive offsets in /var/lib/kafka/data/users-0/00000000000000000000.log
  -1 is followed by 2
```

Read it against the original:

- **`baseOffset: 0 lastOffset: 4 count: 3`**: kcat sent the five lines as one batch, which still covers offsets 0 to 4 but now holds three records. The cleaner rebuilt the batch with the survivors and kept its first and last offset, so the producer's sequence information, where there is any, stays correct ([MemoryRecords.java](https://raw.githubusercontent.com/apache/kafka/4.4/clients/src/main/java/org/apache/kafka/common/record/internal/MemoryRecords.java)).
- **The record lines** start at offset 2: 0 and 1, the overwritten addresses of `u1` and `u2`, are gone from the file, not just hidden.
- **`Non-consecutive offsets ... -1 is followed by 2`**: the tool checks that each record's offset is one more than the one before, starting its count at -1, and lists every jump. The first record of this file is offset 2, so it reports the gap that compaction left at 0 and 1. On a compacted topic this is expected, not damage.
- **`producerId: -1`**: kcat is not idempotent, as [[the-log-on-disk]] showed. That matters in the last lesson, where an idempotent producer's batches behave differently.
- **`deleteHorizonMs: OptionalLong.empty`**: this batch holds no tombstones. The third lesson fills it in.

The directory shows what the rewrite left: the same base offset, a smaller file.

```console runnable
$ ls -l /var/lib/kafka/data/users-0 | grep -E '\.(log|cleaned|swap|deleted)'
-rw-r--r-- 1 learner learner      131 Nov 14 19:18 00000000000000000000.log
-rw-r--r-- 1 learner learner       84 Nov 14 19:18 00000000000000000005.log
```

Segment `0` is now 131 bytes, the `size: 131` of the dump. No `.cleaned`, `.swap` or `.deleted` file is left: the old file went one second after the swap, by `file.delete.delay.ms`.

## Keys are required

Compaction works per key, so a compacted topic refuses records without one. The broker's validator checks every record: "Compacted topic cannot accept message without key in topic partition" ([LogValidator.java](https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/LogValidator.java)), with the error code `INVALID_RECORD`, which [[delivery-guarantees]] listed as not retriable:

```console runnable
$ echo 'no key here' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic users
[2026-11-14 19:18:48,914] ERROR Error when sending message to topic users with key: null, value: 11 bytes with error: (org.apache.kafka.clients.producer.internals.ErrorLoggingCallback)
org.apache.kafka.common.InvalidRecordException: Compacted topic cannot accept message without key in topic partition users-0
```

The console producer logs the failure through its callback, `ErrorLoggingCallback`: the record had no key and an 11-byte value, `no key here`. `InvalidRecordException` is the Java client's exception for `INVALID_RECORD`, and its message is the broker's own text.

The policy applies to `compact,delete` too: any policy that includes `compact` needs keys.

## Changing the policy of a live topic

`cleanup.policy` can be changed on an existing topic with `kafka-configs.sh`. A value with a comma goes in square brackets, as [[the-log-on-disk]] noted:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic prefs --partitions 1
Created topic prefs.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name prefs --alter --add-config cleanup.policy=[compact,delete],retention.ms=604800000
Completed updating config for topic prefs.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name prefs --describe
Dynamic configs for topic prefs are:
  cleanup.policy=compact,delete sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:cleanup.policy=compact,delete, DEFAULT_CONFIG:log.cleanup.policy=delete}
  retention.ms=604800000 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:retention.ms=604800000}
```

`DEFAULT_CONFIG:log.cleanup.policy=delete` is the broker default the topic overrides. The `retention.ms` line lists only the topic's own value: the broker's built-in default is set in hours, `log.retention.hours=168`, and describe lists it as a synonym only when `log.retention.ms` is set too. Switching a topic with history to `compact` makes the cleaner compact it all, the old segments included, once they qualify. Switching back to `delete` stops compaction; what was removed stays removed.

```mistakes
- **Expecting compaction to happen right after a write.** The active segment is never cleaned; records wait for a roll and the cleaner's next pass.
- **Writing records without keys to a compacted topic.** The broker rejects them with `INVALID_RECORD`.
- **Counting records as latest minus earliest on a compacted topic.** Compaction leaves gaps; the earliest offset does not move.
- **Treating compaction as deduplication for readers.** The head still holds every change; consumers see duplicates until the cleaner runs, and after.
- **Writing `cleanup.policy=compact,delete` in `--add-config` without brackets.** The comma splits it into two configs; use `[compact,delete]`.
- **Disabling the log cleaner.** `log.cleaner.enable` is deprecated, and without the cleaner `__consumer_offsets` grows without bound.
```

## Practice

```quiz
id: wc-keeps
question: A compacted partition received `k1=a`, `k2=b`, `k1=c`, `k2=d`, `k3=e`, and all of them are in closed segments the cleaner has cleaned. What does a consumer reading from the beginning get?
options:
  - "`k1=a`, `k2=b`, `k3=e`"
  - text: "`k1=c`, `k2=d`, `k3=e`, in that order"
    correct: true
  - "`k3=e`, `k2=d`, `k1=c`"
  - All five records
explain: The latest value per key survives, in the order it was written.
```

```quiz
id: wc-offsets
question: After compaction, `k1=c` is the first record of the partition. It was written at offset 2. What is its offset now?
options:
  - 0, because it is the first record
  - text: 2; offsets never change
    correct: true
  - It depends on the segment
  - 1
explain: The offset is a permanent identifier; compaction leaves gaps instead of renumbering.
```

```quiz
id: wc-gap
question: Offsets 0 and 1 of a partition were compacted away; offset 2 holds a record. A consumer asks to start at offset 0. What does it get first?
options:
  - An `OFFSET_OUT_OF_RANGE` error
  - text: The record at offset 2
    correct: true
  - An empty record at offset 0
  - Nothing until offset 0 is written again
explain: A compacted-away offset is the same position as the next offset that exists.
```

```quiz
id: wc-policy
question: Which `cleanup.policy` deletes segments by `retention.ms` and compacts the segments that remain?
options:
  - "`compact`"
  - "`delete`"
  - text: "`compact,delete`"
    correct: true
  - An empty list
explain: An empty list removes nothing; `compact` alone never deletes by age or size.
```

```quiz
id: wc-head
question: Which part of a compacted log has dense, sequential offsets and every record ever written to it?
options:
  - The tail
  - text: The head, everything since the last cleaning, the active segment included
    correct: true
  - Neither; compaction leaves gaps everywhere
  - Only the first segment
explain: The tail is the cleaned part, with one record per key at most.
```

```quiz
id: wc-nokey
question: A producer sends a record with a null key to a topic with `cleanup.policy=compact,delete`. What happens?
options:
  - It is stored and kept for ever
  - It is stored and deleted by retention only
  - text: The broker rejects it with `INVALID_RECORD`
    correct: true
  - The broker assigns a random key
explain: Any policy that includes compact needs a key on every record.
```

```task
id: wc-profiles
title: A compacted topic of profiles
goal: |
  Create the topic `profiles` with one partition, compacted (`cleanup.policy` = `compact`), with `segment.ms` = 100 and `min.cleanable.dirty.ratio` = 0.01 so the cleaner acts quickly. Write these four records with kcat, keys before the `:`, in one command:

  `p1:red`, `p2:green`, `p1:blue`, `p2:black`

  Then, after a second, write `p3:white` so the first segment rolls, and let the cleaner compact it. The topic must end with the latest colour of each key at its original offset.
setup: |
  t=profiles
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$t" >/dev/null 2>&1
  timeout 60 sh -c "while kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx '$t'; do sleep 1; done"
hints:
  - "`kafka-topics.sh --bootstrap-server localhost:9092 --create --topic profiles --partitions 1 --config cleanup.policy=compact --config segment.ms=100 --config min.cleanable.dirty.ratio=0.01`"
  - "`printf 'p1:red\\np2:green\\np1:blue\\np2:black\\n' | kcat -b localhost:9092 -P -t profiles -K:`"
  - "`sleep 1`, then `echo p3:white | kcat -b localhost:9092 -P -t profiles -K:`. The cleaner runs within about 15 seconds."
checks:
  - name: profiles is compacted
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name profiles --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:cleanup\.policy=[a-z,]*[a-z]'
    expect: "DYNAMIC_TOPIC_CONFIG:cleanup.policy=compact"
  - name: the latest value of each key remains, at its original offset
    run: kcat -b localhost:9092 -C -t profiles -o beginning -e -q -f '%o %k=%s\n' 2>/dev/null
    expect: |
      2 p1=blue
      3 p2=black
      4 p3=white
    within: 120
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic profiles --partitions 1 --config cleanup.policy=compact --config segment.ms=100 --config min.cleanable.dirty.ratio=0.01
  printf 'p1:red\np2:green\np1:blue\np2:black\n' | kcat -b localhost:9092 -P -t profiles -K:
  sleep 1
  echo p3:white | kcat -b localhost:9092 -P -t profiles -K:
```

```task
id: wc-convert
title: Compact a live topic
goal: |
  The topic `stock` uses the default `delete` policy and holds nine stock levels for three products, several per product. Without recreating it, make it compacted (`cleanup.policy` = `compact`), with `segment.ms` = 100 and `min.cleanable.dirty.ratio` = 0.01. Then write `s9:1` to it with kcat so that the segment holding the nine records rolls, and let the cleaner keep only the latest level per product.
setup: |
  t=stock
  opts="--partitions 1"
  @include shared/fresh-topic.sh
  printf 's1:10\ns2:20\ns3:30\ns1:9\ns2:19\ns1:8\ns3:29\ns2:18\ns1:7\n' | kcat -b localhost:9092 -P -t stock -K: 2>/dev/null
hints:
  - "`kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name stock --alter --add-config cleanup.policy=compact,segment.ms=100,min.cleanable.dirty.ratio=0.01`"
  - "`echo s9:1 | kcat -b localhost:9092 -P -t stock -K:`"
checks:
  - name: stock is compacted, with a short segment.ms
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name stock --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:[a-z.]*=[a-z0-9.,]*[a-z0-9]' | sort
    expect: |
      DYNAMIC_TOPIC_CONFIG:cleanup.policy=compact
      DYNAMIC_TOPIC_CONFIG:min.cleanable.dirty.ratio=0.01
      DYNAMIC_TOPIC_CONFIG:segment.ms=100
  - name: one record per product remains, the latest, at its original offset
    run: kcat -b localhost:9092 -C -t stock -o beginning -e -q -f '%o %k=%s\n' 2>/dev/null
    expect: |
      6 s3=29
      7 s2=18
      8 s1=7
      9 s9=1
    within: 120
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name stock --alter --add-config cleanup.policy=compact,segment.ms=100,min.cleanable.dirty.ratio=0.01
  echo s9:1 | kcat -b localhost:9092 -P -t stock -K:
```
