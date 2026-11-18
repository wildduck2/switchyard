---
id: tombstones-and-deletes
title: Tombstones and deletes
summary: "Compaction never forgets a key by itself; the latest value stays for ever. To delete a key, write a tombstone: the key with a null value. The cleaner then removes the key's older records, stamps the tombstone's batch with a delete horizon delete.retention.ms ahead, and removes the tombstone itself on a later pass. Send tombstones with kcat -Z and the console producer, follow one through both passes in kafka-dump-log.sh, and see why a slow consumer can miss a delete."
minutes: 35
objectives:
  - Write a tombstone with `kcat -Z`, the console producer's `null.marker` and a client, and tell it from an empty value
  - Follow a tombstone from its first cleaning, which removes the key's older records, to its own removal
  - Read `deleteHorizonMs` in a dump, and explain why it is set once and needs a later pass to act on
  - Set `delete.retention.ms` and explain the bound it puts on consumers that rebuild state
  - Explain why a consumer that lags more than `delete.retention.ms` can keep a deleted key
sources:
  - title: "Design: log compaction"
    url: https://kafka.apache.org/44/design/design/#log-compaction
  - title: "Topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "Cleaner.java (which records a pass keeps)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/Cleaner.java
  - title: "MemoryRecords.java (filterTo sets the delete horizon)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4/clients/src/main/java/org/apache/kafka/common/record/internal/MemoryRecords.java
  - title: "KIP-534: Retain tombstones and transaction markers for approximately delete.retention.ms milliseconds"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-534%3A+Retain+tombstones+and+transaction+markers+for+approximately+delete.retention.ms+milliseconds
  - title: "kcat README"
    url: https://github.com/edenhill/kcat
---

## A null value deletes a key

