---
id: the-indexes
title: The offset and time indexes
summary: "A fetch names an offset, and the broker has to find its bytes in a gigabyte file without reading it. Each segment's offset index maps a few offsets to file positions, every index.interval.bytes or so, and its time index maps timestamps to offsets. Dump both, follow a fetch from segment to index to the batch it starts at, and make every batch indexed."
minutes: 35
objectives:
  - Explain why the offset index is sparse, and what `index.interval.bytes` controls
  - Read an offset index and a time index with `kafka-dump-log.sh`, and the size of their entries
  - Follow how the broker finds an offset, from the segment to the index entry to the batch
  - Follow how it finds the offset for a timestamp
  - Check an index with `--verify-index-only` and `--index-sanity-check`
sources:
  - title: "Implementation: log"
    url: https://kafka.apache.org/44/implementation/log/
  - title: "Topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "LogSegment.java (append, read, translateOffset)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/LogSegment.java
  - title: "DumpLogSegments.java (the source of kafka-dump-log.sh)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4/tools/src/main/java/org/apache/kafka/tools/DumpLogSegments.java
resources:
  - title: "OffsetIndex.java"
    url: https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/OffsetIndex.java
    kind: reference
    note: The index file's format and its binary search, in a few hundred lines.
---

## The problem an index solves

A consumer fetches "partition 0 from offset 2500". The records are in a segment file, but a batch's position in the file depends on the size of every batch before it, so the offset alone does not say where to read. Scanning a 1 GiB segment from the start for every fetch would be far too slow.