Compaction keeps the latest record of every key, so a key that was written once stays in the topic for as long as the topic exists. A user who closed their account, a product taken off sale: something has to say "this key is gone". In Kafka that is a **tombstone**: "A message with a key and a null payload will be treated as a delete from the log" ([design](https://kafka.apache.org/44/design/design/#log-compaction)). It "will cause any prior message with that key to be removed (as would any new message with that key), but delete markers are special in that they will themselves be cleaned out of the log after a period of time to free up space."

Null is not empty. A record whose value is the empty string has a value of length 0 and is an ordinary latest value; only a value of length -1, null, is a tombstone. [[first-steps]] showed the difference in kcat's `%S`.

How to write one:

| Client | A tombstone for key `m2` |
| --- | --- |
| kcat | `printf 'm2:\n' \| kcat -b localhost:9092 -P -t T -K: -Z`: `-Z` sends an empty value as null |
| console producer | `--reader-property parse.key=true --reader-property key.separator=: --reader-property null.marker=NULL` and a line `m2:NULL`; a key or value equal to the marker is sent as null |
| Java | `new ProducerRecord<>("T", "m2", null)` |
| `@confluentinc/kafka-javascript` | `{ key: 'm2', value: null }` ([[node-clients]]) |

## A tombstone's life

Make a topic of members whose tombstones stay 10 seconds after their first cleaning:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic members --partitions 1 --config cleanup.policy=compact --config segment.ms=100 --config min.cleanable.dirty.ratio=0.01 --config delete.retention.ms=10000 --config file.delete.delay.ms=1000
Created topic members.
```

**`delete.retention.ms`** is "The amount of time to retain delete tombstone markers for log compacted topics" ([topic configs](https://kafka.apache.org/44/configuration/topic-configs/)); its broker default is `log.cleaner.delete.retention.ms`, and the default is 86400000, one day.

Three members, a delete for `m2`, and a fourth member to roll the segment the tombstone is in:

```console runnable
$ printf 'm1:ann\nm2:ben\nm3:cat\n' | kcat -b localhost:9092 -P -t members -K:

$ sleep 1; printf 'm2:\n' | kcat -b localhost:9092 -P -t members -K: -Z

$ sleep 1; echo 'm4:dee' | kcat -b localhost:9092 -P -t members -K:

$ kcat -b localhost:9092 -C -t members -o beginning -e -q -K: -Z 2>/dev/null
m1:ann
m2:ben
m3:cat
m2:NULL
m4:dee
```

On the consumer side **`-Z`** prints a null value as `NULL` instead of nothing ([kcat README](https://github.com/edenhill/kcat)), so the tombstone at offset 3 is visible. Without `-Z` it would print as `m2:`, the same as an empty string. The Java console consumer prints a null value as `null`, its formatter's default `null.literal`.

### The first pass removes the older records

Segments `0` (offsets 0 to 2) and `3` (the tombstone) are closed. Wait until the cleaner has removed `m2:ben`, which leaves four records; the wait gives up after two minutes:

```console runnable
$ timeout 120 sh -c 'until [ "$(kcat -b localhost:9092 -C -t members -o beginning -e -q 2>/dev/null | wc -l)" -eq 4 ]; do sleep 2; done'

$ kcat -b localhost:9092 -C -t members -o beginning -e -q -f '%o %k %S\n' 2>/dev/null
0 m1 3
2 m3 3
3 m2 -1
4 m4 3
```

`%S` prints the value's length: 3 for the names, **-1** for the tombstone. `m2:ben` at offset 1 is gone; the tombstone at 3 is still there. A consumer reading from the start now sees `m2` only as deleted, which is what it needs: if it held `m2` from an earlier read, the tombstone tells it to drop it.

The dump shows what the cleaner did to the tombstone's batch:

```console runnable
$ kafka-dump-log.sh --files /var/lib/kafka/data/members-0/00000000000000000000.log --print-data-log | cut -c1-240
Dumping /var/lib/kafka/data/members-0/00000000000000000000.log
Log starting offset: 0
baseOffset: 0 lastOffset: 2 count: 2 baseSequence: -1 lastSequence: -1 producerId: -1 producerEpoch: -1 partitionLeaderEpoch: 0 isTransactional: false isControl: false deleteHorizonMs: OptionalLong.empty position: 0 CreateTime: 179468402364
| offset: 0 CreateTime: 1794684023647 keySize: 2 valueSize: 3 sequence: -1 headerKeys: [] key: m1 payload: ann
| offset: 2 CreateTime: 1794684023647 keySize: 2 valueSize: 3 sequence: -1 headerKeys: [] key: m3 payload: cat
baseOffset: 3 lastOffset: 3 count: 1 baseSequence: -1 lastSequence: -1 producerId: -1 producerEpoch: -1 partitionLeaderEpoch: 0 isTransactional: false isControl: false deleteHorizonMs: OptionalLong[1794684040381] position: 85 CreateTime: 17
| offset: 3 CreateTime: 1794684024701 keySize: 2 valueSize: -1 sequence: -1 headerKeys: [] key: m2
Non-consecutive offsets in /var/lib/kafka/data/members-0/00000000000000000000.log
  0 is followed by 2
```

`cut -c1-240` trims the long batch lines, which is why they end mid-field.

- The two segments became one, as in the last lesson: the tombstone at offset 3 is now in segment `0`'s file.
- The first batch is `baseOffset: 0 lastOffset: 2 count: 2`: `m2:ben` was dropped from inside it, and `0 is followed by 2` is the tool reporting that gap.
- **`deleteHorizonMs: OptionalLong[1794684040381]`** on the tombstone's batch: [[the-log-on-disk]] left this field empty. When a pass keeps a batch that holds a tombstone and has no horizon yet, it rewrites the batch with one: the time of the pass plus `delete.retention.ms` ([MemoryRecords.java](https://raw.githubusercontent.com/apache/kafka/4.4/clients/src/main/java/org/apache/kafka/common/record/internal/MemoryRecords.java), `filterTo`). The horizon is in the batch header, in Unix milliseconds; this one is 10 seconds after the pass.
- **`valueSize: -1`**, and no `payload:` at all after the key, are the null value.

This is KIP-534 (KAFKA-8522). Before it, the cleaner estimated the horizon from each segment's last-modified time, which is unreliable once segments are merged: a merged segment takes the time of the last one, so tombstones could be removed before readers saw them or kept far longer than `delete.retention.ms`, even indefinitely ([KIP-534](https://cwiki.apache.org/confluence/display/KAFKA/KIP-534%3A+Retain+tombstones+and+transaction+markers+for+approximately+delete.retention.ms+milliseconds)). Now each tombstone's batch carries its own deadline in its header, marked by an attribute bit, and the same rule covers transaction markers, the last lesson's subject.

### A later pass removes the tombstone

The horizon is only checked when a pass recopies the batch, and a pass needs dirty data. Wait out the 10 seconds, roll segment `4` with another member, then wait, for at most two minutes, until no `m2` is left:

```console runnable
$ sleep 11; echo 'm5:eve' | kcat -b localhost:9092 -P -t members -K:

$ timeout 120 sh -c 'while kcat -b localhost:9092 -C -t members -o beginning -e -q -f "%k\n" 2>/dev/null | grep -qx m2; do sleep 2; done'

$ kcat -b localhost:9092 -C -t members -o beginning -e -q -f '%o %k %S\n' 2>/dev/null
0 m1 3
2 m3 3
4 m4 3
5 m5 3
```

The tombstone is gone, and nothing in the topic remembers `m2`. In the pass (`Cleaner.shouldRetainRecord` in [Cleaner.java](https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/Cleaner.java)), a record is kept if it is the latest for its key and "the message has value", or it has none but "can't be deleted now", which for today's format means its batch has no horizon or the horizon is still in the future.

Three consequences:

- **A tombstone lives at least `delete.retention.ms` after its first cleaning**, which itself comes after its segment rolls. On a quiet topic it can live much longer, until some later write makes the log dirty enough for another pass.
- **The horizon is fixed when it is stamped.** Lowering `delete.retention.ms` afterwards does not bring forward tombstones already stamped; it applies to the ones the next pass stamps.
- **`delete.retention.ms` = 0** stamps the horizon at the time of the first pass, so the second pass removes the tombstone. It still survives one pass.

## Why consumers must read in time

The docs' fourth guarantee has a condition: a consumer from the start sees "all delete markers for deleted records ... provided the consumer reaches the head of the log in a time period less than the topic's `delete.retention.ms` setting (the default is 24 hours). In other words: since the removal of delete markers happens concurrently with reads, it is possible for a consumer to miss delete markers if it lags by more than `delete.retention.ms`" ([design](https://kafka.apache.org/44/design/design/#log-compaction)). The config's own description says the same from the reader's side: it "gives a bound on the time in which a consumer must complete a read if they begin from offset 0 to ensure that they get a valid snapshot of the final stage."

Two ways it goes wrong:

- **A slow rebuild.** A service rebuilding a cache reads offset 1, `m2:ben`, and puts `m2` in its cache. The scan takes two days. Meanwhile `m2:ben` is superseded by a tombstone, the cleaner removes `m2:ben`, and a day later the tombstone too. The scan never meets the tombstone, and the cache keeps `m2` for good.
- **A stopped consumer.** A consumer group that holds `m2` in a local table is stopped for a week. In that week the tombstone is written and removed. When the group resumes at its committed offset, the record that would have told it to drop `m2` no longer exists.

So `delete.retention.ms` must be longer than the longest a consumer of the topic may take to catch up or rebuild: the slowest full replay plus the longest outage you tolerate. A consumer that falls further behind must rebuild from scratch, throwing away its state and reading from offset 0, which gives a correct table because the tail no longer holds `m2:ben` either.

## Deleting for real

A tombstone is how an application asks for a key's data to be removed, and the removal is eventual:

- The older values go at the first pass after the tombstone's segment rolls. The roll comes within `segment.ms` or `max.compaction.lag.ms`, whichever is smaller. The pass comes once the dirty ratio is reached, and at the latest once `max.compaction.lag.ms` has passed, plus the cleaner's delay; with the default lag a quiet topic below the ratio may wait indefinitely.
- The tombstone goes `delete.retention.ms` after that pass, at the next pass after that.
- Copies elsewhere are not touched: other clusters fed by [[geo-replication]] and consumers' own stores. Tiered storage is not one of them: a compacted topic cannot be tiered at all ([[retention-and-tiered-storage]]).

A requirement such as "erase a user's data within 30 days" therefore needs `max.compaction.lag.ms`, `segment.ms` and `delete.retention.ms` chosen so their sum, plus margin for the cleaner, fits inside 30 days, and the same in every system downstream.

On a `compact,delete` topic, retention removes tombstones too, with everything else in an expired segment.

```mistakes
- **Sending an empty string as a delete.** Only a null value is a tombstone; use `-Z` or `null.marker`.
- **Expecting the tombstone itself to disappear after `delete.retention.ms`.** It goes at the first pass after the horizon, which may be much later on a quiet topic.
- **Lowering `delete.retention.ms` to remove tombstones already cleaned once.** Their horizon was stamped at the first pass and stays.
- **Setting `delete.retention.ms` shorter than a consumer's catch-up time.** A slow or stopped consumer can miss the tombstone and keep the key.
- **Treating a tombstone as an immediate erase.** Old values go at the next pass, and copies in other systems are untouched.
```

## Practice

```quiz
id: td-what
question: Which record deletes key `k` from a compacted topic?
options:
  - A record with key `k` and the value `""`
  - A record with key `k` and the value `"null"`
  - text: A record with key `k` and a null value
    correct: true
  - A record with a null key and the value `k`
explain: Only a value of length -1 is a tombstone.
```

```quiz
id: td-first
question: A tombstone's segment has rolled and the cleaner runs its next pass. What happens?
options:
  - The tombstone and every older record for its key are removed
  - text: Older records for the key are removed, and the tombstone's batch is stamped with a delete horizon
    correct: true
  - Nothing until `delete.retention.ms` has passed
  - The tombstone is moved to the tail unchanged
explain: The horizon is the time of the pass plus delete.retention.ms; a later pass removes the tombstone.
```

```quiz
id: td-horizon
question: "A dump shows `deleteHorizonMs: OptionalLong[1794673047512]` on a batch. What does it mean?"
options:
  - The batch will be deleted by time retention at that time
  - text: From that time, a cleaner pass may remove the tombstones in the batch
    correct: true
  - The batch was written at that time
  - Consumers cannot read the batch before that time
explain: The cleaner stamped it when it first kept the batch's tombstones.
```

```quiz
id: td-lower
question: A tombstone was cleaned once yesterday with `delete.retention.ms` = 1 day. You set it to 1 minute now. When may it go?
options:
  - text: From its stamped horizon, about a day after that first pass, at a later pass
    correct: true
  - One minute from now
  - At once
  - Never
explain: The horizon is stamped once; the new value applies to tombstones stamped from now on.
```

```quiz
id: td-lag
question: A consumer that keeps a table from a compacted topic was stopped for 3 days. `delete.retention.ms` is 1 day. What is the risk when it resumes from its committed offset?
options:
  - It gets `OFFSET_OUT_OF_RANGE`
  - It reads every tombstone twice
  - text: A key deleted while it was stopped may have lost its tombstone too, so the table keeps the key
    correct: true
  - None; compaction keeps tombstones until every group has read them
explain: The cleaner does not know about consumer positions; a consumer that lags more than delete.retention.ms should rebuild from offset 0.
```

```task
id: td-delete
title: Delete a badge
goal: |
  The compacted topic `badges` holds `b1:gold`, `b2:silver` and `b3:bronze`. Delete `b2` with a tombstone written by kcat, then, a second or more later, write `b4:iron` so the tombstone's segment rolls, and let the cleaner remove `b2:silver`. The tombstone itself must stay.
setup: |
  t=badges
  opts="--partitions 1 --config cleanup.policy=compact --config segment.ms=100 --config min.cleanable.dirty.ratio=0.01"
  @include shared/fresh-topic.sh
  printf 'b1:gold\nb2:silver\nb3:bronze\n' | kcat -b localhost:9092 -P -t badges -K: 2>/dev/null
hints:
  - "`printf 'b2:\\n' | kcat -b localhost:9092 -P -t badges -K: -Z`"
  - "`sleep 1`, then `echo b4:iron | kcat -b localhost:9092 -P -t badges -K:`"
  - "Watch with `kcat -b localhost:9092 -C -t badges -o beginning -e -q -f '%o %k %S\\n'`."
checks:
  - name: b2's value is gone, its tombstone (length -1) is there, offsets unchanged
    run: kcat -b localhost:9092 -C -t badges -o beginning -e -q -f '%o %k %S\n' 2>/dev/null
    expect: |
      0 b1 4
      2 b3 6
      3 b2 -1
      4 b4 4
    within: 120
solution: |
  printf 'b2:\n' | kcat -b localhost:9092 -P -t badges -K: -Z
  sleep 1
  echo b4:iron | kcat -b localhost:9092 -P -t badges -K:
```

```task
id: td-purge
title: Forget a lead entirely
goal: |
  The compacted topic `leads` holds `l1:acme` and `l2:globex`. Make tombstones on it stay only 5 seconds after their first cleaning (`delete.retention.ms` = 5000), then delete `l1` with a tombstone. Every pass of the cleaner needs a rolled segment, so keep writing a heartbeat record `hb:N` (`hb:1`, `hb:2`, ...) every few seconds until no record with the key `l1`, not even its tombstone, is left in the topic.
setup: |
  t=leads
  opts="--partitions 1 --config cleanup.policy=compact --config segment.ms=100 --config min.cleanable.dirty.ratio=0.01"
  @include shared/fresh-topic.sh
  printf 'l1:acme\nl2:globex\n' | kcat -b localhost:9092 -P -t leads -K: 2>/dev/null
hints:
  - "`kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name leads --alter --add-config delete.retention.ms=5000`, before the tombstone."
  - "`printf 'l1:\\n' | kcat -b localhost:9092 -P -t leads -K: -Z`"
  - "A loop that stops when `l1` is gone: `for i in $(seq 1 40); do sleep 3; echo \"hb:$i\" | kcat -b localhost:9092 -P -t leads -K:; kcat -b localhost:9092 -C -t leads -o beginning -e -q -f '%k\\n' 2>/dev/null | grep -qx l1 || break; done`"
checks:
  - name: leads keeps tombstones 5 seconds
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name leads --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:delete\.retention\.ms=[0-9]*'
    expect: "DYNAMIC_TOPIC_CONFIG:delete.retention.ms=5000"
  - name: only the keys hb and l2 are left; l1 and its tombstone are gone
    run: kcat -b localhost:9092 -C -t leads -o beginning -e -q -f '%k\n' 2>/dev/null | sort -u
    expect: |
      hb
      l2
    within: 120
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name leads --alter --add-config delete.retention.ms=5000
  printf 'l1:\n' | kcat -b localhost:9092 -P -t leads -K: -Z
  for i in $(seq 1 40); do sleep 3; echo "hb:$i" | kcat -b localhost:9092 -P -t leads -K:; kcat -b localhost:9092 -C -t leads -o beginning -e -q -f '%k\n' 2>/dev/null | grep -qx l1 || break; done
```