The implementation page describes the first step: the broker keeps the offset range of every segment in memory, finds the segment holding the offset with "a simple binary search variation against an in-memory range maintained for each file", and converts the offset to a position within that file ([implementation](https://kafka.apache.org/44/implementation/log/)). The translation is the job of the **offset index**.

## A sparse index

The offset index does not list every offset. That would make it as long as the log has records. It is **sparse**: the broker adds an entry only when about `index.interval.bytes` (4096 by default) of data has been appended since the last one. The 4.4 source does this per batch as it appends (`LogSegment.append`):

- if more than `index.interval.bytes` have been written since the last entry, add an entry for this batch: its **last offset** and its **position** in the file;
- then add the batch's size to the count.

So with the default, there is one entry per 4 KB of log or so, and never more than one per batch. Each entry is 8 bytes: the offset as 4 bytes **relative** to the segment's base offset (which is why a segment can hold at most 2^31 offsets), and the position as 4 bytes. A full 1 GiB segment needs about 262,000 entries, 2 MB, well inside the 10 MiB `segment.index.bytes`.

## Reading an offset index

Make a partition with a few segments to look at:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic indexed --config segment.bytes=1048576
Created topic indexed.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic indexed --num-records 3000 --record-size 1000 --throughput -1 >/dev/null

$ kafka-dump-log.sh --files /var/lib/kafka/data/indexed-0/00000000000000000000.index | head -6
Dumping /var/lib/kafka/data/indexed-0/00000000000000000000.index
offset: 31 position: 16205
offset: 47 position: 32410
offset: 63 position: 48615
offset: 79 position: 64820
offset: 95 position: 81025
WARNING: A terminally deprecated method in sun.misc.Unsafe has been called
WARNING: sun.misc.Unsafe::invokeCleaner has been called by org.apache.kafka.common.utils.internals.ByteBufferUnmapper (file:/opt/kafka_2.13-4.4.0/libs/kafka-clients-4.4.0.jar)
WARNING: Please consider reporting this to the maintainers of class org.apache.kafka.common.utils.internals.ByteBufferUnmapper
WARNING: sun.misc.Unsafe::invokeCleaner will be removed in a future release
```

Each line is one entry, with the offset printed as an absolute offset: base offset plus the stored relative one. The positions go up by 16205 bytes each time: the perf test's batches are 16 records of about 1009 bytes, 16205 bytes with the batch header, as the last lesson's segment sizes showed.

The four `WARNING` lines come from Java 25, not from Kafka's data. To unmap an index file, Kafka's client library calls `sun.misc.Unsafe::invokeCleaner`, a method the JDK has deprecated for removal, and Java warns the first time a program calls it. They go to standard error, which is why `head -6` does not cut them, and they come last because the tool unmaps the file when it is done. Every dump of an index prints them; they are harmless, and `2>/dev/null` hides them.

- **There is no entry for the first batch** (offsets 0 to 15). The count starts at zero, so the first batch never passes the interval; a lookup that finds no entry starts at position 0, which is where that batch is.
- **Each later batch got an entry**, because every batch the perf test sends is about 16 KB, more than 4096 bytes. With small batches, several would share one entry.
- **`offset: 31 position: 16205`** says: the batch that ends at offset 31, offsets 16 to 31, starts at byte 16205, right after the first batch.

The tool also checks the index against the log as it goes: for each entry it reads the batch at that position and compares offsets. A mismatch would print `Mismatches in :` and the file name, followed by the index offset and the log offset it found there. None is printed, so the index agrees with the log.

## Following a fetch

Find offset 40 in that segment:

1. **The segment.** The broker keeps segments in a sorted map by base offset and takes the last base offset at or below 40: segment `00000000000000000000`.
2. **The index entry.** A binary search of the index finds the last entry whose offset is at or below 40: `offset: 31 position: 16205`. The entry for 47 is past it.
3. **The scan.** From position 16205 the broker reads batch headers only, each says its last offset and its size, and skips ahead until it reaches the batch whose last offset is 40 or more. The batch at 16205 ends at 31, so it moves on to the batch at 32410, offsets 32 to 47.
4. **The read.** The fetch returns data from position 32410. It starts with a whole batch, so the consumer receives offsets 32 to 39 as well, and its client drops them before handing records to the application.

The scan reads at most about `index.interval.bytes` of headers, so a lookup costs one map lookup, a binary search over memory, and a few kilobytes of reading. The index files are memory-mapped, and the search looks at the most recent entries first, the part a caught-up consumer needs, so they stay in the page cache.

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic indexed --partition 0 --offset 40 --max-messages 1 --timeout-ms 10000 --formatter-property print.offset=true --formatter-property print.value=false 2>/dev/null
Offset:40
```

`--partition 0 --offset 40` reads one partition from a given offset, without a group. `print.offset=true` and `print.value=false` make it print only `Offset:` and the offset. `2>/dev/null` hides what the tool writes to standard error: the notice every console consumer prints first, that the new KIP-848 consumer group protocol is production-ready (the console consumer still uses the classic one unless told `group.protocol=consumer`; [[rebalancing]] covers both). With `--max-messages 1` it stops after one record, well before `--timeout-ms`.

The consumer asked for 40 and got 40: the records before it in the batch were sent and silently dropped.

The index of the active segment is long, preallocated and mostly zeros; the dump stops at the first empty entry. The broker counts the real entries in memory as it adds them, and trims the file to them when the segment closes or the broker shuts down:

```console runnable
$ ls -l /var/lib/kafka/data/indexed-0/*.index
-rw-r--r-- 1 learner learner      504 Nov 14 15:18 /var/lib/kafka/data/indexed-0/00000000000000000000.index
-rw-r--r-- 1 learner learner      504 Nov 14 15:18 /var/lib/kafka/data/indexed-0/00000000000000001024.index
-rw-r--r-- 1 learner learner 10485760 Nov 14 15:18 /var/lib/kafka/data/indexed-0/00000000000000002048.index
```

504 bytes is 63 entries of 8 bytes: the 64 batches of the segment minus the first.

## The time index

The **time index** answers a different question: which offset was written at a given time? `kafka-get-offsets.sh --time` asks it, and so does a consumer that seeks to a timestamp. Its entries are 12 bytes, an 8-byte timestamp and a 4-byte relative offset, added with the offset index entries, but only when the timestamp is larger than the last entry's, so the timestamps in the index only grow even if the records' timestamps do not.

```console runnable
$ kafka-dump-log.sh --files /var/lib/kafka/data/indexed-0/00000000000000000000.timeindex | head -4
Dumping /var/lib/kafka/data/indexed-0/00000000000000000000.timeindex
timestamp: 1794669492535 offset: 31
timestamp: 1794669492537 offset: 47
timestamp: 1794669492539 offset: 63
WARNING: A terminally deprecated method in sun.misc.Unsafe has been called
WARNING: sun.misc.Unsafe::invokeCleaner has been called by org.apache.kafka.common.utils.internals.ByteBufferUnmapper (file:/opt/kafka_2.13-4.4.0/libs/kafka-clients-4.4.0.jar)
WARNING: Please consider reporting this to the maintainers of class org.apache.kafka.common.utils.internals.ByteBufferUnmapper
WARNING: sun.misc.Unsafe::invokeCleaner will be removed in a future release
```

The same four warnings follow. `timestamp: 1794669492535 offset: 31` says: the largest timestamp up to the batch ending at offset 31 was ...535, in milliseconds since 1970. The next entries are 2 ms apart: the perf test writes a batch every few milliseconds. The closed segment's 288-byte time index holds 24 entries against the offset index's 63, because an entry is skipped whenever the newest timestamp has not moved on since the last one. To find the offset for a time T, the broker:

1. skips the segments whose largest timestamp is below T: none of their records is that late;
2. in the first segment left, finds the last time-index entry at or below T, giving an offset;
3. looks that offset up in the offset index, as above, for a position;
4. scans from there for the first record with a timestamp at or after T, and returns its offset.

```console runnable
$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic indexed --time 1794652161351
indexed:0:0
```

`--time` takes a timestamp in milliseconds (or `-1` for the latest offset, `-2` for the earliest), and the tool prints `topic:partition:offset` for each partition. The answer is the first offset whose timestamp is at or after the time given. The time in this command, 1794652161351, is about 4.8 hours earlier than every record written here, so step 1 skips nothing, step 4 stops at the very first record, and the answer is offset 0. Try a time from your own time index, such as its first entry's: the answer is then the first record stamped at or after that time, at offset 31 or before.

When a segment closes, the broker makes sure the last time-index entry holds the segment's largest timestamp, adding one if it is missing. Retention reads exactly that, so it does not have to scan the segment to know how new its newest record is.

## Checking an index

An index is a cache of facts in the log. If it is damaged, for example after a crash mid-write, the broker rebuilds it from the segment at start. `kafka-dump-log.sh` can run the same checks:

```console runnable
$ kafka-dump-log.sh --files /var/lib/kafka/data/indexed-0/00000000000000000000.index --index-sanity-check
Dumping /var/lib/kafka/data/indexed-0/00000000000000000000.index
/var/lib/kafka/data/indexed-0/00000000000000000000.index passed sanity check.
WARNING: A terminally deprecated method in sun.misc.Unsafe has been called
WARNING: sun.misc.Unsafe::invokeCleaner has been called by org.apache.kafka.common.utils.internals.ByteBufferUnmapper (file:/opt/kafka_2.13-4.4.0/libs/kafka-clients-4.4.0.jar)
WARNING: Please consider reporting this to the maintainers of class org.apache.kafka.common.utils.internals.ByteBufferUnmapper
WARNING: sun.misc.Unsafe::invokeCleaner will be removed in a future release

$ kafka-dump-log.sh --files /var/lib/kafka/data/indexed-0/00000000000000000000.index --verify-index-only
Dumping /var/lib/kafka/data/indexed-0/00000000000000000000.index
WARNING: A terminally deprecated method in sun.misc.Unsafe has been called
WARNING: sun.misc.Unsafe::invokeCleaner has been called by org.apache.kafka.common.utils.internals.ByteBufferUnmapper (file:/opt/kafka_2.13-4.4.0/libs/kafka-clients-4.4.0.jar)
WARNING: Please consider reporting this to the maintainers of class org.apache.kafka.common.utils.internals.ByteBufferUnmapper
WARNING: sun.misc.Unsafe::invokeCleaner will be removed in a future release
```

- **`--index-sanity-check`** is "the same check that is executed on broker startup to determine if an index needs rebuilding": the file's size is a whole number of entries, and its offsets are in order.
- **`--verify-index-only`** compares every entry with the batch at its position, as a normal dump does, but prints only the mismatches. No mismatches: only the `Dumping` line, and Java's four warnings.

## Tuning the index

Two topic settings shape it, with broker defaults `log.index.interval.bytes` and `log.index.size.max.bytes`:

- **`index.interval.bytes`** (4096): lower means more entries, shorter scans, bigger indexes; 0 indexes every batch after the first. The default is rarely changed.
- **`segment.index.bytes`** (10 MiB): the most the index of one segment may hold. When it fills, the segment rolls whatever its size, the third roll trigger of the last lesson. Very small batches with a small interval can fill it before `segment.bytes` is reached.

```mistakes
- **Expecting an entry per record.** The offset index is sparse: about one per `index.interval.bytes` of log, at most one per batch.
- **Expecting a fetch to start exactly at the requested offset.** It starts at the batch holding it; the client drops the earlier records.
- **Reading the time index as the time of every record.** It holds the largest timestamp so far at a few offsets.
- **Deleting index files to "fix" a broker.** It rebuilds them from the segment on start, but rebuilding every index of a large broker takes a long time.
```

## Practice

```quiz
id: ix-entry
question: What does one offset index entry hold?
options:
  - An offset and a timestamp
  - text: A batch's last offset, relative to the segment's base, and the batch's byte position in the segment
    correct: true
  - The offset of every record in a batch
  - A segment's base offset and its file name
explain: 8 bytes, 4 for the relative offset and 4 for the position.
```

```quiz
id: ix-lookup
question: "An index has entries `offset: 31 position: 16205` and `offset: 47 position: 32410`. A fetch asks for offset 40. Where does the broker start scanning?"
options:
  - At position 0
  - text: At position 16205, the last entry at or below 40
    correct: true
  - At position 32410
  - At the end of the segment
explain: It then skips batch headers until it reaches the batch holding 40.
```

```quiz
id: ix-interval
question: What does lowering `index.interval.bytes` do?
options:
  - Makes segments smaller
  - text: Adds index entries more often, so lookups scan less and the index grows
    correct: true
  - Makes the time index sparser
  - Turns compression off
explain: The default of 4096 adds an entry every 4 KB of log or so.
```

```quiz
id: ix-time
question: How does the broker answer "which offset was written at time T?"
options:
  - It scans every segment from the start
  - text: It skips segments whose largest timestamp is below T, looks T up in the time index, then the offset index, and scans for the first record at or after T
    correct: true
  - It reads the consumer's committed offset
  - It asks the producer
explain: The time index gives an offset, the offset index a position.
```

```task
id: ix-dense
title: Index every batch
goal: |
  Create the topic `dense` with one partition and `index.interval.bytes` = 0, so every batch after the first is indexed. Then write five records to it, `r1` to `r5`, each in its own batch: one producer call per record. The last entry of its offset index is then offset 4.
setup: |
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic dense >/dev/null 2>&1
  timeout 60 sh -c "while kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx dense; do sleep 1; done"
hints:
  - "`--config index.interval.bytes=0` at creation."
  - "Five separate commands: `echo r1 | kcat -b localhost:9092 -P -t dense`, and so on."
  - "Check with `kafka-dump-log.sh --files /var/lib/kafka/data/dense-0/00000000000000000000.index`."
checks:
  - name: dense indexes every batch
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name dense --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:index\.interval\.bytes=[0-9]*'
    expect: "DYNAMIC_TOPIC_CONFIG:index.interval.bytes=0"
  - name: the partition holds five records
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic dense 2>/dev/null
    expect: "dense:0:5"
  - name: the last index entry is offset 4
    run: kafka-dump-log.sh --files /var/lib/kafka/data/dense-0/00000000000000000000.index 2>/dev/null | grep '^offset:' | tail -1 | cut -d' ' -f1,2
    expect: "offset: 4"
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic dense --partitions 1 --config index.interval.bytes=0
  echo r1 | kcat -b localhost:9092 -P -t dense
  echo r2 | kcat -b localhost:9092 -P -t dense
  echo r3 | kcat -b localhost:9092 -P -t dense
  echo r4 | kcat -b localhost:9092 -P -t dense
  echo r5 | kcat -b localhost:9092 -P -t dense
```

```task
id: ix-which-segment
title: Which segment holds offset 2500?
goal: |
  The topic `lookup` has several 1 MiB segments. Find the segment file that holds offset 2500, the way the broker does, and write its file name (such as `00000000000000001234.log`, without the directory) to `/home/learner/lab/log-on-disk/segment.txt`.
folder: /home/learner/lab/log-on-disk
setup: |
  mkdir -p /home/learner/lab/log-on-disk
  rm -f /home/learner/lab/log-on-disk/segment.txt
  t=lookup
  opts="--partitions 1 --config segment.bytes=1048576"
  @include shared/fresh-topic.sh
  kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic lookup --num-records 3000 --record-size 1000 --throughput -1 >/dev/null 2>&1
hints:
  - "`ls /var/lib/kafka/data/lookup-0/*.log` lists the segments; each is named after its base offset."
  - The segment holding 2500 has the last base offset at or below 2500.
checks:
  - name: segment.txt names the segment that holds offset 2500
    run: |
      want=$(ls /var/lib/kafka/data/lookup-0/ | grep '\.log$' | awk '$1 + 0 <= 2500' | tail -1)
      got=$(cat /home/learner/lab/log-on-disk/segment.txt 2>/dev/null)
      [ -n "$want" ] && [ "$got" = "$want" ] && echo right || echo "wrote $got, the segment is $want"
    expect: right
solution: |
  ls /var/lib/kafka/data/lookup-0/ | grep '\.log$' | awk '$1 + 0 <= 2500' | tail -1 > ~/lab/log-on-disk/segment.txt
```
